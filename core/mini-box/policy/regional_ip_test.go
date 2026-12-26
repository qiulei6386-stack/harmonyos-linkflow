package policy

import (
	"encoding/json"
	"fmt"
	"math/rand/v2"
	"net/netip"
	"os"
	"slices"
	"testing"
)

// Both wide prefixes span empty first-octet buckets. Exact starts in
// the last bucket also exercise the sentinel at and beyond 65535 entries.
func TestRangeBoundaries(t *testing.T) {
	prefixes := []string{
		"16.0.0.0/4", "32.128.0.0/9", "33.0.0.0/12", "255.255.255.255/32",
		"2000::/3", "4000::/16", "4100::/32", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff/128",
	}
	for n := 0; len(prefixes) < 65536; n++ {
		prefixes = append(prefixes, fmt.Sprintf("100.%d.%d.0/24", n>>8, n&255))
	}
	for _, size := range []int{511, 512, 65535, 65536} {
		tab := mustCompile(t, Proxy,
			Rule{Action: Block, Network: "udp", Ports: []uint16{53}},
			Rule{Action: Proxy, Outbound: "backup", Domains: []string{"cdn.test"}},
			Rule{Action: Direct, CIDRs: prefixes[:size]},
		)
		if len(tab.ranges) != size {
			t.Fatalf("expected %d disjoint prefixes", size)
		}
		for _, literal := range []string{
			"0.0.0.0", "15.255.255.255", "16.0.0.0", "::ffff:22.1.1.1", "31.255.255.255",
			"32.0.0.0", "32.128.0.0", "100.2.1.1", "255.255.255.254", "255.255.255.255",
			"::", "1fff:ffff::", "2000::", "3001::1", "3fff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
			"4000::", "4001::", "ffff::1", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
		} {
			ip := netip.MustParseAddr(literal)
			hit := slices.ContainsFunc(tab.ranges, func(r prefixRule) bool { return r.prefix.Contains(ip.Unmap()) })
			want := Route{Action: Proxy}
			if hit {
				want.Action = Direct
			}
			if got, fb := tab.DecideRoute("", ip, "tcp", 443); got != want || fb != !hit {
				t.Fatalf("%d %v: got %+v fallback=%v hit=%v", size, ip, got, fb, hit)
			}
			if got, fb := tab.DecideRoute("cdn.test", ip, "tcp", 443); got != (Route{Action: Proxy, Outbound: "backup"}) || fb {
				t.Fatalf("%d %v: named exit lost", size, ip)
			}
			if got, fb := tab.DecideRoute("cdn.test", ip, "udp", 53); got.Action != Block || fb {
				t.Fatalf("%d %v: block lost", size, ip)
			}
		}
	}
}

// Leave the standalone Go module usable outside the application tree.
func regionalPack(b testing.TB) (*Table, []string) {
	path := "../../../app/entry/src/main/resources/rawfile/rules/cn_ip.json"
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		b.Skip("application CIDR pack not present")
	}
	if err != nil {
		b.Fatal(err)
	}
	var doc struct {
		Rules []struct {
			Pack []string `json:"ip_cidr"`
		}
	}
	if err := json.Unmarshal(data, &doc); err != nil {
		b.Fatal(err)
	}
	var packs []string
	for _, r := range doc.Rules {
		packs = append(packs, r.Pack...)
	}
	tab := mustCompile(b, Proxy,
		Rule{Action: Block, Domains: []string{"deny.example"}},
		Rule{Action: Proxy, Outbound: "chosen", Suffixes: []string{"proxy.test"}},
		Rule{Action: Direct, CIDRs: packs},
	)
	if len(tab.ranges) != len(packs) {
		b.Fatal(len(tab.ranges), len(packs))
	}
	return tab, packs
}

// Compare with full-table predecessor lookup across pack boundaries,
// IPv4-mapped addresses, and a deterministic random sample.
func TestRegionalDifferential(t *testing.T) {
	tab, c := regionalPack(t)

	gen := rand.New(rand.NewPCG(912, 183))
	seen := 0
	check := func(ip netip.Addr) {
		if !ip.IsValid() {
			return
		}
		a := ip.Unmap()
		i, exact := slices.BinarySearchFunc(tab.ranges, a, func(r prefixRule, a netip.Addr) int {
			return r.prefix.Addr().Compare(a)
		})
		if !exact {
			i--
		}
		hit := i >= 0 && tab.ranges[i].prefix.Contains(a)
		for _, name := range []string{"", "cdn.site.test", "deny.example", "cdn.proxy.test"} {
			got, fb := tab.DecideRoute(name, ip, "tcp", 443)
			want := Route{Action: Proxy}
			fallback := false
			switch name {
			case "deny.example":
				want.Action = Block
			case "cdn.proxy.test":
				want.Outbound = "chosen"
			default:
				if hit {
					want.Action = Direct
				} else {
					fallback = true
				}
			}
			if got != want || fb != fallback {
				t.Fatalf("%v %s got %+v %v want %+v %v", ip, name, got, fb, want, fallback)
			}
			seen++
		}
	}
	for _, s := range c {
		prefix := netip.MustParsePrefix(s)
		start := prefix.Addr()
		end := start.As16()
		for n := 128 - start.BitLen() + prefix.Bits(); n < 128; n++ {
			end[n/8] |= 1 << (7 - n%8)
		}
		last := netip.AddrFrom16(end).Unmap()
		for _, ip := range []netip.Addr{start.Prev(), start, start.Next(), last, last.Next()} {
			check(ip)
			if ip.Is4() {
				check(netip.AddrFrom16(ip.As16()))
			}
		}
	}
	for i := 0; i < 100000; i++ {
		check(netip.AddrFrom4([4]byte{byte(gen.Uint32()), byte(gen.Uint32()), byte(gen.Uint32()), byte(gen.Uint32())}))
		check(netip.AddrFrom16([16]byte{byte(gen.Uint32()), byte(gen.Uint32()), byte(gen.Uint32()), byte(gen.Uint32())}))
	}
	t.Logf("%d route, fallback and outbound decisions checked", seen)
}

func BenchmarkRegionalIP(b *testing.B) {
	tab, c := regionalPack(b)
	gen := rand.New(rand.NewPCG(4, 91))
	v4, v6 := []netip.Addr{}, []netip.Addr{}
	for _, s := range c {
		prefix := netip.MustParsePrefix(s)
		a := prefix.Addr()
		if prefix.Contains(a.Next()) {
			a = a.Next()
		}
		if a.Is4() {
			v4 = append(v4, a)
		} else {
			v6 = append(v6, a)
		}
	}
	if len(v4) == 0 || len(v6) == 0 {
		b.Fatal("need both IP families")
	}
	for _, tc := range []string{"v4hit", "v4mixed", "v6hit", "v6mixed", "host"} {
		pool := make([]netip.Addr, 4096)
		name := ""
		if tc == "host" {
			name = "cdn.service.test"
		}
		for i := range pool {
			if tc[:2] == "v6" {
				pool[i] = v6[gen.IntN(len(v6))]
			} else {
				pool[i] = v4[gen.IntN(len(v4))]
			}
			if i%2 == 1 {
				switch tc {
				case "v4mixed", "host":
					pool[i] = netip.AddrFrom4([4]byte{byte(gen.Uint32()), 44, 55, 66})
				case "v6mixed":
					pool[i] = netip.AddrFrom16([16]byte{0x24, byte(gen.Uint32()), byte(gen.Uint32()), 44, 55, 66})
				}
			}
		}
		b.Run(tc, func(b *testing.B) {
			b.ReportAllocs()
			var i int
			for b.Loop() {
				tab.DecideRoute(name, pool[i&4095], "tcp", 443)
				i++
			}
		})
	}
}
