package engine

import (
	"fmt"
	"runtime"
	"runtime/debug"
	"strings"
	"sync"
	"time"
)

type Backend interface {
	IsLinked() bool
	Start(params StartParams) (Instance, error)
}

type Instance interface {
	Stop() error
	ApplyNetworkUpdate(update NetworkUpdate) (routerReset bool, ifaceReset bool, err error)
	Stats() RuntimeTrafficStats
}

type Controller struct {
	opMu                sync.Mutex
	mu                  sync.Mutex
	backend             Backend
	instance            Instance
	running             bool
	tunChannelAlive     bool
	sessionID           uint64
	tunFd               int
	activeNetwork       string
	activeNetID         int
	activeInterface     string
	activeRouteDnsSig   string
	networkAvailable    bool
	powerMode           string
	baseMemLimitMB       int
	memLimitMB           int
	effectiveGoGC        int
	forcedFreeOsCount    uint64
	freeOsDebouncedCount uint64
	freeOsCooldown       time.Duration
	lastFreeOsTime       time.Time
	nowFn                func() time.Time
	screenOffQuietWindow time.Duration
	screenOffMaxDelay    time.Duration
	screenOffAllowFree   bool
	screenOffQuietStep   int
	screenOffBaseBytes   uint64
	screenOffSampleAt    time.Time
	screenOffTimerGen    uint64
	screenOffQuietTimer  *time.Timer
	startedAtUnixMs      int64
	startCount           uint64
	startFailureCount    uint64
	stopCount            uint64
	rawNetworkEvents     uint64
	networkSwitches      uint64
	coreResetCount       uint64
	routerResetCount     uint64
	interfaceResetCount  uint64
	lastErrorCode        string
	lastErrorMessage     string
}

const (
	DefaultScreenOffQuietWindow   = 20 * time.Second
	DefaultScreenOffMaxQuietDelay = 300 * time.Second
	ScreenOffSignificantBytes     = 2048
)

var defaultController = NewController(newPlatformBackend())

func DefaultController() *Controller {
	return defaultController
}

func NewController(backend Backend) *Controller {
	SetNetworkAvailable(true)
	return &Controller{
		backend:              backend,
		tunFd:                -1,
		activeNetwork:        "UNKNOWN",
		networkAvailable:     true,
		powerMode:            PowerModeNormal,
		baseMemLimitMB:       DefaultMemLimitMB,
		memLimitMB:           DefaultMemLimitMB,
		effectiveGoGC:        50,
		freeOsCooldown:       DefaultFreeOSMemoryCooldown,
		screenOffQuietWindow: DefaultScreenOffQuietWindow,
		screenOffMaxDelay:    DefaultScreenOffMaxQuietDelay,
		screenOffAllowFree:   true,
		nowFn:                time.Now,
	}
}

func parseNetworkPayload(rawNetType string) (bearer string, ifaceName string, routeDnsSig string, physicalChange bool) {
	parts := strings.Split(strings.TrimSpace(rawNetType), "|")
	if len(parts) > 0 {
		bearer = strings.ToUpper(strings.TrimSpace(parts[0]))
	}
	if bearer == "" {
		bearer = "UNKNOWN"
	}
	if len(parts) > 1 {
		ifaceName = strings.TrimSpace(parts[1])
	}
	if len(parts) > 2 {
		routeDnsSig = strings.TrimSpace(parts[2])
	}
	// The optional fourth field distinguishes a confirmed identity change
	// from the first complete metadata received for the same network.
	return bearer, ifaceName, routeDnsSig, len(parts) == 4 && parts[3] == "physical"
}

func (c *Controller) CheckConfig(configJSON string) ConfigValidationReport {
	return ValidateSingBoxConfig(configJSON)
}

func (c *Controller) Start(params StartParams) ActionResult {
	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	defer c.mu.Unlock()

	if c.running {
		return ActionResult{
			OK:           false,
			Running:      true,
			SessionID:    c.sessionID,
			TunFd:        c.tunFd,
			ErrorCode:    ErrAlreadyRunning,
			ErrorMessage: "Core session already running; stop existing session first.",
		}
	}
	// If a previous session suffered a fatal TUN exit (running=false, instance!=nil),
	// release the defunct instance cleanly before starting a fresh session.
	if c.instance != nil {
		staleInst := c.instance
		c.instance = nil
		c.tunChannelAlive = false
		c.tunFd = -1
		c.mu.Unlock()
		_ = staleInst.Stop()
		c.mu.Lock()
	}

	if params.TunFd < 0 {
		c.startFailureCount++
		c.lastErrorCode = ErrInvalidTunFd
		c.lastErrorMessage = fmt.Sprintf("Invalid TUN fd=%d; refuse to start core without real OS TUN descriptor.", params.TunFd)
		return ActionResult{
			OK:           false,
			Running:      false,
			SessionID:    c.sessionID,
			TunFd:        -1,
			ErrorCode:    c.lastErrorCode,
			ErrorMessage: c.lastErrorMessage,
		}
	}

	valReport := ValidateSingBoxConfig(params.ConfigJSON)
	if !valReport.Valid {
		c.startFailureCount++
		c.lastErrorCode = ErrConfigInvalid
		c.lastErrorMessage = RedactText(strings.Join(valReport.Errors, "; "))
		return ActionResult{
			OK:           false,
			Running:      false,
			SessionID:    c.sessionID,
			TunFd:        -1,
			ErrorCode:    c.lastErrorCode,
			ErrorMessage: c.lastErrorMessage,
		}
	}

	if c.backend == nil || !c.backend.IsLinked() {
		c.startFailureCount++
		c.lastErrorCode = ErrCoreNotLinked
		c.lastErrorMessage = "libsingbox core is not linked with upstream sing-box (-tags singbox build with ohos-go required). Refusing to fake CONNECTED."
		return ActionResult{
			OK:           false,
			Running:      false,
			SessionID:    c.sessionID,
			TunFd:        -1,
			ErrorCode:    c.lastErrorCode,
			ErrorMessage: c.lastErrorMessage,
		}
	}

	if params.MemLimitMB > 0 {
		c.baseMemLimitMB = params.MemLimitMB
	} else {
		params.MemLimitMB = c.baseMemLimitMB
	}
	prof, _ := ApplyPowerProfileTransition(c.powerMode, c.baseMemLimitMB, "", true)
	c.baseMemLimitMB = prof.BaseMemLimitMB
	c.memLimitMB = prof.EffectiveLimitMB
	c.effectiveGoGC = prof.EffectiveGoGC
	if prof.FreeOSMemoryRan {
		c.forcedFreeOsCount++
	}
	params.MemLimitMB = prof.EffectiveLimitMB
	nextSessionID := c.sessionID + 1
	if params.InitialBearer == "" {
		params.InitialBearer = c.activeNetwork
	}
	if params.InitialIface == "" {
		params.InitialIface = c.activeInterface
	}
	params.OnTunFatal = func(fatalErr error) {
		c.ReportTunFatal(nextSessionID, fatalErr)
	}
	params.OnConnectionClosed = func(activeTotal int64) {
		c.onConnectionClosed(nextSessionID, activeTotal)
	}
	SetNetworkAvailable(c.networkAvailable)

	inst, err := c.backend.Start(params)
	if err != nil {
		c.startFailureCount++
		c.lastErrorCode = ErrStartFailed
		c.lastErrorMessage = RedactText(err.Error())
		return ActionResult{
			OK:           false,
			Running:      false,
			SessionID:    c.sessionID,
			TunFd:        -1,
			ErrorCode:    c.lastErrorCode,
			ErrorMessage: c.lastErrorMessage,
		}
	}
	if inst == nil {
		c.startFailureCount++
		c.lastErrorCode = ErrStartFailed
		c.lastErrorMessage = "backend returned nil instance without error"
		return ActionResult{
			OK:           false,
			Running:      false,
			SessionID:    c.sessionID,
			TunFd:        -1,
			ErrorCode:    c.lastErrorCode,
			ErrorMessage: c.lastErrorMessage,
		}
	}

	c.sessionID = nextSessionID
	c.instance = inst
	c.running = true
	c.tunChannelAlive = true
	c.tunFd = params.TunFd
	c.memLimitMB = prof.EffectiveLimitMB
	c.startedAtUnixMs = time.Now().UnixMilli()
	c.startCount++
	c.lastErrorCode = ErrNone
	c.lastErrorMessage = ""

	return ActionResult{
		OK:        true,
		Running:   true,
		SessionID: c.sessionID,
		TunFd:     c.tunFd,
		Detail:    fmt.Sprintf("sing-box %s started with tunFd=%d", UpstreamTag, c.tunFd),
	}
}

// ReportTunFatal transitions the matching active session out of running state if
// the TUN packet reader/writer goroutine terminates unexpectedly while not stopping.
func (c *Controller) ReportTunFatal(sessionID uint64, err error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.running || c.sessionID != sessionID {
		return
	}
	c.cancelScreenOffQuietTimerLocked()
	c.tunChannelAlive = false
	c.running = false
	c.lastErrorCode = ErrTunIoExited
	if err != nil {
		c.lastErrorMessage = RedactText(fmt.Sprintf("TUN packet channel exited unexpectedly: %v", err))
	} else {
		c.lastErrorMessage = "TUN packet channel exited unexpectedly (EOF)"
	}
}

func (c *Controller) Stop() ActionResult {
	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	c.cancelScreenOffQuietTimerLocked()
	inst := c.instance
	prevSession := c.sessionID
	c.instance = nil
	c.running = false
	c.tunChannelAlive = false
	c.tunFd = -1
	c.startedAtUnixMs = 0
	c.stopCount++
	c.mu.Unlock()

	if inst == nil {
		return ActionResult{
			OK:        true,
			Running:   false,
			SessionID: prevSession,
			TunFd:     -1,
			Detail:    "Core already stopped (idempotent).",
		}
	}

	err := inst.Stop()
	debug.FreeOSMemory()
	if err != nil {
		msg := RedactText(err.Error())
		c.mu.Lock()
		c.lastErrorCode = ErrStopFailed
		c.lastErrorMessage = msg
		c.mu.Unlock()
		return ActionResult{
			OK:           false,
			Running:      false,
			SessionID:    prevSession,
			TunFd:        -1,
			ErrorCode:    ErrStopFailed,
			ErrorMessage: msg,
		}
	}

	c.mu.Lock()
	c.lastErrorCode = ErrNone
	c.lastErrorMessage = ""
	c.mu.Unlock()

	return ActionResult{
		OK:        true,
		Running:   false,
		SessionID: prevSession,
		TunFd:     -1,
		Detail:    "sing-box stopped cleanly and OS memory reclaimed.",
	}
}

func (c *Controller) NotifyNetworkChange(netType string, netID int, available bool) ActionResult {
	bearer, ifaceName, routeDnsSig, physicalChange := parseNetworkPayload(netType)

	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	c.rawNetworkEvents++
	inst := c.instance
	running := c.running
	sessionID := c.sessionID
	tunFd := c.tunFd

	// Explicit soft outbound/DNS recovery (Level 1) preserves active healthy connections where possible.
	if bearer == "RESET" {
		c.mu.Unlock()
		var routerReset, ifaceReset bool
		if inst != nil && running {
			var err error
			routerReset, ifaceReset, err = inst.ApplyNetworkUpdate(NetworkUpdate{
				Bearer:        bearer,
				IfaceName:     c.activeInterface,
				RouteDnsSig:   c.activeRouteDnsSig,
				NetID:         netID,
				Available:     true,
				SoftResetOnly: true,
				ForceReset:    true,
			})
			if err != nil {
				return ActionResult{
					OK:           false,
					Running:      running,
					SessionID:    sessionID,
					TunFd:        tunFd,
					ErrorCode:    ErrStartFailed,
					ErrorMessage: RedactText(err.Error()),
				}
			}
			c.mu.Lock()
			if routerReset {
				c.routerResetCount++
			}
			if ifaceReset {
				c.interfaceResetCount++
			}
			if routerReset || ifaceReset {
				c.coreResetCount++
			}
			c.mu.Unlock()
		}
		return ActionResult{
			OK:        true,
			Running:   running,
			SessionID: sessionID,
			TunFd:     tunFd,
			Detail:    fmt.Sprintf("Soft network reset executed: netId=%d routerReset=%v ifaceReset=%v", netID, routerReset, ifaceReset),
		}
	}

	// Ignore stale netLost for a previous physical netId after already switching to a newer netId.
	if !available && bearer == "LOST" && c.networkAvailable && c.activeNetID > 0 && netID > 0 && netID != c.activeNetID {
		activeID := c.activeNetID
		c.mu.Unlock()
		return ActionResult{
			OK:        true,
			Running:   running,
			SessionID: sessionID,
			TunFd:     tunFd,
			Detail:    fmt.Sprintf("Ignored stale netLost(lost=%d, active=%d)", netID, activeID),
		}
	}

	// Offline transition: pause invalid dials immediately and deduplicate repeated offline callbacks.
	if !available {
		if !c.networkAvailable {
			c.mu.Unlock()
			return ActionResult{
				OK:        true,
				Running:   running,
				SessionID: sessionID,
				TunFd:     tunFd,
				Detail:    "Ignored duplicate offline network event",
			}
		}
		c.networkAvailable = false
		c.activeNetwork = bearer
		c.activeNetID = 0
		c.activeInterface = ""
		c.activeRouteDnsSig = ""
		c.networkSwitches++
		SetNetworkAvailable(false)
		c.mu.Unlock()

		var routerReset, ifaceReset bool
		if inst != nil && running {
			var err error
			routerReset, ifaceReset, err = inst.ApplyNetworkUpdate(NetworkUpdate{
				Bearer:        bearer,
				NetID:         netID,
				Available:     false,
				SoftResetOnly: false,
			})
			if err != nil {
				return ActionResult{
					OK:           false,
					Running:      running,
					SessionID:    sessionID,
					TunFd:        tunFd,
					ErrorCode:    ErrStartFailed,
					ErrorMessage: RedactText(err.Error()),
				}
			}
			c.mu.Lock()
			if routerReset {
				c.routerResetCount++
			}
			if ifaceReset {
				c.interfaceResetCount++
			}
			if routerReset || ifaceReset {
				c.coreResetCount++
			}
			c.mu.Unlock()
		}
		return ActionResult{
			OK:        true,
			Running:   running,
			SessionID: sessionID,
			TunFd:     tunFd,
			Detail:    fmt.Sprintf("Offline transition applied: bearer=%s netId=%d routerReset=%v ifaceReset=%v", bearer, netID, routerReset, ifaceReset),
		}
	}

	// Online transition or update: distinguish identical duplicate, soft DNS/route change, and hard physical switch.
	sameNetwork := c.networkAvailable && c.activeNetID == netID
	if sameNetwork && bearer == "UNKNOWN" {
		bearer = c.activeNetwork
	}
	// ArkTS absorbs initial metadata enrichment. A *later* change can be
	// the first time the core sees a name. Replayed identical events stay cheap.
	bearerChanged := bearer != c.activeNetwork && (c.activeNetwork != "UNKNOWN" || physicalChange)
	ifaceChanged := ifaceName != "" && ifaceName != c.activeInterface && (c.activeInterface != "" || physicalChange)
	physChanged := !sameNetwork || bearerChanged || ifaceChanged
	effectiveIface := ifaceName
	if effectiveIface == "" && !physChanged {
		effectiveIface = c.activeInterface
	}

	dnsRouteChanged := !physChanged && routeDnsSig != "" && c.activeRouteDnsSig != routeDnsSig

	if !physChanged && !dnsRouteChanged {
		c.activeNetwork = bearer
		c.activeInterface = effectiveIface
		c.mu.Unlock()
		return ActionResult{
			OK:        true,
			Running:   running,
			SessionID: sessionID,
			TunFd:     tunFd,
			Detail:    fmt.Sprintf("Coalesced unchanged network event: bearer=%s netId=%d", bearer, netID),
		}
	}

	c.networkAvailable = true
	c.activeNetwork = bearer
	c.activeNetID = netID
	c.activeInterface = effectiveIface
	if routeDnsSig != "" || physChanged {
		c.activeRouteDnsSig = routeDnsSig
	}
	if physChanged {
		c.networkSwitches++
	}
	SetNetworkAvailable(true)
	c.mu.Unlock()

	update := NetworkUpdate{
		Bearer:        bearer,
		IfaceName:     effectiveIface,
		RouteDnsSig:   routeDnsSig,
		NetID:         netID,
		Available:     true,
		SoftResetOnly: dnsRouteChanged && !physChanged,
	}

	var routerReset, ifaceReset bool
	if inst != nil && running {
		var err error
		routerReset, ifaceReset, err = inst.ApplyNetworkUpdate(update)
		if err != nil {
			return ActionResult{
				OK:           false,
				Running:      running,
				SessionID:    sessionID,
				TunFd:        tunFd,
				ErrorCode:    ErrStartFailed,
				ErrorMessage: RedactText(err.Error()),
			}
		}
		c.mu.Lock()
		if routerReset {
			c.routerResetCount++
		}
		if ifaceReset {
			c.interfaceResetCount++
		}
		if routerReset || ifaceReset {
			c.coreResetCount++
		}
		c.mu.Unlock()
	}

	return ActionResult{
		OK:        true,
		Running:   running,
		SessionID: sessionID,
		TunFd:     tunFd,
		Detail: fmt.Sprintf(
			"Network event applied: bearer=%s iface=%s netId=%d softOnly=%v routerReset=%v ifaceReset=%v",
			bearer, effectiveIface, netID, update.SoftResetOnly, routerReset, ifaceReset,
		),
	}
}

func (c *Controller) powerNowLocked() time.Time {
	if c.nowFn != nil {
		return c.nowFn()
	}
	return time.Now()
}

func (c *Controller) UpdatePowerMode(mode string) ActionResult {
	c.mu.Lock()
	now := c.powerNowLocked()
	prof, ok := ApplyPowerProfileTransitionWithBudget(
		mode,
		c.baseMemLimitMB,
		c.powerMode,
		true,
		c.lastFreeOsTime,
		now,
		c.freeOsCooldown,
	)
	if !ok {
		res := ActionResult{
			OK:           false,
			Running:      c.running,
			SessionID:    c.sessionID,
			TunFd:        c.tunFd,
			ErrorCode:    ErrPowerModeInvalid,
			ErrorMessage: fmt.Sprintf("Invalid power command %q (normal, power_save, screen_off_active or screen_off; optional :nofree/:free then :base=24..2147483647 MiB)", mode),
		}
		c.mu.Unlock()
		return res
	}
	c.powerMode = prof.Mode
	c.baseMemLimitMB = prof.BaseMemLimitMB
	c.memLimitMB = prof.EffectiveLimitMB
	c.effectiveGoGC = prof.EffectiveGoGC
	c.screenOffAllowFree = prof.AllowFreeOSMemory
	if prof.FreeOSMemoryRan {
		c.forcedFreeOsCount++
		c.lastFreeOsTime = now
	} else if prof.FreeOSMemoryDebounced {
		c.freeOsDebouncedCount++
	}

	needArmQuiet := prof.Mode == PowerModeScreenOffActive && c.running && c.instance != nil
	inst := c.instance
	sessID := c.sessionID
	if !needArmQuiet {
		c.cancelScreenOffQuietTimerLocked()
	}
	res := ActionResult{
		OK:        true,
		Running:   c.running,
		SessionID: c.sessionID,
		TunFd:     c.tunFd,
		Detail: fmt.Sprintf(
			"Applied power profile %s (base=%dMiB, effective=%dMiB, gogc=%d, freeOsRan=%v, debounced=%v)",
			prof.Mode, prof.BaseMemLimitMB, prof.EffectiveLimitMB, prof.EffectiveGoGC, prof.FreeOSMemoryRan, prof.FreeOSMemoryDebounced,
		),
	}
	c.mu.Unlock()

	if needArmQuiet {
		c.armScreenOffQuietCheck(sessID, inst, true)
	}
	return res
}

func (c *Controller) cancelScreenOffQuietTimerLocked() {
	c.screenOffTimerGen++
	c.screenOffQuietStep = 0
	c.screenOffSampleAt = time.Time{}
	if c.screenOffQuietTimer != nil {
		c.screenOffQuietTimer.Stop()
		c.screenOffQuietTimer = nil
	}
}

func (c *Controller) computeScreenOffQuietDelayLocked(step int) time.Duration {
	base := c.screenOffQuietWindow
	if base <= 0 {
		base = DefaultScreenOffQuietWindow
	}
	maxDelay := c.screenOffMaxDelay
	if maxDelay < base {
		maxDelay = base
	}
	mult := time.Duration(1)
	switch {
	case step <= 0:
		mult = 1
	case step == 1:
		mult = 3
	case step == 2:
		mult = 9
	default:
		return maxDelay
	}
	d := base * mult
	if d > maxDelay {
		d = maxDelay
	}
	return d
}

func (c *Controller) armScreenOffQuietCheck(sessionID uint64, inst Instance, resetBackoff bool) {
	if inst == nil {
		return
	}
	st := inst.Stats()
	baseBytes := st.RxBytes + st.TxBytes

	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.running || c.sessionID != sessionID || c.powerMode != PowerModeScreenOffActive || c.instance != inst {
		return
	}
	if resetBackoff {
		c.screenOffQuietStep = 0
	}
	delay := c.computeScreenOffQuietDelayLocked(c.screenOffQuietStep)
	c.screenOffBaseBytes = baseBytes
	c.screenOffSampleAt = c.powerNowLocked()
	c.screenOffTimerGen++
	gen := c.screenOffTimerGen
	if c.screenOffQuietTimer != nil {
		c.screenOffQuietTimer.Stop()
	}
	c.screenOffQuietTimer = time.AfterFunc(delay, func() {
		c.onScreenOffQuietTimerFired(sessionID, gen)
	})
}

func (c *Controller) onConnectionClosed(sessionID uint64, activeTotal int64) {
	if activeTotal > 0 {
		return
	}
	c.mu.Lock()
	shouldReArm := c.running && c.sessionID == sessionID && c.powerMode == PowerModeScreenOffActive && c.instance != nil
	inst := c.instance
	c.mu.Unlock()
	if shouldReArm {
		// All tracked connections finished while screen is off: schedule a single prompt quiet check
		// so sustained transfers drop cleanly to screen_off without waiting for the 5-minute ceiling.
		c.armScreenOffQuietCheck(sessionID, inst, true)
	}
}

// Match PowerPolicyEngine: keep the short-window 2 KiB floor and allow
// 32 bytes/s of protocol chatter in longer or OS-deferred sample windows.
func screenOffActivityThreshold(elapsed time.Duration) uint64 {
	ms := min(max(elapsed.Milliseconds(), 0), int64(86400000))
	return max(ScreenOffSignificantBytes, uint64((32*ms+999)/1000))
}

func (c *Controller) onScreenOffQuietTimerFired(sessionID uint64, timerGen uint64) {
	c.mu.Lock()
	if !c.running || c.sessionID != sessionID || c.screenOffTimerGen != timerGen || c.powerMode != PowerModeScreenOffActive || c.instance == nil {
		c.mu.Unlock()
		return
	}
	inst := c.instance
	prevBytes := c.screenOffBaseBytes
	c.mu.Unlock()

	st := inst.Stats()
	curBytes := st.RxBytes + st.TxBytes
	var delta uint64
	if curBytes >= prevBytes {
		delta = curBytes - prevBytes
	}

	c.mu.Lock()
	if !c.running || c.sessionID != sessionID || c.screenOffTimerGen != timerGen || c.powerMode != PowerModeScreenOffActive || c.instance != inst {
		c.mu.Unlock()
		return
	}

	now := c.powerNowLocked()
	if delta < screenOffActivityThreshold(now.Sub(c.screenOffSampleAt)) {
		// A quiet window changes only the runtime profile, never the tunnel.
		targetMode := PowerModeScreenOff
		if !c.screenOffAllowFree {
			targetMode = PowerModeScreenOff + ":nofree"
		}
		prof, ok := ApplyPowerProfileTransitionWithBudget(
			targetMode,
			c.baseMemLimitMB,
			c.powerMode,
			c.screenOffAllowFree,
			c.lastFreeOsTime,
			now,
			c.freeOsCooldown,
		)
		c.cancelScreenOffQuietTimerLocked()
		if ok {
			c.powerMode = prof.Mode
			c.baseMemLimitMB = prof.BaseMemLimitMB
			c.memLimitMB = prof.EffectiveLimitMB
			c.effectiveGoGC = prof.EffectiveGoGC
			if prof.FreeOSMemoryRan {
				c.forcedFreeOsCount++
				c.lastFreeOsTime = now
			} else if prof.FreeOSMemoryDebounced {
				c.freeOsDebouncedCount++
			}
		}
		c.mu.Unlock()
		return
	}

	// Genuine transfer is still ongoing: back off exponentially up to screenOffMaxDelay (5 min)
	// so we never wake at high frequency, while still catching eventual traffic stop.
	c.screenOffQuietStep++
	delay := c.computeScreenOffQuietDelayLocked(c.screenOffQuietStep)
	c.screenOffBaseBytes = curBytes
	c.screenOffSampleAt = now
	c.screenOffTimerGen++
	nextGen := c.screenOffTimerGen
	c.screenOffQuietTimer = time.AfterFunc(delay, func() {
		c.onScreenOffQuietTimerFired(sessionID, nextGen)
	})
	c.mu.Unlock()
}

func (c *Controller) Status() StatusSnapshot {
	c.mu.Lock()
	defer c.mu.Unlock()

	linked := c.backend != nil && c.backend.IsLinked()
	return StatusSnapshot{
		Version:          VersionBanner(),
		ToolchainPatchID: ToolchainPatchID,
		UpstreamSingBox:  UpstreamTag,
		CoreLinked:       linked,
		Running:          c.running,
		TunChannelAlive:  c.tunChannelAlive,
		SessionID:        c.sessionID,
		TunFd:            c.tunFd,
		ActiveNetwork:    c.activeNetwork,
		ActiveNetID:      c.activeNetID,
		ActiveInterface:  c.activeInterface,
		NetworkAvailable: c.networkAvailable,
		PowerMode:        c.powerMode,
		BaseMemLimitMB:   c.baseMemLimitMB,
		MemLimitMB:       c.memLimitMB,
		EffectiveGoGC:    c.effectiveGoGC,
		StartedAtUnixMs:  c.startedAtUnixMs,
		LastErrorCode:    c.lastErrorCode,
		LastErrorMessage: c.lastErrorMessage,
	}
}

func (c *Controller) Metrics() MetricsSnapshot {
	var memStats runtime.MemStats
	runtime.ReadMemStats(&memStats)
	protOk, protFail := ProtectorStats()
	offlineAborts := ProtectorOfflineAborts()

	c.mu.Lock()
	inst := c.instance
	sessionID := c.sessionID
	running := c.running
	tunAlive := c.tunChannelAlive
	startedAt := c.startedAtUnixMs
	startCount := c.startCount
	startFailureCount := c.startFailureCount
	stopCount := c.stopCount
	rawNetworkEvents := c.rawNetworkEvents
	networkSwitches := c.networkSwitches
	coreResetCount := c.coreResetCount
	routerResetCount := c.routerResetCount
	interfaceResetCount := c.interfaceResetCount
	powerMode := c.powerMode
	baseMemLimitMB := c.baseMemLimitMB
	memLimitMB := c.memLimitMB
	effectiveGoGC := c.effectiveGoGC
	forcedFreeOsCount := c.forcedFreeOsCount
	freeOsDebouncedCount := c.freeOsDebouncedCount
	lastErrCode := c.lastErrorCode
	c.mu.Unlock()

	var traffic RuntimeTrafficStats
	if inst != nil {
		traffic = inst.Stats()
		if !traffic.TunChannelAlive && running {
			// If backend explicitly tracks liveness and reports dead, keep Metrics truthful.
			if traffic.TunInterface == "linkflow-fd" {
				tunAlive = false
			}
		}
	}

	var uptimeMs int64
	if running && startedAt > 0 {
		uptimeMs = time.Now().UnixMilli() - startedAt
		if uptimeMs < 0 {
			uptimeMs = 0
		}
	}

	fdBreakdown := CollectFdBreakdown()

	return MetricsSnapshot{
		SessionID:               sessionID,
		ToolchainPatchID:        ToolchainPatchID,
		Running:                 running,
		TunChannelAlive:         tunAlive,
		UptimeMs:                uptimeMs,
		TunInterface:            traffic.TunInterface,
		TunRxBytes:              traffic.RxBytes,
		TunTxBytes:              traffic.TxBytes,
		TunRxPackets:            traffic.RxPackets,
		TunTxPackets:            traffic.TxPackets,
		TunRxErrors:             traffic.RxErrors,
		TunTxErrors:             traffic.TxErrors,
		TunRxDrops:              traffic.RxDrops,
		TunTxDrops:              traffic.TxDrops,
		ActiveConnections:       traffic.ActiveConnections,
		ConnectionLifecycle:     traffic.ConnectionLifecycle,
		OpenFdCount:             fdBreakdown.Total,
		FdBreakdown:             fdBreakdown,
		StartCount:              startCount,
		StartFailureCount:       startFailureCount,
		StopCount:               stopCount,
		RawNetworkEvents:        rawNetworkEvents,
		NetworkSwitches:         networkSwitches,
		CoreResetCount:          coreResetCount,
		RouterResetCount:        routerResetCount,
		InterfaceResetCount:     interfaceResetCount,
		InterfaceRefreshCount:   traffic.InterfaceRefreshCount,
		InterfaceEnumCount:      traffic.InterfaceEnumCount,
		InterfaceAddrQueryCount: traffic.InterfaceAddrQueryCount,
		InterfaceRefreshSkipped: traffic.InterfaceRefreshSkipped,
		LastInterfaceCount:      traffic.LastInterfaceCount,
		ProtectSuccess:          protOk,
		ProtectFailure:          protFail,
		OfflineDialAborts:       offlineAborts,
		HeapAllocBytes:          memStats.HeapAlloc,
		HeapSysBytes:            memStats.HeapSys,
		ProcessRssBytes:         ReadProcessRssBytes(),
		NumGoroutine:            runtime.NumGoroutine(),
		NumGC:                   memStats.NumGC,
		NumForcedGC:             memStats.NumForcedGC,
		GcPauseTotalNs:          memStats.PauseTotalNs,
		GcCpuFraction:           memStats.GCCPUFraction,
		ForcedFreeOsCount:       forcedFreeOsCount,
		FreeOsDebouncedCount:    freeOsDebouncedCount,
		EffectivePowerMode:      powerMode,
		BaseMemLimitMB:          baseMemLimitMB,
		MemLimitMB:              memLimitMB,
		EffectiveGoGC:           effectiveGoGC,
		LastErrorCode:           lastErrCode,
		OwnerUidDiag: OwnerUidDiagSnapshot{
			Enabled:            false,
			UidIsNotBundleName: true,
			AutoBindAllowed:    false,
		},
	}
}
