import { ConnectionState } from '../common/ProbeModels';
import { HomeConnectionUiPolicy } from './HomeConnectionUiPolicy';
import type { LostVpnSession, VpnLossRecord } from './VpnLossTracker';

/** What became of the last VPN that the system ended because memory ran short. Fixed words, for the diagnostics report. */
export type SystemEndReconnectResult = 'none' | 'started' | 'connected' | 'failed' | 'superseded' | 'switched_off' | 'gave_up' |
  'other_vpn' | 'unclear' | 'range_changed' | 'not_ready' | 'too_often';

/** Numbers and fixed words only. */
export interface SystemEndReconnectReport {
  started: number;
  connected: number;
  lastEndedAtMs: number;
  lastStartedAtMs: number;
  lastConnectedAtMs: number;
  lastInBackground: boolean;
  lastResult: SystemEndReconnectResult;
}

/** What the user is told. */
export interface SystemEndReturn {
  endedAtMs: number;
  connected: boolean;
}

/** Where the app stands. */
export interface SystemEndSituation {
  state: ConnectionState;
  /** LinkFlow is in the background. */
  hidden: boolean;
  loss: VpnLossRecord | null;
  lost: LostVpnSession | null;
}

interface Attempt {
  key: string;
  /** Null: the session's own recovery was busy with that end, and says what there is to say. */
  loss: VpnLossRecord | null;
  scopeFingerprint: string;
  /** `asking`: the system is asked what VPN there is. `starting`: the start is made, the session has not begun yet. */
  phase: 'asking' | 'starting' | 'started' | 'failed';
  /** The last try was made in the background. */
  hidden: boolean;
  /** The second one for the same end. */
  again: boolean;
}

const MAX_ENDS: number = 3;
const WINDOW_MS: number = 60 * 60 * 1000;
/** The time to see that a button has changed, to read it, and to stop a finger that is on its way. */
const TAP_OUTDATED_MS: number = 1500;

/**
 * Whether a VPN that the system ended because memory ran short may be connected again without a tap.
 *
 * Only that end counts, and only with the system's own notice of it. A disconnect by the user, an end by another VPN or in
 * the system's settings, a crash and an end without a reason stay with the user. So does a session that had given up by
 * itself. An end is answered once; if that was in the background and failed, once more in front. So are the tries of a
 * session's own recovery that the system has refused in the background. A phone that keeps ending the VPN gets three answers
 * within an hour.
 *
 * It only decides, from what the page's syncs bring along: no timer, no polling, and nothing runs because of it while the
 * system has frozen the page's process.
 */
export class SystemEndReconnectPolicy {
  private query: number = 0;
  private answers: Array<number> = [];
  private answered: string = '';
  private triedHidden: string = '';
  private attempt: Attempt | null = null;
  private returned: SystemEndReturn | null = null;
  private showsConnect: boolean = false;
  private turnedAtMs: number = 0;
  private report: SystemEndReconnectReport = {
    started: 0, connected: 0, lastEndedAtMs: 0, lastStartedAtMs: 0, lastConnectedAtMs: 0, lastInBackground: false, lastResult: 'none'
  };

  /** Takes up an end that is to be answered now. The caller asks the system what VPN there is, and then holds() again. */
  public take(at: SystemEndSituation, enabled: boolean, nowMs: number): boolean {
    const failed: Attempt | null = this.attempt;
    if (failed !== null && failed.phase !== 'failed') {
      return false;
    }
    // One that failed in the background is no longer on record: its start has cleared it.
    const loss: VpnLossRecord | null = failed !== null ? failed.loss : at.loss;
    if (failed === null && (loss === null || loss.cause !== 'low_memory')) {
      return false;
    }
    const key: string = failed !== null ? failed.key : SystemEndReconnectPolicy.keyOf(loss);
    if (key === this.answered || (at.hidden && key === this.triedHidden)) {
      return false;
    }
    this.report.lastEndedAtMs = loss?.endedAtMs ?? this.report.lastEndedAtMs;
    const bar: SystemEndReconnectResult | '' = !enabled ? 'switched_off' : (failed !== null ? '' : (at.lost?.bar ?? ''));
    if (bar !== '') {
      this.answered = key;
      this.attempt = null;
      this.report.lastResult = bar;
      return false;
    }
    this.answers = this.answers.filter((t: number): boolean => t <= nowMs && nowMs - t < WINDOW_MS);
    if (failed === null && this.answers.length >= MAX_ENDS) {
      this.report.lastResult = 'too_often';
      return false;
    }
    this.query += 1;
    this.attempt = {
      key: key,
      loss: loss,
      scopeFingerprint: failed !== null ? failed.scopeFingerprint : (at.lost?.scopeFingerprint ?? ''),
      phase: 'asking',
      hidden: at.hidden,
      again: failed !== null
    };
    return true;
  }

  /** A late answer must neither start nor cancel a newer attempt, even when the two queries overlapped. */
  public queryId(): number {
    return this.attempt === null ? 0 : this.query;
  }

  /** A switch turned off while the system was answering or a start was queued cancels that return for good. */
  public switchedOff(): void {
    if (this.attempt !== null && this.attempt.phase !== 'started') {
      this.giveWay();
      this.report.lastResult = 'switched_off';
    }
  }

  /** Check the loss again after each wait. An earlier notice may have corrected the cause while the system was answering. */
  public holds(at: SystemEndSituation, queued: boolean = false): boolean {
    const attempt: Attempt | null = this.attempt;
    if (attempt === null || attempt.phase !== (queued ? 'starting' : 'asking') || !SystemEndReconnectPolicy.isOver(at)) {
      return false;
    }
    if (attempt.again && at.loss === null) {
      // A refused background launch has already cleared the old loss. Only the foreground gets this retry.
      return !at.hidden;
    }
    return at.loss !== null && at.loss.cause === 'low_memory' && SystemEndReconnectPolicy.keyOf(at.loss) === attempt.key &&
      at.lost !== null && at.lost.bar === '' && at.lost.scopeFingerprint === attempt.scopeFingerprint;
  }

  /** The VPN is gone, and may still come back by itself: the system has not said why it ended, or it has and take() is next. */
  public mayReturn(at: SystemEndSituation, enabled: boolean): boolean {
    const loss: VpnLossRecord | null = at.loss;
    return enabled && loss !== null && (at.lost?.bar ?? '') === '' && (loss.cause === 'unknown' ||
      (loss.cause === 'low_memory' && SystemEndReconnectPolicy.keyOf(loss) !== this.answered));
  }

  /** The range the ended session had. Only the very same one may be connected again. */
  public isSameRange(scopeFingerprint: string): boolean {
    return this.attempt !== null && this.attempt.scopeFingerprint === scopeFingerprint;
  }

  /** There will be no start. If the background got no answer, the system is asked again in front. */
  public drop(result: SystemEndReconnectResult): void {
    const attempt: Attempt | null = this.attempt;
    if (attempt === null || attempt.phase !== 'asking') {
      return;
    }
    if (attempt.hidden && result === 'unclear') {
      this.triedHidden = attempt.key;
    } else {
      this.answered = attempt.key;
    }
    this.report.lastResult = result;
    this.attempt = null;
  }

  /** The start is made now: sessionBegan() follows, unless the user is faster, and settle(). */
  public start(hidden: boolean, nowMs: number): void {
    const attempt: Attempt | null = this.attempt;
    if (attempt === null) {
      return;
    }
    attempt.phase = 'starting';
    this.tried(hidden);
    if (!attempt.again) {
      this.answers.push(nowMs);
    }
    this.report.started += 1;
    this.report.lastStartedAtMs = nowMs;
    this.report.lastInBackground = hidden;
    this.report.lastResult = 'started';
  }

  /** The system has been asked for the VPN: with start(), and by the next tries, which are up to the session. */
  public tried(hidden: boolean): void {
    if (this.attempt !== null) {
      this.attempt.hidden = hidden;
      this.triedHidden = hidden ? this.attempt.key : this.triedHidden;
    }
  }

  /** The system starts no VPN for LinkFlow in the background, and the session has given up. That is made up for in front. */
  public putOff(scopeFingerprint: string, nowMs: number): void {
    if (this.attempt === null) {
      this.attempt = { key: `put_off|${nowMs}`, loss: null, scopeFingerprint: scopeFingerprint, phase: 'started', hidden: true, again: true };
      this.tried(true);
    }
  }

  /** A session has begun: the one start() announced, or another one, which settles the matter. */
  public sessionBegan(): void {
    if (this.attempt !== null && this.attempt.phase === 'starting') {
      this.attempt.phase = 'started';
    } else {
      this.giveWay();
    }
  }

  /** The session is ended on purpose. */
  public sessionStopped(): void {
    this.giveWay();
  }

  /** The caller is through. An attempt without a session has come to nothing. */
  public settle(): void {
    if (this.attempt !== null && (this.attempt.phase === 'asking' || this.attempt.phase === 'starting')) {
      this.giveWay();
    }
  }

  /** Every sync. */
  public follow(at: SystemEndSituation, nowMs: number): void {
    if (at.state !== ConnectionState.CONNECTED) {
      this.returned = null; // whatever comes next is not the return
    }
    const attempt: Attempt | null = this.attempt;
    if (attempt === null || (attempt.phase !== 'started' && attempt.phase !== 'failed')) {
      return;
    }
    if (at.state === ConnectionState.ACTION_REQUIRED) {
      // The user has to do something first.
      this.report.lastResult = 'failed';
      this.attempt = null;
    } else if (attempt.phase === 'failed') {
      return;
    } else if (SystemEndReconnectPolicy.isOver(at)) {
      this.report.lastResult = 'failed';
      if (attempt.hidden) {
        attempt.phase = 'failed';
      } else {
        this.attempt = null;
      }
    } else if (at.state === ConnectionState.CONNECTED) {
      this.report.connected += 1;
      this.report.lastConnectedAtMs = nowMs;
      this.report.lastResult = 'connected';
      this.returned = SystemEndReconnectPolicy.returnOf(attempt, true);
      this.attempt = null;
    }
  }

  /** The return that is under way, or has worked and still holds, or null. */
  public current(): SystemEndReturn | null {
    const attempt: Attempt | null = this.attempt;
    return attempt !== null && attempt.phase !== 'failed' ? SystemEndReconnectPolicy.returnOf(attempt, false) : this.returned;
  }

  /** The page shows this state now. A return turns its "connect" into "disconnect", perhaps just when the user reaches for it. */
  public shown(state: ConnectionState, nowMs: number): void {
    const connect: boolean = !HomeConnectionUiPolicy.isActiveOrTransitioning(state);
    if (connect) {
      this.turnedAtMs = 0;
    } else if (this.showsConnect && this.current() !== null) {
      this.turnedAtMs = nowMs;
    }
    this.showsConnect = connect;
  }

  /** For a moment a tap still means what the button said before, and that is under way already. */
  public isTapOutdated(nowMs: number): boolean {
    const sinceMs: number = nowMs - this.turnedAtMs;
    return sinceMs >= 0 && sinceMs < TAP_OUTDATED_MS;
  }

  public getReport(): SystemEndReconnectReport {
    return {
      started: this.report.started,
      connected: this.report.connected,
      lastEndedAtMs: this.report.lastEndedAtMs,
      lastStartedAtMs: this.report.lastStartedAtMs,
      lastConnectedAtMs: this.report.lastConnectedAtMs,
      lastInBackground: this.report.lastInBackground,
      lastResult: this.report.lastResult
    };
  }

  private giveWay(): void {
    if (this.attempt !== null) {
      this.answered = this.attempt.key;
      this.attempt = null;
      this.report.lastResult = 'superseded';
    }
  }

  private static returnOf(attempt: Attempt, connected: boolean): SystemEndReturn | null {
    return attempt.loss !== null ? { endedAtMs: attempt.loss.endedAtMs, connected: connected } : null;
  }

  private static isOver(at: SystemEndSituation): boolean {
    return at.state === ConnectionState.FAILED || at.state === ConnectionState.DISCONNECTED;
  }

  private static keyOf(loss: VpnLossRecord | null): string {
    return loss !== null ? `${loss.noticedAtMs}|${loss.endedAtMs}` : '';
  }
}
