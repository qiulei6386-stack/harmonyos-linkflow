package policy

import (
	"math/rand/v2"
	"net/netip"
	"slices"
	"strings"
	"testing"
)

// A deliberately linear oracle for valid, normalized input. No production
// index helpers, rank caches, or DNS lookups participate in the reference.
func referenceRoute(rules []Rule, name string, addr netip.Addr, network string, port uint16) Action {
	addr = addr.Unmap()
	for _, r := range rules {
		if r.Network != "" && r.Network != network || len(r.Ports) > 0 && !slices.Contains(r.Ports, port) {
			continue
		}
		match := len(r.Domains)+len(r.Suffixes)+len(r.CIDRs) == 0 || slices.Contains(r.Domains, name)
		for _, s := range r.Suffixes {
			match = match || name == s || strings.HasSuffix(name, "."+s)
		}
		for _, s := range r.CIDRs {
			match = match || netip.MustParsePrefix(s).Contains(addr)
		}
		if match {
			return r.Action
		}
	}
	return Block
}

func TestRoutingIndexMatrix(t *testing.T) {
	// Fictional names deliberately share addresses. An IP-only lookup must not
	// inherit any domain from a preceding request on a shared CDN.
	names := []string{"", "local.test", "www.local.test", "auth.local.test", "notlocal.test", "media.test",
		"video.media.test", "other.test", "local.test.invalid", "deep.video.media.test"}
	ips := []string{"", "192.0.2.5", "192.0.2.250", "198.51.100.10", "203.0.113.1", "::ffff:192.0.2.5",
		"2001:db8::c", "2001:db8:42::c", "2001:db8:abcd::1", "fd00::1"}
	rules := []Rule{
		{Domains: []string{"auth.local.test", "media.test"}, Action: Proxy},
		{Suffixes: []string{"local.test"}, Action: Direct},
		{Suffixes: []string{"media.test"}, Ports: []uint16{443, 8443}, Action: Proxy},
		{Domains: []string{"other.test"}, CIDRs: []string{"192.0.2.0/24", "2001:db8::/32"}, Action: Direct},
		{CIDRs: []string{"2001:db8:42::/48", "192.0.2.0/25"}, Action: Proxy},
		{CIDRs: []string{"fd00::/8"}, Action: Direct},
		{Network: "udp", Ports: []uint16{53, 443}, Action: Block},
		{Network: "tcp", Ports: []uint16{80, 443}, Action: Proxy},
	}
	rng := rand.New(rand.NewPCG(721, 19))
	n := 0
	for run := 0; run < 100; run++ {
		rng.Shuffle(len(rules), func(i, j int) { rules[i], rules[j] = rules[j], rules[i] })
		table := mustCompile(t, Block, rules...)
		for _, name := range names {
			for _, ip := range ips {
				var addr netip.Addr
				if ip != "" {
					addr = netip.MustParseAddr(ip)
				}
				for _, network := range []string{"tcp", "udp"} {
					for _, port := range []uint16{53, 80, 443, 8443, 34567} {
						want := referenceRoute(rules, name, addr, network, port)
						if name == "" && ip == "" {
							want = Block
						}
						got := table.Decide(name, addr, network, port)
						if got != want {
							t.Fatalf("order %d name=%q ip=%s %s/%d: got %s want %s", run, name, addr, network, port, got, want)
						}
						n++
					}
				}
			}
		}
	}
	if n != 100000 {
		t.Fatal(n)
	}
	t.Logf("%d indexed decisions matched the linear reference", n)
}

// Four or more distinct masks per family select the compact disjoint
// index. Overlap must still honour rule order, even after a sort by IP.
func TestDisjointRangesAndPriority(t *testing.T) {
	rules := []Rule{
		{Domains: []string{"override.test"}, Action: Proxy, Outbound: "other"},
		{CIDRs: []string{"198.51.100.252/30", "2001:db8:4::/80"}, Action: Proxy, Network: "tcp", Ports: []uint16{443}, Outbound: "tls"},
		{CIDRs: []string{"192.0.2.0/24", "2001:db8:1::/48"}, Action: Direct},
		{CIDRs: []string{"198.51.100.128/26", "2001:db8:3::/64"}, Action: Direct},
		{CIDRs: []string{"198.51.100.0/25", "2001:db8:2::/56"}, Action: Proxy},
	}
	for _, overlap := range []bool{false, true} {
		if overlap {
			rules = append(rules, Rule{CIDRs: []string{"192.0.2.1/32", "2001:db8:1::1/128"}, Action: Proxy},
				Rule{CIDRs: []string{"198.51.100.252/30", "2001:db8:4::/80"}, Action: Direct})
		}
		tab := mustCompile(t, Block, rules...)
		if (len(tab.ranges) != 0) == overlap {
			t.Fatal("wrong prefix index")
		}
		for _, literal := range []string{"192.0.1.255", "192.0.2.0", "192.0.2.1", "192.0.2.255", "192.0.3.0", "198.51.100.127", "198.51.100.128", "198.51.100.191", "198.51.100.192", "198.51.100.251", "198.51.100.252", "198.51.100.255", "198.51.101.0", "::ffff:198.51.100.253", "::", "2001:db8:1::1", "2001:db8:1:ffff:ffff:ffff:ffff:ffff", "2001:db8:2::", "2001:db8:2:100::", "2001:db8:3::", "2001:db8:4::", "2001:db8:4::ffff:ffff:ffff", "2001:db8:4:0:1::"} {
			ip := netip.MustParseAddr(literal)
			for _, name := range []string{"", "override.test"} {
				for _, net := range []string{"tcp", "udp"} {
					for _, port := range []uint16{80, 443} {
						got, fallback := tab.DecideRoute(name, ip, net, port)
						want := referenceRoute(rules, name, ip, net, port)
						out := ""
						if name != "" {
							out = "other"
						} else if want == Proxy && (netip.MustParsePrefix("198.51.100.252/30").Contains(ip.Unmap()) || netip.MustParsePrefix("2001:db8:4::/80").Contains(ip)) {
							out = "tls"
						}
						if got.Action != want || got.Outbound != out || fallback != (want == Block) {
							t.Fatalf("overlap=%v %s %v %s/%d: got %+v fallback=%v, want %v %q", overlap, name, ip, net, port, got, fallback, want, out)
						}
					}
				}
			}
		}
	}
}
