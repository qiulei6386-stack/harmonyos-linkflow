package engine

import (
	"sync"
	"sync/atomic"
	"time"
)

// A real transfer moves at least this much within this window. Each lift costs a later timer that wakes the
// CPU, so music fetched in chunks of a few hundred KiB, push messages, short syncs and a slow network stay in
// the sleep profile: at those rates its tighter memory cap costs next to nothing (TestSleepProfileOverEightHours).
const (
	trafficWakeBytes  = 1 << 20
	trafficWakeWindow = 10 * time.Second
)

// trafficWake lets a sleeping session notice that traffic is back, from the packets themselves. It owns no
// timer and does nothing while no packet passes. Unarmed it costs one atomic load per packet.
type trafficWake struct {
	fn    atomic.Pointer[func()]
	mu    sync.Mutex
	start time.Time
	bytes int
}

// set arms fn for one call, or disarms with nil. fn runs on its own goroutine.
func (w *trafficWake) set(fn func()) {
	w.mu.Lock()
	w.start, w.bytes = time.Time{}, 0
	if fn == nil {
		w.fn.Store(nil)
	} else {
		w.fn.Store(&fn)
	}
	w.mu.Unlock()
}

// note counts one packet that crossed the TUN in either direction.
func (w *trafficWake) note(n int) {
	if w.fn.Load() == nil {
		return
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	now := time.Now()
	if w.start.IsZero() || now.Sub(w.start) > trafficWakeWindow {
		w.start, w.bytes = now, 0
	}
	if w.bytes += n; w.bytes < trafficWakeBytes {
		return
	}
	if fn := w.fn.Swap(nil); fn != nil {
		go (*fn)()
	}
}

// wakeableInstance is a backend whose packet pump carries a trafficWake.
type wakeableInstance interface {
	setTrafficWake(fn func())
}

// syncTrafficWakeLocked arms the wake exactly while a running session is in the sleep profile. Call it, with
// c.mu held, after every change of c.powerMode, c.running or c.instance that leaves a session behind.
func (c *Controller) syncTrafficWakeLocked() {
	inst, ok := c.instance.(wakeableInstance)
	if !ok {
		return
	}
	if !c.running || c.powerMode != PowerModeScreenOff {
		inst.setTrafficWake(nil)
		return
	}
	session := c.sessionID
	inst.setTrafficWake(func() { c.onTrafficResumed(session) })
}

// onTrafficResumed lifts the sleep memory cap for a transfer that began while the device was locked. Near that
// cap the collector can spend a quarter of the CPU on a transfer. The event-driven quiet check then takes the
// session back to sleep exactly as it does for a transfer that was already running when the screen went off.
func (c *Controller) onTrafficResumed(session uint64) {
	c.mu.Lock()
	if !c.running || c.sessionID != session || c.powerMode != PowerModeScreenOff {
		c.mu.Unlock()
		return // awake again, stopped or replaced while this event was on its way
	}
	mode := PowerModeScreenOffActive
	if !c.screenOffAllowFree {
		mode += ":nofree"
	}
	prof, ok := ApplyPowerProfileTransition(mode, c.baseMemLimitMB, c.powerMode, c.screenOffAllowFree)
	if ok {
		c.powerMode = prof.Mode
		c.memLimitMB = prof.EffectiveLimitMB
		c.effectiveGoGC = prof.EffectiveGoGC
		c.syncTrafficWakeLocked()
	}
	c.mu.Unlock()
	if ok {
		c.armScreenOffQuietCheck(session, false)
	}
}
