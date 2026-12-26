//go:build singbox

package engine

import (
	"testing"
	"testing/synctest"
	"time"
)

// While the phone is locked, connections that wait for a next request end sooner, those that were waiting already as well.
func TestAnyTLSConnectionsWaitAsTold(t *testing.T) {
	const locked = 2 * time.Second
	synctest.Test(t, func(t *testing.T) {
		f := &fakeAnyTLS{}
		o := f.outbound()
		living := func(after time.Duration, want int) {
			t.Helper()
			time.Sleep(after)
			synctest.Wait()
			if got := f.living(); got != want {
				t.Errorf("%d connections, want %d", got, want)
			}
		}
		a, b, used := anyTLSFlow(t, o, "tcp"), anyTLSFlow(t, o, "tcp"), anyTLSFlow(t, o, "tcp")
		_ = a.Close()
		living(4*time.Second, 3)
		_ = b.Close()
		living(500*time.Millisecond, 3)
		o.keepIdle(locked) // the one has waited for longer, the other has not
		living(0, 2)
		living(locked-501*time.Millisecond, 2)
		living(2*time.Millisecond, 1)
		living(time.Hour, 1) // in use
		_ = used.Close()
		living(locked-time.Millisecond, 1)
		living(2*time.Millisecond, 0)
		if o.timer != nil || len(o.waiting) != 0 {
			t.Errorf("a timer runs for %d connections", len(o.waiting))
		}

		// Unlocked: as before, also for one that waits already.
		_ = anyTLSFlow(t, o, "tcp").Close()
		living(time.Second, 1)
		o.keepIdle(0)
		living(miniAnyTLSIdle-time.Second-time.Millisecond, 1)
		living(2*time.Millisecond, 0)
		o.keepIdle(locked)
		o.keepIdle(0) // nothing waits: nothing to do
		living(time.Minute, 0)
	})
}

func TestQUICConnectionLingersAsTold(t *testing.T) {
	const locked = 2 * time.Second
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		o := f.outbound(t, "203.0.113.1")
		open := func() interface{ Close() error } {
			t.Helper()
			c, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
			if err != nil {
				t.Fatal(err)
			}
			return c
		}
		closed := func(after time.Duration, clients, want int) {
			t.Helper()
			time.Sleep(after)
			synctest.Wait()
			if all := f.clients(); len(all) != clients || int(all[len(all)-1].closed.Load()) != want {
				t.Errorf("%d connections, the last closed %d times; want %d and %d", len(all), all[len(all)-1].closed.Load(), clients, want)
			}
		}
		_ = open().Close()
		closed(500*time.Millisecond, 1, 0)
		o.setAsleep(true, locked)
		closed(locked-501*time.Millisecond, 1, 0)
		closed(2*time.Millisecond, 1, 1)

		_ = open().Close()
		closed(locked+time.Millisecond, 2, 1)
		o.setAsleep(false, 0)
		_ = open().Close()
		closed(5*time.Second, 3, 0)
		o.setAsleep(true, locked) // for longer than that already
		closed(0, 3, 1)

		used := open() // nothing ends it, locked or not
		o.setAsleep(false, 0)
		o.setAsleep(true, locked)
		closed(20*time.Second, 4, 0) // not for longer: here nothing keeps it alive
		_ = used.Close()
		again := open() // just in time
		closed(3*time.Second, 4, 0)
		_ = again.Close()
		o.setAsleep(false, 0)
		closed(miniQUICLinger-time.Millisecond, 4, 0)
		closed(2*time.Millisecond, 4, 1)
		if o.linger != nil {
			t.Error("a timer is left")
		}
		o.close()
		o.setAsleep(true, locked)
	})
}

// A burst of packets may reach the check at the same moment. The packets
// which sampled time before the winner must not start another round.
func TestMiniOneSleepCheckPerBurst(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var s miniSleep
		s.asleep.Store(true)
		s.next(time.Now())
		time.Sleep(miniKeepAlive.Idle)
		observed := time.Now()
		time.Sleep(time.Millisecond)
		if _, direct, due := s.claimCheck(time.Now()); !due || direct {
			t.Fatalf("first packet: direct=%v due=%v", direct, due)
		}
		want := s.due.Load()
		for range 32 {
			go func() {
				if _, _, due := s.claimCheck(observed); due {
					t.Error("claimed twice with an older sample")
				}
			}()
		}
		synctest.Wait()
		if s.due.Load() != want {
			t.Fatal("another packet moved the deadline")
		}
		// A real clock reversal still starts a new interval.
		s.due.Add(int64(time.Hour))
		if _, _, due := s.claimCheck(time.Now()); !due {
			t.Fatal("clock reversal went unnoticed")
		}
		time.Sleep(miniKeepAlive.Idle)
		s.asleep.Store(false)
		if _, _, due := s.claimCheck(time.Now()); due {
			t.Fatal("claimed after unlock")
		}
	})
}
