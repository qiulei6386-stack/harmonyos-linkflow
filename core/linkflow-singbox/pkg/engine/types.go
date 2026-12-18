package engine

const (
	VersionString = "linkflow-singbox-bridge/0.2.0 (sing-box=v1.14.9; GPL-3.0-or-later)"
	UpstreamTag   = "v1.14.9"
)

const (
	ErrNone               = ""
	ErrInvalidArg         = "ERR_INVALID_ARG"
	ErrInvalidTunFd       = "ERR_INVALID_TUN_FD"
	ErrConfigInvalid      = "ERR_CONFIG_INVALID"
	ErrCoreNotLinked      = "ERR_CORE_NOT_LINKED"
	ErrAlreadyRunning     = "ERR_ALREADY_RUNNING"
	ErrStartFailed        = "ERR_START_FAILED"
	ErrStopFailed         = "ERR_STOP_FAILED"
	ErrProtectorMissing   = "ERR_PROTECTOR_MISSING"
	ErrPowerModeInvalid   = "ERR_POWER_MODE_INVALID"
)

type StartParams struct {
	TunFd      int
	ConfigJSON string
	WorkDir    string
	CacheDir   string
	MemLimitMB int
}

type ActionResult struct {
	OK           bool   `json:"ok"`
	Running      bool   `json:"running"`
	SessionID    uint64 `json:"sessionId"`
	TunFd        int    `json:"tunFd"`
	ErrorCode    string `json:"errorCode"`
	ErrorMessage string `json:"errorMessage"`
	Detail       string `json:"detail"`
}

type StatusSnapshot struct {
	Version          string `json:"version"`
	UpstreamSingBox  string `json:"upstreamSingBox"`
	CoreLinked       bool   `json:"coreLinked"`
	Running          bool   `json:"running"`
	SessionID        uint64 `json:"sessionId"`
	TunFd            int    `json:"tunFd"`
	ActiveNetwork    string `json:"activeNetwork"`
	ActiveNetID      int    `json:"activeNetId"`
	NetworkAvailable bool   `json:"networkAvailable"`
	PowerMode        string `json:"powerMode"`
	MemLimitMB       int    `json:"memLimitMb"`
	StartedAtUnixMs  int64  `json:"startedAtUnixMs"`
	LastErrorCode    string `json:"lastErrorCode"`
	LastErrorMessage string `json:"lastErrorMessage"`
}

type MetricsSnapshot struct {
	SessionID         uint64 `json:"sessionId"`
	Running           bool   `json:"running"`
	UptimeMs          int64  `json:"uptimeMs"`
	StartCount        uint64 `json:"startCount"`
	StartFailureCount uint64 `json:"startFailureCount"`
	StopCount         uint64 `json:"stopCount"`
	NetworkSwitches   uint64 `json:"networkSwitches"`
	ProtectSuccess    uint64 `json:"protectSuccess"`
	ProtectFailure    uint64 `json:"protectFailure"`
	HeapAllocBytes    uint64 `json:"heapAllocBytes"`
	HeapSysBytes      uint64 `json:"heapSysBytes"`
	NumGoroutine      int    `json:"numGoroutine"`
	NumGC             uint32 `json:"numGc"`
	MemLimitMB        int    `json:"memLimitMb"`
}
