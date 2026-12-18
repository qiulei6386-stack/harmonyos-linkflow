import { RetryScheduler } from './RetryScheduler';
import type { CancelTimerFn, ScheduleTimerFn } from './RetryScheduler';

export type RecoveryTier =
  | 'NONE'
  | 'LEVEL_1_OUTBOUND_RESET'
  | 'LEVEL_2_CORE_RESTART'
  | 'LEVEL_3_TUN_REBUILD'
  | 'LEVEL_4_USER_ACTION_REQUIRED';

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
  outboundResetCalls: number;
  coreRestartCalls: number;
  tunRebuildCalls: number;
  terminalFailureCalls: number;
  offlinePausedCount: number;
  duplicateErrorSkippedCount: number;
  currentTier: RecoveryTier;
  lastFailureReason: string;
}

const DEFAULT_CONFIG: GradedRecoveryConfig = {
  maxOutboundResets: 2,
  maxCoreRestarts: 2,
  maxTunRebuilds: 1,
  baseDelayMs: 1500,
  maxDelayMs: 60000
};

/**
 * Graded 4-tier fault recovery executor that runs inside the VPN Extension process
 * (or can be driven deterministically in Node unit tests via fake timers & spy handlers).
 *
 * Tier 1: Soft outbound / DNS reset (preserves TUN & core)
 * Tier 2: sing-box core hot restart on existing tunFd (prevents duplicate TUN creation)
 * Tier 3: Bounded TUN rebuild (strictly serialized, max 1 per failure episode)
 * Tier 4: Terminal failure -> actionable user intervention prompt
 */
export class GradedRecoveryExecutor {
  private readonly handlers: GradedRecoveryHandlers;
  private readonly config: GradedRecoveryConfig;
  private readonly scheduler: RetryScheduler;

  private activeGeneration: number = 0;
  private userDesiresConnected: boolean = false;
  private authorizationValid: boolean = true;
  private networkAvailable: boolean = true;
  private recoveryInFlight: boolean = false;
  private pausedWaitingNetwork: boolean = false;
  private pendingReason: string = '';
  private pendingErrorCode: string = '';

  private level1Attempts: number = 0;
  private level2Attempts: number = 0;
  private level3Attempts: number = 0;
  private totalBackoffStep: number = 0;

  private outboundResetCalls: number = 0;
  private coreRestartCalls: number = 0;
  private tunRebuildCalls: number = 0;
  private terminalFailureCalls: number = 0;
  private offlinePausedCount: number = 0;
  private duplicateErrorSkippedCount: number = 0;
  private currentTier: RecoveryTier = 'NONE';
  private lastFailureReason: string = '';

  public constructor(
    handlers: GradedRecoveryHandlers,
    config?: GradedRecoveryConfig,
    scheduleFn?: ScheduleTimerFn,
    cancelFn?: CancelTimerFn
  ) {
    this.handlers = handlers;
    this.config = config !== undefined ? config : DEFAULT_CONFIG;
    this.scheduler = new RetryScheduler(scheduleFn, cancelFn);
  }

  public startSession(generation: number, networkAvailable: boolean = true): void {
    this.activeGeneration = generation;
    this.userDesiresConnected = true;
    this.authorizationValid = true;
    this.networkAvailable = networkAvailable;
    this.recoveryInFlight = false;
    this.pausedWaitingNetwork = false;
    this.pendingReason = '';
    this.pendingErrorCode = '';
    this.resetAttempts();
    this.scheduler.resetForGeneration(generation);
  }

  public markHealthy(): void {
    this.scheduler.cancel();
    this.scheduler.clearProcessedErrors();
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.pendingReason = '';
    this.pendingErrorCode = '';
    this.resetAttempts();
    this.currentTier = 'NONE';
  }

  public onUserManualStop(): void {
    this.userDesiresConnected = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.scheduler.cancel();
  }

  public onAuthorizationRevoked(): void {
    this.userDesiresConnected = false;
    this.authorizationValid = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.scheduler.cancel();
  }

  public onUserForceStop(): void {
    this.userDesiresConnected = false;
    this.pausedWaitingNetwork = false;
    this.recoveryInFlight = false;
    this.scheduler.dispose();
  }

  public setNetworkAvailable(available: boolean): GradedRecoveryOutcome {
    this.networkAvailable = available;
    if (!available) {
      this.scheduler.cancel();
      if (this.userDesiresConnected && this.authorizationValid) {
        this.pausedWaitingNetwork = true;
        this.offlinePausedCount += 1;
      }
      return {
        scheduled: false,
        tier: 'NONE',
        delayMs: -1,
        reason: 'Physical network offline; paused pending retries with zero futile dials.'
      };
    }

    if (
      this.pausedWaitingNetwork &&
      this.userDesiresConnected &&
      this.authorizationValid &&
      !this.recoveryInFlight
    ) {
      this.pausedWaitingNetwork = false;
      const resumeCode: string = this.pendingErrorCode.length > 0 ? this.pendingErrorCode : 'NETWORK_RESTORED';
      const resumeReason: string = this.pendingReason.length > 0 ? this.pendingReason : 'network_restored';
      return this.scheduleNextTier(resumeCode, resumeReason, 0);
    }

    return {
      scheduled: false,
      tier: 'NONE',
      delayMs: -1,
      reason: 'Network available; no impaired recovery task pending.'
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
   * Report a fault or suspected fake connection. Duplicate errorStamp values are ignored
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
      this.currentTier = 'LEVEL_4_USER_ACTION_REQUIRED';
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

    this.pendingErrorCode = errorCode;
    this.pendingReason = reason;

    // Allow caller to skip directly to Level 2 (core crashed) or Level 3 (TUN lost) when lower tier cannot help
    if (preferredStartTier === 'LEVEL_2_CORE_RESTART' && this.level1Attempts < this.config.maxOutboundResets) {
      this.level1Attempts = this.config.maxOutboundResets;
    } else if (preferredStartTier === 'LEVEL_3_TUN_REBUILD') {
      this.level1Attempts = this.config.maxOutboundResets;
      this.level2Attempts = this.config.maxCoreRestarts;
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

    if (this.recoveryInFlight) {
      return {
        scheduled: false,
        tier: this.currentTier,
        delayMs: -1,
        reason: 'Recovery already in flight; coalesced concurrent trigger.'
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
      outboundResetCalls: this.outboundResetCalls,
      coreRestartCalls: this.coreRestartCalls,
      tunRebuildCalls: this.tunRebuildCalls,
      terminalFailureCalls: this.terminalFailureCalls,
      offlinePausedCount: this.offlinePausedCount,
      duplicateErrorSkippedCount: this.duplicateErrorSkippedCount,
      currentTier: this.currentTier,
      lastFailureReason: this.lastFailureReason
    };
  }

  private scheduleNextTier(errorCode: string, reason: string, overrideDelayMs: number): GradedRecoveryOutcome {
    const nextTier: RecoveryTier = this.selectNextTier();
    if (nextTier === 'LEVEL_4_USER_ACTION_REQUIRED') {
      this.scheduler.cancel();
      this.currentTier = 'LEVEL_4_USER_ACTION_REQUIRED';
      this.lastFailureReason = `分级恢复配额耗尽 (${errorCode}: ${reason})，请检查节点配置或手动重连`;
      this.terminalFailureCalls += 1;
      this.handlers.onTerminalFailure(errorCode, this.lastFailureReason, this.activeGeneration);
      return {
        scheduled: false,
        tier: 'LEVEL_4_USER_ACTION_REQUIRED',
        delayMs: -1,
        reason: this.lastFailureReason
      };
    }

    const delayMs: number = overrideDelayMs >= 0 ? overrideDelayMs : this.computeBackoffMs(this.totalBackoffStep);
    this.totalBackoffStep += 1;
    this.currentTier = nextTier;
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
      !this.authorizationValid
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

    this.recoveryInFlight = true;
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
      this.pausedWaitingNetwork = false;
      this.pendingReason = '';
      this.pendingErrorCode = '';
      return;
    }

    // Current tier did not resolve the fault: escalate sequentially to the next bounded tier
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
