package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"slices"
	"sync"
	"sync/atomic"
	"time"
)

// AnyTLS runs one flow at a time over a TLS connection to its node and keeps the connection for a next flow. The
// framing is sing-anytls's own (mini_anytls_singbox.go); this file decides which connections are kept. The library's
// pool looks for idle ones every 30 seconds for as long as it exists, flows or not. Here:
//
//   - A connection waits miniAnyTLSIdle for a next flow, or as keepIdle says. One timer closes those whose time is up;
//     without a waiting connection there is none.
//   - Waiting time is measured on the wall clock. Go's monotonic clock stops while the device sleeps, the server's
//     and the NAT's do not, and a connection they forgot would hold up the first request after waking.
//   - A connection is kept only if its flow heard something. That shows that it works, and that the library is done
//     setting it up: it notes the server's version without a lock and reads it when the next flow starts.
//   - A waiting connection that turns out to be gone costs a flow nothing: the next one, or a new one, is used
//     before any of the client's data has left.
//   - One that was lost without a word holds up a flow, for the library's three seconds. Those that had been waiting then are
//     most likely lost as well, and are not used once the node owes an acknowledgement on another one.
const (
	miniAnyTLSIdle    = 10 * time.Second
	miniAnyTLSMaxIdle = 8
	// The library puts what it is given into one frame, whose length has 16 bits.
	miniAnyTLSFrame = 32 << 10
)

var errMiniAnyTLSDial = errors.New("anytls: node connection failed")

// miniAnyTLSLink is one connection the node has been logged in to.
type miniAnyTLSLink interface {
	// open starts a flow, to be called only when the one before has been closed. An empty target asks for UDP.
	open(target string) (net.Conn, error)
	alive() bool
	owes() time.Duration // for how long the node has not acknowledged what was sent, 0 if it has, or may only be slow
	close()              // tells the server
	abort()              // drops the socket, from anywhere and at any time
}

type miniAnyTLSWaiting struct {
	miniAnyTLSLink
	since time.Time // without its monotonic part
}

func (w miniAnyTLSWaiting) expired(now time.Time, limit time.Duration) bool {
	age := now.Sub(w.since)
	return age < 0 || age >= limit
}

// miniAnyTLSOutbound is one AnyTLS node.
type miniAnyTLSOutbound struct {
	server  miniServer
	dial    miniVLESSDialFunc
	login   func(context.Context, net.Conn) (miniAnyTLSLink, error)
	packets func(conn net.Conn, target string) net.Conn // UDP datagrams over a flow opened for them
	now     func() time.Time
	silent  func() time.Duration // for how long the node owes an acknowledgement on any connection; may be nil

	mu      sync.Mutex
	closed  bool
	idle    time.Duration
	epoch   uint64              // advances with the network; a connection of an earlier one is not kept
	waiting []miniAnyTLSWaiting // the longest waiting first
	timer   *time.Timer         // nil when nothing waits
}

func newMiniAnyTLSPool(server miniServer, dial miniVLESSDialFunc, login func(context.Context, net.Conn) (miniAnyTLSLink, error),
	packets func(net.Conn, string) net.Conn) *miniAnyTLSOutbound {
	return &miniAnyTLSOutbound{server: server, dial: dial, login: login, packets: packets, now: time.Now, idle: miniAnyTLSIdle}
}

func (o *miniAnyTLSOutbound) clock() time.Time { return o.now().Round(0) }

// take returns the connection that waited least, or none, and the epoch that connection or a new one belongs to.
func (o *miniAnyTLSOutbound) take() (miniAnyTLSLink, uint64, error) {
	if o.silent != nil {
		if silent := o.silent(); silent > 0 {
			o.gone(o.clock().Add(-silent))
		}
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	if o.closed {
		return nil, 0, net.ErrClosed
	}
	var found miniAnyTLSLink
	for now := o.clock(); found == nil && len(o.waiting) > 0; {
		last := o.waiting[len(o.waiting)-1]
		// Clear the removed slot too: the pool outlives every TLS session it held.
		o.waiting = slices.Delete(o.waiting, len(o.waiting)-1, len(o.waiting))
		if !last.expired(now, o.idle) && last.alive() && last.owes() == 0 {
			found = last.miniAnyTLSLink
		} else {
			go last.abort()
		}
	}
	o.rest()
	return found, o.epoch, nil
}

// rest runs with mu held.
func (o *miniAnyTLSOutbound) rest() {
	if len(o.waiting) == 0 && o.timer != nil {
		o.timer.Stop()
		o.timer = nil
	}
}

// gone: a connection has been silent since then, and is lost. Those that had been waiting are dropped.
func (o *miniAnyTLSOutbound) gone(since time.Time) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.waiting = slices.DeleteFunc(o.waiting, func(w miniAnyTLSWaiting) bool {
		old := w.since.Before(since)
		if old {
			go w.abort()
		}
		return old
	})
	o.rest()
}

func (o *miniAnyTLSOutbound) release(link miniAnyTLSLink, epoch uint64) {
	if silent := link.owes(); silent > 0 {
		o.gone(o.clock().Add(-silent))
		link.abort()
	}
	o.mu.Lock()
	kept := !o.closed && epoch == o.epoch && link.alive()
	if kept {
		o.waiting = append(o.waiting, miniAnyTLSWaiting{link, o.clock()})
		if len(o.waiting) > miniAnyTLSMaxIdle {
			go o.waiting[0].close()
			o.waiting = slices.Delete(o.waiting, 0, 1)
		}
		if o.timer == nil {
			o.arm(o.idle)
		}
	}
	o.mu.Unlock()
	if !kept {
		link.abort()
	}
}

// arm runs with mu held.
func (o *miniAnyTLSOutbound) arm(d time.Duration) {
	var timer *time.Timer
	timer = time.AfterFunc(d, func() {
		o.mu.Lock()
		defer o.mu.Unlock()
		if o.timer != timer {
			return // stopped too late
		}
		o.timer = nil
		o.expire()
	})
	o.timer = timer
}

// expire closes those whose time is up, with mu held and no timer running. Those that would be due within a second go too:
// one wake-up instead of several.
func (o *miniAnyTLSOutbound) expire() {
	now, due := o.clock(), 0
	for due < len(o.waiting) && o.waiting[due].expired(now, o.idle-time.Second) {
		go o.waiting[due].close()
		due++
	}
	o.waiting = slices.Delete(o.waiting, 0, due)
	if len(o.waiting) > 0 {
		o.arm(o.idle - now.Sub(o.waiting[0].since))
	}
}

// keepIdle sets for how long a connection waits for a next flow, also those that are waiting now. 0: as usual.
func (o *miniAnyTLSOutbound) keepIdle(d time.Duration) {
	if d == 0 {
		d = miniAnyTLSIdle
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	o.idle = d
	if o.timer != nil {
		o.timer.Stop()
		o.timer = nil
		o.expire()
	}
}

// moved gives up the waiting connections: they belong to a network that is gone. The engine has ended the flows.
func (o *miniAnyTLSOutbound) moved() {
	o.mu.Lock()
	o.epoch++
	waiting := o.waiting
	o.waiting = nil
	o.rest()
	o.mu.Unlock()
	for _, w := range waiting {
		w.abort()
	}
}

func (o *miniAnyTLSOutbound) close() {
	o.mu.Lock()
	o.closed = true
	o.mu.Unlock()
	o.moved()
}

// connect is the mini-box proxy DialFunc.
func (o *miniAnyTLSOutbound) connect(ctx context.Context, network, address string) (net.Conn, error) {
	if network != "tcp" && network != "udp" {
		return nil, errMiniVLESSTarget
	}
	target, err := miniVLESSTarget(address)
	if err != nil {
		return nil, err
	}
	first := target
	if network == "udp" {
		first = ""
	}
	ctx, cancel := context.WithTimeout(ctx, miniVLESSDialTimeout)
	defer cancel()
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		link, epoch, err := o.take()
		if err != nil {
			return nil, err
		}
		waited, began := link != nil, o.clock()
		if !waited {
			if link, err = o.reach(ctx); err != nil {
				return nil, err
			}
		}
		stop := context.AfterFunc(ctx, link.abort)
		conn, err := link.open(first)
		if !stop() {
			link.abort()
			return nil, ctx.Err()
		}
		if err != nil {
			link.abort()
			if waited {
				continue
			}
			return nil, errMiniAnyTLSDial
		}
		f := &miniAnyTLSFlow{Conn: conn, out: o, link: link, epoch: epoch, began: began}
		if network == "udp" {
			return newMiniVLESSDatagram(o.packets(f, target), miniAnyTLSAbort{f}, target), nil
		}
		return &miniTailStream{miniVLESSStream: &miniVLESSStream{Conn: f, raw: miniAnyTLSAbort{f}}}, nil
	}
}

// reach makes a new connection. A dial that is cancelled or takes too long closes the socket, whatever it was doing.
func (o *miniAnyTLSOutbound) reach(ctx context.Context) (miniAnyTLSLink, error) {
	raw, err := o.dial(ctx, "tcp", o.server.String())
	if raw == nil || err != nil {
		if raw != nil {
			_ = raw.Close()
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errMiniAnyTLSDial
	}
	stop := context.AfterFunc(ctx, func() { _ = raw.Close() })
	link, err := o.login(ctx, raw)
	if stop() && err == nil {
		return link, nil
	}
	_ = raw.Close()
	if err == nil {
		link.abort()
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return nil, errMiniAnyTLSDial
}

// miniAnyTLSFlow is one flow on its connection. Closing it gives the connection back; an abort ends both. An abort
// that comes later must not touch the connection: it may carry another flow by then.
type miniAnyTLSFlow struct {
	net.Conn
	out   *miniAnyTLSOutbound
	link  miniAnyTLSLink
	epoch uint64
	began time.Time

	heard    atomic.Bool
	ended    atomic.Bool
	mu       sync.Mutex
	returned bool
}

// Read tells the two ends of a flow apart, which the library reports alike: the server ended it, or the connection
// broke under it.
func (f *miniAnyTLSFlow) Read(p []byte) (int, error) {
	n, err := f.Conn.Read(p)
	if n > 0 {
		f.heard.Store(true)
	}
	if n > 0 || err == nil || !errors.Is(err, net.ErrClosed) && !errors.Is(err, io.ErrClosedPipe) {
		return n, err
	}
	switch {
	case f.ended.Load():
		return 0, net.ErrClosed
	case f.link.alive():
		f.heard.Store(true)
		return 0, io.EOF
	}
	since := f.began
	if f.heard.Load() {
		since = f.out.clock().Add(-time.Second) // whatever has been used within the last second works
	}
	f.out.gone(since) // before anybody can ask again
	return 0, io.ErrUnexpectedEOF
}

func (f *miniAnyTLSFlow) Write(p []byte) (int, error) {
	sent := 0
	for sent < len(p) {
		if f.ended.Load() {
			return sent, net.ErrClosed
		}
		n, err := f.Conn.Write(p[sent:min(len(p), sent+miniAnyTLSFrame)])
		if sent += n; err != nil {
			return sent, err
		}
	}
	return sent, nil
}

func (f *miniAnyTLSFlow) Close() error {
	if f.ended.Swap(true) {
		return nil
	}
	err := f.Conn.Close() // may wait for a path that is dead; an abort ends that
	if errors.Is(err, net.ErrClosed) {
		err = nil // the server was first
	}
	if !f.heard.Load() {
		f.link.abort()
	}
	f.mu.Lock()
	f.returned = true
	f.mu.Unlock()
	f.out.release(f.link, f.epoch)
	return err
}

type miniAnyTLSAbort struct{ *miniAnyTLSFlow }

func (a miniAnyTLSAbort) Close() error {
	a.ended.Store(true)
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.returned {
		a.link.abort()
	}
	return nil
}
