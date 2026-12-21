//go:build singbox

// Offline-only test overlay. Two real Go backends. OS TUN is replaced by a
// local datagram socketpair. No system VPN, external network, or real nodes.
package engine

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"runtime"
	"runtime/debug"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
)

func offlineConfig(t *testing.T, name string) string {
	if name == "mini" {
		m := strings.Replace(testVLESSDocument(), `"global_proxy"`, `"overseas_proxy"`, 1)
		return strings.Replace(m, `"inbounds":`, `"routing":`+string(mustJSON(t, testRuleSetDir(t, "overseas_proxy")))+`,"inbounds":`, 1)
	}
	if name != "sing" {
		t.Fatal("set CORE_AB to mini or sing")
	}
	return `{"log":{"disabled":true},
 "dns":{"servers":[{"tag":"bootstrap","type":"udp","server":"192.0.2.3"},{"tag":"remote","type":"tls","server":"192.0.2.2","detour":"proxy"}]},
 "inbounds":[{"type":"tun","tag":"tun-in","address":["10.88.0.2/24"],"mtu":1400,"auto_route":false,"stack":"gvisor"}],
 "outbounds":[{"type":"direct","tag":"direct"},{"type":"vless","tag":"proxy","server":"203.0.113.7","server_port":443,
 "uuid":"` + testVLESSUUID + `","flow":"xtls-rprx-vision","tls":{"enabled":true,"server_name":"reality.example.test","utls":{"enabled":true,"fingerprint":"chrome"},"reality":{"enabled":true,"public_key":"` + testVLESSKey() + `","short_id":"0123456789abcdef"}}}],
 "route":{"final":"proxy","auto_detect_interface":false,"default_domain_resolver":"bootstrap","rules":[
 {"protocol":"dns","action":"hijack-dns"},{"domain":["translate.google.com"],"outbound":"direct"},{"ip_cidr":["10.0.0.0/8","fc00::/7"],"outbound":"direct"},
 {"domain":["chatgpt.com"],"domain_suffix":["google.com","youtube.com"],"outbound":"proxy"},
 {"domain_suffix":["cn","bilibili.com"],"outbound":"direct"}]}}`
}

func TestOfflineDualEngineLockAB(t *testing.T) {
	name := os.Getenv("CORE_AB")
	defer debug.SetMemoryLimit(debug.SetMemoryLimit(-1))
	defer debug.SetGCPercent(debug.SetGCPercent(100))
	var attempts atomic.Int32
	miniTestProtector(t, func(int) int32 { attempts.Add(1); return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	c := NewController(newPlatformBackend())
	defer c.Stop()
	params := StartParams{ConfigJSON: offlineConfig(t, name), TunFd: pair[0], InitialBearer: "WIFI", InitialIface: "wlan0", WorkDir: t.TempDir(), MemLimitMB: 32}
	if os.Getenv("AB_RAW") == "1" {
		params.ConfigJSON = strings.ReplaceAll(params.ConfigJSON, "xtls-rprx-vision", "")
	}
	r := c.Start(params)
	if !r.OK || !r.Running {
		t.Fatal(r.ErrorCode, r.ErrorMessage)
	}
	switch inst := c.instance.(type) {
	case *miniInstance:
		if name != "mini" || !inst.named {
			t.Fatal("mini identity")
		}
	case *singBoxInstance:
		if name != "sing" || inst.box == nil || inst.platform.vpnFile == nil {
			t.Fatal("sing identity")
		}
	default:
		t.Fatal("unexpected backend")
	}
	update := func(event string, id int, up bool) {
		t.Helper()
		a := c.NotifyNetworkChange(event, id, up)
		if !a.OK || !a.Running || !c.Status().TunChannelAlive || a.SessionID != r.SessionID || c.Status().NetworkAvailable != up {
			t.Fatalf("lifecycle %s %s", event, a.ErrorCode)
		}
	}
	power := func(mode string) {
		t.Helper()
		a := c.UpdatePowerMode(mode + ":nofree:base=32")
		if !a.OK || !a.Running || a.SessionID != r.SessionID || c.Status().PowerMode != mode {
			t.Fatal("power " + mode)
		}
	}
	update("WIFI|wlan0|R1#D1", 1, true)
	power("power_save")
	power("screen_off")
	checks := []int{0}
	if os.Getenv("AB_SPAN") == "300" {
		checks = []int{0, 60, 90, 120, 176, 180, 300}
	}
	start := time.Now()
	emit := func(kind string, scheduled int) {
		t.Helper()
		s := c.Status()
		m := c.Metrics()
		c.mu.Lock()
		q := c.screenOffQuietTimer != nil
		c.mu.Unlock()
		row := map[string]any{"event": kind, "core": name, "target_s": scheduled, "elapsed_ms": time.Since(start).Milliseconds(), "active": m.ActiveConnections, "same_session": m.SessionID == r.SessionID, "running": m.Running, "tun": m.TunChannelAlive, "switches": m.NetworkSwitches, "mode": m.EffectivePowerMode, "mem_limit_mib": m.MemLimitMB, "quiet_timer": q, "tun_bytes": m.TunRxBytes + m.TunTxBytes, "protect_calls": attempts.Load(), "go_gc": m.EffectiveGoGC, "goroutines": runtime.NumGoroutine(), "forced_gc": m.NumForcedGC, "start_count": m.StartCount, "stop_count": m.StopCount}
		j, _ := json.Marshal(row)
		fmt.Printf("AB %s\n", j)
		if !s.Running || !m.Running || !m.TunChannelAlive || s.SessionID != r.SessionID || m.SessionID != r.SessionID || m.ActiveConnections != 0 || m.TunRxBytes+m.TunTxBytes != 0 || attempts.Load() != 0 || q {
			t.Fatal("unexpected session or request")
		}
		if kind == "idle" && (s.PowerMode != "screen_off" || m.MemLimitMB != 28 || m.EffectiveGoGC != 25) {
			t.Fatal("idle mode mismatch")
		}
	}
	for _, sec := range checks {
		time.Sleep(time.Until(start.Add(time.Duration(sec) * time.Second)))
		emit("idle", sec)
	}
	// Injected status changes only, no network I/O.
	for i := 2; i <= 4; i++ {
		update("LOST", 0, false)
		update("WIFI|wlan0|R1#D1", i, true)
		emit("restored", i-1)
	}
	power("power_save")
	emit("wake", 0)
	// Inject the controller-level error; not a real process death or OS reclaim.
	c.ReportTunFatal(r.SessionID, io.EOF)
	if s := c.Status(); s.Running || s.TunChannelAlive || s.LastErrorCode != ErrTunIoExited || s.TunFd != -1 {
		t.Fatal("fatal not retained")
	}
	if c.UpdatePowerMode("screen_off:nofree").Running || c.NotifyNetworkChange("WIFI|wlan0|R1#D1", 4, true).Running {
		t.Fatal("revived from power/network alone")
	}
	again := c.Start(params)
	if !again.OK || !again.Running || again.SessionID == r.SessionID {
		t.Fatal("manual restart failed", again.ErrorCode)
	}
	c.ReportTunFatal(r.SessionID, errors.New("late event"))
	if s := c.Status(); !s.Running || s.SessionID != again.SessionID || !s.TunChannelAlive {
		t.Fatal("stale fatal affected next session")
	}
	if a := c.Stop(); !a.OK || a.Running || c.Status().TunChannelAlive || attempts.Load() != 0 {
		t.Fatal("unclean stop")
	}
	fmt.Printf("AB {\"core\":%q,\"event\":\"final\",\"fatal_cleared\":true,\"no_spurious_restart\":true,\"explicit_restart\":true,\"stale_callback_ignored\":true,\"stop_ok\":true,\"protect_calls\":0}\n", name)
}
