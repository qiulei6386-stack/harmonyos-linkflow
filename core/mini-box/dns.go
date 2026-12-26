package minibox

import (
	"context"
	"maps"
	"net"
	"net/netip"
	"slices"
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

// The node's answer stands unless the name turns out to be that of a domestic site: because all addresses in it are domestic
// ones, or because a visitor from home would be sent to such addresses and the site is a domestic company's
// (dns_from_home.go). Then the direct resolver is asked, and its answer counts if it has domestic addresses only. A mixed
// answer or one with a conflicting policy stays on the node, even with a favourable subnet answer.
//
// It also reports whether the delivered answer's addresses were kept as proxied routes, so a remembered copy is settled the
// same way.
func (e *Engine) resolveUnlistedKept(ctx context.Context, query []byte, epoch uint64) ([]byte, bool, error) {
	atHome := func() ([]byte, error) {
		ctx, cancel := context.WithTimeout(ctx, domesticRequeryTimeout)
		defer cancel()
		return e.exchangeVia(ctx, query, epoch, policy.Direct, e.directDNS, e.directExchange(epoch, policy.Route{Action: policy.Direct}))
	}
	deliver := func(reply []byte, err error, keep bool) ([]byte, bool, error) {
		reply, err = e.settle(ctx, reply, err, epoch, keep)
		return reply, keep, err
	}
	// The record of a domestic site's service comes from the direct resolver, or there is none, which is no harm. The one
	// for visitors from abroad may be that of a foreign CDN, and nobody can connect to the servers at home with its keys.
	noService := func() ([]byte, bool, error) { return deliver(dnswire.Nothing(query), nil, false) }

	name, _ := dnswire.Question(query)
	kind, service := asksFor(query), asksForService(query)
	var view *homeView
	// Reviewed names may be checked locally without speculative ECS/SOA.
	// Only an unlisted name gets here. Neither a mixed remote answer nor
	// a loopback placeholder is enough to use this shortcut.
	candidate := false
	// A site that turned out to be domestic before does not need the node (directdns.Sites).
	known := leadsToASite(query) && e.sites.Known(name, time.Now())
	if known {
		direct, err := atHome()
		switch {
		case err == nil && e.fitsDomesticSite(direct):
			return deliver(direct, nil, false)
		case service:
			return noService()
		case err == nil:
			e.sites.Drop(name, int(direct[3]&0x0f))
		}
	} else if leadsToASite(query) && e.homeDomains != nil && slices.Contains(e.homeCandidates, name) {
		// A service record alone cannot establish a domestic address.
		// Until an address is confirmed, retain the node's service reply.
		candidate = !service && !e.sites.Abroad(name, time.Now())
	} else if leadsToASite(query) {
		if view = e.viewFromHome(name, epoch); view != nil {
			defer e.leaveView(name, view)
		}
	}
	remote, err := e.exchangeVia(ctx, query, epoch, policy.Proxy, e.proxyDNS,
		e.sharedExchange(epoch, policy.Route{Action: policy.Proxy}, e.proxyDNS))
	domestic := err == nil && e.domesticAnswer(remote)
	check := false
	if err == nil && !domestic && (view != nil || candidate) && e.canCheckFromHome(remote) {
		if view != nil {
			check = view.isHome(ctx, remote)
		} else {
			check = !dnswire.SingleLoopbackA(remote)
		}
	}
	if check {
		fits := e.fitsDomesticSite
		if candidate {
			fits = e.domesticAnswer // never replace a usable AAAA by NODATA on a hint alone
		}
		direct, err := atHome()
		switch {
		case err == nil && fits(direct):
			reply, keep, err := deliver(direct, nil, false)
			if err == nil {
				e.sites.Add(name, time.Now())
			}
			return reply, keep, err
		case service:
			return noService()
		case err == nil && kind == 1 && conclusive(direct):
			e.sites.AddAbroad(name, time.Now()) // the direct resolver does not think so
		}
	}
	if !domestic {
		// The record of a service is not asked for again. Its addresses may be domestic ones, and then the name is a
		// domestic site: it must not take them onto the proxy.
		return deliver(remote, err, e.trackDNS && !service)
	}
	if !known { // else it has just been asked, and had nothing better
		if direct, err := atHome(); err == nil && e.domesticAnswer(direct) {
			reply, keep, err := deliver(direct, nil, false)
			if err == nil {
				e.sites.Add(name, time.Now())
			}
			return reply, keep, err
		}
	}
	return deliver(remote, nil, false)
}

// fitsDomesticSite tells whether the direct resolver's answer about a known domestic site is that of one. That there is
// nothing fits as well, except for its IPv4 addresses.
func (e *Engine) fitsDomesticSite(reply []byte) bool {
	return dnswire.MatchSiteAnswer(reply, e.directPublicIP, e.allowedAlias, true)
}

// This path is enabled only for transport-independent plans. A listed
// proxied alias or a blocked destination disqualifies the entire answer.
func (e *Engine) domesticAnswer(reply []byte) bool {
	return dnswire.MatchAddressAnswer(reply, e.directPublicIP, e.allowedAlias)
}

func (e *Engine) allowedAlias(name string) bool {
	action, unlisted := e.table.DecideFallback(name, netip.Addr{}, "udp", 53)
	return !directdns.IsLocal(name) && (unlisted || action == policy.Direct)
}

// An unlisted site may return only 127.0.0.1 outside its region. This
// is never a usable domestic address. Allow the normal regional and
// ownership checks only for that single placeholder, without aliases,
// when already covered by the local route. A proxy or block still wins.
func (e *Engine) canCheckFromHome(reply []byte) bool {
	if dnswire.SingleLoopbackA(reply) {
		return e.table.Decide("", netip.AddrFrom4([4]byte{127, 0, 0, 1}), "tcp", 443) == policy.Direct
	}
	// All other replies must be unambiguous and use the proxy fallback.

	return dnswire.MatchSiteAnswer(reply, func(ip netip.Addr) bool {
		action, unlisted := e.table.DecideFallback("", ip, "tcp", 443)
		return unlisted && action == policy.Proxy && ip.IsGlobalUnicast() && !ip.IsPrivate()
	}, e.allowedAlias, false)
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

// An address with a safe IP route may still need an ECH check. Only
// fallback addresses also participate in primary/secondary collisions.
type extraAddress struct {
	primaryAnswer
	collision bool
}

func (e *Engine) keptAddresses(reply []byte, keep bool, exit string, records map[netip.Addr]uint32, extra []extraAddress) []extraAddress {
	if !keep {
		return nil
	}
	ip, ttl := unpackAnswerAddrs(reply, records)
	if ip.IsValid() {
		if e.ipv4Only && ip.Is6() {
			return extra
		}
		var mandatory bool
		extra, mandatory = e.classifyAnswer(ip, ttl, exit, extra)
		if mandatory {
			records[ip] = ttl
		}
		return extra
	}
	if e.ipv4Only {
		maps.DeleteFunc(records, func(ip netip.Addr, _ uint32) bool { return ip.Is6() })
	}
	if e.filterAddresses {
		for ip, ttl := range records {
			var mandatory bool
			extra, mandatory = e.classifyAnswer(ip, ttl, exit, extra)
			if !mandatory {
				delete(records, ip)
			}
		}
	}
	return extra
}

// A public address can fall through to direct or the primary proxy.
// Only a secondary needs a mandatory slot in the latter case.
func (e *Engine) classifyAnswer(ip netip.Addr, ttl uint32, exit string, extra []extraAddress) ([]extraAddress, bool) {
	if !e.filterAddresses {
		return extra, true
	}
	if ip.IsPrivate() || !ip.IsGlobalUnicast() {
		return extra, false
	}
	collision := false
	if !e.outerOnly {
		route, fallback := e.table.DecideRoute("", ip, "tcp", 443)
		collision = e.namedExits && fallback && route.Action == policy.Proxy
		if route.Action == policy.Direct || collision && exit != "" {
			return extra, true
		}
	}
	if collision || e.guardOuter {
		extra = append(extra, extraAddress{primaryAnswer{ip, ttl}, collision})
	}
	return extra, false
}

// Caller holds the engine lock and, if there are addresses, the routes lock.
// Zero generation keeps the single-exit case free of per-exit allocations.
func (e *Engine) bindAnswersLocked(records map[netip.Addr]uint32, extra []extraAddress, exit string, answered, now time.Time) bool {
	var generation uint64
	if e.namedExits {
		generation = e.state.Generation
	}
	if len(records) != 0 && !e.routes.storeExitNotingLocked(records, exit, answered, now, generation) {
		return false
	}
	for _, item := range extra {
		if e.guardOuter {
			e.routes.outer.keep(item.addr, answered.Add(addrKeep(item.ttl)), now)
		}
		if item.collision {
			e.routes.rememberPrimaryLocked([]primaryAnswer{item.primaryAnswer}, answered, now, generation)
		}
	}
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
	var local [4]extraAddress
	extra := e.keptAddresses(hit.reply, hit.keep, hit.exit, records, local[:0])
	if len(records) != 0 || len(extra) > 0 {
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
	if !e.bindAnswersLocked(records, extra, hit.exit, hit.stored, now) {
		// A partial answer would let unnamed flows use the direct fallback.
		return nil, false, ErrRouteLimit
	}
	return agedAnswer(hit.reply, query, answerAge(hit, now)), true, nil
}

// settleExit is settle with the exit ("" the primary node) the kept addresses belong to.
func (e *Engine) settleExit(ctx context.Context, reply []byte, err error, epoch uint64, keep bool, exit string) ([]byte, error) {
	// Process a shared reply once, before any waiter is allowed to use it.
	records := make(map[netip.Addr]uint32)
	var local [4]extraAddress
	extra := e.keptAddresses(reply, err == nil && keep, exit, records, local[:0])
	if len(records) != 0 || len(extra) > 0 {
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
	if !e.bindAnswersLocked(records, extra, exit, now, now) {
		// A partial answer would let unnamed flows use the direct fallback.
		return nil, ErrRouteLimit
	}
	return reply, err
}
