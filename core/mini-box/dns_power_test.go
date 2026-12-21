package minibox

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"strings"
	"testing"
	"time"
)

// Power and recovery around the DNS answer cache (12-21 17:45 task, item 4). The cache and the engine do
// nothing on their own: no timer, no goroutine, no reconnect, no refresh. Offline, a query or flow fails at
// once, without reading the cache or opening anything. When the network returns nothing is resolved until
// something asks; the first answer is fetched afresh (the old network's are never served) and its repeats
// come from memory again. What the old network left is reclaimed by that first use or by the change itself,
// never by a sweep. Synthetic names and addresses on in-memory pipes (dcResolver); no device, real network or
// timing claim.

func powerResolver() *dcResolver {
	return &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.MustParseAddr("198.51.100.7") }}
}

func (r *dcResolver) total() int {
	return r.count("A") + r.count("B") + r.count("direct")
}

func TestOfflineQueriesAndFlowsOpenNothing(t *testing.T) {
	r := powerResolver()
	e := dcEngine(t, r)
	ctx := context.Background()
	for i := 0; i < 3; i++ {
		if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(1+i), fmt.Sprintf("warm%d.example.test", i), 1)); err != nil {
			t.Fatal(err)
		}
	}
	if err := e.UpdateNetwork("1/WIFI/wlan0", false); err != nil {
		t.Fatal(err)
	}
	before, dials := e.DNSCounters(), r.total()
	for i := 0; i < 100; i++ {
		// A remembered name, an unknown one and another exit's alike: no cache read, no resolver, no flow.
		for _, name := range []string{"warm0.example.test", "cold.example.test", "www.youtube.com"} {
			if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(100+i), name, 1)); !errors.Is(err, ErrOffline) {
				t.Fatalf("%s offline: %v", name, err)
			}
		}
		if c, err := e.DialFlow(ctx, "tcp", netip.MustParseAddrPort("198.51.100.7:443"), ""); !errors.Is(err, ErrOffline) {
			if c != nil {
				_ = c.Close()
			}
			t.Fatalf("a flow offline: %v", err)
		}
	}
	if got := e.DNSCounters(); got != before {
		t.Fatalf("offline queries were counted or touched the cache: %+v -> %+v", before, got)
	}
	if got := r.total(); got != dials {
		t.Fatalf("offline: %d connections opened", got-dials)
	}
	if s := e.Stats(); s.Active != 0 || s.Pending != 0 {
		t.Fatalf("offline: %+v", s)
	}
}

func TestNetworkReturnResolvesOnDemand(t *testing.T) {
	r := powerResolver()
	e := dcEngine(t, r)
	ctx := context.Background()
	names := []string{"a.example.test", "b.example.test", "c.example.test", "d.example.test"}
	for i, name := range names {
		if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(1+i), name, 1)); err != nil {
			t.Fatal(err)
		}
	}
	if e.answers.size() != len(names) || r.count("A") != len(names) {
		t.Fatalf("%d answers kept, %d connections", e.answers.size(), r.count("A"))
	}
	if err := e.UpdateNetwork("1/WIFI/wlan0", false); err != nil {
		t.Fatal(err)
	}
	if err := e.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	// Back online: nothing is resolved, refreshed or dialed until something asks.
	quiet := e.DNSCounters()
	time.Sleep(30 * time.Millisecond)
	if got := e.DNSCounters(); got != quiet || r.total() != len(names) {
		t.Fatalf("the engine worked on its own after the network returned: %+v -> %+v, %d connections", quiet, got, r.total())
	}
	// The first query goes upstream once (the old network's answer is not served); its repeats do not.
	for i := 0; i < 10; i++ {
		if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(100+i), names[0], 1)); err != nil {
			t.Fatal(err)
		}
	}
	got := e.DNSCounters()
	if got.Upstream != quiet.Upstream+1 || got.Cached != quiet.Cached+9 || got.Stored != quiet.Stored+1 ||
		r.count("A") != len(names)+1 {
		t.Fatalf("after the network returned: %+v -> %+v, %d connections", quiet, got, r.count("A"))
	}
	// What the old network left was dropped by that first use, without a sweep.
	if e.answers.size() != 1 {
		t.Fatalf("%d answers kept, want only the new network's", e.answers.size())
	}
	if s := e.Stats(); s.Active != 0 || s.Pending != 0 {
		t.Fatalf("%+v", s)
	}
}

func TestAQueryInFlightIsReclaimedWithItsNetwork(t *testing.T) {
	r := powerResolver()
	e := dcEngine(t, r)
	r.hold = make(chan struct{})
	defer close(r.hold) // lets the synthetic resolver's goroutine end with the test
	done := make(chan error, 1)
	go func() {
		_, err := e.ExchangeDNS(context.Background(), dcQuery(1, "slow.example.test", 1))
		done <- err
	}()
	deadline := time.Now().Add(2 * time.Second)
	for r.count("A") == 0 || e.Stats().Active == 0 {
		if time.Now().After(deadline) {
			t.Fatal("the query never reached the resolver")
		}
		time.Sleep(time.Millisecond)
	}
	before := e.DNSCounters()
	if err := e.UpdateNetwork("1/WIFI/wlan0", false); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("a query begun on the old network was answered")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the query in flight was not released by the change")
	}
	e.mu.Lock()
	batches := len(e.dnsBatch)
	e.mu.Unlock()
	if got := e.DNSCounters(); got.Stored != before.Stored || e.answers.size() != 0 {
		t.Fatalf("the old network's query wrote the cache: %+v -> %+v", before, got)
	}
	if s := e.Stats(); s.Active != 0 || s.Pending != 0 || batches != 0 {
		t.Fatalf("left behind: %+v, %d batches", s, batches)
	}
}

// The cache is passive: it holds no timer and starts nothing. Expiry is judged when an entry is read, and the
// table is swept only when a write finds it full.
func TestDNSCacheRunsNothingByItself(t *testing.T) {
	cache, err := os.ReadFile("dns_cache.go")
	if err != nil {
		t.Fatal(err)
	}
	for _, banned := range []string{"time.AfterFunc", "time.NewTimer", "time.NewTicker", "time.Tick(", "time.Sleep", "go func"} {
		if strings.Contains(string(cache), banned) {
			t.Errorf("dns_cache.go uses %s", banned)
		}
	}
	// Nor do the query paths around it poll: their only timer is the domestic re-query's bounded timeout.
	dns, err := os.ReadFile("dns.go")
	if err != nil {
		t.Fatal(err)
	}
	for _, banned := range []string{"time.NewTicker", "time.Tick(", "time.Sleep", "go func"} {
		if strings.Contains(string(dns), banned) {
			t.Errorf("dns.go uses %s", banned)
		}
	}
}
