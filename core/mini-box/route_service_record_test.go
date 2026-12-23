package minibox_test

import (
	"context"
	"net/netip"
	"testing"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// A browser can connect to an address from the record of the service (HTTPS) before the address records arrive. The
// answer said which service that is, like an address record does. With only the front's name in the request, or none, a
// chosen service left directly: when only chosen services use the VPN, and from any address on the domestic list.
func TestAddressFromAServiceRecordKeepsItsRoute(t *testing.T) {
	ctx := context.Background()
	for _, fallback := range []policy.Action{policy.Direct, policy.Proxy} {
		for _, c := range []struct {
			label, name, dst string
			ipv4Only         bool
			want             outcome
		}{
			{"a service on a domestic address", "chatgpt.com", "203.0.113.99:443", true, outcome{"proxy", box.OriginDNS}},
			{"a service on a domestic IPv6 address", "rr1.googlevideo.com", "[2001:db8:cc00::77]:443", false, outcome{"proxy", box.OriginDNS}},
			{"a domestic site", "www.bilibili.com", "203.0.113.20:443", true, outcome{"direct", box.OriginAddress}},
		} {
			for _, kind := range []uint16{1, 28, 65} {
				if (kind == 1) != netip.MustParseAddrPort(c.dst).Addr().Is4() && kind != 65 {
					continue // the other family's record says nothing about this address
				}
				for name, front := range map[string]string{"no name": "", "the front's name": "cloudflare-ech.com"} {
					w := &routeWire{}
					var decisions []box.Decision
					e := portableEngine(t, box.Config{
						Default: fallback, Rules: smartRules(), DirectDNS: routeDirectDNS, ProxyDNS: routeProxyDNS, IPv4Only: c.ipv4Only,
						Observe: func(d box.Decision) { decisions = append(decisions, d) },
					}, box.Outbounds{Direct: w.outbound("direct"), Proxy: w.outbound("proxy")})
					if _, err := e.ExchangeDNS(ctx, dnsQuery(c.name, kind)); err != nil {
						t.Fatal(err)
					}
					conn, err := e.DialOuter(ctx, "tcp", netip.MustParseAddrPort(c.dst), front)
					if err != nil {
						t.Fatal(err)
					}
					_ = conn.Close()
					dials := w.snapshot()
					if got := (outcome{dials[len(dials)-1].outbound, decisions[len(decisions)-1].Origin}); got != c.want {
						t.Errorf("fallback %s, %s by record type %d, %s: %+v, want %+v", fallback, c.label, kind, name, got, c.want)
					}
				}
			}
		}
	}
}

// A site no rule lists is asked for through the node, and an HTTPS record with domestic addresses may come back. It must
// not take those addresses onto the proxy: the site's own address records, asked for again directly, do not either.
func TestServiceRecordOfADomesticSiteKeepsItDirect(t *testing.T) {
	const name, address = "unlisted.example", "203.0.113.40"
	routeZone[name] = []netip.Addr{netip.MustParseAddr(address)}
	defer delete(routeZone, name)
	for _, kinds := range [][]uint16{{65}, {65, 65}, {65, 1}, {1, 65}} {
		w := &routeWire{}
		e := portableEngine(t, box.Config{Default: policy.Proxy, Rules: smartRules(), DirectDNS: routeDirectDNS, ProxyDNS: routeProxyDNS, RequeryDomesticAnswers: true},
			box.Outbounds{Direct: w.outbound("direct"), Proxy: w.outbound("proxy")})
		for _, kind := range kinds {
			if _, err := e.ExchangeDNS(context.Background(), dnsQuery(name, kind)); err != nil {
				t.Fatal(err)
			}
		}
		conn, err := e.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort(address+":443"), "")
		if err != nil {
			t.Fatal(err)
		}
		_ = conn.Close()
		dials := w.snapshot()
		if got := dials[len(dials)-1].outbound; got != "direct" {
			t.Errorf("after records %v: %s", kinds, got)
		}
	}
}
