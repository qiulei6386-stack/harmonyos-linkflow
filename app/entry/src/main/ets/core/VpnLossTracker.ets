import { ExtensionLifecycleState, VpnDestroyResult } from '../common/ProbeModels';
import type { ExtensionCoreMetrics, ExtensionRuntimeSnapshot } from '../common/ProbeModels';
import type { ProcessEndNotice } from '../common/SystemDiagnosticsParser';

/**
 * Why the VPN of this app is gone although this app did not stop it.
 * `ended_outside`: the extension was ended in an orderly way by someone else (system settings, withdrawn consent,
 * another VPN app). `low_memory`, `system_ended` and `crash` need a matching notice from the system. Everything
 * else stays `unknown`.
 */
export type VpnLossCause = 'unknown' | 'low_memory' | 'system_ended' | 'crash' | 'ended_outside';

export interface VpnLossRecord {
  cause: VpnLossCause;
  /** The system's own name for the reason (LowMemoryKill and the like), or empty. */
  systemReason: string;
  /** Last snapshot the VPN process itself wrote, 0 when none was seen. */
  lastAliveAtMs: number;
  /** When it ended, from the evidence. 0 while that is unknown. */
  endedAtMs: number;
  /** When this app found out. */
  noticedAtMs: number;
  /** When the system delivered the notice that explains it, 0 without one. */
  noticeReceivedAtMs: number;
  /** The last figures the VPN process wrote, or null. They are as old as their own sampledAtMs says. */
  lastSample: ExtensionCoreMetrics | null;
}

const MAX_NOTICES: number = 16;
/** The process can be marked for the kill just before its last write reaches the disk. */
const LAST_WRITE_TOLERANCE_MS: number = 1000;

/**
 * Connects a lost VPN session with the system's notice about its process. The notice can come before or after the
 * loss is noticed, hours late, twice, or never, so both sides are kept and compared by time. Memory only: it holds
 * no timers, starts nothing and never changes a connection state.
 */
export class VpnLossTracker {
  private aliveKey: string = '';
  private lastAliveAtMs: number = 0;
  private lastSample: ExtensionCoreMetrics | null = null;
  private orderlyEndAtMs: number = 0;
  private notices: Array<ProcessEndNotice> = [];
  private loss: VpnLossRecord | null = null;
  private lossStartedAtMs: number = 0;

  /** Reads what the VPN process itself last wrote. A record rewritten by the page's own system check is ignored. */
  public observe(snap: ExtensionRuntimeSnapshot): void {
    const key: string = `${snap.generation}|${snap.requestId}`;
    if (snap.extensionAlive) {
      this.aliveKey = key;
      this.lastAliveAtMs = snap.updatedAtMs;
      this.lastSample = snap.coreMetrics ?? null;
      this.orderlyEndAtMs = 0;
      return;
    }
    const ownTeardown: boolean = snap.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
      (snap.lifecycleState === ExtensionLifecycleState.DESTROYED && snap.destroyResult !== VpnDestroyResult.NONE) ||
      snap.destroyResult === VpnDestroyResult.FAILED;
    if (ownTeardown && this.orderlyEndAtMs === 0 && (this.aliveKey.length === 0 || this.aliveKey === key)) {
      this.aliveKey = key;
      this.orderlyEndAtMs = snap.updatedAtMs;
    }
  }

  /** The session is over and this app did not end it. Returns false when this loss is already on record. */
  public recordLoss(sessionStartedAtMs: number, nowMs: number): boolean {
    if (this.loss !== null) {
      return false;
    }
    this.lossStartedAtMs = sessionStartedAtMs;
    this.loss = {
      cause: this.orderlyEndAtMs > 0 ? 'ended_outside' : 'unknown',
      systemReason: '',
      lastAliveAtMs: this.lastAliveAtMs,
      endedAtMs: this.orderlyEndAtMs,
      noticedAtMs: nowMs,
      noticeReceivedAtMs: 0,
      lastSample: this.lastSample
    };
    this.explain();
    return true;
  }

  /** Takes one system notice. Returns true when it is what explains the current loss. */
  public takeNotice(notice: ProcessEndNotice): boolean {
    if (notice.role !== 'vpn' || notice.occurredAtMs <= 0) {
      return false;
    }
    if (this.notices.some((prior: ProcessEndNotice): boolean =>
      prior.occurredAtMs === notice.occurredAtMs && prior.kind === notice.kind && prior.reason === notice.reason)) {
      return false;
    }
    this.notices.push(notice);
    this.notices.sort((a: ProcessEndNotice, b: ProcessEndNotice): number => a.occurredAtMs - b.occurredAtMs);
    // A late correction may itself be the oldest notice. Consider it before trimming the history.
    const updated: boolean = this.explain();
    if (this.notices.length > MAX_NOTICES) {
      this.notices.shift();
    }
    return updated;
  }

  /** A new session, or the user's own stop: the earlier loss needs no explanation any more. */
  public clear(): void {
    this.loss = null;
    this.aliveKey = '';
    this.lastAliveAtMs = 0;
    this.lastSample = null;
    this.orderlyEndAtMs = 0;
  }

  public current(): VpnLossRecord | null {
    return this.loss;
  }

  /** The time that belongs in the message: when it ended, or else the last sign of life. */
  public static shownAtMs(loss: VpnLossRecord): number {
    return loss.endedAtMs > 0 ? loss.endedAtMs : loss.lastAliveAtMs;
  }

  // The first end after the last sign of life is the end of that process. A later one belongs to a process that the
  // system started again, an earlier one to a session before this one.
  private explain(): boolean {
    const loss: VpnLossRecord | null = this.loss;
    if (loss === null || loss.cause === 'ended_outside' || loss.lastAliveAtMs <= 0) {
      return false;
    }
    const from: number = Math.max(loss.lastAliveAtMs - LAST_WRITE_TOLERANCE_MS, this.lossStartedAtMs);
    for (let i = 0; i < this.notices.length; i++) {
      const notice: ProcessEndNotice = this.notices[i];
      if (notice.occurredAtMs < from || notice.occurredAtMs > loss.noticedAtMs) {
        continue;
      }
      // Once the original notice rolls out of our bounded history, later ends still belong to other processes.
      if (loss.endedAtMs > 0 && notice.occurredAtMs >= loss.endedAtMs) {
        return false;
      }
      this.loss = {
        cause: notice.kind !== 'killed' ? 'crash' : (notice.reason === 'LowMemoryKill' ? 'low_memory' : 'system_ended'),
        systemReason: notice.reason,
        lastAliveAtMs: loss.lastAliveAtMs,
        endedAtMs: notice.occurredAtMs,
        noticedAtMs: loss.noticedAtMs,
        noticeReceivedAtMs: notice.receivedAtMs,
        lastSample: loss.lastSample
      };
      return true;
    }
    return false;
  }
}
