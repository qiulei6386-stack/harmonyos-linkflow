import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { ProbeBridge } from '../common/ProbeBridge';
import type { ProbeEvent } from '../common/ProbeModels';
import { SystemDiagnosticsParser } from '../common/SystemDiagnosticsParser';
import type {
  LastExitDetailSubset,
  ParsedLastExitSummary,
  ParsedSystemDiagnosticEvent
} from '../common/SystemDiagnosticsParser';
import { AppSettingsStore } from '../core/AppSettingsStore';
import type { AppThemeMode, AppThemePreference } from '../core/AppSettingsStore';
import { SandboxFileStorageBackend } from '../services/SandboxFileStorageBackend';
import { ThemeColors } from '../ui/ThemeTokens';
import type { ThemePalette } from '../ui/ThemeTokens';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowEntry';

export default class EntryAbility extends UIAbility {
  private static activeMainWindow: window.Window | null = null;
  private static activePreference: AppThemePreference = 'system';
  private static systemIsDark: boolean = true;
  private watcherRegistered: boolean = false;
  private sysBridge: ProbeBridge | null = null;
  private sysEventSeq: number = 0;

  public static isSystemDarkMode(colorMode: ConfigurationConstant.ColorMode | undefined): boolean {
    return colorMode !== ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  }

  public static applyThemePreference(preference: AppThemePreference, systemIsDark?: boolean): AppThemeMode {
    EntryAbility.activePreference = preference;
    if (systemIsDark !== undefined) {
      EntryAbility.systemIsDark = systemIsDark;
    }
    const resolved: AppThemeMode = AppSettingsStore.resolveEffectiveTheme(
      EntryAbility.activePreference,
      EntryAbility.systemIsDark
    );
    EntryAbility.applyWindowTheme(resolved);
    return resolved;
  }

  public static applyWindowTheme(mode: AppThemeMode): void {
    const win: window.Window | null = EntryAbility.activeMainWindow;
    if (win === null) {
      return;
    }
    const palette: ThemePalette = ThemeColors.getPalette(mode);
    try {
      // Eliminate dark-mode bottom gesture-bar white strip while keeping system gesture bar visible:
      // paint the native window background with active canvas and sync system status/navigation bar
      // colors and icon luminance to match the active dark or white light theme.
      win.setWindowBackgroundColor(palette.bgCanvas);
      win.setWindowSystemBarProperties({
        statusBarColor: palette.bgCanvas,
        statusBarContentColor: palette.statusBarContent,
        isStatusBarLightIcon: mode === 'dark',
        navigationBarColor: palette.bgCard,
        navigationBarContentColor: palette.navBarContent,
        isNavigationBarLightIcon: mode === 'dark'
      }).catch((_barErr: BusinessError) => {
        // ignore if device does not allow system bar tinting
      });
    } catch (_winErr) {
      // ignore window theme update errors
    }
  }

  /**
   * Toggles HarmonyOS window privacy mode so task-switcher / recents thumbnails
   * and screenshots NEVER expose pasted proxy URIs, credentials, or subscription URLs.
   */
  public static setWindowPrivacyMode(enabled: boolean): void {
    const win: window.Window | null = EntryAbility.activeMainWindow;
    if (win === null) {
      return;
    }
    try {
      win.setWindowPrivacyMode(enabled).catch((_privErr: BusinessError) => {
        // ignore if window does not allow privacy mode update
      });
    } catch (_err) {
      // ignore privacy mode exception
    }
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', false);
    const sysDark: boolean = EntryAbility.isSystemDarkMode(this.context.config.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    this.sysBridge = new ProbeBridge(this.context.filesDir, 'sys');
    this.forwardNotificationAction(want);
    this.recordLastExitDiagnostic(launchParam);
    this.registerSystemDiagnosticWatcher();
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onCreate');
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    const sysDark: boolean = EntryAbility.isSystemDarkMode(newConfig.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    EntryAbility.applyThemePreference(EntryAbility.activePreference, sysDark);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onConfigurationUpdate systemIsDark=%{public}s', String(sysDark));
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
        const widgetAct: Object | undefined = want.parameters['linkflowWidgetAction'];
        if (typeof widgetAct === 'string' && widgetAct.length > 0) {
          AppStorage.setOrCreate<string>('linkflowPendingWidgetAction', widgetAct);
        }
      }
    } catch (_err) {
      // ignore missing want parameters
    }
  }

  private recordLastExitDiagnostic(launchParam: AbilityConstant.LaunchParam): void {
    try {
      const receivedAtMs: number = Date.now();
      const reasonCode: number = Number(launchParam.lastExitReason ?? 0);
      const reasonMsg: string = typeof launchParam.lastExitMessage === 'string' ? launchParam.lastExitMessage : '';
      let detailSubset: LastExitDetailSubset | undefined = undefined;
      if (launchParam.lastExitDetailInfo !== undefined && launchParam.lastExitDetailInfo !== null) {
        const d = launchParam.lastExitDetailInfo;
        detailSubset = {
          exitSubReason: typeof d.exitSubReason === 'number' ? d.exitSubReason : undefined,
          exitMsg: typeof d.exitMsg === 'string' ? d.exitMsg : undefined,
          rss: typeof d.rss === 'number' ? d.rss : undefined,
          pss: typeof d.pss === 'number' ? d.pss : undefined,
          timestamp: typeof d.timestamp === 'number' ? d.timestamp : undefined,
          processState: d.processState !== undefined ? Number(d.processState) : undefined,
          killReason: typeof d.killReason === 'string' ? d.killReason : undefined
        };
      }
      const parsed: ParsedLastExitSummary = SystemDiagnosticsParser.formatLastExitSummary(
        reasonCode,
        reasonMsg,
        detailSubset,
        receivedAtMs
      );
      AppStorage.setOrCreate<string>('linkflowLastExitSummary', parsed.sanitizedSummary);

      if (this.sysBridge !== null) {
        this.sysEventSeq += 1;
        const level: 'info' | 'warn' = reasonCode === 0 || reasonCode === 1 || reasonCode === 7
          ? 'info'
          : 'warn';
        const event: ProbeEvent = {
          id: `sys_exit_${receivedAtMs}_${this.sysEventSeq}`,
          timestampMs: receivedAtMs,
          occurredAtMs: parsed.occurredAtMs,
          receivedAtMs: receivedAtMs,
          category: 'system',
          source: 'system',
          level: level,
          code: reasonCode,
          message: parsed.sanitizedSummary
        };
        this.sysBridge.appendEvent(event);
        this.sysBridge.flushPendingEvents();
      }
    } catch (_err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'recordLastExitDiagnostic failed');
    }
  }

  onDestroy(): void {
    EntryAbility.activeMainWindow = null;
    if (this.watcherRegistered) {
      try {
        hiAppEvent.removeWatcher({ name: 'LinkFlowStage1Watcher' });
      } catch (_err) {
        // ignore cleanup errors
      }
      this.watcherRegistered = false;
    }
    if (this.sysBridge !== null) {
      this.sysBridge.flushPendingEvents();
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onDestroy');
  }

  private loadSavedThemePreference(): AppThemePreference {
    try {
      const storage: SandboxFileStorageBackend = new SandboxFileStorageBackend(this.context.filesDir);
      const settingsStore: AppSettingsStore = new AppSettingsStore(storage);
      return settingsStore.getSnapshot().themePreference;
    } catch (_stErr) {
      return 'system';
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    const savedPref: AppThemePreference = this.loadSavedThemePreference();
    const sysDark: boolean = EntryAbility.isSystemDarkMode(this.context.config.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);

    // Apply window background & system bars BEFORE loadContent to prevent initial white-strip flash
    try {
      const preWin: window.Window = windowStage.getMainWindowSync();
      EntryAbility.activeMainWindow = preWin;
      EntryAbility.applyThemePreference(savedPref, sysDark);
    } catch (_preErr) {
      // will retry after loadContent
    }

    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err && err.code !== 0) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to load Index page code=%{public}d', err.code);
        return;
      }
      try {
        const mainWin: window.Window = windowStage.getMainWindowSync();
        EntryAbility.activeMainWindow = mainWin;
        EntryAbility.applyThemePreference(savedPref, sysDark);
        // Resize viewport cleanly when soft keyboard pops up (preserving theme background & bottom spacing)
        mainWin.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      } catch (_winErr) {
        // ignore main window query errors
      }
    });
  }

  onForeground(): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', true);
    const sysDark: boolean = EntryAbility.isSystemDarkMode(this.context.config.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    EntryAbility.applyThemePreference(EntryAbility.activePreference, sysDark);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', false);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onBackground -> UI polling paused');
  }

  private registerSystemDiagnosticWatcher(): void {
    try {
      const bridge: ProbeBridge = this.sysBridge !== null
        ? this.sysBridge
        : new ProbeBridge(this.context.filesDir, 'sys');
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
          const receivedAtMs: number = Date.now();
          for (let i = 0; i < appEventGroups.length; i++) {
            const group: hiAppEvent.AppEventGroup = appEventGroups[i];
            for (let j = 0; j < group.appEventInfos.length; j++) {
              const info: hiAppEvent.AppEventInfo = group.appEventInfos[j];
              const rawJson: string = info.params !== undefined && info.params !== null
                ? JSON.stringify(info.params)
                : '{}';
              const parsed: ParsedSystemDiagnosticEvent = SystemDiagnosticsParser.parseAppEvent(
                info.name,
                rawJson,
                receivedAtMs
              );
              this.sysEventSeq += 1;
              const event: ProbeEvent = {
                id: `sys_${receivedAtMs}_${this.sysEventSeq}_${i}_${j}`,
                timestampMs: receivedAtMs,
                occurredAtMs: parsed.occurredAtMs,
                receivedAtMs: parsed.receivedAtMs,
                category: 'system',
                source: 'system',
                level: 'warn',
                code: 0,
                message: parsed.sanitizedSummary
              };
              bridge.appendEvent(event);
            }
          }
          bridge.flushPendingEvents();
        }
      });
      this.watcherRegistered = true;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'HiAppEvent watcher registration failed code=%{public}d', error.code ?? -1);
    }
  }
}
