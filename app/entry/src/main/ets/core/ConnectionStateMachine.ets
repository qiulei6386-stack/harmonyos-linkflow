import { ConnectionState, StateTransitionGuard } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';

export interface StateTransitionRecord {
  timestampMs: number;
  generation: number;
  fromState: ConnectionState;
  toState: ConnectionState;
  reason: string;
  errorCode: string;
}

export interface ConnectionStateSnapshot {
  state: ConnectionState;
  generation: number;
  sessionId: string;
  tunFd: number;
  coreRunning: boolean;
  dataPlaneVerified: boolean;
  reason: string;
  errorCode: string;
  errorMessage: string;
  updatedAtMs: number;
  connectedSinceMs: number;
  history: Array<StateTransitionRecord>;
}

const MAX_HISTORY_ENTRIES: number = 50;

export class ConnectionStateMachine {
  private state: ConnectionState = ConnectionState.DISCONNECTED;
  private activeGeneration: number = 0;
  private sessionId: string = '';
  private tunFd: number = -1;
  private coreRunning: boolean = false;
  private dataPlaneVerified: boolean = false;
  private reason: string = 'Initial disconnected state';
  private errorCode: string = '';
  private errorMessage: string = '';
  private updatedAtMs: number = 0;
  private connectedSinceMs: number = 0;
  private history: Array<StateTransitionRecord> = [];

  public getActiveGeneration(): number {
    return this.activeGeneration;
  }

  public getState(): ConnectionState {
    return this.state;
  }

  public beginConnecting(sessionId: string, reason: string, nowMs: number): number {
    const nextGen: number = this.activeGeneration + 1;
    const prev: ConnectionState = this.state;

    // If disconnecting or currently active, transition cleanly through DISCONNECTED semantics before next CONNECTING.
    this.activeGeneration = nextGen;
    this.sessionId = sessionId;
    this.tunFd = -1;
    this.coreRunning = false;
    this.dataPlaneVerified = false;
    this.connectedSinceMs = 0;
    this.errorCode = '';
    this.errorMessage = '';

    this.applyTransition(nextGen, prev, ConnectionState.CONNECTING, reason, '', nowMs, true);
    return nextGen;
  }

  public attachTunDescriptor(generation: number, tunFd: number, nowMs: number): boolean {
    if (generation !== this.activeGeneration || tunFd < 0) {
      return false;
    }
    this.tunFd = tunFd;
    this.updatedAtMs = nowMs;
    this.reason = `System TUN interface created (fd=${tunFd}); waiting for core readiness.`;
    return true;
  }

  /**
   * Transitions to CONNECTED ONLY when real TUN fd >= 0, sing-box core reports running=true,
   * and data-plane initialization is genuinely verified. Never fakes CONNECTED.
   */
  public confirmConnected(
    generation: number,
    tunFd: number,
    coreRunning: boolean,
    dataPlaneVerified: boolean,
    reason: string,
    nowMs: number
  ): boolean {
    if (generation !== this.activeGeneration) {
      return false;
    }
    if (tunFd < 0 || !coreRunning || !dataPlaneVerified) {
      this.enterFailed(
        generation,
        'ERR_CORE_READINESS_UNVERIFIED',
        `Refused CONNECTED: tunFd=${tunFd}, coreRunning=${coreRunning}, verified=${dataPlaneVerified}`,
        nowMs
      );
      return false;
    }
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.CONNECTED)) {
      return false;
    }
    this.tunFd = tunFd;
    this.coreRunning = true;
    this.dataPlaneVerified = true;
    this.connectedSinceMs = nowMs;
    this.errorCode = '';
    this.errorMessage = '';
    this.applyTransition(generation, this.state, ConnectionState.CONNECTED, reason, '', nowMs, false);
    return true;
  }

  /**
   * Completes startup for local Dry-Run diagnostic mode without ever claiming CONNECTED.
   * Transitions CONNECTING -> DISCONNECTED while retaining active tunFd & coreRunning=true
   * so the startup watchdog stops cleanly without killing a healthy Dry-Run core.
   */
  public confirmDryRunCoreReady(
    generation: number,
    tunFd: number,
    coreRunning: boolean,
    reason: string,
    nowMs: number
  ): boolean {
    if (generation !== this.activeGeneration || tunFd < 0 || !coreRunning) {
      return false;
    }
    if (this.state === ConnectionState.DISCONNECTED && this.coreRunning && this.tunFd === tunFd) {
      return true;
    }
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.DISCONNECTED)) {
      return false;
    }
    this.tunFd = tunFd;
    this.coreRunning = true;
    this.dataPlaneVerified = false;
    this.connectedSinceMs = 0;
    this.errorCode = '';
    this.errorMessage = '';
    this.applyTransition(generation, this.state, ConnectionState.DISCONNECTED, reason, '', nowMs, false);
    return true;
  }

  public beginDisconnecting(generation: number, reason: string, nowMs: number): boolean {
    if (generation !== this.activeGeneration) {
      return false;
    }
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.DISCONNECTING)) {
      return false;
    }
    this.applyTransition(generation, this.state, ConnectionState.DISCONNECTING, reason, '', nowMs, false);
    return true;
  }

  public completeDisconnected(generation: number, reason: string, nowMs: number): boolean {
    if (generation < this.activeGeneration) {
      return false;
    }
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.DISCONNECTED)) {
      return false;
    }
    this.tunFd = -1;
    this.coreRunning = false;
    this.dataPlaneVerified = false;
    this.connectedSinceMs = 0;
    this.errorCode = '';
    this.errorMessage = '';
    this.applyTransition(generation, this.state, ConnectionState.DISCONNECTED, reason, '', nowMs, false);
    return true;
  }

  public enterRetrying(
    generation: number,
    reason: string,
    errorCode: string,
    errorMessage: string,
    nowMs: number
  ): boolean {
    if (generation !== this.activeGeneration) {
      return false;
    }
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.RETRYING)) {
      return false;
    }
    this.tunFd = -1;
    this.coreRunning = false;
    this.dataPlaneVerified = false;
    this.connectedSinceMs = 0;
    this.errorCode = errorCode;
    this.errorMessage = Sanitizer.redactText(errorMessage);
    this.applyTransition(generation, this.state, ConnectionState.RETRYING, reason, errorCode, nowMs, false);
    return true;
  }

  public enterFailed(
    generation: number,
    errorCode: string,
    errorMessage: string,
    nowMs: number
  ): boolean {
    if (generation !== this.activeGeneration) {
      return false;
    }
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.FAILED)) {
      return false;
    }
    const cleanMsg: string = Sanitizer.redactText(errorMessage);
    this.tunFd = -1;
    this.coreRunning = false;
    this.dataPlaneVerified = false;
    this.connectedSinceMs = 0;
    this.errorCode = errorCode;
    this.errorMessage = cleanMsg;
    this.applyTransition(generation, this.state, ConnectionState.FAILED, cleanMsg, errorCode, nowMs, false);
    return true;
  }

  public enterActionRequired(
    generation: number,
    errorCode: string,
    errorMessage: string,
    nowMs: number
  ): boolean {
    if (generation < this.activeGeneration) {
      return false;
    }
    const targetGen: number = generation > this.activeGeneration ? generation : this.activeGeneration;
    if (!StateTransitionGuard.canTransition(this.state, ConnectionState.ACTION_REQUIRED)) {
      return false;
    }
    this.activeGeneration = targetGen;
    const cleanMsg: string = Sanitizer.redactText(errorMessage);
    this.tunFd = -1;
    this.coreRunning = false;
    this.dataPlaneVerified = false;
    this.connectedSinceMs = 0;
    this.errorCode = errorCode;
    this.errorMessage = cleanMsg;
    this.applyTransition(targetGen, this.state, ConnectionState.ACTION_REQUIRED, cleanMsg, errorCode, nowMs, false);
    return true;
  }

  public getSnapshot(): ConnectionStateSnapshot {
    const historyCopy: Array<StateTransitionRecord> = [];
    for (let i = 0; i < this.history.length; i++) {
      historyCopy.push({
        timestampMs: this.history[i].timestampMs,
        generation: this.history[i].generation,
        fromState: this.history[i].fromState,
        toState: this.history[i].toState,
        reason: this.history[i].reason,
        errorCode: this.history[i].errorCode
      });
    }
    return {
      state: this.state,
      generation: this.activeGeneration,
      sessionId: this.sessionId,
      tunFd: this.tunFd,
      coreRunning: this.coreRunning,
      dataPlaneVerified: this.dataPlaneVerified,
      reason: this.reason,
      errorCode: this.errorCode,
      errorMessage: this.errorMessage,
      updatedAtMs: this.updatedAtMs,
      connectedSinceMs: this.connectedSinceMs,
      history: historyCopy
    };
  }

  private applyTransition(
    generation: number,
    fromState: ConnectionState,
    toState: ConnectionState,
    reason: string,
    errorCode: string,
    nowMs: number,
    forceNewSession: boolean
  ): void {
    if (!forceNewSession && !StateTransitionGuard.canTransition(fromState, toState)) {
      return;
    }
    const cleanReason: string = Sanitizer.redactText(reason);
    this.state = toState;
    this.reason = cleanReason;
    this.updatedAtMs = nowMs;
    this.history.push({
      timestampMs: nowMs,
      generation: generation,
      fromState: fromState,
      toState: toState,
      reason: cleanReason,
      errorCode: errorCode
    });
    if (this.history.length > MAX_HISTORY_ENTRIES) {
      this.history.shift();
    }
  }
}
