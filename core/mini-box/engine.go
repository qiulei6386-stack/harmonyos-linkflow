// Package minibox provides a platform-independent, event-driven flow engine.
// It never installs routes, looks up applications or opens a default Internet path.
package minibox

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/policy"
)

var (
	ErrConfig     = errors.New("mini-box: invalid configuration")
	ErrAddress    = errors.New("mini-box: invalid target")
	ErrBlocked    = errors.New("mini-box: blocked by rule")
	ErrOutbound   = errors.New("mini-box: outbound unavailable")
	ErrOffline    = errors.New("mini-box: no network")
	ErrChanged    = errors.New("mini-box: network changed")
	ErrBusy       = errors.New("mini-box: flow limit reached")
	ErrRouteLimit = errors.New("mini-box: DNS address route limit reached")
	ErrClosed     = errors.New("mini-box: engine closed")
)

type DialFunc func(context.Context, string, string) (net.Conn, error)

// The host owns socket protection and the supported proxy protocols. Only supply
// sockets which the platform has excluded from this tunnel. No implicit fallback.
type Outbounds struct {
	Direct DialFunc
	Proxy  DialFunc
	// Other proxy exits by tag, for rules that name one (policy.Rule.Outbound). A rule naming an exit that
	// is missing here refuses the configuration: nothing falls back to the primary node or to direct.
	Extra map[string]DialFunc
}

type Config struct {
	Default        policy.Action
	Rules          []policy.Rule
	MaxConnections int
	DialTimeout    time.Duration
	// Optional literal resolvers. No system DNS fallback for explicit DNS queries.
	DirectDNS   netip.AddrPort
	ProxyDNS    netip.AddrPort
	ProxyDNSTLS bool
	// Optional: the resolvers of the network itself, which help DirectDNS out (package directdns).
	NetworkDNS *directdns.Resolvers
	// Optional: what the engine this one takes the place of had learned. Only for the same rules and exits, and once that
	// engine is closed. Nil starts with nothing.
	Addresses *Addresses
	// Optional immutable platform trust anchors. Nil uses the OS trust store.
	Roots    *x509.CertPool
	IPv4Only bool
	// Optional: reports DialFlow and literal DialContext decisions on the dialing goroutine.
	// It must not block. Decisions are not confirmations of a successful connection.
	Observe func(Decision)
	// Refuse a QUIC flow (UDP 443) that names nothing when only its address would send it direct, so
	// the client falls back to a stream whose name is visible. Flows kept by a DNS answer are not
	// affected.
	BlockUnnamedDirectQUIC bool
	// Re-resolve an unlisted name only if the complete answer matches direct,
	// public address ranges. Port or transport dependent policies disable this
	// optimisation. The direct resolver must meet the same conditions.
	RequeryDomesticAnswers bool
	// Optional, with RequeryDomesticAnswers: a public network at home that has nothing to do with this device. ProxyDNS
	// is asked what an unlisted name looks like from there, so that domestic sites with servers abroad as well are
	// recognised (dns_from_home.go).
	HomeSubnet netip.Prefix
	// Built-in domestic names only. User routing exceptions are not evidence
	// about other sites. An empty list disables the optional subnet lookup.
	HomeDomains []policy.Rule
	// Exact, reviewed public hosts eligible for a domestic DNS check even
	// on foreign CDNs. Requires HomeDomains. This never grants a route.
	HomeCandidates []string
}

type Stats struct {
	Generation, Opened, Rejected, Failed, Sent, Received uint64
	Active, Pending                                      int
	SharedDNS                                            int // of the active ones, those that lookups through a node share
	Closed, Online                                       bool
}

type Engine struct {
	mu                    sync.Mutex
	table                 *policy.Table
	out                   Outbounds
	directDNS, proxyDNS   netip.AddrPort
	networkDNS            *directdns.Resolvers
	proxyDNSTLS, ipv4Only bool
	roots                 *x509.CertPool
	limit                 int
	timeout               time.Duration
	flows                 map[*flow]struct{}
	dnsBatch              dnsPendingSet
	dnsParents            dnsPendingSet                     // internal parent SOA requests always use the primary node
	dnsEpoch              uint64                            // advances on both network changes and same-network DNS resets
	dnsShares             map[string]*dnsShare              // by exit, of this epoch (dns_share.go)
	dnsRefusals           map[string]int                    // shared connections the resolver ended at work, by exit
	dnsIdle               time.Duration                     // for how long they wait for a next lookup, see KeepIdle
	dnsSessions           map[string]tls.ClientSessionCache // by exit, see sessions
	dnsViews              map[string]*homeView              // names that are being looked at, of this epoch (dns_from_home.go)
	homeSubnet            netip.Prefix                      // of the visitor from home; none if no name is looked at
	homeDomains           *policy.Table
	homeCandidates        []string
	network               string
	state                 Stats
	sent, received        atomic.Uint64
	routes                *addrRoutes
	sites                 *directdns.Sites // on no list, and domestic
	trackDNS              bool
	outerOnly             bool // no public IP can go direct or select a secondary exit
	guardOuter            bool // a listed name can route an ECH flow directly
	namedExits            bool
	observe               func(Decision)
	blockQUIC             bool
	requeryDomestic       bool
	filterAddresses       bool // IP guards can be chosen without knowing the next flow's protocol or port.

	// DNS work (dns_cache.go): answers kept for repeated queries, and what was asked and opened.
	answers                            dnsAnswerCache
	dnsQueries, dnsCached, dnsUpstream atomic.Uint64

	// Flow decisions (route.go, RouteCounters): by name, by address alone, and on a shared address.
	namedFlows, unnamedFlows, sharedFlows atomic.Uint64
}

type flow struct {
	net.Conn
	engine   *Engine
	cancel   context.CancelFunc
	once     sync.Once
	resolver bool // Explicit engine lookup, never inferred from the destination port.
	shared   bool // A resolver connection of many lookups (dns_share.go), counted in Stats.
	closeErr error
}

func Open(c Config, out Outbounds) (*Engine, error) {
	if c.MaxConnections < 0 || c.DialTimeout < 0 {
		return nil, ErrConfig
	}
	if c.MaxConnections == 0 {
		c.MaxConnections = 512
	}
	if c.DialTimeout == 0 {
		c.DialTimeout = 10 * time.Second
	}
	for _, a := range []netip.AddrPort{c.DirectDNS, c.ProxyDNS} {
		if a != (netip.AddrPort{}) && (!a.IsValid() || a.Port() == 0 || a.Addr().Zone() != "" || a.Addr().IsUnspecified() || a.Addr().IsMulticast()) {
			return nil, ErrConfig
		}
	}
	if home := c.HomeSubnet; home != (netip.Prefix{}) && (!home.IsValid() || home.Bits() == 0 || !home.Addr().IsGlobalUnicast() || home.Addr().IsPrivate()) {
		return nil, ErrConfig
	}
	table, err := policy.Compile(c.Rules, c.Default)
	if err != nil {
		return nil, ErrConfig
	}
	var homeDomains *policy.Table
	if c.HomeSubnet.IsValid() && len(c.HomeDomains) != 0 {
		for _, r := range c.HomeDomains {
			if r.Action != policy.Direct || len(r.CIDRs) != 0 || r.Network != "" || len(r.Ports) != 0 || len(r.Domains)+len(r.Suffixes) == 0 {
				return nil, ErrConfig
			}
		}
		homeDomains, err = policy.Compile(c.HomeDomains, policy.Proxy)
		if err != nil {
			return nil, ErrConfig
		}
	}
	// Keep a private snapshot of the referenced exits. Changes to a caller's
	// draft must not affect a session that has already passed validation.
	exits := table.Outbounds()
	var selected map[string]DialFunc
	if len(exits) > 0 {
		selected = make(map[string]DialFunc, len(exits))
	}
	for _, exit := range exits {
		dial := out.Extra[exit]
		if dial == nil {
			return nil, ErrConfig
		}
		selected[exit] = dial
	}
	out.Extra = selected
	// DNS cannot predict the transport and port of future application traffic.
	transportIndependent, guardOuter := true, false
	for _, r := range c.Rules {
		if r.Network != "" || len(r.Ports) != 0 {
			transportIndependent = false
		}
		if r.Action == policy.Direct && len(r.Domains)+len(r.Suffixes) != 0 {
			guardOuter = true
		}
	}
	trackIP := mayDirectIP(c) || len(exits) > 0
	if c.Addresses == nil {
		c.Addresses = new(Addresses)
	}
	return &Engine{table: table, out: out, routes: c.Addresses.next(), sites: &c.Addresses.sites, limit: c.MaxConnections, timeout: c.DialTimeout,
		proxyDNSTLS: c.ProxyDNSTLS, ipv4Only: c.IPv4Only, roots: c.Roots,
		directDNS: c.DirectDNS, proxyDNS: c.ProxyDNS, networkDNS: c.NetworkDNS, flows: make(map[*flow]struct{}), state: Stats{Generation: 1, Online: true},
		dnsEpoch: 1, dnsIdle: dnsShareIdle,
		observe: c.Observe, blockQUIC: c.BlockUnnamedDirectQUIC,
		trackDNS: guardOuter || trackIP, guardOuter: guardOuter, outerOnly: guardOuter && !trackIP, namedExits: len(exits) > 0,
		filterAddresses: transportIndependent || !trackIP, homeDomains: homeDomains, homeCandidates: slices.Clone(c.HomeCandidates),
		requeryDomestic: transportIndependent && c.RequeryDomesticAnswers && c.DirectDNS.IsValid() && c.ProxyDNS.IsValid(), homeSubnet: c.HomeSubnet}, nil
}

func (e *Engine) Stats() Stats {
	e.mu.Lock()
	defer e.mu.Unlock()
	s := e.state
	s.Sent = e.sent.Load()
	s.Received = e.received.Load()
	return s
}

// ResetDNS invalidates answers and in-flight lookups on the same network.
// Keep client flows and the route guards for addresses clients may still use.
func (e *Engine) ResetDNS() {
	e.mu.Lock()
	if e.state.Closed {
		e.mu.Unlock()
		return
	}
	e.advanceDNSLocked()
	epoch := e.dnsEpoch
	// Large queries and overflow queries skip dnsBatch. Retire their resolver
	// sockets too, using the same bounded flow table as a network change.
	retire := e.retireLocked(true)
	e.mu.Unlock()
	_ = abortRetired(retire)

	// An answer settled before the reset may still be waiting to be cached.
	// Advance the cache fence before returning, without nesting the locks.
	e.answers.mu.Lock()
	e.answers.currentLocked(epoch)
	e.answers.mu.Unlock()
}

func (e *Engine) advanceDNSLocked() {
	e.dnsEpoch++
	e.dnsShares, e.dnsRefusals = nil, nil // their connections end as the epoch's resolver flows
	e.dnsViews = nil                      // those who wait for one leave it, which ends it
	e.dnsBatch.cancelAll()
	e.dnsParents.cancelAll()
}

// UpdateNetwork retires the old interface's flows once, including dials still
// waiting for a socket. Use an opaque interface token, never a Wi-Fi password.
func (e *Engine) UpdateNetwork(token string, online bool) error {
	return e.transition(token, online, false)
}

func (e *Engine) Close() error { return e.transition("", false, true) }

func (e *Engine) transition(token string, online, stop bool) error {
	e.mu.Lock()
	if e.state.Closed {
		e.mu.Unlock()
		if stop {
			return nil
		}
		return ErrClosed
	}
	if !stop && e.network == token && e.state.Online == online {
		e.mu.Unlock()
		return nil
	}
	e.network = token
	e.state.Online = online
	e.state.Closed = stop
	e.state.Generation++
	e.advanceDNSLocked()
	retire := e.retireLocked(false)
	e.mu.Unlock()
	return abortRetired(retire)
}

// Cancel pending dials under e.mu, but close established transports after
// releasing it. No new dial can enter the old DNS epoch or generation.
func (e *Engine) retireLocked(resolversOnly bool) []*flow {
	var retire []*flow
	for f := range e.flows {
		if resolversOnly && !f.resolver {
			continue
		}
		if f.Conn == nil {
			f.cancel()
		} else {
			retire = append(retire, f)
		}
	}
	return retire
}

func abortRetired(retire []*flow) error {
	var result error
	for _, f := range retire {
		if err := f.abort(); err != nil && !errors.Is(err, net.ErrClosed) && result == nil {
			result = err
		}
	}
	return result
}

// DialContext admits one TCP stream or connected UDP socket. Only the selected
// adapter may resolve domain targets. Failed proxy dials never try direct.
func (e *Engine) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	host, rawPort, err := net.SplitHostPort(address)
	if err != nil || host == "" || (network != "tcp" && network != "udp") || strings.ContainsAny(host, "%/@\\?# \r\n\t\x00") {
		return nil, ErrAddress
	}
	p, err := strconv.ParseUint(rawPort, 10, 16)
	if err != nil || p == 0 {
		return nil, ErrAddress
	}
	if parsed, err := netip.ParseAddr(host); err == nil {
		return e.DialFlow(ctx, network, netip.AddrPortFrom(parsed, uint16(p)), "")
	} else if strings.Contains(host, ":") || strings.Trim(host, ".0123456789") == "" {
		return nil, ErrAddress
	}
	route, _ := e.table.DecideRoute(host, netip.Addr{}, network, uint16(p))
	return e.connectRoute(ctx, network, address, route, 0)
}

// connect dials through the primary exit of action.
func (e *Engine) connect(ctx context.Context, network, address string, action policy.Action, expected uint64) (net.Conn, error) {
	return e.connectRoute(ctx, network, address, policy.Route{Action: action}, expected)
}

// connectRoute dials through the exit route names: direct, the primary node, or another exit by its tag.
func (e *Engine) connectRoute(ctx context.Context, network, address string, route policy.Route, expected uint64) (net.Conn, error) {
	return e.connectChecked(ctx, network, address, route, expected, 0)
}

// A resolver dial belongs to a DNS epoch. Ordinary dials only follow the network.
func (e *Engine) connectChecked(ctx context.Context, network, address string, route policy.Route, expected, dnsEpoch uint64) (net.Conn, error) {
	action := route.Action
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	e.mu.Lock()
	if e.state.Closed {
		e.mu.Unlock()
		return nil, ErrClosed
	}
	if !e.state.Online {
		e.mu.Unlock()
		return nil, ErrOffline
	}
	if (expected != 0 && expected != e.state.Generation) || (dnsEpoch != 0 && dnsEpoch != e.dnsEpoch) {
		e.mu.Unlock()
		return nil, ErrChanged
	}
	var dial DialFunc
	switch action {
	case policy.Direct:
		dial = e.out.Direct
	case policy.Proxy:
		dial = e.out.Proxy
		if route.Outbound != "" {
			// Another exit: missing means refused, never the primary node instead.
			dial = e.out.Extra[route.Outbound]
		}
	default:
		e.state.Rejected++
		e.mu.Unlock()
		return nil, ErrBlocked
	}
	if dial == nil {
		e.state.Rejected++
		e.mu.Unlock()
		return nil, ErrOutbound
	}
	if len(e.flows) >= e.limit {
		e.state.Rejected++
		e.mu.Unlock()
		return nil, ErrBusy
	}
	generation := e.state.Generation
	dctx, cancel := context.WithTimeout(ctx, e.timeout)
	f := &flow{engine: e, cancel: cancel, resolver: dnsEpoch != 0}
	e.flows[f] = struct{}{}
	e.state.Pending++
	e.mu.Unlock()

	conn, err := dial(dctx, network, address)
	e.mu.Lock()
	e.state.Pending--
	switch {
	case e.state.Closed:
		err = ErrClosed
	case generation != e.state.Generation || (dnsEpoch != 0 && dnsEpoch != e.dnsEpoch):
		err = ErrChanged
	case dctx.Err() != nil:
		err = dctx.Err()
	case err == nil && conn == nil:
		err = ErrOutbound
	}
	cancel()
	f.cancel = nil
	if err != nil {
		delete(e.flows, f)
		e.state.Failed++
		e.mu.Unlock()
		if conn != nil {
			if a, ok := conn.(interface{ Abort() error }); ok {
				_ = a.Abort()
			} else {
				_ = conn.Close()
			}
		}
		return nil, err
	}
	f.Conn = conn
	e.state.Active++
	e.state.Opened++
	e.mu.Unlock()
	return f, nil
}

func (f *flow) Read(p []byte) (int, error) {
	n, err := f.Conn.Read(p)
	if n > 0 {
		f.engine.received.Add(uint64(n))
	}
	return n, err
}

func (f *flow) Write(p []byte) (int, error) {
	n, err := f.Conn.Write(p)
	if n > 0 {
		f.engine.sent.Add(uint64(n))
	}
	return n, err
}

// CloseWrite allows a stream relay to finish uploading while it drains a reply.
func (f *flow) CloseWrite() error {
	if c, ok := f.Conn.(interface{ CloseWrite() error }); ok {
		return c.CloseWrite()
	}
	return errors.ErrUnsupported
}

// A retired physical path cannot deliver a TLS shutdown alert. Force its
// transport closed even when another goroutine is already in graceful Close.
func (f *flow) abort() error {
	if a, ok := f.Conn.(interface{ Abort() error }); ok {
		err := a.Abort()
		f.once.Do(func() { f.release(err) })
		return err
	}
	return f.Close()
}

func (f *flow) release(err error) {
	f.closeErr = err
	e := f.engine
	e.mu.Lock()
	delete(e.flows, f)
	e.state.Active--
	if f.shared {
		e.state.SharedDNS--
	}
	e.mu.Unlock()
}

func (f *flow) Close() error {
	f.once.Do(func() { f.release(f.Conn.Close()) })
	return f.closeErr
}
