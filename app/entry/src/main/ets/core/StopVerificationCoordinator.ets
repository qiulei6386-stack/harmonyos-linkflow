import { Stage1ProbePhase, SystemVpnActiveCheck, VpnDestroyResult } from '../common/ProbeModels';
import type { ExtensionRuntimeSnapshot, UiVpnControlState, VpnProbeSnapshot } from '../common/ProbeModels';

export type StopVerifyOutcomeKind =
  | 'confirmed_stopped'
  | 'explicit_failure'
  | 'still_stopping'
  | 'timeout'
  | 'superseded';

export interface StopVerifyTickResult {
  outcome: StopVerifyOutcomeKind;
  stopGeneration: number;
  ctrlGeneration: number;
  requestId: string;
  attempt: number;
  errorCode: string;
  errorMessage: string;
  snapshot: VpnProbeSnapshot | null;
}

export interface StopVerifyHandlers {
  performSystemCheck: (stopGeneration: number, requestId: string) => Promise<VpnProbeSnapshot>;
  readExtensionSnapshot: () => ExtensionRuntimeSnapshot;
  readUiControlState: () => UiVpnControlState;
  getCurrentCtrlGeneration: () => number;
  onOutcome: (result: StopVerifyTickResult) => void;
  nowMs?: () => number;
  scheduleTimer?: (fn: () => void, delayMs: number) => number;
  clearTimer?: (id: number) => void;
}

const DEFAULT_RECHECK_BACKOFF_MS: Array<number> = [250, 500, 1000, 1500, 2000, 3000, 4000];
const DEFAULT_STOP_VERIFY_TIMEOUT_MS: number = 15000;

/**
 * Pure, bounded per-(requestId, stopGeneration, ctrlGeneration) stop verification coordinator.
 *
 * Solves Round 5 P0 stuck STOPPING/DISCONNECTING bug:
 * - When stopVpnExtensionAbility() resolves while HarmonyOS kernel BEARER_VPN teardown is still
 *   in-flight (first check returns VPN_STILL_ACTIVE) and VpnExtensionAbility exits before
 *   finalizeDestroy() writes back DESTROYED/SUCCEEDED, schedules bounded short backoff checks
 *   until OS confirms NO_VPN or an explicit failure/timeout occurs.
 * - Immediately cancels all timers on completion, explicit failure, timeout, rapid reconnect,
 *   or dispose() -> ZERO permanent background polling!
 * - Strictly preserves explicit VpnConnection.destroy() FAILED errors (never overwrites with IDLE).
 * - Strictly ignores stale callbacks if a newer session generation has started (rapid reconnect).
 */
export class StopVerificationCoordinator {
  private readonly backoffMs: Array<number>;
  private readonly maxDurationMs: number;
  private readonly nowFn: () => number;
  private readonly scheduleFn: (fn: () => void, delayMs: number) => number;
  private readonly clearFn: (id: number) => void;

  private active: boolean = false;
  private inFlight: boolean = false;
  private tokenSeq: number = 0;
  private activeToken: number = 0;
  private timerId: number = -1;
  private stopGeneration: number = 0;
  private ctrlGeneration: number = 0;
  private requestId: string = '';
  private clearDesire: boolean = true;
  private reason: string = '';
  private startedAtMs: number = 0;
  private attemptCount: number = 0;
  private handlers: StopVerifyHandlers | null = null;
  private disposed: boolean = false;

  public constructor(
    backoffMs: Array<number> = DEFAULT_RECHECK_BACKOFF_MS,
    maxDurationMs: number = DEFAULT_STOP_VERIFY_TIMEOUT_MS,
    nowFn?: () => number,
    scheduleFn?: (fn: () => void, delayMs: number) => number,
    clearFn?: (id: number) => void
  ) {
    this.backoffMs = backoffMs.length > 0 ? backoffMs.slice() : DEFAULT_RECHECK_BACKOFF_MS.slice();
    this.maxDurationMs = maxDurationMs > 0 ? maxDurationMs : DEFAULT_STOP_VERIFY_TIMEOUT_MS;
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

  public getPendingStopGeneration(): number {
    return this.active ? this.stopGeneration : 0;
  }

  public getPendingCtrlGeneration(): number {
    return this.active ? this.ctrlGeneration : 0;
  }

  public getPendingRequestId(): string {
    return this.active ? this.requestId : '';
  }

  public isPendingClearDesire(): boolean {
    return this.clearDesire;
  }

  public getPendingReason(): string {
    return this.reason;
  }

  public getAttemptCount(): number {
    return this.attemptCount;
  }

  public hasArmedTimer(): boolean {
    return this.timerId !== -1;
  }

  public beginVerification(
    stopGeneration: number,
    ctrlGeneration: number,
    requestId: string,
    clearDesire: boolean,
    reason: string,
    handlers: StopVerifyHandlers
  ): void {
    this.cancel();
    if (this.disposed) {
      return;
    }
    this.tokenSeq += 1;
    this.activeToken = this.tokenSeq;
    this.active = true;
    this.inFlight = false;
    this.stopGeneration = stopGeneration;
    this.ctrlGeneration = ctrlGeneration;
    this.requestId = requestId;
    this.clearDesire = clearDesire;
    this.reason = reason;
    this.startedAtMs = this.nowFn();
    this.attemptCount = 0;
    this.handlers = handlers;
    this.armNextTimer(this.activeToken);
  }

  /**
   * Triggers an immediate on-demand check (e.g., on foreground resume) without adding polling.
   * Respects in-flight serialization and generation/token guards.
   */
  public async triggerImmediateCheck(): Promise<StopVerifyTickResult | null> {
    if (!this.active || this.disposed || this.handlers === null) {
      return null;
    }
    this.clearArmedTimer();
    return await this.runSingleCheck(this.activeToken);
  }

  public cancel(): void {
    this.activeToken += 1;
    this.active = false;
    this.inFlight = false;
    this.clearArmedTimer();
    this.stopGeneration = 0;
    this.ctrlGeneration = 0;
    this.requestId = '';
    this.attemptCount = 0;
    this.handlers = null;
  }

  public dispose(): void {
    this.disposed = true;
    this.cancel();
  }

  /**
   * Pure decision classifier for a stop verification snapshot.
   */
  public static classifySnapshot(
    snap: VpnProbeSnapshot,
    uiControl: UiVpnControlState,
    extSnap: ExtensionRuntimeSnapshot,
    stopGeneration: number,
    requestId: string
  ): StopVerifyOutcomeKind {
    // Generation or request superseded by a newer START/STOP action
    if (
      uiControl.generation > stopGeneration ||
      (requestId.length > 0 && uiControl.requestId.length > 0 && uiControl.requestId !== requestId)
    ) {
      return 'superseded';
    }
    const extMatchesStop: boolean = extSnap.generation >= stopGeneration ||
      (requestId.length > 0 && extSnap.requestId === requestId);
    // Preserve explicit VpnConnection.destroy() failure unconditionally
    if (extMatchesStop && extSnap.destroyResult === VpnDestroyResult.FAILED) {
      return 'explicit_failure';
    }
    if (snap.phase === Stage1ProbePhase.ERROR) {
      return 'explicit_failure';
    }
    if (snap.phase === Stage1ProbePhase.IDLE) {
      return 'confirmed_stopped';
    }
    return 'still_stopping';
  }

  private armNextTimer(token: number): void {
    this.clearArmedTimer();
    if (!this.active || this.disposed || token !== this.activeToken) {
      return;
    }
    const idx: number = this.attemptCount < this.backoffMs.length
      ? this.attemptCount
      : this.backoffMs.length - 1;
    const delay: number = this.backoffMs[idx];
    this.timerId = this.scheduleFn(() => {
      this.timerId = -1;
      void this.runSingleCheck(token);
    }, delay);
  }

  private clearArmedTimer(): void {
    if (this.timerId !== -1) {
      this.clearFn(this.timerId);
      this.timerId = -1;
    }
  }

  private async runSingleCheck(token: number): Promise<StopVerifyTickResult | null> {
    if (!this.active || this.disposed || token !== this.activeToken || this.handlers === null) {
      return null;
    }
    if (this.inFlight) {
      return null;
    }
    const h: StopVerifyHandlers = this.handlers;
    const stopGen: number = this.stopGeneration;
    const ctrlGen: number = this.ctrlGeneration;
    const reqId: string = this.requestId;

    if (h.getCurrentCtrlGeneration() !== ctrlGen) {
      this.cancel();
      return {
        outcome: 'superseded',
        stopGeneration: stopGen,
        ctrlGeneration: ctrlGen,
        requestId: reqId,
        attempt: this.attemptCount,
        errorCode: '',
        errorMessage: '',
        snapshot: null
      };
    }

    this.inFlight = true;
    this.attemptCount += 1;
    const attemptNum: number = this.attemptCount;
    let snap: VpnProbeSnapshot | null = null;
    try {
      snap = await h.performSystemCheck(stopGen, reqId);
    } catch (_err) {
      snap = null;
    } finally {
      this.inFlight = false;
    }

    // Re-check token and generation AFTER async OS IPC so stale/superseded callbacks NEVER mutate new sessions!
    if (!this.active || this.disposed || token !== this.activeToken || h.getCurrentCtrlGeneration() !== ctrlGen) {
      return {
        outcome: 'superseded',
        stopGeneration: stopGen,
        ctrlGeneration: ctrlGen,
        requestId: reqId,
        attempt: attemptNum,
        errorCode: '',
        errorMessage: '',
        snapshot: snap
      };
    }

    const uiCtrl: UiVpnControlState = h.readUiControlState();
    const extSnap: ExtensionRuntimeSnapshot = h.readExtensionSnapshot();
    const kind: StopVerifyOutcomeKind = snap !== null
      ? StopVerificationCoordinator.classifySnapshot(snap, uiCtrl, extSnap, stopGen, reqId)
      : 'still_stopping';

    if (kind === 'superseded') {
      this.cancel();
      return {
        outcome: 'superseded',
        stopGeneration: stopGen,
        ctrlGeneration: ctrlGen,
        requestId: reqId,
        attempt: attemptNum,
        errorCode: '',
        errorMessage: '',
        snapshot: snap
      };
    }

    if (kind === 'confirmed_stopped') {
      this.cancel();
      const res: StopVerifyTickResult = {
        outcome: 'confirmed_stopped',
        stopGeneration: stopGen,
        ctrlGeneration: ctrlGen,
        requestId: reqId,
        attempt: attemptNum,
        errorCode: '',
        errorMessage: '',
        snapshot: snap
      };
      h.onOutcome(res);
      return res;
    }

    if (kind === 'explicit_failure') {
      this.cancel();
      const errCode: string = snap !== null && snap.coreErrorCode !== undefined && snap.coreErrorCode.length > 0
        ? snap.coreErrorCode
        : (snap !== null && snap.lastErrorCode !== 0 ? `VPN_${snap.lastErrorCode}` : 'ERR_VPN_DESTROY_FAILED');
      const errMsg: string = snap !== null && snap.lastErrorMessage.length > 0
        ? snap.lastErrorMessage
        : (extSnap.lastErrorMessage.length > 0 ? extSnap.lastErrorMessage : 'VPN 扩展销毁隧道失败，请检查系统 VPN 状态后重试。');
      const res: StopVerifyTickResult = {
        outcome: 'explicit_failure',
        stopGeneration: stopGen,
        ctrlGeneration: ctrlGen,
        requestId: reqId,
        attempt: attemptNum,
        errorCode: errCode,
        errorMessage: errMsg,
        snapshot: snap
      };
      h.onOutcome(res);
      return res;
    }

    const elapsedMs: number = this.nowFn() - this.startedAtMs;
    if (attemptNum >= this.backoffMs.length || elapsedMs >= this.maxDurationMs) {
      this.cancel();
      const res: StopVerifyTickResult = {
        outcome: 'timeout',
        stopGeneration: stopGen,
        ctrlGeneration: ctrlGen,
        requestId: reqId,
        attempt: attemptNum,
        errorCode: 'ERR_STOP_VERIFY_TIMEOUT',
        errorMessage: `断开复核超时（已复核 ${attemptNum} 次 / ${Math.round(elapsedMs / 1000)} 秒），系统仍报告 VPN 活跃或不可查；请点击重试断开或在系统设置确认 VPN 状态。`,
        snapshot: snap
      };
      h.onOutcome(res);
      return res;
    }

    this.armNextTimer(token);
    return {
      outcome: 'still_stopping',
      stopGeneration: stopGen,
      ctrlGeneration: ctrlGen,
      requestId: reqId,
      attempt: attemptNum,
      errorCode: '',
      errorMessage: '',
      snapshot: snap
    };
  }

  public static isSystemStopConfirmed(
    uiControl: UiVpnControlState,
    extSnap: ExtensionRuntimeSnapshot,
    osCheck: SystemVpnActiveCheck
  ): boolean {
    if (extSnap.destroyResult === VpnDestroyResult.FAILED) {
      return false;
    }
    return uiControl.stopConfirmedBySystem && osCheck === SystemVpnActiveCheck.NO_VPN;
  }
}
