package minibox

import (
	"context"
	"net"
	"net/netip"
	"sync"
	"time"

	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/sniff"
)

// Origin says what a tunnel flow's routing decision rests on.
type Origin string

const (
	// The flow's own first bytes named its destination (server_name in TLS or QUIC, or HTTP Host).
	OriginRequest Origin = "request"
	// The flow named nothing, but this engine resolved a proxied name to its address: it stays on the
	// proxy.
	OriginDNS Origin = "dns"
	// Only the address is known: an undetermined request, decided by the address rules alone.
	OriginAddress Origin = "address"
)

// Decision is one routing decision as reported to Config.Observe. It carries no payload.
type Decision struct {
	Network string
	Name    string // the request's own name, when it had one
	Addr    netip.AddrPort
	Action  policy.Action
	// The proxy exit's tag when it is not the primary node's (Action Proxy only).
	Outbound string
	Origin   Origin
	// The address rules alone would have gone direct; this engine's DNS answer for a proxied name kept
	// the flow on the proxy.
	Kept bool
	// A QUIC flow without a name that only its address would have sent direct was refused, so the
	// client falls back to a stream whose name is visible (Config.BlockUnnamedDirectQUIC).
	Refused bool
	// The flow named nothing and went to an address another exit's DNS answer also held at the time (two
	// services on one shared address). Which service it belongs to cannot be told from the address: the last
	// answer decided, through a proxy exit, never direct. Evidence only; it changes no decision.
	Shared bool
}

// RouteCounters counts an engine's flow decisions since it opened, without any address or name: those decided
// by the name the flow carried (server_name in TLS or QUIC, or HTTP Host), those decided by the address alone,
// and of these the Shared ones (Decision.Shared).
type RouteCounters struct {
	Named, AddressOnly, Shared uint64
}

func (e *Engine) RouteCounters() RouteCounters {
	return RouteCounters{Named: e.namedFlows.Load(), AddressOnly: e.unnamedFlows.Load(), Shared: e.sharedFlows.Load()}
}

// DialFlow admits one tunnel flow to its literal destination. name is what the flow's first bytes named
// (package sniff); pass "" when they named nothing. A name that may not be the real one goes to DialOuter.
// The flow is dialed to the original address: the name only decides the route.
//
// A request that must use the proxy never goes direct because of its address. With a name, the rules
// see the name first. Without one, an address this engine resolved for a proxied name keeps the proxy.
// DNS answers only ever keep a flow on the proxy; they never send one direct.
func (e *Engine) DialFlow(ctx context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error) {
	return e.dialFlow(ctx, network, dst, name, false)
}

// DialOuter is DialFlow for a ClientHello with encrypted_client_hello (sniff.Result.ECH). Its visible name is
// the real one in nearly every case, but it can stand for a server that is hidden. It decides only where that
// cannot take a request for a proxied service off the proxy: a rule has to list the name, and when it leads
// direct, this engine must not have resolved a proxied name to the address. Any other name is as good as none.
// Its QUIC flow is not refused for that, though: over a stream the client would show the same name again.
func (e *Engine) DialOuter(ctx context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error) {
	return e.dialFlow(ctx, network, dst, name, true)
}

// namedRoute returns the exact route checked for a visible name, including
// its selected exit. An ECH outer name needs both the explicit rule check
// and the shared-address check before it can justify a direct connection.
func (e *Engine) namedRoute(host string, ip netip.Addr, network string, port uint16, outer bool) (policy.Route, bool) {
	if host == "" {
		return policy.Route{}, false
	}
	if outer {
		if _, unlisted := e.table.DecideRoute(host, netip.Addr{}, network, port); unlisted {
			return policy.Route{}, false
		}
	}
	route, _ := e.table.DecideRoute(host, ip, network, port)
	if outer && route.Action == policy.Direct && e.routes.outerProxied(ip, time.Now()) {
		return policy.Route{}, false
	}
	return route, true
}

func (e *Engine) dialFlow(ctx context.Context, network string, dst netip.AddrPort, name string, outer bool) (net.Conn, error) {
	ip := dst.Addr().Unmap()
	if !ip.IsValid() || dst.Addr().Zone() != "" || dst.Port() == 0 || (network != "tcp" && network != "udp") {
		return nil, ErrAddress
	}
	// The observer and address lookup are outside the engine lock. Do not carry
	// a decision from a previous network through to admission on its replacement.
	e.mu.Lock()
	state := e.state
	e.mu.Unlock()
	if state.Closed {
		return nil, ErrClosed
	}
	if !state.Online {
		return nil, ErrOffline
	}
	d := Decision{Network: network, Addr: netip.AddrPortFrom(ip, dst.Port()), Origin: OriginAddress}
	host := sniff.Hostname(name)
	visible := host != ""
	if route, ok := e.namedRoute(host, ip, network, dst.Port(), outer); ok {
		d.Name, d.Origin = host, OriginRequest
		d.Action, d.Outbound = route.Action, route.Outbound
		e.namedFlows.Add(1)
	} else {
		e.unnamedFlows.Add(1)
		route, fallback := e.table.DecideRoute("", ip, network, dst.Port())
		d.Action, d.Outbound = route.Action, route.Outbound
		// Local destinations keep their direct route: a split-horizon name may resolve to one, and
		// local services must stay reachable.
		local := ip.IsPrivate() || !ip.IsGlobalUnicast()
		// A policy fallback to the primary proxy must not steal a named
		// exit. Explicit IP blocks and explicit proxy rules still win.
		if !local && (d.Action == policy.Direct || (fallback && d.Action == policy.Proxy && e.namedExits)) {
			// The exit is the one of the name this engine last resolved to the address. When another exit's
			// answer also holds it, the service cannot be told from the address: the same deterministic choice
			// (the last answer, through a proxy, never direct), marked and counted, never guessed.
			exit, kept, shared := e.routes.addressExit(ip, time.Now(), state.Generation)
			if kept && (d.Action != policy.Proxy || exit != "") {
				d.Action, d.Outbound, d.Origin, d.Kept = policy.Proxy, exit, OriginDNS, true
			} else if d.Action == policy.Direct && network == "udp" && dst.Port() == 443 && e.blockQUIC && !visible {
				d.Action, d.Refused = policy.Block, true
			}
			if shared && d.Action == policy.Proxy {
				d.Shared = true
				e.sharedFlows.Add(1)
			}
		}
	}
	if e.observe != nil {
		e.observe(d)
	}
	return e.connectRoute(ctx, network, d.Addr.String(), policy.Route{Action: d.Action, Outbound: d.Outbound}, state.Generation)
}

// A proxy-only IP policy needs no mandatory address guards. Direct name
// exceptions can still require the separate ECH history.
func mayDirectIP(c Config) bool {
	if c.Default == policy.Direct {
		return true
	}
	for _, rule := range c.Rules {
		if rule.Action != policy.Direct {
			continue
		}
		if len(rule.CIDRs)+len(rule.Suffixes)+len(rule.Domains) == 0 {
			return true
		}
		for _, cidr := range rule.CIDRs {
			// Exact local-only ranges emitted by the host's optional LAN
			// bypass. DialFlow never overrides a direct local destination.
			// Any other prefix conservatively keeps DNS tracking enabled.
			switch cidr {
			case "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16",
				"224.0.0.0/4", "0.0.0.0/32", "fc00::/7", "fe80::/10", "ff00::/8", "::1/128", "::/128":
				continue
			default:
				return true
			}
		}
	}
	return false
}

const (
	maxProxiedAddrs = 16384
	minProxiedTTL   = 10 * time.Minute
	maxProxiedTTL   = time.Hour
)

// addrRoutes remembers the addresses this engine's DNS answers gave for names it routed through the
// proxy, for the answer's lifetime (at least ten minutes, at most an hour). It is bounded, swept only
// when it is full (never by a timer), and it outlives network changes: an old answer can only keep a
// flow on the proxy.
// earliest is a lower bound. A refreshed or individually retired address
// can make it conservative, never later than the next expiry.
type addrRoutes struct {
	mu    sync.Mutex
	until map[netip.Addr]time.Time
	outer outerHistory
	// On a collision, keep the live exits in resolution order, newest last.
	// Each address has at most one lease per configured exit (including the
	// primary). Single-exit plans use only until. See bindLocked.
	exits map[netip.Addr][]exitLease
	// Primary-only answers in default proxy mode need no route guard.
	// Remember a bounded sample in case a secondary later shares the address.
	primary  map[netip.Addr]sharedAddr
	earliest time.Time
	// Addresses two different exits' answers held at the same time, for counting the address-only flows that
	// cannot be told apart (Decision.Shared). Evidence only, never consulted to choose an exit; bounded by
	// maxSharedAddrs, valid on the network generation that saw it and until the earlier of the two answers ends.
	shared map[netip.Addr]sharedAddr
}

// Addresses is what an engine learned of the addresses it gave out and of the domestic sites among them, for the engine that
// takes its place. The zero value is ready for use.
type Addresses struct {
	routes addrRoutes
	sites  directdns.Sites
}

// next hands the memory to a new engine, which counts its network generations from the beginning. The guards stay for
// their time, as over a change of network; that two exits share an address now has to be seen again.
func (a *Addresses) next() *addrRoutes {
	r := &a.routes
	r.mu.Lock()
	defer r.mu.Unlock()
	clear(r.shared)
	for _, leases := range r.exits {
		for i := range leases {
			leases[i].live, leases[i].generation = time.Time{}, 0
		}
	}
	for ip, answer := range r.primary {
		answer.generation = 0
		r.primary[ip] = answer
	}
	return r
}

// sharedAddr: until when two exits' answers both held an address, seen on which network generation.
type sharedAddr struct {
	until      time.Time
	generation uint64
}

// At most this many shared addresses are remembered (some 25 KB); the oldest give way first.
const maxSharedAddrs = 512

// addrKeep is how long the address memory keeps an answer's address with TTL ttl.
func addrKeep(ttl uint32) time.Duration {
	return min(max(time.Duration(ttl)*time.Second, minProxiedTTL), maxProxiedTTL)
}

// addressExit is proxiedExit, and whether another exit's answer also holds the address now, on generation.
// A mark of another generation or one that is over is dropped here, when it is read.
func (r *addrRoutes) addressExit(a netip.Addr, now time.Time, generation uint64) (string, bool, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	shared := false
	if s, ok := r.shared[a]; ok {
		if s.generation == generation && now.Before(s.until) {
			shared = true
		} else {
			delete(r.shared, a)
		}
	}
	exit, kept := r.liveExitLocked(a, now)
	return exit, kept, shared
}

// until is the guard: the longest answer for this exit, whichever network gave it. live is the longest answer
// on generation alone. Only live can show that two exits share an address now (Decision.Shared): a guard
// carried over a network change still protects its flows but says nothing about the network in use.
type exitLease struct {
	tag         string
	until, live time.Time
	generation  uint64
}

func (r *addrRoutes) liveExitLocked(a netip.Addr, now time.Time) (string, bool) {
	end, ok := r.until[a]
	if !ok {
		return "", false
	}
	if !now.Before(end) {
		delete(r.until, a)
		delete(r.exits, a)
		return "", false
	}
	leases := r.exits[a]
	for i := len(leases) - 1; i >= 0; i-- {
		if now.Before(leases[i].until) {
			return leases[i].tag, true
		}
	}
	return "", true
}

// bindLocked admits one address after the whole answer passed the capacity
// check. Cache hits can reorder exits, but never restart their lifetimes.
func (r *addrRoutes) bindLocked(a netip.Addr, tag string, end, now time.Time, generation uint64) {
	held := r.until[a]
	leases := r.exits[a]
	live := end
	if prev, ok := r.primary[a]; ok {
		delete(r.primary, a)
		if now.Before(prev.until) {
			held = prev.until
			leases = append(leases, exitLease{"", prev.until, prev.until, prev.generation})
		}
	}
	if held.After(now) && len(leases) == 0 && tag != "" {
		leases = append(leases, exitLease{"", held, held, generation})
	}
	if generation != 0 || tag != "" || len(leases) > 0 {
		kept := leases[:0]
		var other time.Time
		for _, lease := range leases {
			if !now.Before(lease.until) {
				continue
			}
			if lease.tag == tag {
				if lease.until.After(end) {
					end = lease.until
				}
				if lease.generation == generation && lease.live.After(live) {
					live = lease.live
				}
				continue
			}
			if lease.generation == generation && lease.live.After(other) {
				other = lease.live
			}
			kept = append(kept, lease)
		}
		if r.exits == nil {
			r.exits = make(map[netip.Addr][]exitLease)
		}
		r.exits[a] = append(kept, exitLease{tag, end, live, generation})
		if !other.IsZero() {
			if other.After(live) {
				other = live
			}
			r.markSharedLocked(a, other, now, generation)
		}
	}
	if held.After(end) {
		end = held
	}
	r.until[a] = end
	if r.earliest.IsZero() || end.Before(r.earliest) {
		r.earliest = end
	}
}

// A primary-only answer never consumes capacity needed for mandatory guards.
// If the address already has a secondary, keep both until their own expiry.
func (r *addrRoutes) rememberPrimaryLocked(records []primaryAnswer, answered, now time.Time, generation uint64) {
	for _, item := range records {
		a, end := item.addr, answered.Add(addrKeep(item.ttl))
		if !now.Before(end) {
			continue
		}
		if _, ok := r.liveExitLocked(a, now); ok {
			r.bindLocked(a, "", end, now, generation)
			continue
		}
		if r.primary == nil {
			r.primary = make(map[netip.Addr]sharedAddr)
		}
		old, seen := r.primary[a]
		if !seen && len(r.primary) >= maxSharedAddrs {
			for victim := range r.primary {
				delete(r.primary, victim)
				break
			}
		}
		// Primary flows need no guard here, so an earlier network's longer lifetime is simply dropped.
		if old.generation == generation && old.until.After(end) {
			end = old.until
		}
		r.primary[a] = sharedAddr{end, generation}
	}
}

// markSharedLocked notes that two exits' answers share a until then, on generation; a later end already noted
// on the same generation is kept. Bounded: when full, marks of another generation or already over go first,
// then the one ending first.
func (r *addrRoutes) markSharedLocked(a netip.Addr, until, now time.Time, generation uint64) {
	if !now.Before(until) {
		return
	}
	if old, ok := r.shared[a]; ok && old.generation == generation && old.until.After(until) {
		return
	}
	if r.shared == nil {
		r.shared = make(map[netip.Addr]sharedAddr)
	}
	if _, known := r.shared[a]; !known && len(r.shared) >= maxSharedAddrs {
		var victim netip.Addr
		var victimEnd time.Time
		for k, s := range r.shared {
			if s.generation != generation || !now.Before(s.until) {
				delete(r.shared, k)
			} else if !victim.IsValid() || s.until.Before(victimEnd) {
				victim, victimEnd = k, s.until
			}
		}
		if len(r.shared) >= maxSharedAddrs {
			delete(r.shared, victim)
		}
	}
	r.shared[a] = sharedAddr{until: until, generation: generation}
}

func (r *addrRoutes) proxiedExit(a netip.Addr, now time.Time) (string, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.liveExitLocked(a, now)
}

func (r *addrRoutes) storeLocked(records map[netip.Addr]uint32, now time.Time) bool {
	return r.storeExitNotingLocked(records, "", now, now, 0)
}

// Admit the complete answer or none. A full table of live entries must not
// trigger a 16K scan on every DNS answer.
func (r *addrRoutes) storeExitNotingLocked(records map[netip.Addr]uint32, exit string, answered, now time.Time, generation uint64) bool {
	if len(records) == 0 {
		return true
	}
	for a, ttl := range records {
		if !now.Before(answered.Add(addrKeep(ttl))) {
			delete(records, a)
		}
	}
	if len(r.until)+len(records) > maxProxiedAddrs {
		if !now.Before(r.earliest) {
			r.earliest = time.Time{}
			for old, expiry := range r.until {
				if !now.Before(expiry) {
					delete(r.until, old)
					delete(r.exits, old)
				} else if r.earliest.IsZero() || expiry.Before(r.earliest) {
					r.earliest = expiry
				}
			}
		}
		free := maxProxiedAddrs - len(r.until)
		for a := range records {
			if _, known := r.until[a]; !known {
				if free == 0 {
					return false
				}
				free--
			}
		}
	}
	if r.until == nil {
		r.until = make(map[netip.Addr]time.Time)
	}
	for a, ttl := range records {
		r.bindLocked(a, exit, answered.Add(addrKeep(ttl)), now, generation)
	}
	return true
}

func (r *addrRoutes) proxied(a netip.Addr, now time.Time) bool {
	_, kept := r.proxiedExit(a, now)
	return kept
}

// Return a sole A/AAAA record by value. For all other replies use the map
// to merge addresses and lifetimes, including service hints and aliases.
func unpackAnswerAddrs(m []byte, addrs map[netip.Addr]uint32) (netip.Addr, uint32) {
	if len(m) < 12 || m[2]&0x80 == 0 || m[3]&0x0f != 0 {
		return netip.Addr{}, 0
	}
	questions := int(m[4])<<8 | int(m[5])
	answers := int(m[6])<<8 | int(m[7])
	off := 12
	for range questions {
		if off = skipName(m, off); off < 0 || off+4 > len(m) {
			return netip.Addr{}, 0
		}
		off += 4
	}

	for range answers {
		if off = skipName(m, off); off < 0 || off+10 > len(m) {
			break
		}
		typ := int(m[off])<<8 | int(m[off+1])
		class := int(m[off+2])<<8 | int(m[off+3])
		life := uint32(m[off+4])<<24 | uint32(m[off+5])<<16 | uint32(m[off+6])<<8 | uint32(m[off+7])
		size := int(m[off+8])<<8 | int(m[off+9])
		off += 10
		if off+size > len(m) {
			break
		}
		if class == 1 && (typ == 1 && size == 4 || typ == 28 && size == 16) {
			a, _ := netip.AddrFromSlice(m[off : off+size])
			a = a.Unmap()
			if answers == 1 {
				return a, life
			}
			addrs[a] = max(life, addrs[a])
		} else if class == 1 && (typ == 64 || typ == 65) {
			collectServiceAddrs(m[off:off+size], life, addrs)
		}
		off += size
	}
	return netip.Addr{}, 0
}

// collectServiceAddrs is unpackAnswerAddrs for the data of one HTTPS or SVCB record: a client may connect to the
// addresses in its ipv4hint and ipv6hint before it has the address records (RFC 9460, 7.3).
func collectServiceAddrs(r []byte, life uint32, addrs map[netip.Addr]uint32) {
	off := skipName(r, 2) // behind the priority
	for off >= 0 && off+4 <= len(r) {
		key, size := int(r[off])<<8|int(r[off+1]), int(r[off+2])<<8|int(r[off+3])
		off += 4
		if off+size > len(r) {
			return
		}
		value, width := r[off:off+size], 4
		off += size
		switch key {
		case 4:
		case 6:
			width = 16
		default:
			continue
		}
		for ; len(value) >= width; value = value[width:] {
			a, _ := netip.AddrFromSlice(value[:width])
			a = a.Unmap()
			addrs[a] = max(life, addrs[a])
		}
	}
}

// asksFor is the type of the records a query is for.
func asksFor(query []byte) int {
	off := skipName(query, 12)
	if off < 0 || off+2 > len(query) {
		return 0
	}
	return int(query[off])<<8 | int(query[off+1])
}

// asksForService tells whether a query is for an HTTPS or SVCB record.
func asksForService(query []byte) bool { kind := asksFor(query); return kind == 64 || kind == 65 }

// leadsToASite tells whether a query is for what a client needs to connect to a site.
func leadsToASite(query []byte) bool {
	kind := asksFor(query)
	return kind == 1 || kind == 28 || asksForService(query)
}

// skipName returns the offset after the name at off, or -1. A compression pointer ends a name.
func skipName(m []byte, off int) int {
	for off < len(m) {
		n := int(m[off])
		switch {
		case n == 0:
			return off + 1
		case n&0xc0 == 0xc0:
			if off+2 > len(m) {
				return -1
			}
			return off + 2
		case n&0xc0 != 0:
			return -1
		}
		off += 1 + n
	}
	return -1
}
