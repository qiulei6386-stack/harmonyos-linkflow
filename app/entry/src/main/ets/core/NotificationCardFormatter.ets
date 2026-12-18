import { ConnectionState } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';

export interface NotificationFormatInput {
  state: ConnectionState;
  connectedDurationMs: number;
  rxBytes: number;
  txBytes: number;
  rxRateBps: number;
  txRateBps: number;
  hasTrafficData?: boolean;
  healthHint?: string;
}

export interface NotificationCardPayload {
  title: string;
  text: string;
  additionalText: string;
  shouldCancel: boolean;
  showDisconnectAction: boolean;
  showReconnectAction: boolean;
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

  public static format(input: NotificationFormatInput): NotificationCardPayload {
    if (input.state === ConnectionState.DISCONNECTED) {
      return {
        title: 'LinkFlow 未连接',
        text: '安全隧道已断开',
        additionalText: '',
        shouldCancel: true,
        showDisconnectAction: false,
        showReconnectAction: false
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
        title = `LinkFlow 已连接${cleanHint}`;
        text = hasTraffic ? `时长 ${dur} · ↑${upRate} ↓${downRate}` : `时长 ${dur} · 速率 暂无数据`;
        break;
      case ConnectionState.CONNECTING:
        title = 'LinkFlow 连接中';
        text = '正在建立系统 VPN 与网络核心';
        break;
      case ConnectionState.DISCONNECTING:
        title = 'LinkFlow 断开中';
        text = '正在回收 TUN 与网络资源';
        break;
      case ConnectionState.RETRYING:
        title = 'LinkFlow 重试中';
        text = '等待网络稳定或退避恢复连接';
        break;
      case ConnectionState.ACTION_REQUIRED:
        title = 'LinkFlow 需用户操作';
        text = '请进入应用检查授权或连接配置';
        break;
      case ConnectionState.FAILED:
        title = 'LinkFlow 连接失败';
        text = '已安全停止，点击查看诊断详情';
        break;
      default:
        title = `LinkFlow (${input.state})`;
        text = `时长 ${dur}`;
        break;
    }

    // Lock-screen safe: strictly no server domain/IP, node labels, credentials, or user data.
    let additionalText: string = '点击返回 LinkFlow 管理连接';
    if (input.state === ConnectionState.CONNECTED) {
      additionalText = hasTraffic ? `累计 ↑${totalTx} ↓${totalRx}` : '累计流量 暂无数据 · 点击返回应用';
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
        input.state === ConnectionState.RETRYING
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
    // Always surface genuine state transitions immediately
    if (prevPayload === null || prevPayload.title !== nextPayload.title) {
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
