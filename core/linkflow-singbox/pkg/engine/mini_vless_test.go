package engine

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// mini-box VLESS over REALITY: option checks and the lifecycle of one proxied stream, with stand-ins for
// the REALITY and VLESS layers (the real ones are covered by mini_vless_reality_test.go). Synthetic node
// values only; every dial reaches a loopback listener.

const testVLESSUUID = "6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182"

func testVLESSKey() string {
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i + 1)
	}
	return base64.RawURLEncoding.EncodeToString(key)
}

func testVLESSOptions() miniVLESSOptions {
	return miniVLESSOptions{
		Endpoint:    netip.MustParseAddrPort("203.0.113.7:443"),
		UUID:        testVLESSUUID,
		Flow:        miniVisionFlow,
		ServerName:  "reality.example.test",
		PublicKey:   testVLESSKey(),
		ShortID:     "0123456789abcdef",
		Fingerprint: "chrome",
	}
}

func TestMiniVLESSOptionsAreCheckedStrictly(t *testing.T) {
	ok := testVLESSOptions()
	if err := checkMiniVLESS(ok); err != nil {
		t.Fatal(err)
	}
	raw := ok
	raw.Flow, raw.ShortID = "", ""
	if err := checkMiniVLESS(raw); err != nil {
		t.Fatalf("RAW stream without a short ID: %v", err)
	}
	upper := ok
	upper.UUID = strings.ToUpper(testVLESSUUID)
	if err := checkMiniVLESS(upper); err != nil {
		t.Fatalf("upper-case UUID: %v", err)
	}
	for _, fp := range miniVLESSFingerprints {
		o := ok
		o.Fingerprint = fp
		if err := checkMiniVLESS(o); err != nil {
			t.Fatalf("fingerprint %s: %v", fp, err)
		}
	}
	cases := []struct {
		option string
		edit   func(*miniVLESSOptions)
	}{
		{"server", func(o *miniVLESSOptions) { o.Endpoint = netip.AddrPort{} }},
		{"server", func(o *miniVLESSOptions) { o.Endpoint = netip.MustParseAddrPort("203.0.113.7:0") }},
		{"server", func(o *miniVLESSOptions) { o.Endpoint = netip.MustParseAddrPort("127.0.0.1:443") }},
		{"server", func(o *miniVLESSOptions) { o.Endpoint = netip.MustParseAddrPort("[::ffff:203.0.113.7]:443") }},
		{"server", func(o *miniVLESSOptions) { o.Endpoint = netip.MustParseAddrPort("[fe80::1%eth0]:443") }},
		{"server", func(o *miniVLESSOptions) { o.Endpoint = netip.MustParseAddrPort("0.0.0.0:443") }},
		{"uuid", func(o *miniVLESSOptions) { o.UUID = "" }},
		{"uuid", func(o *miniVLESSOptions) { o.UUID = "user@example.test" }},
		{"uuid", func(o *miniVLESSOptions) { o.UUID = "00000000-0000-0000-0000-000000000000" }},
		{"uuid", func(o *miniVLESSOptions) { o.UUID = strings.ReplaceAll(testVLESSUUID, "-", "") }},
		{"uuid", func(o *miniVLESSOptions) { o.UUID = testVLESSUUID[:35] + "g" }},
		{"flow", func(o *miniVLESSOptions) { o.Flow = "xtls-rprx-vision-udp443" }},
		{"flow", func(o *miniVLESSOptions) { o.Flow = "xtls-rprx-direct" }},
		{"flow", func(o *miniVLESSOptions) { o.Flow = "XTLS-RPRX-VISION" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "203.0.113.7" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "2001:db8::1" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "bad name.example.test" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "-lead.example.test" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "trailing.example.test." }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = "123.456" }},
		{"server_name", func(o *miniVLESSOptions) { o.ServerName = strings.Repeat("a", 64) + ".test" }},
		{"reality_public_key", func(o *miniVLESSOptions) { o.PublicKey = "" }},
		{"reality_public_key", func(o *miniVLESSOptions) { o.PublicKey = testVLESSKey() + "=" }},
		{"reality_public_key", func(o *miniVLESSOptions) { o.PublicKey = base64.RawURLEncoding.EncodeToString(make([]byte, 31)) }},
		{"reality_public_key", func(o *miniVLESSOptions) { o.PublicKey = strings.Repeat("!", 43) }},
		{"reality_short_id", func(o *miniVLESSOptions) { o.ShortID = "abc" }},
		{"reality_short_id", func(o *miniVLESSOptions) { o.ShortID = "0123456789abcdef01" }},
		{"reality_short_id", func(o *miniVLESSOptions) { o.ShortID = "zz" }},
		{"utls_fingerprint", func(o *miniVLESSOptions) { o.Fingerprint = "" }},
		{"utls_fingerprint", func(o *miniVLESSOptions) { o.Fingerprint = "Chrome" }},
		{"utls_fingerprint", func(o *miniVLESSOptions) { o.Fingerprint = "golang" }},
	}
	for _, c := range cases {
		o := ok
		c.edit(&o)
		err := checkMiniVLESS(o)
		var optErr *miniVLESSOptionError
		if !errors.As(err, &optErr) || optErr.option != c.option || !errors.Is(err, errMiniVLESSConfig) {
			t.Fatalf("%s: got %v", c.option, err)
		}
		for _, secret := range []string{o.UUID, o.PublicKey, o.ShortID} {
			if len(secret) > 2 && strings.Contains(err.Error(), secret) {
				t.Fatalf("%s: the error carries an option value", c.option)
			}
		}
	}
}

func TestMiniVLESSRealityDocumentIsTheAppTLSBlock(t *testing.T) {
	o := testVLESSOptions()
	raw, err := json.Marshal(miniRealityTLSDocument(o))
	if err != nil {
		t.Fatal(err)
	}
	want := `{"enabled":true,"server_name":"reality.example.test","utls":{"enabled":true,"fingerprint":"chrome"},` +
		`"reality":{"enabled":true,"public_key":"` + o.PublicKey + `","short_id":"0123456789abcdef"}}`
	if string(raw) != want {
		t.Fatalf("TLS block\n got %s\nwant %s", raw, want)
	}
	for _, never := range []string{"insecure", "alpn", "certificate", "ech", "min_version"} {
		if strings.Contains(string(raw), never) {
			t.Fatalf("TLS block sets %s", never)
		}
	}
}

// vlessSocket is the client side of one protected connection; it counts closes.
type vlessSocket struct {
	net.Conn
	closes atomic.Int32
}

func (s *vlessSocket) Close() error {
	s.closes.Add(1)
	return s.Conn.Close()
}

// vlessNode is a loopback stand-in for the node: every protected dial reaches it, and it keeps the server
// side of each connection so a test can see when the client closed its socket.
type vlessNode struct {
	ln      net.Listener
	dials   atomic.Int32
	mu      sync.Mutex
	sockets []*vlessSocket
	peers   chan net.Conn
}

func newVLESSNode(t *testing.T) *vlessNode {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	n := &vlessNode{ln: ln, peers: make(chan net.Conn, 16)}
	var accepted []net.Conn
	stopping, done := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(done)
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			accepted = append(accepted, c)
			select {
			case n.peers <- c:
			case <-stopping:
				return
			}
		}
	}()
	t.Cleanup(func() {
		close(stopping)
		_ = ln.Close()
		<-done // Include the last accepted peer, even when the queue filled.
		for _, c := range accepted {
			_ = c.Close()
		}
	})
	return n
}

func (n *vlessNode) dial(ctx context.Context, network, address string) (net.Conn, error) {
	n.dials.Add(1)
	if network != "tcp" || address != "203.0.113.7:443" {
		return nil, fmt.Errorf("unexpected dial %s %s", network, address)
	}
	var d net.Dialer
	c, err := d.DialContext(ctx, "tcp", n.ln.Addr().String())
	if err != nil {
		return nil, err
	}
	s := &vlessSocket{Conn: c}
	n.mu.Lock()
	n.sockets = append(n.sockets, s)
	n.mu.Unlock()
	return s, nil
}

// open counts client sockets never closed.
func (n *vlessNode) open() int {
	n.mu.Lock()
	defer n.mu.Unlock()
	open := 0
	for _, s := range n.sockets {
		if s.closes.Load() == 0 {
			open++
		}
	}
	return open
}

// nextPeer is the server side of the next accepted connection.
func (n *vlessNode) nextPeer(t *testing.T) net.Conn {
	t.Helper()
	select {
	case c := <-n.peers:
		return c
	case <-time.After(3 * time.Second):
		t.Fatal("no connection reached the node")
		return nil
	}
}

// vlessPeerSeesClose reads the server side until the client's close arrives, and returns what was read.
func vlessPeerSeesClose(t *testing.T, peer net.Conn) []byte {
	t.Helper()
	_ = peer.SetReadDeadline(time.Now().Add(3 * time.Second))
	data, err := io.ReadAll(peer)
	var timeout net.Error
	if errors.As(err, &timeout) && timeout.Timeout() {
		t.Fatal("the client kept its socket open")
	}
	return data
}

// vlessLayer stands for the REALITY or VLESS layer: bytes pass through, and a graceful Close (which on a
// real TLS stream writes a close alert) is counted.
type vlessLayer struct {
	net.Conn
	graceful atomic.Int32
}

func (l *vlessLayer) Close() error {
	l.graceful.Add(1)
	return l.Conn.Close()
}

// vlessLeakyLayer fails every read with library text that names the node.
type vlessLeakyLayer struct{ net.Conn }

func (l *vlessLeakyLayer) Read([]byte) (int, error) {
	return 0, errors.New("tls: " + testVLESSUUID + " rejected by reality.example.test")
}

func vlessPassThrough(conn net.Conn, target string) (net.Conn, error) { return conn, nil }

func TestMiniVLESSStreamLifecycle(t *testing.T) {
	ctx := context.Background()
	secureOK := func(_ context.Context, raw net.Conn) (net.Conn, error) { return &vlessLayer{Conn: raw}, nil }
	// A handshake that waits for the server, which never answers: like a path that went away.
	secureStuck := func(_ context.Context, raw net.Conn) (net.Conn, error) {
		_, err := raw.Read(make([]byte, 1))
		return nil, err
	}
	dialer := func(t *testing.T, node *vlessNode, secure func(context.Context, net.Conn) (net.Conn, error),
		request func(net.Conn, string) (net.Conn, error)) *miniVLESSDialer {
		d, err := newMiniVLESSDialer(testVLESSOptions(), node.dial, secure, request)
		if err != nil {
			t.Fatal(err)
		}
		return d
	}

	t.Run("refuses UDP and malformed targets before dialing", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, secureOK, vlessPassThrough)
		if _, err := d.connect(ctx, "udp", "198.51.100.1:53"); !errors.Is(err, errMiniVLESSUDP) {
			t.Fatalf("udp: %v", err)
		}
		for _, network := range []string{"ip", "", "tcp4"} {
			if _, err := d.connect(ctx, network, "198.51.100.1:443"); !errors.Is(err, errMiniVLESSTarget) {
				t.Fatalf("network %q: %v", network, err)
			}
		}
		for _, target := range []string{"198.51.100.1:0", "198.51.100.1", "[fe80::1%eth0]:443", "bad host:443", "a/b:443", ":443"} {
			if _, err := d.connect(ctx, "tcp", target); !errors.Is(err, errMiniVLESSTarget) {
				t.Fatalf("target %q: %v", target, err)
			}
		}
		if node.dials.Load() != 0 {
			t.Fatal("a refused request opened a socket")
		}
	})

	t.Run("a failed dial reports itself and leaves nothing open", func(t *testing.T) {
		d, err := newMiniVLESSDialer(testVLESSOptions(), func(context.Context, string, string) (net.Conn, error) {
			return nil, errors.New("connect: " + testVLESSUUID)
		}, secureOK, vlessPassThrough)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := d.connect(ctx, "tcp", "198.51.100.1:443"); !errors.Is(err, errMiniVLESSDial) || strings.Contains(err.Error(), testVLESSUUID) {
			t.Fatalf("dial failure: %v", err)
		}
	})

	t.Run("a failed handshake is not passed on and closes the socket", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, func(context.Context, net.Conn) (net.Conn, error) {
			return nil, errors.New("reality verification failed for " + testVLESSUUID)
		}, vlessPassThrough)
		_, err := d.connect(ctx, "tcp", "198.51.100.1:443")
		if !errors.Is(err, errMiniVLESSHandshake) || strings.Contains(err.Error(), testVLESSUUID) {
			t.Fatalf("handshake failure: %v", err)
		}
		vlessPeerSeesClose(t, node.nextPeer(t))
		if node.open() != 0 {
			t.Fatal("socket left open")
		}
	})

	t.Run("a failed request closes the socket", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, secureOK, func(net.Conn, string) (net.Conn, error) { return nil, io.ErrClosedPipe })
		if _, err := d.connect(ctx, "tcp", "198.51.100.1:443"); !errors.Is(err, errMiniVLESSIO) {
			t.Fatalf("request failure: %v", err)
		}
		vlessPeerSeesClose(t, node.nextPeer(t))
		if node.open() != 0 {
			t.Fatal("socket left open")
		}
	})

	t.Run("a cancelled handshake returns at once and closes the socket", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, secureStuck, vlessPassThrough)
		cctx, cancel := context.WithCancel(ctx)
		timer := time.AfterFunc(50*time.Millisecond, cancel)
		defer timer.Stop()
		start := time.Now()
		if _, err := d.connect(cctx, "tcp", "198.51.100.1:443"); !errors.Is(err, context.Canceled) {
			t.Fatalf("cancel: %v", err)
		}
		if time.Since(start) > 2*time.Second {
			t.Fatal("cancellation did not end the handshake")
		}
		vlessPeerSeesClose(t, node.nextPeer(t))
		if node.open() != 0 {
			t.Fatal("socket left open")
		}
	})

	t.Run("an expired handshake times out and closes the socket", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, secureStuck, vlessPassThrough)
		d.timeout = 100 * time.Millisecond
		start := time.Now()
		if _, err := d.connect(ctx, "tcp", "198.51.100.1:443"); !errors.Is(err, context.DeadlineExceeded) {
			t.Fatalf("timeout: %v", err)
		}
		if time.Since(start) > 2*time.Second {
			t.Fatal("the deadline did not end the handshake")
		}
		vlessPeerSeesClose(t, node.nextPeer(t))
		if node.open() != 0 {
			t.Fatal("socket left open")
		}
	})

	t.Run("the request reaches the node before connect returns", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, secureOK, func(conn net.Conn, target string) (net.Conn, error) {
			_, err := conn.Write([]byte("request " + target + "\n"))
			return conn, err
		})
		stream, err := d.connect(ctx, "tcp", "[2001:db8::1]:8443")
		if err != nil {
			t.Fatal(err)
		}
		defer stream.Close()
		peer := node.nextPeer(t)
		_ = peer.SetReadDeadline(time.Now().Add(3 * time.Second))
		got := make([]byte, len("request [2001:db8::1]:8443\n"))
		if _, err := io.ReadFull(peer, got); err != nil || string(got) != "request [2001:db8::1]:8443\n" {
			t.Fatalf("request not flushed: %q %v", got, err)
		}
	})

	t.Run("Abort drops the socket without a graceful close; Close closes both", func(t *testing.T) {
		node := newVLESSNode(t)
		var layers []*vlessLayer
		d := dialer(t, node, func(_ context.Context, raw net.Conn) (net.Conn, error) {
			l := &vlessLayer{Conn: raw}
			layers = append(layers, l)
			return l, nil
		}, vlessPassThrough)
		aborted, err := d.connect(ctx, "tcp", "198.51.100.1:443")
		if err != nil {
			t.Fatal(err)
		}
		a, ok := aborted.(interface{ Abort() error })
		if !ok {
			t.Fatal("the stream cannot be aborted")
		}
		_ = a.Abort()
		vlessPeerSeesClose(t, node.nextPeer(t))
		if layers[0].graceful.Load() != 0 {
			t.Fatal("Abort wrote a graceful close")
		}
		closed, err := d.connect(ctx, "tcp", "198.51.100.1:443")
		if err != nil {
			t.Fatal(err)
		}
		_ = closed.Close()
		vlessPeerSeesClose(t, node.nextPeer(t))
		if layers[1].graceful.Load() != 1 || node.open() != 0 {
			t.Fatal("Close did not end both layers")
		}
	})

	t.Run("stream errors never carry library text", func(t *testing.T) {
		node := newVLESSNode(t)
		d := dialer(t, node, func(_ context.Context, raw net.Conn) (net.Conn, error) {
			return &vlessLeakyLayer{Conn: raw}, nil
		}, vlessPassThrough)
		stream, err := d.connect(ctx, "tcp", "198.51.100.1:443")
		if err != nil {
			t.Fatal(err)
		}
		defer stream.Close()
		if _, err := stream.Read(make([]byte, 8)); !errors.Is(err, errMiniVLESSIO) || strings.Contains(err.Error(), testVLESSUUID) {
			t.Fatalf("read error passed on: %v", err)
		}
		if err := stream.(interface{ CloseWrite() error }).CloseWrite(); !errors.Is(err, errors.ErrUnsupported) {
			t.Fatalf("half close without support: %v", err)
		}
	})
}
