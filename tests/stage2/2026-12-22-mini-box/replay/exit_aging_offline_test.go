package minibox

import (
	"context"
	"net/netip"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// The in-memory resolvers are shared with dns_cache_test.go. No OS socket is opened.
func TestOfflineSharedSymmetry(t *testing.T) {
	for _, order := range []string{"BA", "AB"} {
		t.Run(order, func(t *testing.T) {
			dst := netip.MustParseAddrPort("198.51.100.7:443")
			r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return dst.Addr() }}
			e := dcEngine(t, r)
			ctx := context.Background()
			for i, x := range order {
				name := map[rune]string{'A': "www.example.test", 'B': "www.youtube.com"}[x]
				if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(i+1), name, 1)); err != nil {
					t.Fatal(err)
				}
			}
			for _, nw := range []string{"tcp", "udp"} {
				c, err := e.DialFlow(ctx, nw, dst, "")
				if err != nil {
					t.Fatal(err)
				}
				_ = c.Close()
			}
			if r.count(string(order[1])) != 3 || r.count("direct") != 0 {
				t.Fatal("last exit not respected")
			}
			if count := e.RouteCounters(); count.Shared != 2 || count.AddressOnly != 2 {
				t.Fatalf("order %s: %+v, want 2 shared flows", order, count)
			}
		})
	}
}

// Two services share an address. A has a 3600s TTL; B, resolved just after A, has a 600s TTL.
// Simulate two still-valid responses with the existing settlement clock, then dial at the real present.
// The engine must not use B after B's own full ten-minute guard has elapsed while A remains live.
func TestOfflineSharedExitExpiry(t *testing.T) {
	dst := netip.MustParseAddrPort("198.51.100.7:443")
	r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return dst.Addr() }}
	e, err := Open(Config{Default: policy.Direct, Rules: []policy.Rule{
		{Action: policy.Proxy, Domains: []string{"first.example.test"}},
		{Action: policy.Proxy, Outbound: "x1", Domains: []string{"next.example.test"}},
	}}, Outbounds{Proxy: r.dial("A"), Direct: r.dial("direct"), Extra: map[string]DialFunc{"x1": r.dial("B")}})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	ctx := context.Background()
	start := time.Now().Add(-15 * time.Minute)
	for i, name := range []string{"first.example.test", "next.example.test"} {
		q := dcQuery(uint16(i+1), name, 1)
		response := dcReply(q, 0, false, dcRecord(1, []uint32{3600, 600}[i], dst.Addr().AsSlice()))
		ts := start.Add(time.Duration(i) * time.Second)
		hit := cachedAnswer{reply: response, stored: ts, expires: ts.Add(10 * time.Minute), keep: true, exit: []string{"", "x1"}[i], generation: 1}
		_, live, err := e.settleCached(ctx, q, hit, 1, func() time.Time { return ts.Add(time.Second) })
		if err != nil || !live {
			t.Fatalf("settle %s: live=%v err=%v", name, live, err)
		}
	}
	if x, kept, shared := e.routes.addressExit(dst.Addr(), start.Add(5*time.Minute), 1); x != "x1" || !kept || !shared {
		t.Fatalf("both live: exit=%q kept=%v shared=%v", x, kept, shared)
	}
	for _, nw := range []string{"tcp", "udp"} {
		c, err := e.DialFlow(ctx, nw, dst, "")
		if err != nil {
			t.Fatal(err)
		}
		_ = c.Close()
	}
	if r.count("A") != 2 || r.count("B") != 0 || r.count("direct") != 0 {
		t.Fatalf("after B expired but A remains live, A=%d B=%d direct=%d, want 2/0/0", r.count("A"), r.count("B"), r.count("direct"))
	}
}
