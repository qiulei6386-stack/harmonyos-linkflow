import { notificationManager } from '@kit.NotificationKit';
import { wantAgent } from '@kit.AbilityKit';
import type { WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationCardFormatter } from './NotificationCardFormatter';
import type { NotificationCardPayload, NotificationFormatInput } from './NotificationCardFormatter';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowNotify';
export const LINKFLOW_NOTIFICATION_ID: number = 26001;
export const PENDING_NOTIFICATION_ACTION_KEY: string = 'linkflowPendingNotificationAction';

export interface NotificationPublishStatus {
  permissionGranted: boolean;
  active: boolean;
  lastErrorCode: number;
  statusNote: string;
}

export class ConnectionNotificationService {
  private readonly bundleName: string;
  private lastPayload: NotificationCardPayload | null = null;
  private lastPublishedMs: number = 0;
  private permissionRestricted: boolean = false;
  private lastErrorCode: number = 0;
  private note: string = '尚未发布通知栏状态卡片';
  private cachedOpenAgent: WantAgent | null = null;
  private cachedDisconnectAgent: WantAgent | null = null;
  private cachedReconnectAgent: WantAgent | null = null;

  public constructor(bundleName: string) {
    this.bundleName = bundleName;
  }

  public getStatus(): NotificationPublishStatus {
    return {
      permissionGranted: !this.permissionRestricted,
      active: this.lastPayload !== null && !this.lastPayload.shouldCancel,
      lastErrorCode: this.lastErrorCode,
      statusNote: this.note
    };
  }

  public async updateCard(input: NotificationFormatInput, isScreenActive: boolean): Promise<void> {
    const payload: NotificationCardPayload = NotificationCardFormatter.format(input);
    const nowMs: number = Date.now();
    if (!NotificationCardFormatter.shouldPublishUpdate(
      this.lastPayload,
      payload,
      nowMs,
      this.lastPublishedMs,
      isScreenActive,
      3000
    )) {
      return;
    }

    if (payload.shouldCancel) {
      await this.cancelCard();
      this.lastPayload = payload;
      this.lastPublishedMs = nowMs;
      return;
    }

    try {
      const enabled: boolean = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        this.permissionRestricted = true;
        this.note = '通知权限未开启：已降级保留应用内控制';
        return;
      }
      this.permissionRestricted = false;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.lastErrorCode = error.code ?? -1;
      this.permissionRestricted = true;
      this.note = `检查通知权限失败 code=${this.lastErrorCode}：保留应用内控制`;
      return;
    }

    const request: notificationManager.NotificationRequest = {
      id: LINKFLOW_NOTIFICATION_ID,
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      isAlertOnce: true, // no sound for each new figure
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: payload.title,
          text: payload.text,
          additionalText: payload.additionalText
        }
      }
    };

    const mainAgent: WantAgent | null = await this.getOrCreateActionWantAgent('open', 100);
    if (mainAgent !== null) {
      request.wantAgent = mainAgent;
    }

    const buttons: Array<notificationManager.NotificationActionButton> = [];
    if (payload.showDisconnectAction) {
      const discAgent: WantAgent | null = await this.getOrCreateActionWantAgent('disconnect', 101);
      if (discAgent !== null) {
        buttons.push({
          title: payload.disconnectButtonLabel,
          wantAgent: discAgent
        });
      }
    }
    if (payload.showReconnectAction) {
      const reconAgent: WantAgent | null = await this.getOrCreateActionWantAgent('reconnect', 102);
      if (reconAgent !== null) {
        buttons.push({
          title: payload.reconnectButtonLabel,
          wantAgent: reconAgent
        });
      }
    }
    if (buttons.length > 0) {
      request.actionButtons = buttons;
    }

    try {
      await notificationManager.publish(request);
      this.lastPayload = payload;
      this.lastPublishedMs = nowMs;
      this.lastErrorCode = 0;
      this.note = `通知卡片已更新 (${payload.title})`;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.lastErrorCode = error.code ?? -1;
      this.note = `发布通知失败 code=${this.lastErrorCode}：保留应用内控制`;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'notificationManager.publish failed code=%{public}d', this.lastErrorCode);
    }
  }

  public async cancelCard(): Promise<void> {
    try {
      await notificationManager.cancel(LINKFLOW_NOTIFICATION_ID);
      this.lastPayload = null;
      this.lastErrorCode = 0;
      this.note = '已清理通知栏连接卡片';
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.lastErrorCode = error.code ?? -1;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'notificationManager.cancel failed code=%{public}d', this.lastErrorCode);
    }
  }

  private async getOrCreateActionWantAgent(action: string, requestCode: number): Promise<WantAgent | null> {
    if (action === 'open' && this.cachedOpenAgent !== null) {
      return this.cachedOpenAgent;
    }
    if (action === 'disconnect' && this.cachedDisconnectAgent !== null) {
      return this.cachedDisconnectAgent;
    }
    if (action === 'reconnect' && this.cachedReconnectAgent !== null) {
      return this.cachedReconnectAgent;
    }
    const created: WantAgent | null = await this.createActionWantAgent(action, requestCode);
    if (created !== null) {
      if (action === 'open') {
        this.cachedOpenAgent = created;
      } else if (action === 'disconnect') {
        this.cachedDisconnectAgent = created;
      } else if (action === 'reconnect') {
        this.cachedReconnectAgent = created;
      }
    }
    return created;
  }

  private async createActionWantAgent(action: string, requestCode: number): Promise<WantAgent | null> {
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: this.bundleName,
            abilityName: 'EntryAbility',
            parameters: {
              linkflowNotificationAction: action
            }
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: requestCode,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (_err) {
      return null;
    }
  }
}
