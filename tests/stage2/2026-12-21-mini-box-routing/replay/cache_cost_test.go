package minibox

import (
	"context"
	"linkflow.local/mini-box/policy"
	"net/netip"
	"testing"
)

// Compare the cost of serving an in-memory answer, excluding setup and upstream time.
// The old implementation did not restore the address-only route on a hit.
func BenchmarkReviewDNS(b *testing.B) {
	for _, mode := range []string{"primary", "named", "shared"} {
		b.Run(mode, func(b *testing.B) {
			r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.MustParseAddr("198.51.100.77") }}
			cfg := Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53")}
			out := Outbounds{Proxy: r.dial("main"), Direct: r.dial("direct")}
			if mode != "primary" {
				cfg.Rules = []policy.Rule{{Action: policy.Proxy, Outbound: "x1", Suffixes: []string{"b.test"}}}
				out.Extra = map[string]DialFunc{"x1": r.dial("second")}
			}
			e, err := Open(cfg, out)
			if err != nil {
				b.Fatal(err)
			}
			defer e.Close()
			if err = e.UpdateNetwork("wifi", true); err != nil {
				b.Fatal(err)
			}
			q1, q2 := dcQuery(1, "a.test", 1), dcQuery(2, "b.test", 1)
			if mode == "primary" {
				q2 = q1
			}
			if mode == "named" {
				q1 = q2
			}
			ctx := context.Background()
			for _, q := range [][]byte{q1, q2} {
				if _, err = e.ExchangeDNS(ctx, q); err != nil {
					b.Fatal(err)
				}
			}
			pre := e.DNSCounters()
			b.ReportAllocs()
			for b.Loop() {
				if _, err = e.ExchangeDNS(ctx, q1); err != nil {
					b.Fatal(err)
				}
				q1, q2 = q2, q1
			}
			post := e.DNSCounters()
			if post.Upstream != pre.Upstream || int(post.Cached-pre.Cached) != b.N {
				b.Fatal("warm cache invariant")
			}
		})
	}
}
