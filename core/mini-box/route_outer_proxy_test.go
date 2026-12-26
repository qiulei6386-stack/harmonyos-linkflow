package minibox_test

import (
	"context"
	"net/netip"
	"testing"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// A name explicitly listed for direct use should not take an ECH flow
// direct when the engine has returned the same address for a proxied
// service, even when the address itself already defaults to proxy.
func TestOuterNameOnProxyAddress(t *testing.T) {
	ctx := context.Background()
	const front = "static.bilibili.com"
	dst := netip.MustParseAddrPort("192.0.2.80:443")
	for _, mode := range []string{"smart", "exception"} {
		t.Run(mode, func(t *testing.T) {
			w := &routeWire{}
			rules := smartRules()
			if mode == "exception" {
				rules = []policy.Rule{{Action: policy.Direct, Domains: []string{front}}}
			}
			e := portableEngine(t, box.Config{Default: policy.Proxy, Rules: rules, DirectDNS: routeDirectDNS, ProxyDNS: routeProxyDNS},
				box.Outbounds{Direct: w.outbound("direct"), Proxy: w.outbound("proxy")})
			check := func(network string, outer bool, want string) {
				t.Helper()
				dial := e.DialFlow
				if outer {
					dial = e.DialOuter
				}
				start := len(w.snapshot())
				conn, err := dial(ctx, network, dst, front)
				if err != nil {
					t.Fatal(err)
				}
				conn.Close()
				dials := w.snapshot()[start:]
				if len(dials) != 1 || dials[0].outbound != want {
					t.Errorf("%s outer=%t got %+v; want %s", network, outer, dials, want)
				}
			}
			check("tcp", true, "direct")
			if _, err := e.ExchangeDNS(ctx, dnsQuery("rr1.googlevideo.com", 1)); err != nil {
				t.Fatal(err)
			}
			for _, n := range []string{"tcp", "udp"} {
				check(n, true, "proxy")
				check(n, false, "direct")
			}
		})
	}
}
