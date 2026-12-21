//go:build singbox

package engine

import (
	"fmt"
	"os"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
)

// The reader encounters real EOF on a local stream, not an injected controller callback.
// No app, OS, signing, physical network, or system TUN access.
func TestOfflinePeerEOF(t *testing.T) {
	name := os.Getenv("CORE_AB")
	var attempts atomic.Int32
	miniTestProtector(t, func(int) int32 { attempts.Add(1); return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_STREAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	c := NewController(newPlatformBackend())
	defer c.Stop()
	config := strings.ReplaceAll(offlineConfig(t, name), "xtls-rprx-vision", "")
	params := StartParams{ConfigJSON: config, TunFd: pair[0], InitialBearer: "WIFI", InitialIface: "wlan0", WorkDir: t.TempDir(), MemLimitMB: 32}
	r := c.Start(params)
	if !r.OK || !r.Running {
		t.Fatal(r.ErrorCode)
	}
	if a := c.UpdatePowerMode("screen_off:free:base=32"); !a.OK || !a.Running {
		t.Fatal("screen_off")
	}
	if err := syscall.Shutdown(pair[1], syscall.SHUT_WR); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(4 * time.Second)
	for {
		// Do not call Status() or Metrics() here. Require the error callback itself
		// to update the state even when no UI is polling.
		c.mu.Lock()
		cleared := !c.running && !c.tunChannelAlive && c.tunFd == -1 && c.lastErrorCode == ErrTunIoExited && c.screenOffQuietTimer == nil
		c.mu.Unlock()
		if cleared {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("reader did not signal EOF before deadline")
		}
		time.Sleep(2 * time.Millisecond)
	}
	if !c.Stop().OK || attempts.Load() != 0 {
		t.Fatal("cleanup or external call")
	}
	fmt.Printf("EOF_RESULT {\"core\":%q,\"peer_closed\":true,\"native_cleared_without_status\":true,\"stop_ok\":true,\"protect_calls\":0}\n", name)
}

// No UI sync or traffic. Exercise the real Go fallback when ArkTS did not
// perform the faster (8s) follow-up after entering screen_off_active.
func TestOfflineQuietNativeTimer(t *testing.T) {
	name := os.Getenv("CORE_AB")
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
	params := StartParams{ConfigJSON: offlineConfig(t, name), TunFd: pair[0], InitialBearer: "WIFI", InitialIface: "wlan0", WorkDir: t.TempDir(), MemLimitMB: 40}
	r := c.Start(params)
	if !r.OK || !r.Running {
		t.Fatal(r.ErrorCode)
	}
	if a := c.UpdatePowerMode("screen_off_active:nofree:base=40"); !a.OK || !a.Running {
		t.Fatal("screen_off_active")
	}
	c.mu.Lock()
	armed := c.screenOffQuietTimer != nil
	gen := c.screenOffTimerGen
	delay := c.screenOffQuietWindow
	c.mu.Unlock()
	if !armed || delay != 20*time.Second {
		t.Fatal("native timer missing")
	}
	// One read before deadline, one after. Do not force the callback.
	start := time.Now()
	for i, offset := range []time.Duration{delay / 2, delay + 2*time.Second, delay*2 + 2*time.Second} {
		time.Sleep(time.Until(start.Add(offset)))
		c.mu.Lock()
		on := c.screenOffQuietTimer != nil
		current := c.powerMode
		diff := c.screenOffTimerGen - gen
		valid := c.running && c.tunChannelAlive && c.sessionID == r.SessionID
		c.mu.Unlock()
		if !valid || attempts.Load() != 0 {
			t.Fatal("invalid idle state")
		}
		if i == 0 && (!on || current != PowerModeScreenOffActive || diff != 0) {
			t.Fatal("early quiet transition")
		}
		if i > 0 && (on || current != PowerModeScreenOff || diff != 1) {
			t.Fatal("timer not retired")
		}
		fmt.Printf("TIMER_RESULT {\"core\":%q,\"elapsed_ms\":%d,\"armed\":%t,\"generation_delta\":%d,\"mode\":%q,\"same_tun\":%t,\"protect_calls\":%d}\n", name, time.Since(start).Milliseconds(), on, diff, current, valid, attempts.Load())
	}
}
