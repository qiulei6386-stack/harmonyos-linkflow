//go:build singbox

package minitun

import (
	"bytes"
	"fmt"
	"testing"

	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

// gVisor leaves the uncomplemented pseudo-header checksum in a TCP
// segment sent to a link with host GSO. Include options in the TCP length.
func gsoSegment(v6 bool, size int) ([]byte, int) {
	const offset = 32
	h := header.TCP(make([]byte, offset+size))
	h.Encode(&header.TCPFields{
		SrcPort: 443, DstPort: 42000, SeqNum: 0xfffffe00, DataOffset: offset,
		Flags: header.TCPFlagAck, WindowSize: 32768,
	})
	for i := header.TCPMinimumSize; i < offset; i++ {
		h[i] = 1 // NOP
	}
	for i := range size {
		h[offset+i] = byte(i)
	}
	p := packet(v6, header.TCPProtocolNumber, h)
	network := len(p) - len(h)
	var ip header.Network = header.IPv4(p)
	if v6 {
		ip = header.IPv6(p)
	}
	header.TCP(p[network:]).SetChecksum(header.PseudoHeaderChecksum(header.TCPProtocolNumber,
		ip.SourceAddress(), ip.DestinationAddress(), uint16(len(h))))
	return p, network
}

func TestWireCut(t *testing.T) {
	const mss = 1327
	for _, v6 := range []bool{false, true} {
		for _, size := range []int{0, 99, mss, mss + 1, 2 * mss, 32768} {
			p, network := gsoSegment(v6, size)
			src := header.TCP(bytes.Clone(p[network:]))
			count, at := 0, 0
			w := wire{emit: func(out []byte) error {
				h := header.TCP(out[network:])
				end := min(at+mss, size)
				if validate(out) == 0 || h.SequenceNumber() != src.SequenceNumber()+uint32(at) ||
					!bytes.Equal(h.Options(), src.Options()) || !bytes.Equal(h.Payload(), src.Payload()[at:end]) {
					t.Fatalf("bad TCP packet at %d (v6=%t size=%d)", at, v6, size)
				}
				at = end
				count++
				return nil
			}}
			if !w.cut(p, network, mss) || at != size || count != max(1, (size+mss-1)/mss) {
				t.Fatalf("wrote %d bytes in %d packets (v6=%t size=%d)", at, count, v6, size)
			}
		}
	}
}

func BenchmarkWireCut(b *testing.B) {
	for _, v6 := range []bool{false, true} {
		for _, size := range []int{99, 32768} {
			b.Run(fmt.Sprintf("v6=%t/bytes=%d", v6, size), func(b *testing.B) {
				src, network := gsoSegment(v6, size)
				p := make([]byte, len(src))
				w := wire{emit: func([]byte) error { return nil }}
				b.ReportAllocs()
				b.SetBytes(int64(size))
				for b.Loop() {
					copy(p, src)
					w.cut(p, network, 1327)
				}
			})
		}
	}
}
