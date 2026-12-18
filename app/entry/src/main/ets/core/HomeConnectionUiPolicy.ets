import { ConnectionState } from '../common/ProbeModels';

export type HomePrimaryAction = 'disconnect' | 'connect' | 'open_add_profile' | 'noop_busy';

export interface HomePrimaryButtonState {
  hasProfiles: boolean;
  isActiveSession: boolean;
  action: HomePrimaryAction;
  subtitleText: string;
}

/**
 * Pure UI policy governing the Home tab's primary circular connect/disconnect button.
 * Guarantees two strict invariants:
 * 1. `hasProfiles` is ALWAYS derived from the unfiltered total profile count (`totalProfileCount > 0`),
 *    NEVER from a search-filtered list length in the Profiles tab.
 * 2. When a session is active (CONNECTED, CONNECTING, RETRYING, DISCONNECTING), disconnect/stop
 *    is NEVER blocked even if `totalProfileCount === 0`.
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
    isBusy: boolean
  ): HomePrimaryButtonState {
    const hasProfiles: boolean = totalProfileCount > 0;
    const active: boolean = HomeConnectionUiPolicy.isActiveOrTransitioning(connectionState);

    if (active) {
      let activeSub: string = '点击断开连接';
      if (connectionState === ConnectionState.CONNECTING) {
        activeSub = '正在建立 VPN 与核心（点击可取消）';
      } else if (connectionState === ConnectionState.DISCONNECTING) {
        activeSub = '正在释放隧道资源';
      } else if (connectionState === ConnectionState.RETRYING) {
        activeSub = isPhysicalOnline ? '正在受限退避重连（点击可停止）' : '等待物理网络恢复（点击可停止）';
      }
      return {
        hasProfiles: hasProfiles,
        isActiveSession: true,
        action: isBusy ? 'noop_busy' : 'disconnect',
        subtitleText: activeSub
      };
    }

    if (!hasProfiles) {
      return {
        hasProfiles: false,
        isActiveSession: false,
        action: isBusy ? 'noop_busy' : 'open_add_profile',
        subtitleText: '请先添加配置'
      };
    }

    let idleSub: string = '点击一键连接';
    if (connectionState === ConnectionState.FAILED) {
      idleSub = '点击重新连接';
    } else if (connectionState === ConnectionState.ACTION_REQUIRED) {
      idleSub = '点击查看所需操作';
    }

    return {
      hasProfiles: true,
      isActiveSession: false,
      action: isBusy ? 'noop_busy' : 'connect',
      subtitleText: idleSub
    };
  }
}
