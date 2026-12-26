//go:build singbox

package minitun

import (
	"context"
	"io"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

type udpIdlePeer struct {
	net.Conn
	closed atomic.Int32
}

func (p *udpIdlePeer) Close() error { p.closed.Add(1); return nil }

// Replay an early callback after progress and again after closure. A
// burst's last nanosecond must count even when the timer has not moved.
func TestUDPIdleLastRead(t *testing.T) {
	for _, limit := range []time.Duration{quicIdle, datagramIdle} {
		t.Run(limit.String(), func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				var a, b udpIdlePeer
				var u udpIdle
				u.start(limit, &a, &b)
				defer u.stop()
				for range 2 {
					time.Sleep(10 * time.Millisecond)
					if !u.moved() || !u.onDeadline() {
						t.Fatal("short flow not armed at its exact deadline")
					}
				}
				armed := u.armedDeadline()
				for range 500 {
					time.Sleep(time.Millisecond)
					if !u.moved() || armed != u.armedDeadline() {
						t.Fatal("reset per packet")
					}
				}
				time.Sleep(500 * time.Millisecond)
				if !u.moved() || !u.onDeadline() {
					t.Fatal("timer not updated on sustained traffic")
				}
				u.expire() // queued callback after Reset
				time.Sleep(250 * time.Millisecond)
				if !u.moved() || u.onDeadline() {
					t.Fatal("tail read lost")
				}
				time.Sleep(limit - time.Nanosecond)
				synctest.Wait()
				if a.closed.Load() != 0 || b.closed.Load() != 0 || !u.onDeadline() {
					t.Fatal("early expiry or failed re-arm")
				}
				time.Sleep(time.Nanosecond)
				synctest.Wait()
				u.expire()
				if u.moved() || u.timer != nil || a.closed.Load() != 1 || b.closed.Load() != 1 {
					t.Fatal("missed expiry or revived flow")
				}
			})
		})
	}
}

func TestUDPIdleDelayedCallback(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var a, b udpIdlePeer
		var u udpIdle
		u.start(quicIdle, &a, &b)
		defer u.stop()
		u.timer.Stop() // hold the expiry until a late read tries to re-arm
		time.Sleep(quicIdle)
		if u.moved() {
			t.Fatal("revived an expired flow")
		}
		u.expire()
		if a.closed.Load() != 1 || b.closed.Load() != 1 {
			t.Fatal("delayed expiry did not close")
		}
	})
}

func TestUDPIdleCancelDuringBurst(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		local, client := net.Pipe()
		remote, node := net.Pipe()
		defer client.Close()
		defer node.Close()
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		over := make(chan struct{})
		go func() { defer close(over); carryDatagrams(ctx, local, remote, quicIdle, nil) }()
		for i := range 6 {
			time.Sleep(10 * time.Millisecond)
			from, to := client, node
			if i%2 != 0 {
				from, to = to, from
			}
			go from.Write([]byte{byte(i)})
			var data [1]byte
			if _, err := io.ReadFull(to, data[:]); err != nil || data[0] != byte(i) {
				t.Fatal("lost burst", i, err)
			}
		}
		cancel()
		synctest.Wait()
		select {
		case <-over:
		default:
			t.Fatal("cancel waited for the idle deadline")
		}
	})
}

func TestUDPIdleCloseRace(t *testing.T) {
	var a, b udpIdlePeer
	var u udpIdle
	u.start(datagramIdle, &a, &b)
	var wg sync.WaitGroup
	for range 32 {
		wg.Go(func() { u.moved() })
		wg.Go(u.expire)
		wg.Go(u.stop)
	}
	wg.Wait()
	if u.timer != nil || u.moved() || a.closed.Load() != 1 || b.closed.Load() != 1 {
		t.Fatal("closure raced with progress")
	}
}

func (u *udpIdle) onDeadline() bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.due == u.armed
}

func (u *udpIdle) armedDeadline() time.Duration {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.armed
}
