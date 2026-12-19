import type { StopVerifyOutcomeKind } from './StopVerificationCoordinator';

export type ConfirmedRebuildSource =
  | 'auto_recovery'
  | 'notification_reconnect'
  | 'widget_reconnect';

export interface PendingConfirmedRebuild {
  rebuildId: number;
  source: ConfirmedRebuildSource;
  reason: string;
  expectedStopGen: number;
  expectedCtrlGen: number;
  expectedRequestId: string;
  configRevision: number;
  requireAutoReconnectEnabled: boolean;
  armedAtMs: number;
  onReadyToLaunch?: () => void;
}

export interface RebuildPreStartGuards {
  disposed: boolean;
  networkAvailable: boolean;
  userDesiresConnected: boolean;
  autoReconnectEnabled: boolean;
  scopeValid: boolean;
  scopeConfirmed: boolean;
  currentConfigRevision: number;
  manuallyStoppedOrRevoked: boolean;
}

export type RebuildGateDecisionKind =
  | 'launch_once'
  | 'abort'
  | 'ignore_stale';

export interface RebuildGateDecision {
  kind: RebuildGateDecisionKind;
  reason: string;
  pending: PendingConfirmedRebuild | null;
}

/**
 * Unified, non-blocking, deadlock-free Stop-Confirmed Rebuild Gate.
 *
 * Enforces that auto-recovery, notification reconnect, and widget reconnect NEVER start a new
 * VPN session before the SAME (stopGeneration, ctrlGeneration, requestId) old session is
 * genuinely confirmed disconnected:
 * - Never blocks inside ConnectionController's serial op queue while waiting for delayed OS
 *   BEARER_VPN teardown, so user manual stop / cancel / revoke can preempt immediately.
 * - Rejects stale or mismatched stop receipts without disturbing a newer pending rebuild.
 * - Re-validates network, user desire, autoReconnect switch (for auto_recovery), split scope
 *   validity/confirmation, and config revision immediately before allowing a single launch.
 * - Guarantees each armed rebuild can trigger AT MOST ONCE.
 */
export class RebuildGateCoordinator {
  private nextRebuildId: number = 0;
  private pending: PendingConfirmedRebuild | null = null;
  private lastAbortReason: string = '';

  public hasPendingRebuild(): boolean {
    return this.pending !== null;
  }

  public getPendingRebuild(): PendingConfirmedRebuild | null {
    return this.pending;
  }

  public getLastAbortReason(): string {
    return this.lastAbortReason;
  }

  public armPendingRebuild(
    source: ConfirmedRebuildSource,
    reason: string,
    expectedStopGen: number,
    expectedCtrlGen: number,
    expectedRequestId: string,
    configRevision: number,
    nowMs: number,
    onReadyToLaunch?: () => void
  ): PendingConfirmedRebuild {
    this.nextRebuildId += 1;
    const rec: PendingConfirmedRebuild = {
      rebuildId: this.nextRebuildId,
      source: source,
      reason: reason,
      expectedStopGen: expectedStopGen,
      expectedCtrlGen: expectedCtrlGen,
      expectedRequestId: expectedRequestId,
      configRevision: configRevision,
      requireAutoReconnectEnabled: source === 'auto_recovery',
      armedAtMs: nowMs,
      onReadyToLaunch: onReadyToLaunch
    };
    this.pending = rec;
    this.lastAbortReason = '';
    return rec;
  }

  public cancelPendingRebuild(reason: string): boolean {
    if (this.pending === null) {
      return false;
    }
    this.pending = null;
    this.lastAbortReason = reason;
    return true;
  }

  public cancelAutoRecoveryOnly(reason: string): boolean {
    if (this.pending === null || !this.pending.requireAutoReconnectEnabled) {
      return false;
    }
    this.pending = null;
    this.lastAbortReason = reason;
    return true;
  }

  /**
   * Evaluates live pre-start guards for either an immediate stop confirmation or a delayed
   * stop confirmation. Never consumes pending state on its own.
   */
  public static checkPreStartGuards(
    requireAutoReconnectEnabled: boolean,
    expectedConfigRevision: number,
    guards: RebuildPreStartGuards
  ): string {
    if (guards.disposed) {
      return 'controller_disposed';
    }
    if (guards.manuallyStoppedOrRevoked) {
      return 'preempted_by_manual_stop_or_revoke';
    }
    if (!guards.userDesiresConnected) {
      return 'user_no_longer_desires_connected';
    }
    if (requireAutoReconnectEnabled && !guards.autoReconnectEnabled) {
      return 'auto_reconnect_disabled';
    }
    if (!guards.networkAvailable) {
      return 'physical_network_offline';
    }
    if (!guards.scopeValid) {
      return 'split_scope_invalid';
    }
    if (!guards.scopeConfirmed) {
      return 'split_scope_unconfirmed';
    }
    if (expectedConfigRevision > 0 && guards.currentConfigRevision !== expectedConfigRevision) {
      return 'config_revision_changed';
    }
    return '';
  }

  /**
   * Consumes an armed rebuild when a stop verification outcome arrives.
   * Strictly checks (stopGen, ctrlGen, requestId) so late receipts from old sessions can NEVER
   * trigger or abort a newer session's pending rebuild.
   */
  public onStopVerificationSettled(
    outcome: StopVerifyOutcomeKind,
    stopGen: number,
    ctrlGen: number,
    requestId: string,
    guards: RebuildPreStartGuards
  ): RebuildGateDecision {
    const cur: PendingConfirmedRebuild | null = this.pending;
    if (cur === null) {
      return {
        kind: 'ignore_stale',
        reason: 'no_pending_rebuild',
        pending: null
      };
    }
    if (cur.expectedCtrlGen !== ctrlGen) {
      return {
        kind: 'ignore_stale',
        reason: `ctrl_gen_mismatch:${ctrlGen}!=${cur.expectedCtrlGen}`,
        pending: null
      };
    }
    if (cur.expectedStopGen > 0 && stopGen > 0 && cur.expectedStopGen !== stopGen) {
      return {
        kind: 'ignore_stale',
        reason: `stop_gen_mismatch:${stopGen}!=${cur.expectedStopGen}`,
        pending: null
      };
    }
    if (
      cur.expectedRequestId.length > 0 &&
      requestId.length > 0 &&
      cur.expectedRequestId !== requestId
    ) {
      return {
        kind: 'ignore_stale',
        reason: `request_id_mismatch:${requestId}!=${cur.expectedRequestId}`,
        pending: null
      };
    }

    // Matching session settled -> consume atomically so it can NEVER fire twice!
    this.pending = null;

    if (outcome !== 'confirmed_stopped') {
      const abortReason: string = `stop_not_confirmed:${outcome}`;
      this.lastAbortReason = abortReason;
      return {
        kind: 'abort',
        reason: abortReason,
        pending: cur
      };
    }

    const guardErr: string = RebuildGateCoordinator.checkPreStartGuards(
      cur.requireAutoReconnectEnabled,
      cur.configRevision,
      guards
    );
    if (guardErr.length > 0) {
      this.lastAbortReason = guardErr;
      return {
        kind: 'abort',
        reason: guardErr,
        pending: cur
      };
    }

    this.lastAbortReason = '';
    return {
      kind: 'launch_once',
      reason: 'stop_confirmed_all_guards_passed',
      pending: cur
    };
  }
}
