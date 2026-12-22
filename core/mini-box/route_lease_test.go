package minibox

import (
	"context"
	"net/netip"
	"testing"
	"time"
)

// Two addresses can expire independently. Two exits sharing one address must too.
func TestSharedExitLifetimes(t *testing.T) {
	ip := netip.MustParseAddr("198.51.100.7")
	now := time.Unix(1800000000, 0)
	var r addrRoutes
	bind := func(tag string, ttl uint32, offset time.Duration) {
		t.Helper()
		r.mu.Lock()
		defer r.mu.Unlock()
		if !r.storeExitNotingLocked(map[netip.Addr]uint32{ip: ttl}, tag, now, now.Add(offset), 1) {
			t.Fatal("guard refused")
		}
	}
	bind("", 3600, 0)
	bind("b", 1200, 0)
	bind("c", 600, 0)
	// A cache hit moves B ahead of C but cannot borrow A's longer time.
	for range 100 {
		bind("b", 1200, 5*time.Minute)
	}
	if len(r.exits[ip]) != 3 {
		t.Fatal("a repeat allocated another exit")
	}
	for _, tc := range []struct {
		minutes      int
		tag          string
		kept, shared bool
	}{
		{6, "b", true, true}, {15, "b", true, true}, {20, "", true, false}, {60, "", false, false},
	} {
		tag, kept, shared := r.addressExit(ip, now.Add(time.Duration(tc.minutes)*time.Minute), 1)
		if tag != tc.tag || kept != tc.kept || shared != tc.shared {
			t.Fatalf("minute %d: tag %q kept=%t shared=%t", tc.minutes, tag, kept, shared)
		}
	}
}

func TestDefaultProxyObservedBeforeSecondary(t *testing.T) {
	dst := netip.MustParseAddrPort("198.51.100.7:443")
	for _, handover := range []bool{false, true} {
		r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return dst.Addr() }}
		e := dcEngine(t, r)
		ctx := context.Background()
		if _, err := e.ExchangeDNS(ctx, dcQuery(1, "first.example.test", 1)); err != nil {
			t.Fatal(err)
		}
		if len(e.routes.until) != 0 {
			t.Fatal("primary-only answer consumed a mandatory slot")
		}
		if handover {
			if err := e.UpdateNetwork("new", true); err != nil {
				t.Fatal(err)
			}
		}
		if _, err := e.ExchangeDNS(ctx, dcQuery(2, "www.youtube.com", 1)); err != nil {
			t.Fatal(err)
		}
		for _, nw := range []string{"tcp", "udp"} {
			c, err := e.DialFlow(ctx, nw, dst, "")
			if err != nil {
				t.Fatal(err)
			}
			_ = c.Close()
		}
		if r.count("B") != 3 || r.count("direct") != 0 {
			t.Fatal("secondary lost")
		}
		want := uint64(2)
		if handover {
			want = 0
		}
		if c := e.RouteCounters(); c.Shared != want || c.AddressOnly != 2 {
			t.Fatalf("network changed=%t: %+v", handover, c)
		}
	}
}
