//go:build singbox

package engine

import (
	"context"
	"net"
	"sync"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/tls"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common"
	E "github.com/sagernet/sing/common/exceptions"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

// sharingResolver is a resolver over TLS that remains known as one that takes several questions on a connection.
//
// sing-box finds that out with a connection and two questions of its own. Until it knows, every lookup gets a connection for
// itself, with one handshake at the node and one at the resolver. Reset makes it forget, and there is one whenever the
// network changes and after every suspension: nearly every lookup of a sleeping phone took two connections, and a page on
// a new network more than ten at once.
//
// What a resolver takes does not depend on the network. Once lookups have shared a connection, Reset ends what is open, and
// that is all.
//
// sing-box also takes a resolver for one that does not share, for a minute, when breaksInARow connections in a row have
// broken under a question, whoever ended them. One that ends at rest clears that count. So when one more would be too many,
// the connection is closed as soon as nobody waits for it.
type sharingResolver struct {
	tlsResolver
	way *resolverWay
}

const breaksInARow = 3

// newTLSResolver is sing-box's transport.NewTLS, but for the way.
func newTLSResolver(ctx context.Context, logger log.ContextLogger, tag string, options option.RemoteTLSDNSServerOptions) (adapter.DNSTransport, error) {
	dialer, err := dns.NewRemoteDialer(ctx, options.RemoteDNSServerOptions)
	if err != nil {
		return nil, err
	}
	secure := common.PtrValueOrDefault(options.TLS)
	secure.Enabled = true
	config, err := tls.NewClientWithOptions(tls.ClientOptions{Context: ctx, Logger: logger, ServerAddress: options.Server,
		Options: secure, DomainResolver: options.DomainResolver, DirectResolver: true})
	if err != nil {
		return nil, err
	}
	address := options.DNSServerAddressOptions.Build()
	if address.Port == 0 {
		address.Port = portDNSOverTLS
	}
	if !address.IsValid() {
		return nil, E.New("invalid server address: ", address)
	}
	about := dns.NewTransportAdapterWithRemoteOptions(C.DNSTypeTLS, tag, options.RemoteDNSServerOptions)
	way := &resolverWay{Dialer: dialer}
	return forTunnel(ctx, sharingResolver{tlsResolver{transport.NewTLSRaw(logger, about, way, address, config)}, way}, tag, options.Detour), nil
}

func (r sharingResolver) Exchange(ctx context.Context, question *mdns.Msg) (*mdns.Msg, error) {
	l := r.way.begin()
	reply, err := r.tlsResolver.Exchange(context.WithValue(ctx, wayLookupKey{}, l), question)
	r.over(l, err)
	return reply, err
}

func (r sharingResolver) ExchangeAsync(ctx context.Context, question *mdns.Msg, answer func(*mdns.Msg, error)) {
	l := r.way.begin()
	r.tlsResolver.ExchangeAsync(context.WithValue(ctx, wayLookupKey{}, l), question, func(reply *mdns.Msg, err error) {
		r.over(l, err)
		answer(reply, err)
	})
}

func (r sharingResolver) over(l *wayLookup, err error) {
	if r.way.over(l, err) {
		r.CloseIdleConnections()
	}
}

func (r sharingResolver) Reset() {
	r.CloseIdleConnections() // so that no lookup gets onto it before sing-box has noticed the end
	if !r.way.end() {
		r.tlsResolver.Reset()
	}
}

// resolverWay opens the connections to a resolver, and ends them.
type resolverWay struct {
	N.Dialer

	mu     sync.Mutex
	open   map[*wayConn]struct{}
	shared bool // lookups were answered without a connection of their own: sing-box has found out
	asking int  // lookups under way
	broken int  // connections in a row that broke under a question, at least as many as sing-box counts
}

// wayLookup is known to every connection that is opened for a lookup.
type wayLookup struct{ opened bool }

type wayLookupKey struct{}

func (w *resolverWay) begin() *wayLookup {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.asking++
	return new(wayLookup)
}

// over notes the end of a lookup, and tells whether the connection had better end at rest.
func (w *resolverWay) over(l *wayLookup, err error) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.asking--
	if err == nil {
		w.shared = w.shared || !l.opened
		for c := range w.open {
			c.used = true
		}
	}
	return w.broken >= breaksInARow-1
}

// left notes who waited when a connection ended, as soon as that is known here. It runs with mu held.
func (w *resolverWay) left(c *wayConn) {
	if _, open := w.open[c]; open {
		delete(w.open, c)
		c.waited = w.asking > 0
	}
}

// broke counts a connection when the reading of it ends, as sing-box does, and tells whether it was given up here. That may
// be late: the next question has been asked, but not on this one.
func (w *resolverWay) broke(c *wayConn) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.left(c)
	switch {
	case !c.used: // sing-box does not count it either
	case c.waited:
		w.broken++
	default:
		w.broken = 0
	}
	return c.ended
}

func (w *resolverWay) worked(c *wayConn) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	return c.used || c.ended
}

func (w *resolverWay) Upstream() any { return w.Dialer }

func (w *resolverWay) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	c := &wayConn{way: w, cancel: cancel}
	w.mu.Lock()
	if l, ok := ctx.Value(wayLookupKey{}).(*wayLookup); ok {
		l.opened = true
	}
	if w.open == nil {
		w.open = map[*wayConn]struct{}{}
	}
	w.open[c] = struct{}{}
	w.mu.Unlock()
	conn, err := w.Dialer.DialContext(ctx, network, to)
	w.mu.Lock()
	c.Conn = conn
	ended := c.ended
	w.mu.Unlock()
	switch {
	case err != nil:
		c.leave()
		if ended {
			err = errLookupGivenUp
		}
		return nil, err
	case ended:
		_ = c.Close()
		return nil, errLookupGivenUp
	}
	return c, nil
}

// end closes every connection there is and those being opened. What was asked on them is asked again (askAgain). Before
// lookups have shared one it does nothing, and returns false.
func (w *resolverWay) end() bool {
	var open []net.Conn
	w.mu.Lock()
	if !w.shared {
		w.mu.Unlock()
		return false
	}
	for c := range w.open {
		w.left(c)
		c.ended = true
		c.cancel()
		if c.Conn != nil {
			open = append(open, c.Conn)
		}
	}
	w.mu.Unlock()
	for _, c := range open {
		_ = c.Close()
	}
	return true
}

type wayConn struct {
	net.Conn // nil while it is being opened
	way      *resolverWay
	cancel   context.CancelFunc
	used     bool // a question was answered on it
	waited   bool // somebody waited for an answer when it ended
	ended    bool // given up here
}

func (c *wayConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if err != nil && c.way.broke(c) {
		err = errLookupGivenUp
	}
	return n, err
}

// Write fails when a question comes before sing-box has noticed the end. sing-box then drops the connection, and every lookup
// that waits on it gets this error: it has to say that they are to be asked again. A connection that never worked is left as
// it is, or every lookup would dial twice while the node is away.
func (c *wayConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	if err != nil && c.way.worked(c) {
		err = errLookupGivenUp
	}
	return n, err
}

func (c *wayConn) Close() error {
	c.leave()
	return c.Conn.Close()
}

func (c *wayConn) leave() {
	c.way.mu.Lock()
	c.way.left(c)
	c.way.mu.Unlock()
}
