package engine

import (
	"runtime"
	"runtime/debug"
	"runtime/metrics"
	"sync"
)

// spareHeap is how much the heap may grow at least between two collections while the screen is on. It is what Go starts with
// by itself.
const spareHeap = 4 << 20

// collectorPace keeps Go from collecting all the time. Go collects when the heap has grown by so many percent of what the
// last collection left. mini-box leaves 1.5 MiB, and two or three requests use up 50 percent of that. Each collection
// wakes a thread for every free core and empties the pools, so that a request costs a third more CPU than it has to. A heap
// that is large already grows by the percentage of the power mode as before, and near the memory limit Go collects sooner
// whatever the pace is.
type collectorPace struct {
	mu      sync.Mutex
	percent int  // of the power mode
	spare   bool // the screen is on
	marked  bool // the next collection calls collected
	ended   bool
}

// paceMark is garbage from the start, so that the next collection calls its finalizer. The pointer keeps it out of the
// blocks that small objects share, where it could stay.
type paceMark struct{ _ *byte }

// set tells what the power mode says, after that was applied.
func (p *collectorPace) set(percent int, spare bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.percent, p.spare = percent, spare && !p.ended
	p.applyLocked()
	if p.spare && !p.marked {
		p.marked = true
		runtime.SetFinalizer(new(paceMark), p.collected)
	}
}

// stop leaves the pace to the power mode for good.
func (p *collectorPace) stop() {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.ended = true; p.spare {
		p.spare = false
		p.applyLocked()
	}
}

// collected runs after each collection for as long as the screen is on: the heap may have another size now.
func (p *collectorPace) collected(m *paceMark) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.marked = p.spare; p.spare {
		p.applyLocked()
		runtime.SetFinalizer(m, p.collected)
	}
}

func (p *collectorPace) applyLocked() {
	percent := p.percent
	if p.spare {
		s := []metrics.Sample{{Name: "/gc/heap/live:bytes"}, {Name: "/gc/scan/stack:bytes"}, {Name: "/gc/scan/globals:bytes"}}
		metrics.Read(s)
		percent = pacePercent(percent, s[0].Value.Uint64(), s[1].Value.Uint64()+s[2].Value.Uint64())
	}
	debug.SetGCPercent(percent)
}

// pacePercent is the percentage that has Go collect spareHeap after live, or percent if that is later still. Go collects at
// live + (live+roots)*percent/100, but not before 4 MiB*percent/100.
func pacePercent(percent int, live, roots uint64) int {
	return max(percent, int(min((live+spareHeap)*100/(4<<20), spareHeap*100/max(live+roots, 1))))
}
