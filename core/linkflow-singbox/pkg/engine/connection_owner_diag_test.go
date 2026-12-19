package engine

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"
)

func TestOwnerUidDiagDefaultOffDoesNotSpawnOrLookup(t *testing.T) {
	called := false
	tracker := NewOwnerUidDiagTracker(DefaultOwnerUidDiagConfig(), func(_ context.Context, _ OwnerUidTuple) (int32, error) {
		called = true
		return 10042, nil
	})
	defer tracker.Close()

	if tracker.Enabled() {
		t.Fatal("expected tracker to be disabled by default")
	}
	if ok := tracker.Submit(OwnerUidTuple{Protocol: "tcp", SrcIP: "10.88.0.2", SrcPort: 12345, DstIP: "203.0.113.10", DstPort: 443}); ok {
		t.Fatal("expected Submit to reject when disabled")
	}
	if called {
		t.Fatal("lookup function must not be called when disabled")
	}
	snap := tracker.Snapshot()
	if snap.SkippedDisabled != 1 || snap.UidIsNotBundleName != true || snap.AutoBindAllowed != false {
		t.Fatalf("unexpected default-off snapshot: %+v", snap)
	}
}

func TestOwnerUidDiagAnonymousCountsAndGuardrails(t *testing.T) {
	var seq int
	tracker := NewOwnerUidDiagTracker(OwnerUidDiagConfig{
		Enabled:            true,
		MaxQueriesPerSec:   10,
		QueueSize:          16,
		QueryTimeoutMs:     40,
		TargetHostUidKnown: true,
		ExpectedHostUid:    20010,
	}, func(ctx context.Context, tuple OwnerUidTuple) (int32, error) {
		seq++
		switch seq {
		case 1:
			return 20010, nil // same
		case 2:
			return 20099, nil // different
		case 3:
			return -1, nil // invalid UID (-1)
		case 4:
			return 0, errors.New("permission denied")
		default:
			<-ctx.Done()
			return 20010, ctx.Err() // timeout
		}
	})
	defer tracker.Close()

	// UDP weak match MUST be skipped without calling lookupFn or auto-binding
	if ok := tracker.Submit(OwnerUidTuple{Protocol: "udp", SrcIP: "10.88.0.2", SrcPort: 5000, DstIP: "198.51.100.1", DstPort: 443}); ok {
		t.Fatal("expected UDP weak match to be skipped")
	}
	for i := 0; i < 5; i++ {
		if ok := tracker.Submit(OwnerUidTuple{Protocol: "tcp", SrcIP: "10.88.0.2", SrcPort: uint16(40000 + i), DstIP: "203.0.113.99", DstPort: 443}); !ok {
			t.Fatalf("expected TCP submit #%d to enqueue", i)
		}
	}
	tracker.WaitIdle(500 * time.Millisecond)
	time.Sleep(80 * time.Millisecond)

	snap := tracker.Snapshot()
	if snap.Same != 1 || snap.Different != 1 {
		t.Fatalf("expected Same=1 Different=1, got %+v", snap)
	}
	if snap.SkippedUdpWeakMatch != 1 || snap.InvalidUid != 1 || snap.QueryErrors != 1 || snap.TimedOut != 1 {
		t.Fatalf("expected UDP/invalid/error/timeout counters all 1, got %+v", snap)
	}
	if snap.Unknown != 4 {
		t.Fatalf("expected Unknown=4, got %+v", snap)
	}
	if !snap.UidIsNotBundleName || snap.AutoBindAllowed {
		t.Fatalf("safety flags violated: %+v", snap)
	}

	rawJson, err := json.Marshal(snap)
	if err != nil {
		t.Fatalf("marshal failed: %v", err)
	}
	text := string(rawJson)
	for _, forbidden := range []string{"20010", "20099", "10.88.0.2", "203.0.113.99", "198.51.100.1"} {
		if strings.Contains(text, forbidden) {
			t.Fatalf("anonymous snapshot leaked sensitive field %q: %s", forbidden, text)
		}
	}
}

func TestOwnerUidDiagRateLimitAndClose(t *testing.T) {
	tracker := NewOwnerUidDiagTracker(OwnerUidDiagConfig{
		Enabled:            true,
		MaxQueriesPerSec:   2,
		QueueSize:          8,
		QueryTimeoutMs:     50,
		TargetHostUidKnown: false,
	}, func(_ context.Context, _ OwnerUidTuple) (int32, error) {
		return 30001, nil
	})
	accepted := 0
	for i := 0; i < 6; i++ {
		if tracker.Submit(OwnerUidTuple{Protocol: "tcp", SrcIP: "10.88.0.2", SrcPort: uint16(30000 + i), DstIP: "203.0.113.1", DstPort: 443}) {
			accepted++
		}
	}
	if accepted != 2 {
		t.Fatalf("expected exactly 2 accepted under rate limit, got %d", accepted)
	}
	tracker.WaitIdle(200 * time.Millisecond)
	tracker.Close()
	// Double-close must be safe
	tracker.Close()

	snap := tracker.Snapshot()
	if snap.SkippedRateLimited != 4 || snap.Unknown != 6 || snap.Same != 0 || snap.Different != 0 {
		t.Fatalf("unexpected rate-limited snapshot: %+v", snap)
	}
}
