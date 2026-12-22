//go:build singbox

package engine

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	anytls "github.com/anytls/sing-anytls"
	"github.com/anytls/sing-anytls/padding"
	"github.com/anytls/sing-anytls/session"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/uot"
)

// mini-box's AnyTLS adapter against the server half of the library sing-box uses: over loopback sockets for the
// protocol, and over pipes on a virtual clock for how long connections live.

const (
	goodbyeTarget = "198.51.100.8:81" // answers and ends the flow
	endlessTarget = "198.51.100.8:82" // never stops sending
	slowTarget    = "198.51.100.8:83" // answers in four parts, three seconds apart
)

type anyTLSService struct{ *nodeService }

// anyTLSLibrary skips a test that runs the library's flows in a race build. The library sets a flow's error without a
// lock when the connection ends, while a write may be reading it; sing-box has the same. The regression runs these
// tests in a race build by themselves, with LINKFLOW_ANYTLS_RACE set, and accepts only reports whose two ends are both
// inside the library.
func anyTLSLibrary(t *testing.T) {
	t.Helper()
	if raceBuild := miniRealityLinked && !miniVisionLinked; raceBuild && os.Getenv("LINKFLOW_ANYTLS_RACE") == "" {
		t.Skip("the AnyTLS library is not free of races")
	}
}

func (s anyTLSService) NewConnectionEx(_ context.Context, c net.Conn, _, dst M.Socksaddr, _ N.CloseHandlerFunc) {
	if c.(*session.Stream).HandshakeSuccess() != nil {
		return
	}
	switch {
	case dst.Fqdn == uot.MagicAddress:
		request, err := uot.ReadRequest(c)
		if err != nil {
			_ = c.Close()
			return
		}
		s.packets(uot.NewConn(c, *request))
	case dst.String() == goodbyeTarget:
		_, _ = c.Write([]byte("goodbye"))
		_ = c.Close()
	case dst.String() == endlessTarget:
		defer c.Close()
		for b := make([]byte, 16<<10); ; {
			if _, err := c.Write(b); err != nil {
				return
			}
		}
	case dst.String() == slowTarget:
		for range 4 {
			time.Sleep(3 * time.Second)
			_, _ = c.Write([]byte("part"))
		}
		_ = c.Close()
	default:
		s.serve(c, dst)
	}
}

type anyTLSNode struct {
	*miniAnyTLSOutbound
	service *nodeService
	sockets atomic.Int32
	hello   atomic.Pointer[tls.ClientHelloInfo]
	far     struct {
		sync.Mutex
		conns []net.Conn
	}
	near []net.Conn // the client's ends, under the same lock
}

// cut ends every connection from the server's side, as a restart does.
func (n *anyTLSNode) cut() {
	n.far.Lock()
	defer n.far.Unlock()
	for _, c := range n.far.conns {
		_ = c.Close()
	}
	n.far.conns = nil
}

func (n *anyTLSNode) accept(t testing.TB, certificate tls.Certificate, scheme []byte, alpn []string) func(net.Conn) {
	t.Helper()
	service, err := anytls.NewService(anytls.ServiceConfig{PaddingScheme: scheme, Users: []anytls.User{{Name: "fixture", Password: "synthetic password"}},
		Handler: anyTLSService{n.service}, Logger: logger.NOP()})
	if err != nil {
		t.Fatal(err)
	}
	config := &tls.Config{Certificates: []tls.Certificate{certificate}, NextProtos: alpn, SessionTicketsDisabled: true,
		GetConfigForClient: func(h *tls.ClientHelloInfo) (*tls.Config, error) { n.hello.Store(h); return nil, nil }}
	return func(raw net.Conn) {
		defer raw.Close()
		n.far.Lock()
		n.far.conns = append(n.far.conns, raw)
		n.far.Unlock()
		c := tls.Server(raw, config)
		if c.Handshake() != nil {
			return
		}
		_ = service.NewConnection(context.Background(), c, M.Socksaddr{}, nil)
	}
}

func anyTLSOptions(change func(*miniAnyTLSOptions)) miniAnyTLSOptions {
	node, _ := parseMiniServer("node.example.test", 443)
	o := miniAnyTLSOptions{Server: node, ServerName: "tls.example.test", Password: "synthetic password"}
	if change != nil {
		change(&o)
	}
	return o
}

func startAnyTLSNode(t *testing.T, o miniAnyTLSOptions, scheme []byte, trust func(*x509.CertPool) *x509.CertPool) *anyTLSNode {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	certificate, pool := testCertificate(t, "tls.example.test")
	n := &anyTLSNode{service: &nodeService{}}
	var alpn []string
	if o.ALPN != "" {
		alpn = []string{"h2"}
	}
	serve := n.accept(t, certificate, scheme, alpn)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go serve(c)
		}
	}()
	if trust != nil {
		pool = trust(pool)
	}
	if n.miniAnyTLSOutbound, err = newMiniAnyTLSOutbound(o, func(ctx context.Context, network, address string) (net.Conn, error) {
		if network != "tcp" || address != "node.example.test:443" {
			t.Errorf("the adapter dialed %s %s", network, address)
			return nil, errors.New("unexpected address")
		}
		n.sockets.Add(1)
		c, err := new(net.Dialer).DialContext(ctx, "tcp", ln.Addr().String())
		if err == nil {
			n.far.Lock()
			n.near = append(n.near, c)
			n.far.Unlock()
		}
		return c, err
	}, pool); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(n.close)
	return n
}

func (n *anyTLSNode) flowTo(t testing.TB, network, target string) net.Conn {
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

func (n *anyTLSNode) echo(t testing.TB, c net.Conn, text string) {
	t.Helper()
	if _, err := c.Write([]byte(text)); err != nil {
		t.Fatal(err)
	}
	got := make([]byte, len(text))
	if _, err := io.ReadFull(c, got); err != nil || string(got) != text {
		t.Fatalf("%q %v", got, err)
	}
}

type anyTLSVariant struct {
	change func(*miniAnyTLSOptions)
	scheme []byte
}

func anyTLSVariants() map[string]anyTLSVariant {
	v := map[string]anyTLSVariant{
		"plain":           {nil, padding.DefaultPaddingScheme},
		"server's scheme": {nil, []byte("stop=4\n0=700-900\n1=50-60\n2=1000-2000,c,200-300\n3=9-9")},
		"alpn":            {func(o *miniAnyTLSOptions) { o.ALPN = "h2,http/1.1" }, padding.DefaultPaddingScheme},
	}
	if miniRealityLinked {
		v["chrome"] = anyTLSVariant{func(o *miniAnyTLSOptions) { o.ALPN, o.Fingerprint = "h2,http/1.1", "chrome" }, padding.DefaultPaddingScheme}
		v["firefox"] = anyTLSVariant{func(o *miniAnyTLSOptions) { o.Fingerprint = "firefox" }, padding.DefaultPaddingScheme}
	}
	return v
}

func TestMiniAnyTLSStreams(t *testing.T) {
	anyTLSLibrary(t)
	for name, v := range anyTLSVariants() {
		t.Run(name, func(t *testing.T) {
			n := startAnyTLSNode(t, anyTLSOptions(v.change), v.scheme, nil)
			for range 5 {
				c := n.flowTo(t, "tcp", echoTarget)
				n.echo(t, c, "hello")
				_ = c.Close()
			}
			if got := n.sockets.Load(); got != 1 {
				t.Fatalf("%d connections for flows one after another", got)
			}
			var flows sync.WaitGroup
			for range 8 {
				flows.Go(func() {
					c, err := n.connect(context.Background(), "tcp", echoTarget)
					if err != nil {
						t.Error(err)
						return
					}
					defer c.Close()
					_ = c.SetDeadline(time.Now().Add(20 * time.Second))
					payload := make([]byte, 1<<20) // in one write, far more than a frame holds
					_, _ = rand.Read(payload)
					go func() { _, _ = c.Write(payload) }()
					got := make([]byte, len(payload))
					if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, payload) {
						t.Errorf("a megabyte each way: %v, equal=%t", err, bytes.Equal(got, payload))
					}
				})
			}
			flows.Wait()
			if got := n.sockets.Load(); got > 8 {
				t.Fatalf("%d connections for 8 flows at once", got)
			}

			line := make([]byte, 9)
			if _, err := io.ReadFull(n.flowTo(t, "tcp", bannerTarget), line); err != nil || string(line) != "220 ready" {
				t.Fatalf("a server that speaks first: %q %v", line, err)
			}
			// The server's end of a flow is an end, not an error.
			if all, err := io.ReadAll(n.flowTo(t, "tcp", goodbyeTarget)); err != nil || string(all) != "goodbye" {
				t.Fatalf("%q %v", all, err)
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
			_ = c.Close()

			// A download given up halfway leaves nothing behind for the next flow on the connection.
			before := n.sockets.Load()
			c = n.flowTo(t, "tcp", endlessTarget)
			if _, err := io.CopyN(io.Discard, c, 1<<20); err != nil {
				t.Fatal(err)
			}
			_ = c.Close()
			c = n.flowTo(t, "tcp", echoTarget)
			n.echo(t, c, "clean")
			if got := n.sockets.Load(); got != before {
				t.Errorf("%d new connections", got-before)
			}

			// A connection that breaks is an error, not an end, and the next flow does not suffer from it.
			n.far.Lock()
			for _, c := range n.near {
				_ = c.Close()
			}
			n.far.Unlock()
			if _, err := c.Read(make([]byte, 1)); !errors.Is(err, io.ErrUnexpectedEOF) {
				t.Fatalf("a broken connection: %v", err)
			}
			n.echo(t, n.flowTo(t, "tcp", echoTarget), "again")
		})
	}
}

func TestMiniAnyTLSDatagrams(t *testing.T) {
	anyTLSLibrary(t)
	n := startAnyTLSNode(t, anyTLSOptions(nil), padding.DefaultPaddingScheme, nil)
	c := n.flowTo(t, "udp", "198.51.100.8:9")
	buf := make([]byte, 65535)
	for _, size := range []int{1, 48, 512, 1200, 1372, 9000, 16000} {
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
	_ = c.Close()
	n.echo(t, n.flowTo(t, "tcp", echoTarget), "after UDP")
	if got := n.sockets.Load(); got != 1 {
		t.Fatalf("%d connections", got)
	}
}

func TestMiniAnyTLSRefusals(t *testing.T) {
	anyTLSLibrary(t)
	fingerprints := []string{""}
	if miniRealityLinked {
		fingerprints = append(fingerprints, "chrome")
	}
	for _, fingerprint := range fingerprints {
		for name, run := range map[string]struct {
			change func(*miniAnyTLSOptions)
			trust  func(*x509.CertPool) *x509.CertPool
			late   bool // a wrong password has no reply: the server closes the connection
		}{
			"password":  {change: func(o *miniAnyTLSOptions) { o.Password = "another" }, late: true},
			"name":      {change: func(o *miniAnyTLSOptions) { o.ServerName = "other.example.test" }},
			"authority": {trust: func(*x509.CertPool) *x509.CertPool { return x509.NewCertPool() }},
		} {
			t.Run(name+" "+fingerprint, func(t *testing.T) {
				n := startAnyTLSNode(t, anyTLSOptions(func(o *miniAnyTLSOptions) {
					o.Fingerprint = fingerprint
					if run.change != nil {
						run.change(o)
					}
				}), padding.DefaultPaddingScheme, run.trust)
				c, err := n.connect(t.Context(), "tcp", echoTarget)
				if err == nil {
					if !run.late {
						t.Fatal("an unverified server was accepted")
					}
					defer c.Close()
					_ = c.SetDeadline(time.Now().Add(5 * time.Second))
					_, _ = c.Write([]byte("hello"))
					_, err = c.Read(make([]byte, 16))
				}
				if err == nil || strings.Contains(err.Error(), "127.0.0.1") || strings.Contains(err.Error(), "example") {
					t.Fatalf("%v", err)
				}
				if n.sockets.Load() != 1 {
					t.Errorf("%d connections for one refusal", n.sockets.Load())
				}
			})
		}
	}
}

// The node sees the client hello it was meant to see: a browser's when the node asks for one, Go's otherwise.
func TestMiniAnyTLSClientHello(t *testing.T) {
	anyTLSLibrary(t)
	grease := func(h *tls.ClientHelloInfo) bool {
		return slices.ContainsFunc(h.CipherSuites, func(c uint16) bool { return c&0x0f0f == 0x0a0a })
	}
	for name, v := range anyTLSVariants() {
		o := anyTLSOptions(v.change)
		n := startAnyTLSNode(t, o, v.scheme, nil)
		n.echo(t, n.flowTo(t, "tcp", echoTarget), "hello")
		h := n.hello.Load()
		if h.ServerName != "tls.example.test" || grease(h) != (o.Fingerprint == "chrome") {
			t.Errorf("%s: name %q, grease=%t", name, h.ServerName, grease(h))
		}
		if o.ALPN != "" && strings.Join(h.SupportedProtos, ",") != o.ALPN {
			t.Errorf("%s: ALPN %q", name, h.SupportedProtos)
		}
	}
}

// pipeSocket counts what the adapter does with its connections.
type pipeWire struct{ writes, open atomic.Int32 }

type pipeSocket struct {
	net.Conn
	wire *pipeWire
	once sync.Once
}

func (s *pipeSocket) Write(p []byte) (int, error) { s.wire.writes.Add(1); return s.Conn.Write(p) }
func (s *pipeSocket) Close() error {
	s.once.Do(func() { s.wire.open.Add(-1) })
	return s.Conn.Close()
}

func anyTLSBubble(t *testing.T, run func(t *testing.T, n *anyTLSNode, wire *pipeWire)) {
	t.Helper()
	synctest.Test(t, func(t *testing.T) {
		certificate, pool := testCertificate(t, "tls.example.test")
		n, wire := &anyTLSNode{service: &nodeService{}}, &pipeWire{}
		serve := n.accept(t, certificate, padding.DefaultPaddingScheme, nil)
		var err error
		if n.miniAnyTLSOutbound, err = newMiniAnyTLSOutbound(anyTLSOptions(nil), func(context.Context, string, string) (net.Conn, error) {
			near, far := net.Pipe()
			go serve(far)
			n.sockets.Add(1)
			wire.open.Add(1)
			return &pipeSocket{Conn: near, wire: wire}, nil
		}, pool); err != nil {
			t.Fatal(err)
		}
		run(t, n, wire)
		n.close()
		time.Sleep(time.Minute) // everything the library started ends by itself
	})
}

func TestMiniAnyTLSIsSilentWithoutTraffic(t *testing.T) {
	anyTLSLibrary(t)
	anyTLSBubble(t, func(t *testing.T, n *anyTLSNode, wire *pipeWire) {
		c := n.flowTo(t, "tcp", echoTarget)
		n.echo(t, c, "hello")
		_ = c.Close()
		time.Sleep(5 * time.Second)
		c = n.flowTo(t, "tcp", echoTarget)
		n.echo(t, c, "hello")
		_ = c.Close()
		time.Sleep(time.Second)
		before := wire.writes.Load()
		time.Sleep(8 * time.Hour)
		if sent := wire.writes.Load() - before; sent > 2 || wire.open.Load() != 0 || n.sockets.Load() != 1 || n.timer != nil {
			t.Fatalf("8 hours without a flow: %d writes, %d open sockets of %d, timer %v", sent, wire.open.Load(), n.sockets.Load(), n.timer)
		}
		// A push connection that is silent for hours costs nothing either, and still works.
		c = n.flowTo(t, "tcp", echoTarget)
		_ = c.SetDeadline(time.Time{})
		n.echo(t, c, "hello")
		before = wire.writes.Load()
		time.Sleep(8 * time.Hour)
		if sent := wire.writes.Load() - before; sent != 0 {
			t.Errorf("%d writes on a silent connection", sent)
		}
		n.echo(t, c, "still there")
		_ = c.Close()
	})
}

func TestMiniAnyTLSFirstRequestAfterAGap(t *testing.T) {
	anyTLSLibrary(t)
	anyTLSBubble(t, func(t *testing.T, n *anyTLSNode, _ *pipeWire) {
		next := func(what string, sockets int32) {
			t.Helper()
			start := time.Now()
			c := n.flowTo(t, "tcp", echoTarget)
			n.echo(t, c, "request")
			_ = c.Close()
			if took := time.Since(start); took > time.Second || n.sockets.Load() != sockets {
				t.Fatalf("%s: %v, %d connections, want %d", what, took, n.sockets.Load(), sockets)
			}
			time.Sleep(time.Second)
		}
		next("first", 1)
		next("a moment later", 1)
		n.cut()
		next("the server restarted", 2)
		n.now = func() time.Time { return time.Now().Add(5 * time.Minute) }
		next("the device slept", 3)
		n.moved()
		next("another network", 4)
	})
}

// Neither AnyTLS nor QUIC streams can tell the node that the client has finished sending. A reply still arrives in
// full, however slowly, and a flow with nothing more to come gives its connection back soon.
func TestMiniAnyTLSAfterTheClientFinished(t *testing.T) {
	anyTLSLibrary(t)
	anyTLSBubble(t, func(t *testing.T, n *anyTLSNode, _ *pipeWire) {
		finish := func(target string) net.Conn {
			t.Helper()
			c := n.flowTo(t, "tcp", target)
			_ = c.SetDeadline(time.Time{})
			if err := c.(interface{ CloseWrite() error }).CloseWrite(); !errors.Is(err, errors.ErrUnsupported) {
				t.Fatal(err)
			}
			if err := c.SetReadDeadline(time.Now().Add(30 * time.Second)); err != nil { // as the relay does
				t.Fatal(err)
			}
			return c
		}
		c := finish(slowTarget)
		if all, err := io.ReadAll(c); err != nil || string(all) != "partpartpartpart" {
			t.Fatalf("%q %v", all, err)
		}
		_ = c.Close()
		c = finish(echoTarget)
		start := time.Now()
		if _, err := c.Read(make([]byte, 1)); !errors.Is(err, os.ErrDeadlineExceeded) || time.Since(start) != miniTailQuiet {
			t.Fatalf("%v after %v", err, time.Since(start))
		}
		_ = c.Close()
		c = n.flowTo(t, "tcp", echoTarget)
		n.echo(t, c, "next")
		_ = c.Close()
		if n.sockets.Load() > 2 {
			t.Fatalf("%d connections", n.sockets.Load())
		}
	})
}
