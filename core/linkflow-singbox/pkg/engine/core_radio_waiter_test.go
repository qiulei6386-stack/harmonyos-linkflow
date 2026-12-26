//go:build singbox

package engine

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"sync"
	"sync/atomic"
	"time"
)

type radioPhase struct{ name atomic.Value }

func (p *radioPhase) set(s string) { p.name.Store(s) }
func (p *radioPhase) get() string  { return p.name.Load().(string) }

type radioStats struct {
	attempted, sent, echoed, read, write, late, mismatch, offline, redials, dialErrors int
}

func (s *radioStats) add(v radioStats) {
	s.attempted += v.attempted
	s.sent += v.sent
	s.echoed += v.echoed
	s.read += v.read
	s.write += v.write
	s.late += v.late
	s.mismatch += v.mismatch
	s.offline += v.offline
	s.redials += v.redials
	s.dialErrors += v.dialErrors
}

// Each generation owns its reader and echo channel. A timeout on an old
// generation must never close the replacement or consume its registration.
type radioGeneration struct {
	net.Conn
	id      uint64
	seq     uint64 // one message at a time, owned by the sender
	ack     chan time.Time
	pending atomic.Pointer[[200]byte]
}

func newRadioGeneration(c net.Conn, id uint64) *radioGeneration {
	return &radioGeneration{Conn: c, id: id, ack: make(chan time.Time, 1)}
}

func (g *radioGeneration) frame(seq uint64) (b [200]byte) {
	binary.BigEndian.PutUint64(b[:], g.id)
	binary.BigEndian.PutUint64(b[8:], seq)
	// A queued frame from before the send cannot predict the next challenge.
	rand.Read(b[len(b)-16:])
	return
}

const radioTimeout = 5 * time.Second

type radioWaiter struct {
	slot   int
	start  time.Time
	phase  *radioPhase
	dial   func(context.Context) (net.Conn, error)
	marker atomic.Value // stores func(string)

	ctx     context.Context
	cancel  context.CancelFunc
	done    chan struct{}
	mu      sync.Mutex
	current *radioGeneration
	stats   radioStats
}

func newRadioWaiter(c net.Conn, slot int, start time.Time, phase *radioPhase, dial func(context.Context) (net.Conn, error)) *radioWaiter {
	ctx, cancel := context.WithCancel(context.Background())
	g := newRadioGeneration(c, 1)
	w := &radioWaiter{ctx: ctx, cancel: cancel, done: make(chan struct{}), slot: slot, start: start, phase: phase, dial: dial, current: g}
	go w.run(g)
	return w
}

func (w *radioWaiter) event(g *radioGeneration, action string, elapsed time.Duration) {
	var id uint64
	if g != nil {
		id = g.id
	}
	fmt.Printf("radio-event phase=%s at_ms=%d slot=%d gen=%d action=%s elapsed_ms=%d\n", w.phase.get(), time.Since(w.start).Milliseconds(), w.slot, id, action, elapsed.Milliseconds())
}

func (w *radioWaiter) stop() {
	w.cancel()
	w.mu.Lock()
	g := w.current
	w.current = nil
	w.mu.Unlock()
	if g != nil {
		g.Close()
	}
	<-w.done
}

// The first failure retires the generation. In particular, a Read that
// unblocks because the probe closed its socket isn't another disconnect.
func (w *radioWaiter) retire(g *radioGeneration, reason string, elapsed time.Duration) {
	w.mu.Lock()
	if w.current != g || w.ctx.Err() != nil {
		w.mu.Unlock()
		return
	}
	w.current = nil
	switch reason {
	case "timeout-close":
		w.stats.late++
	case "read-loss":
		w.stats.read++
	case "write-loss":
		w.stats.write++
	case "mismatch":
		w.stats.mismatch++
	}
	w.mu.Unlock()
	w.event(g, reason, elapsed)
	g.Close()
}

// Register before publishing a new generation. Sequence zero is reserved
// for this exchange and cannot acknowledge a real message.
func (w *radioWaiter) reconnect(id uint64) *radioGeneration {
	for w.ctx.Err() == nil {
		if mark, ok := w.marker.Load().(func(string)); ok {
			mark("an application connects again")
		}
		began := time.Now()
		c, err := w.dial(w.ctx)
		if err == nil {
			release := context.AfterFunc(w.ctx, func() { c.Close() })
			g := newRadioGeneration(c, id)
			err = c.SetDeadline(time.Now().Add(radioTimeout))
			b := g.frame(0)
			if err == nil {
				_, err = c.Write(b[:])
			}
			var reply [200]byte
			if err == nil {
				_, err = io.ReadFull(c, reply[:])
			}
			if err == nil && b != reply {
				err = fmt.Errorf("registration mismatch")
			}
			if err == nil {
				err = c.SetDeadline(time.Time{})
			}
			release()
			w.mu.Lock()
			if err == nil && w.ctx.Err() == nil {
				w.stats.redials++
				w.current = g
				w.mu.Unlock()
				w.event(g, "reconnected", time.Since(began))
				return g
			}
			w.mu.Unlock()
			c.Close()
		}
		if w.ctx.Err() != nil {
			break
		}
		w.mu.Lock()
		w.stats.dialErrors++
		w.mu.Unlock()
		w.event(nil, "redial-failed", time.Since(began))
		select {
		case <-w.ctx.Done():
			return nil
		case <-time.After(time.Second):
		}
	}
	return nil
}

func (w *radioWaiter) run(g *radioGeneration) {
	defer close(w.done)
	for g != nil {
		for {
			began := time.Now()
			var reply [200]byte
			_, err := io.ReadFull(g, reply[:])
			if err != nil {
				w.retire(g, "read-loss", time.Since(began))
				break
			}
			if expected := g.pending.Swap(nil); expected == nil || reply != *expected {
				w.retire(g, "mismatch", time.Since(began))
				break
			}
			select {
			case g.ack <- time.Now():
			default:
				w.retire(g, "mismatch", time.Since(began))
				goto ended
			}
		}
	ended:
		close(g.ack)
		g = w.reconnect(g.id + 1)
	}
}

func (w *radioWaiter) message() {
	w.mu.Lock()
	g := w.current
	w.stats.attempted++
	if g == nil {
		w.stats.offline++
	}
	w.mu.Unlock()
	if g == nil {
		w.event(nil, "offline", 0)
		return
	}
	began := time.Now()
	due := began.Add(radioTimeout)
	g.seq++
	frame := g.frame(g.seq)
	err := g.SetWriteDeadline(due)
	if err == nil {
		g.pending.Store(&frame)
		_, err = g.Write(frame[:])
	}
	if err != nil {
		reason := "write-loss"
		if e, ok := err.(net.Error); ok && e.Timeout() {
			reason = "timeout-close"
		}
		w.retire(g, reason, time.Since(began))
		return
	}
	w.mu.Lock()
	w.stats.sent++
	w.mu.Unlock()
	// Use the reader's timestamp even if this goroutine wasn't scheduled until later.
	var at time.Time
	var ok bool
	select {
	case at, ok = <-g.ack:
	case <-time.After(time.Until(due)):
		select {
		case at, ok = <-g.ack:
		default:
			w.retire(g, "timeout-close", time.Since(began))
			return
		}
	}
	if !ok {
		return
	}
	if at.After(due) {
		w.retire(g, "timeout-close", at.Sub(began))
		return
	}
	w.mu.Lock()
	w.stats.echoed++
	w.mu.Unlock()
	w.event(g, "echo", at.Sub(began))
}
