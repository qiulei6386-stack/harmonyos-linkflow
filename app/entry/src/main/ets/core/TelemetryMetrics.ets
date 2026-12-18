import type { PowerSnapshot } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';

export interface CoreRuntimeMetricsSnapshot {
  sessionId: number;
  running: boolean;
  uptimeMs: number;
  startCount: number;
  startFailureCount: number;
  stopCount: number;
  networkSwitches: number;
  protectSuccess: number;
  protectFailure: number;
  heapAllocBytes: number;
  heapSysBytes: number;
  numGoroutine: number;
  numGc: number;
  memLimitMb: number;
}

export interface StabilityTelemetrySnapshot {
  collectedAtMs: number;
  sessionStartCount: number;
  connectedSuccessCount: number;
  disconnectCount: number;
  reconnectAttemptCount: number;
  reconnectSuccessCount: number;
  networkSwitchCount: number;
  serviceReclaimCount: number;
  authDeniedCount: number;
  activeSessionUptimeMs: number;
  cumulativeConnectedDurationMs: number;
  lastDisconnectReason: string;
  disconnectReasonCounts: Array<string>;
  latestPowerSnapshot: PowerSnapshot | null;
  latestCoreMetrics: CoreRuntimeMetricsSnapshot | null;
  appEventMarkers: Array<string>;
}

const MAX_EVENT_MARKERS: number = 60;

export class TelemetryMetrics {
  private sessionStartCount: number = 0;
  private connectedSuccessCount: number = 0;
  private disconnectCount: number = 0;
  private reconnectAttemptCount: number = 0;
  private reconnectSuccessCount: number = 0;
  private networkSwitchCount: number = 0;
  private serviceReclaimCount: number = 0;
  private authDeniedCount: number = 0;

  private activeConnectedSinceMs: number = 0;
  private cumulativeConnectedDurationMs: number = 0;
  private lastDisconnectReason: string = '';
  private reasonHistogram: Map<string, number> = new Map<string, number>();
  private latestPowerSnapshot: PowerSnapshot | null = null;
  private latestCoreMetrics: CoreRuntimeMetricsSnapshot | null = null;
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
  }

  public recordReconnectAttempt(): void {
    this.reconnectAttemptCount += 1;
  }

  public recordDisconnect(reason: string, nowMs: number): void {
    this.closeActiveUptime(nowMs);
    this.disconnectCount += 1;
    const cleanReason: string = Sanitizer.redactText(reason.trim());
    const key: string = cleanReason.length > 0 ? cleanReason : 'unspecified';
    this.lastDisconnectReason = key;
    const prevCount: number = this.reasonHistogram.get(key) ?? 0;
    this.reasonHistogram.set(key, prevCount + 1);
  }

  public recordNetworkSwitch(): void {
    this.networkSwitchCount += 1;
  }

  public recordServiceReclaim(nowMs: number): void {
    this.closeActiveUptime(nowMs);
    this.serviceReclaimCount += 1;
    this.recordMarker(`service_reclaimed@${nowMs}`);
  }

  public recordAuthDenied(): void {
    this.authDeniedCount += 1;
  }

  public updatePowerSnapshot(snap: PowerSnapshot): void {
    this.latestPowerSnapshot = snap;
  }

  public updateCoreMetrics(metrics: CoreRuntimeMetricsSnapshot): void {
    this.latestCoreMetrics = metrics;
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
    const reasonSummary: Array<string> = [];
    this.reasonHistogram.forEach((count: number, key: string) => {
      reasonSummary.push(`${key}:${count}`);
    });
    const markersCopy: Array<string> = [];
    for (let i = 0; i < this.appEventMarkers.length; i++) {
      markersCopy.push(this.appEventMarkers[i]);
    }
    return {
      collectedAtMs: nowMs,
      sessionStartCount: this.sessionStartCount,
      connectedSuccessCount: this.connectedSuccessCount,
      disconnectCount: this.disconnectCount,
      reconnectAttemptCount: this.reconnectAttemptCount,
      reconnectSuccessCount: this.reconnectSuccessCount,
      networkSwitchCount: this.networkSwitchCount,
      serviceReclaimCount: this.serviceReclaimCount,
      authDeniedCount: this.authDeniedCount,
      activeSessionUptimeMs: activeUptime,
      cumulativeConnectedDurationMs: this.cumulativeConnectedDurationMs + activeUptime,
      lastDisconnectReason: this.lastDisconnectReason,
      disconnectReasonCounts: reasonSummary,
      latestPowerSnapshot: this.latestPowerSnapshot,
      latestCoreMetrics: this.latestCoreMetrics,
      appEventMarkers: markersCopy
    };
  }

  private closeActiveUptime(nowMs: number): void {
    if (this.activeConnectedSinceMs > 0 && nowMs >= this.activeConnectedSinceMs) {
      this.cumulativeConnectedDurationMs += (nowMs - this.activeConnectedSinceMs);
    }
    this.activeConnectedSinceMs = 0;
  }
}
