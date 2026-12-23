package minibox

import (
	"net/netip"
	"testing"
	"time"
)

// Shared counts addresses that two exits' answers hold on the network in use. A guard kept from an earlier
// network may be older and longer: it still protects its flows, but it is not evidence about this network.
func TestSharedIgnoresLifetimesOfAnEarlierNetwork(t *testing.T) {
	ip := netip.MustParseAddr("198.51.100.7")
	start := time.Unix(1800000000, 0)
	at := func(s int) time.Time { return start.Add(time.Duration(s) * time.Second) }
	type answer struct {
		at, ttl    int
		exit       string
		generation uint64
	}
	for _, tc := range []struct {
		name    string
		answers []answer
		ask     int
		exit    string
		shared  bool
	}{
		// The old network's A lasts 3600s. The new network's A lasted 600s and was over before B arrived.
		{"over before the other arrives", []answer{{0, 3600, "a", 1}, {1, 600, "a", 2}, {900, 600, "b", 2}}, 901, "b", false},
		// B's own old guard must not stretch the collision past B's answer on this network.
		{"own old lifetime", []answer{{0, 3600, "b", 1}, {1, 3600, "a", 2}, {2, 600, "b", 2}}, 700, "b", false},
		{"both live here", []answer{{0, 3600, "a", 1}, {1, 1200, "a", 2}, {900, 600, "b", 2}}, 901, "b", true},
		{"until the earlier one ends", []answer{{1, 1200, "a", 2}, {900, 600, "b", 2}}, 1202, "b", false},
		{"only on the earlier network", []answer{{0, 3600, "a", 1}, {1, 3600, "b", 1}, {2, 600, "b", 2}}, 10, "b", false},
		{"renewed on this network", []answer{{0, 600, "a", 2}, {500, 900, "a", 2}, {900, 600, "b", 2}}, 1000, "b", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var r addrRoutes
			generation := uint64(0)
			for _, a := range tc.answers {
				r.mu.Lock()
				ok := r.storeExitNotingLocked(map[netip.Addr]uint32{ip: uint32(a.ttl)}, a.exit, at(a.at), at(a.at), a.generation)
				r.mu.Unlock()
				if !ok {
					t.Fatal("guard refused")
				}
				generation = a.generation
			}
			exit, kept, shared := r.addressExit(ip, at(tc.ask), generation)
			if exit != tc.exit || !kept || shared != tc.shared {
				t.Fatalf("exit=%q kept=%t shared=%t, want %q true %t", exit, kept, shared, tc.exit, tc.shared)
			}
		})
	}
	// The old guard itself stays: after B's answer ends, the flow keeps the exit that still protects it.
	var r addrRoutes
	r.storeExitNotingLocked(map[netip.Addr]uint32{ip: 3600}, "a", at(0), at(0), 1)
	r.storeExitNotingLocked(map[netip.Addr]uint32{ip: 600}, "a", at(1), at(1), 2)
	r.storeExitNotingLocked(map[netip.Addr]uint32{ip: 600}, "b", at(900), at(900), 2)
	if exit, kept, shared := r.addressExit(ip, at(1600), 2); exit != "a" || !kept || shared {
		t.Fatalf("the earlier guard was lost: %q %t %t", exit, kept, shared)
	}
}

// The same for answers of the primary node, which default proxy mode samples apart from the guards.
func TestSharedIgnoresEarlierPrimaryAnswers(t *testing.T) {
	ip := netip.MustParseAddr("198.51.100.7")
	start := time.Unix(1800000000, 0)
	var r addrRoutes
	r.rememberPrimaryLocked([]primaryAnswer{{ip, 3600}}, start, start, 1)
	r.rememberPrimaryLocked([]primaryAnswer{{ip, 600}}, start.Add(time.Second), start.Add(time.Second), 2)
	late := start.Add(900 * time.Second)
	r.storeExitNotingLocked(map[netip.Addr]uint32{ip: 600}, "b", late, late, 2)
	if exit, kept, shared := r.addressExit(ip, late.Add(time.Second), 2); exit != "b" || !kept || shared {
		t.Fatalf("exit=%q kept=%t shared=%t", exit, kept, shared)
	}
}

// And for what the primary node had answered in the engine before, whose numbers start again in this one.
func TestSharedIgnoresPrimaryAnswersOfTheEngineBefore(t *testing.T) {
	ip := netip.MustParseAddr("198.51.100.7")
	start := time.Unix(1800000000, 0)
	var a Addresses
	a.next().rememberPrimaryLocked([]primaryAnswer{{ip, 3600}}, start, start, 1)
	r := a.next()
	late := start.Add(900 * time.Second)
	r.storeExitNotingLocked(map[netip.Addr]uint32{ip: 600}, "b", late, late, 1)
	if exit, kept, shared := r.addressExit(ip, late.Add(time.Second), 1); exit != "b" || !kept || shared {
		t.Fatalf("exit=%q kept=%t shared=%t", exit, kept, shared)
	}
	// The primary node's answer still protects its flows once the other one is over.
	if exit, kept, _ := r.addressExit(ip, late.Add(700*time.Second), 1); exit != "" || !kept {
		t.Fatalf("the earlier answer was lost: %q %t", exit, kept)
	}
}
