import { SplitTunnelMode } from '../common/ProbeModels';
import { createInitialPresetCatalog, DEFAULT_PRESET_CATEGORIES } from '../common/PresetCatalog';
import type { PresetAppEntry, PresetCategoryId, PresetCategoryMeta, VerificationStatus } from '../common/PresetCatalog';
import {
  CONSERVATIVE_BROWSER_BUNDLE,
  SplitScopeFingerprint
} from '../common/SplitScopeFingerprint';
import type {
  CanonicalSplitScope,
  RoutingFallbackPolicy,
  ScopeExpansionDiff
} from '../common/SplitScopeFingerprint';
import { API26_MAX_SPLIT_APPS, VpnConfigRules } from '../common/VpnConfigRules';
import type { SplitTunnelValidationResult } from '../common/VpnConfigRules';
import type { JsonStorageBackend } from './FileStorageBackend';
import {
  SERVICE_GROUP_GOOGLE_ID,
  SERVICE_GROUP_OPENAI_ID,
  SmartRoutingRules
} from './SmartRoutingRules';
import type {
  ServiceGroupDefinition,
  ServiceGroupsDocument,
  ServiceSelectionResolution,
  SmartRoutingSelection
} from './SmartRoutingRules';
import { AppSearchEngine } from './AppSearchEngine';
import type {
  AnonymousAppSuggestionDraft,
  AppSearchResultItem,
  LocalUserAliasRecord,
  VerifiedAppIdentityRecord
} from './AppSearchEngine';
import type { AppCatalogCandidate, CatalogIdentityStatus } from './AppSearchCatalogData';

export const SPLIT_TUNNEL_STORAGE_KEY: string = 'linkflow_split_tunnel_v1.json';
export const DEFAULT_CONSERVATIVE_BUNDLE: string = CONSERVATIVE_BROWSER_BUNDLE;

export type AppExceptionPolicy = 'auto' | 'force_vpn' | 'force_direct';

export type AppExceptionEffectiveStatus =
  | 'effective_native_and_core'
  | 'effective_service_rule_shared_container'
  | 'blocked_cn_overlap_conflict'
  | 'blocked_layer1_not_captured'
  | 'blocked_layer1_all_apps_direct_conflict'
  | 'inactive_unverified_identity';

export interface AppExceptionRecord {
  stableId: string;
  policy: 'force_vpn' | 'force_direct';
  updatedAtMs: number;
}

export interface PendingAppNoteRecord {
  id: string;
  publicAppName: string;
  createdAtMs: number;
}

export interface AppExceptionAuditItem {
  stableId: string;
  name: string;
  category: string;
  policy: 'force_vpn' | 'force_direct';
  identityStatus: CatalogIdentityStatus;
  verifiedBundleName: string;
  installStateZh: string;
  effectiveStatus: AppExceptionEffectiveStatus;
  effective: boolean;
  layer1Ok: boolean;
  layer2Ok: boolean;
  linkedServiceIds: Array<string>;
  reasonZh: string;
  feasibleActionZh: string;
  disambiguationNoteZh: string;
}

export interface TwoLayerRouteAudit {
  items: Array<AppExceptionAuditItem>;
  effectiveCount: number;
  conflictCount: number;
  unverifiedCount: number;
  hasCnOverlapConflict: boolean;
  hasAllAppsDirectConflict: boolean;
  canOfferFeasibleAllowListMode: boolean;
  feasibleAllowListBundles: Array<string>;
  canOfferFeasibleBypassListMode: boolean;
  feasibleBypassListBundles: Array<string>;
  summaryZh: string;
}

export type NativeAppAvailability =
  | 'verified_selectable'
  | 'scheme_reachable_no_bundle'
  | 'unavailable_api26_permission'
  | 'unverified_manual';

export interface DiscoveredNativeApp {
  id: string;
  displayName: string;
  subtitleZh: string;
  category: PresetCategoryId;
  bundleName: string;
  iconKey: string;
  verificationStatus: VerificationStatus;
  availability: NativeAppAvailability;
  unavailableReasonZh: string;
  linkedServiceIds: Array<string>;
  isSharedContainer: boolean;
}

export interface SplitAppItem {
  id: string;
  displayName: string;
  subtitleZh: string;
  category: PresetCategoryId | 'manual';
  bundleName: string;
  iconKey: string;
  verificationStatus: VerificationStatus;
  availability: NativeAppAvailability;
  unavailableReasonZh: string;
  linkedServiceIds: Array<string>;
  isSharedContainer: boolean;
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
  /** Legacy v1 boolean retained for read migration only; v2 binds authorization to confirmedScopeFingerprint. */
  scopeExpansionConfirmed?: boolean;
  routingPolicy?: RoutingFallbackPolicy;
  enabledServiceIds?: Array<string>;
  userDirectDomains?: Array<string>;
  userProxyDomains?: Array<string>;
  appExceptions?: Array<AppExceptionRecord>;
  verifiedIdentityOverrides?: Array<VerifiedAppIdentityRecord>;
  localUserAliases?: Array<LocalUserAliasRecord>;
  pendingAppNotes?: Array<PendingAppNoteRecord>;
  confirmedScopeFingerprint?: string;
  confirmedScopeSnapshot?: CanonicalSplitScope | null;
  confirmedAppExceptionsSnapshot?: Array<AppExceptionRecord>;
  updatedAtMs: number;
}

export interface EffectiveSplitResolution {
  valid: boolean;
  mode: SplitTunnelMode;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  effectiveServiceIds: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  isExpandedBeyondConservativeDefault: boolean;
  scopeExpansionConfirmed: boolean;
  confirmedScopeFingerprint: string;
  candidateScopeFingerprint: string;
  requiresScopeConfirmation: boolean;
  expansionDiff: ScopeExpansionDiff;
  sharedContainerWarnings: Array<string>;
  twoLayerAudit: TwoLayerRouteAudit;
  summaryText: string;
  errorCode: string;
  errorMessage: string;
}

export interface SplitMutationResult {
  ok: boolean;
  errorMessage: string;
  affectedCount: number;
  skippedUnverifiedCount: number;
  requiresConfirmation: boolean;
}

export interface SplitEditableSnapshot {
  mode: SplitTunnelMode;
  selectedBundles: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  appExceptions: Array<AppExceptionRecord>;
  confirmedScopeFingerprint: string;
  confirmedScopeSnapshot: CanonicalSplitScope | null;
  confirmedAppExceptionsSnapshot: Array<AppExceptionRecord>;
}

/**
 * Manages BOTH app-level HarmonyOS VpnConfig split tunneling (trustedApplications / blockedApplications / ALL_APPS)
 * AND sing-box service-rule smart routing (Smart CN Direct, ChatGPT/OpenAI, Google Suite, WhatsApp/Telegram/GitHub,
 * Smart-Mode direct app exceptions, and Two-Layer Route Audit).
 *
 * Critical P0/P1 security & UX invariants:
 * 1. Scope expansion confirmation is strictly bound to the canonical scope fingerprint
 *    (normalized mode + normalized apps + routingPolicy + effective explicit services + user domain exceptions).
 *    Adding a 3rd app after confirming 2 apps, removing a bypass exclusion, enabling a force_vpn service exception,
 *    or broadening routing policy ALWAYS invalidates prior confirmation and requires fresh confirmation (persisted across reloads!).
 * 2. Cancelling a pending scope expansion cleanly restores the last confirmed (or conservative default) config.
 * 3. Empty/invalid ALLOW_LIST or self-bundle inclusion is REJECTED fail-closed (never silently turns global).
 * 4. Existing/new users stay at conservative browser-only default until explicitly confirmed.
 * 5. Two-Layer Route Audit checks BOTH OS VpnConfig capture AND sing-box core path:
 *    - Unverified native candidates NEVER enter VpnConfig and NEVER fake effect.
 *    - Domestic apps marked force_vpn under CN-direct mode report blocked_cn_overlap_conflict honestly
 *      (NEVER silently proxying all of Tencent/CN) and offer a user-confirmed feasible ALLOW_LIST + global_proxy mode.
 */
export class SplitTunnelStore {
  private readonly storage: JsonStorageBackend;
  private readonly searchEngine: AppSearchEngine = new AppSearchEngine();
  private serviceGroupsDoc: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups();
  private discoveredNativeApps: Array<DiscoveredNativeApp> = [];
  private mode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  private selectedBundles: Array<string> = [DEFAULT_CONSERVATIVE_BUNDLE];
  private favoriteIds: Array<string> = ['verified_hmos_browser'];
  private presetOverrides: Array<PresetBundleOverride> = [];
  private manualApps: Array<ManualAppRecord> = [];
  private routingPolicy: RoutingFallbackPolicy = 'overseas_proxy';
  private enabledServiceIds: Array<string> = [];
  private userDirectDomains: Array<string> = [];
  private userProxyDomains: Array<string> = [];
  private appExceptions: Array<AppExceptionRecord> = [];
  private verifiedIdentityOverrides: Array<VerifiedAppIdentityRecord> = [];
  private localUserAliases: Array<LocalUserAliasRecord> = [];
  private pendingAppNotes: Array<PendingAppNoteRecord> = [];
  private confirmedScopeFingerprint: string = '';
  private confirmedScopeSnapshot: CanonicalSplitScope | null = null;
  private confirmedAppExceptionsSnapshot: Array<AppExceptionRecord> = [];
  private manualSeq: number = 0;

  public constructor(storage: JsonStorageBackend, serviceGroupsDoc?: ServiceGroupsDocument) {
    this.storage = storage;
    if (serviceGroupsDoc !== undefined) {
      this.serviceGroupsDoc = serviceGroupsDoc;
    }
    this.reload();
  }

  public setServiceGroupsDocument(doc: ServiceGroupsDocument): void {
    this.serviceGroupsDoc = doc;
  }

  public getServiceGroupsDocument(): ServiceGroupsDocument {
    return this.serviceGroupsDoc;
  }

  public getAppSearchEngine(): AppSearchEngine {
    return this.searchEngine;
  }

  public setDiscoveredNativeApps(apps: Array<DiscoveredNativeApp>): void {
    this.discoveredNativeApps = apps.slice();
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

      if (
        parsed.routingPolicy === 'designated_only' ||
        parsed.routingPolicy === 'overseas_proxy' ||
        parsed.routingPolicy === 'global_proxy'
      ) {
        this.routingPolicy = parsed.routingPolicy;
      } else {
        // Legacy v1 users remain on conservative smart CN direct inside their existing app scope (no silent app expansion)
        this.routingPolicy = 'overseas_proxy';
      }
      this.enabledServiceIds = Array.isArray(parsed.enabledServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.enabledServiceIds, false)
        : [];
      this.userDirectDomains = Array.isArray(parsed.userDirectDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.userDirectDomains, true)
        : [];
      this.userProxyDomains = Array.isArray(parsed.userProxyDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.userProxyDomains, true)
        : [];
      this.appExceptions = Array.isArray(parsed.appExceptions)
        ? this.sanitizeAppExceptions(parsed.appExceptions)
        : [];
      this.verifiedIdentityOverrides = Array.isArray(parsed.verifiedIdentityOverrides)
        ? this.sanitizeVerifiedOverrides(parsed.verifiedIdentityOverrides)
        : [];
      this.localUserAliases = Array.isArray(parsed.localUserAliases)
        ? parsed.localUserAliases.slice()
        : [];
      this.pendingAppNotes = Array.isArray(parsed.pendingAppNotes)
        ? parsed.pendingAppNotes.slice()
        : [];

      // Strict v2 fingerprint binding: NEVER trust an unbound legacy boolean across upgrades!
      const storedFp: string = typeof parsed.confirmedScopeFingerprint === 'string'
        ? parsed.confirmedScopeFingerprint.trim()
        : '';
      if (storedFp.length > 0 && parsed.confirmedScopeSnapshot !== undefined && parsed.confirmedScopeSnapshot !== null) {
        const recomputed: string = SplitScopeFingerprint.computeFingerprint(parsed.confirmedScopeSnapshot);
        if (recomputed === storedFp) {
          this.confirmedScopeFingerprint = storedFp;
          this.confirmedScopeSnapshot = this.cloneScope(parsed.confirmedScopeSnapshot);
          this.confirmedAppExceptionsSnapshot = Array.isArray(parsed.confirmedAppExceptionsSnapshot)
            ? this.cloneAppExceptions(parsed.confirmedAppExceptionsSnapshot)
            : this.cloneAppExceptions(this.appExceptions);
        } else {
          this.confirmedScopeFingerprint = '';
          this.confirmedScopeSnapshot = null;
          this.confirmedAppExceptionsSnapshot = [];
        }
      } else {
        this.confirmedScopeFingerprint = '';
        this.confirmedScopeSnapshot = null;
        this.confirmedAppExceptionsSnapshot = [];
      }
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
    this.routingPolicy = 'overseas_proxy';
    this.enabledServiceIds = [];
    this.userDirectDomains = [];
    this.userProxyDomains = [];
    this.appExceptions = [];
    this.confirmedScopeFingerprint = '';
    this.confirmedScopeSnapshot = null;
    this.confirmedAppExceptionsSnapshot = [];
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

  public getRoutingPolicy(): RoutingFallbackPolicy {
    return this.routingPolicy;
  }

  public getEnabledServiceIds(): Array<string> {
    return this.getEffectiveExplicitServiceIds();
  }

  public getUserDirectDomains(): Array<string> {
    return this.userDirectDomains.slice();
  }

  public getUserProxyDomains(): Array<string> {
    return this.userProxyDomains.slice();
  }

  public getSmartRoutingSelection(activeRuleSetDir: string = ''): SmartRoutingSelection {
    return {
      routingPolicy: this.routingPolicy,
      enabledServiceIds: this.getEffectiveExplicitServiceIds(),
      userDirectDomains: this.userDirectDomains.slice(),
      userProxyDomains: this.userProxyDomains.slice(),
      enableIpv6Rules: true,
      activeRuleSetDir: activeRuleSetDir
    };
  }

  public searchCatalogApps(
    rawQuery: string,
    categoryFilter: string = 'all',
    batchOneOnly: boolean = false
  ): Array<AppSearchResultItem> {
    return this.searchEngine.search(
      rawQuery,
      categoryFilter,
      this.verifiedIdentityOverrides,
      this.localUserAliases,
      batchOneOnly
    );
  }

  public getBatchOneQuickApps(): Array<AppSearchResultItem> {
    return this.searchEngine.getBatchOneQuickStrip(this.verifiedIdentityOverrides);
  }

  public getCatalogCategories(): Array<string> {
    return this.searchEngine.getCategories();
  }

  public getAppExceptions(): Array<AppExceptionRecord> {
    return this.cloneAppExceptions(this.appExceptions);
  }

  public getAppExceptionPolicy(stableId: string): AppExceptionPolicy {
    for (let i = 0; i < this.appExceptions.length; i++) {
      if (this.appExceptions[i].stableId === stableId) {
        return this.appExceptions[i].policy;
      }
    }
    return 'auto';
  }

  /**
   * Injects real device-verified HarmonyOS bundleNames (e.g., from signed catalog update or lawful
   * device verification) so candidates auto-match without ever asking the user to type package names
   * or guessing Android package names.
   */
  public setVerifiedIdentityOverrides(
    records: Array<VerifiedAppIdentityRecord>,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const clean: Array<VerifiedAppIdentityRecord> = this.sanitizeVerifiedOverrides(records);
    this.verifiedIdentityOverrides = clean;

    // Synchronize existing app exceptions with newly verified HarmonyOS identities
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      const bundle: string = this.resolveVerifiedBundleForCandidate(ex.stableId);
      if (bundle.length === 0 || (selfBundleName.length > 0 && bundle === selfBundleName)) {
        continue;
      }
      if (ex.policy === 'force_vpn') {
        if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(bundle) < 0) {
          if (this.selectedBundles.length < API26_MAX_SPLIT_APPS) {
            this.selectedBundles.push(bundle);
          }
        } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
          const idx: number = this.selectedBundles.indexOf(bundle);
          if (idx >= 0) {
            this.selectedBundles.splice(idx, 1);
          }
        }
      } else if (ex.policy === 'force_direct') {
        if (this.mode === SplitTunnelMode.BYPASS_LIST && this.selectedBundles.indexOf(bundle) < 0) {
          if (this.selectedBundles.length < API26_MAX_SPLIT_APPS) {
            this.selectedBundles.push(bundle);
          }
        } else if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.length > 1) {
          const idx: number = this.selectedBundles.indexOf(bundle);
          if (idx >= 0) {
            this.selectedBundles.splice(idx, 1);
          }
        }
      }
    }

    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: clean.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * Direct app-level Smart-Mode exception overlay (highest user priority per app):
   * - 'force_vpn': explicitly designate app to go through VPN (e.g., WhatsApp / QQ)
   * - 'force_direct': explicitly designate app to stay direct (e.g., WeChat)
   * - 'auto': delete explicit exception and restore this app to smart auto mode without touching other apps!
   *
   * Strictly enforces Two-Layer Truth:
   * - NEVER adds unverified candidates to VpnConfig trusted/blocked lists.
   * - NEVER silently switches global mode; if a verified domestic app conflicts with CN-direct core rules,
   *   twoLayerAudit flags blocked_cn_overlap_conflict and offers applyFeasibleAllowListForForceVpnApps().
   */
  public setAppException(
    stableId: string,
    policy: AppExceptionPolicy,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null) {
      return {
        ok: false,
        errorMessage: '未在本地应用目录中找到该条目。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }

    const prevPolicy: AppExceptionPolicy = this.getAppExceptionPolicy(stableId);
    const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(stableId);
    const trimmedSelf: string = selfBundleName.trim();

    if (verifiedBundle.length > 0 && trimmedSelf.length > 0 && verifiedBundle === trimmedSelf && policy === 'force_vpn') {
      return {
        ok: false,
        errorMessage: '禁止将 LinkFlow 自身指定走 VPN，以免引发流量回环。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }

    // Remove existing entry for this stableId first (at most one active rule per app!)
    for (let i = this.appExceptions.length - 1; i >= 0; i--) {
      if (this.appExceptions[i].stableId === stableId) {
        this.appExceptions.splice(i, 1);
      }
    }

    if (policy === 'auto') {
      // Restore OS layer list cleanly ONLY for verified non-default bundle that this exception previously added/excluded
      if (verifiedBundle.length > 0 && verifiedBundle !== DEFAULT_CONSERVATIVE_BUNDLE) {
        if (prevPolicy === 'force_vpn' && this.mode === SplitTunnelMode.ALLOW_LIST) {
          const idx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (idx >= 0 && this.selectedBundles.length > 1) {
            this.selectedBundles.splice(idx, 1);
          }
        } else if (prevPolicy === 'force_direct' && this.mode === SplitTunnelMode.BYPASS_LIST) {
          const idx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (idx >= 0) {
            this.selectedBundles.splice(idx, 1);
          }
        }
      }
      this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
      this.persist();
      const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
      return {
        ok: true,
        errorMessage: '',
        affectedCount: prevPolicy === 'auto' ? 0 : 1,
        skippedUnverifiedCount: 0,
        requiresConfirmation: check.requiresScopeConfirmation
      };
    }

    this.appExceptions.push({
      stableId: stableId,
      policy: policy,
      updatedAtMs: Date.now()
    });

    if (policy === 'force_vpn') {
      if (verifiedBundle.length > 0) {
        if (this.mode === SplitTunnelMode.ALLOW_LIST) {
          if (this.selectedBundles.indexOf(verifiedBundle) < 0) {
            if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
              this.appExceptions.pop();
              return {
                ok: false,
                errorMessage: `分流列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
                affectedCount: 0,
                skippedUnverifiedCount: 0,
                requiresConfirmation: false
              };
            }
            this.selectedBundles.push(verifiedBundle);
          }
        } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
          const bIdx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (bIdx >= 0) {
            this.selectedBundles.splice(bIdx, 1);
          }
        }
      } else if (cand.linkedServiceIds.length > 0) {
        // Isolated non-spillover service rule (e.g. WhatsApp -> whatsapp_core via shared container)
        if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) < 0) {
          this.selectedBundles.push(DEFAULT_CONSERVATIVE_BUNDLE);
        }
      }
    } else if (policy === 'force_direct') {
      if (verifiedBundle.length > 0) {
        if (this.mode === SplitTunnelMode.ALLOW_LIST) {
          const idx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (idx >= 0 && this.selectedBundles.length > 1) {
            this.selectedBundles.splice(idx, 1);
          }
        } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
          if (this.selectedBundles.indexOf(verifiedBundle) < 0) {
            if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
              this.appExceptions.pop();
              return {
                ok: false,
                errorMessage: `绕过列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
                affectedCount: 0,
                skippedUnverifiedCount: 0,
                requiresConfirmation: false
              };
            }
            this.selectedBundles.push(verifiedBundle);
          }
        }
      }
    }

    this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: verifiedBundle.length === 0 && cand.linkedServiceIds.length === 0 ? 1 : 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public removeAppException(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    return this.setAppException(stableId, 'auto', selfBundleName);
  }

  /**
   * User-confirmed feasible mode for domestic force_vpn apps (e.g., QQ -> VPN while WeChat stays Direct):
   * Switches to ALLOW_LIST containing ONLY verified force_vpn bundles + routingPolicy = 'global_proxy',
   * so force_vpn apps genuinely route through VPN even for CN IPs/domains, while WeChat and all other
   * unselected apps bypass VPN cleanly at HarmonyOS OS Layer 1!
   * Always requires explicit bound user confirmation (NEVER silent!).
   */
  public applyFeasibleAllowListForForceVpnApps(selfBundleName: string = ''): SplitMutationResult {
    const audit: TwoLayerRouteAudit = this.evaluateTwoLayerAudit(selfBundleName);
    if (!audit.canOfferFeasibleAllowListMode || audit.feasibleAllowListBundles.length === 0) {
      return {
        ok: false,
        errorMessage: '当前没有已核验真实鸿蒙身份的“指定走 VPN”应用，无法切换到仅所选精确代理模式。',
        affectedCount: 0,
        skippedUnverifiedCount: audit.unverifiedCount,
        requiresConfirmation: false
      };
    }
    this.mode = SplitTunnelMode.ALLOW_LIST;
    this.selectedBundles = audit.feasibleAllowListBundles.slice();
    this.routingPolicy = 'global_proxy';
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: audit.unverifiedCount,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * User-confirmed feasible mode when user has verified force_direct apps while in ALL_APPS:
   * Switches from ALL_APPS to BYPASS_LIST excluding verified force_direct apps so OS Layer 1
   * guarantees zero tunnel capture for those direct apps.
   */
  public applyFeasibleBypassListForForceDirectApps(selfBundleName: string = ''): SplitMutationResult {
    const audit: TwoLayerRouteAudit = this.evaluateTwoLayerAudit(selfBundleName);
    if (!audit.canOfferFeasibleBypassListMode || audit.feasibleBypassListBundles.length === 0) {
      return {
        ok: false,
        errorMessage: '当前没有已核验真实鸿蒙身份的“指定直连”应用，无法切换绕过列表模式。',
        affectedCount: 0,
        skippedUnverifiedCount: audit.unverifiedCount,
        requiresConfirmation: false
      };
    }
    this.mode = SplitTunnelMode.BYPASS_LIST;
    this.selectedBundles = audit.feasibleBypassListBundles.slice();
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: audit.unverifiedCount,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * Safe conflict resolution for a verified domestic app (e.g. QQ under CN-direct mode):
   * Records the app as force_vpn, switches strictly to ALLOW_LIST containing ONLY verified force_vpn
   * apps + global_proxy (NEVER silently expanding to all apps), and requires explicit confirmation.
   */
  public applySafeForceVpnPlanForCandidate(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(stableId);
    const trimmedSelf: string = selfBundleName.trim();
    if (verifiedBundle.length === 0) {
      return {
        ok: false,
        errorMessage: '暂时无法识别这个应用，设置还没生效。',
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    if (trimmedSelf.length > 0 && verifiedBundle === trimmedSelf) {
      return {
        ok: false,
        errorMessage: '不能把 LinkFlow 自身加入 VPN 列表。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const setRes: SplitMutationResult = this.setAppException(stableId, 'force_vpn', trimmedSelf);
    if (!setRes.ok) {
      return setRes;
    }
    return this.applyFeasibleAllowListForForceVpnApps(trimmedSelf);
  }

  /**
   * Safe conflict resolution when user wants a verified app (e.g. 微信) to bypass VPN while in ALL_APPS:
   * Records force_direct and switches cleanly from ALL_APPS to BYPASS_LIST excluding verified direct apps.
   */
  public applySafeForceDirectPlanForCandidate(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(stableId);
    if (verifiedBundle.length === 0) {
      return {
        ok: false,
        errorMessage: '暂时无法识别这个应用，设置还没生效。',
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    const setRes: SplitMutationResult = this.setAppException(stableId, 'force_direct', selfBundleName);
    if (!setRes.ok) {
      return setRes;
    }
    if (this.mode === SplitTunnelMode.ALL_APPS) {
      return this.applyFeasibleBypassListForForceDirectApps(selfBundleName);
    }
    return setRes;
  }

  /**
   * Includes Huawei Browser in the active managed scope and enables an isolated website rule (e.g. WhatsApp web)
   * when the user previously excluded Huawei Browser. Never expands beyond browser + explicit service rule.
   */
  public includeBrowserAndEnableWebRule(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null || cand.linkedServiceIds.length === 0) {
      return {
        ok: false,
        errorMessage: '该项目没有可用的浏览器网站规则。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    if (this.mode === SplitTunnelMode.BYPASS_LIST) {
      const idx: number = this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE);
      if (idx >= 0) {
        this.selectedBundles.splice(idx, 1);
      }
    } else if (this.mode === SplitTunnelMode.ALLOW_LIST) {
      if (this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) < 0) {
        this.selectedBundles.push(DEFAULT_CONSERVATIVE_BUNDLE);
      }
    }
    return this.setAppException(stableId, 'force_vpn', selfBundleName);
  }

  /**
   * Returns a bundleName -> human Chinese app name map from verified catalog identities, overrides, and presets,
   * so user-facing summaries NEVER expose raw package names.
   */
  public getKnownBundleNameMap(): Map<string, string> {
    const map: Map<string, string> = new Map<string, string>();
    map.set(DEFAULT_CONSERVATIVE_BUNDLE, '华为浏览器');
    for (let i = 0; i < this.verifiedIdentityOverrides.length; i++) {
      const ov: VerifiedAppIdentityRecord = this.verifiedIdentityOverrides[i];
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ov.stableId);
      if (cand !== null && ov.bundleName.trim().length > 0) {
        map.set(ov.bundleName.trim(), cand.name);
      }
    }
    const allApps: Array<SplitAppItem> = this.getAllApps();
    for (let i = 0; i < allApps.length; i++) {
      if (allApps[i].bundleName.trim().length > 0 && allApps[i].displayName.trim().length > 0) {
        if (!map.has(allApps[i].bundleName.trim())) {
          map.set(allApps[i].bundleName.trim(), allApps[i].displayName.trim());
        }
      }
    }
    return map;
  }

  /**
   * Local-only pending note for unlisted apps: stores ONLY the public app name locally and
   * generates ZERO VPN / routing / DNS rules (NEVER guesses package names, NEVER uploads).
   */
  public saveLocalPendingAppNote(rawPublicAppName: string): PendingAppNoteRecord | null {
    const cleaned: string = rawPublicAppName.trim().replace(/[\r\n\t]+/g, ' ').substring(0, 48);
    if (cleaned.length === 0) {
      return null;
    }
    for (let i = 0; i < this.pendingAppNotes.length; i++) {
      if (this.pendingAppNotes[i].publicAppName.toLowerCase() === cleaned.toLowerCase()) {
        return this.pendingAppNotes[i];
      }
    }
    this.manualSeq += 1;
    const rec: PendingAppNoteRecord = {
      id: `pending_${Date.now().toString(36)}_${this.manualSeq}`,
      publicAppName: cleaned,
      createdAtMs: Date.now()
    };
    this.pendingAppNotes.push(rec);
    this.persist();
    return rec;
  }

  public getPendingAppNotes(): Array<PendingAppNoteRecord> {
    return this.pendingAppNotes.slice();
  }

  public removeLocalPendingAppNote(id: string): boolean {
    for (let i = 0; i < this.pendingAppNotes.length; i++) {
      if (this.pendingAppNotes[i].id === id) {
        this.pendingAppNotes.splice(i, 1);
        this.persist();
        return true;
      }
    }
    return false;
  }

  public buildAnonymousSuggestionDraft(rawPublicAppName: string): AnonymousAppSuggestionDraft | null {
    return AppSearchEngine.buildAnonymousSuggestionDraft(rawPublicAppName);
  }

  public addLocalAppAlias(stableId: string, rawAlias: string): boolean {
    const cleaned: string = rawAlias.trim().substring(0, 32);
    if (cleaned.length === 0 || this.searchEngine.getCandidateById(stableId) === null) {
      return false;
    }
    for (let i = 0; i < this.localUserAliases.length; i++) {
      if (
        this.localUserAliases[i].stableId === stableId &&
        this.localUserAliases[i].alias.toLowerCase() === cleaned.toLowerCase()
      ) {
        return true;
      }
    }
    this.localUserAliases.push({ stableId: stableId, alias: cleaned });
    this.persist();
    return true;
  }

  public isScopeExpansionConfirmed(selfBundleName: string = ''): boolean {
    const res: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return res.scopeExpansionConfirmed;
  }

  /**
   * Explicitly binds user confirmation to the EXACT current normalized scope
   * (mode + effective apps + routingPolicy + effective explicit services + user domain exceptions).
   */
  public setScopeExpansionConfirmed(confirmed: boolean, selfBundleName: string = ''): void {
    if (!confirmed) {
      this.confirmedScopeFingerprint = '';
      this.confirmedScopeSnapshot = null;
      this.confirmedAppExceptionsSnapshot = [];
      this.persist();
      return;
    }
    const candidate: CanonicalSplitScope = this.buildCandidateScope(selfBundleName);
    this.confirmedScopeSnapshot = this.cloneScope(candidate);
    this.confirmedScopeFingerprint = SplitScopeFingerprint.computeFingerprint(candidate);
    this.confirmedAppExceptionsSnapshot = this.cloneAppExceptions(this.appExceptions);
    this.persist();
  }

  /**
   * Cancels an unconfirmed scope expansion and cleanly restores the previously confirmed
   * scope (or the conservative browser-only default if no wider scope was ever confirmed).
   */
  public cancelPendingScopeExpansion(): boolean {
    const target: CanonicalSplitScope = this.confirmedScopeSnapshot !== null
      ? this.cloneScope(this.confirmedScopeSnapshot)
      : SplitScopeFingerprint.createConservativeBaseline();

    this.mode = target.mode;
    if (target.mode === SplitTunnelMode.ALLOW_LIST) {
      this.selectedBundles = target.trustedApplications.slice();
    } else if (target.mode === SplitTunnelMode.BYPASS_LIST) {
      this.selectedBundles = target.blockedApplications.slice();
    } else {
      this.selectedBundles = [];
    }
    this.routingPolicy = target.routingPolicy;
    this.enabledServiceIds = target.enabledServiceIds.slice();
    this.userProxyDomains = target.userProxyDomains.slice();
    this.userDirectDomains = target.userDirectDomains.slice();
    this.appExceptions = this.confirmedScopeSnapshot !== null
      ? this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot)
      : [];
    this.persist();
    return true;
  }

  public setMode(newMode: SplitTunnelMode, explicitUserConfirmation: boolean = false, selfBundleName: string = ''): void {
    this.mode = newMode;
    if (explicitUserConfirmation) {
      this.setScopeExpansionConfirmed(true, selfBundleName);
      return;
    }
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
  }

  public setRoutingPolicy(policy: RoutingFallbackPolicy, selfBundleName: string = ''): SplitMutationResult {
    this.routingPolicy = policy;
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * One-tap "智能分流（国内直连）": activates CN direct + overseas default proxy +
   * ChatGPT/OpenAI + Google 全家桶 service groups while preserving the user's current
   * app capture mode (NEVER silently expanding app capture from browser-only to ALL_APPS!).
   */
  public applyOneTapSmartCnDirect(selfBundleName: string = ''): SplitMutationResult {
    this.routingPolicy = 'overseas_proxy';
    const openaiIds: Array<string> = SmartRoutingRules.getAllServiceIdsInGroup(this.serviceGroupsDoc, SERVICE_GROUP_OPENAI_ID);
    const googleIds: Array<string> = SmartRoutingRules.getAllServiceIdsInGroup(this.serviceGroupsDoc, SERVICE_GROUP_GOOGLE_ID);
    const merged: Array<string> = this.enabledServiceIds.concat(openaiIds).concat(googleIds);
    this.enabledServiceIds = SplitScopeFingerprint.normalizeSortedUnique(merged, false);

    // Ensure conservative browser carrier is present if in ALLOW_LIST with empty selection
    if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.length === 0) {
      this.selectedBundles = [DEFAULT_CONSERVATIVE_BUNDLE];
    }

    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: this.enabledServiceIds.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public isServiceGroupEnabled(groupId: string): boolean {
    const ids: Array<string> = SmartRoutingRules.getAllServiceIdsInGroup(this.serviceGroupsDoc, groupId);
    for (let i = 0; i < ids.length; i++) {
      if (this.enabledServiceIds.indexOf(ids[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  public isServiceGroupAllSelected(groupId: string): boolean {
    const ids: Array<string> = SmartRoutingRules.getAllServiceIdsInGroup(this.serviceGroupsDoc, groupId);
    if (ids.length === 0) {
      return false;
    }
    for (let i = 0; i < ids.length; i++) {
      if (this.enabledServiceIds.indexOf(ids[i]) < 0) {
        return false;
      }
    }
    return true;
  }

  public toggleServiceGroup(groupId: string, enable: boolean, selfBundleName: string = ''): SplitMutationResult {
    const ids: Array<string> = SmartRoutingRules.getAllServiceIdsInGroup(this.serviceGroupsDoc, groupId);
    if (ids.length === 0) {
      return {
        ok: false,
        errorMessage: '未找到对应的服务规则组。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    let affected: number = 0;
    if (enable) {
      for (let i = 0; i < ids.length; i++) {
        if (this.enabledServiceIds.indexOf(ids[i]) < 0) {
          this.enabledServiceIds.push(ids[i]);
          affected += 1;
        }
      }
      // Guarantee shared browser carrier in ALLOW_LIST when user enables web/container services
      if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) < 0) {
        this.selectedBundles.push(DEFAULT_CONSERVATIVE_BUNDLE);
      }
    } else {
      for (let i = 0; i < ids.length; i++) {
        const idx: number = this.enabledServiceIds.indexOf(ids[i]);
        if (idx >= 0) {
          this.enabledServiceIds.splice(idx, 1);
          affected += 1;
        }
      }
    }
    this.enabledServiceIds = SplitScopeFingerprint.normalizeSortedUnique(this.enabledServiceIds, false);
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: affected,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public toggleServiceItem(serviceId: string, enable: boolean, selfBundleName: string = ''): SplitMutationResult {
    const trimmed: string = serviceId.trim();
    let affected: number = 0;
    const idx: number = this.enabledServiceIds.indexOf(trimmed);
    if (enable && idx < 0) {
      this.enabledServiceIds.push(trimmed);
      affected = 1;
      if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) < 0) {
        this.selectedBundles.push(DEFAULT_CONSERVATIVE_BUNDLE);
      }
    } else if (!enable && idx >= 0) {
      this.enabledServiceIds.splice(idx, 1);
      affected = 1;
    }
    this.enabledServiceIds = SplitScopeFingerprint.normalizeSortedUnique(this.enabledServiceIds, false);
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: affected,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public addUserDomainException(domain: string, target: 'direct' | 'proxy', selfBundleName: string = ''): SplitMutationResult {
    const norm: string = domain.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
    if (!SmartRoutingRules.isValidDomainRule(norm)) {
      return {
        ok: false,
        errorMessage: '请输入合法的域名（例如 example.com），不要包含协议头或路径。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    if (target === 'direct') {
      const oppIdx: number = this.userProxyDomains.indexOf(norm);
      if (oppIdx >= 0) {
        this.userProxyDomains.splice(oppIdx, 1);
      }
      if (this.userDirectDomains.indexOf(norm) < 0) {
        this.userDirectDomains.push(norm);
      }
      this.userDirectDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userDirectDomains, true);
    } else {
      const oppIdx: number = this.userDirectDomains.indexOf(norm);
      if (oppIdx >= 0) {
        this.userDirectDomains.splice(oppIdx, 1);
      }
      if (this.userProxyDomains.indexOf(norm) < 0) {
        this.userProxyDomains.push(norm);
      }
      this.userProxyDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userProxyDomains, true);
    }
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public removeUserDomainException(domain: string, target: 'direct' | 'proxy', selfBundleName: string = ''): SplitMutationResult {
    const norm: string = domain.trim().toLowerCase();
    const arr: Array<string> = target === 'direct' ? this.userDirectDomains : this.userProxyDomains;
    const idx: number = arr.indexOf(norm);
    if (idx < 0) {
      return { ok: false, errorMessage: '未找到该例外域名。', affectedCount: 0, skippedUnverifiedCount: 0, requiresConfirmation: false };
    }
    arr.splice(idx, 1);
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public getAllApps(): Array<SplitAppItem> {
    const baseDoc = createInitialPresetCatalog();
    const out: Array<SplitAppItem> = [];
    const seenIds: Set<string> = new Set<string>();

    // 1. Device-verified conservative default native HarmonyOS browser
    out.push({
      id: 'verified_hmos_browser',
      displayName: '华为浏览器',
      subtitleZh: '真机已验证原生浏览器（共享网页容器）',
      category: 'browser',
      bundleName: DEFAULT_CONSERVATIVE_BUNDLE,
      iconKey: 'app_hmos_browser',
      verificationStatus: 'device_verified',
      availability: 'verified_selectable',
      unavailableReasonZh: '',
      linkedServiceIds: [],
      isSharedContainer: true,
      sourceNote: 'HarmonyOS 7.0 真机实测已验证应用，作为保守初始作用范围。',
      isFavorite: this.favoriteIds.indexOf('verified_hmos_browser') >= 0,
      isManual: false,
      selected: this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) >= 0
    });
    seenIds.add('verified_hmos_browser');

    // 2. Platform-discovered verified native apps (when supplied via lawful public APIs)
    for (let d = 0; d < this.discoveredNativeApps.length; d++) {
      const na: DiscoveredNativeApp = this.discoveredNativeApps[d];
      if (seenIds.has(na.id) || na.bundleName === DEFAULT_CONSERVATIVE_BUNDLE) {
        continue;
      }
      seenIds.add(na.id);
      out.push({
        id: na.id,
        displayName: na.displayName,
        subtitleZh: na.subtitleZh,
        category: na.category,
        bundleName: na.bundleName,
        iconKey: na.iconKey,
        verificationStatus: na.verificationStatus,
        availability: na.availability,
        unavailableReasonZh: na.unavailableReasonZh,
        linkedServiceIds: na.linkedServiceIds.slice(),
        isSharedContainer: na.isSharedContainer,
        sourceNote: na.subtitleZh,
        isFavorite: this.favoriteIds.indexOf(na.id) >= 0,
        isManual: false,
        selected: na.bundleName.length > 0 && this.selectedBundles.indexOf(na.bundleName) >= 0
      });
    }

    // 3. Preset catalog entries (PresetCatalog.ets kept untouched for Stage 1 tests; mapped cleanly to real service rules!)
    for (let i = 0; i < baseDoc.entries.length; i++) {
      const entry: PresetAppEntry = baseDoc.entries[i];
      const overrideBundle: string = this.findPresetOverride(entry.id);
      const effectiveBundle: string = overrideBundle.length > 0 ? overrideBundle : entry.bundleName;
      const linkedSvc: Array<string> = this.mapPresetEntryToServiceIds(entry.id);
      const iconKey: string = this.mapPresetEntryToIconKey(entry.id);
      const serviceSelected: boolean = linkedSvc.length > 0 && this.areAnyServicesEnabled(linkedSvc);
      const bundleSelected: boolean = effectiveBundle.length > 0 && this.selectedBundles.indexOf(effectiveBundle) >= 0;

      out.push({
        id: entry.id,
        displayName: entry.displayName,
        subtitleZh: linkedSvc.length > 0
          ? '独立鸿蒙应用未核实，已接入真实服务域名与分流 DNS 规则（经浏览器/共享容器生效）'
          : '独立鸿蒙原生应用当前受 API 26 权限边界限制不可枚举',
        category: entry.category,
        bundleName: effectiveBundle,
        iconKey: iconKey,
        verificationStatus: entry.verificationStatus,
        availability: effectiveBundle.length > 0
          ? 'unverified_manual'
          : (linkedSvc.length > 0 ? 'scheme_reachable_no_bundle' : 'unavailable_api26_permission'),
        unavailableReasonZh: effectiveBundle.length > 0
          ? ''
          : (linkedSvc.length > 0
            ? 'HarmonyOS 7.0 普通第三方应用无全机应用枚举权限且不猜测 Android 包名；勾选后将自动启用对应的 sing-box 服务分流规则并通过共享浏览器生效。'
            : 'HarmonyOS 7.0 API 26 将全机应用清单权限限制为系统/企业应用；请使用“智能分流（国内直连）”或下方服务规则组完成分流。'),
        linkedServiceIds: linkedSvc,
        isSharedContainer: linkedSvc.length > 0,
        sourceNote: entry.sourceNote,
        isFavorite: this.favoriteIds.indexOf(entry.id) >= 0,
        isManual: false,
        selected: bundleSelected || serviceSelected
      });
    }

    // 4. Legacy manual apps (retained solely for backward compatibility / debug tests; hidden from normal user UI)
    for (let j = 0; j < this.manualApps.length; j++) {
      const m: ManualAppRecord = this.manualApps[j];
      out.push({
        id: m.id,
        displayName: m.displayName,
        subtitleZh: '已保存条目',
        category: 'manual',
        bundleName: m.bundleName,
        iconKey: 'app_generic',
        verificationStatus: 'unverified',
        availability: 'unverified_manual',
        unavailableReasonZh: '',
        linkedServiceIds: [],
        isSharedContainer: false,
        sourceNote: '历史手动条目',
        isFavorite: m.isFavorite || this.favoriteIds.indexOf(m.id) >= 0,
        isManual: true,
        selected: this.selectedBundles.indexOf(m.bundleName) >= 0
      });
    }

    return out;
  }

  public getSelectableNativeApps(): Array<SplitAppItem> {
    const all: Array<SplitAppItem> = this.getAllApps();
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].bundleName.length > 0 && VpnConfigRules.isValidBundleName(all[i].bundleName)) {
        out.push(all[i]);
      }
    }
    return out;
  }

  public selectAllAvailableApps(selectAll: boolean, selfBundleName: string = ''): SplitMutationResult {
    const selectable: Array<SplitAppItem> = this.getSelectableNativeApps();
    let affected: number = 0;
    if (selectAll) {
      for (let i = 0; i < selectable.length; i++) {
        const b: string = selectable[i].bundleName;
        if (this.mode === SplitTunnelMode.ALLOW_LIST && selfBundleName.length > 0 && b === selfBundleName) {
          continue;
        }
        if (this.selectedBundles.indexOf(b) < 0) {
          if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
            return {
              ok: false,
              errorMessage: `分流列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
              affectedCount: affected,
              skippedUnverifiedCount: 0,
              requiresConfirmation: false
            };
          }
          this.selectedBundles.push(b);
          affected += 1;
        }
      }
    } else {
      affected = this.selectedBundles.length;
      this.selectedBundles = [];
    }
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: affected,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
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
        const hitSub: boolean = item.subtitleZh.toLowerCase().indexOf(normQuery) >= 0;
        if (!hitName && !hitSub) {
          continue;
        }
      }
      out.push(item);
    }
    return out;
  }

  public isCategoryEnabled(category: PresetCategoryId): boolean {
    const items: Array<SplitAppItem> = this.filterApps(category, '', false);
    for (let i = 0; i < items.length; i++) {
      if (items[i].selected) {
        return true;
      }
    }
    const catServices: Array<string> = SmartRoutingRules.getPresetCategoryServiceIds(category);
    return catServices.length > 0 && this.areAnyServicesEnabled(catServices);
  }

  /**
   * Batch-toggles a preset category.
   * For categories with verified native apps (e.g., browser), toggles those apps.
   * For categories whose HarmonyOS native apps are unverified (e.g., ai_tools, mail, maps, video),
   * activates/deactivates the real backing sing-box service rules AND ensures the shared browser carrier is included!
   */
  public toggleCategory(category: PresetCategoryId, enable: boolean, selfBundleName: string = ''): SplitMutationResult {
    const items: Array<SplitAppItem> = this.filterApps(category, '', false);
    let affected: number = 0;
    let skippedUnverified: number = 0;

    for (let i = 0; i < items.length; i++) {
      const item: SplitAppItem = items[i];
      if (item.bundleName.length > 0 && VpnConfigRules.isValidBundleName(item.bundleName)) {
        if (enable) {
          if (this.selectedBundles.indexOf(item.bundleName) < 0) {
            if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
              return {
                ok: false,
                errorMessage: `分流列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
                affectedCount: affected,
                skippedUnverifiedCount: skippedUnverified,
                requiresConfirmation: false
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
      } else if (item.linkedServiceIds.length === 0) {
        skippedUnverified += 1;
      }
    }

    // Activate/deactivate linked real sing-box service rules for the category (fixes AI Tools / Maps / Video / Mail no-op!)
    const catServiceIds: Array<string> = SmartRoutingRules.getPresetCategoryServiceIds(category);
    if (catServiceIds.length > 0) {
      for (let s = 0; s < catServiceIds.length; s++) {
        const sid: string = catServiceIds[s];
        const sIdx: number = this.enabledServiceIds.indexOf(sid);
        if (enable && sIdx < 0) {
          this.enabledServiceIds.push(sid);
          affected += 1;
        } else if (!enable && sIdx >= 0) {
          this.enabledServiceIds.splice(sIdx, 1);
          affected += 1;
        }
      }
      this.enabledServiceIds = SplitScopeFingerprint.normalizeSortedUnique(this.enabledServiceIds, false);
      if (enable && this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) < 0) {
        this.selectedBundles.push(DEFAULT_CONSERVATIVE_BUNDLE);
      }
    }

    if (affected === 0 && enable && skippedUnverified > 0) {
      return {
        ok: false,
        errorMessage: '该分类下暂无可枚举的原生应用或预设服务规则；请使用“智能分流（国内直连）”按目标服务分流。',
        affectedCount: 0,
        skippedUnverifiedCount: skippedUnverified,
        requiresConfirmation: false
      };
    }

    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: affected,
      skippedUnverifiedCount: skippedUnverified,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public togglePresetOrAppById(itemId: string, selfBundleName: string = ''): SplitMutationResult {
    const all: Array<SplitAppItem> = this.getAllApps();
    for (let i = 0; i < all.length; i++) {
      if (all[i].id === itemId) {
        const item: SplitAppItem = all[i];
        if (item.bundleName.length > 0 && VpnConfigRules.isValidBundleName(item.bundleName)) {
          return this.toggleAppSelection(item.bundleName, selfBundleName);
        }
        if (item.linkedServiceIds.length > 0) {
          const currentlyOn: boolean = this.areAnyServicesEnabled(item.linkedServiceIds);
          let changed: number = 0;
          for (let j = 0; j < item.linkedServiceIds.length; j++) {
            const r = this.toggleServiceItem(item.linkedServiceIds[j], !currentlyOn, selfBundleName);
            changed += r.affectedCount;
          }
          const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
          return {
            ok: true,
            errorMessage: '',
            affectedCount: changed,
            skippedUnverifiedCount: 0,
            requiresConfirmation: check.requiresScopeConfirmation
          };
        }
        return {
          ok: false,
          errorMessage: item.unavailableReasonZh.length > 0 ? item.unavailableReasonZh : '当前条目不可直接按独立应用分流。',
          affectedCount: 0,
          skippedUnverifiedCount: 1,
          requiresConfirmation: false
        };
      }
    }
    return { ok: false, errorMessage: '未找到指定应用条目。', affectedCount: 0, skippedUnverifiedCount: 0, requiresConfirmation: false };
  }

  public toggleAppSelection(bundleName: string, selfBundleName: string = ''): SplitMutationResult {
    const trimmed: string = bundleName.trim();
    if (trimmed.length === 0 || !VpnConfigRules.isValidBundleName(trimmed)) {
      return {
        ok: false,
        errorMessage: '应用标识格式无效，不可下发至系统 VPN 分流。',
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    if (this.mode === SplitTunnelMode.ALLOW_LIST && selfBundleName.length > 0 && trimmed === selfBundleName) {
      return {
        ok: false,
        errorMessage: '禁止将 LinkFlow 自身加入仅所选白名单，以免引发流量回环。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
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
          skippedUnverifiedCount: 0,
          requiresConfirmation: false
        };
      }
      this.selectedBundles.push(trimmed);
    }
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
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

  public setPresetBundleOverride(entryId: string, rawBundleName: string, selfBundleName: string = ''): SplitMutationResult {
    const trimmed: string = rawBundleName.trim();
    if (trimmed.length > 0 && !VpnConfigRules.isValidBundleName(trimmed)) {
      return {
        ok: false,
        errorMessage: '应用标识格式无效。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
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
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return { ok: true, errorMessage: '', affectedCount: 1, skippedUnverifiedCount: 0, requiresConfirmation: check.requiresScopeConfirmation };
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
        errorMessage: '应用标识格式无效。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    if (selfBundleName.length > 0 && bundle === selfBundleName && this.mode === SplitTunnelMode.ALLOW_LIST) {
      return {
        ok: false,
        errorMessage: '禁止将 LinkFlow 自身加入仅所选分流列表，避免隧道回环。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    for (let i = 0; i < this.manualApps.length; i++) {
      if (this.manualApps[i].bundleName === bundle) {
        if (selectImmediately && this.selectedBundles.indexOf(bundle) < 0) {
          if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
            return {
              ok: false,
              errorMessage: `已超过 API 26 允许的最大 ${API26_MAX_SPLIT_APPS} 个应用限制。`,
              affectedCount: 0,
              skippedUnverifiedCount: 0,
              requiresConfirmation: false
            };
          }
          this.selectedBundles.push(bundle);
          this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
          this.persist();
        }
        const chk: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
        return { ok: true, errorMessage: '', affectedCount: 1, skippedUnverifiedCount: 0, requiresConfirmation: chk.requiresScopeConfirmation };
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
          skippedUnverifiedCount: 0,
          requiresConfirmation: false
        };
      }
      this.selectedBundles.push(bundle);
    }
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return { ok: true, errorMessage: '', affectedCount: 1, skippedUnverifiedCount: 0, requiresConfirmation: check.requiresScopeConfirmation };
  }

  public removeManualApp(itemId: string, selfBundleName: string = ''): boolean {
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
        this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
        this.persist();
        return true;
      }
    }
    return false;
  }

  public getSelectedBundles(): Array<string> {
    return this.selectedBundles.slice();
  }

  public isSelectionExpandedBeyondDefault(selfBundleName: string = ''): boolean {
    const candidate: CanonicalSplitScope = this.buildCandidateScope(selfBundleName);
    return !SplitScopeFingerprint.isConservativeBrowserDefault(candidate);
  }

  /**
   * Computes explicit service IDs combining direct service-group toggles AND
   * non-spillover isolated service rules linked to active 'force_vpn' app exceptions
   * (e.g., WhatsApp -> whatsapp_core, ChatGPT -> openai_*).
   * NEVER adds spillover rules for domestic apps like QQ or WeChat!
   */
  public getEffectiveExplicitServiceIds(): Array<string> {
    const merged: Array<string> = this.enabledServiceIds.slice();
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.policy !== 'force_vpn') {
        continue;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      if (cand === null || cand.linkedServiceIds.length === 0) {
        continue;
      }
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        merged.push(cand.linkedServiceIds[j]);
      }
    }
    return SplitScopeFingerprint.normalizeSortedUnique(merged, false);
  }

  /**
   * Two-Layer Verification across BOTH:
   * - Layer 1: HarmonyOS API 26 VpnConfig app capture scope (trustedApplications / blockedApplications / ALL_APPS)
   * - Layer 2: sing-box core routing policy (designated_only / overseas_proxy / global_proxy + isolated service rules)
   *
   * Strictly guarantees:
   * - Unverified native apps NEVER pretend to be effective.
   * - Domestic apps (e.g. QQ) marked force_vpn inside a shared CN-direct TUN are honestly flagged as
   *   'blocked_cn_overlap_conflict' (NOT faked and NOT proxying all of Tencent/CN), with a clear
   *   user-confirmed feasible mode (ALLOW_LIST + global_proxy).
   */
  public evaluateTwoLayerAudit(selfBundleName: string = ''): TwoLayerRouteAudit {
    const trimmedSelf: string = selfBundleName.trim();
    const items: Array<AppExceptionAuditItem> = [];
    let effectiveCount: number = 0;
    let conflictCount: number = 0;
    let unverifiedCount: number = 0;
    let hasCnOverlapConflict: boolean = false;
    let hasAllAppsDirectConflict: boolean = false;
    const feasibleAllowSet: Array<string> = [];
    const feasibleBypassSet: Array<string> = [];

    const sharedContainerCaptured: boolean = this.mode !== SplitTunnelMode.ALLOW_LIST ||
      this.selectedBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) >= 0;

    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      if (cand === null) {
        continue;
      }

      const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(ex.stableId);
      const idStatus: CatalogIdentityStatus = verifiedBundle.length > 0 ? 'device_verified' : 'unverified_candidate';
      const installZh: string = verifiedBundle === DEFAULT_CONSERVATIVE_BUNDLE
        ? '系统浏览器（真机实测已验证）'
        : '安装状态未知（绝不等同于未安装）';

      if (ex.policy === 'force_vpn') {
        if (verifiedBundle.length > 0 && verifiedBundle !== trimmedSelf) {
          if (feasibleAllowSet.indexOf(verifiedBundle) < 0) {
            feasibleAllowSet.push(verifiedBundle);
          }
          const capturedByOs: boolean = this.mode === SplitTunnelMode.ALL_APPS ||
            (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(verifiedBundle) >= 0) ||
            (this.mode === SplitTunnelMode.BYPASS_LIST && this.selectedBundles.indexOf(verifiedBundle) < 0);

          if (!capturedByOs) {
            conflictCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'blocked_layer1_not_captured',
              effective: false,
              layer1Ok: false,
              layer2Ok: this.routingPolicy === 'global_proxy' || !cand.hasCnOverlapRisk,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              reasonZh: `系统应用层尚未将“${cand.name}”纳入 VPN 接管范围，当前指定走 VPN 未生效。`,
              feasibleActionZh: '将已核验应用纳入仅所选/移除绕过列表并确认范围后生效。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else if (cand.hasCnOverlapRisk && this.routingPolicy !== 'global_proxy') {
            conflictCount += 1;
            hasCnOverlapConflict = true;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'blocked_cn_overlap_conflict',
              effective: false,
              layer1Ok: true,
              layer2Ok: false,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              reasonZh: `两层校验拦截：“${cand.name}”服务器位于国内地址段，而 HarmonyOS API 26 共享 TUN 无法按进程区分流量；当前核心处于“国内直连”模式，仍会将其送回直连（严禁伪造生效或扩大代理整个厂商域）。`,
              feasibleActionZh: '可改用经确认的可行模式：仅所选（纳入已核验指定走 VPN 的应用）+ 核心全部代理，微信等其余国内应用在系统层直接绕过 VPN。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else {
            effectiveCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'effective_native_and_core',
              effective: true,
              layer1Ok: true,
              layer2Ok: true,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              reasonZh: `两层已生效：系统应用层已接管“${cand.name}”，sing-box 核心路径将按代理转发。`,
              feasibleActionZh: '',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          }
        } else if (cand.linkedServiceIds.length > 0) {
          if (sharedContainerCaptured) {
            effectiveCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: '',
              installStateZh: installZh,
              effectiveStatus: 'effective_service_rule_shared_container',
              effective: true,
              layer1Ok: true,
              layer2Ok: true,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              reasonZh: `独立服务规则已生效（经华为浏览器/共享容器）：已启用隔离规则 [${cand.linkedServiceIds.join(', ')}]，不波及同厂商其余应用；原生独立客户端待真机核验真实 bundleName 后自动补充应用级绑定。`,
              feasibleActionZh: '',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else {
            conflictCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: '',
              installStateZh: installZh,
              effectiveStatus: 'blocked_layer1_not_captured',
              effective: false,
              layer1Ok: false,
              layer2Ok: true,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              reasonZh: `独立服务规则已就绪，但当前“仅所选”模式未包含华为浏览器共享容器，流量未进入隧道。`,
              feasibleActionZh: '将华为浏览器纳入仅所选列表即可使网页/共享容器访问生效。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          }
        } else {
          unverifiedCount += 1;
          items.push({
            stableId: cand.stableId,
            name: cand.name,
            category: cand.category,
            policy: ex.policy,
            identityStatus: 'unverified_candidate',
            verifiedBundleName: '',
            installStateZh: installZh,
            effectiveStatus: 'inactive_unverified_identity',
            effective: false,
            layer1Ok: false,
            layer2Ok: false,
            linkedServiceIds: [],
            reasonZh: `规则暂未生效：“${cand.name}”尚未在 HarmonyOS 7.0 真机核验真实应用身份（绝不猜测 Android 包名，也不强制代理整个厂商域名）。`,
            feasibleActionZh: '待官方目录更新或真机核验真实鸿蒙身份后自动生效；如需访问网页版，可在智能分流规则中按域名配置。',
            disambiguationNoteZh: cand.disambiguationNoteZh
          });
        }
      } else {
        // policy === 'force_direct'
        if (verifiedBundle.length > 0 && verifiedBundle !== trimmedSelf) {
          if (feasibleBypassSet.indexOf(verifiedBundle) < 0) {
            feasibleBypassSet.push(verifiedBundle);
          }
          const bypassedByOs: boolean = (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(verifiedBundle) < 0) ||
            (this.mode === SplitTunnelMode.BYPASS_LIST && this.selectedBundles.indexOf(verifiedBundle) >= 0);

          if (bypassedByOs) {
            effectiveCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'effective_native_and_core',
              effective: true,
              layer1Ok: true,
              layer2Ok: true,
              linkedServiceIds: [],
              reasonZh: `两层已生效：“${cand.name}”已在系统应用层直接绕过 VPN 隧道，不经代理。`,
              feasibleActionZh: '',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else if (this.mode === SplitTunnelMode.ALL_APPS) {
            conflictCount += 1;
            hasAllAppsDirectConflict = true;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'blocked_layer1_all_apps_direct_conflict',
              effective: false,
              layer1Ok: false,
              layer2Ok: cand.hasCnOverlapRisk && this.routingPolicy !== 'global_proxy',
              linkedServiceIds: [],
              reasonZh: `系统层冲突：当前处于“全量模式”，所有应用均会进入共享 TUN，无法保证“${cand.name}”在系统层完全直连。`,
              feasibleActionZh: '可切换为“绕过所选”模式并将已核验的直连例外应用加入排除列表（需确认）。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else {
            conflictCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'blocked_layer1_not_captured',
              effective: false,
              layer1Ok: false,
              layer2Ok: false,
              linkedServiceIds: [],
              reasonZh: `系统层尚未将“${cand.name}”排除出 VPN 接管范围，请从仅所选列表移除或加入绕过列表。`,
              feasibleActionZh: '',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          }
        } else {
          unverifiedCount += 1;
          items.push({
            stableId: cand.stableId,
            name: cand.name,
            category: cand.category,
            policy: ex.policy,
            identityStatus: 'unverified_candidate',
            verifiedBundleName: '',
            installStateZh: installZh,
            effectiveStatus: 'inactive_unverified_identity',
            effective: false,
            layer1Ok: false,
            layer2Ok: cand.hasCnOverlapRisk && this.routingPolicy !== 'global_proxy',
            linkedServiceIds: [],
            reasonZh: cand.hasCnOverlapRisk && this.routingPolicy !== 'global_proxy'
              ? `应用级直连暂未生效：“${cand.name}”尚未核验真实鸿蒙身份，不能写入系统绕过列表（其国内域名/IP 当前仍会由智能国内直连规则处理）。`
              : `应用级直连暂未生效：“${cand.name}”尚未核验 HarmonyOS 7.0 真实应用身份（绝不猜测 Android 包名）。`,
            feasibleActionZh: '待真实鸿蒙应用身份核验后自动绑定系统绕过列表。',
            disambiguationNoteZh: cand.disambiguationNoteZh
          });
        }
      }
    }

    // If any force_vpn exception uses isolated shared-container service rules (e.g. WhatsApp) alongside
    // verified force_vpn native apps (e.g. QQ), keep feasibleAllowListBundles focused strictly on verified force_vpn apps.
    const canOfferAllow: boolean = hasCnOverlapConflict && feasibleAllowSet.length > 0;
    const canOfferBypass: boolean = hasAllAppsDirectConflict && feasibleBypassSet.length > 0;

    let summaryZh: string = '当前未配置应用级例外，按智能分流规则自动路由。';
    if (items.length > 0) {
      summaryZh = `共 ${items.length} 条应用例外：已生效 ${effectiveCount} 条，两层冲突 ${conflictCount} 条，待核验身份 ${unverifiedCount} 条。`;
    }

    return {
      items: items,
      effectiveCount: effectiveCount,
      conflictCount: conflictCount,
      unverifiedCount: unverifiedCount,
      hasCnOverlapConflict: hasCnOverlapConflict,
      hasAllAppsDirectConflict: hasAllAppsDirectConflict,
      canOfferFeasibleAllowListMode: canOfferAllow,
      feasibleAllowListBundles: feasibleAllowSet,
      canOfferFeasibleBypassListMode: canOfferBypass,
      feasibleBypassListBundles: feasibleBypassSet,
      summaryZh: summaryZh
    };
  }

  /**
   * Resolves the effective split-tunnel + smart-routing configuration for VpnConfig & sing-box.
   * Enforces bound fingerprint confirmation (ZERO confirmation reuse on expansion) AND
   * attaches honest Two-Layer Route Audit results.
   */
  public resolveEffectiveSplitConfig(selfBundleName: string): EffectiveSplitResolution {
    const trimmedSelf: string = selfBundleName.trim();
    const effectiveExplicitServices: Array<string> = this.getEffectiveExplicitServiceIds();
    const resolvedServices: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(
      this.serviceGroupsDoc,
      effectiveExplicitServices
    );
    const twoLayerAudit: TwoLayerRouteAudit = this.evaluateTwoLayerAudit(trimmedSelf);
    const candidate: CanonicalSplitScope = this.buildCandidateScope(trimmedSelf);
    const candFp: string = SplitScopeFingerprint.computeFingerprint(candidate);
    const isConservative: boolean = SplitScopeFingerprint.isConservativeBrowserDefault(candidate);
    const baseline: CanonicalSplitScope = this.confirmedScopeSnapshot !== null
      ? this.confirmedScopeSnapshot
      : SplitScopeFingerprint.createConservativeBaseline();
    const diff: ScopeExpansionDiff = SplitScopeFingerprint.compareAgainstBaseline(baseline, candidate);

    const exactConfirmed: boolean = this.confirmedScopeFingerprint.length > 0 &&
      this.confirmedScopeFingerprint === candFp;

    // Build shared-container warnings whenever browser/shared container carries enabled services
    const sharedWarnings: Array<string> = resolvedServices.sharedContainerWarnings.slice();
    if (
      this.mode === SplitTunnelMode.ALLOW_LIST &&
      candidate.trustedApplications.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) >= 0 &&
      resolvedServices.effectiveIds.length > 0 &&
      sharedWarnings.length === 0
    ) {
      sharedWarnings.push('华为浏览器作为共享网页容器纳入分流：容器内其他国内网页将遵循国内直连规则，仅命中指定服务或境外规则的请求经代理转发。');
    }

    if (this.mode === SplitTunnelMode.ALLOW_LIST) {
      if (this.selectedBundles.length === 0) {
        return {
          valid: false,
          mode: this.mode,
          trustedApplications: [],
          blockedApplications: [],
          routingPolicy: this.routingPolicy,
          enabledServiceIds: effectiveExplicitServices,
          effectiveServiceIds: resolvedServices.effectiveIds,
          userDirectDomains: this.userDirectDomains.slice(),
          userProxyDomains: this.userProxyDomains.slice(),
          isExpandedBeyondConservativeDefault: false,
          scopeExpansionConfirmed: false,
          confirmedScopeFingerprint: this.confirmedScopeFingerprint,
          candidateScopeFingerprint: candFp,
          requiresScopeConfirmation: false,
          expansionDiff: diff,
          sharedContainerWarnings: sharedWarnings,
          twoLayerAudit: twoLayerAudit,
          summaryText: '仅所选应用（未选择任何有效应用）',
          errorCode: 'ERR_SPLIT_ALLOW_LIST_EMPTY',
          errorMessage: '“仅所选应用”模式白名单为空，已拒绝连接（严禁静默转为全量代理），请至少选择一个有效应用。'
        };
      }
      if (trimmedSelf.length > 0 && this.selectedBundles.indexOf(trimmedSelf) >= 0) {
        return {
          valid: false,
          mode: this.mode,
          trustedApplications: [],
          blockedApplications: [],
          routingPolicy: this.routingPolicy,
          enabledServiceIds: effectiveExplicitServices,
          effectiveServiceIds: resolvedServices.effectiveIds,
          userDirectDomains: this.userDirectDomains.slice(),
          userProxyDomains: this.userProxyDomains.slice(),
          isExpandedBeyondConservativeDefault: !isConservative,
          scopeExpansionConfirmed: false,
          confirmedScopeFingerprint: this.confirmedScopeFingerprint,
          candidateScopeFingerprint: candFp,
          requiresScopeConfirmation: false,
          expansionDiff: diff,
          sharedContainerWarnings: sharedWarnings,
          twoLayerAudit: twoLayerAudit,
          summaryText: '仅所选应用（包含应用自身冲突）',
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
        routingPolicy: this.routingPolicy,
        enabledServiceIds: effectiveExplicitServices,
        effectiveServiceIds: resolvedServices.effectiveIds,
        userDirectDomains: this.userDirectDomains.slice(),
        userProxyDomains: this.userProxyDomains.slice(),
        isExpandedBeyondConservativeDefault: !isConservative,
        scopeExpansionConfirmed: false,
        confirmedScopeFingerprint: this.confirmedScopeFingerprint,
        candidateScopeFingerprint: candFp,
        requiresScopeConfirmation: false,
        expansionDiff: diff,
        sharedContainerWarnings: sharedWarnings,
        twoLayerAudit: twoLayerAudit,
        summaryText: '分流配置校验未通过',
        errorCode: 'ERR_SPLIT_INVALID',
        errorMessage: validation.errors.join('；')
      };
    }

    const needsConfirm: boolean = !isConservative && !exactConfirmed;
    if (needsConfirm) {
      const impactSummary: string = diff.impactLines.length > 0
        ? diff.impactLines.join('；')
        : `当前作用范围（${this.buildSummaryText(validation, resolvedServices)}）尚未绑定本次确认`;
      return {
        valid: false,
        mode: this.mode,
        trustedApplications: validation.trustedApplications,
        blockedApplications: validation.blockedApplications,
        routingPolicy: this.routingPolicy,
        enabledServiceIds: effectiveExplicitServices,
        effectiveServiceIds: resolvedServices.effectiveIds,
        userDirectDomains: this.userDirectDomains.slice(),
        userProxyDomains: this.userProxyDomains.slice(),
        isExpandedBeyondConservativeDefault: true,
        scopeExpansionConfirmed: false,
        confirmedScopeFingerprint: this.confirmedScopeFingerprint,
        candidateScopeFingerprint: candFp,
        requiresScopeConfirmation: true,
        expansionDiff: diff,
        sharedContainerWarnings: sharedWarnings,
        twoLayerAudit: twoLayerAudit,
        summaryText: this.buildSummaryText(validation, resolvedServices),
        errorCode: 'ERR_SCOPE_CONFIRMATION_REQUIRED',
        errorMessage: `分流范围已变化，需重新确认后方可连接：${impactSummary}`
      };
    }

    return {
      valid: true,
      mode: this.mode,
      trustedApplications: validation.trustedApplications,
      blockedApplications: validation.blockedApplications,
      routingPolicy: this.routingPolicy,
      enabledServiceIds: effectiveExplicitServices,
      effectiveServiceIds: resolvedServices.effectiveIds,
      userDirectDomains: this.userDirectDomains.slice(),
      userProxyDomains: this.userProxyDomains.slice(),
      isExpandedBeyondConservativeDefault: !isConservative,
      scopeExpansionConfirmed: isConservative ? true : exactConfirmed,
      confirmedScopeFingerprint: isConservative ? candFp : this.confirmedScopeFingerprint,
      candidateScopeFingerprint: candFp,
      requiresScopeConfirmation: false,
      expansionDiff: diff,
      sharedContainerWarnings: sharedWarnings,
      twoLayerAudit: twoLayerAudit,
      summaryText: this.buildSummaryText(validation, resolvedServices),
      errorCode: '',
      errorMessage: ''
    };
  }

  private buildCandidateScope(selfBundleName: string): CanonicalSplitScope {
    const trusted: Array<string> = this.mode === SplitTunnelMode.ALLOW_LIST ? this.selectedBundles : [];
    const blocked: Array<string> = this.mode === SplitTunnelMode.BYPASS_LIST ? this.selectedBundles : [];
    return SplitScopeFingerprint.canonicalize(
      this.mode,
      trusted,
      blocked,
      selfBundleName,
      this.routingPolicy,
      this.getEffectiveExplicitServiceIds(),
      this.userProxyDomains,
      this.userDirectDomains
    );
  }

  /**
   * When the user shrinks scope strictly within an already-confirmed scope (e.g. revoking an app
   * in ALLOW_LIST or adding an exclusion in BYPASS_LIST), narrows the confirmed baseline to match
   * so re-expanding later ALWAYS triggers a fresh confirmation prompt!
   * When returning to conservative default, clears any wider confirmed baseline.
   */
  private reconcileConfirmedBaselineAfterShrink(selfBundleName: string): void {
    const candidate: CanonicalSplitScope = this.buildCandidateScope(selfBundleName);
    if (SplitScopeFingerprint.isConservativeBrowserDefault(candidate)) {
      this.confirmedScopeFingerprint = '';
      this.confirmedScopeSnapshot = null;
      this.confirmedAppExceptionsSnapshot = [];
      return;
    }
    if (this.confirmedScopeSnapshot === null) {
      return;
    }
    const diff: ScopeExpansionDiff = SplitScopeFingerprint.compareAgainstBaseline(this.confirmedScopeSnapshot, candidate);
    if (diff.isStrictlyNarrowerOrEqual && candidate.mode === this.confirmedScopeSnapshot.mode) {
      this.confirmedScopeSnapshot = this.cloneScope(candidate);
      this.confirmedScopeFingerprint = diff.fingerprint;
      this.confirmedAppExceptionsSnapshot = this.cloneAppExceptions(this.appExceptions);
    }
  }

  private buildSummaryText(
    validation: SplitTunnelValidationResult,
    resolvedServices: ServiceSelectionResolution
  ): string {
    const policyShort: string = this.routingPolicy === 'designated_only'
      ? '只管指定网站'
      : (this.routingPolicy === 'overseas_proxy' ? '自动选择' : '全部用 VPN');
    const svcPart: string = resolvedServices.explicitIds.length > 0
      ? ` · ${resolvedServices.explicitIds.length} 项网站`
      : '';
    const customPart: string = this.appExceptions.length > 0
      ? ` · ${this.appExceptions.length} 项单独设置`
      : '';
    if (this.mode === SplitTunnelMode.ALL_APPS) {
      return `手机上全部应用 · ${policyShort}${svcPart}${customPart}`;
    }
    if (this.mode === SplitTunnelMode.BYPASS_LIST) {
      const userCount: number = this.selectedBundles.length;
      return userCount > 0
        ? `排除 ${userCount} 个应用 · ${policyShort}${svcPart}${customPart}`
        : `排除所选应用 · ${policyShort}${svcPart}${customPart}`;
    }
    if (
      validation.trustedApplications.length === 1 &&
      validation.trustedApplications[0] === DEFAULT_CONSERVATIVE_BUNDLE
    ) {
      return `只管华为浏览器 · ${policyShort}${svcPart}${customPart}`;
    }
    return `只管 ${validation.trustedApplications.length} 个应用 · ${policyShort}${svcPart}${customPart}`;
  }

  private resolveVerifiedBundleForCandidate(stableId: string): string {
    for (let i = 0; i < this.verifiedIdentityOverrides.length; i++) {
      const ov: VerifiedAppIdentityRecord = this.verifiedIdentityOverrides[i];
      if (ov.stableId === stableId && VpnConfigRules.isValidBundleName(ov.bundleName)) {
        return ov.bundleName.trim();
      }
    }
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand !== null && cand.identityStatus === 'device_verified' && VpnConfigRules.isValidBundleName(cand.verifiedBundleName)) {
      return cand.verifiedBundleName.trim();
    }
    return '';
  }

  private sanitizeAppExceptions(raw: Array<AppExceptionRecord>): Array<AppExceptionRecord> {
    const out: Array<AppExceptionRecord> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < raw.length; i++) {
      const r: AppExceptionRecord = raw[i];
      if (
        typeof r.stableId === 'string' &&
        (r.policy === 'force_vpn' || r.policy === 'force_direct') &&
        !seen.has(r.stableId) &&
        this.searchEngine.getCandidateById(r.stableId) !== null
      ) {
        seen.add(r.stableId);
        out.push({
          stableId: r.stableId,
          policy: r.policy,
          updatedAtMs: typeof r.updatedAtMs === 'number' ? r.updatedAtMs : Date.now()
        });
      }
    }
    return out;
  }

  private sanitizeVerifiedOverrides(raw: Array<VerifiedAppIdentityRecord>): Array<VerifiedAppIdentityRecord> {
    const out: Array<VerifiedAppIdentityRecord> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < raw.length; i++) {
      const r: VerifiedAppIdentityRecord = raw[i];
      if (
        typeof r.stableId === 'string' &&
        typeof r.bundleName === 'string' &&
        VpnConfigRules.isValidBundleName(r.bundleName.trim()) &&
        !seen.has(r.stableId)
      ) {
        seen.add(r.stableId);
        out.push({
          stableId: r.stableId,
          bundleName: r.bundleName.trim(),
          sourceZh: typeof r.sourceZh === 'string' ? r.sourceZh : '',
          verifiedDate: typeof r.verifiedDate === 'string' ? r.verifiedDate : '',
          platformVersion: typeof r.platformVersion === 'string' ? r.platformVersion : ''
        });
      }
    }
    return out;
  }

  private cloneAppExceptions(src: Array<AppExceptionRecord>): Array<AppExceptionRecord> {
    const out: Array<AppExceptionRecord> = [];
    for (let i = 0; i < src.length; i++) {
      out.push({
        stableId: src[i].stableId,
        policy: src[i].policy,
        updatedAtMs: src[i].updatedAtMs
      });
    }
    return out;
  }

  private mapPresetEntryToServiceIds(entryId: string): Array<string> {
    if (entryId === 'preset_chatgpt') {
      return ['openai_chatgpt_web', 'openai_api_core', 'openai_assets_voice'];
    }
    if (entryId === 'preset_gemini') {
      return ['google_gemini'];
    }
    if (entryId === 'preset_google_maps') {
      return ['google_maps'];
    }
    if (entryId === 'preset_google_photos') {
      return ['google_photos'];
    }
    if (entryId === 'preset_youtube') {
      return ['google_youtube'];
    }
    if (entryId === 'preset_mail_common') {
      return ['google_gmail'];
    }
    return [];
  }

  private mapPresetEntryToIconKey(entryId: string): string {
    if (entryId === 'preset_chatgpt') {
      return 'svc_openai';
    }
    if (entryId === 'preset_gemini') {
      return 'svc_gemini';
    }
    if (entryId === 'preset_google_maps') {
      return 'svc_google_maps';
    }
    if (entryId === 'preset_google_photos') {
      return 'svc_google_photos';
    }
    if (entryId === 'preset_youtube') {
      return 'svc_youtube';
    }
    if (entryId === 'preset_mail_common') {
      return 'svc_gmail';
    }
    if (entryId === 'preset_browser_common') {
      return 'app_hmos_browser';
    }
    return 'app_generic';
  }

  private areAnyServicesEnabled(ids: Array<string>): boolean {
    for (let i = 0; i < ids.length; i++) {
      if (this.enabledServiceIds.indexOf(ids[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  private findPresetOverride(entryId: string): string {
    for (let i = 0; i < this.presetOverrides.length; i++) {
      if (this.presetOverrides[i].entryId === entryId) {
        return this.presetOverrides[i].bundleName;
      }
    }
    return '';
  }

  private cloneScope(s: CanonicalSplitScope): CanonicalSplitScope {
    return {
      mode: s.mode,
      trustedApplications: s.trustedApplications.slice(),
      blockedApplications: s.blockedApplications.slice(),
      routingPolicy: s.routingPolicy,
      enabledServiceIds: s.enabledServiceIds.slice(),
      userProxyDomains: s.userProxyDomains.slice(),
      userDirectDomains: s.userDirectDomains.slice()
    };
  }

  /**
   * Captures a deep snapshot of all editable split-tunnel settings so the UI can cleanly
   * revert pending unapplied draft edits back to the currently running session's applied config.
   */
  public captureEditableSnapshot(): SplitEditableSnapshot {
    return {
      mode: this.mode,
      selectedBundles: this.selectedBundles.slice(),
      routingPolicy: this.routingPolicy,
      enabledServiceIds: this.enabledServiceIds.slice(),
      userDirectDomains: this.userDirectDomains.slice(),
      userProxyDomains: this.userProxyDomains.slice(),
      appExceptions: this.cloneAppExceptions(this.appExceptions),
      confirmedScopeFingerprint: this.confirmedScopeFingerprint,
      confirmedScopeSnapshot: this.confirmedScopeSnapshot !== null ? this.cloneScope(this.confirmedScopeSnapshot) : null,
      confirmedAppExceptionsSnapshot: this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot)
    };
  }

  /**
   * Restores editable split-tunnel settings from a previously captured running-session snapshot
   * without losing confirmed authorization boundaries or altering unrelated metadata.
   */
  public restoreEditableSnapshot(snap: SplitEditableSnapshot): boolean {
    this.mode = snap.mode;
    this.selectedBundles = snap.selectedBundles.slice();
    this.routingPolicy = snap.routingPolicy;
    this.enabledServiceIds = snap.enabledServiceIds.slice();
    this.userDirectDomains = snap.userDirectDomains.slice();
    this.userProxyDomains = snap.userProxyDomains.slice();
    this.appExceptions = this.cloneAppExceptions(snap.appExceptions);
    this.confirmedScopeFingerprint = snap.confirmedScopeFingerprint;
    this.confirmedScopeSnapshot = snap.confirmedScopeSnapshot !== null ? this.cloneScope(snap.confirmedScopeSnapshot) : null;
    this.confirmedAppExceptionsSnapshot = this.cloneAppExceptions(snap.confirmedAppExceptionsSnapshot);
    return this.persist();
  }

  /**
   * Returns the top 3 priority verification candidates (QQ, WeChat, WhatsApp) for quick access
   * on the streamlined primary SplitTunnel screen without dumping 120 entries or 12 categories.
   */
  public getPriorityVerificationApps(): Array<AppSearchResultItem> {
    const priorityIds: Array<string> = ['cand_001_qq', 'cand_002_weixin', 'cand_007_whatsapp'];
    const allBatch: Array<AppSearchResultItem> = this.getBatchOneQuickApps();
    const out: Array<AppSearchResultItem> = [];
    for (let p = 0; p < priorityIds.length; p++) {
      const targetId: string = priorityIds[p];
      for (let i = 0; i < allBatch.length; i++) {
        if (allBatch[i].candidate.stableId === targetId) {
          out.push(allBatch[i]);
          break;
        }
      }
    }
    return out;
  }

  private persist(): boolean {
    const doc: StoredSplitTunnelDocument = {
      schemaVersion: 2,
      mode: this.mode,
      selectedBundles: this.selectedBundles,
      favoriteIds: this.favoriteIds,
      presetBundleOverrides: this.presetOverrides,
      manualApps: this.manualApps,
      routingPolicy: this.routingPolicy,
      enabledServiceIds: this.enabledServiceIds,
      userDirectDomains: this.userDirectDomains,
      userProxyDomains: this.userProxyDomains,
      appExceptions: this.appExceptions,
      verifiedIdentityOverrides: this.verifiedIdentityOverrides,
      localUserAliases: this.localUserAliases,
      pendingAppNotes: this.pendingAppNotes,
      confirmedScopeFingerprint: this.confirmedScopeFingerprint,
      confirmedScopeSnapshot: this.confirmedScopeSnapshot,
      confirmedAppExceptionsSnapshot: this.confirmedAppExceptionsSnapshot,
      updatedAtMs: Date.now()
    };
    return this.storage.writeTextAtomic(SPLIT_TUNNEL_STORAGE_KEY, JSON.stringify(doc, null, 2));
  }
}
