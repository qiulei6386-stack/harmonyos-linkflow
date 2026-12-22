//go:build singbox && go1.25

package engine

import (
	"testing"
	"testing/synctest"
	"time"
)

func TestMiniReadRetryBudget(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var r miniReadRetry
		stopped := make(chan struct{})
		start := time.Now()
		completed := 0
		prev := start
		for time.Since(start) < time.Second {
			first := r.timer
			if !r.wait(stopped) {
				t.Fatal("unexpected stop")
			}
			if first != nil && first != r.timer {
				t.Fatal("allocated another timer")
			}
			want := time.Duration(10<<min(completed, 3)) * time.Millisecond
			if got := time.Since(prev); got != want {
				t.Fatalf("delay %v, want %v", got, want)
			}
			if time.Since(start) <= time.Second {
				completed++
			}
			prev = time.Now()
		}
		if completed != 14 {
			t.Fatalf("got %d retries in one second", completed)
		}
		r.delay = 0 // the next successful read clears the error streak
		if !r.wait(stopped) || time.Since(prev) != 10*time.Millisecond {
			t.Fatal("retry did not reset")
		}
		// After a completed wait, no periodic callback or buffered tick remains.
		time.Sleep(time.Hour)
		select {
		case <-r.timer.C:
			t.Fatal("timer still armed")
		default:
		}
	})
}

func TestMiniReadRetryStopsImmediately(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var r miniReadRetry
		stopped := make(chan struct{})
		done := make(chan bool, 1)
		for range 3 {
			r.wait(stopped)
		}
		start := time.Now()
		go func() { done <- r.wait(stopped) }()
		synctest.Wait()
		close(stopped)
		if <-done || time.Since(start) != 0 {
			t.Fatal("reader waited after stop")
		}
		time.Sleep(time.Hour)
		select {
		case <-r.timer.C:
			t.Fatal("stop left a timer armed")
		default:
		}
	})
}
