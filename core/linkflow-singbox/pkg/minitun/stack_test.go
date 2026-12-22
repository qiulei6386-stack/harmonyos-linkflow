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
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

// Construct synthetic packets for a client. No host sockets or system routes.
func packet(v6 bool, protocol tcpip.TransportProtocolNumber, body []byte) []byte {
	var src, dst tcpip.Address
	var h []byte
	if v6 {
		src = tcpip.AddrFrom16([16]byte{0x20, 1, 0xd, 0xb8, 15: 1})
		dst = tcpip.AddrFrom16([16]byte{0x20, 1, 0xd, 0xb8, 15: 2})
		h = make([]byte, 40)
		h[0], h[6], h[7] = 0x60, byte(protocol), 64
		binary.BigEndian.PutUint16(h[4:], uint16(len(body)))
		copy(h[8:], src.AsSlice())
		copy(h[24:], dst.AsSlice())
	} else {
		src = tcpip.AddrFrom4([4]byte{192, 0, 2, 1})
		dst = tcpip.AddrFrom4([4]byte{192, 0, 2, 2})
		h = make([]byte, 20)
		h[0], h[8], h[9] = 0x45, 64, byte(protocol)
		binary.BigEndian.PutUint16(h[2:], uint16(len(body)+20))
		copy(h[12:], src.AsSlice())
		copy(h[16:], dst.AsSlice())
		binary.BigEndian.PutUint16(h[10:], ^checksum.Checksum(h, 0))
	}
	sum := ^checksum.Checksum(body, header.PseudoHeaderChecksum(protocol, src, dst, uint16(len(body))))
	if protocol == header.TCPProtocolNumber {
		header.TCP(body).SetChecksum(sum)
	} else {
		if sum == 0 {
			sum = 0xffff
		}
		header.UDP(body).SetChecksum(sum)
	}
	return append(h, body...)
}
func datagram(v6 bool, port uint16, payload []byte) []byte {
	u := header.UDP(make([]byte, 8+len(payload)))
	u.Encode(&header.UDPFields{SrcPort: 42000, DstPort: port, Length: uint16(len(u))})
	copy(u[8:], payload)
	return packet(v6, header.UDPProtocolNumber, u)
}
func segment(port uint16, seq, ack uint32, flags header.TCPFlags, payload string) []byte {
	h := header.TCP(make([]byte, 20+len(payload)))
	h.Encode(&header.TCPFields{SrcPort: 42000, DstPort: port, DataOffset: 20, SeqNum: seq, AckNum: ack, Flags: flags, WindowSize: 32768})
	copy(h[20:], payload)
	return packet(false, header.TCPProtocolNumber, h)
}

func fixture(t *testing.T, dial Dial, dns DNS) (*Stack, chan []byte) {
	t.Helper()
	if dial == nil {
		dial = func(context.Context, string, string) (net.Conn, error) {
			t.Error("unexpected dial")
			return nil, net.ErrClosed
		}
	}
	if dns == nil {
		dns = func(context.Context, []byte) ([]byte, error) { t.Error("unexpected DNS"); return nil, net.ErrClosed }
	}
	replies := make(chan []byte, 64)
	s, err := New(1500, dial, dns, func(p []byte) error {
		select {
		case replies <- bytes.Clone(p):
			return nil
		default:
			return errors.New("full test queue")
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := s.Close(); err != nil {
			t.Error(err)
		}
	})
	return s, replies
}
func inject(t *testing.T, s *Stack, p []byte) {
	t.Helper()
	if err := s.Inject(p); err != nil {
		t.Fatal(err)
	}
	clear(p)
}
func receive(t *testing.T, replies chan []byte) []byte {
	t.Helper()
	select {
	case p := <-replies:
		if validate(p) == 0 {
			t.Fatalf("invalid output %x", p)
		}
		return p
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for packet")
		return nil
	}
}

func TestDNS(t *testing.T) {
	query := []byte{0xab, 0xcd, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, 1, 0, 1}
	answer := bytes.Clone(query)
	answer[2], answer[3] = 0x81, 0x80
	s, out := fixture(t, nil, func(_ context.Context, q []byte) ([]byte, error) {
		if !bytes.Equal(q, query) {
			t.Errorf("query mismatch %x", q)
		}
		return answer, nil
	})
	for _, v6 := range []bool{false, true, false, true} {
		inject(t, s, datagram(v6, 53, query))
		p := receive(t, out)
		offset := 20
		if v6 {
			offset = 40
		}
		u := header.UDP(p[offset:])
		if u.SourcePort() != 53 || u.DestinationPort() != 42000 || !bytes.Equal(u.Payload(), answer) {
			t.Fatalf("wrong DNS reply %x", p)
		}
	}
}

func TestUDP(t *testing.T) {
	local, server := net.Pipe()
	defer server.Close()
	server.SetDeadline(time.Now().Add(3 * time.Second))
	var dials atomic.Int32
	s, out := fixture(t, func(_ context.Context, network, address string) (net.Conn, error) {
		dials.Add(1)
		if network != "udp" || address != "[2001:db8::2]:443" {
			t.Errorf("wrong peer %s %s", network, address)
		}
		return local, nil
	}, nil)
	for _, data := range []string{"first", "next datagram"} {
		inject(t, s, datagram(true, 443, []byte(data)))
		b := make([]byte, 100)
		n, err := server.Read(b)
		if err != nil || string(b[:n]) != data {
			t.Fatalf("read %q, %v", b[:n], err)
		}
		if _, err := server.Write([]byte("reply")); err != nil {
			t.Fatal(err)
		}
		h := header.UDP(receive(t, out)[40:])
		if string(h.Payload()) != "reply" || h.SourcePort() != 443 || h.DestinationPort() != 42000 {
			t.Fatalf("unexpected datagram %x", h)
		}
	}
	if dials.Load() != 1 {
		t.Fatal("UDP flow was not reused")
	}
}

func TestTCP(t *testing.T) {
	local, server := net.Pipe()
	defer server.Close()
	server.SetDeadline(time.Now().Add(3 * time.Second))
	s, out := fixture(t, func(_ context.Context, network, address string) (net.Conn, error) {
		if network != "tcp" || address != "192.0.2.2:8443" {
			t.Errorf("wrong peer %s %s", network, address)
		}
		return local, nil
	}, nil)
	inject(t, s, segment(8443, 100, 0, header.TCPFlagSyn, ""))
	synack := header.TCP(receive(t, out)[20:])
	if !synack.Flags().Contains(header.TCPFlagSyn|header.TCPFlagAck) || synack.AckNumber() != 101 {
		t.Fatalf("invalid TCP SYN-ACK %x", synack)
	}
	ack := synack.SequenceNumber() + 1
	inject(t, s, segment(8443, 101, ack, header.TCPFlagAck, ""))
	inject(t, s, segment(8443, 101, ack, header.TCPFlagAck|header.TCPFlagPsh, "hello"))
	b := make([]byte, 5)
	if _, err := io.ReadFull(server, b); err != nil || string(b) != "hello" {
		t.Fatalf("got %q, %v", b, err)
	}
	if _, err := server.Write([]byte("world")); err != nil {
		t.Fatal(err)
	}
	for {
		h := header.TCP(receive(t, out)[20:])
		if len(h.Payload()) == 0 {
			continue
		}
		if string(h.Payload()) != "world" || h.AckNumber() != 106 {
			t.Fatalf("unexpected TCP reply %x", h)
		}
		inject(t, s, segment(8443, 106, h.SequenceNumber()+5, header.TCPFlagAck, ""))
		break
	}
}

func TestRefuseTCPDNSAndClosePendingHandshake(t *testing.T) {
	s, out := fixture(t, nil, nil)
	inject(t, s, segment(53, 10, 0, header.TCPFlagSyn, ""))
	if !header.TCP(receive(t, out)[20:]).Flags().Contains(header.TCPFlagRst) {
		t.Fatal("TCP 53 not reset")
	}
	inject(t, s, segment(80, 10, 0, header.TCPFlagSyn, ""))
	receive(t, out)
	closeDone := make(chan struct{})
	go func() { s.Close(); close(closeDone) }()
	select {
	case <-closeDone:
	case <-time.After(time.Second):
		t.Fatal("close stalled on handshake")
	}
	if err := s.Inject(nil); !errors.Is(err, net.ErrClosed) {
		t.Fatalf("inject after close: %v", err)
	}
}

func TestInvalidPacket(t *testing.T) {
	s, _ := fixture(t, nil, nil)
	p := datagram(true, 53, []byte("query"))
	for i := 0; i < len(p); i++ {
		if err := s.Inject(p[:i]); err != ErrPacket {
			t.Fatalf("accepted truncation at %d", i)
		}
	}
	clear(p[46:48])
	v4 := datagram(false, 53, []byte("dns"))
	v4[10] ^= 1
	tcp := segment(443, 10, 0, header.TCPFlagSyn, "")
	tcp[36] ^= 1
	for _, bad := range [][]byte{p, v4, tcp, {0x70}, make([]byte, 1501)} {
		if err := s.Inject(bad); err != ErrPacket {
			t.Fatal("accepted invalid input")
		}
	}
}

func TestClosePendingDNS(t *testing.T) {
	started := make(chan struct{})
	s, _ := fixture(t, nil, func(ctx context.Context, q []byte) ([]byte, error) {
		close(started)
		<-ctx.Done()
		return nil, ctx.Err()
	})
	inject(t, s, datagram(false, 53, []byte("query")))
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("DNS not called")
	}
	var group sync.WaitGroup
	for range 5 {
		group.Go(func() {
			if err := s.Close(); err != nil {
				t.Error(err)
			}
		})
	}
	group.Wait()
	if s.active != 0 {
		t.Fatal("flows remain after Close")
	}
}

func TestFlowLimitAndPendingDialShutdown(t *testing.T) {
	var dials atomic.Int32
	s, _ := fixture(t, func(ctx context.Context, network, address string) (net.Conn, error) {
		dials.Add(1)
		<-ctx.Done()
		return nil, ctx.Err()
	}, nil)
	for i := 0; i < flowLimit+2; i++ {
		inject(t, s, datagram(false, uint16(20000+i), []byte{1}))
	}
	s.admission.Lock()
	count := s.active
	s.admission.Unlock()
	if count != flowLimit {
		t.Fatalf("expected %d active flows, got %d", flowLimit, count)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	if s.active != 0 || dials.Load() > flowLimit {
		t.Errorf("active %d, dials %d", s.active, dials.Load())
	}
}

func TestOutputError(t *testing.T) {
	failure := errors.New("synthetic TUN write failure")
	dial := func(context.Context, string, string) (net.Conn, error) {
		t.Error("unexpected dial")
		return nil, net.ErrClosed
	}
	dns := func(context.Context, []byte) ([]byte, error) { return []byte("reply"), nil }
	emit := func([]byte) error { return failure }
	if _, err := New(0, dial, dns, emit); err == nil {
		t.Fatal("invalid MTU accepted")
	}
	s, err := New(1500, dial, dns, emit)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	inject(t, s, datagram(false, 53, []byte("query")))
	select {
	case <-s.ctx.Done():
	case <-time.After(time.Second):
		t.Fatal("output failure did not stop the stack")
	}
	if err := s.Inject(nil); !errors.Is(err, failure) {
		t.Fatalf("missing emit error: %v", err)
	}
	if err := s.Close(); !errors.Is(err, failure) {
		t.Fatalf("missing close error: %v", err)
	}
}

type namedDial struct {
	network string
	dst     netip.AddrPort
	name    string
}

func namedFixture(t *testing.T, flow FlowDial) (*Stack, chan []byte) {
	t.Helper()
	replies := make(chan []byte, 64)
	dns := func(context.Context, []byte) ([]byte, error) { t.Error("unexpected DNS"); return nil, net.ErrClosed }
	s, err := NewNamed(1500, flow, dns, func(p []byte) error {
		select {
		case replies <- bytes.Clone(p):
			return nil
		default:
			return errors.New("full test queue")
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := s.Close(); err != nil {
			t.Error(err)
		}
	})
	return s, replies
}

func recordingFlow(local net.Conn, dials chan namedDial) FlowDial {
	return func(_ context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error) {
		dials <- namedDial{network, dst, name}
		return local, nil
	}
}

// openStream completes a client handshake to port; it returns the client's next sequence number and
// the acknowledgment of the server's.
func openStream(t *testing.T, s *Stack, out chan []byte, port uint16) (uint32, uint32) {
	t.Helper()
	inject(t, s, segment(port, 100, 0, header.TCPFlagSyn, ""))
	synack := header.TCP(receive(t, out)[20:])
	if !synack.Flags().Contains(header.TCPFlagSyn | header.TCPFlagAck) {
		t.Fatalf("invalid TCP SYN-ACK %x", synack)
	}
	ack := synack.SequenceNumber() + 1
	inject(t, s, segment(port, 101, ack, header.TCPFlagAck, ""))
	return 101, ack
}

func TestNamedStreamIsDialedByItsRequestName(t *testing.T) {
	local, server := net.Pipe()
	defer server.Close()
	server.SetDeadline(time.Now().Add(5 * time.Second))
	dials := make(chan namedDial, 4)
	s, out := namedFixture(t, recordingFlow(local, dials))
	seq, ack := openStream(t, s, out, 8443)
	request := "GET /feed HTTP/1.1\r\nHost: www.youtube.com\r\n\r\n"
	// The name is complete only in the second segment.
	inject(t, s, segment(8443, seq, ack, header.TCPFlagAck|header.TCPFlagPsh, request[:20]))
	inject(t, s, segment(8443, seq+20, ack, header.TCPFlagAck|header.TCPFlagPsh, request[20:]))
	select {
	case d := <-dials:
		if d.network != "tcp" || d.dst != netip.MustParseAddrPort("192.0.2.2:8443") || d.name != "www.youtube.com" {
			t.Fatalf("dialed %+v", d)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the stream was never dialed")
	}
	b := make([]byte, len(request))
	if _, err := io.ReadFull(server, b); err != nil || string(b) != request {
		t.Fatalf("replayed %q, %v", b, err)
	}
}

func TestNamedSilentStreamIsDialedWithoutAName(t *testing.T) {
	local, server := net.Pipe()
	defer server.Close()
	server.SetDeadline(time.Now().Add(5 * time.Second))
	dials := make(chan namedDial, 4)
	s, out := namedFixture(t, recordingFlow(local, dials))
	start := time.Now()
	openStream(t, s, out, 2525)
	select {
	case d := <-dials:
		if d.name != "" || d.dst != netip.MustParseAddrPort("192.0.2.2:2525") {
			t.Fatalf("dialed %+v", d)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("a silent stream was never dialed")
	}
	if waited := time.Since(start); waited < sniffWait/2 {
		t.Fatalf("dialed after %v, before the client had a chance to speak", waited)
	}
	// The server speaks first and reaches the client.
	if _, err := server.Write([]byte("220 ready\r\n")); err != nil {
		t.Fatal(err)
	}
	for {
		h := header.TCP(receive(t, out)[20:])
		if len(h.Payload()) == 0 {
			continue
		}
		if string(h.Payload()) != "220 ready\r\n" || h.AckNumber() != 101 {
			t.Fatalf("unexpected TCP reply %x", h)
		}
		break
	}
}

func TestNamedOpaqueDatagramHasNoName(t *testing.T) {
	dns := func(context.Context, []byte) ([]byte, error) { return nil, net.ErrClosed }
	if _, err := NewNamed(1500, nil, dns, func([]byte) error { return nil }); err == nil {
		t.Fatal("accepted a named stack without a dialer")
	}
	local, server := net.Pipe()
	defer server.Close()
	server.SetDeadline(time.Now().Add(3 * time.Second))
	dials := make(chan namedDial, 4)
	s, _ := namedFixture(t, recordingFlow(local, dials))
	inject(t, s, datagram(false, 443, []byte("quic initial")))
	select {
	case d := <-dials:
		if d.network != "udp" || d.name != "" || d.dst != netip.MustParseAddrPort("192.0.2.2:443") {
			t.Fatalf("dialed %+v", d)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no dial")
	}
	b := make([]byte, 64)
	if n, err := server.Read(b); err != nil || string(b[:n]) != "quic initial" {
		t.Fatalf("read %q, %v", b[:n], err)
	}
}
