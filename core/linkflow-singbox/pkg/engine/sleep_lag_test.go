//go:build go1.25

package engine

import (
	"testing"
	"testing/synctest"
	"time"
)

// How long a locked phone stays in the transfer profile after the transfer, and what finding out costs: every sample is
// a timer that woke the CPU. On a virtual clock, so these are counts and not power.
func TestTransferProfileEndsSoonAfterTheTraffic(t *testing.T) {
	restorePowerAfter(t)
	const window, longest = DefaultScreenOffQuietWindow, DefaultScreenOffMaxQuietDelay
	var worst time.Duration
	samples := 0
	run := func(name string, transfer time.Duration, trickle int, every time.Duration) {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				p := &pumpInstance{}
				c := NewController(startFunc2(p))
				if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
				defer c.Stop()
				c.UpdatePowerMode(PowerModeScreenOffActive + ":nofree")
				p.samples = 0
				for range int(transfer / time.Second) {
					p.move(256 << 10)
					time.Sleep(time.Second)
				}
				if transfer > window && c.Status().PowerMode != PowerModeScreenOffActive {
					t.Fatal("the transfer lost its profile")
				}
				stopped, before := time.Now(), p.samples
				for c.Status().PowerMode != PowerModeScreenOff && time.Since(stopped) < 2*time.Hour {
					if trickle > 0 && time.Since(stopped)%every == 0 {
						p.move(trickle)
					}
					time.Sleep(time.Second)
				}
				lag := time.Since(stopped)
				worst, samples = max(worst, lag), samples+p.samples
				t.Logf("%-44s asleep %v later, %d timer samples", name, lag, p.samples)
				if lag > longest+window+2*time.Second {
					t.Errorf("asleep %v after the traffic", lag)
				}
				// The first check that finds the traffic long over settles it: no second one to make sure.
				if checks := p.samples - before; transfer > window && trickle == 0 && checks != 1 {
					t.Errorf("%d checks after the traffic", checks)
				}
			})
		})
	}
	for _, transfer := range []time.Duration{15 * time.Second, 30 * time.Second, 90 * time.Second, 5 * time.Minute, 9 * time.Minute, 10 * time.Minute, 17 * time.Minute, 47 * time.Minute} {
		run("transfer of "+transfer.String(), transfer, 0, 0)
	}
	// What is left is small and regular: push messages, or a connection's keepalives.
	run("then a push message a minute", 10*time.Minute, 3<<10, time.Minute)
	run("then one at another moment", 10*time.Minute+7*time.Second, 3<<10, time.Minute)
	run("then 12 bytes a second", 10*time.Minute, 12, time.Second)
	t.Logf("longest lag %v, %d timer samples in all", worst, samples)
}

// A slow download is a transfer, however slow, and so is one with short pauses.
func TestSlowTransfersKeepTheirProfile(t *testing.T) {
	restorePowerAfter(t)
	for name, tc := range map[string]struct {
		chunk int
		every time.Duration
	}{
		"1 kB/s": {1 << 10, time.Second}, "weak network": {8 << 10, 5 * time.Second}, "video": {3 << 20, 10 * time.Second},
	} {
		synctest.Test(t, func(t *testing.T) {
			p := &pumpInstance{}
			c := NewController(startFunc2(p))
			if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			defer c.Stop()
			c.UpdatePowerMode(PowerModeScreenOffActive + ":nofree")
			for begin := time.Now(); time.Since(begin) < time.Hour; {
				p.move(tc.chunk)
				time.Sleep(tc.every)
				if c.Status().PowerMode != PowerModeScreenOffActive {
					t.Fatalf("%s: lost its profile after %v", name, time.Since(begin))
				}
			}
			if p.samples > 20 {
				t.Errorf("%s: %d timer samples in an hour", name, p.samples)
			}
		})
	}
}

// The check comes at fixed intervals, and so do push messages: whichever second they keep to, the session goes to sleep.
func TestPushMessagesNeverHoldTheTransferProfile(t *testing.T) {
	restorePowerAfter(t)
	var worst time.Duration
	for phase := range 60 {
		synctest.Test(t, func(t *testing.T) {
			p := &pumpInstance{}
			c := NewController(startFunc2(p))
			if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			defer c.Stop()
			c.UpdatePowerMode(PowerModeScreenOffActive + ":nofree")
			for range 600 {
				p.move(256 << 10)
				time.Sleep(time.Second)
			}
			stopped := time.Now()
			time.Sleep(time.Duration(phase) * time.Second)
			for c.Status().PowerMode != PowerModeScreenOff && time.Since(stopped) < 2*time.Hour {
				p.move(3 << 10)
				for range 60 {
					if time.Sleep(time.Second); c.Status().PowerMode == PowerModeScreenOff {
						break
					}
				}
			}
			worst = max(worst, time.Since(stopped))
		})
	}
	t.Logf("worst of 60 moments: asleep %v later", worst)
	if limit := 2*DefaultScreenOffMaxQuietDelay + 2*DefaultScreenOffQuietWindow; worst > limit {
		t.Errorf("a push message a minute: asleep %v after the transfer, want %v at most", worst, limit)
	}
}

// Traffic in bursts keeps the profile, and looking again after a pause does not become a habit of its own.
func TestBurstsDoNotMultiplyTheChecks(t *testing.T) {
	restorePowerAfter(t)
	for every := 1 * time.Second; every < DefaultScreenOffQuietWindow; every += time.Second {
		synctest.Test(t, func(t *testing.T) {
			p := &pumpInstance{}
			c := NewController(startFunc2(p))
			if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			defer c.Stop()
			c.UpdatePowerMode(PowerModeScreenOffActive + ":nofree")
			for begin := time.Now(); time.Since(begin) < time.Hour; {
				p.move(3 << 20)
				if time.Sleep(every); c.Status().PowerMode != PowerModeScreenOffActive {
					t.Fatalf("a burst every %v: lost its profile after %v", every, time.Since(begin))
				}
			}
			if p.samples > 28 {
				t.Errorf("a burst every %v: %d timer samples in an hour", every, p.samples)
			}
		})
	}
}
