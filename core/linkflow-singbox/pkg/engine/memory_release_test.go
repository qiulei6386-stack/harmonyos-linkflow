//go:build go1.25

package engine

import (
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
	"weak"
)

type oneInstance struct{ i Instance }

func (oneInstance) IsLinked() bool                        { return true }
func (b oneInstance) Start(StartParams) (Instance, error) { return b.i, nil }

// The phone is locked in the middle of its traffic. Its one release a minute is worth nothing then, and everything
// once the traffic has ended.
func TestReleaseWaitsForTheEndOfTheTransfer(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		p := &pumpInstance{}
		c := NewController(startFunc2(p))
		if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig, MemLimitMB: 40}); !r.OK {
			t.Fatal(r.ErrorCode)
		}
		defer c.Stop()
		p.move(4 << 20)
		c.UpdatePowerMode(PowerModeScreenOffActive)
		for range 5 {
			p.move(1 << 20)
			time.Sleep(time.Second)
		}
		if m := c.Metrics(); m.ForcedFreeOsCount != 0 {
			t.Error("memory was returned in the middle of a transfer")
		}
		time.Sleep(50 * time.Second)
		if m := c.Metrics(); m.EffectivePowerMode != PowerModeScreenOff || m.ForcedFreeOsCount != 1 || m.FreeOsDebouncedCount != 0 {
			t.Fatalf("after the transfer: %s, returned %d times, put off %d", m.EffectivePowerMode, m.ForcedFreeOsCount, m.FreeOsDebouncedCount)
		}
	})
}

// The buffers of a transfer wait in pools, and a pool keeps what it has through one collection.
func TestReleaseReachesPooledBuffers(t *testing.T) {
	restorePowerAfter(t)
	for name, release := range map[string]func(c *Controller){
		"lock": func(c *Controller) { c.UpdatePowerMode(PowerModeScreenOff) },
		"stop": func(c *Controller) { c.Stop() },
		"warning": func(c *Controller) {
			c.UpdatePowerMode(PowerModeScreenOffActive) // leaves the release for later
			c.mu.Lock()
			c.powerMode = PowerModeScreenOff
			c.mu.Unlock()
			c.RequestMemoryRelief(c.sessionID)
			awaitPressure(t, c)
		},
	} {
		t.Run(name, func(t *testing.T) {
			b := &fakeBackend{linked: true, stats: RuntimeTrafficStats{TunChannelAlive: true}}
			c := NewController(oneInstance{&fakeInstance{owner: b}})
			if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
				t.Fatal(r.ErrorCode)
			}
			defer c.Stop()
			var pool sync.Pool
			kept := func() weak.Pointer[[1 << 20]byte] {
				b := new([1 << 20]byte)
				defer pool.Put(b)
				return weak.Make(b)
			}()
			release(c)
			if kept.Value() != nil {
				t.Fatal("a pooled buffer outlived the release")
			}
			_ = pool.Get()
		})
	}
}

// A lock soon after another one puts its release off. What the use in between left behind is then given back when the
// system asks for memory, not a minute later: the first warning may be the only one.
func TestWarningCollectsWhatALockPutOff(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		b := &fakeBackend{linked: true, stats: RuntimeTrafficStats{TunChannelAlive: true, ActiveConnections: 6}}
		inst := &meteredFake{fakeInstance: &fakeInstance{owner: b}}
		c := NewController(oneInstance{inst})
		if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
			t.Fatal(r.ErrorCode)
		}
		defer c.Stop()
		var released atomic.Int32
		warn := func() int32 {
			before := released.Load()
			c.requestMemoryRelief(c.sessionID, func() uint64 { return 0 }, func() { released.Add(1) })
			synctest.Wait()
			return released.Load() - before
		}
		c.UpdatePowerMode(PowerModeScreenOff)
		time.Sleep(15 * time.Second)
		if warn() != 0 {
			t.Fatal("nothing is left after a lock that returned everything")
		}
		c.UpdatePowerMode(PowerModeNormal)
		time.Sleep(10 * time.Second)
		c.UpdatePowerMode(PowerModeScreenOff)
		if m := c.Metrics(); m.FreeOsDebouncedCount != 1 {
			t.Fatal("this lock was meant to be put off")
		}
		inst.wake.note(3 << 10)
		if warn() != 0 {
			t.Fatal("released during a transfer")
		}
		time.Sleep(11 * time.Second)
		if warn() != 1 {
			t.Fatal("the warning gave nothing back")
		}
		if warn() != 0 {
			t.Fatal("a second warning paid for the same memory again")
		}
	})
}

// The transfer is over, and the check that ends its profile comes up to a minute later. A warning does not wait for it.
func TestWarningAfterTheEndOfTheTransfer(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		b := &fakeBackend{linked: true, stats: RuntimeTrafficStats{TunChannelAlive: true, ActiveConnections: 6}}
		inst := &meteredFake{fakeInstance: &fakeInstance{owner: b}}
		c := NewController(oneInstance{inst})
		if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
			t.Fatal(r.ErrorCode)
		}
		defer c.Stop()
		c.UpdatePowerMode(PowerModeScreenOffActive)
		var released atomic.Int32
		warn := func() {
			c.requestMemoryRelief(c.sessionID, func() uint64 { return 0 }, func() { released.Add(1) })
			synctest.Wait()
		}
		for range 5 {
			inst.wake.note(1400)
			inst.wake.note(1400)
			warn()
			time.Sleep(time.Second)
		}
		if released.Load() != 0 {
			t.Fatal("released during a transfer")
		}
		inst.wake.note(90)
		time.Sleep(trafficWakeWindow)
		warn()
		if released.Load() != 1 || c.Status().PowerMode != PowerModeScreenOffActive {
			t.Fatalf("released %d times in %s", released.Load(), c.Status().PowerMode)
		}
		// Asleep, and a transfer comes and goes: the same again.
		time.Sleep(2 * time.Minute)
		if c.Status().PowerMode != PowerModeScreenOff {
			t.Fatal("still not asleep")
		}
		if warn(); released.Load() != 1 {
			t.Fatal("the quiet transition charged again for a transfer already collected")
		}
		time.Sleep(2 * time.Minute)
		for range 1000 {
			inst.wake.note(1400)
		}
		synctest.Wait()
		if warn(); c.Status().PowerMode != PowerModeScreenOffActive || released.Load() != 1 {
			t.Fatalf("released %d times in %s", released.Load(), c.Status().PowerMode)
		}
		time.Sleep(trafficWakeWindow)
		if warn(); released.Load() != 2 {
			t.Fatal("what the second transfer left was kept")
		}
	})
}

func TestEarlyReliefAcrossQuietTransition(t *testing.T) {
	restorePowerAfter(t)
	for _, tc := range []struct {
		name                 string
		explicit, newTraffic bool
	}{
		{"timer", false, false}, {"explicit", true, false},
		{"timer_after_more_traffic", false, true}, {"explicit_after_more_traffic", true, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				b := &fakeBackend{linked: true, stats: RuntimeTrafficStats{TunChannelAlive: true, ActiveConnections: 6}}
				inst := &meteredFake{fakeInstance: &fakeInstance{owner: b}}
				c := NewController(oneInstance{inst})
				if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
					t.Fatal(r.ErrorCode)
				}
				defer c.Stop()
				var released atomic.Int32
				warn := func() {
					c.requestMemoryRelief(c.sessionID, func() uint64 { return 0 }, func() { released.Add(1) })
					synctest.Wait()
				}
				c.UpdatePowerMode(PowerModeScreenOffActive)
				inst.wake.note(7000)
				time.Sleep(12 * time.Second)
				warn()
				if released.Load() != 1 {
					t.Fatal("early pressure did not collect after the transfer")
				}
				time.Sleep(time.Second)
				if tc.newTraffic {
					inst.wake.note(7000)
				}
				if tc.explicit {
					c.UpdatePowerMode(PowerModeScreenOff)
				}
				time.Sleep(18 * time.Second)
				warn()
				want := int32(1)
				if tc.newTraffic {
					want++
				}
				if s := c.Status(); s.PowerMode != PowerModeScreenOff || released.Load() != want {
					t.Fatalf("t=31s profile=%s releases=%d want=%d", s.PowerMode, released.Load(), want)
				}
			})
		})
	}
}
