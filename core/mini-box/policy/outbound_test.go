package policy

import (
	"net/netip"
	"slices"
	"testing"
)

// A proxy rule may name another exit; every other decision is what it was.
func TestRoutesCarryTheirExit(t *testing.T) {
	rules := []Rule{
		{Action: Direct, Domains: []string{"bank.example.test"}},
		{Action: Proxy, Suffixes: []string{"google.com"}},
		{Action: Proxy, Outbound: "proxy-x1", Suffixes: []string{"youtube.com"}, CIDRs: []string{"198.51.100.0/24"}},
		{Action: Proxy, Outbound: "proxy-x1", Domains: []string{"bank.example.test"}},
		{Action: Proxy, Outbound: "proxy-x2", Suffixes: []string{"openai.com"}},
		{Action: Direct, Suffixes: []string{"bilibili.com"}},
	}
	table, err := Compile(rules, Direct)
	if err != nil {
		t.Fatal(err)
	}
	if got := table.Outbounds(); !slices.Equal(got, []string{"proxy-x1", "proxy-x2"}) {
		t.Fatalf("exits %v", got)
	}
	cases := []struct {
		host string
		ip   string
		want Route
		fb   bool
	}{
		{"www.google.com", "", Route{Action: Proxy}, false},
		{"m.youtube.com", "", Route{Action: Proxy, Outbound: "proxy-x1"}, false},
		{"", "198.51.100.9", Route{Action: Proxy, Outbound: "proxy-x1"}, false},
		{"chatgpt.openai.com", "", Route{Action: Proxy, Outbound: "proxy-x2"}, false},
		// The first matching rule decides: the direct exception wins over the later exit rule.
		{"bank.example.test", "", Route{Action: Direct}, false},
		{"www.bilibili.com", "", Route{Action: Direct}, false},
		{"unlisted.example.test", "", Route{Action: Direct}, true},
	}
	for _, c := range cases {
		var ip netip.Addr
		if c.ip != "" {
			ip = netip.MustParseAddr(c.ip)
		}
		got, fb := table.DecideRoute(c.host, ip, "tcp", 443)
		if got != c.want || fb != c.fb {
			t.Fatalf("%s %s: %+v %v", c.host, c.ip, got, fb)
		}
		if action := table.Decide(c.host, ip, "tcp", 443); action != c.want.Action {
			t.Fatalf("Decide %s: %s", c.host, action)
		}
	}
	if got, _ := table.DecideRoute("", netip.Addr{}, "tcp", 443); got != (Route{Action: Block}) {
		t.Fatalf("malformed: %+v", got)
	}

	for _, bad := range []Rule{
		{Action: Direct, Outbound: "proxy-x1", Domains: []string{"a.example.test"}},
		{Action: Block, Outbound: "proxy-x1", Domains: []string{"a.example.test"}},
		{Action: Proxy, Outbound: "Proxy-X1", Domains: []string{"a.example.test"}},
		{Action: Proxy, Outbound: "proxy", Domains: []string{"a.example.test"}},
		{Action: Proxy, Outbound: "1x", Domains: []string{"a.example.test"}},
		{Action: Proxy, Outbound: "x_1", Domains: []string{"a.example.test"}},
		{Action: Proxy, Outbound: "x123456789012345678901234567890123", Domains: []string{"a.example.test"}},
	} {
		if _, err := Compile([]Rule{bad}, Proxy); err == nil {
			t.Fatalf("accepted %+v", bad)
		}
	}
	plain, err := Compile([]Rule{{Action: Proxy, Suffixes: []string{"google.com"}}}, Proxy)
	if err != nil || len(plain.Outbounds()) != 0 {
		t.Fatal("a table without exits names none")
	}
}
