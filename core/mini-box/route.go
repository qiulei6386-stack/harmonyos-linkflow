package minibox

import (
	"context"
	"net"
	"net/netip"
	"sync"
	"time"

	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/sniff"
)

// Origin says what a tunnel flow's routing decision rests on.
type Origin string

const (
	// The flow's own first bytes named its destination (TLS server_name or HTTP Host).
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
}

// DialFlow admits one tunnel flow to its literal destination. name is what the flow's first bytes named
// (package sniff); pass "" when they named nothing or when the name is not the real destination (ECH).
// The flow is dialed to the original address: the name only decides the route.
//
// A request that must use the proxy never goes direct because of its address. With a name, the rules
// see the name first. Without one, an address this engine resolved for a proxied name keeps the proxy.
// DNS answers only ever keep a flow on the proxy; they never send one direct.
func (e *Engine) DialFlow(ctx context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error) {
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
	if host := sniff.Hostname(name); host != "" {
		d.Name, d.Origin = host, OriginRequest
		route, _ := e.table.DecideRoute(host, ip, network, dst.Port())
		d.Action, d.Outbound = route.Action, route.Outbound
	} else {
		route, fallback := e.table.DecideRoute("", ip, network, dst.Port())
		d.Action, d.Outbound = route.Action, route.Outbound
		// Local destinations keep their direct route: a split-horizon name may resolve to one, and
		// local services must stay reachable.
		local := ip.IsPrivate() || !ip.IsGlobalUnicast()
		// A policy fallback to the primary proxy must not steal a named
		// exit. Explicit IP blocks and explicit proxy rules still win.
		if !local && (d.Action == policy.Direct || (fallback && d.Action == policy.Proxy && e.namedExits)) {
			// The exit is the one of the name this engine last resolved to the address.
			if exit, kept := e.routes.proxiedExit(ip, time.Now()); kept {
				d.Action, d.Outbound, d.Origin, d.Kept = policy.Proxy, exit, OriginDNS, true
			} else if d.Action == policy.Direct && network == "udp" && dst.Port() == 443 && e.blockQUIC {
				d.Action, d.Refused = policy.Block, true
			}
		}
	}
	if e.observe != nil {
		e.observe(d)
	}
	return e.connectRoute(ctx, network, d.Addr.String(), policy.Route{Action: d.Action, Outbound: d.Outbound}, state.Generation)
}

// Global proxy mode with just one exit does not need address tracking.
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
	// The proxy exit of the name that resolved to an address, when it is not the primary node's; always a
	// subset of until. The newest answer decides: a nameless flow follows the last name this engine
	// resolved to that address (several services on one shared address cannot be told apart by it).
	exits    map[netip.Addr]string
	earliest time.Time
}

// storeExitLocked is storeLocked for the answer of a name routed through exit ("" the primary node).
func (r *addrRoutes) storeExitLocked(records map[netip.Addr]uint32, exit string, now time.Time) bool {
	return r.storeExitLockedFrom(records, exit, now, now)
}

// storeExitLockedFrom is storeExitLocked for an answer received at answered: each address keeps what that
// answer gave it, counted from then, so serving the answer again later (a cache hit) re-binds the exit
// without extending any lifetime. now is the present, for expiry and sweeping.
func (r *addrRoutes) storeExitLockedFrom(records map[netip.Addr]uint32, exit string, answered, now time.Time) bool {
	if !r.storeLockedFrom(records, answered, now) {
		return false
	}
	for a := range records {
		if exit == "" {
			delete(r.exits, a)
			continue
		}
		if r.exits == nil {
			r.exits = make(map[netip.Addr]string)
		}
		r.exits[a] = exit
	}
	return true
}

// proxiedExit is proxied with the exit the address was learned for.
func (r *addrRoutes) proxiedExit(a netip.Addr, now time.Time) (string, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	t, ok := r.until[a]
	if ok && !now.Before(t) {
		delete(r.until, a)
		delete(r.exits, a)
		return "", false
	}
	if !ok {
		return "", false
	}
	return r.exits[a], true
}

// storeLocked admits all distinct addresses or none. A full table of live
// entries must not trigger a 16K scan on every DNS answer.
func (r *addrRoutes) storeLocked(records map[netip.Addr]uint32, now time.Time) bool {
	return r.storeLockedFrom(records, now, now)
}

// storeLockedFrom is storeLocked with each lifetime counted from answered (when the answer was received)
// rather than from now. An address whose lifetime has already run out is not stored.
func (r *addrRoutes) storeLockedFrom(records map[netip.Addr]uint32, answered, now time.Time) bool {
	if len(records) == 0 {
		return true
	}
	for a, ttl := range records {
		if !now.Before(answered.Add(min(max(time.Duration(ttl)*time.Second, minProxiedTTL), maxProxiedTTL))) {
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
		keep := min(max(time.Duration(ttl)*time.Second, minProxiedTTL), maxProxiedTTL)
		if expiry := answered.Add(keep); expiry.After(r.until[a]) {
			r.until[a] = expiry
			if r.earliest.IsZero() || expiry.Before(r.earliest) {
				r.earliest = expiry
			}
		}
	}
	return true
}

func (r *addrRoutes) proxied(a netip.Addr, now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	t, ok := r.until[a]
	if ok && !now.Before(t) {
		delete(r.until, a)
		delete(r.exits, a)
		return false
	}
	return ok
}

// collectAnswerAddrs stores one lifetime per distinct IN A or AAAA address.
// The caller owns the small scratch map so typical answers need no heap allocation.
func collectAnswerAddrs(m []byte, addrs map[netip.Addr]uint32) {
	if len(m) < 12 || m[2]&0x80 == 0 || m[3]&0x0f != 0 {
		return
	}
	questions := int(m[4])<<8 | int(m[5])
	answers := int(m[6])<<8 | int(m[7])
	off := 12
	for range questions {
		if off = skipName(m, off); off < 0 || off+4 > len(m) {
			return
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
			addrs[a] = max(life, addrs[a])
		}
		off += size
	}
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
