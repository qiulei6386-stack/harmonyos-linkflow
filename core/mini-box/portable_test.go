package minibox_test

import (
	"bytes"
	"context"
	"errors"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

func portableEngine(t *testing.T, config box.Config, out box.Outbounds) *box.Engine {
	t.Helper()
	e, err := box.Open(config, out)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := e.Close(); err != nil {
			t.Error(err)
		}
	})
	return e
}

// The query is for api.test with RD, AD and CD all set by the client.
func portableQuery(qtype byte) []byte {
	return []byte{0x8a, 0x57, 1, 0x30, 0, 1, 0, 0, 0, 0, 0, 0, 3, 'a', 'p', 'i', 4, 't', 'e', 's', 't', 0, 0, qtype, 0, 1}
}

func TestPortableIPv4Only(t *testing.T) {
	var calls atomic.Int32
	dial := func(context.Context, string, string) (net.Conn, error) {
		calls.Add(1)
		return nil, box.ErrOutbound
	}
	c := box.Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53"), IPv4Only: true}
	out := box.Outbounds{Direct: dial, Proxy: dial}
	e := portableEngine(t, c, out)
	ctx := context.Background()
	want := portableQuery(28)
	// NOERROR/NODATA must echo the original ID, name and type. Never claim AD.
	want[2], want[3] = 0x81, 0x90
	for _, edns := range []bool{false, true} {
		query := portableQuery(28)
		if edns {
			query[11] = 1
			query = append(query, 0, 0, 41, 4, 208, 0, 0, 0x80, 0, 0, 0)
		}
		original := bytes.Clone(query)
		got, err := e.ExchangeDNS(ctx, query)
		if err != nil || !bytes.Equal(got, want) || !bytes.Equal(query, original) {
			t.Fatalf("EDNS=%t, reply %x, err %v", edns, got, err)
		}
	}
	if got, err := e.ExchangeDNS(ctx, portableQuery(28)[:18]); err == nil || got != nil {
		t.Fatal("accepted incomplete AAAA query")
	}
	if calls.Load() != 0 || e.Stats().Opened != 0 {
		t.Fatal("local AAAA response opened a resolver connection")
	}
	if _, err := e.ExchangeDNS(ctx, portableQuery(1)); err == nil || calls.Load() != 1 {
		t.Fatal("A record did not reach configured resolver")
	}
	c.IPv4Only = false
	dual := portableEngine(t, c, out)
	if _, err := dual.ExchangeDNS(ctx, portableQuery(28)); err == nil || calls.Load() != 2 {
		t.Fatal("dual-stack AAAA query was suppressed")
	}
}

func TestPortableDNSNoFallback(t *testing.T) {
	for _, tc := range []struct {
		name          string
		action        policy.Action
		missing, tls  bool
		direct, proxy int32
	}{
		{"proxy-failure", policy.Proxy, false, false, 0, 1},
		{"tls-failure", policy.Proxy, false, true, 0, 1},
		{"direct-failure", policy.Direct, false, false, 1, 0},
		{"proxy-unconfigured", policy.Proxy, true, false, 0, 0},
		{"direct-unconfigured", policy.Direct, true, false, 0, 0},
		{"blocked", policy.Block, false, false, 0, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := box.Config{
				Default: policy.Direct, Rules: []policy.Rule{{Action: tc.action, Domains: []string{"api.test"}}},
				DirectDNS: netip.MustParseAddrPort("192.0.2.1:53"), ProxyDNS: netip.MustParseAddrPort("198.51.100.2:853"), ProxyDNSTLS: tc.tls,
			}
			if tc.missing {
				if tc.action == policy.Proxy {
					c.ProxyDNS = netip.AddrPort{}
				} else {
					c.DirectDNS = netip.AddrPort{}
				}
			}
			var direct, proxy atomic.Int32
			e := portableEngine(t, c, box.Outbounds{
				Direct: func(_ context.Context, network, addr string) (net.Conn, error) {
					direct.Add(1)
					if network != "udp" || addr != "192.0.2.1:53" {
						t.Errorf("unexpected direct route %s %s", network, addr)
					}
					return nil, box.ErrOutbound
				},
				Proxy: func(_ context.Context, network, addr string) (net.Conn, error) {
					proxy.Add(1)
					if network != "tcp" || addr != "198.51.100.2:853" {
						t.Errorf("unexpected proxy route %s %s", network, addr)
					}
					if tc.tls {
						local, peer := net.Pipe()
						peer.Close()
						return local, nil
					}
					return nil, box.ErrOutbound
				},
			})
			got, err := e.ExchangeDNS(context.Background(), portableQuery(1))
			if err == nil || got != nil || direct.Load() != tc.direct || proxy.Load() != tc.proxy {
				t.Fatalf("direct %d, proxy %d, err %v", direct.Load(), proxy.Load(), err)
			}
			if s := e.Stats(); s.Active != 0 || s.Pending != 0 {
				t.Fatalf("resolver socket retained: %+v", s)
			}
		})
	}
}

func TestPortableNetworkEvents(t *testing.T) {
	var calls atomic.Int32
	dial := func(context.Context, string, string) (net.Conn, error) {
		calls.Add(1)
		a, b := net.Pipe()
		b.Close()
		return a, nil
	}
	e := portableEngine(t, box.Config{Default: policy.Proxy, IPv4Only: true, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53")}, box.Outbounds{Proxy: dial, Direct: dial})
	ctx := context.Background()
	notify := func(token string, online bool) {
		t.Helper()
		if err := e.UpdateNetwork(token, online); err != nil {
			t.Fatal(err)
		}
	}
	notify("same", true)
	conn, err := e.DialContext(ctx, "tcp", "api.test:443")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	before := e.Stats()
	for range 100 {
		notify("same", true)
	}
	if e.Stats() != before || before.Active != 1 {
		t.Fatal("duplicate notification changed the active flow")
	}
	notify("same", false)
	offline := e.Stats()
	for range 100 {
		notify("same", false)
	}
	for _, network := range []string{"tcp", "udp"} {
		if _, err := e.DialContext(ctx, network, "api.test:443"); !errors.Is(err, box.ErrOffline) {
			t.Fatalf("offline %s: %v", network, err)
		}
	}
	for _, typ := range []byte{1, 28} {
		if reply, err := e.ExchangeDNS(ctx, portableQuery(typ)); reply != nil || !errors.Is(err, box.ErrOffline) {
			t.Fatalf("offline query %d: %v", typ, err)
		}
	}
	if e.Stats() != offline || offline.Active != 0 || offline.Pending != 0 || offline.Generation != before.Generation+1 {
		t.Fatalf("offline stats %+v", e.Stats())
	}
	for range 100 {
		notify("next", true)
	}
	if s := e.Stats(); !s.Online || s.Generation != offline.Generation+1 || s.Active != 0 || s.Pending != 0 || calls.Load() != 1 {
		t.Fatalf("unexpected dial or state after restore: %+v, calls %d", s, calls.Load())
	}
}
