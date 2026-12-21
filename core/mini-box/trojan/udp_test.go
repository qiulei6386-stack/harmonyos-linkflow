package trojan

import (
	"crypto/tls"
	"errors"
	"io"
	"net"
	"os"
	"sync"
	"testing"
	"time"
)

func receive(t *testing.T, reply string) net.Conn {
	t.Helper()
	c := testClient(t, func(s *tls.Conn) error {
		if err := expect(s, authLine+"\x03"+nameDst+"\r\n"); err != nil {
			return err
		}
		_, err := io.WriteString(s, reply)
		return err
	})
	conn, err := c.connect(t.Context(), "udp", "api.example:443")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	return conn
}

func TestBadUDPFrame(t *testing.T) {
	const payload = "\x00\x01\r\nx"
	for _, frame := range []string{
		"\x08", "\x03\x00", "\x03\x03bad\x01\xbb" + payload, ip4Dst[:5] + "\x00\x35" + payload,
		nameDst + "\x00\x00\n\r", ip4Dst + "\xff\xff\r\n", ip4Dst[:2], nameDst + "\x00\x03\r\na",
	} {
		conn := receive(t, frame)
		if n, err := conn.Read(make([]byte, 10)); err == nil || n != 0 {
			t.Fatalf("invalid datagram accepted, %d %v", n, err)
		}
		if _, err := conn.Read(make([]byte, 10)); err != net.ErrClosed {
			t.Errorf("malformed stream remained open: %v", err)
		}
	}
}

func TestDatagramBoundaries(t *testing.T) {
	const valid = ip4Dst + "\x00\x04\r\nnext"
	const switched = ip6Dst + "\x00\x01\r\nz"
	conn := receive(t, nameDst+"\x00\x07\r\ntoolong"+valid+switched+valid)
	if _, err := conn.Write(make([]byte, 65536)); err != errFrame {
		t.Fatal("accepted oversized datagram")
	}
	buf := make([]byte, 4)
	if n, err := conn.Read(buf); err != io.ErrShortBuffer || n != 4 || string(buf) != "tool" {
		t.Fatalf("short read %d %v", n, err)
	}
	if n, err := conn.Read(buf); err != nil || n != 4 || string(buf) != "next" {
		t.Fatalf("next datagram %d %v", n, err)
	}
	if _, err := conn.Read(buf); err != errFrame {
		t.Fatalf("peer switch: %v", err)
	}
	if _, err := conn.Read(buf); err != net.ErrClosed {
		t.Fatalf("read buffered data after failure: %v", err)
	}
	if _, err := conn.Write(buf); err != net.ErrClosed {
		t.Fatalf("wrote after failure: %v", err)
	}
}

func TestUDPDeadline(t *testing.T) {
	start := make(chan struct{})
	c := testClient(t, func(s *tls.Conn) error {
		if err := expect(s, authLine+"\x03"+ip4Dst+"\r\n"); err != nil {
			return err
		}
		select {
		case <-start:
		case <-time.After(time.Second):
			return errors.New("missing deadline")
		}
		_, err := io.WriteString(s, ip4Dst+"\x00\x01\r\nx")
		return err
	})
	conn, err := c.connect(t.Context(), "udp", "192.0.2.1:443")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	buf := make([]byte, 1)
	if err := conn.SetReadDeadline(time.Now().Add(10 * time.Millisecond)); err != nil {
		t.Fatal(err)
	}
	if _, err := conn.Read(buf); !errors.Is(err, os.ErrDeadlineExceeded) {
		t.Fatalf("expected a timeout, got %v", err)
	}
	if err := conn.SetDeadline(time.Now().Add(time.Second)); err != nil {
		t.Fatal(err)
	}
	close(start)
	if n, err := conn.Read(buf); n != 1 || err != nil || buf[0] != 'x' {
		t.Fatalf("read after reset %d %v", n, err)
	}
}

func TestConcurrentUDP(t *testing.T) {
	const count = 16
	const prefix = ip4Dst + "\x00\x01\r\n"
	c := testClient(t, func(s *tls.Conn) error {
		if err := expect(s, authLine+"\x03"+ip4Dst+"\r\n"); err != nil {
			return err
		}
		for range count {
			if err := expect(s, prefix); err != nil {
				return err
			}
			var b [1]byte
			if _, err := io.ReadFull(s, b[:]); err != nil {
				return err
			}
			if _, err := s.Write(append([]byte(prefix), b[0])); err != nil {
				return err
			}
		}
		return nil
	})
	conn, err := c.connect(t.Context(), "udp", "192.0.2.1:443")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.SetWriteDeadline(time.Now().Add(2 * time.Second))
	conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	var wg sync.WaitGroup
	results := make(chan byte, count)
	for i := range count {
		wg.Add(2)
		go func() {
			defer wg.Done()
			if _, err := conn.Write([]byte{byte(i)}); err != nil {
				t.Error(err)
			}
		}()
		go func() {
			defer wg.Done()
			var b [1]byte
			if _, err := conn.Read(b[:]); err != nil {
				t.Error(err)
				return
			}
			results <- b[0]
		}()
	}
	wg.Wait()
	close(results)
	seen := make(map[byte]bool)
	for v := range results {
		seen[v] = true
	}
	if len(seen) != count {
		t.Fatalf("got %d distinct datagrams", len(seen))
	}
}

// Timeout after the first byte must retire the association, since a
// following datagram can no longer be identified without ambiguity.
func TestPartialUDPTimeout(t *testing.T) {
	c := testClient(t, func(s *tls.Conn) error {
		if err := expect(s, authLine+"\x03"+ip4Dst+"\r\n"); err != nil {
			return err
		}
		if _, err := s.Write([]byte(ip4Dst + "\x00\x03\r\na")); err != nil {
			return err
		}
		var tail [1]byte
		if _, err := s.Read(tail[:]); err == nil {
			return errors.New("expected stream shutdown")
		}
		return nil
	})
	conn, err := c.connect(t.Context(), "udp", "192.0.2.1:443")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.SetReadDeadline(time.Now().Add(50 * time.Millisecond))
	buf := make([]byte, 5)
	if n, err := conn.Read(buf); n != 0 || !errors.Is(err, os.ErrDeadlineExceeded) {
		t.Fatalf("partial datagram returned %d %v", n, err)
	}
	if _, err := conn.Read(buf); err != net.ErrClosed {
		t.Fatalf("read after incomplete datagram: %v", err)
	}
}
