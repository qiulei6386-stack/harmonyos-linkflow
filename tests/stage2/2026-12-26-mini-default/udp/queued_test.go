package proof

import (
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

// Pause only callback dispatch. This models the old AfterFunc/Reset
// pattern without relying on a race between runnable goroutines.
func TestQueuedReset(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ready, release, closed := make(chan struct{}), make(chan struct{}), make(chan struct{})
		end := sync.OnceFunc(func() { close(closed) })
		timer := time.AfterFunc(30*time.Second, func() { close(ready); <-release; end() })
		defer timer.Stop()
		<-ready
		if timer.Reset(30 * time.Second) {
			t.Fatal("callback was not in flight")
		}
		close(release)
		synctest.Wait()
		select {
		case <-closed:
			t.Fatal("old callback closed the flow despite Reset")
		default:
		}
	})
}
