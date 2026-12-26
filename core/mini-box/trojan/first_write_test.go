package trojan

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const firstHeader = authLine + "\x01" + nameDst + "\r\n"

type firstCounter struct {
	net.Conn
	writes, reads atomic.Int32
}

func (c *firstCounter) Write(p []byte) (int, error) {
	c.writes.Add(1)
	return c.Conn.Write(p)
}

func (c *firstCounter) Read(p []byte) (int, error) {
	c.reads.Add(1)
	return c.Conn.Read(p)
}

// Count actual loopback client socket writes (including the handshake, before
// Close) and peer plaintext reads. The peer must see the same bytes either way.
func TestFirstWriteTLS(t *testing.T) {
	var ordinary int32
	for _, tt := range []struct {
		name              string
		marked, readFirst bool
		payload           string
		wantReads         int32
	}{
		{"ordinary", false, false, "hello", 2},
		{"combined", true, false, "hello", 1},
		{"readFirst", true, true, "", 1},
		{"large", true, false, strings.Repeat("a", maxInline+1), 0},
	} {
		t.Run(tt.name, func(t *testing.T) {
			var peer, raw firstCounter
			c := testClient(t, func(s *tls.Conn) error {
				peer.Conn = s
				if err := expect(&peer, firstHeader+tt.payload); err != nil {
					return err
				}
				_, err := s.Write([]byte("ok"))
				return err
			})
			base := c.dial
			c.dial = func(ctx context.Context, network, addr string) (net.Conn, error) {
				var err error
				raw.Conn, err = base(ctx, network, addr)
				return &raw, err
			}
			ctx := t.Context()
			if tt.marked {
				ctx = WithFirstWrite(ctx)
			}
			conn, err := c.connect(ctx, "tcp", "api.example:443")
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			if err := conn.SetDeadline(time.Now().Add(3 * time.Second)); err != nil {
				t.Fatal(err)
			}
			if !tt.readFirst {
				if n, err := conn.Write([]byte(tt.payload)); err != nil || n != len(tt.payload) {
					t.Fatal(n, err)
				}
			}
			if err := expect(conn, "ok"); err != nil {
				t.Fatal(err)
			}
			w, r := raw.writes.Load(), peer.reads.Load()
			t.Logf("client socket writes including handshake=%d; server TLS application reads=%d", w, r)
			if tt.wantReads > 0 && r != tt.wantReads {
				t.Fatal("unexpected TLS read count")
			}
			switch tt.name {
			case "ordinary":
				ordinary = w
			case "combined":
				if ordinary > 0 && w != ordinary-1 {
					t.Fatal("expected to save a socket write")
				}
			}
		})
	}
}

func TestFirstWriteUDPUnchanged(t *testing.T) {
	c := testClient(t, func(s *tls.Conn) error {
		return expect(s, authLine+"\x03"+nameDst+"\r\n")
	})
	conn, err := c.connect(WithFirstWrite(t.Context()), "udp", "api.example:443")
	if err != nil {
		t.Fatal(err)
	}
	conn.Close()
}

type firstFault struct {
	net.Conn
	write func([]byte) (int, error)
}

func (f firstFault) Write(b []byte) (int, error) { return f.write(b) }

func newFirstTest(t *testing.T, conn net.Conn) *firstStream {
	t.Helper()
	dst, err := parseTarget("api.example:443")
	if err != nil {
		t.Fatal(err)
	}
	c := new(client)
	copy(c.auth[:], authLine)
	return &firstStream{stream: &stream{Conn: conn, raw: conn}, client: c, dst: dst}
}

func TestFirstWriteFailure(t *testing.T) {
	for _, tc := range []struct {
		n    int
		err  error
		want int
	}{
		{1, nil, 0}, {len(firstHeader), io.ErrClosedPipe, 0}, {len(firstHeader) + 2, nil, 2},
		{len(firstHeader) + 3, os.ErrDeadlineExceeded, 3}, {len(firstHeader) + 4, io.ErrClosedPipe, 4},
	} {
		a, b := net.Pipe()
		writes := 0
		s := newFirstTest(t, firstFault{a, func(p []byte) (int, error) {
			writes++
			if string(p) != firstHeader+"send" {
				t.Fatal("invalid combined payload")
			}
			return tc.n, tc.err
		}})
		n, err := s.Write([]byte("send"))
		if n != tc.want || err == nil {
			t.Fatal(n, err)
		}
		if n, e := s.Write([]byte("retry")); n != 0 || e != err || writes != 1 {
			t.Fatal("retried failed first write")
		}
		if n, e := s.Read(make([]byte, 1)); n != 0 || e != err {
			t.Fatal("failed stream was reused")
		}
		if _, e := b.Read(make([]byte, 1)); !errors.Is(e, io.EOF) {
			t.Fatal("raw stream stayed open")
		}
		b.Close()
	}
}

func TestFirstWriteInterrupted(t *testing.T) {
	for _, what := range []string{"close", "abort", "deadline"} {
		t.Run(what, func(t *testing.T) {
			a, b := net.Pipe()
			defer b.Close()
			entered := make(chan struct{})
			s := newFirstTest(t, firstFault{a, func(p []byte) (int, error) {
				close(entered)
				return a.Write(p)
			}})
			errs := make(chan error, 2)
			go func() { _, err := s.Write([]byte("send")); errs <- err }()
			<-entered
			go func() { _, err := s.Read(make([]byte, 1)); errs <- err }()
			switch what {
			case "close":
				s.Close()
			case "abort":
				s.Abort()
			case "deadline":
				s.SetWriteDeadline(time.Now().Add(-time.Second))
			}
			for range 2 {
				select {
				case e := <-errs:
					if e == nil || what == "deadline" && !errors.Is(e, os.ErrDeadlineExceeded) {
						t.Fatal(e)
					}
				case <-time.After(2 * time.Second):
					t.Fatal("first write gate stuck")
				}
			}
		})
	}
}

func TestFirstWriteConcurrent(t *testing.T) {
	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	s := newFirstTest(t, a)
	var wg sync.WaitGroup
	for range 16 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if n, err := s.Write([]byte("x")); n != 1 || err != nil {
				t.Errorf("write = %d, %v", n, err)
			}
		}()
	}
	b.SetReadDeadline(time.Now().Add(3 * time.Second))
	if err := expect(b, firstHeader+strings.Repeat("x", 16)); err != nil {
		t.Fatal(err)
	}
	wg.Wait()
}
