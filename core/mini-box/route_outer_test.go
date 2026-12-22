package minibox_test

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"testing"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// A ClientHello with encrypted_client_hello shows a name that is nearly always the real one and can be a public
// name standing for a hidden one. It moves a request by the rules, but never takes one off the proxy that this
// engine's DNS answers put there, and it gets the same exit over QUIC as over a stream.
func TestNameThatMayStandForAnother(t *testing.T) {
	proxy, direct := outcome{"proxy", box.OriginRequest}, outcome{"direct", box.OriginRequest}
	byAddress := func(route string) outcome { return outcome{route, box.OriginAddress} }
	kept := outcome{"proxy", box.OriginDNS}
	type wants struct{ designated, overseas outcome }
	both := func(o outcome) wants { return wants{o, o} }
	cases := []struct {
		label, dst, name string
		fresh            wants // the browser resolved the name on its own
		known            wants // this engine did
	}{
		{"a service on a domestic-listed edge", "203.0.113.10:443", "www.google.com", both(proxy), both(proxy)},
		{"a service on a shared address", "203.0.113.99:443", "chatgpt.com", both(proxy), both(proxy)},
		{"a domestic site", "203.0.113.20:443", "www.bilibili.com", both(direct), both(direct)},
		{"a domestic site on a foreign CDN", "192.0.2.60:443", "www.taobao.com", both(direct), both(direct)},
		{"the user's exception inside a service", "192.0.2.81:443", "translate.google.com", both(direct), both(direct)},
		// Is it the domestic site, or is it hiding the service this address was resolved for?
		{"a domestic site on a service's address", "203.0.113.99:443", "static.bilibili.com", both(direct), both(kept)},
		{"a public name on a service's address", "203.0.113.99:443", "cloudflare-ech.com", both(byAddress("direct")), both(kept)},
		{"a public name on a foreign address", "192.0.2.99:443", "cloudflare-ech.com",
			wants{byAddress("direct"), byAddress("proxy")}, wants{byAddress("direct"), byAddress("proxy")}},
		{"a local server", "192.168.1.20:443", "printer.example", both(byAddress("direct")), both(byAddress("direct"))},
	}
	ctx := context.Background()
	for _, fallback := range []policy.Action{policy.Direct, policy.Proxy} {
		for _, asked := range []bool{false, true} {
			w := &routeWire{}
			var decisions []box.Decision
			e := smartEngine(t, w, fallback, &decisions)
			if asked {
				for name := range routeZone {
					if name == "late.openai.com" {
						continue
					}
					if _, err := e.ExchangeDNS(ctx, dnsQuery(name, 1)); err != nil {
						t.Fatalf("%s: %v", name, err)
					}
				}
			}
			check := func(label, network, dst string, want outcome, dial func(context.Context, string, netip.AddrPort, string) (net.Conn, error), name string) {
				t.Helper()
				before, decided := len(w.snapshot()), len(decisions)
				conn, err := dial(ctx, network, netip.MustParseAddrPort(dst), name)
				got := "failed"
				if dials := w.snapshot(); err == nil && len(dials) == before+1 && dials[before].address == dst {
					got = dials[before].outbound
					conn.Close()
				} else if errors.Is(err, box.ErrBlocked) && len(dials) == before {
					got = "refused"
				}
				if len(decisions) != decided+1 {
					t.Fatalf("%s: %d decisions", label, len(decisions)-decided)
				}
				d := decisions[decided]
				if got != want.route || d.Origin != want.origin || (d.Name != "") != (want.origin == box.OriginRequest) || d.Refused != (got == "refused") {
					t.Errorf("fallback %s, DNS seen %v, %s over %s: %s by %s %+v, want %+v", fallback, asked, label, network, got, d.Origin, d, want)
				}
			}
			for _, c := range cases {
				want := c.fresh
				if asked {
					want = c.known
				}
				o := want.designated
				if fallback == policy.Proxy {
					o = want.overseas
				}
				check(c.label, "tcp", c.dst, o, e.DialOuter, c.name)
				check(c.label, "udp", c.dst, o, e.DialOuter, c.name)
			}
			// Without any name it is a request like any other without one: refused over QUIC where only its address
			// would send it direct, so that the client shows its name on a stream.
			nameless, quic := byAddress("direct"), byAddress("refused")
			if fallback == policy.Proxy {
				nameless, quic = byAddress("proxy"), byAddress("proxy")
			}
			check("no name", "tcp", "192.0.2.150:443", nameless, e.DialOuter, "")
			check("no name", "udp", "192.0.2.150:443", quic, e.DialOuter, "")
			// The same domestic site, its name beyond doubt.
			check("a certain name on a service's address", "udp", "203.0.113.99:443", direct, e.DialFlow, "static.bilibili.com")
			// QUIC with a certain name that no rule lists goes where its stream would go.
			check("a certain name no rule lists", "udp", "192.0.2.150:443", outcome{nameless.route, box.OriginRequest}, e.DialFlow, "unlisted.example")
		}
	}
}
