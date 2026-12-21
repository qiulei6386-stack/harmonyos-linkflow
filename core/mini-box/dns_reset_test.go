package minibox

import (
	"bytes"
	"errors"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

func TestResetDNSSeparatesInFlightLookups(t *testing.T) {
	e, peers := batchEngine(t)
	q := testQuery()
	first := batchAsk(t.Context(), e, q)
	batchRead(t, peers) // hold the old upstream reply
	second := batchAsk(t.Context(), e, q)
	batchWait(t, e, 2)
	e.ResetDNS()
	next := batchAsk(t.Context(), e, q)
	fresh := batchRead(t, peers)
	for _, old := range []<-chan batchResult{first, second} {
		if r := batchNext(t, old); !errors.Is(r.err, ErrChanged) || r.packet != nil {
			t.Fatalf("old waiter: %+v", r)
		}
	}
	fresh.reply(t)
	batchCheck(t, next, q)
	batchWait(t, e, 0)
	if s := e.Stats(); s.Opened != 2 || s.Active != 0 || s.Pending != 0 {
		t.Fatalf("resolver connections: %+v", s)
	}
}

func TestResetDNSRejectsLateCacheWork(t *testing.T) {
	e, peers := batchEngine(t)
	q := dcQuery(33, "update.example.test", 1)
	key := dnsCacheKey(q, policy.Route{Action: policy.Direct}, false)
	old := dcReply(q, 0, false, dcRecord(1, 60, []byte{192, 0, 2, 1}))
	fresh := dcReply(q, 0, false, dcRecord(1, 60, []byte{192, 0, 2, 2}))
	epoch := e.dnsEpoch
	e.answers.put(key, epoch, old, time.Now())
	hit, _, ok := e.answers.lookup(key, epoch, time.Now)
	if !ok {
		t.Fatal("fixture cache miss")
	}
	e.ResetDNS()
	if _, live, err := e.settleCached(t.Context(), q, hit, epoch, time.Now); live || !errors.Is(err, ErrChanged) {
		t.Fatalf("stale reader: %v, %v", live, err)
	}
	if _, err := e.settle(t.Context(), old, nil, epoch, true); !errors.Is(err, ErrChanged) {
		t.Fatalf("stale resolver: %v", err)
	}
	// A producer may have settled its answer before reset but reached the cache later.
	e.answers.put(key, epoch, old, time.Now())
	if e.answers.size() != 0 || e.DNSCounters().Stored != 1 {
		t.Fatal("a delayed write repopulated the empty cache")
	}
	e.answers.put(key, e.dnsEpoch, fresh, time.Now())
	e.answers.put(key, epoch, old, time.Now())
	if got, err := e.ExchangeDNS(t.Context(), q); err != nil || !bytes.HasSuffix(got, []byte{192, 0, 2, 2}) {
		t.Fatalf("fresh answer overwritten: %v, %x", err, got)
	}
	if err := e.UpdateNetwork("next", true); err != nil {
		t.Fatal(err)
	}
	next := batchAsk(t.Context(), e, q)
	batchRead(t, peers).reply(t)
	batchCheck(t, next, q)
}
