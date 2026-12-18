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
	"syscall"
	"unsafe"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/control"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/common/logger"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/x/list"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
	"golang.org/x/sys/unix"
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

	plat := newOhosPlatformAdapter(params.TunFd)

	ctx := context.Background()
	ctx = filemanager.WithDefault(ctx, workDir, cacheDir, os.Getuid(), os.Getgid())
	ctx = box.Context(
		ctx,
		include.InboundRegistry(),
		include.OutboundRegistry(),
		include.EndpointRegistry(),
		include.DNSTransportRegistry(),
		include.ServiceRegistry(),
		include.CertificateProviderRegistry(),
	)
	ctx = service.ContextWith[adapter.PlatformInterface](ctx, plat)

	parsedOptions, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(params.ConfigJSON))
	if err != nil {
		return nil, E.Cause(err, "decode sing-box config")
	}

	boxInstance, err := box.New(box.Options{
		Options: parsedOptions,
		Context: ctx,
	})
	if err != nil {
		return nil, E.Cause(err, "create sing-box instance")
	}

	dnsRouter := service.FromContext[adapter.DNSRouter](ctx)
	plat.dnsRouter = dnsRouter

	tracker := &linkflowTrafficTracker{}
	if router := boxInstance.Router(); router != nil {
		router.AppendTracker(tracker)
	}

	if err := boxInstance.Start(); err != nil {
		_ = boxInstance.Close()
		return nil, E.Cause(err, "start sing-box instance")
	}

	return &singBoxInstance{
		box:       boxInstance,
		dnsRouter: dnsRouter,
		platform:  plat,
		tracker:   tracker,
	}, nil
}

type singBoxInstance struct {
	mu        sync.Mutex
	box       *box.Box
	dnsRouter adapter.DNSRouter
	platform  *ohosPlatformAdapter
	tracker   *linkflowTrafficTracker
}

func (s *singBoxInstance) Stop() error {
	s.mu.Lock()
	b := s.box
	s.box = nil
	s.dnsRouter = nil
	s.mu.Unlock()
	if b == nil {
		return nil
	}
	return b.Close()
}

func (s *singBoxInstance) ApplyNetworkUpdate(update NetworkUpdate) (bool, bool, error) {
	s.mu.Lock()
	b := s.box
	d := s.dnsRouter
	p := s.platform
	s.mu.Unlock()
	if b == nil || p == nil {
		return false, false, nil
	}
	if d != nil {
		d.ClearCache()
		d.ResetNetwork()
	}
	b.CloseIdleConnections()
	routerReset := false
	if router := b.Router(); router != nil {
		router.ResetNetwork()
		routerReset = true
	}
	if update.SoftResetOnly {
		return routerReset, false, nil
	}
	ifaceReset := false
	if p.monitor != nil {
		ifaceReset = p.monitor.HandleSystemNetworkChange(update.Bearer, update.IfaceName, update.NetID, update.Available)
	}
	return routerReset, ifaceReset, nil
}

func (s *singBoxInstance) Stats() RuntimeTrafficStats {
	s.mu.Lock()
	p := s.platform
	tr := s.tracker
	s.mu.Unlock()

	var ifaceName string
	if p != nil {
		ifaceName = p.myTunName
	}

	stats, ok := ReadProcNetDevStats(ifaceName)
	stats.TunInterface = ifaceName
	if tr != nil {
		txBytes, rxBytes, activeConns := tr.Snapshot()
		stats.ActiveConnections = activeConns
		if !ok || (stats.RxBytes == 0 && stats.TxBytes == 0 && (rxBytes > 0 || txBytes > 0)) {
			stats.RxBytes = rxBytes
			stats.TxBytes = txBytes
		}
	}
	return stats
}

type linkflowTrafficTracker struct {
	txBytes           atomic.Int64
	rxBytes           atomic.Int64
	activeConnections atomic.Int64
}

var (
	_ adapter.ConnectionTracker = (*linkflowTrafficTracker)(nil)
	_ tun.FlowTracker           = (*atomicFlowTracker)(nil)
)

func (t *linkflowTrafficTracker) Snapshot() (uint64, uint64, int64) {
	tx := t.txBytes.Load()
	rx := t.rxBytes.Load()
	if tx < 0 {
		tx = 0
	}
	if rx < 0 {
		rx = 0
	}
	return uint64(tx), uint64(rx), t.activeConnections.Load()
}

func (t *linkflowTrafficTracker) RoutedConnection(_ context.Context, conn net.Conn, _ adapter.InboundContext, _ adapter.Rule, _ adapter.Outbound) net.Conn {
	t.activeConnections.Add(1)
	wrapped := bufio.NewInt64CounterConn(conn, []*atomic.Int64{&t.txBytes}, []*atomic.Int64{&t.rxBytes})
	return &trackedExtendedConn{
		ExtendedConn: wrapped,
		tracker:      t,
	}
}

func (t *linkflowTrafficTracker) RoutedPacketConnection(_ context.Context, conn N.PacketConn, _ adapter.InboundContext, _ adapter.Rule, _ adapter.Outbound) N.PacketConn {
	t.activeConnections.Add(1)
	wrapped := bufio.NewInt64CounterPacketConn(conn, []*atomic.Int64{&t.txBytes}, nil, []*atomic.Int64{&t.rxBytes}, nil)
	return &trackedPacketConn{
		PacketConn: wrapped,
		tracker:    t,
	}
}

func (t *linkflowTrafficTracker) RoutedFlow(_ context.Context, _ adapter.InboundContext, _ adapter.Rule, _ adapter.Outbound) tun.FlowTracker {
	t.activeConnections.Add(1)
	return &atomicFlowTracker{
		tracker: t,
	}
}

type trackedExtendedConn struct {
	N.ExtendedConn
	tracker *linkflowTrafficTracker
	closed  atomic.Bool
}

func (c *trackedExtendedConn) Close() error {
	if !c.closed.Swap(true) {
		c.tracker.activeConnections.Add(-1)
	}
	return c.ExtendedConn.Close()
}

func (c *trackedExtendedConn) Upstream() any {
	return c.ExtendedConn
}

func (c *trackedExtendedConn) ReaderReplaceable() bool {
	return true
}

func (c *trackedExtendedConn) WriterReplaceable() bool {
	return true
}

type trackedPacketConn struct {
	N.PacketConn
	tracker *linkflowTrafficTracker
	closed  atomic.Bool
}

func (c *trackedPacketConn) Close() error {
	if !c.closed.Swap(true) {
		c.tracker.activeConnections.Add(-1)
	}
	return c.PacketConn.Close()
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
	tracker *linkflowTrafficTracker
	closed  atomic.Bool
}

func (f *atomicFlowTracker) AttachFlow(_ tun.FlowHandle) {}

func (f *atomicFlowTracker) CountForward(n int) {
	f.tracker.txBytes.Add(int64(n))
}

func (f *atomicFlowTracker) CountReverse(n int) {
	f.tracker.rxBytes.Add(int64(n))
}

func (f *atomicFlowTracker) FlowEstablished() {}

func (f *atomicFlowTracker) CloseFlow(_ tun.FlowCloseReason) {
	if !f.closed.Swap(true) {
		f.tracker.activeConnections.Add(-1)
	}
}

var (
	_ adapter.PlatformInterface   = (*ohosPlatformAdapter)(nil)
	_ tun.DefaultInterfaceMonitor = (*ohosInterfaceMonitor)(nil)
)

type ohosPlatformAdapter struct {
	tunFd          int
	networkManager adapter.NetworkManager
	dnsRouter      adapter.DNSRouter
	monitor        *ohosInterfaceMonitor
	myTunName      string
	myTunAddress   []netip.Addr
}

func newOhosPlatformAdapter(tunFd int) *ohosPlatformAdapter {
	return &ohosPlatformAdapter{tunFd: tunFd}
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
	dupFd, err := syscall.Dup(p.tunFd)
	if err != nil {
		return nil, E.Cause(err, "dup tun fd")
	}
	tunName, err := queryTunnelInterfaceName(dupFd)
	if err != nil {
		_ = syscall.Close(dupFd)
		return nil, err
	}
	options.Name = tunName
	options.FileDescriptor = dupFd
	p.myTunName = tunName
	p.myTunAddress = collectTunAddresses(options)
	if options.InterfaceMonitor != nil {
		options.InterfaceMonitor.RegisterMyInterface(tunName)
	}
	return tun.New(*options)
}

func (p *ohosPlatformAdapter) ProcessPlatformOptions(_ option.TunPlatformOptions) error {
	return nil
}

func (p *ohosPlatformAdapter) UsePlatformDefaultInterfaceMonitor() bool {
	return true
}

func (p *ohosPlatformAdapter) CreateDefaultInterfaceMonitor(_ logger.Logger) tun.DefaultInterfaceMonitor {
	p.monitor = &ohosInterfaceMonitor{
		platform: p,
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
	mu           sync.Mutex
	platform     *ohosPlatformAdapter
	myInterfaces []string
	defaultIface *control.Interface
	callbacks    list.List[tun.DefaultInterfaceUpdateCallback]
}

func (m *ohosInterfaceMonitor) Start() error {
	return nil
}

func (m *ohosInterfaceMonitor) Close() error {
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

func (m *ohosInterfaceMonitor) HandleSystemNetworkChange(bearer string, preferredIface string, _ int, available bool) bool {
	if m.platform.networkManager != nil {
		_ = m.platform.networkManager.UpdateInterfaces()
	}
	m.mu.Lock()
	prevName := ""
	prevIndex := -1
	if m.defaultIface != nil {
		prevName = m.defaultIface.Name
		prevIndex = m.defaultIface.Index
	}
	if !available {
		m.defaultIface = nil
	} else {
		m.defaultIface = m.pickPhysicalInterfaceLocked(bearer, preferredIface)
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
	if m.platform.networkManager == nil {
		return nil
	}
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}

	var bearerCandidate *control.Interface
	var fallbackCandidate *control.Interface
	for _, ifi := range ifaces {
		if (ifi.Flags&net.FlagUp) == 0 || (ifi.Flags&net.FlagLoopback) != 0 {
			continue
		}
		if m.isIgnoredInterfaceName(ifi.Name) {
			continue
		}
		found, err := m.platform.networkManager.InterfaceFinder().ByIndex(ifi.Index)
		if err != nil || found == nil {
			continue
		}
		// 1. Exact match to HarmonyOS ConnectionProperties.interfaceName (highest priority)
		if preferredIface != "" && ifi.Name == preferredIface {
			return found
		}
		// 2. Bearer-family prefix match (WIFI -> wlan*, CELLULAR -> rmnet*/ccmni*, ETHERNET -> eth*)
		if bearerCandidate == nil && interfaceMatchesBearer(ifi.Name, bearer) {
			bearerCandidate = found
		}
		// 3. First non-TUN physical UP interface fallback
		if fallbackCandidate == nil {
			fallbackCandidate = found
		}
	}
	if bearerCandidate != nil {
		return bearerCandidate
	}
	return fallbackCandidate
}

func queryTunnelInterfaceName(fd int) (string, error) {
	var ifr [unix.IFNAMSIZ + 64]byte
	_, _, errno := unix.Syscall(
		unix.SYS_IOCTL,
		uintptr(fd),
		uintptr(unix.TUNGETIFF),
		uintptr(unsafe.Pointer(&ifr[0])),
	)
	if errno != 0 {
		return "", fmt.Errorf("TUNGETIFF failed for fd=%d: %w", fd, errno)
	}
	return unix.ByteSliceToString(ifr[:]), nil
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
