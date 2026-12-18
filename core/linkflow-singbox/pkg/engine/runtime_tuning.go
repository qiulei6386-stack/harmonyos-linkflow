package engine

import (
	"runtime"
	"runtime/debug"
	"strings"
)

const (
	PowerModeNormal    = "normal"
	PowerModePowerSave = "power_save"
	PowerModeScreenOff = "screen_off"
)

func ApplyPowerProfile(mode string, requestedLimitMB int) (string, int, bool) {
	normalized := strings.ToLower(strings.TrimSpace(mode))
	if normalized == "" {
		normalized = PowerModeNormal
	}

	limitMB := requestedLimitMB
	if limitMB <= 0 {
		limitMB = 40
	}

	var gcPercent int
	switch normalized {
	case PowerModeNormal:
		gcPercent = 50
	case PowerModePowerSave:
		gcPercent = 30
		if limitMB > 32 {
			limitMB = 32
		}
	case PowerModeScreenOff:
		gcPercent = 25
		if limitMB > 28 {
			limitMB = 28
		}
	default:
		return normalized, limitMB, false
	}

	debug.SetMemoryLimit(int64(limitMB) * 1024 * 1024)
	debug.SetGCPercent(gcPercent)
	if normalized != PowerModeNormal {
		runtime.GC()
		debug.FreeOSMemory()
	}
	return normalized, limitMB, true
}
