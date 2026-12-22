// Package snifftest builds, for tests, what a client sends first. It derives QUIC's keys on its own, without
// package sniff, so that each checks the other.
package snifftest

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/sha256"
)

// The QUIC versions a client can start with.
const (
	V1 = 0x00000001
	V2 = 0x6b3343cf
)

// Hello is a ClientHello message for name ("" for none), filled up to size bytes. The name comes last, so that
// it is in the last piece. ech adds encrypted_client_hello, as browsers do for every server.
func Hello(name string, ech bool, size int) []byte {
	body := append([]byte{3, 3}, make([]byte, 32)...)
	body = append(body, 0, 0, 2, 0x13, 1, 1, 0) // no session id, one cipher suite, no compression
	var last []byte
	if ech {
		last = append(last, extension(0xfe0d, make([]byte, 186))...)
	}
	if name != "" {
		entry := append([]byte{0, byte(len(name) >> 8), byte(len(name))}, name...)
		last = append(last, extension(0, append([]byte{byte(len(entry) >> 8), byte(len(entry))}, entry...))...)
	}
	extensions := extension(21, make([]byte, max(0, size-len(body)-len(last)-10)))
	extensions = append(extensions, last...)
	body = append(body, byte(len(extensions)>>8), byte(len(extensions)))
	body = append(body, extensions...)
	return append([]byte{1, byte(len(body) >> 16), byte(len(body) >> 8), byte(len(body))}, body...)
}

func extension(kind uint16, data []byte) []byte {
	return append([]byte{byte(kind >> 8), byte(kind), byte(len(data) >> 8), byte(len(data))}, data...)
}

// Record is message as one TLS record, as on a stream.
func Record(message []byte) []byte {
	return append([]byte{0x16, 3, 1, byte(len(message) >> 8), byte(len(message))}, message...)
}

// Crypto is a CRYPTO frame with the handshake bytes data at offset.
func Crypto(offset int, data []byte) []byte {
	return append([]byte{6, 0x80 | byte(offset>>24), byte(offset >> 16), byte(offset >> 8), byte(offset),
		0x40 | byte(len(data)>>8), byte(len(data))}, data...)
}

// Initial describes a client's Initial packet.
type Initial struct {
	Version    uint32
	ID, Token  []byte
	Number     uint32
	NumberSize int // 1 to 4 bytes
}

// Seal protects frames as the client would, padded so that the packet has size bytes (or as many as it needs).
func (p Initial) Seal(frames []byte, size int) []byte {
	salt, kind, prefix := "\x38\x76\x2c\xf7\xf5\x59\x34\xb3\x4d\x17\x9a\xe6\xa4\xc8\x0c\xad\xcc\xbb\x7f\x0a", byte(0), "quic "
	if p.Version == V2 {
		salt, kind, prefix = "\x0d\xed\xe3\xde\xf7\x00\xa6\xdb\x81\x93\x81\xbe\x6e\x26\x9d\xcb\xf9\xbd\x2e\xd9", 1, "quicv2 "
	}
	client := expand(sum([]byte(salt), string(p.ID)), "client in", 32)
	body, _ := aes.NewCipher(expand(client, prefix+"key", 16))
	aead, _ := cipher.NewGCM(body)
	header, _ := aes.NewCipher(expand(client, prefix+"hp", 16))
	nonce := expand(client, prefix+"iv", 12)

	out := []byte{0xc0 | kind<<4 | byte(p.NumberSize-1), byte(p.Version >> 24), byte(p.Version >> 16), byte(p.Version >> 8), byte(p.Version)}
	out = append(append(out, byte(len(p.ID))), p.ID...)
	out = append(out, 0) // no source connection ID, as Chrome
	if len(p.Token) > 0 {
		out = append(out, 0x40|byte(len(p.Token)>>8), byte(len(p.Token)))
		out = append(out, p.Token...)
	} else {
		out = append(out, 0)
	}
	frames = append([]byte(nil), frames...)
	if pad := max(size-len(out)-2-p.NumberSize-aead.Overhead(), 4) - len(frames); pad > 0 {
		frames = append(frames, make([]byte, pad)...)
	}
	length := p.NumberSize + len(frames) + aead.Overhead()
	out = append(out, 0x40|byte(length>>8), byte(length))
	at := len(out)
	for i := p.NumberSize - 1; i >= 0; i-- {
		out = append(out, byte(p.Number>>(8*i)))
	}
	for i := range 4 {
		nonce[8+i] ^= byte(p.Number >> (24 - 8*i))
	}
	out = aead.Seal(out, nonce, frames, out)
	var mask [16]byte
	header.Encrypt(mask[:], out[at+4:at+20])
	out[0] ^= mask[0] & 0x0f
	for i := range p.NumberSize {
		out[at+i] ^= mask[1+i]
	}
	return out
}

// Flight is how Chrome sends a ClientHello: cut into pieces, out of order, with PING and PADDING between them,
// in as many datagrams as that takes.
func Flight(version uint32, id, hello []byte) [][]byte {
	const piece = 400
	n := (len(hello) + piece - 1) / piece
	var order []int
	for i := n - 1; i >= 0; i -= 2 {
		order = append(order, i)
	}
	for i := n - 2; i >= 0; i -= 2 {
		order = append(order, i)
	}
	var datagrams [][]byte
	for number := 0; len(order) > 0; number++ {
		var frames []byte
		for range min(2, len(order)) {
			at := order[0] * piece
			order = order[1:]
			frames = append(frames, 1, 0, 0, 0)
			frames = append(frames, Crypto(at, hello[at:min(at+piece, len(hello))])...)
		}
		datagrams = append(datagrams, Initial{Version: version, ID: id, Number: uint32(number + 1), NumberSize: 1}.Seal(frames, 1200))
	}
	return datagrams
}

func sum(key []byte, data string) []byte {
	h := hmac.New(sha256.New, key)
	h.Write([]byte(data))
	return h.Sum(nil)
}

func expand(secret []byte, label string, size int) []byte {
	label = "tls13 " + label
	return sum(secret, string([]byte{0, byte(size), byte(len(label))})+label+"\x00\x01")[:size]
}
