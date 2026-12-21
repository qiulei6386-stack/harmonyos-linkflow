import { SystemVpnActiveCheck } from '../common/ProbeModels';

export type ReattachCheckOutcomeKind =
  | 'verified_connected'
  | 'confirmed_disconnected'
  | 'still_pending'
  | 'superseded';

export interface ReattachCheckTickResult {
  outcome: ReattachCheckOutcomeKind;
  osVpnCheck: SystemVpnActiveCheck;
  hasExtensionResponse: boolean;
  note: string;
}

export interface ReattachTimeoutResult {
  ctrlGeneration: number;
  extGeneration: number;
  requestId: string;
  attempt: number;
  elapsedMs: number;
  lastOsVpnCheck: SystemVpnActiveCheck;
  hasExtensionResponse: boolean;
}

export interface ReattachVerifyHandlers {
  performRecheck: (
    ctrlGeneration: number,
    extGeneration: number,
    requestId: string
  ) => Promise<ReattachCheckTickResult>;
  getCurrentCtrlGeneration: () => number;
  isUiVisible: () => boolean;
  onSettled: (result: ReattachCheckTickResult) => void;
  onTimeout: (result: ReattachTimeoutResult) => void;
}

interface VerificationRun {
  readonly runId: number;
  readonly ctrlGeneration: number;
  readonly extGeneration: number;
  readonly requestId: string;
  readonly startedAtMs: number;
  readonly handlers: ReattachVerifyHandlers;
  active: boolean;
  inFlight: boolean;
  releaseManualWait?: () => void;
  attemptCount: number;
  timerId: number;
  deadlineTimerId: number;
  lastOsVpnCheck: SystemVpnActiveCheck;
  lastHasExtensionResponse: boolean;
}

const DEFAULT_REATTACH_BACKOFF_MS: Array<number> = [1500, 3000, 5000];
const DEFAULT_REATTACH_TIMEOUT_MS: number = 12000;

/**
 * Pure, bounded per-(ctrlGeneration, extGeneration, requestId) reattach verification coordinator.
 *
 * Guarantees:
 * 1. Runs ONLY while foreground UI is visible and verification is still pending; NEVER polls in background/screen-off.
 * 2. Uses strictly bounded backoff retries (default [1500, 3000, 5000] ms, max 12s) so UI NEVER spins forever
 *    on "正在核对连接" when OS query stays UNAVAILABLE or when another VPN app is active without LinkFlow reply.
 * 3. Immediately cancels all timers on CONNECTED, DISCONNECTED, manual stop, background hide, rapid reconnect,
 *    or dispose().
 * 4. Isolates EVERY verification run's timers, in-flight flags, callbacks, and cleanup ownership in a dedicated
 *    per-generation `VerificationRun` record so a late Promise resolution or stale timeout from an older run
 *    can NEVER cancel, clear, or corrupt a newer verification's timers or state.
 */
export class ReattachVerificationCoordinator {
  private readonly backoffMs: Array<number>;
  private readonly maxDurationMs: number;
  private readonly nowFn: () => number;
  private readonly scheduleFn: (fn: () => void, delayMs: number) => number;
  private readonly clearFn: (id: number) => void;

  private disposed: boolean = false;
  private runSeq: number = 0;
  private currentRun: VerificationRun | null = null;

  public constructor(
    backoffMs: Array<number> = DEFAULT_REATTACH_BACKOFF_MS,
    maxDurationMs: number = DEFAULT_REATTACH_TIMEOUT_MS,
    nowFn?: () => number,
    scheduleFn?: (fn: () => void, delayMs: number) => number,
    clearFn?: (id: number) => void
  ) {
    this.backoffMs = backoffMs.length > 0 ? backoffMs.slice() : DEFAULT_REATTACH_BACKOFF_MS.slice();
    this.maxDurationMs = maxDurationMs > 0 ? maxDurationMs : DEFAULT_REATTACH_TIMEOUT_MS;
    this.nowFn = nowFn !== undefined ? nowFn : (): number => Date.now();
    this.scheduleFn = scheduleFn !== undefined
      ? scheduleFn
      : (fn: () => void, delayMs: number): number => setTimeout(fn, delayMs);
    this.clearFn = clearFn !== undefined
      ? clearFn
      : (id: number): void => { clearTimeout(id); };
  }

  public isPending(): boolean {
    return !this.disposed && this.currentRun !== null && this.currentRun.active;
  }

  public hasArmedTimer(): boolean {
    const run: VerificationRun | null = this.currentRun;
    if (this.disposed || run === null || !run.active) {
      return false;
    }
    return run.timerId !== -1 || run.deadlineTimerId !== -1;
  }

  public getAttemptCount(): number {
    const run: VerificationRun | null = this.currentRun;
    return run !== null && run.active ? run.attemptCount : 0;
  }

  public beginVerification(
    ctrlGeneration: number,
    extGeneration: number,
    requestId: string,
    handlers: ReattachVerifyHandlers
  ): void {
    this.cancel();
    if (this.disposed || !handlers.isUiVisible()) {
      return;
    }
    this.runSeq += 1;
    const run: VerificationRun = {
      runId: this.runSeq,
      ctrlGeneration: ctrlGeneration,
      extGeneration: extGeneration,
      requestId: requestId,
      startedAtMs: this.nowFn(),
      handlers: handlers,
      active: true,
      inFlight: false,
      attemptCount: 0,
      timerId: -1,
      deadlineTimerId: -1,
      lastOsVpnCheck: SystemVpnActiveCheck.UNAVAILABLE,
      lastHasExtensionResponse: false
    };
    this.currentRun = run;
    this.armNextTimer(run);
  }

  public async triggerImmediateRecheck(): Promise<ReattachCheckTickResult | null> {
    const run: VerificationRun | null = this.currentRun;
    if (run === null || !this.isCurrentActiveRun(run)) {
      return null;
    }
    if (!run.handlers.isUiVisible()) {
      this.stopRun(run);
      return null;
    }
    if (run.inFlight) {
      return null;
    }
    this.clearRunTimer(run);
    // A platform query can outlive its deadline. Release the caller also on cancel or pause.
    return new Promise<ReattachCheckTickResult | null>((resolve, reject) => {
      run.releaseManualWait = (): void => { resolve(null); };
      this.runSingleTick(run).then((tick: ReattachCheckTickResult | null): void => {
        resolve(tick);
      }, reject);
    });
  }

  /**
   * Stops all scheduled recheck timers immediately when UI goes to background or screen turns off.
   * Zero background polling!
   */
  public pauseForBackground(): void {
    this.cancel();
  }

  public cancel(): void {
    const run: VerificationRun | null = this.currentRun;
    if (run !== null) {
      this.stopRun(run);
    }
    this.currentRun = null;
  }

  public dispose(): void {
    this.disposed = true;
    this.cancel();
  }

  private isCurrentActiveRun(run: VerificationRun): boolean {
    return !this.disposed && run.active && this.currentRun === run;
  }

  private stopRun(run: VerificationRun): void {
    run.active = false;
    if (run.releaseManualWait !== undefined) {
      run.releaseManualWait();
      run.releaseManualWait = undefined;
    }
    run.inFlight = false;
    this.clearRunTimer(run);
    this.clearRunDeadlineTimer(run);
    if (this.currentRun === run) {
      this.currentRun = null;
    }
  }

  private clearRunTimer(run: VerificationRun): void {
    if (run.timerId !== -1) {
      const id: number = run.timerId;
      run.timerId = -1;
      this.clearFn(id);
    }
  }

  private clearRunDeadlineTimer(run: VerificationRun): void {
    if (run.deadlineTimerId !== -1) {
      const id: number = run.deadlineTimerId;
      run.deadlineTimerId = -1;
      this.clearFn(id);
    }
  }

  private armNextTimer(run: VerificationRun): void {
    this.clearRunTimer(run);
    if (!this.isCurrentActiveRun(run)) {
      return;
    }
    if (!run.handlers.isUiVisible()) {
      this.stopRun(run);
      return;
    }
    const idx: number = run.attemptCount < this.backoffMs.length
      ? run.attemptCount
      : this.backoffMs.length - 1;
    const delay: number = this.backoffMs[idx];
    let scheduledId: number = -1;
    scheduledId = this.scheduleFn(() => {
      if (run.timerId === scheduledId) {
        run.timerId = -1;
      }
      if (!this.isCurrentActiveRun(run)) {
        return;
      }
      void this.runSingleTick(run);
    }, delay);
    if (this.isCurrentActiveRun(run)) {
      run.timerId = scheduledId;
    } else if (scheduledId !== -1) {
      this.clearFn(scheduledId);
    }
  }

  private armDeadlineTimer(run: VerificationRun, remainingMs: number): void {
    this.clearRunDeadlineTimer(run);
    if (!this.isCurrentActiveRun(run)) {
      return;
    }
    const boundedMs: number = remainingMs > 0 ? remainingMs : 1;
    let scheduledDeadlineId: number = -1;
    scheduledDeadlineId = this.scheduleFn(() => {
      if (run.deadlineTimerId === scheduledDeadlineId) {
        run.deadlineTimerId = -1;
      }
      if (!this.isCurrentActiveRun(run)) {
        return;
      }
      const elapsedMs: number = this.nowFn() - run.startedAtMs;
      if (!run.handlers.isUiVisible() || run.handlers.getCurrentCtrlGeneration() !== run.ctrlGeneration) {
        this.stopRun(run);
        return;
      }
      const timeoutPayload: ReattachTimeoutResult = {
        ctrlGeneration: run.ctrlGeneration,
        extGeneration: run.extGeneration,
        requestId: run.requestId,
        attempt: run.attemptCount,
        elapsedMs: elapsedMs,
        lastOsVpnCheck: run.lastOsVpnCheck,
        hasExtensionResponse: run.lastHasExtensionResponse
      };
      this.stopRun(run);
      run.handlers.onTimeout(timeoutPayload);
    }, boundedMs);
    if (this.isCurrentActiveRun(run)) {
      run.deadlineTimerId = scheduledDeadlineId;
    } else if (scheduledDeadlineId !== -1) {
      this.clearFn(scheduledDeadlineId);
    }
  }

  private async runSingleTick(run: VerificationRun): Promise<ReattachCheckTickResult | null> {
    if (!this.isCurrentActiveRun(run) || run.inFlight) {
      return null;
    }

    if (!run.handlers.isUiVisible()) {
      this.stopRun(run);
      return null;
    }
    if (run.handlers.getCurrentCtrlGeneration() !== run.ctrlGeneration) {
      this.stopRun(run);
      return {
        outcome: 'superseded',
        osVpnCheck: run.lastOsVpnCheck,
        hasExtensionResponse: run.lastHasExtensionResponse,
        note: ''
      };
    }

    run.inFlight = true;
    run.attemptCount += 1;
    const attemptNum: number = run.attemptCount;
    const remainingMs: number = this.maxDurationMs - (this.nowFn() - run.startedAtMs);
    this.armDeadlineTimer(run, remainingMs > 0 ? remainingMs : 1);

    let tick: ReattachCheckTickResult | null = null;
    try {
      tick = await run.handlers.performRecheck(run.ctrlGeneration, run.extGeneration, run.requestId);
    } catch (_err) {
      tick = {
        outcome: 'still_pending',
        osVpnCheck: SystemVpnActiveCheck.UNAVAILABLE,
        hasExtensionResponse: false,
        note: ''
      };
    } finally {
      // Strictly scoped to THIS run only: a late settlement from an older cancelled/paused run
      // NEVER touches any newer run's deadlineTimerId, timerId, or inFlight state!
      this.clearRunDeadlineTimer(run);
      run.inFlight = false;
      run.releaseManualWait = undefined;
    }

    // Re-check ownership, visibility, and session generation AFTER async await
    if (!this.isCurrentActiveRun(run)) {
      return {
        outcome: 'superseded',
        osVpnCheck: tick !== null ? tick.osVpnCheck : run.lastOsVpnCheck,
        hasExtensionResponse: tick !== null ? tick.hasExtensionResponse : run.lastHasExtensionResponse,
        note: ''
      };
    }
    if (run.handlers.getCurrentCtrlGeneration() !== run.ctrlGeneration) {
      this.stopRun(run);
      return {
        outcome: 'superseded',
        osVpnCheck: tick !== null ? tick.osVpnCheck : run.lastOsVpnCheck,
        hasExtensionResponse: tick !== null ? tick.hasExtensionResponse : run.lastHasExtensionResponse,
        note: ''
      };
    }

    const fallbackTick: ReattachCheckTickResult = {
      outcome: 'still_pending',
      osVpnCheck: SystemVpnActiveCheck.UNAVAILABLE,
      hasExtensionResponse: false,
      note: ''
    };
    const res: ReattachCheckTickResult = tick !== null ? tick : fallbackTick;
    run.lastOsVpnCheck = res.osVpnCheck;
    run.lastHasExtensionResponse = res.hasExtensionResponse;

    if (res.outcome === 'superseded') {
      this.stopRun(run);
      return res;
    }
    if (res.outcome === 'verified_connected' || res.outcome === 'confirmed_disconnected') {
      this.stopRun(run);
      run.handlers.onSettled(res);
      return res;
    }

    if (!run.handlers.isUiVisible()) {
      this.stopRun(run);
      return res;
    }

    const elapsedMs: number = this.nowFn() - run.startedAtMs;
    if (attemptNum >= this.backoffMs.length || elapsedMs >= this.maxDurationMs) {
      const timeoutPayload: ReattachTimeoutResult = {
        ctrlGeneration: run.ctrlGeneration,
        extGeneration: run.extGeneration,
        requestId: run.requestId,
        attempt: attemptNum,
        elapsedMs: elapsedMs,
        lastOsVpnCheck: res.osVpnCheck,
        hasExtensionResponse: res.hasExtensionResponse
      };
      this.stopRun(run);
      run.handlers.onTimeout(timeoutPayload);
      return res;
    }

    this.armNextTimer(run);
    return res;
  }
}
