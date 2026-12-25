//go:build go1.25

package engine

import (
	"encoding/json"
	"runtime/debug"
	"strings"
	"testing"
	"testing/synctest"
	"time"
)

// evening is a session that was used, locked and left alone for 56 minutes, on a clock of its own.
func evening(t *testing.T) (*Controller, *pumpInstance) {
	t.Helper()
	p := &pumpInstance{}
	c := NewController(startFunc2(p))
	if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig, MemLimitMB: 32}); !r.OK {
		t.Fatal(r.ErrorCode)
	}
	t.Cleanup(func() { c.Stop() })
	c.UpdatePowerMode(PowerModePowerSave)
	p.move(3 << 20)
	time.Sleep(171 * time.Second)
	c.UpdatePowerMode(PowerModeScreenOff)
	return c, p
}

func pass(p *pumpInstance, d time.Duration, traffic string) {
	for ; d > 0; d -= time.Second {
		time.Sleep(min(d, time.Second))
		switch traffic {
		case "six silent":
			p.move(12) // keepalives
		case "six busy":
			p.move(300 << 10)
		}
	}
}

// The evening of 2026-12-23: a warning, a screen that lights up twice for some seconds, and the count of releases one
// higher in the last snapshot. Two different stories end with that count, and only the relief tells them apart.
func TestWarningAndLockAreToldApart(t *testing.T) {
	restorePowerAfter(t)
	for _, traffic := range []string{"idle", "six silent", "six busy"} {
		for garbage, want := range map[uint64]string{minPressureFreeBytes: reliefReleased, minPressureFreeBytes - 1: reliefNothing} {
			t.Run(traffic+" "+want, func(t *testing.T) {
				synctest.Test(t, func(t *testing.T) {
					c, p := evening(t)
					pass(p, 56*time.Minute+35*time.Second, traffic)
					before := c.Metrics()
					if m := before.MemoryRelief; before.ForcedFreeOsCount != 2 || m.PowerReleases != 2 || m.Released != 0 || m.LastResult != "" {
						t.Fatalf("before the warning: %d, %+v", before.ForcedFreeOsCount, m)
					}
					queued := c.requestMemoryRelief(c.sessionID, func() uint64 { return garbage }, func() {})
					synctest.Wait()
					warned := c.Status().MemoryRelief
					if traffic == "six busy" {
						if queued || warned.LastResult != reliefTransfer || warned.Skipped.Transfer != 1 || warned.Queued != 0 {
							t.Fatalf("a running transfer: queued %v, %+v", queued, warned)
						}
						return
					}
					// What the extension told the core until now.
					pass(p, 637*time.Millisecond, traffic)
					c.UpdatePowerMode(PowerModePowerSave)
					pass(p, 27824*time.Millisecond, traffic)
					c.UpdatePowerMode(PowerModeScreenOffActive)
					pass(p, 8042*time.Millisecond, traffic)
					c.UpdatePowerMode(PowerModeScreenOff)
					pass(p, 12501*time.Millisecond, traffic)
					c.UpdatePowerMode(PowerModePowerSave)
					last := c.Metrics()
					if last.ForcedFreeOsCount != 3 {
						t.Fatalf("returned %d times: not the evening's count", last.ForcedFreeOsCount)
					}
					m := last.MemoryRelief
					if !queued || m.Requests != 1 || m.Queued != 1 || m.LastResult != want || m.LastAtUnixMs == 0 {
						t.Errorf("%+v", m)
					}
					if want == reliefReleased {
						if m.Released != 1 || m.PowerReleases != 2 || last.FreeOsDebouncedCount != 1 || m.LastDoneUnixMs != m.LastAtUnixMs {
							t.Errorf("the warning returned memory, the lock found that it was just done: %+v", m)
						}
					} else if m.Released != 0 || m.PowerReleases != 3 || last.FreeOsDebouncedCount != 0 || m.Skipped.Nothing != 1 || m.LastDoneUnixMs != 0 {
						t.Errorf("the warning found nothing, the lock returned memory: %+v", m)
					}
				})
			})
		}
	}
}

// Every way out of a warning has its own word, a second one never hides the result of the first, and the sum is right.
func TestEveryWarningIsAccountedFor(t *testing.T) {
	c, b := pressureFixture()
	ask := func(want string) {
		t.Helper()
		c.requestMemoryRelief(31, func() uint64 { return minPressureFreeBytes }, func() {})
		awaitPressure(t, c)
		if got := c.Status().MemoryRelief.LastResult; got != want {
			t.Errorf("%q, want %q", got, want)
		}
	}
	c.mu.Lock()
	c.requestMemoryRelief(31, nil, nil)
	c.mu.Unlock()
	if got := c.Status().MemoryRelief; got.LastResult != reliefBusy || got.LastAtUnixMs == 0 {
		t.Errorf("%+v", got)
	}
	c.opMu.Lock()
	ask(reliefBusy)
	c.opMu.Unlock()
	c.powerMode = PowerModeNormal
	ask(reliefAwake)
	c.powerMode = PowerModeScreenOffActive
	ask(reliefTransfer)
	c.powerMode = PowerModeScreenOff
	b.stats.ActiveConnections = 1 // and no packet count
	ask(reliefTransfer)
	b.stats.ActiveConnections = 0
	c.screenOffAllowFree = false
	ask(reliefDisabled)
	c.screenOffAllowFree = true
	c.sessionID++
	ask(reliefNoSession)
	c.sessionID--
	b.stats.TunChannelAlive = false
	ask(reliefNoSession)
	b.stats.TunChannelAlive = true
	// The second warning while the first is at work.
	entered, finish := make(chan struct{}), make(chan struct{})
	c.requestMemoryRelief(31, func() uint64 { return minPressureFreeBytes }, func() { close(entered); <-finish })
	<-entered
	if c.requestMemoryRelief(31, nil, nil) {
		t.Error("two workers")
	}
	if m := c.Status().MemoryRelief; m.LastResult != reliefReleasing || m.Released != 0 || m.Before.ReturnableBytes == 0 {
		t.Errorf("a process that dies now left %+v", m)
	}
	close(finish)
	awaitPressure(t, c)
	ask(reliefRecent)
	m := c.Metrics().MemoryRelief
	s := m.Skipped
	if m.Released != 1 || m.After.ReturnableBytes == 0 || s != (ReliefSkips{Busy: 3, NoSession: 2, Disabled: 1, Awake: 1, Transfer: 2, Recent: 1}) {
		t.Errorf("%+v", m)
	}
	if m.Requests != m.Released+s.Busy+s.NoSession+s.Disabled+s.Awake+s.Transfer+s.Recent+s.Nothing {
		t.Errorf("%d warnings: %+v", m.Requests, m)
	}
}

// A lit screen alone changes nothing in the core: no cap, no collection, no timer, no sample.
func TestBriefWakeLeavesTheCoreAsleep(t *testing.T) {
	restorePowerAfter(t)
	for _, traffic := range []string{"idle", "six silent"} {
		t.Run(traffic, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				c, p := evening(t)
				pass(p, 5*time.Minute, traffic)
				before, samples := c.Metrics(), p.samples
				for range 40 { // an evening of notifications
					if r := c.UpdatePowerMode("power_save:wait"); !r.OK || !r.Running || !strings.Contains(r.Detail, "waits") {
						t.Fatalf("%+v", r)
					}
					pass(p, 28*time.Second, traffic)
					if s := c.Status(); s.PowerMode != PowerModeScreenOff || s.MemLimitMB != 28 || debug.SetMemoryLimit(-1) != 28<<20 {
						t.Fatalf("the screen alone raised it to %s, %d MiB", s.PowerMode, s.MemLimitMB)
					}
					c.UpdatePowerMode(PowerModeScreenOff)
					pass(p, 90*time.Second, traffic)
				}
				p.mu.Lock()
				samples = p.samples - samples
				p.mu.Unlock()
				if after := c.Metrics(); samples != 0 || c.screenOffQuietTimer != nil || after.ForcedFreeOsCount != before.ForcedFreeOsCount || after.FreeOsDebouncedCount != before.FreeOsDebouncedCount {
					t.Errorf("%d samples, returned %d times, put off %d", samples, after.ForcedFreeOsCount-before.ForcedFreeOsCount, after.FreeOsDebouncedCount-before.FreeOsDebouncedCount)
				}
			})
		})
	}
}

// Real traffic does not have to wait for anybody, the screen that goes off again ends the waiting, and what waited never
// comes back.
func TestFirstTrafficEndsTheWait(t *testing.T) {
	restorePowerAfter(t)
	for command, want := range map[string]struct {
		mode  string
		limit int
	}{
		"power_save:wait": {PowerModePowerSave, 32}, "normal:wait": {PowerModeNormal, 40}, " Power_Save:nofree:WAIT ": {PowerModePowerSave, 32},
	} {
		t.Run(command, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				c, p := evening(t)
				c.UpdatePowerMode("screen_off:base=40")
				state := func(when, mode string, limit int) {
					t.Helper()
					synctest.Wait()
					if s := c.Status(); s.PowerMode != mode || s.MemLimitMB != limit {
						t.Fatalf("%s: %s with %d MiB, want %s with %d", when, s.PowerMode, s.MemLimitMB, mode, limit)
					}
				}
				time.Sleep(time.Minute)
				p.move(1500) // from before the wake: not its traffic
				c.UpdatePowerMode(command)
				p.move(ScreenOffSignificantBytes - 1)
				state("one byte short", PowerModeScreenOff, 28)
				p.move(1)
				state("the first page", want.mode, want.limit)
				if c.screenOffAllowFree == strings.Contains(strings.ToLower(command), "nofree") {
					t.Error("the switch for returning memory got lost")
				}
				c.UpdatePowerMode(PowerModeScreenOff)
				c.UpdatePowerMode(command)
				c.UpdatePowerMode(PowerModeScreenOff)
				p.move(100 << 10)
				state("locked again", PowerModeScreenOff, 28)
				p.move(trafficWakeBytes)
				state("a transfer while locked", PowerModeScreenOffActive, 32)
				c.UpdatePowerMode(command)
				state("lit during a transfer: nothing to wait for", want.mode, want.limit)
				c.UpdatePowerMode(PowerModeScreenOff)
				c.UpdatePowerMode(command)
				c.UpdatePowerMode(PowerModeNormal)
				state("the application is opened", PowerModeNormal, 40)
				c.UpdatePowerMode(PowerModeScreenOff)
				p.move(4096)
				state("and nothing is left of the wait", PowerModeScreenOff, 28)
				c.UpdatePowerMode(command)
				c.Stop()
				if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
					t.Fatal(r.ErrorCode)
				}
				state("rebuilt behind the lit lock screen", PowerModeScreenOff, 28)
				p.move(ScreenOffSignificantBytes)
				state("traffic of the new session", want.mode, want.limit)
			})
		})
	}
}

// The traffic was seen, and the screen went off before anything came of it.
func TestLateTrafficEventAfterTheScreenWentOff(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		c, p := evening(t)
		c.UpdatePowerMode("power_save:wait")
		event := *p.wake.fn.Load()
		c.UpdatePowerMode(PowerModeScreenOff)
		event()
		if m := c.Status().PowerMode; m != PowerModeScreenOff {
			t.Error("a locked phone was lifted to", m)
		}
	})
}

// Whoever cannot count packets, or does not sleep, gets the mode at once. And nothing else may wait.
func TestOnlyASleepingSessionWaits(t *testing.T) {
	restorePowerAfter(t)
	c, _ := pressureFixture() // no packet count
	if c.UpdatePowerMode("power_save:wait"); c.powerMode != PowerModePowerSave || c.awaited != "" {
		t.Error("waits for packets nobody counts:", c.powerMode)
	}
	c = NewController(&fakeBackend{})
	if c.UpdatePowerMode("normal:wait"); c.powerMode != PowerModeNormal || c.awaited != "" {
		t.Error("waits without a session:", c.powerMode)
	}
	c.UpdatePowerMode(PowerModeScreenOff)
	if c.UpdatePowerMode("normal:wait"); c.powerMode != PowerModeNormal || c.awaited != "" {
		t.Error("waits for the packets of a session that does not exist:", c.powerMode)
	}
	for _, command := range []string{"screen_off:wait", "screen_off_active:wait", ":wait", "wait", "normal:wait:wait", "normal:wait:base=40", "normal:base=40:wait", "power_save:wait:nofree"} {
		if r := c.UpdatePowerMode(command); r.OK || r.ErrorCode != ErrPowerModeInvalid || c.powerMode != PowerModeNormal {
			t.Errorf("%q: %+v", command, r)
		}
	}
}

// The new record says numbers and fixed words.
func TestReliefHoldsNumbersAndFixedWords(t *testing.T) {
	c, _ := pressureFixture()
	c.requestMemoryRelief(31, func() uint64 { return minPressureFreeBytes }, func() {})
	awaitPressure(t, c)
	raw, _ := json.Marshal(c.Status().MemoryRelief)
	var fields map[string]any
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	for name, v := range fields {
		if text, ok := v.(string); ok && (name != "lastResult" || text != reliefReleased) {
			t.Errorf("%s is %q", name, text)
		}
	}
}
