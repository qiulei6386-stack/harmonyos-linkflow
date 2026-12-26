//go:build singbox

package engine

import (
	"sync"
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
