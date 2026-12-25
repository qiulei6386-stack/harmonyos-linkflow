//go:build singbox

package minitun

import (
	"context"
	"errors"
	"io"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/icmp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/tcp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/udp"
)

// phone is the other end of the TUN: a stack of its own with the sockets of the applications. Everything they send goes
// into the stack under test, and what that one sends comes back to them. No host socket, no route of the host.
type phone struct {
	*testing.T
	ns    *stack.Stack
	link  *channel.Endpoint
	under *Stack
	sent  atomic.Int64                 // bytes of TCP payload the applications have put into the TUN
	watch atomic.Pointer[func([]byte)] // sees every packet to the applications before they do
	lose  func([]byte) bool            // whether a packet to them is lost; set before the first one
}

const phoneMTU = 1400

var (
	phoneAddr = tcpip.AddrFrom4([4]byte{192, 0, 2, 1})
	siteAddr  = tcpip.AddrFrom4([4]byte{198, 51, 100, 7})
	siteAddr6 = tcpip.AddrFrom16([16]byte{0x20, 1, 0xd, 0xb8, 15: 7})
)

// newPhone sets how much its kernel takes in for an application that does not read.
func newPhone(t *testing.T, dial Dial, dns DNS, received int) *phone {
	t.Helper()
	p := &phone{T: t, link: channel.New(8192, phoneMTU, "")}
	p.ns = stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol, icmp.NewProtocol4, icmp.NewProtocol6},
	})
	if received == 0 {
		received = 1 << 20
	}
	if dns == nil {
		dns = func(context.Context, []byte) ([]byte, error) { t.Error("unexpected DNS"); return nil, net.ErrClosed }
	}
	must := func(err tcpip.Error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(p.ns.SetTransportProtocolOption(tcp.ProtocolNumber, &tcpip.TCPReceiveBufferSizeRangeOption{Min: 4096, Default: received, Max: received}))
	must(p.ns.CreateNIC(1, p.link))
	for _, a := range []tcpip.ProtocolAddress{
		{Protocol: ipv4.ProtocolNumber, AddressWithPrefix: tcpip.AddressWithPrefix{Address: phoneAddr, PrefixLen: 32}},
		{Protocol: ipv6.ProtocolNumber, AddressWithPrefix: tcpip.AddressWithPrefix{Address: tcpip.AddrFrom16([16]byte{0x20, 1, 0xd, 0xb8, 15: 1}), PrefixLen: 128}},
	} {
		must(p.ns.AddProtocolAddress(1, a, stack.AddressProperties{}))
	}
	p.ns.SetRouteTable([]tcpip.Route{{Destination: header.IPv4EmptySubnet, NIC: 1}, {Destination: header.IPv6EmptySubnet, NIC: 1}})
	var err error
	if p.under, err = New(phoneMTU, dial, dns, p.deliver); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	var pump sync.WaitGroup
	pump.Go(func() {
		for pkt := p.link.ReadContext(ctx); pkt != nil; pkt = p.link.ReadContext(ctx) {
			view := pkt.ToView()
			pkt.DecRef()
			if h := header.IPv4(view.AsSlice()); h.TransportProtocol() == header.TCPProtocolNumber && len(h) > 40 {
				p.sent.Add(int64(len(h.Payload())) - int64(header.TCP(h.Payload()).DataOffset()))
			}
			if err := p.under.Inject(view.AsSlice()); err != nil && !errors.Is(err, net.ErrClosed) && !errors.Is(err, ErrPacket) {
				t.Error("inject:", err)
			}
			view.Release()
		}
	})
	t.Cleanup(func() {
		if err := p.under.Close(); err != nil {
			t.Error("close:", err)
		}
		cancel()
		pump.Wait()
		p.ns.Destroy()
	})
	return p
}

func (p *phone) deliver(packet []byte) error {
	if watch := p.watch.Load(); watch != nil {
		(*watch)(packet)
	}
	if p.lose != nil && p.lose(packet) {
		return nil
	}
	proto := validate(packet)
	if proto == 0 { // not only what the stack under test takes itself
		proto = map[byte]tcpip.NetworkProtocolNumber{4: ipv4.ProtocolNumber, 6: ipv6.ProtocolNumber}[packet[0]>>4]
	}
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(packet)})
	defer pkt.DecRef()
	p.link.InjectInbound(proto, pkt)
	return nil
}

// dial connects an application to a site; from is its port, 0 for any.
func (p *phone) dial(port, from uint16) (*gonet.TCPConn, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return gonet.DialTCPWithBind(ctx, p.ns, tcpip.FullAddress{Addr: phoneAddr, Port: from}, tcpip.FullAddress{Addr: siteAddr, Port: port}, ipv4.ProtocolNumber)
}

func (p *phone) open() *gonet.TCPConn {
	p.Helper()
	c, err := p.dial(443, 0)
	if err != nil {
		p.Fatal(err)
	}
	p.Cleanup(func() { c.Close() })
	return c
}

func (p *phone) datagrams(port uint16) *gonet.UDPConn {
	p.Helper()
	c, err := gonet.DialUDP(p.ns, nil, &tcpip.FullAddress{Addr: siteAddr, Port: port}, ipv4.ProtocolNumber)
	if err != nil {
		p.Fatal(err)
	}
	p.Cleanup(func() { c.Close() })
	return c
}

// ask sends some bytes and reads as many back.
func ask(t *testing.T, c net.Conn, size int) {
	t.Helper()
	_ = c.SetDeadline(time.Now().Add(5 * time.Second))
	defer c.SetDeadline(time.Time{})
	if _, err := c.Write(make([]byte, size)); err != nil {
		t.Fatal(err)
	}
	if _, err := io.ReadFull(c, make([]byte, size)); err != nil {
		t.Fatal(err)
	}
}

// site is the node's end of one connection as an adapter gives it: it can end its own sending, and say why it ended.
type site struct {
	net.Conn
	read   func([]byte) (int, error) // nil: from Conn
	write  func([]byte) (int, error) // nil: to Conn
	halves chan struct{}             // told when the application's side has finished sending
	closed chan struct{}
	once   sync.Once
}

func newSite(c net.Conn) *site {
	return &site{Conn: c, halves: make(chan struct{}, 1), closed: make(chan struct{})}
}

func (s *site) Read(b []byte) (int, error) {
	if s.read != nil {
		return s.read(b)
	}
	return s.Conn.Read(b)
}
func (s *site) Write(b []byte) (int, error) {
	if s.write != nil {
		return s.write(b)
	}
	return s.Conn.Write(b)
}
func (s *site) CloseWrite() error {
	select {
	case s.halves <- struct{}{}:
	default:
	}
	return nil
}
func (s *site) Close() error {
	s.once.Do(func() { close(s.closed) })
	return s.Conn.Close()
}

// echoes is a node behind which every site sends back what it gets.
func echoes(t *testing.T) Dial {
	return func(context.Context, string, string) (net.Conn, error) {
		a, b := net.Pipe()
		go func() {
			defer b.Close()
			_, _ = io.Copy(b, b)
		}()
		return newSite(a), nil
	}
}
