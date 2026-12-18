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
  verifiedAtMs?: number;
}

export interface GradedRecoveryHandlers {
  resetOutbound: (reason: string, generation: number) => boolean;
  restartCore: (reason: string, generation: number) => boolean;
  rebuildTunnel: (reason: string, generation: number) => boolean;
  onTerminalFailure: (errorCode: string, reason: string, generation: number) => void;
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
  authorizationValid: boolean;
  networkAvailable: boolean;
  hasPendingTask: boolean;
  recoveryInFlight: boolean;
  episodeId: number;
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
  currentTier: RecoveryTier;
  lastTriggerReason: string;
  lastFailureReason: string;
}

const DEFAULT_RATE_LIMIT_WINDOW_MS: number = 300000;
const DEFAULT_MAX_EXECUTIONS_PER_WINDOW: number = 6;
const DEFAULT_INTER_EPISODE_COOLDOWN_MS: number = 3000;

const DEFAULT_CONFIG: GradedRecoveryConfig = {
  maxOutboundResets: 2,
  maxCoreRestarts: 2,
  maxTunRebuilds: 1,
  baseDelayMs: 1500,
  maxDelayMs: 60000,
  rateLimitWindowMs: DEFAULT_RATE_LIMIT_WINDOW_MS,
  maxExecutionsPerWindow: DEFAULT_MAX_EXECUTIONS_PER_WINDOW,
  minInterEpisodeCooldownMs: DEFAULT_INTER_EPISODE_COOLDOWN_MS
};

/**
 * Graded 4-tier fault recovery executor that runs inside the VPN Extension process
 * (or can be driven deterministically in Node unit tests via fake timers, fake clock, & spy handlers).
 *
 * Key invariants (Round 2 P0 fix):
 * 1. Normal healthy Wi-Fi <-> Cellular switches or offline/restored transitions DO NOT create a fault
 *    episode or burn L1/L2/L3 retry budget (handled directly by NativeCoreAdapter.notifyNetworkChange).
 * 2. Within a SINGLE unresolved fault episode, recovery escalates boundedly:
 *    Tier 1 (soft outbound/DNS reset) -> Tier 2 (core hot-restart reusing tunFd) ->
 *    Tier 3 (bounded TUN rebuild) -> Tier 4 (terminal failure, user intervention required).
 * 3. Recovery command execution returning `true` transitions the episode to `AWAITING_VERIFICATION`,
 *    NOT back to `IDLE`. Attempt counters are ONLY cleared by `confirmBusinessRecovery()` upon genuine
 *    fresh same-session bidirectional business evidence (never idle zero traffic, never direct fallback,
 *    never L3 TUN rebuild's own initializeProbeTunnel call).
 * 4. Cross-episode global sliding-window rate limiting prevents recovery storms even across
 *    independent transient episodes.
 */
export class GradedRecoveryExecutor {
  private readonly handlers: GradedRecoveryHandlers;
  private readonly config: GradedRecoveryConfig;
  private readonly scheduler: RetryScheduler;
  private readonly nowFn: () => number;

  private activeGeneration: number = 0;
  private userDesiresConnected: boolean = false;
  private authorizationValid: boolean = true;
  private networkAvailable: boolean = true;
  private recoveryInFlight: boolean = false;
  private pausedWaitingNetwork: boolean = false;
  private hasActiveFault: boolean = false;
  private episodeId: number = 0;
  private episodeStage: RecoveryEpisodeStage = 'IDLE';
  private pendingReason: string = '';
  private pendingErrorCode: string = '';

  private level1Attempts: number = 0;
  private level2Attempts: number = 0;
  private level3Attempts: number = 0;
  private totalBackoffStep: number = 0;

  private executionTimestampsMs: Array<number> = [];
  private lastRecoveryCompletedAtMs: number = 0;

  private outboundResetCalls: number = 0;
  private coreRestartCalls: number = 0;
  private tunRebuildCalls: number = 0;
  private terminalFailureCalls: number = 0;
  private episodesRecoveredCount: number = 0;
  private rateLimitedCount: number = 0;
  private offlinePausedCount: number = 0;
  private duplicateErrorSkippedCount: number = 0;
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
    this.scheduler = new RetryScheduler(scheduleFn, cancelFn);
    this.nowFn = nowFn !== undefined ? nowFn : () => Date.now();
  }

  public startSession(generation: number, networkAvailable: boolean = true): void {
    this.activeGeneration = generation;
    this.userDesiresConnected = true;
    this.authorizationValid = true;
    this.networkAvailable = networkAvailable;
    this.recoveryInFlight = false;
    this.pausedWaitingNetwork = false;
    this.hasActiveFault = false;
    this.episodeId = 0;
    this.episodeStage = 'IDLE';
    this.pendingReason = '';
    this.pendingErrorCode = '';
    this.currentTier = 'NONE';
    this.lastTriggerReason = '';
    this.lastFailureReason = '';
    this.executionTimestampsMs = [];
    this.lastRecoveryCompletedAtMs = 0;
    this.resetAttempts();
    this.scheduler.resetForGeneration(generation);
  }

  /**
   * Safe initial-readiness housekeeping. Intentionally DOES NOT clear an active unresolved
   * fault episode (such as during an L3 TUN rebuild's initializeProbeTunnel()), preventing
   * premature attempt resets and L3 -> L1 infinite recovery loops. Use confirmBusinessRecovery()
   * with fresh same-session evidence to close a fault episode.
   */
  public markHealthy(): void {
    if (this.hasActiveFault) {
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
   * reliable, fresh, non-fallback business recovery evidence is confirmed for the active generation.
   */
  public confirmBusinessRecovery(evidence: RecoveryVerificationEvidence): boolean {
    if (evidence.generation !== this.activeGeneration) {
      return false;
    }
    if (!this.userDesiresConnected || !this.authorizationValid) {
      return false;
    }
    if (!evidence.coreRunning || !evidence.tunChannelAlive || !evidence.networkAvailable) {
      return false;
    }
    if (evidence.usedDirectFallback) {
      return false;
    }
    if (!evidence.freshBidirectionalTraffic && !evidence.verifiedEndToEnd) {
      return false;
    }
    if (
      this.recoveryInFlight ||
      this.episodeStage === 'RECOVERY_SCHEDULED' ||
      this.episodeStage === 'TERMINAL_FAILURE'
    ) {
      return false;
    }

    if (!this.hasActiveFault) {
      return true;
    }
    if (this.episodeStage !== 'AWAITING_VERIFICATION') {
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
    this.resetAttempts();
    this.episodesRecoveredCount += 1;
    // Note: executionTimestampsMs is deliberately retained across episodes to enforce global rate limiting.
    return true;
  }

  /**
   * Called by Extension when an async L3 TUN rebuild finishes.
   * On success, keeps the episode in AWAITING_VERIFICATION (requiring real business traffic to close).
   * On failure, escalates cleanly to L4 terminal failure (never looping back to L1).
   */
  public onTunnelRebuildOutcome(generation: number, succeeded: boolean, reason: string): void {
    if (generation !== this.activeGeneration || !this.userDesiresConnected || !this.authorizationValid) {
      return;
    }
    if (!this.hasActiveFault || this.episodeStage === 'TERMINAL_FAILURE') {
      return;
    }
    if (succeeded) {
      this.episodeStage = 'AWAITING_VERIFICATION';
      this.lastRecoveryCompletedAtMs = this.nowFn();
      this.pausedWaitingNetwork = false;
      return;
    }
    const code: string = this.pendingErrorCode.length > 0 ? this.pendingErrorCode : 'ERR_TUN_REBUILD_FAILED';
    this.scheduleNextTier(code, `${reason}->L3_rebuild_failed`, -1);
  }

  public onUserManualStop(): void {
    this.userDesiresConnected = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.hasActiveFault = false;
    this.episodeStage = 'IDLE';
    this.scheduler.cancel();
  }

  public onAuthorizationRevoked(): void {
    this.userDesiresConnected = false;
    this.authorizationValid = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.hasActiveFault = false;
    this.episodeStage = 'IDLE';
    this.scheduler.cancel();
  }

  public onUserForceStop(): void {
    this.userDesiresConnected = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.hasActiveFault = false;
    this.episodeStage = 'IDLE';
    this.scheduler.dispose();
  }

  public setNetworkAvailable(available: boolean): GradedRecoveryOutcome {
    this.networkAvailable = available;
    if (!available) {
      this.scheduler.cancel();
      // Only pause a real active fault episode; normal healthy Wi-Fi <-> Cellular or airplane-mode
      // handovers MUST NOT manufacture a pending recovery task or consume fault retry budget.
      if (
        this.hasActiveFault &&
        this.episodeStage !== 'TERMINAL_FAILURE' &&
        this.userDesiresConnected &&
        this.authorizationValid
      ) {
        this.pausedWaitingNetwork = true;
        this.offlinePausedCount += 1;
        return {
          scheduled: false,
          tier: 'NONE',
          delayMs: -1,
          reason: 'Physical network offline; paused active fault recovery with zero futile dials.'
        };
      }
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Physical network offline; no active fault pending (zero futile dials).'
      };
    }

    if (
      this.pausedWaitingNetwork &&
      this.hasActiveFault &&
      this.episodeStage !== 'TERMINAL_FAILURE' &&
      this.userDesiresConnected &&
      this.authorizationValid &&
      !this.recoveryInFlight &&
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
      reason: 'Network available; no unresolved fault episode requires graded recovery.'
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
      this.scheduler.cancel();
      this.hasActiveFault = true;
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

    // Start a fresh fault episode ONLY if no prior fault episode is still unresolved.
    if (!this.hasActiveFault) {
      this.hasActiveFault = true;
      this.episodeId += 1;
      this.resetAttempts();
    }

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

    if (!this.networkAvailable) {
      this.pausedWaitingNetwork = true;
      this.offlinePausedCount += 1;
      this.scheduler.cancel();
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Deferred recovery because physical network is offline.'
      };
    }

    if (this.recoveryInFlight || this.scheduler.hasPending()) {
      return {
        scheduled: false,
        tier: this.currentTier,
        delayMs: -1,
        reason: 'Recovery already in flight or scheduled; coalesced concurrent trigger.'
      };
    }

    return this.scheduleNextTier(errorCode, reason, -1);
  }

  public getStats(): GradedRecoveryStats {
    return {
      generation: this.activeGeneration,
      userDesiresConnected: this.userDesiresConnected,
      authorizationValid: this.authorizationValid,
      networkAvailable: this.networkAvailable,
      hasPendingTask: this.scheduler.hasPending(),
      recoveryInFlight: this.recoveryInFlight,
      episodeId: this.episodeId,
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
    this.scheduler.cancel();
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
      !this.authorizationValid ||
      this.episodeStage === 'TERMINAL_FAILURE'
    ) {
      return;
    }
    if (!this.networkAvailable) {
      this.pausedWaitingNetwork = true;
      this.offlinePausedCount += 1;
      return;
    }
    if (this.recoveryInFlight) {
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
    this.recoveryInFlight = true;
    this.episodeStage = 'RECOVERY_IN_FLIGHT';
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
      } else if (tier === 'LEVEL_3_TUN_REBUILD') {
        this.level3Attempts += 1;
        this.tunRebuildCalls += 1;
        succeeded = this.handlers.rebuildTunnel(reason, generation);
      }
    } catch (_err) {
      succeeded = false;
    } finally {
      this.recoveryInFlight = false;
    }

    if (generation !== this.activeGeneration || !this.userDesiresConnected || !this.authorizationValid) {
      return;
    }

    if (succeeded) {
      // Recovery action executed, but fault episode stays open in AWAITING_VERIFICATION
      // until fresh business evidence confirms the tunnel genuinely recovered!
      this.pausedWaitingNetwork = false;
      this.episodeStage = 'AWAITING_VERIFICATION';
      this.lastRecoveryCompletedAtMs = this.nowFn();
      return;
    }

    // Current tier did not resolve the fault: escalate sequentially within the same episode
    this.scheduleNextTier(errorCode, `${reason}->${tier}_failed`, -1);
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
  }
}
