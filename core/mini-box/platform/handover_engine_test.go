package platform_test

import (
	"context"
	"errors"
	"net"
	"testing"

	box "linkflow.local/mini-box"
	host "linkflow.local/mini-box/platform"
	"linkflow.local/mini-box/policy"
)

func TestDefaultLinkReorderingWithRealEngine(t *testing.T) {
	for _, kind := range host.Kinds {
		t.Run(string(kind), func(t *testing.T) {
			p, err := host.Lookup(kind)
			if err != nil {
				t.Fatal(err)
			}
			calls := 0
			e, err := box.Open(box.Config{Default: policy.Proxy}, box.Outbounds{Proxy: func(context.Context, string, string) (net.Conn, error) {
				calls++
				c, r := net.Pipe()
				t.Cleanup(func() { r.Close() })
				return c, nil
			}})
			if err != nil {
				t.Fatal(err)
			}
			s, err := host.Start(p, hostSpec(), host.Options{Protector: &guard{}}, e)
			if err != nil {
				t.Fatal(err)
			}
			defer s.Close()
			emit := func(ev host.NetworkEvent) {
				if err := s.NetworkFor(s.Generation(), ev); err != nil {
					t.Fatal(err)
				}
			}
			dial := func() (net.Conn, error) { return e.DialContext(context.Background(), "tcp", "192.0.2.9:443") }
			first := host.NetworkEvent{Kind: host.NetAvailable, Default: true, Medium: host.WiFi, ID: "a", Seq: s.Stamp()}
			emit(first)
			c, err := dial()
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			next := first
			next.ID = "b"
			next.Seq = s.Stamp()
			emit(host.NetworkEvent{Kind: host.NetLost, Medium: host.WiFi, ID: "a", Seq: s.Stamp()})
			emit(next)
			if st := e.Stats(); !st.Online || st.Active != 0 || calls != 1 {
				t.Fatalf("missing new network or unsolicited dial: %+v", st)
			}
			d, err := dial()
			if err != nil {
				t.Fatal(err)
			}
			defer d.Close()
			down := host.NetworkEvent{Kind: host.NetUnavailable, Seq: s.Stamp()}
			for range 1000 {
				emit(host.NetworkEvent{Kind: host.NetAvailable, Medium: host.VirtualLink, ID: "internal", Default: true, Seq: s.Stamp()})
			}
			emit(down)
			if _, err = dial(); !errors.Is(err, box.ErrOffline) || calls != 2 || e.Stats().Active != 0 || s.Stats().Online {
				t.Fatalf("missed loss or offline dial: %v / %d", err, calls)
			}
			emit(next)
			if s.Stats().Online {
				t.Fatal("revived network after global loss")
			}
			next.Seq = s.Stamp()
			emit(next)
			d2, err := dial()
			if err != nil {
				t.Fatal(err)
			}
			d2.Close()
			if calls != 3 || e.Stats().Active != 0 || !s.Stats().Online {
				t.Fatal("on-demand recovery")
			}
		})
	}
}
