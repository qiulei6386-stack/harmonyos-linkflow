package engine

import (
	"sync"
	"sync/atomic"
	"time"
)

// DefaultHalfCloseLinger bounds how long an inbound stream may linger with zero
// upload activity after the remote side already closed its write half (FIN/EOF).
// Healthy full-duplex long-lived connections never enter this path, and active
// half-closed uploads automatically extend the window whenever txBytes advances.
const DefaultHalfCloseLinger = 60 * time.Second

type ConnKind string

const (
	ConnKindStream ConnKind = "stream"
	ConnKindPacket ConnKind = "packet"
	ConnKindFlow   ConnKind = "flow"
)

type ConnCloseReason string

const (
	CloseReasonNormal       ConnCloseReason = "normal"
	CloseReasonNetworkReset ConnCloseReason = "network_reset"
	CloseReasonOffline      ConnCloseReason = "offline"
	CloseReasonTimeout      ConnCloseReason = "timeout"
	CloseReasonReset        ConnCloseReason = "reset"
	CloseReasonCoreStop     ConnCloseReason = "core_stop"
)

// ConnectionKindStats holds sanitized lifecycle counters for one connection class
// (stream, packet, or TUN flow). It never records IP addresses, ports, domains, or FDs.
type ConnectionKindStats struct {
	Created            uint64 `json:"created"`
	Closed             uint64 `json:"closed"`
	Active             int64  `json:"active"`
	MaxLiveAgeMs       int64  `json:"maxLiveAgeMs"`
	MaxIdleAgeMs       int64  `json:"maxIdleAgeMs"`
	IdleOver5mActive   int64  `json:"idleOver5mActive"`
	ClosedNormal       uint64 `json:"closedNormal"`
	ClosedNetworkReset uint64 `json:"closedNetworkReset"`
	ClosedOffline      uint64 `json:"closedOffline"`
	ClosedTimeout      uint64 `json:"closedTimeout"`
	ClosedReset        uint64 `json:"closedReset"`
	ClosedCoreStop     uint64 `json:"closedCoreStop"`
}

// ConnectionLifecycleSnapshot summarizes all tracked inbound connections across
// streams, packets, and TUN flows to distinguish delayed release from leaks.
type ConnectionLifecycleSnapshot struct {
	ActiveTotal      int64               `json:"activeTotal"`
	Stream           ConnectionKindStats `json:"stream"`
	Packet           ConnectionKindStats `json:"packet"`
	Flow             ConnectionKindStats `json:"flow"`
	HalfClosedActive int64               `json:"halfClosedActive"`
	StaleReclaimed   uint64              `json:"staleReclaimed"`
}

// TrackedEntry represents a single routed inbound stream, packet connection, or
// TUN flow registered in ConnectionRegistry. Closing is strictly idempotent.
type TrackedEntry struct {
	registry    *ConnectionRegistry
	seq         uint64
	kind        ConnKind
	createdAtMs int64
	txCounter   *atomic.Int64
	rxCounter   *atomic.Int64

	closed atomic.Bool

	mu                 sync.Mutex
	closeFn            func()
	pendingReason      ConnCloseReason
	halfClosed         bool
	staleReclaimMarked bool
	lingerTimer        *time.Timer
	aborted            bool

	// Guarded strictly by registry.mu for zero-polling lazy idle observation on Snapshot().
	halfClosedCounted bool
	lastObservedBytes int64
	lastActivityAtMs  int64
}

// ConnectionRegistry tracks every live inbound stream, packet connection, and
// TUN flow so that:
//  1. Hard physical switches / offline transitions / core stop tear down inbound
//     handles alongside sing-box ConnectionManager.CloseAll(), preventing
//     half-closed gVisor TCP upload goroutines from leaking across switches.
//  2. Abandoned half-closed TCP connections (remote sent FIN, local stopped
//     sending) are bounded without interrupting healthy full-duplex sessions.
//  3. Per-kind creation, close, live age, idle age, and close-reason telemetry stays
//     truthful and idempotent without zeroing counters or forcing GC.
type ConnectionRegistry struct {
	halfCloseLinger time.Duration
	nowFn           func() time.Time

	mu               sync.Mutex
	seq              uint64
	live             map[uint64]*TrackedEntry
	streamStats      ConnectionKindStats
	packetStats      ConnectionKindStats
	flowStats        ConnectionKindStats
	halfClosedActive int64
	staleReclaimed   uint64
	onEntryClosed    func(activeTotal int64)
}

func NewConnectionRegistry(halfCloseLinger time.Duration) *ConnectionRegistry {
	if halfCloseLinger <= 0 {
		halfCloseLinger = DefaultHalfCloseLinger
	}
	return &ConnectionRegistry{
		halfCloseLinger: halfCloseLinger,
		nowFn:           time.Now,
		live:            make(map[uint64]*TrackedEntry),
	}
}

// SetOnEntryClosed registers an event-driven callback invoked outside registry locks
// whenever a tracked connection finishes closing, reporting the remaining active count.
func (r *ConnectionRegistry) SetOnEntryClosed(fn func(activeTotal int64)) {
	if r == nil {
		return
	}
	r.mu.Lock()
	r.onEntryClosed = fn
	r.mu.Unlock()
}

// CurrentSeq returns the highest sequence number issued so far. Because seq allocation
// and live-map insertion happen atomically under r.mu, every entry with seq <= CurrentSeq()
// is guaranteed to be present in r.live (unless already closed) and cannot be missed by a sweep.
func (r *ConnectionRegistry) CurrentSeq() uint64 {
	if r == nil {
		return 0
	}
	r.mu.Lock()
	seq := r.seq
	r.mu.Unlock()
	return seq
}

func (r *ConnectionRegistry) Register(kind ConnKind, txCounter *atomic.Int64, closeFn func()) *TrackedEntry {
	return r.RegisterWithCounters(kind, txCounter, nil, closeFn)
}

func (r *ConnectionRegistry) RegisterWithCounters(kind ConnKind, txCounter *atomic.Int64, rxCounter *atomic.Int64, closeFn func()) *TrackedEntry {
	if r == nil {
		return nil
	}
	nowMs := r.nowFn().UnixMilli()
	var initBytes int64
	if txCounter != nil {
		initBytes += txCounter.Load()
	}
	if rxCounter != nil {
		initBytes += rxCounter.Load()
	}
	entry := &TrackedEntry{
		registry:          r,
		kind:              kind,
		createdAtMs:       nowMs,
		txCounter:         txCounter,
		rxCounter:         rxCounter,
		closeFn:           closeFn,
		lastObservedBytes: initBytes,
		lastActivityAtMs:  nowMs,
	}

	r.mu.Lock()
	r.seq++
	entry.seq = r.seq
	r.live[entry.seq] = entry
	stats := r.statsForLocked(kind)
	stats.Created++
	stats.Active++
	r.mu.Unlock()

	return entry
}

// MarkPendingReason pre-attributes an entry's upcoming close (e.g. offline,
// network_reset, core_stop) BEFORE sing-box ConnectionManager.CloseAll() tears
// down outbound sockets, preventing those closes from being misattributed to normal.
func (e *TrackedEntry) MarkPendingReason(reason ConnCloseReason) bool {
	if e == nil || reason == "" {
		return false
	}
	e.mu.Lock()
	if e.closed.Load() {
		e.mu.Unlock()
		return false
	}
	if e.pendingReason == "" {
		e.pendingReason = reason
	}
	e.mu.Unlock()
	return true
}

// AttachCloseFn binds a late-arriving close handle (such as tun.FlowHandle in
// AttachFlow). If the entry was already targeted for teardown before attachment,
// fn is invoked immediately outside locks so the handle cannot leak.
func (e *TrackedEntry) AttachCloseFn(fn func()) {
	if e == nil || fn == nil {
		return
	}
	e.mu.Lock()
	alreadyAborted := e.aborted || e.closed.Load()
	if !alreadyAborted {
		e.closeFn = fn
	}
	e.mu.Unlock()

	if alreadyAborted {
		fn()
	}
}

func (e *TrackedEntry) loadTxBytes() int64 {
	if e == nil || e.txCounter == nil {
		return 0
	}
	return e.txCounter.Load()
}

// MarkHalfClosed records that the remote write side closed cleanly (CloseWrite
// invoked on the inbound stream) and arms a non-polling linger timer that only
// reclaims the stream if upload traffic stays completely idle for halfCloseLinger.
func (e *TrackedEntry) MarkHalfClosed() {
	if e == nil || e.registry == nil || e.closed.Load() {
		return
	}

	e.mu.Lock()
	if e.closed.Load() || e.aborted || e.halfClosed {
		e.mu.Unlock()
		return
	}
	e.halfClosed = true
	r := e.registry
	linger := r.halfCloseLinger
	snapshotTx := e.loadTxBytes()
	e.lingerTimer = time.AfterFunc(linger, func() {
		e.onHalfCloseLinger(snapshotTx)
	})
	e.mu.Unlock()

	r.mu.Lock()
	if !e.closed.Load() && !e.halfClosedCounted {
		if _, stillLive := r.live[e.seq]; stillLive {
			e.halfClosedCounted = true
			r.halfClosedActive++
		}
	}
	r.mu.Unlock()
}

func (e *TrackedEntry) onHalfCloseLinger(prevTx int64) {
	if e == nil || e.registry == nil || e.closed.Load() {
		return
	}
	currentTx := e.loadTxBytes()
	if currentTx > prevTx {
		// Peer is still actively uploading on the half-closed connection; extend once.
		e.mu.Lock()
		if !e.closed.Load() && !e.aborted {
			e.lingerTimer = time.AfterFunc(e.registry.halfCloseLinger, func() {
				e.onHalfCloseLinger(currentTx)
			})
		}
		e.mu.Unlock()
		return
	}

	e.mu.Lock()
	if e.closed.Load() || e.aborted {
		e.mu.Unlock()
		return
	}
	e.staleReclaimMarked = true
	e.mu.Unlock()

	e.ForceClose(CloseReasonTimeout)
}

// ForceClose requests immediate teardown of the underlying connection/flow using
// its real closeFn, recording reason if not already set. Never holds registry
// locks while invoking closeFn.
func (e *TrackedEntry) ForceClose(reason ConnCloseReason) bool {
	if e == nil {
		return false
	}
	e.mu.Lock()
	if e.closed.Load() {
		e.mu.Unlock()
		return false
	}
	if e.pendingReason == "" {
		e.pendingReason = reason
	}
	e.aborted = true
	if e.lingerTimer != nil {
		e.lingerTimer.Stop()
		e.lingerTimer = nil
	}
	fn := e.closeFn
	e.mu.Unlock()

	if fn != nil {
		fn()
		return true
	}
	// Only finalize an unattached handle directly when the core itself is stopping.
	if reason == CloseReasonCoreStop {
		return e.RecordClosed(reason)
	}
	return false
}

// RecordClosed marks the entry closed exactly once and updates per-kind and
// close-reason accounting. Repeated calls are safe no-ops.
func (e *TrackedEntry) RecordClosed(defaultReason ConnCloseReason) bool {
	if e == nil || e.registry == nil {
		return false
	}
	if e.closed.Swap(true) {
		return false
	}

	e.mu.Lock()
	reason := e.pendingReason
	if reason == "" {
		reason = defaultReason
	}
	if reason == "" {
		reason = CloseReasonNormal
	}
	staleReclaimed := e.staleReclaimMarked && reason == CloseReasonTimeout
	if e.lingerTimer != nil {
		e.lingerTimer.Stop()
		e.lingerTimer = nil
	}
	e.mu.Unlock()

	r := e.registry
	r.mu.Lock()
	delete(r.live, e.seq)
	if e.halfClosedCounted {
		e.halfClosedCounted = false
		if r.halfClosedActive > 0 {
			r.halfClosedActive--
		}
	}
	if staleReclaimed {
		r.staleReclaimed++
	}
	stats := r.statsForLocked(e.kind)
	stats.Closed++
	if stats.Active > 0 {
		stats.Active--
	}
	switch reason {
	case CloseReasonNetworkReset:
		stats.ClosedNetworkReset++
	case CloseReasonOffline:
		stats.ClosedOffline++
	case CloseReasonTimeout:
		stats.ClosedTimeout++
	case CloseReasonReset:
		stats.ClosedReset++
	case CloseReasonCoreStop:
		stats.ClosedCoreStop++
	default:
		stats.ClosedNormal++
	}
	remainingActive := r.streamStats.Active + r.packetStats.Active + r.flowStats.Active
	onClosed := r.onEntryClosed
	r.mu.Unlock()

	if onClosed != nil {
		onClosed(remainingActive)
	}
	return true
}

// BeginSweep atomically captures the current sequence high-water mark under r.mu
// and pre-marks pendingReason on every currently live entry (seq <= cutoff) so that
// subsequent ConnectionManager.CloseAll() / NetworkManager.ResetNetwork() teardowns
// attribute closes accurately to offline / network_reset / core_stop instead of normal.
// Because Register allocates seq and inserts into r.live in the same r.mu critical
// section, no entry with seq <= cutoff can be missed between seq allocation and map insert.
func (r *ConnectionRegistry) BeginSweep(reason ConnCloseReason) uint64 {
	if r == nil {
		return 0
	}
	r.mu.Lock()
	cutoff := r.seq
	targets := make([]*TrackedEntry, 0, len(r.live))
	for seq, entry := range r.live {
		if seq <= cutoff {
			targets = append(targets, entry)
		}
	}
	r.mu.Unlock()

	if reason != "" {
		for _, entry := range targets {
			entry.MarkPendingReason(reason)
		}
	}
	return cutoff
}

// MarkPendingReasonBefore pre-marks pendingReason on all currently live entries
// with seq <= maxSeq outside r.mu to preserve strict lock ordering (r.mu never held across e.mu).
func (r *ConnectionRegistry) MarkPendingReasonBefore(maxSeq uint64, reason ConnCloseReason) int {
	if r == nil || maxSeq == 0 || reason == "" {
		return 0
	}
	r.mu.Lock()
	targets := make([]*TrackedEntry, 0, len(r.live))
	for seq, entry := range r.live {
		if seq <= maxSeq {
			targets = append(targets, entry)
		}
	}
	r.mu.Unlock()

	marked := 0
	for _, entry := range targets {
		if entry.MarkPendingReason(reason) {
			marked++
		}
	}
	return marked
}

// CloseAllBefore closes every live entry registered at or before maxSeq by
// invoking its real underlying close handle outside registry locks.
func (r *ConnectionRegistry) CloseAllBefore(maxSeq uint64, reason ConnCloseReason) int {
	if r == nil || maxSeq == 0 {
		return 0
	}
	r.mu.Lock()
	targets := make([]*TrackedEntry, 0, len(r.live))
	for seq, entry := range r.live {
		if seq <= maxSeq {
			targets = append(targets, entry)
		}
	}
	r.mu.Unlock()

	closedCount := 0
	for _, entry := range targets {
		if entry.ForceClose(reason) {
			closedCount++
		}
	}
	return closedCount
}

// CloseAll closes every currently live entry with the given reason.
func (r *ConnectionRegistry) CloseAll(reason ConnCloseReason) int {
	if r == nil {
		return 0
	}
	cutoff := r.BeginSweep(reason)
	return r.CloseAllBefore(cutoff, reason)
}

const idleLongConnectionThresholdMs int64 = 5 * 60 * 1000

func (r *ConnectionRegistry) Snapshot() ConnectionLifecycleSnapshot {
	if r == nil {
		return ConnectionLifecycleSnapshot{}
	}
	nowMs := r.nowFn().UnixMilli()

	r.mu.Lock()
	stream := r.streamStats
	packet := r.packetStats
	flow := r.flowStats
	halfClosed := r.halfClosedActive
	reclaimed := r.staleReclaimed

	for _, entry := range r.live {
		ageMs := nowMs - entry.createdAtMs
		if ageMs < 0 {
			ageMs = 0
		}
		var curBytes int64
		if entry.txCounter != nil {
			curBytes += entry.txCounter.Load()
		}
		if entry.rxCounter != nil {
			curBytes += entry.rxCounter.Load()
		}
		if curBytes > entry.lastObservedBytes {
			entry.lastObservedBytes = curBytes
			entry.lastActivityAtMs = nowMs
		}
		if entry.lastActivityAtMs <= 0 {
			entry.lastActivityAtMs = entry.createdAtMs
		}
		idleMs := nowMs - entry.lastActivityAtMs
		if idleMs < 0 {
			idleMs = 0
		}
		var target *ConnectionKindStats
		switch entry.kind {
		case ConnKindStream:
			target = &stream
		case ConnKindPacket:
			target = &packet
		case ConnKindFlow:
			target = &flow
		}
		if target != nil {
			if ageMs > target.MaxLiveAgeMs {
				target.MaxLiveAgeMs = ageMs
			}
			if idleMs > target.MaxIdleAgeMs {
				target.MaxIdleAgeMs = idleMs
			}
			if idleMs >= idleLongConnectionThresholdMs {
				target.IdleOver5mActive++
			}
		}
	}
	r.mu.Unlock()

	return ConnectionLifecycleSnapshot{
		ActiveTotal:      stream.Active + packet.Active + flow.Active,
		Stream:           stream,
		Packet:           packet,
		Flow:             flow,
		HalfClosedActive: halfClosed,
		StaleReclaimed:   reclaimed,
	}
}

func (r *ConnectionRegistry) statsForLocked(kind ConnKind) *ConnectionKindStats {
	switch kind {
	case ConnKindPacket:
		return &r.packetStats
	case ConnKindFlow:
		return &r.flowStats
	default:
		return &r.streamStats
	}
}
