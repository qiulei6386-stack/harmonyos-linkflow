//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"io"
	"net"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

func uploadFrames(packets ...[]byte) [][]byte {
	arena := make([]byte, 65535)
	var frames [][]byte
	for _, p := range packets {
		copy(arena, p)
		frames = append(frames, arena[:len(p)])
		arena = arena[len(p):]
	}
	return frames
}

func uploadFrame(v6, ts bool, seq uint32, body []byte, flags header.TCPFlags, edit func(header.TCP)) []byte {
	hdr := 20
	if ts {
		hdr = 32
	}
	part := header.TCP(make([]byte, hdr+len(body)))
	part.Encode(&header.TCPFields{SrcPort: 42000, DstPort: 443, DataOffset: uint8(hdr), SeqNum: seq, AckNum: 22, Flags: flags, WindowSize: 32768})
	if ts {
		copy(part[20:], []byte{1, 1, 8, 10, 0, 0, 1, 2, 0, 0, 3, 4})
	}
	copy(part[hdr:], body)
	if edit != nil {
		edit(part)
	}
	return packet(v6, header.TCPProtocolNumber, part)
}

func TestJoinUpload(t *testing.T) {
	const ack = header.TCPFlagAck
	for _, v6 := range []bool{false, true} {
		for _, ts := range []bool{false, true} {
			start := uint32(0xfffffe00)
			body := bytes.Repeat([]byte("abc"), 421)
			seq := start + uint32(len(body))
			a := uploadFrame(v6, ts, start, body, ack, nil)
			b := uploadFrame(v6, ts, seq, body, ack, nil)
			c := uploadFrame(v6, ts, seq+uint32(len(body)), []byte("end"), ack|header.TCPFlagPsh, nil)
			tail := uploadFrame(v6, ts, seq+uint32(len(body))+3, body, ack, nil)
			frames := uploadFrames(a, b, c, tail)
			got, n := JoinUpload(frames)
			if n != 3 || validate(got) == 0 || !bytes.Equal(frames[3], tail) {
				t.Fatalf("v6=%t ts=%t used %d, invalid packet or damaged tail", v6, ts, n)
			}
			h := header.TCP(got[tcpOffset(got):])
			if !bytes.Equal(h.Payload(), append(bytes.Repeat(body, 2), "end"...)) || h.SequenceNumber() != start || h.Flags() != ack|header.TCPFlagPsh {
				t.Fatal("changed data or flags")
			}
		}
	}
}

func TestJoinUploadBoundaries(t *testing.T) {
	if buf, used := JoinUpload(nil); buf != nil || used != 0 {
		t.Fatal("empty batch")
	}
	const ack = header.TCPFlagAck
	body := bytes.Repeat([]byte{'x'}, 1200)
	a := uploadFrame(false, true, 100, body, ack, nil)
	b := uploadFrame(false, true, 1300, body, ack, nil)
	bad := bytes.Clone(b)
	bad[len(bad)-1] ^= 1
	badFirst := bytes.Clone(a)
	badFirst[len(badFirst)-2] ^= 1
	frag := bytes.Clone(b)
	frag[6] |= 0x20
	ip := header.IPv4(frag)
	ip.SetChecksum(0)
	ip.SetChecksum(^ip.CalculateChecksum())
	reject := func(name string, one, two []byte) {
		t.Helper()
		frames := uploadFrames(one, two)
		if got, n := JoinUpload(frames); n != 1 || !bytes.Equal(got, one) || !bytes.Equal(frames[1], two) {
			t.Fatalf("%s: used %d or modified original", name, n)
		}
	}
	reject("bad start", badFirst, b)
	reject("bad end", a, bad)
	reject("fragment", a, frag)
	reject("duplicate", a, a)
	reject("out of order", b, a)
	reject("udp", a, datagram(false, 443, body))
	reject("truncated", a, b[:50])
	reject("pure ACK", a, uploadFrame(false, true, 1300, nil, ack, nil))
	reject("push starts", uploadFrame(false, true, 100, body, ack|header.TCPFlagPsh, nil), b)
	reject("IP version", a, uploadFrame(true, true, 1300, body, ack, nil))
	reject("options", a, uploadFrame(false, false, 1300, body, ack, nil))
	for name, at := range map[string]int{"source": 1, "destination": 3, "gap": 7, "ack": 11, "control": 13, "window": 15, "ts": 27, "echo": 31} {
		reject(name, a, uploadFrame(false, true, 1300, body, ack, func(h header.TCP) { h[at] ^= 1 }))
	}
	reject("unknown options", uploadFrame(false, true, 100, body, ack, func(h header.TCP) { h[22] = 4 }), uploadFrame(false, true, 1300, body, ack, func(h header.TCP) { h[22] = 4 }))
	if _, n := JoinUpload([][]byte{a[:len(a):len(a)], b}); n != 1 {
		t.Fatal("exceeded buffer")
	}
	var burst [][]byte
	for i := range 16 {
		burst = append(burst, uploadFrame(false, true, 100+uint32(i)*1200, body, ack, nil))
	}
	frames := uploadFrames(burst...)
	if p, n := JoinUpload(frames); n != 13 || len(p) > 16<<10 || validate(p) == 0 || !bytes.Equal(frames[n], burst[n]) {
		t.Fatalf("batch cap: %d", n)
	}
}

func TestJoinedUploadReachesStream(t *testing.T) {
	local, server := net.Pipe()
	defer server.Close()
	server.SetDeadline(time.Now().Add(3 * time.Second))
	s, out := fixture(t, func(context.Context, string, string) (net.Conn, error) { return local, nil }, nil)
	inject(t, s, segment(8443, 100, 0, header.TCPFlagSyn, ""))
	ack := header.TCP(receive(t, out)[20:]).SequenceNumber() + 1
	seq := uint32(101)
	inject(t, s, segment(8443, seq, ack, header.TCPFlagAck, ""))
	for burst := range 3 {
		var data []byte
		var parts [][]byte
		for i := range 8 {
			flags := header.TCPFlagAck
			if i == 7 {
				flags |= header.TCPFlagPsh
			}
			body := bytes.Repeat([]byte{byte(i + 8*burst)}, 1261+i)
			data = append(data, body...)
			parts = append(parts, segment(8443, seq, ack, flags, string(body)))
			seq += uint32(len(body))
		}
		p, n := JoinUpload(uploadFrames(parts...))
		if n != len(parts) {
			t.Fatalf("used %d", n)
		}
		inject(t, s, p)
		got := make([]byte, len(data))
		if _, err := io.ReadFull(server, got); err != nil || !bytes.Equal(got, data) {
			t.Fatalf("burst %d: payload mismatch or %v", burst, err)
		}
	}
}
