package minibox_test

import (
	"context"
	"net/netip"
	"testing"
)

// Purely local. Reuse this module's in-memory DNS responder and exit recorder.
// The last query is served from cache. An address-only dial should use the last
// requested service's exit, just as it does on a fresh lookup.
func TestExitCacheOrder(t *testing.T) {
	for _, order := range []string{"ABA", "BAB", "AAA", "BBB"} {
		for _, network := range []string{"tcp", "udp"} {
			t.Run(order+"_"+network, func(t *testing.T) {
				recorder := newExitsRecorder()
				dest := netip.MustParseAddrPort("203.0.113.71:443")
				names := map[byte]string{'A': "www.google.com", 'B': "rr1.googlevideo.com"}
				for _, name := range names {
					recorder.answers[name] = dest.Addr()
				}
				e := exitsEngine(t, recorder, nil)
				for i := range len(order) {
					if _, err := e.ExchangeDNS(context.Background(), exitsQuery(uint16(1+i), names[order[i]])); err != nil {
						t.Fatal(err)
					}
				}
				if e.DNSCounters().Cached < 1 {
					t.Fatal("expected cache hit")
				}
				wanted := string(order[2])
				before := len(recorder.seen(wanted))
				c, err := e.DialFlow(context.Background(), network, dest, "")
				if err != nil {
					t.Fatal(err)
				}
				_ = c.Close()
				if len(recorder.seen(wanted)) != before+1 {
					t.Errorf("last selected %s, dial used the other exit; cache hits %d", wanted, e.DNSCounters().Cached)
				}
			})
		}
	}
}
