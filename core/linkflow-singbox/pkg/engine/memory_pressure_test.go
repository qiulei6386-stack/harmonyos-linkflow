package engine

import (
	"runtime"
	"sync/atomic"
	"testing"
	"time"
)

func pressureFixture() (*Controller, *fakeBackend) {
	b := &fakeBackend{stats: RuntimeTrafficStats{TunChannelAlive: true}}
	c := NewController(b)
	c.running, c.tunChannelAlive, c.sessionID, c.instance, c.powerMode = true, true, 31, &fakeInstance{owner: b}, PowerModeScreenOff
	c.nowFn = func() time.Time { return time.Unix(2000, 0) }
	return c, b
}
func awaitPressure(t *testing.T, c *Controller) {
	t.Helper()
	end := time.Now().Add(2 * time.Second)
	for {
		c.mu.Lock()
		running := c.pressureWorker
		c.mu.Unlock()
		if !running {
			return
		}
		if time.Now().After(end) {
			t.Fatal("memory worker did not finish")
		}
		runtime.Gosched()
	}
}
func TestPressureMatchesIdleLiveSessionOnly(t *testing.T) {
	for _, tc := range []string{"active", "lifecycle", "stale", "off", "dead", "stop", "inflight", "normal", "budget", "too small", "retired", "clock reversal", "idle", "save"} {
		t.Run(tc, func(t *testing.T) {
			c, b := pressureFixture()
			n := uint64(minPressureFreeBytes)
			switch tc {
			case "active":
				b.stats.ActiveConnections = 3
			case "lifecycle":
				b.stats.ConnectionLifecycle.ActiveTotal = 1
			case "stale":
				c.sessionID++
			case "off":
				c.screenOffAllowFree = false
			case "dead":
				b.stats.TunChannelAlive = false
			case "stop":
				c.running = false
			case "inflight":
				c.powerMode = PowerModeScreenOffActive
			case "normal":
				c.powerMode = PowerModeNormal
			case "budget":
				c.lastFreeOsTime = time.Unix(1999, 0)
			case "clock reversal":
				c.lastFreeOsTime = time.Unix(2001, 0)
			case "too small":
				n--
			case "save":
				c.powerMode = PowerModePowerSave
			}
			var count atomic.Int32
			mode := c.powerMode
			c.requestMemoryRelief(31, func() uint64 {
				if tc == "retired" {
					c.mu.Lock()
					c.running = false
					c.mu.Unlock()
				}
				return n
			}, func() { count.Add(1) })
			awaitPressure(t, c)
			want := int32(0)
			if tc == "idle" || tc == "save" {
				want = 1
			}
			if count.Load() != want || c.forcedFreeOsCount != uint64(want) || c.powerMode != mode {
				t.Fatalf("released=%d count=%d power=%s", count.Load(), c.forcedFreeOsCount, c.powerMode)
			}
		})
	}
}
func TestPressureCoalescesAndSharesCooldown(t *testing.T) {
	c, _ := pressureFixture()
	entered, finish := make(chan struct{}), make(chan struct{})
	free := func() uint64 { return minPressureFreeBytes }
	var count atomic.Int32
	if !c.requestMemoryRelief(31, free, func() { count.Add(1); close(entered); <-finish }) {
		t.Fatal("not scheduled")
	}
	select {
	case <-entered:
	case <-time.After(2 * time.Second):
		t.Fatal("release not reached")
	}
	for i := 0; i < 500; i++ {
		if c.requestMemoryRelief(31, free, func() { count.Add(1) }) {
			t.Fatal("concurrent worker")
		}
	}
	close(finish)
	awaitPressure(t, c)
	if c.requestMemoryRelief(31, free, func() { count.Add(1) }) {
		t.Fatal("cooldown lost")
	}
	c.nowFn = func() time.Time { return time.Unix(2061, 0) }
	if !c.requestMemoryRelief(31, free, func() { count.Add(1) }) {
		t.Fatal("cooldown never ended")
	}
	awaitPressure(t, c)
	if count.Load() != 2 {
		t.Fatal(count.Load())
	}
}
func TestPressureDoesNotBlockDuringStartup(t *testing.T) {
	c, _ := pressureFixture()
	c.mu.Lock()
	if c.RequestMemoryRelief(31) {
		t.Fatal("busy controller accepted pressure work")
	}
	c.mu.Unlock()
	c.opMu.Lock()
	defer c.opMu.Unlock()
	c.requestMemoryRelief(31, func() uint64 { return minPressureFreeBytes }, func() { t.Error("worker must yield to lifecycle") })
	awaitPressure(t, c)
	if c.forcedFreeOsCount != 0 {
		t.Fatal(c.forcedFreeOsCount)
	}
}

func TestPressureNeverBlocksStop(t *testing.T) {
	for _, stage := range []string{"stats", "release"} {
		t.Run(stage, func(t *testing.T) {
			c, b := pressureFixture()
			restorePowerAfter(t)
			entered, unblock := make(chan struct{}), make(chan struct{})
			if stage == "stats" {
				c.instance = &gatedSample{fakeInstance: &fakeInstance{owner: b}, entered: entered, release: unblock}
			}
			var releases atomic.Int32
			if !c.requestMemoryRelief(31, func() uint64 { return minPressureFreeBytes }, func() {
				releases.Add(1)
				if stage == "release" {
					close(entered)
					<-unblock
				}
			}) {
				t.Fatal("not scheduled")
			}
			select {
			case <-entered:
			case <-time.After(time.Second):
				close(unblock)
				t.Fatal("worker did not reach barrier")
			}
			done := make(chan ActionResult, 1)
			go func() { done <- c.Stop() }()
			select {
			case r := <-done:
				close(unblock)
				if !r.OK || r.Running {
					t.Fatal("could not stop")
				}
			case <-time.After(time.Second):
				close(unblock)
				<-done
				t.Fatal("Stop blocked by independent memory work")
			}
			awaitPressure(t, c)
			if stage == "stats" && releases.Load() != 0 {
				t.Fatal("retired sample scheduled a release")
			}
		})
	}
}
