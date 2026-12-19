import { ConnectionState } from '../common/ProbeModels';

export type HomePrimaryAction = 'disconnect' | 'connect' | 'open_add_profile' | 'noop_busy';

export interface HomePrimaryButtonState {
  hasProfiles: boolean;
  isActiveSession: boolean;
  canTap: boolean;
  action: HomePrimaryAction;
  subtitleText: string;
}

/**
 * Pure UI policy governing the Home tab's primary circular connect/disconnect button.
 * Guarantees three strict invariants:
 * 1. `hasProfiles` is ALWAYS derived from the unfiltered total profile count (`totalProfileCount > 0`),
 *    NEVER from a search-filtered list length in the Profiles tab.
 * 2. When a session is active (CONNECTED, CONNECTING, RETRYING, DISCONNECTING), disconnect/stop
 *    is NEVER blocked even if `totalProfileCount === 0`.
 * 3. Cancelable states (`CONNECTING`, `RETRYING`) ALWAYS remain clickable to cancel unless an explicit
 *    stop request (`isStoppingBusy`) is already running, so UI NEVER displays "点击可取消" while disabled.
 */
export class HomeConnectionUiPolicy {
  public static isActiveOrTransitioning(state: ConnectionState): boolean {
    return state === ConnectionState.CONNECTED ||
      state === ConnectionState.CONNECTING ||
      state === ConnectionState.RETRYING ||
      state === ConnectionState.DISCONNECTING;
  }

  public static resolvePrimaryButton(
    connectionState: ConnectionState,
    totalProfileCount: number,
    isPhysicalOnline: boolean,
    isBusy: boolean,
    isStoppingBusy: boolean = false,
    isVerifyingReattach: boolean = false,
    isReattachTimedOut: boolean = false
  ): HomePrimaryButtonState {
    const hasProfiles: boolean = totalProfileCount > 0;
    const active: boolean = HomeConnectionUiPolicy.isActiveOrTransitioning(connectionState);

    if (isVerifyingReattach) {
      const allowCancelVerify: boolean = !isStoppingBusy;
      return {
        hasProfiles: hasProfiles,
        isActiveSession: true,
        canTap: allowCancelVerify,
        action: allowCancelVerify ? 'disconnect' : 'noop_busy',
        subtitleText: allowCancelVerify ? '正在核对系统连接 · 点击安全断开' : '正在重置连接状态…'
      };
    }

    if (active) {
      if (connectionState === ConnectionState.CONNECTING) {
        const allowCancel: boolean = !isStoppingBusy;
        return {
          hasProfiles: hasProfiles,
          isActiveSession: true,
          canTap: allowCancel,
          action: allowCancel ? 'disconnect' : 'noop_busy',
          subtitleText: allowCancel ? '点击可取消连接' : '正在取消连接…'
        };
      }
      if (connectionState === ConnectionState.RETRYING) {
        const allowStopRetry: boolean = !isStoppingBusy;
        return {
          hasProfiles: hasProfiles,
          isActiveSession: true,
          canTap: allowStopRetry,
          action: allowStopRetry ? 'disconnect' : 'noop_busy',
          subtitleText: allowStopRetry
            ? (isPhysicalOnline ? '点击可停止重试' : '无网络暂停 · 点击可停止')
            : '正在停止重试…'
        };
      }
      if (connectionState === ConnectionState.DISCONNECTING) {
        const allowRetryStop: boolean = !isBusy && !isStoppingBusy;
        return {
          hasProfiles: hasProfiles,
          isActiveSession: true,
          canTap: allowRetryStop,
          action: allowRetryStop ? 'disconnect' : 'noop_busy',
          subtitleText: '正在释放隧道与系统路由'
        };
      }
      const allowDisconnect: boolean = !isBusy && !isStoppingBusy;
      return {
        hasProfiles: hasProfiles,
        isActiveSession: true,
        canTap: allowDisconnect,
        action: allowDisconnect ? 'disconnect' : 'noop_busy',
        subtitleText: '点击断开连接'
      };
    }

    if (isReattachTimedOut) {
      const allowSafeReset: boolean = !isStoppingBusy;
      return {
        hasProfiles: hasProfiles,
        isActiveSession: true,
        canTap: allowSafeReset,
        action: allowSafeReset ? 'disconnect' : 'noop_busy',
        subtitleText: allowSafeReset ? '核对超时 · 点击安全断开' : '正在重置连接状态…'
      };
    }

    if (!hasProfiles) {
      return {
        hasProfiles: false,
        isActiveSession: false,
        canTap: !isBusy,
        action: isBusy ? 'noop_busy' : 'open_add_profile',
        subtitleText: '请先添加配置'
      };
    }

    let idleSub: string = '点击一键连接';
    if (connectionState === ConnectionState.FAILED) {
      idleSub = '点击重新连接';
    } else if (connectionState === ConnectionState.ACTION_REQUIRED) {
      idleSub = '授权或确认后重新连接';
    }

    return {
      hasProfiles: true,
      isActiveSession: false,
      canTap: !isBusy,
      action: isBusy ? 'noop_busy' : 'connect',
      subtitleText: idleSub
    };
  }
}
