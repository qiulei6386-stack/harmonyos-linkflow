//go:build singbox

package engine

import (
	"context"
	"net/netip"
	"testing"
)

// Use the actual app-produced plan. A direct resolver returning an address
// outside its route should not replace the node answer or redirect the flow.
func TestMiniRequeryRejectsInconsistentExit(t *testing.T) {
	for _, bad := range []string{"10.0.0.8", "127.0.0.1", "203.0.113.7"} {
		t.Run(bad, func(t *testing.T) {
			e, rec, _ := routedFixture(t, "overseas_inline.json")
			rec.mu.Lock()
			rec.directAnswer = netip.MustParseAddr(bad)
			original := rec.answer
			rec.mu.Unlock()
			ctx := context.Background()
			for hop := range 2 {
				if hop == 1 {
					if err := e.UpdateNetwork("next", true); err != nil {
						t.Fatal(err)
					}
				}
				before := rec.count()
				reply, err := e.ExchangeDNS(ctx, routedQuery("unlisted-shop.example"))
				if err != nil || len(reply) < 4 || netip.AddrFrom4([4]byte(reply[len(reply)-4:])) != original || rec.count()-before != 2 {
					t.Fatalf("unexpected reply or resolver calls on hop %d: %v", hop, err)
				}
				dst := netip.AddrPortFrom(original, 443)
				for _, tc := range []struct{ name, via string }{{"unlisted-shop.example", "direct"}, {"chatgpt.com", "proxy"}, {"www.youtube.com", "proxy"}, {"", "direct"}} {
					flow, err := e.DialFlow(ctx, "tcp", dst, tc.name)
					if err != nil {
						t.Fatal(err)
					}
					_ = flow.Close()
					if got := rec.last(t); got.via != tc.via || got.address != dst.String() {
						t.Fatalf("wrong recorded route for %q: %+v", tc.name, got)
					}
				}
				if stats := e.Stats(); stats.Active != stats.SharedDNS || stats.SharedDNS > 1 || stats.Pending != 0 {
					t.Fatal("connections not released")
				}
			}
		})
	}
}
