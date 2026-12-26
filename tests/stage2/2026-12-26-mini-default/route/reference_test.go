package minibox

import (
	"context"
	"linkflow.local/mini-box/policy"
	"maps"
	"net"
	"net/netip"
	"testing"
)

// Compare classification against a map-only reference, before any binding.
// Use tagged exits and service hints as well as ordinary address records.
func TestRouteClassifyAgainstMap(t *testing.T) {
	domain := policy.Rule{Action: policy.Direct, Domains: []string{"front.example"}}
	grouped := [][]policy.Rule{
		nil, {domain}, {domain, {Action: policy.Direct, CIDRs: []string{"10.0.0.0/8"}}},
		{domain, {Action: policy.Direct, CIDRs: []string{"203.0.113.0/24"}}},
		{domain, {Action: policy.Direct, Ports: []uint16{8443}}},
		{domain, {Action: policy.Block, CIDRs: []string{"203.0.113.0/24"}}},
		{domain, {Action: policy.Proxy, CIDRs: []string{"203.0.113.0/24"}}},
		{domain, {Action: policy.Proxy, Domains: []string{"a.test"}, Outbound: "other"}},
		{domain, {Action: policy.Proxy, Domains: []string{"a.test"}, Outbound: "other"}, {Action: policy.Direct, CIDRs: []string{"203.0.113.0/24"}}},
	}
	checks := 0
	for _, rules := range grouped {
		for _, def := range []policy.Action{policy.Proxy, policy.Direct, policy.Block} {
			for _, v4 := range []bool{false, true} {
				e := newTest(t, Config{Default: def, Rules: rules, IPv4Only: v4}, Outbounds{Extra: map[string]DialFunc{"other": func(context.Context, string, string) (net.Conn, error) { panic("unexpected dial") }}})
				for _, exit := range []string{"", "other"} {
					if exit != "" && !e.namedExits {
						continue
					}
					for _, addr := range []string{"192.0.2.80", "203.0.113.9", "10.0.0.2", "127.0.0.1", "::ffff:192.0.2.80", "2001:db8::1", "fe80::1", "::1"} {
						ip := netip.MustParseAddr(addr)
						kind := uint16(1)
						if ip.Is6() {
							kind = 28
						}
						rec := routeRecord(kind, 0, ip.AsSlice())
						hint := routeRecord(65, 80, []byte{0, 1, 0, 0, 4, 0, 4, 203, 0, 113, 9})
						for _, msg := range [][]byte{routeReply(0, rec), routeReply(0, rec, routeRecord(kind, 3600, ip.AsSlice())), routeReply(0, hint, rec), routeReply(3, rec), routeReply(0, rec[:len(rec)-1])} {
							want := answerAddrs(msg)
							marks := map[netip.Addr]extraAddress{}
							for a, ttl := range want {
								if !e.trackDNS || v4 && a.Is6() {
									delete(want, a)
									continue
								}
								if !e.filterAddresses {
									continue
								}
								if !a.IsPrivate() && a.IsGlobalUnicast() {
									route, fallback := e.table.DecideRoute("", a, "tcp", 443)
									primary := e.namedExits && fallback && route.Action == policy.Proxy
									if route.Action == policy.Direct || primary && exit != "" {
										continue
									}
									if primary || e.guardOuter {
										marks[a] = extraAddress{primaryAnswer{a, ttl}, primary}
									}
								}
								delete(want, a)
							}
							got := map[netip.Addr]uint32{}
							extra := e.keptAddresses(msg, e.trackDNS, exit, got, nil)
							if !maps.Equal(got, want) || len(extra) != len(marks) {
								t.Fatal("guard mismatch", checks)
							}
							for _, item := range extra {
								if marks[item.addr] != item {
									t.Fatal("mark mismatch", checks)
								}
								delete(marks, item.addr)
							}
							checks++
						}
					}
				}
			}
		}
	}
	t.Log("agreement cases", checks)
}
