package minibox

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

const outerFront = "front.example"

func outerConfig() Config {
	return Config{Default: policy.Proxy, Rules: []policy.Rule{{Action: policy.Direct, Domains: []string{outerFront}}}}
}

func TestOuterGuardLifecycle(t *testing.T) {
	ctx := context.Background()
	cfg := outerConfig()
	cfg.Addresses = new(Addresses)
	dst := netip.MustParseAddrPort("192.0.2.80:443")
	e, d := guardedEngine(t, cfg, routeRecord(1, 60, dst.Addr().AsSlice()))
	for range 2 {
		if _, err := e.ExchangeDNS(ctx, testQuery()); err != nil {
			t.Fatal(err)
		}
	}
	if d.resolver.Load() != 1 || e.DNSCounters().Cached != 1 {
		t.Fatal("duplicate lookup")
	}
	e.ResetDNS()
	if err := e.UpdateNetwork("next", true); err != nil {
		t.Fatal(err)
	}
	if _, err := e.DialOuter(ctx, "tcp", dst, outerFront); !errors.Is(err, ErrOutbound) || d.proxy.Load() != 1 || d.direct.Load() != 0 {
		t.Fatal("protection lost on handover")
	}
	if err := e.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := e.DialOuter(ctx, "tcp", dst, outerFront); !errors.Is(err, ErrClosed) {
		t.Fatal("closed engine dialed")
	}
	if _, err := e.ExchangeDNS(ctx, testQuery()); !errors.Is(err, ErrClosed) {
		t.Fatal("closed engine resolved")
	}
	for _, inherited := range []bool{true, false} {
		if !inherited {
			cfg.Addresses = nil
		}
		next, dials := guardedEngine(t, cfg)
		_, _ = next.DialOuter(ctx, "udp", dst, outerFront)
		if (dials.proxy.Load() == 1) != inherited || dials.direct.Load()+dials.proxy.Load() != 1 {
			t.Fatalf("address ownership: inherited=%v", inherited)
		}
	}
}

func TestOuterGuardExpiry(t *testing.T) {
	now := time.Unix(1800000000, 0)
	ip := netip.MustParseAddr("2001:db8::1")
	cfg := outerConfig()
	cfg.Rules[0].Ports = []uint16{443}
	e := newTest(t, cfg, Outbounds{})
	hit := cachedAnswer{reply: routeReply(0, routeRecord(28, 60, ip.AsSlice())), stored: now, expires: now.Add(time.Minute), keep: true}
	for _, age := range []time.Duration{0, 45 * time.Second} {
		if _, live, err := e.settleCached(context.Background(), testQuery(), hit, 1, func() time.Time { return now.Add(age) }); err != nil || !live {
			t.Fatal(err)
		}
	}
	end := now.Add(minProxiedTTL)
	if len(e.routes.until) != 0 || !e.routes.outerProxied(ip, end.Add(-1)) || e.routes.outerProxied(ip, end) {
		t.Fatal("wrong table or cache hit extended expiry")
	}
	e.ResetDNS()
	if _, _, err := e.settleCached(context.Background(), testQuery(), hit, 1, func() time.Time { return now }); !errors.Is(err, ErrChanged) || len(e.routes.outer.until) != 0 {
		t.Fatal("stale cache repopulated the history")
	}
}

func TestOuterGuardBound(t *testing.T) {
	var r addrRoutes
	now := time.Unix(1800000000, 0)
	end := now.Add(time.Hour)
	addr := func(i int) netip.Addr { return netip.AddrFrom4([4]byte{198, 18, byte(i >> 8), byte(i)}) }
	for i := range 2 * maxOuterAddrs {
		r.outer.keep(addr(i), end, now)
		if i < maxOuterAddrs && r.outer.spill != nil {
			t.Fatal("allocated spill before pressure")
		}
	}
	if len(r.outer.until) != maxOuterAddrs || r.outer.spill == nil || len(r.until) != 0 {
		t.Fatal("history bound or mandatory guard changed")
	}
	for i := range 2 * maxOuterAddrs {
		if !r.outerProxied(addr(i), end.Add(-1)) {
			t.Fatal("displaced lifetime lost")
		}
	}
	for i := range 2 * maxOuterAddrs {
		if r.outerProxied(addr(i), end) {
			t.Fatal("expired address retained")
		}
	}
	if r.outer.spill != nil || len(r.outer.until) != 0 {
		t.Fatal("expired history not released")
	}
}

func TestOuterGuardDoesNotAllocateForGlobalOrLocal(t *testing.T) {
	for _, tc := range []struct {
		cfg  Config
		addr [4]byte
	}{
		{Config{Default: policy.Proxy}, [4]byte{192, 0, 2, 1}},
		{outerConfig(), [4]byte{10, 0, 0, 1}},
	} {
		e, _ := guardedEngine(t, tc.cfg, routeRecord(1, 60, tc.addr[:]))
		if _, err := e.ExchangeDNS(context.Background(), testQuery()); err != nil {
			t.Fatal(err)
		}
		if e.routes.outer.until != nil || e.routes.outer.spill != nil {
			t.Fatal("needless address history")
		}
	}
}

func TestOuterGuardConcurrent(t *testing.T) {
	e := newTest(t, outerConfig(), Outbounds{})
	ip := netip.MustParseAddr("192.0.2.80")
	reply := routeReply(0, routeRecord(1, 60, ip.AsSlice()))
	bind := func() {
		if _, err := e.settleExit(context.Background(), reply, nil, 1, true, ""); err != nil {
			t.Error(err)
		}
	}
	bind()
	var wg sync.WaitGroup
	for range 64 {
		wg.Add(2)
		go func() { defer wg.Done(); bind() }()
		go func() {
			defer wg.Done()
			if _, ok := e.namedRoute(outerFront, ip, "tcp", 443, true); ok {
				t.Error("guard lost")
			}
		}()
	}
	wg.Wait()
}

// An ECH hint does not displace a named exit, an explicit IP disposition
// or a block. A clear direct name remains subject to ordered name rules.
func TestOuterGuardIPPrecedence(t *testing.T) {
	ctx := context.Background()
	dst := netip.MustParseAddrPort("192.0.2.80:443")
	for _, tc := range []struct {
		expected policy.Action
		explicit policy.Action
		exit     string
	}{{policy.Proxy, "", "backup"}, {policy.Block, policy.Block, ""}, {policy.Proxy, policy.Proxy, ""}} {
		cfg := outerConfig()
		var decision Decision
		cfg.Observe = func(d Decision) { decision = d }
		cfg.Rules = append(cfg.Rules, policy.Rule{Domains: []string{"a.test"}, Action: policy.Proxy, Outbound: "backup"})
		if tc.explicit != "" {
			cfg.Rules = append(cfg.Rules, policy.Rule{Action: tc.explicit, CIDRs: []string{"192.0.2.0/24"}})
		}
		e := newTest(t, cfg, Outbounds{Extra: map[string]DialFunc{"backup": func(context.Context, string, string) (net.Conn, error) { return nil, ErrOutbound }}})
		if _, err := e.settleExit(ctx, routeReply(0, routeRecord(1, 60, dst.Addr().AsSlice())), nil, 1, true, "backup"); err != nil {
			t.Fatal(err)
		}
		_, _ = e.DialOuter(ctx, "tcp", dst, outerFront)
		if decision.Action != tc.expected || decision.Outbound != tc.exit {
			t.Errorf("explicit=%s, got %+v", tc.explicit, decision)
		}
		_, _ = e.DialFlow(ctx, "tcp", dst, outerFront)
		if decision.Action != policy.Direct {
			t.Error("clear name lost priority")
		}
	}
}

// A single A or AAAA and two identical records take different decoding
// paths. Both must protect the same addresses until exactly the same time.
func TestOuterGuardSingleAndRepeated(t *testing.T) {
	for _, tc := range []struct {
		ip                      string
		only4, mandatory, outer bool
	}{
		{"192.0.2.80", false, false, true},
		{"2001:db8::1", false, false, true},
		{"2001:db8::1", true, false, false},
		{"::ffff:192.0.2.80", true, false, true},
		{"203.0.113.9", false, true, true},
		{"10.0.0.1", false, false, false},
	} {
		ip := netip.MustParseAddr(tc.ip)
		kind := uint16(1)
		if ip.Is6() {
			kind = 28
		}
		record := routeRecord(kind, 990, ip.AsSlice())
		for _, reply := range [][]byte{routeReply(0, record), routeReply(0, record, routeRecord(kind, 60, ip.AsSlice()))} {
			cfg := outerConfig()
			cfg.IPv4Only = tc.only4
			cfg.Rules = append(cfg.Rules, policy.Rule{Action: policy.Direct, CIDRs: []string{"203.0.113.0/24"}})
			e := newTest(t, cfg, Outbounds{})
			start := time.Unix(1800000000, 0)
			hit := cachedAnswer{reply: reply, stored: start, expires: start.Add(time.Minute), keep: true}
			if _, ok, err := e.settleCached(context.Background(), testQuery(), hit, 1, func() time.Time { return start.Add(10 * time.Second) }); !ok || err != nil {
				t.Fatal(ok, err)
			}
			end := start.Add(990 * time.Second)
			a := ip.Unmap()
			if e.routes.proxied(a, end.Add(-1)) != tc.mandatory ||
				e.routes.outerProxied(a, end.Add(-1)) != tc.outer || e.routes.outerProxied(a, end) {
				t.Errorf("addr=%s only4=%v records=%d: wrong guard or expiry", ip, tc.only4, reply[7])
			}
		}
	}
}
