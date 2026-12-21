package socks5

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"
)

var endpoint = netip.MustParseAddrPort("[::1]:1080")

// The injected transport never opens a socket or resolves a name.
func pipeDial(t *testing.T, peer func(net.Conn) error) func(context.Context, string, string) (net.Conn, error) {
	t.Helper()
	client, server := net.Pipe()
	done := make(chan error, 1)
	server.SetDeadline(time.Now().Add(2 * time.Second))
	go func() {
		defer server.Close()
		done <- peer(server)
	}()
	t.Cleanup(func() {
		// Wait for the peer's EOF check before cleanup can mask a leak.
		if err := <-done; err != nil {
			t.Error(err)
		}
		client.Close()
	})
	calls := 0
	connect, err := New(endpoint, func(ctx context.Context, network, address string) (net.Conn, error) {
		calls++
		if calls != 1 || network != "tcp" || address != endpoint.String() {
			t.Fatalf("unexpected dial %d %s %s", calls, network, address)
		}
		if d, ok := ctx.Deadline(); !ok || time.Until(d) > 5*time.Second {
			t.Fatal("missing handshake timeout")
		}
		return client, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return connect
}

type shortWriter struct {
	net.Conn
}

func (c shortWriter) Write(p []byte) (int, error) {
	return len(p) - 1, nil
}

func TestTransportFailure(t *testing.T) {
	for _, cause := range []error{errors.New("api.example"), nil} {
		client, server := net.Pipe()
		defer server.Close()
		defer client.Close()
		connect, err := New(endpoint, func(context.Context, string, string) (net.Conn, error) {
			return shortWriter{client}, cause
		})
		if err != nil {
			t.Fatal(err)
		}
		c, err := connect(t.Context(), "tcp", "api.example:443")
		if err == nil || c != nil || strings.Contains(err.Error(), "api.example") {
			t.Fatalf("expected sanitized failure, got %v", err)
		}
		server.SetReadDeadline(time.Now().Add(time.Second))
		if _, err := server.Read(make([]byte, 1)); err != io.EOF {
			t.Fatalf("wanted EOF on transport failure, got %v", err)
		}
	}
}

func expect(c net.Conn, want string) error {
	p := make([]byte, len(want))
	if _, err := io.ReadFull(c, p); err != nil {
		return err
	}
	if string(p) != want {
		return fmt.Errorf("got %x, want %x", p, want)
	}
	return nil
}

const (
	greeting    = "\x05\x01\x00"
	accepted    = "\x05\x00"
	nameRequest = "\x05\x01\x00\x03\x0bapi.example\x01\xbb"
)

func TestConnect(t *testing.T) {
	for _, tc := range []struct {
		network, address, want, bound string
	}{
		{"tcp", "api.example:443", nameRequest, "\x03\x03abc"},
		{"tcp4", "192.0.2.1:80", "\x05\x01\x00\x01\xc0\x00\x02\x01\x00\x50", "\x01\x00\x00\x00\x00"},
		{"tcp6", "[2001:db8::1]:53", "\x05\x01\x00\x04\x20\x01\x0d\xb8" + strings.Repeat("\x00", 11) + "\x01\x00\x35", "\x04" + strings.Repeat("\x00", 16)},
	} {
		t.Run(tc.network, func(t *testing.T) {
			t.Parallel()
			connect := pipeDial(t, func(c net.Conn) error {
				if err := expect(c, greeting); err != nil {
					return err
				}
				for _, b := range []byte(accepted) {
					if _, err := c.Write([]byte{b}); err != nil {
						return err
					}
				}
				if err := expect(c, tc.want); err != nil {
					return err
				}
				_, err := io.WriteString(c, "\x05\x00\x00"+tc.bound+"\x00\x01payload")
				return err
			})
			ctx, cancel := context.WithCancel(t.Context())
			c, err := connect(ctx, tc.network, tc.address)
			cancel()
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			if err := expect(c, "payload"); err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestMalformedReply(t *testing.T) {
	for _, tc := range []struct{ method, reply string }{
		{"\x05", ""}, {"\x04\x00", ""}, {"\x05\x02", ""}, {"\x05\xff", ""},
		{accepted, "\x05\x00"}, {accepted, "\x05\x01\x00\x01"},
		{accepted, "\x05\x00\x01\x01"}, {accepted, "\x05\x00\x00\xff"},
		{accepted, "\x05\x00\x00\x03\x00"}, {accepted, "\x05\x00\x00\x03\x03abc\x00"},
		{accepted, "\x05\x00\x00\x04\x00"},
	} {
		connect := pipeDial(t, func(c net.Conn) error {
			if err := expect(c, greeting); err != nil {
				return err
			}
			if _, err := io.WriteString(c, tc.method); err != nil {
				return err
			}
			if tc.method == accepted {
				if err := expect(c, nameRequest); err != nil {
					return err
				}
				_, err := io.WriteString(c, tc.reply)
				return err
			}
			if len(tc.method) == 2 {
				// An unsupported method must close without sending any target.
				_, err := c.Read(make([]byte, 1))
				if err != io.EOF {
					return fmt.Errorf("wanted EOF after rejection, got %v", err)
				}
			}
			return nil
		})
		if c, err := connect(t.Context(), "tcp", "api.example:443"); c != nil || !errors.Is(err, errHandshake) {
			t.Errorf("invalid reply %x %x returned %v", tc.method, tc.reply, err)
		}
	}
}

func TestRejectedBeforeDial(t *testing.T) {
	fail := func(context.Context, string, string) (net.Conn, error) {
		t.Fatal("unexpected dial")
		return nil, nil
	}
	for _, invalid := range []netip.AddrPort{{}, netip.MustParseAddrPort("127.0.0.1:0"), netip.MustParseAddrPort("0.0.0.0:123")} {
		if _, err := New(invalid, fail); err == nil {
			t.Error("accepted invalid proxy")
		}
	}
	if _, err := New(endpoint, nil); err == nil {
		t.Error("accepted missing transport")
	}
	connect, err := New(endpoint, fail)
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range [][2]string{
		{"udp", "a.example:53"}, {"tcp", ":1"}, {"tcp", "name"}, {"tcp", "a:0"}, {"tcp", "a:65536"},
		{"tcp4", "[::1]:1"}, {"tcp6", "192.0.2.1:53"}, {"tcp", "[fe80::1%en0]:80"},
		{"tcp", "foo..bar:80"}, {"tcp", "999.0.0.1:80"}, {"tcp", "x y:80"}, {"tcp", strings.Repeat("a", 64) + ".net:1"},
	} {
		if _, err := connect(t.Context(), tc[0], tc[1]); err == nil {
			t.Errorf("accepted %q", tc)
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if _, err := connect(ctx, "tcp", "example.test:80"); !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
}

func TestCancellation(t *testing.T) {
	for _, want := range []error{context.Canceled, context.DeadlineExceeded} {
		ctx, cancel := context.WithTimeout(t.Context(), 100*time.Millisecond)
		connect := pipeDial(t, func(c net.Conn) error {
			if err := expect(c, greeting); err != nil {
				return err
			}
			if want == context.Canceled {
				cancel()
			}
			_, err := c.Read(make([]byte, 1))
			if err != io.EOF {
				return fmt.Errorf("wanted EOF on cancellation, got %v", err)
			}
			return nil
		})
		_, err := connect(ctx, "tcp", "api.example:443")
		cancel()
		if !errors.Is(err, want) {
			t.Errorf("got %v, want %v", err, want)
		}
	}
}
