import type { BridgeIoStats } from '../common/EventLogBuffer';
import type {
  BackgroundKeepReport,
  ConnectionKindStatsSnapshot,
  ConnectionLifecycleSnapshot,
  ExtensionCoreMetrics,
  FdBreakdownSnapshot,
  HeldMemorySnapshot,
  KeepTrafficReport,
  MemoryReliefSkips,
  MemoryReliefSnapshot,
  MemoryWarningRecord,
  PowerSnapshot,
  ProcessMemorySnapshot,
  VpnProcessLinkReport
} from '../common/ProbeModels';
import type { AppKilledDiagnosticRecord } from '../common/SystemDiagnosticsParser';
import type { Stage2DiagnosticReport, Stage2NativeProbeSummary } from './ConnectionController';
import type {
  EndToEndEvidence,
  FakeConnectionAssessment,
  HostAppEvidence,
  LayeredConnectionEvidence,
  SingBoxCoreEvidence,
  TunForwardingEvidence,
  VpnServiceEvidence
} from './ConnectionDiagnostics';
import type { NotificationPublishStatus } from './ConnectionNotificationService';
import type { ConnectionStateSnapshot, StateTransitionRecord } from './ConnectionStateMachine';
import { BackupBoundedStreamIo } from './EncryptedBackupService';
import type { BackupBoundedIoResult } from './EncryptedBackupService';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';
import type { NativeLibraryProbeResult, NativePhysicalNetResult } from './NativeCoreAdapter';
import type {
  CoreRuntimeMetricsSnapshot,
  NodeFailoverReport,
  OverheadAttributionSnapshot,
  StabilityTelemetrySnapshot
} from './TelemetryMetrics';
import type { TrafficRateSample } from './TrafficRateTracker';
import type { SystemEndReconnectReport } from './SystemEndReconnectPolicy';
import type { VpnLossRecord } from './VpnLossTracker';

/** Page preview only. The saved file always holds the complete report. */
export const DIAGNOSTICS_PREVIEW_MAX_CHARS: number = 1400;
/** Ceiling for one saved report; the allowlisted report is normally a few KB. */
export const DIAGNOSTICS_REPORT_MAX_BYTES: number = 512 * 1024;
export const DIAGNOSTICS_REPORT_KIND: string = 'linkflow-diagnostics';
export const DIAGNOSTICS_REPORT_SCHEMA_VERSION: string = '2.0.0';

const MAX_TRANSITIONS: number = 20;
const MAX_REASON_CODES: number = 20;
const MAX_RECOVERY_SAMPLES: number = 40;

/** What is never written into a report, stated in the report itself. */
export const DIAG_EXCLUDED_CATEGORIES: Array<string> = [
  'server_addresses',
  'credentials',
  'device_identifiers',
  'app_lists',
  'visited_content'
];

// State names allowed in a report. A tested drift guard keeps them equal to the real enums / unions.
export const DIAG_CONNECTION_STATES: Array<string> = [
  'DISCONNECTED', 'CONNECTING', 'CONNECTED', 'DISCONNECTING', 'RETRYING', 'FAILED', 'ACTION_REQUIRED'
];
export const DIAG_PROBE_PHASES: Array<string> = [
  'IDLE', 'REQUESTING_AUTH', 'AUTH_DENIED', 'TUN_PROBE_ACTIVE', 'STOPPING', 'ERROR'
];
export const DIAG_IPV6_COVERAGE_STATES: Array<string> = [
  'disabled_ipv4_only', 'enabled_attached', 'unsupported_by_device', 'unknown'
];
export const DIAG_HOST_APP_STATES: Array<string> = [
  'FOREGROUND', 'UI_HIDDEN', 'BACKGROUND', 'UI_FROZEN', 'LAUNCHER_PROCESS_EXITED', 'VPN_EXT_RECLAIMED',
  'USER_FORCE_STOPPED', 'RELAUNCHED', 'CRASH_DETECTED'
];
export const DIAG_TUN_OBSERVATION_STATES: Array<string> = ['IDLE_UNKNOWN', 'ACTIVE_FLOWING', 'DEGRADED'];
export const DIAG_E2E_STATUSES: Array<string> = [
  'UNTESTED', 'VERIFYING', 'VERIFIED_EXPECTED_CHANNEL', 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED',
  'VERIFY_SAMPLE_TIMEOUT', 'VERIFY_INVALIDATED', 'CHANNEL_BYPASSED', 'TARGET_ERROR', 'OFFLINE_PHYSICAL',
  'DNS_ERROR', 'TUNNEL_FAILURE'
];
export const DIAG_HEALTH_VERDICTS: Array<string> = [
  'DISCONNECTED', 'CONNECTING', 'DISCONNECTING', 'ACTION_REQUIRED', 'TUN_ACTIVE_E2E_UNVERIFIED', 'VERIFYING_E2E',
  'HEALTHY_VERIFIED', 'IDLE_UNKNOWN', 'SUSPECTED_FAKE_CONNECTION', 'PHYSICAL_OFFLINE', 'TARGET_OR_UPSTREAM_ISSUE',
  'FAILED'
];
export const DIAG_VERIFICATION_STAGES: Array<string> = [
  'DISCONNECTED', 'ESTABLISHING', 'DISCONNECTING', 'CORE_READY', 'VERIFYING', 'VERIFIED_USABLE',
  'IDLE_NO_TRAFFIC', 'CONFIRMED_STALLED', 'ACTION_REQUIRED', 'FAILED'
];

export type DiagnosticsExportStatus = 'idle' | 'saving' | 'saved' | 'cancelled' | 'failed' | 'incomplete' | 'blocked';

export type DiagnosticsExportErrorCode =
  | ''
  | 'ERR_DIAG_CANCELLED'
  | 'ERR_DIAG_PICKER'
  | 'ERR_DIAG_OPEN'
  | 'ERR_DIAG_WRITE'
  | 'ERR_DIAG_SHORT_WRITE'
  | 'ERR_DIAG_SIZE_MISMATCH'
  | 'ERR_DIAG_TOO_LARGE'
  | 'ERR_DIAG_EMPTY'
  | 'ERR_DIAG_PARSE'
  | 'ERR_DIAG_FORBIDDEN_CONTENT';

export interface DiagnosticsReportBuildResult {
  ok: boolean;
  errorCode: DiagnosticsExportErrorCode;
  /** Complete allowlisted report, pretty-printed. Empty unless `ok`. */
  fullJson: string;
  /** Text for the page preview only; equals `fullJson` when it is short enough. */
  previewText: string;
  previewTruncated: boolean;
  byteLength: number;
  /** Names of the last-line rules that fired (never the matched values). */
  blockedReasons: Array<string>;
}

export interface DiagnosticsFileSaveResult {
  status: DiagnosticsExportStatus;
  errorCode: DiagnosticsExportErrorCode;
  /** File name shown to the user; never written into the report. */
  displayFileName: string;
  bytesExpected: number;
  bytesWritten: number;
}

export interface DiagnosticsReportTransition {
  atMs: number;
  generation: number;
  from: string;
  to: string;
  errorCode: string;
}

export interface DiagnosticsReportConnection {
  state: string;
  generation: number;
  tunFd: number;
  coreRunning: boolean;
  dataPlaneVerified: boolean;
  errorCode: string;
  updatedAtMs: number;
  connectedSinceMs: number;
  recentTransitions: Array<DiagnosticsReportTransition>;
}

export interface DiagnosticsReportHostApp {
  state: string;
  uiVisible: boolean;
  lastTransitionMs: number;
}

export interface DiagnosticsReportVpnService {
  authorization: string;
  extensionAlive: boolean;
  phase: string;
  tunFd: number;
  previousTunFd: number;
  ipv6CoverageState: string;
}

export interface DiagnosticsReportCoreLayer {
  loaded: boolean;
  running: boolean;
  sessionId: number;
  lastErrorCode: string;
}

export interface DiagnosticsReportTunForwarding {
  rxBytes: number;
  txBytes: number;
  rxDeltaBytes: number;
  txDeltaBytes: number;
  errorCount: number;
  dropCount: number;
  observationState: string;
}

export interface DiagnosticsReportEndToEnd {
  status: string;
  latencyMs: number;
  checkedAtMs: number;
  usedDirectFallback: boolean;
  corroboratedByTunDelta: boolean;
  independentEgressConfirmed: boolean;
}

export interface DiagnosticsReportHealth {
  verdict: string;
  verificationStage: string;
  fakeConnectionSuspected: boolean;
  shouldTriggerBoundedRecovery: boolean;
}

export interface DiagnosticsReportLayers {
  capturedAtMs: number;
  overallState: string;
  hostApp: DiagnosticsReportHostApp;
  vpnService: DiagnosticsReportVpnService;
  core: DiagnosticsReportCoreLayer;
  tunForwarding: DiagnosticsReportTunForwarding;
  endToEnd: DiagnosticsReportEndToEnd;
  health: DiagnosticsReportHealth;
}

export interface DiagnosticsReportTraffic {
  rxBytes: number;
  txBytes: number;
  rxDeltaBytes: number;
  txDeltaBytes: number;
  rxRateBps: number;
  txRateBps: number;
  sampledAtMs: number;
  coreSessionId: number;
  counterEpochChanged: boolean;
}

export interface DiagnosticsReportNotification {
  permissionGranted: boolean;
  active: boolean;
  lastErrorCode: number;
}

export interface DiagnosticsReportReasonCount {
  code: string;
  count: number;
}

export interface DiagnosticsReportOverhead {
  appLayerHeartbeatCount: number;
  coreAutoProbeCount: number;
  appActiveProbeCount: number;
  userBusinessRxBytes: number;
  userBusinessTxBytes: number;
}

export interface DiagnosticsReportIoStats {
  snapshotWritesExecuted: number;
  snapshotWritesSkipped: number;
  logBatchFlushes: number;
  logEventsBuffered: number;
  logEventsFlushed: number;
  incrementalReads: number;
  fullReads: number;
}

/** What the resident memory consists of. 0: the system did not tell. */
export interface DiagnosticsReportProcessMemory {
  anonBytes: number;
  fileBytes: number;
  sharedBytes: number;
  swapBytes: number;
  peakBytes: number;
  goBytes: number;
}

export interface DiagnosticsReportMemoryWarnings {
  count: number;
  criticalCount: number;
  acceptedCount: number;
  lastAtMs: number;
  lastCritical: boolean;
  lastOutcome: string;
  releasesBefore: number;
}

export interface DiagnosticsReportHeldMemory {
  anonBytes: number;
  fileBytes: number;
  swapBytes: number;
  returnableBytes: number;
}

/** What the core did about the warnings. released: by a warning. powerReleases: by a lock. */
export interface DiagnosticsReportMemoryRelief {
  requests: number;
  queued: number;
  released: number;
  powerReleases: number;
  skippedBusy: number;
  skippedNoSession: number;
  skippedDisabled: number;
  skippedAwake: number;
  skippedTransfer: number;
  skippedRecent: number;
  skippedNothing: number;
  lastResult: string;
  lastAtMs: number;
  lastReleasedAtMs: number;
  lastTookUs: number;
  before: DiagnosticsReportHeldMemory | null;
  after: DiagnosticsReportHeldMemory | null;
}

/** The latest session that ended without the user or LinkFlow ending it, with the last figures of its process. */
export interface DiagnosticsReportVpnLoss {
  cause: string;
  systemReason: string;
  lastAliveAtMs: number;
  endedAtMs: number;
  noticedAtMs: number;
  noticeReceivedAtMs: number;
  sampledAtMs: number;
  /** How old those figures were when the process ended, -1 while either time is unknown. */
  sampleAgeAtEndMs: number;
  processRssBytes: number;
  processMemory: DiagnosticsReportProcessMemory | null;
  /** The system's own figure for who goes first when memory runs short: the higher, the sooner. As of the sample. */
  oomScoreAdj: number;
  /** Whether the page's process was connected at the end, and when that last changed. */
  heldByClient: boolean | null;
  clientChangedAtMs: number;
  /** How often 「后台保活」 had made its traffic, and when last. */
  trafficRuns: number;
  lastTrafficAtMs: number;
  heapAllocBytes: number;
  openFdCount: number;
  activeConnections: number;
  forcedFreeOsCount: number;
  memoryWarnings: DiagnosticsReportMemoryWarnings | null;
  memoryRelief: DiagnosticsReportMemoryRelief | null;
}

export interface DiagnosticsReportStability {
  collectedAtMs: number;
  sessionStartCount: number;
  connectedSuccessCount: number;
  disconnectCount: number;
  unplannedDisconnectCount: number;
  reconnectAttemptCount: number;
  reconnectSuccessCount: number;
  autoRecoverySuccessCount: number;
  fakeConnectionDetectedCount: number;
  manualInterventionCount: number;
  networkSwitchCount: number;
  serviceReclaimCount: number;
  authDeniedCount: number;
  activeSessionUptimeMs: number;
  continuousTunnelUptimeMs: number;
  postRecoveryUptimeMs: number;
  lastMetricsSampledAtMs: number;
  cumulativeConnectedDurationMs: number;
  longestOutageMs: number;
  lastEndToEndLatencyMs: number;
  recoveryDurationsMs: Array<number>;
  lastDisconnectReasonCode: string;
  disconnectReasons: Array<DiagnosticsReportReasonCount>;
  otherDisconnectReasonCount: number;
  appKilledCount: number;
  appKilledDelayedCount: number;
  lastVpnLoss: DiagnosticsReportVpnLoss | null;
  /** Battery lines can name apps, so only how many there were is reported. */
  batteryUsageSummaryCount: number;
  appEventMarkerCount: number;
  overhead: DiagnosticsReportOverhead;
  ioStats: DiagnosticsReportIoStats | null;
}

export interface DiagnosticsReportPower {
  sampledAtMs: number;
  batterySOC: number;
  batteryTemperatureC: number;
  chargingStatus: number;
  powerMode: number;
  thermalLevel: number;
  isScreenActive: boolean;
  sdkApiVersion: number;
}

export interface DiagnosticsReportFdBreakdown {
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
  regularAppSandbox: number;
  regularSystem: number;
  regularProcSys: number;
  regularTmpMem: number;
  regularOther: number;
  other: number;
}

export interface DiagnosticsReportConnKind {
  created: number;
  closed: number;
  active: number;
  maxLiveAgeMs: number;
  maxIdleAgeMs: number;
  idleOver5mActive: number;
  closedNormal: number;
  closedNetworkReset: number;
  closedOffline: number;
  closedTimeout: number;
  closedReset: number;
  closedCoreStop: number;
}

export interface DiagnosticsReportConnections {
  activeTotal: number;
  halfClosedActive: number;
  staleReclaimed: number;
  stream: DiagnosticsReportConnKind;
  packet: DiagnosticsReportConnKind;
  flow: DiagnosticsReportConnKind;
}

/** What the core did about a node that failed. The nodes themselves are only counted: 0 is the one the user selected. */
export interface DiagnosticsReportNodeFailover {
  inUse: number;
  backups: number;
  changes: number;
  trials: number;
  alarms: number;
  nobody: number;
  lastReason: string;
  lastAtMs: number;
}

/** -1 in a number field means "not reported by this build of the core". */
export interface DiagnosticsReportCoreRuntime {
  sessionId: number;
  running: boolean;
  tunChannelAlive: boolean | null;
  uptimeMs: number;
  toolchainPatchId: string;
  tunRxBytes: number;
  tunTxBytes: number;
  tunRxPackets: number;
  tunTxPackets: number;
  tunRxErrors: number;
  tunTxErrors: number;
  tunRxDrops: number;
  tunTxDrops: number;
  activeConnections: number;
  openFdCount: number;
  startCount: number;
  startFailureCount: number;
  stopCount: number;
  rawNetworkEvents: number;
  networkSwitches: number;
  coreResetCount: number;
  routerResetCount: number;
  interfaceResetCount: number;
  interfaceRefreshCount: number;
  interfaceEnumCount: number;
  interfaceAddrQueryCount: number;
  interfaceRefreshSkipped: number;
  lastInterfaceCount: number;
  protectSuccess: number;
  protectFailure: number;
  offlineDialAborts: number;
  heapAllocBytes: number;
  heapSysBytes: number;
  processRssBytes: number;
  processMemory: DiagnosticsReportProcessMemory | null;
  oomScoreAdj: number;
  heldByClient: boolean | null;
  clientChangedAtMs: number;
  numGoroutine: number;
  numGc: number;
  numForcedGc: number;
  gcPauseTotalNs: number;
  gcCpuFraction: number;
  forcedFreeOsCount: number;
  freeOsDebouncedCount: number;
  baseMemLimitMb: number;
  memLimitMb: number;
  effectiveGoGc: number;
  thermalLevel: number;
  effectivePowerMode: string;
  powerScenario: string;
  memoryWarnings: DiagnosticsReportMemoryWarnings | null;
  memoryRelief: DiagnosticsReportMemoryRelief | null;
  nodeFailover: DiagnosticsReportNodeFailover | null;
  lastErrorCode: string;
  fdBreakdown: DiagnosticsReportFdBreakdown | null;
  connections: DiagnosticsReportConnections | null;
}

/** The connection that keeps the VPN process from being the first to go when memory runs short. */
export interface DiagnosticsReportBackgroundKeep {
  enabled: boolean;
  /** Without the system's task, and so without its notice. */
  quiet: boolean;
  state: string;
  type: string;
  changedAtMs: number;
  asks: number;
  suspensions: number;
  removals: number;
  cancellations: number;
  lastCode: number;
  lastReason: number;
  /** Of the VPN process, since it began. */
  trafficRuns: number;
  trafficFailures: number;
  trafficBytes: number;
  lastTrafficAtMs: number;
  lastTrafficCode: number;
}

export interface DiagnosticsReportVpnProcessLink {
  state: string;
  refusals: number;
  losses: number;
  lastCode: number;
}

/** How often a VPN that the system ended for memory has come back by itself, and why the last one has not. */
export interface DiagnosticsReportReconnect {
  started: number;
  connected: number;
  lastEndedAtMs: number;
  lastStartedAtMs: number;
  lastConnectedAtMs: number;
  lastInBackground: boolean;
  lastResult: string;
}

export interface DiagnosticsReportNativeProbe {
  probedAtMs: number;
  coreOk: boolean;
  coreLoaded: boolean;
  coreLinked: boolean;
  coreVersion: string;
  coreErrorCode: string;
  physicalOk: boolean;
  physicalValidated: boolean;
  physicalBearer: string;
  physicalErrorCode: number;
}

/**
 * The ONLY shape a saved report can have. Every field is a number, a boolean, a known state name or a
 * strictly checked code. Free text (reasons, summaries, messages, routes, markers) is never copied,
 * because it can carry addresses, app names or visited content.
 */
export interface DiagnosticsUserReport {
  reportKind: string;
  schemaVersion: string;
  generatedAtMs: number;
  exportedAtMs: number;
  excludedCategories: Array<string>;
  connection: DiagnosticsReportConnection;
  layers: DiagnosticsReportLayers;
  traffic: DiagnosticsReportTraffic;
  notification: DiagnosticsReportNotification;
  stability: DiagnosticsReportStability;
  power: DiagnosticsReportPower | null;
  coreRuntime: DiagnosticsReportCoreRuntime | null;
  vpnProcessLink: DiagnosticsReportVpnProcessLink | null;
  backgroundKeep: DiagnosticsReportBackgroundKeep | null;
  reconnectAfterSystemEnd: DiagnosticsReportReconnect | null;
  nativeProbe: DiagnosticsReportNativeProbe | null;
  configCheck: string;
}

interface ForbiddenRule {
  name: string;
  pattern: RegExp;
}

// Last-line check over every string VALUE of the finished report. With the allowlist above it should
// never fire; if it does, saving stops instead of writing something that looks like an identifier.
const FORBIDDEN_RULES: Array<ForbiddenRule> = [
  { name: 'url', pattern: /[A-Za-z][A-Za-z0-9+.-]*:\/\// },
  { name: 'email', pattern: /[^\s@"]+@[^\s@"]+/ },
  { name: 'uuid', pattern: /[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/ },
  { name: 'ipv4', pattern: /(^|[^0-9.])[0-9]{1,3}(\.[0-9]{1,3}){3}($|[^0-9.])/ },
  { name: 'ipv6_or_mac', pattern: /(^|[^0-9A-Za-z])[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){2,7}($|[^0-9A-Za-z])/ },
  { name: 'domain_or_bundle', pattern: /[A-Za-z0-9_-]+\.[A-Za-z][A-Za-z0-9_-]*/ },
  { name: 'path', pattern: /[\/\\]/ },
  { name: 'long_digits', pattern: /[0-9]{9,}/ },
  { name: 'long_hex', pattern: /[0-9A-Fa-f]{16,}/ }
];

/**
 * Builds the anonymous diagnostics report the user saves, and classifies how saving went.
 *
 * Pure: no file access, no network, no timers. Input is the redacted JSON produced by
 * `ConnectionController.exportAnonymousDiagnosticsReport()`; output is a NEW object built field by
 * field from an allowlist, so anything the allowlist does not name is dropped, whatever it contains.
 * Nothing here uploads or shares the report.
 */
export class DiagnosticsReportExport {
  /**
   * A code may stay in a report only when it cannot carry an address, path, token or personal number:
   * UPPER_SNAKE or lower_snake, at most 64 characters, no run of 9+ digits (phone, IMEI) and no run of
   * 12+ hex characters (tokens, hardware IDs). System error codes (up to 8 digits) stay readable.
   */
  public static isSafeCode(value: string): boolean {
    if (value.length === 0 || value.length > 64) {
      return false;
    }
    const upper: boolean = /^[A-Z][A-Z0-9_]*$/.test(value);
    const lower: boolean = /^[a-z][a-z0-9_]*$/.test(value);
    if (!upper && !lower) {
      return false;
    }
    if (/[0-9]{9,}/.test(value)) {
      return false;
    }
    if (/[0-9A-Fa-f]{12,}/.test(value)) {
      return false;
    }
    return true;
  }

  /** Names of the last-line rules matched by any string value (field names are skipped). */
  public static findForbiddenContent(json: string): Array<string> {
    const found: Array<string> = [];
    const re: RegExp = /"((?:[^"\\]|\\.)*)"(\s*:)?/g;
    let m: RegExpExecArray | null = re.exec(json);
    while (m !== null) {
      const keyMarker: string | undefined = m[2];
      const isKey: boolean = keyMarker !== undefined && keyMarker !== null && keyMarker.length > 0;
      if (!isKey) {
        const value: string = m[1];
        for (let i = 0; i < FORBIDDEN_RULES.length; i++) {
          const rule: ForbiddenRule = FORBIDDEN_RULES[i];
          if (rule.pattern.test(value) && found.indexOf(rule.name) < 0) {
            found.push(rule.name);
          }
        }
      }
      m = re.exec(json);
    }
    return found;
  }

  public static buildFromSanitizedJson(sanitizedJson: string, nowMs: number): DiagnosticsReportBuildResult {
    if (sanitizedJson.trim().length === 0) {
      return DiagnosticsReportExport.buildFailure('ERR_DIAG_EMPTY', []);
    }
    let parsed: Stage2DiagnosticReport | null = null;
    try {
      parsed = JSON.parse(sanitizedJson) as Stage2DiagnosticReport;
    } catch (_parseErr) {
      parsed = null;
    }
    if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return DiagnosticsReportExport.buildFailure('ERR_DIAG_PARSE', []);
    }
    const report: DiagnosticsUserReport = DiagnosticsReportExport.toAllowlistedReport(parsed, nowMs);
    const fullJson: string = JSON.stringify(report, null, 2);
    const blocked: Array<string> = DiagnosticsReportExport.findForbiddenContent(fullJson);
    if (blocked.length > 0) {
      return DiagnosticsReportExport.buildFailure('ERR_DIAG_FORBIDDEN_CONTENT', blocked);
    }
    const byteLength: number = DiagnosticsReportExport.utf8ByteLength(fullJson);
    if (byteLength > DIAGNOSTICS_REPORT_MAX_BYTES) {
      return DiagnosticsReportExport.buildFailure('ERR_DIAG_TOO_LARGE', []);
    }
    const truncated: boolean = fullJson.length > DIAGNOSTICS_PREVIEW_MAX_CHARS;
    return {
      ok: true,
      errorCode: '',
      fullJson: fullJson,
      previewText: truncated ? fullJson.substring(0, DIAGNOSTICS_PREVIEW_MAX_CHARS) : fullJson,
      previewTruncated: truncated,
      byteLength: byteLength,
      blockedReasons: []
    };
  }

  public static toAllowlistedReport(raw: Stage2DiagnosticReport, nowMs: number): DiagnosticsUserReport {
    const tel: StabilityTelemetrySnapshot | null = DiagnosticsReportExport.objOf<StabilityTelemetrySnapshot>(raw.telemetry);
    return {
      reportKind: DIAGNOSTICS_REPORT_KIND,
      schemaVersion: DIAGNOSTICS_REPORT_SCHEMA_VERSION,
      generatedAtMs: DiagnosticsReportExport.num(raw.generatedAtMs),
      exportedAtMs: DiagnosticsReportExport.num(nowMs),
      excludedCategories: DIAG_EXCLUDED_CATEGORIES.slice(),
      connection: DiagnosticsReportExport.connectionOf(
        DiagnosticsReportExport.objOf<ConnectionStateSnapshot>(raw.stateSnapshot)
      ),
      layers: DiagnosticsReportExport.layersOf(DiagnosticsReportExport.objOf<LayeredConnectionEvidence>(raw.layeredEvidence)),
      traffic: DiagnosticsReportExport.trafficOf(DiagnosticsReportExport.objOf<TrafficRateSample>(raw.trafficRate)),
      notification: DiagnosticsReportExport.notificationOf(
        DiagnosticsReportExport.objOf<NotificationPublishStatus>(raw.notificationStatus)
      ),
      stability: DiagnosticsReportExport.stabilityOf(tel),
      power: tel !== null
        ? DiagnosticsReportExport.powerOf(DiagnosticsReportExport.objOf<PowerSnapshot>(tel.latestPowerSnapshot))
        : null,
      coreRuntime: tel !== null
        ? DiagnosticsReportExport.coreRuntimeOf(DiagnosticsReportExport.objOf<CoreRuntimeMetricsSnapshot>(tel.latestCoreMetrics))
        : null,
      vpnProcessLink: DiagnosticsReportExport.vpnProcessLinkOf(DiagnosticsReportExport.objOf<VpnProcessLinkReport>(raw.vpnProcessLink)),
      backgroundKeep: DiagnosticsReportExport.backgroundKeepOf(
        DiagnosticsReportExport.objOf<BackgroundKeepReport>(raw.backgroundKeep), raw.backgroundKeepEnabled === true,
        raw.backgroundKeepQuiet === true, DiagnosticsReportExport.objOf<KeepTrafficReport>(raw.keepTraffic)),
      reconnectAfterSystemEnd: DiagnosticsReportExport.reconnectOf(
        DiagnosticsReportExport.objOf<SystemEndReconnectReport>(raw.reconnectAfterSystemEnd)),
      nativeProbe: DiagnosticsReportExport.nativeProbeOf(DiagnosticsReportExport.objOf<Stage2NativeProbeSummary>(raw.nativeProbe)),
      configCheck: DiagnosticsReportExport.configCheckOf(raw.lastConfigSummary)
    };
  }

  public static checkPayloadBeforeSave(fileName: string, byteLength: number): DiagnosticsFileSaveResult | null {
    if (byteLength <= 0) {
      return DiagnosticsReportExport.failedSave(fileName, byteLength, 'ERR_DIAG_EMPTY');
    }
    if (byteLength > DIAGNOSTICS_REPORT_MAX_BYTES) {
      return DiagnosticsReportExport.failedSave(fileName, byteLength, 'ERR_DIAG_TOO_LARGE');
    }
    return null;
  }

  public static cancelledSave(fileName: string, bytesExpected: number): DiagnosticsFileSaveResult {
    return {
      status: 'cancelled',
      errorCode: 'ERR_DIAG_CANCELLED',
      displayFileName: fileName,
      bytesExpected: bytesExpected,
      bytesWritten: 0
    };
  }

  public static failedSave(
    fileName: string,
    bytesExpected: number,
    errorCode: DiagnosticsExportErrorCode
  ): DiagnosticsFileSaveResult {
    return {
      status: errorCode === 'ERR_DIAG_FORBIDDEN_CONTENT' ? 'blocked' : 'failed',
      errorCode: errorCode,
      displayFileName: fileName,
      bytesExpected: bytesExpected,
      bytesWritten: 0
    };
  }

  /**
   * Writes the whole report through bounded short-write handling, then compares the size on disk.
   * `writeChunkFn` returns the bytes written (it may throw); `readBackSizeFn` returns the size of the
   * file after flushing, or -1 / throws when it cannot be read (then the write results decide).
   */
  public static writeReportBytes(
    fileName: string,
    bytes: Uint8Array,
    writeChunkFn: (chunk: ArrayBuffer) => number,
    readBackSizeFn: () => number
  ): DiagnosticsFileSaveResult {
    const pre: DiagnosticsFileSaveResult | null = DiagnosticsReportExport.checkPayloadBeforeSave(fileName, bytes.byteLength);
    if (pre !== null) {
      return pre;
    }
    const guardedWrite = (chunk: ArrayBuffer): number => {
      try {
        return writeChunkFn(chunk);
      } catch (_writeErr) {
        return -1;
      }
    };
    const io: BackupBoundedIoResult = BackupBoundedStreamIo.writeAllBytesBounded(
      bytes,
      guardedWrite,
      DIAGNOSTICS_REPORT_MAX_BYTES
    );
    if (!io.ok) {
      if (io.errorCode === 'ERR_BACKUP_TOO_LARGE') {
        return DiagnosticsReportExport.failedSave(fileName, bytes.byteLength, 'ERR_DIAG_TOO_LARGE');
      }
      if (io.totalBytes > 0) {
        return {
          status: 'incomplete',
          errorCode: 'ERR_DIAG_SHORT_WRITE',
          displayFileName: fileName,
          bytesExpected: bytes.byteLength,
          bytesWritten: io.totalBytes
        };
      }
      return DiagnosticsReportExport.failedSave(fileName, bytes.byteLength, 'ERR_DIAG_WRITE');
    }
    let onDisk: number = -1;
    try {
      onDisk = readBackSizeFn();
    } catch (_statErr) {
      onDisk = -1;
    }
    if (Number.isFinite(onDisk) && onDisk >= 0 && onDisk !== bytes.byteLength) {
      return {
        status: 'incomplete',
        errorCode: 'ERR_DIAG_SIZE_MISMATCH',
        displayFileName: fileName,
        bytesExpected: bytes.byteLength,
        bytesWritten: onDisk < io.totalBytes ? onDisk : io.totalBytes
      };
    }
    return {
      status: 'saved',
      errorCode: '',
      displayFileName: fileName,
      bytesExpected: bytes.byteLength,
      bytesWritten: io.totalBytes
    };
  }

  public static describeSaveResult(res: DiagnosticsFileSaveResult, bundle: LocalizedStringsBundle): string {
    if (res.status === 'saved') {
      return LocaleManager.fillTemplate(
        bundle.diagSaveDone,
        ['file', 'size'],
        [res.displayFileName, DiagnosticsReportExport.formatSize(res.bytesWritten)]
      );
    }
    if (res.status === 'cancelled') {
      return bundle.diagSaveCancelled;
    }
    if (res.status === 'incomplete') {
      return LocaleManager.fillTemplate(
        bundle.diagSaveIncomplete,
        ['written', 'total'],
        [String(res.bytesWritten), String(res.bytesExpected)]
      );
    }
    if (res.status === 'saving') {
      return bundle.diagSaving;
    }
    if (res.status === 'idle') {
      return '';
    }
    return DiagnosticsReportExport.describeErrorCode(res.errorCode, bundle);
  }

  public static describeBuildError(errorCode: DiagnosticsExportErrorCode, bundle: LocalizedStringsBundle): string {
    return DiagnosticsReportExport.describeErrorCode(errorCode, bundle);
  }

  /** `LinkFlow-Diagnostics-YYYYMMDD-HHmm.json` in device local time. */
  public static buildDefaultFileName(nowMs: number): string {
    const d: Date = new Date(nowMs);
    const two = (v: number): string => (v < 10 ? `0${v}` : `${v}`);
    return `LinkFlow-Diagnostics-${d.getFullYear()}${two(d.getMonth() + 1)}${two(d.getDate())}-${two(d.getHours())}${two(d.getMinutes())}.json`;
  }

  /** Last segment of the URI the save dialog returned, for display only. */
  public static safeDisplayName(uri: string, fallback: string): string {
    const slashIdx: number = uri.lastIndexOf('/');
    const rawName: string = slashIdx >= 0 ? uri.substring(slashIdx + 1) : uri;
    let decoded: string = rawName;
    try {
      decoded = decodeURIComponent(rawName);
    } catch (_decodeErr) {
      decoded = rawName;
    }
    const clean: string = decoded.trim().substring(0, 64);
    return clean.length > 0 ? clean : fallback;
  }

  public static formatSize(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    return `${(bytes / 1024).toFixed(1)} KB`;
  }

  public static utf8ByteLength(text: string): number {
    let total: number = 0;
    for (let i = 0; i < text.length; i++) {
      const c: number = text.charCodeAt(i);
      if (c < 0x80) {
        total += 1;
      } else if (c < 0x800) {
        total += 2;
      } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length) {
        const next: number = text.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          total += 4;
          i++;
        } else {
          total += 3;
        }
      } else {
        total += 3;
      }
    }
    return total;
  }

  private static describeErrorCode(errorCode: DiagnosticsExportErrorCode, bundle: LocalizedStringsBundle): string {
    if (errorCode === 'ERR_DIAG_PICKER') {
      return bundle.diagSaveErrPicker;
    }
    if (errorCode === 'ERR_DIAG_TOO_LARGE') {
      return bundle.diagSaveErrTooLarge;
    }
    if (errorCode === 'ERR_DIAG_EMPTY' || errorCode === 'ERR_DIAG_PARSE') {
      return bundle.diagSaveErrBuild;
    }
    if (errorCode === 'ERR_DIAG_FORBIDDEN_CONTENT') {
      return bundle.diagSaveBlocked;
    }
    if (errorCode === 'ERR_DIAG_CANCELLED') {
      return bundle.diagSaveCancelled;
    }
    return bundle.diagSaveErrWrite;
  }

  private static buildFailure(errorCode: DiagnosticsExportErrorCode, blocked: Array<string>): DiagnosticsReportBuildResult {
    return {
      ok: false,
      errorCode: errorCode,
      fullJson: '',
      previewText: '',
      previewTruncated: false,
      byteLength: 0,
      blockedReasons: blocked
    };
  }

  // ---- field readers: anything of the wrong type becomes a neutral default ----

  private static num(v: Object | null | undefined): number {
    if (typeof v === 'number' && Number.isFinite(v as number)) {
      return v as number;
    }
    return 0;
  }

  /** Optional numbers: -1 when the field was not reported. */
  private static optNum(v: Object | null | undefined): number {
    if (typeof v === 'number' && Number.isFinite(v as number)) {
      return v as number;
    }
    return -1;
  }

  private static bool(v: Object | null | undefined): boolean {
    return typeof v === 'boolean' && (v as boolean);
  }

  private static enumOf(v: Object | null | undefined, allowed: Array<string>): string {
    if (typeof v === 'string' && allowed.indexOf(v as string) >= 0) {
      return v as string;
    }
    return 'UNKNOWN';
  }

  /** '' stays ''; a code that fails `isSafeCode` becomes 'OTHER'. */
  private static codeOf(v: Object | null | undefined): string {
    if (typeof v !== 'string') {
      return '';
    }
    const t: string = (v as string).trim();
    if (t.length === 0) {
      return '';
    }
    return DiagnosticsReportExport.isSafeCode(t) ? t : 'OTHER';
  }

  private static versionOf(v: Object | null | undefined): string {
    if (typeof v === 'string' && /^[0-9]{1,4}(\.[0-9]{1,4}){0,2}$/.test(v as string)) {
      return v as string;
    }
    return '';
  }

  private static objOf<T>(v: T | null | undefined): T | null {
    if (v === null || v === undefined || typeof v !== 'object' || Array.isArray(v)) {
      return null;
    }
    return v;
  }

  private static arrOf<T>(v: Array<T> | null | undefined): Array<T> {
    return Array.isArray(v) ? v : [];
  }

  private static connectionOf(st: ConnectionStateSnapshot | null): DiagnosticsReportConnection {
    const transitions: Array<DiagnosticsReportTransition> = [];
    if (st !== null) {
      const hist: Array<StateTransitionRecord> = DiagnosticsReportExport.arrOf<StateTransitionRecord>(st.history);
      const start: number = hist.length > MAX_TRANSITIONS ? hist.length - MAX_TRANSITIONS : 0;
      for (let i = start; i < hist.length; i++) {
        const h: StateTransitionRecord | null = DiagnosticsReportExport.objOf<StateTransitionRecord>(hist[i]);
        if (h === null) {
          continue;
        }
        transitions.push({
          atMs: DiagnosticsReportExport.num(h.timestampMs),
          generation: DiagnosticsReportExport.num(h.generation),
          from: DiagnosticsReportExport.enumOf(h.fromState, DIAG_CONNECTION_STATES),
          to: DiagnosticsReportExport.enumOf(h.toState, DIAG_CONNECTION_STATES),
          errorCode: DiagnosticsReportExport.codeOf(h.errorCode)
        });
      }
    }
    return {
      state: st !== null ? DiagnosticsReportExport.enumOf(st.state, DIAG_CONNECTION_STATES) : 'UNKNOWN',
      generation: st !== null ? DiagnosticsReportExport.num(st.generation) : 0,
      tunFd: st !== null ? DiagnosticsReportExport.num(st.tunFd) : -1,
      coreRunning: st !== null && DiagnosticsReportExport.bool(st.coreRunning),
      dataPlaneVerified: st !== null && DiagnosticsReportExport.bool(st.dataPlaneVerified),
      errorCode: st !== null ? DiagnosticsReportExport.codeOf(st.errorCode) : '',
      updatedAtMs: st !== null ? DiagnosticsReportExport.num(st.updatedAtMs) : 0,
      connectedSinceMs: st !== null ? DiagnosticsReportExport.num(st.connectedSinceMs) : 0,
      recentTransitions: transitions
    };
  }

  private static layersOf(ev: LayeredConnectionEvidence | null): DiagnosticsReportLayers {
    const host: HostAppEvidence | null = ev !== null ? DiagnosticsReportExport.objOf<HostAppEvidence>(ev.hostApp) : null;
    const vpn: VpnServiceEvidence | null = ev !== null ? DiagnosticsReportExport.objOf<VpnServiceEvidence>(ev.vpnService) : null;
    const core: SingBoxCoreEvidence | null = ev !== null ? DiagnosticsReportExport.objOf<SingBoxCoreEvidence>(ev.singBoxCore) : null;
    const tun: TunForwardingEvidence | null = ev !== null
      ? DiagnosticsReportExport.objOf<TunForwardingEvidence>(ev.tunForwarding)
      : null;
    const e2e: EndToEndEvidence | null = ev !== null ? DiagnosticsReportExport.objOf<EndToEndEvidence>(ev.endToEnd) : null;
    const health: FakeConnectionAssessment | null = ev !== null
      ? DiagnosticsReportExport.objOf<FakeConnectionAssessment>(ev.healthAssessment)
      : null;
    let authorization: string = 'unknown';
    if (vpn !== null && typeof vpn.authorizationGranted === 'boolean') {
      authorization = vpn.authorizationGranted ? 'granted' : 'denied';
    }
    return {
      capturedAtMs: ev !== null ? DiagnosticsReportExport.num(ev.capturedAtMs) : 0,
      overallState: ev !== null ? DiagnosticsReportExport.enumOf(ev.overallState, DIAG_CONNECTION_STATES) : 'UNKNOWN',
      hostApp: {
        state: host !== null ? DiagnosticsReportExport.enumOf(host.lifecycleState, DIAG_HOST_APP_STATES) : 'UNKNOWN',
        uiVisible: host !== null && DiagnosticsReportExport.bool(host.uiVisible),
        lastTransitionMs: host !== null ? DiagnosticsReportExport.num(host.lastTransitionMs) : 0
      },
      vpnService: {
        authorization: authorization,
        extensionAlive: vpn !== null && DiagnosticsReportExport.bool(vpn.extensionAlive),
        phase: vpn !== null ? DiagnosticsReportExport.enumOf(vpn.phase, DIAG_PROBE_PHASES) : 'UNKNOWN',
        tunFd: vpn !== null ? DiagnosticsReportExport.num(vpn.tunFd) : -1,
        previousTunFd: vpn !== null ? DiagnosticsReportExport.num(vpn.previousTunFd) : -1,
        ipv6CoverageState: vpn !== null && typeof vpn.ipv6CoverageState === 'string' &&
          DIAG_IPV6_COVERAGE_STATES.indexOf(vpn.ipv6CoverageState) >= 0
          ? vpn.ipv6CoverageState
          : 'unknown'
      },
      core: {
        loaded: core !== null && DiagnosticsReportExport.bool(core.loaded),
        running: core !== null && DiagnosticsReportExport.bool(core.running),
        sessionId: core !== null ? DiagnosticsReportExport.num(core.sessionId) : 0,
        lastErrorCode: core !== null ? DiagnosticsReportExport.codeOf(core.lastErrorCode) : ''
      },
      tunForwarding: {
        rxBytes: tun !== null ? DiagnosticsReportExport.num(tun.rxBytes) : 0,
        txBytes: tun !== null ? DiagnosticsReportExport.num(tun.txBytes) : 0,
        rxDeltaBytes: tun !== null ? DiagnosticsReportExport.num(tun.rxDeltaBytes) : 0,
        txDeltaBytes: tun !== null ? DiagnosticsReportExport.num(tun.txDeltaBytes) : 0,
        errorCount: tun !== null ? DiagnosticsReportExport.num(tun.errorCount) : 0,
        dropCount: tun !== null ? DiagnosticsReportExport.num(tun.dropCount) : 0,
        observationState: tun !== null
          ? DiagnosticsReportExport.enumOf(tun.observationState, DIAG_TUN_OBSERVATION_STATES)
          : 'UNKNOWN'
      },
      endToEnd: {
        status: e2e !== null ? DiagnosticsReportExport.enumOf(e2e.status, DIAG_E2E_STATUSES) : 'UNKNOWN',
        latencyMs: e2e !== null ? DiagnosticsReportExport.num(e2e.latencyMs) : 0,
        checkedAtMs: e2e !== null ? DiagnosticsReportExport.num(e2e.checkedAtMs) : 0,
        usedDirectFallback: e2e !== null && DiagnosticsReportExport.bool(e2e.usedDirectFallback),
        corroboratedByTunDelta: e2e !== null && DiagnosticsReportExport.bool(e2e.corroboratedByTunDelta),
        independentEgressConfirmed: e2e !== null && DiagnosticsReportExport.bool(e2e.independentEgressConfirmed)
      },
      health: {
        verdict: health !== null ? DiagnosticsReportExport.enumOf(health.verdict, DIAG_HEALTH_VERDICTS) : 'UNKNOWN',
        verificationStage: health !== null
          ? DiagnosticsReportExport.enumOf(health.verificationStage, DIAG_VERIFICATION_STAGES)
          : 'UNKNOWN',
        fakeConnectionSuspected: health !== null && DiagnosticsReportExport.bool(health.isFakeConnectionSuspected),
        shouldTriggerBoundedRecovery: health !== null && DiagnosticsReportExport.bool(health.shouldTriggerBoundedRecovery)
      }
    };
  }

  private static trafficOf(t: TrafficRateSample | null): DiagnosticsReportTraffic {
    return {
      rxBytes: t !== null ? DiagnosticsReportExport.num(t.rxBytes) : 0,
      txBytes: t !== null ? DiagnosticsReportExport.num(t.txBytes) : 0,
      rxDeltaBytes: t !== null ? DiagnosticsReportExport.num(t.rxDeltaBytes) : 0,
      txDeltaBytes: t !== null ? DiagnosticsReportExport.num(t.txDeltaBytes) : 0,
      rxRateBps: t !== null ? DiagnosticsReportExport.num(t.rxRateBps) : 0,
      txRateBps: t !== null ? DiagnosticsReportExport.num(t.txRateBps) : 0,
      sampledAtMs: t !== null ? DiagnosticsReportExport.num(t.sampledAtMs) : 0,
      coreSessionId: t !== null ? DiagnosticsReportExport.num(t.coreSessionId) : 0,
      counterEpochChanged: t !== null && DiagnosticsReportExport.bool(t.counterEpochChanged)
    };
  }

  private static notificationOf(n: NotificationPublishStatus | null): DiagnosticsReportNotification {
    return {
      permissionGranted: n !== null && DiagnosticsReportExport.bool(n.permissionGranted),
      active: n !== null && DiagnosticsReportExport.bool(n.active),
      lastErrorCode: n !== null ? DiagnosticsReportExport.num(n.lastErrorCode) : 0
    };
  }

  private static stabilityOf(tel: StabilityTelemetrySnapshot | null): DiagnosticsReportStability {
    const reasons: Array<DiagnosticsReportReasonCount> = [];
    let otherReasons: number = 0;
    const recoveries: Array<number> = [];
    let killed: number = 0;
    let killedDelayed: number = 0;
    let batteryLines: number = 0;
    let markers: number = 0;
    let overhead: OverheadAttributionSnapshot | null = null;
    let io: BridgeIoStats | null = null;
    if (tel !== null) {
      const rawReasons: Array<string> = DiagnosticsReportExport.arrOf<string>(tel.disconnectReasonCounts);
      for (let i = 0; i < rawReasons.length; i++) {
        const entry: string = rawReasons[i];
        if (typeof entry !== 'string') {
          continue;
        }
        const sep: number = entry.lastIndexOf(':');
        const key: string = (sep > 0 ? entry.substring(0, sep) : entry).trim();
        const parsedCount: number = sep > 0 ? parseInt(entry.substring(sep + 1), 10) : 1;
        const count: number = Number.isFinite(parsedCount) && parsedCount > 0 ? parsedCount : 1;
        if (DiagnosticsReportExport.isSafeCode(key) && reasons.length < MAX_REASON_CODES) {
          reasons.push({ code: key, count: count });
        } else {
          otherReasons += count;
        }
      }
      const rawRecoveries: Array<number> = DiagnosticsReportExport.arrOf<number>(tel.recoveryDurationsMs);
      const recStart: number = rawRecoveries.length > MAX_RECOVERY_SAMPLES ? rawRecoveries.length - MAX_RECOVERY_SAMPLES : 0;
      for (let i = recStart; i < rawRecoveries.length; i++) {
        recoveries.push(DiagnosticsReportExport.num(rawRecoveries[i]));
      }
      const killedRecords: Array<AppKilledDiagnosticRecord> =
        DiagnosticsReportExport.arrOf<AppKilledDiagnosticRecord>(tel.appKilledRecords);
      for (let i = 0; i < killedRecords.length; i++) {
        const rec: AppKilledDiagnosticRecord | null = DiagnosticsReportExport.objOf<AppKilledDiagnosticRecord>(killedRecords[i]);
        if (rec === null) {
          continue;
        }
        killed += 1;
        if (DiagnosticsReportExport.bool(rec.isDelayedDelivery)) {
          killedDelayed += 1;
        }
      }
      batteryLines = DiagnosticsReportExport.arrOf<string>(tel.batteryUsageSummaries).length;
      markers = DiagnosticsReportExport.arrOf<string>(tel.appEventMarkers).length;
      overhead = DiagnosticsReportExport.objOf<OverheadAttributionSnapshot>(tel.overheadAttribution);
      io = overhead !== null ? DiagnosticsReportExport.objOf<BridgeIoStats>(overhead.ioStats) : null;
    }
    return {
      collectedAtMs: tel !== null ? DiagnosticsReportExport.num(tel.collectedAtMs) : 0,
      sessionStartCount: tel !== null ? DiagnosticsReportExport.num(tel.sessionStartCount) : 0,
      connectedSuccessCount: tel !== null ? DiagnosticsReportExport.num(tel.connectedSuccessCount) : 0,
      disconnectCount: tel !== null ? DiagnosticsReportExport.num(tel.disconnectCount) : 0,
      unplannedDisconnectCount: tel !== null ? DiagnosticsReportExport.num(tel.unplannedDisconnectCount) : 0,
      reconnectAttemptCount: tel !== null ? DiagnosticsReportExport.num(tel.reconnectAttemptCount) : 0,
      reconnectSuccessCount: tel !== null ? DiagnosticsReportExport.num(tel.reconnectSuccessCount) : 0,
      autoRecoverySuccessCount: tel !== null ? DiagnosticsReportExport.num(tel.autoRecoverySuccessCount) : 0,
      fakeConnectionDetectedCount: tel !== null ? DiagnosticsReportExport.num(tel.fakeConnectionDetectedCount) : 0,
      manualInterventionCount: tel !== null ? DiagnosticsReportExport.num(tel.manualInterventionCount) : 0,
      networkSwitchCount: tel !== null ? DiagnosticsReportExport.num(tel.networkSwitchCount) : 0,
      serviceReclaimCount: tel !== null ? DiagnosticsReportExport.num(tel.serviceReclaimCount) : 0,
      authDeniedCount: tel !== null ? DiagnosticsReportExport.num(tel.authDeniedCount) : 0,
      activeSessionUptimeMs: tel !== null ? DiagnosticsReportExport.num(tel.activeSessionUptimeMs) : 0,
      continuousTunnelUptimeMs: tel !== null ? DiagnosticsReportExport.num(tel.continuousTunnelUptimeMs) : 0,
      postRecoveryUptimeMs: tel !== null ? DiagnosticsReportExport.num(tel.postRecoveryUptimeMs) : 0,
      lastMetricsSampledAtMs: tel !== null ? DiagnosticsReportExport.num(tel.lastMetricsSampledAtMs) : 0,
      cumulativeConnectedDurationMs: tel !== null ? DiagnosticsReportExport.num(tel.cumulativeConnectedDurationMs) : 0,
      longestOutageMs: tel !== null ? DiagnosticsReportExport.num(tel.longestOutageMs) : 0,
      lastEndToEndLatencyMs: tel !== null ? DiagnosticsReportExport.num(tel.lastEndToEndLatencyMs) : 0,
      recoveryDurationsMs: recoveries,
      lastDisconnectReasonCode: tel !== null ? DiagnosticsReportExport.codeOf(tel.lastDisconnectReason) : '',
      disconnectReasons: reasons,
      otherDisconnectReasonCount: otherReasons,
      appKilledCount: killed,
      appKilledDelayedCount: killedDelayed,
      lastVpnLoss: tel !== null ? DiagnosticsReportExport.vpnLossOf(DiagnosticsReportExport.objOf<VpnLossRecord>(tel.lastVpnLoss)) : null,
      batteryUsageSummaryCount: batteryLines,
      appEventMarkerCount: markers,
      overhead: {
        appLayerHeartbeatCount: overhead !== null ? DiagnosticsReportExport.num(overhead.appLayerHeartbeatCount) : 0,
        coreAutoProbeCount: overhead !== null ? DiagnosticsReportExport.num(overhead.coreAutoProbeCount) : 0,
        appActiveProbeCount: overhead !== null ? DiagnosticsReportExport.num(overhead.appActiveProbeCount) : 0,
        userBusinessRxBytes: overhead !== null ? DiagnosticsReportExport.num(overhead.userBusinessRxBytes) : 0,
        userBusinessTxBytes: overhead !== null ? DiagnosticsReportExport.num(overhead.userBusinessTxBytes) : 0
      },
      ioStats: io !== null
        ? {
          snapshotWritesExecuted: DiagnosticsReportExport.num(io.snapshotWritesExecuted),
          snapshotWritesSkipped: DiagnosticsReportExport.num(io.snapshotWritesSkipped),
          logBatchFlushes: DiagnosticsReportExport.num(io.logBatchFlushes),
          logEventsBuffered: DiagnosticsReportExport.num(io.logEventsBuffered),
          logEventsFlushed: DiagnosticsReportExport.num(io.logEventsFlushed),
          incrementalReads: DiagnosticsReportExport.num(io.incrementalReads),
          fullReads: DiagnosticsReportExport.num(io.fullReads)
        }
        : null
    };
  }

  private static memoryWarningsOf(w: MemoryWarningRecord | null): DiagnosticsReportMemoryWarnings | null {
    if (w === null) {
      return null;
    }
    return {
      count: DiagnosticsReportExport.num(w.count),
      criticalCount: DiagnosticsReportExport.num(w.criticalCount),
      acceptedCount: DiagnosticsReportExport.num(w.acceptedCount),
      lastAtMs: DiagnosticsReportExport.num(w.lastAtMs),
      lastCritical: DiagnosticsReportExport.bool(w.lastCritical),
      lastOutcome: DiagnosticsReportExport.codeOf(w.lastOutcome),
      releasesBefore: DiagnosticsReportExport.num(w.releasesBefore)
    };
  }

  private static heldMemoryOf(m: HeldMemorySnapshot | null): DiagnosticsReportHeldMemory | null {
    if (m === null) {
      return null;
    }
    return {
      anonBytes: DiagnosticsReportExport.num(m.anonBytes),
      fileBytes: DiagnosticsReportExport.num(m.fileBytes),
      swapBytes: DiagnosticsReportExport.num(m.swapBytes),
      returnableBytes: DiagnosticsReportExport.num(m.returnableBytes)
    };
  }

  private static memoryReliefOf(r: MemoryReliefSnapshot | null): DiagnosticsReportMemoryRelief | null {
    if (r === null) {
      return null;
    }
    const s: MemoryReliefSkips | null = DiagnosticsReportExport.objOf<MemoryReliefSkips>(r.skipped);
    return {
      requests: DiagnosticsReportExport.num(r.requests),
      queued: DiagnosticsReportExport.num(r.queued),
      released: DiagnosticsReportExport.num(r.released),
      powerReleases: DiagnosticsReportExport.num(r.powerReleases),
      skippedBusy: s !== null ? DiagnosticsReportExport.num(s.busy) : 0,
      skippedNoSession: s !== null ? DiagnosticsReportExport.num(s.noSession) : 0,
      skippedDisabled: s !== null ? DiagnosticsReportExport.num(s.disabled) : 0,
      skippedAwake: s !== null ? DiagnosticsReportExport.num(s.awake) : 0,
      skippedTransfer: s !== null ? DiagnosticsReportExport.num(s.transfer) : 0,
      skippedRecent: s !== null ? DiagnosticsReportExport.num(s.recent) : 0,
      skippedNothing: s !== null ? DiagnosticsReportExport.num(s.nothing) : 0,
      lastResult: DiagnosticsReportExport.codeOf(r.lastResult),
      lastAtMs: DiagnosticsReportExport.num(r.lastAtMs),
      lastReleasedAtMs: DiagnosticsReportExport.num(r.lastReleasedAtMs),
      lastTookUs: DiagnosticsReportExport.num(r.lastTookUs),
      before: DiagnosticsReportExport.heldMemoryOf(DiagnosticsReportExport.objOf<HeldMemorySnapshot>(r.before)),
      after: DiagnosticsReportExport.heldMemoryOf(DiagnosticsReportExport.objOf<HeldMemorySnapshot>(r.after))
    };
  }

  private static processMemoryOf(m: ProcessMemorySnapshot | null): DiagnosticsReportProcessMemory | null {
    if (m === null) {
      return null;
    }
    return {
      anonBytes: DiagnosticsReportExport.num(m.anonBytes),
      fileBytes: DiagnosticsReportExport.num(m.fileBytes),
      sharedBytes: DiagnosticsReportExport.num(m.sharedBytes),
      swapBytes: DiagnosticsReportExport.num(m.swapBytes),
      peakBytes: DiagnosticsReportExport.num(m.peakBytes),
      goBytes: DiagnosticsReportExport.optNum(m.goBytes)
    };
  }

  private static vpnLossOf(loss: VpnLossRecord | null): DiagnosticsReportVpnLoss | null {
    if (loss === null) {
      return null;
    }
    const sample: ExtensionCoreMetrics | null = DiagnosticsReportExport.objOf<ExtensionCoreMetrics>(loss.lastSample);
    const traffic: KeepTrafficReport | null = DiagnosticsReportExport.objOf<KeepTrafficReport>(sample?.keepTraffic);
    const sampledAt: number = sample !== null ? DiagnosticsReportExport.num(sample.sampledAtMs) : 0;
    const endedAt: number = DiagnosticsReportExport.num(loss.endedAtMs);
    // The system's own names look like LowMemoryKill. Anything else could be free text.
    const reason: string = typeof loss.systemReason === 'string' ? loss.systemReason : '';
    return {
      cause: DiagnosticsReportExport.codeOf(loss.cause),
      systemReason: reason.length === 0 || /^[A-Za-z][A-Za-z0-9_]{0,39}$/.test(reason) ? reason : 'OTHER',
      lastAliveAtMs: DiagnosticsReportExport.num(loss.lastAliveAtMs),
      endedAtMs: endedAt,
      noticedAtMs: DiagnosticsReportExport.num(loss.noticedAtMs),
      noticeReceivedAtMs: DiagnosticsReportExport.num(loss.noticeReceivedAtMs),
      sampledAtMs: sampledAt,
      sampleAgeAtEndMs: sampledAt > 0 && endedAt >= sampledAt ? endedAt - sampledAt : -1,
      processRssBytes: sample !== null ? DiagnosticsReportExport.optNum(sample.processRssBytes) : -1,
      processMemory: sample !== null
        ? DiagnosticsReportExport.processMemoryOf(DiagnosticsReportExport.objOf<ProcessMemorySnapshot>(sample.processMemory))
        : null,
      oomScoreAdj: sample !== null ? DiagnosticsReportExport.optNum(sample.oomScoreAdj) : -1,
      heldByClient: sample !== null && typeof sample.heldByClient === 'boolean' ? sample.heldByClient : null,
      clientChangedAtMs: sample !== null ? DiagnosticsReportExport.num(sample.clientChangedAtMs) : 0,
      trafficRuns: DiagnosticsReportExport.num(traffic?.runs),
      lastTrafficAtMs: DiagnosticsReportExport.num(traffic?.lastAtMs),
      heapAllocBytes: sample !== null ? DiagnosticsReportExport.optNum(sample.heapAllocBytes) : -1,
      openFdCount: sample !== null ? DiagnosticsReportExport.optNum(sample.openFdCount) : -1,
      activeConnections: sample !== null ? DiagnosticsReportExport.optNum(sample.activeConnections) : -1,
      forcedFreeOsCount: sample !== null ? DiagnosticsReportExport.optNum(sample.forcedFreeOsCount) : -1,
      memoryWarnings: sample !== null
        ? DiagnosticsReportExport.memoryWarningsOf(DiagnosticsReportExport.objOf<MemoryWarningRecord>(sample.memoryWarnings))
        : null,
      memoryRelief: sample !== null
        ? DiagnosticsReportExport.memoryReliefOf(DiagnosticsReportExport.objOf<MemoryReliefSnapshot>(sample.memoryRelief))
        : null
    };
  }

  private static powerOf(p: PowerSnapshot | null): DiagnosticsReportPower | null {
    if (p === null) {
      return null;
    }
    // powerModeLabel and osFullName are free text (device model, build) and are left out.
    return {
      sampledAtMs: DiagnosticsReportExport.num(p.sampledAtMs),
      batterySOC: DiagnosticsReportExport.num(p.batterySOC),
      batteryTemperatureC: DiagnosticsReportExport.num(p.batteryTemperatureC),
      chargingStatus: DiagnosticsReportExport.num(p.chargingStatus),
      powerMode: DiagnosticsReportExport.num(p.powerMode),
      thermalLevel: DiagnosticsReportExport.optNum(p.thermalLevel),
      isScreenActive: DiagnosticsReportExport.bool(p.isScreenActive),
      sdkApiVersion: DiagnosticsReportExport.num(p.sdkApiVersion)
    };
  }

  private static connKindOf(k: ConnectionKindStatsSnapshot | null): DiagnosticsReportConnKind {
    return {
      created: k !== null ? DiagnosticsReportExport.num(k.created) : 0,
      closed: k !== null ? DiagnosticsReportExport.num(k.closed) : 0,
      active: k !== null ? DiagnosticsReportExport.num(k.active) : 0,
      maxLiveAgeMs: k !== null ? DiagnosticsReportExport.num(k.maxLiveAgeMs) : 0,
      maxIdleAgeMs: k !== null ? DiagnosticsReportExport.optNum(k.maxIdleAgeMs) : -1,
      idleOver5mActive: k !== null ? DiagnosticsReportExport.optNum(k.idleOver5mActive) : -1,
      closedNormal: k !== null ? DiagnosticsReportExport.num(k.closedNormal) : 0,
      closedNetworkReset: k !== null ? DiagnosticsReportExport.num(k.closedNetworkReset) : 0,
      closedOffline: k !== null ? DiagnosticsReportExport.num(k.closedOffline) : 0,
      closedTimeout: k !== null ? DiagnosticsReportExport.num(k.closedTimeout) : 0,
      closedReset: k !== null ? DiagnosticsReportExport.num(k.closedReset) : 0,
      closedCoreStop: k !== null ? DiagnosticsReportExport.num(k.closedCoreStop) : 0
    };
  }

  private static nodeFailoverOf(r: NodeFailoverReport | null): DiagnosticsReportNodeFailover | null {
    if (r === null) {
      return null;
    }
    return {
      inUse: Array.isArray(r.nodes) ? r.nodes.indexOf(r.node) : -1,
      backups: DiagnosticsReportExport.num(r.backups),
      changes: DiagnosticsReportExport.num(r.changes),
      trials: DiagnosticsReportExport.num(r.trials),
      alarms: DiagnosticsReportExport.num(r.alarms),
      nobody: DiagnosticsReportExport.num(r.nobody),
      lastReason: r.reason !== undefined ? DiagnosticsReportExport.enumOf(r.reason, ['connection', 'answer']) : '',
      lastAtMs: DiagnosticsReportExport.num(r.atMs)
    };
  }

  private static vpnProcessLinkOf(l: VpnProcessLinkReport | null): DiagnosticsReportVpnProcessLink | null {
    if (l === null) {
      return null;
    }
    return {
      state: DiagnosticsReportExport.enumOf(l.state, ['none', 'asked', 'held']),
      refusals: DiagnosticsReportExport.num(l.refusals),
      losses: DiagnosticsReportExport.num(l.losses),
      lastCode: DiagnosticsReportExport.num(l.lastCode)
    };
  }

  private static backgroundKeepOf(
    k: BackgroundKeepReport | null,
    enabled: boolean,
    quiet: boolean,
    traffic: KeepTrafficReport | null
  ): DiagnosticsReportBackgroundKeep | null {
    if (k === null) {
      return null;
    }
    return {
      enabled: enabled,
      quiet: quiet,
      state: DiagnosticsReportExport.enumOf(k.state, ['idle', 'asking', 'held', 'suspended', 'removed', 'cancelled', 'refused']),
      type: DiagnosticsReportExport.enumOf(k.type, ['none', 'computing', 'transfer']),
      changedAtMs: DiagnosticsReportExport.num(k.changedAtMs),
      asks: DiagnosticsReportExport.num(k.asks),
      suspensions: DiagnosticsReportExport.num(k.suspensions),
      removals: DiagnosticsReportExport.num(k.removals),
      cancellations: DiagnosticsReportExport.num(k.cancellations),
      lastCode: DiagnosticsReportExport.num(k.lastCode),
      lastReason: DiagnosticsReportExport.num(k.lastReason),
      trafficRuns: DiagnosticsReportExport.num(traffic?.runs),
      trafficFailures: DiagnosticsReportExport.num(traffic?.failures),
      trafficBytes: DiagnosticsReportExport.num(traffic?.bytes),
      lastTrafficAtMs: DiagnosticsReportExport.num(traffic?.lastAtMs),
      lastTrafficCode: DiagnosticsReportExport.num(traffic?.lastCode)
    };
  }

  private static reconnectOf(r: SystemEndReconnectReport | null): DiagnosticsReportReconnect | null {
    if (r === null) {
      return null;
    }
    return {
      started: DiagnosticsReportExport.num(r.started),
      connected: DiagnosticsReportExport.num(r.connected),
      lastEndedAtMs: DiagnosticsReportExport.num(r.lastEndedAtMs),
      lastStartedAtMs: DiagnosticsReportExport.num(r.lastStartedAtMs),
      lastConnectedAtMs: DiagnosticsReportExport.num(r.lastConnectedAtMs),
      lastInBackground: DiagnosticsReportExport.bool(r.lastInBackground),
      lastResult: DiagnosticsReportExport.codeOf(r.lastResult)
    };
  }

  private static coreRuntimeOf(c: CoreRuntimeMetricsSnapshot | null): DiagnosticsReportCoreRuntime | null {
    if (c === null) {
      return null;
    }
    const fd: FdBreakdownSnapshot | null = DiagnosticsReportExport.objOf<FdBreakdownSnapshot>(c.fdBreakdown);
    const life: ConnectionLifecycleSnapshot | null = DiagnosticsReportExport.objOf<ConnectionLifecycleSnapshot>(c.connectionLifecycle);
    // tunInterface is left out: interface names are device details, not needed to read the report.
    return {
      sessionId: DiagnosticsReportExport.num(c.sessionId),
      running: DiagnosticsReportExport.bool(c.running),
      tunChannelAlive: typeof c.tunChannelAlive === 'boolean' ? c.tunChannelAlive : null,
      uptimeMs: DiagnosticsReportExport.num(c.uptimeMs),
      toolchainPatchId: DiagnosticsReportExport.codeOf(c.toolchainPatchId),
      tunRxBytes: DiagnosticsReportExport.optNum(c.tunRxBytes),
      tunTxBytes: DiagnosticsReportExport.optNum(c.tunTxBytes),
      tunRxPackets: DiagnosticsReportExport.optNum(c.tunRxPackets),
      tunTxPackets: DiagnosticsReportExport.optNum(c.tunTxPackets),
      tunRxErrors: DiagnosticsReportExport.optNum(c.tunRxErrors),
      tunTxErrors: DiagnosticsReportExport.optNum(c.tunTxErrors),
      tunRxDrops: DiagnosticsReportExport.optNum(c.tunRxDrops),
      tunTxDrops: DiagnosticsReportExport.optNum(c.tunTxDrops),
      activeConnections: DiagnosticsReportExport.optNum(c.activeConnections),
      openFdCount: DiagnosticsReportExport.optNum(c.openFdCount),
      startCount: DiagnosticsReportExport.num(c.startCount),
      startFailureCount: DiagnosticsReportExport.num(c.startFailureCount),
      stopCount: DiagnosticsReportExport.num(c.stopCount),
      rawNetworkEvents: DiagnosticsReportExport.optNum(c.rawNetworkEvents),
      networkSwitches: DiagnosticsReportExport.num(c.networkSwitches),
      coreResetCount: DiagnosticsReportExport.optNum(c.coreResetCount),
      routerResetCount: DiagnosticsReportExport.optNum(c.routerResetCount),
      interfaceResetCount: DiagnosticsReportExport.optNum(c.interfaceResetCount),
      interfaceRefreshCount: DiagnosticsReportExport.optNum(c.interfaceRefreshCount),
      interfaceEnumCount: DiagnosticsReportExport.optNum(c.interfaceEnumCount),
      interfaceAddrQueryCount: DiagnosticsReportExport.optNum(c.interfaceAddrQueryCount),
      interfaceRefreshSkipped: DiagnosticsReportExport.optNum(c.interfaceRefreshSkipped),
      lastInterfaceCount: DiagnosticsReportExport.optNum(c.lastInterfaceCount),
      protectSuccess: DiagnosticsReportExport.num(c.protectSuccess),
      protectFailure: DiagnosticsReportExport.num(c.protectFailure),
      offlineDialAborts: DiagnosticsReportExport.optNum(c.offlineDialAborts),
      heapAllocBytes: DiagnosticsReportExport.num(c.heapAllocBytes),
      heapSysBytes: DiagnosticsReportExport.num(c.heapSysBytes),
      processRssBytes: DiagnosticsReportExport.optNum(c.processRssBytes),
      processMemory: DiagnosticsReportExport.processMemoryOf(DiagnosticsReportExport.objOf<ProcessMemorySnapshot>(c.processMemory)),
      oomScoreAdj: DiagnosticsReportExport.optNum(c.oomScoreAdj),
      heldByClient: typeof c.heldByClient === 'boolean' ? c.heldByClient : null,
      clientChangedAtMs: DiagnosticsReportExport.num(c.clientChangedAtMs),
      numGoroutine: DiagnosticsReportExport.num(c.numGoroutine),
      numGc: DiagnosticsReportExport.num(c.numGc),
      numForcedGc: DiagnosticsReportExport.optNum(c.numForcedGc),
      gcPauseTotalNs: DiagnosticsReportExport.optNum(c.gcPauseTotalNs),
      gcCpuFraction: DiagnosticsReportExport.optNum(c.gcCpuFraction),
      forcedFreeOsCount: DiagnosticsReportExport.optNum(c.forcedFreeOsCount),
      freeOsDebouncedCount: DiagnosticsReportExport.optNum(c.freeOsDebouncedCount),
      baseMemLimitMb: DiagnosticsReportExport.optNum(c.baseMemLimitMb),
      memLimitMb: DiagnosticsReportExport.num(c.memLimitMb),
      effectiveGoGc: DiagnosticsReportExport.optNum(c.effectiveGoGc),
      thermalLevel: DiagnosticsReportExport.optNum(c.thermalLevel),
      effectivePowerMode: DiagnosticsReportExport.codeOf(c.effectivePowerMode),
      powerScenario: DiagnosticsReportExport.codeOf(c.powerScenario),
      memoryWarnings: DiagnosticsReportExport.memoryWarningsOf(DiagnosticsReportExport.objOf<MemoryWarningRecord>(c.memoryWarnings)),
      memoryRelief: DiagnosticsReportExport.memoryReliefOf(DiagnosticsReportExport.objOf<MemoryReliefSnapshot>(c.memoryRelief)),
      nodeFailover: DiagnosticsReportExport.nodeFailoverOf(DiagnosticsReportExport.objOf<NodeFailoverReport>(c.nodeFailover)),
      lastErrorCode: DiagnosticsReportExport.codeOf(c.lastErrorCode),
      fdBreakdown: fd !== null
        ? {
          total: DiagnosticsReportExport.num(fd.total),
          socketTotal: DiagnosticsReportExport.num(fd.socketTotal),
          tcpSockets: DiagnosticsReportExport.num(fd.tcpSockets),
          udpSockets: DiagnosticsReportExport.num(fd.udpSockets),
          unixSockets: DiagnosticsReportExport.num(fd.unixSockets),
          netlinkSockets: DiagnosticsReportExport.num(fd.netlinkSockets),
          otherSockets: DiagnosticsReportExport.num(fd.otherSockets),
          pipe: DiagnosticsReportExport.num(fd.pipe),
          anonInodeEventpoll: DiagnosticsReportExport.num(fd.anonInodeEventpoll),
          anonInodeOther: DiagnosticsReportExport.num(fd.anonInodeOther),
          devNode: DiagnosticsReportExport.num(fd.devNode),
          regularFile: DiagnosticsReportExport.num(fd.regularFile),
          regularAppSandbox: DiagnosticsReportExport.optNum(fd.regularAppSandbox),
          regularSystem: DiagnosticsReportExport.optNum(fd.regularSystem),
          regularProcSys: DiagnosticsReportExport.optNum(fd.regularProcSys),
          regularTmpMem: DiagnosticsReportExport.optNum(fd.regularTmpMem),
          regularOther: DiagnosticsReportExport.optNum(fd.regularOther),
          other: DiagnosticsReportExport.num(fd.other)
        }
        : null,
      connections: life !== null
        ? {
          activeTotal: DiagnosticsReportExport.num(life.activeTotal),
          halfClosedActive: DiagnosticsReportExport.num(life.halfClosedActive),
          staleReclaimed: DiagnosticsReportExport.num(life.staleReclaimed),
          stream: DiagnosticsReportExport.connKindOf(DiagnosticsReportExport.objOf<ConnectionKindStatsSnapshot>(life.stream)),
          packet: DiagnosticsReportExport.connKindOf(DiagnosticsReportExport.objOf<ConnectionKindStatsSnapshot>(life.packet)),
          flow: DiagnosticsReportExport.connKindOf(DiagnosticsReportExport.objOf<ConnectionKindStatsSnapshot>(life.flow))
        }
        : null
    };
  }

  private static nativeProbeOf(p: Stage2NativeProbeSummary | null): DiagnosticsReportNativeProbe | null {
    if (p === null) {
      return null;
    }
    const core: NativeLibraryProbeResult | null = DiagnosticsReportExport.objOf<NativeLibraryProbeResult>(p.coreProbe);
    const net: NativePhysicalNetResult | null = DiagnosticsReportExport.objOf<NativePhysicalNetResult>(p.physicalNet);
    // Messages (library paths, interface names, addresses) are left out; netId is not needed either.
    return {
      probedAtMs: DiagnosticsReportExport.num(p.probedAtMs),
      coreOk: core !== null && DiagnosticsReportExport.bool(core.ok),
      coreLoaded: core !== null && DiagnosticsReportExport.bool(core.loaded),
      coreLinked: core !== null && DiagnosticsReportExport.bool(core.coreLinked),
      coreVersion: core !== null ? DiagnosticsReportExport.versionOf(core.version) : '',
      coreErrorCode: core !== null ? DiagnosticsReportExport.codeOf(core.errorCode) : '',
      physicalOk: net !== null && DiagnosticsReportExport.bool(net.ok),
      physicalValidated: net !== null && DiagnosticsReportExport.bool(net.validated),
      physicalBearer: net !== null ? DiagnosticsReportExport.codeOf(net.bearer) : '',
      physicalErrorCode: net !== null ? DiagnosticsReportExport.num(net.errorCode) : 0
    };
  }

  /** Only the outcome of the last config check; the summary text names servers and is left out. */
  private static configCheckOf(summary: Object | null | undefined): string {
    if (typeof summary !== 'string') {
      return 'not_run';
    }
    const t: string = (summary as string).trim();
    if (t.length === 0) {
      return 'not_run';
    }
    if (t.startsWith('通过')) {
      return 'passed';
    }
    if (t.indexOf('失败') >= 0) {
      return 'failed';
    }
    return 'unknown';
  }
}
