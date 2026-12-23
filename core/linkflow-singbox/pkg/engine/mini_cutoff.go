package engine

import (
	"os"
	"sync"
	"time"
)

// miniCutoff is the deadline of one direction of a stream whose library has none. As on a socket, one that passes
// between two calls only fails the calls made until it is moved. One that passes during a call can stop that call only
// by ending the whole flow, and then it stays passed. There is a timer only while a call with a deadline waits.
type miniCutoff struct {
	end func() // ends the flow

	mu      sync.Mutex
	until   time.Time
	calls   int
	timer   *time.Timer
	stopped bool // it has ended the flow
}

func (d *miniCutoff) set(t time.Time) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.until = t
	d.armLocked()
}

// begin is called before a call that may wait, and finish after it.
func (d *miniCutoff) begin() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.stopped || d.passedLocked() {
		return os.ErrDeadlineExceeded
	}
	d.calls++
	d.armLocked()
	return nil
}

func (d *miniCutoff) finish() (stopped bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.calls--
	d.armLocked()
	return d.stopped
}

func (d *miniCutoff) passedLocked() bool { return !d.until.IsZero() && !time.Now().Before(d.until) }

func (d *miniCutoff) armLocked() {
	if d.timer != nil {
		d.timer.Stop()
		d.timer = nil
	}
	if d.calls > 0 && !d.until.IsZero() && !d.stopped {
		d.timer = time.AfterFunc(time.Until(d.until), d.fire)
	}
}

func (d *miniCutoff) fire() {
	d.mu.Lock()
	over := d.calls > 0 && !d.stopped && d.passedLocked()
	d.stopped = d.stopped || over
	d.mu.Unlock()
	if over {
		d.end()
	}
}
