//go:build singbox

package minitun

import (
	"context"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
)

// The virtual clock makes each boundary deterministic. Neither the client nor
// the upstream opens a host socket.
type observedPipe struct {
	net.Conn
	closes, reads, writes              atomic.Int32
	failRead, denyDeadline, shortWrite bool
	writeBound                         atomic.Bool
}

func (c *observedPipe) Read(p []byte) (int, error) {
	c.reads.Add(1)
	if c.failRead {
		return copy(p, "GET / HTTP/1.1\r\nHost: part"), net.ErrClosed
	}
	return c.Conn.Read(p)
}
func (c *observedPipe) SetReadDeadline(t time.Time) error {
	if c.denyDeadline {
		return io.ErrClosedPipe
	}
	return c.Conn.SetReadDeadline(t)
}
func (c *observedPipe) SetWriteDeadline(t time.Time) error {
	c.writeBound.Store(!t.IsZero())
	return c.Conn.SetWriteDeadline(t)
}
func (c *observedPipe) Write(b []byte) (int, error) {
	c.writes.Add(1)
	if c.shortWrite {
		return len(b) - 1, nil
	}
	return c.Conn.Write(b)
}
func (c *observedPipe) Close() error { c.closes.Add(1); return c.Conn.Close() }

func startPrefix(t *testing.T, local net.Conn, dial FlowDial) *Stack {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	s := &Stack{ctx: ctx, cancel: cancel, flow: dial}
	if !s.acquire() {
		t.Fatal("admission")
	}
	go func() {
		defer s.release()
		s.forward("tcp", stack.TransportEndpointID{LocalPort: 443, LocalAddress: tcpip.AddrFrom4([4]byte{192, 0, 2, 2})}, local)
	}()
	synctest.Wait()
	return s
}
func waitPrefix(t *testing.T, s *Stack) {
	t.Helper()
	s.workers.Wait()
	synctest.Wait()
	if s.active != 0 {
		t.Errorf("active=%d", s.active)
	}
}

const prefixHead = "GET / HTTP/1.1\r\nHost: media.ser"
const prefixTail = "vice.test\r\n\r\n"

func TestPrefixStopWhileReading(t *testing.T) {
	for i, part := range []string{"", prefixHead, "\x16\x03\x03\x00\x40\x01"} {
		t.Run([]string{"silent", "http", "tls"}[i], func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				a, b := net.Pipe()
				defer b.Close()
				local := &observedPipe{Conn: a}
				var count atomic.Int32
				s := startPrefix(t, local, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) {
					count.Add(1)
					return nil, net.ErrClosed
				})
				if part != "" {
					if _, err := io.WriteString(b, part); err != nil {
						t.Fatal(err)
					}
				}
				synctest.Wait()
				if local.reads.Load() == 0 {
					t.Fatal("not waiting for client")
				}
				start := time.Now()
				s.cancel()
				waitPrefix(t, s)
				t.Logf("buffered=%d cancellation=%v dials=%d closes=%d", len(part), time.Since(start), count.Load(), local.closes.Load())
				if time.Since(start) != 0 || count.Load() != 0 || local.closes.Load() != 1 {
					t.Error("retired stack waited or dialed")
				}
			})
		})
	}
}

func TestPrefixReadFailure(t *testing.T) {
	for _, tc := range []string{"read_error", "deadline_error", "partial_timeout", "partial_eof", "partial_tls"} {
		t.Run(tc, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				a, b := net.Pipe()
				defer b.Close()
				local := &observedPipe{Conn: a, failRead: tc == "read_error", denyDeadline: tc == "deadline_error"}
				var count atomic.Int32
				s := startPrefix(t, local, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) {
					count.Add(1)
					return nil, net.ErrClosed
				})
				defer s.cancel()
				if !local.failRead && !local.denyDeadline {
					partial := prefixHead
					if tc == "partial_tls" {
						partial = "\x16\x03\x03\x00\x40\x01"
					}
					if _, err := io.WriteString(b, partial); err != nil {
						t.Fatal(err)
					}
					if tc == "partial_eof" {
						b.Close()
					}
				}
				start := time.Now()
				waitPrefix(t, s)
				if count.Load() != 0 || local.closes.Load() != 1 || time.Since(start) > 3*time.Second {
					t.Errorf("unusable prefix caused %d dials, %d closes, wait %v", count.Load(), local.closes.Load(), time.Since(start))
				}
			})
		})
	}
}

func TestPrefixDelayedRequest(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		a, b := net.Pipe()
		defer b.Close()
		peer, server := net.Pipe()
		defer server.Close()
		upstream := &observedPipe{Conn: peer}
		calls := make(chan string, 2)
		s := startPrefix(t, a, func(_ context.Context, _ string, _ netip.AddrPort, name string) (net.Conn, error) {
			calls <- name
			return upstream, nil
		})
		defer s.cancel()
		if _, err := io.WriteString(b, prefixHead); err != nil {
			t.Fatal(err)
		}
		time.Sleep(sniffWait + 50*time.Millisecond)
		synctest.Wait()
		if len(calls) != 0 {
			t.Errorf("premature dial with %q", <-calls)
			s.cancel()
			waitPrefix(t, s)
			return
		}
		if _, err := io.WriteString(b, prefixTail); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		if len(calls) != 1 || <-calls != "media.service.test" {
			t.Error("wrong request name")
		}
		payload := make([]byte, len(prefixHead+prefixTail))
		if _, err := io.ReadFull(server, payload); err != nil || string(payload) != prefixHead+prefixTail {
			t.Error("prefix changed during replay")
		}
		synctest.Wait()
		if upstream.writeBound.Load() {
			t.Error("replay deadline left on stream")
		}
		s.cancel()
		waitPrefix(t, s)
	})
}

func TestPrefixReplayFailure(t *testing.T) {
	for _, tc := range []string{"backpressure", "cancel", "short_write", "late_dial"} {
		t.Run(tc, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				a, b := net.Pipe()
				defer b.Close()
				peer, server := net.Pipe()
				defer server.Close()
				local := &observedPipe{Conn: a}
				upstream := &observedPipe{Conn: peer, shortWrite: tc == "short_write"}
				s := startPrefix(t, local, func(ctx context.Context, _ string, _ netip.AddrPort, _ string) (net.Conn, error) {
					if tc == "late_dial" {
						<-ctx.Done()
					}
					return upstream, nil
				})
				defer s.cancel()
				if _, err := io.WriteString(b, prefixHead+prefixTail); err != nil {
					t.Fatal(err)
				}
				synctest.Wait()
				switch tc {
				case "backpressure":
					if !upstream.writeBound.Load() {
						t.Error("unbounded first write")
					}
					time.Sleep(16 * time.Second)
					synctest.Wait()
					if upstream.closes.Load() == 0 {
						t.Error("stalled stream still admitted")
					}
				case "short_write":
					if upstream.closes.Load() != 1 || upstream.reads.Load() != 0 {
						t.Error("partial replay entered bidirectional copy")
					}
				}
				s.cancel()
				waitPrefix(t, s)
				if tc == "late_dial" && upstream.writes.Load() != 0 {
					t.Error("late result replayed")
				}
				if local.closes.Load() != 1 || upstream.closes.Load() != 1 {
					t.Error("connections not closed once")
				}
			})
		})
	}
}
