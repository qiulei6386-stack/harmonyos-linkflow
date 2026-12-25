package engine

import (
	"runtime/metrics"
	"time"
)

// Only completely unused pages still backed by the OS count, and garbage nobody has collected yet. HeapSys also
// includes live objects and pages the scavenger has already returned.
const minPressureFreeBytes = 2 << 20

func unusedHeapBytes() uint64 {
	s := []metrics.Sample{{Name: "/memory/classes/heap/free:bytes"}, {Name: "/memory/classes/heap/objects:bytes"}, {Name: "/gc/heap/live:bytes"}}
	metrics.Read(s)
	for _, v := range s {
		if v.Value.Kind() != metrics.KindUint64 {
			return 0
		}
	}
	free, objects, live := s[0].Value.Uint64(), s[1].Value.Uint64(), s[2].Value.Uint64()
	return free + objects - min(live, objects)
}

// The system callback must not wait on a start, a network reset or GC. Never
// start a second worker. A skipped event schedules no timer and no retry.
func (c *Controller) RequestMemoryRelief(id uint64) bool {
	return c.requestMemoryRelief(id, unusedHeapBytes, returnMemory)
}

// pressureRefusalLocked is why a warning finds nothing to do now, or empty.
func (c *Controller) pressureRefusalLocked(id uint64) string {
	if id == 0 || !c.running || !c.tunChannelAlive || c.sessionID != id || c.instance == nil {
		return reliefNoSession
	}
	if !c.screenOffAllowFree {
		return reliefDisabled
	}
	switch c.powerMode {
	case PowerModeScreenOff, PowerModePowerSave:
	case PowerModeScreenOffActive:
		// Its transfer may have ended up to a minute before the check that ends the profile.
		if !c.transferEndedLocked() {
			return reliefTransfer
		}
	default:
		return reliefAwake
	}
	// Share the cooldown with the ordinary downward transitions, unless that is what kept the last one from releasing.
	if c.releaseOwed || c.lastFreeOsTime.IsZero() || c.powerNowLocked().Sub(c.lastFreeOsTime) >= max(c.freeOsCooldown, DefaultFreeOSMemoryCooldown) {
		return ""
	}
	return reliefRecent
}

// transferEndedLocked: the packets were counted, and nothing worth a transfer passed lately.
func (c *Controller) transferEndedLocked() bool {
	w := c.trafficMeterLocked()
	return w != nil && w.silent(trafficWakeWindow)
}

// A warning may have returned the transfer's buffers before the quiet check.
// In that case only the memory tier has already descended. The actual power
// profile and timers still transition normally. New traffic restores the debt.
func (c *Controller) previousReleaseTierLocked() string {
	if c.powerMode == PowerModeScreenOffActive && !c.releaseOwed && !c.lastFreeOsTime.IsZero() {
		if w := c.trafficMeterLocked(); w != nil {
			w.mu.Lock()
			// w.last is wall time, including sleep.
			paid := w.watching.Load() && !w.last.IsZero() && !w.last.After(c.lastFreeOsTime.Round(0))
			w.mu.Unlock()
			if paid {
				return PowerModeScreenOff
			}
		}
	}
	return c.powerMode
}

func (c *Controller) requestMemoryRelief(id uint64, freeBytes func() uint64, release func()) bool {
	if !c.mu.TryLock() {
		c.relief.asked(time.Now(), reliefBusy)
		return false
	}
	why := c.pressureRefusalLocked(id)
	if c.pressureWorker {
		why = reliefBusy
	}
	now := c.powerNowLocked()
	c.pressureWorker = c.pressureWorker || why == ""
	c.mu.Unlock()
	if why != "" {
		c.relief.asked(now, why)
		return false
	}
	c.relief.asked(now, reliefQueued)
	go func() {
		defer func() { c.mu.Lock(); c.pressureWorker = false; c.mu.Unlock() }()
		if why := c.relieve(id, freeBytes, release); why != "" {
			c.relief.skipped(why)
		}
	}()
	return true
}

// relieve is the worker's part. It returns why it left the memory alone, or empty.
func (c *Controller) relieve(id uint64, freeBytes func() uint64, release func()) string {
	// Stats can block. As in Metrics, only pin the identity, not the
	// lifecycle lock. A stop or handoff must not wait for this sample.
	if !c.opMu.TryLock() {
		return reliefBusy
	}
	c.mu.Lock()
	why := c.pressureRefusalLocked(id)
	inst, owed := c.instance, c.releaseOwed
	c.mu.Unlock()
	c.opMu.Unlock()
	if why != "" {
		return why
	}
	if !owed && freeBytes() < minPressureFreeBytes {
		return reliefNothing
	}
	stats := inst.Stats()
	if !stats.TunChannelAlive {
		return reliefNoSession
	}
	// Chat, push and mail hold connections open for hours without a transfer. Those lose nothing to a collection.
	// Without a packet count nobody can tell, and any open connection may be busy.
	open := stats.ActiveConnections != 0 || stats.ConnectionLifecycle.ActiveTotal != 0
	before := heldMemory()
	// A late sample must not reserve the next session's release budget.
	if !c.opMu.TryLock() {
		return reliefBusy
	}
	c.mu.Lock()
	why = c.pressureRefusalLocked(id)
	if why == "" && inst != c.instance {
		why = reliefNoSession
	}
	if why == "" && open && !c.transferEndedLocked() {
		why = reliefTransfer
	}
	if why == "" {
		c.lastFreeOsTime = c.powerNowLocked()
		c.forcedFreeOsCount++
		c.releaseOwed = false
		c.relief.releasing(before)
	}
	c.mu.Unlock()
	c.opMu.Unlock()
	if why != "" {
		return why
	}
	// This is process-level reclamation. It never touches session resources.
	began := time.Now()
	release()
	took := time.Since(began)
	after := heldMemory()
	c.mu.Lock()
	now := c.powerNowLocked()
	c.mu.Unlock()
	c.relief.released(now, took, after)
	return ""
}
