import { ConnectionState, Stage1ProbePhase } from '../common/ProbeModels';
import type { VpnProbeSnapshot } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { CoreRuntimeMetricsSnapshot } from './TelemetryMetrics';

export type HostAppLifecycleState =
  | 'FOREGROUND'
  | 'BACKGROUND'
  | 'RELAUNCHED'
  | 'CRASH_DETECTED';

export type TunObservationState =
  | 'IDLE_UNKNOWN'
  | 'ACTIVE_FLOWING'
  | 'DEGRADED';

export type EndToEndStatus =
  | 'UNTESTED'
  | 'VERIFIED_EXPECTED_CHANNEL'
  | 'TARGET_ERROR'
  | 'OFFLINE_PHYSICAL'
  | 'DNS_ERROR'
  | 'TUNNEL_FAILURE';

export interface HostAppEvidence {
  lifecycleState: HostAppLifecycleState;
  lastTransitionMs: number;
  uiVisible: boolean;
}

export interface VpnServiceEvidence {
  authorizationGranted: boolean | null;
  extensionAlive: boolean;
  phase: Stage1ProbePhase;
  tunFd: number;
  previousTunFd: number;
  routeSummary: string;
}

export interface SingBoxCoreEvidence {
  loaded: boolean;
  running: boolean;
  sessionId: number;
  lastErrorCode: string;
  restartReason: string;
}

export interface TunForwardingEvidence {
  rxBytes: number;
  txBytes: number;
  rxDeltaBytes: number;
  txDeltaBytes: number;
  errorCount: number;
  observationState: TunObservationState;
}

export interface EndToEndEvidence {
  status: EndToEndStatus;
  latencyMs: number;
  checkedAtMs: number;
  usedDirectFallback: boolean;
  detail: string;
}

export interface LayeredConnectionEvidence {
  capturedAtMs: number;
  overallState: ConnectionState;
  hostApp: HostAppEvidence;
  vpnService: VpnServiceEvidence;
  singBoxCore: SingBoxCoreEvidence;
  tunForwarding: TunForwardingEvidence;
  endToEnd: EndToEndEvidence;
}

export interface ProbeAllowanceResult {
  allowed: boolean;
  reason: string;
}

export class RateLimitedProbeGate {
  private readonly minIntervalMs: number;
  private lastProbeMs: number = 0;

  public constructor(minIntervalMs: number = 30000) {
    this.minIntervalMs = minIntervalMs;
  }

  public canRunProbe(
    nowMs: number,
    isScreenActive: boolean,
    physicalNetworkAvailable: boolean,
    allowBackgroundWakeup: boolean = false
  ): ProbeAllowanceResult {
    if (!physicalNetworkAvailable) {
      return {
        allowed: false,
        reason: 'Skipped probe while physical network is offline (avoid futile wakeups).'
      };
    }
    if (!isScreenActive && !allowBackgroundWakeup) {
      return {
        allowed: false,
        reason: 'Skipped probe while screen is locked/off to preserve battery.'
      };
    }
    if (this.lastProbeMs > 0 && nowMs - this.lastProbeMs < this.minIntervalMs) {
      const waitMs: number = this.minIntervalMs - (nowMs - this.lastProbeMs);
      return {
        allowed: false,
        reason: `Probe rate-limited (${waitMs}ms remaining before next allowed check).`
      };
    }
    return {
      allowed: true,
      reason: 'Rate limit and device state allow bounded verification probe.'
    };
  }

  public recordProbeAttempt(nowMs: number): void {
    this.lastProbeMs = nowMs;
  }
}

export class ConnectionDiagnostics {
  /**
   * Assesses TUN traffic counters without misclassifying normal idle periods as disconnects.
   */
  public static assessTunForwarding(
    rxBytes: number,
    txBytes: number,
    prevRxBytes: number,
    prevTxBytes: number,
    errorCount: number,
    hasActiveRequests: boolean
  ): TunForwardingEvidence {
    const rxDelta: number = rxBytes >= prevRxBytes ? rxBytes - prevRxBytes : rxBytes;
    const txDelta: number = txBytes >= prevTxBytes ? txBytes - prevTxBytes : txBytes;
    let state: TunObservationState = 'IDLE_UNKNOWN';
    if (errorCount > 0 || (hasActiveRequests && txDelta > 0 && rxDelta === 0)) {
      state = 'DEGRADED';
    } else if (rxDelta > 0 || txDelta > 0) {
      state = 'ACTIVE_FLOWING';
    }
    return {
      rxBytes: rxBytes,
      txBytes: txBytes,
      rxDeltaBytes: rxDelta,
      txDeltaBytes: txDelta,
      errorCount: errorCount,
      observationState: state
    };
  }

  public static classifyEndToEndOutcome(
    succeeded: boolean,
    latencyMs: number,
    physicalNetAvailable: boolean,
    dnsFailure: boolean,
    targetHttpFailure: boolean,
    rawDetail: string,
    checkedAtMs: number
  ): EndToEndEvidence {
    const cleanDetail: string = Sanitizer.redactText(rawDetail);
    if (succeeded) {
      return {
        status: 'VERIFIED_EXPECTED_CHANNEL',
        latencyMs: latencyMs,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        detail: cleanDetail.length > 0 ? cleanDetail : 'Authorized target verified through tunnel.'
      };
    }
    let status: EndToEndStatus = 'TUNNEL_FAILURE';
    if (!physicalNetAvailable) {
      status = 'OFFLINE_PHYSICAL';
    } else if (dnsFailure) {
      status = 'DNS_ERROR';
    } else if (targetHttpFailure) {
      status = 'TARGET_ERROR';
    }
    return {
      status: status,
      latencyMs: latencyMs,
      checkedAtMs: checkedAtMs,
      usedDirectFallback: false,
      detail: cleanDetail
    };
  }

  public static buildSnapshot(
    overallState: ConnectionState,
    hostApp: HostAppEvidence,
    vpnSnap: VpnProbeSnapshot,
    coreLoaded: boolean,
    coreRunning: boolean,
    coreSessionId: number,
    coreErrorCode: string,
    restartReason: string,
    tunEvidence: TunForwardingEvidence,
    endToEnd: EndToEndEvidence,
    coreMetrics: CoreRuntimeMetricsSnapshot | null,
    nowMs: number
  ): LayeredConnectionEvidence {
    const routeSummary: string = vpnSnap.tunFd >= 0
      ? `split=${vpnSnap.activeSplitMode} count=${vpnSnap.appliedSplitCount}`
      : 'none';
    const resolvedSession: number = coreMetrics !== null && coreMetrics.sessionId > 0
      ? coreMetrics.sessionId
      : coreSessionId;
    return {
      capturedAtMs: nowMs,
      overallState: overallState,
      hostApp: hostApp,
      vpnService: {
        authorizationGranted: vpnSnap.authorizationGranted,
        extensionAlive: vpnSnap.extensionAlive,
        phase: vpnSnap.phase,
        tunFd: vpnSnap.tunFd,
        previousTunFd: vpnSnap.previousTunFd,
        routeSummary: routeSummary
      },
      singBoxCore: {
        loaded: coreLoaded,
        running: coreRunning,
        sessionId: resolvedSession,
        lastErrorCode: coreErrorCode,
        restartReason: Sanitizer.redactText(restartReason)
      },
      tunForwarding: tunEvidence,
      endToEnd: endToEnd
    };
  }
}
