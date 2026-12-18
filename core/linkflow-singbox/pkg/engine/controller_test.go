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
	netEvents   []string
	protectFds  []int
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
	if err := ProtectSocket(77); err != nil {
		return nil, err
	}
	b.protectFds = append(b.protectFds, 77)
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

	fb := &fakeBackend{linked: true}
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

	// Network switch propagation
	netRes := ctrl.NotifyNetworkChange("CELLULAR", 104, true)
	if !netRes.OK || !netRes.Running {
		t.Fatalf("expected network change ok, got %+v", netRes)
	}
	if len(fb.netEvents) != 1 || fb.netEvents[0] != "CELLULAR" {
		t.Fatalf("expected fake backend to receive CELLULAR change, got %v", fb.netEvents)
	}

	// Power tuning clamps GOMEMLIMIT cleanly on screen_off
	pmRes := ctrl.UpdatePowerMode(PowerModeScreenOff)
	if !pmRes.OK {
		t.Fatalf("expected power mode update ok, got %+v", pmRes)
	}
	st := ctrl.Status()
	if st.MemLimitMB != 28 || st.PowerMode != PowerModeScreenOff {
		t.Fatalf("expected MemLimitMB=28 on screen_off, got %+v", st)
	}

	// Stop releases tunFd cleanly
	stopRes := ctrl.Stop()
	if !stopRes.OK || stopRes.Running || stopRes.TunFd != -1 {
		t.Fatalf("expected clean stop, got %+v", stopRes)
	}

	// Metrics reflect start/stop/switch/protect counts
	m := ctrl.Metrics()
	if m.StartCount != 1 || m.StopCount != 1 || m.NetworkSwitches != 1 || m.ProtectSuccess < 1 {
		t.Fatalf("unexpected metrics: %+v", m)
	}

	// Failure redacts secrets in error message
	fb.failStart = true
	failRes := ctrl.Start(StartParams{TunFd: 32, ConfigJSON: validTestConfig})
	if failRes.OK || strings.Contains(failRes.ErrorMessage, "superSecretToken999") {
		t.Fatalf("expected secret redacted from Start error, got %q", failRes.ErrorMessage)
	}
}
