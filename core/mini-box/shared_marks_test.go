package minibox

import (
	"context"
	"net/netip"
	"testing"
	"time"
)

// The shared-address marks (route.go) are bounded, belong to one network generation, end with the earlier of
// the two answers, follow the store's all-or-none rule on a full table, and are also left when a primary-node
// answer takes an address back from another exit. Synthetic addresses; no timer involved.

func sharedTestAddr(i int) netip.Addr {
	return netip.AddrFrom4([4]byte{100, 64, byte(i >> 8), byte(i)})
}

func TestSharedMarksAreBoundedAndScoped(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	var r addrRoutes
	for i := 0; i < maxSharedAddrs+100; i++ {
		r.mu.Lock()
		r.markSharedLocked(sharedTestAddr(i), now.Add(time.Duration(i+1)*time.Second), now, 7)
		r.mu.Unlock()
	}
	if len(r.shared) != maxSharedAddrs {
		t.Fatalf("%d marks kept, bound %d", len(r.shared), maxSharedAddrs)
	}
	if _, ok := r.shared[sharedTestAddr(0)]; ok {
		t.Fatal("the mark ending first did not give way")
	}
	if _, ok := r.shared[sharedTestAddr(maxSharedAddrs+99)]; !ok {
		t.Fatal("the newest mark was dropped")
	}

	// Another generation's marks give way before any of this one's.
	var old addrRoutes
	for i := 0; i < maxSharedAddrs; i++ {
		old.mu.Lock()
		old.markSharedLocked(sharedTestAddr(i), now.Add(time.Hour), now, 6)
		old.mu.Unlock()
	}
	old.mu.Lock()
	old.markSharedLocked(sharedTestAddr(9999), now.Add(time.Minute), now, 7)
	old.mu.Unlock()
	if len(old.shared) != 1 {
		t.Fatalf("%d marks left, want only the new network's", len(old.shared))
	}

	// Read on another generation, or once over: not shared, and dropped. A later end is kept.
	var s addrRoutes
	a := sharedTestAddr(1)
	mark := func(until time.Time, generation uint64) {
		s.mu.Lock()
		s.markSharedLocked(a, until, now, generation)
		s.mu.Unlock()
	}
	mark(now.Add(time.Minute), 7)
	if _, _, shared := s.addressExit(a, now, 8); shared || len(s.shared) != 0 {
		t.Fatal("a mark of another network counted")
	}
	mark(now.Add(time.Minute), 7)
	if _, _, shared := s.addressExit(a, now.Add(2*time.Minute), 7); shared || len(s.shared) != 0 {
		t.Fatal("a mark past its end counted")
	}
	mark(now.Add(time.Hour), 7)
	mark(now.Add(time.Minute), 7)
	if _, _, shared := s.addressExit(a, now.Add(30*time.Minute), 7); !shared {
		t.Fatal("a later end on the same network was shortened")
	}
	mark(now, 7)
	if s.shared[a].until.Equal(now) {
		t.Fatal("an end that is already over was recorded")
	}
}

func TestAFullTableMarksOnlyWhatItStores(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	var r addrRoutes
	r.until = make(map[netip.Addr]time.Time, maxProxiedAddrs)
	for i := 0; i < maxProxiedAddrs; i++ {
		r.until[netip.AddrFrom4([4]byte{198, 18, byte(i >> 8), byte(i)})] = now.Add(time.Hour)
	}
	r.earliest = now.Add(time.Hour)
	known := netip.AddrFrom4([4]byte{198, 18, 0, 5})
	unknown := netip.AddrFrom4([4]byte{203, 0, 113, 78})
	r.mu.Lock()
	refreshed := r.storeExitNotingLocked(map[netip.Addr]uint32{known: 600}, "proxy-x1", now, now, 3)
	added := r.storeExitNotingLocked(map[netip.Addr]uint32{unknown: 600}, "proxy-x1", now, now, 3)
	r.mu.Unlock()
	if !refreshed || added {
		t.Fatalf("full table: refresh %v, new address %v", refreshed, added)
	}
	if exit, kept, shared := r.addressExit(known, now, 3); exit != "proxy-x1" || !kept || !shared {
		t.Fatalf("the refreshed address: %q %v %v", exit, kept, shared)
	}
	if _, kept, shared := r.addressExit(unknown, now, 3); kept || shared {
		t.Fatal("a refused address was kept or marked")
	}
	if len(r.until) != maxProxiedAddrs || len(r.shared) != 1 {
		t.Fatalf("%d addresses, %d marks", len(r.until), len(r.shared))
	}
}

// With a default proxy policy and several exits, a primary-node answer takes the address back from another
// exit instead of keeping it (keptAddresses): the address-only flow then uses the primary node, and is marked.
func TestAPrimaryAnswerTakingAnAddressBackIsMarked(t *testing.T) {
	r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.MustParseAddr("198.51.100.7") }}
	e := dcEngine(t, r)
	ctx := context.Background()
	dst := netip.MustParseAddrPort("198.51.100.7:443")
	dial := func() string {
		a, b := r.count("A"), r.count("B")
		c, err := e.DialFlow(ctx, "tcp", dst, "")
		if err != nil {
			t.Fatal(err)
		}
		_ = c.Close()
		switch {
		case r.count("A") == a+1 && r.count("B") == b:
			return "A"
		case r.count("B") == b+1 && r.count("A") == a:
			return "B"
		}
		return ""
	}
	if _, err := e.ExchangeDNS(ctx, dcQuery(1, "www.youtube.com", 1)); err != nil {
		t.Fatal(err)
	}
	if got := dial(); got != "B" {
		t.Fatalf("after B's answer: %q", got)
	}
	if _, err := e.ExchangeDNS(ctx, dcQuery(2, "www.example.test", 1)); err != nil {
		t.Fatal(err)
	}
	if got := dial(); got != "A" {
		t.Fatalf("after the primary answer: %q", got)
	}
	if c := e.RouteCounters(); c.AddressOnly != 2 || c.Shared != 1 {
		t.Fatalf("counters %+v", c)
	}
}
