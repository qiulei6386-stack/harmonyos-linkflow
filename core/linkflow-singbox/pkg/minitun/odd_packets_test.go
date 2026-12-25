//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"

	box "linkflow.local/mini-box"
)

// askOver asks over TCP on a connection of its own, or on c.
func askOver(t *testing.T, c net.Conn, queries ...[]byte) [][]byte {
	t.Helper()
	_ = c.SetDeadline(time.Now().Add(3 * time.Second))
	var stream []byte
	for _, q := range queries {
		stream = append(binary.BigEndian.AppendUint16(stream, uint16(len(q))), q...)
	}
	if _, err := c.Write(stream); err != nil {
		t.Fatal(err)
	}
	var replies [][]byte
	for range queries {
		size := make([]byte, 2)
		if _, err := io.ReadFull(c, size); err != nil {
			t.Fatal(err)
		}
		reply := make([]byte, binary.BigEndian.Uint16(size))
		if _, err := io.ReadFull(c, reply); err != nil {
			t.Fatal(err)
		}
		replies = append(replies, reply)
	}
	return replies
}

// A reply with many addresses is longer than an application takes in a datagram. It has to hear that there are more, and
// gets them over TCP.
func TestLongAnswerComesOverTCP(t *testing.T) {
	long := func(q []byte) []byte {
		r := replyTo(q)
		for i := range 60 {
			r = append(r, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 203, 0, 113, byte(i))
		}
		r[7] = 60
		return r
	}
	p := newPhone(t, noDial(t), func(_ context.Context, q []byte) ([]byte, error) { return long(q), nil }, 0)
	q := lookupFor('a')
	c := p.datagrams(53)
	_ = c.SetDeadline(time.Now().Add(2 * time.Second))
	if _, err := c.Write(q); err != nil {
		t.Fatal(err)
	}
	b := make([]byte, 2000)
	n, err := c.Read(b)
	if err != nil {
		t.Fatal(err)
	}
	if n > 512 || b[2]&2 == 0 || b[7] == 0 || n != len(q)+16*int(b[7]) {
		t.Errorf("%d bytes, more to come=%t, %d answers", n, b[2]&2 != 0, b[7])
	}
	tcp, err := p.dial(53, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer tcp.Close()
	// Two on one connection, sent together, and one after them.
	second := lookupFor('b')
	for i, reply := range append(askOver(t, tcp, q, second), askOver(t, tcp, q)...) {
		if want := long([][]byte{q, second, q}[i]); !bytes.Equal(reply, want) {
			t.Errorf("reply %d: %d bytes, want %d", i, len(reply), len(want))
		}
	}
}

func noDial(t *testing.T) Dial {
	return func(context.Context, string, string) (net.Conn, error) {
		t.Error("unexpected dial")
		return nil, net.ErrClosed
	}
}

// A lookup over TCP that fails ends its connection, so that the application asks elsewhere or again.
func TestFailedLookupOverTCPIsToldAtOnce(t *testing.T) {
	p := newPhone(t, noDial(t), func(context.Context, []byte) ([]byte, error) { return nil, errors.New("no resolver") }, 0)
	c, err := p.dial(53, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(2 * time.Second))
	q := lookupFor('a')
	if _, err := c.Write(append([]byte{0, byte(len(q))}, q...)); err != nil {
		t.Fatal(err)
	}
	var timeout net.Error
	if _, err := c.Read(make([]byte, 1)); err == nil || errors.As(err, &timeout) && timeout.Timeout() {
		t.Errorf("the application hears %v", err)
	}
}

// pieces cuts a packet with a datagram the way a kernel does.
func pieces(packet []byte, size int) [][]byte {
	v6 := packet[0]>>4 == 6
	head := 20
	if v6 {
		head = 40
	}
	var out [][]byte
	for body, at := packet[head:], 0; at < len(body); at += size {
		end := min(at+size, len(body))
		var p []byte
		if v6 {
			p = append(bytes.Clone(packet[:head]), 17, 0, 0, 0, 0, 0, 0, 9)
			binary.BigEndian.PutUint16(p[42:], uint16(at))
			if end < len(body) {
				p[43] |= 1
			}
			p[6] = 44
			binary.BigEndian.PutUint16(p[4:], uint16(8+end-at))
		} else {
			p = bytes.Clone(packet[:head])
			h := header.IPv4(p)
			h.SetID(9)
			flags := uint8(header.IPv4FlagMoreFragments)
			if end == len(body) {
				flags = 0
			}
			h.SetFlagsFragmentOffset(flags, uint16(at))
			h.SetTotalLength(uint16(head + end - at))
			h.SetChecksum(0)
			h.SetChecksum(^h.CalculateChecksum())
		}
		out = append(out, append(p, body[at:end]...))
	}
	return out
}

// An application may send a datagram that is longer than any on the internet. It goes nowhere, and no part of it goes on by
// itself. The flow carries the next ones, also if this was the first.
func TestDatagramThatIsTooLongIsLostWhole(t *testing.T) {
	for _, named := range []bool{false, true} {
		arrived := make(chan int, 4)
		site := func() (net.Conn, error) {
			a, _ := net.Pipe()
			c := newSite(a)
			c.write = func(b []byte) (int, error) { arrived <- len(b); return len(b), nil }
			c.read = func([]byte) (int, error) { <-c.closed; return 0, net.ErrClosed }
			return c, nil
		}
		s, _ := fixture(t, func(context.Context, string, string) (net.Conn, error) { return site() }, nil)
		if named {
			s, _ = namedFixture(t, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) { return site() })
		}
		for _, size := range []int{20000, 200, 20000, 300} {
			for _, p := range pieces(datagram(false, 443, make([]byte, size)), 1200) {
				inject(t, s, p)
			}
		}
		for _, want := range []int{200, 300} {
			select {
			case got := <-arrived:
				if got != want {
					t.Errorf("named=%t: one of %d bytes arrived, want %d", named, got, want)
				}
			case <-time.After(3 * time.Second):
				t.Errorf("named=%t: the one of %d bytes has not arrived", named, want)
			}
		}
	}
}

// A datagram longer than a packet comes in pieces, from which it is put together, and goes back in pieces.
func TestLongDatagramComesThroughInPieces(t *testing.T) {
	payload := []byte(strings.Repeat("0123456789", 300))
	for _, v6 := range []bool{false, true} {
		arrived := make(chan []byte, 4)
		s, _ := fixture(t, func(context.Context, string, string) (net.Conn, error) {
			a, _ := net.Pipe()
			c := newSite(a)
			c.write = func(b []byte) (int, error) { arrived <- bytes.Clone(b); return len(b), nil }
			c.read = func([]byte) (int, error) { <-c.closed; return 0, net.ErrClosed }
			return c, nil
		}, nil)
		broken := datagram(v6, 443, payload)
		broken[len(broken)-1]++
		for _, whole := range [][]byte{broken, datagram(v6, 443, payload)} {
			for _, p := range pieces(whole, 1200) {
				inject(t, s, p)
			}
			clear(whole)
		}
		select {
		case got := <-arrived:
			if !bytes.Equal(got, payload) {
				t.Errorf("v6=%t: %d bytes arrived, not the ones that were sent", v6, len(got))
			}
		case <-time.After(2 * time.Second):
			t.Errorf("v6=%t: nothing arrived", v6)
		}
		if len(arrived) != 0 {
			t.Errorf("v6=%t: the broken one went on too", v6)
		}
	}
	// There and back, between two kernels.
	p := newPhone(t, echoes(t), nil, 0)
	c := p.datagrams(443)
	_ = c.SetDeadline(time.Now().Add(2 * time.Second))
	if _, err := c.Write(payload); err != nil {
		t.Fatal(err)
	}
	b := make([]byte, 5000)
	if n, err := c.Read(b); err != nil || !bytes.Equal(b[:n], payload) {
		t.Errorf("%d bytes came back, %v", n, err)
	}
	// Pieces of anything else stay outside.
	s, _ := fixture(t, nil, nil)
	for _, p := range pieces(segment(443, 1, 0, header.TCPFlagSyn, strings.Repeat("x", 2000)), 1200) {
		if err := s.Inject(p); err != ErrPacket {
			t.Errorf("a piece of a stream: %v", err)
		}
	}
}

// The system may give the TUN another size than it was asked for. Its kernel then sends longer packets than those that go
// back.
func TestLongerPacketThanConfigured(t *testing.T) {
	asked := make(chan int, 1)
	s, out := fixture(t, nil, func(_ context.Context, q []byte) ([]byte, error) {
		asked <- len(q)
		return replyTo(lookupFor('a')), nil
	})
	q := append(lookupFor('a'), make([]byte, 1600)...)
	inject(t, s, datagram(false, 53, q))
	select {
	case n := <-asked:
		if n != len(q) {
			t.Errorf("%d bytes of %d", n, len(q))
		}
	case <-time.After(time.Second):
		t.Fatal("the packet was not taken")
	}
	receive(t, out)
}

// A download leaves the stack in pieces of many packets, and the wire makes the packets. Each has to be a valid one that
// fits, none may be much too short, and what is lost has to come again.
func TestDownloadIsCutIntoPackets(t *testing.T) {
	const size = 3 << 20
	content := func(b []byte, at int) {
		for i := range b {
			b[i] = byte((at + i) ^ (at+i)>>8 ^ (at+i)>>16)
		}
	}
	for _, tc := range []struct {
		name  string
		v6    bool
		chunk int // that the node gives at a time
		every int32
	}{
		{"IPv4", false, 16 << 10, 0},
		{"IPv6", true, 16 << 10, 0},
		{"large pieces", false, 32 << 10, 0},
		{"small pieces", false, 700, 0},
		{"some are lost", false, 16 << 10, 150},
		{"some are lost, IPv6", true, 32 << 10, 150},
	} {
		t.Run(tc.name, func(t *testing.T) {
			p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
				a, _ := net.Pipe()
				s, sent := newSite(a), 0
				s.read = func(b []byte) (int, error) {
					if sent == size {
						return 0, io.EOF
					}
					n := min(len(b), tc.chunk, size-sent)
					content(b[:n], sent)
					sent += n
					return n, nil
				}
				return s, nil
			}, nil, 0)
			var packets, bad, lost atomic.Int32
			watch := func(b []byte) {
				packets.Add(1)
				if validate(b) == 0 || len(b) > phoneMTU {
					bad.Add(1)
				}
			}
			p.watch.Store(&watch)
			p.lose = func(b []byte) bool {
				if tc.every == 0 || len(b) < 1000 || packets.Load()%tc.every != 0 {
					return false
				}
				lost.Add(1)
				return true
			}
			site, number := tcpip.FullAddress{Addr: siteAddr, Port: 443}, ipv4.ProtocolNumber
			if tc.v6 {
				site.Addr, number = siteAddr6, ipv6.ProtocolNumber
			}
			c, err := gonet.DialTCP(p.ns, site, number)
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(20 * time.Second))
			began := time.Now()
			got, err := io.ReadAll(c)
			if err != nil {
				t.Fatal(err)
			}
			want := make([]byte, size)
			content(want, 0)
			if !bytes.Equal(got, want) {
				t.Errorf("%d bytes arrived, and not the ones that were sent", len(got))
			}
			if n := bad.Load(); n != 0 {
				t.Errorf("%d of %d packets are not valid", n, packets.Load())
			}
			t.Logf("%d packets, %d lost, %v", packets.Load(), lost.Load(), time.Since(began).Round(time.Millisecond))
			if limit := int32(size/min(tc.chunk, 1300)*5/4 + 20); tc.every == 0 && packets.Load() > limit {
				t.Errorf("%d packets, want at most %d", packets.Load(), limit)
			}
			if tc.every != 0 && lost.Load() < 5 {
				t.Errorf("only %d packets were lost", lost.Load())
			}
		})
	}
}

// Datagrams from the node come whole and in order, whatever their length: also the empty one, the longest that fits into a
// packet, and those that do not.
//
// One that is longer than any on the internet is lost, as sing-box would lose it. The next ones come through all the same.
func TestDatagramsOfEveryLengthComeThrough(t *testing.T) {
	const longest = 16<<10 - 1
	for _, tc := range []struct {
		name  string
		v6    bool
		sizes []int
	}{
		{"IPv4", false, []int{0, 1, 2, 1199, 1200, 1371, 1372, 1373, 4000, longest, longest + 1, 60000, 3}},
		{"IPv6", true, []int{0, 1, 2, 1199, 1200, 1351, 1352, 1353, 4000, longest, longest + 1, 60000, 3}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			datagram := func(i int) []byte {
				b := make([]byte, tc.sizes[i])
				for at := range b {
					b[at] = byte(at*7 + at>>8 + i)
				}
				return b
			}
			p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
				a, _ := net.Pipe()
				s, next := newSite(a), 0
				asked := make(chan struct{}, 1)
				s.write = func(b []byte) (int, error) { asked <- struct{}{}; return len(b), nil }
				s.read = func(b []byte) (int, error) {
					if next == 0 {
						<-asked
					}
					if next == len(tc.sizes) {
						<-s.closed
						return 0, net.ErrClosed
					}
					next++
					return copy(b, datagram(next-1)), nil
				}
				return s, nil
			}, nil, 0)
			var bad, whole atomic.Int32
			watch := func(b []byte) {
				if len(b) > phoneMTU {
					bad.Add(1)
				}
				if validate(b) != 0 {
					whole.Add(1)
				}
			}
			p.watch.Store(&watch)
			site, number := &tcpip.FullAddress{Addr: siteAddr, Port: 443}, ipv4.ProtocolNumber
			if tc.v6 {
				site.Addr, number = siteAddr6, ipv6.ProtocolNumber
			}
			c, err := gonet.DialUDP(p.ns, nil, site, number)
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(5 * time.Second))
			if _, err := c.Write([]byte("hello")); err != nil {
				t.Fatal(err)
			}
			fit := int32(0)
			for i, b := 0, make([]byte, 65535); i < len(tc.sizes); i++ {
				if tc.sizes[i] > longest {
					continue
				}
				n, from, err := c.ReadFrom(b)
				if err != nil {
					t.Fatalf("datagram %d of %d bytes: %v", i, tc.sizes[i], err)
				}
				if !bytes.Equal(b[:n], datagram(i)) {
					t.Errorf("datagram %d has %d bytes, want the %d that were sent", i, n, tc.sizes[i])
				}
				if got := from.(*net.UDPAddr).AddrPort(); got != addrPort(site.Addr, 443) {
					t.Errorf("it comes from %v", got)
				}
				if tc.sizes[i] <= phoneMTU-28 && !tc.v6 || tc.sizes[i] <= phoneMTU-48 {
					fit++
				}
			}
			if bad.Load() != 0 || whole.Load() != fit {
				t.Errorf("%d packets are too long, and %d datagrams came in one, want %d", bad.Load(), whole.Load(), fit)
			}
		})
	}
}

// What a rule keeps back will be kept back the next time too. The application hears of it at once and takes another way,
// as a browser does with TCP, and does not wait for an answer. A node that cannot be reached is another matter.
func TestRefusedDatagramsAreToldAtOnce(t *testing.T) {
	for _, tc := range []struct {
		name string
		err  error
		told bool
	}{
		{"a rule", box.ErrBlocked, true},
		{"a failure", box.ErrOutbound, false},
	} {
		for _, v6 := range []bool{false, true} {
			p := newPhone(t, func(context.Context, string, string) (net.Conn, error) { return nil, tc.err }, nil, 0)
			site, number := tcpip.FullAddress{Addr: siteAddr, Port: 443}, ipv4.ProtocolNumber
			if v6 {
				site.Addr, number = siteAddr6, ipv6.ProtocolNumber
			}
			c, err := gonet.DialUDP(p.ns, nil, &site, number)
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			if _, err = c.Write([]byte("hello")); err != nil {
				t.Fatal(err)
			}
			told, limit := false, 200*time.Millisecond
			if tc.told {
				limit = 5 * time.Second // for a busy machine; it normally takes no time at all
			}
			for began := time.Now(); !told && time.Since(began) < limit; {
				// A read of this socket that waits is not woken by an error; the next one gets it.
				_ = c.SetReadDeadline(time.Now().Add(5 * time.Millisecond))
				_, err = c.Read(make([]byte, 10))
				told = err != nil && strings.Contains(err.Error(), "refused")
			}
			if told != tc.told {
				t.Errorf("%s, v6=%t: the application hears %v", tc.name, v6, err)
			}
		}
	}
}
