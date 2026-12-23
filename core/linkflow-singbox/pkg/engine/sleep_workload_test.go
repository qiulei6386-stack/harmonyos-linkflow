//go:build go1.25

package engine

import (
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

// pumpInstance is a backend whose packets are only numbers, counting how often the controller samples it.
type pumpInstance struct {
	wake    trafficWake
	mu      sync.Mutex
	bytes   uint64
	samples int
	armed   int
}

func (p *pumpInstance) Stop() error { return nil }
func (p *pumpInstance) ApplyNetworkUpdate(NetworkUpdate) (bool, bool, error) {
	return false, false, nil
}
func (p *pumpInstance) Stats() RuntimeTrafficStats {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.samples++
	return RuntimeTrafficStats{RxBytes: p.bytes, TunInterface: "linkflow-fd", TunChannelAlive: true, ActiveConnections: 1}
}
func (p *pumpInstance) setTrafficWake(fn func()) {
	p.mu.Lock()
	if fn != nil {
		p.armed++
	}
	p.mu.Unlock()
	p.wake.set(fn)
}
func (p *pumpInstance) trafficMeter() *trafficWake { return &p.wake }
func (p *pumpInstance) move(n int) {
	for ; n > 0; n -= 1400 {
		p.mu.Lock()
		p.bytes += uint64(min(n, 1400))
		p.mu.Unlock()
		p.wake.note(min(n, 1400))
	}
}

// Eight locked hours of ordinary traffic. Every sample is a timer that woke the CPU; every sleep after the first
// is one trip up to the transfer profile and back.
func TestSleepProfileOverEightHours(t *testing.T) {
	restorePowerAfter(t)
	for _, tc := range []struct {
		name            string
		chunk           int
		every, last     time.Duration
		trips, samples  int // at most
		needsTheProfile bool
	}{
		{"silence", 0, time.Hour, 8 * time.Hour, 0, 0, false},
		{"push and keepalive", 3 << 10, time.Minute, 8 * time.Hour, 0, 0, false},
		{"mail sync", 200 << 10, 15 * time.Minute, 8 * time.Hour, 0, 0, false},
		{"music in chunks", 480 << 10, 30 * time.Second, 8 * time.Hour, 0, 0, false},
		{"weak network, 60 kB/s", 60 << 10, time.Second, 8 * time.Hour, 0, 0, false},
		{"video", 3 << 20, 10 * time.Second, 2 * time.Hour, 1, 40, true},
		{"one large download", 1 << 20, time.Second, 10 * time.Minute, 1, 12, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				p := &pumpInstance{}
				c := NewController(startFunc2(p))
				if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
				c.UpdatePowerMode(PowerModeScreenOff + ":nofree")
				p.samples, p.armed = 0, 1
				lifted := false
				begin := time.Now()
				for time.Since(begin) < 8*time.Hour {
					if time.Since(begin) < tc.last {
						p.move(tc.chunk)
					}
					time.Sleep(tc.every)
					lifted = lifted || c.Status().PowerMode == PowerModeScreenOffActive
				}
				if c.Status().PowerMode != PowerModeScreenOff && tc.last < 7*time.Hour {
					t.Error("did not go back to sleep after the traffic ended")
				}
				trips, samples := p.armed-1, p.samples
				t.Logf("%-24s trips=%d timer samples=%d transfer profile used=%t", tc.name, trips, samples, lifted)
				if trips > tc.trips || samples > tc.samples || lifted != tc.needsTheProfile {
					t.Errorf("trips=%d (at most %d) samples=%d (at most %d) lifted=%t want %t", trips, tc.trips, samples, tc.samples, lifted, tc.needsTheProfile)
				}
				c.Stop()
			})
		})
	}
}

// The user stops, starts and wakes the phone while packets cross the threshold. A late lift belongs to the
// session it came from: it never changes another one, and a stopped controller keeps no timer.
func TestTrafficWakeRacesStopAndWake(t *testing.T) {
	restorePowerAfter(t)
	p := &pumpInstance{}
	c := NewController(startFunc2(p))
	stop := make(chan struct{})
	var pumps sync.WaitGroup
	for range 3 {
		pumps.Add(1)
		go func() {
			defer pumps.Done()
			for {
				select {
				case <-stop:
					return
				default:
					p.move(trafficWakeBytes / 4)
				}
			}
		}()
	}
	for i := range 300 {
		if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
			t.Fatal(r.ErrorMessage)
		}
		c.UpdatePowerMode(PowerModeScreenOff + ":nofree")
		if i%3 == 0 {
			c.UpdatePowerMode(PowerModeNormal)
			if s := c.Status(); s.PowerMode != PowerModeNormal {
				t.Fatalf("a late lift overrode the awake profile: %s", s.PowerMode)
			}
		}
		c.Stop()
		if s := c.Status(); s.Running {
			t.Fatal("running after a stop")
		}
	}
	close(stop)
	pumps.Wait()
	time.Sleep(20 * time.Millisecond)
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.screenOffQuietTimer != nil || c.running {
		t.Fatal("a late lift left a timer behind a stopped session")
	}
}

type pumpBackend struct{ p *pumpInstance }

func startFunc2(p *pumpInstance) Backend                  { return pumpBackend{p} }
func (pumpBackend) IsLinked() bool                        { return true }
func (b pumpBackend) Start(StartParams) (Instance, error) { return b.p, nil }

// The screen turns off while power saving or thermal throttling is already
// active. No ArkTS callback is delivered for the rest of the locked interval.
func TestPowerSaveTransferQuietBudget(t *testing.T) {
	restorePowerAfter(t)
	for _, suffix := range []string{"", ":nofree"} {
		t.Run("power_save"+suffix, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				p := &pumpInstance{}
				c := NewController(startFunc2(p))
				start := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig, MemLimitMB: 40})
				if !start.OK {
					t.Fatal(start.ErrorCode)
				}
				defer c.Stop()
				check := func(want string, limit, gc int, free, debounced uint64) {
					t.Helper()
					synctest.Wait()
					s := c.Status()
					if !s.Running || !s.TunChannelAlive || s.TunFd != 7 || s.SessionID != start.SessionID ||
						s.PowerMode != want || s.EffectiveGoGC != gc || s.MemLimitMB != limit || s.BaseMemLimitMB != 40 {
						t.Fatalf("unexpected session or profile: %+v", s)
					}
					if suffix == ":nofree" {
						free, debounced = 0, 0
					}
					c.mu.Lock()
					defer c.mu.Unlock()
					if c.forcedFreeOsCount != free || c.freeOsDebouncedCount != debounced {
						t.Fatalf("free=%d deferred=%d want %d/%d", c.forcedFreeOsCount, c.freeOsDebouncedCount, free, debounced)
					}
				}
				c.UpdatePowerMode(PowerModePowerSave + suffix)
				check(PowerModePowerSave, 32, 30, 1, 0)
				c.UpdatePowerMode(PowerModeScreenOffActive + suffix)
				p.move(trafficWakeBytes)
				time.Sleep(15 * time.Second)
				p.move(trafficWakeBytes) // still going when the first sample is taken
				time.Sleep(6 * time.Second)
				check(PowerModeScreenOffActive, 32, 30, 1, 0)
				// The second sample sees only a keepalive on the still open flow.
				p.move(156)
				time.Sleep(time.Minute)
				check(PowerModeScreenOff, 28, 25, 2, 0)
				p.move(trafficWakeBytes)
				check(PowerModeScreenOffActive, 32, 30, 2, 0)
				time.Sleep(21 * time.Second)
				check(PowerModeScreenOff, 28, 25, 2, 1)
				samples := p.samples
				time.Sleep(8 * time.Hour)
				synctest.Wait()
				if p.samples != samples || c.screenOffQuietTimer != nil {
					t.Fatal("idle session kept waking to sample")
				}
				c.UpdatePowerMode(PowerModePowerSave + suffix)
				time.Sleep(time.Minute)
				check(PowerModePowerSave, 32, 30, 2, 1)
			})
		})
	}
}
