//go:build singbox

package engine

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	shadowsocksserver "github.com/sagernet/sing-shadowsocks"
	"github.com/sagernet/sing-shadowsocks/shadowaead"
	"github.com/sagernet/sing-shadowsocks/shadowaead_2022"
	vmess "github.com/sagernet/sing-vmess"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"

	minibox "linkflow.local/mini-box"
)

// mini-box's Shadowsocks and VMess adapters against the server halves of sing-box's own libraries, over loopback
// sockets. Nothing is forwarded: what the "destination" does depends on its port alone.
type nodeService struct {
	datagrams atomic.Int32
	other     func(net.Conn, M.Socksaddr) // any other destination
	deaf      func() bool                 // it takes what it gets, and carries nothing; may be nil
}

const (
	echoTarget   = "198.51.100.8:443"
	bannerTarget = "198.51.100.8:25" // speaks first and never waits for the client
	countTarget  = "198.51.100.8:80" // reads to the end of the upload, then answers
)

func (s *nodeService) serve(c net.Conn, dst M.Socksaddr) {
	defer c.Close()
	if s.deaf != nil && s.deaf() {
		_, _ = io.Copy(io.Discard, c)
		return
	}
	switch dst.String() {
	case echoTarget:
		_, _ = io.Copy(c, c)
	case bannerTarget:
		_, _ = c.Write([]byte("220 ready"))
		_, _ = io.Copy(io.Discard, c)
	case countTarget:
		// Counted by plain reads and by content: the libraries' own copy shortcuts do not count what they had
		// already buffered.
		n, sum := 0, 0
		b := make([]byte, 4096)
		for {
			k, err := c.Read(b)
			for _, v := range b[:k] {
				sum += int(v)
			}
			if n += k; err != nil {
				break
			}
		}
		_, _ = fmt.Fprintf(c, "%08d%012d", n, sum)
	default:
		if s.other != nil {
			s.other(c, dst)
		}
	}
}

func (s *nodeService) packets(c N.PacketConn) {
	defer c.Close()
	for {
		b := buf.NewPacket()
		dst, err := c.ReadPacket(b)
		if err != nil {
			b.Release()
			return
		}
		s.datagrams.Add(1)
		payload := append([]byte(nil), b.Bytes()...)
		b.Release()
		if dst.Port == 7 { // also answer from somewhere else
			_, _ = bufio.WritePacketBuffer(c, buf.As([]byte("not from your destination")), M.ParseSocksaddr("203.0.113.99:7"))
		}
		if _, err := bufio.WritePacketBuffer(c, buf.As(payload), dst); err != nil {
			return
		}
	}
}

func (s *nodeService) NewConnection(_ context.Context, c net.Conn, m M.Metadata) error {
	s.serve(c, m.Destination)
	return nil
}
func (s *nodeService) NewPacketConnection(_ context.Context, c N.PacketConn, _ M.Metadata) error {
	s.packets(c)
	return nil
}
func (s *nodeService) NewError(context.Context, error) {}
func (s *nodeService) NewConnectionEx(_ context.Context, c net.Conn, _, dst M.Socksaddr, _ N.CloseHandlerFunc) {
	s.serve(c, dst)
}
func (s *nodeService) NewPacketConnectionEx(_ context.Context, c N.PacketConn, _, _ M.Socksaddr, _ N.CloseHandlerFunc) {
	s.packets(c)
}

// nodeFixture is one running node and what the adapter's protected dial did.
type nodeFixture struct {
	dial    minibox.DialFunc
	service *nodeService
	udp     *net.UDPConn
	sockets chan net.Conn // every socket the adapter opened
	writes  *atomic.Int32 // on TCP sockets
	base    miniVLESSDialFunc
	adapter func(miniVLESSDialFunc) (minibox.DialFunc, error) // the same adapter over another dial function
	whole   bool                                              // inside a WebSocket or Vision: no direction ends alone
	framed  bool                                              // HTTP/2 opens its connection on its own
}

type countedSocket struct {
	net.Conn
	writes *atomic.Int32
}

func (c *countedSocket) Write(p []byte) (int, error) { c.writes.Add(1); return c.Conn.Write(p) }
func (c *countedSocket) CloseWrite() error           { return c.Conn.(*net.TCPConn).CloseWrite() }

func startNode(t *testing.T, endpoint string, accept func(net.Conn), packet func(*net.UDPConn), service *nodeService) (*nodeFixture, miniVLESSDialFunc) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() { defer c.Close(); accept(c) }()
		}
	}()
	f := &nodeFixture{service: service, sockets: make(chan net.Conn, 256), writes: new(atomic.Int32)}
	if packet != nil {
		if f.udp, err = net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)}); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { f.udp.Close() })
		go packet(f.udp)
	}
	return f, func(ctx context.Context, network, address string) (net.Conn, error) {
		if address != endpoint {
			t.Errorf("the adapter dialed %s, not its node", address)
			return nil, errors.New("unexpected address")
		}
		var d net.Dialer
		if network == "udp" {
			c, err := d.DialContext(ctx, "udp", f.udp.LocalAddr().String())
			if err == nil {
				f.sockets <- c
			}
			return c, err
		}
		c, err := d.DialContext(ctx, "tcp", ln.Addr().String())
		if err != nil {
			return nil, err
		}
		s := &countedSocket{Conn: c, writes: f.writes}
		f.sockets <- s
		return s, nil
	}
}

func shadowsocksServer(method, password string, service *nodeService) (shadowsocksserver.Service, error) {
	if strings.HasPrefix(method, "2022-") {
		return shadowaead_2022.NewServiceWithPassword(method, password, 60, service, nil)
	}
	return shadowaead.NewService(method, nil, password, 60, service)
}

func shadowsocksNode(t *testing.T, method, clientPassword, serverPassword string) *nodeFixture {
	t.Helper()
	service := &nodeService{}
	server, err := shadowsocksServer(method, serverPassword, service)
	if err != nil {
		t.Fatal(err)
	}
	f, dial := startNode(t, "node.example.test:8388",
		func(c net.Conn) { _ = server.NewConnection(context.Background(), c, M.Metadata{}) },
		func(u *net.UDPConn) {
			// The library's server takes whole datagrams with their source.
			conn := bufio.NewPacketConn(u)
			for {
				b := buf.NewPacket()
				from, err := conn.ReadPacket(b)
				if err != nil {
					b.Release()
					return
				}
				if server.NewPacket(context.Background(), conn, b, M.Metadata{Source: from}) != nil {
					b.Release()
				}
			}
		}, service)
	node, ok := parseMiniServer("node.example.test", 8388)
	if !ok {
		t.Fatal("fixture server")
	}
	f.base, f.adapter = dial, func(d miniVLESSDialFunc) (minibox.DialFunc, error) {
		return newMiniShadowsocksOutbound(miniShadowsocksOptions{Server: node, Method: method, Password: clientPassword}, d)
	}
	if f.dial, err = f.adapter(dial); err != nil {
		t.Fatal(err)
	}
	return f
}

func testCertificate(t *testing.T, name string) (tls.Certificate, *x509.CertPool) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{SerialNumber: big.NewInt(1), DNSNames: []string{name}, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(1000 * time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	leaf, _ := x509.ParseCertificate(der)
	pool := x509.NewCertPool()
	pool.AddCert(leaf)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, pool
}

func vmessNode(t *testing.T, security string, useTLS bool, clientUUID string, roots func(*x509.CertPool) *x509.CertPool) *nodeFixture {
	t.Helper()
	service := &nodeService{}
	server := vmess.NewService[int](service)
	if err := server.UpdateUsers([]int{1}, []string{testVLESSUUID}, []int{0}); err != nil {
		t.Fatal(err)
	}
	if err := server.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { server.Close() })
	certificate, pool := testCertificate(t, "tls.example.test")
	if roots != nil {
		pool = roots(pool)
	}
	f, dial := startNode(t, "node.example.test:443", func(c net.Conn) {
		if useTLS {
			s := tls.Server(c, &tls.Config{Certificates: []tls.Certificate{certificate}})
			if s.Handshake() != nil {
				return
			}
			c = s
		}
		_ = server.NewConnection(context.Background(), c, M.Socksaddr{}, nil)
	}, nil, service)
	node, _ := parseMiniServer("node.example.test", 443)
	o := miniVMessOptions{Server: node, UUID: clientUUID, Security: security, TLS: useTLS}
	if useTLS {
		o.ServerName = "tls.example.test"
	}
	f.base, f.adapter = dial, func(d miniVLESSDialFunc) (minibox.DialFunc, error) { return newMiniVMessOutbound(o, d, pool) }
	var err error
	if f.dial, err = f.adapter(dial); err != nil {
		t.Fatal(err)
	}
	return f
}

func miniNodeFixtures(t *testing.T, run func(t *testing.T, f *nodeFixture)) {
	for _, m := range miniShadowsocksMethods {
		t.Run(m, func(t *testing.T) {
			password := "synthetic password"
			if strings.HasPrefix(m, "2022-") {
				password = testSS2022Key32
				if strings.Contains(m, "128") {
					password = testSS2022Key16
				}
			}
			run(t, shadowsocksNode(t, m, password, password))
		})
	}
	for _, v := range []struct {
		security string
		tls      bool
	}{{"auto", false}, {"aes-128-gcm", false}, {"chacha20-poly1305", false}, {"auto", true}, {"none", true}, {"zero", true}, {"aes-128-gcm", true}} {
		t.Run(fmt.Sprintf("vmess-%s-tls=%t", v.security, v.tls), func(t *testing.T) { run(t, vmessNode(t, v.security, v.tls, testVLESSUUID, nil)) })
	}
	for _, v := range transportVariants() {
		t.Run(v.protocol+" "+v.name, func(t *testing.T) { f, _ := transportNode(t, v, nil); run(t, f) })
	}
}

func openFlow(t *testing.T, f *nodeFixture, network, target string) net.Conn {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, err := f.dial(ctx, network, target)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	_ = c.SetDeadline(time.Now().Add(10 * time.Second))
	return c
}

func TestMiniNodeStreams(t *testing.T) {
	miniNodeFixtures(t, func(t *testing.T, f *nodeFixture) {
		// The request leaves with the first bytes: one write on the socket, none before the client has data.
		c := openFlow(t, f, "tcp", echoTarget)
		before := f.writes.Load()
		if _, err := c.Write([]byte("hello")); err != nil {
			t.Fatal(err)
		}
		if n := f.writes.Load() - before; n != 1 && !f.framed {
			t.Errorf("the request and the first bytes took %d writes", n)
		}
		buf := make([]byte, 5)
		if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "hello" {
			t.Fatalf("%q %v", buf, err)
		}

		// A large first write, then a megabyte each way at once.
		big := openFlow(t, f, "tcp", echoTarget)
		payload := make([]byte, 1<<20)
		_, _ = rand.Read(payload)
		sent := make(chan error, 1)
		go func() {
			_, err := big.Write(payload[:40000])
			if err == nil {
				_, err = big.Write(payload[40000:])
			}
			sent <- err
		}()
		got := make([]byte, len(payload))
		if _, err := io.ReadFull(big, got); err != nil {
			t.Fatal(err)
		}
		if err := <-sent; err != nil || !bytes.Equal(got, payload) {
			t.Fatalf("large transfer: %v, equal=%t", err, bytes.Equal(got, payload))
		}

		// A server that speaks first is not left waiting for a client that waits for it.
		banner := openFlow(t, f, "tcp", bannerTarget)
		start := time.Now()
		line := make([]byte, 9)
		if _, err := io.ReadFull(banner, line); err != nil || string(line) != "220 ready" {
			t.Fatalf("%q %v", line, err)
		}
		if took := time.Since(start); took > time.Second {
			t.Errorf("a server-first protocol waited %v", took)
		}

		if f.whole {
			// The end of an upload cannot be passed on. It says so, and what is still to come back arrives.
			c := openFlow(t, f, "tcp", echoTarget)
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
			return
		}

		// Half-close: the destination sees the end of the upload and can still answer.
		up := openFlow(t, f, "tcp", countTarget)
		if _, err := up.Write(payload[:100000]); err != nil {
			t.Fatal(err)
		}
		if err := up.(interface{ CloseWrite() error }).CloseWrite(); err != nil {
			t.Fatal(err)
		}
		sum := 0
		for _, v := range payload[:100000] {
			sum += int(v)
		}
		count := make([]byte, 20)
		if _, err := io.ReadFull(up, count); err != nil || string(count) != fmt.Sprintf("%08d%012d", 100000, sum) {
			t.Fatalf("after a half-close: %q %v", count, err)
		}
	})
}

// What ends a flow does not wait for its reader, which may just be getting the first answer. Two of the libraries' own Close
// look, without a lock, at what a Read sets then. Only the race detector can tell.
func TestMiniNodeFlowsMayBeClosedAtAnyTime(t *testing.T) {
	miniNodeFixtures(t, func(t *testing.T, f *nodeFixture) {
		for _, network := range []string{"tcp", "udp"} {
			c := openFlow(t, f, network, echoTarget)
			if _, err := c.Write([]byte("hello")); err != nil {
				t.Fatal(err)
			}
			ended := make(chan int, 1)
			go func() {
				b, got := make([]byte, 65535), 0
				for {
					n, err := c.Read(b)
					if got += n; err != nil {
						ended <- got
						return
					}
				}
			}()
			// No word from the reader: that would put the two in order. HTTP/2 may be faster with closing.
			time.Sleep(50 * time.Millisecond)
			if err := c.Close(); err != nil && !errors.Is(err, net.ErrClosed) {
				t.Errorf("%s: %v", network, err)
			}
			select {
			case got := <-ended:
				if got != len("hello") {
					t.Errorf("%s: %d bytes came back", network, got)
				}
			case <-time.After(5 * time.Second):
				t.Fatalf("%s: a read outlives its flow", network)
			}
			if _, err := (<-f.sockets).Write(nil); !errors.Is(err, net.ErrClosed) {
				t.Errorf("%s: the socket is still open: %v", network, err)
			}
		}
	})
}

func TestMiniNodeDatagrams(t *testing.T) {
	miniNodeFixtures(t, func(t *testing.T, f *nodeFixture) {
		// Port 7 also answers from another address. Only Shadowsocks frames say where a datagram came from: a
		// VMess flow cannot tell, here or in sing-box, so there the question is not asked.
		target := "198.51.100.8:9"
		if f.udp != nil {
			target = "198.51.100.8:7"
		}
		c := openFlow(t, f, "udp", target)
		buf := make([]byte, 65535)
		for _, size := range []int{1, 48, 512, 1200, 1372} {
			sent := make([]byte, size)
			_, _ = rand.Read(sent)
			if n, err := c.Write(sent); err != nil || n != size {
				t.Fatalf("%d bytes: %d %v", size, n, err)
			}
			n, err := c.Read(buf)
			if err != nil || !bytes.Equal(buf[:n], sent) {
				t.Fatalf("%d bytes came back as %d (%v)", size, n, err)
			}
		}
		// The reader's buffer need only hold the datagram, not the protocol's overhead.
		if _, err := c.Write([]byte("exact fit")); err != nil {
			t.Fatal(err)
		}
		if n, err := c.Read(buf[:9]); err != nil || string(buf[:n]) != "exact fit" {
			t.Fatalf("a buffer of the datagram's own size: %q %v", buf[:n], err)
		}
		if f.udp == nil {
			return
		}
		// Shadowsocks: datagrams nobody authenticated neither reach the app nor end its flow.
		socket := <-f.sockets
		for _, junk := range [][]byte{{}, {1}, bytes.Repeat([]byte{7}, 60), bytes.Repeat([]byte{9}, 1400)} {
			if _, err := f.udp.WriteTo(junk, socket.LocalAddr()); err != nil {
				t.Fatal(err)
			}
		}
		if _, err := c.Write([]byte("after junk")); err != nil {
			t.Fatal(err)
		}
		if n, err := c.Read(buf); err != nil || string(buf[:n]) != "after junk" {
			t.Fatalf("%q %v", buf[:n], err)
		}
	})
}

func TestMiniNodeRefusals(t *testing.T) {
	wrong := map[string]*nodeFixture{
		"shadowsocks": shadowsocksNode(t, "aes-256-gcm", "one password", "another password"),
		"ss 2022":     shadowsocksNode(t, "2022-blake3-aes-256-gcm", testSS2022Key32, strings.Replace(testSS2022Key32, "AAEC", "BBEC", 1)),
		"vmess":       vmessNode(t, "auto", false, "11111111-2222-4333-8444-555555555555", nil),
	}
	for name, f := range wrong {
		c := openFlow(t, f, "tcp", echoTarget)
		_ = c.SetDeadline(time.Now().Add(700 * time.Millisecond))
		_, _ = c.Write([]byte("hello"))
		n, err := c.Read(make([]byte, 64))
		if n != 0 || err == nil {
			t.Errorf("%s: wrong credentials got %d bytes (%v)", name, n, err)
		}
		if err != nil && strings.Contains(err.Error(), "127.0.0.1") {
			t.Errorf("%s: the error names the node: %v", name, err)
		}
	}
	// A certificate nobody vouches for: no stream, and never a second try without TLS.
	f := vmessNode(t, "auto", true, testVLESSUUID, func(*x509.CertPool) *x509.CertPool { return x509.NewCertPool() })
	if c, err := f.dial(context.Background(), "tcp", echoTarget); err == nil || c != nil {
		t.Fatal("an unverified server was accepted")
	}
	if len(f.sockets) != 1 {
		t.Fatalf("%d connections for one refused handshake", len(f.sockets))
	}
}

// Leaving the network or stopping ends a flow at once, whatever it was doing, and leaves no socket.
func TestMiniNodeAbortAndCancel(t *testing.T) {
	miniNodeFixtures(t, func(t *testing.T, f *nodeFixture) {
		for _, network := range []string{"tcp", "udp"} {
			c := openFlow(t, f, network, echoTarget)
			socket := <-f.sockets
			if _, err := c.Write([]byte("x")); err != nil {
				t.Fatal(err)
			}
			if _, err := c.Read(make([]byte, 16)); err != nil {
				t.Fatal(err)
			}
			blocked := make(chan error, 1)
			go func() { _, err := c.Read(make([]byte, 16)); blocked <- err }()
			time.Sleep(10 * time.Millisecond)
			if err := c.(interface{ Abort() error }).Abort(); err != nil {
				t.Fatal(err)
			}
			select {
			case err := <-blocked:
				if err == nil {
					t.Fatal("a read survived the abort")
				}
			case <-time.After(time.Second):
				t.Fatalf("%s: a blocked read outlived the abort", network)
			}
			if _, err := socket.Write([]byte("x")); err == nil {
				t.Fatalf("%s: the socket is still open", network)
			}
		}
		// Aborted before the request ever left: the waiting read ends too.
		c := openFlow(t, f, "tcp", bannerTarget)
		_ = c.(interface{ Abort() error }).Abort()
		if _, err := c.Read(make([]byte, 1)); err == nil {
			t.Fatal("read after an abort")
		}
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		if _, err := f.dial(ctx, "tcp", echoTarget); !errors.Is(err, context.Canceled) {
			t.Fatal(err)
		}
	})
}
