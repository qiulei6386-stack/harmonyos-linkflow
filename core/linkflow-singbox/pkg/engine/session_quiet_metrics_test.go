package engine

import (
	"errors"
	"runtime/debug"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// Controlled samples exercise a backend call spanning a stop, failure or restart.
type gatedSample struct {
	*fakeInstance
	calls            atomic.Int32
	entered, release chan struct{}
	once             sync.Once
	update           func()
}

func (s *gatedSample) Stats() RuntimeTrafficStats {
	s.calls.Add(1)
	if s.entered != nil {
		s.once.Do(func() { close(s.entered); <-s.release })
	}
	return s.fakeInstance.Stats()
}
func (s *gatedSample) ApplyNetworkUpdate(NetworkUpdate) (bool, bool, error) {
	if s.update != nil {
		s.update()
	}
	return true, true, nil
}
func sampleController(t *testing.T) (*Controller, *gatedSample) {
	t.Helper()
	b := &fakeBackend{linked: true, stats: RuntimeTrafficStats{RxBytes: 6000, TxBytes: 4000, ActiveConnections: 2, TunInterface: "linkflow-fd", TunChannelAlive: true,
		ConnectionLifecycle: ConnectionLifecycleSnapshot{ActiveTotal: 2}, Routing: &RoutingDecisionCounts{Named: 5}}}
	c := NewController(b)
	g := &gatedSample{fakeInstance: &fakeInstance{owner: b}}
	c.instance, c.running, c.tunChannelAlive, c.sessionID, c.tunFd, c.startedAtUnixMs = g, true, true, 1, 91, 100
	t.Cleanup(func() { c.mu.Lock(); c.cancelScreenOffQuietTimerLocked(); c.mu.Unlock(); SetNetworkAvailable(true) })
	return c, g
}

func assertRetiredSample(t *testing.T, m MetricsSnapshot) {
	t.Helper()
	if m.Running || m.TunChannelAlive || m.UptimeMs != 0 || m.TunInterface != "" || m.ActiveConnections != 0 || m.ConnectionLifecycle.ActiveTotal != 0 || m.RoutingDecisions != nil || m.TunRxBytes != 0 || m.TunTxBytes != 0 {
		t.Fatalf("retired metrics leaked running=%v alive=%v active=%d decisions=%v rx=%d", m.Running, m.TunChannelAlive, m.ActiveConnections, m.RoutingDecisions != nil, m.TunRxBytes)
	}
}
func TestSessionFatalClearsLiveSample(t *testing.T) {
	c, g := sampleController(t)
	if m := c.Metrics(); !m.Running || m.ActiveConnections != 2 || m.RoutingDecisions.Named != 5 {
		t.Fatal("invalid control")
	}
	c.ReportTunFatal(1, nil)
	m := c.Metrics()
	assertRetiredSample(t, m)
	if s := c.Status(); s.TunFd != -1 || s.StartedAtUnixMs != 0 || m.LastErrorCode != ErrTunIoExited || m.SessionID != 1 || g.calls.Load() != 1 {
		t.Fatalf("stale session metadata fd=%d calls=%d", s.TunFd, g.calls.Load())
	}
}

func TestSessionSlowMetricsNeverResurrectOldFlow(t *testing.T) {
	for _, action := range []string{"stop", "fatal", "restart"} {
		t.Run(action, func(t *testing.T) {
			c, g := sampleController(t)
			g.entered, g.release = make(chan struct{}), make(chan struct{})
			res := make(chan MetricsSnapshot, 1)
			go func() { res <- c.Metrics() }()
			select {
			case <-g.entered:
			case <-time.After(time.Second):
				t.Fatal("sample not started")
			}
			done := make(chan struct{})
			go func() {
				defer close(done)
				if action == "fatal" {
					c.ReportTunFatal(1, nil)
					return
				}
				c.Stop()
				if action == "restart" {
					fresh := &fakeBackend{linked: true, stats: RuntimeTrafficStats{RxBytes: 17, ActiveConnections: 1, TunInterface: "linkflow-fd", TunChannelAlive: true}}
					c.mu.Lock()
					c.instance, c.running, c.tunChannelAlive, c.sessionID, c.tunFd = &fakeInstance{owner: fresh}, true, true, 2, 94
					c.mu.Unlock()
				}
			}()
			select {
			case <-done:
			case <-time.After(time.Second):
				close(g.release)
				t.Fatal("controller held the lock across Stats")
			}
			close(g.release)
			m := <-res
			if action == "restart" {
				if m.SessionID != 2 || !m.Running || m.RoutingDecisions != nil || m.TunRxBytes != 17 || m.ActiveConnections != 1 {
					t.Fatalf("mixed generations session=%d active=%d rx=%d", m.SessionID, m.ActiveConnections, m.TunRxBytes)
				}
				return
			}
			assertRetiredSample(t, m)
			if action == "stop" && m.StopCount != 1 || action == "fatal" && m.LastErrorCode != ErrTunIoExited {
				t.Fatal("missing stop result or fatal code")
			}
		})
	}
}

func TestSessionFatalDuringNetworkUpdate(t *testing.T) {
	for _, event := range []string{"WIFI", "RESET", "LOST"} {
		t.Run(event, func(t *testing.T) {
			c, g := sampleController(t)
			g.update = func() { c.ReportTunFatal(1, errors.New("synthetic end")) }
			r := c.NotifyNetworkChange(event, 1, event != "LOST")
			if r.OK || r.Running || r.ErrorCode != ErrTunIoExited || r.TunFd != -1 || r.SessionID != 1 {
				t.Fatalf("stale acknowledgement ok=%v running=%v fd=%d error=%s", r.OK, r.Running, r.TunFd, r.ErrorCode)
			}
		})
	}
}

func restorePowerAfter(t *testing.T) {
	gc := debug.SetGCPercent(100)
	limit := debug.SetMemoryLimit(-1)
	t.Cleanup(func() { debug.SetGCPercent(gc); debug.SetMemoryLimit(limit) })
}
func TestSessionFailedStartCannotKillNextSession(t *testing.T) {
	restorePowerAfter(t)
	b := &fakeBackend{linked: true, failStart: true}
	c := NewController(b)
	args := StartParams{TunFd: 80, ConfigJSON: validTestConfig}
	if res := c.Start(args); res.OK {
		t.Fatal("expected failed start")
	}
	stale := b.lastParams.OnTunFatal
	b.failStart = false
	SetSocketProtector(func(int) int32 { return 0 })
	defer SetSocketProtector(nil)
	if res := c.Start(args); !res.OK {
		t.Fatal(res.ErrorCode)
	}
	defer c.Stop()
	stale(nil)
	if !c.Status().Running {
		t.Fatal("a callback from a failed start stopped the replacement session")
	}
	b.lastParams.OnTunFatal(nil)
	if c.Status().Running {
		t.Fatal("lost the current fatal callback")
	}
}

func quietSession(t *testing.T) (*Controller, *gatedSample, *time.Time) {
	restorePowerAfter(t)
	c, g := sampleController(t)
	now := time.Unix(1710000000, 0)
	c.nowFn = func() time.Time { return now }
	if r := c.UpdatePowerMode("screen_off_active:nofree"); !r.OK {
		t.Fatal(r.ErrorCode)
	}
	c.screenOffQuietTimer.Stop()
	return c, g, &now
}

func TestQuietRepeatedSignalsDoNotPostponeIdle(t *testing.T) {
	for _, event := range []string{"last-close", "same-mode"} {
		t.Run(event, func(t *testing.T) {
			c, g, now := quietSession(t)
			first := c.screenOffTimerGen
			for i := 0; i < 100; i++ {
				*now = now.Add(190 * time.Millisecond)
				g.owner.stats.RxBytes += 10
				if event == "last-close" {
					c.onConnectionClosed(1, 0)
				} else {
					c.UpdatePowerMode("screen_off_active:nofree:base=48")
				}
			}
			*now = now.Add(time.Second)
			c.onScreenOffQuietTimerFired(1, first)
			t.Logf("event=%s samples=%d mode=%s", event, g.calls.Load(), c.powerMode)
			if c.powerMode != PowerModeScreenOff || c.screenOffQuietTimer != nil || g.calls.Load() != 2 || !c.running || c.forcedFreeOsCount != 0 {
				t.Fatal("quiet timer starved or unnecessary scans")
			}
			if event == "same-mode" && c.baseMemLimitMB != 48 {
				t.Fatal("new baseline lost")
			}
		})
	}
}

func TestQuietBusyWindowShortensOnlyOnce(t *testing.T) {
	c, g, now := quietSession(t)
	*now = now.Add(20 * time.Second)
	g.owner.stats.TxBytes += 50000
	c.onScreenOffQuietTimerFired(1, c.screenOffTimerGen)
	if c.screenOffQuietStep != 1 || c.powerMode != PowerModeScreenOffActive {
		t.Fatal("live transfer downgraded")
	}
	long := c.screenOffTimerGen
	*now = now.Add(8 * time.Second)
	c.UpdatePowerMode("screen_off_active:nofree")
	if c.screenOffTimerGen != long {
		t.Fatal("same mode erased transfer backoff")
	}
	c.onConnectionClosed(1, 0)
	short := c.screenOffTimerGen
	if short == long || c.screenOffQuietStep != 0 {
		t.Fatal("last close did not shorten a long wait")
	}
	*now = now.Add(12 * time.Second)
	c.onConnectionClosed(1, 0)
	c.onScreenOffQuietTimerFired(1, long)
	if c.screenOffTimerGen != short || g.calls.Load() != 3 {
		t.Fatal("extra close postponed the check")
	}
	*now = now.Add(8 * time.Second)
	c.onScreenOffQuietTimerFired(1, short)
	if c.powerMode != PowerModeScreenOff || g.calls.Load() != 4 {
		t.Fatal("expected one early quiet check")
	}
}
func TestQuietLastCloseKeepsCloserDeadline(t *testing.T) {
	c, g, now := quietSession(t)
	*now = now.Add(20 * time.Second)
	g.owner.stats.TxBytes += 50000
	c.onScreenOffQuietTimerFired(1, c.screenOffTimerGen)
	long := c.screenOffTimerGen
	*now = now.Add(57 * time.Second)
	c.onConnectionClosed(1, 0)
	if c.screenOffTimerGen != long || g.calls.Load() != 2 {
		t.Fatal("discarded a check due in three seconds")
	}
	*now = now.Add(3 * time.Second)
	c.onScreenOffQuietTimerFired(1, long)
	if c.powerMode != PowerModeScreenOff {
		t.Fatal("missed idle")
	}
}

func TestQuietRestartInheritsActiveProfileWithTimer(t *testing.T) {
	restorePowerAfter(t)
	c := NewController(&fakeBackend{linked: true})
	SetSocketProtector(func(int) int32 { return 0 })
	defer SetSocketProtector(nil)
	c.UpdatePowerMode("screen_off_active:nofree")
	if r := c.Start(StartParams{TunFd: 82, ConfigJSON: validTestConfig}); !r.OK {
		t.Fatal(r.ErrorCode)
	}
	defer c.Stop()
	if c.screenOffQuietTimer == nil || c.powerMode != PowerModeScreenOffActive {
		t.Fatal("no quiet deadline after starting with screen already off")
	}
	c.screenOffQuietTimer.Stop()
	c.onScreenOffQuietTimerFired(c.sessionID, c.screenOffTimerGen)
	if c.powerMode != PowerModeScreenOff || c.forcedFreeOsCount != 0 {
		t.Fatal("running session did not become idle")
	}
}

type retiredInstance struct {
	*gatedSample
	stops   atomic.Int32
	stopped chan struct{}
}

func (r *retiredInstance) Stop() error {
	if r.stops.Add(1) == 1 {
		close(r.stopped)
	}
	return nil
}

func TestSessionFatalReapsBackendWithoutWaitingForTheUI(t *testing.T) {
	c, g := sampleController(t)
	r := &retiredInstance{gatedSample: g, stopped: make(chan struct{})}
	c.instance = r
	c.ReportTunFatal(1, nil)
	c.ReportTunFatal(1, nil)
	select {
	case <-r.stopped:
	case <-time.After(500 * time.Millisecond):
		t.Fatal("fatal instance retained until another UI action")
	}
	if m := c.Metrics(); m.LastErrorCode != ErrTunIoExited || m.StopCount != 0 {
		t.Fatal("background cleanup erased the exit reason or invented a user stop")
	}
	c.Stop()
	if r.stops.Load() != 1 {
		t.Fatalf("backend stopped %d times", r.stops.Load())
	}
}

func TestSessionFatalDuringPowerSample(t *testing.T) {
	restorePowerAfter(t)
	c, g := sampleController(t)
	g.entered, g.release = make(chan struct{}), make(chan struct{})
	reply := make(chan ActionResult, 1)
	go func() { reply <- c.UpdatePowerMode("screen_off_active:nofree") }()
	select {
	case <-g.entered:
	case <-time.After(time.Second):
		t.Fatal("missing power baseline")
	}
	c.ReportTunFatal(1, nil)
	close(g.release)
	r := <-reply
	if r.Running || r.OK || r.TunFd != -1 || r.ErrorCode != ErrTunIoExited || c.screenOffQuietTimer != nil {
		t.Fatalf("power acknowledged a dead session ok=%v running=%v fd=%d", r.OK, r.Running, r.TunFd)
	}
}

func TestQuietBusyLastCloseNearDeadlineUsesShortFollowUp(t *testing.T) {
	c, g, now := quietSession(t)
	*now = now.Add(20 * time.Second)
	g.owner.stats.TxBytes += 50000
	c.onScreenOffQuietTimerFired(1, c.screenOffTimerGen)
	long := c.screenOffTimerGen
	*now = now.Add(57 * time.Second)
	g.owner.stats.TxBytes += 50000
	g.owner.stats.ActiveConnections = 0
	g.owner.stats.ConnectionLifecycle.ActiveTotal = 0
	c.onConnectionClosed(1, 0)
	*now = now.Add(3 * time.Second)
	c.onScreenOffQuietTimerFired(1, long)
	if c.powerMode != PowerModeScreenOffActive || c.screenOffQuietStep != 0 || c.screenOffTimerGen != long+1 || g.calls.Load() != 3 {
		t.Fatal("late last close discarded the earlier deadline or caused a long wait")
	}
	*now = now.Add(20 * time.Second)
	c.onScreenOffQuietTimerFired(1, c.screenOffTimerGen)
	if c.powerMode != PowerModeScreenOff {
		t.Fatal("quiet follow-up failed")
	}
}

func TestQuietOneBaselineDuringConcurrentClosures(t *testing.T) {
	restorePowerAfter(t)
	c, g := sampleController(t)
	g.entered, g.release = make(chan struct{}), make(chan struct{})
	result := make(chan ActionResult, 1)
	go func() { result <- c.UpdatePowerMode("screen_off_active:nofree") }()
	select {
	case <-g.entered:
	case <-time.After(time.Second):
		t.Fatal("missing power baseline")
	}
	var wg sync.WaitGroup
	for range 40 {
		wg.Add(1)
		go func() { defer wg.Done(); c.onConnectionClosed(1, 0) }()
	}
	completed := make(chan struct{})
	go func() { wg.Wait(); close(completed) }()
	select {
	case <-completed:
	case <-time.After(time.Second):
		close(g.release)
		<-completed
		<-result
		t.Fatal("concurrent callbacks queued more scans")
	}
	c.UpdatePowerMode("normal:nofree")
	close(g.release)
	<-result
	if g.calls.Load() != 1 || c.screenOffQuietTimer != nil || c.powerMode != PowerModeNormal {
		t.Fatal("a stale baseline rearmed after wake")
	}
}
