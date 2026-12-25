//go:build singbox

package engine

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/control"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/x/list"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
)

type singBoxBackend struct{}

func newPlatformBackend() Backend {
	return &singBoxBackend{}
}

func (b *singBoxBackend) IsLinked() bool {
	return true
}

func (b *singBoxBackend) Start(params StartParams) (Instance, error) {
	if !HasSocketProtector() {
		return nil, fmt.Errorf("%s: LF_RegisterProtector must be registered before starting sing-box", ErrProtectorMissing)
	}

	workDir := params.WorkDir
	if workDir == "" {
		workDir = os.TempDir()
	}
	cacheDir := params.CacheDir
	if cacheDir == "" {
		cacheDir = filepath.Join(workDir, "cache")
	}
	_ = os.MkdirAll(workDir, 0o700)
	_ = os.MkdirAll(cacheDir, 0o700)

	plat := newOhosPlatformAdapter(params.TunFd, params.InitialBearer, params.InitialIface, params.OnTunFatal)

	ctx := context.Background()
	ctx = filemanager.WithDefault(ctx, workDir, cacheDir, os.Getuid(), os.Getgid())
	ctx = singBoxContext(ctx)
	ctx = service.ContextWith[adapter.PlatformInterface](ctx, plat)

	parsedOptions, err := readDocument(ctx, params.ConfigJSON)
	if err != nil {
		return nil, E.Cause(err, "decode sing-box config")
	}
	plat.follow(parsedOptions, params)
	ctx = withBackups(ctx, parsedOptions, plat.behind)

	boxInstance, err := box.New(box.Options{
		Options: parsedOptions,
		Context: ctx,
	})
	if err != nil {
		if plat.vpnFile != nil {
			_ = plat.vpnFile.Close()
		}
		return nil, E.Cause(err, "create sing-box instance")
	}

	dnsRouter := service.FromContext[adapter.DNSRouter](ctx)
	connManager := service.FromContext[adapter.ConnectionManager](ctx)
	plat.dnsRouter = dnsRouter

	tracker := trackSingBox(ctx, boxInstance, parsedOptions.Outbounds, params.OnConnectionClosed)

	if err := boxInstance.Start(); err != nil {
		cutoff := tracker.BeginSweep(CloseReasonCoreStop)
		if connManager != nil {
			connManager.CloseAll()
		}
		tracker.CloseAllBefore(cutoff, CloseReasonCoreStop)
		tracker.CloseAll(CloseReasonCoreStop)
		if plat.vpnFile != nil {
			_ = plat.vpnFile.Close()
		}
		_ = boxInstance.Close()
		return nil, E.Cause(err, "start sing-box instance")
	}

	if plat.vpnFile != nil {
		plat.vpnFile.wake.onUse(tracker.sleep.used)
	}
	return &singBoxInstance{
		box:         boxInstance,
		dnsRouter:   dnsRouter,
		connManager: connManager,
		platform:    plat,
		tracker:     tracker,
	}, nil
}

type singBoxInstance struct {
	mu          sync.Mutex
	box         *box.Box
	dnsRouter   adapter.DNSRouter
	connManager adapter.ConnectionManager
	platform    *ohosPlatformAdapter
	tracker     *linkflowTrafficTracker
	stopOnce    sync.Once
	stopErr     error
}

func (s *singBoxInstance) Stop() error {
	s.stopOnce.Do(func() {
		s.mu.Lock()
		b := s.box
		cm := s.connManager
		p := s.platform
		tr := s.tracker
		if p != nil {
			p.failover.close()
		}
		s.box = nil
		s.dnsRouter = nil
		s.connManager = nil
		s.mu.Unlock()
		s.setAsleep(false)

		// 1. Pre-mark live inbound connections as CloseReasonCoreStop BEFORE cm.CloseAll()
		//    so outbound-triggered unwinds attribute to core_stop rather than normal,
		//    then close outbound sockets and any remaining half-closed gVisor inbound handles.
		var cutoff uint64
		if tr != nil {
			cutoff = tr.BeginSweep(CloseReasonCoreStop)
		}
		if cm != nil {
			cm.CloseAll()
		}
		if tr != nil {
			tr.CloseAllBefore(cutoff, CloseReasonCoreStop)
			tr.CloseAll(CloseReasonCoreStop)
		}
		if p != nil {
			p.lookups.close()
		}
		// 2. Close duplicated TUN descriptor & gVisor channel endpoint idempotently
		//    (NEVER closes the HarmonyOS-owned original tunFd).
		if p != nil && p.vpnFile != nil {
			_ = p.vpnFile.Close()
		}
		// 3. Close sing-box lifecycle services.
		if b != nil {
			s.stopErr = b.Close()
		}
	})
	return s.stopErr
}

func (s *singBoxInstance) ApplyNetworkUpdate(update NetworkUpdate) (bool, bool, error) {
	s.mu.Lock()
	b := s.box
	d := s.dnsRouter
	cm := s.connManager
	p := s.platform
	tr := s.tracker
	s.mu.Unlock()
	if b == nil || p == nil {
		return false, false, nil
	}

	if tr != nil && tr.sleep != nil && !update.SoftResetOnly {
		tr.sleep.networkChanged()
	}
	p.failover.changed(!update.SoftResetOnly) // before anything is closed
	// Always clear stale DNS entries and idle outbound pool sockets first.
	if d != nil {
		d.ClearCache()
	}
	b.CloseIdleConnections()

	// Case 1: Soft DNS/route refresh on the same physical interface (or explicit L1 RESET).
	// Router.ResetNetwork() already resets HTTP clients and DNS transports once without closing
	// healthy established connections or triggering a duplicate interface reset.
	if update.SoftResetOnly {
		routerReset := false
		if router := b.Router(); router != nil {
			router.ResetNetwork()
			routerReset = true
		}
		return routerReset, false, nil
	}

	// Case 2: Physical network went OFFLINE (e.g. airplane mode / all bearers lost).
	// Atomically capture cutoffSeq & pre-mark CloseReasonOffline BEFORE cm.CloseAll()
	// so every pre-offline connection attributes its close to offline (never normal) and
	// no connection registered before cutoff can slip through unclosed.
	if !update.Available {
		var cutoffSeq uint64
		if tr != nil {
			cutoffSeq = tr.BeginSweep(CloseReasonOffline)
		}
		if cm != nil {
			cm.CloseAll()
		}
		if tr != nil {
			tr.CloseAllBefore(cutoffSeq, CloseReasonOffline)
		}
		routerReset := false
		if router := b.Router(); router != nil {
			router.ResetNetwork()
			routerReset = true
		}
		ifaceReset := false
		if p.monitor != nil {
			ifaceReset = p.monitor.HandleSystemNetworkChange(update.Bearer, update.IfaceName, update.NetID, false)
		}
		return routerReset, ifaceReset, nil
	}

	// Case 3: Hard physical switch or RESTORED from offline.
	// Pre-mark CloseReasonNetworkReset BEFORE HandleSystemNetworkChange (which triggers
	// NetworkManager.ResetNetwork -> ConnectionManager.CloseAll) so outbound-driven unwinds
	// record network_reset instead of normal, then sweep any remaining half-closed handles <= cutoffSeq.
	var cutoffSeq uint64
	if tr != nil {
		cutoffSeq = tr.BeginSweep(CloseReasonNetworkReset)
	}
	ifaceReset := false
	if p.monitor != nil {
		ifaceReset = p.monitor.HandleSystemNetworkChange(update.Bearer, update.IfaceName, update.NetID, true)
	}
	if tr != nil {
		tr.CloseAllBefore(cutoffSeq, CloseReasonNetworkReset)
	}
	if ifaceReset {
		return true, true, nil
	}

	// Fallback when netId/bearer changed without changing Linux interface name/index:
	// still flush stale outbound connections and router transports once.
	if cm != nil {
		cm.CloseAll()
	}
	if tr != nil {
		tr.CloseAllBefore(cutoffSeq, CloseReasonNetworkReset)
	}
	routerReset := false
	if router := b.Router(); router != nil {
		router.ResetNetwork()
		routerReset = true
	}
	return routerReset, false, nil
}

func (s *singBoxInstance) setTrafficWake(fn func()) {
	if s.platform != nil && s.platform.vpnFile != nil {
		s.platform.vpnFile.wake.set(fn)
	}
}

func (s *singBoxInstance) setAsleep(asleep bool) {
	if s.tracker != nil && s.tracker.sleep != nil {
		s.tracker.sleep.set(asleep)
	}
}

func (s *singBoxInstance) trafficMeter() *trafficWake {
	if s.platform == nil || s.platform.vpnFile == nil {
		return nil
	}
	return &s.platform.vpnFile.wake
}

func (s *singBoxInstance) Stats() RuntimeTrafficStats {
	s.mu.Lock()
	p := s.platform
	tr := s.tracker
	s.mu.Unlock()

	var qStats InterfaceQuerySnapshot
	if p != nil && p.monitor != nil {
		qStats = p.monitor.QueryStats()
	}

	if p != nil && p.vpnFile != nil {
		t := p.vpnFile
		stats := RuntimeTrafficStats{
			TunInterface:            "linkflow-fd",
			TxBytes:                 t.txBytes.Load(),
			RxBytes:                 t.rxBytes.Load(),
			TxPackets:               t.txPackets.Load(),
			RxPackets:               t.rxPackets.Load(),
			RxErrors:                t.writeErrors.Load(),
			TxErrors:                t.readErrors.Load(),
			TunChannelAlive:         t.IsAlive(),
			InterfaceRefreshCount:   qStats.RefreshCount,
			InterfaceEnumCount:      qStats.EnumCount,
			InterfaceAddrQueryCount: qStats.AddrQueryCount,
			InterfaceRefreshSkipped: qStats.RefreshSkipped,
			LastInterfaceCount:      qStats.LastIfaceCount,
		}
		if tr != nil {
			_, _, lc := tr.Snapshot()
			stats.ActiveConnections = lc.ActiveTotal
			stats.ConnectionLifecycle = lc
		}
		stats.Nodes = p.failover.stats()
		return stats
	}

	var ifaceName string
	if p != nil {
		ifaceName = p.myTunName
	}
	stats, ok := ReadProcNetDevStats(ifaceName)
	stats.TunInterface = ifaceName
	stats.TunChannelAlive = true
	stats.InterfaceRefreshCount = qStats.RefreshCount
	stats.InterfaceEnumCount = qStats.EnumCount
	stats.InterfaceAddrQueryCount = qStats.AddrQueryCount
	stats.InterfaceRefreshSkipped = qStats.RefreshSkipped
	stats.LastInterfaceCount = qStats.LastIfaceCount
	if tr != nil {
		txBytes, rxBytes, lc := tr.Snapshot()
		stats.ActiveConnections = lc.ActiveTotal
		stats.ConnectionLifecycle = lc
		if !ok || (stats.RxBytes == 0 && stats.TxBytes == 0 && (rxBytes > 0 || txBytes > 0)) {
			stats.RxBytes = rxBytes
			stats.TxBytes = txBytes
		}
	}
	return stats
}

type linkflowTrafficTracker struct {
	txBytes  atomic.Int64
	rxBytes  atomic.Int64
	registry *ConnectionRegistry
	sleep    *singBoxSleep
}

func (t *linkflowTrafficTracker) routed(exit adapter.Outbound) {
	if t.sleep != nil {
		t.sleep.routed(exit)
	}
}

func newLinkflowTrafficTracker() *linkflowTrafficTracker {
	return &linkflowTrafficTracker{
		registry: NewConnectionRegistry(DefaultHalfCloseLinger),
	}
}

var (
	_ adapter.ConnectionTracker = (*linkflowTrafficTracker)(nil)
	_ tun.FlowTracker           = (*atomicFlowTracker)(nil)
	_ N.WriteCloser             = (*trackedExtendedConn)(nil)
)

func (t *linkflowTrafficTracker) CurrentSeq() uint64 {
	if t == nil || t.registry == nil {
		return 0
	}
	return t.registry.CurrentSeq()
}

func (t *linkflowTrafficTracker) BeginSweep(reason ConnCloseReason) uint64 {
	if t == nil || t.registry == nil {
		return 0
	}
	return t.registry.BeginSweep(reason)
}

func (t *linkflowTrafficTracker) CloseAllBefore(maxSeq uint64, reason ConnCloseReason) int {
	if t == nil || t.registry == nil {
		return 0
	}
	return t.registry.CloseAllBefore(maxSeq, reason)
}

func (t *linkflowTrafficTracker) CloseAll(reason ConnCloseReason) int {
	if t == nil || t.registry == nil {
		return 0
	}
	return t.registry.CloseAll(reason)
}

func (t *linkflowTrafficTracker) Snapshot() (uint64, uint64, ConnectionLifecycleSnapshot) {
	tx := t.txBytes.Load()
	rx := t.rxBytes.Load()
	if tx < 0 {
		tx = 0
	}
	if rx < 0 {
		rx = 0
	}
	var lc ConnectionLifecycleSnapshot
	if t.registry != nil {
		lc = t.registry.Snapshot()
	}
	return uint64(tx), uint64(rx), lc
}

func (t *linkflowTrafficTracker) RoutedConnection(_ context.Context, conn net.Conn, _ adapter.InboundContext, _ adapter.Rule, exit adapter.Outbound) net.Conn {
	t.routed(exit)
	txCounter := &atomic.Int64{}
	rxCounter := &atomic.Int64{}
	tracked := &trackedExtendedConn{
		ExtendedConn: bufio.NewExtendedConn(conn),
	}
	entry := t.registry.RegisterWithCounters(ConnKindStream, txCounter, rxCounter, nil)
	tracked.entry = entry
	entry.AttachCloseFn(func() {
		_ = tracked.Close()
	})
	// Wrap CounterConn outside trackedExtendedConn so:
	// - UnwrapCountReader unwraps both CounterConn & trackedExtendedConn (ReaderReplaceable=true) to gTCPConn ReadWaiter.
	// - UnwrapCountWriter + UnwrapWriter stops at trackedExtendedConn (WriterReplaceable=false) so CloseWrite() tracks half-close.
	return bufio.NewInt64CounterConn(tracked, []*atomic.Int64{&t.txBytes, txCounter}, []*atomic.Int64{&t.rxBytes, rxCounter})
}

func (t *linkflowTrafficTracker) RoutedPacketConnection(_ context.Context, conn N.PacketConn, _ adapter.InboundContext, _ adapter.Rule, exit adapter.Outbound) N.PacketConn {
	t.routed(exit)
	txCounter := &atomic.Int64{}
	rxCounter := &atomic.Int64{}
	wrapped := bufio.NewInt64CounterPacketConn(conn, []*atomic.Int64{&t.txBytes, txCounter}, nil, []*atomic.Int64{&t.rxBytes, rxCounter}, nil)
	tracked := &trackedPacketConn{
		PacketConn: wrapped,
	}
	entry := t.registry.RegisterWithCounters(ConnKindPacket, txCounter, rxCounter, nil)
	tracked.entry = entry
	entry.AttachCloseFn(func() {
		_ = tracked.Close()
	})
	return tracked
}

func (t *linkflowTrafficTracker) RoutedFlow(_ context.Context, _ adapter.InboundContext, _ adapter.Rule, exit adapter.Outbound) tun.FlowTracker {
	t.routed(exit)
	txCounter := &atomic.Int64{}
	rxCounter := &atomic.Int64{}
	entry := t.registry.RegisterWithCounters(ConnKindFlow, txCounter, rxCounter, nil)
	return &atomicFlowTracker{
		tracker:   t,
		entry:     entry,
		txCounter: txCounter,
		rxCounter: rxCounter,
	}
}

type trackedExtendedConn struct {
	N.ExtendedConn
	entry     *TrackedEntry
	closeOnce sync.Once
	closeErr  error
}

func (c *trackedExtendedConn) Close() error {
	c.closeOnce.Do(func() {
		if c.entry != nil {
			c.entry.RecordClosed(CloseReasonNormal)
		}
		// Only set an immediate deadline if the underlying lazy connection already completed handshake,
		// so we never trigger HandshakeContext on a pre-handshake gLazyConn while still unblocking
		// any goroutine parked in gTCPConn.WaitReadBuffer / readTo.
		if !N.NeedHandshakeForRead(c.ExtendedConn) && !N.NeedHandshakeForWrite(c.ExtendedConn) {
			_ = c.ExtendedConn.SetDeadline(time.Now())
		}
		c.closeErr = c.ExtendedConn.Close()
	})
	return c.closeErr
}

func (c *trackedExtendedConn) CloseWrite() error {
	unwrapped, _ := N.UnwrapCountWriter(c.ExtendedConn, nil)
	if wc, ok := N.UnwrapWriter(unwrapped).(N.WriteCloser); ok {
		if c.entry != nil {
			c.entry.MarkHalfClosed()
		}
		return wc.CloseWrite()
	}
	return c.Close()
}

func (c *trackedExtendedConn) Upstream() any {
	return c.ExtendedConn
}

func (c *trackedExtendedConn) ReaderReplaceable() bool {
	return true
}

func (c *trackedExtendedConn) WriterReplaceable() bool {
	return false
}

type trackedPacketConn struct {
	N.PacketConn
	entry     *TrackedEntry
	closeOnce sync.Once
	closeErr  error
}

func (c *trackedPacketConn) Close() error {
	c.closeOnce.Do(func() {
		if c.entry != nil {
			c.entry.RecordClosed(CloseReasonNormal)
		}
		_ = c.PacketConn.SetReadDeadline(time.Now())
		c.closeErr = c.PacketConn.Close()
	})
	return c.closeErr
}

func (c *trackedPacketConn) Upstream() any {
	return c.PacketConn
}

func (c *trackedPacketConn) ReaderReplaceable() bool {
	return true
}

func (c *trackedPacketConn) WriterReplaceable() bool {
	return true
}

type atomicFlowTracker struct {
	tracker   *linkflowTrafficTracker
	entry     *TrackedEntry
	txCounter *atomic.Int64
	rxCounter *atomic.Int64
}

func (f *atomicFlowTracker) AttachFlow(handle tun.FlowHandle) {
	if f.entry == nil || handle == nil {
		return
	}
	f.entry.AttachCloseFn(func() {
		handle.CloseFlow()
	})
}

func (f *atomicFlowTracker) CountForward(n int) {
	f.tracker.txBytes.Add(int64(n))
	if f.txCounter != nil {
		f.txCounter.Add(int64(n))
	}
}

func (f *atomicFlowTracker) CountReverse(n int) {
	f.tracker.rxBytes.Add(int64(n))
	if f.rxCounter != nil {
		f.rxCounter.Add(int64(n))
	}
}

func (f *atomicFlowTracker) FlowEstablished() {}

func (f *atomicFlowTracker) CloseFlow(reason tun.FlowCloseReason) {
	if f.entry == nil {
		return
	}
	mapped := CloseReasonReset
	switch reason {
	case tun.FlowCloseFinished:
		mapped = CloseReasonNormal
	case tun.FlowCloseTimeout:
		mapped = CloseReasonTimeout
	default:
		mapped = CloseReasonReset
	}
	f.entry.RecordClosed(mapped)
}

var (
	_ adapter.PlatformInterface   = (*ohosPlatformAdapter)(nil)
	_ tun.DefaultInterfaceMonitor = (*ohosInterfaceMonitor)(nil)
)

type ohosPlatformAdapter struct {
	tunFd          int
	initialBearer  string
	initialIface   string
	onTunFatal     func(err error)
	networkManager adapter.NetworkManager
	dnsRouter      adapter.DNSRouter
	monitor        *ohosInterfaceMonitor
	myTunName      string
	vpnFile        *harmonyVPNFile
	myTunAddress   []netip.Addr
	ipv4Only       bool           // the tunnel carries no IPv6; these are set before the core is made
	names          *addressNames  // nil unless the document's rules go by name
	answers        *answerSources // provenance of cached answers, local to this core
	lookups        heldLookups
	resolver       netip.AddrPort // of the tunnel, over TLS
	document       string
	nodes          *failoverKeeper
	behind         map[string]M.Socksaddr // see resolversBehind
	failover       *nodeFailover          // nil if the user has no backups
	ownerDiag      *OwnerUidDiagTracker
}

func newOhosPlatformAdapter(tunFd int, initialBearer string, initialIface string, onTunFatal func(err error)) *ohosPlatformAdapter {
	return &ohosPlatformAdapter{
		tunFd:         tunFd,
		initialBearer: initialBearer,
		initialIface:  initialIface,
		onTunFatal:    onTunFatal,
		// Default OFF: API 23+ getConnectOwnerUid lookup is strictly diagnostic and never blocks forwarding.
		ownerDiag: NewOwnerUidDiagTracker(DefaultOwnerUidDiagConfig(), nil),
	}
}

// follow takes from the document what the resolvers and the inbound have to know.
func (p *ohosPlatformAdapter) follow(options option.Options, params StartParams) {
	p.ipv4Only, p.resolver = carriesIPv4Only(options), tunnelResolverOf(options)
	p.document, p.nodes, p.behind = params.ConfigJSON, params.Nodes, resolversBehind(options)
	if options.DNS != nil && options.DNS.ReverseMapping {
		p.names = namesFor[addressNames](params.Names, params.ConfigJSON)
		p.answers = p.names.newSources()
	} else if params.Names != nil {
		*params.Names = keptNames{}
	}
}

func (p *ohosPlatformAdapter) Initialize(networkManager adapter.NetworkManager) error {
	p.networkManager = networkManager
	return nil
}

func (p *ohosPlatformAdapter) UsePlatformAutoDetectInterfaceControl() bool {
	return true
}

func (p *ohosPlatformAdapter) AutoDetectInterfaceControl(fd int) error {
	return ProtectSocket(fd)
}

func (p *ohosPlatformAdapter) UsePlatformInterface() bool {
	return true
}

func (p *ohosPlatformAdapter) OpenInterface(options *tun.Options, _ option.TunPlatformOptions) (tun.Tun, error) {
	if p.tunFd < 0 {
		return nil, E.New("invalid HarmonyOS tunFd")
	}
	// HarmonyOS owns tunnel setup and teardown. Use only a duplicated, CLOEXEC,
	// nonblocking copy of the descriptor returned by VpnConnection.create().
	// Avoid /dev/net/tun, TUNGETIFF ioctl, and Fstat (which return EACCES in sandbox).
	managed, err := OpenManagedTunFd(p.tunFd, "harmony-vpn")
	if err != nil {
		return nil, E.Cause(err, "open managed HarmonyOS VPN fd")
	}
	options.Name = "linkflow-fd" // local label only, not claiming OS interface name
	options.FileDescriptor = managed.DupFd()
	p.myTunName = ""
	p.myTunAddress = collectTunAddresses(options)
	vpnFile := &harmonyVPNFile{
		managed: managed,
		mtu:     options.MTU,
		onFatal: p.onTunFatal,
		stopped: make(chan struct{}),
	}
	vpnFile.alive.Store(true)
	p.vpnFile = vpnFile
	return vpnFile, nil
}

// harmonyVPNFile wraps the HarmonyOS L3 TUN packet descriptor with gVisor's channel.Endpoint.
// Both reader and writer block on OS netpoll/channel instead of periodic polling, and any
// unexpected fatal I/O exit propagates immediately to Controller via onFatal.
type harmonyVPNFile struct {
	managed                                                         *ManagedTunFd
	mtu                                                             uint32
	ep                                                              *channel.Endpoint
	onFatal                                                         func(err error)
	alive                                                           atomic.Bool
	stopped                                                         chan struct{} // ends a read retry early
	stopOnce                                                        sync.Once
	closeOnce                                                       sync.Once
	fatalOnce                                                       sync.Once
	txBytes, rxBytes, txPackets, rxPackets, readErrors, writeErrors atomic.Uint64
	wake                                                            trafficWake
}

var _ tun.GVisorTun = (*harmonyVPNFile)(nil)

func (t *harmonyVPNFile) IsAlive() bool {
	return t != nil && t.alive.Load() && t.managed != nil && !t.managed.IsClosed()
}

func (t *harmonyVPNFile) Read(b []byte) (int, error)  { return t.managed.Read(b) }
func (t *harmonyVPNFile) Write(b []byte) (int, error) { return t.managed.Write(b) }
func (t *harmonyVPNFile) Name() (string, error)       { return "linkflow-fd", nil }

func (t *harmonyVPNFile) Start() error {
	if t.ep == nil {
		return E.New("missing gVisor channel endpoint")
	}
	t.alive.Store(true)
	go t.readPackets()
	go t.writePackets()
	return nil
}

func (t *harmonyVPNFile) halt() {
	t.alive.Store(false)
	t.stopOnce.Do(func() {
		if t.stopped != nil {
			close(t.stopped)
		}
	})
}

func (t *harmonyVPNFile) Close() error {
	var err error
	t.closeOnce.Do(func() {
		t.halt()
		if t.ep != nil {
			t.ep.Close()
		}
		if t.managed != nil {
			err = t.managed.Close()
		}
	})
	return err
}

func (t *harmonyVPNFile) reportUnexpectedExit(err error) {
	t.halt()
	if t.managed != nil && t.managed.IsClosed() {
		return
	}
	t.fatalOnce.Do(func() {
		if t.ep != nil {
			t.ep.Close()
		}
		if t.managed != nil {
			_ = t.managed.Close()
		}
		if t.onFatal != nil {
			t.onFatal(err)
		}
	})
}

func (t *harmonyVPNFile) UpdateRouteOptions(o tun.Options) error {
	if o.AutoRoute {
		return E.New("routes are managed by HarmonyOS")
	}
	return nil
}

func (t *harmonyVPNFile) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	v := pkt.ToView()
	defer v.Release()
	n, err := t.Write(v.AsSlice())
	if err == nil && n > 0 {
		t.rxBytes.Add(uint64(n))
		t.rxPackets.Add(1)
		t.wake.note(n)
	} else {
		t.writeErrors.Add(1)
	}
	return n, err
}

func (t *harmonyVPNFile) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	t.ep = channel.New(256, t.mtu, "")
	return t.ep, stack.NICOptions{}, nil
}

func (t *harmonyVPNFile) readPackets() {
	buf := make([]byte, 65535)
	var retry tunReadRetry
	for {
		n, err := t.Read(buf)
		if err != nil {
			if t.managed.IsClosed() {
				return
			}
			if IsTransientTunError(err) {
				// Without a wait, a descriptor that keeps failing for now would hold a CPU core.
				if !retry.wait(t.stopped) {
					return
				}
				continue
			}
			t.readErrors.Add(1)
			t.reportUnexpectedExit(err)
			return
		}
		if n == 0 {
			if t.managed.IsClosed() {
				return
			}
			t.readErrors.Add(1)
			t.reportUnexpectedExit(E.New("TUN read returned EOF"))
			return
		}
		retry.delay = 0
		proto := header.IPv4ProtocolNumber
		if buf[0]>>4 == 6 {
			proto = header.IPv6ProtocolNumber
		} else if buf[0]>>4 != 4 {
			t.readErrors.Add(1)
			continue
		}
		t.txBytes.Add(uint64(n))
		t.txPackets.Add(1)
		t.wake.note(n)
		pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(buf[:n])})
		t.ep.InjectInbound(proto, pkt)
		pkt.DecRef()
	}
}

func (t *harmonyVPNFile) writePackets() {
	consecutiveErrs := 0
	var fault tunWriteFault
	for {
		pkt := t.ep.ReadContext(context.Background())
		if pkt == nil {
			return
		}
		_, err := t.WritePacket(pkt)
		pkt.DecRef()
		if err == nil {
			consecutiveErrs = 0
			fault.ok()
			continue
		}
		if t.managed.IsClosed() {
			return
		}
		if fault.drop(err, time.Now()) {
			// Only this packet is lost (WritePacket counted it). A burst that finds the system short of
			// buffers fails many times within microseconds and says nothing about the descriptor.
			continue
		}
		if IsFatalTunError(err) || E.IsClosed(err) {
			t.reportUnexpectedExit(err)
			return
		}
		consecutiveErrs++
		if consecutiveErrs >= 16 {
			t.reportUnexpectedExit(E.Cause(err, "consecutive TUN write failures"))
			return
		}
	}
}

func (p *ohosPlatformAdapter) ProcessPlatformOptions(_ option.TunPlatformOptions) error {
	return nil
}

func (p *ohosPlatformAdapter) UsePlatformDefaultInterfaceMonitor() bool {
	return true
}

func (p *ohosPlatformAdapter) CreateDefaultInterfaceMonitor(_ logger.Logger) tun.DefaultInterfaceMonitor {
	p.monitor = &ohosInterfaceMonitor{
		platform:      p,
		initialBearer: p.initialBearer,
		initialIface:  p.initialIface,
		queryTracker:  NewInterfaceQueryTracker(1500),
	}
	return p.monitor
}

func (p *ohosPlatformAdapter) UsePlatformNetworkInterfaces() bool {
	return false
}

func (p *ohosPlatformAdapter) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	return nil, nil
}

func (p *ohosPlatformAdapter) UnderNetworkExtension() bool {
	return false
}

func (p *ohosPlatformAdapter) UnderAppStore() bool {
	return false
}

func (p *ohosPlatformAdapter) NetworkExtensionIncludeAllNetworks() bool {
	return false
}

func (p *ohosPlatformAdapter) ClearDNSCache() {
	if p.dnsRouter != nil {
		p.dnsRouter.ClearCache()
	}
}

func (p *ohosPlatformAdapter) RequestPermissionForWIFIState() error {
	return nil
}

func (p *ohosPlatformAdapter) ReadWIFIState(_ context.Context) adapter.WIFIState {
	return adapter.WIFIState{}
}

func (p *ohosPlatformAdapter) UsePlatformConnectionOwnerFinder() bool {
	return false
}

func (p *ohosPlatformAdapter) FindConnectionOwner(_ *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	return nil, E.New("connection owner lookup not implemented on HarmonyOS")
}

func (p *ohosPlatformAdapter) UsePlatformWIFIMonitor() bool {
	return false
}

func (p *ohosPlatformAdapter) UsePlatformNotification() bool {
	return false
}

func (p *ohosPlatformAdapter) SendNotification(_ *adapter.Notification) error {
	return nil
}

func (p *ohosPlatformAdapter) CancelNotification(_ string, _ int32) error {
	return nil
}

func (p *ohosPlatformAdapter) MyInterfaceAddress() []netip.Addr {
	return p.myTunAddress
}

func (p *ohosPlatformAdapter) UsePlatformNeighborResolver() bool {
	return false
}

func (p *ohosPlatformAdapter) StartNeighborMonitor(_ adapter.NeighborUpdateListener) error {
	return nil
}

func (p *ohosPlatformAdapter) CloseNeighborMonitor(_ adapter.NeighborUpdateListener) error {
	return nil
}

func (p *ohosPlatformAdapter) UsePlatformShell() bool {
	return false
}

func (p *ohosPlatformAdapter) CheckPlatformShell() error {
	return E.New("platform shell unsupported")
}

func (p *ohosPlatformAdapter) OpenShellSession(_ *adapter.PlatformUser, _ string, _ []string, _ string, _ int32, _ int32) (adapter.ShellSession, error) {
	return nil, E.New("platform shell unsupported")
}

func (p *ohosPlatformAdapter) LookupUser(_ string) (*adapter.PlatformUser, error) {
	return nil, E.New("user lookup unsupported")
}

func (p *ohosPlatformAdapter) LookupSFTPServer() (string, error) {
	return "", E.New("sftp unsupported")
}

func (p *ohosPlatformAdapter) ReadSystemSSHHostKey() ([]byte, error) {
	return nil, E.New("ssh host key unsupported")
}

func (p *ohosPlatformAdapter) TailscaleHostname() string {
	return ""
}

func (p *ohosPlatformAdapter) UsePlatformBridge() bool {
	return false
}

func (p *ohosPlatformAdapter) CreateBridge(_ adapter.BridgeOptions) (adapter.BridgeSession, error) {
	return nil, E.New("platform bridge unsupported")
}

type ohosInterfaceMonitor struct {
	mu               sync.Mutex
	platform         *ohosPlatformAdapter
	initialBearer    string
	initialIface     string
	myInterfaces     []string
	defaultIface     *control.Interface
	lastActiveBearer string
	lastActiveNetID  int
	queryTracker     *InterfaceQueryTracker
	callbacks        list.List[tun.DefaultInterfaceUpdateCallback]
}

func (m *ohosInterfaceMonitor) QueryStats() InterfaceQuerySnapshot {
	if m == nil || m.queryTracker == nil {
		return InterfaceQuerySnapshot{}
	}
	return m.queryTracker.Snapshot()
}

func (m *ohosInterfaceMonitor) refreshInterfaces(available bool, samePhysicalBurst bool) {
	if m.platform == nil || m.platform.networkManager == nil {
		return
	}
	nowMs := time.Now().UnixMilli()
	cachedLen := len(m.platform.networkManager.InterfaceFinder().Interfaces())
	if m.queryTracker != nil && !m.queryTracker.ShouldRefresh(available, cachedLen > 0, samePhysicalBurst, nowMs) {
		return
	}
	if !available {
		return
	}
	_ = m.platform.networkManager.UpdateInterfaces()
	if m.queryTracker != nil {
		n := len(m.platform.networkManager.InterfaceFinder().Interfaces())
		m.queryTracker.RecordRefresh(n, nowMs)
	}
}

func (m *ohosInterfaceMonitor) Start() error {
	// Populate initial physical default interface ONCE so sing-box NetworkManager
	// does not start in NetworkPause() before the first OS network callback.
	if m.platform != nil && m.platform.networkManager != nil {
		online := IsNetworkAvailable()
		m.refreshInterfaces(online, false)
		m.mu.Lock()
		if m.defaultIface == nil && online {
			m.defaultIface = m.pickPhysicalInterfaceLocked(m.initialBearer, m.initialIface)
			m.lastActiveBearer = m.initialBearer
		}
		m.mu.Unlock()
	}
	return nil
}

func (m *ohosInterfaceMonitor) Close() error {
	m.mu.Lock()
	m.defaultIface = nil
	m.lastActiveBearer = ""
	m.lastActiveNetID = 0
	m.mu.Unlock()
	return nil
}

func (m *ohosInterfaceMonitor) DefaultInterface() *control.Interface {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.defaultIface
}

func (m *ohosInterfaceMonitor) OverrideAndroidVPN() bool {
	return false
}

func (m *ohosInterfaceMonitor) AndroidVPNEnabled() bool {
	return false
}

func (m *ohosInterfaceMonitor) RegisterCallback(cb tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.callbacks.PushBack(cb)
}

func (m *ohosInterfaceMonitor) UnregisterCallback(elem *list.Element[tun.DefaultInterfaceUpdateCallback]) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.callbacks.Remove(elem)
}

func (m *ohosInterfaceMonitor) RegisterMyInterface(name string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.myInterfaces = append(m.myInterfaces, name)
}

func (m *ohosInterfaceMonitor) MyInterfaces() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]string, len(m.myInterfaces))
	copy(out, m.myInterfaces)
	return out
}

func (m *ohosInterfaceMonitor) HandleSystemNetworkChange(bearer string, preferredIface string, netID int, available bool) bool {
	m.mu.Lock()
	samePhysicalBurst := available &&
		m.defaultIface != nil &&
		netID > 0 &&
		m.lastActiveNetID == netID &&
		m.lastActiveBearer == bearer &&
		(preferredIface == "" || m.defaultIface.Name == preferredIface)
	m.mu.Unlock()

	// Refresh DefaultInterfaceFinder ONLY when online and not a duplicate burst on the same netId/iface.
	m.refreshInterfaces(available, samePhysicalBurst)

	m.mu.Lock()
	prevName := ""
	prevIndex := -1
	if m.defaultIface != nil {
		prevName = m.defaultIface.Name
		prevIndex = m.defaultIface.Index
	}
	if !available {
		m.defaultIface = nil
		m.lastActiveBearer = ""
		m.lastActiveNetID = 0
	} else {
		m.defaultIface = m.pickPhysicalInterfaceLocked(bearer, preferredIface)
		m.lastActiveBearer = bearer
		m.lastActiveNetID = netID
	}
	iface := m.defaultIface
	nextName := ""
	nextIndex := -1
	if iface != nil {
		nextName = iface.Name
		nextIndex = iface.Index
	}
	changed := (prevName != nextName) || (prevIndex != nextIndex) || (!available && prevIndex != -1)
	var cbs []tun.DefaultInterfaceUpdateCallback
	if changed {
		cbs = m.callbacks.Array()
	}
	m.mu.Unlock()

	if !changed {
		return false
	}
	for _, cb := range cbs {
		cb(iface, 0)
	}
	return len(cbs) > 0 || changed
}

func (m *ohosInterfaceMonitor) isIgnoredInterfaceName(name string) bool {
	lower := strings.ToLower(name)
	if strings.Contains(lower, "tun") || strings.Contains(lower, "vpn") {
		return true
	}
	for _, mine := range m.myInterfaces {
		if mine == name {
			return true
		}
	}
	return false
}

func interfaceMatchesBearer(name string, bearer string) bool {
	lower := strings.ToLower(name)
	switch strings.ToUpper(bearer) {
	case "WIFI":
		return strings.HasPrefix(lower, "wlan") || strings.HasPrefix(lower, "wifi")
	case "CELLULAR":
		return strings.HasPrefix(lower, "rmnet") || strings.HasPrefix(lower, "ccmni") || strings.HasPrefix(lower, "wwan") || strings.HasPrefix(lower, "pdp")
	case "ETHERNET":
		return strings.HasPrefix(lower, "eth") || strings.HasPrefix(lower, "en")
	default:
		return false
	}
}

func (m *ohosInterfaceMonitor) pickPhysicalInterfaceLocked(bearer string, preferredIface string) *control.Interface {
	if m.platform == nil || m.platform.networkManager == nil {
		return nil
	}
	// Reuse the already-refreshed InterfaceFinder cache instead of issuing a second
	// netlink net.Interfaces() dump on every network change.
	ifaces := m.platform.networkManager.InterfaceFinder().Interfaces()
	if len(ifaces) == 0 {
		return nil
	}

	var bearerCandidate *control.Interface
	var fallbackCandidate *control.Interface
	for i := range ifaces {
		ifi := ifaces[i]
		if (ifi.Flags&net.FlagUp) == 0 || (ifi.Flags&net.FlagLoopback) != 0 {
			continue
		}
		if m.isIgnoredInterfaceName(ifi.Name) {
			continue
		}
		copyIface := ifi
		// 1. Exact match to HarmonyOS ConnectionProperties.interfaceName (highest priority)
		if preferredIface != "" && ifi.Name == preferredIface {
			return &copyIface
		}
		// 2. Bearer-family prefix match (WIFI -> wlan*, CELLULAR -> rmnet*/ccmni*, ETHERNET -> eth*)
		if bearerCandidate == nil && interfaceMatchesBearer(ifi.Name, bearer) {
			bearerCandidate = &copyIface
		}
		// 3. First non-TUN physical UP interface fallback
		if fallbackCandidate == nil {
			fallbackCandidate = &copyIface
		}
	}
	if bearerCandidate != nil {
		return bearerCandidate
	}
	return fallbackCandidate
}

func collectTunAddresses(options *tun.Options) []netip.Addr {
	addrs := make([]netip.Addr, 0, len(options.Inet4Address)+len(options.Inet6Address))
	for _, p := range options.Inet4Address {
		addrs = append(addrs, p.Addr())
	}
	for _, p := range options.Inet6Address {
		addrs = append(addrs, p.Addr())
	}
	return addrs
}
