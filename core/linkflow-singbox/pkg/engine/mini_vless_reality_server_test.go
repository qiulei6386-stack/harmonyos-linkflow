//go:build singbox && with_utls

package engine

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	stdtls "crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/common/tls"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/logger"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// mini-box's VLESS REALITY client against a real REALITY server on loopback: sing-box's own server
// (common/tls, the same module the host already links), with a synthetic x25519 key and short ID, borrowing
// its handshake from a loopback TLS 1.3 site that holds a certificate for the REALITY server name. Behind it
// a minimal VLESS reader records each request exactly as the protocol defines it and echoes the stream.
// This fixture exercises TCP/RAW. TestMiniLocalRealityExchange also covers Vision with a library peer.

const realityServerName = "reality.example.test"

// startRealityListener closes each connection on handler exit. In particular, the TLS
// peer must send EOF after a rejected handshake so both halves of the relay can finish.
// Stop the accept loop before draining connections, even if cleanup races with Accept.
func startRealityListener(t *testing.T, ln net.Listener, serve func(net.Conn)) {
	t.Helper()
	var accepted []net.Conn
	var workers sync.WaitGroup
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			accepted = append(accepted, c)
			workers.Add(1)
			go func() {
				defer workers.Done()
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(8 * time.Second))
				serve(c)
			}()
		}
	}()
	t.Cleanup(func() {
		_ = ln.Close()
		<-stopped
		for _, c := range accepted {
			_ = c.Close()
		}
		workers.Wait()
	})
}

// The optional callback holds a handshake open when the target has actually
// received the first byte. The cancellation test does not rely on scheduler timing.
func realityHandshakeTarget(t *testing.T, stall func()) netip.AddrPort {
	t.Helper()
	var ln net.Listener
	var err error
	if stall != nil {
		ln, err = net.Listen("tcp", "127.0.0.1:0")
	} else {
		ln, err = stdtls.Listen("tcp", "127.0.0.1:0", &stdtls.Config{
			Certificates: []stdtls.Certificate{vlessTestCertificate(t, realityServerName)},
			MinVersion:   stdtls.VersionTLS13,
			// A fixed key exchange keeps the borrowed handshake deterministic across Go releases.
			CurvePreferences: []stdtls.CurveID{stdtls.X25519},
		})
	}
	if err != nil {
		t.Fatal(err)
	}
	startRealityListener(t, ln, func(c net.Conn) {
		if stall != nil {
			var b [1]byte
			if _, err := io.ReadFull(c, b[:]); err == nil {
				stall()
			}
			return
		}
		_, _ = io.Copy(io.Discard, c)
	})
	return netip.MustParseAddrPort(ln.Addr().String())
}

// newRealityTestServerConfig builds sing-box's REALITY server for the handshake target, with a fresh x25519
// key and the short ID of testVLESSOptions. It returns the config and the public key for the client.
func newRealityTestServerConfig(t *testing.T, handshake netip.AddrPort) (tls.ServerConfig, string) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	options := option.InboundTLSOptions{Enabled: true, ServerName: realityServerName, Reality: &option.InboundRealityOptions{
		Enabled: true, PrivateKey: base64.RawURLEncoding.EncodeToString(key.Bytes()), ShortID: []string{testVLESSOptions().ShortID},
		Handshake: option.InboundRealityHandshakeOptions{ServerOptions: option.ServerOptions{
			Server: handshake.Addr().String(), ServerPort: handshake.Port(),
		}},
	}}
	server, err := tls.NewRealityServer(context.Background(), logger.NOP(), options)
	if err != nil {
		t.Fatalf("REALITY server: %v", err)
	}
	if err := server.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = server.Close() })
	return server, base64.RawURLEncoding.EncodeToString(key.PublicKey().Bytes())
}

type realityTestRequest struct {
	user    []byte
	command byte
	target  string
}

// readVLESSTestRequest reads one VLESS request as the protocol defines it: version 0, the user's UUID, the
// addons, then the command, the port and the address (1 IPv4, 2 name, 3 IPv6).
func readVLESSTestRequest(r io.Reader) (realityTestRequest, error) {
	var req realityTestRequest
	head := make([]byte, 18)
	if _, err := io.ReadFull(r, head); err != nil {
		return req, err
	}
	if head[0] != 0 {
		return req, errors.New("VLESS version")
	}
	req.user = append([]byte(nil), head[1:17]...)
	if _, err := io.ReadFull(r, make([]byte, head[17])); err != nil {
		return req, err
	}
	var tail [4]byte // command, port, address type
	if _, err := io.ReadFull(r, tail[:]); err != nil {
		return req, err
	}
	req.command = tail[0]
	port := binary.BigEndian.Uint16(tail[1:3])
	var host string
	switch tail[3] {
	case 1:
		var a [4]byte
		if _, err := io.ReadFull(r, a[:]); err != nil {
			return req, err
		}
		host = netip.AddrFrom4(a).String()
	case 2:
		var n [1]byte
		if _, err := io.ReadFull(r, n[:]); err != nil {
			return req, err
		}
		name := make([]byte, n[0])
		if _, err := io.ReadFull(r, name); err != nil {
			return req, err
		}
		host = string(name)
	case 3:
		var a [16]byte
		if _, err := io.ReadFull(r, a[:]); err != nil {
			return req, err
		}
		host = netip.AddrFrom16(a).String()
	default:
		return req, errors.New("VLESS address type")
	}
	req.target = net.JoinHostPort(host, strconv.Itoa(int(port)))
	return req, nil
}

// realityTestServer is the REALITY server on loopback with the VLESS reader behind it.
type realityTestServer struct {
	ln        net.Listener
	publicKey string
	mu        sync.Mutex
	requests  []realityTestRequest
	refused   int
	ended     chan struct{} // one signal per completed handler, including refused handshakes
}

func startRealityTestServer(t *testing.T, handshake netip.AddrPort) *realityTestServer {
	t.Helper()
	config, publicKey := newRealityTestServerConfig(t, handshake)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	s := &realityTestServer{ln: ln, publicKey: publicKey, ended: make(chan struct{}, 16)}
	startRealityListener(t, ln, func(raw net.Conn) {
		s.handle(config, raw)
		s.ended <- struct{}{}
	})
	return s
}

func (s *realityTestServer) handle(config tls.ServerConfig, raw net.Conn) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	conn, err := tls.ServerHandshake(ctx, raw, config)
	cancel()
	if err != nil {
		// Not this node's client: REALITY showed it the borrowed site, and nothing reached VLESS.
		s.mu.Lock()
		s.refused++
		s.mu.Unlock()
		return
	}
	defer conn.Close()
	req, err := readVLESSTestRequest(conn)
	if err != nil {
		return
	}
	s.mu.Lock()
	s.requests = append(s.requests, req)
	s.mu.Unlock()
	if _, err := conn.Write([]byte{0, 0}); err == nil { // version 0, no addons
		_, _ = io.Copy(conn, conn)
	}
}

// dial reaches the loopback server in place of the synthetic node address, as the protected dialer would.
func (s *realityTestServer) dial(ctx context.Context, network, address string) (net.Conn, error) {
	if network != "tcp" || address != "203.0.113.7:443" {
		return nil, fmt.Errorf("unexpected dial %s %s", network, address)
	}
	var d net.Dialer
	return d.DialContext(ctx, "tcp", s.ln.Addr().String())
}

func (s *realityTestServer) snapshot() ([]realityTestRequest, int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]realityTestRequest(nil), s.requests...), s.refused
}

func realityRawOptions(publicKey string) miniVLESSOptions {
	o := testVLESSOptions()
	o.Flow = "" // TCP/RAW
	o.PublicKey = publicKey
	return o
}

func realityEcho(t *testing.T, stream net.Conn, payload string) {
	t.Helper()
	_ = stream.SetDeadline(time.Now().Add(5 * time.Second))
	if _, err := stream.Write([]byte(payload)); err != nil {
		t.Fatalf("write: %v", err)
	}
	got := make([]byte, len(payload))
	if _, err := io.ReadFull(stream, got); err != nil || string(got) != payload {
		t.Fatalf("echo %q: %v", got, err)
	}
	_ = stream.SetDeadline(time.Time{})
}

func TestMiniVLESSRealityRoundTripsThroughARealRealityServer(t *testing.T) {
	srv := startRealityTestServer(t, realityHandshakeTarget(t, nil))
	d, err := newMiniVLESSLibraryDialer(realityRawOptions(srv.publicKey), srv.dial)
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	for i, target := range []string{"198.51.100.20:8443", "dest.example.test:443", "[2001:db8::20]:443"} {
		stream, err := d.connect(ctx, "tcp", target)
		if err != nil {
			t.Fatalf("%s: %v", target, err)
		}
		realityEcho(t, stream, fmt.Sprintf("hello %d through REALITY", i))
		_ = stream.Close()
		requests, refused := srv.snapshot()
		if refused != 0 || len(requests) != i+1 {
			t.Fatalf("%s: requests %d, refused %d", target, len(requests), refused)
		}
		got := requests[i]
		if string(got.user) != string(vlessTestUUIDBytes(t)) || got.command != 1 || got.target != target {
			t.Fatalf("%s: unexpected user, command or target", target)
		}
	}
}

// A client without the node's key or short ID is shown the borrowed site and fails its verification: it
// sends no VLESS request, and nothing falls back to plain TLS.
func TestMiniVLESSRealityServerTurnsAwayAWrongKeyOrShortID(t *testing.T) {
	srv := startRealityTestServer(t, realityHandshakeTarget(t, nil))
	other, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	wrongKey := realityRawOptions(base64.RawURLEncoding.EncodeToString(other.PublicKey().Bytes()))
	wrongShortID := realityRawOptions(srv.publicKey)
	wrongShortID.ShortID = "fedcba9876543210"
	for name, o := range map[string]miniVLESSOptions{"wrong key": wrongKey, "wrong short ID": wrongShortID} {
		d, err := newMiniVLESSLibraryDialer(o, srv.dial)
		if err != nil {
			t.Fatal(err)
		}
		start := time.Now()
		if stream, err := d.connect(context.Background(), "tcp", "198.51.100.20:8443"); err == nil {
			_ = stream.Close()
			t.Fatalf("%s: connected", name)
		} else if !errors.Is(err, errMiniVLESSHandshake) {
			t.Fatalf("%s: %v", name, err)
		}
		if time.Since(start) > 5*time.Second {
			t.Fatalf("%s: the refusal took the whole dial timeout", name)
		}
	}
	deadline := time.After(5 * time.Second)
	for range 2 {
		select {
		case <-srv.ended:
		case <-deadline:
			t.Fatal("server did not finish both rejected handshakes")
		}
	}
	requests, refused := srv.snapshot()
	if len(requests) != 0 || refused != 2 {
		t.Fatalf("requests %d, refused %d of 2", len(requests), refused)
	}
}

// The REALITY server waits for a handshake target that never answers: cancelling the dial ends the real
// handshake at once and closes the socket.
func TestMiniVLESSRealityDialWaitingOnTheServerEndsOnCancel(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	release := make(chan struct{})
	defer close(release)
	srv := startRealityTestServer(t, realityHandshakeTarget(t, func() {
		cancel()
		<-release
	}))
	d, err := newMiniVLESSLibraryDialer(realityRawOptions(srv.publicKey), srv.dial)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if _, err := d.connect(ctx, "tcp", "198.51.100.20:8443"); !errors.Is(err, context.Canceled) {
		t.Fatalf("cancel: %v", err)
	}
	if time.Since(start) > 3*time.Second {
		t.Fatal("cancellation did not end the handshake")
	}
	if requests, _ := srv.snapshot(); len(requests) != 0 {
		t.Fatal("a request went through a handshake that never finished")
	}
}

// Through the mini-box engine and the backend's connection tracking: a network switch retires the live
// REALITY stream (its server side ends), the lifecycle count returns to zero, and the new network carries
// new streams.
func TestMiniVLESSRealityStreamRetiresWithItsNetwork(t *testing.T) {
	srv := startRealityTestServer(t, realityHandshakeTarget(t, nil))
	d, err := newMiniVLESSLibraryDialer(realityRawOptions(srv.publicKey), srv.dial)
	if err != nil {
		t.Fatal(err)
	}
	m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}
	engine, err := minibox.Open(minibox.Config{Default: policy.Proxy}, minibox.Outbounds{Proxy: m.track(d.connect)})
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	if err := engine.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	stream, err := engine.DialContext(ctx, "tcp", "198.51.100.20:8443")
	if err != nil {
		t.Fatal(err)
	}
	realityEcho(t, stream, "before the switch")
	if active := m.registry.Snapshot().ActiveTotal; active != 1 {
		t.Fatalf("active before the switch: %d", active)
	}
	if err := engine.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	select {
	case <-srv.ended:
	case <-time.After(3 * time.Second):
		t.Fatal("the server side of the retired stream stayed open")
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 0 {
		t.Fatalf("active after the switch: %d", active)
	}
	_ = stream.SetReadDeadline(time.Now().Add(time.Second))
	if _, err := stream.Read(make([]byte, 1)); err == nil {
		t.Fatal("a retired stream still reads")
	}

	fresh, err := engine.DialContext(ctx, "tcp", "198.51.100.21:8443")
	if err != nil {
		t.Fatal(err)
	}
	realityEcho(t, fresh, "after the switch")
	_ = fresh.Close()
}
