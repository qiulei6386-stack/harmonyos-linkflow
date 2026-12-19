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
 * 4. Re-validates activeToken and ctrlGeneration after every async await so stale callbacks NEVER mutate newer sessions.
 */
export class ReattachVerificationCoordinator {
  private readonly backoffMs: Array<number>;
  private readonly maxDurationMs: number;
  private readonly nowFn: () => number;
  private readonly scheduleFn: (fn: () => void, delayMs: number) => number;
  private readonly clearFn: (id: number) => void;

  private active: boolean = false;
  private inFlight: boolean = false;
  private disposed: boolean = false;
  private tokenSeq: number = 0;
  private activeToken: number = 0;
  private timerId: number = -1;
  private ctrlGeneration: number = 0;
  private extGeneration: number = 0;
  private requestId: string = '';
  private startedAtMs: number = 0;
  private attemptCount: number = 0;
  private lastOsVpnCheck: SystemVpnActiveCheck = SystemVpnActiveCheck.UNAVAILABLE;
  private lastHasExtensionResponse: boolean = false;
  private handlers: ReattachVerifyHandlers | null = null;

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
    return this.active && !this.disposed;
  }

  public hasArmedTimer(): boolean {
    return this.timerId !== -1;
  }

  public getAttemptCount(): number {
    return this.attemptCount;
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
    this.tokenSeq += 1;
    this.activeToken = this.tokenSeq;
    this.active = true;
    this.inFlight = false;
    this.ctrlGeneration = ctrlGeneration;
    this.extGeneration = extGeneration;
    this.requestId = requestId;
    this.startedAtMs = this.nowFn();
    this.attemptCount = 0;
    this.lastOsVpnCheck = SystemVpnActiveCheck.UNAVAILABLE;
    this.lastHasExtensionResponse = false;
    this.handlers = handlers;
    this.armNextTimer(this.activeToken);
  }

  public async triggerImmediateRecheck(): Promise<ReattachCheckTickResult | null> {
    if (!this.active || this.disposed || this.handlers === null) {
      return null;
    }
    if (!this.handlers.isUiVisible()) {
      this.pauseForBackground();
      return null;
    }
    this.clearArmedTimer();
    return await this.runSingleTick(this.activeToken);
  }

  /**
   * Stops all scheduled recheck timers immediately when UI goes to background or screen turns off.
   * Zero background polling!
   */
  public pauseForBackground(): void {
    this.cancel();
  }

  public cancel(): void {
    this.activeToken += 1;
    this.active = false;
    this.inFlight = false;
    this.clearArmedTimer();
    this.ctrlGeneration = 0;
    this.extGeneration = 0;
    this.requestId = '';
    this.attemptCount = 0;
    this.handlers = null;
  }

  public dispose(): void {
    this.disposed = true;
    this.cancel();
  }

  private armNextTimer(token: number): void {
    this.clearArmedTimer();
    if (!this.active || this.disposed || token !== this.activeToken) {
      return;
    }
    if (this.handlers === null || !this.handlers.isUiVisible()) {
      this.cancel();
      return;
    }
    const idx: number = this.attemptCount < this.backoffMs.length
      ? this.attemptCount
      : this.backoffMs.length - 1;
    const delay: number = this.backoffMs[idx];
    this.timerId = this.scheduleFn(() => {
      this.timerId = -1;
      void this.runSingleTick(token);
    }, delay);
  }

  private clearArmedTimer(): void {
    if (this.timerId !== -1) {
      this.clearFn(this.timerId);
      this.timerId = -1;
    }
  }

  private async runSingleTick(token: number): Promise<ReattachCheckTickResult | null> {
    if (!this.active || this.disposed || token !== this.activeToken || this.handlers === null) {
      return null;
    }
    if (this.inFlight) {
      return null;
    }
    const h: ReattachVerifyHandlers = this.handlers;
    const ctrlGen: number = this.ctrlGeneration;
    const extGen: number = this.extGeneration;
    const reqId: string = this.requestId;

    if (!h.isUiVisible()) {
      this.cancel();
      return null;
    }
    if (h.getCurrentCtrlGeneration() !== ctrlGen) {
      this.cancel();
      return {
        outcome: 'superseded',
        osVpnCheck: this.lastOsVpnCheck,
        hasExtensionResponse: this.lastHasExtensionResponse,
        note: ''
      };
    }

    this.inFlight = true;
    this.attemptCount += 1;
    const attemptNum: number = this.attemptCount;
    let tick: ReattachCheckTickResult | null = null;
    try {
      tick = await h.performRecheck(ctrlGen, extGen, reqId);
    } catch (_err) {
      tick = {
        outcome: 'still_pending',
        osVpnCheck: SystemVpnActiveCheck.UNAVAILABLE,
        hasExtensionResponse: false,
        note: ''
      };
    } finally {
      this.inFlight = false;
    }

    // Re-check token, visibility, and session generation AFTER async await
    if (!this.active || this.disposed || token !== this.activeToken || h.getCurrentCtrlGeneration() !== ctrlGen) {
      return {
        outcome: 'superseded',
        osVpnCheck: tick !== null ? tick.osVpnCheck : this.lastOsVpnCheck,
        hasExtensionResponse: tick !== null ? tick.hasExtensionResponse : this.lastHasExtensionResponse,
        note: ''
      };
    }

    const res: ReattachCheckTickResult = tick !== null
      ? tick
      : {
          outcome: 'still_pending',
          osVpnCheck: SystemVpnActiveCheck.UNAVAILABLE,
          hasExtensionResponse: false,
          note: ''
        };
    this.lastOsVpnCheck = res.osVpnCheck;
    this.lastHasExtensionResponse = res.hasExtensionResponse;

    if (res.outcome === 'superseded') {
      this.cancel();
      return res;
    }
    if (res.outcome === 'verified_connected' || res.outcome === 'confirmed_disconnected') {
      this.cancel();
      h.onSettled(res);
      return res;
    }

    if (!h.isUiVisible()) {
      this.cancel();
      return res;
    }

    const elapsedMs: number = this.nowFn() - this.startedAtMs;
    if (attemptNum >= this.backoffMs.length || elapsedMs >= this.maxDurationMs) {
      this.cancel();
      h.onTimeout({
        ctrlGeneration: ctrlGen,
        extGeneration: extGen,
        requestId: reqId,
        attempt: attemptNum,
        elapsedMs: elapsedMs,
        lastOsVpnCheck: res.osVpnCheck,
        hasExtensionResponse: res.hasExtensionResponse
      });
      return res;
    }

    this.armNextTimer(token);
    return res;
  }
}
