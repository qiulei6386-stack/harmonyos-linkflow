package minibox

import (
	"context"
	"crypto/tls"
	"net"
	"net/netip"
	"time"

	"linkflow.local/mini-box/dnswire"
	"linkflow.local/mini-box/policy"
)

// ExchangeDNS applies the hostname policy before opening a resolver socket.
// The decision for the original UDP query also owns any TCP retry. The proxy
// path uses DNS over TCP so a TCP-only adapter never leaks a UDP lookup.
func (e *Engine) ExchangeDNS(ctx context.Context, query []byte) ([]byte, error) {
	name, err := dnswire.Question(query)
	if err != nil {
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	e.mu.Lock()
	closed, online, epoch := e.state.Closed, e.state.Online, e.dnsEpoch
	e.mu.Unlock()
	if closed {
		return nil, ErrClosed
	}
	if !online {
		return nil, ErrOffline
	}
	if e.ipv4Only {
		if response := dnswire.NoIPv6(query); response != nil {
			return response, nil
		}
	}
	// A name routed through another exit is resolved through that exit too, like sing-box's per-assignment
	// DNS server: its answer fits where the flow will leave.
	route, unlisted := e.table.DecideRoute(name, netip.Addr{}, "udp", 53)
	action := route.Action
	resolver := e.directDNS
	exchange := dnswire.Exchange
	switch action {
	case policy.Proxy:
		resolver = e.proxyDNS
		exchange = dnswire.ExchangeTCP
	case policy.Direct:
	default:
		return nil, ErrBlocked
	}
	if !resolver.IsValid() {
		return nil, ErrOutbound
	}
	// Only a name no rule lists can be a domestic site missing from the name list.
	requery := unlisted && action == policy.Proxy && e.requeryDomestic
	e.dnsQueries.Add(1)
	// A repeat within the answer's lifetime, on this network and this route, opens no connection at all. It is
	// delivered only as a fresh answer would be (settleCached): while this request and DNS epoch are
	// live, re-binding its addresses to the exit it was resolved through.
	key := dnsCacheKey(query, route, requery)
	// Times are read where they matter, never carried from here: the cache judges an entry when it holds its
	// lock, settleCached when it commits and delivers (a reader may wait or be suspended in between).
	if hit, _, ok := e.answers.lookup(key, epoch, time.Now); ok {
		reply, live, err := e.settleCached(ctx, query, hit, epoch, time.Now)
		if err != nil {
			return nil, err
		}
		if live {
			e.dnsCached.Add(1)
			return reply, nil
		}
		// It expired before it could be delivered: resolved afresh below, like any other miss.
	}
	return e.batchDNS(ctx, query, epoch, func(shared context.Context, packet []byte) ([]byte, error) {
		var answer []byte
		var err error
		keep := action == policy.Proxy && e.trackDNS
		if requery {
			answer, keep, err = e.resolveUnlistedKept(shared, packet, epoch)
		} else {
			answer, err = e.resolveRoute(shared, packet, epoch, route, resolver, exchange)
		}
		if err == nil {
			// Once per shared exchange, stamped with when it was settled: however many waiters share it and
			// however late one of them is handed the answer, it is written once and its lifetime is not
			// restarted. A settle on an older generation already failed; one overtaken since is refused by
			// the cache.
			e.answers.putSettled(key, epoch, answer, keep, route.Outbound, time.Now())
		}
		return answer, err
	})
}

// A domestic re-query gets at most this long; the node's answer is used when it runs out.
var domesticRequeryTimeout = 2 * time.Second

func (e *Engine) resolve(ctx context.Context, query []byte, epoch uint64, action policy.Action, resolver netip.AddrPort,
	exchange func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error)) ([]byte, error) {
	return e.resolveRoute(ctx, query, epoch, policy.Route{Action: action}, resolver, exchange)
}

// resolveRoute asks resolver through route's exit; a proxied answer is kept for that exit.
func (e *Engine) resolveRoute(ctx context.Context, query []byte, epoch uint64, route policy.Route, resolver netip.AddrPort,
	exchange func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error)) ([]byte, error) {
	reply, err := e.exchangeRoute(ctx, query, epoch, route, resolver, exchange)
	return e.settleExit(ctx, reply, err, epoch, route.Action == policy.Proxy && e.trackDNS, route.Outbound)
}

// The original answer remains authoritative unless both replies are entirely
// eligible for the domestic optimisation. A mixed remote answer never triggers
// a second query. Preserve the proxy guard for ambiguous, unlisted answers.
func (e *Engine) resolveUnlisted(ctx context.Context, query []byte, epoch uint64) ([]byte, error) {
	reply, _, err := e.resolveUnlistedKept(ctx, query, epoch)
	return reply, err
}

// resolveUnlistedKept is resolveUnlisted that also reports whether the delivered answer's addresses were kept
// as proxied routes, so a remembered copy is settled the same way.
func (e *Engine) resolveUnlistedKept(ctx context.Context, query []byte, epoch uint64) ([]byte, bool, error) {
	remote, err := e.exchangeVia(ctx, query, epoch, policy.Proxy, e.proxyDNS, dnswire.ExchangeTCP)
	if err != nil || !e.domesticAnswer(remote) {
		reply, err := e.settle(ctx, remote, err, epoch, e.trackDNS)
		return reply, e.trackDNS, err
	}
	requeryCtx, cancel := context.WithTimeout(ctx, domesticRequeryTimeout)
	direct, err := e.exchangeVia(requeryCtx, query, epoch, policy.Direct, e.directDNS, dnswire.Exchange)
	cancel()
	if err == nil && e.domesticAnswer(direct) {
		reply, err := e.settle(ctx, direct, nil, epoch, false)
		return reply, false, err
	}
	reply, err := e.settle(ctx, remote, nil, epoch, false)
	return reply, false, err
}

// This path is enabled only for transport-independent plans. A listed
// proxied alias or a blocked destination disqualifies the entire answer.
func (e *Engine) domesticAnswer(reply []byte) bool {
	return dnswire.MatchAddressAnswer(reply, e.directPublicIP, func(name string) bool {
		action, unlisted := e.table.DecideFallback(name, netip.Addr{}, "udp", 53)
		return unlisted || action == policy.Direct
	})
}

func (e *Engine) directPublicIP(ip netip.Addr) bool {
	return !ip.IsPrivate() && ip.IsGlobalUnicast() && e.table.Decide("", ip, "tcp", 443) == policy.Direct
}

// exchangeVia sends one query to resolver through the outbound of action, on the DNS epoch.
func (e *Engine) exchangeVia(ctx context.Context, query []byte, epoch uint64, action policy.Action, resolver netip.AddrPort,
	exchange func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error)) ([]byte, error) {
	return e.exchangeRoute(ctx, query, epoch, policy.Route{Action: action}, resolver, exchange)
}

// exchangeRoute is exchangeVia through route's exit (another node's for a name routed there).
func (e *Engine) exchangeRoute(ctx context.Context, query []byte, epoch uint64, route policy.Route, resolver netip.AddrPort,
	exchange func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error)) ([]byte, error) {
	action := route.Action
	return exchange(ctx, query, func(ctx context.Context, network string) (net.Conn, error) {
		e.dnsUpstream.Add(1)
		conn, err := e.connectChecked(ctx, network, resolver.String(), route, 0, epoch)
		if err != nil || action != policy.Proxy || !e.proxyDNSTLS {
			return conn, err
		}
		client := tls.Client(conn, &tls.Config{ServerName: resolver.Addr().String(), MinVersion: tls.VersionTLS12, RootCAs: e.roots})
		if err := client.HandshakeContext(ctx); err != nil {
			_ = conn.Close()
			return nil, ErrOutbound
		}
		return client, nil
	})
}

// settle hands a reply to its waiters: only on the DNS epoch it was asked on, and with its
// addresses kept as proxied routes when keep is set.
func (e *Engine) settle(ctx context.Context, reply []byte, err error, epoch uint64, keep bool) ([]byte, error) {
	return e.settleExit(ctx, reply, err, epoch, keep, "")
}

// keptAddresses is what settling reply changes in the address memory: the addresses kept for exit (left in
// records) and those a primary-node answer releases from another exit (appended to release, returned). Nothing
// unless keep. Shared by fresh answers (settleExit) and remembered ones (settleCached), so a cache hit settles
// exactly as the resolution it repeats. Both buffers are the caller's own, per call: an empty map that does not
// outlive the call and a small array that append outgrows like any slice when an answer has more addresses. No
// buffer is shared between calls.
func (e *Engine) keptAddresses(reply []byte, keep bool, exit string, records map[netip.Addr]uint32, release []netip.Addr) []netip.Addr {
	if !keep {
		return nil
	}
	collectAnswerAddrs(reply, records)
	// A public address can otherwise fall through to either direct or
	// the primary proxy. Only a secondary needs a slot in the latter
	// case. A newer primary answer releases any previous assignment.
	if e.transportIndependent {
		for ip := range records {
			if !ip.IsPrivate() && ip.IsGlobalUnicast() {
				route, fallback := e.table.DecideRoute("", ip, "tcp", 443)
				if route.Action == policy.Direct {
					continue
				}
				if e.namedExits && fallback && route.Action == policy.Proxy {
					if exit != "" {
						continue
					}
					release = append(release, ip)
				}
			}
			delete(records, ip)
		}
	}
	return release
}

// settleCached hands out a remembered answer the way settleExit hands out a fresh one, checked under the same
// locks after the cache was read: not once the engine is closed, the DNS epoch has changed or the
// request was cancelled (whatever happened while it waited for the cache). The address memory is settled again
// as the resolution it repeats settled it (kept for the exit it was resolved through, or released by a
// primary-node answer): the last valid resolution decides an address-only flow, as on a fresh lookup. Each
// address keeps no more than the lifetime the original answer gave it, and the table admits all or none.
// The time is read here, once these locks are held: it decides whether the answer is still live (false: it
// expired on the way, nothing changed, the caller resolves afresh), what lifetime the copy carries, and what
// the address memory keeps.
func (e *Engine) settleCached(ctx context.Context, query []byte, hit cachedAnswer, epoch uint64, clock func() time.Time) ([]byte, bool, error) {
	records := make(map[netip.Addr]uint32)
	var local [4]netip.Addr
	release := e.keptAddresses(hit.reply, hit.keep, hit.exit, records, local[:0])
	if len(records) != 0 || len(release) > 0 {
		e.routes.mu.Lock()
		defer e.routes.mu.Unlock()
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	switch {
	case e.state.Closed:
		return nil, false, ErrClosed
	case e.dnsEpoch != epoch:
		return nil, false, ErrChanged
	case ctx.Err() != nil:
		return nil, false, ctx.Err()
	}
	now := clock()
	if !now.Before(hit.expires) {
		return nil, false, nil
	}
	if len(records) != 0 && !e.routes.storeExitNotingLocked(records, hit.exit, hit.stored, now, e.state.Generation) {
		// A partial answer would let unnamed flows use the direct fallback.
		return nil, false, ErrRouteLimit
	}
	e.routes.releaseNotingLocked(release, hit.stored, now, e.state.Generation)
	return agedAnswer(hit.reply, query, answerAge(hit, now)), true, nil
}

// settleExit is settle with the exit ("" the primary node) the kept addresses belong to.
func (e *Engine) settleExit(ctx context.Context, reply []byte, err error, epoch uint64, keep bool, exit string) ([]byte, error) {
	// Process a shared reply once, before any waiter is allowed to use it.
	records := make(map[netip.Addr]uint32)
	var local [4]netip.Addr
	release := e.keptAddresses(reply, err == nil && keep, exit, records, local[:0])
	if len(records) != 0 || len(release) > 0 {
		// Lock routes first so a busy route lookup cannot stall a handover.
		e.routes.mu.Lock()
		defer e.routes.mu.Unlock()
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.dnsEpoch != epoch {
		return nil, ErrChanged
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	// The same time for the store and the shared-address marks it may leave.
	now := time.Now()
	if len(records) != 0 && !e.routes.storeExitNotingLocked(records, exit, now, now, e.state.Generation) {
		// A partial answer would let unnamed flows use the direct fallback.
		return nil, ErrRouteLimit
	}
	e.routes.releaseNotingLocked(release, now, now, e.state.Generation)
	return reply, err
}
