import type { JsonStorageBackend } from './FileStorageBackend';
import { LocaleManager } from './LocaleManager';
import type { AppLanguagePreference } from './LocaleManager';

export const SETTINGS_STORAGE_KEY: string = 'linkflow_settings_v1.json';

export type AppThemeMode = 'dark' | 'light';
export type AppThemePreference = 'system' | 'light' | 'dark';

export interface SettingsToggleWriteResult {
  ok: boolean;
  snapshot: AppSettingsDocument;
}

export interface AppSettingsDocument {
  schemaVersion: number;
  allowBackgroundRun: boolean;
  /** Holds a long-running task of the system while connected (BackgroundKeepService). */
  backgroundKeepEnabled?: boolean;
  /** Without that task, because the system shows a notice as long as there is one. */
  backgroundKeepQuiet?: boolean;
  lowPowerModeEnabled: boolean;
  autoReconnectOnNetworkSwitch: boolean;
  allowFreeOsMemoryOnDrop: boolean;
  mtu: number;
  themePreference: AppThemePreference;
  themeMode: AppThemeMode;
  languagePreference?: AppLanguagePreference;
  /** Daily Feature 8: strictly opt-in (default false) smart fastest node check before manual connect. */
  smartFastestAutoOnManualConnect?: boolean;
  /** Daily Feature 10: strictly opt-in (default false) IPv6 dual-stack tunnel mode. */
  ipv6DualStackEnabled?: boolean;
  /** An explicit core choice always wins over the first-install preference. */
  useMiniBox?: boolean;
  automaticCore?: boolean;
  updatedAtMs: number;
}

export class AppSettingsStore {
  private readonly storage: JsonStorageBackend;
  private state: AppSettingsDocument;

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
    this.state = AppSettingsStore.createDefaults();
    this.reload();
  }

  public static createDefaults(): AppSettingsDocument {
    return {
      schemaVersion: 2,
      allowBackgroundRun: true,
      backgroundKeepEnabled: true,
      backgroundKeepQuiet: false,
      lowPowerModeEnabled: true,
      autoReconnectOnNetworkSwitch: true,
      allowFreeOsMemoryOnDrop: true,
      mtu: 1400,
      themePreference: 'system',
      themeMode: 'dark',
      languagePreference: 'system',
      smartFastestAutoOnManualConnect: false,
      ipv6DualStackEnabled: false,
      useMiniBox: false,
      automaticCore: false,
      updatedAtMs: 0
    };
  }

  public static resolveEffectiveTheme(
    preference: AppThemePreference,
    systemIsDark: boolean
  ): AppThemeMode {
    if (preference === 'light') {
      return 'light';
    }
    if (preference === 'dark') {
      return 'dark';
    }
    return systemIsDark ? 'dark' : 'light';
  }

  public static normalizeThemePreference(raw: string | undefined, legacyMode?: string): AppThemePreference {
    if (raw === 'system' || raw === 'light' || raw === 'dark') {
      return raw;
    }
    if (legacyMode === 'light') {
      return 'light';
    }
    if (legacyMode === 'dark') {
      return 'dark';
    }
    return 'system';
  }

  public reload(): AppSettingsDocument {
    const raw: string | null = this.storage.readText(SETTINGS_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      this.state = AppSettingsStore.createDefaults();
      return this.getSnapshot();
    }
    try {
      const parsed: AppSettingsDocument = JSON.parse(raw) as AppSettingsDocument;
      const defaults: AppSettingsDocument = AppSettingsStore.createDefaults();
      const mtuVal: number = typeof parsed.mtu === 'number' && Number.isInteger(parsed.mtu) &&
        parsed.mtu >= 576 && parsed.mtu <= 1500
        ? parsed.mtu
        : defaults.mtu;
      const pref: AppThemePreference = AppSettingsStore.normalizeThemePreference(
        parsed.themePreference,
        parsed.themeMode
      );
      const themeVal: AppThemeMode = pref === 'light'
        ? 'light'
        : (pref === 'dark' ? 'dark' : (parsed.themeMode === 'light' ? 'light' : 'dark'));
      const langPref: AppLanguagePreference = LocaleManager.normalizePreference(parsed.languagePreference);
      this.state = {
        schemaVersion: 2,
        allowBackgroundRun: typeof parsed.allowBackgroundRun === 'boolean' ? parsed.allowBackgroundRun : defaults.allowBackgroundRun,
        backgroundKeepEnabled: parsed.backgroundKeepEnabled !== false,
        backgroundKeepQuiet: parsed.backgroundKeepQuiet === true,
        lowPowerModeEnabled: typeof parsed.lowPowerModeEnabled === 'boolean' ? parsed.lowPowerModeEnabled : defaults.lowPowerModeEnabled,
        autoReconnectOnNetworkSwitch: typeof parsed.autoReconnectOnNetworkSwitch === 'boolean'
          ? parsed.autoReconnectOnNetworkSwitch
          : defaults.autoReconnectOnNetworkSwitch,
        allowFreeOsMemoryOnDrop: typeof parsed.allowFreeOsMemoryOnDrop === 'boolean'
          ? parsed.allowFreeOsMemoryOnDrop
          : defaults.allowFreeOsMemoryOnDrop,
        mtu: mtuVal,
        themePreference: pref,
        themeMode: themeVal,
        languagePreference: langPref,
        smartFastestAutoOnManualConnect: parsed.smartFastestAutoOnManualConnect === true,
        ipv6DualStackEnabled: parsed.ipv6DualStackEnabled === true,
        useMiniBox: parsed.useMiniBox === true,
        automaticCore: parsed.useMiniBox !== true && parsed.automaticCore === true,
        updatedAtMs: typeof parsed.updatedAtMs === 'number' ? parsed.updatedAtMs : 0
      };
    } catch (_err) {
      this.state = AppSettingsStore.createDefaults();
    }
    return this.getSnapshot();
  }

  public getSnapshot(): AppSettingsDocument {
    return {
      schemaVersion: this.state.schemaVersion,
      allowBackgroundRun: this.state.allowBackgroundRun,
      backgroundKeepEnabled: this.state.backgroundKeepEnabled !== false,
      backgroundKeepQuiet: this.state.backgroundKeepQuiet === true,
      lowPowerModeEnabled: this.state.lowPowerModeEnabled,
      autoReconnectOnNetworkSwitch: this.state.autoReconnectOnNetworkSwitch,
      allowFreeOsMemoryOnDrop: this.state.allowFreeOsMemoryOnDrop,
      mtu: this.state.mtu,
      themePreference: this.state.themePreference,
      themeMode: this.state.themeMode,
      languagePreference: this.state.languagePreference ?? 'system',
      smartFastestAutoOnManualConnect: this.state.smartFastestAutoOnManualConnect === true,
      ipv6DualStackEnabled: this.state.ipv6DualStackEnabled === true,
      useMiniBox: this.state.useMiniBox === true,
      automaticCore: this.state.automaticCore === true,
      updatedAtMs: this.state.updatedAtMs
    };
  }

  public setAllowBackgroundRun(enabled: boolean): AppSettingsDocument {
    this.state.allowBackgroundRun = enabled;
    this.persist();
    return this.getSnapshot();
  }

  public setBackgroundKeepEnabled(enabled: boolean): AppSettingsDocument {
    this.state.backgroundKeepEnabled = enabled;
    this.persist();
    return this.getSnapshot();
  }

  public setBackgroundKeepQuiet(quiet: boolean): AppSettingsDocument {
    this.state.backgroundKeepQuiet = quiet;
    this.persist();
    return this.getSnapshot();
  }

  public setLowPowerModeEnabled(enabled: boolean): AppSettingsDocument {
    this.state.lowPowerModeEnabled = enabled;
    this.persist();
    return this.getSnapshot();
  }

  public setAutoReconnectOnNetworkSwitch(enabled: boolean): AppSettingsDocument {
    this.state.autoReconnectOnNetworkSwitch = enabled;
    this.persist();
    return this.getSnapshot();
  }

  public setAllowFreeOsMemoryOnDrop(enabled: boolean): AppSettingsDocument {
    this.state.allowFreeOsMemoryOnDrop = enabled;
    this.persist();
    return this.getSnapshot();
  }

  public setThemePreference(preference: AppThemePreference): AppSettingsDocument {
    const normalized: AppThemePreference = AppSettingsStore.normalizeThemePreference(preference);
    this.state.themePreference = normalized;
    if (normalized === 'light') {
      this.state.themeMode = 'light';
    } else if (normalized === 'dark') {
      this.state.themeMode = 'dark';
    }
    this.persist();
    return this.getSnapshot();
  }

  public setThemeMode(mode: AppThemeMode): AppSettingsDocument {
    const resolved: AppThemeMode = mode === 'light' ? 'light' : 'dark';
    this.state.themePreference = resolved;
    this.state.themeMode = resolved;
    this.persist();
    return this.getSnapshot();
  }

  public setLanguagePreference(preference: AppLanguagePreference): AppSettingsDocument {
    this.state.languagePreference = LocaleManager.normalizePreference(preference);
    this.persist();
    return this.getSnapshot();
  }

  public setMtu(mtu: number): boolean {
    if (!Number.isInteger(mtu) || mtu < 576 || mtu > 1500) {
      return false;
    }
    const prevMtu: number = this.state.mtu;
    const prevUpdated: number = this.state.updatedAtMs;
    this.state.mtu = mtu;
    if (!this.persist()) {
      this.state.mtu = prevMtu;
      this.state.updatedAtMs = prevUpdated;
      return false;
    }
    return true;
  }

  public setSmartFastestAutoOnManualConnectDetailed(enabled: boolean): SettingsToggleWriteResult {
    const prevVal: boolean = this.state.smartFastestAutoOnManualConnect === true;
    const prevUpdated: number = this.state.updatedAtMs;
    this.state.smartFastestAutoOnManualConnect = enabled === true;
    if (!this.persist()) {
      this.state.smartFastestAutoOnManualConnect = prevVal;
      this.state.updatedAtMs = prevUpdated;
      return { ok: false, snapshot: this.getSnapshot() };
    }
    return { ok: true, snapshot: this.getSnapshot() };
  }

  public setIpv6DualStackEnabledDetailed(enabled: boolean): SettingsToggleWriteResult {
    const prevVal: boolean = this.state.ipv6DualStackEnabled === true;
    const prevUpdated: number = this.state.updatedAtMs;
    this.state.ipv6DualStackEnabled = enabled === true;
    if (!this.persist()) {
      this.state.ipv6DualStackEnabled = prevVal;
      this.state.updatedAtMs = prevUpdated;
      return { ok: false, snapshot: this.getSnapshot() };
    }
    return { ok: true, snapshot: this.getSnapshot() };
  }

  // Only the consented app page can opt in a clean installation. A widget
  // or theme reader must not write settings, including on an older device.
  public initializeCorePreference(emptyClientDirectory: boolean): AppSettingsDocument {
    if (!emptyClientDirectory || this.storage.readText(SETTINGS_STORAGE_KEY) !== null) {
      return this.getSnapshot();
    }
    return this.selectMiniBox(false, true).snapshot;
  }

  public selectMiniBox(enabled: boolean, automatic: boolean = false): SettingsToggleWriteResult {
    const prev: AppSettingsDocument = this.getSnapshot();
    this.state.useMiniBox = enabled;
    this.state.automaticCore = !enabled && automatic;
    if (!this.persist()) {
      this.state = prev;
      return { ok: false, snapshot: this.getSnapshot() };
    }
    return { ok: true, snapshot: this.getSnapshot() };
  }

  public restoreSnapshot(doc: AppSettingsDocument): boolean {
    const prev: AppSettingsDocument = this.getSnapshot();
    const nextPref: AppThemePreference =
      doc.themePreference === 'light' || doc.themePreference === 'dark' || doc.themePreference === 'system'
        ? doc.themePreference
        : prev.themePreference;
    const nextMode: AppThemeMode = doc.themeMode === 'light' ? 'light' : 'dark';
    const nextLang: AppLanguagePreference = LocaleManager.normalizePreference(doc.languagePreference);
    const nextMtu: number = Number.isInteger(doc.mtu) && doc.mtu >= 576 && doc.mtu <= 1500
      ? doc.mtu
      : prev.mtu;

    this.state = {
      schemaVersion: 1,
      allowBackgroundRun: typeof doc.allowBackgroundRun === 'boolean' ? doc.allowBackgroundRun : prev.allowBackgroundRun,
      lowPowerModeEnabled: typeof doc.lowPowerModeEnabled === 'boolean' ? doc.lowPowerModeEnabled : prev.lowPowerModeEnabled,
      autoReconnectOnNetworkSwitch: typeof doc.autoReconnectOnNetworkSwitch === 'boolean'
        ? doc.autoReconnectOnNetworkSwitch
        : prev.autoReconnectOnNetworkSwitch,
      allowFreeOsMemoryOnDrop: typeof doc.allowFreeOsMemoryOnDrop === 'boolean'
        ? doc.allowFreeOsMemoryOnDrop
        : prev.allowFreeOsMemoryOnDrop,
      themePreference: nextPref,
      themeMode: nextMode,
      languagePreference: nextLang,
      mtu: nextMtu,
      smartFastestAutoOnManualConnect: typeof doc.smartFastestAutoOnManualConnect === 'boolean'
        ? doc.smartFastestAutoOnManualConnect
        : (prev.smartFastestAutoOnManualConnect === true),
      // What the core is, and whether the system shows a task of LinkFlow, is chosen on this phone and not by a backup.
      useMiniBox: prev.useMiniBox === true,
      automaticCore: prev.automaticCore === true,
      backgroundKeepEnabled: prev.backgroundKeepEnabled !== false,
      backgroundKeepQuiet: prev.backgroundKeepQuiet === true,
      ipv6DualStackEnabled: typeof doc.ipv6DualStackEnabled === 'boolean'
        ? doc.ipv6DualStackEnabled
        : (prev.ipv6DualStackEnabled === true),
      updatedAtMs: Date.now()
    };

    if (!this.persist()) {
      this.state = prev;
      return false;
    }
    return true;
  }

  public static analyzeRestoreRuntimeSync(
    priorSettings: AppSettingsDocument,
    nextSettings: AppSettingsDocument,
    isSessionActive: boolean,
    hasPendingSplitChanges: boolean,
    requiresScopeConfirmation: boolean
  ): RestoreRuntimeSyncPlan {
    const immediateSyncFields: Array<string> = [
      'allowBackgroundRun',
      'lowPowerModeEnabled',
      'autoReconnectOnNetworkSwitch',
      'allowFreeOsMemoryOnDrop',
      'themePreference',
      'languagePreference'
    ];
    const deferredReconnectFields: Array<string> = [];
    if (isSessionActive) {
      if (priorSettings.mtu !== nextSettings.mtu) {
        deferredReconnectFields.push('mtu');
      }
      if ((priorSettings.ipv6DualStackEnabled === true) !== (nextSettings.ipv6DualStackEnabled === true)) {
        deferredReconnectFields.push('ipv6_dual_stack');
      }
      if (hasPendingSplitChanges) {
        deferredReconnectFields.push('split_scope');
      }
    }
    const needsReconnectNotice: boolean = isSessionActive &&
      (deferredReconnectFields.length > 0 || requiresScopeConfirmation);
    let reconnectNoticeZh: string = '';
    if (needsReconnectNotice && requiresScopeConfirmation) {
      reconnectNoticeZh = '已同步可即时生效的设置（未自动断开当前连接）；恢复的分流范围或 MTU 需先确认范围并重新连接后生效，不会自动确认扩大范围。';
    } else if (needsReconnectNotice) {
      reconnectNoticeZh = '已同步可即时生效的设置（未自动断开当前连接）；分流范围或 MTU 改动需重新连接后生效。';
    } else if (requiresScopeConfirmation) {
      reconnectNoticeZh = '恢复的分流范围超出默认设置，请先前往分流页确认后再连接（不会自动确认扩大范围）。';
    }
    return {
      immediateSyncFields: immediateSyncFields,
      deferredReconnectFields: deferredReconnectFields,
      needsReconnectNotice: needsReconnectNotice,
      requiresScopeConfirmationNotice: requiresScopeConfirmation,
      reconnectNoticeZh: reconnectNoticeZh
    };
  }

  private persist(): boolean {
    this.state.updatedAtMs = Date.now();
    return this.storage.writeTextAtomic(SETTINGS_STORAGE_KEY, JSON.stringify(this.state, null, 2));
  }
}

export interface RestoreRuntimeSyncPlan {
  immediateSyncFields: Array<string>;
  deferredReconnectFields: Array<string>;
  needsReconnectNotice: boolean;
  requiresScopeConfirmationNotice: boolean;
  reconnectNoticeZh: string;
}
