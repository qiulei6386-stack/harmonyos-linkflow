package minibox_test

import (
	"net/netip"
	"testing"

	minibox "linkflow.local/mini-box"
)

// An engine that takes the place of another gets what that one learned of its addresses. A request that names nothing goes
// on through the exit its address was given out for; without that it went where the address alone belongs, here directly.
func TestTheNextEngineKnowsTheAddresses(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.74:443")
	for _, who := range []byte{'A', 'B'} {
		for _, network := range []string{"tcp", "udp"} {
			r := newExitsRecorder()
			for _, name := range repeatNames {
				r.answers[name] = dest.Addr()
			}
			addresses := new(minibox.Addresses)
			first := exitsEngineAfter(t, r, nil, addresses)
			resolveAs(t, first, 1, who)
			if err := first.Close(); err != nil {
				t.Fatal(err)
			}
			if got := dialThrough(t, exitsEngineAfter(t, r, nil, addresses), r, network, dest, ""); got != string(who) {
				t.Errorf("%c %s: left through %q after a restart", who, network, got)
			}
			if got := dialThrough(t, exitsEngine(t, r, nil), r, network, dest, ""); got != "direct" {
				t.Errorf("%c %s: left through %q without the memory", who, network, got)
			}
		}
	}
}

// What two exits' answers shared was seen on a network of the engine before. The next one counts its networks from the
// beginning, and must not take the old number for its own: only what it sees itself counts (Decision.Shared).
func TestTheNextEngineSeesSharedAddressesItself(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.74:443")
	for _, c := range []struct {
		what          string
		before, after string
		exit          string
		shared        bool
	}{
		{"shared before", "AB", "", "B", false},
		{"one before, the other now", "A", "B", "B", false},
		{"the other way round", "B", "A", "A", false},
		{"both now", "AB", "AB", "B", true},
	} {
		r := newExitsRecorder()
		for _, name := range repeatNames {
			r.answers[name] = dest.Addr()
		}
		addresses := new(minibox.Addresses)
		first := exitsEngineAfter(t, r, nil, addresses)
		for i := range c.before {
			resolveAs(t, first, uint16(i+1), c.before[i])
		}
		if err := first.Close(); err != nil {
			t.Fatal(err)
		}
		var last minibox.Decision
		next := exitsEngineAfter(t, r, func(d minibox.Decision) { last = d }, addresses)
		for i := range c.after {
			resolveAs(t, next, uint16(i+1), c.after[i])
		}
		if got := dialThrough(t, next, r, "tcp", dest, ""); got != c.exit || last.Shared != c.shared {
			t.Errorf("%s: left through %q, shared %t; want %q, %t", c.what, got, last.Shared, c.exit, c.shared)
		}
	}
}
