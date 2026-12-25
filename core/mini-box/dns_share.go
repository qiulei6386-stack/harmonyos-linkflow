package minibox

import (
	"context"
	"crypto/tls"
	"errors"
	"net"
	"net/netip"
	"time"

	"linkflow.local/mini-box/dnswire"
	"linkflow.local/mini-box/policy"
)

// A lookup through a node used to open a connection of its own: to the node, through it to the resolver, and a TLS
// handshake on each. A page asks for many names at once. Lookups through the same exit now share one connection,
// which ends dnsShareIdle after the last of them, or as KeepIdle says. It is a resolver flow like any other: a network
// change, a DNS reset or closing the engine ends it, and the DNS epoch keeps answers and connections of different networks
// apart.
// Direct lookups stay as they are, one UDP packet each way.
const (
	dnsShareIdle  = 10 * time.Second
	dnsShareLimit = 5 * time.Second // for one lookup, however many connections it takes
	// A resolver that ends this many shared connections after the first answer, in the middle of their work, answers one
	// query for each connection. Until the next epoch it gets them.
	dnsShareRefusals = 3
)

// Only exhausting the resolver budget may retire an unanswered stream.
// A shorter deadline or an explicit cancellation belongs to the caller.
var errShareBudget = errors.New("shared DNS query budget exhausted")

// dnsShare is the connection of one exit in one DNS epoch, or the attempt to make it.
type dnsShare struct {
	ready  chan struct{}   // closed when stream or err is set
	stream *dnswire.Stream // set with the engine's lock held as well
	err    error
}

// over reports whether the connection was made and has ended since. Its end is only noted in the engine a little later.
func (s *dnsShare) over() bool {
	select {
	case <-s.ready:
		return s.stream == nil || s.stream.Over()
	default:
		return false
	}
}

// lasted tells of a connection that has ended whether the resolver has shown that it shares.
func (s *dnsShare) lasted() bool {
	select {
	case <-s.ready:
		return s.stream != nil && s.stream.Lasted()
	default:
		return false // nobody has asked anything on it yet
	}
}

// sharedExchange is how lookups through route's exit are asked in this epoch: on the connection they share. One that
// ends first costs the query another try on a new one, and after that a connection of its own, as before connections
// were shared.
func (e *Engine) sharedExchange(epoch uint64, route policy.Route, resolver netip.AddrPort) func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error) {
	return func(ctx context.Context, query []byte, dial func(context.Context, string) (net.Conn, error)) ([]byte, error) {
		ctx, cancel := context.WithTimeoutCause(ctx, dnsShareLimit, errShareBudget)
		defer cancel()
		reply, err := e.exchangeOnShare(ctx, query, epoch, route, resolver)
		if errors.Is(err, dnswire.ErrEnded) {
			return dnswire.ExchangeTCP(ctx, query, dial)
		}
		return reply, err
	}
}

// askOnShare is sharedExchange for a question that is not worth a connection of its own.
func (e *Engine) askOnShare(ctx context.Context, query []byte, epoch uint64, route policy.Route, resolver netip.AddrPort) ([]byte, error) {
	ctx, cancel := context.WithTimeoutCause(ctx, dnsShareLimit, errShareBudget)
	defer cancel()
	return e.exchangeOnShare(ctx, query, epoch, route, resolver)
}

// exchangeOnShare asks on the shared connection. ErrEnded: there is none that lasts.
func (e *Engine) exchangeOnShare(ctx context.Context, query []byte, epoch uint64, route policy.Route, resolver netip.AddrPort) ([]byte, error) {
	for range 2 {
		share := e.shareDNS(epoch, route, resolver)
		if share == nil {
			break
		}
		select {
		case <-share.ready:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
		if errors.Is(share.err, dnswire.ErrEnded) {
			continue
		} else if errors.Is(share.err, context.DeadlineExceeded) {
			if timeIsUp(ctx) {
				return nil, context.DeadlineExceeded
			}
			continue // the time of the lookup that began it was up, and this one came later
		} else if share.err != nil {
			return nil, ErrOutbound // never the dial's own words: they may name the node
		}
		reply, err := share.stream.Exchange(ctx, query)
		if errors.Is(err, context.DeadlineExceeded) && context.Cause(ctx) == errShareBudget {
			share.stream.RetireUnanswered()
		}
		if !errors.Is(err, dnswire.ErrEnded) {
			return reply, err
		}
	}
	return nil, dnswire.ErrEnded
}

// shareDNS returns the exit's connection in this epoch, making one if there is none. nil: ask on a connection of your
// own, because the resolver does not share or the epoch is over.
func (e *Engine) shareDNS(epoch uint64, route policy.Route, resolver netip.AddrPort) *dnsShare {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.state.Closed || e.dnsEpoch != epoch || e.dnsRefusals[route.Outbound] >= dnsShareRefusals {
		return nil
	}
	if share := e.dnsShares[route.Outbound]; share != nil && !share.over() {
		return share
	}
	share := &dnsShare{ready: make(chan struct{})}
	if e.dnsShares == nil {
		e.dnsShares, e.dnsRefusals = map[string]*dnsShare{}, map[string]int{}
	}
	e.dnsShares[route.Outbound] = share
	go func() {
		defer close(share.ready)
		// Not tied to the query that happens to be first: others wait for it too.
		ctx, cancel := context.WithTimeout(context.Background(), dnsShareLimit)
		defer cancel()
		conn, err := e.dialResolver(ctx, "tcp", epoch, route, resolver, true)
		if err != nil {
			if timeIsUp(ctx) {
				err = context.DeadlineExceeded // whatever an outbound says then
			}
			share.err = err
			e.dropShare(epoch, route.Outbound, share, false)
			return
		}
		e.mu.Lock()
		defer e.mu.Unlock()
		share.stream = dnswire.NewStream(conn, e.dnsIdle, func(refused bool) {
			e.dropShare(epoch, route.Outbound, share, refused)
		})
	}()
	return share
}

// KeepIdle sets for how long an unused connection to a resolver waits for a next lookup, also the one there is now. After
// each packet the radio of a phone stays on for some seconds. A connection that is closed within that time costs nothing
// more; closed later it costs as much again as the lookup did. 0: as usual.
func (e *Engine) KeepIdle(d time.Duration) {
	if d <= 0 {
		d = dnsShareIdle
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.dnsIdle = d
	for _, share := range e.dnsShares {
		if share.stream != nil {
			share.stream.KeepIdle(d)
		}
	}
}

// sessions has a resolver that was seen before through this exit not send its certificates again, several KB. They were
// verified then, and Go looks at their name, dates and roots each time. Another exit has its own: nobody but this phone
// need know that both are its.
func (e *Engine) sessions(exit string) tls.ClientSessionCache {
	e.mu.Lock()
	defer e.mu.Unlock()
	cache := e.dnsSessions[exit]
	if cache == nil {
		cache = tls.NewLRUClientSessionCache(1)
		if e.dnsSessions == nil {
			e.dnsSessions = map[string]tls.ClientSessionCache{}
		}
		e.dnsSessions[exit] = cache
	}
	return cache
}

// timeIsUp also when ctx does not know it yet: a deadline set on a connection may come a moment earlier.
func timeIsUp(ctx context.Context) bool {
	limit, ok := ctx.Deadline()
	return ctx.Err() != nil || ok && !time.Now().Before(limit)
}

func (e *Engine) dropShare(epoch uint64, exit string, share *dnsShare, refused bool) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.dnsShares[exit] == share {
		delete(e.dnsShares, exit)
	}
	if e.dnsEpoch != epoch {
		return
	}
	if refused {
		e.dnsRefusals[exit]++
	} else if share.lasted() {
		delete(e.dnsRefusals, exit)
	}
}

type lookupKey struct{}

// IsLookup tells an outbound that the connection it is asked for leads to a resolver. An outbound that finds the way to
// its node dead may close such a connection at once: the lookups on it are asked again.
func IsLookup(ctx context.Context) bool { return ctx.Value(lookupKey{}) != nil }

// dialResolver opens a connection to resolver through route's exit, on the DNS epoch: for one lookup, or shared.
func (e *Engine) dialResolver(ctx context.Context, network string, epoch uint64, route policy.Route, resolver netip.AddrPort, shared bool) (net.Conn, error) {
	e.dnsUpstream.Add(1)
	conn, err := e.connectChecked(context.WithValue(ctx, lookupKey{}, true), network, resolver.String(), route, 0, epoch)
	if err != nil {
		return nil, err
	}
	if shared {
		e.mu.Lock()
		f := conn.(*flow)
		if _, open := e.flows[f]; open {
			f.shared = true
			e.state.SharedDNS++
		}
		e.mu.Unlock()
	}
	if route.Action != policy.Proxy || !e.proxyDNSTLS {
		return conn, nil
	}
	client := tls.Client(conn, &tls.Config{ServerName: resolver.Addr().String(), MinVersion: tls.VersionTLS12, RootCAs: e.roots,
		ClientSessionCache: e.sessions(route.Outbound)})
	if err := client.HandshakeContext(ctx); err != nil {
		_ = conn.Close()
		if errors.Is(err, net.ErrClosed) && ctx.Err() == nil {
			return nil, dnswire.ErrEnded // by its outbound, which found that the way to the node was dead
		}
		return nil, ErrOutbound
	}
	return client, nil
}
