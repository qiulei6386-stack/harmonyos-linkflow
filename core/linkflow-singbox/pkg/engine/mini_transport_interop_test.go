//go:build singbox

package engine

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha1"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/transport/trojan"
	"github.com/sagernet/sing-box/transport/v2raygrpclite"
	"github.com/sagernet/sing-box/transport/v2raywebsocket"
	vmess "github.com/sagernet/sing-vmess"
	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"golang.org/x/net/http2"

	minibox "linkflow.local/mini-box"
)

// Trojan, VMess and VLESS with a browser's client hello, an ALPN list and a WebSocket, and VLESS with Vision and inside
// gRPC, against the server halves of sing-box's own libraries. Streams, datagrams and aborts of every variant run in mini_node_interop_test.go.
type transportVariant struct {
	name, protocol    string
	tls               bool
	alpn, fingerprint string
	ws                miniWebsocket
	flow              string
	grpc              miniGRPC
}

// whole: neither direction can end alone.
func (v transportVariant) whole() bool { return v.ws.Path != "" || v.flow != "" }

func transportVariants() []transportVariant {
	plain := miniWebsocket{Path: "/a%20b/ws"}
	early := miniWebsocket{Path: "/ws", Host: "front.example.test", EarlyData: 4096, EarlyHeader: "Sec-WebSocket-Protocol"}
	var all []transportVariant
	for _, protocol := range []string{"trojan", "vmess", "vless"} {
		if protocol != "trojan" {
			plain.Path = "/plain/ws" // one the library's server checks itself
		}
		list := []transportVariant{
			{name: "alpn", tls: true, alpn: "h2,http/1.1"},
			{name: "wss", tls: true, ws: plain},
			{name: "wss early", tls: true, ws: early},
		}
		if miniRealityLinked {
			list = append(list,
				transportVariant{name: "chrome", tls: true, fingerprint: "chrome"},
				transportVariant{name: "firefox", tls: true, fingerprint: "firefox", alpn: "h2,http/1.1"},
				transportVariant{name: "wss chrome", tls: true, fingerprint: "chrome", ws: plain},
				transportVariant{name: "wss chrome early", tls: true, fingerprint: "chrome", ws: early})
		}
		if protocol == "vmess" {
			list = append(list, transportVariant{name: "ws", ws: plain}, transportVariant{name: "ws early", ws: early})
		}
		if protocol == "vless" {
			list = append(list,
				transportVariant{name: "tls", tls: true},
				transportVariant{name: "grpc", tls: true, grpc: miniGRPC{On: true, Service: "synthetic.Service_1"}},
				transportVariant{name: "grpc without a name", tls: true, grpc: miniGRPC{On: true}})
			if miniRealityLinked {
				list = append(list, transportVariant{name: "grpc chrome", tls: true, fingerprint: "chrome", grpc: miniGRPC{On: true, Service: "svc"}})
			}
			if miniVisionLinked {
				list = append(list,
					transportVariant{name: "vision", tls: true, flow: miniVisionFlow},
					transportVariant{name: "vision chrome", tls: true, flow: miniVisionFlow, fingerprint: "chrome", alpn: "h2,http/1.1"})
			}
		}
		for _, v := range list {
			v.protocol = protocol
			all = append(all, v)
		}
	}
	return all
}

// transportSide is the node: what it saw, and how it serves one connection.
type transportSide struct {
	observeTLS  func(bool) // server-side confirmation for an opted-in measurement
	service     *nodeService
	certificate tls.Certificate
	pool        *x509.CertPool
	serve       func(net.Conn)
	hello       atomic.Pointer[tls.ClientHelloInfo]
	request     atomic.Pointer[http.Request]
}

func startTransport(t *testing.T, v transportVariant) *transportSide {
	t.Helper()
	s := &transportSide{service: &nodeService{}}
	s.certificate, s.pool = testCertificate(t, "tls.example.test")
	if v.protocol == "trojan" {
		server := trojan.NewService[int](s.service, nil, logger.NOP())
		if err := server.UpdateUsers([]int{1}, []string{"synthetic password"}); err != nil {
			t.Fatal(err)
		}
		s.serve = func(c net.Conn) { _ = server.NewConnection(context.Background(), c, M.Socksaddr{}, nil) }
		return s
	}
	if v.protocol == "vless" {
		server := vless.NewService[int](logger.NOP(), s.service)
		server.UpdateUsers([]int{1}, []string{testVLESSUUID}, []string{v.flow})
		s.serve = func(c net.Conn) { _ = server.NewConnection(context.Background(), c, M.Socksaddr{}, nil) }
		return s
	}
	server := vmess.NewService[int](s.service)
	if err := server.UpdateUsers([]int{1}, []string{testVLESSUUID}, []int{0}); err != nil {
		t.Fatal(err)
	}
	if err := server.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { server.Close() })
	s.serve = func(c net.Conn) { _ = server.NewConnection(context.Background(), c, M.Socksaddr{}, nil) }
	return s
}

func (s *transportSide) accept(v transportVariant) func(net.Conn) {
	return s.acceptWithTickets(v, false)
}

// Keep the measurement node's ticket policy local to its listener. Other
// interop fixtures can run in the same process without enabling resumption.
func (s *transportSide) acceptWithTickets(v transportVariant, tickets bool) func(net.Conn) {
	config := &tls.Config{Certificates: []tls.Certificate{s.certificate}, SessionTicketsDisabled: !tickets,
		GetConfigForClient: func(h *tls.ClientHelloInfo) (*tls.Config, error) { s.hello.Store(h); return nil, nil }}
	if v.ws.Path != "" {
		config.NextProtos = []string{"http/1.1"}
	} else if v.alpn != "" || v.grpc.On {
		config.NextProtos = []string{"h2"}
	}
	return func(c net.Conn) {
		defer c.Close()
		if v.tls {
			secure := tls.Server(c, config)
			if secure.Handshake() != nil {
				return
			}
			if s.observeTLS != nil {
				s.observeTLS(secure.ConnectionState().DidResume)
			}
			c = secure
		}
		if v.ws.Path != "" {
			s.websocket(c, v.ws)
			return
		}
		if v.grpc.On {
			s.grpc(c, v.grpc)
			return
		}
		s.serve(c)
	}
}

func (s *transportSide) websocket(c net.Conn, o miniWebsocket) {
	// Without early data the library's server finds no path with an escape in it, however it is configured. Such a path is
	// checked here, exactly as it was sent, and the server is asked for its own.
	own := o.Path
	if strings.Contains(own, "%") {
		own = "/node"
	}
	options := option.V2RayWebsocketOptions{Path: own, MaxEarlyData: uint32(o.EarlyData), EarlyDataHeaderName: o.EarlyHeader}
	upgrade, err := v2raywebsocket.NewServer(context.Background(), logger.NOP(), options, nil, websocketHandler(s.serve))
	if err != nil {
		return
	}
	conn := &watchedConn{Conn: c, gone: make(chan struct{})}
	server := &http.Server{ErrorLog: log.New(io.Discard, "", 0), Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.request.Store(r.Clone(context.Background()))
		if own != o.Path && r.RequestURI == o.Path {
			r.URL, r.RequestURI = &url.URL{Path: own}, own
		}
		upgrade.ServeHTTP(w, r)
	})}
	_ = server.Serve(&oneConnection{conn: conn})
	<-conn.gone
}

// grpc is sing-box's own server for one connection.
func (s *transportSide) grpc(c net.Conn, o miniGRPC) {
	node, err := v2raygrpclite.NewServer(context.Background(), logger.NOP(), option.V2RayGRPCOptions{ServiceName: o.Service}, nil, websocketHandler(s.serve))
	if err != nil {
		return
	}
	// Configured, the server has its own pools. The shared ones would mix the channels of tests that have their own clocks.
	base, server := &http.Server{ErrorLog: log.New(io.Discard, "", 0)}, &http2.Server{}
	if http2.ConfigureServer(base, server) != nil {
		return
	}
	server.ServeConn(c, &http2.ServeConnOpts{BaseConfig: base,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			s.request.Store(r.Clone(context.Background()))
			node.ServeHTTP(w, r)
		})})
}

type websocketHandler func(net.Conn)

func (h websocketHandler) NewConnectionEx(_ context.Context, c net.Conn, _, _ M.Socksaddr, done N.CloseHandlerFunc) {
	defer func() {
		_ = c.Close()
		if done != nil {
			done(nil)
		}
	}()
	h(c)
}

type watchedConn struct {
	net.Conn
	once sync.Once
	gone chan struct{}
}

func (c *watchedConn) Close() error {
	c.once.Do(func() { close(c.gone) })
	return c.Conn.Close()
}

// oneConnection is a listener for one connection that already exists.
type oneConnection struct {
	conn  *watchedConn
	given atomic.Bool
}

func (l *oneConnection) Accept() (net.Conn, error) {
	if l.given.CompareAndSwap(false, true) {
		return l.conn, nil
	}
	<-l.conn.gone
	return nil, net.ErrClosed
}
func (l *oneConnection) Close() error   { return nil }
func (l *oneConnection) Addr() net.Addr { return l.conn.LocalAddr() }

// transportClient is what a test may change on the client's side only.
type transportClient struct {
	password, uuid, name string
	pool                 *x509.CertPool
	ws                   miniWebsocket
	grpc                 miniGRPC
}

func (s *transportSide) adapter(v transportVariant, edit func(*transportClient)) func(miniVLESSDialFunc) (minibox.DialFunc, error) {
	k := transportClient{password: "synthetic password", uuid: testVLESSUUID, name: "tls.example.test", pool: s.pool, ws: v.ws, grpc: v.grpc}
	if edit != nil {
		edit(&k)
	}
	node, _ := parseMiniServer("node.example.test", 443)
	return func(d miniVLESSDialFunc) (minibox.DialFunc, error) {
		if v.protocol == "trojan" {
			return newMiniTrojanOutbound(miniTrojanOptions{Server: node, ServerName: k.name, Password: k.password, ALPN: v.alpn, Fingerprint: v.fingerprint, WS: k.ws}, d, k.pool)
		}
		if v.protocol == "vless" {
			return newMiniVLESSTLSOutbound(miniVLESSOptions{Host: node.Host, Endpoint: node.Endpoint, UUID: k.uuid, Flow: v.flow, ServerName: k.name,
				TLS: true, ALPN: v.alpn, Fingerprint: v.fingerprint, WS: k.ws, GRPC: k.grpc}, d, k.pool)
		}
		o := miniVMessOptions{Server: node, UUID: k.uuid, Security: "auto", TLS: v.tls, ALPN: v.alpn, Fingerprint: v.fingerprint, WS: k.ws}
		if v.tls {
			o.ServerName = k.name
		}
		return newMiniVMessOutbound(o, d, k.pool)
	}
}

func transportNode(t *testing.T, v transportVariant, edit func(*transportClient)) (*nodeFixture, *transportSide) {
	t.Helper()
	s := startTransport(t, v)
	f, dial := startNode(t, "node.example.test:443", s.accept(v), nil, s.service)
	f.base, f.adapter, f.whole = dial, s.adapter(v, edit), v.whole()
	f.framed = v.grpc.On
	var err error
	if f.dial, err = f.adapter(dial); err != nil {
		t.Fatal(err)
	}
	return f, s
}

func echoOver(t *testing.T, c net.Conn, payload []byte) {
	t.Helper()
	if _, err := c.Write(payload); err != nil {
		t.Fatal(err)
	}
	got := make([]byte, len(payload))
	if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, payload) {
		t.Fatalf("%d bytes came back differently: %v", len(payload), err)
	}
}

// Once Vision passes an application's own TLS on as it is, the TLS to the node is over. Its closing alert would arrive in the
// middle of the application's connection.
func TestMiniVisionEndsWithoutAnAlert(t *testing.T) {
	if !miniVisionLinked {
		t.Skip("Vision is not in this build")
	}
	f, _ := transportNode(t, transportVariant{protocol: "vless", tls: true, flow: miniVisionFlow}, nil)
	certificate, pool := testCertificate(t, "site.example.test")
	ended := make(chan error, 1)
	f.service.other = func(c net.Conn, _ M.Socksaddr) {
		site := tls.Server(c, &tls.Config{Certificates: []tls.Certificate{certificate}, MinVersion: tls.VersionTLS13})
		b := make([]byte, 4096)
		for {
			n, err := site.Read(b)
			if err == nil {
				_, err = site.Write(b[:n])
			}
			if err != nil {
				ended <- err
				return
			}
		}
	}
	flow := openFlow(t, f, "tcp", "198.51.100.8:8443")
	browser := tls.Client(flow, &tls.Config{ServerName: "site.example.test", RootCAs: pool})
	for range 5 {
		echoOver(t, browser, bytes.Repeat([]byte("x"), 3000))
	}
	if err := flow.Close(); err != nil {
		t.Error(err)
	}
	select {
	case err := <-ended:
		if !errors.Is(err, io.EOF) {
			t.Errorf("the site reads %v, not the end", err)
		}
	case <-time.After(5 * time.Second):
		t.Error("the site is not told of the end")
	}
}

// The node sees the client hello, the HTTP request and the early data the document asks for, and nothing else.
func TestMiniTransportAsTheNodeSeesIt(t *testing.T) {
	for _, v := range transportVariants() {
		t.Run(v.protocol+" "+v.name, func(t *testing.T) {
			f, s := transportNode(t, v, nil)
			echoOver(t, openFlow(t, f, "tcp", echoTarget), bytes.Repeat([]byte("x"), 5000))
			if v.tls {
				h := s.hello.Load()
				grease := slices.ContainsFunc(h.CipherSuites, func(c uint16) bool { return c&0x0f0f == 0x0a0a })
				if h.ServerName != "tls.example.test" || grease != (v.fingerprint == "chrome") {
					t.Errorf("name %q, grease=%t", h.ServerName, grease)
				}
				want := v.alpn
				if v.ws.Path != "" {
					want = "http/1.1"
				} else if v.grpc.On {
					want = "h2"
				}
				if got := strings.Join(h.SupportedProtos, ","); want != "" && got != want {
					t.Errorf("ALPN %q, want %q", got, want)
				}
			}
			if v.grpc.On {
				r := s.request.Load()
				if r.Method != http.MethodPost || r.Host != "tls.example.test:443" || r.RequestURI != "/"+v.grpc.Service+"/Tun" || r.Header.Get("Content-Type") != "application/grpc" {
					t.Errorf("%s %q %q %v", r.Method, r.Host, r.RequestURI, r.Header)
				}
			}
			if v.ws.Path == "" {
				return
			}
			host := v.ws.Host
			if host == "" {
				host = "node.example.test:443"
			}
			r := s.request.Load()
			if r.Host != host || r.RequestURI != v.ws.Path {
				t.Errorf("Host %q, path %q", r.Host, r.RequestURI)
			}
			sent, err := base64.RawURLEncoding.DecodeString(r.Header.Get("Sec-WebSocket-Protocol"))
			if err != nil || len(sent) > miniEarlyBytes || (len(sent) > 0) != (v.ws.EarlyData > 0) {
				t.Errorf("%d bytes of early data, %v", len(sent), err)
			}
			key := trojan.Key("synthetic password")
			if v.protocol == "trojan" && v.ws.EarlyData > 0 && (len(sent) != miniEarlyBytes || !bytes.HasPrefix(sent, key[:])) {
				t.Errorf("early data of %d bytes does not carry the request", len(sent))
			}
			// A datagram flow opens its WebSocket first.
			s.request.Store(nil)
			echoOver(t, openFlow(t, f, "udp", "198.51.100.8:9"), []byte("a datagram"))
			if r = s.request.Load(); r == nil || r.Header.Get("Sec-WebSocket-Protocol") != "" {
				t.Error("a datagram flow without a request, or with early data")
			}
		})
	}
}

// From the document to the node, as the primary node and as another exit.
func TestMiniTransportFromTheDocument(t *testing.T) {
	for _, v := range transportVariants() {
		t.Run(v.protocol+" "+v.name, func(t *testing.T) {
			f, s := transportNode(t, v, nil)
			fields := `"protocol":"` + v.protocol + `","server":"node.example.test"`
			switch v.protocol {
			case "trojan":
				fields += `,"password":"synthetic password"`
			case "vmess":
				fields += `,"uuid":"` + testVLESSUUID + `","security":"auto"`
			case "vless":
				fields += `,"uuid":"` + testVLESSUUID + `","flow":"` + v.flow + `"`
			}
			if v.protocol != "trojan" && v.tls {
				fields += `,"tls":true`
			}
			if v.grpc.On {
				fields += `,"grpc":true,"grpc_service_name":"` + v.grpc.Service + `"`
			}
			if v.tls {
				fields += `,"server_name":"tls.example.test"`
			}
			if v.alpn != "" {
				fields += `,"alpn":"` + v.alpn + `"`
			}
			if v.fingerprint != "" {
				fields += `,"utls_fingerprint":"` + v.fingerprint + `"`
			}
			if v.ws.Path != "" {
				fields += `,"ws_path":"` + v.ws.Path + `","ws_host":"` + v.ws.Host + `"`
			}
			if v.ws.EarlyData > 0 {
				fields += fmt.Sprintf(`,"ws_early_data":%d,"ws_early_data_header":%q`, v.ws.EarlyData, v.ws.EarlyHeader)
			}
			first, ok := parseMini(miniNodeDocument(fields))
			second, also := parseMini(exitsDocument("overseas_proxy", exitsPlan, `[{"tag":"proxy-x1","server_port":443,`+fields+`}]`))
			if !ok || !also {
				t.Fatalf("refused: %t %t", ok, also)
			}
			for _, x := range []miniExit{first.primary(), second.Exits[0]} {
				var err error
				if f.dial, err = (&miniNodeLinks{dial: f.base}).outbound(x, s.pool); err != nil {
					t.Fatal(err)
				}
				s.hello.Store(nil)
				s.request.Store(nil)
				echoOver(t, openFlow(t, f, "tcp", echoTarget), []byte("hello"))
				if (s.hello.Load() != nil) != v.tls || (s.request.Load() != nil) != (v.ws.Path != "" || v.grpc.On) {
					t.Error("the node was not reached the way the document says")
				}
			}
		})
	}
}

// One refusal is one connection, never a second try another way, and its error names nothing.
func TestMiniTransportRefusals(t *testing.T) {
	for _, v := range transportVariants() {
		edits := map[string]func(*transportClient){
			"credentials": func(k *transportClient) {
				k.password, k.uuid = "another", "11111111-2222-4333-8444-555555555555"
			},
		}
		if v.tls {
			edits["name"] = func(k *transportClient) { k.name = "other.example.test" }
			edits["authority"] = func(k *transportClient) { k.pool = x509.NewCertPool() }
		}
		if v.ws.Path != "" {
			edits["path"] = func(k *transportClient) { k.ws.Path = "/elsewhere" }
		}
		if v.grpc.On {
			edits["service"] = func(k *transportClient) { k.grpc.Service = "elsewhere" }
		}
		for what, edit := range edits {
			t.Run(v.protocol+" "+v.name+" "+what, func(t *testing.T) {
				f, s := transportNode(t, v, edit)
				ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
				defer cancel()
				c, err := f.dial(ctx, "tcp", echoTarget)
				if err == nil {
					defer c.Close()
					if what == "name" || what == "authority" {
						t.Fatal("an unverified server was accepted")
					}
					_ = c.SetDeadline(time.Now().Add(time.Second))
					_, _ = c.Write([]byte("hello"))
					var n int
					if n, err = c.Read(make([]byte, 16)); n != 0 {
						t.Errorf("%d bytes came back", n)
					}
				}
				if err == nil || strings.Contains(err.Error(), "127.0.0.1") || strings.Contains(err.Error(), "example") || strings.Contains(err.Error(), "elsewhere") {
					t.Errorf("error: %v", err)
				}
				if len(f.sockets) != 1 {
					t.Errorf("%d connections", len(f.sockets))
				}
				if (what == "name" || what == "authority") && s.request.Load() != nil {
					t.Error("a request reached an unverified server")
				}
			})
		}
	}
}

// Trojan's frames name their source. A datagram from elsewhere is not the destination's.
func TestMiniTrojanDropsForeignDatagrams(t *testing.T) {
	for _, v := range transportVariants() {
		if v.protocol != "trojan" {
			continue
		}
		f, _ := transportNode(t, v, nil)
		c := openFlow(t, f, "udp", "198.51.100.8:7")
		echoOver(t, c, []byte("only this"))
		if n := c.(*miniVLESSDatagram).dropped(); n != 1 {
			t.Errorf("%s: %d foreign datagrams dropped, want 1", v.name, n)
		}
	}
}

// A push connection that is silent for hours costs nothing, and still works. After the client has finished, a flow that
// cannot say so to the node ends soon.
func TestMiniTransportIsSilentWithoutTraffic(t *testing.T) {
	for _, v := range transportVariants() {
		t.Run(v.protocol+" "+v.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				s, wire := startTransport(t, v), &pipeWire{}
				serve := s.accept(v)
				dial, err := s.adapter(v, nil)(func(context.Context, string, string) (net.Conn, error) {
					near, far := net.Pipe()
					go serve(far)
					wire.open.Add(1)
					return &pipeSocket{Conn: near, wire: wire}, nil
				})
				if err != nil {
					t.Fatal(err)
				}
				c, err := dial(context.Background(), "tcp", echoTarget)
				if err != nil {
					t.Fatal(err)
				}
				echoOver(t, c, []byte("hello"))
				before := wire.writes.Load()
				time.Sleep(8 * time.Hour)
				if sent := wire.writes.Load() - before; sent != 0 {
					t.Errorf("%d writes on a silent connection", sent)
				}
				echoOver(t, c, []byte("still there"))
				if v.whole() {
					if err := c.(interface{ CloseWrite() error }).CloseWrite(); !errors.Is(err, errors.ErrUnsupported) {
						t.Fatal(err)
					}
					_ = c.SetReadDeadline(time.Now().Add(30 * time.Second)) // as the relay does
					start := time.Now()
					if _, err := c.Read(make([]byte, 1)); !errors.Is(err, os.ErrDeadlineExceeded) || time.Since(start) != miniTailQuiet {
						t.Errorf("%v after %v", err, time.Since(start))
					}
				}
				_ = c.Close()
				time.Sleep(time.Minute)
				if n := wire.open.Load(); n != 0 {
					t.Errorf("%d sockets left", n)
				}
			})
		})
	}
}

// rawWebsocket is the server's end of one WebSocket, byte by byte.
type rawWebsocket struct {
	far net.Conn
	mu  sync.Mutex
	got []byte
}

func (s *rawWebsocket) sent() []byte {
	s.mu.Lock()
	defer s.mu.Unlock()
	return bytes.Clone(s.got)
}

func openRawWebsocket(t *testing.T, early, answer, listen bool) (net.Conn, *rawWebsocket) {
	t.Helper()
	node, _ := parseMiniServer("node.example.test", 443)
	w, err := newMiniWebsocketTransport(node, miniWebsocket{Path: "/", EarlyData: 64, EarlyHeader: "X-Early"})
	if err != nil {
		t.Fatal(err)
	}
	near, far := net.Pipe()
	s := &rawWebsocket{far: far}
	go func() {
		r := bufio.NewReader(far)
		q, err := http.ReadRequest(r)
		if err != nil {
			return
		}
		if answer {
			sum := sha1.Sum([]byte(q.Header.Get("Sec-WebSocket-Key") + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
			_, _ = fmt.Fprintf(far, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n",
				base64.StdEncoding.EncodeToString(sum[:]))
		}
		for b := make([]byte, 4096); listen; {
			n, err := r.Read(b)
			s.mu.Lock()
			s.got = append(s.got, b[:n]...)
			s.mu.Unlock()
			if err != nil {
				return
			}
		}
	}()
	c, err := w.over(near, early)
	if err != nil {
		t.Fatal(err)
	}
	return c, s
}

func TestMiniWebsocketFrames(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		c, s := openRawWebsocket(t, false, true, true)
		defer s.far.Close()
		read := make(chan string, 4)
		go func() {
			for b := make([]byte, 64); ; {
				n, err := c.Read(b)
				if err != nil {
					read <- err.Error()
					return
				}
				read <- string(b[:n])
			}
		}()
		time.Sleep(8 * time.Hour)
		synctest.Wait()
		if got := s.sent(); len(got) != 0 {
			t.Fatalf("%x on a silent connection", got)
		}
		_, _ = s.far.Write([]byte{0x89, 2, 'h', 'i'}) // a ping
		synctest.Wait()
		got := s.sent()
		if len(got) != 8 || got[0] != 0x8a || got[1] != 0x82 || got[6]^got[2] != 'h' || got[7]^got[3] != 'i' {
			t.Fatalf("the answer to a ping: %x", got)
		}
		_, _ = s.far.Write([]byte{0x82, 5, 'h', 'e', 'l', 'l', 'o'})
		if text := <-read; text != "hello" {
			t.Fatal(text)
		}
		_, _ = s.far.Write([]byte{0x88, 2, 0x03, 0xe8}) // the server is done
		if text := <-read; text != io.EOF.Error() {
			t.Fatalf("a normal end: %s", text)
		}
		_ = c.Close()
	})
}

func TestMiniWebsocketTimeLimits(t *testing.T) {
	took := func(t *testing.T, want time.Duration, run func()) {
		t.Helper()
		start := time.Now()
		if run(); time.Since(start) != want {
			t.Errorf("took %v, want %v", time.Since(start), want)
		}
	}
	for name, run := range map[string]func(t *testing.T){
		"a deadline inside a frame ends the direction": func(t *testing.T) {
			c, s := openRawWebsocket(t, false, true, true)
			defer s.far.Close()
			_ = c.SetReadDeadline(time.Now().Add(time.Second))
			go func() { _, _ = s.far.Write([]byte{0x82}) }()
			took(t, time.Second, func() {
				if _, err := c.Read(make([]byte, 8)); !errors.Is(err, os.ErrDeadlineExceeded) {
					t.Error(err)
				}
			})
			_ = c.SetReadDeadline(time.Time{})
			if _, err := c.Read(make([]byte, 8)); !errors.Is(err, os.ErrDeadlineExceeded) {
				t.Errorf("read on after half a frame: %v", err)
			}
			_ = c.Close()
		},
		"a goodbye nobody takes": func(t *testing.T) {
			c, s := openRawWebsocket(t, false, true, false)
			defer s.far.Close()
			took(t, miniWebsocketGoodbye, func() { _ = c.Close() })
		},
		"a request nobody answers": func(t *testing.T) {
			c, s := openRawWebsocket(t, true, false, true)
			defer s.far.Close()
			took(t, miniVLESSDialTimeout, func() {
				if _, err := c.Write([]byte("x")); err == nil {
					t.Error("sent")
				}
			})
			_ = c.Close()
		},
		"the caller's limit covers the request": func(t *testing.T) {
			c, s := openRawWebsocket(t, true, false, true)
			defer s.far.Close()
			_ = c.SetDeadline(time.Now().Add(2 * time.Second))
			took(t, 2*time.Second, func() {
				if _, err := c.Write([]byte("x")); err == nil {
					t.Error("sent")
				}
			})
			_ = c.Close()
		},
		"the caller's limit outlasts the request": func(t *testing.T) {
			c, s := openRawWebsocket(t, true, true, true)
			defer s.far.Close()
			_ = c.SetReadDeadline(time.Now().Add(3 * time.Second))
			if _, err := c.Write([]byte("x")); err != nil {
				t.Fatal(err)
			}
			took(t, 3*time.Second, func() {
				if _, err := c.Read(make([]byte, 8)); !errors.Is(err, os.ErrDeadlineExceeded) {
					t.Error(err)
				}
			})
			_ = c.Close()
		},
	} {
		t.Run(name, func(t *testing.T) { synctest.Test(t, run) })
	}
}
