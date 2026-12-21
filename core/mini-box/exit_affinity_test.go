package minibox_test

import (
	"context"
	"errors"
	"net/netip"
	"testing"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// A successful lookup on B must not send a later nameless flow to the default proxy A.
// A concurrent or future rule update must not change an engine's outbound table in place.
func TestExitAffinityDefaultProxy(t *testing.T) {
	for _, tc := range []struct {
		name          string
		extra         []policy.Rule
		want          string
		down, replace bool
	}{
		{name: "default", want: "B"},
		{name: "default_down", want: "B", down: true},
		{name: "unchanged_after_map_edit", want: "B", replace: true},
		{name: "explicit_block", extra: []policy.Rule{{Action: policy.Block, CIDRs: []string{"203.0.113.0/24"}}}, want: "block"},
		{name: "explicit_proxy", extra: []policy.Rule{{Action: policy.Proxy, CIDRs: []string{"203.0.113.0/24"}}}, want: "A"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r := newExitsRecorder()
			target := netip.MustParseAddrPort("203.0.113.91:443")
			r.answers["video.example"] = target.Addr()
			r.answers["main.example"] = target.Addr()
			routes := []policy.Rule{{Action: policy.Proxy, Outbound: "proxy-x1", Domains: []string{"video.example"}}}
			extra := map[string]box.DialFunc{"proxy-x1": r.dial("B")}
			e, err := box.Open(box.Config{Default: policy.Proxy, Rules: append(routes, tc.extra...), ProxyDNS: netip.MustParseAddrPort(exitsResolver)}, box.Outbounds{Proxy: r.dial("A"), Direct: r.dial("direct"), Extra: extra})
			if err != nil {
				t.Fatal(err)
			}
			defer e.Close()
			if tc.replace {
				extra["proxy-x1"] = r.dial("C")
			}
			if _, err = e.ExchangeDNS(context.Background(), exitsQuery(1, "video.example")); err != nil {
				t.Fatal(err)
			}
			if len(r.seen("B")) != 1 {
				t.Fatal("the node map changed after Open")
			}
			if err = e.UpdateNetwork("other", true); err != nil {
				t.Fatal(err)
			}
			if tc.down {
				r.mu.Lock()
				r.down["B"] = true
				r.mu.Unlock()
			}
			for _, network := range []string{"udp", "tcp"} {
				c, err := e.DialFlow(context.Background(), network, target, "")
				if c != nil {
					_ = c.Close()
				}
				if tc.want == "block" {
					if !errors.Is(err, box.ErrBlocked) {
						t.Fatalf("address block not enforced: %v", err)
					}
					continue
				}
				if tc.down {
					if err == nil || len(r.seen("A")) != 0 || len(r.seen("direct")) != 0 {
						t.Fatal("offline secondary moved to another exit")
					}
				} else if err != nil {
					t.Fatal(err)
				}
				exitsLast(t, r, tc.want, network+" "+target.String())
			}
			if tc.want != "B" || tc.down {
				return
			}
			// A name takes priority over a learned IP. A new answer for A must also retire B's assignment.
			exitsDial(t, e, target.String(), "main.example")
			exitsLast(t, r, "A", "tcp "+target.String())
			if _, err = e.ExchangeDNS(context.Background(), exitsQuery(2, "main.example")); err != nil {
				t.Fatal(err)
			}
			exitsDial(t, e, target.String(), "")
			exitsLast(t, r, "A", "tcp "+target.String())
		})
	}
}
