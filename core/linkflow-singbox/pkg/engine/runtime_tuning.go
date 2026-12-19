package engine

import (
	"runtime/debug"
	"strconv"
	"strings"
	"time"
)

const (
	PowerModeNormal          = "normal"
	PowerModePowerSave       = "power_save"
	PowerModeScreenOffActive = "screen_off_active"
	PowerModeScreenOff       = "screen_off"

	MinSafeMemLimitMB = 24
	DefaultMemLimitMB = 40

	// DefaultFreeOSMemoryCooldown prevents repeated rapid screen on/off toggles
	// from thrashing debug.FreeOSMemory() while still applying SetMemoryLimit/GOGC immediately.
	DefaultFreeOSMemoryCooldown = 60 * time.Second
)

type PowerProfileResult struct {
	Mode                  string
	BaseMemLimitMB        int
	EffectiveLimitMB      int
	EffectiveGoGC         int
	FreeOSMemoryRan       bool
	FreeOSMemoryDebounced bool
	AllowFreeOSMemory     bool
}

func modeTierRank(mode string) int {
	switch mode {
	case PowerModeNormal:
		return 3
	case PowerModePowerSave, PowerModeScreenOffActive:
		return 2
	case PowerModeScreenOff:
		return 1
	default:
		return 0
	}
}

// ApplyPowerProfile preserves backward compatibility for callers passing a mode and base limit.
func ApplyPowerProfile(mode string, requestedBaseLimitMB int) (string, int, bool) {
	res, ok := ApplyPowerProfileTransition(mode, requestedBaseLimitMB, "", true)
	return res.Mode, res.EffectiveLimitMB, ok
}

// ApplyPowerProfileTransition preserves backward compatibility for direct callers without cooldown tracking.
func ApplyPowerProfileTransition(
	rawMode string,
	userBaseLimitMB int,
	previousMode string,
	defaultAllowFreeOS bool,
) (PowerProfileResult, bool) {
	return ApplyPowerProfileTransitionWithBudget(
		rawMode,
		userBaseLimitMB,
		previousMode,
		defaultAllowFreeOS,
		time.Time{},
		time.Now(),
		0,
	)
}

// ApplyPowerProfileTransitionWithBudget separates user baseline limit from runtime effective limit,
// supports A/B ":nofree" mode suffixes to benchmark FreeOSMemory impact on real devices,
// enforces a safe memory floor (24 MiB) to avoid severe GC thrashing, never calls runtime.GC()
// redundantly before debug.FreeOSMemory(), triggers FreeOSMemory only on downward transitions,
// and debounces consecutive FreeOSMemory calls within cooldown to prevent rapid screen-toggle thrashing.
func ApplyPowerProfileTransitionWithBudget(
	rawMode string,
	userBaseLimitMB int,
	previousMode string,
	defaultAllowFreeOS bool,
	lastFreeOsTime time.Time,
	now time.Time,
	cooldown time.Duration,
) (PowerProfileResult, bool) {
	clean, baseText, hasBase := strings.Cut(strings.ToLower(strings.TrimSpace(rawMode)), ":base=")
	allowFree := defaultAllowFreeOS
	if strings.HasSuffix(clean, ":nofree") {
		allowFree = false
		clean = strings.TrimSuffix(clean, ":nofree")
	} else if strings.HasSuffix(clean, ":free") {
		allowFree = true
		clean = strings.TrimSuffix(clean, ":free")
	}
	// An optional final :base=<MiB> replaces the session baseline, not the
	// effective cap. Older commands, including :nofree, retain custom limits.
	if hasBase {
		// LF_Start takes a signed int32. Parse unsigned decimal with 31 bits
		// to enforce the same positive range and reject signs or extra suffixes.
		base, err := strconv.ParseUint(baseText, 10, 31)
		if clean == "" || err != nil || base < MinSafeMemLimitMB {
			return PowerProfileResult{}, false
		}
		userBaseLimitMB = int(base)
	}
	if clean == "" {
		clean = PowerModeNormal
	}

	baseMB := userBaseLimitMB
	if baseMB <= 0 {
		baseMB = DefaultMemLimitMB
	}
	if baseMB < MinSafeMemLimitMB {
		baseMB = MinSafeMemLimitMB
	}

	effectiveMB := baseMB
	var gcPercent int
	switch clean {
	case PowerModeNormal:
		gcPercent = 50
	case PowerModePowerSave, PowerModeScreenOffActive:
		gcPercent = 30
		if effectiveMB > 32 {
			effectiveMB = 32
		}
	case PowerModeScreenOff:
		gcPercent = 25
		if effectiveMB > 28 {
			effectiveMB = 28
		}
	default:
		return PowerProfileResult{
			Mode:              clean,
			BaseMemLimitMB:    baseMB,
			EffectiveLimitMB:  effectiveMB,
			EffectiveGoGC:     50,
			FreeOSMemoryRan:   false,
			AllowFreeOSMemory: allowFree,
		}, false
	}

	if effectiveMB < MinSafeMemLimitMB {
		effectiveMB = MinSafeMemLimitMB
	}

	debug.SetMemoryLimit(int64(effectiveMB) * 1024 * 1024)
	debug.SetGCPercent(gcPercent)

	prevClean := strings.ToLower(strings.TrimSpace(previousMode))
	downwardTransition := modeTierRank(clean) < modeTierRank(prevClean) || (prevClean == "" && clean != PowerModeNormal)
	ranFree := false
	debounced := false
	if allowFree && downwardTransition && clean != PowerModeNormal {
		if cooldown > 0 && !lastFreeOsTime.IsZero() && now.Sub(lastFreeOsTime) < cooldown {
			debounced = true
		} else {
			debug.FreeOSMemory()
			ranFree = true
		}
	}

	return PowerProfileResult{
		Mode:                  clean,
		BaseMemLimitMB:        baseMB,
		EffectiveLimitMB:      effectiveMB,
		EffectiveGoGC:         gcPercent,
		FreeOSMemoryRan:       ranFree,
		FreeOSMemoryDebounced: debounced,
		AllowFreeOSMemory:     allowFree,
	}, true
}
