//go:build singbox

package engine

import (
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/sing-box/adapter"
)

type burstResolvers struct{ adapter.DNSTransportManager }

func (burstResolvers) Transports() []adapter.DNSTransport { return nil }

type burstOutbounds struct {
	adapter.OutboundManager
	node *burstNode
}

func (o burstOutbounds) Outbounds() []adapter.Outbound { return []adapter.Outbound{o.node} }

type burstNode struct {
	adapter.Outbound
	sessions, sweeps atomic.Int32
	live             atomic.Bool
}

func (n *burstNode) use() {
	if !n.live.Swap(true) {
		n.sessions.Add(1)
	}
}
func (n *burstNode) SetKeepIdleConnections(bool) {}
func (n *burstNode) CloseIdleConnections() {
	n.sweeps.Add(1)
	n.live.Store(false)
}

func pendingBurstSweep(s *singBoxSleep) *time.Timer {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.sweep
}

func TestSingBoxSweepKeepsOneBurstTogether(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := new(burstNode)
		s := &singBoxSleep{asleep: true, linger: sleepIdleLinger, resolvers: burstResolvers{}, nodes: burstOutbounds{node: n}}
		use := func() { s.used(time.Now()); n.use() }
		use()
		time.Sleep(s.linger)
		synctest.Wait()
		if n.live.Load() || n.sweeps.Load() != 1 {
			t.Fatal("initial idle session lingered")
		}
		use() // first packet wakes a sleeping node and starts the sweep timer
		time.Sleep(s.linger - 100*time.Millisecond)
		use() // lookup completes just before the old deadline
		time.Sleep(200 * time.Millisecond)
		synctest.Wait()
		use() // the application follows the lookup
		if n.sessions.Load() != 2 {
			t.Errorf("one burst opened %d sessions, want 1", n.sessions.Load()-1)
		}
		for range 12 {
			time.Sleep(100 * time.Millisecond)
			synctest.Wait()
			s.used(time.Now()) // other traffic must not keep a spare session alive
		}
		synctest.Wait()
		if n.live.Load() || n.sweeps.Load() != 2 {
			t.Errorf("idle cleanup starved, sweeps=%d", n.sweeps.Load())
		}
		time.Sleep(2 * s.linger)
		synctest.Wait()
		use() // awake again, after idle closure
		if n.sessions.Load() != 3 {
			t.Errorf("%d sessions, want 3", n.sessions.Load())
		}
		time.Sleep(2 * s.linger)
		synctest.Wait()
		calls := n.sweeps.Load()
		time.Sleep(time.Hour)
		synctest.Wait()
		if calls != n.sweeps.Load() || pendingBurstSweep(s) != nil {
			t.Fatal("sweeps continued without traffic")
		}
	})
}

// A previous callback released mu. A new request took it before closeIdle.
func TestSingBoxSweepDoesNotOvertakeNewBurst(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := new(burstNode)
		s := &singBoxSleep{asleep: true, linger: sleepIdleLinger, resolvers: burstResolvers{}, nodes: burstOutbounds{node: n}}
		s.used(time.Now())
		n.use()
		s.closeIdle()
		if !n.live.Load() || n.sweeps.Load() != 0 {
			t.Fatal("stale callback closed the new session")
		}
		time.Sleep(s.linger - 100*time.Millisecond)
		// As with an already-dispatched callback, Stop will now return false.
		old := pendingBurstSweep(s)
		if !old.Stop() {
			t.Fatal("sweep fired early")
		}
		s.used(time.Now())
		if next := pendingBurstSweep(s); next == nil || next == old {
			t.Fatal("the dispatched timer was not replaced")
		}
		time.Sleep(time.Second)
		synctest.Wait()
		if n.live.Load() || n.sweeps.Load() != 1 || pendingBurstSweep(s) != nil {
			t.Fatal("missing or repeated idle cleanup")
		}
	})
}
