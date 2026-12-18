package engine

import (
	"errors"
	"strings"
	"sync"
	"testing"
)

const validTestConfig = `{
  "dns": {
    "servers": [
      { "tag": "bootstrap", "type": "udp", "server": "223.5.5.5" },
      { "tag": "remote", "type": "tls", "server": "8.8.8.8" }
    ]
  },
  "inbounds": [
    {
      "type": "tun",
      "tag": "tun-in",
      "address": ["10.88.0.2/24"],
      "mtu": 1400,
      "auto_route": false,
      "stack": "gvisor"
    }
  ],
  "outbounds": [
    { "type": "direct", "tag": "direct" }
  ],
  "route": {
    "auto_detect_interface": false,
    "default_domain_resolver": "bootstrap",
    "rules": [
      { "protocol": "dns", "action": "hijack-dns" }
    ]
  }
}`

type fakeBackend struct {
	mu          sync.Mutex
	linked      bool
	failStart   bool
	failStop    bool
	lastParams  StartParams
	failProtect bool
	netEvents   []string
	protectFds  []int
	stats       RuntimeTrafficStats
}

type fakeInstance struct {
	owner *fakeBackend
}

func (b *fakeBackend) IsLinked() bool {
	return b.linked
}

func (b *fakeBackend) Start(params StartParams) (Instance, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.lastParams = params
	if b.failStart {
		return nil, errors.New("dial tcp 1.2.3.4:443 Bearer superSecretToken999: i/o timeout")
	}
	fd := 77
	if b.failProtect {
		fd = -1
	}
	if err := ProtectSocket(fd); err != nil {
		return nil, err
	}
	b.protectFds = append(b.protectFds, fd)
	return &fakeInstance{owner: b}, nil
}

func (i *fakeInstance) Stop() error {
	if i.owner.failStop {
		return errors.New("stop failure")
	}
	return nil
}

func (i *fakeInstance) NotifyNetworkChange(netType string, netID int, available bool) error {
	i.owner.mu.Lock()
	defer i.owner.mu.Unlock()
	i.owner.netEvents = append(i.owner.netEvents, netType)
	return nil
}

func (i *fakeInstance) Stats() RuntimeTrafficStats {
	i.owner.mu.Lock()
	defer i.owner.mu.Unlock()
	return i.owner.stats
}

func TestConfigValidationAntiLoopback(t *testing.T) {
	ctrl := NewController(&fakeBackend{linked: true})
	if rep := ctrl.CheckConfig(validTestConfig); !rep.Valid {
		t.Fatalf("expected valid config to pass, got errors: %v", rep.Errors)
	}

	autoRouteCfg := strings.ReplaceAll(validTestConfig, `"auto_route": false`, `"auto_route": true`)
	if rep := ctrl.CheckConfig(autoRouteCfg); rep.Valid {
		t.Fatalf("expected auto_route=true config to be rejected on HarmonyOS")
	}

	noHijackCfg := `{
		"dns": {"servers": [{"tag":"d","type":"udp","server":"8.8.8.8"}]},
		"inbounds": [{"type":"tun","mtu":1400,"auto_route":false}],
		"outbounds": [{"type":"direct"}],
		"route": {"rules": []}
	}`
	if rep := ctrl.CheckConfig(noHijackCfg); rep.Valid {
		t.Fatalf("expected missing hijack-dns rule to be rejected")
	}

	badMtuCfg := strings.ReplaceAll(validTestConfig, `"mtu": 1400`, `"mtu": 400`)
	if rep := ctrl.CheckConfig(badMtuCfg); rep.Valid {
		t.Fatalf("expected out-of-range MTU to be rejected")
	}
}

func TestFailClosedStubBackendNeverFakesRunning(t *testing.T) {
	ctrl := NewController(&failClosedBackend{})
	res := ctrl.Start(StartParams{
		TunFd:      32,
		ConfigJSON: validTestConfig,
		MemLimitMB: 40,
	})
	if res.OK || res.Running {
		t.Fatalf("expected fail-closed stub not to report running, got %+v", res)
	}
	if res.ErrorCode != ErrCoreNotLinked {
		t.Fatalf("expected %s, got %s", ErrCoreNotLinked, res.ErrorCode)
	}
	status := ctrl.Status()
	if status.Running || status.CoreLinked || status.TunFd != -1 {
		t.Fatalf("unexpected running status for stub: %+v", status)
	}
}

func TestControllerLifecycleProtectorNetworkSwitchAndPower(t *testing.T) {
	SetSocketProtector(func(fd int) int32 {
		if fd <= 0 {
			return -22
		}
		return 0
	})
	defer SetSocketProtector(nil)

	fb := &fakeBackend{
		linked: true,
		stats: RuntimeTrafficStats{
			TunInterface:      "vpn-tun",
			RxBytes:           123456,
			TxBytes:           65432,
			RxPackets:         210,
			TxPackets:         140,
			TxDrops:           1,
			ActiveConnections: 4,
		},
	}
	ctrl := NewController(fb)

	// Invalid TUN fd must be rejected
	badFdRes := ctrl.Start(StartParams{TunFd: -1, ConfigJSON: validTestConfig})
	if badFdRes.OK || badFdRes.ErrorCode != ErrInvalidTunFd {
		t.Fatalf("expected ErrInvalidTunFd, got %+v", badFdRes)
	}

	// Valid start binds real tunFd and runs socket protector
	okRes := ctrl.Start(StartParams{TunFd: 49, ConfigJSON: validTestConfig, MemLimitMB: 40})
	if !okRes.OK || !okRes.Running || okRes.TunFd != 49 {
		t.Fatalf("expected valid start, got %+v", okRes)
	}

	// Duplicate start must fail cleanly
	dupRes := ctrl.Start(StartParams{TunFd: 50, ConfigJSON: validTestConfig})
	if dupRes.OK || dupRes.ErrorCode != ErrAlreadyRunning {
		t.Fatalf("expected ErrAlreadyRunning, got %+v", dupRes)
	}

	// Network switch propagation: duplicate unchanged callbacks MUST NOT trigger extra instance resets
	netRes := ctrl.NotifyNetworkChange("CELLULAR", 104, true)
	if !netRes.OK || !netRes.Running {
		t.Fatalf("expected network change ok, got %+v", netRes)
	}
	dupNetRes := ctrl.NotifyNetworkChange("CELLULAR", 104, true)
	if !dupNetRes.OK || !dupNetRes.Running {
		t.Fatalf("expected duplicate network change ok, got %+v", dupNetRes)
	}
	if len(fb.netEvents) != 1 || fb.netEvents[0] != "CELLULAR" {
		t.Fatalf("expected only 1 reset call for duplicate CELLULAR callback, got %v", fb.netEvents)
	}
	// Explicit RESET forces core reset even when network tuple unchanged
	resetRes := ctrl.NotifyNetworkChange("RESET", 104, true)
	if !resetRes.OK {
		t.Fatalf("expected explicit RESET ok, got %+v", resetRes)
	}
	if len(fb.netEvents) != 2 || fb.netEvents[1] != "RESET" {
		t.Fatalf("expected explicit RESET to reach backend, got %v", fb.netEvents)
	}

	// Power tuning clamps on screen_off/power_save and restores baseMemLimitMB=40 on normal!
	pmRes := ctrl.UpdatePowerMode(PowerModeScreenOff)
	if !pmRes.OK {
		t.Fatalf("expected power mode update ok, got %+v", pmRes)
	}
	st := ctrl.Status()
	if st.MemLimitMB != 28 || st.PowerMode != PowerModeScreenOff {
		t.Fatalf("expected MemLimitMB=28 on screen_off, got %+v", st)
	}
	pmSave := ctrl.UpdatePowerMode(PowerModePowerSave)
	if !pmSave.OK || ctrl.Status().MemLimitMB != 32 {
		t.Fatalf("expected MemLimitMB=32 on power_save, got %+v", ctrl.Status())
	}
	pmRestore := ctrl.UpdatePowerMode(PowerModeNormal)
	if !pmRestore.OK || ctrl.Status().MemLimitMB != 40 || ctrl.Status().PowerMode != PowerModeNormal {
		t.Fatalf("expected MemLimitMB=40 restored on normal after screen_off/power_save, got %+v", ctrl.Status())
	}

	// Metrics must include TUN traffic, drops, active connections, CoreResetCount, and open FD count while running
	m := ctrl.Metrics()
	if m.StartCount != 1 || m.NetworkSwitches != 2 || m.CoreResetCount != 2 || m.ProtectSuccess < 1 {
		t.Fatalf("unexpected base metrics: %+v", m)
	}
	if m.TunInterface != "vpn-tun" || m.TunRxBytes != 123456 || m.TunTxBytes != 65432 ||
		m.TunTxDrops != 1 || m.ActiveConnections != 4 || m.OpenFdCount <= 0 {
		t.Fatalf("expected populated TUN & FD metrics, got %+v", m)
	}

	// Stop releases tunFd cleanly
	stopRes := ctrl.Stop()
	if !stopRes.OK || stopRes.Running || stopRes.TunFd != -1 {
		t.Fatalf("expected clean stop, got %+v", stopRes)
	}
	if mAfter := ctrl.Metrics(); mAfter.StopCount != 1 || mAfter.Running {
		t.Fatalf("expected StopCount=1 and Running=false, got %+v", mAfter)
	}

	// Failure redacts secrets in error message
	fb.failStart = true
	failRes := ctrl.Start(StartParams{TunFd: 32, ConfigJSON: validTestConfig})
	if failRes.OK || strings.Contains(failRes.ErrorMessage, "superSecretToken999") {
		t.Fatalf("expected secret redacted from Start error, got %q", failRes.ErrorMessage)
	}
}

func TestParseProcNetDevAndOpenFdCount(t *testing.T) {
	sample := `Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo:  102400     512    0    0    0     0          0         0   102400     512    0    0    0     0       0          0
vpn-tun: 9876543   4321    2    5    0     0          0         0  1234567    1234    1    3    0     0       0          0
`
	stats, ok := ParseProcNetDev(sample, "vpn-tun")
	if !ok {
		t.Fatalf("expected vpn-tun line to parse successfully")
	}
	if stats.RxBytes != 9876543 || stats.RxPackets != 4321 || stats.RxErrors != 2 || stats.RxDrops != 5 ||
		stats.TxBytes != 1234567 || stats.TxPackets != 1234 || stats.TxErrors != 1 || stats.TxDrops != 3 {
		t.Fatalf("unexpected parsed vpn-tun stats: %+v", stats)
	}
	if _, missingOk := ParseProcNetDev(sample, "wlan0"); missingOk {
		t.Fatalf("expected missing interface to return ok=false")
	}
	if fds := CountOpenFds(); fds <= 0 {
		t.Fatalf("expected positive open FD count in Linux procfs, got %d", fds)
	}
}

func TestProtectorFailureHardAbortsAndTracksFailureCount(t *testing.T) {
	SetSocketProtector(func(fd int) int32 {
		return -1101
	})
	defer SetSocketProtector(nil)

	fb := &fakeBackend{linked: true, failProtect: true}
	ctrl := NewController(fb)
	res := ctrl.Start(StartParams{TunFd: 25, ConfigJSON: validTestConfig})
	if res.OK || res.Running || res.ErrorCode != ErrStartFailed {
		t.Fatalf("expected Start to hard-abort when socket protect fails, got %+v", res)
	}
	m := ctrl.Metrics()
	if m.ProtectFailure == 0 {
		t.Fatalf("expected ProtectFailure > 0 when protect fails, got %+v", m)
	}
}
