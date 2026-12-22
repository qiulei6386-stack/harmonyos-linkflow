package engine

import (
	"runtime/debug"
	"runtime/metrics"
)

// Only completely unused pages still backed by the OS count. HeapSys also
// includes live objects and pages the scavenger has already returned.
const minPressureFreeBytes = 2 << 20

func unusedHeapBytes() uint64 {
	s := []metrics.Sample{{Name: "/memory/classes/heap/free:bytes"}}
	metrics.Read(s)
	if s[0].Value.Kind() != metrics.KindUint64 {
		return 0
	}
	return s[0].Value.Uint64()
}

// The system callback must not wait on a start, a network reset or GC. Never
// start a second worker. A skipped event schedules no timer and no retry.
func (c *Controller) RequestMemoryRelief(id uint64) bool {
	return c.requestMemoryRelief(id, unusedHeapBytes, debug.FreeOSMemory)
}

func (c *Controller) pressureEligibleLocked(id uint64) bool {
	if id == 0 || !c.running || !c.tunChannelAlive || c.sessionID != id || c.instance == nil ||
		!c.screenOffAllowFree || (c.powerMode != PowerModeScreenOff && c.powerMode != PowerModePowerSave) {
		return false
	}
	// Share the cooldown with the ordinary downward transitions.
	return c.lastFreeOsTime.IsZero() || c.powerNowLocked().Sub(c.lastFreeOsTime) >= max(c.freeOsCooldown, DefaultFreeOSMemoryCooldown)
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
		inst := c.instance
		c.mu.Unlock()
		c.opMu.Unlock()
		if !eligible {
			return
		}
		if freeBytes() < minPressureFreeBytes {
			return
		}
		stats := inst.Stats()
		if stats.ActiveConnections != 0 || stats.ConnectionLifecycle.ActiveTotal != 0 || !stats.TunChannelAlive {
			return
		}
		// A late sample must not reserve the next session's release budget.
		if !c.opMu.TryLock() {
			return
		}
		c.mu.Lock()
		eligible = c.pressureEligibleLocked(id) && inst == c.instance
		if eligible {
			c.lastFreeOsTime = c.powerNowLocked()
			c.forcedFreeOsCount++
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
