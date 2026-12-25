import type { CoreRoutingDecisionCounts, NodeFailoverReport } from '../core/TelemetryMetrics';

export enum ConnectionState {
  DISCONNECTED = 'DISCONNECTED',
  CONNECTING = 'CONNECTING',
  CONNECTED = 'CONNECTED',
  DISCONNECTING = 'DISCONNECTING',
  RETRYING = 'RETRYING',
  FAILED = 'FAILED',
  ACTION_REQUIRED = 'ACTION_REQUIRED'
}

export enum Stage1ProbePhase {
  IDLE = 'IDLE',
  REQUESTING_AUTH = 'REQUESTING_AUTH',
  AUTH_DENIED = 'AUTH_DENIED',
  TUN_PROBE_ACTIVE = 'TUN_PROBE_ACTIVE',
  STOPPING = 'STOPPING',
  ERROR = 'ERROR'
}

export enum SplitTunnelMode {
  ALL_APPS = 'ALL_APPS',
  ALLOW_LIST = 'ALLOW_LIST',
  BYPASS_LIST = 'BYPASS_LIST'
}

export enum ExtensionLifecycleState {
  IDLE = 'IDLE',
  CREATED = 'CREATED',
  ACTIVE = 'ACTIVE',
  TEARDOWN_STARTED = 'TEARDOWN_STARTED',
  DESTROYED = 'DESTROYED',
  ERROR = 'ERROR'
}

export enum VpnDestroyResult {
  NONE = 'NONE',
  PENDING = 'PENDING',
  SUCCEEDED = 'SUCCEEDED',
  FAILED = 'FAILED'
}

export enum SystemVpnActiveCheck {
  NO_VPN = 'NO_VPN',
  VPN_STILL_ACTIVE = 'VPN_STILL_ACTIVE',
  UNAVAILABLE = 'UNAVAILABLE'
}

export enum DesiredVpnAction {
  NONE = 'NONE',
  START = 'START',
  STOP = 'STOP'
}

export enum AppVisibilityOutcome {
  AVAILABLE = 'AVAILABLE',
  OPENABLE = 'OPENABLE',
  NOT_OPENABLE = 'NOT_OPENABLE',
  INVALID_LINK_FORMAT = 'INVALID_LINK_FORMAT',
  INVALID_PARAMETER = 'INVALID_PARAMETER',
  SCHEME_NOT_DECLARED = 'SCHEME_NOT_DECLARED',
  PERMISSION_RESTRICTED = 'PERMISSION_RESTRICTED',
  UNKNOWN_ERROR = 'UNKNOWN_ERROR'
}

export interface VpnProbeRequest {
  /** Local-only grant binding. Never include this field in diagnostic exports. */
  privacyGrant?: string;
  requestId: string;
  generation: number;
  createdAtMs: number;
  tunAddress: string;
  prefixLength: number;
  mtu: number;
  dnsAddresses: Array<string>;
  splitMode: SplitTunnelMode;
  splitBundleNames: Array<string>;
  includeSelfInSplit: boolean;
  isDefaultRoute: boolean;
  acceptIpv4: boolean;
  acceptIpv6: boolean;
  enableSingBoxCore?: boolean;
  singBoxConfigPath?: string;
  memLimitMb?: number;
  isDryRunOnly?: boolean;
  desiredPowerMode?: string;
  /** Explicit persisted user low-power preference carried on cold start / new session / L3 rebuild (separate from transient thermal throttling). */
  userLowPowerMode?: boolean;
  /** Explicit user base memory cap (MiB) carried on startup / rebuild. */
  userBaseMemLimitMb?: number;
  /** Whether Go runtime may release OS pages on low-power drops. */
  allowFreeOsMemoryOnDrop?: boolean;
  /** Whether background continuity is enabled by user preference. */
  allowBackgroundRun?: boolean;
  /** True (or omitted) for engineering probe / debug sessions (enforces browser-only guard); false for formal client sessions. */
  isProbeSession?: boolean;
  /** Explicit user confirmation when formal client expands split scope beyond conservative browser-only default. */
  scopeExpansionConfirmed?: boolean;
  /** Canonical scope fingerprint bound across UI, persistence, and VPN Extension (prevents confirmation reuse). */
  confirmedScopeFingerprint?: string;
  /** Active sing-box routing fallback policy for formal client sessions. */
  routingPolicy?: 'designated_only' | 'overseas_proxy' | 'global_proxy';
  /** Explicitly enabled overseas service IDs bound into the scope fingerprint. */
  enabledServiceIds?: Array<string>;
  /** User-specified forced proxy domain exceptions (DOMAIN-SUFFIX) bound into the scope fingerprint. */
  userProxyDomains?: Array<string>;
  /** User-specified forced direct domain exceptions (DOMAIN-SUFFIX) bound into the scope fingerprint. */
  userDirectDomains?: Array<string>;
  /** User-specified forced proxy exact-host exceptions (DOMAIN) bound into the scope fingerprint. */
  userProxyExactDomains?: Array<string>;
  /** User-specified forced direct exact-host exceptions (DOMAIN) bound into the scope fingerprint. */
  userDirectExactDomains?: Array<string>;
  /** Optional opaque per-service custom node bindings ("serviceId=profileId") bound into the scope fingerprint (zero credentials). */
  serviceNodeBindings?: Array<string>;
  /** Controls whether VPN Extension auto-reconnects on transient faults / network switches. */
  autoReconnectEnabled?: boolean;
  /** Preference revision from ui_runtime_prefs.json captured when this startup request was created. */
  prefsRevision?: number;
  /** Human-readable sanitized summary of the requested split scope echoed back by Extension only after real activation. */
  requestedScopeSummary?: string;
  /** When true, VPN Extension strictly restricts trustedApplications/blockedApplications (excluding self) to catalog-known exact bundleNames. */
  enforceCatalogPresetBundlesOnly?: boolean;
  /**
   * Only when the document has backups. '' when the user starts the connection: it begins with the node the user selected.
   * Otherwise the start carries on a connection, with this node, by its name in the document: its core had come to it.
   */
  failoverNode?: string;
  /** With such a node: those the user still allows, as in RuntimePreferenceSnapshot. */
  failoverNodes?: string;
}

export interface VpnProbeSnapshot {
  phase: Stage1ProbePhase;
  connectionStateMirror: ConnectionState;
  dataPlaneAttached: boolean;
  requestId: string;
  generation: number;
  updatedAtMs: number;
  tunFd: number;
  previousTunFd: number;
  protectProcessNetStatus: string;
  authorizationGranted: boolean | null;
  lastErrorCode: number;
  lastErrorMessage: string;
  coreErrorCode?: string;
  activeSplitMode: SplitTunnelMode;
  appliedSplitCount: number;
  extensionAlive: boolean;
  osVpnCheck?: SystemVpnActiveCheck;
  note: string;
}

export interface UiVpnControlState {
  generation: number;
  requestId: string;
  desiredAction: DesiredVpnAction;
  phase: Stage1ProbePhase;
  connectionStateMirror: ConnectionState;
  authorizationGranted: boolean | null;
  activeSplitMode: SplitTunnelMode;
  stopConfirmedBySystem: boolean;
  lastErrorCode: number;
  lastErrorMessage: string;
  updatedAtMs: number;
  note: string;
}

export interface FdBreakdownSnapshot {
  total: number;
  socketTotal: number;
  tcpSockets: number;
  udpSockets: number;
  unixSockets: number;
  netlinkSockets: number;
  otherSockets: number;
  pipe: number;
  anonInodeEventpoll: number;
  anonInodeOther: number;
  devNode: number;
  regularFile: number;
  regularAppSandbox?: number;
  regularSystem?: number;
  regularProcSys?: number;
  regularTmpMem?: number;
  regularOther?: number;
  other: number;
}

export interface ConnectionKindStatsSnapshot {
  created: number;
  closed: number;
  active: number;
  maxLiveAgeMs: number;
  maxIdleAgeMs?: number;
  idleOver5mActive?: number;
  closedNormal: number;
  closedNetworkReset: number;
  closedOffline: number;
  closedTimeout: number;
  closedReset: number;
  closedCoreStop: number;
}

export interface ConnectionLifecycleSnapshot {
  activeTotal: number;
  stream: ConnectionKindStatsSnapshot;
  packet: ConnectionKindStatsSnapshot;
  flow: ConnectionKindStatsSnapshot;
  halfClosedActive: number;
  staleReclaimed: number;
}

/**
 * accepted: the core took the request. It can still find a running transfer, or nothing to give back: see MemoryReliefSnapshot.
 * refused: not now. too_soon: right after an earlier one. in_use: the screen is on, or returning memory is switched off.
 * not_ready: no core runs at this moment.
 */
export type MemoryWarningOutcome = 'accepted' | 'refused' | 'too_soon' | 'in_use' | 'not_ready';

/** What the system's low-memory warnings to this VPN process led to. Counts, times and fixed words only. */
export interface MemoryWarningRecord {
  count: number;
  criticalCount: number;
  acceptedCount: number;
  lastAtMs: number;
  lastCritical: boolean;
  lastOutcome: MemoryWarningOutcome;
  /** How often the core had returned memory before the last accepted warning. A lock returns memory too, so more than that proves nothing. */
  releasesBefore: number;
}

/** Why the core left the memory alone after a warning, counted since the process began. */
export interface MemoryReliefSkips {
  busy: number;
  noSession: number;
  disabled: number;
  awake: number;
  transfer: number;
  recent: number;
  nothing: number;
}

/** One cheap look at the process around a release. */
export interface HeldMemorySnapshot {
  anonBytes: number;
  fileBytes: number;
  swapBytes: number;
  returnableBytes: number;
}

/** What the core itself did about the warnings that reached it. A release by a lock is counted apart, in powerReleases. */
export interface MemoryReliefSnapshot {
  requests: number;
  queued: number;
  released: number;
  powerReleases: number;
  skipped: MemoryReliefSkips;
  /** queued, releasing, released, or the reason for leaving it. Empty: no warning came. */
  lastResult: string;
  lastAtMs: number;
  lastReleasedAtMs: number;
  lastTookUs: number;
  before: HeldMemorySnapshot;
  after: HeldMemorySnapshot;
}

/** What the resident memory of the VPN process consists of. The system can drop file pages at any time; anonymous ones are its own. */
export interface ProcessMemorySnapshot {
  anonBytes: number;
  fileBytes: number;
  sharedBytes: number;
  swapBytes: number;
  /** The most that was ever resident since the process began. */
  peakBytes: number;
  /** About the core's share of anonBytes and swapBytes together, but for some 3 MiB of its library. */
  goBytes?: number;
}

export type VpnProcessLinkState = 'none' | 'asked' | 'held';

/** The connection from the page's process to the VPN process (VpnProcessLink), as numbers and fixed words. */
export interface VpnProcessLinkReport {
  state: VpnProcessLinkState;
  /** How often in a row the system said no, or cut it again within a minute, in this session. */
  refusals: number;
  /** How often it was cut since the app was opened, by the system or with the end of the VPN process. */
  losses: number;
  /** The system's code for the latest refusal. 0: there was none. */
  lastCode: number;
}

/** Whether the page should hold a long-running task: ask for one, keep what there is for a while, or give it back. */
export type BackgroundKeepWish = 'hold' | 'linger' | 'release';
export type BackgroundKeepState = 'idle' | 'asking' | 'held' | 'suspended' | 'removed' | 'cancelled' | 'refused';
export type BackgroundKeepType = 'none' | 'computing' | 'transfer';

/** The traffic of 「后台保活」 since the VPN process began this session (KeepTraffic). */
export interface KeepTrafficReport {
  runs: number;
  /** Those of them that ended early, or came to nothing. */
  failures: number;
  bytes: number;
  /** When the latest one ended. 0: there was none. */
  lastAtMs: number;
  /** The system's code for the latest one, -1 if the answers stopped, 0 if all of it passed. */
  lastCode: number;
}

/** The long-running task of the page's process (BackgroundKeepService), as numbers and fixed words. Counts since it began. */
export interface BackgroundKeepReport {
  state: BackgroundKeepState;
  type: BackgroundKeepType;
  changedAtMs: number;
  asks: number;
  suspensions: number;
  /** Ended by the user, who removed its notice. */
  removals: number;
  /** Ended by the system. */
  cancellations: number;
  /** The system's code for the latest refusal. 0: there was none. */
  lastCode: number;
  /** The system's number for why it was last suspended or ended. 0: it never was. */
  lastReason: number;
}

/** What the settings page tells of 「后台保活」. */
export interface BackgroundKeepView {
  state: BackgroundKeepState;
  type: BackgroundKeepType;
  lastCode: number;
  lastReason: number;
  connected: boolean;
  /** Without the task, because the user wants no notice of the system. */
  quiet: boolean;
  /** null: the VPN process has not said anything about it. */
  traffic: KeepTrafficReport | null;
}

export interface ExtensionCoreMetrics {
  sessionId: number;
  toolchainPatchId?: string;
  running: boolean;
  tunChannelAlive?: boolean;
  uptimeMs: number;
  tunInterface: string;
  tunRxBytes: number;
  tunTxBytes: number;
  tunRxPackets: number;
  tunTxPackets: number;
  tunRxErrors: number;
  tunTxErrors: number;
  tunRxDrops: number;
  tunTxDrops: number;
  activeConnections: number;
  connectionLifecycle?: ConnectionLifecycleSnapshot;
  routingDecisions?: CoreRoutingDecisionCounts;
  startCount?: number;
  startFailureCount?: number;
  stopCount?: number;
  protectSuccess: number;
  protectFailure: number;
  heapAllocBytes: number;
  heapSysBytes: number;
  processRssBytes?: number;
  processMemory?: ProcessMemorySnapshot;
  /** The system's own figure for who goes first when memory runs short: the higher, the sooner. */
  oomScoreAdj?: number;
  /** Whether another process, usually the page's, is connected to the VPN process, and when that last changed. */
  heldByClient?: boolean;
  clientChangedAtMs?: number;
  /** Absent before the first run. */
  keepTraffic?: KeepTrafficReport;
  numGoroutine: number;
  numGc: number;
  numForcedGc?: number;
  gcPauseTotalNs?: number;
  gcCpuFraction?: number;
  forcedFreeOsCount?: number;
  freeOsDebouncedCount?: number;
  effectivePowerMode?: string;
  baseMemLimitMb?: number;
  memLimitMb: number;
  effectiveGoGc?: number;
  powerScenario?: string;
  thermalLevel?: number;
  openFdCount: number;
  fdBreakdown?: FdBreakdownSnapshot;
  rawNetworkEvents?: number;
  networkSwitches?: number;
  coreResetCount?: number;
  routerResetCount?: number;
  interfaceResetCount?: number;
  interfaceRefreshCount?: number;
  interfaceEnumCount?: number;
  interfaceAddrQueryCount?: number;
  interfaceRefreshSkipped?: number;
  lastInterfaceCount?: number;
  offlineDialAborts?: number;
  lastErrorCode?: string;
  memoryWarnings?: MemoryWarningRecord;
  memoryRelief?: MemoryReliefSnapshot;
  nodeFailover?: NodeFailoverReport;
  sampledAtMs: number;
}

export type UiRuntimeCommandAction = 'SYNC_METRICS' | 'UPDATE_POWER_MODE' | 'RESET_NETWORK' | 'TRIGGER_GRADED_RECOVERY' | 'CONFIRM_BUSINESS_RECOVERY' | 'UPDATE_AUTO_RECONNECT';

export interface UiRuntimeCommand {
  seq: number;
  uiInstanceId?: string;
  generation: number;
  action: UiRuntimeCommandAction;
  powerMode?: string;
  uiVisible?: boolean;
  allowFreeOsMemory?: boolean;
  userLowPowerMode?: boolean;
  userBaseMemLimitMb?: number;
  autoReconnectEnabled?: boolean;
  prefsRevision?: number;
  netType?: string;
  netId?: number;
  netAvailable?: boolean;
  recoveryReason?: string;
  recoveryErrorCode?: string;
  verifiedAtMs?: number;
  baselineCapturedAtMs?: number;
  coreSessionId?: number;
  networkEpoch?: number;
  recoveryEpisodeId?: number;
  recoveryActionId?: number;
  updatedAtMs: number;
}

export interface RuntimePreferenceSnapshot {
  schemaVersion: number;
  generation: number;
  prefsRevision: number;
  uiInstanceId: string;
  updatedAtMs: number;
  userLowPowerMode: boolean;
  userBaseMemLimitMb: number;
  autoReconnectEnabled: boolean;
  allowBackgroundRun: boolean;
  allowFreeOsMemoryOnDrop: boolean;
  uiVisible: boolean;
  /**
   * The nodes of this generation's document the user allows, by their names there and separated by commas; '' keeps the node
   * in use whatever happens. Absent: all of them, or what the request says.
   */
  failoverNodes?: string;
  /** 「后台保活」: the VPN process makes some traffic every half hour. Absent: nobody has said so. */
  keepTraffic?: boolean;
}

export interface RuntimePreferencePatch {
  generation?: number;
  uiInstanceId?: string;
  userLowPowerMode?: boolean;
  userBaseMemLimitMb?: number;
  autoReconnectEnabled?: boolean;
  allowBackgroundRun?: boolean;
  allowFreeOsMemoryOnDrop?: boolean;
  uiVisible?: boolean;
  failoverNodes?: string;
  keepTraffic?: boolean;
}

export interface RuntimePreferenceWriteResult {
  ok: boolean;
  snapshot: RuntimePreferenceSnapshot;
  errorMessage: string;
}

export interface CriticalCommandQueueDocument {
  schemaVersion: number;
  generation: number;
  entries: Array<UiRuntimeCommand>;
  updatedAtMs: number;
}

export interface CommandEnqueueResult {
  ok: boolean;
  duplicate: boolean;
  droppedOldest: boolean;
  queueLength: number;
  rejectedReason?: string;
  errorMessage: string;
}

export interface RuntimeCommandReceipt {
  seq: number;
  uiInstanceId: string;
  generation: number;
  action: string;
  outcome: 'accepted' | 'rejected';
  reason: string;
  handledAtMs: number;
}

export interface ExtensionRecoverySummary {
  episodeId: number;
  /** Last L3 released or timed out offline. This is not a live TUN or an in-flight operation. */
  pausedRebuildOperationId?: number;
  actionId?: number;
  lastRecoveryCompletedAtMs?: number;
  lastRecoveryNetworkEpoch?: number;
  pendingRebuildOpId?: number;
  rejectedConfirmCount?: number;
  episodeStage: string;
  hasActiveFault: boolean;
  l1Calls: number;
  l2Calls: number;
  l3Calls: number;
  l4Calls: number;
  episodesRecovered: number;
  rateLimitedCount: number;
  lastTriggerReason: string;
  lastFailureReason: string;
}

export type Ipv6TunnelCoverageState =
  | 'disabled_ipv4_only'
  | 'enabled_attached'
  | 'unsupported_by_device'
  | 'unknown';

/**
 * Persisted BEFORE an L3 recovery tears down the old TUN, so a foreground OS check that sees
 * NO_VPN in the gap before the new create() callback can tell "same generation is rebuilding"
 * apart from "tunnel vanished". Bounded by `deadlineAtMs`: an expired marker protects nothing.
 */
/** Upper bound for one L3 rebuild window: the executor's 45 s rebuild timeout plus write slack. */
export const TUNNEL_REBUILD_MARKER_TTL_MS: number = 50000;

export interface TunnelRebuildMarker {
  generation: number;
  operationId: number;
  startedAtMs: number;
  deadlineAtMs: number;
}

export interface ExtensionRuntimeSnapshot {
  generation: number;
  requestId: string;
  lifecycleState: ExtensionLifecycleState;
  phase: Stage1ProbePhase;
  connectionStateMirror: ConnectionState;
  dataPlaneAttached: boolean;
  coreRunning?: boolean;
  tunFd: number;
  previousTunFd: number;
  tunMtu?: number;
  /** Whether the OS VpnConfig created for this session actually enabled IPv6 (acceptIpv6). */
  appliedAcceptIpv6?: boolean;
  /** Authoritative IPv6 tunnel coverage state for this session (never inferred from rule pack alone). */
  ipv6CoverageState?: Ipv6TunnelCoverageState;
  /** Monotonic sample sequence incremented each time Extension persists fresh core metrics. */
  metricsSampleSeq?: number;
  protectProcessNetStatus: string;
  activeSplitMode: SplitTunnelMode;
  appliedSplitCount: number;
  appliedTrustedApplications?: Array<string>;
  appliedScopeFingerprint?: string;
  appliedRoutingPolicy?: 'designated_only' | 'overseas_proxy' | 'global_proxy';
  appliedScopeSummary?: string;
  /** Monotonic revision from ui_runtime_prefs.json most recently applied by Extension for this session. */
  appliedPrefsRevision?: number;
  /** User low-power preference currently active in Extension (independent of transient thermal throttling). */
  appliedUserLowPowerMode?: boolean;
  /** Auto-reconnect preference currently active in Extension. */
  appliedAutoReconnectEnabled?: boolean;
  /** Sequence number of the last one-shot UiRuntimeCommand handled by Extension in this session. */
  lastHandledCmdSeq?: number;
  /** Action name of the last one-shot UiRuntimeCommand handled by Extension in this session. */
  lastHandledCmdAction?: string;
  /** Bounded recent accept/reject receipts for critical one-shot commands. */
  lastCommandReceipts?: Array<RuntimeCommandReceipt>;
  extensionAlive: boolean;
  destroyResult: VpnDestroyResult;
  lastErrorCode: number;
  lastErrorMessage: string;
  coreErrorCode?: string;
  networkEpoch?: number;
  coreMetrics?: ExtensionCoreMetrics;
  recoverySummary?: ExtensionRecoverySummary;
  /** Present only while a bounded same-generation L3 TUN rebuild is tearing down / recreating the tunnel. */
  rebuildMarker?: TunnelRebuildMarker;
  updatedAtMs: number;
  note: string;
}

/**
 * Typed read-only compatibility view for legacy extension_snapshot.json files that wrote
 * `recentCommandReceipts` instead of canonical `lastCommandReceipts`.
 * Writers MUST always populate canonical `lastCommandReceipts`.
 */
export interface LegacyExtensionSnapshotCompat extends ExtensionRuntimeSnapshot {
  recentCommandReceipts?: Array<RuntimeCommandReceipt>;
}

export interface ProbeEvent {
  id: string;
  timestampMs: number;
  occurredAtMs?: number;
  receivedAtMs?: number;
  category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system';
  source: 'ui' | 'extension' | 'system';
  level: 'info' | 'warn' | 'error';
  code: number;
  message: string;
}

export interface AppVisibilityItem {
  name: string;
  queryTarget: string;
  method: 'getBundleInfoForSelf' | 'canOpenLink' | 'privilegedListCheck';
  supported: boolean;
  outcome: AppVisibilityOutcome;
  errorCode: number;
  statusText: string;
}

export interface NetworkEventRecord {
  timestampMs: number;
  source: 'ui' | 'extension';
  eventType: string;
  bearerTypes: Array<string>;
  netId: number;
  detail: string;
}

export interface PowerSnapshot {
  sampledAtMs: number;
  batterySOC: number;
  batteryTemperatureC: number;
  chargingStatus: number;
  powerMode: number;
  powerModeLabel: string;
  thermalLevel?: number;
  isScreenActive: boolean;
  osFullName: string;
  sdkApiVersion: number;
}

export interface Stage1Report {
  reportVersion: string;
  generatedAtMs: number;
  disclaimer: string;
  selfBundleName: string;
  vpnSnapshot: VpnProbeSnapshot;
  powerSnapshot: PowerSnapshot | null;
  appVisibilityChecks: Array<AppVisibilityItem>;
  networkEvents: Array<NetworkEventRecord>;
  events: Array<ProbeEvent>;
}

export class StateTransitionGuard {
  public static canTransition(fromState: ConnectionState, toState: ConnectionState): boolean {
    if (fromState === toState) {
      return true;
    }
    switch (fromState) {
      case ConnectionState.DISCONNECTED:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.FAILED;
      case ConnectionState.CONNECTING:
        return toState === ConnectionState.CONNECTED ||
          toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.RETRYING ||
          toState === ConnectionState.FAILED ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.CONNECTED:
        return toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.RETRYING ||
          toState === ConnectionState.FAILED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.RETRYING:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.CONNECTED ||
          toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.FAILED ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.DISCONNECTING:
        return toState === ConnectionState.DISCONNECTED ||
          toState === ConnectionState.FAILED;
      case ConnectionState.FAILED:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.ACTION_REQUIRED:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.DISCONNECTED;
      default:
        return false;
    }
  }
}

export function createIdleVpnSnapshot(): VpnProbeSnapshot {
  const snapshot: VpnProbeSnapshot = {
    phase: Stage1ProbePhase.IDLE,
    connectionStateMirror: ConnectionState.DISCONNECTED,
    dataPlaneAttached: false,
    requestId: '',
    generation: 0,
    updatedAtMs: 0,
    tunFd: -1,
    previousTunFd: -1,
    protectProcessNetStatus: 'not_tested',
    authorizationGranted: null,
    lastErrorCode: 0,
    lastErrorMessage: '',
    activeSplitMode: SplitTunnelMode.ALL_APPS,
    appliedSplitCount: 0,
    extensionAlive: false,
    note: 'Probe idle. No proxy core attached.'
  };
  return snapshot;
}

export function createDefaultUiControlState(): UiVpnControlState {
  const state: UiVpnControlState = {
    generation: 0,
    requestId: '',
    desiredAction: DesiredVpnAction.NONE,
    phase: Stage1ProbePhase.IDLE,
    connectionStateMirror: ConnectionState.DISCONNECTED,
    authorizationGranted: null,
    activeSplitMode: SplitTunnelMode.ALL_APPS,
    stopConfirmedBySystem: false,
    lastErrorCode: 0,
    lastErrorMessage: '',
    updatedAtMs: 0,
    note: 'UI control idle.'
  };
  return state;
}

export function createDefaultExtensionSnapshot(): ExtensionRuntimeSnapshot {
  const snap: ExtensionRuntimeSnapshot = {
    generation: 0,
    requestId: '',
    lifecycleState: ExtensionLifecycleState.IDLE,
    phase: Stage1ProbePhase.IDLE,
    connectionStateMirror: ConnectionState.DISCONNECTED,
    dataPlaneAttached: false,
    tunFd: -1,
    previousTunFd: -1,
    protectProcessNetStatus: 'not_tested',
    activeSplitMode: SplitTunnelMode.ALL_APPS,
    appliedSplitCount: 0,
    extensionAlive: false,
    destroyResult: VpnDestroyResult.NONE,
    lastErrorCode: 0,
    lastErrorMessage: '',
    updatedAtMs: 0,
    note: 'Extension runtime idle.'
  };
  return snap;
}

export function createDefaultRuntimePreferenceSnapshot(): RuntimePreferenceSnapshot {
  const prefs: RuntimePreferenceSnapshot = {
    schemaVersion: 1,
    generation: 0,
    prefsRevision: 0,
    uiInstanceId: '',
    updatedAtMs: 0,
    userLowPowerMode: false,
    userBaseMemLimitMb: 40,
    autoReconnectEnabled: true,
    allowBackgroundRun: true,
    allowFreeOsMemoryOnDrop: true,
    uiVisible: true
  };
  return prefs;
}
