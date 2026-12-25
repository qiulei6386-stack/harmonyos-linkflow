//go:build singbox

package engine

import (
	"sync"
	"time"

	C "github.com/sagernet/sing-box/constant"
)

// heldLookups are lookups of applications that failed. Nobody tells the application: it waits, and asks again after some
// seconds. If the network changes meanwhile the core asks at once.
//
// Leaving a Wi-Fi, a phone loses what it asked in the last seconds there, and what it asks until the next network is up. A
// page stood still for that long although the new network was fine.
//
// A lookup is held as long as sing-box lets one take, and costs a timer until then. What fails for another reason fails
// as before, only later, and the application hears as little of it.
type heldLookups struct {
	mu     sync.Mutex
	turn   uint64 // how often the network has changed
	held   map[*heldLookup]struct{}
	closed bool
}

type heldLookup struct {
	timer  *time.Timer
	again  func()
	giveUp func()
}

const maxHeldLookups = 64

func (h *heldLookups) network() uint64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.turn
}

// hold calls again on the next network, or at once if that has come since turn. Otherwise it calls giveUp.
func (h *heldLookups) hold(turn uint64, asked time.Time, again, giveUp func()) {
	h.mu.Lock()
	defer h.mu.Unlock()
	left := C.DNSTimeout - time.Since(asked)
	switch {
	case h.closed || left <= 0:
		go giveUp()
	case h.turn != turn:
		go again()
	case len(h.held) >= maxHeldLookups:
		go giveUp()
	default:
		if h.held == nil {
			h.held = map[*heldLookup]struct{}{}
		}
		l := &heldLookup{again: again, giveUp: giveUp}
		l.timer = time.AfterFunc(left, func() {
			h.mu.Lock()
			_, mine := h.held[l]
			delete(h.held, l)
			h.mu.Unlock()
			if mine {
				giveUp()
			}
		})
		h.held[l] = struct{}{}
	}
}

// changed is told when a change of the network is complete, close when the core ends.
func (h *heldLookups) changed() { h.release(false) }
func (h *heldLookups) close()   { h.release(true) }

func (h *heldLookups) release(closed bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.turn++
	h.closed = h.closed || closed
	for l := range h.held {
		l.timer.Stop()
		if h.closed {
			go l.giveUp()
		} else {
			go l.again()
		}
	}
	h.held = nil
}
