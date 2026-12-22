package sniff

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/sha256"
)

// QUIC reads the name in the ClientHello of one QUIC connection, from the first datagrams its client sends.
// The keys of these packets follow from a number that the packets carry in the clear (RFC 9001 section 5.2,
// RFC 9369 for version 2), so anyone on the path can open them. Whatever the client sends after its
// ClientHello has real keys and stays closed. The zero value is ready for use.
type QUIC struct {
	version uint32
	id      []byte    // the client's first Destination Connection ID, which the keys follow from
	keys    *quicKeys // set by the first packet that opens
	hello   []byte    // the handshake bytes by offset: a client may send them in any order
	have    []bool    // which bytes of hello have arrived
	over    bool      // a piece lies beyond MaxPrefix
}

type quicVersion struct {
	salt           string
	initial, retry byte // packet types
	key, iv, hp    string
}

var quicVersions = map[uint32]quicVersion{
	0x00000001: {"\x38\x76\x2c\xf7\xf5\x59\x34\xb3\x4d\x17\x9a\xe6\xa4\xc8\x0c\xad\xcc\xbb\x7f\x0a", 0, 3, "quic key", "quic iv", "quic hp"},
	0x6b3343cf: {"\x0d\xed\xe3\xde\xf7\x00\xa6\xdb\x81\x93\x81\xbe\x6e\x26\x9d\xcb\xf9\xbd\x2e\xd9", 1, 0, "quicv2 key", "quicv2 iv", "quicv2 hp"},
}

const (
	quicMaxID    = 20
	framePadding = 0
	framePing    = 1
	frameCrypto  = 6
)

// Add takes the connection's next datagram and leaves it unchanged. NeedMore: the ClientHello goes on in a
// datagram not seen yet. Done without a Protocol: the first datagram does not begin a QUIC connection that
// can be read.
func (q *QUIC) Add(datagram []byte) (Result, Status) {
	// One datagram can carry several packets. All but the Initial ones are closed and are stepped over.
	for rest := reader(datagram); len(rest) > 0 && rest[0]&0x80 != 0; {
		packet := rest
		rest.skip(1)
		high, _ := rest.u16()
		low, ok := rest.u16()
		version := uint32(high)<<16 | uint32(low)
		v, known := quicVersions[version]
		if !ok || !known {
			break
		}
		id, ok := rest.vector(1)
		if !ok || !rest.skipVector(1) {
			break
		}
		kind := packet[0] >> 4 & 3
		if kind == v.retry {
			break // only a server sends one
		}
		if kind == v.initial {
			token, ok := rest.varint()
			if !ok || token > uint64(len(rest)) {
				break
			}
			rest.skip(int(token))
		}
		size, ok := rest.varint()
		if !ok || size > uint64(len(rest)) {
			break
		}
		head := len(packet) - len(rest)
		rest.skip(int(size))
		if kind == v.initial && !q.open(version, v, id, packet[:head+int(size)], head) && q.keys == nil {
			break
		}
	}
	if q.keys == nil {
		return Result{}, Done
	}
	return q.result()
}

func (q *QUIC) result() (Result, Status) {
	r := Result{Protocol: "quic"}
	n := 0
	for n < len(q.have) && q.have[n] {
		n++
	}
	if n > 0 && q.hello[0] != handshakeClientHello {
		return r, Done
	}
	if n >= 4 {
		size := int(q.hello[1])<<16 | int(q.hello[2])<<8 | int(q.hello[3])
		if 4+size <= MaxPrefix {
			if n < 4+size {
				return r, NeedMore
			}
			r, _ = parseHello(q.hello[4 : 4+size])
			r.Protocol = "quic"
			return r, Done
		}
		q.over = true
	}
	if q.over {
		r.Limited = true
		return r, Done
	}
	return r, NeedMore
}

// open reads one Initial packet whose packet number starts at head. A packet of another connection, or one
// that does not open, changes nothing.
func (q *QUIC) open(version uint32, v quicVersion, id, packet []byte, head int) bool {
	keys := q.keys
	if keys == nil {
		if len(id) == 0 || len(id) > quicMaxID {
			return false
		}
		if keys = newQUICKeys(v, id); keys == nil {
			return false
		}
	} else if version != q.version || !bytes.Equal(id, q.id) {
		return false
	}
	frames, ok := keys.open(packet, head)
	if !ok {
		return false
	}
	if q.keys == nil {
		q.version, q.id, q.keys = version, bytes.Clone(id), keys
	}
	q.collect(frames)
	return true
}

func (q *QUIC) collect(frames reader) {
	for len(frames) > 0 {
		kind := frames[0]
		frames.skip(1)
		switch kind {
		case framePadding, framePing:
		case frameCrypto:
			offset, ok := frames.varint()
			size, sized := frames.varint()
			if !ok || !sized || size > uint64(len(frames)) {
				return
			}
			q.store(offset, frames[:size])
			frames.skip(int(size))
		default:
			return // a client sends nothing else before the server has answered
		}
	}
}

func (q *QUIC) store(offset uint64, data []byte) {
	if offset+uint64(len(data)) > MaxPrefix {
		q.over = true
		return
	}
	at := int(offset)
	if grow := at + len(data) - len(q.hello); grow > 0 {
		q.hello = append(q.hello, make([]byte, grow)...)
		q.have = append(q.have, make([]bool, grow)...)
	}
	for i, c := range data {
		if !q.have[at+i] {
			q.hello[at+i], q.have[at+i] = c, true
		}
	}
}

type quicKeys struct {
	aead   cipher.AEAD
	iv     [12]byte
	header cipher.Block
}

// newQUICKeys derives the client's Initial keys, or returns nil where the platform refuses to.
func newQUICKeys(v quicVersion, id []byte) *quicKeys {
	initial, err := hkdf.Extract(sha256.New, id, []byte(v.salt))
	if err != nil {
		return nil
	}
	client := expandLabel(initial, "client in", sha256.Size)
	key, iv, hp := expandLabel(client, v.key, 16), expandLabel(client, v.iv, 12), expandLabel(client, v.hp, 16)
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil
	}
	k := &quicKeys{}
	if k.aead, err = cipher.NewGCM(block); err != nil {
		return nil
	}
	if k.header, err = aes.NewCipher(hp); err != nil {
		return nil
	}
	copy(k.iv[:], iv)
	return k
}

// expandLabel is TLS 1.3's HKDF-Expand-Label without a context; nil when the platform refuses it.
func expandLabel(secret []byte, label string, size int) []byte {
	label = "tls13 " + label
	info := string([]byte{byte(size >> 8), byte(size), byte(len(label))}) + label + "\x00"
	out, err := hkdf.Expand(sha256.New, secret, info, size)
	if err != nil {
		return nil
	}
	return out
}

// open removes the protection of packet, whose packet number starts at head. The number is short and is sent
// whole: a client that has heard nothing has sent only a few packets.
func (k *quicKeys) open(packet []byte, head int) ([]byte, bool) {
	const longest = 4 // the bytes of a packet number; what follows them is sampled for the header's mask
	if len(packet) < head+longest+aes.BlockSize {
		return nil, false
	}
	var mask [aes.BlockSize]byte
	k.header.Encrypt(mask[:], packet[head+longest:])
	first := packet[0] ^ mask[0]&0x0f
	n := int(first&3) + 1
	header := bytes.Clone(packet[:head+n]) // the datagram itself is replayed as it came
	header[0] = first
	nonce := k.iv
	for i := 0; i < n; i++ {
		header[head+i] ^= mask[1+i]
		nonce[len(nonce)-n+i] ^= header[head+i]
	}
	frames, err := k.aead.Open(nil, nonce[:], packet[head+n:], header)
	return frames, err == nil
}

// varint reads QUIC's variable-length integer (RFC 9000 section 16).
func (r *reader) varint() (uint64, bool) {
	if len(*r) == 0 {
		return 0, false
	}
	n := 1 << ((*r)[0] >> 6)
	if len(*r) < n {
		return 0, false
	}
	v := uint64((*r)[0] & 0x3f)
	for _, c := range (*r)[1:n] {
		v = v<<8 | uint64(c)
	}
	*r = (*r)[n:]
	return v, true
}
