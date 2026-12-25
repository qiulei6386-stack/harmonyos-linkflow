//go:build singbox

package engine

import (
	"slices"
	"sync"

	"linkflow.local/core/pkg/minitun"
)

// miniFailedLookups are the lookups of applications that failed on the last network, or found none: heldLookups for mini-box.
// They cost nothing while they wait. So do the connections that applications tried to open without a network.
type miniFailedLookups struct {
	mu       sync.Mutex
	held     []minitun.Lookup
	openings []minitun.Opening
}

func (f *miniFailedLookups) hold(l minitun.Lookup) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.held) == maxHeldLookups {
		f.held = f.held[1:]
	}
	f.held = append(f.held, l)
}

func (f *miniFailedLookups) take() []minitun.Lookup {
	f.mu.Lock()
	defer f.mu.Unlock()
	held := f.held
	f.held = nil
	return held
}

// holdOpening keeps the last packet that opens a connection: the kernel has sent it most recently.
func (f *miniFailedLookups) holdOpening(o minitun.Opening) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.openings = slices.DeleteFunc(f.openings, o.Same)
	if len(f.openings) == maxHeldLookups {
		f.openings = f.openings[1:]
	}
	f.openings = append(f.openings, o)
}

func (f *miniFailedLookups) takeOpenings() []minitun.Opening {
	f.mu.Lock()
	defer f.mu.Unlock()
	openings := f.openings
	f.openings = nil
	return openings
}

// askAgain has the stack ask for what nobody has answered yet, and open what found no network.
func (m *miniInstance) askAgain() {
	if plane := m.stack.Load(); plane != nil {
		for _, l := range m.failed.take() {
			plane.Resume(l)
		}
		for _, o := range m.failed.takeOpenings() {
			plane.Open(o)
		}
	}
}

// keep holds a packet that plane did not take, or that found no stack at all, if it is a lookup or opens a connection.
func (m *miniInstance) keep(packet []byte, plane *miniPlane) {
	if l, ok := minitun.ReadLookup(packet); ok {
		m.failed.hold(l)
	} else if o, ok := minitun.ReadOpening(packet); ok {
		m.failed.holdOpening(o)
	} else {
		return
	}
	if m.stack.Load() != plane { // another has taken its place meanwhile, and has asked already
		m.askAgain()
	}
}
