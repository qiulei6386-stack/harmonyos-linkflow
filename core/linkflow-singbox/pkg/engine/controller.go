package engine

import (
	"fmt"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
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
	opMu                 sync.Mutex
	mu                   sync.Mutex
	backend              Backend
	names                keptNames // guarded by opMu
	nodes                failoverKeeper
	instance             Instance
	running              bool
	tunChannelAlive      bool
	sessionID            uint64
	startAttempt         uint64
	tunFd                int
	activeNetwork        string
	activeNetID          int
	activeInterface      string
	activeRouteDnsSig    string
	networkAvailable     bool
	powerMode            string
	baseMemLimitMB       int
	memLimitMB           int
	effectiveGoGC        int
	forcedFreeOsCount    uint64
	freeOsDebouncedCount uint64
	releaseOwed          bool // what the last use left is still here: its release was put off, or waits for the end of a transfer
	freeOsCooldown       time.Duration
	lastFreeOsTime       time.Time
	pressureWorker       bool
	powerReleases        uint64 // those of forcedFreeOsCount that a change of the power mode ran
	relief               reliefLog
	awaited              string // the power command the first traffic applies: the screen is on, and nobody uses the tunnel yet
	nowFn                func() time.Time
	screenOffQuietWindow time.Duration
	screenOffMaxDelay    time.Duration
	screenOffAllowFree   bool
	screenOffQuietStep   int
	screenOffResumeStep  int // the step to go on with after one extra short check; 0: none is running
	screenOffBaseBytes   uint64
	screenOffSampleAt    time.Time
	screenOffTimerGen    uint64
	screenOffArming      bool
	screenOffLastClose   bool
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
	lastExitCause        string
	onSessionExit        func(sessionID uint64)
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

// SetSessionExitObserver registers fn (nil clears it) to be told once when a running session's packet loop
// ends by itself. A locked, idle host samples nothing, so without this it would keep a tunnel nobody reads.
// fn runs on its own goroutine, outside every controller lock. Stop never triggers it.
func (c *Controller) SetSessionExitObserver(fn func(sessionID uint64)) {
	c.mu.Lock()
	c.onSessionExit = fn
	c.mu.Unlock()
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

// Both preflight and startup must check the linked adapter, even when a
// syntactically valid saved profile comes from a different build.
func runtimeConfig(text string) (ConfigValidationReport, *miniSpec) {
	report, spec := selectedConfig(text)
	if report.Valid && spec != nil && !miniQUICLinked && spec.usesQUIC() {
		return ConfigValidationReport{Errors: []string{"mini-box Hysteria2 and TUIC require with_quic"}}, nil
	}
	if report.Valid && spec != nil && !miniRealityLinked && spec.wantsBrowserTLS() {
		return ConfigValidationReport{Errors: []string{"mini-box REALITY and browser fingerprints require with_utls"}}, nil
	}
	if report.Valid && spec != nil && !miniVisionLinked && spec.wantsVision() {
		return ConfigValidationReport{Errors: []string{"mini-box Vision is unavailable in this build"}}, nil
	}
	return report, spec
}

func (c *Controller) CheckConfig(configJSON string) ConfigValidationReport {
	report, _ := runtimeConfig(configJSON)
	return report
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

	keepCrashReport(params.WorkDir)
	valReport, selectedMini := runtimeConfig(params.ConfigJSON)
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
	// Reapplying the existing profile at startup isn't a downward transition.
	// In particular a restart while locked must respect the user's nofree budget.
	prof, _ := ApplyPowerProfileTransition(c.powerMode, c.baseMemLimitMB, c.powerMode, c.screenOffAllowFree)
	c.baseMemLimitMB = prof.BaseMemLimitMB
	c.memLimitMB = prof.EffectiveLimitMB
	c.effectiveGoGC = prof.EffectiveGoGC
	if prof.FreeOSMemoryRan {
		c.forcedFreeOsCount++
		c.powerReleases++
	}
	params.MemLimitMB = prof.EffectiveLimitMB
	useNetworkResolvers(nil) // the VPN process tells a core that runs which ones the network has now
	// A failed backend can still deliver a delayed fatal or close callback.
	// Never recycle its callback ID for the next successful instance.
	c.startAttempt = max(c.startAttempt, c.sessionID) + 1
	nextSessionID := c.startAttempt
	if params.InitialBearer == "" {
		params.InitialBearer = c.activeNetwork
	}
	if params.InitialIface == "" {
		params.InitialIface = c.activeInterface
	}
	// Start owns c.mu. A backend can report a TUN failure or synchronously
	// close its final flow before returning, including on its error path.
	// Never let these callbacks wait for the lock held by their own caller.
	var callbackMu sync.Mutex
	var published bool
	var earlyExit string
	params.OnTunFatal = func(fatalErr error) {
		callbackMu.Lock()
		live := published
		if !live && earlyExit == "" {
			earlyExit = tunExitCause(fatalErr)
		}
		callbackMu.Unlock()
		if live {
			c.ReportTunFatal(nextSessionID, fatalErr)
		}
	}
	params.OnConnectionClosed = func(activeTotal int64) {
		if activeTotal != 0 {
			return
		}
		callbackMu.Lock()
		live := published
		callbackMu.Unlock()
		// A successful start already arms its own quiet check below.
		if live {
			c.onConnectionClosed(nextSessionID, activeTotal)
		}
	}
	SetNetworkAvailable(c.networkAvailable)
	params.Names, params.Nodes = &c.names, &c.nodes

	var inst Instance
	var err error
	if selectedMini != nil {
		inst, err = startMiniBackend(params, *selectedMini)
	} else {
		inst, err = c.backend.Start(params)
	}
	callbackMu.Lock()
	cause := earlyExit
	published = cause == "" && err == nil && inst != nil
	callbackMu.Unlock()

	// Keep opMu until cleanup is complete. No callback from an unpublished
	// backend can affect the session that a later attempt starts.
	if inst != nil && (cause != "" || err != nil) {
		c.mu.Unlock()
		_ = inst.Stop()
		c.mu.Lock()
	}
	if cause != "" {
		c.startFailureCount++
		c.sessionID = nextSessionID
		c.lastExitCause = cause
		c.lastErrorCode = ErrTunIoExited
		c.lastErrorMessage = "TUN exited during startup: " + cause
		return ActionResult{
			SessionID:    nextSessionID,
			TunFd:        -1,
			ErrorCode:    c.lastErrorCode,
			ErrorMessage: c.lastErrorMessage,
		}
	}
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
	if c.powerMode == PowerModeScreenOffActive {
		// A freshly started tunnel has session-local byte counters. Do not wait
		// for a connection to close or for a duplicate power event to arm it.
		c.scheduleQuietLocked(c.powerNowLocked(), 0, 0)
	}
	c.syncTrafficWakeLocked()
	c.lastErrorCode = ErrNone
	c.lastErrorMessage = ""
	c.lastExitCause = ""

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
	c.reportTunFatalLocked(sessionID, err)
}

func (c *Controller) reportTunFatalLocked(sessionID uint64, err error) {
	if !c.running || c.sessionID != sessionID {
		return
	}
	c.cancelScreenOffQuietTimerLocked()
	c.tunChannelAlive = false
	c.running = false
	c.tunFd = -1
	c.startedAtUnixMs = 0
	c.lastErrorCode = ErrTunIoExited
	c.lastExitCause = tunExitCause(err)
	if err != nil {
		c.lastErrorMessage = RedactText(fmt.Sprintf("TUN packet channel exited unexpectedly: %v", err))
	} else {
		c.lastErrorMessage = "TUN packet channel exited unexpectedly (EOF)"
	}
	// A reader may have called us. Never wait for that reader from its callback.
	go c.reapExitedSession(sessionID)
	if c.onSessionExit != nil {
		go c.onSessionExit(sessionID)
	}
}

// Start, Stop and the reaper claim the defunct backend under the same
// operation lock. Only the winner closes it, outside the controller lock.
func (c *Controller) reapExitedSession(id uint64) {
	c.opMu.Lock()
	defer c.opMu.Unlock()
	c.mu.Lock()
	if c.running || c.sessionID != id || c.instance == nil {
		c.mu.Unlock()
		return
	}
	inst := c.instance
	c.instance = nil
	c.mu.Unlock()
	if err := inst.Stop(); err != nil {
		c.mu.Lock()
		c.lastErrorMessage += " (backend cleanup failed)"
		c.mu.Unlock()
	}
}

// Some backends mark the TUN permanently dead as soon as rebuilding fails,
// but can notify the controller only after cleaning up their workers.
// tunExit must be a lock-free observation. Losing the network alone is
// recoverable and must never be treated as losing the TUN.
func (c *Controller) checkTunExitLocked() {
	if c.running {
		if live, ok := c.instance.(interface{ tunExit() (error, bool) }); ok {
			if reason, exited := live.tunExit(); exited {
				c.reportTunFatalLocked(c.sessionID, reason)
			}
		}
	}
}

func (c *Controller) reconcileAction(r ActionResult) ActionResult {
	if !r.Running {
		return r
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.checkTunExitLocked()
	if c.sessionID == r.SessionID && !c.running && c.lastErrorCode == ErrTunIoExited {
		return ActionResult{SessionID: r.SessionID, TunFd: -1, ErrorCode: c.lastErrorCode, ErrorMessage: c.lastErrorMessage}
	}
	if c.sessionID != r.SessionID || !c.running {
		r.Running = false
		r.TunFd = -1
	}
	return r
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
	c.releaseOwed = c.releaseOwed && inst == nil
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
	returnMemory()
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

func (c *Controller) NotifyNetworkChange(netType string, netID int, available bool) (result ActionResult) {
	if resolvers, ok := parseNetworkResolvers(netType); ok {
		// Not a change by itself. The addresses are told to nobody, the detail included.
		useNetworkResolvers(resolvers)
		return ActionResult{OK: true, TunFd: -1, Detail: fmt.Sprintf("The network has %d resolvers", len(resolvers))}
	}
	if order, ok := parseFailoverNodes(netType); ok {
		c.nodes.follow(order)
		return ActionResult{OK: true, TunFd: -1, Detail: "The order about the nodes is taken"}
	}
	bearer, ifaceName, routeDnsSig, physicalChange := parseNetworkPayload(netType)

	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	// opMu serializes Start and Stop but cannot prevent the TUN reader
	// from reporting an exit while ApplyNetworkUpdate is in progress.
	defer func() { result = c.reconcileAction(result) }()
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

// UpdatePowerMode applies normal, power_save, screen_off_active or screen_off. An awake mode with the suffix :wait is for a
// screen that lit up while nobody looks at the application: see waitForTrafficLocked.
func (c *Controller) UpdatePowerMode(mode string) ActionResult {
	c.mu.Lock()
	command, wait := strings.CutSuffix(strings.ToLower(strings.TrimSpace(mode)), ":wait")
	if wait {
		switch strings.TrimSuffix(strings.TrimSuffix(command, ":nofree"), ":free") {
		case PowerModeNormal, PowerModePowerSave:
			mode = command
		default:
			wait = false // and refused below: the suffix is still there
		}
	}
	if wait && c.waitForTrafficLocked(command) {
		defer c.mu.Unlock()
		return ActionResult{OK: true, Running: true, SessionID: c.sessionID, TunFd: c.tunFd,
			Detail: fmt.Sprintf("Still %s: %s waits for traffic", c.powerMode, command)}
	}
	res, arm := c.updatePowerModeLocked(mode)
	c.mu.Unlock()
	if arm {
		c.armScreenOffQuietCheck(res.SessionID, false)
		return c.reconcileAction(res)
	}
	return res
}

// updatePowerModeLocked also tells whether the caller has to arm the quiet check, after c.mu.
func (c *Controller) updatePowerModeLocked(mode string) (ActionResult, bool) {
	now := c.powerNowLocked()
	wasNormal := c.powerMode == PowerModeNormal
	prof, ok := ApplyPowerProfileTransitionWithBudget(
		mode,
		c.baseMemLimitMB,
		c.previousReleaseTierLocked(),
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
			ErrorMessage: fmt.Sprintf("Invalid power command %q (normal, power_save, screen_off_active or screen_off; optional :nofree/:free then :base=24..2147483647 MiB, or :wait for normal and power_save)", mode),
		}
		return res, false
	}
	c.awaited = ""
	c.powerMode = prof.Mode
	c.baseMemLimitMB = prof.BaseMemLimitMB
	c.memLimitMB = prof.EffectiveLimitMB
	c.effectiveGoGC = prof.EffectiveGoGC
	c.screenOffAllowFree = prof.AllowFreeOSMemory
	if prof.FreeOSMemoryRan {
		c.forcedFreeOsCount++
		c.powerReleases++
		c.lastFreeOsTime = now
		c.releaseOwed = false
	} else if prof.FreeOSMemoryDebounced {
		c.freeOsDebouncedCount++
		c.releaseOwed = true
	} else if wasNormal && prof.Mode == PowerModeScreenOffActive {
		c.releaseOwed = true
	}

	canArmQuiet := prof.Mode == PowerModeScreenOffActive && c.running && c.instance != nil
	needArmQuiet := canArmQuiet && c.screenOffQuietTimer == nil && !c.screenOffArming
	if !canArmQuiet {
		c.cancelScreenOffQuietTimerLocked()
	}
	c.syncTrafficWakeLocked()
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
	return res, needArmQuiet
}

func (c *Controller) cancelScreenOffQuietTimerLocked() {
	c.screenOffTimerGen++
	c.screenOffQuietStep = 0
	c.screenOffResumeStep = 0
	c.screenOffLastClose = false
	c.screenOffArming = false
	c.screenOffBaseBytes = 0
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

// Keep an existing deadline unless the last flow closed and a fresh
// short check would actually run earlier. Never extend the current window.
func (c *Controller) keepQuietDeadlineLocked(lastClose bool, now time.Time) bool {
	if c.screenOffQuietTimer == nil {
		return false
	}
	if !lastClose || c.screenOffQuietStep == 0 {
		return true
	}
	due := c.screenOffSampleAt.Add(c.computeScreenOffQuietDelayLocked(c.screenOffQuietStep))
	return !due.After(now.Add(c.computeScreenOffQuietDelayLocked(0)))
}

func (c *Controller) scheduleQuietLocked(now time.Time, baseBytes uint64, step int) {
	c.screenOffArming = false
	c.screenOffQuietStep = step
	c.screenOffResumeStep = 0
	c.screenOffLastClose = false
	c.screenOffBaseBytes = baseBytes
	c.screenOffSampleAt = now
	c.screenOffTimerGen++
	gen, session := c.screenOffTimerGen, c.sessionID
	if c.screenOffQuietTimer != nil {
		c.screenOffQuietTimer.Stop()
	}
	c.screenOffQuietTimer = time.AfterFunc(c.computeScreenOffQuietDelayLocked(step), func() {
		c.onScreenOffQuietTimerFired(session, gen)
	})
}

func (c *Controller) armScreenOffQuietCheck(sessionID uint64, lastClose bool) {
	c.mu.Lock()
	if !c.running || c.sessionID != sessionID || c.powerMode != PowerModeScreenOffActive ||
		c.instance == nil {
		c.mu.Unlock()
		return
	}
	if lastClose {
		c.screenOffLastClose = true
	}
	if c.screenOffArming || c.keepQuietDeadlineLocked(lastClose, c.powerNowLocked()) {
		c.mu.Unlock()
		return
	}
	// At most one baseline scan may be in flight per timer generation.
	c.screenOffArming = true
	inst, gen := c.instance, c.screenOffTimerGen
	c.mu.Unlock()

	st := inst.Stats()
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.screenOffTimerGen != gen {
		return // cancelled or superseded while Stats was collecting
	}
	c.screenOffArming = false
	now := c.powerNowLocked()
	if !c.running || c.sessionID != sessionID || c.powerMode != PowerModeScreenOffActive ||
		c.instance != inst || c.keepQuietDeadlineLocked(lastClose, now) {
		return
	}
	c.scheduleQuietLocked(now, st.RxBytes+st.TxBytes, 0)
}

func (c *Controller) onConnectionClosed(sessionID uint64, activeTotal int64) {
	if activeTotal == 0 {
		c.armScreenOffQuietCheck(sessionID, true)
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
	// The window may have carried a transfer that has ended since. Waiting for one more window, up to five minutes, would
	// find nothing else.
	quiet := c.transferQuietLocked()
	if delta < screenOffActivityThreshold(now.Sub(c.screenOffSampleAt)) || quiet >= c.computeScreenOffQuietDelayLocked(0) {
		// A quiet window changes only the runtime profile, never the tunnel.
		targetMode := PowerModeScreenOff
		if !c.screenOffAllowFree {
			targetMode = PowerModeScreenOff + ":nofree"
		}
		prof, ok := ApplyPowerProfileTransitionWithBudget(
			targetMode,
			c.baseMemLimitMB,
			c.previousReleaseTierLocked(),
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
				c.powerReleases++
				c.lastFreeOsTime = now
				c.releaseOwed = false
			} else if prof.FreeOSMemoryDebounced {
				c.freeOsDebouncedCount++
				c.releaseOwed = true
			}
			c.syncTrafficWakeLocked()
		}
		c.mu.Unlock()
		return
	}

	// Genuine transfer is still ongoing: back off exponentially up to screenOffMaxDelay (5 min)
	// so we never wake at high frequency, while still catching eventual traffic stop.
	step := c.screenOffQuietStep + 1
	// A flow ended near the deadline: its final bytes are not proof of
	// ongoing transfer. Use a short follow-up if no new flow is active.
	if c.screenOffLastClose && st.ActiveConnections == 0 && st.ConnectionLifecycle.ActiveTotal == 0 {
		step = 0
	}
	// It may just have ended, or be a message now and then: look again soon, once, and then go on as planned.
	again := 0
	if step == 0 {
		// a flow ended: the short check is due anyway
	} else if c.screenOffResumeStep > 0 {
		step = c.screenOffResumeStep
	} else if quiet > trafficWakeWindow || c.trafficMeterLocked() != nil &&
		delta < uint64(now.Sub(c.screenOffSampleAt).Seconds()*trickleBytesPerSecond) {
		again, step = step, 0
	}
	c.scheduleQuietLocked(now, curBytes, step)
	c.screenOffResumeStep = again
	c.mu.Unlock()
}

func (c *Controller) Status() StatusSnapshot {
	c.mu.Lock()
	c.checkTunExitLocked()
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
		MemoryRelief:     c.relief.snapshot(c.powerReleases),
	}
}

// nodeTCP counts for Metrics.
var nodeTCP struct{ watched, unreadable, lost atomic.Uint64 }

func (c *Controller) Metrics() MetricsSnapshot {
	var memStats runtime.MemStats
	runtime.ReadMemStats(&memStats)
	protOk, protFail := ProtectorStats()
	offlineAborts := ProtectorOfflineAborts()

	fdBreakdown := CollectFdBreakdown()
	rss, memory := ReadProcessMemory()
	memory.GoBytes = memStats.Sys - memStats.HeapReleased

	// Stats may block. Sample outside the lock, then take controller state
	// and traffic from the same live generation. A replacement gets one
	// fresh sample; further churn drops old traffic instead of polling.
	var traffic RuntimeTrafficStats
	c.mu.Lock()
	for attempt := 0; attempt < 2 && c.running && c.instance != nil; attempt++ {
		inst, session := c.instance, c.sessionID
		c.mu.Unlock()
		sampled := inst.Stats()
		c.mu.Lock()
		c.checkTunExitLocked()
		if c.running && c.sessionID == session && c.instance == inst {
			traffic = sampled
			break
		}
	}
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
	relief := c.relief.snapshot(c.powerReleases)
	lastErrCode := c.lastErrorCode
	lastExitCause := c.lastExitCause
	crashBefore := previousCrash // written by Start, under the same lock
	c.mu.Unlock()

	if running && traffic.TunInterface == "linkflow-fd" && !traffic.TunChannelAlive {
		tunAlive = false
	}

	var uptimeMs int64
	if running && startedAt > 0 {
		uptimeMs = time.Now().UnixMilli() - startedAt
		if uptimeMs < 0 {
			uptimeMs = 0
		}
	}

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
		ProcessRssBytes:         rss,
		ProcessMemory:           memory,
		OomScoreAdj:             ReadOomScoreAdj(),
		NumGoroutine:            runtime.NumGoroutine(),
		NumGC:                   memStats.NumGC,
		NumForcedGC:             memStats.NumForcedGC,
		GcPauseTotalNs:          memStats.PauseTotalNs,
		GcCpuFraction:           memStats.GCCPUFraction,
		ForcedFreeOsCount:       forcedFreeOsCount,
		FreeOsDebouncedCount:    freeOsDebouncedCount,
		MemoryRelief:            relief,
		EffectivePowerMode:      powerMode,
		BaseMemLimitMB:          baseMemLimitMB,
		MemLimitMB:              memLimitMB,
		EffectiveGoGC:           effectiveGoGC,
		LastErrorCode:           lastErrCode,
		LastExitCause:           lastExitCause,
		PreviousCrash:           crashBefore,
		RoutingDecisions:        traffic.Routing,
		NodeFailover:            traffic.Nodes,
		NodeTCP:                 NodeTCPCounts{Watched: nodeTCP.watched.Load(), Unreadable: nodeTCP.unreadable.Load(), Lost: nodeTCP.lost.Load()},
		OwnerUidDiag: OwnerUidDiagSnapshot{
			Enabled:            false,
			UidIsNotBundleName: true,
			AutoBindAllowed:    false,
		},
	}
}
