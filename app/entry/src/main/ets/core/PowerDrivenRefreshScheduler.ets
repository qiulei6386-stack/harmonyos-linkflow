import { ConnectionState } from '../common/ProbeModels';

export type RefreshTimerMode = 'STOPPED' | 'BOUNDED_VERIFICATION' | 'ROUTINE_TELEMETRY';

export interface ForegroundRefreshScheduleInput {
  uiVisible: boolean;
  isScreenActive: boolean;
  isLiveTelemetryScreen: boolean;
  connectionState: ConnectionState;
  isVerifyingConnection: boolean;
  isBusy: boolean;
  isStoppingBusy: boolean;
  policyUiRefreshIntervalMs: number;
}

export interface ForegroundRefreshPlan {
  shouldRun: boolean;
  mode: RefreshTimerMode;
  intervalMs: number;
}

export interface RefreshSchedulerStats {
  activeMode: RefreshTimerMode;
  activeIntervalMs: number;
  isRunning: boolean;
  tickCount: number;
  rearmCount: number;
  stopCount: number;
  oneShotCount: number;
}

export type SetIntervalFn = (cb: () => void, ms: number) => number;
export type ClearIntervalFn = (id: number) => void;

const BOUNDED_VERIFICATION_INTERVAL_MS: number = 1500;
const MIN_ROUTINE_INTERVAL_MS: number = 1500;

/**
 * Pure, testable foreground UI refresh scheduler driven directly by PowerPolicyEngine intervals.
 *
 * Guarantees:
 * - Strictly separates one-shot user actions, bounded verification/transition checks (1500ms),
 *   and routine telemetry polling driven by `PowerPolicyDecision.uiRefreshIntervalMs`
 *   (3000ms normal foreground, >= 5000ms low-power / thermal / offline foreground).
 * - Immediately stops (0 ticks) on static tabs, backgrounding, screen-off, or disconnected state.
 * - Guarantees at most ONE active interval handle (zero duplicate timer registrations) and
 *   only re-arms when the effective interval actually changes.
 */
export class PowerDrivenRefreshScheduler {
  private readonly setIntervalFn: SetIntervalFn;
  private readonly clearIntervalFn: ClearIntervalFn;
  private timerId: number = -1;
  private activeMode: RefreshTimerMode = 'STOPPED';
  private activeIntervalMs: number = 0;
  private tickCount: number = 0;
  private rearmCount: number = 0;
  private stopCount: number = 0;
  private oneShotCount: number = 0;

  public constructor(setIntervalFn?: SetIntervalFn, clearIntervalFn?: ClearIntervalFn) {
    this.setIntervalFn = setIntervalFn !== undefined
      ? setIntervalFn
      : (cb: () => void, ms: number): number => setInterval(cb, ms);
    this.clearIntervalFn = clearIntervalFn !== undefined
      ? clearIntervalFn
      : (id: number): void => {
        clearInterval(id);
      };
  }

  public static computePlan(input: ForegroundRefreshScheduleInput): ForegroundRefreshPlan {
    if (!input.uiVisible || !input.isScreenActive) {
      return { shouldRun: false, mode: 'STOPPED', intervalMs: 0 };
    }
    if (input.isVerifyingConnection || input.isBusy || input.isStoppingBusy) {
      return {
        shouldRun: true,
        mode: 'BOUNDED_VERIFICATION',
        intervalMs: BOUNDED_VERIFICATION_INTERVAL_MS
      };
    }
    const sessionActive: boolean =
      input.connectionState === ConnectionState.CONNECTED ||
      input.connectionState === ConnectionState.CONNECTING ||
      input.connectionState === ConnectionState.RETRYING ||
      input.connectionState === ConnectionState.DISCONNECTING;
    if (!sessionActive || !input.isLiveTelemetryScreen) {
      return { shouldRun: false, mode: 'STOPPED', intervalMs: 0 };
    }
    if (input.policyUiRefreshIntervalMs <= 0) {
      return { shouldRun: false, mode: 'STOPPED', intervalMs: 0 };
    }
    const safeInterval: number = input.policyUiRefreshIntervalMs < MIN_ROUTINE_INTERVAL_MS
      ? MIN_ROUTINE_INTERVAL_MS
      : Math.round(input.policyUiRefreshIntervalMs);
    return {
      shouldRun: true,
      mode: 'ROUTINE_TELEMETRY',
      intervalMs: safeInterval
    };
  }

  public reconcile(input: ForegroundRefreshScheduleInput, onTick: () => void): ForegroundRefreshPlan {
    const plan: ForegroundRefreshPlan = PowerDrivenRefreshScheduler.computePlan(input);
    if (!plan.shouldRun || plan.intervalMs <= 0) {
      this.stop();
      return plan;
    }
    if (this.timerId >= 0 && this.activeIntervalMs === plan.intervalMs && this.activeMode === plan.mode) {
      return plan;
    }
    this.stopInternal(false);
    this.activeMode = plan.mode;
    this.activeIntervalMs = plan.intervalMs;
    this.rearmCount += 1;
    const generation: number = this.rearmCount;
    this.timerId = this.setIntervalFn(() => {
      // A tick may already be queued on hide. The OS may also reuse its timer id on resume.
      if (this.timerId < 0 || generation !== this.rearmCount) {
        return;
      }
      this.tickCount += 1;
      onTick();
    }, plan.intervalMs);
    return plan;
  }

  public triggerOneShot(onAction: () => void): void {
    this.oneShotCount += 1;
    onAction();
  }

  public stop(): void {
    this.stopInternal(true);
  }

  public getStats(): RefreshSchedulerStats {
    return {
      activeMode: this.activeMode,
      activeIntervalMs: this.activeIntervalMs,
      isRunning: this.timerId >= 0,
      tickCount: this.tickCount,
      rearmCount: this.rearmCount,
      stopCount: this.stopCount,
      oneShotCount: this.oneShotCount
    };
  }

  private stopInternal(countStop: boolean): void {
    if (this.timerId >= 0) {
      this.clearIntervalFn(this.timerId);
      this.timerId = -1;
      if (countStop) {
        this.stopCount += 1;
      }
    }
    this.activeMode = 'STOPPED';
    this.activeIntervalMs = 0;
  }
}
