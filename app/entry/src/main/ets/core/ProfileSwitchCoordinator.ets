import { ConnectionState } from '../common/ProbeModels';

export interface ProfileValidationCheck {
  ok: boolean;
  errorMessage: string;
}

export interface ProfileConnectAttemptResult {
  state: ConnectionState;
  errorCode: string;
  errorMessage: string;
}

export interface ProfileSwitchOps {
  getCurrentState: () => ConnectionState;
  getSelectedProfileId: () => string;
  validateCandidateProfile: (profileId: string) => ProfileValidationCheck;
  selectProfile: (profileId: string) => boolean;
  disconnectCurrent: () => Promise<ConnectionState>;
  connectProfile: (profileId: string) => Promise<ProfileConnectAttemptResult>;
  /**
   * Optional bounded waiter for asynchronous CONNECTING/RETRYING transitions to settle.
   * When connectProfile returns CONNECTING, coordinator waits for settlement and NEVER
   * treats CONNECTING itself as a completed switch.
   */
  awaitConnectSettlement?: (profileId: string, timeoutMs: number) => Promise<ProfileConnectAttemptResult>;
  /**
   * Optional bounded waiter for asynchronous DISCONNECTING to settle to DISCONNECTED.
   */
  awaitDisconnectSettlement?: (timeoutMs: number) => Promise<ConnectionState>;
  /**
   * Optional cancellation predicate checked across EVERY await and side effect.
   * When true, the switch aborts immediately without starting B, rolling back to A,
   * overwriting a newer manual selection C, or reporting success.
   */
  isCancelled?: () => boolean;
  /** Optional diagnostic reason for cancellation. */
  getCancelReason?: () => string;
  /**
   * Optional attempt-scoped cleanup hook that stops ONLY the unfinished connection started by this
   * switch (never a newer user session started concurrently).
   */
  cleanupAttempt?: () => Promise<ConnectionState>;
  /**
   * True when this switch preempted an already-stopping prior switch from an active connection
   * (so DISCONNECTING is a controlled switch stop, NOT a user manual disconnect).
   */
  preemptedActiveSwitch?: boolean;
  settlementTimeoutMs?: number;
}

export interface ProfileSwitchOutcome {
  ok: boolean;
  switched: boolean;
  rolledBack: boolean;
  cancelled?: boolean;
  rollbackSelectFailed?: boolean;
  activeProfileId: string;
  finalState: ConnectionState;
  errorCode: string;
  errorMessage: string;
}

/**
 * Coordinates safe profile switching while connected:
 * 1. Pre-validates target profile BEFORE interrupting any active connection.
 * 2. When disconnected/failed, switches selection cleanly without auto-connecting.
 * 3. When active, stops old session and VERIFIES DISCONNECTED before selecting/connecting target.
 * 4. NEVER treats CONNECTING or RETRYING as switch success: waits for real settlement to CONNECTED.
 *    If target fails immediately OR after delayed settlement/timeout, cleanly stops partial attempt
 *    and rolls back selection + verified reconnect to the previous working profile.
 * 5. On AUTH_DENIED / ACTION_REQUIRED or user cancel, NEVER auto-rolls back into an unwanted tunnel.
 */
export class ProfileSwitchCoordinator {
  private static isSwitchCancelled(ops: ProfileSwitchOps): boolean {
    return ops.isCancelled !== undefined && ops.isCancelled() === true;
  }

  private static buildCancelledOutcome(
    ops: ProfileSwitchOps,
    prevProfileId: string = '',
    targetProfileId: string = '',
    wroteTargetSelection: boolean = false
  ): ProfileSwitchOutcome {
    const cancelReason: string = ops.getCancelReason !== undefined ? ops.getCancelReason() : '';
    let restoreSelectFailed: boolean = false;
    // If this switch already persisted targetProfileId (B) and the current stored selection is
    // STILL our own write (not overwritten by a newer manual selection C), restore prevProfileId (A)
    // WITHOUT auto-reconnecting. Report honestly if restoring A fails on disk.
    if (
      wroteTargetSelection &&
      prevProfileId.length > 0 &&
      targetProfileId.length > 0 &&
      prevProfileId !== targetProfileId &&
      ops.getSelectedProfileId() === targetProfileId
    ) {
      if (!ops.selectProfile(prevProfileId)) {
        restoreSelectFailed = true;
      }
    }
    const baseCode: string = cancelReason.length > 0 ? `ERR_SWITCH_CANCELLED:${cancelReason}` : 'ERR_SWITCH_CANCELLED';
    return {
      ok: false,
      switched: false,
      rolledBack: false,
      cancelled: true,
      rollbackSelectFailed: restoreSelectFailed,
      activeProfileId: ops.getSelectedProfileId(),
      finalState: ops.getCurrentState(),
      errorCode: restoreSelectFailed ? 'ERR_CANCEL_RESTORE_SELECT_FAILED' : baseCode,
      errorMessage: restoreSelectFailed
        ? '切换已取消，但恢复原节点选择写入失败，请手动核对当前选中节点。'
        : ''
    };
  }

  private static async cleanupOwnedAttemptIfPresent(
    ops: ProfileSwitchOps,
    settleTimeoutMs: number
  ): Promise<ConnectionState> {
    let stopState: ConnectionState = ops.cleanupAttempt !== undefined
      ? await ops.cleanupAttempt()
      : await ops.disconnectCurrent();
    if (stopState === ConnectionState.DISCONNECTING && ops.awaitDisconnectSettlement !== undefined) {
      stopState = await ops.awaitDisconnectSettlement(Math.min(settleTimeoutMs, 8000));
    }
    return stopState;
  }

  public static async switchProfile(
    targetProfileId: string,
    ops: ProfileSwitchOps
  ): Promise<ProfileSwitchOutcome> {
    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
    }
    const prevProfileId: string = ops.getSelectedProfileId();
    const initialState: ConnectionState = ops.getCurrentState();
    const settleTimeoutMs: number = ops.settlementTimeoutMs !== undefined && ops.settlementTimeoutMs > 0
      ? ops.settlementTimeoutMs
      : 15000;

    if (targetProfileId === prevProfileId) {
      return {
        ok: true,
        switched: false,
        rolledBack: false,
        activeProfileId: prevProfileId,
        finalState: initialState,
        errorCode: '',
        errorMessage: ''
      };
    }

    const check = ops.validateCandidateProfile(targetProfileId);
    if (!check.ok) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: prevProfileId,
        finalState: initialState,
        errorCode: 'ERR_TARGET_PROFILE_INVALID',
        errorMessage: check.errorMessage
      };
    }

    const preemptedStopping: boolean = initialState === ConnectionState.DISCONNECTING &&
      ops.preemptedActiveSwitch === true;
    const wasActive: boolean = initialState === ConnectionState.CONNECTED ||
      initialState === ConnectionState.CONNECTING ||
      initialState === ConnectionState.RETRYING ||
      preemptedStopping;

    if (!wasActive) {
      if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
        return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
      }
      const selected: boolean = ops.selectProfile(targetProfileId);
      return {
        ok: selected,
        switched: selected,
        rolledBack: false,
        activeProfileId: selected ? targetProfileId : ops.getSelectedProfileId(),
        finalState: ops.getCurrentState(),
        errorCode: selected ? '' : 'ERR_SELECT_FAILED',
        errorMessage: selected ? '' : '无法保存新的节点选择。'
      };
    }

    // Active connection: safely stop current session and verify DISCONNECTED before mutating selection
    let stopState: ConnectionState = preemptedStopping
      ? ConnectionState.DISCONNECTING
      : await ops.disconnectCurrent();
    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
    }
    if (stopState === ConnectionState.DISCONNECTING && ops.awaitDisconnectSettlement !== undefined) {
      stopState = await ops.awaitDisconnectSettlement(Math.min(settleTimeoutMs, 8000));
    }
    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
    }
    if (stopState !== ConnectionState.DISCONNECTED) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: ops.getSelectedProfileId(),
        finalState: stopState,
        errorCode: 'ERR_STOP_BEFORE_SWITCH_FAILED',
        errorMessage: '旧连接尚未确认断开，已中止节点切换并保留原选择。'
      };
    }

    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
    }
    if (!ops.selectProfile(targetProfileId)) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: ops.getSelectedProfileId(),
        finalState: ops.getCurrentState(),
        errorCode: 'ERR_SELECT_FAILED',
        errorMessage: '无法保存新的节点选择，已保持断开。'
      };
    }
    const wroteTargetSelection: boolean = true;

    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops, prevProfileId, targetProfileId, wroteTargetSelection);
    }
    let connectRes: ProfileConnectAttemptResult = await ops.connectProfile(targetProfileId);
    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      if (ops.cleanupAttempt !== undefined) {
        await ProfileSwitchCoordinator.cleanupOwnedAttemptIfPresent(ops, settleTimeoutMs);
      }
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops, prevProfileId, targetProfileId, wroteTargetSelection);
    }
    if (
      (connectRes.state === ConnectionState.CONNECTING || connectRes.state === ConnectionState.RETRYING) &&
      ops.awaitConnectSettlement !== undefined
    ) {
      connectRes = await ops.awaitConnectSettlement(targetProfileId, settleTimeoutMs);
    }
    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      if (ops.cleanupAttempt !== undefined) {
        await ProfileSwitchCoordinator.cleanupOwnedAttemptIfPresent(ops, settleTimeoutMs);
      }
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops, prevProfileId, targetProfileId, wroteTargetSelection);
    }

    // Strict truth rule: ONLY real CONNECTED counts as switch success (NEVER CONNECTING / RETRYING!)
    if (connectRes.state === ConnectionState.CONNECTED) {
      return {
        ok: true,
        switched: true,
        rolledBack: false,
        activeProfileId: targetProfileId,
        finalState: connectRes.state,
        errorCode: '',
        errorMessage: ''
      };
    }

    // Never auto-rollback if user explicitly denied VPN authorization or cancelled
    if (
      connectRes.state === ConnectionState.ACTION_REQUIRED ||
      connectRes.errorCode === 'AUTH_DENIED' ||
      connectRes.errorCode === 'USER_CANCELLED'
    ) {
      return {
        ok: false,
        switched: true,
        rolledBack: false,
        activeProfileId: ops.getSelectedProfileId(),
        finalState: connectRes.state,
        errorCode: connectRes.errorCode,
        errorMessage: connectRes.errorMessage
      };
    }

    const failureCode: string = connectRes.errorCode.length > 0
      ? connectRes.errorCode
      : (connectRes.state === ConnectionState.CONNECTING || connectRes.state === ConnectionState.RETRYING
        ? 'ERR_SWITCH_CONNECT_TIMEOUT'
        : 'ERR_SWITCH_FAILED');
    const failureMsg: string = connectRes.errorMessage.length > 0
      ? connectRes.errorMessage
      : (connectRes.state === ConnectionState.CONNECTING || connectRes.state === ConnectionState.RETRYING
        ? '目标节点连接超时未完成建立'
        : '目标节点连接失败');

    // Cleanly stop any still-connecting / retrying partial target session before rolling back
    if (
      connectRes.state === ConnectionState.CONNECTING ||
      connectRes.state === ConnectionState.RETRYING ||
      connectRes.state === ConnectionState.DISCONNECTING
    ) {
      const cleanStop: ConnectionState = await ProfileSwitchCoordinator.cleanupOwnedAttemptIfPresent(
        ops,
        settleTimeoutMs
      );
      if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
        return ProfileSwitchCoordinator.buildCancelledOutcome(ops, prevProfileId, targetProfileId, wroteTargetSelection);
      }
      if (cleanStop !== ConnectionState.DISCONNECTED) {
        return {
          ok: false,
          switched: false,
          rolledBack: false,
          activeProfileId: ops.getSelectedProfileId(),
          finalState: cleanStop,
          errorCode: failureCode,
          errorMessage: `切换目标节点失败（${failureMsg}），且清理未完成连接失败。`
        };
      }
    }

    if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
      return ProfileSwitchCoordinator.buildCancelledOutcome(ops, prevProfileId, targetProfileId, wroteTargetSelection);
    }

    // Target failed (immediately or delayed) -> roll back cleanly to previous working profile
    if (prevProfileId.length > 0) {
      if (!ops.selectProfile(prevProfileId)) {
        const realSelectedId: string = ops.getSelectedProfileId();
        return {
          ok: false,
          switched: false,
          rolledBack: false,
          rollbackSelectFailed: true,
          activeProfileId: realSelectedId,
          finalState: ops.getCurrentState(),
          errorCode: 'ERR_ROLLBACK_SELECT_PERSIST_FAILED',
          errorMessage: `切换目标节点失败（${failureMsg}），且恢复原节点选择写入失败，请手动检查当前节点。`
        };
      }
      if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
        return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
      }
      let rollbackRes: ProfileConnectAttemptResult = await ops.connectProfile(prevProfileId);
      if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
        if (ops.cleanupAttempt !== undefined) {
          await ProfileSwitchCoordinator.cleanupOwnedAttemptIfPresent(ops, settleTimeoutMs);
        }
        return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
      }
      if (
        (rollbackRes.state === ConnectionState.CONNECTING || rollbackRes.state === ConnectionState.RETRYING) &&
        ops.awaitConnectSettlement !== undefined
      ) {
        rollbackRes = await ops.awaitConnectSettlement(prevProfileId, settleTimeoutMs);
      }
      if (ProfileSwitchCoordinator.isSwitchCancelled(ops)) {
        if (ops.cleanupAttempt !== undefined) {
          await ProfileSwitchCoordinator.cleanupOwnedAttemptIfPresent(ops, settleTimeoutMs);
        }
        return ProfileSwitchCoordinator.buildCancelledOutcome(ops);
      }
      const rbOk: boolean = rollbackRes.state === ConnectionState.CONNECTED;
      return {
        ok: false,
        switched: false,
        rolledBack: rbOk,
        activeProfileId: prevProfileId,
        finalState: rollbackRes.state,
        errorCode: failureCode,
        errorMessage: rbOk
          ? `切换目标节点失败（${failureMsg}），已自动回滚并重新连接原节点。`
          : `切换目标节点失败（${failureMsg}），且回滚重连原节点未就绪：${rollbackRes.errorMessage || rollbackRes.state}`
      };
    }

    return {
      ok: false,
      switched: false,
      rolledBack: false,
      activeProfileId: ops.getSelectedProfileId(),
      finalState: connectRes.state,
      errorCode: failureCode,
      errorMessage: failureMsg
    };
  }
}
