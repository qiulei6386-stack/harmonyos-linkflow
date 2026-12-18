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

export type ConnectionHealthVerdict =
  | 'DISCONNECTED'
  | 'CONNECTING'
  | 'TUN_ACTIVE_E2E_UNVERIFIED'
  | 'HEALTHY_VERIFIED'
  | 'IDLE_UNKNOWN'
  | 'SUSPECTED_FAKE_CONNECTION'
  | 'PHYSICAL_OFFLINE'
  | 'TARGET_OR_UPSTREAM_ISSUE'
  | 'FAILED';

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
  dropCount: number;
  observationState: TunObservationState;
}

export interface EndToEndEvidence {
  status: EndToEndStatus;
  latencyMs: number;
  checkedAtMs: number;
  usedDirectFallback: boolean;
  detail: string;
}

export interface FakeConnectionAssessment {
  verdict: ConnectionHealthVerdict;
  isFakeConnectionSuspected: boolean;
  shouldTriggerBoundedRecovery: boolean;
  summary: string;
}

export interface LayeredConnectionEvidence {
  capturedAtMs: number;
  overallState: ConnectionState;
  hostApp: HostAppEvidence;
  vpnService: VpnServiceEvidence;
  singBoxCore: SingBoxCoreEvidence;
  tunForwarding: TunForwardingEvidence;
  endToEnd: EndToEndEvidence;
  healthAssessment: FakeConnectionAssessment;
}

export interface ProbeAllowanceResult {
  allowed: boolean;
  reason: string;
}

export class RateLimitedProbeGate {
  private readonly minIntervalMs: number;
  private readonly maxIntervalMs: number;
  private lastProbeMs: number = 0;
  private consecutiveFailures: number = 0;

  public constructor(minIntervalMs: number = 30000, maxIntervalMs: number = 300000) {
    this.minIntervalMs = minIntervalMs;
    this.maxIntervalMs = maxIntervalMs >= minIntervalMs ? maxIntervalMs : minIntervalMs;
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
    const shift: number = this.consecutiveFailures > 4 ? 4 : this.consecutiveFailures;
    const rawCooldown: number = this.minIntervalMs * Math.pow(2, shift);
    const effectiveCooldown: number = rawCooldown > this.maxIntervalMs ? this.maxIntervalMs : rawCooldown;
    if (this.lastProbeMs > 0 && nowMs - this.lastProbeMs < effectiveCooldown) {
      const waitMs: number = effectiveCooldown - (nowMs - this.lastProbeMs);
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

  public recordProbeOutcome(nowMs: number, succeeded: boolean): void {
    this.lastProbeMs = nowMs;
    if (succeeded) {
      this.consecutiveFailures = 0;
    } else {
      this.consecutiveFailures += 1;
    }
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
    hasActiveRequests: boolean,
    dropCount: number = 0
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
      dropCount: dropCount,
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

  /**
   * Anti-fake-connection judge: never promotes VPN icon / process alive / tunFd alone to HEALTHY_VERIFIED.
   */
  public static evaluateHealth(
    overallState: ConnectionState,
    vpnAlive: boolean,
    tunFd: number,
    coreRunning: boolean,
    physicalNetAvailable: boolean,
    tunEvidence: TunForwardingEvidence,
    endToEnd: EndToEndEvidence,
    nowMs: number
  ): FakeConnectionAssessment {
    if (overallState === ConnectionState.DISCONNECTED) {
      return {
        verdict: 'DISCONNECTED',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '连接已断开'
      };
    }
    if (
      overallState === ConnectionState.CONNECTING ||
      overallState === ConnectionState.RETRYING ||
      overallState === ConnectionState.DISCONNECTING
    ) {
      return {
        verdict: 'CONNECTING',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: `状态迁移中 (${overallState})`
      };
    }
    if (overallState === ConnectionState.FAILED || overallState === ConnectionState.ACTION_REQUIRED) {
      return {
        verdict: 'FAILED',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: `连接停留在终止态 (${overallState})`
      };
    }
    if (!physicalNetAvailable) {
      return {
        verdict: 'PHYSICAL_OFFLINE',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '底层物理网络离线，挂起探测等待系统恢复事件'
      };
    }
    if (!vpnAlive || tunFd < 0 || !coreRunning) {
      return {
        verdict: 'SUSPECTED_FAKE_CONNECTION',
        isFakeConnectionSuspected: true,
        shouldTriggerBoundedRecovery: true,
        summary: '界面态未同步底层：VPN/TUN/sing-box 任一层未存活，禁止假连接伪装'
      };
    }
    if (endToEnd.status === 'TUNNEL_FAILURE' || endToEnd.status === 'DNS_ERROR') {
      return {
        verdict: 'SUSPECTED_FAKE_CONNECTION',
        isFakeConnectionSuspected: true,
        shouldTriggerBoundedRecovery: true,
        summary: `VPN/TUN/核心看似存活，但真实请求失败 (${endToEnd.status})，触发有界恢复`
      };
    }
    if (tunEvidence.observationState === 'DEGRADED') {
      return {
        verdict: 'SUSPECTED_FAKE_CONNECTION',
        isFakeConnectionSuspected: true,
        shouldTriggerBoundedRecovery: true,
        summary: '检测到有出站请求但无回包增量或存在错误，疑似假连接断流'
      };
    }
    if (endToEnd.status === 'TARGET_ERROR') {
      return {
        verdict: 'TARGET_OR_UPSTREAM_ISSUE',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '隧道已将流量送达目标端点，目标站点返回非 2xx 状态（非本地断流）'
      };
    }
    if (endToEnd.status === 'VERIFIED_EXPECTED_CHANNEL') {
      if (tunEvidence.observationState === 'IDLE_UNKNOWN' && endToEnd.checkedAtMs > 0 && nowMs - endToEnd.checkedAtMs > 60000) {
        return {
          verdict: 'IDLE_UNKNOWN',
          isFakeConnectionSuspected: false,
          shouldTriggerBoundedRecovery: false,
          summary: '空闲期间无业务流量 (IDLE_UNKNOWN)，禁止误判为断流'
        };
      }
      return {
        verdict: 'HEALTHY_VERIFIED',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: `端到端请求已验证通过 (${endToEnd.latencyMs}ms)`
      };
    }
    return {
      verdict: 'TUN_ACTIVE_E2E_UNVERIFIED',
      isFakeConnectionSuspected: false,
      shouldTriggerBoundedRecovery: false,
      summary: 'TUN 与内核已启动，但尚未完成端到端请求验证（禁止仅凭 VPN 图标认定正常）'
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
    nowMs: number,
    physicalNetAvailable: boolean = true
  ): LayeredConnectionEvidence {
    const routeSummary: string = vpnSnap.tunFd >= 0
      ? `split=${vpnSnap.activeSplitMode} count=${vpnSnap.appliedSplitCount}`
      : 'none';
    const resolvedSession: number = coreMetrics !== null && coreMetrics.sessionId > 0
      ? coreMetrics.sessionId
      : coreSessionId;
    const assessment: FakeConnectionAssessment = ConnectionDiagnostics.evaluateHealth(
      overallState,
      vpnSnap.extensionAlive,
      vpnSnap.tunFd,
      coreRunning,
      physicalNetAvailable,
      tunEvidence,
      endToEnd,
      nowMs
    );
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
      endToEnd: endToEnd,
      healthAssessment: assessment
    };
  }
}
