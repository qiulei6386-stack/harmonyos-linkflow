package engine

import (
	"runtime/debug"
	"testing"
	"time"
)

// Feed the same callback sequence as the extension without opening a socket.
func TestSparseHandoverDoesNotCarryOldInterface(t *testing.T) {
	b := &fakeBackend{}
	c := NewController(b)
	c.instance = &fakeInstance{owner: b}
	c.running = true
	send := func(event string, id int) {
		t.Helper()
		if r := c.NotifyNetworkChange(event, id, true); !r.OK {
			t.Fatal(r)
		}
	}
	send("WIFI|wlan0|r1#d1", 101)
	send("CELLULAR||#", 102)
	if len(b.netUpdates) != 2 || b.netUpdates[1].IfaceName != "" {
		t.Fatalf("carried old interface: %+v", b.netUpdates)
	}
	// The first metadata enrichment stays in ArkTS. A genuine DNS change
	// later supplies the interface for the first time to the native layer.
	send("CELLULAR|rmnet0|r2#d3", 102)
	if len(b.netUpdates) != 3 || !b.netUpdates[2].SoftResetOnly {
		t.Fatalf("unexpected hard reset: %+v", b.netUpdates)
	}
	send("CELLULAR||r2#d4", 102)
	if len(b.netUpdates) != 4 || b.netUpdates[3].IfaceName != "rmnet0" || !b.netUpdates[3].SoftResetOnly {
		t.Fatal("lost interface on same network")
	}
	send("WIFI||#", 102)
	if len(b.netUpdates) != 5 || b.netUpdates[4].IfaceName != "" || b.netUpdates[4].SoftResetOnly {
		t.Fatal("old bearer contaminated a new bearer")
	}
}

func TestSparseHandoverLearnsWithoutDroppingStreams(t *testing.T) {
	b := &fakeBackend{}
	c := NewController(b)
	c.instance = &fakeInstance{owner: b}
	c.running = true
	c.NotifyNetworkChange("UNKNOWN||#", 101, true)
	c.NotifyNetworkChange("WIFI|wlan0|r1#d2", 101, true)
	if len(b.netUpdates) != 2 || !b.netUpdates[1].SoftResetOnly {
		t.Fatalf("first known bearer became a second hard reset: %+v", b.netUpdates)
	}
	c.NotifyNetworkChange("CELLULAR||#", 102, true)
	// ArkTS saw an intervening, initial rmnet0 without forwarding a duplicate.
	c.NotifyNetworkChange("CELLULAR|rmnet1|r2#d2|physical", 102, true)
	c.NotifyNetworkChange("CELLULAR|rmnet1|r2#d2|physical", 102, true)
	if len(b.netUpdates) != 4 || b.netUpdates[3].SoftResetOnly || b.netUpdates[3].IfaceName != "rmnet1" {
		t.Fatalf("missed or repeated confirmed physical change: %+v", b.netUpdates)
	}
	c.NotifyNetworkChange("WIFI||#", 103, true)
	c.NotifyNetworkChange("WIFI|wlan0|#", 103, true)
	c.NotifyNetworkChange("WIFI|wlan1|#", 103, true)
	if len(b.netUpdates) != 6 || b.netUpdates[5].IfaceName != "wlan1" || b.netUpdates[5].SoftResetOnly {
		t.Fatalf("failed to learn the initial interface: %+v", b.netUpdates)
	}
}

func TestScreenOffTrickleUsesActualWindow(t *testing.T) {
	oldGC := debug.SetGCPercent(100)
	defer debug.SetGCPercent(oldGC)
	defer debug.SetMemoryLimit(debug.SetMemoryLimit(-1))
	for _, test := range []struct {
		name    string
		elapsed time.Duration
		bytes   uint64
		active  bool
	}{
		{"quiet", 300 * time.Second, 3600, false},
		{"below", 300 * time.Second, 9599, false},
		{"boundary", 300 * time.Second, 9600, true},
		{"audio", 300 * time.Second, 300 * 1024, true},
		{"short", 8 * time.Second, 2048, true},
		{"rewind", -time.Second, 2047, false},
		{"deferred", time.Hour, 12 * 3600, false},
		{"maximum", 48 * time.Hour, 32 * 86400, true},
	} {
		t.Run(test.name, func(t *testing.T) {
			b := &fakeBackend{}
			c := NewController(b)
			c.instance = &fakeInstance{owner: b}
			c.running = true
			c.sessionID = 1
			now := time.Unix(1700000000, 0)
			c.nowFn = func() time.Time { return now }
			if r := c.UpdatePowerMode("screen_off_active:nofree"); !r.OK {
				t.Fatal(r)
			}
			defer func() { c.mu.Lock(); c.cancelScreenOffQuietTimerLocked(); c.mu.Unlock() }()
			c.screenOffQuietTimer.Stop()
			gen := c.screenOffTimerGen
			b.stats.RxBytes = test.bytes
			now = now.Add(test.elapsed)
			c.onScreenOffQuietTimerFired(1, gen)
			if (c.powerMode == PowerModeScreenOffActive) != test.active || (c.screenOffQuietTimer != nil) != test.active {
				t.Fatalf("mode=%s, timer active=%t", c.powerMode, c.screenOffQuietTimer != nil)
			}
			if !c.running || c.instance == nil {
				t.Fatal("power mode change stopped the tunnel")
			}
		})
	}
}
