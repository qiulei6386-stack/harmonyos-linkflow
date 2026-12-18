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
	NotifyNetworkChange(netType string, netID int, available bool) error
	Stats() RuntimeTrafficStats
}

type Controller struct {
	opMu              sync.Mutex
	mu                sync.Mutex
	backend           Backend
	instance          Instance
	running           bool
	sessionID         uint64
	tunFd             int
	activeNetwork     string
	activeNetID       int
	networkAvailable  bool
	powerMode         string
	baseMemLimitMB    int
	memLimitMB        int
	startedAtUnixMs   int64
	startCount        uint64
	startFailureCount uint64
	stopCount         uint64
	networkSwitches   uint64
	coreResetCount    uint64
	lastErrorCode     string
	lastErrorMessage  string
}

var defaultController = NewController(newPlatformBackend())

func DefaultController() *Controller {
	return defaultController
}

func NewController(backend Backend) *Controller {
	return &Controller{
		backend:          backend,
		tunFd:            -1,
		activeNetwork:    "unknown",
		networkAvailable: true,
		powerMode:        PowerModeNormal,
		baseMemLimitMB:   40,
		memLimitMB:       40,
	}
}

func (c *Controller) CheckConfig(configJSON string) ConfigValidationReport {
	return ValidateSingBoxConfig(configJSON)
}

func (c *Controller) Start(params StartParams) ActionResult {
	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	defer c.mu.Unlock()

	if c.running || c.instance != nil {
		return ActionResult{
			OK:           false,
			Running:      true,
			SessionID:    c.sessionID,
			TunFd:        c.tunFd,
			ErrorCode:    ErrAlreadyRunning,
			ErrorMessage: "Core session already running; stop existing session first.",
		}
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
	_, appliedMB, _ := ApplyPowerProfile(c.powerMode, c.baseMemLimitMB)
	params.MemLimitMB = appliedMB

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

	c.sessionID++
	c.instance = inst
	c.running = true
	c.tunFd = params.TunFd
	c.memLimitMB = appliedMB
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

func (c *Controller) Stop() ActionResult {
	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	inst := c.instance
	prevSession := c.sessionID
	c.instance = nil
	c.running = false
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
	cleanType := strings.ToUpper(strings.TrimSpace(netType))
	if cleanType == "" {
		cleanType = "UNKNOWN"
	}

	c.opMu.Lock()
	defer c.opMu.Unlock()

	c.mu.Lock()
	changed := (c.activeNetwork != cleanType) || (c.activeNetID != netID) || (c.networkAvailable != available)
	shouldReset := changed || cleanType == "RESET"
	c.activeNetwork = cleanType
	c.activeNetID = netID
	c.networkAvailable = available
	if changed {
		c.networkSwitches++
	}
	inst := c.instance
	running := c.running
	sessionID := c.sessionID
	tunFd := c.tunFd
	if shouldReset && inst != nil && running {
		c.coreResetCount++
	}
	c.mu.Unlock()

	if shouldReset && inst != nil && running {
		if err := inst.NotifyNetworkChange(cleanType, netID, available); err != nil {
			msg := RedactText(err.Error())
			return ActionResult{
				OK:           false,
				Running:      running,
				SessionID:    sessionID,
				TunFd:        tunFd,
				ErrorCode:    ErrStartFailed,
				ErrorMessage: msg,
			}
		}
	}

	return ActionResult{
		OK:        true,
		Running:   running,
		SessionID: sessionID,
		TunFd:     tunFd,
		Detail:    fmt.Sprintf("Network event recorded: type=%s netId=%d available=%v reset=%v", cleanType, netID, available, shouldReset),
	}
}

func (c *Controller) UpdatePowerMode(mode string) ActionResult {
	c.mu.Lock()
	defer c.mu.Unlock()

	normalized, appliedMB, ok := ApplyPowerProfile(mode, c.baseMemLimitMB)
	if !ok {
		return ActionResult{
			OK:           false,
			Running:      c.running,
			SessionID:    c.sessionID,
			TunFd:        c.tunFd,
			ErrorCode:    ErrPowerModeInvalid,
			ErrorMessage: fmt.Sprintf("Unsupported power mode %q (expected normal, power_save, screen_off)", mode),
		}
	}
	c.powerMode = normalized
	c.memLimitMB = appliedMB
	return ActionResult{
		OK:        true,
		Running:   c.running,
		SessionID: c.sessionID,
		TunFd:     c.tunFd,
		Detail:    fmt.Sprintf("Applied power profile %s (GOMEMLIMIT=%dMiB)", normalized, appliedMB),
	}
}

func (c *Controller) Status() StatusSnapshot {
	c.mu.Lock()
	defer c.mu.Unlock()

	linked := c.backend != nil && c.backend.IsLinked()
	return StatusSnapshot{
		Version:          VersionString,
		UpstreamSingBox:  UpstreamTag,
		CoreLinked:       linked,
		Running:          c.running,
		SessionID:        c.sessionID,
		TunFd:            c.tunFd,
		ActiveNetwork:    c.activeNetwork,
		ActiveNetID:      c.activeNetID,
		NetworkAvailable: c.networkAvailable,
		PowerMode:        c.powerMode,
		MemLimitMB:       c.memLimitMB,
		StartedAtUnixMs:  c.startedAtUnixMs,
		LastErrorCode:    c.lastErrorCode,
		LastErrorMessage: c.lastErrorMessage,
	}
}

func (c *Controller) Metrics() MetricsSnapshot {
	var memStats runtime.MemStats
	runtime.ReadMemStats(&memStats)
	protOk, protFail := ProtectorStats()

	c.mu.Lock()
	inst := c.instance
	sessionID := c.sessionID
	running := c.running
	startedAt := c.startedAtUnixMs
	startCount := c.startCount
	startFailureCount := c.startFailureCount
	stopCount := c.stopCount
	networkSwitches := c.networkSwitches
	coreResetCount := c.coreResetCount
	memLimitMB := c.memLimitMB
	c.mu.Unlock()

	var traffic RuntimeTrafficStats
	if inst != nil {
		traffic = inst.Stats()
	}

	var uptimeMs int64
	if running && startedAt > 0 {
		uptimeMs = time.Now().UnixMilli() - startedAt
		if uptimeMs < 0 {
			uptimeMs = 0
		}
	}

	return MetricsSnapshot{
		SessionID:         sessionID,
		Running:           running,
		UptimeMs:          uptimeMs,
		TunInterface:      traffic.TunInterface,
		TunRxBytes:        traffic.RxBytes,
		TunTxBytes:        traffic.TxBytes,
		TunRxPackets:      traffic.RxPackets,
		TunTxPackets:      traffic.TxPackets,
		TunRxErrors:       traffic.RxErrors,
		TunTxErrors:       traffic.TxErrors,
		TunRxDrops:        traffic.RxDrops,
		TunTxDrops:        traffic.TxDrops,
		ActiveConnections: traffic.ActiveConnections,
		OpenFdCount:       CountOpenFds(),
		StartCount:        startCount,
		StartFailureCount: startFailureCount,
		StopCount:         stopCount,
		NetworkSwitches:   networkSwitches,
		CoreResetCount:    coreResetCount,
		ProtectSuccess:    protOk,
		ProtectFailure:    protFail,
		HeapAllocBytes:    memStats.HeapAlloc,
		HeapSysBytes:      memStats.HeapSys,
		NumGoroutine:      runtime.NumGoroutine(),
		NumGC:             memStats.NumGC,
		MemLimitMB:        memLimitMB,
	}
}
