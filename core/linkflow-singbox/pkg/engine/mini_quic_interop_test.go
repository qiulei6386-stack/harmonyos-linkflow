//go:build singbox && with_quic

package engine

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	qtls "github.com/sagernet/sing-quic"
	"github.com/sagernet/sing-quic/hysteria"
	"github.com/sagernet/sing-quic/hysteria2"
	"github.com/sagernet/sing-quic/tuic"
	"github.com/sagernet/sing/common/logger"
	aTLS "github.com/sagernet/sing/common/tls"

	minibox "linkflow.local/mini-box"
)

// mini-box's Hysteria2 and TUIC adapters against the server halves of sing-box's own library: over loopback
// sockets for the protocols, and over a network in memory on a virtual clock for how long connections live.

type quicServerTLS struct{ *miniQUICTLS }

func (quicServerTLS) Start() error { return nil }
func (quicServerTLS) Close() error { return nil }
func (c quicServerTLS) Server(conn net.Conn) (aTLS.Conn, error) {
	return tls.Server(conn, c.config), nil
}

// quicNodeConfig is one kind of node: what the server runs with, and what the client was told.
type quicNodeConfig struct {
	name   string
	client miniExit
	serve  func(t testing.TB, ctx context.Context, conn net.PacketConn, tls aTLS.ServerConfig, h *nodeService, idle time.Duration)
}

func hysteria2Config(name string, o miniHysteria2Options, change func(*hysteria2.ServiceOptions)) quicNodeConfig {
	password, obfs := "synthetic password", o.ObfsPassword
	if o.Password == "" {
		o.Password = password
	}
	return quicNodeConfig{name, miniExit{Protocol: "hysteria2", Hysteria2: o}, func(t testing.TB, ctx context.Context, conn net.PacketConn, tls aTLS.ServerConfig, h *nodeService, idle time.Duration) {
		options := hysteria2.ServiceOptions{Context: ctx, Logger: logger.NOP(), TLSConfig: tls, SalamanderPassword: obfs,
			UDPTimeout: time.Minute, Handler: h, QUICOptions: qtls.QUICOptions{IdleTimeout: idle, KeepAlivePeriod: time.Hour}}
		if change != nil {
			change(&options)
		}
		s, err := hysteria2.NewService[int](options)
		if err != nil {
			t.Fatal(err)
		}
		s.UpdateUsers([]int{1}, []string{password})
		if err := s.Start(conn); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { s.Close() })
	}}
}

func tuicConfig(name string, o miniTUICOptions) quicNodeConfig {
	const password = "synthetic password"
	o.UUID = testVLESSUUID
	if o.Password == "" {
		o.Password = password
	}
	if o.ALPN == "" {
		o.ALPN = "h3"
	}
	return quicNodeConfig{name, miniExit{Protocol: "tuic", TUIC: o}, func(t testing.TB, ctx context.Context, conn net.PacketConn, tls aTLS.ServerConfig, h *nodeService, idle time.Duration) {
		tls.SetNextProtos([]string{"spare", strings.Split(o.ALPN, ",")[0]})
		s, err := tuic.NewService[int](tuic.ServiceOptions{Context: ctx, Logger: logger.NOP(), TLSConfig: tls, UDPTimeout: time.Minute,
			Handler: h, QUICOptions: qtls.QUICOptions{IdleTimeout: idle}, Heartbeat: time.Hour})
		if err != nil {
			t.Fatal(err)
		}
		var id [16]byte
		copy(id[:], unhex(t, strings.ReplaceAll(testVLESSUUID, "-", "")))
		s.UpdateUsers([]int{1}, [][16]byte{id}, []string{password})
		if err := s.Start(conn); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { s.Close() })
	}}
}

func unhex(t testing.TB, s string) []byte {
	t.Helper()
	var b []byte
	if _, err := fmt.Sscanf(s, "%x", &b); err != nil {
		t.Fatal(err)
	}
	return b
}

func quicNodeConfigs() []quicNodeConfig {
	return []quicNodeConfig{
		hysteria2Config("hysteria2", miniHysteria2Options{}, nil),
		hysteria2Config("hysteria2 salamander", miniHysteria2Options{ObfsPassword: "synthetic obfs"}, nil),
		hysteria2Config("hysteria2 brutal", miniHysteria2Options{UpMbps: 200, DownMbps: 500}, func(o *hysteria2.ServiceOptions) {
			o.SendBPS, o.ReceiveBPS = 1000*hysteria.MbpsToBps, 1000*hysteria.MbpsToBps
		}),
		tuicConfig("tuic bbr native", miniTUICOptions{Congestion: "bbr", UDPRelay: "native"}),
		tuicConfig("tuic cubic quic", miniTUICOptions{Congestion: "cubic", UDPRelay: "quic"}),
		tuicConfig("tuic new_reno alpn", miniTUICOptions{Congestion: "new_reno", UDPRelay: "native", ALPN: "spdy/3.1,h3"}),
	}
}

type quicNode struct {
	*miniQUICOutbound
	service *nodeService
	sockets atomic.Int32
}

// quicOutbound builds the production adapter for a node, over the given way to reach it.
func quicOutbound(t testing.TB, c quicNodeConfig, server miniServer, roots *x509.CertPool, dial miniVLESSDialFunc) *miniQUICOutbound {
	t.Helper()
	x := c.client
	x.Hysteria2.Server, x.Hysteria2.ServerName = server, "tls.example.test"
	x.TUIC.Server, x.TUIC.ServerName = server, "tls.example.test"
	links := &miniNodeLinks{dial: dial}
	if _, err := links.outbound(x, roots); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(links.close)
	return links.quic[0]
}

func startQUICNode(t *testing.T, c quicNodeConfig, trust func(*x509.CertPool) *x509.CertPool) *quicNode {
	t.Helper()
	socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { socket.Close() })
	certificate, pool := testCertificate(t, "tls.example.test")
	n := &quicNode{service: &nodeService{}}
	c.serve(t, t.Context(), socket, quicServerTLS{&miniQUICTLS{config: &tls.Config{Certificates: []tls.Certificate{certificate}}}}, n.service, 0)
	if trust != nil {
		pool = trust(pool)
	}
	node, _ := parseMiniServer("node.example.test", 443)
	n.miniQUICOutbound = quicOutbound(t, c, node, pool, func(ctx context.Context, network, address string) (net.Conn, error) {
		if network != "udp" || address != "node.example.test:443" {
			t.Errorf("the adapter dialed %s %s", network, address)
			return nil, errors.New("unexpected address")
		}
		n.sockets.Add(1)
		return new(net.Dialer).DialContext(ctx, "udp", socket.LocalAddr().String())
	})
	return n
}

func (n *quicNode) flowTo(t testing.TB, network, target string) net.Conn {
	t.Helper()
	c, err := n.connect(context.Background(), network, target)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	if err := c.SetDeadline(time.Now().Add(20 * time.Second)); err != nil {
		t.Fatal(err)
	}
	return c
}

func (n *quicNode) echo(t testing.TB, c net.Conn, text string) {
	t.Helper()
	if _, err := c.Write([]byte(text)); err != nil {
		t.Fatal(err)
	}
	got := make([]byte, len(text))
	if _, err := io.ReadFull(c, got); err != nil || string(got) != text {
		t.Fatalf("%q %v", got, err)
	}
}

func TestMiniQUICStreams(t *testing.T) {
	for _, config := range quicNodeConfigs() {
		t.Run(config.name, func(t *testing.T) {
			n := startQUICNode(t, config, nil)
			n.echo(t, n.flowTo(t, "tcp", echoTarget), "hello")
			var flows sync.WaitGroup
			for range 8 {
				flows.Go(func() {
					c, err := n.connect(t.Context(), "tcp", echoTarget)
					if err != nil {
						t.Error(err)
						return
					}
					defer c.Close()
					_ = c.SetDeadline(time.Now().Add(20 * time.Second))
					payload := make([]byte, 1<<20)
					_, _ = rand.Read(payload)
					go func() { _, _ = c.Write(payload) }()
					got := make([]byte, len(payload))
					if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, payload) {
						t.Errorf("a megabyte each way: %v, equal=%t", err, bytes.Equal(got, payload))
					}
				})
			}
			flows.Wait()

			// A server that speaks first is not left waiting for a client that waits for it.
			line := make([]byte, 9)
			if _, err := io.ReadFull(n.flowTo(t, "tcp", bannerTarget), line); err != nil || string(line) != "220 ready" {
				t.Fatalf("%q %v", line, err)
			}
			// The end of an upload cannot be passed on. It says so, and what is still to come back arrives.
			c := n.flowTo(t, "tcp", echoTarget)
			if _, err := c.Write([]byte("complete request")); err != nil {
				t.Fatal(err)
			}
			if err := c.(interface{ CloseWrite() error }).CloseWrite(); !errors.Is(err, errors.ErrUnsupported) {
				t.Fatalf("half-close: %v", err)
			}
			reply := make([]byte, 16)
			if _, err := io.ReadFull(c, reply); err != nil || string(reply) != "complete request" {
				t.Fatalf("after a half-close: %q %v", reply, err)
			}
			if sockets := n.sockets.Load(); sockets != 1 {
				t.Fatalf("%d sockets for flows that share one connection", sockets)
			}
		})
	}
}

func TestMiniQUICDatagrams(t *testing.T) {
	for _, config := range quicNodeConfigs() {
		t.Run(config.name, func(t *testing.T) {
			n := startQUICNode(t, config, nil)
			c := n.flowTo(t, "udp", "198.51.100.8:7") // port 7 also answers from another address
			buf := make([]byte, 65535)
			for _, size := range []int{1, 48, 512, 1200, 1372, 4000} {
				sent := make([]byte, size)
				_, _ = rand.Read(sent)
				if k, err := c.Write(sent); err != nil || k != size {
					t.Fatalf("%d bytes: %d %v", size, k, err)
				}
				k, err := c.Read(buf)
				if err != nil || !bytes.Equal(buf[:k], sent) {
					t.Fatalf("%d bytes came back as %d (%v)", size, k, err)
				}
			}
			if config.client.Protocol == "hysteria2" {
				// More than the protocol carries is lost, as on any link too small for it. The flow is not.
				if k, err := c.Write(make([]byte, 5000)); k != 5000 || err != nil {
					t.Fatal(k, err)
				}
				if _, err := c.Write([]byte("next")); err != nil {
					t.Fatal(err)
				}
				if k, err := c.Read(buf); err != nil || string(buf[:k]) != "next" {
					t.Fatalf("%q %v", buf[:k], err)
				}
			}
		})
	}
}

func TestMiniQUICRefusals(t *testing.T) {
	// Over a real network the refusal of a password is a round trip away, and the request has its stream by then. Between
	// two sockets of one busy machine it can arrive first, and the library connects again by itself.
	refusedLater := func(n *quicNode) (opened func()) {
		stream, dial := make(chan struct{}), n.dial
		n.dial = func(ctx context.Context, network, address string) (net.Conn, error) {
			c, err := dial(ctx, network, address)
			return heldAnswers{c, stream}, err
		}
		return func() { close(stream) }
	}
	for name, run := range map[string]struct {
		config quicNodeConfig
		trust  func(*x509.CertPool) *x509.CertPool
		late   bool // TUIC has no reply to a wrong password: the server closes the connection
	}{
		"hysteria2 password":  {config: hysteria2Config("", miniHysteria2Options{Password: "another"}, nil)},
		"hysteria2 authority": {config: hysteria2Config("", miniHysteria2Options{}, nil), trust: func(*x509.CertPool) *x509.CertPool { return x509.NewCertPool() }},
		"tuic password":       {config: tuicConfig("", miniTUICOptions{Password: "another", Congestion: "bbr", UDPRelay: "native"}), late: true},
		"tuic authority":      {config: tuicConfig("", miniTUICOptions{Congestion: "bbr", UDPRelay: "native"}), trust: func(*x509.CertPool) *x509.CertPool { return x509.NewCertPool() }},
	} {
		t.Run(name, func(t *testing.T) {
			n := startQUICNode(t, run.config, run.trust)
			opened := func() {}
			if run.late {
				opened = refusedLater(n)
			}
			start := time.Now()
			c, err := n.connect(t.Context(), "tcp", echoTarget)
			opened()
			if run.late && err == nil {
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(10 * time.Second))
				_, _ = c.Write([]byte("hello"))
				_, err = c.Read(make([]byte, 16))
			}
			if err == nil || strings.Contains(err.Error(), "127.0.0.1") || strings.Contains(err.Error(), "example") {
				t.Fatalf("%v", err)
			}
			if took := time.Since(start); took > 4*time.Second {
				t.Errorf("a refusal took %v", took)
			}
			if n.sockets.Load() != 1 {
				t.Errorf("%d connections for one refusal", n.sockets.Load())
			}
		})
	}
	// The server allows no UDP: that flow fails, and the connection goes on serving the others.
	n := startQUICNode(t, hysteria2Config("", miniHysteria2Options{}, func(o *hysteria2.ServiceOptions) { o.UDPDisabled = true }), nil)
	if c, err := n.connect(t.Context(), "udp", "198.51.100.8:9"); err == nil {
		c.Close()
		t.Fatal("UDP through a server that disabled it")
	}
	n.echo(t, n.flowTo(t, "tcp", echoTarget), "still here")
	if n.sockets.Load() != 1 {
		t.Fatalf("%d sockets", n.sockets.Load())
	}
}

// heldAnswers lets the handshake pass, and what the server sends after it once release is closed.
type heldAnswers struct {
	net.Conn
	release <-chan struct{}
}

func (c heldAnswers) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 0 && p[0]&0x80 == 0 { // a short header: RFC 9000, section 17.3
		<-c.release
	}
	return n, err
}

// Leaving the network ends every flow and connection at once; the next flow starts a new one. After Stop
// nothing starts any more.
func TestMiniQUICNetworkChangeAndStop(t *testing.T) {
	for _, config := range quicNodeConfigs() {
		t.Run(config.name, func(t *testing.T) {
			n := startQUICNode(t, config, nil)
			for _, network := range []string{"tcp", "udp"} {
				c := n.flowTo(t, network, echoTarget)
				n.echo(t, c, "x")
				blocked := make(chan error, 1)
				go func() { _, err := c.Read(make([]byte, 16)); blocked <- err }()
				time.Sleep(10 * time.Millisecond)
				if network == "tcp" {
					n.moved()
				} else if err := c.(interface{ Abort() error }).Abort(); err != nil {
					t.Fatal(err)
				}
				select {
				case err := <-blocked:
					if err == nil {
						t.Fatal("a read survived")
					}
				case <-time.After(3 * time.Second):
					t.Fatal("a read stayed blocked")
				}
				n.echo(t, n.flowTo(t, "tcp", echoTarget), "again")
			}
			if got := n.sockets.Load(); got != 2 {
				t.Errorf("%d sockets for two networks", got)
			}
			n.close()
			if c, err := n.connect(t.Context(), "tcp", echoTarget); !errors.Is(err, net.ErrClosed) || c != nil {
				t.Fatalf("after stop: %v", err)
			}
		})
	}
}

// memoryNet carries datagrams between one server and any number of client sockets. It can stop carrying them.
type memoryNet struct {
	mu      sync.Mutex
	clients map[string]*memorySocket
	server  *memorySocket
	cut     map[string]bool // by client address: what a NAT forgot, or a path that died
	resets  bool            // the server restarted: it tells the cut clients that it does not know them
	away    bool            // nothing gets through at all, for anybody
	up      int             // datagrams from clients
	next    int
	radio   int       // how often a packet came after more than a second of silence
	last    time.Time // when one was carried
}

type memoryDatagram struct {
	data []byte
	from net.Addr
}

type memorySocket struct {
	net   *memoryNet
	local net.Addr
	in    chan memoryDatagram
	done  chan struct{}
	once  sync.Once
	mu    sync.Mutex
	late  chan struct{} // closed once the read deadline has passed: the library stops its reader with one
}

func newMemoryNet() *memoryNet {
	n := &memoryNet{clients: map[string]*memorySocket{}, cut: map[string]bool{}}
	n.server = n.socket("203.0.113.7:443")
	return n
}

func (n *memoryNet) socket(address string) *memorySocket {
	return &memorySocket{net: n, local: net.UDPAddrFromAddrPort(netip.MustParseAddrPort(address)), in: make(chan memoryDatagram, 4096), done: make(chan struct{}), late: make(chan struct{})}
}

func (n *memoryNet) dial(context.Context, string, string) (net.Conn, error) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.next++
	s := n.socket(fmt.Sprintf("192.0.2.10:%d", 40000+n.next))
	n.clients[s.local.String()] = s
	return &memoryClient{s}, nil
}

func (n *memoryNet) cutAll() {
	n.mu.Lock()
	defer n.mu.Unlock()
	for a := range n.clients {
		n.cut[a] = true
	}
}

func (n *memoryNet) taken() (up, sockets int) {
	n.mu.Lock()
	defer n.mu.Unlock()
	up, n.up = n.up, 0
	return up, n.next
}

// woken returns how often a radio would have been switched on since it was asked last.
func (n *memoryNet) woken() (times int) {
	n.mu.Lock()
	defer n.mu.Unlock()
	times, n.radio = n.radio, 0
	return times
}

func (n *memoryNet) carry(p []byte, from *memorySocket, to net.Addr) {
	n.mu.Lock()
	now := time.Now()
	if now.Sub(n.last) > time.Second {
		n.radio++
	}
	n.last = now
	var target *memorySocket
	var reset []byte
	away := n.away
	if from == n.server {
		if target = n.clients[to.String()]; n.cut[to.String()] {
			target = nil
		}
	} else {
		if n.up++; !n.cut[from.local.String()] {
			target = n.server
		} else if n.resets && len(p) > 42 {
			target = from
			reset = append(make([]byte, 26), "of this session."...) // RFC 9000, section 10.3
			_, _ = rand.Read(reset[:26])
			reset[0] = reset[0]&0x7f | 0x40
		}
	}
	n.mu.Unlock()
	if target == nil {
		return
	}
	d := memoryDatagram{bytes.Clone(p), from.local}
	if reset != nil {
		d = memoryDatagram{reset, n.server.local}
	}
	if away {
		return
	}
	time.AfterFunc(20*time.Millisecond, func() {
		select {
		case target.in <- d:
		case <-target.done:
		}
	})
}

func (s *memorySocket) ReadFrom(p []byte) (int, net.Addr, error) {
	s.mu.Lock()
	late := s.late
	s.mu.Unlock()
	select {
	case <-late:
		return 0, nil, os.ErrDeadlineExceeded
	case d := <-s.in:
		return copy(p, d.data), d.from, nil
	case <-s.done:
		return 0, nil, net.ErrClosed
	}
}

func (s *memorySocket) WriteTo(p []byte, to net.Addr) (int, error) {
	select {
	case <-s.done:
		return 0, net.ErrClosed
	default:
	}
	s.net.carry(p, s, to)
	return len(p), nil
}

func (s *memorySocket) Close() error                { s.once.Do(func() { close(s.done) }); return nil }
func (s *memorySocket) LocalAddr() net.Addr         { return s.local }
func (s *memorySocket) SetDeadline(time.Time) error { return nil }
func (s *memorySocket) SetReadDeadline(t time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	select {
	case <-s.late:
		if t.IsZero() {
			s.late = make(chan struct{})
		}
	default:
		if !t.IsZero() && !t.After(time.Now()) {
			close(s.late)
		}
	}
	return nil
}
func (s *memorySocket) SetWriteDeadline(time.Time) error { return nil }

type memoryClient struct{ *memorySocket }

func (c *memoryClient) Read(p []byte) (int, error)  { n, _, err := c.ReadFrom(p); return n, err }
func (c *memoryClient) Write(p []byte) (int, error) { return c.WriteTo(p, c.net.server.local) }
func (c *memoryClient) RemoteAddr() net.Addr        { return c.net.server.local }

// quicBubble runs a node on a virtual clock.
func quicBubble(t *testing.T, config quicNodeConfig, serverIdle time.Duration, run func(t *testing.T, n *quicNode, wire *memoryNet)) {
	t.Helper()
	synctest.Test(t, func(t *testing.T) {
		wire := newMemoryNet()
		certificate, pool := testCertificate(t, "tls.example.test")
		n := &quicNode{service: &nodeService{}}
		ctx, cancel := context.WithCancel(context.Background())
		config.serve(t, ctx, wire.server, quicServerTLS{&miniQUICTLS{config: &tls.Config{Certificates: []tls.Certificate{certificate}}}}, n.service, serverIdle)
		server, _ := parseMiniServer("203.0.113.7", 443)
		n.miniQUICOutbound = quicOutbound(t, config, server, pool, wire.dial)
		run(t, n, wire)
		n.close()
		cancel()
		wire.server.Close()
		time.Sleep(2 * time.Minute) // everything the libraries started ends by itself
	})
}

func timedConfigs() []quicNodeConfig {
	return []quicNodeConfig{quicNodeConfigs()[0], quicNodeConfigs()[3]}
}

func TestMiniQUICIsSilentWithoutFlows(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				c := n.flowTo(t, "tcp", echoTarget)
				n.echo(t, c, "hello")
				c.Close()
				time.Sleep(5 * time.Second) // still there for a next request
				c = n.flowTo(t, "tcp", echoTarget)
				n.echo(t, c, "hello")
				c.Close()
				time.Sleep(time.Second)
				if _, sockets := wire.taken(); sockets != 1 {
					t.Fatalf("%d connections", sockets)
				}
				time.Sleep(8 * time.Hour)
				up, _ := wire.taken()
				if up > 3 { // the close, and what the library repeats of it
					t.Errorf("%d packets in 8 hours without a flow", up)
				}
				n.echo(t, n.flowTo(t, "tcp", echoTarget), "hello")
				if _, sockets := wire.taken(); sockets != 2 {
					t.Fatalf("%d connections", sockets)
				}
			})
		})
	}
}

// A push connection that is silent for hours stays up. How often that switches the radio on depends on the server's
// idle time: after half of it, and 15 seconds at most.
func TestMiniQUICKeepsAnOpenFlowAlive(t *testing.T) {
	for _, config := range timedConfigs() {
		for idle, every := range map[time.Duration]time.Duration{0: 15 * time.Second, 10 * time.Second: 5 * time.Second} {
			t.Run(fmt.Sprintf("%s idle=%v", config.name, idle), func(t *testing.T) {
				quicBubble(t, config, idle, func(t *testing.T, n *quicNode, wire *memoryNet) {
					c, err := n.connect(t.Context(), "tcp", echoTarget)
					if err != nil {
						t.Fatal(err)
					}
					n.echo(t, c, "hello")
					wire.taken()
					wire.woken()
					time.Sleep(2 * time.Hour)
					up, _ := wire.taken()
					expected := int(2 * time.Hour / every)
					if times := wire.woken(); times < expected*9/10 || times > expected*11/10 {
						t.Errorf("%d times in 2 hours, want about %d", times, expected)
					}
					if up > expected*3 { // one that asks, one that confirms the answer, and this server library asks too
						t.Errorf("%d packets in 2 hours", up)
					}
					n.echo(t, c, "still there")
					c.Close()
					if _, sockets := wire.taken(); sockets != 1 {
						t.Fatalf("%d connections", sockets)
					}
				})
			})
		}
	}
}

// The path dies without a word: a NAT forgets the mapping, or the server restarts. A flow that comes later must
// not wait for the 30 seconds after which QUIC notices.
func TestMiniQUICLeavesADeadPath(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				old, err := n.connect(t.Context(), "tcp", echoTarget)
				if err != nil {
					t.Fatal(err)
				}
				n.echo(t, old, "hello")
				time.Sleep(5 * time.Second)
				wire.cutAll()
				if _, err := old.Write([]byte("into the void")); err != nil {
					t.Fatal(err)
				}
				time.Sleep(3500 * time.Millisecond)
				start := time.Now()
				n.echo(t, n.flowTo(t, "tcp", echoTarget), "first request")
				if took := time.Since(start); took > time.Second {
					t.Errorf("the first request after the path died took %v", took)
				}
				if _, sockets := wire.taken(); sockets != 2 {
					t.Errorf("%d connections", sockets)
				}
				// The old flow ends once the node has answered on the new connection and not on the old one.
				if _, err := old.Read(make([]byte, 1)); err == nil {
					t.Error("the old flow survived a dead path")
				}
				if took := time.Since(start); took > 10*time.Second {
					t.Errorf("the old flow hung for %v", took)
				}
				old.Close()
				synctest.Wait()
				n.mu.Lock()
				left := len(n.sessions)
				n.mu.Unlock()
				if left != 1 {
					t.Errorf("%d connections kept", left)
				}
			})
		})
	}
}

// A restarted server may answer every packet of a connection it no longer knows. That is no sign of life, and there is no
// need to wait for one.
func TestMiniQUICServerThatForgot(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				old := n.flowTo(t, "tcp", echoTarget)
				n.echo(t, old, "hello")
				time.Sleep(5 * time.Second)
				wire.cutAll()
				wire.mu.Lock()
				wire.resets = true
				wire.mu.Unlock()
				if _, err := old.Write([]byte("a request to a server that does not know the connection")); err != nil {
					t.Fatal(err)
				}
				time.Sleep(time.Second)
				start := time.Now()
				n.echo(t, n.flowTo(t, "tcp", echoTarget), "first request")
				if took := time.Since(start); took > time.Second {
					t.Errorf("the first request after the restart took %v", took)
				}
				if _, sockets := wire.taken(); sockets != 2 {
					t.Errorf("%d connections", sockets)
				}
				_ = old.Close()
			})
		})
	}
}

// The device sleeps: its monotonic clock stops while the server and the NAT go on and forget the connection.
func TestMiniQUICAfterTheDeviceSlept(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				held := n.flowTo(t, "tcp", echoTarget)
				n.echo(t, held, "hello")
				wire.cutAll()
				slept := 5 * time.Minute // seen by the wall clock only
				n.now = func() time.Time { return time.Now().Round(0).Add(slept) }
				start := time.Now()
				n.echo(t, n.flowTo(t, "tcp", echoTarget), "first request")
				if took := time.Since(start); took > time.Second {
					t.Errorf("the first request after waking took %v", took)
				}
				_ = held.Close()
			})
		})
	}
}

// A working connection is never taken for a dead one, whatever the traffic looks like.
func TestMiniQUICKeepsAWorkingConnection(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				held := n.flowTo(t, "tcp", echoTarget)
				_ = held.SetDeadline(time.Time{})
				n.echo(t, held, "hello")
				for _, pause := range []time.Duration{time.Millisecond, 100 * time.Millisecond, 210 * time.Millisecond, time.Second, 4 * time.Second,
					14 * time.Second, 14990 * time.Millisecond, 15010 * time.Millisecond, 16 * time.Second, 29 * time.Second, 5 * time.Minute} {
					time.Sleep(pause)
					var flows sync.WaitGroup
					for range 6 {
						flows.Go(func() {
							c, err := n.connect(context.Background(), "tcp", echoTarget)
							if err != nil {
								t.Errorf("after %v: %v", pause, err)
								return
							}
							defer c.Close()
							n.echo(t, c, "request")
						})
					}
					flows.Wait()
				}
				if _, sockets := wire.taken(); sockets != 1 {
					t.Errorf("%d connections", sockets)
				}
			})
		})
	}
}

func TestMiniQUICNeedsItsOptions(t *testing.T) {
	server, _ := parseMiniServer("203.0.113.7", 443)
	dial := func(context.Context, string, string) (net.Conn, error) { return nil, errors.New("not dialed") }
	if q, err := newMiniHysteria2Outbound(miniHysteria2Options{Server: server, ServerName: "tls.example.test"}, dial, nil); q != nil || err != minibox.ErrConfig {
		t.Error("hysteria2 without a password")
	}
	if q, err := newMiniTUICOutbound(miniTUICOptions{Server: server, ServerName: "tls.example.test", UUID: testVLESSUUID, ALPN: "h3", Congestion: "vegas", UDPRelay: "native"}, dial, nil); q != nil || err != minibox.ErrConfig {
		t.Error("tuic with an unknown congestion control")
	}
}
