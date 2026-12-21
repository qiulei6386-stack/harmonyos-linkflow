package minibox_test

import (
	"context"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"

	box "linkflow.local/mini-box"
	host "linkflow.local/mini-box/platform"
	"linkflow.local/mini-box/policy"
)

// Exercise the real Go engine, not the native host APIs. Every link is in-memory.
func TestPortableHostIdleAndHandover(t *testing.T) {
	for _, kind := range []host.Kind{host.IPhone, host.IPad, host.AndroidPhone, host.AndroidTablet, host.Mac, host.Windows, host.HarmonyOS} {
		t.Run(string(kind), func(t *testing.T) {
			p, err := host.Lookup(kind)
			if err != nil {
				t.Fatal(err)
			}
			var attempts atomic.Int32
			e := portableEngine(t, box.Config{Default: policy.Proxy}, box.Outbounds{Proxy: func(context.Context, string, string) (net.Conn, error) {
				attempts.Add(1)
				conn, peer := net.Pipe()
				t.Cleanup(func() { peer.Close() })
				return conn, nil
			}})
			spec := host.TunnelSpec{MTU: 1400, Addresses: []netip.Prefix{netip.MustParsePrefix("10.88.0.2/24")}, Routes: []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0")}, DNS: []netip.Addr{netip.MustParseAddr("192.0.2.53")}}
			h, err := host.Start(p, spec, host.Options{Protector: host.ProtectorFunc(func(string, uintptr) error { return nil })}, e)
			if err != nil {
				t.Fatal(err)
			}
			defer h.Close()
			wifi := host.NetworkEvent{Kind: host.NetAvailable, ID: "synthetic-a", Default: true, Medium: host.WiFi}
			if err := h.Network(wifi); err != nil {
				t.Fatal(err)
			}
			conn, err := e.DialContext(context.Background(), "tcp", "192.0.2.9:443")
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			before := e.Stats()
			for range 1000 {
				h.Power(host.ScreenOff)
				h.UI(host.UIRecreated)
				h.UI(host.SplitScreen)
				if err := h.Network(wifi); err != nil {
					t.Fatal(err)
				}
				if err := h.Network(host.NetworkEvent{Kind: host.NetChanged, ID: "synthetic-tun", Default: true, Medium: host.VirtualLink}); err != nil {
					t.Fatal(err)
				}
				h.Power(host.ScreenOn)
			}
			if after := e.Stats(); after != before || after.Active != 1 || attempts.Load() != 1 {
				t.Fatalf("idle churn: %+v", after)
			}
			next := wifi
			next.ID = "synthetic-b"
			if err := h.Network(next); err != nil {
				t.Fatal(err)
			}
			wifi.Kind = host.NetLost
			if err := h.Network(wifi); err != nil {
				t.Fatal(err)
			}
			if s := e.Stats(); s.Active != 0 || !s.Online || s.Generation != before.Generation+1 || attempts.Load() != 1 {
				t.Fatalf("handover: %+v", s)
			}
			if err := h.Network(host.NetworkEvent{Kind: host.NetUnavailable}); err != nil {
				t.Fatal(err)
			}
			if _, err = e.DialContext(context.Background(), "udp", "192.0.2.9:443"); err != box.ErrOffline || attempts.Load() != 1 {
				t.Fatal("unexpected offline attempt")
			}
			if err := h.Network(next); err != nil {
				t.Fatal(err)
			}
			if attempts.Load() != 1 {
				t.Fatal("speculative redial")
			}
			restored, err := e.DialContext(context.Background(), "tcp", "192.0.2.9:443")
			if err != nil {
				t.Fatal(err)
			}
			restored.Close()
			if attempts.Load() != 2 || e.Stats().Active != 0 {
				t.Fatal("resumed on-demand flow not reclaimed")
			}
		})
	}
}
