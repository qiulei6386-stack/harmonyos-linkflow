package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"net/netip"
	"testing"
)

func TestReviewRecoveryCycles(t *testing.T) {
	ctx := context.Background()
	resolver := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.MustParseAddr("198.51.100.71") }}
	e := dcEngine(t, resolver)
	const cycles = 100
	var packet uint16
	names := [2]string{"test.example.test", "video.youtube.com"}
	for i := range cycles {
		before := e.DNSCounters().Upstream
		if err := e.UpdateNetwork("", false); err != nil {
			t.Fatal(err)
		}
		for j := range 10 {
			_ = e.UpdateNetwork("", false)
			if reply, err := e.ExchangeDNS(ctx, dcQuery(uint16(j), names[j%2], 1)); !errors.Is(err, ErrOffline) || len(reply) > 0 {
				t.Fatal("offline query should be refused")
			}
		}
		if e.DNSCounters().Upstream != before {
			t.Fatal("offline work")
		}
		netid := fmt.Sprintf("network-%d", i)
		if err := e.UpdateNetwork(netid, true); err != nil {
			t.Fatal(err)
		}
		gen := e.Stats().Generation
		if e.DNSCounters().Upstream != before {
			t.Fatal("unexpected proactive query")
		}
		for j := range 20 {
			if err := e.UpdateNetwork(netid, true); err != nil {
				t.Fatal(err)
			}
			packet++
			a, err := e.ExchangeDNS(ctx, dcQuery(packet, names[j%2], 1))
			if err != nil || len(a) < 2 || binary.BigEndian.Uint16(a) != packet {
				t.Fatal("recovery query failed")
			}
		}
		s := e.Stats()
		if s.Active != 0 || s.Pending != 0 || s.Generation != gen || e.DNSCounters().Upstream != before+2 {
			t.Fatalf("cycle %d state=%+v dns=%+v", i, s, e.DNSCounters())
		}
	}
	if err := e.Close(); err != nil {
		t.Fatal(err)
	}
	if err := e.UpdateNetwork("late", true); !errors.Is(err, ErrClosed) {
		t.Fatal("closed engine reopened")
	}
	if reply, err := e.ExchangeDNS(ctx, dcQuery(123, names[0], 1)); !errors.Is(err, ErrClosed) || len(reply) > 0 {
		t.Fatal("stale response after close")
	}
	dns := e.DNSCounters()
	if dns.Upstream != 200 || dns.Cached != 1800 || resolver.count("A") != 100 || resolver.count("B") != 100 {
		t.Fatalf("unexpected counts %+v", dns)
	}
	t.Logf("cycles=100 offline_attempts=1000 upstream_offline=0 upstream_after_restore=%d hits=%d active=%d pending=%d", dns.Upstream, dns.Cached, e.Stats().Active, e.Stats().Pending)
}
