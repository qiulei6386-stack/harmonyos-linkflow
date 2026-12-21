package minibox

import (
	"context"
	"encoding/binary"
	"fmt"
	"net/netip"
	"sync/atomic"
	"testing"
)

// The overlay increments this at the actual cache map assignment, under its original lock.
var reviewCacheWrites atomic.Uint64

func TestReviewBatchWrites(t *testing.T) {
	for _, n := range []int{1, 8, 32, 100} {
		t.Run(fmt.Sprintf("%d", n), func(t *testing.T) {
			gate := make(chan struct{})
			r := &dcResolver{conns: map[string]int{}, hold: gate, answerFor: func(string) netip.Addr { return netip.MustParseAddr("203.0.113.77") }}
			e := dcEngine(t, r)
			base := reviewCacheWrites.Load()
			sequence := make([]<-chan batchResult, n)
			for i := range sequence {
				sequence[i] = batchAsk(context.Background(), e, dcQuery(uint16(i+1), "power.example.test", 1))
			}
			batchWait(t, e, n)
			close(gate)
			for i, reply := range sequence {
				got := batchNext(t, reply)
				if got.err != nil || len(got.packet) < 2 || binary.BigEndian.Uint16(got.packet) != uint16(i+1) {
					t.Fatalf("request %d result %v", i, got.err)
				}
			}
			batchWait(t, e, 0)
			for i := range 128 {
				id := uint16(1000 + i)
				a, err := e.ExchangeDNS(context.Background(), dcQuery(id, "power.example.test", 1))
				if err != nil || len(a) < 2 || binary.BigEndian.Uint16(a) != id {
					t.Fatalf("repeat %d result %v", i, err)
				}
			}
			stats := e.Stats()
			dns := e.DNSCounters()
			writes := reviewCacheWrites.Load() - base
			t.Logf("clients=%d upstream=%d writes=%d hits=%d active=%d pending=%d", n, dns.Upstream, writes, dns.Cached, stats.Active, stats.Pending)
			if writes != 1 || r.count("A") != 1 || dns.Upstream != 1 || dns.Cached != 128 || stats.Active != 0 || stats.Pending != 0 {
				t.Error("unexpected work or retained connections")
			}
		})
	}
}
