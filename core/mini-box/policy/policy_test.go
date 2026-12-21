package policy

import (
	"encoding/json"
	"fmt"
	"net/netip"
	"strings"
	"testing"
)

func mustCompile(t testing.TB, fallback Action, rules ...Rule) *Table {
	t.Helper()
	table, err := Compile(rules, fallback)
	if err != nil {
		t.Fatal(err)
	}
	return table
}

func TestOrderedRules(t *testing.T) {
	ports := []uint16{8443, 443, 443}
	table := mustCompile(t, Proxy,
		Rule{Action: Block, Network: "udp", Ports: []uint16{53}},
		Rule{Action: Direct, Domains: []string{"Api.Test."}, Suffixes: []string{".Local.Test."}, CIDRs: []string{"192.0.2.0/24", "2001:db8::/32"}, Network: "tcp", Ports: ports},
		Rule{Action: Block, Domains: []string{"api.test", "www.local.test"}, CIDRs: []string{"192.0.2.42/32"}},
		Rule{Action: Direct, Network: "udp"},
	)
	if ports[0] != 8443 {
		t.Fatal("Compile modified caller's slice")
	}
	clear(ports)
	for _, tc := range []struct {
		host, ip, network string
		port              uint16
		want              Action
	}{
		{"API.Test.", "", "tcp", 443, Direct},
		{"api.test", "", "tcp", 8443, Direct},
		{"www.api.test", "", "tcp", 443, Proxy},
		{"local.test", "", "tcp", 443, Direct},
		{"www.local.test", "", "tcp", 443, Direct},
		{"a.b.local.test.", "", "tcp", 443, Direct},
		{"notlocal.test", "", "tcp", 443, Proxy},
		{"local.test.evil", "", "tcp", 443, Proxy},
		{"api.test", "", "tcp", 80, Block},
		{"api.test", "", "udp", 443, Block},
		{"www.local.test", "", "udp", 443, Block},
		{"", "192.0.2.42", "tcp", 443, Direct},
		{"", "::ffff:192.0.2.42", "tcp", 8443, Direct},
		{"", "192.0.2.42", "tcp", 80, Block},
		{"elsewhere.test", "192.0.2.0", "tcp", 443, Direct},
		{"api.test", "192.0.3.0", "tcp", 443, Direct},
		{"elsewhere.test", "192.0.3.0", "tcp", 443, Proxy},
		{"", "2001:db8:1::1", "tcp", 443, Direct},
		{"", "2001:db9::1", "tcp", 443, Proxy},
		{"", "2001:db9::1", "udp", 53, Block},
		{"", "2001:db9::1", "udp", 65535, Direct},
	} {
		var ip netip.Addr
		if tc.ip != "" {
			ip = netip.MustParseAddr(tc.ip)
		}
		if got := table.Decide(tc.host, ip, tc.network, tc.port); got != tc.want {
			t.Errorf("%+v: got %s", tc, got)
		}
	}
}

func TestPrefixFamilies(t *testing.T) {
	table := mustCompile(t, Block,
		Rule{Action: Proxy, CIDRs: []string{"::ffff:192.0.2.0/120", "2001:db8::1/128"}},
		Rule{Action: Direct, CIDRs: []string{"::/0"}},
		Rule{Action: Block, CIDRs: []string{"0.0.0.0/0"}},
		Rule{Action: Direct, Domains: []string{"host.test"}},
	)
	for raw, want := range map[string]Action{"192.0.2.255": Proxy, "::ffff:192.0.2.1": Proxy, "192.0.3.0": Block, "2001:db8::1": Proxy, "2001:db8::2": Direct} {
		ip := netip.MustParseAddr(raw)
		if got := table.Decide("host.test", ip, "tcp", 80); got != want {
			t.Errorf("resolved %s: got %s, want %s", raw, got, want)
		}
		if got := table.Decide(raw, netip.Addr{}, "tcp", 80); got != want {
			t.Errorf("literal %s: got %s, want %s", raw, got, want)
		}
	}
}

func TestInvalidRules(t *testing.T) {
	for _, a := range []Action{"", "auto", "DIRECT"} {
		if table, err := Compile(nil, a); err == nil || table != nil {
			t.Errorf("accepted fallback %q", a)
		}
	}
	for _, r := range []Rule{
		{Action: "invalid", Network: "tcp"},
		{Action: Direct},
		{Action: Direct, Network: "quic"},
		{Action: Proxy, Ports: []uint16{443, 0}},
		{Action: Direct, Suffixes: []string{"ok.test", "..bad.test"}},
		{Action: Direct, CIDRs: []string{"192.0.2.1"}},
		{Action: Direct, CIDRs: []string{"192.0.2.1/24"}},
		{Action: Direct, CIDRs: []string{"::ffff:0:0/95"}},
		{Action: Direct, CIDRs: []string{"2001:db8::/129"}},
	} {
		if table, err := Compile([]Rule{r}, Block); err == nil || table != nil {
			t.Errorf("accepted invalid rule %+v", r)
		}
	}
	for _, s := range []string{"", ".", "x..y", "x..", "-x.org", "x-.org", "*.test", "K.test", "192.0.2.1", "a/b", "_bad.test", "a b", "host:80", strings.Repeat("x", 64), strings.Repeat("ab.", 84) + "ab"} {
		if _, err := Compile([]Rule{{Action: Direct, Domains: []string{s}}}, Block); err == nil {
			t.Errorf("accepted invalid domain %q", s)
		}
	}
}

func TestInvalidFlowBlocks(t *testing.T) {
	table := mustCompile(t, Direct)
	ip := netip.MustParseAddr("192.0.2.1")
	if table.Decide("", ip, "tcp", 80) != Direct {
		t.Fatal("explicit fallback ignored")
	}
	for i, got := range []Action{
		(*Table)(nil).Decide("", ip, "udp", 53),
		new(Table).Decide("", ip, "tcp", 80),
		table.Decide("", netip.Addr{}, "tcp", 80),
		table.Decide("", ip, "icmp", 80),
		table.Decide("", ip, "udp", 0),
		table.Decide("test..com", ip, "tcp", 80),
		table.Decide("192.0.2.2", ip, "tcp", 80),
		table.Decide("", netip.MustParseAddr("fe80::1%zone"), "udp", 53),
	} {
		if got != Block {
			t.Errorf("flow %d returned %q", i, got)
		}
	}
}

func TestJSON(t *testing.T) {
	var rule Rule
	if err := json.Unmarshal([]byte(`{"action":"proxy","domains":["x.test"],"suffixes":["y.test"],"cidrs":["192.0.2.0/24"],"network":"tcp","ports":[80]}`), &rule); err != nil {
		t.Fatal(err)
	}
	table := mustCompile(t, Block, rule)
	for _, host := range []string{"x.test", "a.y.test", "192.0.2.1"} {
		if table.Decide(host, netip.Addr{}, "tcp", 80) != Proxy {
			t.Errorf("miss for %s", host)
		}
	}
}

func largeTable(t testing.TB) *Table {
	rules := make([]Rule, 5000)
	for i := range rules {
		rules[i] = Rule{Action: Proxy, CIDRs: []string{fmt.Sprintf("10.%d.%d.0/24", i>>8, i&255)}}
	}
	return mustCompile(t, Block, rules...)
}

func TestLargeTable(t *testing.T) {
	table := largeTable(t)
	for i := 0; i <= 5000; i++ {
		ip := netip.AddrFrom4([4]byte{10, byte(i >> 8), byte(i), 42})
		want := Proxy
		if i == 5000 {
			want = Block
		}
		if got := table.Decide("", ip, "tcp", 443); got != want {
			t.Fatalf("%v: got %q, want %q", ip, got, want)
		}
	}
}

func BenchmarkDecide5000CIDRs(b *testing.B) {
	table := largeTable(b)
	for _, tc := range []struct {
		name, ip string
		want     Action
	}{
		{"last", "10.19.135.42", Proxy},
		{"miss", "10.19.136.42", Block},
	} {
		b.Run(tc.name, func(b *testing.B) {
			ip := netip.MustParseAddr(tc.ip)
			b.ReportAllocs()
			for b.Loop() {
				if table.Decide("", ip, "tcp", 443) != tc.want {
					b.Fatal("incorrect action")
				}
			}
		})
	}
}

// The mixed set has 23 IPv4 and 29 IPv6 prefix lengths. Use a single large
// rule to mirror a destination list, alongside the single-prefix rule test.
func BenchmarkDecideMixed5000CIDRs(b *testing.B) {
	prefixes := make([]string, 0, 5000)
	for n := 10; n <= 32; n++ {
		prefixes = append(prefixes, fmt.Sprintf("192.0.0.0/%d", n))
	}
	for n := 20; n <= 48; n++ {
		prefixes = append(prefixes, fmt.Sprintf("3000::/%d", n))
	}
	for len(prefixes) < 5000 {
		i := len(prefixes)
		prefixes = append(prefixes, fmt.Sprintf("10.%d.%d.0/24", i>>8, i&255), fmt.Sprintf("2001:db8:%x::/48", i))
	}
	table := mustCompile(b, Block, Rule{Action: Proxy, CIDRs: prefixes})
	for _, tc := range []struct {
		name, ip string
		want     Action
	}{
		{"v4hit", "10.19.134.1", Proxy},
		{"v4miss", "198.51.100.1", Block},
		{"v6hit", "2001:db8:1386::1", Proxy},
		{"v6miss", "2001:db8:ffff::1", Block},
	} {
		b.Run(tc.name, func(b *testing.B) {
			ip := netip.MustParseAddr(tc.ip)
			b.ReportAllocs()
			for b.Loop() {
				if table.Decide("", ip, "tcp", 443) != tc.want {
					b.Fatal("incorrect action")
				}
			}
		})
	}
}
