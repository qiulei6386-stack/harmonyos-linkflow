//go:build singbox

// Package minitun terminates TCP and UDP from a raw IP TUN in gVisor.
// The caller owns the descriptor, socket protection, policy and DNS transport.
package minitun

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/tcp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/udp"
)

const (
	nic = 1
	// flowLimit is how many connections there can be at once, and how many lookups under way.
	flowLimit = 1024
	// datagramLimit is the same for datagram flows. Nobody tells the end of one, so an application with many peers leaves
	// all of them behind for datagramIdle. None of the three takes the places of another.
	datagramLimit = 512
	// What a connection keeps in each direction for a side that does not take it: at first, and at most. The applications
	// are on this device, a fraction of a millisecond away, so no more than this is ever on its way to them.
	bufferStart = 32 << 10
	bufferLimit = 128 << 10
)

type Dial func(context.Context, string, string) (net.Conn, error)
type DNS func(context.Context, []byte) ([]byte, error)

// FlowDial dials one flow to its literal destination; name is what the flow's first client bytes
// named ("" for silent streams and for flows that named nothing usable).
type FlowDial func(ctx context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error)

// ErrPacket means the caller should drop one malformed or unsupported packet.
var ErrPacket = errors.New("minitun: invalid or unsupported IP packet")

type Stack struct {
	spare     atomic.Pointer[streamScratch] // one cleared buffer, never a prefix grown for a large request
	ns        *stack.Stack
	wire      *wire
	ctx       context.Context
	cancel    context.CancelFunc
	dial      Dial
	flow      FlowDial // set by NewNamed and NewRouted: flows are sniffed for their name first
	outer     FlowDial
	recall    *Recall
	dns       DNS
	failed    func(Lookup, error)
	mtu       int
	ingress   sync.Mutex
	admission sync.Mutex
	outputErr error
	active    int // connections
	flows     int // of datagrams
	lookups   int
	workers   sync.WaitGroup
	once      sync.Once
}

// New starts a dual-stack endpoint. dial and dns must honor cancellation.
// emit runs serially and borrows the packet for the duration of the call.
// It must return promptly and must not call the stack: whoever has a packet
// to send calls it, whatever else that one holds.
func New(mtu int, dial Dial, dns DNS, emit func([]byte) error) (*Stack, error) {
	return newStack(mtu, dial, Routes{}, dns, emit)
}

// NewNamed is New for an engine that routes by the request's own name. Each TCP stream's first
// client bytes are read for a TLS server_name or HTTP Host, then replayed unchanged.
// A silent stream waits sniffWait. A fragmented prefix gets up to prefixLimit
// from the first read. Silent streams are dialed without a name. The first datagrams
// of a UDP flow are read for a QUIC server_name; anything else goes on at once.
func NewNamed(mtu int, flow FlowDial, dns DNS, emit func([]byte) error) (*Stack, error) {
	return NewRouted(mtu, Routes{Flow: flow}, dns, emit)
}

// Routes is how a stack that reads names dials its flows.
type Routes struct {
	Flow FlowDial
	// Outer dials a request whose visible name may stand for another one (encrypted_client_hello). Without it
	// such a request is dialed as one without a name.
	Outer FlowDial
	// Recall carries the names of QUIC connections over to the stack of the next network.
	Recall *Recall
}

// NewRouted is NewNamed with everything an engine can offer.
func NewRouted(mtu int, routes Routes, dns DNS, emit func([]byte) error) (*Stack, error) {
	flow := routes.Flow
	if flow == nil {
		return nil, errors.New("minitun: invalid MTU or callback")
	}
	dial := func(ctx context.Context, network, address string) (net.Conn, error) {
		dst, err := netip.ParseAddrPort(address)
		if err != nil {
			return nil, err
		}
		return flow(ctx, network, dst, "")
	}
	return newStack(mtu, dial, routes, dns, emit)
}

func newStack(mtu int, dial Dial, routes Routes, dns DNS, emit func([]byte) error) (*Stack, error) {
	if mtu < 1280 || mtu > 65535 || dial == nil || dns == nil || emit == nil {
		return nil, errors.New("minitun: invalid MTU or callback")
	}
	ctx, cancel := context.WithCancel(context.Background())
	s := &Stack{mtu: mtu, ctx: ctx, cancel: cancel, dial: dial, flow: routes.Flow, outer: routes.Outer, recall: routes.Recall, dns: dns}
	s.wire = &wire{mtu: uint32(mtu), emit: emit, broken: s.fail}
	s.ns = stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	tcpForwarder := tcp.NewForwarder(s.ns, bufferStart, flowLimit, s.acceptTCP)
	s.ns.SetTransportProtocolHandler(tcp.ProtocolNumber, tcpForwarder.HandlePacket)
	s.ns.SetTransportProtocolHandler(udp.ProtocolNumber, s.acceptUDP)
	for _, configure := range []func() tcpip.Error{
		func() tcpip.Error { return s.ns.CreateNIC(nic, s.wire) },
		func() tcpip.Error { return s.ns.SetPromiscuousMode(nic, true) },
		func() tcpip.Error { return s.ns.SetSpoofing(nic, true) },
		s.option(&tcpip.TCPReceiveBufferSizeRangeOption{Min: tcp.MinBufferSize, Default: bufferStart, Max: bufferLimit}),
		s.option(&tcpip.TCPSendBufferSizeRangeOption{Min: tcp.MinBufferSize, Default: bufferStart, Max: bufferLimit}),
		// No packet of a TUN comes late, so a connection that is over need not be remembered for a minute. An application
		// that uses its port again in that time would get no answer.
		s.option(new(tcpip.TCPTimeWaitTimeoutOption)),
		s.option(new(tcpip.TCPLingerTimeoutOption)),
		// Nor does one get lost, or nearly none, and the kernel acknowledges at once. So nobody looks right after each burst
		// of a download whether its last packet is missing, which would wake the phone once more each time. One that is
		// missing is sent again after 200 ms.
		s.option(new(tcpip.TCPRecovery)),
	} {
		if err := configure(); err != nil {
			s.Close()
			return nil, fmt.Errorf("minitun: NIC setup: %s", err)
		}
	}
	s.ns.SetRouteTable([]tcpip.Route{
		{Destination: header.IPv4EmptySubnet, NIC: nic},
		{Destination: header.IPv6EmptySubnet, NIC: nic},
	})
	return s, nil
}

func (s *Stack) option(option tcpip.SettableTransportProtocolOption) func() tcpip.Error {
	return func() tcpip.Error { return s.ns.SetTransportProtocolOption(tcp.ProtocolNumber, option) }
}

// fail ends the stack after a packet could not be written.
func (s *Stack) fail(err error) {
	s.admission.Lock()
	defer s.admission.Unlock()
	if s.ctx.Err() == nil {
		s.outputErr = fmt.Errorf("minitun: output: %w", err)
		s.cancel()
	}
}

// Inject copies a single complete IP packet. Its backing buffer can be reused
// immediately on return. An asynchronous emit failure is surfaced here.
// The MTU is for what goes to the applications. What comes from them has the
// length that the kernel gives it.
func (s *Stack) Inject(packet []byte) error {
	s.ingress.Lock()
	defer s.ingress.Unlock()
	if s.ctx.Err() != nil {
		s.admission.Lock()
		defer s.admission.Unlock()
		if s.outputErr != nil {
			return s.outputErr
		}
		return net.ErrClosed
	}
	proto, whole := parse(packet)
	if proto == 0 {
		return ErrPacket
	}
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(packet)})
	defer pkt.DecRef()
	s.wire.deliver(proto, pkt, whole)
	return nil
}

func validIP(ip tcpip.Address) bool {
	if ip.Len() == 4 {
		a := ip.As4()
		return a[0] != 0 && a[0] < 224
	}
	return header.IsV6UnicastAddress(ip) && !header.IsV4MappedAddress(ip)
}

// validate reports what a packet with a complete TCP segment or UDP datagram is, or 0.
func validate(packet []byte) tcpip.NetworkProtocolNumber {
	if network, whole := parse(packet); whole {
		return network
	}
	return 0
}

// Only IP carrying a complete TCP segment or UDP datagram is admitted, or a
// piece of a datagram that is longer than a packet (whole is false then: the
// stack checks the sum when it has all of them). Check the checksum before any
// forwarder can open a real socket.
func parse(packet []byte) (_ tcpip.NetworkProtocolNumber, whole bool) {
	if len(packet) == 0 {
		return 0, false
	}
	var network tcpip.NetworkProtocolNumber
	var transport tcpip.TransportProtocolNumber
	var from, to tcpip.Address
	var body []byte
	whole = true
	switch packet[0] >> 4 {
	case 4:
		h := header.IPv4(packet)
		if !h.IsValid(len(packet)) || int(h.TotalLength()) != len(packet) ||
			h.HeaderLength() != header.IPv4MinimumSize || h.TTL() == 0 ||
			h.Flags()&^(header.IPv4FlagDontFragment|header.IPv4FlagMoreFragments) != 0 || !h.IsChecksumValid() {
			return 0, false
		}
		network, transport = ipv4.ProtocolNumber, h.TransportProtocol()
		from, to = h.SourceAddress(), h.DestinationAddress()
		body = packet[header.IPv4MinimumSize:]
		whole = !h.More() && h.FragmentOffset() == 0
	case 6:
		h := header.IPv6(packet)
		if !h.IsValid(len(packet)) || int(h.PayloadLength())+header.IPv6MinimumSize != len(packet) || h.HopLimit() == 0 {
			return 0, false
		}
		network, transport = ipv6.ProtocolNumber, h.TransportProtocol()
		from, to = h.SourceAddress(), h.DestinationAddress()
		body = packet[header.IPv6MinimumSize:]
		if transport == header.IPv6FragmentHeader && len(body) > header.IPv6FragmentHeaderSize {
			transport, whole = tcpip.TransportProtocolNumber(body[0]), false
		}
	default:
		return 0, false
	}
	if !validIP(from) || !validIP(to) {
		return 0, false
	}
	switch {
	case !whole && transport == udp.ProtocolNumber:
		return network, false
	case !whole:
		return 0, false
	case transport == udp.ProtocolNumber:
		h := header.UDP(body)
		if len(h) < header.UDPMinimumSize || int(h.Length()) != len(body) || h.SourcePort() == 0 || h.DestinationPort() == 0 {
			return 0, false
		}
		if h.Checksum() == 0 && network == ipv4.ProtocolNumber {
			return network, true
		}
		if h.Checksum() == 0 {
			return 0, false
		}
	case transport == tcp.ProtocolNumber:
		h := header.TCP(body)
		if len(h) < header.TCPMinimumSize || int(h.DataOffset()) > len(h) || h.DataOffset() < header.TCPMinimumSize ||
			h.SourcePort() == 0 || h.DestinationPort() == 0 {
			return 0, false
		}
	default:
		return 0, false
	}
	sum := header.PseudoHeaderChecksum(transport, from, to, uint16(len(body)))
	if checksum.Checksum(body, sum) != 0xffff {
		return 0, false
	}
	return network, true
}

func (s *Stack) acquire() bool { return s.enter(&s.active, flowLimit) }
func (s *Stack) release()      { s.leave(&s.active) }

func (s *Stack) enter(count *int, limit int) bool {
	s.admission.Lock()
	defer s.admission.Unlock()
	if s.ctx.Err() != nil || *count >= limit {
		return false
	}
	*count++
	s.workers.Add(1)
	return true
}

func (s *Stack) leave(count *int) {
	s.admission.Lock()
	*count--
	s.admission.Unlock()
	s.workers.Done()
}

// Reset takes in nothing any more and tells the applications at once that their connections are gone. One that waits for a
// message would not find out by itself. It waits for no flow; Close does, and has to be called all the same.
func (s *Stack) Reset() {
	s.ingress.Lock()
	s.admission.Lock()
	s.cancel()
	s.admission.Unlock()
	s.ingress.Unlock()
	for _, e := range s.ns.RegisteredEndpoints() {
		e.Abort()
	}
}

// Close resets the stack and joins all flows. No packet is written after it.
func (s *Stack) Close() error {
	s.once.Do(func() {
		s.Reset()
		s.workers.Wait()
		s.ns.Destroy()
	})
	return s.outputErr
}
