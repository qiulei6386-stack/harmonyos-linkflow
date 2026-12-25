import { ConnectionState } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';

export type NotificationLocale = 'zh-Hans' | 'zh-Hant' | 'en';

export interface NotificationFormatInput {
  state: ConnectionState;
  connectedDurationMs: number;
  rxBytes: number;
  txBytes: number;
  rxRateBps: number;
  txRateBps: number;
  hasTrafficData?: boolean;
  healthHint?: string;
  locale?: NotificationLocale;
  /** When the page saw this, if it is not on the screen: the system freezes it then, and nobody renews the card. */
  seenAtMs?: number;
}

export interface NotificationCardPayload {
  title: string;
  text: string;
  additionalText: string;
  shouldCancel: boolean;
  showDisconnectAction: boolean;
  showReconnectAction: boolean;
  disconnectButtonLabel: string;
  reconnectButtonLabel: string;
}

export class NotificationCardFormatter {
  public static formatDuration(ms: number): string {
    const safeSec: number = ms > 0 ? Math.floor(ms / 1000) : 0;
    const hours: number = Math.floor(safeSec / 3600);
    const mins: number = Math.floor((safeSec % 3600) / 60);
    const secs: number = safeSec % 60;
    return `${hours.toString().padStart(2, '0')}:${mins.toString().padStart(2, '0')}:${secs.toString().padStart(2, '0')}`;
  }

  public static formatBytes(bytes: number): string {
    const b: number = bytes > 0 ? bytes : 0;
    if (b < 1024) {
      return `${b} B`;
    }
    if (b < 1024 * 1024) {
      return `${(b / 1024).toFixed(1)} KB`;
    }
    if (b < 1024 * 1024 * 1024) {
      return `${(b / (1024 * 1024)).toFixed(1)} MB`;
    }
    return `${(b / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }

  public static formatRate(bps: number): string {
    return `${NotificationCardFormatter.formatBytes(bps)}/s`;
  }

  public static formatClock(ms: number): string {
    const d: Date = new Date(ms);
    return `${d.getHours().toString().padStart(2, '0')}:${d.getMinutes().toString().padStart(2, '0')}`;
  }

  public static format(input: NotificationFormatInput): NotificationCardPayload {
    const loc: NotificationLocale = input.locale === 'en' || input.locale === 'zh-Hant' ? input.locale : 'zh-Hans';
    const discLabel: string = loc === 'en' ? 'Disconnect' : (loc === 'zh-Hant' ? '中斷' : '断开');
    const reconLabel: string = loc === 'en' ? 'Reconnect' : (loc === 'zh-Hant' ? '重連' : '重连');

    if (input.state === ConnectionState.DISCONNECTED) {
      return {
        title: loc === 'en' ? 'LinkFlow Disconnected' : (loc === 'zh-Hant' ? 'LinkFlow 未連線' : 'LinkFlow 未连接'),
        text: loc === 'en' ? 'Secure tunnel disconnected' : (loc === 'zh-Hant' ? '安全通道已中斷' : '安全隧道已断开'),
        additionalText: '',
        shouldCancel: true,
        showDisconnectAction: false,
        showReconnectAction: false,
        disconnectButtonLabel: discLabel,
        reconnectButtonLabel: reconLabel
      };
    }

    const hasTraffic: boolean = input.hasTrafficData !== false;
    const dur: string = NotificationCardFormatter.formatDuration(input.connectedDurationMs);
    const upRate: string = NotificationCardFormatter.formatRate(input.txRateBps);
    const downRate: string = NotificationCardFormatter.formatRate(input.rxRateBps);
    const totalTx: string = NotificationCardFormatter.formatBytes(input.txBytes);
    const totalRx: string = NotificationCardFormatter.formatBytes(input.rxBytes);
    const cleanHint: string = input.healthHint !== undefined && input.healthHint.trim().length > 0
      ? ` · ${input.healthHint.trim()}`
      : '';

    let title: string = 'LinkFlow';
    let text: string = '';

    switch (input.state) {
      case ConnectionState.CONNECTED:
        if (loc === 'en') {
          title = `LinkFlow Connected${cleanHint}`;
          text = hasTraffic ? `Duration ${dur} · ↑${upRate} ↓${downRate}` : `Duration ${dur} · Speed: No data`;
        } else if (loc === 'zh-Hant') {
          title = `LinkFlow 已連線${cleanHint}`;
          text = hasTraffic ? `時長 ${dur} · ↑${upRate} ↓${downRate}` : `時長 ${dur} · 速率 暫無資料`;
        } else {
          title = `LinkFlow 已连接${cleanHint}`;
          text = hasTraffic ? `时长 ${dur} · ↑${upRate} ↓${downRate}` : `时长 ${dur} · 速率 暂无数据`;
        }
        break;
      case ConnectionState.CONNECTING:
        title = loc === 'en' ? 'LinkFlow Connecting' : (loc === 'zh-Hant' ? 'LinkFlow 連線中' : 'LinkFlow 连接中');
        text = loc === 'en'
          ? 'Establishing secure VPN connection'
          : (loc === 'zh-Hant' ? '正在建立安全 VPN 連線' : '正在建立安全 VPN 连接');
        break;
      case ConnectionState.DISCONNECTING:
        title = loc === 'en' ? 'LinkFlow Disconnecting' : (loc === 'zh-Hant' ? 'LinkFlow 中斷中' : 'LinkFlow 断开中');
        text = loc === 'en'
          ? 'Disconnecting and releasing network resources'
          : (loc === 'zh-Hant' ? '正在中斷連線並釋放網路資源' : '正在断开连接并释放网络资源');
        break;
      case ConnectionState.RETRYING:
        title = loc === 'en' ? 'LinkFlow Recovering' : (loc === 'zh-Hant' ? 'LinkFlow 重試中' : 'LinkFlow 重试中');
        text = loc === 'en'
          ? 'Waiting for stable network or backoff recovery'
          : (loc === 'zh-Hant' ? '等待網路穩定或退避恢復連線' : '等待网络稳定或退避恢复连接');
        break;
      case ConnectionState.ACTION_REQUIRED:
        title = loc === 'en' ? 'LinkFlow Action Required' : (loc === 'zh-Hant' ? 'LinkFlow 需要操作' : 'LinkFlow 需用户操作');
        text = loc === 'en'
          ? 'Open LinkFlow to check VPN permission or profile'
          : (loc === 'zh-Hant' ? '請進入應用檢查授權或連線設定' : '请进入应用检查授权或连接配置');
        break;
      case ConnectionState.FAILED:
        title = loc === 'en' ? 'LinkFlow Connection Failed' : (loc === 'zh-Hant' ? 'LinkFlow 連線失敗' : 'LinkFlow 连接失败');
        text = loc === 'en'
          ? 'Stopped safely. Tap to inspect diagnostics.'
          : (loc === 'zh-Hant' ? '已安全停止，點擊檢視診斷詳情' : '已安全停止，点击查看诊断详情');
        break;
      default:
        title = `LinkFlow (${input.state})`;
        text = loc === 'en' ? `Duration ${dur}` : (loc === 'zh-Hant' ? `時長 ${dur}` : `时长 ${dur}`);
        break;
    }

    // Lock-screen safe: strictly no server domain/IP, node labels, credentials, or user data.
    let additionalText: string = loc === 'en'
      ? 'Tap to open LinkFlow'
      : (loc === 'zh-Hant' ? '點擊返回 LinkFlow 管理連線' : '点击返回 LinkFlow 管理连接');
    if (input.state === ConnectionState.CONNECTED) {
      if (loc === 'en') {
        additionalText = hasTraffic ? `Total ↑${totalTx} ↓${totalRx}` : 'Total traffic: No data · Tap to open';
      } else if (loc === 'zh-Hant') {
        additionalText = hasTraffic ? `累計 ↑${totalTx} ↓${totalRx}` : '累計流量 暫無資料 · 點擊返回應用';
      } else {
        additionalText = hasTraffic ? `累计 ↑${totalTx} ↓${totalRx}` : '累计流量 暂无数据 · 点击返回应用';
      }
    }

    // The page may have seen this hours ago, and the VPN may have ended since. Only these two last until the page runs again.
    const lasting: boolean = input.state === ConnectionState.FAILED || input.state === ConnectionState.ACTION_REQUIRED;
    if (input.seenAtMs !== undefined && input.seenAtMs > 0 && !lasting) {
      const clock: string = NotificationCardFormatter.formatClock(input.seenAtMs);
      const was: string = title.substring('LinkFlow '.length).split(' · ')[0];
      title = loc === 'en'
        ? `LinkFlow last status: ${was}`
        : (loc === 'zh-Hant' ? `LinkFlow 上次狀態：${was}` : `LinkFlow 上次状态：${was}`);
      text = loc === 'en'
        ? `Updated ${clock}. Tap to check now.`
        : (loc === 'zh-Hant' ? `${clock} 更新，點按查看現在` : `${clock} 更新，点按查看现在`);
      additionalText = '';
    }

    return {
      title: Sanitizer.redactText(title),
      text: Sanitizer.redactText(text),
      additionalText: Sanitizer.redactText(additionalText),
      shouldCancel: false,
      showDisconnectAction: input.state === ConnectionState.CONNECTED ||
        input.state === ConnectionState.CONNECTING ||
        input.state === ConnectionState.RETRYING,
      showReconnectAction: input.state === ConnectionState.CONNECTED ||
        input.state === ConnectionState.FAILED ||
        input.state === ConnectionState.ACTION_REQUIRED ||
        input.state === ConnectionState.RETRYING,
      disconnectButtonLabel: discLabel,
      reconnectButtonLabel: reconLabel
    };
  }

  public static shouldPublishUpdate(
    prevPayload: NotificationCardPayload | null,
    nextPayload: NotificationCardPayload,
    nowMs: number,
    lastPublishedMs: number,
    isScreenActive: boolean,
    minIntervalMs: number = 3000
  ): boolean {
    if (nextPayload.shouldCancel) {
      return prevPayload !== null && !prevPayload.shouldCancel;
    }
    // Always surface genuine state transitions or language changes immediately
    if (
      prevPayload === null ||
      prevPayload.title !== nextPayload.title ||
      prevPayload.disconnectButtonLabel !== nextPayload.disconnectButtonLabel
    ) {
      return true;
    }
    // Zero off-screen churn when lock screen / display is off
    if (!isScreenActive) {
      return false;
    }
    if (nowMs - lastPublishedMs < minIntervalMs) {
      return false;
    }
    return prevPayload.text !== nextPayload.text ||
      prevPayload.additionalText !== nextPayload.additionalText;
  }
}
