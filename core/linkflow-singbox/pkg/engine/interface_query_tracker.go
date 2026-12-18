package engine

import (
	"sync/atomic"
)

// InterfaceQuerySnapshot holds strictly sanitized aggregate counters for
// sing-box DefaultInterfaceFinder.Update() -> net.Interfaces() + N * Addrs() calls.
// Contains only integers (never interface names, MACs, or IP addresses).
type InterfaceQuerySnapshot struct {
	RefreshCount   uint64
	EnumCount      uint64
	AddrQueryCount uint64
	RefreshSkipped uint64
	LastIfaceCount int
}

// InterfaceQueryTracker tracks sanitized interface enumeration / address-query volume
// and guards against redundant burst refreshes when the active physical network did not change.
type InterfaceQueryTracker struct {
	burstWindowMs   int64
	refreshCount    atomic.Uint64
	enumCount       atomic.Uint64
	addrQueryCount  atomic.Uint64
	refreshSkipped  atomic.Uint64
	lastIfaceCount  atomic.Int64
	lastRefreshMs   atomic.Int64
}

func NewInterfaceQueryTracker(burstWindowMs int64) *InterfaceQueryTracker {
	if burstWindowMs <= 0 {
		burstWindowMs = 1500
	}
	return &InterfaceQueryTracker{burstWindowMs: burstWindowMs}
}

// ShouldRefresh decides whether NetworkManager.UpdateInterfaces() needs to run.
// Always returns false while offline; skips rapid same-physical-network bursts when cache is warm.
func (t *InterfaceQueryTracker) ShouldRefresh(
	available bool,
	cachePopulated bool,
	samePhysicalBurst bool,
	nowMs int64,
) bool {
	if !available {
		t.refreshSkipped.Add(1)
		return false
	}
	if cachePopulated && samePhysicalBurst {
		last := t.lastRefreshMs.Load()
		if last > 0 && nowMs >= last && (nowMs-last) < t.burstWindowMs {
			t.refreshSkipped.Add(1)
			return false
		}
	}
	return true
}

// RecordRefresh accounts for one DefaultInterfaceFinder.Update() execution:
// 1 net.Interfaces() enumeration + ifaceCount per-interface InterfaceFromNet -> Addrs() calls.
func (t *InterfaceQueryTracker) RecordRefresh(ifaceCount int, nowMs int64) {
	if ifaceCount < 0 {
		ifaceCount = 0
	}
	t.refreshCount.Add(1)
	t.enumCount.Add(1)
	t.addrQueryCount.Add(uint64(ifaceCount))
	t.lastIfaceCount.Store(int64(ifaceCount))
	t.lastRefreshMs.Store(nowMs)
}

func (t *InterfaceQueryTracker) RecordSkipped() {
	t.refreshSkipped.Add(1)
}

func (t *InterfaceQueryTracker) Snapshot() InterfaceQuerySnapshot {
	return InterfaceQuerySnapshot{
		RefreshCount:   t.refreshCount.Load(),
		EnumCount:      t.enumCount.Load(),
		AddrQueryCount: t.addrQueryCount.Load(),
		RefreshSkipped: t.refreshSkipped.Load(),
		LastIfaceCount: int(t.lastIfaceCount.Load()),
	}
}
