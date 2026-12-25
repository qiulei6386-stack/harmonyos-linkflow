import { ConnectionState, Stage1ProbePhase } from '../common/ProbeModels';
import type { LocalizedStringsBundle } from './LocaleManager';
import type { VpnLossCause } from './VpnLossTracker';

/** What the runtime sync already read, for the diagnostics summary. */
export interface HomeDiagnosticsInput {
  state: ConnectionState;
  errorCode: string;
  verifyingReattach: boolean;
  reattachTimedOut: boolean;
  coreRunning: boolean;
  probePhase: Stage1ProbePhase;
  authorizationGranted: boolean;
  notificationActive: boolean;
  notificationPermissionGranted: boolean;
}

export interface HomeDiagnosticsView {
  serviceStatusText: string;
  serviceStatusHealthy: boolean;
  authStatusText: string;
  authStatusGranted: boolean;
  notificationStatusText: string;
}

/** A session that ended without this app ending it. */
export interface HomeVpnLossInput {
  cause: VpnLossCause;
  timeText: string;
  /** The page has already shown exactly this; it may have moved on to another message since. */
  alreadyShown: boolean;
}

/** A VPN that the system ended for memory and that comes back, or has come back, by itself. */
export interface HomeVpnReturnInput {
  timeText: string;
  connected: boolean;
  /** As above. */
  alreadyShown: boolean;
}

/** The runtime state plus the home feedback currently shown. */
export interface HomeFeedbackInput {
  state: ConnectionState;
  errorCode: string;
  errorMessage: string;
  reattachTimedOut: boolean;
  shownIsError: boolean;
  shownActionKind: string;
  shownSecondaryActionKind: string;
  vpnLoss?: HomeVpnLossInput | null;
  vpnReturn?: HomeVpnReturnInput | null;
}

export type HomeFeedbackDirectiveKind = 'set' | 'clear' | 'keep';

export interface HomeFeedbackDirective {
  kind: HomeFeedbackDirectiveKind;
  message: string;
  isError: boolean;
  actionLabel: string;
  actionKind: string;
  secondaryActionLabel: string;
  secondaryActionKind: string;
}

/**
 * Pure state-to-presentation mapping for the home screen's runtime feedback and the diagnostics summary.
 * It decides texts, flags and actions only; the page applies them. No storage, no timers, no connection
 * calls, so wording changes here cannot change connection, recovery or power behaviour.
 */
export class HomeRuntimePresenter {
  /** Messages without a key of their own: the VPN is coming back, and it is back. */
  public static readonly RETURNING: string = 'vpn_returning';
  public static readonly RETURNED: string = 'vpn_returned';

  public static diagnostics(input: HomeDiagnosticsInput): HomeDiagnosticsView {
    let serviceText: string;
    let serviceHealthy: boolean;
    if (input.verifyingReattach) {
      serviceText = '正在核对连接';
      serviceHealthy = true;
    } else if (input.reattachTimedOut) {
      serviceText = '核对超时未确认';
      serviceHealthy = false;
    } else if (input.state === ConnectionState.CONNECTED) {
      serviceText = input.coreRunning ? '运行中' : '状态同步中';
      serviceHealthy = input.coreRunning;
    } else if (input.state === ConnectionState.CONNECTING || input.state === ConnectionState.RETRYING) {
      serviceText = '建立/恢复中';
      serviceHealthy = true;
    } else if (input.state === ConnectionState.FAILED || input.state === ConnectionState.ACTION_REQUIRED) {
      serviceText = '异常需检查';
      serviceHealthy = false;
    } else {
      serviceText = '空闲待命';
      serviceHealthy = true;
    }

    let authText: string;
    let authGranted: boolean;
    if (input.probePhase === Stage1ProbePhase.AUTH_DENIED || input.errorCode === 'AUTH_DENIED') {
      authText = '已拒绝授权';
      authGranted = false;
    } else if (input.authorizationGranted || input.state === ConnectionState.CONNECTED) {
      authText = '已授权';
      authGranted = true;
    } else {
      authText = '待首次授权';
      authGranted = false;
    }

    let notificationText: string;
    if (input.notificationActive) {
      notificationText = '已发布（支持断开/重连）';
    } else if (!input.notificationPermissionGranted) {
      notificationText = '未授通知权限（已降级）';
    } else {
      notificationText = '空闲未发布';
    }

    return {
      serviceStatusText: serviceText,
      serviceStatusHealthy: serviceHealthy,
      authStatusText: authText,
      authStatusGranted: authGranted,
      notificationStatusText: notificationText
    };
  }

  /**
   * Clear user-facing feedback on revocation, timeout or failure (raw codes stay in the diagnostics log).
   * `bundle` is read only for the message that needs a localized text.
   */
  public static feedback(input: HomeFeedbackInput, bundle: () => LocalizedStringsBundle): HomeFeedbackDirective {
    const back: HomeVpnReturnInput | null = input.vpnReturn ?? null;
    if (back !== null) {
      if (back.alreadyShown) {
        return HomeRuntimePresenter.directive('keep', '', false, '', '', '', '');
      }
      const texts: LocalizedStringsBundle = bundle();
      const text: string = back.connected ? texts.homeVpnLossReconnected : texts.homeVpnLossReconnecting;
      return HomeRuntimePresenter.directive('set', text.split('{time}').join(back.timeText), false, '',
        back.connected ? HomeRuntimePresenter.RETURNED : HomeRuntimePresenter.RETURNING, '', '');
    }
    if (input.reattachTimedOut && input.state === ConnectionState.ACTION_REQUIRED) {
      const timeoutMsg: string = input.errorMessage.length > 0
        ? input.errorMessage
        : '多次核对仍无法确认系统 VPN 状态，暂未标记为已连接。可点击重新核对或安全断开重置。';
      return HomeRuntimePresenter.set(timeoutMsg, '重新核对', 'reverify_connection', '安全断开', 'safe_disconnect');
    }
    if (input.state === ConnectionState.ACTION_REQUIRED && input.errorCode === 'ERR_RECONNECT_CONTEXT_MISSING') {
      return HomeRuntimePresenter.set(input.errorMessage, '安全断开', 'safe_disconnect', '', '');
    }
    if (input.state === ConnectionState.ACTION_REQUIRED && input.errorMessage.length > 0) {
      const toSplit: boolean = input.errorCode === 'ERR_SCOPE_CONFIRMATION_REQUIRED';
      return HomeRuntimePresenter.set(
        input.errorMessage,
        toSplit ? '前往应用分流确认' : '重新连接',
        toSplit ? 'open_split' : 'retry_connect',
        '',
        ''
      );
    }
    if (input.state === ConnectionState.FAILED && input.errorCode === 'ERR_RECOVERY_TERMINAL_L4') {
      // Same-node recovery gave up (also what a cold start finds after the app was closed): plain words
      // and one action instead of the extension's technical reason.
      const texts: LocalizedStringsBundle = bundle();
      return HomeRuntimePresenter.set(texts.homeRecoveryExhausted, texts.homeRetryConnectAction, 'retry_connect', '', '');
    }
    if (input.state === ConnectionState.FAILED && input.errorCode === 'ERR_START_REFUSED') {
      const texts: LocalizedStringsBundle = bundle();
      return HomeRuntimePresenter.set(texts.homeStartRefused, texts.homeRetryConnectAction, 'retry_connect', '', '');
    }
    const systemCode: number = input.state === ConnectionState.FAILED
      ? HomeRuntimePresenter.systemVpnErrorCode(input.errorCode)
      : 0;
    if (systemCode !== 0) {
      // 2203002: the system already holds a VPN, an earlier session it has not released or another app's; which one
      // cannot be known here, and nothing was closed. 2200003: an internal system error that alone proves neither a
      // leftover session nor missing IPv6 support. Plain words in the UI language; the raw reason stays in the log.
      const texts: LocalizedStringsBundle = bundle();
      return HomeRuntimePresenter.set(
        systemCode === 2203002 ? texts.homeVpnAlreadyActive : texts.homeVpnSystemError,
        texts.homeRetryConnectAction, 'retry_connect', '', ''
      );
    }
    const loss: HomeVpnLossInput | null = input.vpnLoss ?? null;
    const noReturn: boolean = input.shownActionKind === HomeRuntimePresenter.RETURNING;
    if (loss !== null && (input.state === ConnectionState.DISCONNECTED ? (!loss.alreadyShown || noReturn)
      : input.state === ConnectionState.FAILED && input.errorCode === 'SERVICE_RECLAIMED')) {
      const texts: LocalizedStringsBundle = bundle();
      return HomeRuntimePresenter.set(
        HomeRuntimePresenter.vpnLossText(loss.cause, texts).split('{time}').join(loss.timeText),
        texts.homeRetryConnectAction, 'retry_connect', '', ''
      );
    }
    if (input.state === ConnectionState.FAILED && input.errorMessage.length > 0) {
      return HomeRuntimePresenter.set(input.errorMessage, '重新连接', 'retry_connect', '', '');
    }
    if (
      noReturn ||
      (input.state !== ConnectionState.CONNECTED && input.shownActionKind === HomeRuntimePresenter.RETURNED) ||
      (input.state === ConnectionState.CONNECTED && input.shownIsError) ||
      (input.state === ConnectionState.DISCONNECTED &&
        (input.shownActionKind === 'reverify_connection' || input.shownActionKind === 'safe_disconnect' ||
          input.shownSecondaryActionKind === 'safe_disconnect'))
    ) {
      return HomeRuntimePresenter.directive('clear', '', false, '', '', '', '');
    }
    return HomeRuntimePresenter.directive('keep', '', false, '', '', '', '');
  }

  /**
   * The system VPN error behind a failed start, from the controller's code (`VPN_<code>` when the extension named no
   * core error), or 0. Only the two codes with their own wording are recognized.
   */
  public static systemVpnErrorCode(errorCode: string): number {
    const match: RegExpExecArray | null = /^(?:VPN_)?(2203002|2200003)$/.exec(errorCode.trim());
    return match !== null ? Number(match[1]) : 0;
  }

  /** Only a matching system notice may name memory, the system or a crash as the reason. */
  private static vpnLossText(cause: VpnLossCause, texts: LocalizedStringsBundle): string {
    switch (cause) {
      case 'low_memory':
        return texts.homeVpnLossLowMemory;
      case 'system_ended':
        return texts.homeVpnLossSystem;
      case 'crash':
        return texts.homeVpnLossCrash;
      case 'ended_outside':
        return texts.homeVpnLossOutside;
      default:
        return texts.homeVpnLossUnknown;
    }
  }

  private static set(
    message: string,
    actionLabel: string,
    actionKind: string,
    secondaryActionLabel: string,
    secondaryActionKind: string
  ): HomeFeedbackDirective {
    return HomeRuntimePresenter.directive('set', message, true, actionLabel, actionKind, secondaryActionLabel, secondaryActionKind);
  }

  private static directive(
    kind: HomeFeedbackDirectiveKind,
    message: string,
    isError: boolean,
    actionLabel: string,
    actionKind: string,
    secondaryActionLabel: string,
    secondaryActionKind: string
  ): HomeFeedbackDirective {
    return {
      kind: kind,
      message: message,
      isError: isError,
      actionLabel: actionLabel,
      actionKind: actionKind,
      secondaryActionLabel: secondaryActionLabel,
      secondaryActionKind: secondaryActionKind
    };
  }
}
