//go:build singbox

package engine

import (
	"sync"
	"syscall"
	"testing"
)

func newWatchForTest() *tcpLine {
	n := newTCPLines(nil)
	p := &tcpPeer{lines: make(map[*tcpLine]struct{})}
	l := &tcpLine{node: n, peer: p, address: "example.invalid:443"}
	p.lines[l] = struct{}{}
	n.peers[l.address] = p
	return l
}

func TestTCPLineCloseStopsWatch(t *testing.T) {
	for _, written := range []bool{false, true} {
		l := newWatchForTest()
		if written {
			l.sent()
			if !l.waiting.Load() || l.timer == nil {
				t.Fatal("first write not watched")
			}
		}
		l.closed()
		// Late kernel completion, queued expiry and reachability callbacks.
		l.sent()
		l.received()
		l.hurry()
		l.look()
		if !l.done || l.waiting.Load() || l.timer != nil || len(l.node.peers) != 0 || l.gaveUp.Load() {
			t.Fatal("close left a watch or turned a local close into a timeout")
		}
	}
}

func TestTCPLineCloseRacesWithSend(t *testing.T) {
	for range 128 {
		l := newWatchForTest()
		var wg sync.WaitGroup
		wg.Go(l.sent)
		wg.Go(l.closed)
		wg.Wait()
		if l.waiting.Load() || l.timer != nil || l.owes() != 0 {
			t.Fatal("watch survived close")
		}
	}
}

// A write finishes after the kernel took its ACK snapshot, but before the
// receiver acted on that snapshot. The new bytes must keep a running watch.
func TestTCPLineWriteDuringAckSnapshot(t *testing.T) {
	l := newWatchForTest()
	defer l.closed()
	l.sent()
	finished := make(chan struct{})
	l.checkAck(func(syscall.RawConn) (tcpLineState, bool) {
		// The snapshot already says that the previous write was acknowledged.
		go func() { l.sent(); close(finished) }()
		if l.waiting.Load() {
			// In the old fast path the writer can finish before this lock is
			// released. Force that interleaving instead of relying on scheduling.
			<-finished
		}
		return tcpLineState{}, true
	})
	<-finished
	if !l.waiting.Load() || l.timer == nil || l.looked.Load() {
		t.Fatal("an ACK for previous bytes disabled the next write's watch")
	}
}

func TestTCPLineAckSnapshotKeepsOutstandingWatch(t *testing.T) {
	for _, ok := range []bool{false, true} {
		l := newWatchForTest()
		l.sent()
		timer, since := l.timer, l.since
		l.checkAck(func(syscall.RawConn) (tcpLineState, bool) { return tcpLineState{unacked: ok}, ok })
		if !l.waiting.Load() || l.timer != timer || l.since != since {
			t.Error("unknown or outstanding ACK replaced the watch")
		}
		l.checkAck(func(syscall.RawConn) (tcpLineState, bool) { return tcpLineState{}, true })
		if l.waiting.Load() {
			t.Error("confirmed ACK left the watch running")
		}
		l.closed()
		l.sent()
		if l.waiting.Load() || l.timer != nil {
			t.Error("late write rearmed a closed connection")
		}
	}
}
