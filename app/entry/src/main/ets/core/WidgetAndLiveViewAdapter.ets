import { ConnectionState } from '../common/ProbeModels';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from './LocaleManager';

export type QuickSurfaceActionKind = 'connect' | 'disconnect' | 'reconnect' | 'open_app';

export interface DesktopWidgetCardData {
  state: ConnectionState;
  isVerifying: boolean;
  title: string;
  statusText: string;
  scopeSummary: string;
  durationText: string;
  primaryAction: QuickSurfaceActionKind;
  primaryActionLabel: string;
  updatedAtMs: number;
  deviceVerificationStatus: 'pending_deveco26_device_test';
}

export interface LiveViewStatusPayload {
  supportedOnDevice: boolean;
  permissionGranted: boolean;
  shouldDisplayLiveView: boolean;
  fallbackToStandardNotification: boolean;
  title: string;
  subtitle: string;
  actionKind: QuickSurfaceActionKind;
  actionLabel: string;
  disclosureNoteZh: string;
}

export interface QuickSurfaceInput {
  state: ConnectionState;
  isVerifying: boolean;
  hasVerifiedReceipt: boolean;
  scopeCompactTag: string;
  connectedDurationMs: number;
  locale: ResolvedAppLocale;
  liveViewApiAvailable: boolean;
  liveViewPermissionGranted: boolean;
}

/**
 * Pure, testable adapter producing Desktop Form Card & HarmonyOS Live View state payloads
 * directly from the verified connection state & scope receipt (NEVER fabricates connected state
 * while verifying or disconnected, and gracefully degrades to standard notification + in-app entry
 * whenever Live View permission/API is unavailable on a device).
 *
 * NOTE: ArkUI FormExtensionAbility & Live View Kit visual rendering require local DevEco Studio 26
 * SDK compilation and real-device verification.
 */
export class WidgetAndLiveViewAdapter {
  public static formatDurationShort(ms: number): string {
    const sec: number = ms > 0 ? Math.floor(ms / 1000) : 0;
    const h: number = Math.floor(sec / 3600);
    const m: number = Math.floor((sec % 3600) / 60);
    const s: number = sec % 60;
    const pad = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
    return `${pad(h)}:${pad(m)}:${pad(s)}`;
  }

  public static buildDesktopWidgetData(input: QuickSurfaceInput, nowMs: number = Date.now()): DesktopWidgetCardData {
    const l: LocalizedStringsBundle = LocaleManager.getBundle(input.locale);
    const isLiveConnected: boolean = !input.isVerifying && input.state === ConnectionState.CONNECTED;

    let statusText: string = l.statusDisconnected;
    let primaryAction: QuickSurfaceActionKind = 'connect';
    let primaryActionLabel: string = l.connectAction;

    if (input.isVerifying) {
      statusText = l.statusVerifying;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (isLiveConnected) {
      statusText = input.hasVerifiedReceipt ? l.statusConnected : l.splitUnverifiedRecheck;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (input.state === ConnectionState.CONNECTING) {
      statusText = l.statusConnecting;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (input.state === ConnectionState.DISCONNECTING) {
      statusText = l.statusDisconnecting;
      primaryAction = 'open_app';
      primaryActionLabel = l.statusDisconnecting;
    } else if (input.state === ConnectionState.RETRYING) {
      statusText = l.statusRetrying;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (input.state === ConnectionState.ACTION_REQUIRED) {
      statusText = l.statusActionRequired;
      primaryAction = 'open_app';
      primaryActionLabel = l.recheckAction;
    } else if (input.state === ConnectionState.FAILED) {
      statusText = l.statusFailed;
      primaryAction = 'reconnect';
      primaryActionLabel = l.notifReconnectBtn;
    }

    const cleanScope: string = input.scopeCompactTag.trim().length > 0
      ? input.scopeCompactTag.trim()
      : l.splitAutoModeDesc;

    return {
      state: input.isVerifying ? ConnectionState.CONNECTING : input.state,
      isVerifying: input.isVerifying,
      title: 'LinkFlow',
      statusText: statusText,
      scopeSummary: isLiveConnected && !input.hasVerifiedReceipt ? l.splitUnverifiedRecheck : cleanScope,
      durationText: isLiveConnected ? WidgetAndLiveViewAdapter.formatDurationShort(input.connectedDurationMs) : '--:--:--',
      primaryAction: primaryAction,
      primaryActionLabel: primaryActionLabel,
      updatedAtMs: nowMs,
      deviceVerificationStatus: 'pending_deveco26_device_test'
    };
  }

  public static buildLiveViewPayload(input: QuickSurfaceInput): LiveViewStatusPayload {
    const widget: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData(input);
    const activeSession: boolean = input.isVerifying ||
      input.state === ConnectionState.CONNECTED ||
      input.state === ConnectionState.CONNECTING ||
      input.state === ConnectionState.RETRYING ||
      input.state === ConnectionState.DISCONNECTING;
    const canShowLiveView: boolean = activeSession && input.liveViewApiAvailable && input.liveViewPermissionGranted;

    let disclosure: string = '实况窗需系统实况窗权限与真机适配验证；不可用时自动保留标准通知与应用内控制入口。';
    if (!input.liveViewApiAvailable) {
      disclosure = '当前系统或设备未提供实况窗接口，已自动降级为标准通知栏卡片与应用内控制入口。';
    } else if (!input.liveViewPermissionGranted) {
      disclosure = '尚未授予实况窗或通知权限，可继续使用应用内连接与分流控制。';
    }

    return {
      supportedOnDevice: input.liveViewApiAvailable,
      permissionGranted: input.liveViewPermissionGranted,
      shouldDisplayLiveView: canShowLiveView,
      fallbackToStandardNotification: activeSession && !canShowLiveView,
      title: `${widget.title} · ${widget.statusText}`,
      subtitle: widget.scopeSummary,
      actionKind: widget.primaryAction,
      actionLabel: widget.primaryActionLabel,
      disclosureNoteZh: disclosure
    };
  }
}
