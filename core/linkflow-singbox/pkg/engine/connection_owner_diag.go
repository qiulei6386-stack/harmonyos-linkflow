package engine

import (
	"context"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// OwnerUidDiagConfig configures the default-OFF source-owner UID diagnostic prototype.
//
// Design & Privacy Guarantees:
//   - Disabled by default (`Enabled: false`); live packet forwarding is never blocked.
//   - Targets HarmonyOS API 23+ `NetworkKit.connection.getConnectOwnerUid` (requires
//     `ohos.permission.GET_NETWORK_INFO`, no privileged UID->bundleName lookup).
//   - UID != bundleName on personal third-party editions; results are strictly diagnostic
//     and MUST NEVER auto-bind routes or domains to a specific App.
//   - Retains ONLY anonymous session counters (`Same`, `Different`, `Unknown`, etc.);
//     raw UIDs, IPs, ports, domains, and traffic tuples are never persisted or exported.
type OwnerUidDiagConfig struct {
	Enabled            bool
	MaxQueriesPerSec   int
	QueueSize          int
	QueryTimeoutMs     int
	TargetHostUidKnown bool
	ExpectedHostUid    int32
}

// OwnerUidTuple holds a transient original 5-tuple passed to the async lookup function.
// It is discarded immediately after the query completes and never stored in snapshots.
type OwnerUidTuple struct {
	Protocol string
	SrcIP    string
	SrcPort  uint16
	DstIP    string
	DstPort  uint16
}

// OwnerUidDiagSnapshot exports strictly anonymous diagnostic counters (no raw UID, IP, port, or domain).
type OwnerUidDiagSnapshot struct {
	Enabled             bool   `json:"enabled"`
	Same                uint64 `json:"same"`
	Different           uint64 `json:"different"`
	Unknown             uint64 `json:"unknown"`
	SkippedDisabled     uint64 `json:"skippedDisabled"`
	SkippedUdpWeakMatch uint64 `json:"skippedUdpWeakMatch"`
	SkippedRateLimited  uint64 `json:"skippedRateLimited"`
	TimedOut            uint64 `json:"timedOut"`
	InvalidUid          uint64 `json:"invalidUid"`
	DroppedQueueFull    uint64 `json:"droppedQueueFull"`
	QueryErrors         uint64 `json:"queryErrors"`
	UidIsNotBundleName  bool   `json:"uidIsNotBundleName"`
	AutoBindAllowed     bool   `json:"autoBindAllowed"`
}

// OwnerUidLookupFunc queries the platform for the numeric owner UID of a transient 5-tuple.
// Returning uid < 0 (such as -1) or an error MUST be treated as unknown and never auto-bound.
type OwnerUidLookupFunc func(ctx context.Context, tuple OwnerUidTuple) (int32, error)

// OwnerUidDiagTracker is a bounded, rate-limited, non-blocking, default-OFF owner-UID diagnostic helper.
type OwnerUidDiagTracker struct {
	cfg      OwnerUidDiagConfig
	lookupFn OwnerUidLookupFunc

	enabled atomic.Bool

	same                atomic.Uint64
	different           atomic.Uint64
	unknown             atomic.Uint64
	skippedDisabled     atomic.Uint64
	skippedUdpWeakMatch atomic.Uint64
	skippedRateLimited  atomic.Uint64
	timedOut            atomic.Uint64
	invalidUid          atomic.Uint64
	droppedQueueFull    atomic.Uint64
	queryErrors         atomic.Uint64

	rateMu      sync.Mutex
	windowStart time.Time
	windowCount int

	queue  chan OwnerUidTuple
	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup
	once   sync.Once
	closed atomic.Bool
}

// DefaultOwnerUidDiagConfig returns the conservative disabled-by-default configuration.
func DefaultOwnerUidDiagConfig() OwnerUidDiagConfig {
	return OwnerUidDiagConfig{
		Enabled:          false,
		MaxQueriesPerSec: 8,
		QueueSize:        32,
		QueryTimeoutMs:   120,
	}
}

// NewOwnerUidDiagTracker creates a tracker. When Enabled is false, no worker goroutine is spawned.
func NewOwnerUidDiagTracker(cfg OwnerUidDiagConfig, lookupFn OwnerUidLookupFunc) *OwnerUidDiagTracker {
	if cfg.MaxQueriesPerSec <= 0 {
		cfg.MaxQueriesPerSec = 8
	}
	if cfg.QueueSize <= 0 {
		cfg.QueueSize = 32
	}
	if cfg.QueryTimeoutMs <= 0 {
		cfg.QueryTimeoutMs = 120
	}
	ctx, cancel := context.WithCancel(context.Background())
	t := &OwnerUidDiagTracker{
		cfg:      cfg,
		lookupFn: lookupFn,
		queue:    make(chan OwnerUidTuple, cfg.QueueSize),
		ctx:      ctx,
		cancel:   cancel,
	}
	t.enabled.Store(cfg.Enabled && lookupFn != nil)
	if t.enabled.Load() {
		t.wg.Add(1)
		go t.worker()
	}
	return t
}

// Enabled reports whether diagnostic lookups are actively enabled.
func (t *OwnerUidDiagTracker) Enabled() bool {
	if t == nil {
		return false
	}
	return t.enabled.Load() && !t.closed.Load()
}

// Submit enqueues a single transient new-flow 5-tuple without ever blocking the caller.
func (t *OwnerUidDiagTracker) Submit(tuple OwnerUidTuple) bool {
	if t == nil || !t.enabled.Load() || t.closed.Load() {
		if t != nil {
			t.skippedDisabled.Add(1)
		}
		return false
	}

	proto := strings.ToLower(strings.TrimSpace(tuple.Protocol))
	if proto == "udp" || proto == "" {
		// UDP owner lookup is inherently weak (shared sockets / ephemeral reuse); never auto-bind.
		t.skippedUdpWeakMatch.Add(1)
		t.unknown.Add(1)
		return false
	}

	if !t.allowRateLimit(time.Now()) {
		t.skippedRateLimited.Add(1)
		t.unknown.Add(1)
		return false
	}

	tuple.Protocol = proto
	select {
	case t.queue <- tuple:
		return true
	default:
		t.droppedQueueFull.Add(1)
		t.unknown.Add(1)
		return false
	}
}

func (t *OwnerUidDiagTracker) allowRateLimit(now time.Time) bool {
	t.rateMu.Lock()
	defer t.rateMu.Unlock()
	if t.windowStart.IsZero() || now.Sub(t.windowStart) >= time.Second {
		t.windowStart = now
		t.windowCount = 1
		return true
	}
	if t.windowCount >= t.cfg.MaxQueriesPerSec {
		return false
	}
	t.windowCount++
	return true
}

func (t *OwnerUidDiagTracker) worker() {
	defer t.wg.Done()
	timeout := time.Duration(t.cfg.QueryTimeoutMs) * time.Millisecond
	for {
		select {
		case <-t.ctx.Done():
			return
		case tuple := <-t.queue:
			qCtx, qCancel := context.WithTimeout(t.ctx, timeout)
			uid, err := t.lookupFn(qCtx, tuple)
			qErr := qCtx.Err()
			qCancel()

			if t.ctx.Err() != nil {
				return
			}
			if qErr == context.DeadlineExceeded || err == context.DeadlineExceeded {
				t.timedOut.Add(1)
				t.unknown.Add(1)
				continue
			}
			if err != nil {
				t.queryErrors.Add(1)
				t.unknown.Add(1)
				continue
			}
			if uid < 0 {
				t.invalidUid.Add(1)
				t.unknown.Add(1)
				continue
			}
			if !t.cfg.TargetHostUidKnown {
				t.unknown.Add(1)
				continue
			}
			if uid == t.cfg.ExpectedHostUid {
				t.same.Add(1)
			} else {
				t.different.Add(1)
			}
		}
	}
}

// WaitIdle waits briefly until queued items are drained (intended for unit tests).
func (t *OwnerUidDiagTracker) WaitIdle(maxWait time.Duration) {
	if t == nil || !t.enabled.Load() {
		return
	}
	deadline := time.Now().Add(maxWait)
	for time.Now().Before(deadline) {
		if len(t.queue) == 0 {
			time.Sleep(5 * time.Millisecond)
			if len(t.queue) == 0 {
				return
			}
		}
		time.Sleep(2 * time.Millisecond)
	}
}

// Close stops the worker goroutine cleanly and ensures no further submissions are accepted.
func (t *OwnerUidDiagTracker) Close() {
	if t == nil {
		return
	}
	t.once.Do(func() {
		t.closed.Store(true)
		t.enabled.Store(false)
		t.cancel()
		t.wg.Wait()
	})
}

// Snapshot returns strictly anonymous session counters.
func (t *OwnerUidDiagTracker) Snapshot() OwnerUidDiagSnapshot {
	if t == nil {
		return OwnerUidDiagSnapshot{
			Enabled:            false,
			UidIsNotBundleName: true,
			AutoBindAllowed:    false,
		}
	}
	return OwnerUidDiagSnapshot{
		Enabled:             t.Enabled(),
		Same:                t.same.Load(),
		Different:           t.different.Load(),
		Unknown:             t.unknown.Load(),
		SkippedDisabled:     t.skippedDisabled.Load(),
		SkippedUdpWeakMatch: t.skippedUdpWeakMatch.Load(),
		SkippedRateLimited:  t.skippedRateLimited.Load(),
		TimedOut:            t.timedOut.Load(),
		InvalidUid:          t.invalidUid.Load(),
		DroppedQueueFull:    t.droppedQueueFull.Load(),
		QueryErrors:         t.queryErrors.Load(),
		UidIsNotBundleName:  true,
		AutoBindAllowed:     false,
	}
}
