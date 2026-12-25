//go:build go1.25

package engine

import (
	"fmt"
	"math"
	"runtime"
	"runtime/debug"
	"runtime/metrics"
	"slices"
	"testing"
	"testing/synctest"
	"time"
)

// goPlan is what Go's collector works with now.
func goPlan() (percent int, live, goal uint64) {
	s := []metrics.Sample{{Name: "/gc/gogc:percent"}, {Name: "/gc/heap/live:bytes"}, {Name: "/gc/heap/goal:bytes"}}
	metrics.Read(s)
	return int(s[0].Value.Uint64()), s[1].Value.Uint64(), s[2].Value.Uint64()
}

// Between two collections there are spareHeap bytes, or as much as the power mode says if that is more.
func TestPacePercent(t *testing.T) {
	const mib = 1 << 20
	for _, percent := range []int{30, 50} {
		for _, live := range []uint64{0, mib / 4, mib, 3 * mib / 2, 3 * mib, 8 * mib, 13 * mib, 14 * mib, 100 * mib} {
			for _, roots := range []uint64{0, mib / 4, 2 * mib} {
				next := func(percent int) uint64 { // when Go collects again (runtime/mgcpacer.go, commit)
					p := uint64(percent)
					return max(4*mib*p/100, live+(live+roots)*p/100)
				}
				want := max(next(percent), live+spareHeap)
				got := next(pacePercent(percent, live, roots))
				if got > want || want-got > want/50 {
					t.Errorf("%d%%, %d KB live, %d KB of roots: the next collection at %d KB, want %d", percent, live>>10, roots>>10, got>>10, want>>10)
				}
			}
		}
	}
}

// The heap is small and large in turns, and the pace follows it: a large heap is not to grow by more than its mode allows.
func TestPaceFollowsTheHeap(t *testing.T) {
	restorePowerAfter(t)
	debug.SetMemoryLimit(math.MaxInt64)
	const mode = 10 // percent, so that the heap that other tests left is small beside spareHeap
	var p collectorPace
	defer p.stop()
	debug.SetGCPercent(mode)
	p.set(mode, true)
	until := func(what string, ok func(percent int, live, goal uint64) bool) {
		t.Helper()
		var percent int
		var live, goal uint64
		for range 100 {
			runtime.GC()
			time.Sleep(2 * time.Millisecond) // the finalizer has a goroutine of its own
			if percent, live, goal = goPlan(); ok(percent, live, goal) {
				return
			}
		}
		t.Fatalf("%s: %d%%, %d KB live, the next collection at %d KB", what, percent, live>>10, goal>>10)
	}
	small := func(percent int, live, goal uint64) bool {
		return percent > mode && goal-live > spareHeap*9/10 && goal-live < spareHeap*12/10
	}
	until("a small heap", small)
	large := make([]byte, 100<<20)
	until("a large heap", func(percent int, live, _ uint64) bool { return percent == mode && live > 100<<20 })
	runtime.KeepAlive(large)
	large = nil
	until("small again", small)

	// The screen goes off: what the mode says holds from now on.
	p.set(mode, false)
	for i := range 5 {
		if percent, _, _ := goPlan(); percent != mode {
			t.Fatalf("%d%% after %d collections, want %d", percent, i, mode)
		}
		runtime.GC()
		time.Sleep(2 * time.Millisecond)
	}
	p.mu.Lock()
	marked := p.marked
	p.mu.Unlock()
	if marked {
		t.Error("each collection still calls")
	}
	p.set(mode, true)
	until("on again", small)

	// The session ends, and a late power event changes nothing any more.
	p.stop()
	p.set(mode, true)
	if percent, _, _ := goPlan(); percent != mode {
		t.Errorf("%d%% after the end, want %d", percent, mode)
	}
}

// A session that never had a pace leaves Go's alone.
func TestPaceThatWasNeverSet(t *testing.T) {
	restorePowerAfter(t)
	debug.SetGCPercent(77)
	var p collectorPace
	p.stop()
	if percent, _, _ := goPlan(); percent != 77 {
		t.Error(percent)
	}
}

// pacedPump notes what the controller says about the pace.
type pacedPump struct {
	pumpInstance
	log []string
}

func (p *pacedPump) setPace(percent int, spare bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if s := fmt.Sprint(percent, spare); len(p.log) == 0 || p.log[len(p.log)-1] != s {
		p.log = append(p.log, s)
	}
}

type pacedBackend struct{ p *pacedPump }

func (pacedBackend) IsLinked() bool                        { return true }
func (b pacedBackend) Start(StartParams) (Instance, error) { return b.p, nil }

// Memory is to spare while the screen is on, in low power mode too, and not while it is off.
func TestPaceGoesWithTheScreen(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		p := &pacedPump{}
		c := NewController(pacedBackend{p})
		if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
			t.Fatal(r.ErrorMessage)
		}
		defer c.Stop()
		want := func(when string, log ...string) {
			t.Helper()
			p.mu.Lock()
			defer p.mu.Unlock()
			if !slices.Equal(p.log, log) {
				t.Errorf("%s: %q, want %q", when, p.log, log)
			}
			p.log = nil
		}
		want("start", "50 true")
		c.UpdatePowerMode(PowerModePowerSave)
		want("low power", "30 true")
		c.UpdatePowerMode(PowerModeScreenOffActive)
		want("locked, with traffic", "30 false")
		time.Sleep(time.Hour)
		synctest.Wait()
		want("asleep", "25 false")
		p.move(trafficWakeBytes)
		synctest.Wait()
		want("a transfer while locked", "30 false")
		c.UpdatePowerMode(PowerModeScreenOff)
		want("locked", "25 false")
		c.UpdatePowerMode(PowerModeNormal + ":wait")
		want("the screen is on, but nobody uses the tunnel", "25 false")
		p.move(ScreenOffSignificantBytes)
		synctest.Wait()
		want("in use again", "50 true")
	})
}
