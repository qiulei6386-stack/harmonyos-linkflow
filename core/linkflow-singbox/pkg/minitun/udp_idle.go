//go:build singbox

package minitun

import (
	"net"
	"sync"
	"time"
)

// One monotonic clock and one timer for both directions. The deadline
// changes on every read. During bursts the timer may fire slightly early;
// it must check the latest deadline before closing either endpoint.
type udpIdle struct {
	mu                sync.Mutex
	timer             *time.Timer
	since             time.Time
	limit, due, armed time.Duration
	local, remote     net.Conn
	once              sync.Once
	warm              uint8
}

func (u *udpIdle) start(limit time.Duration, local, remote net.Conn) {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.since, u.limit, u.due, u.armed = time.Now(), limit, limit, limit
	u.local, u.remote = local, remote
	u.timer = time.AfterFunc(limit, u.expire)
}

func (u *udpIdle) stop() {
	u.once.Do(func() {
		u.mu.Lock()
		u.timer.Stop()
		u.timer = nil
		u.mu.Unlock()
		u.local.Close()
		u.remote.Close()
	})
}

func (u *udpIdle) moved() bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.timer == nil {
		return false
	}
	now := time.Since(u.since)
	if now >= u.due {
		return false
	}
	u.due = now + u.limit
	// Keep a short request/reply on one expiry wake. After that move
	// the runtime timer at most once per second of continuous traffic.
	if u.warm < 2 || u.due-u.armed >= time.Second {
		if u.warm < 2 {
			u.warm++
		}
		u.armed = u.due
		u.timer.Reset(u.limit)
	}
	return true
}

func (u *udpIdle) expire() {
	u.mu.Lock()
	if u.timer == nil {
		u.mu.Unlock()
		return
	}
	if left := u.due - time.Since(u.since); left > 0 {
		// Reset does not revoke a callback that has already been queued.
		// Another callback or moved may have armed the current deadline.
		if u.armed < u.due {
			u.armed = u.due
			u.timer.Reset(left)
		}
		u.mu.Unlock()
		return
	}
	u.mu.Unlock()
	u.stop()
}
