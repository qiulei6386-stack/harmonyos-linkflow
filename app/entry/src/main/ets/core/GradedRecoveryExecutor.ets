import { RetryScheduler } from './RetryScheduler';
import type { CancelTimerFn, ScheduleTimerFn } from './RetryScheduler';

export type RecoveryTier =
  | 'NONE'
  | 'LEVEL_1_OUTBOUND_RESET'
  | 'LEVEL_2_CORE_RESTART'
  | 'LEVEL_3_TUN_REBUILD'
  | 'LEVEL_4_USER_ACTION_REQUIRED';

export type RecoveryEpisodeStage =
  | 'IDLE'
  | 'OFFLINE_PAUSED'
  | 'RECOVERY_SCHEDULED'
  | 'RECOVERY_IN_FLIGHT'
  | 'AWAITING_VERIFICATION'
  | 'TERMINAL_FAILURE';

export interface RecoveryVerificationEvidence {
  generation: number;
  coreRunning: boolean;
  tunChannelAlive: boolean;
  networkAvailable: boolean;
  /** Fresh same-core-session bidirectional TUN traffic observed after recovery completed. */
  freshBidirectionalTraffic: boolean;
  /** Explicit end-to-end verification corroborated by same-session TUN delta. */
  verifiedEndToEnd: boolean;
  /** Direct fallback MUST NEVER count as tunnel recovery. */
  usedDirectFallback: boolean;
  /** Original observation timestamp (ms) when business recovery was actually sampled. */
  verifiedAtMs?: number;
  /** Optional binding to the active fault episodeId (rejected on mismatch when > 0). */
  episodeId?: number;
  /** Optional binding to the completed recovery actionId (rejected on mismatch when > 0). */
  actionId?: number;
  /** Optional binding to the active core sessionId (rejected on mismatch when both > 0). */
  coreSessionId?: number;
  /** Optional binding to the active physical networkEpoch (rejected when stale/mismatched). */
  networkEpoch?: number;
  /** Optional pre-request baseline capture timestamp (ms); rejected if captured BEFORE recovery completed. */
  baselineCapturedAtMs?: number;
}

export interface GradedRecoveryHandlers {
  resetOutbound: (reason: string, generation: number) => boolean;
  restartCore: (reason: string, generation: number) => boolean;
  rebuildTunnel: (reason: string, generation: number, operationId?: number) => boolean;
  onTerminalFailure: (errorCode: string, reason: string, generation: number) => void;
  onRecoveryActionCompleted?: (tier: RecoveryTier, actionId: number, generation: number) => void;
  /**
   * Called once, right after an L3 rebuild that failed or timed out while the physical network was
   * gone put the episode into OFFLINE_PAUSED. `operationId` is that rebuild's id, so the extension can
   * record the paused state for exactly that operation (the rebuild itself may still be unwinding).
   */
  onRebuildPausedOffline?: (generation: number, operationId: number) => void;
}

export interface GradedRecoveryConfig {
  maxOutboundResets: number;
  maxCoreRestarts: number;
  maxTunRebuilds: number;
  baseDelayMs: number;
  maxDelayMs: number;
  /** Cross-episode sliding window length (ms) for anti-storm rate limiting (default 5 min). */
  rateLimitWindowMs?: number;
  /** Maximum recovery executions permitted across episodes within rateLimitWindowMs (default 6). */
  maxExecutionsPerWindow?: number;
  /** Minimum cooldown (ms) between consecutive recovery executions across independent episodes (default 3000ms). */
  minInterEpisodeCooldownMs?: number;
  /** Bounded timeout (ms) for an accepted async L3 TUN rebuild callback (default 45000ms). */
  tunnelRebuildTimeoutMs?: number;
}

export interface GradedRecoveryOutcome {
  scheduled: boolean;
  tier: RecoveryTier;
  delayMs: number;
  reason: string;
}

export interface GradedRecoveryStats {
  generation: number;
  userDesiresConnected: boolean;
  autoReconnectEnabled: boolean;
  authorizationValid: boolean;
  networkAvailable: boolean;
  activeNetworkEpoch: number;
  lastRecoveryNetworkEpoch: number;
  hasPendingTask: boolean;
  recoveryInFlight: boolean;
  pendingRebuildOpId: number;
  episodeId: number;
  lastCompletedActionId: number;
  activeCoreSessionId: number;
  lastRecoveryCompletedAtMs: number;
  episodeStage: RecoveryEpisodeStage;
  hasActiveFault: boolean;
  level1AttemptsInEpisode: number;
  level2AttemptsInEpisode: number;
  level3AttemptsInEpisode: number;
  outboundResetCalls: number;
  coreRestartCalls: number;
  tunRebuildCalls: number;
  terminalFailureCalls: number;
  episodesRecoveredCount: number;
  rateLimitedCount: number;
  offlinePausedCount: number;
  duplicateErrorSkippedCount: number;
  rejectedConfirmCount: number;
  staleCallbackIgnoredCount: number;
  /** Steps that failed only because the network was gone and were given back (at most one per episode). */
  offlineRetryRefundCount: number;
  /** L3 starts held back until an abandoned rebuild had left the extension. */
  deferredRebuildCount: number;
  currentTier: RecoveryTier;
  lastTriggerReason: string;
  lastFailureReason: string;
}

const DEFAULT_RATE_LIMIT_WINDOW_MS: number = 300000;
// A step that failed while the physical network was gone is given back once per episode: the network's
// return then runs that step one more time. A second offline failure is counted normally (bounded).
const MAX_OFFLINE_REFUNDS_PER_EPISODE: number = 1;
const DEFAULT_MAX_EXECUTIONS_PER_WINDOW: number = 6;
const DEFAULT_INTER_EPISODE_COOLDOWN_MS: number = 3000;
const DEFAULT_TUNNEL_REBUILD_TIMEOUT_MS: number = 45000;

const DEFAULT_CONFIG: GradedRecoveryConfig = {
  maxOutboundResets: 2,
  maxCoreRestarts: 2,
  maxTunRebuilds: 1,
  baseDelayMs: 1500,
  maxDelayMs: 60000,
  rateLimitWindowMs: DEFAULT_RATE_LIMIT_WINDOW_MS,
  maxExecutionsPerWindow: DEFAULT_MAX_EXECUTIONS_PER_WINDOW,
  minInterEpisodeCooldownMs: DEFAULT_INTER_EPISODE_COOLDOWN_MS,
  tunnelRebuildTimeoutMs: DEFAULT_TUNNEL_REBUILD_TIMEOUT_MS
};

/**
 * Graded 4-tier fault recovery executor that runs inside the VPN Extension process
 * (or can be driven deterministically in Node unit tests via fake timers, fake clock, & spy handlers).
 *
 * Key invariants (Round 2 + Round 3 + Round 4 P0 timing fixes):
 * 1. Normal healthy Wi-Fi <-> Cellular switches or offline/restored transitions DO NOT create a fault
 *    episode or burn L1/L2/L3 retry budget.
 * 2. Offline pause (`OFFLINE_PAUSED`), async recovery execution (`RECOVERY_IN_FLIGHT`), pending verification
 *    (`AWAITING_VERIFICATION`), and real failure (`TERMINAL_FAILURE`) are strictly separated:
 *    - Network handoffs during `AWAITING_VERIFICATION` do NOT consume the next recovery tier.
 *    - Async L3 TUN rebuild stays genuinely in `RECOVERY_IN_FLIGHT` until `onTunnelRebuildOutcome`
 *      or bounded rebuild timeout; overlapping offline/online transitions coalesce without premature L4.
 *    - `isTunnelRebuildOperationActive(gen, opId)` lets async rebuild steps abort safely after L4 timeout
 *      (cleaning ONLY their own temporary handle without starting core or writing ACTIVE).
 *    - Stale, duplicate, wrong-generation, or post-stop/revocation L3 callbacks are safely ignored.
 * 3. `confirmBusinessRecovery()` binds strictly to live online state (`this.networkAvailable`),
 *    `generation`, optional `episodeId`/`actionId`/`coreSessionId`/`networkEpoch`/`baselineCapturedAtMs`,
 *    non-fallback flag, and original sample timestamp `verifiedAtMs` (rejecting pre-fault, pre-recovery,
 *    stale physical networkEpoch, and replayed evidence).
 * 4. Within a single persistent unresolved fault episode, bounded escalation `L1 -> L1 -> L2 -> L2 -> L3 -> L4`
 *    and cross-episode sliding-window global rate limiting remain strictly enforced.
 */
export class GradedRecoveryExecutor {
  private readonly handlers: GradedRecoveryHandlers;
  private readonly config: GradedRecoveryConfig;
  private readonly scheduler: RetryScheduler;
  private readonly scheduleTimerFn: ScheduleTimerFn;
  private readonly cancelTimerFn: CancelTimerFn;
  private readonly nowFn: () => number;

  private activeGeneration: number = 0;
  private activeCoreSessionId: number = 0;
  private activeNetworkEpoch: number = 1;
  private lastRecoveryNetworkEpoch: number = 0;
  private userDesiresConnected: boolean = false;
  private autoReconnectEnabled: boolean = true;
  private authorizationValid: boolean = true;
  private networkAvailable: boolean = true;
  private recoveryInFlight: boolean = false;
  private pausedWaitingNetwork: boolean = false;
  private hasActiveFault: boolean = false;
  private episodeId: number = 0;
  private actionSeq: number = 0;
  private lastCompletedActionId: number = 0;
  private episodeStage: RecoveryEpisodeStage = 'IDLE';
  private pendingReason: string = '';
  private pendingErrorCode: string = '';

  private episodeOpenedAtMs: number = 0;
  private lastFaultReportedAtMs: number = 0;
  private lastRecoveryCompletedAtMs: number = 0;
  private lastConsumedConfirmAtMs: number = 0;
  private lastNetworkRestoredAtMs: number = 0;

  private rebuildOpSeq: number = 0;
  private pendingRebuildOpId: number = 0;
  private pendingRebuildActionId: number = 0;
  private rebuildTimeoutTimerId: number = -1;
  // Bumped on every cancel and arm: a timeout callback that was already queued checks it before acting.
  private rebuildTimeoutSeq: number = 0;
  // A rebuild this executor gave up on (timed out) that may still be unwinding in the extension. The
  // next L3 waits for its exit report (bounded), so two rebuilds never overlap and a refusal caused by
  // the old one is never mistaken for a failure of the node.
  private drainingRebuildOpId: number = 0;
  private hasDeferredRebuild: boolean = false;
  private deferredRebuildErrorCode: string = '';
  private deferredRebuildReason: string = '';
  private deferredRebuildCount: number = 0;
  private offlineRefundsInEpisode: number = 0;
  private offlineRetryRefundCount: number = 0;

  private level1Attempts: number = 0;
  private level2Attempts: number = 0;
  private level3Attempts: number = 0;
  private totalBackoffStep: number = 0;

  private executionTimestampsMs: Array<number> = [];

  private outboundResetCalls: number = 0;
  private coreRestartCalls: number = 0;
  private tunRebuildCalls: number = 0;
  private terminalFailureCalls: number = 0;
  private episodesRecoveredCount: number = 0;
  private rateLimitedCount: number = 0;
  private offlinePausedCount: number = 0;
  private duplicateErrorSkippedCount: number = 0;
  private rejectedConfirmCount: number = 0;
  private staleCallbackIgnoredCount: number = 0;
  private currentTier: RecoveryTier = 'NONE';
  private lastTriggerReason: string = '';
  private lastFailureReason: string = '';

  public constructor(
    handlers: GradedRecoveryHandlers,
    config?: GradedRecoveryConfig,
    scheduleFn?: ScheduleTimerFn,
    cancelFn?: CancelTimerFn,
    nowFn?: () => number
  ) {
    this.handlers = handlers;
    this.config = config !== undefined ? config : DEFAULT_CONFIG;
    this.scheduleTimerFn = scheduleFn !== undefined
      ? scheduleFn
      : (cb: () => void, ms: number): number => setTimeout(cb, ms);
    this.cancelTimerFn = cancelFn !== undefined
      ? cancelFn
      : (id: number): void => {
        clearTimeout(id);
      };
    this.scheduler = new RetryScheduler(this.scheduleTimerFn, this.cancelTimerFn);
    this.nowFn = nowFn !== undefined ? nowFn : () => Date.now();
  }

  public startSession(
    generation: number,
    networkAvailable: boolean = true,
    coreSessionId: number = 0,
    networkEpoch: number = 1,
    autoReconnectEnabled: boolean = true
  ): void {
    this.cancelRebuildTimeout();
    this.activeGeneration = generation;
    this.activeCoreSessionId = coreSessionId > 0 ? coreSessionId : 0;
    this.activeNetworkEpoch = networkEpoch > 0 ? networkEpoch : 1;
    this.lastRecoveryNetworkEpoch = 0;
    this.userDesiresConnected = true;
    this.autoReconnectEnabled = autoReconnectEnabled !== false;
    this.authorizationValid = true;
    this.networkAvailable = networkAvailable;
    this.recoveryInFlight = false;
    this.pausedWaitingNetwork = false;
    this.hasActiveFault = false;
    this.episodeId = 0;
    this.actionSeq = 0;
    this.lastCompletedActionId = 0;
    this.episodeStage = 'IDLE';
    this.pendingReason = '';
    this.pendingErrorCode = '';
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.drainingRebuildOpId = 0;
    this.hasDeferredRebuild = false;
    this.currentTier = 'NONE';
    this.lastTriggerReason = '';
    this.lastFailureReason = '';
    this.executionTimestampsMs = [];
    this.episodeOpenedAtMs = 0;
    this.lastFaultReportedAtMs = 0;
    this.lastRecoveryCompletedAtMs = 0;
    this.lastConsumedConfirmAtMs = 0;
    this.lastNetworkRestoredAtMs = 0;
    this.resetAttempts();
    this.scheduler.resetForGeneration(generation);
  }

  public isAutoReconnectEnabled(): boolean {
    return this.autoReconnectEnabled;
  }

  /**
   * Separates the user's auto-reconnect preference from userDesiresConnected, authorization,
   * and terminal failure state:
   * - Turning OFF cancels pending auto-recovery tasks WITHOUT clearing userDesiresConnected or
   *   tearing down an already-healthy live tunnel.
   * - Turning ON re-enables auto-recovery for future genuine faults in the SAME live session
   *   WITHOUT triggering an unsolicited rebuild while healthy, and NEVER revives a manually
   *   stopped, revoked, or TERMINAL_FAILURE session.
   */
  public setAutoReconnectEnabled(enabled: boolean): void {
    this.autoReconnectEnabled = enabled;
    if (!enabled) {
      this.cancelRebuildTimeout();
      this.scheduler.cancel();
      this.hasDeferredRebuild = false;
      this.pausedWaitingNetwork = false;
      this.recoveryInFlight = false;
      this.pendingRebuildOpId = 0;
      this.pendingRebuildActionId = 0;
      if (this.episodeStage !== 'TERMINAL_FAILURE') {
        this.hasActiveFault = false;
        this.episodeStage = 'IDLE';
        this.currentTier = 'NONE';
      }
    }
  }

  public setCoreSessionId(coreSessionId: number): void {
    if (coreSessionId > 0) {
      this.activeCoreSessionId = coreSessionId;
    }
  }

  public onNetworkEpochChanged(networkEpoch: number): void {
    if (networkEpoch > 0 && networkEpoch > this.activeNetworkEpoch) {
      this.activeNetworkEpoch = networkEpoch;
    }
  }

  /**
   * Authoritative guard for async L3 TUN rebuild steps across every await boundary.
   * Returns false once L3 timed out into L4, generation rolled over, or user stopped/revoked.
   */
  public isTunnelRebuildOperationActive(generation: number, operationId: number): boolean {
    return operationId > 0 &&
      generation === this.activeGeneration &&
      this.userDesiresConnected &&
      this.authorizationValid &&
      this.hasActiveFault &&
      this.episodeStage === 'RECOVERY_IN_FLIGHT' &&
      this.pendingRebuildOpId === operationId;
  }

  /**
   * Safe initial-readiness housekeeping. Intentionally DOES NOT clear an active unresolved
   * fault episode (such as during an L3 TUN rebuild's initializeProbeTunnel()), preventing
   * premature attempt resets and L3 -> L1 infinite recovery loops. Use confirmBusinessRecovery()
   * with fresh same-session evidence to close a fault episode.
   */
  public markHealthy(): void {
    if (this.hasActiveFault || this.pendingRebuildOpId > 0) {
      return;
    }
    this.scheduler.cancel();
    this.scheduler.clearProcessedErrors();
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.pendingReason = '';
    this.pendingErrorCode = '';
    this.resetAttempts();
    this.currentTier = 'NONE';
    this.episodeStage = 'IDLE';
  }

  /**
   * Closes an active fault episode and resets per-episode attempt counters ONLY when
   * reliable, fresh, online, non-fallback business recovery evidence matches the active
   * generation, episode, recovery action, core session, physical networkEpoch, baseline
   * capture time, and completion timestamp.
   */
  public confirmBusinessRecovery(evidence: RecoveryVerificationEvidence): boolean {
    if (evidence.generation !== this.activeGeneration) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (!this.userDesiresConnected || !this.authorizationValid) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    // Reject offline confirmation even if caller passed a stale networkAvailable=true snapshot.
    if (!this.networkAvailable || !evidence.networkAvailable) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (!evidence.coreRunning || !evidence.tunChannelAlive) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (evidence.usedDirectFallback) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (!evidence.freshBidirectionalTraffic && !evidence.verifiedEndToEnd) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (
      this.recoveryInFlight ||
      this.pendingRebuildOpId > 0 ||
      this.episodeStage === 'RECOVERY_SCHEDULED' ||
      this.episodeStage === 'RECOVERY_IN_FLIGHT' ||
      this.episodeStage === 'OFFLINE_PAUSED' ||
      this.episodeStage === 'TERMINAL_FAILURE'
    ) {
      this.rejectedConfirmCount += 1;
      return false;
    }

    if (!this.hasActiveFault) {
      return true;
    }
    if (this.episodeStage !== 'AWAITING_VERIFICATION') {
      this.rejectedConfirmCount += 1;
      return false;
    }

    // Bind episodeId, actionId, coreSessionId, and physical networkEpoch when provided.
    if (evidence.episodeId !== undefined && evidence.episodeId > 0 && evidence.episodeId !== this.episodeId) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (
      evidence.actionId !== undefined &&
      evidence.actionId > 0 &&
      evidence.actionId !== this.lastCompletedActionId
    ) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (
      evidence.coreSessionId !== undefined &&
      evidence.coreSessionId > 0 &&
      this.activeCoreSessionId > 0 &&
      evidence.coreSessionId !== this.activeCoreSessionId
    ) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (evidence.networkEpoch !== undefined && evidence.networkEpoch > 0) {
      if (this.activeNetworkEpoch > 0 && evidence.networkEpoch !== this.activeNetworkEpoch) {
        this.rejectedConfirmCount += 1;
        return false;
      }
      if (this.lastRecoveryNetworkEpoch > 0 && evidence.networkEpoch < this.lastRecoveryNetworkEpoch) {
        this.rejectedConfirmCount += 1;
        return false;
      }
    }

    // Reject evidence whose pre-request baseline was captured BEFORE the fault / recovery action completed
    // or BEFORE the current physical network restored.
    if (evidence.baselineCapturedAtMs !== undefined && evidence.baselineCapturedAtMs > 0) {
      if (
        evidence.baselineCapturedAtMs < this.episodeOpenedAtMs ||
        evidence.baselineCapturedAtMs < this.lastFaultReportedAtMs ||
        evidence.baselineCapturedAtMs < this.lastRecoveryCompletedAtMs ||
        (this.lastNetworkRestoredAtMs > 0 && evidence.baselineCapturedAtMs < this.lastNetworkRestoredAtMs)
      ) {
        this.rejectedConfirmCount += 1;
        return false;
      }
    }

    // Mandatory original sample timestamp check: refuse missing, pre-fault, pre-recovery-completion,
    // pre-network-restoration, or previously consumed confirmation timestamps from an earlier episode.
    const sampleTs: number = evidence.verifiedAtMs !== undefined ? evidence.verifiedAtMs : -1;
    if (!Number.isFinite(sampleTs) || sampleTs <= 0) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (
      sampleTs < this.episodeOpenedAtMs ||
      sampleTs < this.lastFaultReportedAtMs ||
      sampleTs < this.lastRecoveryCompletedAtMs ||
      (this.lastNetworkRestoredAtMs > 0 && sampleTs < this.lastNetworkRestoredAtMs)
    ) {
      this.rejectedConfirmCount += 1;
      return false;
    }
    if (this.lastConsumedConfirmAtMs > 0 && sampleTs <= this.lastConsumedConfirmAtMs) {
      this.rejectedConfirmCount += 1;
      return false;
    }

    this.scheduler.cancel();
    this.scheduler.clearProcessedErrors();
    this.hasActiveFault = false;
    this.pausedWaitingNetwork = false;
    this.pendingReason = '';
    this.pendingErrorCode = '';
    this.currentTier = 'NONE';
    this.episodeStage = 'IDLE';
    this.lastConsumedConfirmAtMs = sampleTs;
    this.resetAttempts();
    this.episodesRecoveredCount += 1;
    // Note: executionTimestampsMs is deliberately retained across episodes to enforce global rate limiting.
    return true;
  }

  /**
   * Called by Extension when an async L3 TUN rebuild finishes.
   * Rejects stale generations, mismatched operationIds, duplicate callbacks, or post-stop calls.
   * On success, moves `RECOVERY_IN_FLIGHT` -> `AWAITING_VERIFICATION` and stamps completion time.
   * On failure, escalates cleanly according to remaining budget (to L4 terminal failure when exhausted).
   */
  public onTunnelRebuildOutcome(
    generation: number,
    succeeded: boolean,
    reason: string,
    operationId?: number
  ): boolean {
    if (
      operationId !== undefined &&
      operationId > 0 &&
      operationId === this.drainingRebuildOpId &&
      generation === this.activeGeneration
    ) {
      // A rebuild this executor already gave up on has now left the extension. Its result counts for
      // nothing (and touches nothing of a newer rebuild), but an L3 held back for it may run now.
      this.drainingRebuildOpId = 0;
      this.staleCallbackIgnoredCount += 1;
      this.releaseDeferredRebuild();
      return false;
    }
    if (
      generation !== this.activeGeneration ||
      !this.userDesiresConnected ||
      !this.autoReconnectEnabled ||
      !this.authorizationValid ||
      !this.hasActiveFault ||
      this.episodeStage === 'TERMINAL_FAILURE' ||
      this.pendingRebuildOpId <= 0
    ) {
      this.staleCallbackIgnoredCount += 1;
      return false;
    }
    if (operationId !== undefined && operationId > 0 && operationId !== this.pendingRebuildOpId) {
      this.staleCallbackIgnoredCount += 1;
      return false;
    }

    this.cancelRebuildTimeout();
    const completedActionId: number = this.pendingRebuildActionId;
    const finishedOpId: number = this.pendingRebuildOpId;
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.recoveryInFlight = false;

    if (succeeded) {
      this.lastCompletedActionId = completedActionId;
      this.lastRecoveryCompletedAtMs = this.nowFn();
      this.lastRecoveryNetworkEpoch = this.activeNetworkEpoch;
      this.pausedWaitingNetwork = false;
      this.episodeStage = 'AWAITING_VERIFICATION';
      if (this.handlers.onRecoveryActionCompleted !== undefined) {
        this.handlers.onRecoveryActionCompleted('LEVEL_3_TUN_REBUILD', completedActionId, generation);
      }
      return true;
    }

    const code: string = this.pendingErrorCode.length > 0 ? this.pendingErrorCode : 'ERR_TUN_REBUILD_FAILED';
    this.handleRecoveryActionFailure(code, `${reason}->L3_rebuild_failed`, 'LEVEL_3_TUN_REBUILD', finishedOpId);
    return true;
  }

  public onUserManualStop(): void {
    this.cancelRebuildTimeout();
    this.hasDeferredRebuild = false;
    this.userDesiresConnected = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.hasActiveFault = false;
    this.episodeStage = 'IDLE';
    this.scheduler.cancel();
  }

  public onAuthorizationRevoked(): void {
    this.cancelRebuildTimeout();
    this.hasDeferredRebuild = false;
    this.userDesiresConnected = false;
    this.authorizationValid = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.hasActiveFault = false;
    this.episodeStage = 'IDLE';
    this.scheduler.cancel();
  }

  public onUserForceStop(): void {
    this.cancelRebuildTimeout();
    this.hasDeferredRebuild = false;
    this.userDesiresConnected = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.hasActiveFault = false;
    this.episodeStage = 'IDLE';
    this.scheduler.dispose();
  }

  public setNetworkAvailable(available: boolean, networkEpoch?: number): GradedRecoveryOutcome {
    const wasAvailable: boolean = this.networkAvailable;
    this.networkAvailable = available;
    if (networkEpoch !== undefined && networkEpoch > 0) {
      this.onNetworkEpochChanged(networkEpoch);
    } else if (available && !wasAvailable) {
      this.activeNetworkEpoch += 1;
    }
    if (available && !wasAvailable) {
      this.lastNetworkRestoredAtMs = this.nowFn();
    }
    if (!available) {
      // Never cancel an already in-flight async L3 rebuild or convert AWAITING_VERIFICATION
      // into an unexecuted retry pause (physical handoffs during verification must NOT burn tiers).
      if (this.recoveryInFlight || this.pendingRebuildOpId > 0 || this.episodeStage === 'RECOVERY_IN_FLIGHT') {
        return {
          scheduled: false,
          tier: this.currentTier,
          delayMs: -1,
          reason: 'Physical network offline during in-flight recovery; coalesced without premature escalation.'
        };
      }
      if (this.episodeStage === 'AWAITING_VERIFICATION') {
        this.scheduler.cancel();
        this.pausedWaitingNetwork = false;
        return {
          scheduled: false,
          tier: 'NONE',
          delayMs: -1,
          reason: 'Physical network offline while awaiting verification; preserved budget without burning next tier.'
        };
      }
      this.scheduler.cancel();
      if (
        this.hasActiveFault &&
        this.episodeStage === 'RECOVERY_SCHEDULED' &&
        this.userDesiresConnected &&
        this.autoReconnectEnabled &&
        this.authorizationValid
      ) {
        this.pausedWaitingNetwork = true;
        this.episodeStage = 'OFFLINE_PAUSED';
        this.offlinePausedCount += 1;
        return {
          scheduled: false,
          tier: 'NONE',
          delayMs: -1,
          reason: 'Physical network offline; paused scheduled recovery task with zero futile dials.'
        };
      }
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Physical network offline; no pending retry task (zero futile dials).'
      };
    }

    // Online restored: never interfere with an active in-flight async L3 rebuild.
    if (this.recoveryInFlight || this.pendingRebuildOpId > 0 || this.episodeStage === 'RECOVERY_IN_FLIGHT') {
      return {
        scheduled: false,
        tier: this.currentTier,
        delayMs: -1,
        reason: 'Network available while L3 rebuild is still in flight; waiting for rebuild callback.'
      };
    }

    // Resume ONLY a genuinely paused unexecuted fault (`OFFLINE_PAUSED`), NEVER `AWAITING_VERIFICATION`.
    if (
      this.episodeStage === 'OFFLINE_PAUSED' &&
      this.pausedWaitingNetwork &&
      this.hasActiveFault &&
      this.userDesiresConnected &&
      this.autoReconnectEnabled &&
      this.authorizationValid &&
      !this.scheduler.hasPending()
    ) {
      this.pausedWaitingNetwork = false;
      const resumeCode: string = this.pendingErrorCode.length > 0 ? this.pendingErrorCode : 'NETWORK_RESTORED';
      const resumeReason: string = this.pendingReason.length > 0 ? this.pendingReason : 'network_restored';
      return this.scheduleNextTier(resumeCode, resumeReason, 0);
    }

    this.pausedWaitingNetwork = false;
    return {
      scheduled: false,
      tier: 'NONE',
      delayMs: -1,
      reason: 'Network available; no paused retry requires graded recovery.'
    };
  }

  public isNonRetryableError(errorCode: string): boolean {
    return errorCode === 'AUTH_DENIED' ||
      errorCode === '2203001' ||
      errorCode === 'VPN_2203001' ||
      errorCode === '2203002' ||
      errorCode === 'VPN_2203002' ||
      errorCode === 'ERR_CONFIG_INVALID' ||
      errorCode === 'ERR_CONFIG_MISSING' ||
      errorCode === 'ERR_CORE_STATUS_UNAVAILABLE' ||
      errorCode === 'ERR_TUN_REMOVED' ||
      errorCode === 'ERR_VPN_DESTROY_FAILED' ||
      errorCode === 'ERR_MTU_MISMATCH' ||
      errorCode === 'ERR_PROFILE_UNCONFIGURED' ||
      errorCode === 'CORE_LIBRARY_UNAVAILABLE' ||
      errorCode === 'ERR_CORE_NOT_LINKED';
  }

  /**
   * Report a real fault or suspected fake connection. Duplicate errorStamp values are ignored
   * idempotently so repeated snapshot reads never drain retry budget.
   */
  public reportFault(
    generation: number,
    errorStamp: string,
    errorCode: string,
    reason: string,
    preferredStartTier: RecoveryTier = 'LEVEL_1_OUTBOUND_RESET'
  ): GradedRecoveryOutcome {
    if (generation !== this.activeGeneration) {
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: `Ignored stale generation fault (gen=${generation}, active=${this.activeGeneration}).`
      };
    }
    if (!this.userDesiresConnected || !this.authorizationValid) {
      this.scheduler.cancel();
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Stopped auto-recovery because user stopped or authorization was revoked.'
      };
    }
    if (this.episodeStage === 'TERMINAL_FAILURE') {
      return {
        scheduled: false,
        tier: 'LEVEL_4_USER_ACTION_REQUIRED',
        delayMs: -1,
        reason: 'Recovery already in terminal failure; awaiting explicit user action.'
      };
    }
    // Failed teardown must be reported even when retry was just disabled.
    // It is terminal and must never enqueue more work.
    if (!this.autoReconnectEnabled && errorCode !== 'ERR_VPN_DESTROY_FAILED') {
      this.scheduler.cancel();
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Skipped auto-recovery because auto-reconnect preference is disabled.'
      };
    }
    if (!this.scheduler.markErrorProcessed(errorStamp)) {
      this.duplicateErrorSkippedCount += 1;
      return {
        scheduled: false,
        tier: this.currentTier,
        delayMs: -1,
        reason: `Ignored duplicate error snapshot stamp=${errorStamp}.`
      };
    }

    if (this.isNonRetryableError(errorCode)) {
      this.cancelRebuildTimeout();
      this.scheduler.cancel();
      this.hasActiveFault = true;
      this.recoveryInFlight = false;
      this.pendingRebuildOpId = 0;
      this.pendingRebuildActionId = 0;
      this.episodeStage = 'TERMINAL_FAILURE';
      this.currentTier = 'LEVEL_4_USER_ACTION_REQUIRED';
      this.lastTriggerReason = `${errorCode}:${reason}`;
      this.lastFailureReason = `${errorCode}: ${reason}`;
      this.terminalFailureCalls += 1;
      this.handlers.onTerminalFailure(errorCode, this.lastFailureReason, generation);
      return {
        scheduled: false,
        tier: 'LEVEL_4_USER_ACTION_REQUIRED',
        delayMs: -1,
        reason: `Non-retryable fault (${errorCode}); user action required.`
      };
    }

    const nowMs: number = this.nowFn();
    // Start a fresh fault episode ONLY if no prior fault episode is still unresolved.
    if (!this.hasActiveFault) {
      this.hasActiveFault = true;
      this.episodeId += 1;
      this.episodeOpenedAtMs = nowMs;
      this.resetAttempts();
    }
    this.lastFaultReportedAtMs = nowMs;

    this.pendingErrorCode = errorCode;
    this.pendingReason = reason;
    this.lastTriggerReason = `${errorCode}:${reason}`;

    // Allow caller to skip directly to Level 2 (core crashed) or Level 3 (TUN lost) when lower tier cannot help
    if (preferredStartTier === 'LEVEL_2_CORE_RESTART' && this.level1Attempts < this.config.maxOutboundResets) {
      this.level1Attempts = this.config.maxOutboundResets;
    } else if (preferredStartTier === 'LEVEL_3_TUN_REBUILD') {
      if (this.level1Attempts < this.config.maxOutboundResets) {
        this.level1Attempts = this.config.maxOutboundResets;
      }
      if (this.level2Attempts < this.config.maxCoreRestarts) {
        this.level2Attempts = this.config.maxCoreRestarts;
      }
    }

    if (this.recoveryInFlight || this.pendingRebuildOpId > 0 || this.scheduler.hasPending()) {
      return {
        scheduled: false,
        tier: this.currentTier,
        delayMs: -1,
        reason: 'Recovery already in flight or scheduled; coalesced concurrent trigger.'
      };
    }

    if (!this.networkAvailable) {
      this.pausedWaitingNetwork = true;
      this.episodeStage = 'OFFLINE_PAUSED';
      this.offlinePausedCount += 1;
      this.scheduler.cancel();
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Deferred recovery because physical network is offline.'
      };
    }

    return this.scheduleNextTier(errorCode, reason, -1);
  }

  public getStats(): GradedRecoveryStats {
    return {
      generation: this.activeGeneration,
      userDesiresConnected: this.userDesiresConnected,
      autoReconnectEnabled: this.autoReconnectEnabled,
      authorizationValid: this.authorizationValid,
      networkAvailable: this.networkAvailable,
      activeNetworkEpoch: this.activeNetworkEpoch,
      lastRecoveryNetworkEpoch: this.lastRecoveryNetworkEpoch,
      hasPendingTask: this.scheduler.hasPending(),
      recoveryInFlight: this.recoveryInFlight,
      pendingRebuildOpId: this.pendingRebuildOpId,
      episodeId: this.episodeId,
      lastCompletedActionId: this.lastCompletedActionId,
      activeCoreSessionId: this.activeCoreSessionId,
      lastRecoveryCompletedAtMs: this.lastRecoveryCompletedAtMs,
      episodeStage: this.episodeStage,
      hasActiveFault: this.hasActiveFault,
      level1AttemptsInEpisode: this.level1Attempts,
      level2AttemptsInEpisode: this.level2Attempts,
      level3AttemptsInEpisode: this.level3Attempts,
      outboundResetCalls: this.outboundResetCalls,
      coreRestartCalls: this.coreRestartCalls,
      tunRebuildCalls: this.tunRebuildCalls,
      terminalFailureCalls: this.terminalFailureCalls,
      episodesRecoveredCount: this.episodesRecoveredCount,
      rateLimitedCount: this.rateLimitedCount,
      offlinePausedCount: this.offlinePausedCount,
      duplicateErrorSkippedCount: this.duplicateErrorSkippedCount,
      rejectedConfirmCount: this.rejectedConfirmCount,
      staleCallbackIgnoredCount: this.staleCallbackIgnoredCount,
      offlineRetryRefundCount: this.offlineRetryRefundCount,
      deferredRebuildCount: this.deferredRebuildCount,
      currentTier: this.currentTier,
      lastTriggerReason: this.lastTriggerReason,
      lastFailureReason: this.lastFailureReason
    };
  }

  private getRateLimitWindowMs(): number {
    return this.config.rateLimitWindowMs !== undefined && this.config.rateLimitWindowMs > 0
      ? this.config.rateLimitWindowMs
      : DEFAULT_RATE_LIMIT_WINDOW_MS;
  }

  private getMaxExecutionsPerWindow(): number {
    return this.config.maxExecutionsPerWindow !== undefined && this.config.maxExecutionsPerWindow > 0
      ? this.config.maxExecutionsPerWindow
      : DEFAULT_MAX_EXECUTIONS_PER_WINDOW;
  }

  private getMinInterEpisodeCooldownMs(): number {
    return this.config.minInterEpisodeCooldownMs !== undefined && this.config.minInterEpisodeCooldownMs >= 0
      ? this.config.minInterEpisodeCooldownMs
      : DEFAULT_INTER_EPISODE_COOLDOWN_MS;
  }

  private getTunnelRebuildTimeoutMs(): number {
    return this.config.tunnelRebuildTimeoutMs !== undefined && this.config.tunnelRebuildTimeoutMs > 0
      ? this.config.tunnelRebuildTimeoutMs
      : DEFAULT_TUNNEL_REBUILD_TIMEOUT_MS;
  }

  private cancelRebuildTimeout(): void {
    // Also invalidates a timeout callback the platform had already queued.
    this.rebuildTimeoutSeq += 1;
    if (this.rebuildTimeoutTimerId !== -1) {
      this.cancelTimerFn(this.rebuildTimeoutTimerId);
      this.rebuildTimeoutTimerId = -1;
    }
  }

  private armRebuildTimeout(expectedGen: number, opId: number, errorCode: string, reason: string): void {
    this.cancelRebuildTimeout();
    const timeoutMs: number = this.getTunnelRebuildTimeoutMs();
    const mySeq: number = this.rebuildTimeoutSeq;
    this.rebuildTimeoutTimerId = this.scheduleTimerFn(() => {
      // Ownership first: an older timeout neither acts nor clears the current rebuild's timer handle
      // (which a stop or revoke must still be able to cancel).
      if (mySeq !== this.rebuildTimeoutSeq) {
        return;
      }
      this.rebuildTimeoutTimerId = -1;
      this.onTunnelRebuildTimeout(expectedGen, opId, errorCode, reason);
    }, timeoutMs);
  }

  private onTunnelRebuildTimeout(generation: number, opId: number, errorCode: string, reason: string): void {
    if (
      generation !== this.activeGeneration ||
      !this.userDesiresConnected ||
      !this.autoReconnectEnabled ||
      !this.authorizationValid ||
      !this.hasActiveFault ||
      this.episodeStage === 'TERMINAL_FAILURE' ||
      this.pendingRebuildOpId !== opId
    ) {
      return;
    }
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.recoveryInFlight = false;
    // Given up here, but the extension may still be unwinding it: the next rebuild waits for its exit.
    this.drainingRebuildOpId = opId;
    const code: string = errorCode.length > 0 ? errorCode : 'ERR_TUN_REBUILD_TIMEOUT';
    this.handleRecoveryActionFailure(code, `${reason}->L3_rebuild_timeout`, 'LEVEL_3_TUN_REBUILD', opId);
  }

  private handleRecoveryActionFailure(
    errorCode: string,
    detailReason: string,
    failedTier: RecoveryTier = 'NONE',
    failedRebuildOpId: number = 0
  ): void {
    if (!this.networkAvailable) {
      // The step failed (or timed out) while the physical network was gone, which says nothing about
      // the node. "User action required" is never declared offline: the step is given back once per
      // episode, so the network's return runs it one more time, and the episode waits with no timer
      // and no dial. A second offline failure is not given back (bounded); the return then ends it.
      if (failedTier !== 'NONE' && this.offlineRefundsInEpisode < MAX_OFFLINE_REFUNDS_PER_EPISODE) {
        this.offlineRefundsInEpisode += 1;
        this.offlineRetryRefundCount += 1;
        this.refundAttempt(failedTier);
      }
      this.scheduler.cancel();
      this.pausedWaitingNetwork = true;
      this.episodeStage = 'OFFLINE_PAUSED';
      this.offlinePausedCount += 1;
      if (
        failedTier === 'LEVEL_3_TUN_REBUILD' &&
        failedRebuildOpId > 0 &&
        this.handlers.onRebuildPausedOffline !== undefined
      ) {
        this.handlers.onRebuildPausedOffline(this.activeGeneration, failedRebuildOpId);
      }
      return;
    }
    this.scheduleNextTier(errorCode, detailReason, -1);
  }

  private refundAttempt(tier: RecoveryTier): void {
    if (tier === 'LEVEL_1_OUTBOUND_RESET' && this.level1Attempts > 0) {
      this.level1Attempts -= 1;
    } else if (tier === 'LEVEL_2_CORE_RESTART' && this.level2Attempts > 0) {
      this.level2Attempts -= 1;
    } else if (tier === 'LEVEL_3_TUN_REBUILD' && this.level3Attempts > 0) {
      this.level3Attempts -= 1;
    }
  }

  // An L3 is due while an abandoned rebuild has not reported its exit yet. Starting now would either be
  // refused by the extension (and wrongly end the episode) or overlap the old one, so it waits for the
  // exit report; bounded by one rebuild window, after which it is tried once anyway (a refusal then is
  // a real failure). Not counted as an execution until it actually runs.
  private deferRebuildUntilDrained(generation: number, errorCode: string, reason: string): void {
    this.deferredRebuildCount += 1;
    this.hasDeferredRebuild = true;
    this.deferredRebuildErrorCode = errorCode;
    this.deferredRebuildReason = reason;
    this.currentTier = 'LEVEL_3_TUN_REBUILD';
    this.episodeStage = 'RECOVERY_SCHEDULED';
    this.scheduler.schedule(generation, this.getTunnelRebuildTimeoutMs(), () => {
      this.drainingRebuildOpId = 0;
      this.hasDeferredRebuild = false;
      this.executeTier(generation, 'LEVEL_3_TUN_REBUILD', errorCode, reason);
    });
  }

  private releaseDeferredRebuild(): void {
    const waiting: boolean = this.hasDeferredRebuild;
    this.hasDeferredRebuild = false;
    if (!waiting || this.episodeStage !== 'RECOVERY_SCHEDULED') {
      // Nothing held back, or the episode moved on (paused offline, stopped): the next resume decides.
      return;
    }
    const gen: number = this.activeGeneration;
    const code: string = this.deferredRebuildErrorCode;
    const why: string = this.deferredRebuildReason;
    this.scheduler.schedule(gen, 0, () => {
      this.executeTier(gen, 'LEVEL_3_TUN_REBUILD', code, why);
    });
  }

  private pruneRateLimitWindow(nowMs: number): void {
    const windowMs: number = this.getRateLimitWindowMs();
    const cutoff: number = nowMs - windowMs;
    const kept: Array<number> = [];
    for (let i = 0; i < this.executionTimestampsMs.length; i++) {
      if (this.executionTimestampsMs[i] >= cutoff) {
        kept.push(this.executionTimestampsMs[i]);
      }
    }
    this.executionTimestampsMs = kept;
  }

  private isGloballyRateLimited(nowMs: number): boolean {
    this.pruneRateLimitWindow(nowMs);
    return this.executionTimestampsMs.length >= this.getMaxExecutionsPerWindow();
  }

  private enterTerminalFailure(errorCode: string, detail: string): GradedRecoveryOutcome {
    this.cancelRebuildTimeout();
    this.scheduler.cancel();
    this.recoveryInFlight = false;
    this.pendingRebuildOpId = 0;
    this.pendingRebuildActionId = 0;
    this.pausedWaitingNetwork = false;
    this.episodeStage = 'TERMINAL_FAILURE';
    this.currentTier = 'LEVEL_4_USER_ACTION_REQUIRED';
    this.lastFailureReason = detail;
    this.terminalFailureCalls += 1;
    this.handlers.onTerminalFailure(errorCode, detail, this.activeGeneration);
    return {
      scheduled: false,
      tier: 'LEVEL_4_USER_ACTION_REQUIRED',
      delayMs: -1,
      reason: detail
    };
  }

  private scheduleNextTier(errorCode: string, reason: string, overrideDelayMs: number): GradedRecoveryOutcome {
    const nowMs: number = this.nowFn();
    if (this.isGloballyRateLimited(nowMs)) {
      this.rateLimitedCount += 1;
      const limitMsg: string = `跨事件全局恢复限频触发 (${this.executionTimestampsMs.length}/${this.getMaxExecutionsPerWindow()}次/${Math.round(this.getRateLimitWindowMs() / 1000)}s, ${errorCode}: ${reason})，已停止自动重试以防风暴，请检查网络或手动重连`;
      return this.enterTerminalFailure('ERR_RECOVERY_RATE_LIMITED', limitMsg);
    }

    const nextTier: RecoveryTier = this.selectNextTier();
    if (nextTier === 'LEVEL_4_USER_ACTION_REQUIRED') {
      const exhaustMsg: string = `分级恢复配额耗尽 (${errorCode}: ${reason})，请检查节点配置或手动重连`;
      return this.enterTerminalFailure(errorCode, exhaustMsg);
    }

    let delayMs: number = overrideDelayMs >= 0 ? overrideDelayMs : this.computeBackoffMs(this.totalBackoffStep);
    const minCooldown: number = this.getMinInterEpisodeCooldownMs();
    if (overrideDelayMs < 0 && this.lastRecoveryCompletedAtMs > 0 && nowMs >= this.lastRecoveryCompletedAtMs) {
      const elapsed: number = nowMs - this.lastRecoveryCompletedAtMs;
      if (elapsed < minCooldown) {
        const remaining: number = minCooldown - elapsed;
        if (remaining > delayMs) {
          delayMs = remaining;
        }
      }
    }

    this.totalBackoffStep += 1;
    this.currentTier = nextTier;
    this.episodeStage = 'RECOVERY_SCHEDULED';
    const expectedGen: number = this.activeGeneration;

    const ok: boolean = this.scheduler.schedule(expectedGen, delayMs, () => {
      this.executeTier(expectedGen, nextTier, errorCode, reason);
    });
    return {
      scheduled: ok,
      tier: nextTier,
      delayMs: ok ? delayMs : -1,
      reason: ok ? `Scheduled ${nextTier} in ${delayMs}ms (${errorCode})` : 'Scheduler refused task'
    };
  }

  private executeTier(generation: number, tier: RecoveryTier, errorCode: string, reason: string): void {
    if (
      generation !== this.activeGeneration ||
      !this.userDesiresConnected ||
      !this.autoReconnectEnabled ||
      !this.authorizationValid ||
      this.episodeStage === 'TERMINAL_FAILURE'
    ) {
      return;
    }
    if (!this.networkAvailable) {
      this.pausedWaitingNetwork = true;
      this.episodeStage = 'OFFLINE_PAUSED';
      this.offlinePausedCount += 1;
      return;
    }
    if (this.recoveryInFlight || this.pendingRebuildOpId > 0) {
      return;
    }
    if (tier === 'LEVEL_3_TUN_REBUILD' && this.drainingRebuildOpId > 0) {
      this.deferRebuildUntilDrained(generation, errorCode, reason);
      return;
    }

    const nowMs: number = this.nowFn();
    if (this.isGloballyRateLimited(nowMs)) {
      this.rateLimitedCount += 1;
      const limitMsg: string = `跨事件全局恢复限频触发 (${this.executionTimestampsMs.length}/${this.getMaxExecutionsPerWindow()}次, ${errorCode}: ${reason})，已停止自动重试`;
      this.enterTerminalFailure('ERR_RECOVERY_RATE_LIMITED', limitMsg);
      return;
    }

    this.executionTimestampsMs.push(nowMs);
    this.actionSeq += 1;
    const thisActionId: number = this.actionSeq;
    this.recoveryInFlight = true;
    this.episodeStage = 'RECOVERY_IN_FLIGHT';

    if (tier === 'LEVEL_3_TUN_REBUILD') {
      this.level3Attempts += 1;
      this.tunRebuildCalls += 1;
      this.rebuildOpSeq += 1;
      const opId: number = this.rebuildOpSeq;
      this.pendingRebuildOpId = opId;
      this.pendingRebuildActionId = thisActionId;

      let accepted: boolean = false;
      try {
        accepted = this.handlers.rebuildTunnel(reason, generation, opId);
      } catch (_err) {
        accepted = false;
      }

      if (
        generation !== this.activeGeneration ||
        !this.userDesiresConnected ||
        !this.autoReconnectEnabled ||
        !this.authorizationValid
      ) {
        this.cancelRebuildTimeout();
        this.pendingRebuildOpId = 0;
        this.pendingRebuildActionId = 0;
        this.recoveryInFlight = false;
        return;
      }

      // If onTunnelRebuildOutcome was already invoked synchronously inside rebuildTunnel(), respect its result.
      if (this.pendingRebuildOpId !== opId) {
        return;
      }

      if (accepted) {
        // Keep genuine async in-flight state until onTunnelRebuildOutcome() or bounded rebuild timeout!
        this.pausedWaitingNetwork = false;
        this.recoveryInFlight = true;
        this.episodeStage = 'RECOVERY_IN_FLIGHT';
        this.armRebuildTimeout(generation, opId, errorCode, reason);
        return;
      }

      this.cancelRebuildTimeout();
      this.pendingRebuildOpId = 0;
      this.pendingRebuildActionId = 0;
      this.recoveryInFlight = false;
      this.handleRecoveryActionFailure(errorCode, `${reason}->${tier}_failed`, tier);
      return;
    }

    let succeeded: boolean = false;
    try {
      if (tier === 'LEVEL_1_OUTBOUND_RESET') {
        this.level1Attempts += 1;
        this.outboundResetCalls += 1;
        succeeded = this.handlers.resetOutbound(reason, generation);
      } else if (tier === 'LEVEL_2_CORE_RESTART') {
        this.level2Attempts += 1;
        this.coreRestartCalls += 1;
        succeeded = this.handlers.restartCore(reason, generation);
      }
    } catch (_err) {
      succeeded = false;
    } finally {
      if (this.activeGeneration === generation && this.actionSeq === thisActionId) {
        this.recoveryInFlight = false;
      }
    }

    if (
      generation !== this.activeGeneration ||
      !this.userDesiresConnected ||
      !this.autoReconnectEnabled ||
      !this.authorizationValid
    ) {
      return;
    }

    // The native handler can synchronously deliver a terminal fault, a stop
    // or a replacement session. That decision owns the state from now on.
    if (this.episodeStage !== 'RECOVERY_IN_FLIGHT' || this.actionSeq !== thisActionId) {
      return;
    }
    if (succeeded) {
      // Recovery action executed, but fault episode stays open in AWAITING_VERIFICATION
      // until fresh online business evidence (with verifiedAtMs >= lastRecoveryCompletedAtMs) confirms recovery!
      this.pausedWaitingNetwork = false;
      this.lastCompletedActionId = thisActionId;
      this.lastRecoveryCompletedAtMs = this.nowFn();
      this.lastRecoveryNetworkEpoch = this.activeNetworkEpoch;
      this.episodeStage = 'AWAITING_VERIFICATION';
      if (this.handlers.onRecoveryActionCompleted !== undefined) {
        this.handlers.onRecoveryActionCompleted(tier, thisActionId, generation);
      }
      return;
    }

    // Current tier did not resolve the fault: escalate sequentially within the same episode
    this.handleRecoveryActionFailure(errorCode, `${reason}->${tier}_failed`, tier);
  }

  private selectNextTier(): RecoveryTier {
    if (this.level1Attempts < this.config.maxOutboundResets) {
      return 'LEVEL_1_OUTBOUND_RESET';
    }
    if (this.level2Attempts < this.config.maxCoreRestarts) {
      return 'LEVEL_2_CORE_RESTART';
    }
    if (this.level3Attempts < this.config.maxTunRebuilds) {
      return 'LEVEL_3_TUN_REBUILD';
    }
    return 'LEVEL_4_USER_ACTION_REQUIRED';
  }

  private computeBackoffMs(step: number): number {
    const safeStep: number = step > 6 ? 6 : (step < 0 ? 0 : step);
    const delay: number = this.config.baseDelayMs * Math.pow(2, safeStep);
    return delay > this.config.maxDelayMs ? this.config.maxDelayMs : delay;
  }

  private resetAttempts(): void {
    this.level1Attempts = 0;
    this.level2Attempts = 0;
    this.level3Attempts = 0;
    this.totalBackoffStep = 0;
    this.offlineRefundsInEpisode = 0;
  }
}
