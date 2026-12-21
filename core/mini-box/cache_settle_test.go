package minibox

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"sync"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// A remembered DNS answer is delivered and settled exactly as a fresh one (settleCached): only while the
// request and its network generation are live and the engine is open, re-binding its addresses to the exit
// the name was resolved through (the last valid resolution decides an address-only flow), within the
// lifetime the original answer gave them, all or none. Stale readers and writers of the cache leave a newer
// generation's entries alone; a batch writes the cache once, stamped when it settled. Synthetic names and
// addresses on in-memory pipes (dcResolver, dns_cache_test.go).

// expireAnswers ends every remembered answer's lifetime now, as time passing would.
func expireAnswers(e *Engine) {
	e.answers.mu.Lock()
	defer e.answers.mu.Unlock()
	now := time.Now()
	for k, a := range e.answers.entries {
		a.expires = now
		e.answers.entries[k] = a
	}
}

func TestCacheHitKeepsTheOriginalLifetime(t *testing.T) {
	e, _ := guardedEngine(t, guardConfig())
	ip := netip.MustParseAddr("203.0.113.9")
	now := time.Now()
	gen := e.Stats().Generation
	// Answered five minutes ago with a 30 s TTL: the address memory keeps it ten minutes from then.
	hit := cachedAnswer{reply: routeReply(0, routeRecord(1, 30, ip.AsSlice())), generation: gen,
		stored: now.Add(-5 * time.Minute), expires: now.Add(time.Minute), keep: true}
	at := func() time.Time { return now }
	if _, live, err := e.settleCached(context.Background(), testQuery(), hit, gen, at); err != nil || !live {
		t.Fatal(err)
	}
	if got := e.routes.until[ip]; !got.Equal(hit.stored.Add(minProxiedTTL)) {
		t.Fatalf("a cache hit moved the address lifetime to %v, want %v", got, hit.stored.Add(minProxiedTTL))
	}
	// A later, longer answer already on record is never shortened by an older one served again.
	later := now.Add(50 * time.Minute)
	e.routes.until[ip] = later
	if _, _, err := e.settleCached(context.Background(), testQuery(), hit, gen, at); err != nil || !e.routes.until[ip].Equal(later) {
		t.Fatalf("a longer lifetime was shortened: %v", err)
	}
}

// The time is read when it matters: a reader that waited for the cache lock (or was suspended) is charged the
// wait; one that arrives after expiry gets nothing and deletes nothing newer; an answer that expires between
// the lookup and the commit is not delivered and changes nothing.
func TestCacheTimeIsReadWhereItIsUsed(t *testing.T) {
	t0 := time.Unix(1_800_000_000, 0)
	q := dcQuery(1, "www.example.test", 1)
	key := dnsCacheKey(q, policy.Route{Action: policy.Proxy}, false)
	answer := func(last byte, ttl uint32) []byte {
		return dcReply(q, 0, false, dcRecord(1, ttl, []byte{198, 51, 100, last}))
	}
	var c dnsAnswerCache
	c.putSettled(key, 1, answer(1, 4), false, "", t0)
	// Started at t0, got the lock three seconds later: one second is left.
	got, at, ok := c.lookup(key, 1, func() time.Time { return t0.Add(3 * time.Second) })
	if !ok || answerAge(got, at) != 3 {
		t.Fatal("the wait for the lock was not charged")
	}
	if ttl := dcTTLs(t, agedAnswer(got.reply, q, answerAge(got, at)))[0]; ttl != 1 {
		t.Fatalf("remaining lifetime %d, want 1", ttl)
	}
	// Five seconds: expired, removed, nothing served.
	if _, _, ok := c.lookup(key, 1, func() time.Time { return t0.Add(5 * time.Second) }); ok || c.size() != 0 {
		t.Fatal("an expired answer was served or kept")
	}
	// Another request stored a newer answer meanwhile; a reader whose clock reading is a moment older
	// still gets it, with no time charged, and removes nothing.
	c.putSettled(key, 1, answer(2, 4), false, "", t0.Add(5*time.Second))
	got, at, ok = c.lookup(key, 1, func() time.Time { return t0.Add(4900 * time.Millisecond) })
	if !ok || got.reply[len(got.reply)-1] != 2 || answerAge(got, at) != 0 || c.size() != 1 {
		t.Fatal("a newer answer of the same generation was missed or deleted")
	}

	e, _ := guardedEngine(t, guardConfig())
	ip := netip.MustParseAddr("203.0.113.9")
	now := time.Now()
	gen := e.Stats().Generation
	late := cachedAnswer{reply: routeReply(0, routeRecord(1, 4, ip.AsSlice())), generation: gen,
		stored: now.Add(-4 * time.Second), expires: now.Add(-time.Millisecond), keep: true}
	reply, live, err := e.settleCached(context.Background(), testQuery(), late, gen, func() time.Time { return now })
	if err != nil || live || reply != nil || len(e.routes.until) != 0 {
		t.Fatalf("an answer that expired before delivery was handed out or re-bound: live=%v err=%v", live, err)
	}
}

func TestCacheHitAtFullCapacityIsAllOrNone(t *testing.T) {
	e, _ := guardedEngine(t, guardConfig())
	now := time.Now()
	fillGuard(&e.routes, maxProxiedAddrs-1, now.Add(time.Hour))
	a, b := netip.MustParseAddr("203.0.113.7"), netip.MustParseAddr("203.0.113.8")
	gen := e.Stats().Generation
	hit := cachedAnswer{reply: routeReply(0, routeRecord(1, 600, a.AsSlice()), routeRecord(1, 600, b.AsSlice())),
		generation: gen, stored: now, expires: now.Add(time.Minute), keep: true}
	reply, _, err := e.settleCached(context.Background(), testQuery(), hit, gen, func() time.Time { return now })
	if !errors.Is(err, ErrRouteLimit) || reply != nil {
		t.Fatalf("partial remembered answer: %v", err)
	}
	if len(e.routes.until) != maxProxiedAddrs-1 || e.routes.proxied(a, now) || e.routes.proxied(b, now) {
		t.Fatal("a refused hit changed the table")
	}
}

// settleExitsEngine: a.test through the primary node (A), b.test through exit x1 (B), everything else direct;
// every resolver answers 203.0.113.71.
func settleExitsEngine(t *testing.T, r *dcResolver) *Engine {
	t.Helper()
	return newTest(t, Config{
		Default: policy.Direct, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53"),
		Rules: []policy.Rule{
			{Action: policy.Proxy, Suffixes: []string{"a.test"}},
			{Action: policy.Proxy, Outbound: "x1", Suffixes: []string{"b.test"}},
		},
	}, Outbounds{Proxy: r.dial("A"), Direct: r.dial("direct"), Extra: map[string]DialFunc{"x1": r.dial("B")}})
}

func TestCacheHitIsDeliveredOnlyWhileLive(t *testing.T) {
	names := map[byte]string{'A': "www.a.test", 'B': "www.b.test"}
	shared := netip.MustParseAddrPort("203.0.113.71:443")
	for _, op := range []string{"switch", "close", "cancel", "control"} {
		for _, order := range []string{"AB", "BA"} {
			for _, network := range []string{"tcp", "udp"} {
				t.Run(op+"_"+order+"_"+network, func(t *testing.T) {
					r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return shared.Addr() }}
					e := settleExitsEngine(t, r)
					ctx, cancel := context.WithCancel(context.Background())
					defer cancel()
					last, first := order[0], order[1]
					// Resolve last, then first: the address follows first until last is asked again.
					for i, who := range []byte{last, first} {
						if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(i+1), names[who], 1)); err != nil {
							t.Fatal(err)
						}
					}
					e.answers.mu.Lock()
					done := make(chan error, 1)
					go func() {
						_, err := e.ExchangeDNS(ctx, dcQuery(3, names[last], 1))
						done <- err
					}()
					until := time.Now().Add(time.Second)
					for e.DNSCounters().Queries < 3 {
						if time.Now().After(until) {
							e.answers.mu.Unlock()
							t.Fatal("the repeat never reached the cache")
						}
						time.Sleep(time.Millisecond)
					}
					switch op {
					case "switch":
						_ = e.UpdateNetwork("2/CELLULAR/rmnet0", true)
					case "close":
						_ = e.Close()
					case "cancel":
						cancel()
					}
					e.answers.mu.Unlock()
					var err error
					select {
					case err = <-done:
					case <-time.After(2 * time.Second):
						t.Fatal("the cache read did not return")
					}
					expect := first // a refused hit re-binds nothing
					if op == "control" {
						if err != nil {
							t.Fatalf("live repeat: %v", err)
						}
						expect = last
					} else if err == nil {
						t.Fatalf("a remembered answer was delivered after %s", op)
					}
					if op == "close" {
						return
					}
					exit := map[byte]string{'A': "A", 'B': "B"}[expect]
					before, directBefore := r.count(exit), r.count("direct")
					c, err := e.DialFlow(context.Background(), network, shared, "")
					if err != nil {
						t.Fatal(err)
					}
					_ = c.Close()
					if r.count(exit) != before+1 || r.count("direct") != directBefore {
						t.Fatalf("an address-only flow left through the wrong exit, want %s", exit)
					}
				})
			}
		}
	}
}

func TestStaleCacheCallersLeaveTheNewGenerationAlone(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	proxy := policy.Route{Action: policy.Proxy}
	q := dcQuery(1, "www.example.test", 1)
	key := dnsCacheKey(q, proxy, false)
	oldReply := dcReply(q, 0, false, dcRecord(1, 300, []byte{198, 51, 100, 1}))
	newReply := dcReply(q, 0, false, dcRecord(1, 300, []byte{198, 51, 100, 2}))
	var c dnsAnswerCache
	c.put(key, 5, oldReply, now)
	c.put(key, 6, newReply, now.Add(time.Second))
	// A read that waited across the change finds nothing and removes nothing.
	if c.get(key, 5, q, now.Add(2*time.Second)) != nil || c.size() != 1 {
		t.Fatal("a stale read was served or removed the new entry")
	}
	// A write that waited across the change neither overwrites nor evicts.
	c.put(key, 5, oldReply, now.Add(2*time.Second))
	if got := c.get(key, 6, q, now.Add(2*time.Second)); got == nil || got[len(got)-1] != 2 {
		t.Fatal("a stale write replaced the new generation's answer")
	}
	var full dnsAnswerCache
	for i := 0; i < maxCachedAnswers; i++ {
		qi := dcQuery(1, fmt.Sprintf("n%d.example.test", i), 1)
		full.put(dnsCacheKey(qi, proxy, false), 6, dcReply(qi, 0, false, dcRecord(1, 300, []byte{198, 51, 100, 7})), now)
	}
	stale := dcQuery(1, "stale.example.test", 1)
	full.put(dnsCacheKey(stale, proxy, false), 5, dcReply(stale, 0, false, dcRecord(1, 300, []byte{198, 51, 100, 8})), now)
	first := dcQuery(1, "n0.example.test", 1)
	if full.size() != maxCachedAnswers || full.get(dnsCacheKey(first, proxy, false), 6, first, now) == nil {
		t.Fatal("a stale writer evicted a new entry")
	}
}

func TestLateDeliveryDoesNotReviveAnAnswer(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	q := dcQuery(1, "www.example.test", 1)
	key := dnsCacheKey(q, policy.Route{Action: policy.Proxy}, false)
	var c dnsAnswerCache
	// Four seconds to live, settled three seconds ago, written only now: one second is left, never four.
	c.putSettled(key, 1, dcReply(q, 0, false, dcRecord(1, 4, []byte{198, 51, 100, 7})), false, "", now.Add(-3*time.Second))
	if c.get(key, 1, q, now) == nil {
		t.Fatal("a live answer was not kept")
	}
	if c.get(key, 1, q, now.Add(time.Second)) != nil || c.size() != 0 {
		t.Fatal("a late write revived an answer past its lifetime")
	}
}

func TestBatchWritesTheCacheOnce(t *testing.T) {
	r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.MustParseAddr("198.51.100.7") }}
	e := dcEngine(t, r)
	ctx := context.Background()
	for round, clients := range []int{1, 8, 32, 100} {
		name := fmt.Sprintf("round%d.example.test", round)
		before := e.DNSCounters()
		r.hold = make(chan struct{})
		var wg sync.WaitGroup
		for i := 0; i < clients; i++ {
			wg.Add(1)
			go func(i int) {
				defer wg.Done()
				if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(i+1), name, 1)); err != nil {
					t.Errorf("client %d: %v", i, err)
				}
			}(i)
		}
		until := time.Now().Add(3 * time.Second)
		for e.DNSCounters().Queries < before.Queries+uint64(clients) {
			if time.Now().After(until) {
				t.Fatal("clients did not arrive")
			}
			time.Sleep(time.Millisecond)
		}
		time.Sleep(20 * time.Millisecond)
		close(r.hold)
		wg.Wait()
		r.hold = nil
		after := e.DNSCounters()
		if after.Upstream != before.Upstream+1 || after.Stored != before.Stored+1 {
			t.Fatalf("%d clients: %d resolver connections, %d cache writes", clients,
				after.Upstream-before.Upstream, after.Stored-before.Stored)
		}
	}
	before := e.DNSCounters()
	for i := 0; i < 128; i++ {
		if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(1000+i), fmt.Sprintf("round%d.example.test", i%4), 1)); err != nil {
			t.Fatal(err)
		}
	}
	after := e.DNSCounters()
	if after.Upstream != before.Upstream || after.Cached != before.Cached+128 || after.Stored != before.Stored ||
		e.Stats().Active != 0 || e.Stats().Pending != 0 {
		t.Fatalf("128 repeats: %+v -> %+v, %+v", before, after, e.Stats())
	}
}
