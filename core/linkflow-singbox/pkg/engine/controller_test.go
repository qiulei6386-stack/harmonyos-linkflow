package engine

import (
	"errors"
	"os"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"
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
	netUpdates  []NetworkUpdate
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

func (i *fakeInstance) ApplyNetworkUpdate(update NetworkUpdate) (bool, bool, error) {
	i.owner.mu.Lock()
	defer i.owner.mu.Unlock()
	i.owner.netUpdates = append(i.owner.netUpdates, update)
	if update.SoftResetOnly {
		return true, false, nil
	}
	return true, true, nil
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
	netRes := ctrl.NotifyNetworkChange("CELLULAR|rmnet0|dns1", 104, true)
	if !netRes.OK || !netRes.Running {
		t.Fatalf("expected network change ok, got %+v", netRes)
	}
	dupNetRes := ctrl.NotifyNetworkChange("CELLULAR|rmnet0|dns1", 104, true)
	if !dupNetRes.OK || !dupNetRes.Running {
		t.Fatalf("expected duplicate network change ok, got %+v", dupNetRes)
	}
	if len(fb.netUpdates) != 1 || fb.netUpdates[0].Bearer != "CELLULAR" || fb.netUpdates[0].SoftResetOnly {
		t.Fatalf("expected only 1 hard switch call for duplicate CELLULAR callback, got %+v", fb.netUpdates)
	}

	// Explicit RESET forces soft router reset ONLY (must NOT trigger hard interface reset)
	resetRes := ctrl.NotifyNetworkChange("RESET", 104, true)
	if !resetRes.OK {
		t.Fatalf("expected explicit RESET ok, got %+v", resetRes)
	}
	if len(fb.netUpdates) != 2 || fb.netUpdates[1].Bearer != "RESET" || !fb.netUpdates[1].SoftResetOnly {
		t.Fatalf("expected explicit RESET to perform soft reset only, got %+v", fb.netUpdates)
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

	// Metrics must include split network reset counts, TUN traffic, drops, active connections, and open FD count
	m := ctrl.Metrics()
	if m.StartCount != 1 || m.RawNetworkEvents != 3 || m.NetworkSwitches != 1 ||
		m.RouterResetCount != 2 || m.InterfaceResetCount != 1 || m.CoreResetCount != 2 || m.ProtectSuccess < 1 {
		t.Fatalf("unexpected base metrics: %+v", m)
	}
	if m.TunInterface != "vpn-tun" || m.TunRxBytes != 123456 || m.TunTxBytes != 65432 ||
		m.TunTxDrops != 1 || m.ActiveConnections != 4 || liveTestFDCount(t, m.OpenFdCount) <= 0 {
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

func TestNetworkDeduplicationSoftDnsResetAndOfflineAbort(t *testing.T) {
	protectCalls := 0
	SetSocketProtector(func(fd int) int32 {
		protectCalls++
		return 0
	})
	defer func() {
		SetNetworkAvailable(true)
		SetSocketProtector(nil)
	}()

	fb := &fakeBackend{linked: true}
	ctrl := NewController(fb)
	if res := ctrl.Start(StartParams{TunFd: 32, ConfigJSON: validTestConfig, MemLimitMB: 40}); !res.OK {
		t.Fatalf("start failed: %+v", res)
	}

	// 1. Replay Stage 1 149ms triple CELLULAR burst after airplane mode off (same netId/iface/sig)
	ctrl.NotifyNetworkChange("LOST", 0, false)
	ctrl.NotifyNetworkChange("LOST", 0, false) // duplicate offline ignored
	beforeAborts := ProtectorOfflineAborts()
	if err := ProtectSocket(99); err == nil || !strings.Contains(err.Error(), ErrNetworkOffline) {
		t.Fatalf("expected ProtectSocket to abort fast when offline, got err=%v", err)
	}
	if ProtectorOfflineAborts() != beforeAborts+1 {
		t.Fatalf("expected OfflineDialAborts to increment on offline dial attempt")
	}

	// Triple rapid cellular capability callbacks within 149ms
	ctrl.NotifyNetworkChange("CELLULAR|rmnet0|r1:d1", 105, true)
	ctrl.NotifyNetworkChange("CELLULAR|rmnet0|r1:d1", 105, true)
	ctrl.NotifyNetworkChange("CELLULAR|rmnet0|r1:d1", 105, true)

	// 2. Same netId & bearer, DNS changed -> MUST perform SoftResetOnly (preserve connections; no interface reset)
	ctrl.NotifyNetworkChange("CELLULAR|rmnet0|r1:d2", 105, true)

	// 3. Handover to Wi-Fi netId=106, then delayed netLost for old Cellular netId=105 (MUST be ignored!)
	ctrl.NotifyNetworkChange("WIFI|wlan0|r2:d3", 106, true)
	ctrl.NotifyNetworkChange("LOST", 105, false)

	st := ctrl.Status()
	if !st.NetworkAvailable || st.ActiveNetwork != "WIFI" || st.ActiveNetID != 106 || st.ActiveInterface != "wlan0" {
		t.Fatalf("stale netLost corrupted active Wi-Fi state: %+v", st)
	}
	if err := ProtectSocket(100); err != nil {
		t.Fatalf("expected ProtectSocket to succeed once online again, got %v", err)
	}

	m := ctrl.Metrics()
	// Raw calls: 2 LOST + 3 CELLULAR + 1 DNS + 1 WIFI + 1 stale LOST = 8
	// Effective physical switches: 1 offline + 1 cellular restored + 1 wifi switch = 3
	// Router resets: offline(1) + cellular(1) + dns-soft(1) + wifi(1) = 4
	// Interface resets: offline(1) + cellular(1) + wifi(1) = 3 (DNS-only did NOT trigger interface reset!)
	if m.RawNetworkEvents != 8 || m.NetworkSwitches != 3 || m.RouterResetCount != 4 || m.InterfaceResetCount != 3 {
		t.Fatalf("unexpected split reset metrics: %+v", m)
	}
	if len(fb.netUpdates) != 4 || !fb.netUpdates[2].SoftResetOnly || fb.netUpdates[3].IfaceName != "wlan0" {
		t.Fatalf("unexpected backend updates sequence: %+v", fb.netUpdates)
	}
}

// On Darwin the production procfs probe must report unavailable. Measure
// the test process separately there, so two -1 values cannot hide a leak.
// Linux/OpenHarmony retain the live procfs checks and classification totals.
func liveTestFDCount(t *testing.T, procCount int) int {
	t.Helper()
	if runtime.GOOS != "darwin" {
		if procCount <= 0 {
			t.Fatalf("missing live procfs descriptors: %d", procCount)
		}
		return procCount
	}
	if procCount != -1 {
		t.Fatalf("unexpected procfs descriptor count on Darwin: %d", procCount)
	}
	dir, err := os.Open("/dev/fd")
	if err != nil {
		t.Fatalf("cannot count test descriptors: %v", err)
	}
	defer dir.Close()
	// Darwin lists slots too. Only count live descriptors of this process,
	// excluding the directory opened for measurement. Never read their targets.
	names, err := dir.Readdirnames(-1)
	if err != nil {
		t.Fatal(err)
	}
	count := 0
	for _, name := range names {
		fd, parseErr := strconv.Atoi(name)
		var stat syscall.Stat_t
		if parseErr == nil && fd != int(dir.Fd()) && syscall.Fstat(fd, &stat) == nil {
			count++
		}
	}
	if count == 0 {
		t.Fatal("no open descriptors observed")
	}
	return count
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
	before := liveTestFDCount(t, CountOpenFds())
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	during := liveTestFDCount(t, CountOpenFds())
	syscall.Close(pair[0])
	syscall.Close(pair[1])
	after := liveTestFDCount(t, CountOpenFds())
	t.Logf("synthetic socket pair: before=%d open=%d closed=%d", before, during, after)
	if during < before+2 || after > during-2 {
		t.Fatal("live FD measurement did not see both endpoints open and close")
	}
}

func TestProtectorFailureHardAbortsAndTracksFailureCount(t *testing.T) {
	SetNetworkAvailable(true)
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

func TestPowerModeTransitionsAndGcFreeOsMemoryAB(t *testing.T) {
	SetNetworkAvailable(true)
	SetSocketProtector(func(fd int) int32 { return 0 })
	defer SetSocketProtector(nil)

	now := time.Unix(1_797_600_000, 0)
	fb := &fakeBackend{linked: true}
	ctrl := NewController(fb)
	ctrl.nowFn = func() time.Time { return now }

	// Start with custom user baseline 48 MiB -> normal mode keeps 48 MiB & GOGC=50
	res := ctrl.Start(StartParams{TunFd: 33, ConfigJSON: validTestConfig, MemLimitMB: 48})
	if !res.OK {
		t.Fatalf("start failed: %+v", res)
	}
	st0 := ctrl.Status()
	if st0.BaseMemLimitMB != 48 || st0.MemLimitMB != 48 || st0.EffectiveGoGC != 50 {
		t.Fatalf("unexpected initial baseline status: %+v", st0)
	}

	// normal -> screen_off (downward): effective clamps to 28 MiB, GOGC=25, base stays 48 MiB, ForcedFreeOsCount=1
	if r := ctrl.UpdatePowerMode(PowerModeScreenOff); !r.OK {
		t.Fatalf("screen_off failed: %+v", r)
	}
	st1 := ctrl.Status()
	m1 := ctrl.Metrics()
	if st1.BaseMemLimitMB != 48 || st1.MemLimitMB != 28 || st1.EffectiveGoGC != 25 || m1.ForcedFreeOsCount != 1 {
		t.Fatalf("expected base=48 effective=28 gogc=25 freeOs=1 on screen_off, got status=%+v metrics=%+v", st1, m1)
	}

	// Duplicate screen_off must NOT re-trigger FreeOSMemory!
	if r := ctrl.UpdatePowerMode(PowerModeScreenOff); !r.OK {
		t.Fatalf("duplicate screen_off failed: %+v", r)
	}
	if mDup := ctrl.Metrics(); mDup.ForcedFreeOsCount != 1 {
		t.Fatalf("duplicate screen_off should not repeat FreeOSMemory, got ForcedFreeOsCount=%d", mDup.ForcedFreeOsCount)
	}

	// screen_off -> normal (upward): restores original user baseline 48 MiB & GOGC=50 without extra FreeOSMemory!
	now = now.Add(5 * time.Second)
	if r := ctrl.UpdatePowerMode(PowerModeNormal); !r.OK {
		t.Fatalf("restore normal failed: %+v", r)
	}
	st2 := ctrl.Status()
	m2 := ctrl.Metrics()
	if st2.BaseMemLimitMB != 48 || st2.MemLimitMB != 48 || st2.EffectiveGoGC != 50 || m2.ForcedFreeOsCount != 1 {
		t.Fatalf("expected full restore to base=48 gogc=50 freeOs=1, got status=%+v metrics=%+v", st2, m2)
	}

	// Rapid toggle back down within 60s cooldown MUST still clamp MemLimit/GOGC immediately,
	// while debouncing FreeOSMemory to prevent GC thrashing!
	now = now.Add(5 * time.Second)
	if r := ctrl.UpdatePowerMode(PowerModeScreenOff); !r.OK {
		t.Fatalf("rapid screen_off failed: %+v", r)
	}
	if mRapid := ctrl.Metrics(); mRapid.ForcedFreeOsCount != 1 || mRapid.FreeOsDebouncedCount != 1 || mRapid.MemLimitMB != 28 || mRapid.EffectiveGoGC != 25 {
		t.Fatalf("expected debounced FreeOSMemory with immediate limit clamp, got %+v", mRapid)
	}
	if r := ctrl.UpdatePowerMode(PowerModeNormal); !r.OK {
		t.Fatalf("restore normal after rapid toggle failed: %+v", r)
	}

	// normal -> power_save:nofree (A/B mode without FreeOSMemory): effective=32, GOGC=30, ForcedFreeOsCount remains 1
	now = now.Add(65 * time.Second)
	if r := ctrl.UpdatePowerMode("power_save:nofree"); !r.OK {
		t.Fatalf("power_save:nofree failed: %+v", r)
	}
	st3 := ctrl.Status()
	m3 := ctrl.Metrics()
	if st3.PowerMode != PowerModePowerSave || st3.BaseMemLimitMB != 48 || st3.MemLimitMB != 32 || st3.EffectiveGoGC != 30 || m3.ForcedFreeOsCount != 1 {
		t.Fatalf("expected power_save:nofree effective=32 gogc=30 freeOs=1, got status=%+v metrics=%+v", st3, m3)
	}

	// power_save -> screen_off (downward after >60s cooldown): triggers FreeOSMemory -> ForcedFreeOsCount=2
	if r := ctrl.UpdatePowerMode(PowerModeScreenOff); !r.OK {
		t.Fatalf("screen_off after power_save failed: %+v", r)
	}
	if m4 := ctrl.Metrics(); m4.ForcedFreeOsCount != 2 || m4.EffectivePowerMode != PowerModeScreenOff || m4.EffectiveGoGC != 25 {
		t.Fatalf("expected ForcedFreeOsCount=2 on downward transition to screen_off, got %+v", m4)
	}

	// Safe floor check: tiny user baseline (10 MiB) is clamped to MinSafeMemLimitMB (24 MiB) to prevent GC thrashing
	profFloor, ok := ApplyPowerProfileTransition(PowerModeScreenOff, 10, PowerModeNormal, false)
	if !ok || profFloor.BaseMemLimitMB != MinSafeMemLimitMB || profFloor.EffectiveLimitMB != MinSafeMemLimitMB {
		t.Fatalf("expected floor clamp to %d MiB, got %+v", MinSafeMemLimitMB, profFloor)
	}

	// Process RSS parsing & real Linux /proc/self/status check
	sampleStatus := "Name:\tlinkflow\nVmPeak:\t  120000 kB\nVmRSS:\t   24576 kB\nThreads:\t8\n"
	if rss := ParseProcStatusVmRss(sampleStatus); rss != 24576*1024 {
		t.Fatalf("expected VmRSS=25165824, got rss=%d", rss)
	}
	sampleMemory := "VmHWM:\t  124410 kB\nVmRSS:\t   98000 kB\nRssAnon:\t   41000 kB\nRssFile:\t   56000 kB\nRssShmem:\t    1000 kB\nVmSwap:\t   7000 kB\n"
	if m := parseProcessMemory(sampleMemory); m != (ProcessMemory{41000 << 10, 56000 << 10, 1000 << 10, 7000 << 10, 124410 << 10, 0}) {
		t.Fatalf("process memory %+v", m)
	}
	if m := ctrl.Metrics(); runtime.GOOS == "linux" &&
		(m.ProcessMemory.AnonBytes == 0 || m.ProcessMemory.AnonBytes+m.ProcessMemory.FileBytes+m.ProcessMemory.SharedBytes != m.ProcessRssBytes || m.ProcessMemory.PeakBytes < m.ProcessRssBytes) {
		t.Fatalf("the parts do not make up the whole: %d, %+v", m.ProcessRssBytes, m.ProcessMemory)
	}
	if m4 := ctrl.Metrics(); runtime.GOOS == "darwin" {
		if m4.ProcessRssBytes != 0 {
			t.Fatal("unexpected procfs RSS on Darwin")
		}
	} else if m4.ProcessRssBytes == 0 {
		t.Fatalf("expected real ProcessRssBytes > 0 on Linux procfs, got 0")
	}
}

func TestManagedTunFdDupCloseSafety(t *testing.T) {
	// Real Linux socketpair simulates the OS-owned VPN TUN descriptor and kernel peer.
	fds, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socketpair failed: %v", err)
	}
	osOwnedTunFd := fds[0]
	kernelPeerFd := fds[1]
	defer func() {
		_ = syscall.Close(osOwnedTunFd)
		_ = syscall.Close(kernelPeerFd)
	}()

	baselineFds := liveTestFDCount(t, CountOpenFds())

	// 5 rounds of dup -> bidirectional L3 packet I/O -> repeated idempotent Close()
	for round := 0; round < 5; round++ {
		managed, err := OpenManagedTunFd(osOwnedTunFd, "test-harmony-vpn")
		if err != nil {
			t.Fatalf("round %d OpenManagedTunFd failed: %v", round, err)
		}
		if managed.DupFd() == osOwnedTunFd {
			t.Fatalf("expected dupFd != origFd")
		}

		// Outbound packet from kernelPeer -> managed.Read
		outPkt := []byte{0x45, 0x00, 0x00, 0x1c, byte(round)}
		if _, err := syscall.Write(kernelPeerFd, outPkt); err != nil {
			t.Fatalf("round %d kernel write failed: %v", round, err)
		}
		buf := make([]byte, 64)
		n, err := managed.Read(buf)
		if err != nil || n != len(outPkt) || buf[4] != byte(round) {
			t.Fatalf("round %d managed.Read got n=%d err=%v", round, n, err)
		}

		// Inbound packet from managed.Write -> kernelPeer
		inPkt := []byte{0x45, 0x00, 0x00, 0x20, byte(round + 10)}
		if _, err := managed.Write(inPkt); err != nil {
			t.Fatalf("round %d managed.Write failed: %v", round, err)
		}
		rn, err := syscall.Read(kernelPeerFd, buf)
		if err != nil || rn != len(inPkt) || buf[4] != byte(round+10) {
			t.Fatalf("round %d kernel read failed rn=%d err=%v", round, rn, err)
		}

		// Repeated Close() must be idempotent and MUST NOT close osOwnedTunFd!
		if err := managed.Close(); err != nil {
			t.Fatalf("round %d first Close() failed: %v", round, err)
		}
		if err := managed.Close(); err != nil {
			t.Fatalf("round %d second Close() must be idempotent, got err=%v", round, err)
		}
		if !managed.IsClosed() {
			t.Fatalf("round %d expected IsClosed()=true", round)
		}

		// Prove osOwnedTunFd is still open and functional after managed.Close()
		probe := []byte{0x45, 0x01}
		if _, err := syscall.Write(osOwnedTunFd, probe); err != nil {
			t.Fatalf("round %d OS-owned tunFd was unexpectedly closed: %v", round, err)
		}
		if _, err := syscall.Read(kernelPeerFd, buf); err != nil {
			t.Fatalf("round %d kernel peer failed reading from intact OS-owned fd: %v", round, err)
		}
	}

	// FD count must return cleanly to baseline with zero leaked dup fds
	afterFds := liveTestFDCount(t, CountOpenFds())
	if afterFds > baselineFds+2 {
		t.Fatalf("expected FD count after 5 ManagedTunFd cycles (%d) to stay at baseline (%d)", afterFds, baselineFds)
	}
}

func TestFdBreakdownSanitizedClassification(t *testing.T) {
	tcpSample := "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n" +
		"   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 12345 1 0\n"
	udpSample := "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n" +
		"   0: 00000000:0035 00000000:0000 07 00000000:00000000 00:00000000 00000000  1000        0 23456 2\n"
	unixSample := "Num       RefCount Protocol Flags    Type St Inode Path\n" +
		"0000000000000000: 00000002 00000000 00010000 0001 01 34567 /tmp/private.sock\n"
	nlSample := "sk               Eth Pid        Groups   Rmem     Wmem     Dump  Locks    Drops    Inode\n" +
		"0000000000000000 0   100        00000000 0        0        0     2        0        45678\n"

	inodes := ParseProcNetSocketInodes(tcpSample, "", udpSample, "", unixSample, nlSample)
	targets := []string{
		"socket:[12345]",
		"socket:[23456]",
		"socket:[34567]",
		"socket:[45678]",
		"socket:[99999]",
		"pipe:[11111]",
		"anon_inode:[eventpoll]",
		"anon_inode:[eventfd]",
		"/dev/null",
		"/data/app/sandbox/secret_config.json",
		"/data/storage/el2/base/haps/entry/files/linkflow_probe/singbox_metrics.json",
		"/system/lib64/libarkruntime.so",
		"/proc/self/fd",
		"/memfd:ipc_parcel (deleted)",
		"/data/storage/el2/base/cache/foo.tmp (deleted)",
		"/custom/other_file",
		"",
	}
	b := ClassifyProcFdTargets(targets, inodes)
	if b.Total != len(targets) || b.SocketTotal != 5 || b.TcpSockets != 1 || b.UdpSockets != 1 ||
		b.UnixSockets != 1 || b.NetlinkSockets != 1 || b.OtherSockets != 1 ||
		b.Pipe != 1 || b.AnonInodeEventpoll != 1 || b.AnonInodeOther != 1 ||
		b.DevNode != 1 || b.RegularFile != 7 ||
		b.RegularAppSandbox != 2 || b.RegularSystem != 1 || b.RegularProcSys != 1 ||
		b.RegularTmpMem != 2 || b.RegularOther != 1 || b.Other != 1 {
		t.Fatalf("unexpected FdBreakdown classification: %+v", b)
	}
	if b.RegularAppSandbox+b.RegularSystem+b.RegularProcSys+b.RegularTmpMem+b.RegularOther != b.RegularFile {
		t.Fatalf("expected regular-file sub-categories to equal RegularFile: %+v", b)
	}

	live := CollectFdBreakdown()
	if runtime.GOOS == "darwin" {
		if live != (FdBreakdown{Total: -1}) {
			t.Fatal("unavailable procfs yielded invented categories")
		}
		return
	}
	if live.Total <= 0 {
		t.Fatalf("expected positive live FdBreakdown.Total on Linux, got %+v", live)
	}
	sum := live.SocketTotal + live.Pipe + live.AnonInodeEventpoll + live.AnonInodeOther + live.DevNode + live.RegularFile + live.Other
	if sum != live.Total {
		t.Fatalf("expected breakdown categories sum (%d) == Total (%d): %+v", sum, live.Total, live)
	}
	regSum := live.RegularAppSandbox + live.RegularSystem + live.RegularProcSys + live.RegularTmpMem + live.RegularOther
	if regSum != live.RegularFile {
		t.Fatalf("expected live regular-file sub-categories sum (%d) == RegularFile (%d): %+v", regSum, live.RegularFile, live)
	}
}

func TestMultiRoundNetworkSwitchNoSwitchControlAndFatalTunExit(t *testing.T) {
	SetNetworkAvailable(true)
	SetSocketProtector(func(fd int) int32 { return 0 })
	defer func() {
		SetNetworkAvailable(true)
		SetSocketProtector(nil)
	}()

	// 1. No-switch control baseline: steady Wi-Fi produces 0 switches & 0 core resets.
	controlBackend := &fakeBackend{linked: true}
	controlCtrl := NewController(controlBackend)
	if res := controlCtrl.Start(StartParams{TunFd: 40, ConfigJSON: validTestConfig, MemLimitMB: 40}); !res.OK {
		t.Fatalf("control start failed: %+v", res)
	}
	if m := controlCtrl.Metrics(); m.NetworkSwitches != 0 || m.CoreResetCount != 0 || !m.TunChannelAlive || liveTestFDCount(t, m.FdBreakdown.Total) <= 0 {
		t.Fatalf("unexpected no-switch control metrics: %+v", m)
	}
	controlCtrl.Stop()

	// 2. Three continuous rounds of Wi-Fi -> Cellular -> Offline -> Wi-Fi with duplicate callbacks and stale netLost
	fb := &fakeBackend{linked: true}
	ctrl := NewController(fb)
	if res := ctrl.Start(StartParams{TunFd: 41, ConfigJSON: validTestConfig, MemLimitMB: 40}); !res.OK {
		t.Fatalf("switch-test start failed: %+v", res)
	}
	preSwitchFds := liveTestFDCount(t, ctrl.Metrics().OpenFdCount)

	netID := 200
	for round := 0; round < 3; round++ {
		wifiID := netID
		netID++
		cellID := netID
		netID++

		// Establish Wi-Fi + duplicate burst
		ctrl.NotifyNetworkChange("WIFI|wlan0|r1#d1", wifiID, true)
		ctrl.NotifyNetworkChange("WIFI|wlan0|r1#d1", wifiID, true)

		// Handover to Cellular + delayed stale netLost for previous Wi-Fi (must be ignored!)
		ctrl.NotifyNetworkChange("CELLULAR|rmnet0|r2#d2", cellID, true)
		ctrl.NotifyNetworkChange("LOST", wifiID, false)

		// Airplane mode ON (duplicate LOST coalesced) + offline dial abort verified
		ctrl.NotifyNetworkChange("LOST", cellID, false)
		ctrl.NotifyNetworkChange("LOST", cellID, false)
		if err := ProtectSocket(88); err == nil || !strings.Contains(err.Error(), ErrNetworkOffline) {
			t.Fatalf("round %d expected offline dial fast-abort, got err=%v", round, err)
		}
	}
	// Restore Wi-Fi cleanly after 3 rounds
	ctrl.NotifyNetworkChange("WIFI|wlan0|r3#d3", netID, true)

	m := ctrl.Metrics()
	// 3 rounds x (WIFI + CELL + LOST) + 1 final WIFI = 10 effective physical switches,
	// 1:1 router/interface reset ratio (no redundant double/triple resets!).
	if m.NetworkSwitches != 10 || m.CoreResetCount != 10 || m.RouterResetCount != 10 || m.InterfaceResetCount != 10 {
		t.Fatalf("expected exact 1:1 switch-to-reset counts (10), got %+v", m)
	}
	if m.OfflineDialAborts < 3 {
		t.Fatalf("expected >= 3 OfflineDialAborts across 3 offline rounds, got %d", m.OfflineDialAborts)
	}
	postSwitchFds := liveTestFDCount(t, m.OpenFdCount)
	t.Logf("three simulated transitions: before=%d after=%d", preSwitchFds, postSwitchFds)
	if postSwitchFds > preSwitchFds+4 {
		t.Fatalf("expected FD baseline not to grow across 3 switch rounds: pre=%d post=%d", preSwitchFds, postSwitchFds)
	}

	// 3. Fatal TUN channel goroutine exit MUST flip Running=false, TunChannelAlive=false, ERR_TUN_IO_EXITED
	activeSess := ctrl.Status().SessionID
	if fb.lastParams.OnTunFatal == nil {
		t.Fatalf("expected Controller.Start to register OnTunFatal callback")
	}
	fb.lastParams.OnTunFatal(errors.New("read harmony-vpn: bad file descriptor"))
	stFatal := ctrl.Status()
	mFatal := ctrl.Metrics()
	if stFatal.Running || stFatal.TunChannelAlive || stFatal.LastErrorCode != ErrTunIoExited {
		t.Fatalf("expected fatal TUN exit to clear Running and report %s, got %+v", ErrTunIoExited, stFatal)
	}
	if mFatal.Running || mFatal.TunChannelAlive || mFatal.LastErrorCode != ErrTunIoExited {
		t.Fatalf("expected Metrics after fatal TUN exit to reflect dead channel, got %+v", mFatal)
	}

	// Starting a new session after fatal TUN exit must clean up defunct instance and succeed!
	if restartRes := ctrl.Start(StartParams{TunFd: 42, ConfigJSON: validTestConfig, MemLimitMB: 40}); !restartRes.OK || !restartRes.Running {
		t.Fatalf("expected recovery Start after fatal TUN exit to succeed, got %+v", restartRes)
	}
	// Stale fatal callback from older sessionID must NOT clobber the newly restarted session!
	ctrl.ReportTunFatal(activeSess, errors.New("stale old session EOF"))
	if stNew := ctrl.Status(); !stNew.Running || !stNew.TunChannelAlive || stNew.SessionID == activeSess {
		t.Fatalf("stale ReportTunFatal corrupted newly started session: %+v", stNew)
	}

	// Repeated Stop() must be idempotent
	if s1 := ctrl.Stop(); !s1.OK || s1.Running || s1.TunFd != -1 {
		t.Fatalf("first Stop failed: %+v", s1)
	}
	if s2 := ctrl.Stop(); !s2.OK || s2.Running || s2.TunFd != -1 {
		t.Fatalf("second Stop must be idempotent: %+v", s2)
	}
}

func TestInterfaceQueryTrackerAndToolchainPatchStamp(t *testing.T) {
	tr := NewInterfaceQueryTracker(1500)

	// 1. Initial startup refresh with 28 interfaces -> 1 net.Interfaces() + 28 Addrs() queries
	if !tr.ShouldRefresh(true, false, false, 1000) {
		t.Fatalf("expected initial refresh when cache is empty")
	}
	tr.RecordRefresh(28, 1000)

	// 2. Rapid burst duplicate on same physical network within 1500ms -> skipped (0 extra queries!)
	if tr.ShouldRefresh(true, true, true, 1600) {
		t.Fatalf("expected same-physical-network burst within 1500ms to be skipped")
	}

	// 3. Offline transition -> NEVER queries net.Interfaces()/Addrs()!
	if tr.ShouldRefresh(false, true, false, 2000) {
		t.Fatalf("expected offline transition to skip interface refresh")
	}

	// 4. Genuine switch to new physical network -> refreshes once (30 interfaces)
	if !tr.ShouldRefresh(true, true, false, 2200) {
		t.Fatalf("expected genuine switch to refresh interface table")
	}
	tr.RecordRefresh(30, 2200)

	// 5. Same physical network AFTER burst window expires (>1500ms) -> allowed to refresh
	if !tr.ShouldRefresh(true, true, true, 4000) {
		t.Fatalf("expected refresh after burst window expires")
	}
	tr.RecordRefresh(30, 4000)

	snap := tr.Snapshot()
	if snap.RefreshCount != 3 || snap.EnumCount != 3 || snap.AddrQueryCount != 88 || snap.RefreshSkipped != 2 || snap.LastIfaceCount != 30 {
		t.Fatalf("unexpected InterfaceQuerySnapshot: %+v", snap)
	}

	// Verify ToolchainPatchID & VersionBanner surface in StatusSnapshot and MetricsSnapshot
	prevPatch := ToolchainPatchID
	ToolchainPatchID = "ohos-go-19667c7-ifaddrs-fix-v1"
	defer func() { ToolchainPatchID = prevPatch }()

	ctrl := NewController(&fakeBackend{linked: true})
	st := ctrl.Status()
	m := ctrl.Metrics()
	if st.ToolchainPatchID != "ohos-go-19667c7-ifaddrs-fix-v1" || !strings.Contains(st.Version, "ohos-go-19667c7-ifaddrs-fix-v1") {
		t.Fatalf("expected ToolchainPatchID in StatusSnapshot, got %+v", st)
	}
	if m.ToolchainPatchID != "ohos-go-19667c7-ifaddrs-fix-v1" {
		t.Fatalf("expected ToolchainPatchID in MetricsSnapshot, got %+v", m)
	}
}

func TestValidateSingBoxConfigSmartRoutingAndRuleSets(t *testing.T) {
	validSmartCfg := `{
		"dns": {
			"servers": [
				{ "tag": "dns-bootstrap", "type": "udp", "server": "223.5.5.5" },
				{ "tag": "dns-direct", "type": "udp", "server": "223.5.5.5" },
				{ "tag": "dns-remote", "type": "tls", "server": "8.8.8.8", "detour": "proxy", "domain_resolver": "dns-bootstrap" }
			],
			"rules": [
				{ "rule_set": ["lf-services-proxy"], "action": "route", "server": "dns-remote" },
				{ "rule_set": ["lf-cn-domains"], "action": "route", "server": "dns-direct" }
			],
			"final": "dns-remote"
		},
		"inbounds": [
			{ "type": "tun", "tag": "tun-in", "address": ["10.88.0.2/24", "fd88:1088::2/126"], "mtu": 1400, "auto_route": false, "stack": "gvisor" }
		],
		"outbounds": [
			{ "type": "direct", "tag": "direct" },
			{ "type": "trojan", "tag": "proxy", "server": "edge.example.invalid", "server_port": 443, "password": "synthetic" }
		],
		"route": {
			"auto_detect_interface": false,
			"default_domain_resolver": "dns-bootstrap",
			"final": "proxy",
			"rule_set": [
				{ "type": "inline", "tag": "lf-services-proxy", "rules": [{ "domain_suffix": ["openai.com", "google.com"] }] },
				{ "type": "local", "tag": "lf-cn-domains", "format": "source", "path": "/sandbox/rules_active_cn_domains.json" },
				{ "type": "local", "tag": "lf-cn-ip", "format": "source", "path": "/sandbox/rules_active_cn_ip.json" }
			],
			"rules": [
				{ "action": "sniff" },
				{ "protocol": "dns", "action": "hijack-dns" },
				{ "ip_is_private": true, "outbound": "direct" },
				{ "rule_set": ["lf-services-proxy"], "outbound": "proxy" },
				{ "rule_set": ["lf-cn-domains", "lf-cn-ip"], "outbound": "direct" }
			]
		}
	}`

	if rep := ValidateSingBoxConfig(validSmartCfg); !rep.Valid {
		t.Fatalf("expected valid smart routing sing-box v1.14.9 config to pass, got errors: %v", rep.Errors)
	}

	// Reject IP-only rule_set referenced inside dns.rules
	ipInDnsCfg := strings.Replace(
		validSmartCfg,
		`"rule_set": ["lf-cn-domains"], "action": "route"`,
		`"rule_set": ["lf-cn-ip"], "action": "route"`,
		1,
	)
	if rep := ValidateSingBoxConfig(ipInDnsCfg); rep.Valid {
		t.Fatalf("expected IP-only rule_set inside dns.rules to be rejected")
	}

	// Reject undeclared rule_set tag
	undeclaredRsCfg := strings.Replace(
		validSmartCfg,
		`"rule_set": ["lf-services-proxy"], "outbound": "proxy"`,
		`"rule_set": ["lf-does-not-exist"], "outbound": "proxy"`,
		1,
	)
	if rep := ValidateSingBoxConfig(undeclaredRsCfg); rep.Valid {
		t.Fatalf("expected undeclared rule_set reference to be rejected")
	}

	// Reject deprecated geosite/geoip fields
	legacyGeoCfg := strings.Replace(
		validSmartCfg,
		`"ip_is_private": true, "outbound": "direct"`,
		`"geosite": ["cn"], "outbound": "direct"`,
		1,
	)
	if rep := ValidateSingBoxConfig(legacyGeoCfg); rep.Valid {
		t.Fatalf("expected deprecated geosite field to be rejected in sing-box 1.14+")
	}

	// Reject undeclared route.final outbound
	badFinalCfg := strings.Replace(validSmartCfg, `"final": "proxy"`, `"final": "missing-out"`, 1)
	if rep := ValidateSingBoxConfig(badFinalCfg); rep.Valid {
		t.Fatalf("expected undeclared route.final outbound to be rejected")
	}
}

func TestConfigValidationMultiOutboundPerAppRouting(t *testing.T) {
	multiOutboundCfg := `{
		"dns": {
			"servers": [
				{ "tag": "dns-bootstrap", "type": "udp", "server": "223.5.5.5" },
				{ "tag": "dns-direct", "type": "https", "server": "223.5.5.5", "path": "/dns-query" },
				{ "tag": "dns-remote", "type": "https", "server": "1.1.1.1", "path": "/dns-query", "detour": "proxy", "domain_resolver": "dns-bootstrap" },
				{ "tag": "dns-remote-node_us", "type": "https", "server": "1.1.1.1", "path": "/dns-query", "detour": "proxy_node_node_us", "domain_resolver": "dns-bootstrap" },
				{ "tag": "dns-remote-node_sg", "type": "https", "server": "1.1.1.1", "path": "/dns-query", "detour": "proxy_node_node_sg", "domain_resolver": "dns-bootstrap" }
			],
			"rules": [
				{ "rule_set": ["lf-svc-node-0"], "action": "route", "server": "dns-remote-node_us" },
				{ "rule_set": ["lf-svc-node-1"], "action": "route", "server": "dns-remote-node_sg" },
				{ "rule_set": ["lf-services-proxy"], "action": "route", "server": "dns-remote" },
				{ "rule_set": ["lf-cn-domains"], "action": "route", "server": "dns-direct" }
			],
			"final": "dns-remote"
		},
		"inbounds": [
			{ "type": "tun", "tag": "tun-in", "address": ["10.88.0.2/24", "fd88:1088::2/126"], "mtu": 1400, "auto_route": false, "stack": "gvisor" }
		],
		"outbounds": [
			{ "type": "trojan", "tag": "proxy", "server": "jp.example.invalid", "server_port": 443, "password": "synthetic-jp" },
			{ "type": "trojan", "tag": "proxy_node_node_us", "server": "us.example.invalid", "server_port": 443, "password": "synthetic-us" },
			{ "type": "trojan", "tag": "proxy_node_node_sg", "server": "sg.example.invalid", "server_port": 443, "password": "synthetic-sg" },
			{ "type": "direct", "tag": "direct" }
		],
		"route": {
			"auto_detect_interface": true,
			"default_domain_resolver": "dns-bootstrap",
			"final": "proxy",
			"rule_set": [
				{ "type": "inline", "tag": "lf-svc-node-0", "rules": [{ "domain_suffix": ["linkedin.com", "licdn.com"] }] },
				{ "type": "inline", "tag": "lf-svc-node-1", "rules": [{ "domain_suffix": ["photos.google.com", "photoslibrary.googleapis.com"] }] },
				{ "type": "inline", "tag": "lf-services-proxy", "rules": [{ "domain_suffix": ["accounts.google.com", "gstatic.com"] }] },
				{ "type": "local", "tag": "lf-cn-domains", "format": "source", "path": "/sandbox/rules_active_cn_domains.json" },
				{ "type": "local", "tag": "lf-cn-ip", "format": "source", "path": "/sandbox/rules_active_cn_ip.json" }
			],
			"rules": [
				{ "action": "sniff" },
				{ "protocol": "dns", "action": "hijack-dns" },
				{ "ip_is_private": true, "outbound": "direct" },
				{ "rule_set": ["lf-svc-node-0"], "outbound": "proxy_node_node_us" },
				{ "rule_set": ["lf-svc-node-1"], "outbound": "proxy_node_node_sg" },
				{ "rule_set": ["lf-services-proxy"], "outbound": "proxy" },
				{ "rule_set": ["lf-cn-domains", "lf-cn-ip"], "outbound": "direct" }
			]
		}
	}`

	if rep := ValidateSingBoxConfig(multiOutboundCfg); !rep.Valid {
		t.Fatalf("expected multi-outbound per-app routing sing-box v1.14.9 config to pass, got errors: %v", rep.Errors)
	}

	// Reject route rule pointing to undeclared secondary outbound
	missingRouteOb := strings.Replace(
		multiOutboundCfg,
		`"outbound": "proxy_node_node_sg"`,
		`"outbound": "proxy_node_deleted"`,
		1,
	)
	if rep := ValidateSingBoxConfig(missingRouteOb); rep.Valid {
		t.Fatalf("expected undeclared per-app outbound in route.rules to be rejected")
	}

	// Reject DNS server detour pointing to undeclared secondary outbound
	missingDnsDetour := strings.Replace(
		multiOutboundCfg,
		`"detour": "proxy_node_node_us"`,
		`"detour": "proxy_node_missing"`,
		1,
	)
	if rep := ValidateSingBoxConfig(missingDnsDetour); rep.Valid {
		t.Fatalf("expected undeclared per-app outbound in dns.servers[].detour to be rejected")
	}
}

func TestConfigValidationDnsEvaluateMatchResponse(t *testing.T) {
	validRespMatchCfg := `{
		"dns": {
			"servers": [
				{ "tag": "dns-bootstrap", "type": "udp", "server": "223.5.5.5" },
				{ "tag": "dns-direct", "type": "udp", "server": "223.5.5.5" },
				{ "tag": "dns-remote", "type": "tls", "server": "8.8.8.8", "detour": "proxy", "domain_resolver": "dns-bootstrap" }
			],
			"rules": [
				{ "rule_set": ["lf-cn-domains"], "action": "route", "server": "dns-direct" },
				{ "action": "evaluate", "server": "dns-remote" },
				{ "match_response": true, "rule_set": ["lf-cn-ip"], "action": "route", "server": "dns-direct" },
				{ "action": "respond" }
			],
			"final": "dns-remote"
		},
		"inbounds": [
			{ "type": "tun", "tag": "tun-in", "address": ["10.88.0.2/24"], "mtu": 1400, "auto_route": false, "stack": "gvisor" }
		],
		"outbounds": [
			{ "type": "trojan", "tag": "proxy", "server": "jp.example.invalid", "server_port": 443, "password": "synthetic" },
			{ "type": "direct", "tag": "direct" }
		],
		"route": {
			"auto_detect_interface": true,
			"default_domain_resolver": "dns-bootstrap",
			"final": "proxy",
			"rule_set": [
				{ "type": "local", "tag": "lf-cn-domains", "format": "source", "path": "/sandbox/rules_active_cn_domains.json" },
				{ "type": "local", "tag": "lf-cn-ip", "format": "source", "path": "/sandbox/rules_active_cn_ip.json" }
			],
			"rules": [
				{ "action": "sniff" },
				{ "protocol": "dns", "action": "hijack-dns" },
				{ "rule_set": ["lf-cn-domains"], "outbound": "direct" },
				{ "rule_set": ["lf-cn-ip"], "outbound": "direct" }
			]
		}
	}`

	if rep := ValidateSingBoxConfig(validRespMatchCfg); !rep.Valid {
		t.Fatalf("expected sing-box v1.14.9 evaluate+match_response+respond config to pass, got errors: %v", rep.Errors)
	}

	// Reject match_response without preceding evaluate
	noEvalCfg := strings.Replace(validRespMatchCfg, `{ "action": "evaluate", "server": "dns-remote" },`, "", 1)
	if rep := ValidateSingBoxConfig(noEvalCfg); rep.Valid {
		t.Fatalf("expected match_response/respond without preceding evaluate to be rejected")
	}
}
