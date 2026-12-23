package engine

import "runtime/metrics"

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

func (c *Controller) pressureEligibleLocked(id uint64) bool {
	if id == 0 || !c.running || !c.tunChannelAlive || c.sessionID != id || c.instance == nil || !c.screenOffAllowFree {
		return false
	}
	switch c.powerMode {
	case PowerModeScreenOff, PowerModePowerSave:
	case PowerModeScreenOffActive:
		// Its transfer may have ended up to a minute before the check that ends the profile.
		if !c.transferEndedLocked() {
			return false
		}
	default:
		return false
	}
	// Share the cooldown with the ordinary downward transitions, unless that is what kept the last one from releasing.
	return c.releaseOwed || c.lastFreeOsTime.IsZero() || c.powerNowLocked().Sub(c.lastFreeOsTime) >= max(c.freeOsCooldown, DefaultFreeOSMemoryCooldown)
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
		return false
	}
	if c.pressureWorker || !c.pressureEligibleLocked(id) {
		c.mu.Unlock()
		return false
	}
	c.pressureWorker = true
	c.mu.Unlock()
	go func() {
		defer func() { c.mu.Lock(); c.pressureWorker = false; c.mu.Unlock() }()
		// Stats can block. As in Metrics, only pin the identity, not the
		// lifecycle lock. A stop or handoff must not wait for this sample.
		if !c.opMu.TryLock() {
			return
		}
		c.mu.Lock()
		eligible := c.pressureEligibleLocked(id)
		inst, owed := c.instance, c.releaseOwed
		c.mu.Unlock()
		c.opMu.Unlock()
		if !eligible {
			return
		}
		if !owed && freeBytes() < minPressureFreeBytes {
			return
		}
		stats := inst.Stats()
		if !stats.TunChannelAlive {
			return
		}
		// Chat, push and mail hold connections open for hours without a transfer. Those lose nothing to a collection.
		// Without a packet count nobody can tell, and any open connection may be busy.
		open := stats.ActiveConnections != 0 || stats.ConnectionLifecycle.ActiveTotal != 0
		// A late sample must not reserve the next session's release budget.
		if !c.opMu.TryLock() {
			return
		}
		c.mu.Lock()
		eligible = c.pressureEligibleLocked(id) && inst == c.instance
		if open {
			eligible = eligible && c.transferEndedLocked()
		}
		if eligible {
			c.lastFreeOsTime = c.powerNowLocked()
			c.forcedFreeOsCount++
			c.releaseOwed = false
		}
		c.mu.Unlock()
		c.opMu.Unlock()
		// This is process-level reclamation. It never touches session resources.
		if eligible {
			release()
		}
	}()
	return true
}
