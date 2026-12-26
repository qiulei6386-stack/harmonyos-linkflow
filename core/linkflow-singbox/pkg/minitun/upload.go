//go:build singbox

package minitun

import (
	"bytes"

	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

// UploadStart only selects reads worth trying to batch. A short request,
// a control packet or the end of a write should go straight to the stack.
// This is not validation. Every segment is still checked before use.
func UploadStart(p []byte) bool {
	if len(p) < 1024 {
		return false
	}
	off := tcpOffset(p)
	return off != 0 && p[off+13] == byte(header.TCPFlagAck)
}

func tcpOffset(p []byte) int {
	switch {
	case len(p) >= 40 && p[0] == 0x45 && p[9] == 6:
		return 20
	case len(p) >= 60 && p[0]>>4 == 6 && p[6] == 6:
		return 40
	}
	return 0
}

// JoinUpload coalesces a contiguous run at the front of an already-read
// burst. The frames occupy consecutive regions of one scratch buffer,
// with space after the first to compact subsequent payloads into. Never
// hold a frame across a read wait, a control packet or a flow change.
// Return the resulting packet and the number of original frames used.
func JoinUpload(frames [][]byte) ([]byte, int) {
	if len(frames) == 0 {
		return nil, 0
	}
	p := frames[0]
	if len(frames) < 2 || !UploadStart(p) {
		return p, 1
	}
	off := tcpOffset(p)
	h := header.TCP(p[off:])
	// Only plain ACK data with no options or the usual NOP,NOP,timestamp.
	// Options must be identical, including both timestamp values.
	hdr := int(h.DataOffset())
	if h[12]&15 != 0 || (hdr != 20 && (hdr != 32 || !bytes.Equal(h[20:24], []byte{1, 1, 8, 10}))) {
		return p, 1
	}
	count := 1
	next := h.SequenceNumber() + uint32(len(h)-hdr)
	for _, q := range frames[1:] {
		if tcpOffset(q) != off || len(q) <= off+hdr || !sameNetwork(p, q, off) {
			break
		}
		part := header.TCP(q[off:])
		push := part.Flags() == header.TCPFlagAck|header.TCPFlagPsh
		if (!push && part.Flags() != header.TCPFlagAck) || part.SequenceNumber() != next ||
			!bytes.Equal(h[:4], part[:4]) || !bytes.Equal(h[8:13], part[8:13]) ||
			!bytes.Equal(h[14:16], part[14:16]) || !bytes.Equal(h[18:hdr], part[18:hdr]) {
			break
		}
		payload := part[hdr:]
		// A nonmatching first pair takes the normal single-packet path.
		// Validate both originals before the first overlapping copy.
		if len(p)+len(payload) > min(cap(p), 16<<10) || (count == 1 && validate(p) == 0) || validate(q) == 0 {
			break
		}
		p = append(p, payload...)
		next += uint32(len(payload))
		count++
		if push {
			h.SetFlags(uint8(header.TCPFlagAck | header.TCPFlagPsh))
			break
		}
	}
	if count == 1 {
		return p, 1
	}
	var ip header.Network
	if off == 20 {
		v := header.IPv4(p)
		v.SetTotalLength(uint16(len(p)))
		v.SetChecksum(0)
		v.SetChecksum(^v.CalculateChecksum())
		ip = v
	} else {
		v := header.IPv6(p)
		v.SetPayloadLength(uint16(len(p) - off))
		ip = v
	}
	h = header.TCP(p[off:])
	h.SetChecksum(0)
	h.SetChecksum(^checksum.Checksum(h, header.PseudoHeaderChecksum(header.TCPProtocolNumber, ip.SourceAddress(), ip.DestinationAddress(), uint16(len(h)))))
	return p, count
}

func sameNetwork(a, b []byte, off int) bool {
	if off == 20 {
		// Length, datagram ID and checksum differ between packets.
		return a[1] == b[1] && bytes.Equal(a[6:10], b[6:10]) && bytes.Equal(a[12:20], b[12:20])
	}
	return bytes.Equal(a[:4], b[:4]) && bytes.Equal(a[6:40], b[6:40])
}
