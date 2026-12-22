//go:build singbox && go1.25

package engine

import (
	"syscall"
	"testing"
	"testing/synctest"
	"time"
)

// Exercise the actual read loop with only the descriptor read replaced.
// The stub returns one successful read just beyond the one-second window.
func TestRecordedMiniRetry(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		m := &miniInstance{stopped: make(chan struct{}), readerDone: make(chan struct{})}
		m.alive.Store(true)
		start := time.Now()
		var success time.Time
		retries := -1 // omit the initial read
		data := make(chan time.Duration, 1)
		miniReplayRead = func(b []byte) (int, error) {
			now := time.Now()
			if now.Sub(start) <= time.Second {
				retries++
				return 0, syscall.ENOBUFS
			}
			if success.IsZero() {
				success = now
				b[0] = 0x60
				return 1, nil
			}
			if now.After(success) {
				data <- now.Sub(success)
			}
			return 0, syscall.EAGAIN
		}
		defer func() { miniReplayRead = nil }()
		go m.readPackets()
		reset := <-data
		synctest.Wait()
		atStop := time.Now()
		close(m.stopped)
		<-m.readerDone
		if reset != 10*time.Millisecond || time.Since(atStop) != 0 || m.txPackets.Load() != 1 || m.txErrors.Load() != 0 {
			t.Fatal("unexpected retry reset, shutdown latency or read counters")
		}
		t.Logf("waits_in_1s=%d reset_ms=%d stop_ms=%d", retries, reset.Milliseconds(), time.Since(atStop).Milliseconds())
		if retries != miniReplayExpected {
			t.Fatalf("got %d waits, expected %d", retries, miniReplayExpected)
		}
	})
}
