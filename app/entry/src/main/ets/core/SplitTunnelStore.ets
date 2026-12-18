import { SplitTunnelMode } from '../common/ProbeModels';
import { createInitialPresetCatalog, DEFAULT_PRESET_CATEGORIES } from '../common/PresetCatalog';
import type { PresetAppEntry, PresetCategoryId, PresetCategoryMeta, VerificationStatus } from '../common/PresetCatalog';
import { API26_MAX_SPLIT_APPS, VpnConfigRules } from '../common/VpnConfigRules';
import type { SplitTunnelValidationResult } from '../common/VpnConfigRules';
import type { JsonStorageBackend } from './FileStorageBackend';

export const SPLIT_TUNNEL_STORAGE_KEY: string = 'linkflow_split_tunnel_v1.json';
export const DEFAULT_CONSERVATIVE_BUNDLE: string = 'com.huawei.hmos.browser';

export interface SplitAppItem {
  id: string;
  displayName: string;
  category: PresetCategoryId | 'manual';
  bundleName: string;
  verificationStatus: VerificationStatus;
  sourceNote: string;
  isFavorite: boolean;
  isManual: boolean;
  selected: boolean;
}

export interface PresetBundleOverride {
  entryId: string;
  bundleName: string;
}

export interface ManualAppRecord {
  id: string;
  displayName: string;
  bundleName: string;
  isFavorite: boolean;
  addedAtMs: number;
}

interface StoredSplitTunnelDocument {
  schemaVersion: number;
  mode: SplitTunnelMode;
  selectedBundles: Array<string>;
  favoriteIds: Array<string>;
  presetBundleOverrides: Array<PresetBundleOverride>;
  manualApps: Array<ManualAppRecord>;
  scopeExpansionConfirmed: boolean;
  updatedAtMs: number;
}

export interface EffectiveSplitResolution {
  valid: boolean;
  mode: SplitTunnelMode;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  isExpandedBeyondConservativeDefault: boolean;
  scopeExpansionConfirmed: boolean;
  requiresScopeConfirmation: boolean;
  summaryText: string;
  errorCode: string;
  errorMessage: string;
}

export interface SplitMutationResult {
  ok: boolean;
  errorMessage: string;
  affectedCount: number;
  skippedUnverifiedCount: number;
}

export class SplitTunnelStore {
  private readonly storage: JsonStorageBackend;
  private mode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  private selectedBundles: Array<string> = [DEFAULT_CONSERVATIVE_BUNDLE];
  private favoriteIds: Array<string> = ['verified_hmos_browser'];
  private presetOverrides: Array<PresetBundleOverride> = [];
  private manualApps: Array<ManualAppRecord> = [];
  private scopeExpansionConfirmed: boolean = false;
  private manualSeq: number = 0;

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
    this.reload();
  }

  public reload(): void {
    const raw: string | null = this.storage.readText(SPLIT_TUNNEL_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      this.resetToConservativeDefault(false);
      return;
    }
    try {
      const parsed: StoredSplitTunnelDocument = JSON.parse(raw) as StoredSplitTunnelDocument;
      if (
        parsed.mode === SplitTunnelMode.ALLOW_LIST ||
        parsed.mode === SplitTunnelMode.BYPASS_LIST ||
        parsed.mode === SplitTunnelMode.ALL_APPS
      ) {
        this.mode = parsed.mode;
      } else {
        this.mode = SplitTunnelMode.ALLOW_LIST;
      }
      this.selectedBundles = Array.isArray(parsed.selectedBundles)
        ? VpnConfigRules.normalizeBundleList(parsed.selectedBundles)
        : [DEFAULT_CONSERVATIVE_BUNDLE];
      this.favoriteIds = Array.isArray(parsed.favoriteIds) ? parsed.favoriteIds : ['verified_hmos_browser'];
      this.presetOverrides = Array.isArray(parsed.presetBundleOverrides) ? parsed.presetBundleOverrides : [];
      this.manualApps = Array.isArray(parsed.manualApps) ? parsed.manualApps : [];
      this.scopeExpansionConfirmed = parsed.scopeExpansionConfirmed === true;
    } catch (_err) {
      this.resetToConservativeDefault(false);
    }
  }

  public resetToConservativeDefault(persistNow: boolean = true): void {
    this.mode = SplitTunnelMode.ALLOW_LIST;
    this.selectedBundles = [DEFAULT_CONSERVATIVE_BUNDLE];
    this.favoriteIds = ['verified_hmos_browser'];
    this.presetOverrides = [];
    this.manualApps = [];
    this.scopeExpansionConfirmed = false;
    if (persistNow) {
      this.persist();
    }
  }

  public getCategories(): Array<PresetCategoryMeta> {
    return DEFAULT_PRESET_CATEGORIES;
  }

  public getMode(): SplitTunnelMode {
    return this.mode;
  }

  public isScopeExpansionConfirmed(): boolean {
    return this.scopeExpansionConfirmed;
  }

  public setScopeExpansionConfirmed(confirmed: boolean): void {
    this.scopeExpansionConfirmed = confirmed;
    this.persist();
  }

  public setMode(newMode: SplitTunnelMode, explicitUserConfirmation: boolean = false): void {
    this.mode = newMode;
    if (newMode !== SplitTunnelMode.ALLOW_LIST) {
      this.scopeExpansionConfirmed = explicitUserConfirmation;
    } else if (!this.isSelectionExpandedBeyondDefault()) {
      this.scopeExpansionConfirmed = false;
    }
    this.persist();
  }

  public getAllApps(): Array<SplitAppItem> {
    const baseDoc = createInitialPresetCatalog();
    const out: Array<SplitAppItem> = [];

    // Prepend the device-verified conservative default browser while keeping PresetCatalog.ets untouched for Stage 1 tests.
    out.push({
      id: 'verified_hmos_browser',
      displayName: '华为系统浏览器',
      category: 'browser',
      bundleName: DEFAULT_CONSERVATIVE_BUNDLE,
      verificationStatus: 'device_verified',
      sourceNote: 'HarmonyOS 7.0 真机实测已验证包名，作为保守初始作用范围。',
      isFavorite: this.favoriteIds.indexOf('verified_hmos_browser') >= 0,
      isManual: false,
      selected: this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) >= 0
    });

    for (let i = 0; i < baseDoc.entries.length; i++) {
      const entry: PresetAppEntry = baseDoc.entries[i];
      const overrideBundle: string = this.findPresetOverride(entry.id);
      const effectiveBundle: string = overrideBundle.length > 0 ? overrideBundle : entry.bundleName;
      out.push({
        id: entry.id,
        displayName: entry.displayName,
        category: entry.category,
        bundleName: effectiveBundle,
        verificationStatus: entry.verificationStatus,
        sourceNote: overrideBundle.length > 0
          ? '已由用户手动填入鸿蒙 bundleName（未真机自动校验，请核对应用标识）。'
          : entry.sourceNote,
        isFavorite: this.favoriteIds.indexOf(entry.id) >= 0,
        isManual: false,
        selected: effectiveBundle.length > 0 && this.selectedBundles.indexOf(effectiveBundle) >= 0
      });
    }

    for (let j = 0; j < this.manualApps.length; j++) {
      const m: ManualAppRecord = this.manualApps[j];
      out.push({
        id: m.id,
        displayName: m.displayName,
        category: 'manual',
        bundleName: m.bundleName,
        verificationStatus: 'unverified',
        sourceNote: '用户手动添加的鸿蒙应用标识（未自动检测安装状态）。',
        isFavorite: m.isFavorite || this.favoriteIds.indexOf(m.id) >= 0,
        isManual: true,
        selected: this.selectedBundles.indexOf(m.bundleName) >= 0
      });
    }

    return out;
  }

  public filterApps(
    category: PresetCategoryId | 'all' | 'manual',
    query: string,
    favoritesOnly: boolean = false
  ): Array<SplitAppItem> {
    const all: Array<SplitAppItem> = this.getAllApps();
    const normQuery: string = query.trim().toLowerCase();
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < all.length; i++) {
      const item: SplitAppItem = all[i];
      if (favoritesOnly && !item.isFavorite) {
        continue;
      }
      if (category !== 'all' && item.category !== category) {
        continue;
      }
      if (normQuery.length > 0) {
        const hitName: boolean = item.displayName.toLowerCase().indexOf(normQuery) >= 0;
        const hitBundle: boolean = item.bundleName.toLowerCase().indexOf(normQuery) >= 0;
        if (!hitName && !hitBundle) {
          continue;
        }
      }
      out.push(item);
    }
    return out;
  }

  public isCategoryEnabled(category: PresetCategoryId): boolean {
    const items: Array<SplitAppItem> = this.filterApps(category, '', false);
    let selectableCount: number = 0;
    let selectedCount: number = 0;
    for (let i = 0; i < items.length; i++) {
      if (items[i].bundleName.length > 0 && VpnConfigRules.isValidBundleName(items[i].bundleName)) {
        selectableCount += 1;
        if (items[i].selected) {
          selectedCount += 1;
        }
      }
    }
    return selectableCount > 0 && selectedCount > 0;
  }

  public toggleCategory(category: PresetCategoryId, enable: boolean): SplitMutationResult {
    const items: Array<SplitAppItem> = this.filterApps(category, '', false);
    let affected: number = 0;
    let skippedUnverified: number = 0;
    for (let i = 0; i < items.length; i++) {
      const item: SplitAppItem = items[i];
      if (item.bundleName.length === 0 || !VpnConfigRules.isValidBundleName(item.bundleName)) {
        skippedUnverified += 1;
        continue;
      }
      if (enable) {
        if (this.selectedBundles.indexOf(item.bundleName) < 0) {
          if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
            return {
              ok: false,
              errorMessage: `分流列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
              affectedCount: affected,
              skippedUnverifiedCount: skippedUnverified
            };
          }
          this.selectedBundles.push(item.bundleName);
          affected += 1;
        }
      } else {
        const idx: number = this.selectedBundles.indexOf(item.bundleName);
        if (idx >= 0) {
          this.selectedBundles.splice(idx, 1);
          affected += 1;
        }
      }
    }
    if (affected === 0 && enable && skippedUnverified > 0) {
      return {
        ok: false,
        errorMessage: '该分类下暂无已核实鸿蒙 bundleName 的应用，请先在条目中填入真实应用标识或使用“手动添加”。',
        affectedCount: 0,
        skippedUnverifiedCount: skippedUnverified
      };
    }
    this.syncScopeConfirmationAfterSelectionChange();
    this.persist();
    return {
      ok: true,
      errorMessage: '',
      affectedCount: affected,
      skippedUnverifiedCount: skippedUnverified
    };
  }

  public toggleAppSelection(bundleName: string, selfBundleName: string = ''): SplitMutationResult {
    const trimmed: string = bundleName.trim();
    if (trimmed.length === 0 || !VpnConfigRules.isValidBundleName(trimmed)) {
      return {
        ok: false,
        errorMessage: '该条目尚未填写有效鸿蒙 bundleName，不可下发至系统 VPN 分流。',
        affectedCount: 0,
        skippedUnverifiedCount: 1
      };
    }
    if (this.mode === SplitTunnelMode.ALLOW_LIST && selfBundleName.length > 0 && trimmed === selfBundleName) {
      return {
        ok: false,
        errorMessage: '禁止将 LinkFlow 自身加入仅所选白名单，以免引发流量回环。',
        affectedCount: 0,
        skippedUnverifiedCount: 0
      };
    }
    const idx: number = this.selectedBundles.indexOf(trimmed);
    if (idx >= 0) {
      this.selectedBundles.splice(idx, 1);
    } else {
      if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
        return {
          ok: false,
          errorMessage: `已超过 API 26 允许的最大 ${API26_MAX_SPLIT_APPS} 个应用限制。`,
          affectedCount: 0,
          skippedUnverifiedCount: 0
        };
      }
      this.selectedBundles.push(trimmed);
    }
    this.syncScopeConfirmationAfterSelectionChange();
    this.persist();
    return { ok: true, errorMessage: '', affectedCount: 1, skippedUnverifiedCount: 0 };
  }

  public toggleFavorite(itemId: string): boolean {
    const idx: number = this.favoriteIds.indexOf(itemId);
    let nowFav: boolean = false;
    if (idx >= 0) {
      this.favoriteIds.splice(idx, 1);
      nowFav = false;
    } else {
      this.favoriteIds.push(itemId);
      nowFav = true;
    }
    for (let i = 0; i < this.manualApps.length; i++) {
      if (this.manualApps[i].id === itemId) {
        this.manualApps[i].isFavorite = nowFav;
      }
    }
    this.persist();
    return nowFav;
  }

  public setPresetBundleOverride(entryId: string, rawBundleName: string): SplitMutationResult {
    const trimmed: string = rawBundleName.trim();
    if (trimmed.length > 0 && !VpnConfigRules.isValidBundleName(trimmed)) {
      return {
        ok: false,
        errorMessage: '鸿蒙 bundleName 格式无效（例如 com.example.app）。',
        affectedCount: 0,
        skippedUnverifiedCount: 0
      };
    }
    const oldVal: string = this.findPresetOverride(entryId);
    let updated: boolean = false;
    for (let i = this.presetOverrides.length - 1; i >= 0; i--) {
      if (this.presetOverrides[i].entryId === entryId) {
        if (trimmed.length === 0) {
          this.presetOverrides.splice(i, 1);
        } else {
          this.presetOverrides[i].bundleName = trimmed;
        }
        updated = true;
      }
    }
    if (!updated && trimmed.length > 0) {
      this.presetOverrides.push({ entryId: entryId, bundleName: trimmed });
    }
    if (oldVal.length > 0 && oldVal !== trimmed) {
      const selIdx: number = this.selectedBundles.indexOf(oldVal);
      if (selIdx >= 0) {
        this.selectedBundles.splice(selIdx, 1);
      }
    }
    this.syncScopeConfirmationAfterSelectionChange();
    this.persist();
    return { ok: true, errorMessage: '', affectedCount: 1, skippedUnverifiedCount: 0 };
  }

  public addManualApp(
    rawBundleName: string,
    rawDisplayName: string,
    selectImmediately: boolean,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const bundle: string = rawBundleName.trim();
    if (!VpnConfigRules.isValidBundleName(bundle)) {
      return {
        ok: false,
        errorMessage: '请输入合法的鸿蒙应用标识（bundleName），例如 com.huawei.hmos.browser。',
        affectedCount: 0,
        skippedUnverifiedCount: 0
      };
    }
    if (selfBundleName.length > 0 && bundle === selfBundleName && this.mode === SplitTunnelMode.ALLOW_LIST) {
      return {
        ok: false,
        errorMessage: '禁止将 LinkFlow 自身加入仅所选分流列表，避免隧道回环。',
        affectedCount: 0,
        skippedUnverifiedCount: 0
      };
    }
    for (let i = 0; i < this.manualApps.length; i++) {
      if (this.manualApps[i].bundleName === bundle) {
        if (selectImmediately && this.selectedBundles.indexOf(bundle) < 0) {
          this.selectedBundles.push(bundle);
          this.syncScopeConfirmationAfterSelectionChange();
          this.persist();
        }
        return {
          ok: true,
          errorMessage: '',
          affectedCount: 1,
          skippedUnverifiedCount: 0
        };
      }
    }

    this.manualSeq += 1;
    const now: number = Date.now();
    const label: string = rawDisplayName.trim().length > 0
      ? rawDisplayName.trim().substring(0, 36)
      : bundle;
    this.manualApps.push({
      id: `manual_${now.toString(36)}_${this.manualSeq}`,
      displayName: label,
      bundleName: bundle,
      isFavorite: false,
      addedAtMs: now
    });
    if (selectImmediately && this.selectedBundles.indexOf(bundle) < 0) {
      if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
        return {
          ok: false,
          errorMessage: `已超过 API 26 允许的最大 ${API26_MAX_SPLIT_APPS} 个应用限制。`,
          affectedCount: 0,
          skippedUnverifiedCount: 0
        };
      }
      this.selectedBundles.push(bundle);
    }
    this.syncScopeConfirmationAfterSelectionChange();
    this.persist();
    return { ok: true, errorMessage: '', affectedCount: 1, skippedUnverifiedCount: 0 };
  }

  public removeManualApp(itemId: string): boolean {
    for (let i = 0; i < this.manualApps.length; i++) {
      if (this.manualApps[i].id === itemId) {
        const b: string = this.manualApps[i].bundleName;
        this.manualApps.splice(i, 1);
        const selIdx: number = this.selectedBundles.indexOf(b);
        if (selIdx >= 0) {
          this.selectedBundles.splice(selIdx, 1);
        }
        const favIdx: number = this.favoriteIds.indexOf(itemId);
        if (favIdx >= 0) {
          this.favoriteIds.splice(favIdx, 1);
        }
        this.syncScopeConfirmationAfterSelectionChange();
        this.persist();
        return true;
      }
    }
    return false;
  }

  public getSelectedBundles(): Array<string> {
    return this.selectedBundles.slice();
  }

  public isSelectionExpandedBeyondDefault(): boolean {
    if (this.mode !== SplitTunnelMode.ALLOW_LIST) {
      return true;
    }
    if (this.selectedBundles.length !== 1) {
      return this.selectedBundles.length > 1;
    }
    return this.selectedBundles[0] !== DEFAULT_CONSERVATIVE_BUNDLE;
  }

  /**
   * Resolves the effective split-tunnel configuration for VpnConfig.
   * Strict fail-closed invariants:
   * 1. ALLOW_LIST with 0 valid bundles (or invalid bundle entries) is REJECTED — NEVER falls back to global!
   * 2. ALLOW_LIST containing selfBundleName is REJECTED to prevent loopback.
   * 3. Expanding scope beyond the conservative browser-only default requires explicit user confirmation.
   * 4. BYPASS_LIST automatically appends selfBundleName into blockedApplications.
   */
  public resolveEffectiveSplitConfig(selfBundleName: string): EffectiveSplitResolution {
    const trimmedSelf: string = selfBundleName.trim();
    const expanded: boolean = this.isSelectionExpandedBeyondDefault();

    if (this.mode === SplitTunnelMode.ALLOW_LIST) {
      if (this.selectedBundles.length === 0) {
        return {
          valid: false,
          mode: this.mode,
          trustedApplications: [],
          blockedApplications: [],
          isExpandedBeyondConservativeDefault: false,
          scopeExpansionConfirmed: this.scopeExpansionConfirmed,
          requiresScopeConfirmation: false,
          summaryText: '仅所选应用（未选择任何有效应用）',
          errorCode: 'ERR_SPLIT_ALLOW_LIST_EMPTY',
          errorMessage: '“仅所选应用”模式白名单为空，已拒绝连接（严禁静默转为全局代理），请至少选择一个有效应用。'
        };
      }
      if (trimmedSelf.length > 0 && this.selectedBundles.indexOf(trimmedSelf) >= 0) {
        return {
          valid: false,
          mode: this.mode,
          trustedApplications: [],
          blockedApplications: [],
          isExpandedBeyondConservativeDefault: expanded,
          scopeExpansionConfirmed: this.scopeExpansionConfirmed,
          requiresScopeConfirmation: false,
          summaryText: '仅所选应用（包含自身应用冲突）',
          errorCode: 'ERR_SPLIT_SELF_LOOPBACK',
          errorMessage: '白名单不能包含 LinkFlow 自身，请移除后再连接。'
        };
      }
    }

    const validation: SplitTunnelValidationResult = VpnConfigRules.validateSplitTunnelSelection(
      this.mode,
      this.selectedBundles,
      trimmedSelf,
      false
    );
    if (!validation.valid) {
      return {
        valid: false,
        mode: this.mode,
        trustedApplications: [],
        blockedApplications: [],
        isExpandedBeyondConservativeDefault: expanded,
        scopeExpansionConfirmed: this.scopeExpansionConfirmed,
        requiresScopeConfirmation: false,
        summaryText: '分流配置校验未通过',
        errorCode: 'ERR_SPLIT_INVALID',
        errorMessage: validation.errors.join('；')
      };
    }

    if (expanded && !this.scopeExpansionConfirmed) {
      return {
        valid: false,
        mode: this.mode,
        trustedApplications: validation.trustedApplications,
        blockedApplications: validation.blockedApplications,
        isExpandedBeyondConservativeDefault: true,
        scopeExpansionConfirmed: false,
        requiresScopeConfirmation: true,
        summaryText: this.buildSummaryText(validation),
        errorCode: 'ERR_SCOPE_CONFIRMATION_REQUIRED',
        errorMessage: '当前分流范围已超出默认“仅系统浏览器”，请确认授权扩大作用范围后再连接。'
      };
    }

    return {
      valid: true,
      mode: this.mode,
      trustedApplications: validation.trustedApplications,
      blockedApplications: validation.blockedApplications,
      isExpandedBeyondConservativeDefault: expanded,
      scopeExpansionConfirmed: this.scopeExpansionConfirmed,
      requiresScopeConfirmation: false,
      summaryText: this.buildSummaryText(validation),
      errorCode: '',
      errorMessage: ''
    };
  }

  private buildSummaryText(validation: SplitTunnelValidationResult): string {
    if (this.mode === SplitTunnelMode.ALL_APPS) {
      return '全量模式（全部应用）';
    }
    if (this.mode === SplitTunnelMode.BYPASS_LIST) {
      const userCount: number = this.selectedBundles.length;
      return userCount > 0 ? `绕过所选（已排除 ${userCount} 个应用）` : '绕过所选（仅排除自身）';
    }
    if (
      validation.trustedApplications.length === 1 &&
      validation.trustedApplications[0] === DEFAULT_CONSERVATIVE_BUNDLE
    ) {
      return '仅所选应用 · 华为系统浏览器';
    }
    return `仅所选应用 · 已选 ${validation.trustedApplications.length} 个应用`;
  }

  private findPresetOverride(entryId: string): string {
    for (let i = 0; i < this.presetOverrides.length; i++) {
      if (this.presetOverrides[i].entryId === entryId) {
        return this.presetOverrides[i].bundleName;
      }
    }
    return '';
  }

  private syncScopeConfirmationAfterSelectionChange(): void {
    // Re-require explicit confirmation whenever selection expands beyond conservative default
    if (!this.isSelectionExpandedBeyondDefault()) {
      this.scopeExpansionConfirmed = false;
    }
  }

  private persist(): boolean {
    const doc: StoredSplitTunnelDocument = {
      schemaVersion: 1,
      mode: this.mode,
      selectedBundles: this.selectedBundles,
      favoriteIds: this.favoriteIds,
      presetBundleOverrides: this.presetOverrides,
      manualApps: this.manualApps,
      scopeExpansionConfirmed: this.scopeExpansionConfirmed,
      updatedAtMs: Date.now()
    };
    return this.storage.writeTextAtomic(SPLIT_TUNNEL_STORAGE_KEY, JSON.stringify(doc, null, 2));
  }
}
