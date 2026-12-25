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
	// Less than this on average is messages now and then, or a transfer that stopped early in the interval.
	trickleBytesPerSecond = 512
)

// trafficWake lets a sleeping session notice that traffic is back, from the packets themselves, and a session in the
// transfer profile when it stopped. It owns no timer and does nothing while no packet passes. Awake it costs two
// atomic loads per packet.
type trafficWake struct {
	fn       atomic.Pointer[func()]
	watching atomic.Bool
	mu       sync.Mutex
	start    time.Time
	bytes    int
	enough   int                 // so much within one window calls fn
	last     time.Time           // when traffic worth the transfer profile last passed while noted, on the wall clock
	used     func(now time.Time) // called for each packet of a sleeping session, before the packet goes on
}

// set arms fn for one call, or disarms with nil. fn runs on its own goroutine.
func (w *trafficWake) set(fn func()) {
	w.mu.Lock()
	w.start, w.bytes, w.enough = time.Time{}, 0, trafficWakeBytes
	if fn != nil && w.fn.Load() == nil && !w.watching.Load() {
		w.last = time.Now().Round(0) // nothing was noted until now
	}
	if fn == nil {
		w.fn.Store(nil)
	} else {
		w.fn.Store(&fn)
	}
	w.mu.Unlock()
}

// expect has less traffic than a transfer call the armed function.
func (w *trafficWake) expect(bytes int) {
	w.mu.Lock()
	w.enough = bytes
	w.mu.Unlock()
}

// onUse has fn called for each packet while a session sleeps. fn must not call back.
func (w *trafficWake) onUse(fn func(now time.Time)) {
	w.mu.Lock()
	w.used = fn
	w.mu.Unlock()
}

// watch starts or ends noting when traffic passes. Watching goes on where it was when it is asked for again.
func (w *trafficWake) watch(on bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if on && !w.watching.Load() {
		w.start, w.bytes, w.last = time.Time{}, 0, time.Now().Round(0)
	}
	w.watching.Store(on)
}

// quiet is how long no traffic worth the transfer profile has passed. Keepalives do not count. False: not watched.
func (w *trafficWake) quiet() (time.Duration, bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	// The wall clock, because the time the device slept was quiet too.
	return time.Now().Round(0).Sub(w.last), w.watching.Load()
}

// silent reports that packets are being noted and that none worth the transfer profile passed for at least d.
func (w *trafficWake) silent(d time.Duration) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	return (w.fn.Load() != nil || w.watching.Load()) && time.Now().Round(0).Sub(w.last) >= d
}

// note counts one packet that crossed the TUN in either direction.
func (w *trafficWake) note(n int) {
	if w.fn.Load() == nil && !w.watching.Load() {
		return
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	now := time.Now()
	if w.start.IsZero() || now.Sub(w.start) > trafficWakeWindow {
		w.start, w.bytes = now, 0
	}
	w.bytes += n
	if w.bytes >= ScreenOffSignificantBytes {
		w.last = now.Round(0)
	}
	if w.used != nil && w.fn.Load() != nil {
		w.used(now)
	}
	if w.bytes < w.enough {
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

// meteredInstance is a backend whose trafficWake can also tell when traffic stopped. Nil: not now.
type meteredInstance interface {
	trafficMeter() *trafficWake
}

// sleepyInstance is a backend with work of its own to put off while the session sleeps. setAsleep is called with the
// controller's lock held.
type sleepyInstance interface {
	setAsleep(asleep bool)
}

// pacedInstance is a backend with a heap so small that Go would collect it all the time (collectorPace). spare: the screen
// is on. setPace is called with the controller's lock held, after the power mode was applied.
type pacedInstance interface {
	setPace(percent int, spare bool)
}

func (c *Controller) trafficMeterLocked() *trafficWake {
	if m, ok := c.instance.(meteredInstance); ok {
		return m.trafficMeter()
	}
	return nil
}

// transferQuietLocked is for how long the packets say nothing worth the transfer profile has passed, 0 if unknown.
func (c *Controller) transferQuietLocked() time.Duration {
	if w := c.trafficMeterLocked(); w != nil {
		if quiet, watched := w.quiet(); watched {
			return max(quiet, 0)
		}
	}
	return 0
}

// syncTrafficWakeLocked arms the wake exactly while a running session is in the sleep profile, and watches for the
// end of traffic exactly while it is in the transfer profile. Call it, with c.mu held, after every change of
// c.powerMode, c.running or c.instance that leaves a session behind.
func (c *Controller) syncTrafficWakeLocked() {
	if w := c.trafficMeterLocked(); w != nil {
		w.watch(c.running && c.powerMode == PowerModeScreenOffActive)
	}
	if inst, ok := c.instance.(sleepyInstance); ok {
		inst.setAsleep(c.running && c.powerMode == PowerModeScreenOff)
	}
	if inst, ok := c.instance.(pacedInstance); ok {
		inst.setPace(c.effectiveGoGC, c.running && (c.powerMode == PowerModeNormal || c.powerMode == PowerModePowerSave))
	}
	inst, ok := c.instance.(wakeableInstance)
	if !ok {
		return
	}
	if !c.running || c.powerMode != PowerModeScreenOff {
		inst.setTrafficWake(nil)
		return
	}
	session := c.sessionID
	waits := c.awaited != ""
	inst.setTrafficWake(func() { c.onTrafficResumed(session, waits) })
	if waits {
		if w := c.trafficMeterLocked(); w != nil {
			w.expect(ScreenOffSignificantBytes)
		}
	}
}

// waitForTrafficLocked leaves a sleeping session asleep although the screen is on, and keeps the command for the first
// traffic. A notification lights the screen of a locked phone for some seconds, many times a day. Nobody uses the tunnel
// then, and waking for it raises the memory cap only to bring it down again seconds later. The first real packets lift
// the session at once, within their first round trip: no timer, and nobody has to ask.
// False: this session is awake, or cannot see its packets, and the command has to be applied now.
func (c *Controller) waitForTrafficLocked(command string) bool {
	if !c.running || c.powerMode != PowerModeScreenOff || c.trafficMeterLocked() == nil {
		return false
	}
	c.awaited = command
	c.syncTrafficWakeLocked()
	return true
}

// onTrafficResumed lifts the sleep memory cap for a transfer that began while the device was locked. Near that
// cap the collector can spend a quarter of the CPU on a transfer. The event-driven quiet check then takes the
// session back to sleep exactly as it does for a transfer that was already running when the screen went off.
//
// waited: the screen was on, and any traffic was enough. That is no reason to leave the sleep profile once it is off again.
func (c *Controller) onTrafficResumed(session uint64, waited bool) {
	c.mu.Lock()
	if !c.running || c.sessionID != session || c.powerMode != PowerModeScreenOff || waited && c.awaited == "" {
		c.mu.Unlock()
		return // awake again, stopped or replaced while this event was on its way
	}
	if command := c.awaited; command != "" {
		c.updatePowerModeLocked(command)
		c.mu.Unlock()
		return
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
		c.releaseOwed = true
		c.syncTrafficWakeLocked()
	}
	c.mu.Unlock()
	if ok {
		c.armScreenOffQuietCheck(session, false)
	}
}
