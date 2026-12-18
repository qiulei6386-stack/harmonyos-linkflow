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
  settlementTimeoutMs?: number;
}

export interface ProfileSwitchOutcome {
  ok: boolean;
  switched: boolean;
  rolledBack: boolean;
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
  public static async switchProfile(
    targetProfileId: string,
    ops: ProfileSwitchOps
  ): Promise<ProfileSwitchOutcome> {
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

    const wasActive: boolean = initialState === ConnectionState.CONNECTED ||
      initialState === ConnectionState.CONNECTING ||
      initialState === ConnectionState.RETRYING;

    if (!wasActive) {
      const selected: boolean = ops.selectProfile(targetProfileId);
      return {
        ok: selected,
        switched: selected,
        rolledBack: false,
        activeProfileId: selected ? targetProfileId : prevProfileId,
        finalState: ops.getCurrentState(),
        errorCode: selected ? '' : 'ERR_SELECT_FAILED',
        errorMessage: selected ? '' : '无法保存新的节点选择。'
      };
    }

    // Active connection: safely stop current session and verify DISCONNECTED before mutating selection
    let stopState: ConnectionState = await ops.disconnectCurrent();
    if (stopState === ConnectionState.DISCONNECTING && ops.awaitDisconnectSettlement !== undefined) {
      stopState = await ops.awaitDisconnectSettlement(Math.min(settleTimeoutMs, 8000));
    }
    if (stopState !== ConnectionState.DISCONNECTED) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: prevProfileId,
        finalState: stopState,
        errorCode: 'ERR_STOP_BEFORE_SWITCH_FAILED',
        errorMessage: '旧连接尚未确认断开，已中止节点切换并保留原选择。'
      };
    }

    if (!ops.selectProfile(targetProfileId)) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: prevProfileId,
        finalState: ops.getCurrentState(),
        errorCode: 'ERR_SELECT_FAILED',
        errorMessage: '无法保存新的节点选择，已保持断开。'
      };
    }

    let connectRes: ProfileConnectAttemptResult = await ops.connectProfile(targetProfileId);
    if (
      (connectRes.state === ConnectionState.CONNECTING || connectRes.state === ConnectionState.RETRYING) &&
      ops.awaitConnectSettlement !== undefined
    ) {
      connectRes = await ops.awaitConnectSettlement(targetProfileId, settleTimeoutMs);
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
        activeProfileId: targetProfileId,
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
      let cleanStop: ConnectionState = await ops.disconnectCurrent();
      if (cleanStop === ConnectionState.DISCONNECTING && ops.awaitDisconnectSettlement !== undefined) {
        cleanStop = await ops.awaitDisconnectSettlement(Math.min(settleTimeoutMs, 8000));
      }
      if (cleanStop !== ConnectionState.DISCONNECTED) {
        return {
          ok: false,
          switched: false,
          rolledBack: false,
          activeProfileId: prevProfileId,
          finalState: cleanStop,
          errorCode: failureCode,
          errorMessage: `切换目标节点失败（${failureMsg}），且清理未完成连接失败。`
        };
      }
    }

    // Target failed (immediately or delayed) -> roll back cleanly to previous working profile
    if (prevProfileId.length > 0 && ops.selectProfile(prevProfileId)) {
      let rollbackRes: ProfileConnectAttemptResult = await ops.connectProfile(prevProfileId);
      if (
        (rollbackRes.state === ConnectionState.CONNECTING || rollbackRes.state === ConnectionState.RETRYING) &&
        ops.awaitConnectSettlement !== undefined
      ) {
        rollbackRes = await ops.awaitConnectSettlement(prevProfileId, settleTimeoutMs);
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
      activeProfileId: targetProfileId,
      finalState: connectRes.state,
      errorCode: failureCode,
      errorMessage: failureMsg
    };
  }
}
