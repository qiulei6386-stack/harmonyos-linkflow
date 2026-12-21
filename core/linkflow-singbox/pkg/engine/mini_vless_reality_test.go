//go:build singbox && with_utls

package engine

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"errors"
	"math/big"
	"net"
	"strings"
	"testing"
	"time"
)

// mini-box VLESS with sing-box's real REALITY client (common/tls, with_utls) and sing-vmess's VLESS client.
// Loopback only, synthetic keys; no real node. Full exchanges with a real REALITY server are in
// mini_vless_reality_server_test.go (RAW wire fields, refusals, cancellation, network switch) and
// mini_loopback_interop_test.go (RAW and Vision through sing-vmess's own service, routed by the engine).

func TestMiniVLESSBuildsTheSingBoxClients(t *testing.T) {
	noDial := func(context.Context, string, string) (net.Conn, error) {
		return nil, errors.New("no dial in this test")
	}
	for _, edit := range []func(*miniVLESSOptions){
		func(*miniVLESSOptions) {},
		func(o *miniVLESSOptions) { o.Flow, o.ShortID = "", "" },
		func(o *miniVLESSOptions) { o.Fingerprint = "firefox" },
	} {
		o := testVLESSOptions()
		edit(&o)
		if d, err := newMiniVLESSLibraryDialer(o, noDial); err != nil || d == nil {
			t.Fatalf("REALITY client for a valid node: %v", err)
		}
	}
	bad := testVLESSOptions()
	bad.PublicKey = "not-a-key"
	if _, err := newMiniVLESSLibraryDialer(bad, noDial); !errors.Is(err, errMiniVLESSConfig) {
		t.Fatalf("invalid node reached the library: %v", err)
	}
	d, err := newMiniVLESSLibraryDialer(testVLESSOptions(), noDial)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.connect(context.Background(), "udp", "198.51.100.1:53"); !errors.Is(err, errMiniVLESSDial) {
		t.Fatalf("a linked XUDP client must reach the synthetic dialer: %v", err)
	}
}

func vlessTestCertificate(t *testing.T, name string) tls.Certificate {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: name},
		DNSNames:     []string{name},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}
}

func vlessTestUUIDBytes(t *testing.T) []byte {
	t.Helper()
	raw := make([]byte, 0, 16)
	hexDigits := strings.ReplaceAll(testVLESSUUID, "-", "")
	for i := 0; i < len(hexDigits); i += 2 {
		var b byte
		for _, c := range hexDigits[i : i+2] {
			b <<= 4
			switch {
			case c >= '0' && c <= '9':
				b |= byte(c - '0')
			default:
				b |= byte(c-'a') + 10
			}
		}
		raw = append(raw, b)
	}
	return raw
}

// An ordinary TLS server holding a certificate for the REALITY server name is not the node: the client must
// refuse it and send it no VLESS request. Nothing falls back to plain TLS.
func TestMiniVLESSRefusesAnOrdinaryTLSServer(t *testing.T) {
	ln, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{vlessTestCertificate(t, "reality.example.test")}})
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	received := make(chan []byte, 1)
	go func() {
		c, err := ln.Accept()
		if err != nil {
			received <- nil
			return
		}
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		var got bytes.Buffer
		buf := make([]byte, 4096)
		for {
			n, err := c.Read(buf)
			got.Write(buf[:n])
			if err != nil {
				break
			}
		}
		received <- got.Bytes()
	}()
	toServer := func(ctx context.Context, _, _ string) (net.Conn, error) {
		var d net.Dialer
		return d.DialContext(ctx, "tcp", ln.Addr().String())
	}
	d, err := newMiniVLESSLibraryDialer(testVLESSOptions(), toServer)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	stream, err := d.connect(context.Background(), "tcp", "198.51.100.10:443")
	if err == nil {
		_ = stream.Close()
		t.Fatal("connected through an ordinary TLS server")
	}
	if !errors.Is(err, errMiniVLESSHandshake) {
		t.Fatalf("refusal: %v", err)
	}
	if time.Since(start) > 5*time.Second {
		t.Fatal("the refusal took the whole dial timeout")
	}
	select {
	case got := <-received:
		if bytes.Contains(got, vlessTestUUIDBytes(t)) {
			t.Fatal("the VLESS request reached a server that is not the node")
		}
	case <-time.After(6 * time.Second):
		t.Fatal("the client kept its socket open")
	}
}

// A node that accepts and then never answers: a cancelled or expired dial ends the real handshake at once
// and closes its socket.
func TestMiniVLESSRealityHandshakeEndsOnCancelAndTimeout(t *testing.T) {
	node := newVLESSNode(t)
	d, err := newMiniVLESSLibraryDialer(testVLESSOptions(), node.dial)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	timer := time.AfterFunc(100*time.Millisecond, cancel)
	defer timer.Stop()
	start := time.Now()
	if _, err := d.connect(ctx, "tcp", "198.51.100.10:443"); !errors.Is(err, context.Canceled) {
		t.Fatalf("cancel: %v", err)
	}
	if time.Since(start) > 3*time.Second {
		t.Fatal("cancellation did not end the REALITY handshake")
	}
	vlessPeerSeesClose(t, node.nextPeer(t))

	d.timeout = 200 * time.Millisecond
	start = time.Now()
	if _, err := d.connect(context.Background(), "tcp", "198.51.100.10:443"); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("timeout: %v", err)
	}
	if time.Since(start) > 3*time.Second {
		t.Fatal("the deadline did not end the REALITY handshake")
	}
	vlessPeerSeesClose(t, node.nextPeer(t))
	if open := node.open(); open != 0 {
		t.Fatalf("%d sockets left open", open)
	}
}
