//go:build singbox

package engine

import (
	"context"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/sagernet/sing-box/common/certificate"
	"github.com/sagernet/sing-box/option"

	"linkflow.local/core/pkg/minitun"
	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/nodedial"
	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/trojan"
)

// Go probes an idle TCP connection every 15 seconds by default, and each probe wakes the radio while the
// screen is off without ever showing up in the tunnel's byte counters. Use the default core's timing
// (sing-box: five idle minutes, then every 75 seconds), which still finds a peer that vanished silently.
var miniKeepAlive = net.KeepAliveConfig{Enable: true, Idle: 5 * time.Minute, Interval: 75 * time.Second}

// Both direct destinations and the outer proxy socket go through this path.
// Reject names before net.Dialer can perform a system DNS lookup.
func miniProtectedDial(ctx context.Context, network, address string) (net.Conn, error) {
	dst, err := netip.ParseAddrPort(address)
	if err != nil || dst.Port() == 0 || dst.Addr().Zone() != "" || (network != "tcp" && network != "udp") {
		return nil, minibox.ErrAddress
	}
	if !IsNetworkAvailable() {
		return nil, minibox.ErrOffline
	}
	d := net.Dialer{Control: miniProtect, KeepAliveConfig: miniKeepAlive}
	return d.DialContext(ctx, network, dst.String())
}

func miniProtect(_, _ string, raw syscall.RawConn) error {
	var bindErr error
	if err := raw.Control(func(fd uintptr) { bindErr = ProtectSocket(int(fd)) }); err != nil {
		return err
	}
	return bindErr
}

const miniLinked = true

// miniHomeSubnet is where the visitor is said to be whom the node's resolver is asked about unlisted names for (package
// minibox, dns_from_home.go): among the public resolvers of Shanghai Telecom. It is the same for every user and says nothing
// about any of them.
var miniHomeSubnet = netip.MustParsePrefix("202.96.209.0/24")

// miniOverseasEditions are domestic companies' sites for people abroad: WeTV, VooV and AliExpress for the USA. They have
// servers at home as well, but those are not for them, and some that are abroad have addresses on the list of domestic ones.
// They stand before that list. The user's own rules and the lists of names come first.
var miniOverseasEditions = []string{"wetv.vip", "voovmeeting.com", "aliexpress.us"}

func miniConfig(spec miniSpec) minibox.Config {
	cfg := minibox.Config{Default: policy.Proxy, ProxyDNS: spec.DNS, ProxyDNSTLS: true, IPv4Only: !spec.IPv6, NetworkDNS: &networkResolvers,
		MaxConnections: 4096} // above what the stack lets applications open (minitun)
	if r := spec.Routing; r != nil {
		// The plan carries the whole rule order, its private and LAN rules included
		// (MiniBoxRoutingCompiler.ets); names it sends direct resolve through the direct resolver.
		cfg.Default = policy.Action(r.Fallback)
		cfg.Rules = r.policyRules()
		cfg.DirectDNS = spec.LocalDNS
		cfg.BlockUnnamedDirectQUIC = r.BlockUnnamedDirectQUIC
		// sing-box's evaluate / match_response / respond for unlisted names (ProfileConfigManager): a domestic
		// answer from the node's resolver is asked again through the direct resolver.
		if r.Policy == "overseas_proxy" {
			cfg.RequeryDomesticAnswers = true
			// Only the dedicated domestic domain list is evidence for the
			// extra lookup. Never infer ownership from a user's exceptions.
			for i, route := range r.Rules {
				if route.ruleSet == "cn_domains" && route.Action == "direct" {
					cfg.HomeDomains = []policy.Rule{cfg.Rules[i]}
					cfg.HomeSubnet = miniHomeSubnet
					// The public homepages only. International, API and other
					// subdomains retain the normal ownership checks.
					cfg.HomeCandidates = []string{"www.didiglobal.com", "www.joyoung.com"}
					break
				}
			}
			at := slices.IndexFunc(r.Rules, func(rule miniRoute) bool { return rule.ruleSet == "cn_ip" })
			if at < 0 {
				at = len(cfg.Rules)
			}
			cfg.Rules = slices.Insert(cfg.Rules, at, policy.Rule{Action: policy.Proxy, Suffixes: slices.Clone(miniOverseasEditions)})
		}
		return cfg
	}
	if spec.BypassPrivate {
		// Keep parity with the profile's ip_is_private rule for literal IPs.
		cfg.Rules = []policy.Rule{{Action: policy.Direct, CIDRs: []string{
			"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16",
			"224.0.0.0/4", "0.0.0.0/32", "fc00::/7", "fe80::/10", "ff00::/8", "::1/128", "::/128",
		}}}
	}
	if spec.LocalDNS.IsValid() {
		cfg.DirectDNS = spec.LocalDNS
		cfg.Rules = append(cfg.Rules, policy.Rule{Action: policy.Direct, Suffixes: directdns.LocalNames()})
	}
	return cfg
}

func checkMiniSpec(spec miniSpec) error {
	if !spec.DNS.IsValid() || spec.DNS.Port() != 853 || spec.MTU < 1280 || spec.MTU > 65535 {
		return minibox.ErrConfig
	}
	if spec.Routing != nil && !spec.LocalDNS.IsValid() {
		// Domestic and excepted names resolve through the direct resolver; without one they would fail.
		return minibox.ErrConfig
	}
	return nil
}

// miniNodeNames finds nodes given by name through resolver, with help from the network's own ones.
func miniNodeNames(resolver netip.AddrPort, dial minibox.DialFunc) (*nodedial.Dialer, error) {
	names, err := nodedial.New(resolver, dial)
	if err == nil {
		names.Help(&networkResolvers)
	}
	return names, err
}

func startMiniBackend(params StartParams, spec miniSpec) (Instance, error) {
	if !HasSocketProtector() {
		return nil, fmt.Errorf("%s: register a socket protector before starting mini-box", ErrProtectorMissing)
	}
	if err := checkMiniSpec(spec); err != nil {
		return nil, err
	}
	// Use the same bundled public Mozilla roots as LinkFlow on devices where
	// the platform CA directory is unavailable. Never disable verification.
	trust, err := certificate.NewStore(context.Background(), nil, option.CertificateOptions{Store: "mozilla"})
	if err != nil || trust.Pool() == nil {
		return nil, minibox.ErrConfig
	}
	// A node given by name is resolved through the direct resolver, on protected sockets, for each network.
	links := &miniNodeLinks{dial: miniProtectedDial}
	if spec.namesNode() {
		if links.names, err = miniNodeNames(spec.LocalDNS, miniProtectedDial); err != nil {
			return nil, minibox.ErrConfig
		}
		links.dial = links.names.DialContext
	}
	proxy, extra, err := links.outbounds(spec, trust.Pool(), params)
	if err != nil {
		return nil, err
	}
	return startMiniLinked(params, spec, minibox.Outbounds{Proxy: proxy, Direct: miniProtectedDial, Extra: extra}, trust.Pool(), links)
}

// namesNode reports whether any node of the document is given by name.
func (s miniSpec) namesNode() bool {
	return s.anyNode(func(x miniExit) bool { return x.Host != "" })
}

// miniNodeLinks is what the adapters of one instance keep between flows: the addresses of named nodes, the
// QUIC connections of Hysteria2 and TUIC nodes, and AnyTLS connections waiting for a next flow. All of them belong
// to the network they were made on.
type miniNodeLinks struct {
	dial  minibox.DialFunc
	names *nodedial.Dialer // nil unless a node is given by name
	quic  []*miniQUICOutbound
	pools []*miniAnyTLSOutbound
	lines []*tcpLines   // the TCP connections of each node
	nodes *nodeFailover // nil unless the user has named backups
}

// These three follow the instance's network and its end. An instance whose outbounds keep nothing has no links.
func (l *miniNodeLinks) forgetNames() {
	if l != nil && l.names != nil {
		l.names.Reset()
	}
}

func (l *miniNodeLinks) moved() {
	if l != nil {
		for _, q := range l.quic {
			q.moved()
		}
		for _, p := range l.pools {
			p.moved()
		}
	}
}

func (l *miniNodeLinks) close() {
	if l != nil {
		for _, q := range l.quic {
			q.close()
		}
		for _, p := range l.pools {
			p.close()
		}
	}
}

// miniProxyOutbound builds the primary node's adapter, on the protected dialer. VLESS uses sing-box's
// REALITY or TLS client and sing-vmess's VLESS client (mini_vless_singbox.go, mini_vless_tls_singbox.go). Nothing falls
// back to another protocol, from REALITY to plain TLS or to direct.
func miniProxyOutbound(spec miniSpec, roots *x509.CertPool) (minibox.DialFunc, error) {
	return (&miniNodeLinks{dial: miniProtectedDial}).outbound(spec.primary(), roots)
}

// outbound builds the adapter of one node, the primary or another exit, with a watch on its TCP connections.
func (l *miniNodeLinks) outbound(x miniExit, roots *x509.CertPool) (minibox.DialFunc, error) {
	n, err := l.node(x, roots)
	return n.dial, err
}

// miniNodeLink is one node's adapter, and what it keeps, depending on the protocol.
type miniNodeLink struct {
	dial  minibox.DialFunc
	place nodePlace
	pool  *miniAnyTLSOutbound // nil unless it is an AnyTLS node
}

func (l *miniNodeLinks) node(x miniExit, roots *x509.CertPool) (n miniNodeLink, err error) {
	quic, pools := len(l.quic), len(l.pools)
	lines := newTCPLines(miniProtectedDial)
	lines.kept = x.Protocol == "anytls"
	if n.dial, err = l.adapter(x, lines.watch(l.dial), roots); err != nil {
		return n, err
	}
	if len(l.quic) > quic {
		n.place = l.quic[quic] // over QUIC a node looks after its lookups itself
		return n, nil
	}
	l.lines = append(l.lines, lines)
	if len(l.pools) > pools {
		n.pool = l.pools[pools]
		n.pool.silent = lines.silent
	}
	n.dial, n.place = lines.lookups(n.dial), lines
	return n, nil
}

func (l *miniNodeLinks) adapter(x miniExit, dial minibox.DialFunc, roots *x509.CertPool) (minibox.DialFunc, error) {
	switch x.Protocol {
	case "", "trojan":
		if x.Trojan != (miniTrojanOptions{}) {
			return newMiniTrojanOutbound(x.Trojan, dial, roots)
		}
		if x.Host != "" {
			return trojan.NewNamed(x.Host, x.Endpoint.Port(), x.ServerName, x.Password, dial, roots)
		}
		return trojan.NewWithRoots(x.Endpoint, x.ServerName, x.Password, dial, roots)
	case "vless":
		if x.VLESS.TLS {
			return newMiniVLESSTLSOutbound(x.VLESS, dial, roots)
		}
		return newMiniVLESSOutbound(x.VLESS, dial)
	case "shadowsocks":
		return newMiniShadowsocksOutbound(x.Shadowsocks, dial)
	case "vmess":
		return newMiniVMessOutbound(x.VMess, dial, roots)
	case "hysteria2", "tuic":
		var q *miniQUICOutbound
		var err error
		if x.Protocol == "tuic" {
			q, err = newMiniTUICOutbound(x.TUIC, dial, roots)
		} else {
			q, err = newMiniHysteria2Outbound(x.Hysteria2, dial, roots)
		}
		if err != nil {
			return nil, err
		}
		q.lookup = minibox.IsLookup
		if l.names != nil {
			q.failed = l.names.Failed
		}
		l.quic = append(l.quic, q)
		return q.connect, nil
	case "anytls":
		p, err := newMiniAnyTLSOutbound(x.AnyTLS, dial, roots)
		if err != nil {
			return nil, err
		}
		l.pools = append(l.pools, p)
		return p.connect, nil
	}
	return nil, minibox.ErrConfig
}

// startMiniInstance runs an instance on outbounds that keep nothing between flows, as the tests' synthetic ones.
func startMiniInstance(params StartParams, spec miniSpec, out minibox.Outbounds, roots *x509.CertPool) (Instance, error) {
	return startMiniLinked(params, spec, out, roots, nil)
}

// startMiniLinked runs an instance on the given outbounds, and links is what those outbounds keep, if anything:
// it follows the instance's network and ends with it. A routed spec gets the plan's rules and the named stack
// (minitun.NewNamed with Engine.DialFlow) on every network generation; without a plan the instance is the one
// global proxy mode always had.
func startMiniLinked(params StartParams, spec miniSpec, out minibox.Outbounds, roots *x509.CertPool, links *miniNodeLinks) (Instance, error) {
	if err := checkMiniSpec(spec); err != nil {
		return nil, err
	}
	m := &miniInstance{
		links:      links,
		registry:   NewConnectionRegistry(DefaultHalfCloseLinger),
		onFatal:    params.OnTunFatal,
		stopped:    make(chan struct{}),
		readerDone: make(chan struct{}),
		ipv6:       spec.IPv6,
		mtu:        spec.MTU,
		named:      spec.Routing != nil,
		resolver:   netip.AddrPortFrom(spec.LocalDNS.Addr(), portDNSOverTLS),
		online:     IsNetworkAvailable(),
		token:      miniNetworkToken(params.InitialBearer, params.InitialIface, 0),
	}
	m.registry.SetOnEntryClosed(params.OnConnectionClosed)
	cfg := miniConfig(spec)
	cfg.Roots = roots
	if m.named {
		cfg.Observe = m.observe
		m.names = namesFor[miniNames](params.Names, params.ConfigJSON)
		cfg.Addresses = &m.names.addresses
	} else if params.Names != nil {
		// A global run also separates the sessions on either side of it.
		*params.Names = keptNames{}
	}
	var err error
	var extra map[string]minibox.DialFunc
	if len(out.Extra) != 0 {
		extra = make(map[string]minibox.DialFunc, len(out.Extra))
		for tag, dial := range out.Extra {
			// Every exit's connections count in the same lifecycle registry and retire with the network.
			extra[tag] = m.track(dial)
		}
	}
	m.engine, err = minibox.Open(cfg, minibox.Outbounds{
		Proxy: m.track(out.Proxy), Direct: m.track(out.Direct), Extra: extra,
	})
	if err != nil {
		return nil, err
	}
	if err = m.engine.UpdateNetwork(m.token, m.online); err != nil {
		_ = m.engine.Close()
		return nil, err
	}
	m.tun, err = OpenManagedTunFd(params.TunFd, "linkflow-mini")
	if err != nil {
		_ = m.engine.Close()
		return nil, err
	}
	if m.online {
		err = m.publishStack()
	}
	if err != nil {
		_ = m.tun.Close()
		_ = m.engine.Close()
		return nil, err
	}
	m.alive.Store(true)
	go m.readPackets()
	return m, nil
}

// miniNames is what a core with rules by name learned from its answers and flows.
type miniNames struct {
	addresses minibox.Addresses
	flows     minitun.Recall
}

type miniInstance struct {
	tun                                    *ManagedTunFd
	stack                                  atomic.Pointer[miniPlane]
	mtu                                    int
	engine                                 *minibox.Engine
	links                                  *miniNodeLinks
	registry                               *ConnectionRegistry
	onFatal                                func(error)
	ipv6                                   bool
	named                                  bool // a routed plan: flows are dialed by their own name
	names                                  *miniNames
	resolver                               netip.AddrPort // of the tunnel, over TLS
	alive                                  atomic.Bool
	firstFailure                           atomic.Pointer[error]
	stopped, readerDone                    chan struct{}
	stopOnce                               sync.Once
	stopErr                                error
	networkMu                              sync.Mutex
	token                                  string
	online                                 bool
	txBytes, rxBytes, txPackets, rxPackets atomic.Uint64
	txErrors, rxErrors, txDrops, rxDrops   atomic.Uint64
	wake                                   trafficWake
	sleep                                  miniSleep
	failed                                 miniFailedLookups
	pace                                   collectorPace
	// Routing decisions by what they rest on; undetermined requests are counted apart (observe).
	routeNamed, routeKept, routeUndetermined, routeRefused atomic.Uint64
}

// observe counts one routing decision of a routed instance: the request's own name, this engine's DNS
// answer keeping a nameless flow on the node, the address alone (an undetermined request), or a refused
// nameless QUIC flow. It runs on the dialing goroutine and only increments a counter.
func (m *miniInstance) observe(d minibox.Decision) {
	switch {
	case d.Refused:
		m.routeRefused.Add(1)
	case d.Origin == minibox.OriginRequest:
		m.routeNamed.Add(1)
	case d.Origin == minibox.OriginDNS:
		m.routeKept.Add(1)
	default:
		m.routeUndetermined.Add(1)
	}
}

// Track the actual adapter connection so engine-initiated closes (also DNS
// transports and interrupted handovers) reach the same lifecycle accounting.
type miniTrackedConn struct {
	net.Conn
	m      *miniInstance
	entry  *TrackedEntry
	tx, rx atomic.Int64
	closed sync.Once
}

func (m *miniInstance) track(dial minibox.DialFunc) minibox.DialFunc {
	if dial == nil {
		return nil // the engine refuses a missing outbound; never call through nil
	}
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		raw, err := dial(ctx, network, address)
		if err != nil || raw == nil {
			return raw, err
		}
		c := &miniTrackedConn{Conn: raw, m: m}
		if socket, ok := raw.(*net.TCPConn); ok {
			m.sleep.add(socket)
		}
		kind := ConnKindStream
		if network == "udp" {
			kind = ConnKindPacket
		}
		c.entry = m.registry.RegisterWithCounters(kind, &c.tx, &c.rx, nil)
		return c, nil
	}
}

func (c *miniTrackedConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.rx.Add(int64(n))
	if n > 0 {
		c.m.used()
	}
	return n, err
}

func (c *miniTrackedConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	c.tx.Add(int64(n))
	if n > 0 {
		c.m.used()
	}
	return n, err
}

func (c *miniTrackedConn) CloseWrite() error {
	if half, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return errors.ErrUnsupported
}

func (c *miniTrackedConn) Close() error {
	err := c.Conn.Close()
	c.closed.Do(c.gone)
	return err
}

func (c *miniTrackedConn) gone() {
	if socket, ok := c.Conn.(*net.TCPConn); ok {
		c.m.sleep.remove(socket)
	}
	c.entry.RecordClosed(CloseReasonNormal)
}

// Abort passes the engine's forced close (a retired network, an engine stop) on to the adapter, so a TLS
// or REALITY stream drops its socket without writing a close alert on a path that is gone. Without it the
// wrapper would hide the adapter's Abort and the engine would fall back to a graceful Close. An adapter
// without Abort is closed normally. The closure is recorded once either way.
func (c *miniTrackedConn) Abort() error {
	var err error
	if a, ok := c.Conn.(interface{ Abort() error }); ok {
		err = a.Abort()
	} else {
		err = c.Conn.Close()
	}
	c.closed.Do(c.gone)
	return err
}

func miniNetworkToken(bearer, iface string, id int) string {
	return fmt.Sprintf("%d/%s/%s", id, bearer, iface)
}

// miniPlane identifies one generation of TCP handshakes and UDP associations.
// A distinct pointer also disambiguates callbacks completing during retirement.
type miniPlane struct {
	*minitun.Stack
	fault  tunWriteFault // the stack writes one packet at a time
	closed atomic.Bool
}

// Close tells the applications that their connections are gone. After it the plane writes nothing any more.
func (p *miniPlane) Close() error {
	err := p.Stack.Close()
	p.closed.Store(true)
	return err
}

// partingTime is how long the TUN may take for the last packets of a stack that ends: those that tell the applications
// that their connections are gone. It normally takes them at once.
const partingTime = 100 * time.Millisecond

func (m *miniInstance) limitWrites(until time.Time) {
	if m.tun != nil && m.tun.file != nil {
		_ = m.tun.file.SetWriteDeadline(until)
	}
}

var errAskedTwice = errors.New("two DNS resets during one lookup")

// exchangeDNS answers a client's lookup. A DNS reset on the same network retires the lookups in flight, whose
// clients are still waiting and would otherwise sit out their own timeout (several seconds). Such a lookup is
// asked once more, on the new DNS epoch, and not again after a second reset. After a network switch the next stack asks
// (miniFailedLookups). For a client that gave up nobody does.
func (m *miniInstance) exchangeDNS(ctx context.Context, query []byte) ([]byte, error) {
	network := m.engine.Stats().Generation
	reset := func(err error) bool {
		return errors.Is(err, minibox.ErrChanged) && m.engine.Stats().Generation == network
	}
	reply, err := m.engine.ExchangeDNS(ctx, query)
	if reset(err) && ctx.Err() == nil {
		if reply, err = m.engine.ExchangeDNS(ctx, query); reset(err) {
			err = errAskedTwice
		}
	}
	if err == nil && !m.ipv6 {
		reply = hideIPv6Wire(reply)
	}
	return reply, err
}

// Called during startup or while holding networkMu, after the prior stack joined. A routed instance
// gets the named stack for every generation, so a network switch never falls back to address-only routing.
func (m *miniInstance) publishStack() error {
	plane := &miniPlane{}
	emit := func(packet []byte) error { return m.emit(plane, packet) }
	var stack *minitun.Stack
	var err error
	if m.named {
		routes := minitun.Routes{Flow: m.dialFlow, Outer: m.engine.DialOuter, Recall: &m.names.flows}
		stack, err = minitun.NewRouted(m.mtu, routes, m.exchangeDNS, emit)
	} else {
		stack, err = minitun.New(m.mtu, m.engine.DialContext, m.exchangeDNS, emit)
	}
	if err != nil {
		return err
	}
	plane.Stack = stack
	stack.OnFailure(func(l minitun.Lookup, err error) {
		if !errors.Is(err, errAskedTwice) {
			m.failed.hold(l)
		}
	})
	m.stack.Store(plane)
	return nil
}

func (m *miniInstance) ApplyNetworkUpdate(u NetworkUpdate) (bool, bool, error) {
	m.networkMu.Lock()
	defer m.networkMu.Unlock()
	if !m.alive.Load() {
		return false, false, nil
	}
	m.links.forgetNames() // another network, or other DNS servers: node names resolve again when next needed
	if u.SoftResetOnly {
		// Refresh DNS only. Neither the interface nor the router was rebuilt.
		m.links.failover().changed(false)
		m.engine.ResetDNS()
		m.askAgain()
		return false, false, nil
	}
	token := miniNetworkToken(u.Bearer, u.IfaceName, u.NetID)
	if m.online == u.Available && (!u.Available || token == m.token) {
		return false, false, nil
	}
	m.links.failover().changed(true) // before anything is closed
	reason := CloseReasonNetworkReset
	if !u.Available {
		reason = CloseReasonOffline
	}
	// Detach before stopping sockets. An old stack may still have client-side
	// handshakes or DNS requests that have not yet obtained an engine flow.
	// Keep admission offline until every such worker has exited.
	old := m.stack.Swap(nil)
	m.registry.BeginSweep(reason)
	if old != nil {
		// Interrupt only a backpressured writer. The reader keeps owning the
		// same TUN descriptor across the handover.
		m.limitWrites(time.Now().Add(partingTime))
	}
	var err error
	if old != nil || !u.Available {
		err = m.engine.UpdateNetwork(token, false)
	}
	if old != nil {
		_ = old.Close() // tells the applications
		m.limitWrites(time.Time{})
	}
	// No flow is left and none can start: nothing picks up a connection of the old network.
	m.links.moved()
	if !m.alive.Load() {
		return false, false, nil
	}
	m.token, m.online = token, u.Available
	if u.Available {
		if onlineErr := m.engine.UpdateNetwork(token, true); onlineErr != nil {
			m.fail(onlineErr)
			return true, true, errors.Join(err, onlineErr)
		}
		if buildErr := m.publishStack(); buildErr != nil {
			m.fail(buildErr)
			return true, true, errors.Join(err, buildErr)
		}
		m.askAgain()
	}
	return true, true, err
}

func (m *miniInstance) Stop() error {
	m.stopOnce.Do(func() {
		m.alive.Store(false)
		close(m.stopped)
		// The applications hear that their connections are gone while there is still a TUN to tell them.
		if plane := m.stack.Load(); plane != nil {
			m.limitWrites(time.Now().Add(partingTime))
			plane.Reset()
		}
		// Unblock the poller first, including any write from the stack's emit callback.
		tunErr := m.tun.Close()
		m.networkMu.Lock()
		m.links.failover().close()
		old := m.stack.Swap(nil)
		m.registry.BeginSweep(CloseReasonCoreStop)
		engineErr := m.engine.Close()
		m.networkMu.Unlock()
		<-m.readerDone
		var stackErr error
		if old != nil {
			stackErr = old.Close()
		}
		m.links.close()
		m.pace.stop()
		m.stopErr = errors.Join(tunErr, engineErr, stackErr)
	})
	return m.stopErr
}

// Publish the cause before alive becomes false. A metrics read can run
// during cleanup, before onFatal reaches the controller.
func (m *miniInstance) tunExit() (error, bool) {
	if m.alive.Load() {
		return nil, false
	}
	if cause := m.firstFailure.Load(); cause != nil {
		return *cause, true
	}
	return errBackendTerminated, true
}

func (m *miniInstance) fail(err error) {
	// Only the first failing goroutine can publish the terminal state.
	if !m.alive.Load() || !m.firstFailure.CompareAndSwap(nil, &err) || !m.alive.CompareAndSwap(true, false) {
		return
	}
	// The reader and stack callbacks cannot wait for their own shutdown.
	go func() {
		_ = m.Stop()
		if m.onFatal != nil {
			m.onFatal(err)
		}
	}()
}

func (m *miniInstance) readPackets() {
	defer close(m.readerDone)
	var retry tunReadRetry
	reader := newMiniUplink()
	raw, _ := m.tun.file.SyscallConn()
	for m.alive.Load() {
		frames, err := reader.read(m.tun, raw)
		if !m.alive.Load() {
			return
		}
		if IsTransientTunError(err) {
			if !retry.wait(m.stopped) {
				return
			}
			continue
		}
		retry.delay = 0
		if err != nil {
			m.txErrors.Add(1)
			m.fail(err)
			return
		}
		m.txPackets.Add(uint64(len(frames)))
		for _, frame := range frames {
			m.txBytes.Add(uint64(len(frame)))
			m.wake.note(len(frame))
		}
		for len(frames) > 0 && m.alive.Load() {
			packet, used := minitun.JoinUpload(frames)
			if err = m.inject(m.stack.Load(), packet, used); err != nil {
				if m.alive.Load() {
					m.txErrors.Add(1)
					m.fail(err)
				}
				return
			}
			frames = frames[used:]
		}
	}
}

// inject hands a packet to plane, or to the next one if that one ends in this moment. If there is none, not yet or for lack of
// a network, it holds what the next one can still use. An error is one of the stack in use.
func (m *miniInstance) inject(plane *miniPlane, packet []byte, frames int) error {
	wanted := m.ipv6 || packet[0]>>4 != 6
	for wanted && plane != nil && IsNetworkAvailable() {
		err := plane.Inject(packet)
		if err == nil {
			return nil
		}
		next := m.stack.Load()
		if errors.Is(err, minitun.ErrPacket) {
			wanted = false
		} else if plane == next {
			return err
		}
		plane = next
	}
	m.txDrops.Add(uint64(frames))
	// Only a single packet can be a DNS question or a TCP opening.
	if wanted && frames == 1 {
		m.keep(packet, plane)
	}
	return nil
}

// emit writes for plane until that one is closed, so also what it tells the applications while it ends.
func (m *miniInstance) emit(plane *miniPlane, packet []byte) error {
	if plane.closed.Load() {
		return nil
	}
	n, err := m.tun.Write(packet)
	if err == nil && n != len(packet) {
		err = io.ErrShortWrite
	}
	if err != nil {
		if !m.alive.Load() || plane != m.stack.Load() {
			return nil // it is ending, and what it could not say any more is no failure
		}
		// A packet rejected for its size says nothing about the health of
		// the TUN. Drop only that packet, without retrying or bypassing policy.
		// The same goes for an interface that is down for the moment.
		if plane.fault.drop(err, time.Now()) {
			m.rxDrops.Add(1)
			return nil
		}
		m.rxErrors.Add(1)
		m.fail(err)
		return err
	}
	m.rxBytes.Add(uint64(n))
	m.rxPackets.Add(1)
	plane.fault.ok()
	m.wake.note(n)
	return nil
}

func (m *miniInstance) setTrafficWake(fn func())   { m.wake.set(fn) }
func (m *miniInstance) trafficMeter() *trafficWake { return &m.wake }

func (m *miniInstance) setPace(percent int, spare bool) { m.pace.set(percent, spare) }

func (m *miniInstance) Stats() RuntimeTrafficStats {
	snapshot := m.registry.Snapshot()
	var routing *RoutingDecisionCounts
	if m.named {
		routing = &RoutingDecisionCounts{
			Named: m.routeNamed.Load(), DNSKept: m.routeKept.Load(),
			Undetermined: m.routeUndetermined.Load(), RefusedQUIC: m.routeRefused.Load(),
		}
	}
	return RuntimeTrafficStats{
		TunInterface: "linkflow-fd", TunChannelAlive: m.alive.Load() && !m.tun.IsClosed(),
		ActiveConnections: snapshot.ActiveTotal, ConnectionLifecycle: snapshot,
		TxBytes: m.txBytes.Load(), RxBytes: m.rxBytes.Load(),
		TxPackets: m.txPackets.Load(), RxPackets: m.rxPackets.Load(),
		TxErrors: m.txErrors.Load(), RxErrors: m.rxErrors.Load(),
		TxDrops: m.txDrops.Load(), RxDrops: m.rxDrops.Load(),
		Routing: routing, Nodes: m.links.failover().stats(),
	}
}
