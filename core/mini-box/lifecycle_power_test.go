package minibox

import (
	"context"
	"errors"
	"net/netip"
	"testing"
	"time"
)

// Keep-alive and recovery around the engine (12-21 19:12 task, follow-up): a repeated network notice changes
// nothing, an answer that arrives while or after the engine closes revives nothing, the first request after a
// long idle resolves once and its repeats come from memory, and a closed engine stays closed whatever arrives.
// Synthetic names and addresses on in-memory pipes (dcResolver); no timing or battery claim.

func TestRepeatedNetworkNoticeChangesNothing(t *testing.T) {
	r := powerResolver()
	e := dcEngine(t, r)
	ctx := context.Background()
	if _, err := e.ExchangeDNS(ctx, dcQuery(1, "keep.example.test", 1)); err != nil {
		t.Fatal(err)
	}
	flow, err := e.DialFlow(ctx, "tcp", netip.MustParseAddrPort("198.51.100.7:443"), "")
	if err != nil {
		t.Fatal(err)
	}
	defer flow.Close()
	generation := e.Stats().Generation
	for i := 0; i < 5; i++ {
		if err := e.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
			t.Fatal(err)
		}
	}
	if s := e.Stats(); s.Generation != generation || s.Active-s.SharedDNS != 1 || s.SharedDNS > 1 {
		t.Fatalf("a repeated notice for the same network retired something: %+v (generation was %d)", s, generation)
	}
	before := e.DNSCounters()
	if _, err := e.ExchangeDNS(ctx, dcQuery(2, "keep.example.test", 1)); err != nil {
		t.Fatal(err)
	}
	if got := e.DNSCounters(); got.Upstream != before.Upstream || got.Cached != before.Cached+1 {
		t.Fatalf("the remembered answer was dropped by a repeated notice: %+v -> %+v", before, got)
	}
}

func TestALateAnswerAfterCloseRevivesNothing(t *testing.T) {
	r := powerResolver()
	e := dcEngine(t, r)
	r.hold = make(chan struct{})
	ctx := context.Background()
	done := make(chan error, 1)
	go func() {
		_, err := e.ExchangeDNS(ctx, dcQuery(1, "late.example.test", 1))
		done <- err
	}()
	deadline := time.Now().Add(2 * time.Second)
	for r.count("A") == 0 || e.Stats().Active == 0 {
		if time.Now().After(deadline) {
			t.Fatal("the query never reached the resolver")
		}
		time.Sleep(time.Millisecond)
	}
	if err := e.Close(); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("a query of a closed engine was answered")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("close did not release the query in flight")
	}
	// The resolver answers only now, after the close.
	close(r.hold)
	for r.answered.Load() == 0 {
		if time.Now().After(deadline.Add(2 * time.Second)) {
			t.Fatal("the synthetic resolver never answered")
		}
		time.Sleep(time.Millisecond)
	}
	if got := e.DNSCounters(); got.Stored != 0 || e.answers.size() != 0 {
		t.Fatalf("a late answer was kept: %+v", got)
	}
	// Whatever arrives afterwards is refused; nothing reopens the engine.
	if _, err := e.ExchangeDNS(ctx, dcQuery(2, "late.example.test", 1)); !errors.Is(err, ErrClosed) {
		t.Fatalf("query after close: %v", err)
	}
	if _, err := e.DialFlow(ctx, "udp", netip.MustParseAddrPort("198.51.100.7:443"), ""); !errors.Is(err, ErrClosed) {
		t.Fatalf("flow after close: %v", err)
	}
	if err := e.UpdateNetwork("2/CELLULAR/rmnet0", true); !errors.Is(err, ErrClosed) {
		t.Fatalf("a network notice after close: %v", err)
	}
	if s := e.Stats(); !s.Closed || s.Online || s.Active != 0 || s.Pending != 0 {
		t.Fatalf("after close: %+v", s)
	}
}

func TestFirstRequestAfterALongIdleResolvesOnce(t *testing.T) {
	r := powerResolver()
	e := dcEngine(t, r)
	ctx := context.Background()
	if _, err := e.ExchangeDNS(ctx, dcQuery(1, "wake.example.test", 1)); err != nil {
		t.Fatal(err)
	}
	// Hours later the remembered answer is over; nothing happened meanwhile (no timer refreshed it).
	expireAnswers(e)
	before := e.DNSCounters()
	for i := 0; i < 5; i++ {
		if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(2+i), "wake.example.test", 1)); err != nil {
			t.Fatal(err)
		}
	}
	got := e.DNSCounters()
	if got.Upstream != before.Upstream+1 || got.Cached != before.Cached+4 || got.Stored != before.Stored+1 {
		t.Fatalf("after the idle: %+v -> %+v", before, got)
	}
	if dnsLeftover(e) {
		t.Fatalf("%+v", e.Stats())
	}
}
