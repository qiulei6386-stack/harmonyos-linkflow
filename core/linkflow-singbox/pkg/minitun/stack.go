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

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/tcp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/udp"
)

const (
	nic            = 1
	flowLimit      = 256
	handshakeLimit = 64
)

type Dial func(context.Context, string, string) (net.Conn, error)
type DNS func(context.Context, []byte) ([]byte, error)

// FlowDial dials one flow to its literal destination; name is what the flow's first client bytes
// named ("" for silent streams and for flows that named nothing usable).
type FlowDial func(ctx context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error)

// ErrPacket means the caller should drop one malformed or unsupported packet.
var ErrPacket = errors.New("minitun: invalid or unsupported IP packet")

type Stack struct {
	ns        *stack.Stack
	link      *channel.Endpoint
	ctx       context.Context
	cancel    context.CancelFunc
	dial      Dial
	flow      FlowDial // set by NewNamed and NewRouted: flows are sniffed for their name first
	outer     FlowDial
	recall    *Recall
	dns       DNS
	mtu       int
	ingress   sync.Mutex
	admission sync.Mutex
	outputErr error
	active    int
	workers   sync.WaitGroup
	once      sync.Once
}

// New starts a dual-stack endpoint. dial and dns must honor cancellation.
// emit runs serially and borrows the packet for the duration of the call.
// It must return promptly and must not synchronously call Close.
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
	s := &Stack{mtu: mtu, ctx: ctx, cancel: cancel, dial: dial, flow: routes.Flow, outer: routes.Outer, recall: routes.Recall, dns: dns, link: channel.New(256, uint32(mtu), "")}
	s.ns = stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	tcpForwarder := tcp.NewForwarder(s.ns, 0, handshakeLimit, s.acceptTCP)
	s.ns.SetTransportProtocolHandler(tcp.ProtocolNumber, tcpForwarder.HandlePacket)
	s.ns.SetTransportProtocolHandler(udp.ProtocolNumber, s.acceptUDP)
	for _, configure := range []func() tcpip.Error{
		func() tcpip.Error { return s.ns.CreateNIC(nic, s.link) },
		func() tcpip.Error { return s.ns.SetPromiscuousMode(nic, true) },
		func() tcpip.Error { return s.ns.SetSpoofing(nic, true) },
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
	s.workers.Add(1)
	go s.output(emit)
	return s, nil
}

func (s *Stack) output(emit func([]byte) error) {
	defer s.workers.Done()
	for s.ctx.Err() == nil {
		pkt := s.link.ReadContext(s.ctx)
		if pkt == nil {
			return
		}
		view := pkt.ToView()
		pkt.DecRef()
		err := emit(view.AsSlice())
		view.Release()
		if err != nil {
			s.admission.Lock()
			if s.ctx.Err() == nil {
				s.outputErr = fmt.Errorf("minitun: output: %w", err)
				s.cancel()
			}
			s.admission.Unlock()
			return
		}
	}
}

// Inject copies a single complete IP packet. Its backing buffer can be reused
// immediately on return. An asynchronous emit failure is surfaced here.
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
	if len(packet) > s.mtu {
		return ErrPacket
	}
	proto := validate(packet)
	if proto == 0 {
		return ErrPacket
	}
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(packet)})
	defer pkt.DecRef()
	pkt.RXChecksumValidated = true
	s.link.InjectInbound(proto, pkt)
	return nil
}

func validIP(ip tcpip.Address) bool {
	if ip.Len() == 4 {
		a := ip.As4()
		return a[0] != 0 && a[0] < 224
	}
	return header.IsV6UnicastAddress(ip) && !header.IsV4MappedAddress(ip)
}

// Only unfragmented IP carrying a complete TCP segment or UDP datagram is
// admitted. Check the checksum before any forwarder can open a real socket.
func validate(packet []byte) tcpip.NetworkProtocolNumber {
	if len(packet) == 0 {
		return 0
	}
	var network tcpip.NetworkProtocolNumber
	var transport tcpip.TransportProtocolNumber
	var from, to tcpip.Address
	var body []byte
	switch packet[0] >> 4 {
	case 4:
		h := header.IPv4(packet)
		if !h.IsValid(len(packet)) || int(h.TotalLength()) != len(packet) ||
			h.HeaderLength() != header.IPv4MinimumSize || h.TTL() == 0 ||
			h.Flags()&^header.IPv4FlagDontFragment != 0 || h.FragmentOffset() != 0 || !h.IsChecksumValid() {
			return 0
		}
		network, transport = ipv4.ProtocolNumber, h.TransportProtocol()
		from, to = h.SourceAddress(), h.DestinationAddress()
		body = packet[header.IPv4MinimumSize:]
	case 6:
		h := header.IPv6(packet)
		if !h.IsValid(len(packet)) || int(h.PayloadLength())+header.IPv6MinimumSize != len(packet) || h.HopLimit() == 0 {
			return 0
		}
		network, transport = ipv6.ProtocolNumber, h.TransportProtocol()
		from, to = h.SourceAddress(), h.DestinationAddress()
		body = packet[header.IPv6MinimumSize:]
	default:
		return 0
	}
	if !validIP(from) || !validIP(to) {
		return 0
	}
	switch transport {
	case udp.ProtocolNumber:
		h := header.UDP(body)
		if len(h) < header.UDPMinimumSize || int(h.Length()) != len(body) || h.SourcePort() == 0 || h.DestinationPort() == 0 {
			return 0
		}
		if h.Checksum() == 0 && network == ipv4.ProtocolNumber {
			return network
		}
		if h.Checksum() == 0 {
			return 0
		}
	case tcp.ProtocolNumber:
		h := header.TCP(body)
		if len(h) < header.TCPMinimumSize || int(h.DataOffset()) > len(h) || h.DataOffset() < header.TCPMinimumSize ||
			h.SourcePort() == 0 || h.DestinationPort() == 0 {
			return 0
		}
	default:
		return 0
	}
	sum := header.PseudoHeaderChecksum(transport, from, to, uint16(len(body)))
	if checksum.Checksum(body, sum) != 0xffff {
		return 0
	}
	return network
}

func (s *Stack) acquire() bool {
	s.admission.Lock()
	defer s.admission.Unlock()
	if s.ctx.Err() != nil || s.active >= flowLimit {
		return false
	}
	s.active++
	s.workers.Add(1)
	return true
}

func (s *Stack) release() {
	s.admission.Lock()
	s.active--
	s.admission.Unlock()
	s.workers.Done()
}

// Close stops injection and admission before joining the output and all flows.
func (s *Stack) Close() error {
	s.once.Do(func() {
		s.ingress.Lock()
		s.admission.Lock()
		s.cancel()
		s.admission.Unlock()
		s.ingress.Unlock()
		s.workers.Wait()
		s.ns.Destroy()
		s.link.Close()
	})
	return s.outputErr
}
