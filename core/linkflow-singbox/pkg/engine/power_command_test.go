package engine

import (
	"runtime/debug"
	"runtime/metrics"
	"testing"
)

func TestPowerCommandSessionBaseline(t *testing.T) {
	// The Go memory limit and GOGC are process-wide. Restore both after the test.
	defer debug.SetMemoryLimit(debug.SetMemoryLimit(-1))
	gc := []metrics.Sample{{Name: "/gc/gogc:percent"}}
	metrics.Read(gc)
	defer debug.SetGCPercent(int(gc[0].Value.Uint64()))
	SetSocketProtector(func(int) int32 { return 0 })
	defer SetSocketProtector(nil)
	ctrl := NewController(&fakeBackend{linked: true})
	start := ctrl.Start(StartParams{TunFd: 33, ConfigJSON: validTestConfig, MemLimitMB: 32})
	if !start.OK {
		t.Fatalf("start failed: %s", start.ErrorCode)
	}
	defer ctrl.Stop()

	for _, tc := range []struct {
		command, mode     string
		base, limit, gogc int
	}{
		// A custom 32 MiB start alone must never imply a 40 MiB default.
		{"power_save:nofree", "power_save", 32, 32, 30},
		{"normal", "normal", 32, 32, 50},
		// User toggles low power off, on, then off in the same session.
		{"power_save:nofree:base=32", "power_save", 32, 32, 30},
		{"normal:base=40", "normal", 40, 40, 50},
		{"power_save:nofree:base=32", "power_save", 32, 32, 30},
		{"normal:base=40", "normal", 40, 40, 50},
		// Same-mode base changes and temporary caps remain independent.
		{"normal:base=48", "normal", 48, 48, 50},
		{"screen_off_active:nofree:base=48", "screen_off_active", 48, 32, 30},
		{"screen_off:nofree", "screen_off", 48, 28, 25},
		{"normal:free", "normal", 48, 48, 50},
		{"normal:base=24", "normal", 24, 24, 50},
		{"power_save:nofree:base=2147483647", "power_save", 2147483647, 32, 30},
		{"normal:base=40", "normal", 40, 40, 50},
	} {
		if r := ctrl.UpdatePowerMode(tc.command); !r.OK || !r.Running || r.SessionID != start.SessionID {
			t.Fatalf("%q interrupted session: %+v", tc.command, r)
		}
		s := ctrl.Status()
		m := ctrl.Metrics()
		metrics.Read(gc)
		if s.PowerMode != tc.mode || s.BaseMemLimitMB != tc.base || s.MemLimitMB != tc.limit || s.EffectiveGoGC != tc.gogc ||
			m.EffectivePowerMode != tc.mode || m.BaseMemLimitMB != tc.base || m.MemLimitMB != tc.limit || m.ForcedFreeOsCount != 0 ||
			debug.SetMemoryLimit(-1) != int64(tc.limit)<<20 || gc[0].Value.Uint64() != uint64(tc.gogc) {
			t.Fatalf("unexpected controller or runtime after %q: status=%+v, runtimeLimit=%d, GOGC=%d, frees=%d",
				tc.command, s, debug.SetMemoryLimit(-1), gc[0].Value.Uint64(), m.ForcedFreeOsCount)
		}
	}

	before := ctrl.Status()
	for _, command := range []string{
		":base=40", ":free:base=40", "invalid:base=48", "normal:base=",
		"normal:base=0", "normal:base=23", "normal:base=-32", "normal:base=+32",
		"normal:base=32.5", "normal:base=1e2", "normal:base=0x20", "normal:base= 32",
		"normal:base=2147483648", "normal:base=99999999999999999999",
		"screen_off:base=32:base=40", "screen_off:base=32:nofree",
	} {
		if r := ctrl.UpdatePowerMode(command); r.OK || r.ErrorCode != ErrPowerModeInvalid {
			t.Fatalf("invalid command %q was not rejected: %+v", command, r)
		}
		metrics.Read(gc)
		if ctrl.Status() != before || debug.SetMemoryLimit(-1) != int64(before.MemLimitMB)<<20 ||
			gc[0].Value.Uint64() != uint64(before.EffectiveGoGC) || ctrl.Metrics().ForcedFreeOsCount != 0 {
			t.Fatalf("invalid command %q changed controller or Go runtime", command)
		}
	}
}
