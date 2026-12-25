import type { BackgroundKeepView, KeepTrafficReport } from '../common/ProbeModels';
import type { ResolvedAppLocale } from './LocaleManager';
import { NodeFailoverPolicy } from './NodeFailoverPolicy';

/** What the settings page says under 「后台保活」: what became of the long-running task, then the traffic. */
export class BackgroundKeepPresenter {
  public static describe(view: BackgroundKeepView, nowMs: number, locale: ResolvedAppLocale): string {
    const task: string = BackgroundKeepPresenter.task(view, locale);
    if (task.length === 0 || !view.connected) {
      return task;
    }
    return `${task}${locale === 'en' ? ' ' : ''}${BackgroundKeepPresenter.traffic(view.traffic, nowMs, locale)}`;
  }

  private static task(view: BackgroundKeepView, locale: ResolvedAppLocale): string {
    const reason: number = view.lastReason;
    const code: number = view.lastCode;
    if (view.quiet) {
      return !view.connected ? '' : BackgroundKeepPresenter.pick(locale, '已生效：没有后台任务，也没有系统通知。',
        '已生效：沒有背景任務，也沒有系統通知。', 'Active without a background task, so there is no notification.');
    }
    switch (view.state) {
      case 'held':
        return view.type === 'transfer'
          ? BackgroundKeepPresenter.pick(locale, '已生效：系统只批准了数据传输。', '已生效：系統只核准了資料傳輸。',
            'Active. The system only granted a data transfer.')
          : BackgroundKeepPresenter.pick(locale, '已生效：计算任务。', '已生效：計算任務。', 'Active as a computing task.');
      case 'suspended':
        return BackgroundKeepPresenter.pick(locale, `系统暂停了后台任务（原因 ${reason}），打开 LinkFlow 后恢复。`,
          `系統暫停了背景任務（原因 ${reason}），開啟 LinkFlow 後恢復。`,
          `The system suspended the background task (reason ${reason}). It resumes when LinkFlow is opened.`);
      case 'removed':
        return BackgroundKeepPresenter.pick(locale,
          '系统通知已被移除，后台任务随之结束，下次打开 LinkFlow 时再申请。不想再看到它，请打开「不显示系统通知」。',
          '系統通知已被移除，背景任務隨之結束，下次開啟 LinkFlow 時再申請。不想再看到它，請開啟「不顯示系統通知」。',
          'Its notification was removed, which ended the background task. LinkFlow asks again when it is next opened. ' +
          'Turn on “No System Notification” to be rid of it.');
      case 'cancelled':
        return BackgroundKeepPresenter.pick(locale, `系统结束了后台任务（原因 ${reason}），下次打开 LinkFlow 时再申请。`,
          `系統結束了背景任務（原因 ${reason}），下次開啟 LinkFlow 時再申請。`,
          `The system ended the background task (reason ${reason}). LinkFlow asks again when it is next opened.`);
      case 'refused':
        return BackgroundKeepPresenter.pick(locale, `系统没有批准后台任务（代码 ${code}），下次打开 LinkFlow 时再申请。`,
          `系統沒有核准背景任務（代碼 ${code}），下次開啟 LinkFlow 時再申請。`,
          `The system refused the background task (code ${code}). LinkFlow asks again when it is next opened.`);
      default:
        return '';
    }
  }

  private static traffic(made: KeepTrafficReport | null, nowMs: number, locale: ResolvedAppLocale): string {
    const what: string = BackgroundKeepPresenter.pick(locale, '每 30 分钟产生约 15 KB 流量', '每 30 分鐘產生約 15 KB 流量',
      'About 15 KB pass every 30 minutes');
    if (made === null || made.runs === 0) {
      return `${what}${locale === 'en' ? '.' : '。'}`;
    }
    const good: number = made.runs - made.failures;
    const code: number = made.lastCode;
    const last: string = NodeFailoverPolicy.formatClock(made.lastAtMs, nowMs);
    if (code === 0) {
      return BackgroundKeepPresenter.pick(locale, `${what}，已有 ${good} 次，最近一次 ${last}。`, `${what}，已有 ${good} 次，最近一次 ${last}。`,
        `${what}: ${good} time${good === 1 ? '' : 's'} so far, last at ${last}.`);
    }
    return BackgroundKeepPresenter.pick(locale, `${what}，已有 ${good} 次。最近一次 ${last} 没有成功（代码 ${code}）。`,
      `${what}，已有 ${good} 次。最近一次 ${last} 沒有成功（代碼 ${code}）。`,
      `${what}: ${good} time${good === 1 ? '' : 's'} so far. The attempt at ${last} failed (code ${code}).`);
  }

  private static pick(locale: ResolvedAppLocale, hans: string, hant: string, en: string): string {
    return locale === 'en' ? en : (locale === 'zh-Hant' ? hant : hans);
  }
}
