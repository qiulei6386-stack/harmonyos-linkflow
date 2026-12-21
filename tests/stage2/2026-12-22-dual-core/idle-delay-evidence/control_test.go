//go:build singbox

package engine

import (
	"fmt"
	"os"
	"runtime/debug"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
)

type countSample struct {
	Instance
	polls atomic.Int64
}

func (g *countSample) Stats() RuntimeTrafficStats { g.polls.Add(1); return g.Instance.Stats() }

func productionAB(t *testing.T, base int, raw bool) (*Controller, *countSample, *ConnectionRegistry, *atomic.Uint64, *atomic.Uint64) {
	t.Helper()
	name := os.Getenv("CORE_AB")
	gc, m := debug.SetGCPercent(100), debug.SetMemoryLimit(-1)
	t.Cleanup(func() { debug.SetMemoryLimit(m); debug.SetGCPercent(gc) })
	var attempts atomic.Int32
	miniTestProtector(t, func(int) int32 { attempts.Add(1); return -1 })
	pair, e := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() {
		syscall.Close(pair[0])
		syscall.Close(pair[1])
		if attempts.Load() != 0 {
			t.Fatal("network attempt")
		}
	})
	c := NewController(newPlatformBackend())
	t.Cleanup(func() { c.Stop() })
	config := offlineConfig(t, name)
	if raw {
		config = strings.ReplaceAll(config, "xtls-rprx-vision", "")
	}
	x := c.Start(StartParams{ConfigJSON: config, TunFd: pair[0], InitialBearer: "WIFI", InitialIface: "wlan0", WorkDir: t.TempDir(), MemLimitMB: base})
	if !x.OK || !x.Running {
		t.Fatal(x.ErrorCode)
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	real := c.instance
	g := &countSample{Instance: real}
	c.instance = g
	switch inst := real.(type) {
	case *singBoxInstance:
		return c, g, inst.tracker.registry, &inst.platform.vpnFile.txBytes, &inst.platform.vpnFile.rxBytes
	case *miniInstance:
		return c, g, inst.registry, &inst.txBytes, &inst.rxBytes
	default:
		t.Fatal("backend")
	}
	return nil, nil, nil, nil, nil
}
func TestNaiveCommands(t *testing.T) {
	for _, mode := range []string{"power_save", "screen_off_active"} {
		c, g := sampleController(t)
		c.screenOffQuietWindow = time.Hour
		if !c.UpdatePowerMode(mode + ":nofree:base=32").OK {
			t.Fatal("mode")
		}
		c.mu.Lock()
		gen := c.screenOffTimerGen
		armed := c.screenOffQuietTimer != nil
		c.mu.Unlock()
		n := g.calls.Load()
		if armed {
			c.onScreenOffQuietTimerFired(1, gen)
		}
		m := g.calls.Load()
		if mode == "power_save" && (armed || n != 0 || m != 0) {
			t.Fatal("unwanted polling")
		}
		if mode == "screen_off_active" && (!armed || n != 1 || m != 2) {
			t.Fatal("missing native sample", n, m)
		}
		fmt.Printf("CONTROL {\"command\":%q,\"timer\":%t,\"atStart\":%d,\"afterQuiet\":%d}\n", mode, armed, n, m)
	}
}

// These are injected command traces against the unmodified Go controller.
// No application logic or trigger for an earlier downshift is installed.
func TestEarlyCommandCost(t *testing.T) {
	for _, allow := range []bool{false, true} {
		for _, early := range []bool{false, true} {
			t.Run(fmt.Sprintf("free_%t_early_%t", allow, early), func(t *testing.T) {
				c, g, r, tx, rx := productionAB(t, 40, true)
				var ms atomic.Int64
				start := time.Now()
				c.mu.Lock()
				c.nowFn = func() time.Time { return start.Add(time.Duration(ms.Load()) * time.Millisecond) }
				c.mu.Unlock()
				apply := func(mode string) {
					suffix := ":nofree"
					if allow {
						suffix = ":free"
					}
					if !c.UpdatePowerMode(mode + suffix + ":base=40").OK {
						t.Fatal("apply")
					}
				}
				apply("power_save")
				flow := r.Register(ConnKindStream, nil, nil)
				tx.Add(180 * 128000)
				rx.Add(180 * 922000)
				ms.Store(180000)
				flow.RecordClosed(CloseReasonNormal)
				ms.Store(268500)
				a := c.Metrics()
				if a.ActiveConnections != 0 || a.EffectivePowerMode != "power_save" || a.MemLimitMB != 32 {
					t.Fatal("first")
				}
				if early {
					apply("screen_off")
					if c.Metrics().MemLimitMB != 28 {
						t.Fatal("early profile")
					}
				}
				ms.Store(275000)
				reopened := r.Register(ConnKindStream, nil, nil)
				tx.Add(25 * 128000)
				rx.Add(25 * 922000)
				ms.Store(300000)
				b := c.Metrics()
				wantMode := "power_save"
				expectedCalls := int64(2)
				if early {
					wantMode = "screen_off"
					expectedCalls = 4
				}
				if b.EffectivePowerMode != wantMode || b.ActiveConnections != 1 || !b.Running || !b.TunChannelAlive {
					t.Fatal("reopened", b.ActiveConnections, b.EffectivePowerMode)
				}
				if early {
					apply("power_save")
					if c.Metrics().EffectivePowerMode != "power_save" {
						t.Fatal("wake")
					}
				}
				c.mu.Lock()
				free := c.forcedFreeOsCount
				timer := c.screenOffQuietTimer != nil
				c.mu.Unlock()
				expectedFree := uint64(0)
				if allow {
					expectedFree = 1
					if early {
						expectedFree++
					}
				}
				if g.polls.Load() != expectedCalls || timer || free != expectedFree {
					t.Fatal("tally", g.polls.Load(), timer, free)
				}
				fmt.Printf("COST {\"core\":%q,\"early\":%t,\"freeAllowed\":%t,\"beforeWake\":%q,\"active\":%d,\"readsInWindow\":%d,\"forcedFree\":%d,\"timer\":%t}\n", os.Getenv("CORE_AB"), early, allow, b.EffectivePowerMode, b.ActiveConnections, g.polls.Load(), free, timer)
				reopened.RecordClosed(CloseReasonNormal)
			})
		}
	}
}
