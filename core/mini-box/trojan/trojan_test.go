package trojan

import (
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
	"net/netip"
	"strings"
	"testing"
	"time"
)

const (
	testName = "server.example"
	// SHA-224 test vector for the synthetic password "abc".
	authLine = "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7\r\n"
	nameDst  = "\x03\x0bapi.example\x01\xbb"
	ip4Dst   = "\x01\xc0\x00\x02\x01\x01\xbb"
	ip6Dst   = "\x04\x20\x01\x0d\xb8\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x01\xbb"
)

var testEndpoint = netip.MustParseAddrPort("[::1]:443")

// Both the short-lived certificate and its trust pool exist only in this test.
func identity(t *testing.T) (tls.Certificate, *x509.CertPool) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1), DNSNames: []string{testName},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, key.Public(), key)
	if err != nil {
		t.Fatal(err)
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(cert)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, roots
}

// pair is a connection within this device. Like any other it takes bytes that nobody reads yet, which net.Pipe does not: a
// node sends its session tickets along with its handshake.
func pair(t *testing.T) (client, server net.Conn) {
	t.Helper()
	door, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer door.Close()
	if client, err = net.Dial("tcp", door.Addr().String()); err != nil {
		t.Fatal(err)
	}
	if server, err = door.Accept(); err != nil {
		t.Fatal(err)
	}
	return client, server
}

func testClient(t *testing.T, peer func(*tls.Conn) error) *client {
	t.Helper()
	cert, pool := identity(t)
	dial := func(ctx context.Context, network, address string) (net.Conn, error) {
		if network != "tcp" || address != testEndpoint.String() {
			t.Fatal("unexpected endpoint")
		}
		client, server := pair(t)
		server.SetDeadline(time.Now().Add(3 * time.Second))
		done := make(chan error, 1)
		go func() {
			defer server.Close()
			s := tls.Server(server, &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS12})
			done <- peer(s)
		}()
		t.Cleanup(func() {
			client.Close()
			if err := <-done; err != nil {
				t.Error(err)
			}
		})
		return client, nil
	}
	c, err := newClient(testEndpoint, testName, "abc", dial)
	if err != nil {
		t.Fatal(err)
	}
	if c.config.RootCAs != nil || c.config.InsecureSkipVerify || c.config.MinVersion < tls.VersionTLS12 {
		t.Fatal("unexpected TLS defaults")
	}
	c.config.RootCAs = pool
	return c
}

func expect(r io.Reader, want string) error {
	buf := make([]byte, len(want))
	if _, err := io.ReadFull(r, buf); err != nil {
		return err
	}
	if string(buf) != want {
		return errors.New("wire bytes differ")
	}
	return nil
}

func TestVerifiedTLS(t *testing.T) {
	for _, tc := range []struct{ network, address, dst string }{
		{"tcp", "api.example:443", nameDst}, {"tcp", "192.0.2.1:443", ip4Dst}, {"tcp", "[2001:db8::1]:443", ip6Dst},
		{"udp", "api.example:443", nameDst}, {"udp", "192.0.2.1:443", ip4Dst}, {"udp", "[2001:db8::1]:443", ip6Dst},
	} {
		t.Run(tc.network+tc.address, func(t *testing.T) {
			t.Parallel()
			cmd, payload, reply := "\x01", "send", "back"
			if tc.network == "udp" {
				cmd = "\x03"
				payload = tc.dst + "\x00\x04\r\nsend"
				reply = tc.dst + "\x00\x04\r\nback"
			}
			c := testClient(t, func(s *tls.Conn) error {
				if err := expect(s, authLine+cmd+tc.dst+"\r\n"+payload); err != nil {
					return err
				}
				if s.ConnectionState().ServerName != testName {
					return errors.New("incorrect SNI")
				}
				for _, b := range []byte(reply) {
					if _, err := s.Write([]byte{b}); err != nil {
						return err
					}
				}
				return nil
			})
			ctx, cancel := context.WithCancel(t.Context())
			conn, err := c.connect(ctx, tc.network, tc.address)
			cancel()
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			if n, err := conn.Write([]byte("send")); err != nil || n != 4 {
				t.Fatalf("write %d %v", n, err)
			}
			if err := expect(conn, "back"); err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestRejectTLS(t *testing.T) {
	for _, wrongName := range []bool{false, true} {
		c := testClient(t, func(s *tls.Conn) error {
			if err := s.Handshake(); err == nil {
				return errors.New("server completed untrusted handshake")
			}
			return nil
		})
		if wrongName {
			c.config.ServerName = "wrong.example"
		} else {
			c.config.RootCAs = x509.NewCertPool()
		}
		if conn, err := c.connect(t.Context(), "tcp", "api.example:443"); conn != nil || err != errTLS {
			t.Errorf("expected sanitized TLS error, got %v", err)
		}
	}
}

func TestHandshakeCancellation(t *testing.T) {
	for _, want := range []error{context.Canceled, context.DeadlineExceeded} {
		ctx, cancel := context.WithTimeout(t.Context(), 100*time.Millisecond)
		connect, err := New(testEndpoint, testName, "abc", func(ctx context.Context, network, address string) (net.Conn, error) {
			client, server := net.Pipe()
			deferCleanup := make(chan error, 1)
			server.SetDeadline(time.Now().Add(time.Second))
			go func() {
				defer server.Close()
				buf := make([]byte, 4096)
				if _, err := server.Read(buf); err != nil {
					deferCleanup <- err
					return
				}
				if want == context.Canceled {
					cancel()
				}
				_, err := io.Copy(io.Discard, server)
				deferCleanup <- err
			}()
			t.Cleanup(func() {
				if err := <-deferCleanup; err != nil {
					t.Error(err)
				}
			})
			return client, nil
		})
		if err != nil {
			t.Fatal(err)
		}
		_, err = connect(ctx, "udp", "api.example:443")
		cancel()
		if !errors.Is(err, want) {
			t.Errorf("got %v, want %v", err, want)
		}
	}
}

func TestValidation(t *testing.T) {
	calls := 0
	dial := func(context.Context, string, string) (net.Conn, error) {
		calls++
		return nil, fmt.Errorf("secret %s", testName)
	}
	for _, tc := range []struct {
		ep         netip.AddrPort
		name, pass string
	}{
		{testEndpoint, "", "abc"}, {testEndpoint, testName, ""}, {netip.AddrPort{}, testName, "abc"}, {testEndpoint, "bad host", "abc"},
	} {
		if _, err := New(tc.ep, tc.name, tc.pass, dial); err == nil {
			t.Fatal("invalid configuration accepted")
		}
	}
	connect, err := New(testEndpoint, testName, "abc", dial)
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range [][2]string{{"ip", "api.example:443"}, {"tcp", "local:0"}, {"udp", "bad..name:53"}, {"udp", "[fe80::1%en0]:53"}, {"tcp", "224.0.0.1:1"}, {"tcp", "a:70000"}} {
		if _, err := connect(t.Context(), tc[0], tc[1]); err != errTarget {
			t.Errorf("invalid target returned %v", err)
		}
	}
	if _, err := connect(t.Context(), "tcp", "api.example:443"); err != errDial || strings.Contains(err.Error(), testName) || calls != 1 {
		t.Fatal("transport error was not isolated")
	}
}

func TestConnectSharesEarlierDeadline(t *testing.T) {
	for _, budget := range []time.Duration{time.Second, time.Minute} {
		ctx, cancel := context.WithTimeout(t.Context(), budget)
		start := time.Now()
		connect, err := New(testEndpoint, testName, "abc", func(got context.Context, _, _ string) (net.Conn, error) {
			limit, ok := got.Deadline()
			if !ok || limit.After(time.Now().Add(10*time.Second)) {
				t.Fatal("missing upper bound")
			}
			if budget <= 10*time.Second {
				if got != ctx {
					t.Fatal("redundant child of tighter context")
				}
			} else if limit.Before(start.Add(10 * time.Second)) {
				t.Fatal("unexpected deadline")
			}
			return nil, errDial
		})
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		_, err = connect(ctx, "tcp", "api.example:443")
		if err != errDial || ctx.Err() != nil {
			t.Errorf("dial %v, parent %v", err, ctx.Err())
		}
		cancel()
	}
}

// Cancel at the boundary between TLS and the first application write.
// Hold back asynchronous socket closure so it cannot mask a late write.
type cancelOnFirstWriteCheck struct {
	context.Context
	cancel context.CancelFunc
}

func (c cancelOnFirstWriteCheck) Value(key any) any {
	if _, ok := key.(firstWriteKey); ok {
		c.cancel()
	}
	return c.Context.Value(key)
}

type heldClose struct {
	net.Conn
	release <-chan struct{}
}

func (c heldClose) Close() error {
	select {
	case <-c.release:
	case <-time.After(3 * time.Second):
	}
	return c.Conn.Close()
}
func TestCancelBeforeTrojanRequest(t *testing.T) {
	release := make(chan struct{})
	defer close(release)
	c := testClient(t, func(peer *tls.Conn) error {
		if err := peer.Handshake(); err != nil {
			return err
		}
		var buf [1]byte
		n, err := peer.Read(buf[:])
		if n != 0 || err == nil {
			return errors.New("application bytes sent after cancellation")
		}
		if e, ok := err.(net.Error); ok && e.Timeout() {
			return err
		}
		return nil
	})
	dial := c.dial
	c.dial = func(ctx context.Context, kind, addr string) (net.Conn, error) {
		raw, err := dial(ctx, kind, addr)
		if err != nil {
			return nil, err
		}
		return heldClose{raw, release}, nil
	}
	ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
	defer cancel()
	conn, err := c.connect(cancelOnFirstWriteCheck{ctx, cancel}, "tcp", "api.example:443")
	if conn != nil || !errors.Is(err, context.Canceled) {
		t.Fatalf("expected cancellation, got %v", err)
	}
}
