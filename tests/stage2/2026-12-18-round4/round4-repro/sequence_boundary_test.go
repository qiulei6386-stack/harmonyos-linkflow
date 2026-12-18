package engine

import (
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// Temporarily pause a new stream in Register just after its sequence number is issued.
// No real traffic. The in-memory test stream uses the repository's original simDuplexStream.
func TestSupplementInflightRegisterAtCutoff(t *testing.T) {
	for _, reason := range []ConnCloseReason{CloseReasonOffline, CloseReasonNetworkReset, CloseReasonCoreStop} {
		t.Run(string(reason), func(t *testing.T) {
			reg := NewConnectionRegistry(DefaultHalfCloseLinger)
			issued, release := make(chan struct{}), make(chan struct{})
			var once sync.Once
			reg.nowFn = func() time.Time {
				once.Do(func() { close(issued); <-release })
				return time.Now()
			}
			result := make(chan *simDuplexStream, 1)
			go func() { result <- startSimDuplexStream(reg) }()
			<-issued
			cutoff := reg.CurrentSeq()
			closed := reg.CloseAllBefore(cutoff, reason)
			close(release)
			s := <-result
			snap := reg.Snapshot()
			t.Logf("reason=%s seq=%d cutoff=%d removedBySweep=%d activeAfterRegistration=%d", reason, s.entry.seq, cutoff, closed, snap.ActiveTotal)
			if s.entry.seq <= cutoff && snap.ActiveTotal != 0 {
				t.Errorf("issued-at-cutoff connection missed cleanup")
			}
			reg.CloseAll(CloseReasonCoreStop)
			s.closeOutboundOnly()
			s.waitAllExited(t)
			if reg.Snapshot().ActiveTotal != 0 {
				t.Fatal("supplement cleanup failed")
			}
		})
	}
}

// A registry boundary check for one close record while two sweeps overlap.
func TestSupplementOverlappingSweeps(t *testing.T) {
	r := NewConnectionRegistry(DefaultHalfCloseLinger)
	e := r.Register(ConnKindStream, nil, nil)
	called := make(chan struct{})
	release := make(chan struct{})
	var hits atomic.Int32
	e.AttachCloseFn(func() {
		if hits.Add(1) == 1 {
			close(called)
			<-release
		}
		e.RecordClosed(CloseReasonNormal)
	})
	done := make(chan struct{})
	go func() { defer close(done); r.CloseAll(CloseReasonOffline) }()
	<-called
	r.CloseAll(CloseReasonCoreStop)
	close(release)
	<-done
	s := r.Snapshot()
	t.Logf("callbackInvocations=%d closeRecords=%d remaining=%d", hits.Load(), s.Stream.Closed, s.ActiveTotal)
	if s.Stream.Closed != 1 || s.ActiveTotal != 0 {
		t.Fatal("close accounting inconsistent")
	}
}
