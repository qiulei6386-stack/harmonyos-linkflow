package minibox

import (
	"context"
	"testing"
	"time"
)

// Advance the state after the initial generation snapshot, before reading the cached packet.
func TestCacheTransitionObserved(t *testing.T) {
	for _, op := range []string{"switch", "close", "cancel", "control"} {
		t.Run(op, func(t *testing.T) {
			e, _ := guardedEngine(t, guardConfig(), routeRecord(1, 300, []byte{203, 0, 113, 9}))
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			if _, err := e.ExchangeDNS(ctx, testQuery()); err != nil {
				t.Fatal(err)
			}
			if _, err := e.ExchangeDNS(ctx, testQuery()); err != nil || e.DNSCounters().Cached != 1 {
				t.Fatalf("cache precondition failed: %v", err)
			}
			type result struct {
				reply []byte
				err   error
			}
			ch := make(chan result, 1)
			e.answers.mu.Lock()
			go func() { reply, err := e.ExchangeDNS(ctx, testQuery()); ch <- result{reply, err} }()
			until := time.Now().Add(time.Second)
			for e.DNSCounters().Queries < 3 {
				if time.Now().After(until) {
					e.answers.mu.Unlock()
					t.Fatal("query did not enter")
				}
				time.Sleep(time.Millisecond)
			}
			switch op {
			case "switch":
				_ = e.UpdateNetwork("other", true)
			case "close":
				_ = e.Close()
			case "cancel":
				cancel()
			}
			e.answers.mu.Unlock()
			select {
			case got := <-ch:
				if op == "control" {
					if len(got.reply) == 0 || got.err != nil {
						t.Fatal("control failed")
					}
				} else if got.err == nil || len(got.reply) != 0 {
					t.Errorf("cached response delivered after %s: %d bytes err=%v", op, len(got.reply), got.err)
				}
			case <-time.After(time.Second):
				t.Fatal("cache lookup did not return")
			}
		})
	}
}
