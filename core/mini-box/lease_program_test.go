package minibox

import (
	"math/rand"
	"net/netip"
	"testing"
	"time"
)

// The random program of tests/stage2/2026-12-22-mini-box/replay/lease_sim_test.go: nine exits on one address,
// 30,000 steps in each mode. That archived version merged an earlier network's lifetime into the current one,
// as the implementation did, so both miscounted Shared together. Here the two lifetimes are kept apart.
func TestLeaseProgramCountsOnlyThisNetwork(t *testing.T) {
	type entry struct {
		last  int
		until time.Time            // the guard, over all networks
		here  map[uint64]time.Time // each network's own longest answer
	}
	for _, fallback := range []bool{false, true} {
		rng := rand.New(rand.NewSource(20261222))
		var r addrRoutes
		ip := netip.MustParseAddr("198.51.100.9")
		tags := []string{"", "b", "c", "d", "e", "f", "g", "h", "i"}
		now := time.Unix(1800000000, 0)
		want := map[string]entry{}
		var gen uint64 = 1
		for i := 1; i <= 30000; i++ {
			now = now.Add(time.Duration(rng.Intn(600)) * time.Second)
			if rng.Intn(10) == 0 {
				gen++
			}
			if rng.Intn(3) != 0 {
				tag := tags[rng.Intn(len(tags))]
				ttl := uint32(rng.Intn(3600) + 1)
				answered := now.Add(-time.Duration(rng.Intn(int(min(ttl, 600)))) * time.Second)
				until := answered.Add(addrKeep(ttl))
				e := want[tag]
				if e.here == nil {
					e.here = map[uint64]time.Time{}
				}
				if until.After(e.here[gen]) {
					e.here[gen] = until
				}
				if until.After(e.until) {
					e.until = until
				}
				e.last = i
				want[tag] = e
				r.mu.Lock()
				if fallback && tag == "" {
					r.rememberPrimaryLocked([]primaryAnswer{{ip, ttl}}, answered, now, gen)
				} else {
					if !r.storeExitNotingLocked(map[netip.Addr]uint32{ip: ttl}, tag, answered, now, gen) {
						t.Fatal("unable to store")
					}
				}
				r.mu.Unlock()
			}
			last, chosen, n := 0, "", 0
			for tag, info := range want {
				if !now.Before(info.until) {
					continue
				}
				if now.Before(info.here[gen]) {
					n++
				}
				if info.last > last {
					last = info.last
					chosen = tag
				}
			}
			got, kept, shared := r.addressExit(ip, now, gen)
			if len(r.exits[ip]) > 9 || chosen != got || (!fallback && (last != 0) != kept) || shared != (n >= 2) {
				t.Fatalf("step %d fallback=%v got=%s want=%s kept=%v n=%d shared=%v", i, fallback, got, chosen, kept, n, shared)
			}
		}
	}
}
