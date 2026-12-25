package engine

const (
	VersionString = "linkflow-singbox-bridge/0.2.0 (sing-box=v1.14.9; GPL-3.0-or-later)"
	UpstreamTag   = "v1.14.9"
)

// ToolchainPatchID is stamped at build time via -ldflags="-X linkflow.local/core/pkg/engine.ToolchainPatchID=..."
// by scripts/build_libsingbox_ohos.sh after verifying the locked ohos-go 19667c7 FD-leak fix overlay.
var ToolchainPatchID = "unverified"

func VersionBanner() string {
	if miniLinked {
		return VersionString + " [mini-box/1] [toolchain-patch=" + ToolchainPatchID + "]"
	}
	return VersionString + " [toolchain-patch=" + ToolchainPatchID + "]"
}

const (
	ErrNone             = ""
	ErrInvalidArg       = "ERR_INVALID_ARG"
	ErrInvalidTunFd     = "ERR_INVALID_TUN_FD"
	ErrConfigInvalid    = "ERR_CONFIG_INVALID"
	ErrCoreNotLinked    = "ERR_CORE_NOT_LINKED"
	ErrAlreadyRunning   = "ERR_ALREADY_RUNNING"
	ErrStartFailed      = "ERR_START_FAILED"
	ErrStopFailed       = "ERR_STOP_FAILED"
	ErrProtectorMissing = "ERR_PROTECTOR_MISSING"
	ErrPowerModeInvalid = "ERR_POWER_MODE_INVALID"
	ErrNetworkOffline   = "ERR_NETWORK_OFFLINE"
	ErrTunIoExited      = "ERR_TUN_IO_EXITED"
)

type NetworkUpdate struct {
	Bearer        string
	IfaceName     string
	RouteDnsSig   string
	NetID         int
	Available     bool
	SoftResetOnly bool
	ForceReset    bool
}

type StartParams struct {
	TunFd              int
	ConfigJSON         string
	WorkDir            string
	CacheDir           string
	MemLimitMB         int
	InitialBearer      string
	InitialIface       string
	OnTunFatal         func(err error)
	OnConnectionClosed func(activeTotal int64)
	Names              *keptNames // of the cores before; nil keeps nothing
	Nodes              *failoverKeeper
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
	ToolchainPatchID string `json:"toolchainPatchId"`
	UpstreamSingBox  string `json:"upstreamSingBox"`
	CoreLinked       bool   `json:"coreLinked"`
	Running          bool   `json:"running"`
	TunChannelAlive  bool   `json:"tunChannelAlive"`
	SessionID        uint64 `json:"sessionId"`
	TunFd            int    `json:"tunFd"`
	ActiveNetwork    string `json:"activeNetwork"`
	ActiveNetID      int    `json:"activeNetId"`
	ActiveInterface  string `json:"activeInterface"`
	NetworkAvailable bool   `json:"networkAvailable"`
	PowerMode        string `json:"powerMode"`
	BaseMemLimitMB   int    `json:"baseMemLimitMb"`
	MemLimitMB       int    `json:"memLimitMb"`
	EffectiveGoGC    int    `json:"effectiveGoGc"`
	StartedAtUnixMs  int64  `json:"startedAtUnixMs"`
	LastErrorCode    string `json:"lastErrorCode"`
	LastErrorMessage string `json:"lastErrorMessage"`

	// What the memory warnings led to, for a caller that must not wait for the socket and process tables of Metrics.
	MemoryRelief MemoryRelief `json:"memoryRelief"`
}

type RuntimeTrafficStats struct {
	TunInterface            string
	RxBytes                 uint64
	TxBytes                 uint64
	RxPackets               uint64
	TxPackets               uint64
	RxErrors                uint64
	TxErrors                uint64
	RxDrops                 uint64
	TxDrops                 uint64
	ActiveConnections       int64
	ConnectionLifecycle     ConnectionLifecycleSnapshot
	TunChannelAlive         bool
	InterfaceRefreshCount   uint64
	InterfaceEnumCount      uint64
	InterfaceAddrQueryCount uint64
	InterfaceRefreshSkipped uint64
	LastInterfaceCount      int
	Routing                 *RoutingDecisionCounts // nil unless the engine routes each flow by name
	Nodes                   *NodeFailoverReport    // nil unless the user has named backups
}

// RoutingDecisionCounts says what a routed mini-box instance's routing decisions rested on: the request's
// own name (TLS server_name, HTTP Host), its DNS answer keeping a nameless flow on the node, the address
// alone (requests that cannot be identified, counted apart), or a nameless QUIC flow refused so the client
// falls back to a stream whose name is visible.
type RoutingDecisionCounts struct {
	Named        uint64 `json:"named"`
	DNSKept      uint64 `json:"dnsKept"`
	Undetermined uint64 `json:"undetermined"`
	RefusedQUIC  uint64 `json:"refusedQuic"`
}

// NodeTCPCounts says how the connections to nodes over TCP fared in this process, see tcpLines: those the kernel tells the
// state of, those it does not (none of them is ever given up), and those that were given up because they were lost.
type NodeTCPCounts struct {
	Watched    uint64 `json:"watched"`
	Unreadable uint64 `json:"unreadable"`
	Lost       uint64 `json:"lost"`
}

type MetricsSnapshot struct {
	SessionID               uint64                      `json:"sessionId"`
	ToolchainPatchID        string                      `json:"toolchainPatchId"`
	Running                 bool                        `json:"running"`
	TunChannelAlive         bool                        `json:"tunChannelAlive"`
	UptimeMs                int64                       `json:"uptimeMs"`
	TunInterface            string                      `json:"tunInterface"`
	TunRxBytes              uint64                      `json:"tunRxBytes"`
	TunTxBytes              uint64                      `json:"tunTxBytes"`
	TunRxPackets            uint64                      `json:"tunRxPackets"`
	TunTxPackets            uint64                      `json:"tunTxPackets"`
	TunRxErrors             uint64                      `json:"tunRxErrors"`
	TunTxErrors             uint64                      `json:"tunTxErrors"`
	TunRxDrops              uint64                      `json:"tunRxDrops"`
	TunTxDrops              uint64                      `json:"tunTxDrops"`
	ActiveConnections       int64                       `json:"activeConnections"`
	ConnectionLifecycle     ConnectionLifecycleSnapshot `json:"connectionLifecycle"`
	OpenFdCount             int                         `json:"openFdCount"`
	FdBreakdown             FdBreakdown                 `json:"fdBreakdown"`
	StartCount              uint64                      `json:"startCount"`
	StartFailureCount       uint64                      `json:"startFailureCount"`
	StopCount               uint64                      `json:"stopCount"`
	RawNetworkEvents        uint64                      `json:"rawNetworkEvents"`
	NetworkSwitches         uint64                      `json:"networkSwitches"`
	CoreResetCount          uint64                      `json:"coreResetCount"`
	RouterResetCount        uint64                      `json:"routerResetCount"`
	InterfaceResetCount     uint64                      `json:"interfaceResetCount"`
	InterfaceRefreshCount   uint64                      `json:"interfaceRefreshCount"`
	InterfaceEnumCount      uint64                      `json:"interfaceEnumCount"`
	InterfaceAddrQueryCount uint64                      `json:"interfaceAddrQueryCount"`
	InterfaceRefreshSkipped uint64                      `json:"interfaceRefreshSkipped"`
	LastInterfaceCount      int                         `json:"lastInterfaceCount"`
	ProtectSuccess          uint64                      `json:"protectSuccess"`
	ProtectFailure          uint64                      `json:"protectFailure"`
	OfflineDialAborts       uint64                      `json:"offlineDialAborts"`
	HeapAllocBytes          uint64                      `json:"heapAllocBytes"`
	HeapSysBytes            uint64                      `json:"heapSysBytes"`
	ProcessRssBytes         uint64                      `json:"processRssBytes"`
	ProcessMemory           ProcessMemory               `json:"processMemory"`
	OomScoreAdj             *int                        `json:"oomScoreAdj,omitempty"`
	NumGoroutine            int                         `json:"numGoroutine"`
	NumGC                   uint32                      `json:"numGc"`
	NumForcedGC             uint32                      `json:"numForcedGc"`
	GcPauseTotalNs          uint64                      `json:"gcPauseTotalNs"`
	GcCpuFraction           float64                     `json:"gcCpuFraction"`
	ForcedFreeOsCount       uint64                      `json:"forcedFreeOsCount"`
	FreeOsDebouncedCount    uint64                      `json:"freeOsDebouncedCount"`
	MemoryRelief            MemoryRelief                `json:"memoryRelief"`
	EffectivePowerMode      string                      `json:"effectivePowerMode"`
	BaseMemLimitMB          int                         `json:"baseMemLimitMb"`
	MemLimitMB              int                         `json:"memLimitMb"`
	EffectiveGoGC           int                         `json:"effectiveGoGc"`
	LastErrorCode           string                      `json:"lastErrorCode"`
	LastExitCause           string                      `json:"lastExitCause,omitempty"`
	PreviousCrash           string                      `json:"previousCrash,omitempty"`
	RoutingDecisions        *RoutingDecisionCounts      `json:"routingDecisions,omitempty"`
	NodeFailover            *NodeFailoverReport         `json:"nodeFailover,omitempty"`
	NodeTCP                 NodeTCPCounts               `json:"nodeTcp"`
	OwnerUidDiag            OwnerUidDiagSnapshot        `json:"ownerUidDiag"`
}
