package minibox

import (
	"context"
	"net/netip"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// Identical inputs before and after the fix. No DNS or network calls.
func BenchmarkOuterGuard(b *testing.B) {
	for _, mode := range []string{"global", "exception", "smart", "pressure", "ech", "plain"} {
		b.Run(mode, func(b *testing.B) {
			cfg := Config{Default: policy.Proxy}
			if mode != "global" {
				cfg.Rules = []policy.Rule{{Action: policy.Direct, Suffixes: []string{"example"}}}
			}
			if mode != "exception" && mode != "global" {
				cfg.Rules = append(cfg.Rules, policy.Rule{Action: policy.Direct, CIDRs: []string{"203.0.113.0/24"}})
			}
			e, err := Open(cfg, Outbounds{})
			if err != nil {
				b.Fatal(err)
			}
			defer e.Close()
			ip := netip.MustParseAddr("192.0.2.80")
			answer := routeReply(0, routeRecord(1, 600, ip.AsSlice()))
			bind := func() {
				if _, err := e.settleExit(context.Background(), answer, nil, 1, e.trackDNS, ""); err != nil {
					b.Fatal(err)
				}
			}
			bind()
			if mode == "pressure" {
				for i := range 4096 {
					answer[len(answer)-2] = byte(i >> 8)
					answer[len(answer)-1] = byte(i)
					bind()
				}
			}
			b.ReportAllocs()
			b.ResetTimer()
			switch mode {
			case "plain", "ech":
				for range b.N {
					e.namedRoute("front.example", ip, "tcp", 443, mode == "ech")
				}
			case "pressure":
				for i := range b.N {
					answer[len(answer)-2] = byte(i >> 8)
					answer[len(answer)-1] = byte(i)
					bind()
				}
			default:
				for range b.N {
					bind()
				}
			}
		})
	}
}

func BenchmarkOuterSettlement(b *testing.B) {
	cfg := outerConfig()
	cfg.Rules = append(cfg.Rules, policy.Rule{Action: policy.Direct, CIDRs: []string{"203.0.113.0/24"}})
	a := routeRecord(1, 600, []byte{192, 0, 2, 1})
	d := routeRecord(1, 600, []byte{203, 0, 113, 9})
	for _, tc := range []struct {
		name   string
		reply  []byte
		cached bool
	}{
		{"cached", routeReply(0, a), true},
		{"mandatory", routeReply(0, d), false},
		{"mixed", routeReply(0, a, d, routeRecord(1, 600, []byte{192, 0, 2, 2}), routeRecord(1, 600, []byte{203, 0, 113, 10})), false},
	} {
		b.Run(tc.name, func(b *testing.B) {
			e, err := Open(cfg, Outbounds{})
			if err != nil {
				b.Fatal(err)
			}
			defer e.Close()
			query := testQuery()
			start := time.Now()
			hit := cachedAnswer{reply: tc.reply, stored: start, expires: start.Add(time.Minute), keep: true}
			b.ReportAllocs()
			for b.Loop() {
				if tc.cached {
					if _, live, err := e.settleCached(context.Background(), query, hit, 1, time.Now); !live || err != nil {
						b.Fatal(live, err)
					}
				} else if _, err := e.settleExit(context.Background(), tc.reply, nil, 1, true, ""); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
