import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { ProbeBridge } from '../common/ProbeBridge';
import { ProbeEvent } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowEntry';

interface SafeAppEventParamView {
  time?: number | string;
  reason?: string;
  foreground?: boolean;
  bundle_version?: string;
  resource_type?: string;
  pss_memory?: number;
  rss_memory?: number;
  cpu_usage?: number;
  foreground_usage?: number;
  background_usage?: number;
  background_energy?: number | Array<number>;
  foreground_energy?: number | Array<number>;
  total_power?: number;
  cpu_power?: number | Array<number>;
  network_power?: number | Array<number>;
}

export default class EntryAbility extends UIAbility {
  private watcherRegistered: boolean = false;

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', false);
    this.forwardNotificationAction(want);
    this.registerSystemDiagnosticWatcher();
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onCreate');
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.forwardNotificationAction(want);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onNewWant');
  }

  private forwardNotificationAction(want: Want): void {
    try {
      if (want.parameters !== undefined && want.parameters !== null) {
        const raw: Object | undefined = want.parameters['linkflowNotificationAction'];
        if (typeof raw === 'string' && raw.length > 0) {
          AppStorage.setOrCreate<string>('linkflowPendingNotificationAction', raw);
        }
      }
    } catch (_err) {
      // ignore missing want parameters
    }
  }

  onDestroy(): void {
    if (this.watcherRegistered) {
      try {
        hiAppEvent.removeWatcher({ name: 'LinkFlowStage1Watcher' });
      } catch (_err) {
        // ignore cleanup errors
      }
      this.watcherRegistered = false;
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err && err.code !== 0) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to load Index page code=%{public}d', err.code);
        return;
      }
      try {
        const mainWin: window.Window = windowStage.getMainWindowSync();
        mainWin.setWindowSystemBarProperties({
          statusBarColor: '#0B1018',
          statusBarContentColor: '#F8FAFC',
          navigationBarColor: '#0B1018',
          navigationBarContentColor: '#94A3B8'
        }).catch((_barErr: BusinessError) => {
          // ignore if device does not allow system bar tinting
        });
      } catch (_winErr) {
        // ignore main window query errors
      }
    });
  }

  onForeground(): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', true);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', false);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onBackground -> UI polling paused');
  }

  private registerSystemDiagnosticWatcher(): void {
    try {
      const bridge: ProbeBridge = new ProbeBridge(this.context.filesDir, 'sys');
      hiAppEvent.addWatcher({
        name: 'LinkFlowStage1Watcher',
        appEventFilters: [
          {
            domain: hiAppEvent.domain.OS,
            names: [
              hiAppEvent.event.APP_KILLED,
              hiAppEvent.event.CPU_USAGE_HIGH,
              hiAppEvent.event.RESOURCE_OVERLIMIT,
              hiAppEvent.event.BATTERY_USAGE
            ]
          }
        ],
        onReceive: (_domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>) => {
          for (let i = 0; i < appEventGroups.length; i++) {
            const group: hiAppEvent.AppEventGroup = appEventGroups[i];
            for (let j = 0; j < group.appEventInfos.length; j++) {
              const info: hiAppEvent.AppEventInfo = group.appEventInfos[j];
              const summary: string = this.formatSafeAppEventSummary(info);
              const event: ProbeEvent = {
                id: `sys_${Date.now()}_${i}_${j}`,
                timestampMs: Date.now(),
                category: 'system',
                source: 'system',
                level: 'warn',
                code: 0,
                message: summary
              };
              bridge.appendEvent(event);
            }
          }
        }
      });
      this.watcherRegistered = true;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'HiAppEvent watcher registration failed code=%{public}d', error.code ?? -1);
    }
  }

  private formatSafeAppEventSummary(info: hiAppEvent.AppEventInfo): string {
    try {
      const rawJson: string = info.params !== undefined && info.params !== null ? JSON.stringify(info.params) : '{}';
      const parsed: SafeAppEventParamView = JSON.parse(rawJson) as SafeAppEventParamView;
      const parts: Array<string> = [];
      this.appendSafeField(parts, 'time', parsed.time);
      this.appendSafeField(parts, 'reason', parsed.reason);
      this.appendSafeField(parts, 'foreground', parsed.foreground);
      this.appendSafeField(parts, 'bundle_version', parsed.bundle_version);
      this.appendSafeField(parts, 'resource_type', parsed.resource_type);
      this.appendSafeField(parts, 'pss_memory', parsed.pss_memory);
      this.appendSafeField(parts, 'rss_memory', parsed.rss_memory);
      this.appendSafeField(parts, 'cpu_usage', parsed.cpu_usage);
      this.appendSafeField(parts, 'foreground_usage', parsed.foreground_usage);
      this.appendSafeField(parts, 'background_usage', parsed.background_usage);
      this.appendSafeField(parts, 'background_energy', parsed.background_energy);
      this.appendSafeField(parts, 'foreground_energy', parsed.foreground_energy);
      this.appendSafeField(parts, 'total_power', parsed.total_power);
      this.appendSafeField(parts, 'cpu_power', parsed.cpu_power);
      this.appendSafeField(parts, 'network_power', parsed.network_power);

      const joined: string = parts.length > 0 ? parts.join(', ') : 'no_whitelisted_fields';
      const redacted: string = Sanitizer.redactText(`HiAppEvent ${info.name}: ${joined}`);
      if (redacted.length > 240) {
        return redacted.slice(0, 237) + '...';
      }
      return redacted;
    } catch (_err) {
      const fallback: string = Sanitizer.redactText(`HiAppEvent ${info.name}: params_unavailable`);
      return fallback.length > 240 ? fallback.slice(0, 240) : fallback;
    }
  }

  private appendSafeField(
    parts: Array<string>,
    key: string,
    val: string | number | boolean | Array<number> | undefined
  ): void {
    if (val === undefined || val === null) {
      return;
    }
    if (typeof val === 'boolean') {
      parts.push(`${key}=${val ? 'true' : 'false'}`);
      return;
    }
    if (typeof val === 'number') {
      if (Number.isFinite(val)) {
        parts.push(`${key}=${Math.round(val * 100) / 100}`);
      }
      return;
    }
    if (typeof val === 'string') {
      const clean: string = val.trim();
      if (clean.length > 0) {
        const bounded: string = clean.length > 48 ? `${clean.slice(0, 45)}...` : clean;
        parts.push(`${key}=${bounded}`);
      }
      return;
    }
    if (Array.isArray(val)) {
      const nums: Array<string> = [];
      const limit: number = val.length > 4 ? 4 : val.length;
      for (let i = 0; i < limit; i++) {
        const item: number = val[i];
        if (typeof item === 'number' && Number.isFinite(item)) {
          nums.push(`${Math.round(item * 100) / 100}`);
        }
      }
      if (nums.length > 0) {
        const suffix: string = val.length > 4 ? ',...' : '';
        parts.push(`${key}=[${nums.join(',')}${suffix}]`);
      }
    }
  }
}
