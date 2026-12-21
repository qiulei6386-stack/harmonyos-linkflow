export type ScheduleTimerFn = (callback: () => void, delayMs: number) => number;
export type CancelTimerFn = (timerId: number) => void;

export class RetryScheduler {
  private readonly scheduleFn: ScheduleTimerFn;
  private readonly cancelFn: CancelTimerFn;
  private pendingTimerId: number = -1;
  private activeTimerToken: number = 0;
  private activeGeneration: number = 0;
  private disposed: boolean = false;
  private processedStamps: Set<string> = new Set<string>();
  private scheduledCount: number = 0;
  private executedCount: number = 0;

  public constructor(
    scheduleFn?: ScheduleTimerFn,
    cancelFn?: CancelTimerFn
  ) {
    this.scheduleFn = scheduleFn !== undefined
      ? scheduleFn
      : (cb: () => void, ms: number): number => setTimeout(cb, ms);
    this.cancelFn = cancelFn !== undefined
      ? cancelFn
      : (id: number): void => {
        clearTimeout(id);
      };
  }

  public resetForGeneration(generation: number): void {
    this.cancel();
    this.activeGeneration = generation;
    this.processedStamps.clear();
  }

  public clearProcessedErrors(): void {
    this.processedStamps.clear();
  }

  /**
   * Idempotency guard: prevents repeated snapshot polling from re-consuming retry quota
   * on the same error/reclaim snapshot.
   */
  public markErrorProcessed(errorStamp: string): boolean {
    if (errorStamp.length === 0) {
      return false;
    }
    if (this.processedStamps.has(errorStamp)) {
      return false;
    }
    this.processedStamps.add(errorStamp);
    if (this.processedStamps.size > 64) {
      this.processedStamps.clear();
      this.processedStamps.add(errorStamp);
    }
    return true;
  }

  public schedule(generation: number, delayMs: number, onFire: () => void): boolean {
    // A rejected request does not own the current generation's pending retry.
    if (this.disposed || !Number.isFinite(delayMs) || delayMs < 0 || generation !== this.activeGeneration) {
      return false;
    }
    this.cancel();
    this.scheduledCount += 1;
    const expectedToken: number = this.activeTimerToken;
    const expectedGen: number = generation;

    this.pendingTimerId = this.scheduleFn(() => {
      // Ownership first: a callback that is no longer the current timer (cancelled too late, replaced,
      // or from an older generation) returns without touching the current timer's handle, so a later
      // stop or revoke can still cancel that timer instead of being woken by it once for nothing.
      if (this.disposed || expectedToken !== this.activeTimerToken || expectedGen !== this.activeGeneration) {
        return;
      }
      this.activeTimerToken += 1;
      this.pendingTimerId = -1;
      this.executedCount += 1;
      onFire();
    }, delayMs);
    return true;
  }

  public cancel(): void {
    this.activeTimerToken += 1;
    if (this.pendingTimerId !== -1) {
      this.cancelFn(this.pendingTimerId);
      this.pendingTimerId = -1;
    }
  }

  public dispose(): void {
    this.disposed = true;
    this.cancel();
  }

  public hasPending(): boolean {
    return this.pendingTimerId !== -1;
  }

  public getScheduledCount(): number {
    return this.scheduledCount;
  }

  public getExecutedCount(): number {
    return this.executedCount;
  }
}
