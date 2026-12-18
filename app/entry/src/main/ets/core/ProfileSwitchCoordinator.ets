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
 * 3. When active, disconnects old session -> connects target -> on non-auth/non-manual failure,
 *    automatically rolls back selection and reconnects the previous working profile.
 * 4. On AUTH_DENIED / ACTION_REQUIRED or user cancel, NEVER auto-rolls back into an unwanted tunnel.
 */
export class ProfileSwitchCoordinator {
  public static async switchProfile(
    targetProfileId: string,
    ops: ProfileSwitchOps
  ): Promise<ProfileSwitchOutcome> {
    const prevProfileId: string = ops.getSelectedProfileId();
    const initialState: ConnectionState = ops.getCurrentState();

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

    // Active connection: safely stop current session, select new profile, and connect
    await ops.disconnectCurrent();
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

    const connectRes = await ops.connectProfile(targetProfileId);
    if (
      connectRes.state === ConnectionState.CONNECTED ||
      connectRes.state === ConnectionState.CONNECTING
    ) {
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

    // Target failed to start -> roll back cleanly to previous working profile
    if (prevProfileId.length > 0 && ops.selectProfile(prevProfileId)) {
      const rollbackRes = await ops.connectProfile(prevProfileId);
      const rbOk: boolean = rollbackRes.state === ConnectionState.CONNECTED ||
        rollbackRes.state === ConnectionState.CONNECTING;
      return {
        ok: false,
        switched: false,
        rolledBack: rbOk,
        activeProfileId: prevProfileId,
        finalState: rollbackRes.state,
        errorCode: connectRes.errorCode.length > 0 ? connectRes.errorCode : 'ERR_SWITCH_FAILED',
        errorMessage: rbOk
          ? `切换目标节点失败（${connectRes.errorMessage || connectRes.errorCode}），已自动回滚至原节点。`
          : `切换目标节点失败且回滚未成功：${connectRes.errorMessage || rollbackRes.errorMessage}`
      };
    }

    return {
      ok: false,
      switched: false,
      rolledBack: false,
      activeProfileId: targetProfileId,
      finalState: connectRes.state,
      errorCode: connectRes.errorCode,
      errorMessage: connectRes.errorMessage
    };
  }
}
