package policy

import (
	"net/netip"
	"testing"
)

// DecideFallback decides exactly as Decide and also tells whether only the fallback decided: DNS re-asks a
// domestic answer only for a name no rule lists.
func TestDecideFallbackTellsListedNamesFromTheFallback(t *testing.T) {
	table, err := Compile([]Rule{
		{Action: Proxy, Domains: []string{"chatgpt.com"}},
		{Action: Direct, Suffixes: []string{"bilibili.com"}},
		{Action: Direct, CIDRs: []string{"114.0.0.0/8"}},
		{Action: Block, Network: "udp", Ports: []uint16{853}},
	}, Proxy)
	if err != nil {
		t.Fatal(err)
	}
	none := netip.Addr{}
	for _, c := range []struct {
		host     string
		ip       netip.Addr
		network  string
		port     uint16
		want     Action
		fallback bool
	}{
		{"chatgpt.com", none, "udp", 53, Proxy, false},
		{"www.bilibili.com", none, "udp", 53, Direct, false},
		{"unlisted.example", none, "udp", 53, Proxy, true},
		{"", netip.MustParseAddr("114.114.114.114"), "tcp", 443, Direct, false},
		{"", netip.MustParseAddr("203.0.113.9"), "tcp", 443, Proxy, true},
		{"unlisted.example", none, "udp", 853, Block, false}, // a transport-only rule applies to every name
		{"bad name", none, "udp", 53, Block, false},
		{"unlisted.example", none, "icmp", 53, Block, false},
	} {
		got, fallback := table.DecideFallback(c.host, c.ip, c.network, c.port)
		if got != c.want || fallback != c.fallback {
			t.Fatalf("%q %v %s/%d: got %s fallback=%v, want %s fallback=%v", c.host, c.ip, c.network, c.port, got, fallback, c.want, c.fallback)
		}
		if decided := table.Decide(c.host, c.ip, c.network, c.port); decided != got {
			t.Fatalf("%q: Decide %s differs from DecideFallback %s", c.host, decided, got)
		}
	}
	var missing *Table
	if got, fallback := missing.DecideFallback("unlisted.example", none, "udp", 53); got != Block || fallback {
		t.Fatalf("missing table: %s %v", got, fallback)
	}
}
