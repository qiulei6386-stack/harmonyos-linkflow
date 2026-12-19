import { ConnectionState, SplitTunnelMode, Stage1ProbePhase } from '../common/ProbeModels';
import type { Ipv6TunnelCoverageState, VpnProbeSnapshot } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { CoreRuntimeMetricsSnapshot } from './TelemetryMetrics';

export type HostAppLifecycleState =
  | 'FOREGROUND'
  | 'UI_HIDDEN'
  | 'BACKGROUND'
  | 'UI_FROZEN'
  | 'LAUNCHER_PROCESS_EXITED'
  | 'VPN_EXT_RECLAIMED'
  | 'USER_FORCE_STOPPED'
  | 'RELAUNCHED'
  | 'CRASH_DETECTED';

export type TunObservationState =
  | 'IDLE_UNKNOWN'
  | 'ACTIVE_FLOWING'
  | 'DEGRADED';

export type EndToEndStatus =
  | 'UNTESTED'
  | 'VERIFYING'
  | 'VERIFIED_EXPECTED_CHANNEL'
  | 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED'
  | 'VERIFY_SAMPLE_TIMEOUT'
  | 'VERIFY_INVALIDATED'
  | 'CHANNEL_BYPASSED'
  | 'TARGET_ERROR'
  | 'OFFLINE_PHYSICAL'
  | 'DNS_ERROR'
  | 'TUNNEL_FAILURE';

export type ConnectionHealthVerdict =
  | 'DISCONNECTED'
  | 'CONNECTING'
  | 'DISCONNECTING'
  | 'ACTION_REQUIRED'
  | 'TUN_ACTIVE_E2E_UNVERIFIED'
  | 'VERIFYING_E2E'
  | 'HEALTHY_VERIFIED'
  | 'IDLE_UNKNOWN'
  | 'SUSPECTED_FAKE_CONNECTION'
  | 'PHYSICAL_OFFLINE'
  | 'TARGET_OR_UPSTREAM_ISSUE'
  | 'FAILED';

/**
 * Fine-grained verification & lifecycle stage layered on top of the 7-state ConnectionState model.
 * Strictly separates DISCONNECTING from ESTABLISHING, and ACTION_REQUIRED / FAILED from CONFIRMED_STALLED.
 */
export type ConnectionVerificationStage =
  | 'DISCONNECTED'
  | 'ESTABLISHING'
  | 'DISCONNECTING'
  | 'CORE_READY'
  | 'VERIFYING'
  | 'VERIFIED_USABLE'
  | 'IDLE_NO_TRAFFIC'
  | 'CONFIRMED_STALLED'
  | 'ACTION_REQUIRED'
  | 'FAILED';

export interface E2EChannelEligibility {
  eligible: boolean;
  reasonCode:
    | 'TUNNELED_UI_ALLOWED'
    | 'PROTECTED_EXTENSION_BYPASS'
    | 'NO_DEFAULT_ROUTE'
    | 'EXTERNAL_APP_REQUIRED'
    | 'SELF_IN_BYPASS_LIST';
  detail: string;
}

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
  ipv6CoverageState?: Ipv6TunnelCoverageState;
  ipv6BoundarySummary?: string;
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
  corroboratedByTunDelta?: boolean;
  /** True only when an independent egress check confirmed the expected proxy exit (never inferred from total TUN delta alone). */
  independentEgressConfirmed?: boolean;
  /** Profile ID bound when verification began so late results never pollute a switched node. */
  boundProfileId?: string;
  detail: string;
}

export interface ExternalVerificationBaseline {
  generation: number;
  extensionGeneration?: number;
  coreSessionId: number;
  networkEpoch?: number;
  recoveryActionId?: number;
  recoveryCompletedAtMs?: number;
  boundProfileId?: string;
  sampleSeq?: number;
  beforeRxBytes: number;
  beforeTxBytes: number;
  capturedAtMs: number;
}

export interface FakeConnectionAssessment {
  verdict: ConnectionHealthVerdict;
  verificationStage: ConnectionVerificationStage;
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
    dropCount: number = 0,
    counterEpochChanged: boolean = false
  ): TunForwardingEvidence {
    if (counterEpochChanged) {
      return {
        rxBytes: rxBytes,
        txBytes: txBytes,
        rxDeltaBytes: 0,
        txDeltaBytes: 0,
        errorCount: errorCount,
        dropCount: dropCount,
        observationState: errorCount > 0 ? 'DEGRADED' : 'IDLE_UNKNOWN'
      };
    }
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
   * Prevents false-positive E2E verification caused by protectProcessNet() or split-tunnel bypass:
   * - Extension process sockets bypass TUN via protectProcessNet().
   * - Without default route (0.0.0.0/0), UI HTTP requests go direct.
   * - When UI bundle is excluded in BYPASS_LIST or absent from ALLOW_LIST, an included 3rd-party app must verify.
   */
  public static assessUiProbeChannelEligibility(
    isDefaultRoute: boolean,
    splitMode: SplitTunnelMode,
    splitBundleNames: Array<string>,
    selfBundleName: string,
    isExtensionProcess: boolean
  ): E2EChannelEligibility {
    if (isExtensionProcess) {
      return {
        eligible: false,
        reasonCode: 'PROTECTED_EXTENSION_BYPASS',
        detail: 'VPN 扩展进程已调用 protectProcessNet()，自身请求绕过 TUN 走物理网，禁止作为端到端验证依据'
      };
    }
    if (!isDefaultRoute) {
      return {
        eligible: false,
        reasonCode: 'NO_DEFAULT_ROUTE',
        detail: '未启用默认路由 (0.0.0.0/0)，UI 请求不经过隧道；请启用默认路由或通过纳入隧道的第三方应用验证'
      };
    }
    if (splitMode === SplitTunnelMode.ALLOW_LIST && splitBundleNames.indexOf(selfBundleName) < 0) {
      return {
        eligible: false,
        reasonCode: 'EXTERNAL_APP_REQUIRED',
        detail: '白名单分流未包含本应用，请使用白名单内第三方应用发起非缓存请求并结合 TUN 双向增量验证'
      };
    }
    if (splitMode === SplitTunnelMode.BYPASS_LIST && splitBundleNames.indexOf(selfBundleName) >= 0) {
      return {
        eligible: false,
        reasonCode: 'SELF_IN_BYPASS_LIST',
        detail: '绕过列表包含本应用自身，UI 请求会走直连旁路；请使用未绕过的第三方应用实测验证'
      };
    }
    return {
      eligible: true,
      reasonCode: 'TUNNELED_UI_ALLOWED',
      detail: 'UI 进程处于隧道路由内，将结合请求前后 TUN 双向增量核验是否真实经过预期通道'
    };
  }

  /**
   * Corroborates an HTTP E2E probe result against real sing-box/TUN byte counters.
   * - Missing fresh post-probe sample -> VERIFY_SAMPLE_TIMEOUT (never falsely blames direct bypass or stalled tunnel).
   * - Total TUN Rx/Tx growth without independent egress proof -> TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED.
   * - Rejects cross-epoch cumulative counter subtraction on core restart / TUN rebuild.
   */
  public static corroborateEndToEndWithTunDelta(
    probeResult: EndToEndEvidence,
    hasCoreTelemetry: boolean,
    beforeRxBytes: number,
    beforeTxBytes: number,
    afterRxBytes: number,
    afterTxBytes: number,
    beforeCoreSessionId: number = 0,
    afterCoreSessionId: number = 0,
    freshSampleAvailable: boolean = true,
    independentEgressConfirmed: boolean = true,
    boundProfileId: string = ''
  ): EndToEndEvidence {
    if (probeResult.status !== 'VERIFIED_EXPECTED_CHANNEL') {
      return {
        status: probeResult.status,
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: probeResult.usedDirectFallback,
        corroboratedByTunDelta: probeResult.corroboratedByTunDelta,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId.length > 0 ? boundProfileId : probeResult.boundProfileId,
        detail: probeResult.detail
      };
    }
    if (!freshSampleAvailable) {
      return {
        status: 'VERIFY_SAMPLE_TIMEOUT',
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId,
        detail: '暂未收到最新隧道流量采样（采样超时），未判定直连或断流，请稍后重试'
      };
    }
    if (!hasCoreTelemetry) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId,
        detail: '收到 HTTP 响应但核心尚未上报 TUN 转发计数，无法确认流量经过预期隧道（拒绝误报可用）'
      };
    }
    if (beforeCoreSessionId > 0 && afterCoreSessionId > 0 && beforeCoreSessionId !== afterCoreSessionId) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId,
        detail: `核验期间核心发生重启或 TUN 重建 (coreSession ${beforeCoreSessionId} -> ${afterCoreSessionId})，禁止跨重建相减累计流量，请重新核验`
      };
    }
    if (afterRxBytes < beforeRxBytes || afterTxBytes < beforeTxBytes) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId,
        detail: '核验期间 TUN 累计计数器回落（发生核心/隧道重建），禁止跨重建相减，请重新核验'
      };
    }
    const rxDelta: number = afterRxBytes - beforeRxBytes;
    const txDelta: number = afterTxBytes - beforeTxBytes;
    if (rxDelta <= 0 || txDelta <= 0) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId,
        detail: `HTTP 响应成功但请求前后 TUN 双向增量不足 (txDelta=${txDelta}, rxDelta=${rxDelta})，疑似绕过隧道直连，不认定为预期通道可用`
      };
    }
    if (!independentEgressConfirmed) {
      return {
        status: 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED',
        latencyMs: probeResult.latencyMs,
        checkedAtMs: probeResult.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: true,
        independentEgressConfirmed: false,
        boundProfileId: boundProfileId,
        detail: `已观察到流量，出口未确认（隧道总增量 +tx=${txDelta}B/+rx=${rxDelta}B；总收发增量仅表明隧道有流量，不能代表该应用或指定出口已验证）`
      };
    }
    return {
      status: 'VERIFIED_EXPECTED_CHANNEL',
      latencyMs: probeResult.latencyMs,
      checkedAtMs: probeResult.checkedAtMs,
      usedDirectFallback: false,
      corroboratedByTunDelta: true,
      independentEgressConfirmed: true,
      boundProfileId: boundProfileId,
      detail: `${probeResult.detail} · TUN双向核验(+tx=${txDelta}B/+rx=${rxDelta}B)`
    };
  }

  /**
   * Verifies an external third-party app uncached request strictly by requiring:
   * 1) A fresh pre-request baseline captured in the SAME active UI generation, extension generation,
   *    core session, physical networkEpoch, and boundProfileId;
   * 2) Fresh post-request snapshot (missing fresh sample -> VERIFY_SAMPLE_TIMEOUT, never false bypass/stalled);
   * 3) Baseline captured AFTER the latest recovery action completed;
   * 4) Live core + live TUN channel telemetry;
   * 5) Positive bidirectional TUN byte delta (rxDelta > 0 && txDelta > 0) since baseline;
   * 6) In 'traffic_only_unconfirmed' mode (no independent egress proof), positive total TUN delta reports
   *    TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED ("已观察到流量，出口未确认") — NEVER claiming verified app/egress!
   */
  public static evaluateExternalAppVerification(
    baseline: ExternalVerificationBaseline | null,
    currentGeneration: number,
    currentCoreSessionId: number,
    coreRunning: boolean,
    tunChannelAlive: boolean,
    hasCoreTelemetry: boolean,
    afterRxBytes: number,
    afterTxBytes: number,
    expectedExitMatched: boolean,
    latencyMs: number,
    note: string,
    checkedAtMs: number,
    currentExtensionGeneration: number = 0,
    currentNetworkEpoch: number = 0,
    currentRecoveryActionId: number = 0,
    currentRecoveryCompletedAtMs: number = 0,
    freshSampleAvailable: boolean = true,
    egressObservationMode: 'explicit_expected_exit' | 'traffic_only_unconfirmed' = 'explicit_expected_exit',
    currentBoundProfileId: string = ''
  ): EndToEndEvidence {
    const safeLatency: number = latencyMs > 0 ? latencyMs : 0;
    if (!freshSampleAvailable) {
      return {
        status: 'VERIFY_SAMPLE_TIMEOUT',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: '暂未获取到最新隧道流量采样（超时），未判定直连或断流，请稍后再试'
      };
    }
    if (baseline === null) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: '拒绝认定通过：尚未采样请求前同会话 TUN 基线，禁止使用历史累计流量替代新请求增量核验'
      };
    }
    if (
      baseline.boundProfileId !== undefined &&
      baseline.boundProfileId.length > 0 &&
      currentBoundProfileId.length > 0 &&
      baseline.boundProfileId !== currentBoundProfileId
    ) {
      return {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: baseline.boundProfileId,
        detail: '检查期间已切换节点，旧检查基线已作废，结果不会记入新节点'
      };
    }
    if (
      baseline.generation !== currentGeneration ||
      (baseline.coreSessionId > 0 && currentCoreSessionId > 0 && baseline.coreSessionId !== currentCoreSessionId)
    ) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: `拒绝认定通过：请求前基线属于旧会话 (baseGen=${baseline.generation}/sess=${baseline.coreSessionId} != curGen=${currentGeneration}/sess=${currentCoreSessionId})，请重新采样基线`
      };
    }
    if (
      baseline.extensionGeneration !== undefined &&
      baseline.extensionGeneration > 0 &&
      currentExtensionGeneration > 0 &&
      baseline.extensionGeneration !== currentExtensionGeneration
    ) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: `拒绝认定通过：扩展会话代次已变更 (baseExtGen=${baseline.extensionGeneration} != curExtGen=${currentExtensionGeneration})，请重新采样基线`
      };
    }
    if (
      baseline.networkEpoch !== undefined &&
      baseline.networkEpoch > 0 &&
      currentNetworkEpoch > 0 &&
      baseline.networkEpoch !== currentNetworkEpoch
    ) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: `拒绝认定通过：物理网络代次已切换 (baseNetEpoch=${baseline.networkEpoch} != curNetEpoch=${currentNetworkEpoch})，禁止跨物理网络复用旧基线`
      };
    }
    if (
      currentRecoveryCompletedAtMs > 0 &&
      baseline.capturedAtMs < currentRecoveryCompletedAtMs
    ) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: '拒绝认定通过：请求前基线采样早于最近一次恢复完成时间，禁止使用恢复前流量误清后续故障，请重新采样'
      };
    }
    if (
      currentRecoveryActionId > 0 &&
      baseline.recoveryActionId !== undefined &&
      baseline.recoveryActionId !== currentRecoveryActionId
    ) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: `拒绝认定通过：基线绑定恢复动作编号不一致 (baseAction=${baseline.recoveryActionId} != curAction=${currentRecoveryActionId})，请重新采样`
      };
    }
    if (!hasCoreTelemetry || !coreRunning || !tunChannelAlive) {
      return {
        status: 'TUNNEL_FAILURE',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: `拒绝认定通过：核心或 TUN 数据通道未存活 (telemetry=${hasCoreTelemetry}, coreRunning=${coreRunning}, tunAlive=${tunChannelAlive})`
      };
    }
    if (egressObservationMode === 'explicit_expected_exit' && !expectedExitMatched) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: true,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: '拒绝认定通过：未确认请求命中预期代理出口（疑似直连回退或命中缓存）'
      };
    }
    if (afterRxBytes < baseline.beforeRxBytes || afterTxBytes < baseline.beforeTxBytes) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: '拒绝认定通过：采样期间核心会话发生重启导致 TUN 计数归零，请重新采样并核验'
      };
    }
    const rxDelta: number = afterRxBytes - baseline.beforeRxBytes;
    const txDelta: number = afterTxBytes - baseline.beforeTxBytes;
    if (rxDelta <= 0 || txDelta <= 0) {
      return {
        status: 'CHANNEL_BYPASSED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: egressObservationMode === 'traffic_only_unconfirmed'
          ? `未观察到新的隧道双向流量增量 (+tx=${txDelta}B, +rx=${rxDelta}B)，请确认已在已选应用中打开未缓存新页面（未判定断流）`
          : `拒绝认定通过：本次新请求前后同会话 TUN 双向增量为 0 (+tx=${txDelta}B, +rx=${rxDelta}B)，禁止以历史累计流量判定可用`
      };
    }
    const label: string = note.trim().length > 0 ? note.trim() : '已选应用打开新页面';
    if (egressObservationMode === 'traffic_only_unconfirmed' || !expectedExitMatched) {
      return {
        status: 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED',
        latencyMs: safeLatency,
        checkedAtMs: checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: true,
        independentEgressConfirmed: false,
        boundProfileId: currentBoundProfileId,
        detail: Sanitizer.redactText(`已观察到流量，出口未确认（${label} · 隧道总增量 +tx=${txDelta}B/+rx=${rxDelta}B；不能将其他后台流量当成该应用或指定出口已验证）`)
      };
    }
    return {
      status: 'VERIFIED_EXPECTED_CHANNEL',
      latencyMs: safeLatency,
      checkedAtMs: checkedAtMs,
      usedDirectFallback: false,
      corroboratedByTunDelta: true,
      independentEgressConfirmed: true,
      boundProfileId: currentBoundProfileId,
      detail: Sanitizer.redactText(`${label} · 同会话新请求双向增量(+tx=${txDelta}B/+rx=${rxDelta}B) · 预期出口已确认`)
    };
  }

  /**
   * Authoritative check determining whether a VPN/Extension error snapshot represents
   * a terminal L4 failure (e.g. code -2005, TERMINAL_FAILURE, rate-limited, config/library error)
   * that MUST NOT be auto-retried by the online UI process.
   */
  public static isNonRecoverableTerminalError(
    vpnLastErrorCode: number,
    coreErrorCode: string,
    extLastErrorCode: number,
    episodeStage: string
  ): boolean {
    if (vpnLastErrorCode === -2005 || extLastErrorCode === -2005) {
      return true;
    }
    if (episodeStage === 'TERMINAL_FAILURE') {
      return true;
    }
    if (vpnLastErrorCode === 2200001 || vpnLastErrorCode === 2203001 || vpnLastErrorCode === 2203002) {
      return true;
    }
    return coreErrorCode === 'CORE_LIBRARY_UNAVAILABLE' ||
      coreErrorCode === 'ERR_CORE_NOT_LINKED' ||
      coreErrorCode === 'ERR_CONFIG_INVALID' ||
      coreErrorCode === 'ERR_CONFIG_MISSING' ||
      coreErrorCode === 'ERR_MTU_MISMATCH' ||
      coreErrorCode === 'ERR_PROFILE_UNCONFIGURED' ||
      coreErrorCode === 'ERR_RECOVERY_RATE_LIMITED' ||
      coreErrorCode === 'ERR_TUN_REBUILD_TIMEOUT' ||
      coreErrorCode === 'ERR_RECOVERY_EXHAUSTED' ||
      coreErrorCode === 'AUTH_DENIED';
  }

  public static describeIpv6Boundary(
    state: Ipv6TunnelCoverageState,
    locale: 'zh-Hans' | 'zh-Hant' | 'en' = 'zh-Hans'
  ): string {
    if (locale === 'en') {
      if (state === 'enabled_attached') {
        return 'Current tunnel handles IPv4 and IPv6 forwarding (real IPv6 egress still depends on network and node support).';
      }
      if (state === 'unsupported_by_device') {
        return 'This device or OS does not support IPv6 tunneling; IPv6 traffic bypasses VPN.';
      }
      if (state === 'disabled_ipv4_only') {
        return 'Current tunnel handles IPv4 only (IPv6 tunnel disabled); IPv6 entries in the rule pack do not mean IPv6 traffic is routed through VPN.';
      }
      return 'Current IPv6 tunnel state is unknown; rule-pack IPv6 entries alone do not confirm IPv6 routing.';
    }
    if (locale === 'zh-Hant') {
      if (state === 'enabled_attached') {
        return '目前隧道已啟用 IPv4 與 IPv6 轉發（實際 IPv6 出口仍取決於網路與節點支援）。';
      }
      if (state === 'unsupported_by_device') {
        return '目前裝置或系統暫不支援 IPv6 隧道，IPv6 流量不會經由 VPN 處理。';
      }
      if (state === 'disabled_ipv4_only') {
        return '目前隧道僅處理 IPv4（未啟用 IPv6 隧道）；規則包中的 IPv6 條目不代表本次已處理 IPv6 流量。';
      }
      return '目前 IPv6 隧道狀態未知，不能僅憑規則包中的 IPv6 條目判斷實際出口。';
    }
    if (state === 'enabled_attached') {
      return '当前隧道已启用 IPv4 与 IPv6 转发（实际 IPv6 出口仍取决于网络与节点支持）。';
    }
    if (state === 'unsupported_by_device') {
      return '当前设备或系统暂不支持 IPv6 隧道，IPv6 流量不会经由 VPN 处理。';
    }
    if (state === 'disabled_ipv4_only') {
      return '当前隧道仅处理 IPv4（未启用 IPv6 隧道）；规则包中的 IPv6 条目不代表本次已处理 IPv6 流量。';
    }
    return '当前 IPv6 隧道状态未知，不能仅凭规则包中的 IPv6 条目判断实际出口。';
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
    nowMs: number,
    snapshotStaleWhileScreenOff: boolean = false
  ): FakeConnectionAssessment {
    if (overallState === ConnectionState.DISCONNECTED) {
      return {
        verdict: 'DISCONNECTED',
        verificationStage: 'DISCONNECTED',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '未连接：安全隧道已关闭'
      };
    }
    if (overallState === ConnectionState.DISCONNECTING) {
      return {
        verdict: 'DISCONNECTING',
        verificationStage: 'DISCONNECTING',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '正在断开连接并释放隧道与系统路由'
      };
    }
    if (
      overallState === ConnectionState.CONNECTING ||
      overallState === ConnectionState.RETRYING
    ) {
      return {
        verdict: 'CONNECTING',
        verificationStage: 'ESTABLISHING',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: overallState === ConnectionState.RETRYING
          ? '正在执行受限退避恢复连接'
          : '正在建立 VPN 隧道与网络核心'
      };
    }
    if (overallState === ConnectionState.ACTION_REQUIRED) {
      return {
        verdict: 'ACTION_REQUIRED',
        verificationStage: 'ACTION_REQUIRED',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '需要系统授权、范围确认或完善节点配置（非断流）'
      };
    }
    if (overallState === ConnectionState.FAILED) {
      return {
        verdict: 'FAILED',
        verificationStage: 'FAILED',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '连接建立未成功或恢复已停止，请检查网络与节点后重试'
      };
    }
    if (!physicalNetAvailable) {
      return {
        verdict: 'PHYSICAL_OFFLINE',
        verificationStage: 'IDLE_NO_TRAFFIC',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '底层物理网络离线，挂起无效拨号与探测等待系统恢复事件'
      };
    }
    if (!vpnAlive || tunFd < 0 || !coreRunning) {
      return {
        verdict: 'SUSPECTED_FAKE_CONNECTION',
        verificationStage: 'CONFIRMED_STALLED',
        isFakeConnectionSuspected: true,
        shouldTriggerBoundedRecovery: true,
        summary: '已确认断流：VPN/TUN/sing-box 任一层未存活，禁止假连接伪装'
      };
    }
    if (snapshotStaleWhileScreenOff) {
      return {
        verdict: 'IDLE_UNKNOWN',
        verificationStage: 'IDLE_NO_TRAFFIC',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '屏幕关闭中：暂未刷新实时采样（保留休眠前快照，不误判断联，也不按最新实时数据展示）'
      };
    }
    if (endToEnd.status === 'VERIFYING') {
      return {
        verdict: 'VERIFYING_E2E',
        verificationStage: 'VERIFYING',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '正在验证：核心已就绪，正在执行非缓存预期通道核验'
      };
    }
    if (endToEnd.status === 'TUNNEL_FAILURE' || endToEnd.status === 'DNS_ERROR') {
      return {
        verdict: 'SUSPECTED_FAKE_CONNECTION',
        verificationStage: 'CONFIRMED_STALLED',
        isFakeConnectionSuspected: true,
        shouldTriggerBoundedRecovery: true,
        summary: '已确认断流：端到端核验未通过，已触发分级恢复'
      };
    }
    if (tunEvidence.observationState === 'DEGRADED') {
      return {
        verdict: 'SUSPECTED_FAKE_CONNECTION',
        verificationStage: 'CONFIRMED_STALLED',
        isFakeConnectionSuspected: true,
        shouldTriggerBoundedRecovery: true,
        summary: '已确认断流：检测到出站请求无回包增量，疑似连接阻塞'
      };
    }
    if (endToEnd.status === 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED') {
      return {
        verdict: 'TUN_ACTIVE_E2E_UNVERIFIED',
        verificationStage: 'CORE_READY',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '已观察到流量，出口未确认（总收发增量不代表指定应用或出口已验证）'
      };
    }
    if (endToEnd.status === 'VERIFY_SAMPLE_TIMEOUT') {
      return {
        verdict: 'TUN_ACTIVE_E2E_UNVERIFIED',
        verificationStage: 'CORE_READY',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '暂未获取到最新流量采样，未判定直连或断流，请稍后重新检查'
      };
    }
    if (endToEnd.status === 'VERIFY_INVALIDATED') {
      return {
        verdict: 'TUN_ACTIVE_E2E_UNVERIFIED',
        verificationStage: 'CORE_READY',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '检查期间发生切网、换节点或断开，旧检查结果已作废'
      };
    }
    if (endToEnd.status === 'CHANNEL_BYPASSED') {
      return {
        verdict: 'TUN_ACTIVE_E2E_UNVERIFIED',
        verificationStage: 'CORE_READY',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '核心已就绪，当前分流未包含本应用，请在已选应用中打开新页面后回来查看结果'
      };
    }
    if (endToEnd.status === 'TARGET_ERROR') {
      return {
        verdict: 'TARGET_OR_UPSTREAM_ISSUE',
        verificationStage: 'CORE_READY',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: '目标站点返回重定向或单站异常（未判定直连或本地断流）'
      };
    }
    if (endToEnd.status === 'VERIFIED_EXPECTED_CHANNEL') {
      if (tunEvidence.observationState === 'IDLE_UNKNOWN' && endToEnd.checkedAtMs > 0 && nowMs - endToEnd.checkedAtMs > 60000) {
        return {
          verdict: 'IDLE_UNKNOWN',
          verificationStage: 'IDLE_NO_TRAFFIC',
          isFakeConnectionSuspected: false,
          shouldTriggerBoundedRecovery: false,
          summary: '已连接，当前空闲暂无流量（保留最近验证记录，不误判断流）'
        };
      }
      return {
        verdict: 'HEALTHY_VERIFIED',
        verificationStage: 'VERIFIED_USABLE',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: `真实连接可用：端到端核验通过 (${endToEnd.latencyMs}ms)`
      };
    }
    return {
      verdict: 'TUN_ACTIVE_E2E_UNVERIFIED',
      verificationStage: 'CORE_READY',
      isFakeConnectionSuspected: false,
      shouldTriggerBoundedRecovery: false,
      summary: '核心已就绪（待验证）：TUN 与 sing-box 已运行，尚未完成预期通道端到端验证'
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
    physicalNetAvailable: boolean = true,
    ipv6CoverageState: Ipv6TunnelCoverageState = 'unknown',
    snapshotStaleWhileScreenOff: boolean = false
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
      nowMs,
      snapshotStaleWhileScreenOff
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
        routeSummary: routeSummary,
        ipv6CoverageState: ipv6CoverageState,
        ipv6BoundarySummary: ConnectionDiagnostics.describeIpv6Boundary(ipv6CoverageState, 'zh-Hans')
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
