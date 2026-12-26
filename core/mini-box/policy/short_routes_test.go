package policy

import (
	"fmt"
	"net/netip"
	"testing"
)

// First matching rule wins, even if it belongs to a different index or
// an earlier mask hit a later, less important rule.
func TestShortRouteOrder(t *testing.T) {
	tab := mustCompile(t, Proxy,
		Rule{Action: Block, Network: "udp", Ports: []uint16{53}},
		Rule{Action: Proxy, Outbound: "pinned", Ports: []uint16{443}, CIDRs: []string{"198.51.100.48/28", "2001:db8::/120"}},
		Rule{Action: Block, Suffixes: []string{"blocked.test"}},
		Rule{Action: Proxy, Outbound: "site", Domains: []string{"news.test", "a.blocked.test"}},
		Rule{Action: Direct, Suffixes: []string{"test"}},
		Rule{Action: Proxy, Outbound: "address", CIDRs: []string{"198.51.100.0/24", "2001:db8::/32"}},
		Rule{Action: Direct, CIDRs: []string{"198.51.100.32/28", "2001:db8::100/120"}},
	)
	// The same mask has an earlier port-limited rule and a later direct
	// rule. The direct hit must not hide the proxy on a different mask.
	for _, ip := range []string{"198.51.100.33", "::ffff:198.51.100.33", "2001:db8::102"} {
		for _, tc := range []struct {
			name string
			port uint16
			want Route
		}{
			{"a.blocked.test", 443, Route{Action: Block}},
			{"news.test", 443, Route{Action: Proxy, Outbound: "site"}},
			{"other.test", 443, Route{Action: Direct}},
			{"", 443, Route{Action: Proxy, Outbound: "address"}},
			{"news.test", 53, Route{Action: Block}},
		} {
			got, fallback := tab.DecideRoute(tc.name, netip.MustParseAddr(ip), "udp", tc.port)
			if got != tc.want || fallback {
				t.Fatalf("%q %s:%d: got %+v fallback=%t", tc.name, ip, tc.port, got, fallback)
			}
		}
	}
	for _, ip := range []string{"::ffff:198.51.100.55", "2001:db8::10"} {
		addr := netip.MustParseAddr(ip)
		for _, port := range []uint16{443, 8443} {
			got, fallback := tab.DecideRoute("news.test", addr, "tcp", port)
			want := "site"
			if port == 443 {
				want = "pinned"
			}
			if fallback || got != (Route{Action: Proxy, Outbound: want}) {
				t.Fatalf("%s:%d: got %+v", ip, port, got)
			}
		}
	}
}

// A service rule precedes a large address pack. Adding a user prefix
// overlapping the pack changes the prefix index, but not the name policy.
func BenchmarkShortRoute(b *testing.B) {
	var cidrs []string
	for n := 10; n <= 32; n++ {
		cidrs = append(cidrs, fmt.Sprintf("%d.0.0.0/%d", n, n))
	}
	for i := 0; len(cidrs) < 5000; i++ {
		cidrs = append(cidrs, fmt.Sprintf("100.%d.%d.0/24", i>>8, i&255))
	}
	for _, kind := range []string{"disjoint", "overlap"} {
		rules := []Rule{
			{Action: Block, Domains: []string{"deny.test"}},
			{Action: Proxy, Outbound: "media", Domains: []string{"files.edge.service.test"}},
			{Action: Direct, Suffixes: []string{"home.test"}},
			{Action: Direct, CIDRs: cidrs},
		}
		if kind == "overlap" {
			rules = append(rules, Rule{Action: Block, CIDRs: []string{"100.0.0.0/8"}})
		}
		tab := mustCompile(b, Proxy, rules...)
		for _, tc := range []struct {
			key, name string
			want      Route
		}{
			{"exact", "files.edge.service.test", Route{Action: Proxy, Outbound: "media"}},
			{"suffix", "api.home.test", Route{Action: Direct}},
			{"address", "cdn.service.test", Route{Action: Direct}},
		} {
			b.Run(kind+"/"+tc.key, func(b *testing.B) {
				ip := netip.MustParseAddr("100.10.20.30")
				b.ReportAllocs()
				for b.Loop() {
					got, fallback := tab.DecideRoute(tc.name, ip, "tcp", 443)
					if fallback || got != tc.want {
						b.Fatalf("bad decision: %+v", got)
					}
				}
			})
		}
	}
}
