package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// No real DNS or endpoint is used. The resolver echoes the question and
// supplies the specified records over an in-memory TCP stream.
type guardDials struct {
	resolver, direct, proxy atomic.Int64
}

func guardedEngine(t *testing.T, cfg Config, records ...[]byte) (*Engine, *guardDials) {
	t.Helper()
	var d guardDials
	cfg.ProxyDNS = netip.MustParseAddrPort("192.0.2.53:53")
	return newTest(t, cfg, Outbounds{
		Direct: func(context.Context, string, string) (net.Conn, error) {
			d.direct.Add(1)
			return nil, ErrOffline
		},
		Proxy: func(_ context.Context, network, target string) (net.Conn, error) {
			if target != cfg.ProxyDNS.String() || network != "tcp" {
				d.proxy.Add(1)
				return nil, ErrOutbound
			}
			d.resolver.Add(1)
			a, b := net.Pipe()
			go func() {
				defer b.Close()
				var hdr [2]byte
				if _, err := io.ReadFull(b, hdr[:]); err != nil {
					return
				}
				q := make([]byte, binary.BigEndian.Uint16(hdr[:]))
				if _, err := io.ReadFull(b, q); err != nil || len(q) < 12 {
					return
				}
				q[2] |= 0x80
				binary.BigEndian.PutUint16(q[6:], uint16(len(records)))
				for _, r := range records {
					q = append(q, r...)
				}
				binary.BigEndian.PutUint16(hdr[:], uint16(len(q)))
				_, _ = b.Write(append(hdr[:], q...))
			}()
			return a, nil
		},
	}), &d
}

func guardConfig() Config {
	return Config{Default: policy.Direct, BlockUnnamedDirectQUIC: true,
		Rules: []policy.Rule{{Suffixes: []string{"test"}, Action: policy.Proxy}}}
}

func TestRouteGuardEntryParity(t *testing.T) {
	ctx := context.Background()
	e, d := guardedEngine(t, guardConfig(), routeRecord(1, 900, []byte{203, 0, 113, 99}))
	if _, err := e.ExchangeDNS(ctx, testQuery()); err != nil {
		t.Fatal(err)
	}
	for _, dst := range []string{"203.0.113.99:443", "[::ffff:203.0.113.99]:443"} {
		for _, network := range []string{"tcp", "udp"} {
			if _, err := e.DialFlow(ctx, network, netip.MustParseAddrPort(dst), ""); !errors.Is(err, ErrOutbound) {
				t.Errorf("flow %s %s: %v", dst, network, err)
			}
			if _, err := e.DialContext(ctx, network, dst); !errors.Is(err, ErrOutbound) {
				t.Errorf("literal %s %s: %v", dst, network, err)
			}
		}
	}
	if _, err := e.DialContext(ctx, "udp", "192.0.2.42:443"); !errors.Is(err, ErrBlocked) {
		t.Error("unnamed QUIC diverged")
	}
	if d.direct.Load() != 0 || d.proxy.Load() != 8 {
		t.Errorf("direct=%d proxy=%d", d.direct.Load(), d.proxy.Load())
	}
	// Explicit domestic name on the shared address still goes direct.
	before := d.direct.Load()
	_, _ = e.DialFlow(ctx, "tcp", netip.MustParseAddrPort("203.0.113.99:443"), "local.example")
	if d.direct.Load() != before+1 {
		t.Error("named direct preference changed")
	}
}

func TestRouteGuardHandover(t *testing.T) {
	var e *Engine
	c := guardConfig()
	c.Observe = func(Decision) { _ = e.UpdateNetwork("replacement", true) }
	var d *guardDials
	e, d = guardedEngine(t, c)
	addr := netip.MustParseAddrPort("203.0.113.99:443")
	if _, err := e.DialFlow(context.Background(), "tcp", addr, "a.test"); !errors.Is(err, ErrChanged) || d.proxy.Load() != 0 || d.direct.Load() != 0 {
		t.Errorf("stale decision dialed on replacement network: err=%v calls=%d", err, d.proxy.Load())
	}
	if _, err := e.DialFlow(context.Background(), "tcp", addr, "a.test"); !errors.Is(err, ErrOutbound) || d.proxy.Load() != 1 {
		t.Error("fresh request did not dial exactly once")
	}
}

func TestRouteGuardTTL(t *testing.T) {
	now := time.Unix(1800000000, 0)
	short, long := netip.MustParseAddr("192.0.2.1"), netip.MustParseAddr("2001:db8::2")
	var r addrRoutes
	r.learn(routeReply(0, routeRecord(1, 30, short.AsSlice()), routeRecord(28, 2700, long.AsSlice())), now)
	if r.proxied(short, now.Add(11*time.Minute)) {
		t.Error("short address extended")
	}
	if !r.proxied(long, now.Add(11*time.Minute)) {
		t.Error("short IPv4 TTL prematurely retired an IPv6 route")
	}
	if r.proxied(long, now.Add(45*time.Minute)) {
		t.Error("long address retained after expiry")
	}
}

func fillGuard(r *addrRoutes, n int, expiry time.Time) {
	r.until = make(map[netip.Addr]time.Time, n)
	for i := range n {
		r.until[netip.AddrFrom4([4]byte{198, 18, byte(i >> 8), byte(i)})] = expiry
	}
}

func TestRouteGuardCapacity(t *testing.T) {
	ctx := context.Background()
	a, b := netip.MustParseAddr("203.0.113.7"), netip.MustParseAddr("203.0.113.8")
	e, d := guardedEngine(t, guardConfig(), routeRecord(1, 1200, a.AsSlice()), routeRecord(1, 600, b.AsSlice()))
	fillGuard(&e.routes, maxProxiedAddrs-1, time.Now().Add(time.Hour))
	p, err := e.ExchangeDNS(ctx, testQuery())
	if err == nil || p != nil {
		_, _ = e.DialFlow(ctx, "tcp", netip.AddrPortFrom(b, 443), "")
		t.Errorf("partial mapping returned: reply=%d direct attempts=%d", len(p), d.direct.Load())
	}
	if len(e.routes.until) != maxProxiedAddrs-1 || e.routes.proxied(a, time.Now()) {
		t.Error("partial mapping modified the cache")
	}
	if d.resolver.Load() != 1 || d.direct.Load() != 0 {
		t.Error("unexpected fallback")
	}
}

func TestRouteGuardSkipGlobal(t *testing.T) {
	localOnly := []policy.Rule{
		{Action: policy.Direct, CIDRs: []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16",
			"224.0.0.0/4", "0.0.0.0/32", "fc00::/7", "fe80::/10", "ff00::/8", "::1/128", "::/128"}},
		{Action: policy.Direct, Suffixes: []string{"lan", "local", "home.arpa"}},
	}
	for _, rules := range [][]policy.Rule{nil, {{Action: policy.Direct, Suffixes: []string{"domestic.example"}}}, localOnly} {
		e, _ := guardedEngine(t, Config{Default: policy.Proxy, Rules: rules}, routeRecord(1, 900, []byte{203, 0, 113, 9}))
		if _, err := e.ExchangeDNS(context.Background(), testQuery()); err != nil {
			t.Fatal(err)
		}
		if len(e.routes.until) != 0 {
			t.Error("unneeded address history with no IP direct route")
		}
	}
}

func BenchmarkRouteFull(b *testing.B) {
	var r addrRoutes
	now := time.Unix(1800000000, 0)
	fillGuard(&r, maxProxiedAddrs, now.Add(time.Hour))
	answer := routeReply(0, routeRecord(1, 600, []byte{203, 0, 113, 7}))
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		r.learn(answer, now)
	}
}
