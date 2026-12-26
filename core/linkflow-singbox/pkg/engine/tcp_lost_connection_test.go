//go:build singbox && linux

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/anytls/sing-anytls/padding"
	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/anytls"
	"github.com/sagernet/sing-box/route"
	"github.com/sagernet/sing-box/transport/v2rayhttp"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	"golang.org/x/net/http2"
	"golang.org/x/sys/unix"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// tcpNode is a node on loopback whose connections can lose their line without a word, as a NAT that forgets them does: the
// kernel drops their packets on both sides, and neither side hears of it. New connections are not touched.
type tcpNode struct {
	*sleepNode
	tickets  bool
	port     int
	mu       sync.Mutex
	accepted []*net.TCPConn
}

func (n *tcpNode) count() int {
	n.mu.Lock()
	defer n.mu.Unlock()
	return len(n.accepted)
}

func (n *tcpNode) listen(t *testing.T, serve func(net.Conn)) {
	t.Helper()
	var config net.ListenConfig
	config.SetMultipathTCP(false) // the option that cuts a line is one of plain TCP
	ln, err := config.Listen(t.Context(), "tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	n.port = ln.Addr().(*net.TCPAddr).Port
	ended := make(chan struct{})
	t.Cleanup(func() {
		ln.Close()
		<-ended // until then one more may be let in
		for _, c := range n.accepted {
			_ = c.SetLinger(0)
			_ = c.Close()
		}
	})
	go func() {
		defer close(ended)
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			n.mu.Lock()
			n.accepted = append(n.accepted, c.(*net.TCPConn))
			n.mu.Unlock()
			n.open.Add(1)
			go func() { defer n.open.Add(-1); serve(c) }()
		}
	}()
}

type tcpSockets int

const (
	nearSockets tcpSockets = 1 << iota // the phone's
	farSockets                         // the node's
	doorSocket                         // where the node takes new ones
)

func (n *tcpNode) sockets(which tcpSockets, do func(fd int)) {
	entries, _ := os.ReadDir("/proc/self/fd")
	for _, e := range entries {
		if fd, _ := strconv.Atoi(e.Name()); n.has(fd, which) {
			do(fd)
		}
	}
}

func (n *tcpNode) has(fd int, which tcpSockets) bool {
	port := func(a unix.Sockaddr, err error) int {
		if v, ok := a.(*unix.SockaddrInet4); ok && err == nil {
			return v.Port
		}
		return 0
	}
	near, far := port(unix.Getsockname(fd)), port(unix.Getpeername(fd))
	kind, err := unix.GetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_TYPE)
	return err == nil && kind == unix.SOCK_STREAM && (far == n.port && which&nearSockets != 0 ||
		near == n.port && far != 0 && which&farSockets != 0 || near == n.port && far == 0 && which&doorSocket != 0)
}

// cut has the kernel drop what these sockets get, before it looks at it: a packet on loopback has a TTL of 64. Meanwhile
// another test may have opened a socket of its own under the same number: that one gets everything again.
func (n *tcpNode) cut(t *testing.T, which tcpSockets) {
	n.sockets(which, func(fd int) {
		err := unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_MINTTL, 255)
		if !n.has(fd, which) {
			_ = unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_MINTTL, 0)
		} else if err != nil {
			t.Error(err)
		}
	})
}

func (n *tcpNode) join(which tcpSockets) {
	n.sockets(which, func(fd int) { _ = unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_MINTTL, 0) })
}

// forget: the NAT forgets every connection there is.
func (n *tcpNode) forget(t *testing.T) { n.cut(t, nearSockets|farSockets) }

// restart: the node loses them all, and could not say so.
func (n *tcpNode) restart(t *testing.T) {
	n.cut(t, nearSockets)
	n.mu.Lock()
	for _, c := range n.accepted {
		_ = c.SetLinger(0)
		_ = c.Close()
	}
	n.mu.Unlock()
	time.Sleep(20 * time.Millisecond)
	n.join(nearSockets)
}

type tcpKind struct {
	name     string
	document string // the App's
	kind     string
	change   func(node map[string]any)
	serve    func(t *testing.T, n *tcpNode) func(net.Conn)
	shared   bool            // requests share connections to the node
	mini     miniNodeRequest // the same for mini-box, or nothing if it does not have this kind
}

func transportKind(name, kind string, v transportVariant, change func(map[string]any)) tcpKind {
	v.protocol = kind
	mini := miniNodeRequest{Protocol: kind, Flow: v.flow, miniWebsocket: v.ws, miniGRPC: v.grpc}
	switch kind {
	case "trojan":
		mini.Name, mini.Password = "tls.example.test", "synthetic password"
		if v.grpc.On {
			mini = miniNodeRequest{}
		}
	case "vless":
		mini.Name, mini.UUID, mini.TLS = "tls.example.test", testVLESSUUID, true
	case "vmess":
		mini.UUID, mini.Security = testVLESSUUID, "auto"
	}
	document := map[string]string{"trojan": "trojan", "vless": "vless REALITY vision", "vmess": "vmess in the clear"}[kind]
	return tcpKind{name: name, document: document, kind: kind, change: change, mini: mini, shared: v.grpc.On, serve: func(t *testing.T, n *tcpNode) func(net.Conn) {
		side := startTransport(t, v)
		// Ticket support alone does not tell us if a session resumed.
		// Record only completed handshakes on this simulated node.
		if v.tls && os.Getenv("LINKFLOW_COUNT_TLS") == "1" {
			var full, resumed atomic.Uint64
			side.observeTLS = func(reused bool) {
				if reused {
					resumed.Add(1)
				} else {
					full.Add(1)
				}
			}
			t.Cleanup(func() { t.Logf("node-tls full=%d resumed=%d", full.Load(), resumed.Load()) })
		}
		side.certificate, side.service.other, side.service.deaf = n.certificate, n.service.other, n.service.deaf
		return side.acceptWithTickets(v, n.tickets)
	}}
}

func tcpKinds() []tcpKind {
	transport := func(values map[string]any) func(map[string]any) {
		return func(o map[string]any) { o["transport"] = values }
	}
	plainTLS := func(o map[string]any) {
		o["tls"] = map[string]any{"enabled": true, "server_name": "tls.example.test"}
		delete(o, "flow")
	}
	kinds := []tcpKind{
		transportKind("trojan", "trojan", transportVariant{tls: true}, nil),
		transportKind("trojan ws", "trojan", transportVariant{tls: true, ws: miniWebsocket{Path: "/plain/ws"}}, transport(map[string]any{"type": "ws", "path": "/plain/ws"})),
		transportKind("trojan grpc", "trojan", transportVariant{tls: true, grpc: miniGRPC{On: true, Service: "svc"}}, transport(map[string]any{"type": "grpc", "service_name": "svc"})),
		transportKind("vless", "vless", transportVariant{tls: true}, plainTLS),
		transportKind("vless vision", "vless", transportVariant{tls: true, flow: miniVisionFlow}, func(o map[string]any) { plainTLS(o); o["flow"] = miniVisionFlow }),
		transportKind("vless grpc", "vless", transportVariant{tls: true, grpc: miniGRPC{On: true, Service: "svc"}}, func(o map[string]any) {
			plainTLS(o)
			o["transport"] = map[string]any{"type": "grpc", "service_name": "svc"}
		}),
		transportKind("vmess", "vmess", transportVariant{}, nil),
		{name: "shadowsocks", document: "shadowsocks", kind: "shadowsocks",
			mini: miniNodeRequest{Protocol: "shadowsocks", Method: "aes-256-gcm", Password: "synthetic password"}, serve: func(t *testing.T, n *tcpNode) func(net.Conn) {
				server, err := shadowsocksServer("aes-256-gcm", "synthetic password", n.service)
				if err != nil {
					t.Fatal(err)
				}
				return func(c net.Conn) { defer c.Close(); _ = server.NewConnection(context.Background(), c, M.Metadata{}) }
			}},
		{name: "anytls", document: "anytls", kind: "anytls", shared: true, change: func(o map[string]any) {
			plainTLS(o)
			o["idle_session_check_interval"], o["idle_session_timeout"] = "6s", "6s" // else 30: see TestAskedBackupKeepsNoConnection
		},
			mini: miniNodeRequest{Protocol: "anytls", Name: "tls.example.test", Password: "synthetic password"}, serve: func(t *testing.T, n *tcpNode) func(net.Conn) {
				return (&anyTLSNode{service: n.service}).accept(t, n.certificate, padding.DefaultPaddingScheme, nil)
			}},
	}
	if !miniVisionLinked { // the library cannot run it in this build
		kinds = slices.DeleteFunc(kinds, func(k tcpKind) bool { return strings.Contains(k.name, "vision") })
	}
	return append(kinds, tcpKind{name: "vless http", document: "vless over http", kind: "vless", shared: true, change: func(o map[string]any) {
		plainTLS(o)
		o["transport"] = map[string]any{"type": "http", "path": "/p"}
	}, serve: serveVLESSOverHTTP})
}

func serveVLESSOverHTTP(t *testing.T, n *tcpNode) func(net.Conn) {
	side := startTransport(t, transportVariant{protocol: "vless", tls: true})
	side.service.other, side.service.deaf = n.service.other, n.service.deaf
	node, err := v2rayhttp.NewServer(context.Background(), logger.NOP(), option.V2RayHTTPOptions{Path: "/p"}, nil, websocketHandler(side.serve))
	if err != nil {
		t.Fatal(err)
	}
	return func(raw net.Conn) {
		c := tls.Server(raw, &tls.Config{Certificates: []tls.Certificate{n.certificate}, NextProtos: []string{"h2"}})
		defer c.Close()
		if c.Handshake() != nil {
			return
		}
		base, server := &http.Server{}, &http2.Server{}
		if http2.ConfigureServer(base, server) == nil {
			server.ServeConn(c, &http2.ServeConnOpts{BaseConfig: base, Handler: node})
		}
	}
}

// tcpPhone is either core with one node, asked as the App's TUN asks it.
type tcpPhone struct {
	*tcpNode
	core string
	look func(name string, patience time.Duration) error
	open func(t *testing.T, address string) net.Conn
	sing *sleepingCore // nil with mini-box
	mini *minibox.Engine
}

// eachTCPNode runs a test for every kind of node in both cores, at the same time.
func eachTCPNode(t *testing.T, run func(t *testing.T, k tcpKind, p *tcpPhone)) {
	t.Helper()
	miniTestProtector(t, func(int) int32 { return 0 }) // for all of them: it is the process's
	t.Run("nodes", func(t *testing.T) {
		for _, k := range tcpKinds() {
			for _, core := range []string{"sing-box", "mini-box"} {
				if core == "mini-box" && k.mini.Protocol == "" {
					continue
				}
				t.Run(core+" "+k.name, func(t *testing.T) {
					t.Parallel()
					run(t, k, openTCPPhone(t, k, core))
				})
			}
		}
	})
}

func startTCPNode(t *testing.T, k tcpKind) *tcpNode {
	t.Helper()
	n := &tcpNode{sleepNode: newSleepNode(t)}
	other := n.service.other
	n.service.other = func(c net.Conn, to M.Socksaddr) {
		switch to.String() {
		case thinkingTarget:
			b := make([]byte, 100)
			k, _ := c.Read(b)
			time.Sleep(9 * time.Second)
			_, _ = c.Write(b[:k])
		case stuckTarget:
			time.Sleep(8 * time.Second)
			if n, _ := io.CopyN(io.Discard, struct{ io.Reader }{c}, stuckBytes); n == stuckBytes {
				_, _ = c.Write([]byte("all of it"))
			}
		default:
			other(c, to)
		}
	}
	n.listen(t, k.serve(t, n))
	return n
}

func openTCPPhone(t *testing.T, k tcpKind, core string) *tcpPhone {
	t.Helper()
	n := startTCPNode(t, k)
	p := &tcpPhone{tcpNode: n, core: core}
	if core == "sing-box" {
		c := openSleeping(t, n.documentOf(t, k.document, k.kind, n.port, k.change), nil)
		p.sing, p.look, p.open = c, c.lookup, c.open
		return p
	}
	q := k.mini
	q.Server, q.Port = "203.0.113.7", uint16(n.port) // no node of the App's is on loopback
	node, ok := miniNode(q)
	if !ok {
		t.Fatal("no such node in mini-box")
	}
	roots := x509.NewCertPool()
	n.trusted(t, roots)
	links := loopbackLinks()
	proxy, err := links.outbound(node, roots)
	if err != nil {
		t.Fatal(err)
	}
	p.overMini(t, links, minibox.Outbounds{Proxy: proxy}, roots)
	return p
}

func (n *sleepNode) trusted(t *testing.T, roots *x509.CertPool) {
	t.Helper()
	for _, c := range []tls.Certificate{n.certificate, n.resolver} {
		certificate, err := x509.ParseCertificate(c.Certificate[0])
		if err != nil {
			t.Fatal(err)
		}
		roots.AddCert(certificate)
	}
}

// loopbackLinks finds the nodes of a document, all of them at 203.0.113.7, on loopback.
func loopbackLinks() *miniNodeLinks {
	return &miniNodeLinks{dial: func(ctx context.Context, network, address string) (net.Conn, error) {
		return miniProtectedDial(ctx, network, strings.Replace(address, "203.0.113.7", "127.0.0.1", 1))
	}}
}

// overMini runs the phone on mini-box with these outbounds.
func (p *tcpPhone) overMini(t *testing.T, links *miniNodeLinks, out minibox.Outbounds, roots *x509.CertPool) {
	t.Helper()
	t.Cleanup(links.close)
	out.Direct = miniProtectedDial
	e, err := minibox.Open(minibox.Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("8.8.8.8:853"), ProxyDNSTLS: true,
		IPv4Only: true, Roots: roots}, out)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = e.Close() })
	p.mini = e
	p.look = func(name string, patience time.Duration) error {
		ctx, cancel := context.WithTimeout(context.Background(), patience)
		defer cancel()
		q, _ := new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA).Pack()
		_, err := e.ExchangeDNS(ctx, q)
		return err
	}
	p.open = func(t *testing.T, address string) net.Conn {
		t.Helper()
		c, err := e.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort(address), "")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { c.Close() })
		_ = c.SetDeadline(time.Now().Add(60 * time.Second))
		return c
	}
}

const (
	stuckTarget = "203.0.113.9:90" // takes nothing for eight seconds, then everything, and counts it
	stuckBytes  = 12 << 20
)

func (p *tcpPhone) ask(t *testing.T, name string, limit time.Duration) (took time.Duration) {
	t.Helper()
	begin := time.Now()
	if err := p.look(name, 10*time.Second); err != nil {
		t.Errorf("%s: %v after %v", name, err, time.Since(begin))
	} else if took = time.Since(begin); took > limit {
		t.Errorf("%s took %v, want at most %v", name, took, limit)
	}
	return took
}

// asksBefore asks until a question goes over the connection of the one before. With its first question sing-box finds out on
// another connection whether the resolver answers several on one, and nobody waits for that: a node that dies meanwhile
// leaves one more question without an answer.
func (p *tcpPhone) asksBefore(t *testing.T) {
	t.Helper()
	for i := range 100 {
		before := p.resolving.Load()
		p.ask(t, fmt.Sprintf("before%d.example.com", i), 5*time.Second)
		if p.resolving.Load() == before {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("every question takes a connection of its own")
}

func (p *tcpPhone) flow(t *testing.T, target, text string) net.Conn {
	t.Helper()
	c := p.open(t, target)
	go func() { _, _ = c.Write([]byte(text)) }()
	return c
}

// comes waits for text on a connection that has to live.
func comes(t *testing.T, c net.Conn, text string, limit time.Duration) (took time.Duration) {
	t.Helper()
	begin := time.Now()
	_ = c.SetReadDeadline(begin.Add(limit))
	got := make([]byte, len(text))
	if n, err := io.ReadFull(c, got); err != nil || string(got) != text {
		t.Errorf("%q %v after %v, want %q", got[:n], err, time.Since(begin), text)
	}
	return time.Since(begin)
}

// told waits for the end of a connection that is lost.
func told(t *testing.T, c net.Conn, what string, limit time.Duration) (took time.Duration) {
	t.Helper()
	begin := time.Now()
	_ = c.SetReadDeadline(begin.Add(limit))
	n, err := c.Read(make([]byte, 100))
	if took = time.Since(begin); n != 0 || err == nil || errors.Is(err, os.ErrDeadlineExceeded) {
		t.Errorf("%s: %d bytes and %v after %v, want the end of the connection", what, n, err, took)
	}
	return took
}

// inUse is a phone that has asked names, enough for the resolver's connection to be shared, and has these connections: one
// that is written to, one that waits for its first answer, and one that only listens.
func (p *tcpPhone) inUse(t *testing.T) (standing, waiting, idle net.Conn) {
	t.Helper()
	for i := range 3 {
		p.ask(t, fmt.Sprintf("before%d.example.com", i), 5*time.Second)
		time.Sleep(100 * time.Millisecond)
	}
	standing, idle = p.flow(t, echoTarget, "standing"), p.flow(t, echoTarget, "idle")
	comes(t, standing, "standing", 5*time.Second)
	comes(t, idle, "idle", 5*time.Second)
	waiting = p.flow(t, thinkingTarget, "a hard question")
	spare := p.flow(t, echoTarget, "spare") // AnyTLS keeps its connection for the next request
	comes(t, spare, "spare", 5*time.Second)
	_ = spare.Close()
	time.Sleep(300 * time.Millisecond)
	return standing, waiting, idle
}

// The NAT forgets the connections. The kernel went on repeating for a quarter of an hour what was sent on them: nobody was
// told, the first new name took until its patience was over, and a node whose requests share a connection (gRPC, HTTP/2) did
// nothing at all any more.
func TestLostTCPConnectionIsFound(t *testing.T) {
	eachTCPNode(t, func(t *testing.T, k tcpKind, p *tcpPhone) {
		standing, waiting, idle := p.inUse(t)
		// The one that listens was heard last. So it is asked as one that may be lost too, not as the oldest.
		_, _ = idle.Write([]byte("idle again"))
		comes(t, idle, "idle again", 5*time.Second)
		time.Sleep(300 * time.Millisecond)
		before := p.count()
		p.forget(t)
		var all sync.WaitGroup
		all.Go(func() {
			t.Logf("a new name after %v", p.ask(t, "new.example.com", 5*time.Second).Round(time.Millisecond))
		})
		all.Go(func() {
			begin, failed := time.Now(), 0
			for ; ; failed++ {
				page := p.flow(t, echoTarget, "a page")
				_ = page.SetReadDeadline(begin.Add(8 * time.Second))
				_, err := io.ReadFull(page, make([]byte, len("a page")))
				if err == nil {
					break
				}
				if !k.shared || errors.Is(err, os.ErrDeadlineExceeded) {
					t.Errorf("a new page: %v after %v", err, time.Since(begin))
					return
				} // else it had got a connection that was lost, and is loaded again
			}
			t.Logf("a new page after %v and %d failures", time.Since(begin).Round(time.Millisecond), failed)
		})
		all.Go(func() {
			go func() { _, _ = standing.Write([]byte("hello?")) }()
			t.Logf("the standing connection was told after %v", told(t, standing, "standing", 6*time.Second).Round(time.Millisecond))
		})
		all.Go(func() {
			t.Logf("a request under way after %v", told(t, waiting, "under way", 11*time.Second).Round(time.Millisecond))
		})
		all.Go(func() {
			t.Logf("one that listens after %v", told(t, idle, "listening", 11*time.Second).Round(time.Millisecond))
		})
		all.Wait()
		time.Sleep(200 * time.Millisecond)
		// For the page, for the resolver (sing-box tries whether it may share one) and four of the watch.
		if n := p.count() - before; n > 10 {
			t.Errorf("%d new connections to the node", n)
		}
		after := p.count()
		time.Sleep(2 * time.Second)
		comes(t, p.flow(t, echoTarget, "later"), "later", time.Second)
		if n := p.count() - after; n > 1 {
			t.Errorf("%d new connections to the node when all was over", n)
		}
	})
}

// A lift, a tunnel, a bad cell: nothing gets through for a while, and new connections do before the old ones have said
// anything again. All of them live on.
func TestGapKeepsTCPConnections(t *testing.T) {
	eachTCPNode(t, func(t *testing.T, k tcpKind, first *tcpPhone) {
		for _, gap := range []time.Duration{4 * time.Second, 8 * time.Second, 12 * time.Second} {
			t.Run(gap.String(), func(t *testing.T) {
				t.Parallel()
				p := openTCPPhone(t, k, first.core)
				standing, waiting, idle := p.inUse(t)
				p.cut(t, nearSockets|farSockets|doorSocket)
				go func() { _, _ = standing.Write([]byte("during the gap")) }()
				time.Sleep(gap)
				p.join(nearSockets | farSockets | doorSocket)
				comes(t, standing, "during the gap", gap+3*time.Second) // the kernel's own pace
				comes(t, waiting, "a hard question", 15*time.Second)
				time.Sleep(4 * time.Second)
				for _, c := range []net.Conn{standing, idle} {
					go func() { _, _ = c.Write([]byte("still here")) }()
					comes(t, c, "still here", 2*time.Second)
				}
			})
		}
	})
}

// Nothing is wrong with a node that acknowledges what it gets, whatever the destination does with it.
func TestSlowDestinationIsNoLostTCPConnection(t *testing.T) {
	eachTCPNode(t, func(t *testing.T, k tcpKind, p *tcpPhone) {
		_, waiting, _ := p.inUse(t)
		before := p.count()
		upload := p.open(t, stuckTarget)
		go func() {
			b := make([]byte, 32<<10)
			for range stuckBytes / len(b) {
				if _, err := upload.Write(b); err != nil {
					t.Errorf("the upload broke: %v", err)
					return
				}
			}
		}()
		comes(t, waiting, "a hard question", 12*time.Second)
		comes(t, upload, "all of it", 20*time.Second)
		if n := p.count() - before; n > 1 {
			t.Errorf("%d new connections to the node, want at most the upload's", n)
		}
	})
}

// A node whose requests share a connection to it gives the resolver's a place on one that is lost. sing-box asks again only
// what it had asked on a connection that was in use before: this question failed, and the application waits before it asks
// once more.
func TestLookupOnALostTCPConnection(t *testing.T) {
	eachTCPNode(t, func(t *testing.T, k tcpKind, p *tcpPhone) {
		if !k.shared {
			return
		}
		page := p.flow(t, echoTarget, "a page")
		comes(t, page, "a page", 5*time.Second)
		if k.kind == "anytls" { // one request at a time
			_ = page.Close()
			time.Sleep(200 * time.Millisecond)
		}
		p.forget(t)
		t.Logf("a name after %v", p.ask(t, "first.example.com", 5*time.Second).Round(time.Millisecond))
	})
}

// AnyTLS keeps the connections of a page for the next requests, and they are lost all at once. If the node does not confirm a
// request within three seconds, sing-box's library ends the connection by itself, just before the watch is sure, and says no
// more than that it is closed. The question is asked again all the same, and it is not held up by the next lost connection,
// nor is the page after it.
func TestLookupOnAQuietLostSession(t *testing.T) {
	for _, known := range []bool{false, true} {
		eachTCPNode(t, func(t *testing.T, k tcpKind, p *tcpPhone) {
			if k.kind != "anytls" {
				return
			}
			if known { // the resolver answers several questions on one connection, and that one is lost as well
				p.asksBefore(t)
			}
			var page [4]net.Conn
			for i := range page {
				page[i] = p.flow(t, echoTarget, "a page")
			}
			for _, c := range page {
				comes(t, c, "a page", 5*time.Second)
			}
			for _, c := range page {
				_ = c.Close()
			}
			time.Sleep(tcpLineDoubt + 500*time.Millisecond) // nothing is under way any more
			p.forget(t)
			took := p.ask(t, "first.example.com", 4*time.Second)
			again := p.flow(t, echoTarget, "the next page")
			t.Logf("a name after %v, and the next page after %v more", took.Round(time.Millisecond),
				comes(t, again, "the next page", time.Second).Round(time.Millisecond))
		})
	}
}

// The same when an application is the first to come upon a lost connection. It has to ask again itself, and that must not end
// on the next one. Nor must what others ask while it still waits.
func TestRequestAfterAQuietLostSession(t *testing.T) {
	for _, others := range []bool{false, true} {
		eachTCPNode(t, func(t *testing.T, k tcpKind, p *tcpPhone) {
			if k.kind != "anytls" {
				return
			}
			var page [4]net.Conn
			for i := range page {
				page[i] = p.flow(t, echoTarget, "a page")
			}
			for _, c := range page {
				comes(t, c, "a page", 5*time.Second)
				defer c.Close()
			}
			for _, c := range page[1:] {
				_ = c.Close()
			}
			time.Sleep(tcpLineDoubt + 500*time.Millisecond)
			p.forget(t)
			first := p.flow(t, echoTarget, "the next page")
			if others {
				time.Sleep(tcpLineDoubt)
				comes(t, p.flow(t, echoTarget, "another page"), "another page", time.Second)
			}
			told(t, first, "a request on a lost connection", 4*time.Second)
			comes(t, p.flow(t, echoTarget, "the next page"), "the next page", time.Second)
		})
	}
}

// What waits for a next request is told apart from what carries one, over TCP and over UDP. Only the former is dropped, and
// a request does not come upon it.
func TestSpareAnyTLSConnections(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	kinds := tcpKinds()
	k := kinds[slices.IndexFunc(kinds, func(k tcpKind) bool { return k.kind == "anytls" })]
	n := startTCPNode(t, k)
	var node *watchedAnyTLS
	openSleeping(t, n.documentOf(t, k.document, k.kind, n.port, k.change), func(r *outbound.Registry) {
		registerTCP(r, C.TypeAnyTLS, anytls.NewOutbound, func(o *anytls.Outbound, n *tcpLines) adapter.Outbound {
			node = &watchedAnyTLS{o, nodeLines{n}, nil}
			return node
		})
	})
	to := M.ParseSocksaddr(echoTarget)
	stream := func(network string) func() net.Conn {
		return func() net.Conn {
			c, err := node.DialContext(t.Context(), network, to)
			if err != nil {
				t.Fatal(err)
			}
			return c
		}
	}
	packets := func() net.Conn {
		c, err := node.ListenPacket(t.Context(), to)
		if err != nil {
			t.Fatal(err)
		}
		return bufio.NewBindPacketConn(c, to)
	}
	works := func(what string, c net.Conn) {
		t.Helper()
		if _, err := c.Write([]byte(what)); err != nil {
			t.Error(err)
		}
		comes(t, c, what, 2*time.Second)
	}
	expect := func(what string, used, spare int) {
		t.Helper()
		time.Sleep(50 * time.Millisecond) // for the library
		var got [2]int
		node.lines.mu.Lock()
		defer node.lines.mu.Unlock()
		for _, p := range node.lines.peers {
			for l := range p.lines {
				if !l.known.Load() || l.users.Load() > 1 {
					t.Errorf("%s: known %v, %d requests", what, l.known.Load(), l.users.Load())
				}
				got[1-min(l.users.Load(), 1)]++
			}
		}
		if got != [2]int{used, spare} {
			t.Errorf("%s: %d used and %d spare connections, want %d and %d", what, got[0], got[1], used, spare)
		}
	}
	names := []string{"a stream", "packets", "packets to one place"}
	open := []func() net.Conn{stream("tcp"), packets, stream("udp")}
	var conns [3]net.Conn
	for i := range conns {
		conns[i] = open[i]()
		works(names[i], conns[i])
	}
	expect("three requests", 3, 0)
	node.lines.dropSpares(time.Now().Add(time.Hour))
	expect("nothing to drop", 3, 0)
	for i, c := range conns {
		works(names[i]+" again", c)
		_ = c.Close()
		_ = c.Close()
	}
	expect("three that ended", 0, 3)
	for i := range conns {
		time.Sleep(20 * time.Millisecond)
		c := open[i]()
		works(names[i], c)
		expect(names[i]+" on one of them", 1, 2)
		node.lines.dropSpares(time.Now().Add(-time.Hour))
		expect("heard since", 1, 2)
		node.lines.dropSpares(time.Now().Add(time.Hour))
		next := open[i]() // at once: the library may not know yet
		works(names[i]+" after that", next)
		works(names[i]+" and still", c)
		expect("the others are gone", 2, 0)
		last := open[i]()
		works(names[i], last)
		for _, c := range []net.Conn{c, next, last} {
			_ = c.Close()
		}
		expect("three again", 0, 3)
	}
}

// Only what nobody uses goes with a connection that is lost, and only if it has been silent as well.
func TestSpareConnectionsGoWithALostOne(t *testing.T) {
	t.Parallel()
	l := newLineTest(t)
	l.lines.kept = true
	var conns [6]*miniLineConn
	for i := range conns {
		conns[i] = l.open(t, l.port)
	}
	lost, spare, fresh, used, shared, unknown := conns[0], conns[1], conns[2], conns[3], conns[4], conns[5]
	for _, c := range conns[:5] {
		if l.lines.carries(c) != c.line {
			t.Fatal("not found by its address")
		}
	}
	l.lines.carries(shared) // before the one that ended has been closed on this side
	for _, c := range []*miniLineConn{spare, fresh, shared} {
		c.line.leaves()
	}
	time.Sleep(tcpLineDoubt + 200*time.Millisecond)
	if n := l.lines.silent(); n != 0 {
		t.Errorf("silent for %v after everything was answered", n)
	}
	l.cutOne(t, lost)
	if _, err := lost.Write([]byte("hello")); err != nil {
		t.Fatal(err)
	}
	time.Sleep(tcpLineAnswer / 2)
	if n := l.lines.silent(); n != 0 {
		t.Errorf("silent for %v after half a second", n)
	}
	time.Sleep(tcpLineAnswer)
	lost.line.mu.Lock() // as the watch does while it looks at the connection, at this very moment
	lost.line.waiting.Store(false)
	silent := make(chan time.Duration)
	go func() { silent <- l.lines.silent() }()
	time.Sleep(20 * time.Millisecond)
	lost.line.waiting.Store(true)
	lost.line.mu.Unlock()
	if n := <-silent; n < tcpLineAnswer || n > 2*tcpLineAnswer {
		t.Errorf("silent for %v after a second and a half", n)
	}
	time.Sleep(tcpLineAnswer)
	l.echo(t, fresh, "used once more", time.Second)
	told(t, lost, "the lost connection", 5*time.Second)
	if !spare.line.gaveUp.Load() {
		t.Error("the spare connection is kept")
	}
	for name, c := range map[string]*miniLineConn{"fresh": fresh, "used": used, "shared": shared, "unknown": unknown} {
		if l.echo(t, c, "still here", time.Second); c.line.gaveUp.Load() {
			t.Errorf("%s: dropped", name)
		}
	}
	// One whose request ends although the node owes an acknowledgement is not kept, nor is what waits with it.
	l.cutOne(t, used)
	if _, err := used.Write([]byte("hello")); err != nil {
		t.Fatal(err)
	}
	time.Sleep(tcpLineAnswer / 2)
	used.line.leaves()
	if used.line.gaveUp.Load() || fresh.line.gaveUp.Load() {
		t.Error("dropped after half a second")
	}
	l.lines.carries(used)
	time.Sleep(tcpLineAnswer)
	used.line.leaves()
	if a, b, c := used.line.gaveUp.Load(), fresh.line.gaveUp.Load(), shared.line.gaveUp.Load(); !a || !b || c {
		t.Errorf("dropped: the silent one %v, a spare one %v, one that is used %v", a, b, c)
	}
	// The kernel counts in ticks. The one that tells since when must not look as if it had been heard a moment later.
	shared.line.leaves()
	state, _ := readTCPLine(shared.line.socket)
	if l.lines.dropSpares(time.Now().Add(-state.lastHeard)); !shared.line.gaveUp.Load() {
		t.Error("the silent one itself is kept")
	}
}

// The library ends a lost connection by itself, often before the watch is sure, and says only that it is closed. Whatever has
// been silent for as long and waits for a next request is dropped before the end of this one is told.
func TestSpareConnectionsGoWhenTheLibraryEndsOne(t *testing.T) {
	t.Parallel()
	near, _ := net.Pipe()
	_ = near.Close()
	cases := []struct {
		name    string
		ago     time.Duration
		heard   bool
		dropped bool
		lines   [2]*miniLineConn
	}{
		{name: "no answer for three seconds", ago: anyTLSPatience, dropped: true},
		{name: "it had answered", ago: anyTLSPatience, heard: true},
		{name: "it ended sooner", ago: time.Second},
	}
	for i := range cases {
		l := newLineTest(t)
		l.lines.kept = true
		for j := range cases[i].lines {
			c := l.open(t, l.port)
			cases[i].lines[j] = c
			l.lines.carries(c)
		}
		cases[i].lines[1].line.leaves()
	}
	time.Sleep(anyTLSPatience + 100*time.Millisecond)
	for _, c := range cases {
		busy, spare := c.lines[0].line, c.lines[1].line
		r := &anyTLSRequest{Conn: near, line: busy, since: time.Now().Add(-c.ago)}
		r.heard.Store(c.heard)
		if _, err := r.Read(make([]byte, 1)); err == nil {
			t.Fatal("it is still open")
		}
		if busy.gaveUp.Load() || spare.gaveUp.Load() != c.dropped {
			t.Errorf("%s: dropped the one with the request %t, the spare one %t", c.name, busy.gaveUp.Load(), spare.gaveUp.Load())
		}
	}
}

// The library notices a moment later that a connection was dropped, and a request may come upon it.
func TestAnyTLSRequestsPassOverDroppedConnections(t *testing.T) {
	gone, cancel := context.WithCancel(t.Context())
	cancel()
	dropped := fmt.Errorf("failed to create stream: %w", net.ErrClosed)
	ended := fmt.Errorf("failed to create stream: %w", io.ErrClosedPipe)
	refused := errors.New("connection refused")
	for _, c := range []struct {
		name  string
		ctx   context.Context
		errs  []error // and then it opens
		calls int
		want  error
	}{
		{"none", t.Context(), nil, 1, nil},
		{"several", t.Context(), []error{dropped, ended, dropped}, 4, nil},
		{"another error", t.Context(), []error{dropped, refused}, 2, refused},
		{"nobody waits any more", gone, []error{dropped, dropped}, 1, net.ErrClosed},
		{"nothing else", t.Context(), slices.Repeat([]error{ended}, 100), 32, io.ErrClosedPipe},
	} {
		calls := 0
		conn, err := openAnyTLS(c.ctx, newTCPLines(nil), func() (int, error) {
			if calls++; calls <= len(c.errs) {
				return 0, c.errs[calls-1]
			}
			return 7, nil
		})
		if calls != c.calls || !errors.Is(err, c.want) || (err == nil) != (conn == 7) {
			t.Errorf("%s: %d, %v after %d calls, want %v after %d", c.name, conn, err, calls, c.want, c.calls)
		}
	}
}

func TestWhichLookupsAreAskedAgain(t *testing.T) {
	closed := fmt.Errorf("dial TLS connection: %w", net.ErrClosed)
	for _, c := range []struct {
		name        string
		kept, heard bool
		ago         time.Duration
		lost        bool // since then, a connection to the node
		err         error
		again       bool
	}{
		{"the library has ended the connection", true, false, anyTLSPatience, false, closed, true},
		{"mini-box says it in its own way", true, false, anyTLSPatience, false, io.ErrUnexpectedEOF, true},
		{"the resolver has ended it", true, false, time.Second, false, closed, false},
		{"it had answered", true, true, time.Minute, false, closed, false},
		{"the node says why", true, false, anyTLSPatience, false, errors.New("remote: refused"), false},
		{"any other node", false, false, anyTLSPatience, false, closed, false},
		{"any other node, and it was lost", false, true, time.Minute, true, io.EOF, true},
	} {
		n := &tcpLines{kept: c.kept}
		l := &lookupOnLine{node: n, since: time.Now().Add(-c.ago)}
		l.heard.Store(c.heard)
		if n.lost.Store(l.since.UnixNano()); c.lost {
			n.lost.Add(1)
		}
		if got := l.lost(c.err); got != c.again {
			t.Errorf("%s: %v", c.name, got)
		}
	}
}

func TestWhatANodeOwes(t *testing.T) {
	const ms = time.Millisecond
	for _, c := range []struct {
		name                  string
		unacked, repeated     bool
		sent, heard, way, out time.Duration
	}{
		{"nothing", false, false, 3000 * ms, 3000 * ms, 50 * ms, 0},
		{"not repeated yet", true, false, 3000 * ms, 3000 * ms, 50 * ms, 0},
		{"for less than a second", true, true, 990 * ms, 3000 * ms, 50 * ms, 0},
		{"for a second", true, true, 1000 * ms, 3000 * ms, 50 * ms, 1000 * ms},
		{"something else was acknowledged", true, true, 3000 * ms, 500 * ms, 50 * ms, 0},
		{"after an hour of silence", true, true, 1500 * ms, time.Hour, 50 * ms, 1500 * ms},
		{"on a long way", true, true, 2200 * ms, time.Hour, 900 * ms, 0},
		{"on a long way, for longer", true, true, 2400 * ms, time.Hour, 900 * ms, 2400 * ms},
	} {
		state := tcpLineState{unacked: c.unacked, repeated: c.repeated, lastHeard: c.heard, roundTrip: c.way}
		if got := state.owes(c.sent); got != c.out {
			t.Errorf("%s: %v, want %v", c.name, got, c.out)
		}
	}
}

// lineTest is a node that sends everything back, without a protocol, and what mini-box's watch makes of its connections.
type lineTest struct {
	*tcpNode
	lines *tcpLines
	dials atomic.Int32
	dial  minibox.DialFunc
}

func newLineTest(t *testing.T) *lineTest {
	t.Helper()
	l := &lineTest{tcpNode: &tcpNode{sleepNode: &sleepNode{}}}
	l.listen(t, func(c net.Conn) { _, _ = io.Copy(c, c); _ = c.Close() })
	dial := func(ctx context.Context, network, address string) (net.Conn, error) {
		l.dials.Add(1)
		return (&net.Dialer{KeepAliveConfig: miniKeepAlive}).DialContext(ctx, network, address)
	}
	l.lines = newTCPLines(dial)
	l.dial = l.lines.watch(dial)
	return l
}

func (l *lineTest) open(t *testing.T, port int) *miniLineConn {
	t.Helper()
	c, err := l.dial(t.Context(), "tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(port)))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	conn := c.(*miniLineConn)
	l.echo(t, conn, "hello", time.Second)
	return conn
}

func (l *lineTest) echo(t *testing.T, c net.Conn, text string, limit time.Duration) {
	t.Helper()
	if _, err := c.Write([]byte(text)); err != nil {
		t.Error(err)
	}
	comes(t, c, text, limit)
}

func (l *lineTest) cutOne(t *testing.T, c *miniLineConn) {
	t.Helper()
	port := c.conn.LocalAddr().(*net.TCPAddr).Port
	l.sockets(nearSockets|farSockets, func(fd int) {
		for _, name := range []func(int) (unix.Sockaddr, error){unix.Getsockname, unix.Getpeername} {
			if a, err := name(fd); err == nil && a.(*unix.SockaddrInet4).Port == port {
				_ = unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_MINTTL, 255)
			}
		}
	})
}

func (c *miniLineConn) option(t *testing.T, name int) (value int) {
	t.Helper()
	if err := c.line.socket.Control(func(fd uintptr) { value, _ = unix.GetsockoptInt(int(fd), unix.IPPROTO_TCP, name) }); err != nil {
		t.Error(err)
	}
	return value
}

func (c *miniLineConn) segments(t *testing.T) (sent uint32) {
	t.Helper()
	if err := c.line.socket.Control(func(fd uintptr) {
		if info, err := unix.GetsockoptTCPInfo(int(fd), unix.IPPROTO_TCP, unix.TCP_INFO); err == nil {
			sent = info.Segs_out
		}
	}); err != nil {
		t.Error(err)
	}
	return sent
}

// The network comes back for a moment, long enough for a new connection, and is away again when the old one repeats what it
// had sent. It also took a new connection just before it went away the first time.
func TestFlappingNetworkKeepsTCPConnections(t *testing.T) {
	t.Parallel()
	l := newLineTest(t)
	c := l.open(t, l.port)
	time.Sleep(200 * time.Millisecond)
	l.open(t, l.port)
	everything := nearSockets | farSockets | doorSocket
	l.cut(t, everything)
	if _, err := c.Write([]byte("hello again")); err != nil {
		t.Fatal(err)
	}
	time.Sleep(3500 * time.Millisecond) // it repeats after 0.2, 0.6, 1.5, 3.1, 6.4 and 13 seconds
	l.join(everything)
	time.Sleep(1500 * time.Millisecond)
	l.cut(t, everything)
	time.Sleep(4 * time.Second)
	l.join(everything)
	comes(t, c, "hello again", 8*time.Second)
	time.Sleep(2 * time.Second)
	l.echo(t, c, "still here", time.Second)
}

// One connection is lost, the others are not. They are asked, answer, and go on as before.
func TestLiveTCPConnectionsAreAskedOnce(t *testing.T) {
	l := newLineTest(t)
	controller := &Controller{}
	counted := controller.Metrics().NodeTCP
	lost, idle, busy := l.open(t, l.port), l.open(t, l.port), l.open(t, l.port)
	time.Sleep(500 * time.Millisecond)
	l.cutOne(t, lost)
	before := idle.segments(t)
	if _, err := lost.Write([]byte("hello?")); err != nil {
		t.Fatal(err)
	}
	for range 5 {
		time.Sleep(500 * time.Millisecond)
		l.echo(t, busy, "busy", time.Second)
	}
	told(t, lost, "the lost one", 2*time.Second)
	if _, err := lost.Read(make([]byte, 1)); !errors.Is(err, syscall.ETIMEDOUT) {
		t.Errorf("the reason was %v", err)
	}
	time.Sleep(2500 * time.Millisecond)
	if n := idle.segments(t) - before; n != 1 && n != 2 {
		t.Errorf("%d packets on the idle connection, want a question", n)
	}
	after := idle.segments(t)
	time.Sleep(1500 * time.Millisecond)
	if n := idle.segments(t) - after; n != 0 {
		t.Errorf("%d more packets later", n)
	}
	if n := l.dials.Load(); n != 5 {
		t.Errorf("%d connections to the node, want the three and two to find out", n)
	}
	if n := controller.Metrics().NodeTCP; n.Watched-counted.Watched != 3 || n.Lost-counted.Lost != 1 || n.Unreadable != counted.Unreadable {
		t.Errorf("counted %+v, before %+v", n, counted)
	}
	for _, c := range []*miniLineConn{idle, busy} {
		if v := c.option(t, unix.TCP_KEEPIDLE); v != int(miniKeepAlive.Idle/time.Second) {
			t.Errorf("a keepalive packet every %d seconds from now on", v)
		}
		l.echo(t, c, "still here", time.Second)
	}
}

// Two applications, one connection each, and the first closes its own as soon as it is told.
func TestLastSilentTCPConnectionIsAsked(t *testing.T) {
	for range 4 {
		t.Run("two", func(t *testing.T) {
			t.Parallel()
			l := newLineTest(t)
			lost, idle := l.open(t, l.port), l.open(t, l.port)
			l.forget(t)
			_ = lost.SetReadDeadline(time.Time{})
			go func() {
				_, _ = lost.Write([]byte("hello?"))
				_, _ = lost.Read(make([]byte, 1))
				_ = lost.Close()
			}()
			told(t, idle, "the one that listens", 8*time.Second)
			time.Sleep(100 * time.Millisecond) // the node notes the last one a moment later
			if n := l.count(); n != 6 {
				t.Errorf("%d connections to the node, want the two and twice two of the watch", n)
			}
		})
	}
}

// One connection is lost, and then the whole network goes away. What the others do not answer means nothing now.
func TestSilentTCPConnectionsOutliveTheNetwork(t *testing.T) {
	for _, after := range []time.Duration{0, 1300 * time.Millisecond} { // before and after they are asked for the second time
		t.Run(after.String(), func(t *testing.T) {
			t.Parallel()
			l := newLineTest(t)
			lost, idle := l.open(t, l.port), l.open(t, l.port)
			time.Sleep(300 * time.Millisecond)
			l.forget(t)
			if _, err := lost.Write([]byte("hello?")); err != nil {
				t.Fatal(err)
			}
			told(t, lost, "the lost one", 5*time.Second)
			time.Sleep(after)
			l.cut(t, doorSocket)
			time.Sleep(4*time.Second - after)
			if v := idle.option(t, unix.TCP_KEEPIDLE); v != int(miniKeepAlive.Idle/time.Second) {
				t.Errorf("a keepalive packet every %d seconds from now on", v)
			}
			l.join(nearSockets | farSockets | doorSocket)
			l.echo(t, idle, "still here", time.Second)
		})
	}
}

// A node by name may have several addresses. That one of them takes connections says nothing of another.
func TestAnotherAddressIsNoProof(t *testing.T) {
	t.Parallel()
	l, other := newLineTest(t), &tcpNode{sleepNode: &sleepNode{}}
	other.listen(t, func(c net.Conn) { _, _ = io.Copy(c, c); _ = c.Close() })
	c := l.open(t, l.port)
	l.cut(t, nearSockets|farSockets|doorSocket)
	if _, err := c.Write([]byte("hello again")); err != nil {
		t.Fatal(err)
	}
	for range 16 {
		time.Sleep(500 * time.Millisecond)
		_ = l.open(t, other.port).Close()
	}
	l.join(nearSockets | farSockets | doorSocket)
	comes(t, c, "hello again", 8*time.Second)
}

// While the network is away, the node is asked for a new connection rarely, however many connections wait, and not at all
// when none does any more.
func TestNetworkAwayIsAskedRarely(t *testing.T) {
	t.Parallel()
	l := newLineTest(t)
	var all []*miniLineConn
	for range 12 {
		all = append(all, l.open(t, l.port))
	}
	l.cut(t, nearSockets|farSockets|doorSocket)
	before := l.dials.Load()
	for _, c := range all {
		if _, err := c.Write([]byte("hello again")); err != nil {
			t.Fatal(err)
		}
		time.Sleep(200 * time.Millisecond)
	}
	time.Sleep(20 * time.Second) // each repeats six times meanwhile, and the first attempt takes ten seconds
	if n := l.dials.Load() - before; n != 1 {
		t.Errorf("%d attempts, want 1", n)
	}
	for _, c := range all {
		_ = c.Close()
	}
	time.Sleep(100 * time.Millisecond)
	left := 0
	l.sockets(nearSockets, func(int) { left++ })
	if n := len(all[0].line.node.peers); left != 0 || n != 0 {
		t.Errorf("%d sockets and %d addresses are left", left, n)
	}
}

// The clock runs only while something waits for an acknowledgement, whether or not an answer comes with it.
func TestClockStopsWithTheAcknowledgement(t *testing.T) {
	t.Parallel()
	l := newLineTest(t)
	c := l.open(t, l.port)
	if c.line.waiting.Load() {
		t.Error("the clock runs after the answer")
	}
	if _, err := c.Write([]byte("no need to answer")); err != nil {
		t.Fatal(err)
	}
	if !c.line.waiting.Load() {
		t.Error("the clock does not run")
	}
	time.Sleep(tcpLineDoubt + 200*time.Millisecond)
	if c.line.waiting.Load() {
		t.Error("the clock runs after the acknowledgement")
	}
	if n := l.count(); n != 1 {
		t.Errorf("%d connections to the node", n)
	}
}

// sing-box's side of the watch lets its connections go.
func TestSingBoxTCPWatchForgetsWhatIsClosed(t *testing.T) {
	l := newLineTest(t)
	manager := route.NewConnectionManager(t.Context(), logger.NOP())
	w := lineWatch{manager, newTCPLines(miniProtectedDial)}
	raw, err := net.Dial("tcp4", net.JoinHostPort("127.0.0.1", strconv.Itoa(l.port)))
	if err != nil {
		t.Fatal(err)
	}
	c := w.TrackConn(raw)
	l.echo(t, c, "hello", time.Second)
	for _, p := range w.node.peers {
		for line := range p.lines {
			if line.waiting.Load() {
				t.Error("the clock runs after the answer")
			}
		}
	}
	if n := len(w.node.peers); n != 1 || manager.Count() != 1 {
		t.Errorf("%d addresses and %d connections are known", n, manager.Count())
	}
	_ = c.Close()
	_ = c.Close()
	if n := len(w.node.peers); n != 0 || manager.Count() != 0 {
		t.Errorf("%d addresses and %d connections are left", n, manager.Count())
	}
}

// The network comes back between a repetition and the question for a new connection. What was sent before that was lost with
// the network, and that the node took a connection shortly before the network went away proves nothing.
func TestNetworkBackAfterTheRepetition(t *testing.T) {
	t.Parallel()
	l := newLineTest(t)
	c := l.open(t, l.port)
	if _, err := c.Write([]byte("one ")); err != nil { // acknowledged, but nobody reads the answer: the clock runs on
		t.Fatal(err)
	}
	time.Sleep(100 * time.Millisecond)
	l.open(t, l.port)
	everything := nearSockets | farSockets | doorSocket
	l.cut(t, everything)
	if _, err := c.Write([]byte("two")); err != nil {
		t.Fatal(err)
	}
	time.Sleep(3300 * time.Millisecond) // it repeats after 0.2, 0.6, 1.5, 3.1 and 6.4 seconds
	l.join(everything)
	comes(t, c, "one two", 8*time.Second)
	time.Sleep(2 * time.Second)
	l.echo(t, c, "still here", time.Second)
}

func TestWhatProvesALostTCPConnection(t *testing.T) {
	const never = 0
	ms := func(n int) time.Duration { return time.Duration(n) * time.Millisecond }
	now := time.Now()
	ago := func(n int) time.Time {
		if n == never {
			return time.Time{}
		}
		return now.Add(-ms(n))
	}
	for _, c := range []struct {
		name                             string
		lastSent, lastHeard, untilRepeat int
		silent, doubt, works, reached    int // so long ago
		trip                             int
		notAtOnce                        bool
		want                             tcpVerdict
		proof, wait                      int // works afterwards, so long ago, and when to look again
	}{
		{"everything", 600, 4000, 1000, 4000, 2500, 2000, 100, 10, false, tcpLost, 2000, 0},
		{"no new connection yet", 600, 4000, 1000, 4000, 2500, never, 2600, 10, false, tcpAsk, never, 1520},
		{"one from before the doubt", 900, 4000, 1000, 4000, 500, never, 700, 10, false, tcpAsk, never, 1520},
		{"the first new connection", 600, 4000, 1000, 4000, 2500, never, 100, 10, false, tcpWait, 100, 1520},
		{"nothing repeated since", 600, 4000, 1000, 4000, 2500, 500, 100, 10, false, tcpWait, 500, 1520},
		{"the repetition is overdue", 600, 4000, -50, 4000, 2500, 500, 100, 10, false, tcpWait, 500, 520},
		{"acknowledged since", 600, 500, 1000, 4000, 2500, 2000, 100, 10, false, tcpWait, 2000, 1520},
		{"no time for an acknowledgement", 400, 4000, 1000, 4000, 2500, 2000, 100, 10, false, tcpWait, 2000, 120},
		{"no time on a long way", 600, 4000, 1000, 4000, 2500, 2000, 100, 300, false, tcpWait, 2000, 500},
		{"not silent for long", 600, 2500, 1000, 2500, 1000, 900, 100, 10, false, tcpWait, 900, 500},
		{"not silent for long, no new connection since", 600, 2500, 1000, 2500, 1000, 900, 700, 10, false, tcpAsk, 900, 1520},
		{"no new connection since", 600, 4000, 1000, 4000, 2500, 2000, 700, 10, false, tcpAsk, 2000, 1520},
		{"too long after", 3000, 6000, 1000, 6000, 5500, 5000, 100, 10, false, tcpWait, 100, 1520},
		{"at the second attempt", 600, 4000, 1000, 4000, 2500, 2000, 100, 10, true, tcpWait, 100, 1520},
	} {
		state := tcpLineState{unacked: true, repeated: true, lastSent: ms(c.lastSent), lastHeard: ms(c.lastHeard), untilRepeat: ms(c.untilRepeat)}
		got, works, wait := judgeTCPLine(state, ms(c.silent), now, ago(c.doubt), ago(c.works), tcpReach{ago(c.reached), ms(c.trip), !c.notAtOnce})
		if got != c.want || !works.Equal(ago(c.proof)) || wait != ms(c.wait) {
			t.Errorf("%s: %v, works %v ago, look after %v; want %v, %v, %v", c.name, got, now.Sub(works), wait, c.want, ms(c.proof), ms(c.wait))
		}
	}
}

// The last connection is closed while the node is asked for a new one: nobody wants to know any more.
func TestTheQuestionEndsWithTheLastTCPConnection(t *testing.T) {
	ended := make(chan struct{})
	n := newTCPLines(func(ctx context.Context, _, _ string) (net.Conn, error) {
		<-ctx.Done()
		close(ended)
		return nil, ctx.Err()
	})
	p := &tcpPeer{lines: map[*tcpLine]struct{}{}}
	l := &tcpLine{node: n, peer: p, address: "192.0.2.1:443", timer: time.NewTimer(time.Hour)}
	p.lines[l], n.peers[l.address] = struct{}{}, p
	n.reach(l, func() { t.Error("the node has not answered") })
	l.closed()
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Error("the question goes on")
	}
}

// The longer a node is away, the less often it is asked. When it is back it starts over.
func TestTheRestGrows(t *testing.T) {
	n := newTCPLines(func(context.Context, string, string) (net.Conn, error) { return nil, errors.New("away") })
	p := &tcpPeer{lines: map[*tcpLine]struct{}{}}
	l := &tcpLine{node: n, peer: p, address: "192.0.2.1:443"}
	p.lines[l] = struct{}{}
	rest := func(away time.Duration) time.Duration {
		n.mu.Lock()
		if away != 0 {
			p.away = time.Now().Add(-away)
		}
		p.again = time.Time{}
		n.mu.Unlock()
		n.reach(l, func() {})
		for {
			n.mu.Lock()
			done, again := p.stop == nil, p.again
			n.mu.Unlock()
			if done {
				return time.Until(again).Round(time.Second)
			}
			time.Sleep(time.Millisecond)
		}
	}
	if a, b := rest(0), rest(time.Minute); a != tcpLineRest || b != 30*time.Second {
		t.Errorf("%v at first and %v after a minute", a, b)
	}
	p.took(tcpLineState{roundTrip: time.Millisecond, clean: true})
	if !p.again.IsZero() {
		t.Error("the node is back and still not asked")
	}
	if v := rest(0); v != tcpLineRest {
		t.Errorf("%v when it is away again", v)
	}
}

// What was sent on a connection that is given up is not repeated in the background by the kernel.
func TestNothingIsLeftOfALostTCPConnection(t *testing.T) {
	t.Parallel()
	l := newLineTest(t)
	c := l.open(t, l.port)
	l.forget(t)
	if _, err := c.Write([]byte("hello?")); err != nil {
		t.Fatal(err)
	}
	told(t, c, "the lost one", 6*time.Second)
	port := c.conn.LocalAddr().(*net.TCPAddr).Port
	table, err := os.ReadFile("/proc/self/net/tcp")
	if err != nil {
		t.Skip(err)
	}
	if line := fmt.Sprintf("0100007F:%04X 0100007F:%04X", port, l.port); strings.Contains(string(table), line) {
		t.Error("the kernel goes on with it")
	}
}
