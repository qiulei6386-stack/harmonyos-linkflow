import { common, wantAgent } from '@kit.AbilityKit';
import type { WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import type { BackgroundKeepReport, BackgroundKeepState, BackgroundKeepType, BackgroundKeepWish } from '../common/ProbeModels';

// The system ends a transfer whose notice says nothing new for ten minutes.
const NOTICE_EVERY_MS: number = 5 * 60 * 1000;
// Its bar fills in the half hour between two runs of the traffic (KeepTraffic).
const BAR_MS: number = 30 * 60 * 1000;
// A VPN that is lost may soon be back, and a page in the background cannot ask for a new task.
const LINGER_MS: number = 2 * 60 * 1000;

/**
 * The long-running task of the system that LinkFlow's own process holds while the VPN is connected.
 *
 * Without one the system freezes this process soon after the page is hidden, and when memory runs short the VPN process it
 * holds on to (VpnProcessLink) goes before ordinary apps in the background. With one this process goes on, both rank behind
 * those apps, and a VPN that the system has ended can be started again from here. It is no promise that nothing is ended.
 *
 * The computing type comes first, and nothing has to be done for it. Only a system that refuses it is asked for a data
 * transfer, whose notice has to be renewed every five minutes. Huawei expects 16 kB/s at least once a minute of one, so the
 * system may still suspend it. The 15 KB every half hour do not depend on the task: the VPN process makes them (KeepTraffic).
 *
 * It is asked for once per occasion, in front only: a connection begins, LinkFlow is opened, the switch is turned on. The
 * system shows a notice as long as it runs. Removing that ends the task, and it is not asked for again before the next
 * occasion. Whoever wants no notice at all does without the task (ConnectionController.setBackgroundKeep).
 */
export class BackgroundKeepService {
  private readonly context: common.UIAbilityContext;
  private readonly bundleName: string;
  private readonly note: (code: number, message: string) => void;
  private readonly onChange: () => void;
  private state: BackgroundKeepState = 'idle';
  private type: BackgroundKeepType = 'none';
  private occasion: number = 1;
  private askedOn: number = 0;
  // An answer to a request that was given up carries an older number.
  private turn: number = 0;
  private taskId: number = -1;
  private noticeId: number = -1;
  private listening: boolean = false;
  // Cancellation can precede the answer carrying the ID. Only keep events for this pending start.
  private readonly earlyCancellations: Map<number, backgroundTaskManager.ContinuousTaskCancelInfo> =
    new Map<number, backgroundTaskManager.ContinuousTaskCancelInfo>();
  private lingerTimer: number = -1;
  private timer: number = -1;
  private noticeText: string = '';
  private asks: number = 0;
  private suspensions: number = 0;
  private removals: number = 0;
  private cancellations: number = 0;
  private lastCode: number = 0;
  private lastReason: number = 0;
  private changedAtMs: number = 0;
  private barFromMs: number = 0;

  private readonly onCancel: (info: backgroundTaskManager.ContinuousTaskCancelInfo) => void = (
    info: backgroundTaskManager.ContinuousTaskCancelInfo
  ): void => {
    if (this.state === 'asking' && this.taskId < 0) {
      this.earlyCancellations.set(info.id, info);
      return;
    }
    if (info.id !== this.taskId || this.taskId < 0) {
      return;
    }
    const byUser: boolean = info.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL;
    this.removals += byUser ? 1 : 0;
    this.cancellations += byUser ? 0 : 1;
    this.lastReason = info.detailedReason ?? info.reason;
    this.forget();
    this.become(byUser ? 'removed' : 'cancelled', this.lastReason);
  };

  private readonly onSuspend: (info: backgroundTaskManager.ContinuousTaskSuspendInfo) => void = (
    info: backgroundTaskManager.ContinuousTaskSuspendInfo
  ): void => {
    if (info.continuousTaskId !== this.taskId || !info.suspendState || this.state !== 'held') {
      return;
    }
    this.suspensions += 1;
    this.lastReason = info.suspendReason;
    this.stopTimer();
    this.become('suspended', this.lastReason);
  };

  private readonly onActive: (info: backgroundTaskManager.ContinuousTaskActiveInfo) => void = (
    info: backgroundTaskManager.ContinuousTaskActiveInfo
  ): void => {
    if (info.id === this.taskId && this.state === 'suspended') {
      this.become('held', 0);
      this.startTimer();
    }
  };

  public constructor(
    context: common.UIAbilityContext,
    bundleName: string,
    note: (code: number, message: string) => void,
    onChange: () => void
  ) {
    this.context = context;
    this.bundleName = bundleName;
    this.note = note;
    this.onChange = onChange;
  }

  /** What the notice of a transfer says, in the user's language. */
  public setNoticeText(text: string): void {
    this.noticeText = text;
  }

  /** From now on it may be asked for once more, whatever became of the last one. */
  public newOccasion(): void {
    this.occasion += 1;
  }

  /** Called whenever the connection may have changed. */
  public follow(wish: BackgroundKeepWish, inFront: boolean, newOccasion: boolean = false): void {
    if (newOccasion) {
      this.newOccasion();
    }
    if (wish === 'release') {
      this.release();
      return;
    }
    const running: boolean = this.state === 'asking' || this.state === 'held' || this.state === 'suspended';
    if (wish === 'linger') {
      if (running && this.lingerTimer < 0) {
        this.lingerTimer = setTimeout(() => this.release(), LINGER_MS);
      }
      return;
    }
    this.stopLingering();
    if (!running && inFront && this.askedOn !== this.occasion) {
      this.askedOn = this.occasion;
      void this.ask();
    }
  }

  public release(): void {
    this.stopLingering();
    if (this.state === 'idle') {
      return;
    }
    const id: number = this.taskId;
    this.forget();
    this.end(id);
    this.become('idle', 0);
  }

  public dispose(): void {
    this.release();
    if (this.listening) {
      this.listening = false;
      this.unlisten();
    }
  }

  public report(): BackgroundKeepReport {
    return {
      state: this.state,
      type: this.type,
      changedAtMs: this.changedAtMs,
      asks: this.asks,
      suspensions: this.suspensions,
      removals: this.removals,
      cancellations: this.cancellations,
      lastCode: this.lastCode,
      lastReason: this.lastReason
    };
  }

  private async ask(): Promise<void> {
    this.turn += 1;
    const turn: number = this.turn;
    this.asks += 1;
    this.become('asking', 0);
    if (!this.listen()) {
      this.become('refused', this.lastCode);
      return;
    }
    const opens: WantAgent | null = await this.openingLinkFlow();
    const types: Array<BackgroundKeepType> = ['computing', 'transfer'];
    for (let i = 0; i < types.length && opens !== null && turn === this.turn; i++) {
      this.earlyCancellations.clear();
      const task: backgroundTaskManager.ContinuousTaskNotification | null = await this.start(types[i], opens);
      if (task !== null) {
        const id: number = task.continuousTaskId ?? -1;
        if (turn !== this.turn) {
          this.end(id); // it is not wanted any more
          return;
        }
        this.taskId = id;
        this.noticeId = task.notificationId;
        this.type = types[i];
        const cancelled: backgroundTaskManager.ContinuousTaskCancelInfo | undefined = this.earlyCancellations.get(id);
        this.earlyCancellations.clear();
        if (cancelled !== undefined) {
          this.onCancel(cancelled);
          return;
        }
        this.barFromMs = Date.now();
        this.become('held', 0);
        this.startTimer();
        return;
      }
    }
    if (turn === this.turn) {
      this.earlyCancellations.clear();
      this.become('refused', this.lastCode);
    }
  }

  private async start(
    type: BackgroundKeepType,
    opens: WantAgent
  ): Promise<backgroundTaskManager.ContinuousTaskNotification | null> {
    const transfer: boolean = type === 'transfer';
    try {
      const request: backgroundTaskManager.ContinuousTaskRequest = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = [transfer
        ? backgroundTaskManager.BackgroundTaskMode.MODE_DATA_TRANSFER
        : backgroundTaskManager.BackgroundTaskMode.MODE_TASK_KEEPING];
      request.backgroundTaskSubmodes = [transfer
        ? backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_LIVE_VIEW_NOTIFICATION
        : backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
      request.wantAgent = opens;
      return await backgroundTaskManager.startBackgroundRunning(this.context, request);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.lastCode = error.code ?? -1;
      this.note(this.lastCode, `[ui] background_keep ${type} refused`);
      return null;
    }
  }

  private async openingLinkFlow(): Promise<WantAgent | null> {
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: this.bundleName, abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.lastCode = error.code ?? -1;
      return null;
    }
  }

  // Whoever listens for a suspension gets one where the system would otherwise end the task at its first complaint.
  private listen(): boolean {
    if (this.listening) {
      return true;
    }
    try {
      backgroundTaskManager.on('continuousTaskCancel', this.onCancel);
      backgroundTaskManager.on('continuousTaskSuspend', this.onSuspend);
      backgroundTaskManager.on('continuousTaskActive', this.onActive);
      this.listening = true;
      return true;
    } catch (err) {
      this.unlisten();
      const error: BusinessError = err as BusinessError;
      this.lastCode = error.code ?? -1;
      this.note(this.lastCode, '[ui] background_keep events refused');
      return false;
    }
  }

  private unlisten(): void {
    // Each unsubscribe is independent when registration stopped partway through.
    try {
      backgroundTaskManager.off('continuousTaskCancel', this.onCancel);
    } catch (_err) {}
    try {
      backgroundTaskManager.off('continuousTaskSuspend', this.onSuspend);
    } catch (_err) {}
    try {
      backgroundTaskManager.off('continuousTaskActive', this.onActive);
    } catch (_err) {}
  }

  private end(id: number): void {
    if (id < 0) {
      return;
    }
    try {
      backgroundTaskManager.stopBackgroundRunning(this.context, id).catch((_err: BusinessError) => {
        // The system has ended it already.
      });
    } catch (_err) {
      // The same.
    }
  }

  private forget(): void {
    this.turn += 1;
    this.earlyCancellations.clear();
    this.taskId = -1;
    this.noticeId = -1;
    this.stopTimer();
  }

  private become(state: BackgroundKeepState, code: number): void {
    this.state = state;
    if (state === 'idle') {
      this.type = 'none';
    }
    this.changedAtMs = Date.now();
    this.note(code, `[ui] background_keep ${state} ${this.type}`);
    this.onChange();
  }

  private stopLingering(): void {
    if (this.lingerTimer >= 0) {
      clearTimeout(this.lingerTimer);
      this.lingerTimer = -1;
    }
  }

  // ---- While the task goes on. ----

  private startTimer(): void {
    this.stopTimer();
    if (this.type === 'transfer') {
      this.renewNotice();
      this.timer = setInterval(() => this.renewNotice(), NOTICE_EVERY_MS);
    }
  }

  private stopTimer(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private renewNotice(): void {
    const passed: number = Math.floor(((Date.now() - this.barFromMs) % BAR_MS) * 100 / BAR_MS);
    const data: Record<string, Object> = {};
    data['title'] = 'LinkFlow';
    data['fileName'] = this.noticeText;
    data['progressValue'] = Math.max(0, Math.min(100, passed));
    const request: notificationManager.NotificationRequest = {
      id: this.noticeId,
      notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
        systemLiveView: { typeCode: 8, title: 'LinkFlow', text: this.noticeText }
      },
      template: { name: 'downloadTemplate', data: data }
    };
    const refused = (err: BusinessError): void => this.note(err.code ?? -1, '[ui] background_keep notice refused');
    try {
      notificationManager.publish(request).catch(refused);
    } catch (err) {
      refused(err as BusinessError);
    }
  }
}
