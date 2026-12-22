//go:build go1.25

package engine

import (
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

func TestTrafficWakeTellsTransfersFromTrickle(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var w trafficWake
		var fired atomic.Int32
		arm := func() { w.set(func() { fired.Add(1) }) }
		w.note(10 * trafficWakeBytes)
		synctest.Wait()
		if fired.Load() != 0 {
			t.Fatal("an unarmed meter fired")
		}
		// Eight locked hours of push traffic: 200 KiB every 15 seconds is 384 MB and still not one transfer.
		arm()
		for range 8 * 240 {
			for range 200 {
				w.note(1024)
			}
			time.Sleep(15 * time.Second)
		}
		// A steady 16 kB/s audio stream is served well in the sleep profile too.
		for range 3600 {
			w.note(16000)
			time.Sleep(time.Second)
		}
		if fired.Load() != 0 {
			t.Fatal("background trickle was taken for a transfer")
		}
		// A download: noticed within its first MiB, once, however long it goes on.
		for range 5000 {
			w.note(1400)
		}
		synctest.Wait()
		if fired.Load() != 1 {
			t.Fatalf("a transfer fired %d times", fired.Load())
		}
		arm()
		w.note(trafficWakeBytes - 1)
		w.set(nil)
		w.note(1)
		arm()
		w.note(trafficWakeBytes - 1)
		synctest.Wait()
		if fired.Load() != 1 {
			t.Fatal("bytes counted before a disarm leaked into the next sleep")
		}
	})
}
