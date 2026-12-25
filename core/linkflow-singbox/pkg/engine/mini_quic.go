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
//     and only while a flow is open: miniQUICLinger after the last one, the connection is closed.
//   - A connection whose path died silently (the device slept, a NAT forgot the mapping, the server restarted)
//     takes 30 seconds to time out, and every flow would wait on it. At the first signs of this new flows get a new
//     connection, and so do the lookups under way. Other flows keep the old one, in case it was only slow or the
//     network was away, until the node has answered on a new connection and the old one still gets no answer. If only
//     such flows are waiting, a new connection is opened to find that out.
//
// Nothing here runs periodically. The linger is armed when the last flow ends, and a connection's timer runs only while
// an answer is due.
const (
	miniQUICKeepAlive = 15 * time.Second
	miniQUICLinger    = 10 * time.Second // below miniQUICKeepAlive: an unused connection is never kept alive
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
	overdue  *time.Timer // runs only while an answer is due, until dead is true
	answered func()      // the node answered on a new socket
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
	heard, asked := p.heard.Load(), p.asked.Load()
	return heard != 0 && (now.UnixNano()-heard > int64(miniQUICMaxQuiet) ||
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
	return &miniQUICOutbound{server: server, dial: dial, open: open, now: time.Now, sessions: map[*miniQUICSession]struct{}{}}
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
		s.path.answered = o.answered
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
	var timer *time.Timer
	timer = time.AfterFunc(miniQUICLinger, func() {
		o.mu.Lock()
		defer o.mu.Unlock()
		o.expireLingerLocked(s, timer)
	})
	o.linger = timer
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
