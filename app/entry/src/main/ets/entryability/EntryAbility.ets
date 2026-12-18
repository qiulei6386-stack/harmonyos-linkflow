import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { ProbeBridge } from '../common/ProbeBridge';
import { ProbeEvent } from '../common/ProbeModels';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowEntry';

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
              hiAppEvent.event.RESOURCE_OVERLIMIT
            ]
          }
        ],
        onReceive: (_domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>) => {
          for (let i = 0; i < appEventGroups.length; i++) {
            const group: hiAppEvent.AppEventGroup = appEventGroups[i];
            for (let j = 0; j < group.appEventInfos.length; j++) {
              const info: hiAppEvent.AppEventInfo = group.appEventInfos[j];
              const event: ProbeEvent = {
                id: `sys_${Date.now()}_${i}_${j}`,
                timestampMs: Date.now(),
                category: 'system',
                source: 'system',
                level: 'warn',
                code: 0,
                message: `HiAppEvent ${info.name}: ${JSON.stringify(info.params)}`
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
}
