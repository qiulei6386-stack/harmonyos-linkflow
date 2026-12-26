//go:build singbox && go1.25

package engine

import (
	"context"
	"net"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"testing/synctest"
	"time"
)

// Use a zero TCPConn (no socket or network) for Close and SetLinger. They
// return EINVAL; the state transitions must not depend on those errors.
func TestTCPLineRetireAfterClose(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		l := newWatchForTest()
		l.conn = new(net.TCPConn)
		c := miniLineConn{line: l, conn: l.conn}
		q := lookupOnLine{node: l.node, since: time.Now()}
		before := nodeTCP.lost.Load()
		l.sent()
		_ = c.Close()
		time.Sleep(time.Millisecond)
		// A timeout verdict and a network sweep were both pending when Close won.
		l.giveUp(time.Now())
		l.end()
		synctest.Wait()
		if delta := nodeTCP.lost.Load() - before; delta != 0 || l.gaveUp.Load() || c.reason(net.ErrClosed) != net.ErrClosed || q.lost(net.ErrClosed) {
			t.Fatalf("local close reclassified: losses=%d timeout=%t retry=%t", delta, l.gaveUp.Load(), q.lost(net.ErrClosed))
		}
	})
}

func TestTCPLineRetireOnce(t *testing.T) {
	l := newWatchForTest()
	l.conn = new(net.TCPConn)
	defer l.closed()
	before := nodeTCP.lost.Load()
	l.sent()
	var all sync.WaitGroup
	for range 8 {
		all.Go(l.end)
	}
	all.Wait()
	if delta := nodeTCP.lost.Load() - before; delta != 1 || !l.gaveUp.Load() || l.waiting.Load() || l.timer != nil {
		t.Fatalf("overlapping loss verdicts: losses=%d armed=%t timer=%t", delta, l.waiting.Load(), l.timer != nil)
	}
	if (&miniLineConn{line: l}).reason(net.ErrClosed) != syscall.ETIMEDOUT {
		t.Fatal("actual timeout lost")
	}
}

func TestTCPLineRetireSpareReused(t *testing.T) {
	l := newWatchForTest()
	l.conn = new(net.TCPConn)
	defer l.closed()
	near, far := net.Pipe()
	defer near.Close()
	defer far.Close()
	l.local = near.LocalAddr().String()
	l.known.Store(true)
	// dropSpares has inspected this idle connection. A request took it before
	// the pending drop gets to commit its decision.
	if l.node.carries(near) != l {
		t.Fatal("request not counted")
	}
	l.drop()
	if l.gaveUp.Load() || l.node.lost.Load() != 0 {
		t.Fatal("retired spare now carrying a request")
	}
	l.leaves()
	l.drop()
	if !l.gaveUp.Load() || l.node.lost.Load() == 0 || l.node.carries(near) != nil {
		t.Fatal("retired spare still available")
	}
}

func TestTCPLineRetireLateHurry(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		l := newWatchForTest()
		defer l.closed()
		var wakes atomic.Int32
		l.timer = time.AfterFunc(time.Hour, func() { wakes.Add(1) })
		l.sent()
		l.doubt = time.Now()
		// An old probe has completed. Its callback is delayed until the receiver
		// has observed an ACK and another send has armed a new watch.
		late := l.hurry
		l.checkAck(func(syscall.RawConn) (tcpLineState, bool) { return tcpLineState{}, true })
		l.sent()
		late()
		synctest.Wait()
		if wakes.Load() != 0 {
			t.Fatal("old probe woke the new watch")
		}
		time.Sleep(tcpLineDoubt)
		synctest.Wait()
		if wakes.Load() != 1 {
			t.Fatal("new watch did not fire on schedule")
		}
	})
}

func TestTCPLineRetireCanceledProbe(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		l := newWatchForTest()
		var called atomic.Int32
		l.node.dial = func(ctx context.Context, _, _ string) (net.Conn, error) {
			// The underlying dialer may still report success after cancellation.
			<-ctx.Done()
			near, far := net.Pipe()
			_ = far.Close()
			return near, nil
		}
		l.node.reach(l, func() { called.Add(1) })
		synctest.Wait()
		l.closed()
		synctest.Wait()
		l.node.mu.Lock()
		defer l.node.mu.Unlock()
		p := l.peer
		if called.Load() != 0 || !p.reached.at.IsZero() || p.stop != nil || len(p.then) != 0 {
			t.Fatalf("canceled probe published success: callbacks=%d reached=%t", called.Load(), !p.reached.at.IsZero())
		}
	})
}

// A successful check on the replacement is not evidence that the original
// node is reachable after it resumes. Re-run the pending check there once.
func TestTCPLineRetireProbeAfterResume(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		l := newWatchForTest()
		defer l.closed()
		release := make(chan struct{})
		l.node.instead = func(context.Context) error { <-release; return nil }
		var direct, answered atomic.Int32
		l.node.dial = func(context.Context, string, string) (net.Conn, error) {
			direct.Add(1)
			near, far := net.Pipe()
			_ = far.Close()
			return near, nil
		}
		l.node.reach(l, func() { answered.Add(1) })
		synctest.Wait()
		l.node.resume()
		close(release)
		synctest.Wait()
		if direct.Load() != 1 || answered.Load() != 1 {
			t.Fatalf("stale success: primary=%d callbacks=%d", direct.Load(), answered.Load())
		}
	})
}

// A fresh successful probe must still wake a watch that is waiting for it.
func TestTCPLineCurrentHurry(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		l := newWatchForTest()
		defer l.closed()
		var wakes atomic.Int32
		l.timer = time.AfterFunc(time.Hour, func() { wakes.Add(1) })
		l.sent()
		l.doubt = time.Now()
		time.Sleep(time.Millisecond)
		l.peer.took(tcpLineState{clean: true, roundTrip: time.Millisecond})
		l.hurry()
		synctest.Wait()
		if wakes.Load() != 1 {
			t.Fatal("current probe did not wake its watch")
		}
	})
}
