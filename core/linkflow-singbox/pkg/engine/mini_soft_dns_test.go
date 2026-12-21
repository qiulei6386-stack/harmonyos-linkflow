//go:build singbox

package engine

import (
	"context"
	"net/netip"
	"testing"
)

func TestMiniSoftResetRefreshesDNSWithoutRetiringFlows(t *testing.T) {
	e, rec, m := routedFixture(t, "overseas_inline.json")
	m.engine = e
	m.alive.Store(true)
	ctx := context.Background()
	ask := func(want netip.Addr) {
		t.Helper()
		packet, err := e.ExchangeDNS(ctx, routedQuery("chatgpt.com"))
		if err != nil || len(packet) < 4 || string(packet[len(packet)-4:]) != string(want.AsSlice()) {
			t.Fatalf("expected refreshed answer %v, got %x, err %v, DNS counts %+v", want, packet, err, e.DNSCounters())
		}
	}
	a, b := rec.answer, netip.MustParseAddr("114.114.114.115")
	ask(a)
	ask(a)
	if rec.count() != 1 {
		t.Fatal("fixture did not exercise a cache hit")
	}
	held, err := e.DialFlow(ctx, "tcp", netip.AddrPortFrom(a, 443), "")
	if err != nil {
		t.Fatal(err)
	}
	defer held.Close()
	before := e.Stats()
	rec.mu.Lock()
	rec.answer = b
	rec.mu.Unlock()
	if iface, router, err := m.ApplyNetworkUpdate(NetworkUpdate{SoftResetOnly: true}); iface || router || err != nil {
		t.Fatalf("reset: %v %v %v", iface, router, err)
	}
	if after := e.Stats(); after.Generation != before.Generation || after.Active != 1 || rec.count() != 2 {
		t.Fatalf("soft event disrupted active flow or dialed: %+v", after)
	}
	ask(b)
	ask(b)
	if rec.count() != 3 {
		t.Fatalf("wanted exactly one new resolver connection, got %d dials", rec.count())
	}
	for _, ip := range []netip.Addr{a, b} {
		conn, err := e.DialFlow(ctx, "tcp", netip.AddrPortFrom(ip, 443), "")
		if err != nil {
			t.Fatal(err)
		}
		_ = conn.Close()
		if got := rec.last(t); got.via != "proxy" {
			t.Fatalf("lost DNS guard for %v", ip)
		}
	}
	if m.routeKept.Load() != 3 {
		t.Fatalf("expected all three nameless flows protected, got %d", m.routeKept.Load())
	}
}
