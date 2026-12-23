import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { display, KeyboardAvoidMode, window } from '@kit.ArkUI';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { PrivacyConsent } from '../common/PrivacyConsent';
import { HarmonyQuickSurfaceService } from '../services/HarmonyQuickSurfaceService';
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
import { HarmonyLocaleService } from '../services/HarmonyLocaleService';
import { SandboxFileStorageBackend } from '../services/SandboxFileStorageBackend';
import { ThemeColors } from '../ui/ThemeTokens';
import type { ThemePalette } from '../ui/ThemeTokens';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowEntry';

export default class EntryAbility extends UIAbility {
  private static activeEntry: EntryAbility | null = null;
  private static activeMainWindow: window.Window | null = null;
  private static activePreference: AppThemePreference = 'system';
  private static systemIsDark: boolean = true;
  private watcherRegistered: boolean = false;
  private lastUiTrimAtMs: number = -1;
  private lastUiTrimUrgent: boolean = false;
  private sysBridge: ProbeBridge | null = null;
  private sysEventSeq: number = 0;
  private observedWindow: window.Window | null = null;
  private avoidAreaChangeHandler: ((data: window.AvoidAreaOptions) => void) | null = null;
  private windowSizeChangeHandler: ((size: window.Size) => void) | null = null;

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
   * Requests window privacy when available. Permission or platform restrictions may
   * prevent it from taking effect. Mask sensitive input independently of this request.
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

  private static getDisplayDensity(): number {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      if (typeof d.densityPixels === 'number' && Number.isFinite(d.densityPixels) && d.densityPixels > 0) {
        return d.densityPixels;
      }
    } catch (_err) {
      // fallback below
    }
    return 1;
  }

  private publishSystemConfigToAppStorage(configLanguage?: string, fontSizeScale?: number): void {
    const langTag: string = HarmonyLocaleService.getSystemLanguageTag(configLanguage);
    AppStorage.setOrCreate<string>('linkflowSystemLanguageTag', langTag);
    const scale: number = typeof fontSizeScale === 'number' && Number.isFinite(fontSizeScale) && fontSizeScale > 0
      ? fontSizeScale
      : 1.0;
    AppStorage.setOrCreate<number>('linkflowSystemFontScale', scale);
  }

  private publishWindowAvoidAndSize(win: window.Window): void {
    const density: number = EntryAbility.getDisplayDensity();
    try {
      const sysArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const topPx: number = sysArea.topRect.height > 0 ? sysArea.topRect.height : 0;
      const navBottomPx: number = navArea.bottomRect.height > 0 ? navArea.bottomRect.height : 0;
      const sysBottomPx: number = sysArea.bottomRect.height > 0 ? sysArea.bottomRect.height : 0;
      const bottomPx: number = Math.max(navBottomPx, sysBottomPx);
      AppStorage.setOrCreate<number>('linkflowTopAvoidVp', Math.round(topPx / density));
      AppStorage.setOrCreate<number>('linkflowBottomAvoidVp', Math.round(bottomPx / density));
    } catch (_avoidErr) {
      // keep existing avoid-area values if window does not support avoid area query
    }
    try {
      const rect: window.Rect = win.getWindowProperties().windowRect;
      if (rect.width > 0 && rect.height > 0) {
        AppStorage.setOrCreate<number>('linkflowWindowWidthVp', Math.round(rect.width / density));
        AppStorage.setOrCreate<number>('linkflowWindowHeightVp', Math.round(rect.height / density));
      }
    } catch (_rectErr) {
      // ignore window rect read failure
    }
  }

  private attachWindowAdaptationListeners(win: window.Window): void {
    this.detachWindowAdaptationListeners();
    this.observedWindow = win;
    this.publishWindowAvoidAndSize(win);
    const avoidHandler = (data: window.AvoidAreaOptions): void => {
      if (
        data.type === window.AvoidAreaType.TYPE_SYSTEM ||
        data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR
      ) {
        this.publishWindowAvoidAndSize(win);
      }
    };
    const sizeHandler = (size: window.Size): void => {
      const density: number = EntryAbility.getDisplayDensity();
      if (size.width > 0 && size.height > 0) {
        AppStorage.setOrCreate<number>('linkflowWindowWidthVp', Math.round(size.width / density));
        AppStorage.setOrCreate<number>('linkflowWindowHeightVp', Math.round(size.height / density));
      }
      this.publishWindowAvoidAndSize(win);
    };
    try {
      win.on('avoidAreaChange', avoidHandler);
      this.avoidAreaChangeHandler = avoidHandler;
    } catch (_onAvoidErr) {
      this.avoidAreaChangeHandler = null;
    }
    try {
      win.on('windowSizeChange', sizeHandler);
      this.windowSizeChangeHandler = sizeHandler;
    } catch (_onSizeErr) {
      this.windowSizeChangeHandler = null;
    }
  }

  private detachWindowAdaptationListeners(): void {
    const win: window.Window | null = this.observedWindow;
    if (win !== null) {
      if (this.avoidAreaChangeHandler !== null) {
        try {
          win.off('avoidAreaChange', this.avoidAreaChangeHandler);
        } catch (_err) {
          // ignore listener cleanup errors
        }
        this.avoidAreaChangeHandler = null;
      }
      if (this.windowSizeChangeHandler !== null) {
        try {
          win.off('windowSizeChange', this.windowSizeChangeHandler);
        } catch (_err) {
          // ignore listener cleanup errors
        }
        this.windowSizeChangeHandler = null;
      }
    }
    this.observedWindow = null;
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', false);
    const sysDark: boolean = EntryAbility.isSystemDarkMode(this.context.config.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    this.publishSystemConfigToAppStorage(this.context.config.language, this.context.config.fontSizeScale);
    EntryAbility.activeEntry = this;
    if (PrivacyConsent.isAccepted(this.context)) {
      this.sysBridge = new ProbeBridge(this.context.filesDir, 'sys');
      this.forwardNotificationAction(want);
      this.recordLastExitDiagnostic(launchParam);
      this.registerSystemDiagnosticWatcher();
    } else {
      this.clearPendingActions();
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onCreate');
  }

  private clearPendingActions(): void {
    AppStorage.setOrCreate<string>('linkflowPendingNotificationAction', '');
    AppStorage.setOrCreate<string>('linkflowPendingWidgetAction', '');
    AppStorage.setOrCreate<string>('linkflowLastExitSummary', '');
  }

  /** The page calls this immediately after persisting a privacy choice. */
  public static refreshPrivacyConsent(): void {
    const entry: EntryAbility | null = EntryAbility.activeEntry;
    if (entry === null) {
      return;
    }
    entry.clearPendingActions();
    if (PrivacyConsent.isAccepted(entry.context)) {
      if (entry.sysBridge === null) {
        entry.sysBridge = new ProbeBridge(entry.context.filesDir, 'sys');
      }
      if (!entry.watcherRegistered) {
        entry.registerSystemDiagnosticWatcher();
      }
    } else {
      const wasActive: boolean = entry.sysBridge !== null;
      entry.stopDiagnosticWatcher();
      if (wasActive) {
        // Replace any previously displayed connection info without reading a profile.
        HarmonyQuickSurfaceService.redactDesktopWidgets(entry.context.filesDir);
      }
    }
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    const sysDark: boolean = EntryAbility.isSystemDarkMode(newConfig.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    this.publishSystemConfigToAppStorage(newConfig.language, newConfig.fontSizeScale);
    EntryAbility.applyThemePreference(EntryAbility.activePreference, sysDark);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onConfigurationUpdate systemIsDark=%{public}s', String(sysDark));
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.forwardNotificationAction(want);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onNewWant');
  }

  private forwardNotificationAction(want: Want): void {
    if (!PrivacyConsent.isAccepted(this.context)) {
      this.clearPendingActions();
      return;
    }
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
    this.detachWindowAdaptationListeners();
    EntryAbility.activeMainWindow = null;
    if (EntryAbility.activeEntry === this) {
      EntryAbility.activeEntry = null;
    }
    if (this.sysBridge !== null && PrivacyConsent.isAccepted(this.context)) {
      this.sysBridge.flushPendingEvents();
    }
    this.stopDiagnosticWatcher();
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onDestroy');
  }

  private stopDiagnosticWatcher(): void {
    this.sysBridge = null;
    if (this.watcherRegistered) {
      try {
        hiAppEvent.removeWatcher({ name: 'LinkFlowStage1Watcher' });
      } catch (_err) {
        // ignore cleanup errors
      }
      this.watcherRegistered = false;
    }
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
    const savedPref: AppThemePreference = PrivacyConsent.isAccepted(this.context) ? this.loadSavedThemePreference() : 'system';
    const sysDark: boolean = EntryAbility.isSystemDarkMode(this.context.config.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    this.publishSystemConfigToAppStorage(this.context.config.language, this.context.config.fontSizeScale);

    // Apply window background & system bars BEFORE loadContent to prevent initial white-strip flash
    try {
      const preWin: window.Window = windowStage.getMainWindowSync();
      EntryAbility.activeMainWindow = preWin;
      EntryAbility.applyThemePreference(savedPref, sysDark);
      this.publishWindowAvoidAndSize(preWin);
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
        this.attachWindowAdaptationListeners(mainWin);
        // Resize viewport cleanly when soft keyboard pops up (preserving theme background & bottom spacing)
        mainWin.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      } catch (_winErr) {
        // ignore main window query errors
      }
    });
  }

  onWindowStageDestroy(): void {
    this.detachWindowAdaptationListeners();
    EntryAbility.activeMainWindow = null;
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', true);
    const sysDark: boolean = EntryAbility.isSystemDarkMode(this.context.config.colorMode);
    EntryAbility.systemIsDark = sysDark;
    AppStorage.setOrCreate<boolean>('systemIsDarkMode', sysDark);
    this.publishSystemConfigToAppStorage(this.context.config.language, this.context.config.fontSizeScale);
    EntryAbility.applyThemePreference(EntryAbility.activePreference, sysDark);
    if (EntryAbility.activeMainWindow !== null) {
      this.publishWindowAvoidAndSize(EntryAbility.activeMainWindow);
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    AppStorage.setOrCreate<boolean>('isUiForeground', false);
    this.requestUiCacheTrim(false);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onBackground -> UI polling paused');
  }

  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {
    switch (level) {
      case AbilityConstant.MemoryLevel.MEMORY_LEVEL_UI_HIDDEN:
      case AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_MODERATE:
        this.requestUiCacheTrim(false);
        break;
      case AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW:
      case AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL:
      case AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_LOW:
      case AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_CRITICAL:
        this.requestUiCacheTrim(true);
        break;
      default:
        break;
    }
  }

  // The OS can report both background and UI_HIDDEN for one transition.
  // Coalesce those events but allow pressure to escalate during the cooldown.
  private requestUiCacheTrim(urgent: boolean): void {
    const now: number = Date.now();
    const elapsed: number = now - this.lastUiTrimAtMs;
    if (this.lastUiTrimAtMs >= 0 && elapsed >= 0 && elapsed < 30000 && (!urgent || this.lastUiTrimUrgent)) {
      return;
    }
    this.lastUiTrimAtMs = now;
    this.lastUiTrimUrgent = urgent;
    const revision: number = AppStorage.get<number>('linkflowUiTrimRevision') ?? 0;
    AppStorage.setOrCreate<number>('linkflowUiTrimRevision', revision + 1);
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
              // A native crash, an uncaught ArkTS error or a blocked main thread ends a process without APP_KILLED.
              hiAppEvent.event.APP_CRASH,
              hiAppEvent.event.APP_FREEZE,
              hiAppEvent.event.CPU_USAGE_HIGH,
              hiAppEvent.event.RESOURCE_OVERLIMIT,
              hiAppEvent.event.BATTERY_USAGE
            ]
          }
        ],
        onReceive: (_domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>) => {
          if (this.sysBridge !== bridge || !PrivacyConsent.isAccepted(this.context)) {
            return;
          }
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
                receivedAtMs,
                this.context.abilityInfo.bundleName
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
          // The page may already be open and idle when the reason for a lost VPN arrives.
          const revision: number = AppStorage.get<number>('linkflowSystemEventRevision') ?? 0;
          AppStorage.setOrCreate<number>('linkflowSystemEventRevision', revision + 1);
        }
      });
      this.watcherRegistered = true;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'HiAppEvent watcher registration failed code=%{public}d', error.code ?? -1);
    }
  }
}
