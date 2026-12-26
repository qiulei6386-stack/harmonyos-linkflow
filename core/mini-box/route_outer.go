package minibox

import (
	"hash/maphash"
	"net/netip"
	"time"
)

// An IP already routed to a proxy needs no address-only guard, but a
// direct outer name must not override the engine's evidence. Keep that
// evidence separate so it cannot crowd out mandatory DNS routes.
const maxOuterAddrs = 2048

type outerHistory struct {
	until  map[netip.Addr]int64
	spill  *outerSpill
	latest int64
}

// Under pressure keep overflow lifetimes in three buckets.
// All three must match. Both tables use wall time, including time spent asleep.
// A collision only makes a possibly hidden name follow its IP policy.
// No address sweep, wakeup or extra DNS lookup, even at capacity.
const spillBits = 12

type outerSpill struct {
	seed  maphash.Seed
	until [3][1 << spillBits]int64
}

func (s *outerSpill) slots(ip netip.Addr) [3]*int64 {
	hash := maphash.Comparable(s.seed, ip)
	var slots [3]*int64
	for i := range slots {
		slots[i] = &s.until[i][hash&((1<<spillBits)-1)]
		hash >>= spillBits
	}
	return slots
}

// Drop the whole table after a sufficiently long idle period on the
// next use, without scheduling a cleanup at the end of that period.
func (h *outerHistory) expire(now int64) {
	if h.until != nil && now >= h.latest {
		*h = outerHistory{}
	}
}

// Caller holds addrRoutes.mu. Cache hits reuse the original expiry.
func (h *outerHistory) keep(ip netip.Addr, end, now time.Time) {
	expiry, at := end.UnixNano(), now.UnixNano()
	if at >= expiry {
		return
	}
	h.expire(at)
	h.latest = max(h.latest, expiry)
	if old, ok := h.until[ip]; ok {
		if old < expiry {
			h.until[ip] = expiry
		}
		return
	}
	if len(h.until) >= maxOuterAddrs {
		// Try one slot. Never displace a live entry or grow the map
		// when a burst of unrelated answers fills it.
		for victim, prior := range h.until {
			if at >= prior {
				delete(h.until, victim)
			}
			break
		}
	}
	if len(h.until) < maxOuterAddrs {
		if h.until == nil {
			h.until = make(map[netip.Addr]int64)
		}
		h.until[ip] = expiry
		return
	}
	if h.spill == nil {
		h.spill = &outerSpill{seed: maphash.MakeSeed()}
	}
	for _, slot := range h.spill.slots(ip) {
		*slot = max(*slot, expiry)
	}
}

func (r *addrRoutes) outerProxied(ip netip.Addr, now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, kept := r.liveExitLocked(ip, now); kept {
		return true
	}
	if ip.IsPrivate() || !ip.IsGlobalUnicast() {
		return false
	}
	h := &r.outer
	at := now.UnixNano()
	h.expire(at)
	if end, ok := h.until[ip]; ok {
		if at < end {
			return true
		}
		delete(h.until, ip)
	}
	if h.spill == nil {
		return false
	}
	for _, slot := range h.spill.slots(ip) {
		if at >= *slot {
			return false
		}
	}
	return true
}
