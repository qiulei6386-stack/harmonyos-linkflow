package minibox

import (
	"context"
	"maps"
	"net"
	"net/netip"
	"time"

	"linkflow.local/mini-box/directdns"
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
		exchange = e.sharedExchange(epoch, route, resolver)
	case policy.Direct:
		exchange = e.directExchange(epoch, route)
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
	atHome := func() ([]byte, error) {
		ctx, cancel := context.WithTimeout(ctx, domesticRequeryTimeout)
		defer cancel()
		return e.exchangeVia(ctx, query, epoch, policy.Direct, e.directDNS, e.directExchange(epoch, policy.Route{Action: policy.Direct}))
	}
	// A site that turned out to be domestic before does not need the node (directdns.Sites).
	name, _ := dnswire.Question(query)
	known := leadsToASite(query) && e.sites.Known(name, time.Now())
	if known {
		direct, err := atHome()
		if err == nil && e.fitsDomesticSite(query, direct) {
			reply, err := e.settle(ctx, direct, nil, epoch, false)
			return reply, false, err
		}
		if err == nil {
			e.sites.Drop(name, int(direct[3]&0x0f))
		}
	}
	remote, err := e.exchangeVia(ctx, query, epoch, policy.Proxy, e.proxyDNS,
		e.sharedExchange(epoch, policy.Route{Action: policy.Proxy}, e.proxyDNS))
	if err != nil || !e.domesticAnswer(remote) {
		// The record of a service is not asked for again. Its addresses may be domestic ones, and then the name is a
		// domestic site: it must not take them onto the proxy.
		keep := e.trackDNS && !asksForService(query)
		reply, err := e.settle(ctx, remote, err, epoch, keep)
		return reply, keep, err
	}
	if !known { // else it has just been asked, and had nothing better
		if direct, err := atHome(); err == nil && e.domesticAnswer(direct) {
			reply, err := e.settle(ctx, direct, nil, epoch, false)
			if err == nil {
				e.sites.Add(name, time.Now())
			}
			return reply, false, err
		}
	}
	reply, err := e.settle(ctx, remote, nil, epoch, false)
	return reply, false, err
}

// fitsDomesticSite tells whether the direct resolver's answer about a known domestic site is that of one. That there is
// nothing fits as well, except for its IPv4 addresses.
func (e *Engine) fitsDomesticSite(query, reply []byte) bool {
	if e.domesticAnswer(reply) {
		return true
	}
	kind := asksFor(query)
	if kind == 1 || reply[3]&0x0f != 0 {
		return false
	}
	found := make(map[netip.Addr]uint32)
	collectAnswerAddrs(reply, found)
	for ip := range found {
		if kind == 28 || !e.directPublicIP(ip) && !(e.ipv4Only && ip.Is6()) { // no request can go there
			return false
		}
	}
	return true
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

// directExchange asks the direct resolver, and the network's own ones when that is not enough. It takes as long as asking
// one resolver may.
func (e *Engine) directExchange(epoch uint64, route policy.Route) func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error) {
	return func(ctx context.Context, query []byte, _ func(context.Context, string) (net.Conn, error)) ([]byte, error) {
		ctx, cancel := context.WithTimeout(ctx, dnsShareLimit)
		defer cancel()
		return directdns.Ask(ctx, e.networkDNS, directdns.Wire(query, e.directDNS, func(ctx context.Context, network string, resolver netip.AddrPort) (net.Conn, error) {
			return e.dialResolver(ctx, network, epoch, route, resolver, false)
		}))
	}
}

// exchangeVia sends one query to resolver through the outbound of action, on the DNS epoch.
func (e *Engine) exchangeVia(ctx context.Context, query []byte, epoch uint64, action policy.Action, resolver netip.AddrPort,
	exchange func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error)) ([]byte, error) {
	return e.exchangeRoute(ctx, query, epoch, policy.Route{Action: action}, resolver, exchange)
}

// exchangeRoute is exchangeVia through route's exit (another node's for a name routed there).
func (e *Engine) exchangeRoute(ctx context.Context, query []byte, epoch uint64, route policy.Route, resolver netip.AddrPort,
	exchange func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error)) ([]byte, error) {
	return exchange(ctx, query, func(ctx context.Context, network string) (net.Conn, error) {
		return e.dialResolver(ctx, network, epoch, route, resolver, false)
	})
}

// settle hands a reply to its waiters: only on the DNS epoch it was asked on, and with its
// addresses kept as proxied routes when keep is set.
func (e *Engine) settle(ctx context.Context, reply []byte, err error, epoch uint64, keep bool) ([]byte, error) {
	return e.settleExit(ctx, reply, err, epoch, keep, "")
}

type primaryAnswer struct {
	addr netip.Addr
	ttl  uint32
}

// Keep mandatory guards separate from addresses which would already use the
// primary proxy. Both paths use the original answer's lifetime.
func (e *Engine) keptAddresses(reply []byte, keep bool, exit string, records map[netip.Addr]uint32, primary []primaryAnswer) []primaryAnswer {
	if !keep {
		return nil
	}
	collectAnswerAddrs(reply, records)
	if e.ipv4Only {
		maps.DeleteFunc(records, func(ip netip.Addr, _ uint32) bool { return ip.Is6() }) // no request can go there
	}
	// A public address can otherwise fall through to either direct or
	// the primary proxy. Only a secondary needs a slot in the latter
	// case. Track primary-only answers separately for collision detection.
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
					primary = append(primary, primaryAnswer{ip, records[ip]})
				}
			}
			delete(records, ip)
		}
	}
	return primary
}

// Caller holds the engine lock and, if there are addresses, the routes lock.
// Zero generation keeps the single-exit case free of per-exit allocations.
func (e *Engine) bindAnswersLocked(records map[netip.Addr]uint32, primary []primaryAnswer, exit string, answered, now time.Time) bool {
	var generation uint64
	if e.namedExits {
		generation = e.state.Generation
	}
	if len(records) != 0 && !e.routes.storeExitNotingLocked(records, exit, answered, now, generation) {
		return false
	}
	e.routes.rememberPrimaryLocked(primary, answered, now, generation)
	return true
}

// settleCached hands out a remembered answer the way settleExit hands out a fresh one, checked under the same
// locks after the cache was read: not once the engine is closed, the DNS epoch has changed or the
// request was cancelled (whatever happened while it waited for the cache). The address memory is settled again
// as the resolution it repeats settled it (kept for the exit it was resolved through, or rebound by a
// primary-node answer): the last valid resolution decides an address-only flow, as on a fresh lookup. Each
// address keeps no more than the lifetime the original answer gave it, and the table admits all or none.
// The time is read here, once these locks are held: it decides whether the answer is still live (false: it
// expired on the way, nothing changed, the caller resolves afresh), what lifetime the copy carries, and what
// the address memory keeps.
func (e *Engine) settleCached(ctx context.Context, query []byte, hit cachedAnswer, epoch uint64, clock func() time.Time) ([]byte, bool, error) {
	records := make(map[netip.Addr]uint32)
	var local [4]primaryAnswer
	primary := e.keptAddresses(hit.reply, hit.keep, hit.exit, records, local[:0])
	if len(records) != 0 || len(primary) > 0 {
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
	if !e.bindAnswersLocked(records, primary, hit.exit, hit.stored, now) {
		// A partial answer would let unnamed flows use the direct fallback.
		return nil, false, ErrRouteLimit
	}
	return agedAnswer(hit.reply, query, answerAge(hit, now)), true, nil
}

// settleExit is settle with the exit ("" the primary node) the kept addresses belong to.
func (e *Engine) settleExit(ctx context.Context, reply []byte, err error, epoch uint64, keep bool, exit string) ([]byte, error) {
	// Process a shared reply once, before any waiter is allowed to use it.
	records := make(map[netip.Addr]uint32)
	var local [4]primaryAnswer
	primary := e.keptAddresses(reply, err == nil && keep, exit, records, local[:0])
	if len(records) != 0 || len(primary) > 0 {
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
	if !e.bindAnswersLocked(records, primary, exit, now, now) {
		// A partial answer would let unnamed flows use the direct fallback.
		return nil, ErrRouteLimit
	}
	return reply, err
}
