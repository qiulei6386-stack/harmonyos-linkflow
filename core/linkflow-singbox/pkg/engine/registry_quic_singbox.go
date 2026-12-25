//go:build singbox && with_quic

package engine

import (
	"context"
	"net"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/hysteria2"
	"github.com/sagernet/sing-box/protocol/tuic"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/pause"
)

func registerQUICOutbounds(out *outbound.Registry) {
	registerQUIC(out, C.TypeHysteria2, hysteria2.NewOutbound, func(o *option.Hysteria2OutboundOptions) { keepQUIC(&o.QUICOptions) })
	registerQUIC(out, C.TypeTUIC, tuic.NewOutbound, func(o *option.TUICOutboundOptions) {
		keepQUIC(&o.QUICOptions)
		if o.Heartbeat == 0 {
			o.Heartbeat = 1 << 62 // never: see keepQUIC
		}
	})
}

// keepQUIC has QUIC itself keep a session in use alive, as mini-box does: a packet when the server has been silent for 15
// seconds, or for half of the time after which the server ends the session. sing-box's Hysteria2 sends one after ten
// seconds. Its TUIC has only TUIC's heartbeat, every ten seconds whatever else is sent and whatever the server's time is.
// With the ten seconds of TUIC's own server that came too late: a connection that waits for messages ended every time.
func keepQUIC(o *option.QUICOptions) {
	if o.KeepAlivePeriod == 0 {
		o.KeepAlivePeriod = badoption.Duration(miniQUICKeepAlive)
	}
}

// singBoxQUIC is what sing-box and this package use of its nodes over QUIC.
type singBoxQUIC interface {
	adapter.OutboundWithMultiplex
	adapter.InterfaceUpdateListener
	adapter.IdleConnectionKeeper
	Start(stage adapter.StartStage, scope *adapter.Scope) error
}

func registerQUIC[Options any](registry *outbound.Registry, kind string, open outbound.ConstructorFunc[Options], keep func(*Options)) {
	outbound.Register(registry, kind, func(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options Options) (adapter.Outbound, error) {
		keep(&options)
		node := &restartingQUIC{asleep: service.FromContext[pause.Manager](ctx).IsDevicePaused}
		node.open = func() (*quicSession, error) {
			s := newQUICSession(node)
			o, err := open(s.watch(ctx), router, logger, tag, options)
			if err != nil {
				return nil, err
			}
			s.singBoxQUIC = o.(singBoxQUIC)
			return s, nil
		}
		first, err := node.open()
		if err != nil {
			return nil, err
		}
		node.singBoxQUIC, node.current = first.singBoxQUIC, first
		return node, nil
	})
}

// restartingQUIC is a node over QUIC that starts over when its session has died without a word: the server restarted or
// gave the session up while the device slept, or a NAT forgot it. sing-box's own has every request wait on the dead
// session until it times out after 30 seconds, and fail.
//
// New requests get a new session. Those on the old one keep it, in case the network was only away or slow, until the node
// has answered a new session and the old one still gets no reply. If nothing but such requests is waiting, a new session
// is opened to find that out. An unused session is closed, and none is opened for it.
type restartingQUIC struct {
	singBoxQUIC // the first session's: its name and kind are the node's
	open        func() (*quicSession, error)
	asleep      func() bool // the phone is locked and quiet

	mu      sync.Mutex // never held while a session is opened to the node or closed
	current *quicSession
	old     []*quicSession
	heard   int64                 // when the node last answered a new session
	keep    bool                  // what sing-box wants for idle sessions
	refused func(began time.Time) // these two are the failover's, see nodePlace
	instead func(context.Context) error
}

func (o *restartingQUIC) place() nodePlace { return o }

func (o *restartingQUIC) onRefusal(refused func(began time.Time)) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.refused = refused
}

func (o *restartingQUIC) leave(instead func(context.Context) error) {
	o.mu.Lock()
	o.instead = instead
	o.mu.Unlock()
	o.session() // a dead one is an old one now
	o.answered()
}

func (o *restartingQUIC) resume() {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.instead = nil
}

func (o *restartingQUIC) session() *quicSession {
	o.mu.Lock()
	current, now := o.current, time.Now()
	next := current
	if current.path.dead(now) {
		if s, err := o.open(); err == nil { // it was the same document before
			next = s
			current.path.gaveUp.Store(now.UnixNano())
		}
	} else if current.path.heard.Load() == 0 {
		// The network was only away: an old session may be back while the new one still waits for a first answer.
		for _, s := range o.old {
			if s.path.back(now) {
				next = s
			}
		}
	}
	if next == current {
		o.mu.Unlock()
		return current
	}
	next.SetKeepIdleConnections(o.keep)
	o.old = slices.DeleteFunc(append(o.old, current), func(s *quicSession) bool { return s == next || !s.connected() })
	o.current = next
	o.mu.Unlock()
	current.closeLookups()
	current.SetKeepIdleConnections(false) // closes now or with its last request
	return next
}

// answered: the node has answered a new session, or another one that has its place. The old ones have to show again that they
// live.
func (o *restartingQUIC) answered() {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.heard = time.Now().UnixNano()
	for _, s := range o.old {
		s.path.settle()
	}
}

// unanswered: a session has waited too long for a reply.
func (o *restartingQUIC) unanswered(s *quicSession) {
	next := o.session()
	o.mu.Lock()
	answered, refused, instead := s.path.silentSince(o.heard), o.refused, o.instead
	o.mu.Unlock()
	switch {
	case !s.connected(): // nobody used it
	case answered:
		s.InterfaceUpdated(context.Background()) // closes it, and its applications learn that they have to ask again
	default:
		s.path.settle() // the whole network may be away: its next packet asks again
		if instead != nil {
			ctx, cancel := context.WithTimeout(context.Background(), failoverCheck)
			defer cancel()
			if instead(ctx) == nil {
				o.answered()
			}
		} else if !next.connected() {
			if began := time.Now(); next.connect() != nil && refused != nil {
				refused(began)
			}
			if o.asleep() {
				next.CloseIdleConnections()
			}
		}
	}
}

func (o *restartingQUIC) sessions() []*quicSession {
	o.mu.Lock()
	defer o.mu.Unlock()
	return append([]*quicSession{o.current}, o.old...)
}

func (o *restartingQUIC) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	s := o.session()
	conn, err := s.DialContext(ctx, network, to)
	if tag, lookup := adapter.DNSTransportTagFromContext(ctx); err == nil && lookup && tag != "" {
		return s.lookup(conn), nil
	}
	return conn, err
}

func (o *restartingQUIC) ListenPacket(ctx context.Context, to M.Socksaddr) (net.PacketConn, error) {
	return o.session().ListenPacket(ctx, to)
}

func (o *restartingQUIC) InterfaceUpdated(ctx context.Context) {
	for _, s := range o.sessions() {
		s.InterfaceUpdated(ctx)
	}
}

func (o *restartingQUIC) SetKeepIdleConnections(keep bool) {
	o.mu.Lock()
	o.keep = keep
	current := o.current
	o.mu.Unlock()
	current.SetKeepIdleConnections(keep)
}

func (o *restartingQUIC) CloseIdleConnections() {
	for _, s := range o.sessions() {
		s.CloseIdleConnections()
	}
}

func (o *restartingQUIC) Start(stage adapter.StartStage, scope *adapter.Scope) error {
	if stage == adapter.StartStateInitialize {
		scope.Add(func() error {
			o.InterfaceUpdated(context.Background()) // closes the sessions, whichever they are by then
			return nil
		})
	}
	return o.singBoxQUIC.Start(stage, scope)
}

// quicSession is one client of the library, which has one QUIC connection at a time, and what its packets tell.
type quicSession struct {
	singBoxQUIC
	node *restartingQUIC
	path miniQUICPath

	mu      sync.Mutex
	sockets int
	lookups map[*lookupConn]struct{}
}

func newQUICSession(node *restartingQUIC) *quicSession {
	s := &quicSession{node: node, lookups: map[*lookupConn]struct{}{}}
	s.path.answered = node.answered
	s.path.overdue = time.AfterFunc(time.Hour, func() {
		if s.path.dead(time.Now()) {
			node.unanswered(s)
		}
	})
	s.path.overdue.Stop()
	return s
}

func (s *quicSession) connected() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.sockets > 0
}

// connect opens the session to the node, and nothing through it.
func (s *quicSession) connect() error {
	ctx, cancel := context.WithTimeout(context.Background(), C.TCPConnectTimeout)
	defer cancel()
	c, err := s.ListenPacket(ctx, M.Socksaddr{})
	if err == nil {
		_ = c.Close()
	}
	return err
}

// socketWatch hands sing-box's dialer its sockets back with a watch on them. Everything else is sing-box's own.
type socketWatch struct {
	adapter.ConnectionManager
	session *quicSession
}

func (s *quicSession) watch(ctx context.Context) context.Context {
	manager := service.FromContext[adapter.ConnectionManager](ctx)
	return service.ContextWith[adapter.ConnectionManager](service.ExtendContext(ctx), socketWatch{manager, s})
}

func (w socketWatch) TrackConn(conn net.Conn) net.Conn {
	s := w.session
	s.mu.Lock()
	if s.sockets++; s.sockets == 1 { // else the connection only changes its port
		s.path.start(nil)
	}
	s.mu.Unlock()
	return watchQUIC(&watchedSocket{Conn: w.ConnectionManager.TrackConn(conn), session: s}, &s.path)
}

type watchedSocket struct {
	net.Conn
	session *quicSession
	once    sync.Once
}

func (c *watchedSocket) Upstream() any { return c.Conn }

func (c *watchedSocket) Close() error {
	c.once.Do(func() {
		s := c.session
		s.mu.Lock()
		if s.sockets--; s.sockets == 0 {
			s.path.start(nil)
		}
		s.mu.Unlock()
	})
	return c.Conn.Close()
}

// lookupConn is a connection to a resolver.
type lookupConn struct {
	net.Conn
	session *quicSession
	gaveUp  atomic.Bool
}

func (c *lookupConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if err != nil && c.gaveUp.Load() {
		err = errLookupGivenUp
	}
	return n, err
}

func (c *lookupConn) giveUp() {
	c.gaveUp.Store(true)
	_ = c.Conn.Close()
}

func (s *quicSession) lookup(conn net.Conn) net.Conn {
	c := &lookupConn{Conn: conn, session: s}
	s.mu.Lock()
	s.lookups[c] = struct{}{}
	s.mu.Unlock()
	if s.path.gaveUp.Load() != 0 { // the session was given up since this connection got it
		s.closeLookups()
	}
	return c
}

func (c *lookupConn) Close() error {
	c.session.mu.Lock()
	delete(c.session.lookups, c)
	c.session.mu.Unlock()
	return c.Conn.Close()
}

// closeLookups gives the resolvers' connections up. They are shared: every lookup would go on waiting here. What was under
// way is asked again, see registerResolvers.
func (s *quicSession) closeLookups() {
	s.mu.Lock()
	lookups := s.lookups
	s.lookups = map[*lookupConn]struct{}{}
	s.mu.Unlock()
	for c := range lookups {
		c.giveUp()
	}
}
