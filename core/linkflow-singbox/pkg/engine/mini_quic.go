package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"
)

// Hysteria2 and TUIC carry every flow of a node over one QUIC connection. The protocols are sing-quic's own
// clients (mini_quic_singbox.go); this file decides how long such a connection lives and when it is given up,
// which the libraries leave to their defaults:
//
//   - It must be kept alive while flows use it, or its server and the NATs on the way forget it. The libraries
//     do so every 10 seconds from the first flow until the network changes. Here it is every 15 seconds at most,
//     or 25 while the phone is locked, and only while a flow is open: miniQUICLinger after the last one, or as setAsleep
//     says, the connection is closed.
//   - A connection whose path died silently (the device slept, a NAT forgot the mapping, the server restarted)
//     takes 30 seconds to time out, and every flow would wait on it. At the first signs of this new flows get a new
//     connection, and so do the lookups under way. Other flows keep the old one, in case it was only slow or the
//     network was away, until the node has answered on a new connection and the old one still gets no answer. If only
//     such flows are waiting, a new connection is opened to find that out.
//
// The linger is armed when the last flow ends, and a connection's timers run only while an answer is due and while it is
// open.
const (
	miniQUICKeepAlive = 15 * time.Second
	// Each time costs a phone in a pocket some ten seconds of its radio. Locked, a connection speaks as late as its server
	// permits: most wait for 30 seconds. Without an answer it does so again every second. The library repeats what was lost,
	// too, but after ever longer pauses.
	miniQUICKeepAliveLocked = 25 * time.Second
	miniQUICMargin          = 5 * time.Second
	miniQUICAgain           = time.Second
	// Where that was once not enough, it is as usual for so long: the phone is on its way through tunnels, or its processor
	// is suspended again and again.
	miniQUICCareful = time.Hour
	miniQUICLinger  = 10 * time.Second // below miniQUICKeepAlive: an unused connection is never kept alive
	// Kept alive, a working connection hears from its server well within this.
	miniQUICMaxQuiet = 25 * time.Second
	// A server acknowledges what it receives at once. This long without an answer is a dead path.
	miniQUICMaxUnanswered = 3 * time.Second
	// What is sent sooner after hearing something may be a bare acknowledgement, which gets no answer.
	miniQUICAckDelay = 200 * time.Millisecond
)

var errMiniQUICDial = errors.New("quic: node connection failed")

// miniQUICPath is what the packets of a session's current socket say about its path. The wall clock is meant:
// Go's monotonic clock stops while the device sleeps, the server's does not. A clock set by hand costs one
// extra handshake at most.
type miniQUICPath struct {
	remote atomic.Pointer[netip.AddrPort]
	heard  atomic.Int64 // when the last packet arrived, in nanoseconds; 0 until the node answers
	asked  atomic.Int64 // when the oldest packet that should have been answered left; 0 if none
	gaveUp atomic.Int64 // when the path was given up as dead; 0 if it was not, or has answered since

	// Set before the first packet, or left out.
	overdue  *time.Timer      // runs only while an answer is due, until dead is true
	answered func()           // the node answered on a new socket
	sparing  *miniQUICSparing // how often to speak; if there is none, the library keeps the connection alive

	mu    sync.Mutex
	line  *miniQUICLine // the established connection
	retry atomic.Int64  // when a probe due for a one-second retry went out; read without mu on the receive path
}

// miniQUICSparing says whether a node's connections speak as rarely as their server permits. The wall clock is meant.
type miniQUICSparing struct {
	locked  atomic.Bool  // the phone is, and its traffic is over
	careful atomic.Int64 // but not before then
}

func (s *miniQUICSparing) now() bool {
	return s.locked.Load() && time.Now().UnixNano() >= s.careful.Load()
}

// failed: a margin was too small.
func (s *miniQUICSparing) failed() { s.careful.Store(time.Now().Add(miniQUICCareful).UnixNano()) }

// miniQUICLine is an established connection, as far as keeping it alive goes.
type miniQUICLine struct {
	patience time.Duration // after how much silence its server ends it
	speak    func()        // sends something that says nothing, and that the server has to acknowledge
	next     *time.Timer
	spoke    int64 // the path's heard at that time: while it is the same, there was no answer
}

// pause is how long the connection may be silent.
func (l *miniQUICLine) pause(sparing bool) time.Duration {
	if sparing {
		return min(miniQUICKeepAliveLocked, max(l.patience-miniQUICMargin, l.patience/2))
	}
	return min(miniQUICKeepAlive, l.patience/2)
}

// keep keeps the connection that was established on this path alive until gone is done.
func (p *miniQUICPath) keep(gone context.Context, patience time.Duration, speak func()) {
	l := &miniQUICLine{patience: patience, speak: speak}
	p.mu.Lock()
	defer p.mu.Unlock()
	p.retry.Store(0)
	p.line, l.next = l, time.AfterFunc(l.pause(p.sparing.now()), func() { p.keepAlive(l) })
	context.AfterFunc(gone, func() {
		p.mu.Lock()
		defer p.mu.Unlock()
		l.next.Stop()
		if p.line == l {
			p.line = nil
			p.retry.Store(0)
		}
	})
}

// keepAlive speaks if the connection has been silent for long enough, and comes back when it may have been again.
func (p *miniQUICPath) keepAlive(l *miniQUICLine) {
	p.mu.Lock()
	if p.line != l {
		p.mu.Unlock()
		return
	}
	heard, sparing := p.heard.Load(), p.sparing.now()
	now := time.Now().UnixNano()
	silent, pause := time.Duration(now-heard), l.pause(sparing)
	if sparing && silent > pause+time.Second && heard != l.spoke { // the device was suspended, and its timers with it
		p.sparing.failed()
		sparing, pause = false, l.pause(false)
	}
	due, next := silent >= pause || silent < 0, pause-silent // less than 0: the clock was set back
	var retry int64
	if due {
		l.spoke, next = heard, pause
		if sparing && silent < l.patience {
			next, retry = miniQUICAgain, now
		}
	}
	p.retry.Store(retry)
	l.next.Reset(next)
	p.mu.Unlock()
	if due {
		l.speak()
	}
}

// used: the phone is used again. A connection that has been silent for long shows now whether it is still there.
func (p *miniQUICPath) used() {
	p.mu.Lock()
	defer p.mu.Unlock()
	l := p.line
	if l == nil {
		return
	}
	now := time.Now().UnixNano()
	if sent := p.retry.Load(); sent != 0 {
		if age := time.Duration(now - sent); age >= 0 && age < miniQUICAgain {
			return // already asking; the retry is still armed unless the answer arrives
		}
		l.next.Reset(0)
		return
	}
	// On unlock a fresh path needs only the remaining awake interval.
	// Avoid scheduling an immediate callback just to compute that delay.
	// A clock jump or an overdue path still calls keepAlive at once.
	silent := time.Duration(now - p.heard.Load())
	pause := l.pause(false)
	if silent >= 0 && silent < pause {
		l.next.Reset(pause - silent)
		return
	}
	l.next.Reset(0)
}

func (p *miniQUICPath) start(remote net.Addr) {
	p.heard.Store(0)
	p.gaveUp.Store(0)
	p.settle()
	p.remote.Store(nil)
	if remote != nil {
		if a, err := netip.ParseAddrPort(remote.String()); err == nil {
			p.remote.Store(&a)
		}
	}
}

// settle: no answer is due any more. The timer stops first: a packet that leaves right after asked is 0 starts it anew.
func (p *miniQUICPath) settle() {
	if p.asked.Load() == 0 {
		return
	}
	if p.overdue != nil {
		p.overdue.Stop()
	}
	p.asked.Store(0)
}

func (p *miniQUICPath) received(now time.Time) {
	first := p.heard.Swap(now.UnixNano()) == 0
	if p.gaveUp.Load() != 0 {
		p.gaveUp.Store(0)
	}
	p.settle()
	// Move the retry straight to the next keepalive while the device is already awake.
	// Ordinary traffic needs neither the lock nor a timer update.
	if p.retry.Load() != 0 {
		p.mu.Lock()
		if l := p.line; l != nil && p.retry.Load() != 0 && l.spoke != p.heard.Load() {
			p.retry.Store(0)
			l.next.Reset(time.Until(now.Add(l.pause(p.sparing.now()))))
		}
		p.mu.Unlock()
	}
	if first && p.answered != nil {
		p.answered()
	}
}

// unsure: something arrived on a path that was given up. It may be an answer, or word that the connection is unknown.
func (p *miniQUICPath) unsure(now time.Time) {
	p.heard.Store(now.UnixNano())
	p.settle()
}

func (p *miniQUICPath) sent(now time.Time) {
	if p.asked.Load() != 0 {
		return
	}
	heard := p.heard.Load()
	if now.UnixNano()-heard > int64(miniQUICAckDelay) && p.asked.CompareAndSwap(0, now.UnixNano()) && heard != 0 && p.overdue != nil {
		p.overdue.Reset(miniQUICMaxUnanswered + 10*time.Millisecond)
	}
}

// lost: the server said that it does not know the connection. A packet that proves otherwise still counts.
func (p *miniQUICPath) lost() {
	p.asked.Store(1)
	if p.overdue != nil {
		p.overdue.Reset(0)
	}
}

// dead reports whether a connection that once worked should get no more flows. One still being set up has its
// own time limit.
func (p *miniQUICPath) dead(now time.Time) bool {
	heard, asked, quiet := p.heard.Load(), p.asked.Load(), miniQUICMaxQuiet
	if p.sparing != nil { // locked, it has just spoken then, and waits for the answer
		quiet = miniQUICKeepAliveLocked + miniQUICMaxUnanswered
	}
	return heard != 0 && (now.UnixNano()-heard > int64(quiet) ||
		asked != 0 && now.UnixNano()-asked > int64(miniQUICMaxUnanswered))
}

// back reports whether a path that was given up works after all.
func (p *miniQUICPath) back(now time.Time) bool {
	return p.heard.Load() != 0 && p.gaveUp.Load() == 0 && !p.dead(now)
}

// silentSince reports whether the node has not surely answered here since it answered a new connection at that time.
func (p *miniQUICPath) silentSince(answered int64) bool {
	if gaveUp := p.gaveUp.Load(); gaveUp != 0 {
		return answered > gaveUp
	}
	return answered > p.heard.Load()
}

// miniQUICClient is one library client: it opens its QUIC connection with the first flow and shares it.
type miniQUICClient struct {
	stream  func(ctx context.Context, target string) (net.Conn, error)
	packets func(ctx context.Context) (net.PacketConn, error)
	close   func()
	// The largest datagram the protocol carries.
	maxDatagram int
}

type miniQUICSession struct {
	client  *miniQUICClient
	path    miniQUICPath
	flows   int  // guarded by the outbound's mu, like the next two
	retired bool // takes no new flows, and closes with its last one
	lookups map[*miniQUICFlow]struct{}
	closing sync.Once
}

func (s *miniQUICSession) close() { s.closing.Do(s.client.close) }

// miniQUICOutbound is one Hysteria2 or TUIC node.
type miniQUICOutbound struct {
	server miniServer
	dial   miniVLESSDialFunc
	open   func(socket func(context.Context) (net.Conn, error), path *miniQUICPath) (*miniQUICClient, error)
	failed func(host string, address netip.Addr) // tells the resolver of a named node; may be nil
	lookup func(context.Context) bool            // whether a flow leads to a resolver; may be nil
	now    func() time.Time

	mu       sync.Mutex
	closed   bool
	current  *miniQUICSession
	sessions map[*miniQUICSession]struct{} // current and retired
	heard    int64                         // when the node last answered on a new connection
	sparing  miniQUICSparing
	idle     time.Duration // how long an unused connection lingers
	unused   time.Time     // since when it does, on the wall clock
	linger   *time.Timer
	refused  func(began time.Time) // these two are the failover's, see nodePlace
	instead  func(context.Context) error
}

func (o *miniQUICOutbound) onRefusal(refused func(began time.Time)) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.refused = refused
}

func (o *miniQUICOutbound) leave(instead func(context.Context) error) {
	o.mu.Lock()
	o.instead = instead
	o.mu.Unlock()
	o.answered()
}

func (o *miniQUICOutbound) resume() {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.instead = nil
}

func newMiniQUICSessions(server miniServer, dial miniVLESSDialFunc,
	open func(func(context.Context) (net.Conn, error), *miniQUICPath) (*miniQUICClient, error)) *miniQUICOutbound {
	return &miniQUICOutbound{server: server, dial: dial, open: open, now: time.Now, sessions: map[*miniQUICSession]struct{}{}, idle: miniQUICLinger}
}

// acquire returns the session a new flow should use, with the flow counted.
func (o *miniQUICOutbound) acquire() (*miniQUICSession, error) {
	o.mu.Lock()
	defer o.mu.Unlock()
	if o.closed {
		return nil, net.ErrClosed
	}
	if o.linger != nil {
		o.linger.Stop()
		o.linger = nil
	}
	if s := o.current; s != nil && s.path.dead(o.now()) {
		o.giveUp(s)
	}
	if s := o.current; s == nil || s.path.heard.Load() == 0 {
		// The network was only away: an old connection may be back while the new one still waits for a first answer.
		for old := range o.sessions {
			if old.retired && old.path.back(o.now()) {
				if s != nil {
					o.retire(s)
				}
				old.retired, o.current = false, old
				break
			}
		}
	}
	if o.current == nil {
		s := &miniQUICSession{lookups: map[*miniQUICFlow]struct{}{}}
		s.path.answered, s.path.sparing = o.answered, &o.sparing
		s.path.overdue = time.AfterFunc(time.Hour, func() { o.unanswered(s) })
		s.path.overdue.Stop()
		socket := func(ctx context.Context) (net.Conn, error) {
			conn, err := o.dial(ctx, "udp", o.server.String())
			if err != nil || conn == nil {
				return nil, errMiniQUICDial
			}
			s.path.start(conn.RemoteAddr())
			return conn, nil
		}
		client, err := o.open(socket, &s.path)
		if err != nil {
			return nil, err
		}
		s.client, o.current = client, s
		o.sessions[s] = struct{}{}
	}
	o.current.flows++
	return o.current, nil
}

// giveUp runs with mu held. A resolver's connection is shared: without this, every lookup would go on waiting on the
// dead session. The engine asks again by itself what was under way.
func (o *miniQUICOutbound) giveUp(s *miniQUICSession) {
	lookups := s.lookups
	s.lookups = map[*miniQUICFlow]struct{}{}
	for f := range lookups {
		go f.Close()
	}
	s.path.gaveUp.Store(time.Now().UnixNano())
	o.retire(s)
}

// answered: the node answered on a new connection, or another one that has its place. The old ones have to show again that
// they live.
func (o *miniQUICOutbound) answered() {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.heard = time.Now().UnixNano()
	for s := range o.sessions {
		if s.retired {
			s.path.settle()
		}
	}
}

// unanswered: a connection has waited too long for an answer.
func (o *miniQUICOutbound) unanswered(s *miniQUICSession) {
	o.mu.Lock()
	if _, open := o.sessions[s]; !open || !s.path.dead(o.now()) {
		o.mu.Unlock()
		return
	}
	waiting := s.flows > len(s.lookups)
	if !s.retired {
		o.giveUp(s)
	}
	if waiting && s.path.silentSince(o.heard) {
		o.sparing.failed()
		delete(o.sessions, s)
		o.mu.Unlock()
		s.close() // its applications learn that they have to ask again
		return
	}
	s.path.settle() // the whole network may be away: its next packet asks again
	refused, instead := o.refused, o.instead
	o.mu.Unlock()
	switch {
	case !waiting:
	case instead != nil:
		ctx, cancel := context.WithTimeout(context.Background(), failoverCheck)
		defer cancel()
		if instead(ctx) == nil {
			o.answered()
		}
	default:
		// A UDP flow opens the connection to the node, and nothing is sent on it.
		began := time.Now()
		if c, err := o.connect(context.Background(), "udp", o.server.String()); err == nil {
			_ = c.Close()
		} else if refused != nil {
			refused(began)
		}
	}
}

// retire runs with mu held.
func (o *miniQUICOutbound) retire(s *miniQUICSession) {
	s.retired = true
	if o.current == s {
		o.current = nil
	}
	if s.flows == 0 {
		o.drop(s)
	}
}

// drop runs with mu held. Closing tells the server, waits for the library, and must not hold up other flows.
func (o *miniQUICOutbound) drop(s *miniQUICSession) {
	delete(o.sessions, s)
	go s.close()
}

func (o *miniQUICOutbound) release(s *miniQUICSession) {
	o.mu.Lock()
	defer o.mu.Unlock()
	if s.flows--; s.flows > 0 {
		return
	}
	if s.retired {
		o.drop(s)
		return
	}
	o.unused = time.Now().Round(0)
	o.lingerLocked(s, o.idle)
}

func (o *miniQUICOutbound) lingerLocked(s *miniQUICSession, d time.Duration) {
	var timer *time.Timer
	timer = time.AfterFunc(d, func() {
		o.mu.Lock()
		defer o.mu.Unlock()
		o.expireLingerLocked(s, timer)
	})
	o.linger = timer
}

// setAsleep: the phone is locked and its traffic is over, or it is used again. d is how long an unused connection lingers,
// also the one there is now. 0: as usual.
func (o *miniQUICOutbound) setAsleep(asleep bool, d time.Duration) {
	if d == 0 {
		d = miniQUICLinger
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	o.sparing.locked.Store(asleep)
	if !asleep {
		for s := range o.sessions {
			s.path.used()
		}
	}
	o.idle = d
	if o.linger != nil && o.current != nil {
		o.linger.Stop()
		o.lingerLocked(o.current, max(d-time.Now().Round(0).Sub(o.unused), 0))
	}
}

// A callback already waiting for mu can outlive Stop and a complete reuse of
// the same session. Only the current timer may end its idle period.
func (o *miniQUICOutbound) expireLingerLocked(s *miniQUICSession, timer *time.Timer) {
	if o.linger != timer {
		return
	}
	o.linger = nil // the callback captures the session, even after it fires
	if o.current == s && s.flows == 0 {
		o.retire(s)
	}
}

// moved gives up every connection: they belong to a network that is gone. The next flow starts a new one.
func (o *miniQUICOutbound) moved() {
	o.mu.Lock()
	sessions := o.sessions
	o.sessions, o.current = map[*miniQUICSession]struct{}{}, nil
	for s := range sessions {
		s.retired = true
	}
	if o.linger != nil {
		o.linger.Stop()
		o.linger = nil
	}
	o.mu.Unlock()
	for s := range sessions {
		s.close()
	}
}

func (o *miniQUICOutbound) close() {
	o.mu.Lock()
	o.closed = true
	o.mu.Unlock()
	o.moved()
}

// connect is the mini-box proxy DialFunc.
func (o *miniQUICOutbound) connect(ctx context.Context, network, address string) (net.Conn, error) {
	if network != "tcp" && network != "udp" {
		return nil, errMiniVLESSTarget
	}
	target, err := miniVLESSTarget(address)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, miniVLESSDialTimeout)
	defer cancel()
	for again := true; ; again = false {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		s, err := o.acquire()
		if err != nil {
			return nil, err
		}
		conn, err := o.flow(ctx, s, network, target)
		if err == nil {
			return conn, nil
		}
		answered, remote := s.path.heard.Load() != 0, s.path.remote.Load()
		o.release(s)
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if o.server.Host == "" || o.failed == nil || remote == nil {
			return nil, errMiniQUICDial
		}
		// The node was not found where its name pointed. It may have moved, or have other addresses.
		o.failed(o.server.Host, remote.Addr())
		if answered || !again {
			return nil, errMiniQUICDial
		}
	}
}

func (o *miniQUICOutbound) flow(ctx context.Context, s *miniQUICSession, network, target string) (net.Conn, error) {
	if network == "tcp" {
		conn, err := s.client.stream(ctx, target)
		if err != nil {
			return nil, err
		}
		f := &miniQUICFlow{Conn: conn}
		f.release = func() { o.release(s) }
		if o.lookup != nil && o.lookup(ctx) {
			f.release = func() {
				o.mu.Lock()
				delete(s.lookups, f)
				o.mu.Unlock()
				o.release(s)
			}
			o.mu.Lock()
			s.lookups[f] = struct{}{}
			late := s.path.gaveUp.Load() != 0
			o.mu.Unlock()
			if late { // the session was given up since this flow got it
				_ = f.Close()
			}
		}
		// The request goes out with the first bytes; neither protocol can pass on a half-close by itself.
		return &miniTailStream{miniVLESSStream: &miniVLESSStream{Conn: newMiniEarlyStream(f, f), raw: f}}, nil
	}
	packets, err := s.client.packets(ctx)
	if err != nil {
		return nil, err
	}
	f := &miniQUICFlow{Conn: &miniQUICPackets{PacketConn: packets, target: miniTarget(target), limit: s.client.maxDatagram},
		release: func() { o.release(s) }}
	return newMiniVLESSDatagram(f, f, target), nil
}

// miniQUICFlow gives its place in the session back when it is closed, however often and from wherever that is.
type miniQUICFlow struct {
	net.Conn
	once    sync.Once
	closed  atomic.Bool
	err     error
	release func()
}

func (f *miniQUICFlow) Close() error {
	f.once.Do(func() { f.closed.Store(true); f.err = f.Conn.Close(); f.release() })
	return f.err
}

// The libraries report the end of the stream after Close, as if the other side had ended it.
func (f *miniQUICFlow) Read(p []byte) (int, error) {
	n, err := f.Conn.Read(p)
	if err != nil && f.closed.Load() {
		err = net.ErrClosed
	}
	return n, err
}

func (f *miniQUICFlow) ReadFrom(p []byte) (int, net.Addr, error) {
	return f.Conn.(miniVLESSPacketReader).ReadFrom(p)
}

type miniTarget string

func (miniTarget) Network() string  { return "udp" }
func (t miniTarget) String() string { return string(t) }

// miniQUICPackets is one UDP flow's session, bound to its destination.
type miniQUICPackets struct {
	net.PacketConn
	target miniTarget
	limit  int
}

func (c *miniQUICPackets) Read(p []byte) (int, error) { n, _, err := c.ReadFrom(p); return n, err }

func (c *miniQUICPackets) Write(p []byte) (int, error) {
	if len(p) > c.limit {
		return len(p), nil // lost, as a datagram too large for a link is; the flow goes on
	}
	return c.WriteTo(p, c.target)
}

func (c *miniQUICPackets) RemoteAddr() net.Addr { return c.target }

// The sessions know read deadlines only. A write waits for the QUIC connection, which ends within its idle time
// if its path is dead.
func (c *miniQUICPackets) SetDeadline(t time.Time) error    { return c.SetReadDeadline(t) }
func (c *miniQUICPackets) SetWriteDeadline(time.Time) error { return nil }
