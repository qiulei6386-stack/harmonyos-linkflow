package minibox_test

import (
	"context"
	"errors"
	"net/netip"
	"sync"
	"testing"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// Two services on one shared address, each on its own exit (exits_test.go: www.google.com through the primary
// node A, rr1.googlevideo.com and www.youtube.com through proxy-x1, node B). A flow that names its service is
// decided by that name for the whole connection. One that names nothing (a UDP flow always: QUIC is not
// decrypted) follows the last answer for the address, through a proxy exit and never direct, exactly as before;
// when another exit's answer also held the address it is marked Shared and counted, nothing more. Counts carry
// no address or name. Synthetic names and addresses; in-memory pipes only.

func sharedEngine(t *testing.T, addr netip.Addr) (*minibox.Engine, *exitsRecorder, func() []minibox.Decision) {
	t.Helper()
	r := newExitsRecorder()
	for _, name := range repeatNames {
		r.answers[name] = addr
	}
	var mu sync.Mutex
	var decisions []minibox.Decision
	e := exitsEngine(t, r, func(d minibox.Decision) {
		mu.Lock()
		decisions = append(decisions, d)
		mu.Unlock()
	})
	return e, r, func() []minibox.Decision {
		mu.Lock()
		defer mu.Unlock()
		return append([]minibox.Decision(nil), decisions...)
	}
}

func resolveAs(t *testing.T, e *minibox.Engine, id uint16, who byte) {
	t.Helper()
	if _, err := e.ExchangeDNS(context.Background(), exitsQuery(id, repeatNames[who])); err != nil {
		t.Fatal(err)
	}
}

// dialThrough dials one flow and returns the exit it left through ("" when none or more than one).
func dialThrough(t *testing.T, e *minibox.Engine, r *exitsRecorder, network string, dst netip.AddrPort, name string) string {
	t.Helper()
	before := map[string]int{"A": len(r.seen("A")), "B": len(r.seen("B")), "direct": len(r.seen("direct"))}
	c, err := e.DialFlow(context.Background(), network, dst, name)
	if err != nil {
		t.Fatalf("%s %s %q: %v", network, dst, name, err)
	}
	_ = c.Close()
	used := ""
	for exit, n := range before {
		if len(r.seen(exit)) == n+1 {
			if used != "" {
				return ""
			}
			used = exit
		}
	}
	return used
}

func TestSharedAddressIsMarkedNotGuessed(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.74:443")
	for _, network := range []string{"tcp", "udp"} {
		e, r, decisions := sharedEngine(t, dest.Addr())
		resolveAs(t, e, 1, 'A')
		if got := dialThrough(t, e, r, network, dest, ""); got != "A" {
			t.Fatalf("%s: one service alone left through %q", network, got)
		}
		// Another service's answer for the address: the last answer decides, the flow is marked.
		resolveAs(t, e, 2, 'B')
		if got := dialThrough(t, e, r, network, dest, ""); got != "B" {
			t.Fatalf("%s: after B left through %q", network, got)
		}
		// A again, from the cache: back to A (the order AB A as before), still marked.
		resolveAs(t, e, 3, 'A')
		if got := dialThrough(t, e, r, network, dest, ""); got != "A" {
			t.Fatalf("%s: after A again left through %q", network, got)
		}
		ds := decisions()
		if len(ds) != 3 || ds[0].Shared || !ds[1].Shared || !ds[2].Shared {
			t.Fatalf("%s: decisions %+v", network, ds)
		}
		for _, d := range ds {
			if d.Action != policy.Proxy || d.Name != "" {
				t.Fatalf("%s: an address-only flow was not kept on a proxy: %+v", network, d)
			}
		}
		if c := e.RouteCounters(); c.AddressOnly != 3 || c.Shared != 2 || c.Named != 0 {
			t.Fatalf("%s: counters %+v", network, c)
		}
		// A flow that names its service keeps its own exit, and is not counted as shared.
		if got := dialThrough(t, e, r, network, dest, "www.youtube.com"); got != "B" {
			t.Fatalf("%s: a named B flow left through %q", network, got)
		}
		if got := dialThrough(t, e, r, network, dest, "www.google.com"); got != "A" {
			t.Fatalf("%s: a named A flow left through %q", network, got)
		}
		if c := e.RouteCounters(); c.Named != 2 || c.Shared != 2 {
			t.Fatalf("%s: named flows were counted as shared: %+v", network, c)
		}
	}
}

func TestConcurrentSharedResolutionsMarkBothTransports(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.75:443")
	for round := 0; round < 20; round++ {
		e, r, decisions := sharedEngine(t, dest.Addr())
		var wg sync.WaitGroup
		for i, who := range []byte{'A', 'B'} {
			wg.Add(1)
			go func(id uint16, name string) {
				defer wg.Done()
				if _, err := e.ExchangeDNS(context.Background(), exitsQuery(id, name)); err != nil {
					t.Error(err)
				}
			}(uint16(i+1), repeatNames[who])
		}
		wg.Wait()
		tcp, udp := dialThrough(t, e, r, "tcp", dest, ""), dialThrough(t, e, r, "udp", dest, "")
		if (tcp != "A" && tcp != "B") || tcp != udp {
			t.Fatalf("round %d: tcp %q, udp %q", round, tcp, udp)
		}
		ds := decisions()
		if len(ds) != 2 || !ds[0].Shared || !ds[1].Shared {
			t.Fatalf("round %d: the two services' answers were not seen as sharing the address: %+v", round, ds)
		}
	}
}

func TestAnOpenFlowKeepsItsExit(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.76:443")
	e, r, _ := sharedEngine(t, dest.Addr())
	resolveAs(t, e, 1, 'B')
	before := len(r.seen("B"))
	open, err := e.DialFlow(context.Background(), "tcp", dest, "")
	if err != nil {
		t.Fatal(err)
	}
	defer open.Close()
	if len(r.seen("B")) != before+1 {
		t.Fatalf("the open flow did not leave through B: %v", r.seen("B")[before:])
	}
	// Another service's answer moves the next flow, never the one already open.
	resolveAs(t, e, 2, 'A')
	if got := dialThrough(t, e, r, "tcp", dest, ""); got != "A" {
		t.Fatalf("a new flow left through %q", got)
	}
	if _, err := open.Write([]byte("still here")); err != nil {
		t.Fatalf("the open flow was rewritten or closed: %v", err)
	}
	if len(r.seen("B")) != before+1 {
		t.Fatalf("B was dialed again: %v", r.seen("B")[before:])
	}
}

func TestSharedMarksEndWithTheirNetwork(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.77:443")
	e, r, decisions := sharedEngine(t, dest.Addr())
	resolveAs(t, e, 1, 'A')
	resolveAs(t, e, 2, 'B')
	if got := dialThrough(t, e, r, "udp", dest, ""); got != "B" {
		t.Fatalf("left through %q", got)
	}
	if err := e.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	// The address memory outlives the change (it only keeps flows on a proxy); the shared mark does not.
	if got := dialThrough(t, e, r, "udp", dest, ""); got != "B" {
		t.Fatalf("after the change left through %q", got)
	}
	ds := decisions()
	if len(ds) != 2 || !ds[0].Shared || ds[1].Shared {
		t.Fatalf("decisions %+v", ds)
	}
	counted := e.RouteCounters()
	if err := e.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := e.DialFlow(context.Background(), "tcp", dest, ""); !errors.Is(err, minibox.ErrClosed) {
		t.Fatalf("closed: %v", err)
	}
	if got := e.RouteCounters(); got != counted {
		t.Fatalf("a refused flow was counted: %+v -> %+v", counted, got)
	}
}
