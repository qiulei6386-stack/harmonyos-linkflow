import type { BridgeIoStats } from '../common/EventLogBuffer';
import type {
  ConnectionLifecycleSnapshot,
  FdBreakdownSnapshot,
  MemoryReliefSnapshot,
  MemoryWarningRecord,
  PowerSnapshot,
  ProcessMemorySnapshot
} from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { AppKilledDiagnosticRecord } from '../common/SystemDiagnosticsParser';
import type { VpnLossRecord } from './VpnLossTracker';

/**
 * What a mini-box instance that routes each flow by name based its decisions on (Go RoutingDecisionCounts):
 * the request's own name, a DNS answer keeping a nameless flow on the node, the address alone (requests
 * that cannot be identified, counted apart), or a refused nameless QUIC flow.
 */
export interface CoreRoutingDecisionCounts {
  named: number;
  dnsKept: number;
  undetermined: number;
  refusedQuic: number;
}

/**
 * Which node carries a connection that has backups, and what its core changed by itself (Go NodeFailoverReport). Nodes go by
 * the names the document gives them, never by an address.
 */
export interface NodeFailoverReport {
  node: string;
  /** Before the last change. */
  from?: string;
  /** "connection": the node took none; "answer": nothing came back through it. */
  reason?: string;
  atMs?: number;
  changes: number;
  trials: number;
  alarms: number;
  nobody: number;
  /** How many may still take its place. */
  backups: number;
  /** All of them, the one the user had selected first. */
  nodes: Array<string>;
}

export interface CoreRuntimeMetricsSnapshot {
  sessionId: number;
  toolchainPatchId?: string;
  running: boolean;
  tunChannelAlive?: boolean;
  uptimeMs: number;
  tunInterface?: string;
  tunRxBytes?: number;
  tunTxBytes?: number;
  tunRxPackets?: number;
  tunTxPackets?: number;
  tunRxErrors?: number;
  tunTxErrors?: number;
  tunRxDrops?: number;
  tunTxDrops?: number;
  activeConnections?: number;
  connectionLifecycle?: ConnectionLifecycleSnapshot;
  openFdCount?: number;
  fdBreakdown?: FdBreakdownSnapshot;
  startCount: number;
  startFailureCount: number;
  stopCount: number;
  rawNetworkEvents?: number;
  networkSwitches: number;
  coreResetCount?: number;
  routerResetCount?: number;
  interfaceResetCount?: number;
  interfaceRefreshCount?: number;
  interfaceEnumCount?: number;
  interfaceAddrQueryCount?: number;
  interfaceRefreshSkipped?: number;
  lastInterfaceCount?: number;
  protectSuccess: number;
  protectFailure: number;
  offlineDialAborts?: number;
  heapAllocBytes: number;
  heapSysBytes: number;
  processRssBytes?: number;
  processMemory?: ProcessMemorySnapshot;
  oomScoreAdj?: number;
  heldByClient?: boolean;
  clientChangedAtMs?: number;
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
  memoryWarnings?: MemoryWarningRecord;
  memoryRelief?: MemoryReliefSnapshot;
  lastErrorCode?: string;
  /** Fixed class of an unexpected core exit: eof, descriptor, device, backend or other. */
  lastExitCause?: string;
  /** Class and function names of a Go crash that ended an earlier process of this extension. */
  previousCrash?: string;
  /** Present only for a mini-box instance that routes by name; mini-box smart routing is not offered yet. */
  routingDecisions?: CoreRoutingDecisionCounts;
  nodeFailover?: NodeFailoverReport;
}

export interface OverheadAttributionSnapshot {
  appLayerHeartbeatCount: number;
  coreAutoProbeCount: number;
  appActiveProbeCount: number;
  userBusinessRxBytes: number;
  userBusinessTxBytes: number;
  protocolKeepaliveNote: string;
  ioStats: BridgeIoStats | null;
}

export interface StabilityTelemetrySnapshot {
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
  lastDisconnectReason: string;
  disconnectReasonCounts: Array<string>;
  latestPowerSnapshot: PowerSnapshot | null;
  latestCoreMetrics: CoreRuntimeMetricsSnapshot | null;
  overheadAttribution: OverheadAttributionSnapshot;
  lastExitSummary: string;
  appKilledRecords: Array<AppKilledDiagnosticRecord>;
  /** The latest session that ended without this app ending it, or null. */
  lastVpnLoss?: VpnLossRecord | null;
  batteryUsageSummaries: Array<string>;
  appEventMarkers: Array<string>;
}

const MAX_EVENT_MARKERS: number = 60;
const MAX_RECOVERY_SAMPLES: number = 40;
const MAX_DIAGNOSTIC_RECORDS: number = 20;

export class TelemetryMetrics {
  private sessionStartCount: number = 0;
  private connectedSuccessCount: number = 0;
  private disconnectCount: number = 0;
  private unplannedDisconnectCount: number = 0;
  private reconnectAttemptCount: number = 0;
  private reconnectSuccessCount: number = 0;
  private autoRecoverySuccessCount: number = 0;
  private fakeConnectionDetectedCount: number = 0;
  private manualInterventionCount: number = 0;
  private networkSwitchCount: number = 0;
  private serviceReclaimCount: number = 0;
  private authDeniedCount: number = 0;
  private appActiveProbeCount: number = 0;
  private coreAutoProbeCount: number = 0;

  private activeConnectedSinceMs: number = 0;
  private continuousTunnelSinceMs: number = 0;
  private continuousTunnelStopped: boolean = true;
  private lastCoreSessionId: number = 0;
  private lastMetricsSampledAtMs: number = 0;
  private cumulativeConnectedDurationMs: number = 0;
  private longestOutageMs: number = 0;
  private lastEndToEndLatencyMs: number = 0;
  private recoveryDurationsMs: Array<number> = [];
  private lastDisconnectReason: string = '';
  private reasonHistogram: Map<string, number> = new Map<string, number>();
  private latestPowerSnapshot: PowerSnapshot | null = null;
  private latestCoreMetrics: CoreRuntimeMetricsSnapshot | null = null;
  private latestIoStats: BridgeIoStats | null = null;
  private lastExitSummary: string = '';
  private appKilledRecords: Array<AppKilledDiagnosticRecord> = [];
  private lastVpnLoss: VpnLossRecord | null = null;
  private batteryUsageSummaries: Array<string> = [];
  private appEventMarkers: Array<string> = [];

  public recordSessionAttempt(): void {
    this.sessionStartCount += 1;
  }

  public recordConnected(nowMs: number, isReconnect: boolean): void {
    this.connectedSuccessCount += 1;
    if (isReconnect) {
      this.reconnectSuccessCount += 1;
    }
    this.activeConnectedSinceMs = nowMs;
    this.continuousTunnelStopped = false;

    // Never clobber an active running Go core tunnel start time (e.g. cold UI reattach or physical handoff).
    if (
      this.latestCoreMetrics !== null &&
      this.latestCoreMetrics.running &&
      this.latestCoreMetrics.uptimeMs > 0 &&
      this.lastMetricsSampledAtMs > 0
    ) {
      const inferredCoreStart: number = this.lastMetricsSampledAtMs - this.latestCoreMetrics.uptimeMs;
      if (inferredCoreStart > 0 && (this.continuousTunnelSinceMs <= 0 || inferredCoreStart < this.continuousTunnelSinceMs)) {
        this.continuousTunnelSinceMs = inferredCoreStart;
      }
    }
    if (this.continuousTunnelSinceMs <= 0) {
      this.continuousTunnelSinceMs = nowMs;
    }
  }

  public recordReconnectAttempt(): void {
    this.reconnectAttemptCount += 1;
  }

  public recordDisconnect(
    reason: string,
    nowMs: number,
    unplanned: boolean = false,
    preserveContinuousTunnel: boolean = false
  ): void {
    this.closeActiveUptime(nowMs, preserveContinuousTunnel);
    this.disconnectCount += 1;
    if (unplanned) {
      this.unplannedDisconnectCount += 1;
    }
    const cleanReason: string = Sanitizer.redactText(reason.trim());
    const key: string = cleanReason.length > 0 ? cleanReason : 'unspecified';
    this.lastDisconnectReason = key;
    const prevCount: number = this.reasonHistogram.get(key) ?? 0;
    this.reasonHistogram.set(key, prevCount + 1);
  }

  public recordFakeConnectionDetected(reason: string, nowMs: number): void {
    this.fakeConnectionDetectedCount += 1;
    this.recordMarker(`fake_conn@${nowMs}:${reason}`);
  }

  public recordRecoveryCompleted(durationMs: number, nowMs: number): void {
    const safeDur: number = durationMs >= 0 ? durationMs : 0;
    this.autoRecoverySuccessCount += 1;
    this.recoveryDurationsMs.push(safeDur);
    if (this.recoveryDurationsMs.length > MAX_RECOVERY_SAMPLES) {
      this.recoveryDurationsMs.shift();
    }
    if (safeDur > this.longestOutageMs) {
      this.longestOutageMs = safeDur;
    }
    this.recordMarker(`recovered_in_${safeDur}ms@${nowMs}`);
  }

  public recordManualIntervention(reason: string): void {
    this.manualInterventionCount += 1;
    this.recordMarker(`manual:${reason}`);
  }

  public recordEndToEndLatency(latencyMs: number): void {
    if (latencyMs >= 0) {
      this.lastEndToEndLatencyMs = latencyMs;
    }
  }

  public recordAppActiveProbe(): void {
    this.appActiveProbeCount += 1;
  }

  public recordNetworkSwitch(): void {
    this.networkSwitchCount += 1;
  }

  /** The system's notice explains an unplanned disconnect that recordDisconnect has already counted. */
  public recordServiceReclaim(nowMs: number): void {
    this.closeActiveUptime(nowMs, false);
    this.serviceReclaimCount += 1;
    this.recordMarker(`service_reclaimed@${nowMs}`);
  }

  public recordAuthDenied(): void {
    this.authDeniedCount += 1;
  }

  public updatePowerSnapshot(snap: PowerSnapshot): void {
    this.latestPowerSnapshot = snap;
  }

  /**
   * Keeps routing decision counts from the core only when all four are non-negative safe integers, as a
   * copy with exactly those four; anything else is dropped rather than shown.
   */
  public static normalizeRoutingDecisions(
    raw: CoreRoutingDecisionCounts | null | undefined
  ): CoreRoutingDecisionCounts | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object') {
      return undefined;
    }
    const counts: Array<number> = [raw.named, raw.dnsKept, raw.undetermined, raw.refusedQuic];
    for (let i = 0; i < counts.length; i++) {
      if (!Number.isSafeInteger(counts[i]) || counts[i] < 0) {
        return undefined;
      }
    }
    return {
      named: raw.named,
      dnsKept: raw.dnsKept,
      undetermined: raw.undetermined,
      refusedQuic: raw.refusedQuic
    };
  }

  /** Keeps a report on the nodes only when it is one: the node in use is among those named, each once. */
  public static normalizeNodeFailover(raw: NodeFailoverReport | null | undefined): NodeFailoverReport | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object' || !Array.isArray(raw.nodes)) {
      return undefined;
    }
    const nodes: Array<string> = raw.nodes.filter((n: string, i: number): boolean =>
      typeof n === 'string' && /^[a-z0-9_-]{1,64}$/.test(n) && raw.nodes.indexOf(n) === i);
    const counts: Array<number> = [raw.changes, raw.trials, raw.alarms, raw.nobody, raw.backups];
    if (nodes.length !== raw.nodes.length || nodes.length < 2 || nodes.indexOf(raw.node) < 0 ||
      counts.some((n: number): boolean => !Number.isSafeInteger(n) || n < 0)) {
      return undefined;
    }
    const report: NodeFailoverReport = {
      node: raw.node, changes: raw.changes, trials: raw.trials, alarms: raw.alarms, nobody: raw.nobody,
      backups: raw.backups, nodes: nodes
    };
    if (raw.from !== undefined && nodes.indexOf(raw.from) >= 0 && raw.atMs !== undefined &&
      Number.isSafeInteger(raw.atMs) && raw.atMs > 0) {
      report.from = raw.from;
      report.atMs = raw.atMs;
      report.reason = raw.reason === 'answer' ? 'answer' : 'connection';
    }
    return report;
  }

  public updateCoreMetrics(metrics: CoreRuntimeMetricsSnapshot, sampledAtMs: number = Date.now()): void {
    const prevSessionId: number = this.lastCoreSessionId;
    if (metrics.tunChannelAlive === false) {
      metrics.running = false;
    }
    if (metrics.routingDecisions !== undefined) {
      metrics.routingDecisions = metrics.running
        ? TelemetryMetrics.normalizeRoutingDecisions(metrics.routingDecisions) : undefined;
    }
    this.latestCoreMetrics = metrics;
    this.lastMetricsSampledAtMs = sampledAtMs > 0 ? sampledAtMs : Date.now();
    if (metrics.running) {
      this.continuousTunnelStopped = false;
      if (metrics.sessionId > 0 && prevSessionId > 0 && metrics.sessionId !== prevSessionId) {
        // Real Go core restart: re-anchor continuous tunnel timer to the new core session start
        const newStart: number = this.lastMetricsSampledAtMs - (metrics.uptimeMs > 0 ? metrics.uptimeMs : 0);
        this.continuousTunnelSinceMs = newStart > 0 ? newStart : this.lastMetricsSampledAtMs;
      } else if (metrics.uptimeMs > 0) {
        const inferredCoreStart: number = this.lastMetricsSampledAtMs - metrics.uptimeMs;
        if (this.continuousTunnelSinceMs <= 0 || (inferredCoreStart > 0 && inferredCoreStart < this.continuousTunnelSinceMs)) {
          this.continuousTunnelSinceMs = inferredCoreStart;
        }
      }
      if (metrics.sessionId > 0) {
        this.lastCoreSessionId = metrics.sessionId;
      }
    } else {
      // Do not keep accumulating active time until a later UI disconnect.
      this.closeActiveUptime(this.lastMetricsSampledAtMs, false);
    }
  }

  public resetActiveSessionUptime(): void {
    this.activeConnectedSinceMs = 0;
    this.continuousTunnelSinceMs = 0;
    this.continuousTunnelStopped = true;
    this.lastCoreSessionId = 0;
    this.lastMetricsSampledAtMs = 0;
    this.latestCoreMetrics = null;
  }

  public updateIoStats(stats: BridgeIoStats): void {
    this.latestIoStats = stats;
  }

  public setLastExitSummary(summary: string): void {
    const clean: string = Sanitizer.redactText(summary.trim());
    if (clean.length > 0) {
      this.lastExitSummary = clean;
    }
  }

  public recordAppKilled(record: AppKilledDiagnosticRecord): void {
    this.appKilledRecords.push({
      occurredAtMs: record.occurredAtMs,
      receivedAtMs: record.receivedAtMs,
      deliveryDelayMs: record.deliveryDelayMs,
      isDelayedDelivery: record.isDelayedDelivery,
      reason: Sanitizer.redactText(record.reason),
      foreground: record.foreground
    });
    if (this.appKilledRecords.length > MAX_DIAGNOSTIC_RECORDS) {
      this.appKilledRecords.shift();
    }
  }

  public recordVpnLoss(loss: VpnLossRecord, previous: VpnLossRecord | null, nowMs: number): void {
    // A delayed earlier notice can correct a crash into a reclaim or vice versa. Only the current
    // loss's previous attribution counts here, never the preceding session's lastVpnLoss.
    const counted: boolean = previous?.cause === 'low_memory' || previous?.cause === 'system_ended';
    const reclaimed: boolean = loss.cause === 'low_memory' || loss.cause === 'system_ended';
    this.lastVpnLoss = loss;
    if (reclaimed && !counted) {
      this.recordServiceReclaim(nowMs);
    } else if (counted && !reclaimed) {
      this.serviceReclaimCount = Math.max(0, this.serviceReclaimCount - 1);
      this.recordMarker(`service_reclaim_corrected@${nowMs}`);
    }
  }

  public recordBatteryUsage(summary: string): void {
    const clean: string = Sanitizer.redactText(summary.trim());
    if (clean.length === 0) {
      return;
    }
    this.batteryUsageSummaries.push(clean);
    if (this.batteryUsageSummaries.length > MAX_DIAGNOSTIC_RECORDS) {
      this.batteryUsageSummaries.shift();
    }
  }

  public recordMarker(rawMarker: string): void {
    const clean: string = Sanitizer.redactText(rawMarker);
    this.appEventMarkers.push(clean);
    if (this.appEventMarkers.length > MAX_EVENT_MARKERS) {
      this.appEventMarkers.shift();
    }
  }

  public getSnapshot(nowMs: number): StabilityTelemetrySnapshot {
    const activeUptime: number = this.activeConnectedSinceMs > 0 && nowMs >= this.activeConnectedSinceMs
      ? nowMs - this.activeConnectedSinceMs
      : 0;
    let effectiveContinuousUptime: number = 0;
    if (!this.continuousTunnelStopped) {
      const continuousUptime: number = this.continuousTunnelSinceMs > 0 && nowMs >= this.continuousTunnelSinceMs
        ? nowMs - this.continuousTunnelSinceMs
        : activeUptime;
      let projectedCoreUptime: number = 0;
      if (
        this.latestCoreMetrics !== null &&
        this.latestCoreMetrics.running &&
        this.latestCoreMetrics.uptimeMs > 0
      ) {
        const elapsedSinceSample: number = this.lastMetricsSampledAtMs > 0 && nowMs >= this.lastMetricsSampledAtMs
          ? nowMs - this.lastMetricsSampledAtMs
          : 0;
        projectedCoreUptime = this.latestCoreMetrics.uptimeMs + elapsedSinceSample;
      }
      effectiveContinuousUptime = continuousUptime > projectedCoreUptime
        ? continuousUptime
        : projectedCoreUptime;
    }

    const reasonSummary: Array<string> = [];
    this.reasonHistogram.forEach((count: number, key: string) => {
      reasonSummary.push(`${key}:${count}`);
    });
    const markersCopy: Array<string> = [];
    for (let i = 0; i < this.appEventMarkers.length; i++) {
      markersCopy.push(this.appEventMarkers[i]);
    }
    const recoveriesCopy: Array<number> = [];
    for (let i = 0; i < this.recoveryDurationsMs.length; i++) {
      recoveriesCopy.push(this.recoveryDurationsMs[i]);
    }
    const killedCopy: Array<AppKilledDiagnosticRecord> = [];
    for (let i = 0; i < this.appKilledRecords.length; i++) {
      killedCopy.push(this.appKilledRecords[i]);
    }
    const batteryCopy: Array<string> = [];
    for (let i = 0; i < this.batteryUsageSummaries.length; i++) {
      batteryCopy.push(this.batteryUsageSummaries[i]);
    }
    const rxBytes: number = this.latestCoreMetrics !== null && this.latestCoreMetrics.tunRxBytes !== undefined
      ? this.latestCoreMetrics.tunRxBytes
      : 0;
    const txBytes: number = this.latestCoreMetrics !== null && this.latestCoreMetrics.tunTxBytes !== undefined
      ? this.latestCoreMetrics.tunTxBytes
      : 0;

    return {
      collectedAtMs: nowMs,
      sessionStartCount: this.sessionStartCount,
      connectedSuccessCount: this.connectedSuccessCount,
      disconnectCount: this.disconnectCount,
      unplannedDisconnectCount: this.unplannedDisconnectCount,
      reconnectAttemptCount: this.reconnectAttemptCount,
      reconnectSuccessCount: this.reconnectSuccessCount,
      autoRecoverySuccessCount: this.autoRecoverySuccessCount,
      fakeConnectionDetectedCount: this.fakeConnectionDetectedCount,
      manualInterventionCount: this.manualInterventionCount,
      networkSwitchCount: this.networkSwitchCount,
      serviceReclaimCount: this.serviceReclaimCount,
      authDeniedCount: this.authDeniedCount,
      activeSessionUptimeMs: activeUptime,
      continuousTunnelUptimeMs: effectiveContinuousUptime,
      postRecoveryUptimeMs: activeUptime,
      lastMetricsSampledAtMs: this.lastMetricsSampledAtMs,
      cumulativeConnectedDurationMs: this.cumulativeConnectedDurationMs + activeUptime,
      longestOutageMs: this.longestOutageMs,
      lastEndToEndLatencyMs: this.lastEndToEndLatencyMs,
      recoveryDurationsMs: recoveriesCopy,
      lastDisconnectReason: this.lastDisconnectReason,
      disconnectReasonCounts: reasonSummary,
      latestPowerSnapshot: this.latestPowerSnapshot,
      latestCoreMetrics: this.latestCoreMetrics,
      overheadAttribution: {
        appLayerHeartbeatCount: 0,
        coreAutoProbeCount: this.coreAutoProbeCount,
        appActiveProbeCount: this.appActiveProbeCount,
        userBusinessRxBytes: rxBytes,
        userBusinessTxBytes: txBytes,
        protocolKeepaliveNote: '无应用层定时心跳；默认关闭核心 URLTest 自动测速，仅保留传输协议必需保活',
        ioStats: this.latestIoStats
      },
      lastExitSummary: this.lastExitSummary,
      appKilledRecords: killedCopy,
      lastVpnLoss: this.lastVpnLoss,
      batteryUsageSummaries: batteryCopy,
      appEventMarkers: markersCopy
    };
  }

  private closeActiveUptime(nowMs: number, preserveContinuousTunnel: boolean): void {
    if (this.activeConnectedSinceMs > 0 && nowMs >= this.activeConnectedSinceMs) {
      this.cumulativeConnectedDurationMs += (nowMs - this.activeConnectedSinceMs);
    }
    this.activeConnectedSinceMs = 0;
    if (!preserveContinuousTunnel) {
      this.continuousTunnelSinceMs = 0;
      this.continuousTunnelStopped = true;
    }
  }
}
