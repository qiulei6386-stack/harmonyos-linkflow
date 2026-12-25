package engine

import (
	"sync"
	"time"
)

// What became of a warning. Fixed words: they go into the diagnostics as they are.
const (
	reliefQueued    = "queued"     // the worker has it
	reliefReleasing = "releasing"  // and returns memory right now
	reliefReleased  = "released"   // done
	reliefBusy      = "busy"       // the core starts, stops, changes the network, or works on an earlier warning
	reliefNoSession = "no_session" // none runs, or the warning was for another one
	reliefDisabled  = "disabled"   // returning memory is switched off
	reliefAwake     = "awake"      // the session is not in a saving profile
	reliefTransfer  = "transfer"   // traffic passes, or nobody can tell
	reliefRecent    = "recent"     // memory was returned less than a minute ago
	reliefNothing   = "nothing"    // too little to be worth a collection
)

// MemoryRelief tells what the system's memory warnings led to. That memory was returned says nothing about a warning by
// itself: a lock returns it too, and shares the budget of one release a minute. PowerReleases are those of a lock.
// Counts since the process started, two samples and fixed words.
type MemoryRelief struct {
	Requests       uint64      `json:"requests"`
	Queued         uint64      `json:"queued"`
	Released       uint64      `json:"released"`
	PowerReleases  uint64      `json:"powerReleases"`
	Skipped        ReliefSkips `json:"skipped"`
	LastResult     string      `json:"lastResult"` // empty: there was no warning
	LastAtUnixMs   int64       `json:"lastAtMs"`
	LastDoneUnixMs int64       `json:"lastReleasedAtMs"`
	LastTookMicros int64       `json:"lastTookUs"`
	Before         HeldMemory  `json:"before"` // around the last release by a warning
	After          HeldMemory  `json:"after"`
}

type ReliefSkips struct {
	Busy      uint64 `json:"busy"`
	NoSession uint64 `json:"noSession"`
	Disabled  uint64 `json:"disabled"`
	Awake     uint64 `json:"awake"`
	Transfer  uint64 `json:"transfer"`
	Recent    uint64 `json:"recent"`
	Nothing   uint64 `json:"nothing"`
}

// HeldMemory is one cheap look at the process: /proc/self/status and the counters of the Go heap, no socket tables and
// nothing that stops the world.
type HeldMemory struct {
	AnonBytes       uint64 `json:"anonBytes"`
	FileBytes       uint64 `json:"fileBytes"`
	SwapBytes       uint64 `json:"swapBytes"`
	ReturnableBytes uint64 `json:"returnableBytes"` // of the Go heap
}

func heldMemory() HeldMemory {
	_, p := ReadProcessMemory()
	return HeldMemory{AnonBytes: p.AnonBytes, FileBytes: p.FileBytes, SwapBytes: p.SwapBytes, ReturnableBytes: unusedHeapBytes()}
}

// reliefLog has a lock of its own, held for a few assignments: a warning is counted even if the controller is busy.
type reliefLog struct {
	mu sync.Mutex
	r  MemoryRelief
}

func (l *reliefLog) snapshot(powerReleases uint64) MemoryRelief {
	l.mu.Lock()
	defer l.mu.Unlock()
	r := l.r
	r.PowerReleases = powerReleases
	return r
}

func (l *reliefLog) asked(at time.Time, result string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.r.Requests++
	l.r.LastAtUnixMs = at.UnixMilli()
	switch last := l.r.LastResult; {
	case result == reliefQueued:
		l.r.Queued++
		l.r.LastResult = result
	case result == reliefBusy && (last == reliefQueued || last == reliefReleasing):
		l.r.Skipped.Busy++ // the earlier one goes on, and its result matters more
	default:
		l.skippedLocked(result)
	}
}

func (l *reliefLog) skipped(why string) {
	l.mu.Lock()
	l.skippedLocked(why)
	l.mu.Unlock()
}

func (l *reliefLog) skippedLocked(why string) {
	s := &l.r.Skipped
	switch why {
	case reliefBusy:
		s.Busy++
	case reliefNoSession:
		s.NoSession++
	case reliefDisabled:
		s.Disabled++
	case reliefAwake:
		s.Awake++
	case reliefTransfer:
		s.Transfer++
	case reliefRecent:
		s.Recent++
	case reliefNothing:
		s.Nothing++
	}
	l.r.LastResult = why
}

func (l *reliefLog) releasing(before HeldMemory) {
	l.mu.Lock()
	l.r.LastResult, l.r.Before, l.r.After = reliefReleasing, before, HeldMemory{}
	l.mu.Unlock()
}

func (l *reliefLog) released(at time.Time, took time.Duration, after HeldMemory) {
	l.mu.Lock()
	l.r.Released++
	l.r.LastResult, l.r.After = reliefReleased, after
	l.r.LastDoneUnixMs, l.r.LastTookMicros = at.UnixMilli(), took.Microseconds()
	l.mu.Unlock()
}
