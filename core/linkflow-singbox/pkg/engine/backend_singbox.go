//go:build singbox

package engine

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"syscall"
	"unsafe"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/control"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/common/logger"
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

	if err := boxInstance.Start(); err != nil {
		_ = boxInstance.Close()
		return nil, E.Cause(err, "start sing-box instance")
	}

	return &singBoxInstance{
		box:      boxInstance,
		platform: plat,
	}, nil
}

type singBoxInstance struct {
	mu       sync.Mutex
	box      *box.Box
	platform *ohosPlatformAdapter
}

func (s *singBoxInstance) Stop() error {
	s.mu.Lock()
	b := s.box
	s.box = nil
	s.mu.Unlock()
	if b == nil {
		return nil
	}
	return b.Close()
}

func (s *singBoxInstance) NotifyNetworkChange(netType string, netID int, available bool) error {
	s.mu.Lock()
	b := s.box
	p := s.platform
	s.mu.Unlock()
	if b == nil || p == nil {
		return nil
	}
	p.ClearDNSCache()
	if router := b.Router(); router != nil {
		router.ResetNetwork()
	}
	if p.monitor != nil {
		p.monitor.HandleSystemNetworkChange(netType, netID, available)
	}
	return nil
}

var (
	_ adapter.PlatformInterface  = (*ohosPlatformAdapter)(nil)
	_ tun.DefaultInterfaceMonitor = (*ohosInterfaceMonitor)(nil)
)

type ohosPlatformAdapter struct {
	tunFd          int
	networkManager adapter.NetworkManager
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

func (p *ohosPlatformAdapter) ClearDNSCache() {}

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

func (m *ohosInterfaceMonitor) HandleSystemNetworkChange(_ string, _ int, available bool) {
	if m.platform.networkManager != nil {
		_ = m.platform.networkManager.UpdateInterfaces()
	}
	m.mu.Lock()
	if !available {
		m.defaultIface = nil
	} else {
		m.defaultIface = m.pickNonTunInterfaceLocked()
	}
	iface := m.defaultIface
	cbs := m.callbacks.Array()
	m.mu.Unlock()

	for _, cb := range cbs {
		cb(iface, 0)
	}
}

func (m *ohosInterfaceMonitor) pickNonTunInterfaceLocked() *control.Interface {
	if m.platform.networkManager == nil {
		return nil
	}
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	for _, ifi := range ifaces {
		if (ifi.Flags&net.FlagUp) == 0 || (ifi.Flags&net.FlagLoopback) != 0 {
			continue
		}
		isMine := false
		for _, mine := range m.myInterfaces {
			if mine == ifi.Name {
				isMine = true
				break
			}
		}
		if isMine {
			continue
		}
		found, err := m.platform.networkManager.InterfaceFinder().ByIndex(ifi.Index)
		if err == nil && found != nil {
			return found
		}
	}
	return nil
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
