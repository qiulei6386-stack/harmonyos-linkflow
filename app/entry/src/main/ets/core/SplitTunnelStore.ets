import { SplitTunnelMode } from '../common/ProbeModels';
import { PresetCardStatusFormatter } from './PresetCardStatusFormatter';
import type { PresetCardStatusOutput } from './PresetCardStatusFormatter';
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
  ServiceDirectOverrideAnalysis,
  ServiceGroupDefinition,
  ServiceGroupsDocument,
  ServiceSelectionResolution,
  SmartRoutingSelection
} from './SmartRoutingRules';
import { AppSearchEngine } from './AppSearchEngine';
import type {
  AnonymousAppSuggestionDraft,
  AppSearchResultItem,
  CapturedWebCarrierSummary,
  LocalUserAliasRecord,
  VerifiedAppIdentityRecord
} from './AppSearchEngine';
import type { AppCatalogCandidate, CatalogIdentityStatus } from './AppSearchCatalogData';

export type ContainerHostId = 'easyabroad' | 'droitong';
export const CONTAINER_RECOMMENDED_SERVICE_IDS: Array<string> = [
  'google_translate',
  'google_photos',
  'google_search',
  'google_maps',
  'google_youtube',
  'whatsapp_core',
  'facebook_core',
  'x_core'
];

export const SPLIT_TUNNEL_STORAGE_KEY: string = 'linkflow_split_tunnel_v1.json';
export const DEFAULT_CONSERVATIVE_BUNDLE: string = CONSERVATIVE_BROWSER_BUNDLE;
const SIMPLE_SMART_BUNDLES: Array<string> = ['com.easy.hmos.abroad', 'com.droi.tong', DEFAULT_CONSERVATIVE_BUNDLE];

export type AppExceptionPolicy = 'auto' | 'force_vpn' | 'force_direct';

export type AppExceptionEffectiveStatus =
  | 'effective_native_and_core'
  | 'effective_service_rule_shared_container'
  | 'partial_web_carriers_excluded_in_bypass'
  | 'partial_overridden_by_user_direct'
  | 'blocked_overridden_by_user_direct'
  | 'partial_node_overridden_by_user_proxy'
  | 'blocked_node_overridden_by_user_proxy'
  | 'blocked_designated_only_no_proxy_rules'
  | 'partial_designated_only_scope'
  | 'blocked_cn_overlap_conflict'
  | 'blocked_layer1_not_captured'
  | 'blocked_layer1_all_apps_direct_conflict'
  | 'inactive_unverified_identity';

export interface AppExceptionRecord {
  stableId: string;
  policy: 'force_vpn' | 'force_direct';
  updatedAtMs: number;
  /** True ONLY when this exception itself added the bundle to ALLOW_LIST (never delete manually selected apps on revert). */
  addedToAllowListByException?: boolean;
  /** True ONLY when this exception itself added the bundle to BYPASS_LIST. */
  addedToBypassListByException?: boolean;
  /** Optional per-app target node profileId (empty = follow current primary node). NEVER stores server host or credentials. */
  targetProfileId?: string;
  /** Optional sanitized display label hint for the assigned target node (e.g. "美国节点"). */
  targetProfileNameHint?: string;
}

export interface AppServiceNodeBinding {
  stableId: string;
  appName: string;
  serviceId: string;
  profileId: string;
  profileName: string;
  outboundTag: string;
  dnsServerTag: string;
}

/** Previous application scope only. Rules, favorites and node assignments stay live. */
export interface SimpleSmartOrigin {
  mode: SplitTunnelMode;
  selectedBundles: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  scopeKey: string;
  manualPresetSelections: Array<ManualPresetSelectionRecord>;
}

export interface PreSafePlanScopeSnapshot {
  mode: SplitTunnelMode;
  selectedBundles: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  reasonAppStableId: string;
  reasonAppName: string;
  savedAtMs: number;
}

/**
 * Last persisted narrowing-only choices made while the scope was still the conservative
 * browser-only default (which never records a confirmed snapshot). Cancelling a pending
 * expansion restores these instead of wiping the user's direct exceptions / website-only mode.
 */
export interface ConservativeScopeBaselineRecord {
  routingPolicy: RoutingFallbackPolicy;
  userDirectDomains: Array<string>;
  userDirectExactDomains: Array<string>;
}

interface DedicatedNodeProxyOverride {
  /** Reuses the direct-override shape: `conflictingDirectDomains` holds the conflicting manual PROXY rules here. */
  analysis: ServiceDirectOverrideAnalysis;
  nodeNames: Array<string>;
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
  partialEffective: boolean;
  layer1Ok: boolean;
  layer2Ok: boolean;
  linkedServiceIds: Array<string>;
  conflictingDirectDomains: Array<string>;
  overriddenRuleDomains: Array<string>;
  remainingProxyDomains: Array<string>;
  reasonZh: string;
  feasibleActionZh: string;
  disambiguationNoteZh: string;
  targetProfileId?: string;
  targetProfileName?: string;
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

export type ManualPresetStatusCode =
  | 'preset'
  | 'entry_reachable'
  | 'manual_selected_unverified_install'
  | 'applied_after_reconnect'
  | 'traffic_coverage_unverified';

export interface ManualPresetSelectionRecord {
  stableId: string;
  bundleName: string;
  displayName: string;
  evidenceLevel: string;
  selectedAtMs: number;
}

export type PresetScopeCoverageState =
  | 'selected_allow'
  | 'not_selected_allow'
  | 'covered_all_apps'
  | 'covered_bypass'
  | 'excluded_bypass';

export interface SelectablePresetAppItem {
  stableId: string;
  displayName: string;
  bundleName: string;
  category: string;
  iconKey: string;
  evidenceLevel: string;
  isSharedContainer: boolean;
  isContainerHost: boolean;
  selected: boolean;
  scopeCoverageState?: PresetScopeCoverageState;
  entryStatus: 'entry_reachable' | 'not_found' | 'query_failed' | 'no_probe';
  appliedInActiveSession: boolean;
  primaryStatusCode: ManualPresetStatusCode;
  primaryStatusLabelZh: string;
  detailNoteZh: string;
  nextStepZh: string;
  statusBadges: Array<string>;
  canManuallySelect: boolean;
}

export interface ManualPresetConfirmationPreview {
  hasManualPresetSelection: boolean;
  finalAppNames: Array<string>;
  finalBundleNames: Array<string>;
  willReplacePriorScope: boolean;
  priorScopeSummaryZh: string;
  routingPolicy: RoutingFallbackPolicy;
  routingPolicyLabelZh: string;
  unifiedMultiAppNoticeZh: string;
  hostBackgroundTrafficNoteZh: string;
  lanDirectDisclosureZh: string;
  reconnectRequirementZh: string;
  warningLines: Array<string>;
  canOneClickRevert: boolean;
}

export type ContainerHostActionMode = 'add_to_current' | 'only_this_container';

export interface ContainerHostChangePreview {
  hostId: ContainerHostId;
  hostDisplayName: string;
  actionMode: ContainerHostActionMode;
  routingPolicy: 'global_proxy' | 'overseas_proxy' | null;
  currentAppNames: Array<string>;
  nextAppNames: Array<string>;
  addedAppNames: Array<string>;
  removedAppNames: Array<string>;
  willReplaceExistingApps: boolean;
  isMixedNonContainerScope: boolean;
  canApply: boolean;
  blockedReasonZh: string;
  summaryZh: string;
  caveatZh: string;
}

export interface ServiceNodeOverrideRecord extends LegacyCompatibleServiceNodeOverrideInput {
  serviceId: string;
  profileId: string;
  profileNameHint: string;
  updatedAtMs: number;
}

export interface LegacyCompatibleServiceNodeOverrideInput {
  serviceId?: string;
  profileId?: string;
  profileNameHint?: string;
  targetProfileId?: string;
  targetProfileNameHint?: string;
  updatedAtMs?: number;
}

export interface SharedServiceNodeConflictItem {
  stableId: string;
  appName: string;
  sharedServiceIds: Array<string>;
  unaffectedServiceIds?: Array<string>;
  sharedDomainsSample: Array<string>;
  currentPolicy: AppExceptionPolicy;
  currentProfileId: string;
  currentProfileName: string;
  partialImpactNoteZh?: string;
}

export interface AppTargetNodeConflictPreview {
  stableId: string;
  appName: string;
  targetProfileId: string;
  targetProfileName: string;
  hasConflict: boolean;
  overlappingApps: Array<SharedServiceNodeConflictItem>;
  coSharingCatalogApps: Array<string>;
  sharedServiceIds: Array<string>;
  sharedDomainsSample: Array<string>;
  summaryZh: string;
  cannotSeparateNoticeZh: string;
  conflictSnapshotHash?: string;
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
  containerDerivedServiceIds?: Array<string>;
  userDirectDomains?: Array<string>;
  userProxyDomains?: Array<string>;
  userDirectExactDomains?: Array<string>;
  userProxyExactDomains?: Array<string>;
  appExceptions?: Array<AppExceptionRecord>;
  serviceNodeOverrides?: Array<ServiceNodeOverrideRecord>;
  verifiedIdentityOverrides?: Array<VerifiedAppIdentityRecord>;
  localUserAliases?: Array<LocalUserAliasRecord>;
  pendingAppNotes?: Array<PendingAppNoteRecord>;
  confirmedScopeFingerprint?: string;
  confirmedScopeSnapshot?: CanonicalSplitScope | null;
  confirmedManualEnabledServiceIds?: Array<string>;
  confirmedContainerDerivedServiceIds?: Array<string>;
  confirmedAppExceptionsSnapshot?: Array<AppExceptionRecord>;
  confirmedServiceNodeOverridesSnapshot?: Array<ServiceNodeOverrideRecord>;
  preSafePlanScopeSnapshot?: PreSafePlanScopeSnapshot | null;
  confirmedPreSafePlanScopeSnapshot?: PreSafePlanScopeSnapshot | null;
  preferredContainerHosts?: Array<ContainerHostId>;
  preferredContainerServiceIds?: Array<string>;
  manualPresetSelections?: Array<ManualPresetSelectionRecord>;
  preManualPresetSnapshot?: SplitEditableSnapshot | null;
  conservativeScopeBaseline?: ConservativeScopeBaselineRecord | null;
  simpleSmartOrigin?: SimpleSmartOrigin | null;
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
  userDirectExactDomains?: Array<string>;
  userProxyExactDomains?: Array<string>;
  /** Per-app/per-service dedicated exit node assignments (only non-empty when user explicitly chose custom nodes). */
  serviceNodeBindings?: Array<AppServiceNodeBinding>;
  /** Canonical sorted "serviceId=profileId" keys bound into SplitScopeFingerprint. */
  rawServiceNodeBindingKeys?: Array<string>;
  /** True when user manually checked catalog preset bundle(s), enabling strict catalog-known validation in VPN Extension. */
  manualPresetSelectionActive?: boolean;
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

/** Outcome of starring / un-starring an app. `isFavorite` is always the state that is really stored. */
export interface AppFavoriteToggleResult {
  ok: boolean;
  isFavorite: boolean;
  errorMessage: string;
}

const MAX_FAVORITE_APP_IDS: number = 256;

export interface ClashRuleImportBatchResult {
  ok: boolean;
  addedDirectSuffixCount: number;
  addedProxySuffixCount: number;
  addedDirectExactCount: number;
  addedProxyExactCount: number;
  skippedConflictCount: number;
  rolledBack: boolean;
  errorMessage: string;
}

export interface DeletedProfileCleanupResult {
  ok: boolean;
  affectedApps: Array<string>;
  clearedServiceIds: Array<string>;
  persisted: boolean;
  errorMessage: string;
}

export interface SplitEditableSnapshot {
  simpleSmartOrigin?: SimpleSmartOrigin | null;
  mode: SplitTunnelMode;
  selectedBundles: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  containerDerivedServiceIds?: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  userDirectExactDomains?: Array<string>;
  userProxyExactDomains?: Array<string>;
  appExceptions: Array<AppExceptionRecord>;
  serviceNodeOverrides?: Array<ServiceNodeOverrideRecord>;
  confirmedScopeFingerprint: string;
  confirmedScopeSnapshot: CanonicalSplitScope | null;
  confirmedManualEnabledServiceIds: Array<string>;
  confirmedContainerDerivedServiceIds?: Array<string>;
  confirmedAppExceptionsSnapshot: Array<AppExceptionRecord>;
  confirmedServiceNodeOverridesSnapshot?: Array<ServiceNodeOverrideRecord>;
  preSafePlanScopeSnapshot: PreSafePlanScopeSnapshot | null;
  confirmedPreSafePlanScopeSnapshot: PreSafePlanScopeSnapshot | null;
  preferredContainerHosts?: Array<ContainerHostId>;
  preferredContainerServiceIds?: Array<string>;
  manualPresetSelections?: Array<ManualPresetSelectionRecord>;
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
 * 2. Cancelling a pending scope expansion cleanly restores the last confirmed (or conservative default) config
 *    WITHOUT polluting manual enabledServiceIds with appException-derived linkedServiceIds or deleting manually selected apps.
 * 3. Empty/invalid ALLOW_LIST or self-bundle inclusion is REJECTED fail-closed (never silently turns global).
 * 4. Existing/new users stay at conservative browser-only default until explicitly confirmed.
 * 5. Two-Layer Route Audit checks BOTH OS VpnConfig capture AND final sing-box core rule priority:
 *    - Unverified native candidates NEVER enter VpnConfig and NEVER fake effect.
 *    - Manual catalog preset selections stay strictly bounded to known HarmonyOS catalog presetBundleNames,
 *      NEVER fabricate vendor attestation or device_verified status, and NEVER overwrite manual selections on auto-refresh.
 *    - BYPASS_LIST excluding browser accurately marks browser website rules as not captured.
 *    - Higher-priority userDirectDomains overriding service website domains report partial/full conflict honestly.
 *    - designated_only with zero proxy rules never reports a browser/app force_vpn rule as effective.
 *    - Domestic apps marked force_vpn under CN-direct mode report blocked_cn_overlap_conflict honestly
 *      (NEVER silently proxying all of Tencent/CN) and offer a user-confirmed feasible ALLOW_LIST + global_proxy mode.
 */
export class SplitTunnelStore {
  private static sharedSearchEngineCache: AppSearchEngine | null = null;

  public static getSharedSearchEngine(): AppSearchEngine {
    if (SplitTunnelStore.sharedSearchEngineCache === null) {
      SplitTunnelStore.sharedSearchEngineCache = new AppSearchEngine();
    }
    return SplitTunnelStore.sharedSearchEngineCache;
  }

  /**
   * Normalizes a canonical or legacy `ServiceNodeOverrideRecord` strictly without `any` or unsafe casts.
   * Reads canonical `profileId` / `profileNameHint` first, falling back to legacy `targetProfileId` /
   * `targetProfileNameHint` only for historical backup compatibility.
   */
  public static normalizeServiceNodeOverride(
    raw: LegacyCompatibleServiceNodeOverrideInput | null | undefined,
    fallbackNowMs: number = Date.now()
  ): ServiceNodeOverrideRecord | null {
    if (raw === null || raw === undefined) {
      return null;
    }
    const sid: string = typeof raw.serviceId === 'string' ? raw.serviceId.trim() : '';
    const canonicalPid: string = typeof raw.profileId === 'string' ? raw.profileId.trim() : '';
    const legacyPid: string = typeof raw.targetProfileId === 'string' ? raw.targetProfileId.trim() : '';
    const pid: string = (canonicalPid.length > 0 ? canonicalPid : legacyPid).substring(0, 80);
    if (sid.length === 0 || pid.length === 0) {
      return null;
    }
    const canonicalName: string = typeof raw.profileNameHint === 'string' ? raw.profileNameHint.trim() : '';
    const legacyName: string = typeof raw.targetProfileNameHint === 'string' ? raw.targetProfileNameHint.trim() : '';
    const rawName: string = canonicalName.length > 0 ? canonicalName : legacyName;
    const pName: string = rawName.length > 0
      ? rawName.replace(/[\r\n\t]+/g, ' ').substring(0, 48)
      : pid;
    const ts: number = typeof raw.updatedAtMs === 'number' && Number.isFinite(raw.updatedAtMs)
      ? raw.updatedAtMs
      : fallbackNowMs;
    return {
      serviceId: sid,
      profileId: pid,
      profileNameHint: pName,
      updatedAtMs: ts
    };
  }

  public static normalizeServiceNodeOverrides(
    raw: Array<LegacyCompatibleServiceNodeOverrideInput> | null | undefined,
    fallbackNowMs: number = Date.now()
  ): Array<ServiceNodeOverrideRecord> {
    const out: Array<ServiceNodeOverrideRecord> = [];
    if (!Array.isArray(raw)) {
      return out;
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < raw.length; i++) {
      const normalized: ServiceNodeOverrideRecord | null = SplitTunnelStore.normalizeServiceNodeOverride(raw[i], fallbackNowMs);
      if (normalized === null || seen.has(normalized.serviceId)) {
        continue;
      }
      seen.add(normalized.serviceId);
      out.push(normalized);
    }
    return out;
  }

  /**
   * Single production converter from `(appExceptions, serviceNodeOverrides)` to complete `AppServiceNodeBinding`
   * records. Preserves exact `stableId` and `appName` from owning active `force_vpn` catalog apps without
   * ever fabricating fake default ownership for orphaned service overrides.
   */
  public static buildServiceNodeBindingsFromRecords(
    appExceptions: Array<AppExceptionRecord> | null | undefined,
    serviceNodeOverrides: Array<LegacyCompatibleServiceNodeOverrideInput> | null | undefined,
    searchEngine?: AppSearchEngine
  ): Array<AppServiceNodeBinding> {
    const engine: AppSearchEngine = searchEngine !== undefined ? searchEngine : SplitTunnelStore.getSharedSearchEngine();
    const activeServiceOwners: Map<string, AppCatalogCandidate> = new Map<string, AppCatalogCandidate>();
    if (Array.isArray(appExceptions)) {
      for (let i = 0; i < appExceptions.length; i++) {
        const ex: AppExceptionRecord = appExceptions[i];
        if (ex.policy !== 'force_vpn') {
          continue;
        }
        const cand: AppCatalogCandidate | null = engine.getCandidateById(ex.stableId);
        if (cand === null || cand.linkedServiceIds.length === 0) {
          continue;
        }
        for (let j = 0; j < cand.linkedServiceIds.length; j++) {
          const sid: string = cand.linkedServiceIds[j];
          if (!activeServiceOwners.has(sid)) {
            activeServiceOwners.set(sid, cand);
          }
        }
      }
    }

    const normalizedOverrides: Array<ServiceNodeOverrideRecord> = SplitTunnelStore.normalizeServiceNodeOverrides(serviceNodeOverrides);
    const out: Array<AppServiceNodeBinding> = [];
    const seenServices: Set<string> = new Set<string>();
    for (let i = 0; i < normalizedOverrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = normalizedOverrides[i];
      const sid: string = ov.serviceId;
      const pid: string = ov.profileId;
      if (sid.length === 0 || pid.length === 0 || seenServices.has(sid)) {
        continue;
      }
      const owner: AppCatalogCandidate | undefined = activeServiceOwners.get(sid);
      if (owner === undefined) {
        continue;
      }
      seenServices.add(sid);
      const pName: string = ov.profileNameHint.length > 0 ? ov.profileNameHint : pid;
      out.push({
        stableId: owner.stableId,
        appName: owner.name,
        serviceId: sid,
        profileId: pid,
        profileName: pName,
        outboundTag: SmartRoutingRules.buildOutboundTagForProfile(pid),
        dnsServerTag: SmartRoutingRules.buildDnsTagForProfile(pid)
      });
    }
    out.sort((a: AppServiceNodeBinding, b: AppServiceNodeBinding) => (a.serviceId < b.serviceId ? -1 : (a.serviceId > b.serviceId ? 1 : 0)));
    return out;
  }

  public static buildServiceNodeBindingsFromSnapshot(
    snap: SplitEditableSnapshot,
    searchEngine?: AppSearchEngine
  ): Array<AppServiceNodeBinding> {
    return SplitTunnelStore.buildServiceNodeBindingsFromRecords(
      snap.appExceptions,
      snap.serviceNodeOverrides,
      searchEngine
    );
  }

  /**
   * Synchronizes display-only `targetProfileId` / `targetProfileNameHint` on `appExceptions` from the
   * authoritative per-service `serviceNodeOverrides` table. Multi-service apps split across distinct nodes
   * clear their single-app summary hint so per-service authority always stays unambiguous.
   */
  public static syncExceptionSummariesInRecords(
    appExceptions: Array<AppExceptionRecord>,
    serviceNodeOverrides: Array<ServiceNodeOverrideRecord>,
    searchEngine?: AppSearchEngine
  ): void {
    const engine: AppSearchEngine = searchEngine !== undefined ? searchEngine : SplitTunnelStore.getSharedSearchEngine();
    const overrideMap: Map<string, ServiceNodeOverrideRecord> = new Map<string, ServiceNodeOverrideRecord>();
    for (let i = 0; i < serviceNodeOverrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = serviceNodeOverrides[i];
      if (ov.serviceId.trim().length > 0 && ov.profileId.trim().length > 0) {
        overrideMap.set(ov.serviceId.trim(), ov);
      }
    }
    for (let i = 0; i < appExceptions.length; i++) {
      const ex: AppExceptionRecord = appExceptions[i];
      if (ex.policy !== 'force_vpn') {
        ex.targetProfileId = '';
        ex.targetProfileNameHint = '';
        continue;
      }
      const cand: AppCatalogCandidate | null = engine.getCandidateById(ex.stableId);
      if (cand === null || cand.linkedServiceIds.length === 0) {
        continue;
      }
      const uniquePids: Array<string> = [];
      let singleName: string = '';
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        const ov: ServiceNodeOverrideRecord | undefined = overrideMap.get(cand.linkedServiceIds[j]);
        const pid: string = ov !== undefined ? ov.profileId : '';
        if (uniquePids.indexOf(pid) < 0) {
          uniquePids.push(pid);
        }
        if (ov !== undefined && singleName.length === 0) {
          singleName = ov.profileNameHint;
        }
      }
      if (uniquePids.length === 1 && uniquePids[0].length > 0) {
        ex.targetProfileId = uniquePids[0];
        ex.targetProfileNameHint = singleName.length > 0 ? singleName : uniquePids[0];
      } else {
        ex.targetProfileId = '';
        ex.targetProfileNameHint = '';
      }
    }
  }

  /**
   * Scrubs references to deleted profileIds from both active and confirmed records inside a
   * `SplitEditableSnapshot` (in-place) so restart, revert-to-applied, or undo NEVER resurrects
   * deleted node bindings while preserving unrelated service overrides and keeping apps on VPN.
   */
  public static scrubDeletedProfilesInSnapshot(
    snap: SplitEditableSnapshot | null | undefined,
    deletedProfileIds: Array<string>,
    searchEngine?: AppSearchEngine
  ): boolean {
    if (snap === null || snap === undefined || deletedProfileIds.length === 0) {
      return false;
    }
    const targetSet: Set<string> = new Set<string>();
    for (let i = 0; i < deletedProfileIds.length; i++) {
      const pid: string = deletedProfileIds[i].trim();
      if (pid.length > 0) {
        targetSet.add(pid);
      }
    }
    if (targetSet.size === 0) {
      return false;
    }
    let changed: boolean = false;
    const scrubOverrides = (list: Array<ServiceNodeOverrideRecord> | undefined): Array<ServiceNodeOverrideRecord> => {
      if (!Array.isArray(list)) {
        return [];
      }
      const next: Array<ServiceNodeOverrideRecord> = [];
      for (let i = 0; i < list.length; i++) {
        const norm: ServiceNodeOverrideRecord | null = SplitTunnelStore.normalizeServiceNodeOverride(list[i]);
        if (norm === null) {
          continue;
        }
        if (targetSet.has(norm.profileId)) {
          changed = true;
          continue;
        }
        next.push(norm);
      }
      return next;
    };
    const scrubExceptions = (list: Array<AppExceptionRecord> | undefined): void => {
      if (!Array.isArray(list)) {
        return;
      }
      for (let i = 0; i < list.length; i++) {
        const ex: AppExceptionRecord = list[i];
        const pid: string = typeof ex.targetProfileId === 'string' ? ex.targetProfileId.trim() : '';
        if (pid.length > 0 && targetSet.has(pid)) {
          ex.targetProfileId = '';
          ex.targetProfileNameHint = '';
          changed = true;
        }
      }
    };
    snap.serviceNodeOverrides = scrubOverrides(snap.serviceNodeOverrides);
    scrubExceptions(snap.appExceptions);
    SplitTunnelStore.syncExceptionSummariesInRecords(snap.appExceptions, snap.serviceNodeOverrides, searchEngine);
    snap.confirmedServiceNodeOverridesSnapshot = scrubOverrides(snap.confirmedServiceNodeOverridesSnapshot);
    scrubExceptions(snap.confirmedAppExceptionsSnapshot);
    SplitTunnelStore.syncExceptionSummariesInRecords(
      snap.confirmedAppExceptionsSnapshot,
      snap.confirmedServiceNodeOverridesSnapshot,
      searchEngine
    );
    return changed;
  }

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
  /** Strictly user-manually-selected service IDs; NEVER polluted by appException or container-toggle derived IDs! */
  private enabledServiceIds: Array<string> = [];
  /** Services enabled strictly via container recommended service toggles; unchecking revokes only these. */
  private containerDerivedServiceIds: Array<string> = [];
  private userDirectDomains: Array<string> = [];
  private userProxyDomains: Array<string> = [];
  private userDirectExactDomains: Array<string> = [];
  private userProxyExactDomains: Array<string> = [];
  private appExceptions: Array<AppExceptionRecord> = [];
  /** Authoritative per-service dedicated exit overrides so shared services (e.g. Google TV) split cleanly without clobbering sibling services (e.g. Google Play). */
  private serviceNodeOverrides: Array<ServiceNodeOverrideRecord> = [];
  private verifiedIdentityOverrides: Array<VerifiedAppIdentityRecord> = [];
  private localUserAliases: Array<LocalUserAliasRecord> = [];
  private pendingAppNotes: Array<PendingAppNoteRecord> = [];
  private confirmedScopeFingerprint: string = '';
  private confirmedScopeSnapshot: CanonicalSplitScope | null = null;
  private confirmedManualEnabledServiceIds: Array<string> = [];
  private confirmedContainerDerivedServiceIds: Array<string> = [];
  private confirmedAppExceptionsSnapshot: Array<AppExceptionRecord> = [];
  private confirmedServiceNodeOverridesSnapshot: Array<ServiceNodeOverrideRecord> = [];
  private preSafePlanScopeSnapshot: PreSafePlanScopeSnapshot | null = null;
  private confirmedPreSafePlanScopeSnapshot: PreSafePlanScopeSnapshot | null = null;
  private preferredContainerHosts: Array<ContainerHostId> = [];
  private preferredContainerServiceIds: Array<string> = [];
  private manualPresetSelections: Array<ManualPresetSelectionRecord> = [];
  private preManualPresetSnapshot: SplitEditableSnapshot | null = null;
  private simpleSmartOrigin: SimpleSmartOrigin | null = null;
  private conservativeScopeBaseline: ConservativeScopeBaselineRecord | null = null;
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
      this.favoriteIds = Array.isArray(parsed.favoriteIds)
        ? SplitTunnelStore.sanitizeFavoriteIds(parsed.favoriteIds)
        : ['verified_hmos_browser'];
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
      this.containerDerivedServiceIds = Array.isArray(parsed.containerDerivedServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.containerDerivedServiceIds, false)
        : [];
      this.userDirectDomains = Array.isArray(parsed.userDirectDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.userDirectDomains, true)
        : [];
      this.userProxyDomains = Array.isArray(parsed.userProxyDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.userProxyDomains, true)
        : [];
      this.userDirectExactDomains = Array.isArray(parsed.userDirectExactDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.userDirectExactDomains, true)
        : [];
      this.userProxyExactDomains = Array.isArray(parsed.userProxyExactDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.userProxyExactDomains, true)
        : [];
      this.appExceptions = Array.isArray(parsed.appExceptions)
        ? this.sanitizeAppExceptions(parsed.appExceptions)
        : [];
      this.serviceNodeOverrides = Array.isArray(parsed.serviceNodeOverrides)
        ? this.sanitizeServiceNodeOverrides(parsed.serviceNodeOverrides)
        : this.seedServiceNodeOverridesFromExceptions(this.appExceptions);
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
        const normalizedSnap: CanonicalSplitScope = SplitScopeFingerprint.normalizeScope(parsed.confirmedScopeSnapshot);
        const recomputed: string = SplitScopeFingerprint.computeFingerprint(normalizedSnap);
        const legacyValid: boolean = recomputed !== storedFp &&
          SplitScopeFingerprint.hasLegacyExactPrefix(parsed.confirmedScopeSnapshot) &&
          SplitScopeFingerprint.computeLegacyExactPrefixFingerprint(parsed.confirmedScopeSnapshot) === storedFp;
        if (recomputed === storedFp || legacyValid) {
          this.confirmedScopeFingerprint = recomputed;
          this.confirmedScopeSnapshot = this.cloneScope(normalizedSnap);
          this.confirmedAppExceptionsSnapshot = Array.isArray(parsed.confirmedAppExceptionsSnapshot)
            ? this.sanitizeAppExceptions(parsed.confirmedAppExceptionsSnapshot)
            : this.cloneAppExceptions(this.appExceptions);
          this.confirmedServiceNodeOverridesSnapshot = Array.isArray(parsed.confirmedServiceNodeOverridesSnapshot)
            ? this.sanitizeServiceNodeOverrides(parsed.confirmedServiceNodeOverridesSnapshot)
            : this.cloneServiceNodeOverrides(this.serviceNodeOverrides);
          this.confirmedContainerDerivedServiceIds = Array.isArray(parsed.confirmedContainerDerivedServiceIds)
            ? SplitScopeFingerprint.normalizeSortedUnique(parsed.confirmedContainerDerivedServiceIds, false)
            : this.containerDerivedServiceIds.slice();
          if (Array.isArray(parsed.confirmedManualEnabledServiceIds)) {
            this.confirmedManualEnabledServiceIds = SplitScopeFingerprint.normalizeSortedUnique(
              parsed.confirmedManualEnabledServiceIds,
              false
            );
          } else {
            // Migrate legacy snapshots: subtract exception-derived services so cancel NEVER pollutes manual services!
            this.confirmedManualEnabledServiceIds = this.subtractExceptionDerivedServiceIds(
              normalizedSnap.enabledServiceIds,
              this.confirmedAppExceptionsSnapshot
            );
          }
        } else {
          this.confirmedScopeFingerprint = '';
          this.confirmedScopeSnapshot = null;
          this.confirmedManualEnabledServiceIds = [];
          this.confirmedContainerDerivedServiceIds = [];
          this.confirmedAppExceptionsSnapshot = [];
          this.confirmedServiceNodeOverridesSnapshot = [];
        }
      } else {
        this.confirmedScopeFingerprint = '';
        this.confirmedScopeSnapshot = null;
        this.confirmedManualEnabledServiceIds = [];
        this.confirmedContainerDerivedServiceIds = [];
        this.confirmedAppExceptionsSnapshot = [];
        this.confirmedServiceNodeOverridesSnapshot = [];
      }

      this.preSafePlanScopeSnapshot = this.sanitizePreSafePlanSnapshot(parsed.preSafePlanScopeSnapshot);
      this.confirmedPreSafePlanScopeSnapshot = parsed.confirmedPreSafePlanScopeSnapshot !== undefined
        ? this.sanitizePreSafePlanSnapshot(parsed.confirmedPreSafePlanScopeSnapshot)
        : (this.confirmedScopeSnapshot !== null ? this.sanitizePreSafePlanSnapshot(parsed.preSafePlanScopeSnapshot) : null);
      this.preferredContainerHosts = Array.isArray(parsed.preferredContainerHosts)
        ? this.sanitizeContainerHosts(parsed.preferredContainerHosts)
        : [];
      this.preferredContainerServiceIds = Array.isArray(parsed.preferredContainerServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(parsed.preferredContainerServiceIds, false)
        : [];
      this.manualPresetSelections = Array.isArray(parsed.manualPresetSelections)
        ? this.sanitizeManualPresetSelections(parsed.manualPresetSelections)
        : [];
      this.preManualPresetSnapshot = parsed.preManualPresetSnapshot !== undefined && parsed.preManualPresetSnapshot !== null
        ? this.sanitizeEditableSnapshot(parsed.preManualPresetSnapshot)
        : null;
      this.simpleSmartOrigin = this.hasConfirmedSmartScope() ? this.copySimpleSmartOrigin(parsed.simpleSmartOrigin) : null;
      const liveBaseline: ConservativeScopeBaselineRecord | null = this.computeConservativeScopeBaseline();
      this.conservativeScopeBaseline = liveBaseline !== null
        ? liveBaseline
        : this.sanitizeConservativeScopeBaseline(parsed.conservativeScopeBaseline);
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
    this.containerDerivedServiceIds = [];
    this.userDirectDomains = [];
    this.userProxyDomains = [];
    this.userDirectExactDomains = [];
    this.userProxyExactDomains = [];
    this.appExceptions = [];
    this.serviceNodeOverrides = [];
    this.confirmedScopeFingerprint = '';
    this.confirmedScopeSnapshot = null;
    this.confirmedManualEnabledServiceIds = [];
    this.confirmedContainerDerivedServiceIds = [];
    this.confirmedAppExceptionsSnapshot = [];
    this.confirmedServiceNodeOverridesSnapshot = [];
    this.preSafePlanScopeSnapshot = null;
    this.confirmedPreSafePlanScopeSnapshot = null;
    this.preferredContainerHosts = [];
    this.preferredContainerServiceIds = [];
    this.manualPresetSelections = [];
    this.preManualPresetSnapshot = null;
    this.simpleSmartOrigin = null;
    this.conservativeScopeBaseline = null;
    if (persistNow) {
      this.persist();
    }
  }

  public getPreferredContainerHosts(): Array<ContainerHostId> {
    return this.preferredContainerHosts.slice();
  }

  public getPreferredContainerServiceIds(): Array<string> {
    return this.preferredContainerServiceIds.slice();
  }

  public getManualPresetSelections(): Array<ManualPresetSelectionRecord> {
    return this.cloneManualPresetSelections(this.manualPresetSelections);
  }

  public hasPreManualPresetSnapshot(): boolean {
    return this.preManualPresetSnapshot !== null;
  }

  public isPresetAppExcludedInBypass(stableId: string): boolean {
    if (this.mode !== SplitTunnelMode.BYPASS_LIST) {
      return false;
    }
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null) {
      return false;
    }
    const exactBundle: string = AppSearchEngine.resolveSelectablePresetBundle(cand);
    return exactBundle.length > 0 && this.selectedBundles.indexOf(exactBundle) >= 0;
  }

  public isPresetAppSelected(stableId: string): boolean {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null) {
      return false;
    }
    const exactBundle: string = AppSearchEngine.resolveSelectablePresetBundle(cand);
    if (exactBundle.length === 0) {
      return false;
    }
    if (this.mode === SplitTunnelMode.ALL_APPS) {
      return true;
    }
    if (this.mode === SplitTunnelMode.BYPASS_LIST) {
      return this.selectedBundles.indexOf(exactBundle) < 0;
    }
    return this.selectedBundles.indexOf(exactBundle) >= 0;
  }

  public isContainerHostChecked(hostId: ContainerHostId): boolean {
    const stableId: string = hostId === 'easyabroad' ? 'cand_132_chujingyi' : 'cand_133_zhuoyitong';
    return this.isPresetAppSelected(stableId);
  }

  /**
   * Lists ALL catalog apps that carry a real HarmonyOS preset bundleName (157 apps),
   * searchable locally by Chinese name, alias (e.g. 出镜易), English name, or pinyin.
   * - Never fabricates bundleNames for website-only apps or reuses Android IDs.
   * - Every preset item stays manually selectable even when entry status is no_probe / not_found / query_failed.
   * - Accurately reflects ALLOW_LIST (selected vs unselected), BYPASS_LIST (covered vs excluded),
   *   and ALL_APPS (covered by all-apps scope) with accurate active-session receipt comparison.
   * - Emits ONE clear primary status instead of stacking badges side-by-side,
   *   clears active status immediately on disconnect, and keeps installation visibility, applied rule,
   *   and unverified traffic coverage strictly separated in `detailNoteZh`.
   */
  public getSelectablePresetApps(
    rawQuery: string = '',
    entryStatusByStableId?: Map<string, string>,
    appliedTrustedApps: Array<string> = [],
    isConnected: boolean = false,
    hasVerifiedReceipt: boolean = false,
    hasPendingChanges: boolean = false,
    requiresScopeConfirmation: boolean = false,
    isVerifyingConnection: boolean = false,
    isReattachTimedOut: boolean = false,
    appliedMode?: SplitTunnelMode,
    appliedBlockedApps: Array<string> = []
  ): Array<SelectablePresetAppItem> {
    const trimmedQuery: string = rawQuery.trim();
    const candidates: Array<AppCatalogCandidate> = [];
    if (trimmedQuery.length > 0) {
      const searched: Array<AppSearchResultItem> = this.searchEngine.search(
        trimmedQuery,
        'all',
        this.verifiedIdentityOverrides,
        this.localUserAliases,
        false
      );
      for (let i = 0; i < searched.length; i++) {
        if (AppSearchEngine.resolveSelectablePresetBundle(searched[i].candidate).length > 0) {
          candidates.push(searched[i].candidate);
        }
      }
    } else {
      const allPresets: Array<AppCatalogCandidate> = this.searchEngine.getSelectablePresetCandidates();
      // Pin 出境易 & 卓易通 first, then explicitly chosen/excluded presets, then remaining presets in catalog order
      const pinnedIds: Array<string> = ['cand_132_chujingyi', 'cand_133_zhuoyitong'];
      const added: Set<string> = new Set<string>();
      for (let p = 0; p < pinnedIds.length; p++) {
        const c: AppCatalogCandidate | null = this.searchEngine.getCandidateById(pinnedIds[p]);
        if (c !== null && AppSearchEngine.resolveSelectablePresetBundle(c).length > 0) {
          candidates.push(c);
          added.add(c.stableId);
        }
      }
      for (let i = 0; i < allPresets.length; i++) {
        const c: AppCatalogCandidate = allPresets[i];
        const pinInOrder: boolean = this.mode === SplitTunnelMode.ALLOW_LIST
          ? this.isPresetAppSelected(c.stableId)
          : (this.mode === SplitTunnelMode.BYPASS_LIST && this.isPresetAppExcludedInBypass(c.stableId));
        if (!added.has(c.stableId) && pinInOrder) {
          candidates.push(c);
          added.add(c.stableId);
        }
      }
      for (let i = 0; i < allPresets.length; i++) {
        const c: AppCatalogCandidate = allPresets[i];
        if (!added.has(c.stableId)) {
          candidates.push(c);
          added.add(c.stableId);
        }
      }
    }

    const out: Array<SelectablePresetAppItem> = [];
    const liveVerified: boolean = isConnected && hasVerifiedReceipt && !isVerifyingConnection;
    const effectiveAppliedMode: SplitTunnelMode = appliedMode !== undefined ? appliedMode : SplitTunnelMode.ALLOW_LIST;
    for (let i = 0; i < candidates.length; i++) {
      const c: AppCatalogCandidate = candidates[i];
      const exactBundle: string = AppSearchEngine.resolveSelectablePresetBundle(c);
      if (exactBundle.length === 0) {
        continue;
      }
      const rawEntry: string = entryStatusByStableId !== undefined
        ? (entryStatusByStableId.get(c.stableId) ?? 'no_probe')
        : 'no_probe';
      const entryStatus: 'entry_reachable' | 'not_found' | 'query_failed' | 'no_probe' =
        rawEntry === 'entry_reachable' || rawEntry === 'not_found' || rawEntry === 'query_failed'
          ? rawEntry
          : 'no_probe';
      const inSelectedList: boolean = this.selectedBundles.indexOf(exactBundle) >= 0;
      let selected: boolean = false;
      let scopeCoverageState: PresetScopeCoverageState = 'not_selected_allow';
      if (this.mode === SplitTunnelMode.ALL_APPS) {
        selected = true;
        scopeCoverageState = 'covered_all_apps';
      } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
        selected = !inSelectedList;
        scopeCoverageState = inSelectedList ? 'excluded_bypass' : 'covered_bypass';
      } else {
        selected = inSelectedList;
        scopeCoverageState = inSelectedList ? 'selected_allow' : 'not_selected_allow';
      }

      let appliedInActiveSession: boolean = false;
      if (liveVerified) {
        if (effectiveAppliedMode === SplitTunnelMode.ALL_APPS) {
          appliedInActiveSession = true;
        } else if (effectiveAppliedMode === SplitTunnelMode.BYPASS_LIST) {
          appliedInActiveSession = appliedBlockedApps.indexOf(exactBundle) < 0;
        } else {
          appliedInActiveSession = appliedTrustedApps.indexOf(exactBundle) >= 0;
        }
      }

      const isHost: boolean = c.stableId === 'cand_132_chujingyi' || c.stableId === 'cand_133_zhuoyitong';
      const formatted: PresetCardStatusOutput = PresetCardStatusFormatter.format({
        displayName: c.name,
        selected: selected,
        appliedInActiveSession: appliedInActiveSession,
        entryStatus: entryStatus,
        isConnected: isConnected,
        hasVerifiedReceipt: hasVerifiedReceipt,
        hasPendingChanges: hasPendingChanges,
        requiresScopeConfirmation: requiresScopeConfirmation,
        isVerifyingConnection: isVerifyingConnection,
        isReattachTimedOut: isReattachTimedOut,
        isContainerHost: isHost,
        scopeMode: this.mode,
        excludedInBypass: scopeCoverageState === 'excluded_bypass'
      });

      let primaryCode: ManualPresetStatusCode = 'preset';
      if (appliedInActiveSession && selected) {
        primaryCode = 'applied_after_reconnect';
      } else if (selected) {
        primaryCode = entryStatus === 'entry_reachable' || c.identityStatus === 'device_verified'
          ? 'entry_reachable'
          : 'manual_selected_unverified_install';
      } else if (entryStatus === 'entry_reachable') {
        primaryCode = 'entry_reachable';
      }

      out.push({
        stableId: c.stableId,
        displayName: c.name,
        bundleName: exactBundle,
        category: c.category,
        iconKey: c.iconKey,
        evidenceLevel: c.evidenceLevel ?? '目录预设',
        isSharedContainer: c.variantType === 'shared_container',
        isContainerHost: isHost,
        selected: selected,
        scopeCoverageState: scopeCoverageState,
        entryStatus: entryStatus,
        appliedInActiveSession: appliedInActiveSession,
        primaryStatusCode: primaryCode,
        primaryStatusLabelZh: formatted.primaryStatusText,
        detailNoteZh: formatted.detailNote,
        nextStepZh: formatted.nextStepText,
        statusBadges: [formatted.primaryStatusText],
        canManuallySelect: true
      });
    }
    return out;
  }

  /**
   * Manually checks or unchecks a catalog preset HarmonyOS app (including 出境易, 卓易通,
   * and all 157 preset entries) WITHOUT requiring auto-detection success and WITHOUT writing
   * into verifiedIdentityOverrides / device_verified!
   *
   * Strict safety bounds:
   * - Accepts ONLY catalog-known exact presetBundleName (preserves case, deduplicates).
   * - Rejects website-only items without a HarmonyOS presetBundleName (no fabricated IDs).
   * - Rejects LinkFlow self bundle, unknown bundles, and marketAppId values.
   * - Allows single-host exclusive selection WITHOUT auto-attaching Huawei Browser.
   * - Never auto-confirms scope expansion and never auto-switches to ALL_APPS.
   * - Snapshots prior user state before the first manual preset edit for lossless 1-click revert.
   */
  public toggleManualPresetApp(
    stableId: string,
    selected: boolean,
    replaceExistingScope: boolean = false,
    selfBundleName: string = ''
  ): SplitMutationResult {
    return this.toggleManualPresetAppInternal(stableId, selected, replaceExistingScope, selfBundleName, false);
  }

  private toggleManualPresetAppInternal(
    stableId: string,
    selected: boolean,
    replaceExistingScope: boolean,
    selfBundleName: string,
    skipPersist: boolean
  ): SplitMutationResult {
    const trimmedSelf: string = selfBundleName.trim();
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null) {
      return {
        ok: false,
        errorMessage: '未在本地预设目录中找到该应用，已拒绝未知项。',
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    const exactBundle: string = AppSearchEngine.resolveSelectablePresetBundle(cand);
    if (exactBundle.length === 0 || !AppSearchEngine.isKnownCatalogBundleName(exactBundle)) {
      return {
        ok: false,
        errorMessage: `「${cand.name}」仅支持网站分流，暂未收录可靠的鸿蒙应用标识（不会编造或套用安卓标识）。`,
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    if (trimmedSelf.length > 0 && exactBundle === trimmedSelf) {
      return {
        ok: false,
        errorMessage: '禁止将 LinkFlow 自身加入所选应用列表，避免流量回环。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }

    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const prevPreManual: SplitEditableSnapshot | null = this.preManualPresetSnapshot;
    const rollback = (): void => {
      this.applyEditableSnapshotInMemory(prevSnap);
      this.preManualPresetSnapshot = prevPreManual;
    };

    if (this.preManualPresetSnapshot === null) {
      this.preManualPresetSnapshot = prevSnap;
    }

    if (selected) {
      if (replaceExistingScope) {
        this.mode = SplitTunnelMode.ALLOW_LIST;
        this.selectedBundles = [exactBundle];
        this.manualPresetSelections = [{
          stableId: cand.stableId,
          bundleName: exactBundle,
          displayName: cand.name,
          evidenceLevel: cand.evidenceLevel ?? '目录预设',
          selectedAtMs: Date.now()
        }];
      } else if (this.mode === SplitTunnelMode.ALL_APPS) {
        // ALL_APPS already covers every app including this host; NEVER replace mode into ALLOW_LIST([exactBundle])!
        this.upsertManualPresetSelectionRecord(cand, exactBundle);
      } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
        // BYPASS_LIST: remove ONLY this host from the exclusion list so it re-enters VPN scope while preserving BYPASS_LIST and all other exclusions!
        const exIdx: number = this.selectedBundles.indexOf(exactBundle);
        if (exIdx >= 0) {
          this.selectedBundles.splice(exIdx, 1);
        }
        this.upsertManualPresetSelectionRecord(cand, exactBundle);
      } else {
        if (this.selectedBundles.indexOf(exactBundle) < 0) {
          if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
            rollback();
            return {
              ok: false,
              errorMessage: `当前系统单次最多选择 ${API26_MAX_SPLIT_APPS} 个应用，请先取消其他勾选项。`,
              affectedCount: 0,
              skippedUnverifiedCount: 0,
              requiresConfirmation: false
            };
          }
          this.selectedBundles.push(exactBundle);
        }
        this.upsertManualPresetSelectionRecord(cand, exactBundle);
      }
      if (cand.stableId === 'cand_132_chujingyi' && this.preferredContainerHosts.indexOf('easyabroad') < 0) {
        this.preferredContainerHosts.push('easyabroad');
      } else if (cand.stableId === 'cand_133_zhuoyitong' && this.preferredContainerHosts.indexOf('droitong') < 0) {
        this.preferredContainerHosts.push('droitong');
      }
    } else {
      if (this.mode === SplitTunnelMode.ALLOW_LIST) {
        const idx: number = this.selectedBundles.indexOf(exactBundle);
        if (idx >= 0) {
          this.selectedBundles.splice(idx, 1);
        }
      } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
        // Unchecking an app in BYPASS_LIST excludes it from VPN (shrinks scope safely)
        if (this.selectedBundles.indexOf(exactBundle) < 0) {
          if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
            rollback();
            return {
              ok: false,
              errorMessage: `当前系统单次最多排除 ${API26_MAX_SPLIT_APPS} 个应用，请先移出其他排除项。`,
              affectedCount: 0,
              skippedUnverifiedCount: 0,
              requiresConfirmation: false
            };
          }
          this.selectedBundles.push(exactBundle);
        }
      } else if (this.mode === SplitTunnelMode.ALL_APPS) {
        // Unchecking a single app in ALL_APPS narrows cleanly to BYPASS_LIST excluding that app
        this.mode = SplitTunnelMode.BYPASS_LIST;
        this.selectedBundles = [exactBundle];
      }
      this.removeManualPresetSelectionRecord(exactBundle);
    }

    // Deduplicate while preserving exact HarmonyOS case
    this.selectedBundles = VpnConfigRules.normalizeBundleList(this.selectedBundles);
    this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    if (!skipPersist) {
      if (!this.persist()) {
        rollback();
        return {
          ok: false,
          errorMessage: '保存应用范围选择失败，已自动恢复原设置。',
          affectedCount: 0,
          skippedUnverifiedCount: 0,
          requiresConfirmation: false
        };
      }
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: check.errorCode === 'ERR_SPLIT_ALLOW_LIST_EMPTY'
        ? '当前已选应用列表为空；未选择有效应用时无法连接，也不会自动改为全部应用。'
        : '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public static isContainerHostBundle(bundleName: string): boolean {
    const clean: string = bundleName.trim();
    return clean === 'com.easy.hmos.abroad' || clean === 'com.droi.tong';
  }

  public isPureContainerHostScope(bundles?: Array<string>): boolean {
    if (this.mode !== SplitTunnelMode.ALLOW_LIST) {
      return false;
    }
    const target: Array<string> = bundles !== undefined ? bundles : this.selectedBundles;
    if (target.length === 0) {
      return false;
    }
    for (let i = 0; i < target.length; i++) {
      if (!SplitTunnelStore.isContainerHostBundle(target[i])) {
        return false;
      }
    }
    return true;
  }

  /**
   * Computes an exact before/after preview for container host actions WITHOUT mutating state.
   * Explicitly distinguishes:
   * - 'add_to_current':
   *   - ALLOW_LIST: keeps existing apps (e.g. Huawei Browser) and adds this container host.
   *   - ALL_APPS: preserves ALL_APPS and explains the host is already covered (NEVER switches to container-only!).
   *   - BYPASS_LIST: preserves BYPASS_LIST & all other excluded apps, only removing this host from exclusions if present.
   * - 'only_this_container': explicitly replaces current scope with ALLOW_LIST containing ONLY this container host.
   * Blocks host-exclusive `global_proxy` ("全部走所选节点") whenever the resulting scope contains
   * any non-container app (mixed list / ALL_APPS / BYPASS_LIST), so normal apps never get silently forced to proxy.
   */
  public previewContainerHostAction(
    hostId: ContainerHostId,
    actionMode: ContainerHostActionMode,
    routingPolicy: 'global_proxy' | 'overseas_proxy' | null = null,
    selfBundleName: string = ''
  ): ContainerHostChangePreview {
    const stableId: string = hostId === 'easyabroad' ? 'cand_132_chujingyi' : 'cand_133_zhuoyitong';
    const hostDisplayName: string = hostId === 'easyabroad' ? '出境易' : '卓易通';
    const hostBundle: string = hostId === 'easyabroad' ? 'com.easy.hmos.abroad' : 'com.droi.tong';
    const nameMap: Map<string, string> = this.getKnownBundleNameMap();
    const trimmedSelf: string = selfBundleName.trim();

    const currentBundles: Array<string> = this.mode === SplitTunnelMode.ALLOW_LIST
      ? this.selectedBundles.filter((b: string) => b.length > 0 && b !== trimmedSelf)
      : [];
    const currentAppNames: Array<string> = [];
    for (let i = 0; i < currentBundles.length; i++) {
      currentAppNames.push(nameMap.get(currentBundles[i]) ?? currentBundles[i]);
    }
    if (this.mode === SplitTunnelMode.ALL_APPS) {
      currentAppNames.push('手机上全部应用');
    } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
      currentAppNames.push(`除 ${this.selectedBundles.length} 个排除应用外的全部应用`);
    }

    const policyLabel: string = routingPolicy === 'global_proxy'
      ? '仅此容器全部走所选节点'
      : (routingPolicy === 'overseas_proxy' ? '按网站自动选择直连或 VPN' : '保持现有网站分流方式');

    const cand = this.searchEngine.getCandidateById(stableId);
    const caveatZh: string = cand !== null
      ? `容器包含自身后台请求；容器内独立进程、系统共享组件或部分 IPv6/UDP 流量不一定全部走当前通道，不能承诺容器内每个应用都走代理。`
      : '容器内独立进程或部分流量不一定全部走当前通道。';

    // Handle additive mode under ALL_APPS and BYPASS_LIST without replacing mode!
    if (actionMode === 'add_to_current' && this.mode === SplitTunnelMode.ALL_APPS) {
      const blockedReasonZh: string = routingPolicy === 'global_proxy'
        ? `当前已开启「手机上全部应用」，「${hostDisplayName}」已在范围内；不能套用「仅容器全部走节点」，避免把手机上全部应用改为强制走代理。如需仅让该容器全部走节点，请明确选择「仅使用这个容器」。`
        : '';
      return {
        hostId: hostId,
        hostDisplayName: hostDisplayName,
        actionMode: actionMode,
        routingPolicy: routingPolicy,
        currentAppNames: currentAppNames,
        nextAppNames: ['手机上全部应用'],
        addedAppNames: [],
        removedAppNames: [],
        willReplaceExistingApps: false,
        isMixedNonContainerScope: true,
        canApply: blockedReasonZh.length === 0,
        blockedReasonZh: blockedReasonZh,
        summaryZh: `当前已是「手机上全部应用」，「${hostDisplayName}」已在覆盖范围内；确认后将保持全部应用模式并保留其他应用，不会改为仅使用该容器（${policyLabel}）`,
        caveatZh: caveatZh
      };
    }

    if (actionMode === 'add_to_current' && this.mode === SplitTunnelMode.BYPASS_LIST) {
      const wasExcluded: boolean = this.selectedBundles.indexOf(hostBundle) >= 0;
      const nextExcludedCount: number = wasExcluded
        ? Math.max(0, this.selectedBundles.length - 1)
        : this.selectedBundles.length;
      const blockedReasonZh: string = routingPolicy === 'global_proxy'
        ? `当前处于「排除所选应用」模式，仍包含其他普通应用，不能套用「仅容器全部走节点」，避免把其他应用整组强制走代理。如需仅让该容器全部走节点，请明确选择「仅使用这个容器」。`
        : '';
      const summaryZh: string = wasExcluded
        ? `保持「排除所选应用」模式和其他 ${nextExcludedCount} 个排除项不变，仅将「${hostDisplayName}」移出排除名单使其重新进入分流范围（${policyLabel}）`
        : `保持「排除所选应用」模式和全部 ${nextExcludedCount} 个排除项不变，「${hostDisplayName}」当前已在分流范围内（${policyLabel}）`;
      return {
        hostId: hostId,
        hostDisplayName: hostDisplayName,
        actionMode: actionMode,
        routingPolicy: routingPolicy,
        currentAppNames: currentAppNames,
        nextAppNames: [`除 ${nextExcludedCount} 个排除应用外的全部应用`],
        addedAppNames: wasExcluded ? [hostDisplayName] : [],
        removedAppNames: [],
        willReplaceExistingApps: false,
        isMixedNonContainerScope: true,
        canApply: blockedReasonZh.length === 0,
        blockedReasonZh: blockedReasonZh,
        summaryZh: summaryZh,
        caveatZh: caveatZh
      };
    }

    const nextBundles: Array<string> = [];
    if (actionMode === 'only_this_container') {
      nextBundles.push(hostBundle);
    } else {
      for (let i = 0; i < currentBundles.length; i++) {
        if (nextBundles.indexOf(currentBundles[i]) < 0) {
          nextBundles.push(currentBundles[i]);
        }
      }
      if (nextBundles.indexOf(hostBundle) < 0) {
        nextBundles.push(hostBundle);
      }
    }

    const nextAppNames: Array<string> = [];
    for (let i = 0; i < nextBundles.length; i++) {
      nextAppNames.push(nameMap.get(nextBundles[i]) ?? nextBundles[i]);
    }

    const addedAppNames: Array<string> = [];
    for (let i = 0; i < nextBundles.length; i++) {
      if (currentBundles.indexOf(nextBundles[i]) < 0) {
        addedAppNames.push(nameMap.get(nextBundles[i]) ?? nextBundles[i]);
      }
    }

    const removedAppNames: Array<string> = [];
    for (let i = 0; i < currentBundles.length; i++) {
      if (nextBundles.indexOf(currentBundles[i]) < 0) {
        removedAppNames.push(nameMap.get(currentBundles[i]) ?? currentBundles[i]);
      }
    }

    let hasNonContainerInNext: boolean = false;
    for (let i = 0; i < nextBundles.length; i++) {
      if (!SplitTunnelStore.isContainerHostBundle(nextBundles[i])) {
        hasNonContainerInNext = true;
        break;
      }
    }

    const willReplaceExistingApps: boolean =
      actionMode === 'only_this_container' &&
      (removedAppNames.length > 0 || this.mode !== SplitTunnelMode.ALLOW_LIST);

    let blockedReasonZh: string = '';
    if (routingPolicy === 'global_proxy' && hasNonContainerInNext) {
      blockedReasonZh = `当前名单包含非容器应用（${nextAppNames.filter((n: string) => n !== '出境易' && n !== '卓易通').join('、')}），不能套用「仅容器全部走节点」方案，避免把浏览器等其他应用整组强制走代理。请改选「仅使用这个容器」，或保持「按网站自动选择」。`;
    }

    const summaryZh: string = actionMode === 'only_this_container'
      ? `仅使用「${hostDisplayName}」（${policyLabel}）${removedAppNames.length > 0 ? `，将移出：${removedAppNames.join('、')}` : ''}`
      : `将「${hostDisplayName}」添加到当前名单并保留原有应用（${policyLabel}）`;

    return {
      hostId: hostId,
      hostDisplayName: hostDisplayName,
      actionMode: actionMode,
      routingPolicy: routingPolicy,
      currentAppNames: currentAppNames,
      nextAppNames: nextAppNames,
      addedAppNames: addedAppNames,
      removedAppNames: removedAppNames,
      willReplaceExistingApps: willReplaceExistingApps,
      isMixedNonContainerScope: hasNonContainerInNext,
      canApply: blockedReasonZh.length === 0,
      blockedReasonZh: blockedReasonZh,
      summaryZh: summaryZh,
      caveatZh: caveatZh
    };
  }

  /**
   * Direct checkbox & routing mode action for 出境易 (com.easy.hmos.abroad) and 卓易通 (com.droi.tong).
   * - Defaults to `replaceExistingScope = false` (preserves Huawei Browser, ALL_APPS, or BYPASS_LIST & other apps).
   * - Explicit `replaceExistingScope = true` ("仅使用这个容器") selects ONLY this container host in ALLOW_LIST.
   * - Hard-blocks host-exclusive `global_proxy` when the resulting scope is a mixed list / ALL_APPS / BYPASS_LIST,
   *   leaving all existing state untouched on refusal.
   * - Builds candidate state, validates, persists ONCE atomically, and rolls back completely if persist() fails.
   */
  public selectContainerHostPreset(
    hostId: ContainerHostId,
    selected: boolean,
    routingPolicy: 'global_proxy' | 'overseas_proxy' | null = null,
    replaceExistingScope: boolean = false,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const stableId: string = hostId === 'easyabroad' ? 'cand_132_chujingyi' : 'cand_133_zhuoyitong';
    const trimmedSelf: string = selfBundleName.trim();

    if (selected) {
      const actionMode: ContainerHostActionMode = replaceExistingScope ? 'only_this_container' : 'add_to_current';
      const preview: ContainerHostChangePreview = this.previewContainerHostAction(
        hostId,
        actionMode,
        routingPolicy,
        trimmedSelf
      );
      if (!preview.canApply) {
        return {
          ok: false,
          errorMessage: preview.blockedReasonZh,
          affectedCount: 0,
          skippedUnverifiedCount: 0,
          requiresConfirmation: false
        };
      }
    }

    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const prevPreManual: SplitEditableSnapshot | null = this.preManualPresetSnapshot;
    const rollback = (): void => {
      this.applyEditableSnapshotInMemory(prevSnap);
      this.preManualPresetSnapshot = prevPreManual;
    };

    const res: SplitMutationResult = this.toggleManualPresetAppInternal(
      stableId,
      selected,
      replaceExistingScope,
      trimmedSelf,
      true
    );
    if (!res.ok) {
      rollback();
      return res;
    }
    if (selected && routingPolicy !== null) {
      this.routingPolicy = routingPolicy;
      this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    }
    if (!this.persist()) {
      rollback();
      return {
        ok: false,
        errorMessage: '保存兼容容器分流设置失败，已自动恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: check.errorCode === 'ERR_SPLIT_ALLOW_LIST_EMPTY'
        ? '当前已选应用列表为空；未选择有效应用时无法连接，也不会自动改为全部应用。'
        : '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * Switches routing policy strictly for the currently selected apps between
   * 「全部走所选节点」(global_proxy) and 「按服务智能分流」(overseas_proxy).
   * NEVER widens to ALL_APPS and NEVER auto-confirms; rolls back completely if persist() fails.
   */
  public setManualSelectedRoutingPolicy(
    policy: 'global_proxy' | 'overseas_proxy',
    selfBundleName: string = ''
  ): SplitMutationResult {
    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const prevPreManual: SplitEditableSnapshot | null = this.preManualPresetSnapshot;
    if (this.preManualPresetSnapshot === null) {
      this.preManualPresetSnapshot = prevSnap;
    }
    this.routingPolicy = policy;
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName.trim());
    if (!this.persist()) {
      this.applyEditableSnapshotInMemory(prevSnap);
      this.preManualPresetSnapshot = prevPreManual;
      return {
        ok: false,
        errorMessage: '保存所选应用分流方式失败，已自动恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName.trim());
    return {
      ok: true,
      errorMessage: '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * One-click lossless revert back to the exact state captured before manual preset edits:
   * restores prior mode, prior selected apps, prior routingPolicy, enabled services, custom domains,
   * per-app exceptions AND per-app dedicated target nodes, and prior confirmation state.
   */
  public revertManualPresetChanges(selfBundleName: string = ''): SplitMutationResult {
    if (this.preManualPresetSnapshot === null) {
      return {
        ok: false,
        errorMessage: '当前没有可撤回的更改记录。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const snap: SplitEditableSnapshot = this.preManualPresetSnapshot;
    this.preManualPresetSnapshot = null;
    const restored: boolean = this.restoreEditableSnapshot(snap);
    if (!restored) {
      // Preserve undo snapshot so user keeps retry opportunity when storage write fails!
      this.preManualPresetSnapshot = snap;
      return {
        ok: false,
        errorMessage: '撤回分流更改写入失败，已保留当前设置与撤回记录，请稍后重试。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName.trim());
    return {
      ok: true,
      errorMessage: '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * Builds a transparent, plain-Chinese confirmation preview BEFORE applying manual preset selections:
   * final app list, whether replacing prior scope, host background traffic & isolated child process/IPv6 caveats,
   * unified multi-app routing policy notice, LAN direct disclosure, and reconnect requirement.
   * Contains ZERO forbidden normal-page jargon.
   */
  public buildManualPresetConfirmationPreview(
    selfBundleName: string = '',
    isConnected: boolean = false
  ): ManualPresetConfirmationPreview {
    const res: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName.trim());
    const nameMap: Map<string, string> = this.getKnownBundleNameMap();
    const finalBundles: Array<string> = this.mode === SplitTunnelMode.ALLOW_LIST
      ? this.selectedBundles.slice()
      : res.trustedApplications.slice();
    const finalNames: Array<string> = [];
    for (let i = 0; i < finalBundles.length; i++) {
      const b: string = finalBundles[i];
      finalNames.push(nameMap.get(b) ?? b);
    }

    const priorSnap: SplitEditableSnapshot | null = this.preManualPresetSnapshot;
    let willReplacePriorScope: boolean = false;
    let priorSummaryZh: string = '只管华为浏览器 · 自动选择';
    if (priorSnap !== null) {
      if (priorSnap.mode === SplitTunnelMode.ALL_APPS) {
        priorSummaryZh = '手机上全部应用';
        willReplacePriorScope = this.mode !== SplitTunnelMode.ALL_APPS;
      } else if (priorSnap.mode === SplitTunnelMode.BYPASS_LIST) {
        priorSummaryZh = `排除 ${priorSnap.selectedBundles.length} 个应用`;
        willReplacePriorScope = true;
      } else {
        const priorNames: Array<string> = [];
        for (let i = 0; i < priorSnap.selectedBundles.length; i++) {
          const pb: string = priorSnap.selectedBundles[i];
          priorNames.push(nameMap.get(pb) ?? pb);
          if (finalBundles.indexOf(pb) < 0) {
            willReplacePriorScope = true;
          }
        }
        priorSummaryZh = priorNames.length > 0 ? `只管 ${priorNames.join('、')}` : '原范围为空';
      }
    } else if (
      this.mode === SplitTunnelMode.ALLOW_LIST &&
      finalBundles.length > 0 &&
      finalBundles.indexOf(DEFAULT_CONSERVATIVE_BUNDLE) < 0
    ) {
      willReplacePriorScope = true;
    }

    const policyLabelZh: string = this.routingPolicy === 'global_proxy'
      ? '所选应用都走 VPN'
      : (this.routingPolicy === 'overseas_proxy' ? '按网站自动选择直连或 VPN' : '仅指定网站');

    const unifiedMultiAppNoticeZh: string = finalBundles.length > 1
      ? `当前同时勾选了 ${finalBundles.length} 个应用，系统单隧道下同一联网方式（${policyLabelZh}）会统一适用于全部已勾选项。`
      : '';

    const hasHostOrContainer: boolean = finalBundles.indexOf('com.easy.hmos.abroad') >= 0 ||
      finalBundles.indexOf('com.droi.tong') >= 0;
    const hostBackgroundTrafficNoteZh: string = hasHostOrContainer
      ? '所选兼容宿主包含其自身后台请求；容器内部分应用或独立进程（以及 IPv6 流量）可能不走当前分流，无法承诺全部覆盖。'
      : '所选应用包含其自身后台请求；若应用使用独立隔离进程或 IPv6，可能不被覆盖，连接后仍需自行核实实际流量覆盖。';

    const lanDirectDisclosureZh: string = this.routingPolicy === 'global_proxy'
      ? '所选应用都走 VPN：公网 TCP、UDP、DNS 与未知目标均指向当前所选节点，节点失效时不会自动改走直连；仅局域网私网地址与本地域名保持必要直连。'
      : '按网站自动选择直连或 VPN：国内网站与局域网保持直接打开，海外与已选服务自动走 VPN；未勾选的其他应用保持照常上网。';

    const reconnectRequirementZh: string = isConnected
      ? '确认后需要点击「重新连接并生效」才会应用到当前连接；若本机未安装某款手选应用，系统可能拒绝创建连接，届时会保持断开而不会自动改为全部应用。'
      : '确认后将在下次连接时应用；若本机未安装某款手选应用，系统可能拒绝创建连接，届时会保持断开而不会自动改为全部应用。';

    const warningLines: Array<string> = [];
    if (finalNames.length > 0) {
      warningLines.push(`最终勾选名单（${finalNames.length} 个）：${finalNames.join('、')}。`);
    }
    if (willReplacePriorScope) {
      warningLines.push(`将替换原范围（原设置：${priorSummaryZh}），手机上其余未勾选的应用照常直接上网。`);
    } else {
      warningLines.push('手机上其余未勾选的应用照常直接上网，不会自动切换为全部应用。');
    }
    if (unifiedMultiAppNoticeZh.length > 0) {
      warningLines.push(unifiedMultiAppNoticeZh);
    }
    warningLines.push(hostBackgroundTrafficNoteZh);
    warningLines.push(lanDirectDisclosureZh);
    warningLines.push(reconnectRequirementZh);

    const hasManualPreset: boolean = this.mode === SplitTunnelMode.ALLOW_LIST &&
      (this.manualPresetSelections.length > 0 ||
        (finalBundles.length > 0 && !SplitScopeFingerprint.isConservativeBrowserDefault(this.buildCandidateScope(selfBundleName.trim()))));

    return {
      hasManualPresetSelection: hasManualPreset,
      finalAppNames: finalNames,
      finalBundleNames: finalBundles,
      willReplacePriorScope: willReplacePriorScope,
      priorScopeSummaryZh: priorSummaryZh,
      routingPolicy: this.routingPolicy,
      routingPolicyLabelZh: policyLabelZh,
      unifiedMultiAppNoticeZh: unifiedMultiAppNoticeZh,
      hostBackgroundTrafficNoteZh: hostBackgroundTrafficNoteZh,
      lanDirectDisclosureZh: lanDirectDisclosureZh,
      reconnectRequirementZh: reconnectRequirementZh,
      warningLines: warningLines,
      canOneClickRevert: this.preManualPresetSnapshot !== null
    };
  }

  /**
   * Saves the user's one-time declaration ("我用出境易" / "我用卓易通").
   * Strictly stores preference ONLY — never reads internal installed app lists, never inserts
   * third-party clue bundleNames into VpnConfig, and never silently expands the active scope.
   */
  public setPreferredContainerHost(hostId: ContainerHostId, enabled: boolean): boolean {
    const idx: number = this.preferredContainerHosts.indexOf(hostId);
    if (enabled && idx < 0) {
      this.preferredContainerHosts.push(hostId);
    } else if (!enabled && idx >= 0) {
      this.preferredContainerHosts.splice(idx, 1);
    }
    return this.persist();
  }

  /**
   * Saves the user's preferred common overseas services (e.g. Google 翻译, 相册, 搜索, 地图, YouTube,
   * WhatsApp, Facebook, X) for automatic matching strictly within the user's authorized scope.
   *
   * Provenance invariant:
   * - Services enabled here are tracked in `containerDerivedServiceIds` (NOT mixed into manual `enabledServiceIds`).
   * - Unchecking revokes ONLY the container-derived provenance; any service that the user ALSO enabled manually
   *   or via an active app exception remains active cleanly.
   */
  public setPreferredContainerServices(serviceIds: Array<string>, applyToSmartRules: boolean, selfBundleName: string = ''): SplitMutationResult {
    const allowed: Set<string> = new Set<string>();
    for (let i = 0; i < CONTAINER_RECOMMENDED_SERVICE_IDS.length; i++) {
      allowed.add(CONTAINER_RECOMMENDED_SERVICE_IDS[i]);
    }
    const clean: Array<string> = [];
    for (let i = 0; i < serviceIds.length; i++) {
      const sid: string = serviceIds[i].trim();
      if (allowed.has(sid) && clean.indexOf(sid) < 0) {
        clean.push(sid);
      }
    }
    clean.sort();
    const prevPreferred: Array<string> = this.preferredContainerServiceIds.slice();
    const prevDerived: Array<string> = this.containerDerivedServiceIds.slice();
    const prevEnabled: Array<string> = this.enabledServiceIds.slice();

    this.preferredContainerServiceIds = clean;
    if (applyToSmartRules) {
      // Sync container-derived rules directly with the checked preferred container services
      this.containerDerivedServiceIds = SplitScopeFingerprint.normalizeSortedUnique(clean, false);
    } else {
      // Remove any unchecked preferred services from containerDerivedServiceIds (preserving checked ones)
      const keepSet: Set<string> = new Set<string>(clean);
      const nextDerived: Array<string> = [];
      for (let i = 0; i < this.containerDerivedServiceIds.length; i++) {
        if (keepSet.has(this.containerDerivedServiceIds[i])) {
          nextDerived.push(this.containerDerivedServiceIds[i]);
        }
      }
      this.containerDerivedServiceIds = SplitScopeFingerprint.normalizeSortedUnique(nextDerived, false);
    }

    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    if (!this.persist()) {
      this.preferredContainerServiceIds = prevPreferred;
      this.containerDerivedServiceIds = prevDerived;
      this.enabledServiceIds = prevEnabled;
      return {
        ok: false,
        errorMessage: '保存常用服务设置失败，已恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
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
   * Toggles a single container-recommended service with provenance tracking:
   * - Turning ON adds to `preferredContainerServiceIds` and `containerDerivedServiceIds`.
   * - Turning OFF removes from `preferredContainerServiceIds` and `containerDerivedServiceIds`,
   *   automatically revoking the active rule unless it is still enabled manually or by an app exception.
   */
  public toggleContainerRecommendedService(
    serviceId: string,
    enable: boolean,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const cleanId: string = serviceId.trim();
    const next: Array<string> = this.preferredContainerServiceIds.slice();
    const idx: number = next.indexOf(cleanId);
    if (enable && idx < 0) {
      next.push(cleanId);
    } else if (!enable && idx >= 0) {
      next.splice(idx, 1);
    }
    return this.setPreferredContainerServices(next, true, selfBundleName);
  }

  public getContainerDerivedServiceIds(): Array<string> {
    return this.containerDerivedServiceIds.slice();
  }

  /**
   * Returns true if a historical verified identity override exists for this stableId.
   * Callers MUST display this separately from fresh live probe evidence — historical overrides
   * never prove an app is currently installed on the device.
   */
  public hasHistoricalIdentityOverride(stableId: string): boolean {
    for (let i = 0; i < this.verifiedIdentityOverrides.length; i++) {
      if (this.verifiedIdentityOverrides[i].stableId === stableId) {
        return true;
      }
    }
    return false;
  }

  private sanitizeContainerHosts(raw: Array<ContainerHostId>): Array<ContainerHostId> {
    const out: Array<ContainerHostId> = [];
    for (let i = 0; i < raw.length; i++) {
      const v: string = String(raw[i]);
      if ((v === 'easyabroad' || v === 'droitong') && out.indexOf(v as ContainerHostId) < 0) {
        out.push(v as ContainerHostId);
      }
    }
    return out;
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

  public getUserDirectExactDomains(): Array<string> {
    return this.userDirectExactDomains.slice();
  }

  public getUserProxyExactDomains(): Array<string> {
    return this.userProxyExactDomains.slice();
  }

  public getSmartRoutingSelection(activeRuleSetDir: string = ''): SmartRoutingSelection {
    return {
      routingPolicy: this.routingPolicy,
      enabledServiceIds: this.getEffectiveExplicitServiceIds(),
      userDirectDomains: this.userDirectDomains.slice(),
      userProxyDomains: this.userProxyDomains.slice(),
      userDirectExactDomains: this.userDirectExactDomains.slice(),
      userProxyExactDomains: this.userProxyExactDomains.slice(),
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

  // Explicit opt-in only. Do not reconcile existing exceptions or edit any network scope.
  public enableReferenceIdentity(stableId: string, selfBundleName: string): string {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null || cand.variantType !== 'native_app' || cand.linkedServiceIds.length !== 0 ||
      cand.referenceBundleName === undefined || !VpnConfigRules.isValidBundleName(cand.referenceBundleName) ||
      cand.referenceBundleName === selfBundleName.trim() || cand.referenceBundleName === DEFAULT_CONSERVATIVE_BUNDLE) {
      return '此应用暂无可用的原生标识。';
    }
    const bundle: string = cand.referenceBundleName;
    if (this.resolveVerifiedBundleForCandidate(stableId).length > 0 ||
      this.verifiedIdentityOverrides.some((ov: VerifiedAppIdentityRecord): boolean => ov.bundleName === bundle)) {
      return '已有关联标识，未覆盖原设置。';
    }
    if (this.getAppExceptionPolicy(stableId) !== 'auto' ||
      this.confirmedAppExceptionsSnapshot.some((ex: AppExceptionRecord): boolean => ex.stableId === stableId)) {
      return '请先将这项旧规则改回自动，并处理待确认的范围变化。';
    }
    const entry: VerifiedAppIdentityRecord = {
      stableId: stableId,
      bundleName: bundle,
      sourceZh: cand.identitySourceZh,
      verifiedDate: '2026-12-18',
      platformVersion: 'HarmonyOS 7.0'
    };
    this.verifiedIdentityOverrides.push(entry);
    if (!this.persist()) {
      this.verifiedIdentityOverrides.pop();
      return '标识保存失败，原设置未变。';
    }
    return '';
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
    let overridesUnchanged: boolean = clean.length === this.verifiedIdentityOverrides.length;
    if (overridesUnchanged) {
      for (let i = 0; i < clean.length; i++) {
        const a: VerifiedAppIdentityRecord = clean[i];
        const b: VerifiedAppIdentityRecord = this.verifiedIdentityOverrides[i];
        if (a.stableId !== b.stableId || a.bundleName !== b.bundleName || a.sourceZh !== b.sourceZh) {
          overridesUnchanged = false;
          break;
        }
      }
    }
    if (overridesUnchanged) {
      const noChangeCheck: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
      return {
        ok: true,
        errorMessage: '',
        affectedCount: clean.length,
        skippedUnverifiedCount: 0,
        requiresConfirmation: noChangeCheck.requiresScopeConfirmation
      };
    }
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
   * Merges real on-device `canOpenLink`-detected HarmonyOS native app identities WITHOUT:
   * - removing previously opted-in reference identities (`enableReferenceIdentity`),
   * - mutating active VPN scope / selectedBundles / routingPolicy,
   * - activating any dormant exception from an earlier unverified state.
   * Writes to disk ONLY if the merged identity list actually changed.
   */
  public mergeDetectedNativeIdentities(
    detectedRecords: Array<VerifiedAppIdentityRecord>,
    selfBundleName: string = ''
  ): number {
    const cleanDetected: Array<VerifiedAppIdentityRecord> = this.sanitizeVerifiedOverrides(detectedRecords);
    const trimmedSelf: string = selfBundleName.trim();
    let changed: boolean = false;

    for (let i = 0; i < cleanDetected.length; i++) {
      const rec: VerifiedAppIdentityRecord = cleanDetected[i];
      if (rec.bundleName === trimmedSelf || rec.bundleName === DEFAULT_CONSERVATIVE_BUNDLE) {
        continue;
      }
      // Never auto-activate a dormant non-auto exception that existed before identity detection
      if (
        this.getAppExceptionPolicy(rec.stableId) !== 'auto' ||
        this.confirmedAppExceptionsSnapshot.some((ex: AppExceptionRecord): boolean => ex.stableId === rec.stableId)
      ) {
        continue;
      }
      let existingIdx: number = -1;
      for (let j = 0; j < this.verifiedIdentityOverrides.length; j++) {
        if (this.verifiedIdentityOverrides[j].stableId === rec.stableId) {
          existingIdx = j;
          break;
        }
      }
      if (existingIdx >= 0) {
        const cur: VerifiedAppIdentityRecord = this.verifiedIdentityOverrides[existingIdx];
        if (cur.bundleName === rec.bundleName && cur.sourceZh !== rec.sourceZh) {
          this.verifiedIdentityOverrides[existingIdx] = {
            stableId: cur.stableId,
            bundleName: cur.bundleName,
            sourceZh: rec.sourceZh,
            verifiedDate: cur.verifiedDate,
            platformVersion: cur.platformVersion
          };
          changed = true;
        }
      } else {
        const bundleAlreadyUsed: boolean = this.verifiedIdentityOverrides.some(
          (ov: VerifiedAppIdentityRecord): boolean => ov.bundleName === rec.bundleName
        );
        if (!bundleAlreadyUsed) {
          this.verifiedIdentityOverrides.push(rec);
          changed = true;
        }
      }
    }

    if (changed) {
      this.persist();
    }
    return this.verifiedIdentityOverrides.length;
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
    return this.setAppExceptionInternal(stableId, policy, selfBundleName, false);
  }

  private setAppExceptionInternal(
    stableId: string,
    policy: AppExceptionPolicy,
    selfBundleName: string,
    skipPersist: boolean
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

    let prevRecord: AppExceptionRecord | null = null;
    for (let i = 0; i < this.appExceptions.length; i++) {
      if (this.appExceptions[i].stableId === stableId) {
        prevRecord = this.appExceptions[i];
        break;
      }
    }
    const prevPolicy: AppExceptionPolicy = prevRecord !== null ? prevRecord.policy : 'auto';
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

    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const rollback = (): void => {
      this.applyEditableSnapshotInMemory(prevSnap);
    };

    // Remove existing entry for this stableId first (at most one active rule per app!)
    for (let i = this.appExceptions.length - 1; i >= 0; i--) {
      if (this.appExceptions[i].stableId === stableId) {
        this.appExceptions.splice(i, 1);
      }
    }

    if (policy === 'auto') {
      // ONLY undo OS-layer bundle additions that THIS app exception itself performed;
      // NEVER delete a verified bundle (e.g. QQ) that the user originally selected manually!
      if (verifiedBundle.length > 0 && verifiedBundle !== DEFAULT_CONSERVATIVE_BUNDLE && prevRecord !== null) {
        if (
          prevPolicy === 'force_vpn' &&
          this.mode === SplitTunnelMode.ALLOW_LIST &&
          prevRecord.addedToAllowListByException === true
        ) {
          const idx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (idx >= 0 && this.selectedBundles.length > 1) {
            this.selectedBundles.splice(idx, 1);
          }
        } else if (
          prevPolicy === 'force_direct' &&
          this.mode === SplitTunnelMode.BYPASS_LIST &&
          prevRecord.addedToBypassListByException === true
        ) {
          const idx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (idx >= 0) {
            this.selectedBundles.splice(idx, 1);
          }
        }
      }
      if (cand.linkedServiceIds.length > 0) {
        this.pruneUnusedServiceNodeOverrides(cand.linkedServiceIds);
      }
      this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
      if (!skipPersist) {
        if (!this.persist()) {
          rollback();
          return {
            ok: false,
            errorMessage: '保存恢复自动分流设置失败，已自动恢复原配置。',
            affectedCount: 0,
            skippedUnverifiedCount: 0,
            requiresConfirmation: false
          };
        }
      }
      const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
      return {
        ok: true,
        errorMessage: '',
        affectedCount: prevPolicy === 'auto' ? 0 : 1,
        skippedUnverifiedCount: 0,
        requiresConfirmation: check.requiresScopeConfirmation
      };
    }

    // Carry forward prior ownership flag & assigned target node if staying in force_vpn
    let addedToAllowListByException: boolean = prevRecord !== null && prevRecord.addedToAllowListByException === true;
    let addedToBypassListByException: boolean = prevRecord !== null && prevRecord.addedToBypassListByException === true;
    const carriedTargetProfileId: string = policy === 'force_vpn' && prevRecord !== null && typeof prevRecord.targetProfileId === 'string'
      ? prevRecord.targetProfileId.trim()
      : '';
    const carriedTargetProfileName: string = policy === 'force_vpn' && carriedTargetProfileId.length > 0 && prevRecord !== null && typeof prevRecord.targetProfileNameHint === 'string'
      ? prevRecord.targetProfileNameHint.trim()
      : '';

    const newRecord: AppExceptionRecord = {
      stableId: stableId,
      policy: policy,
      updatedAtMs: Date.now(),
      addedToAllowListByException: addedToAllowListByException,
      addedToBypassListByException: addedToBypassListByException,
      targetProfileId: carriedTargetProfileId,
      targetProfileNameHint: carriedTargetProfileName
    };
    this.appExceptions.push(newRecord);

    if (policy === 'force_vpn') {
      if (verifiedBundle.length > 0) {
        if (this.mode === SplitTunnelMode.ALLOW_LIST) {
          if (this.selectedBundles.indexOf(verifiedBundle) < 0) {
            if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
              rollback();
              return {
                ok: false,
                errorMessage: `分流列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
                affectedCount: 0,
                skippedUnverifiedCount: 0,
                requiresConfirmation: false
              };
            }
            this.selectedBundles.push(verifiedBundle);
            newRecord.addedToAllowListByException = true;
          }
        } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
          const bIdx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (bIdx >= 0) {
            this.selectedBundles.splice(bIdx, 1);
            newRecord.addedToBypassListByException = false;
          }
        }
      }
      // NOTE: NEVER silently inject Huawei Browser into `selectedBundles` for website-only services!
      // When the user explicitly chose ONLY Droitong or EasyAbroad (or an empty allow-list), rules take
      // effect strictly within the user's current authorized scope (and empty allow-list stays blocked).
    } else if (policy === 'force_direct') {
      if (verifiedBundle.length > 0) {
        if (this.mode === SplitTunnelMode.ALLOW_LIST) {
          const idx: number = this.selectedBundles.indexOf(verifiedBundle);
          if (idx >= 0 && this.selectedBundles.length > 1) {
            this.selectedBundles.splice(idx, 1);
            newRecord.addedToAllowListByException = false;
          }
        } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
          if (this.selectedBundles.indexOf(verifiedBundle) < 0) {
            if (this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
              rollback();
              return {
                ok: false,
                errorMessage: `绕过列表已达 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 应用上限。`,
                affectedCount: 0,
                skippedUnverifiedCount: 0,
                requiresConfirmation: false
              };
            }
            this.selectedBundles.push(verifiedBundle);
            newRecord.addedToBypassListByException = true;
          }
        }
      }
    }

    this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    if (!skipPersist) {
      if (!this.persist()) {
        rollback();
        return {
          ok: false,
          errorMessage: '保存应用分流设置失败，已自动恢复原配置。',
          affectedCount: 0,
          skippedUnverifiedCount: 0,
          requiresConfirmation: false
        };
      }
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: verifiedBundle.length === 0 && cand.linkedServiceIds.length === 0 ? 1 : 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  private collectDomainsForServiceIds(serviceIds: Array<string>): Array<string> {
    const out: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < serviceIds.length; i++) {
      const item = SmartRoutingRules.findServiceItemById(this.serviceGroupsDoc, serviceIds[i]);
      if (item === null) {
        continue;
      }
      for (let d = 0; d < item.domains.length; d++) {
        const dom: string = item.domains[d].trim().toLowerCase();
        if (dom.length > 0 && !seen.has(dom)) {
          seen.add(dom);
          out.push(dom);
        }
      }
      for (let s = 0; s < item.domainSuffixes.length; s++) {
        const suf: string = item.domainSuffixes[s].trim().toLowerCase();
        if (suf.length > 0 && !seen.has(suf)) {
          seen.add(suf);
          out.push(suf);
        }
      }
    }
    return out;
  }

  private static domainsOverlap(a: string, b: string): boolean {
    if (a === b) {
      return true;
    }
    return a.endsWith(`.${b}`) || b.endsWith(`.${a}`);
  }

  /**
   * Lists other catalog apps that share at least one serviceId with `stableId`
   * (e.g. YouTube, YouTube Music, Google TV sharing `google_youtube`).
   */
  public getSharedServicePeersForApp(stableId: string): Array<string> {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null || cand.linkedServiceIds.length === 0) {
      return [];
    }
    const targetServices: Set<string> = new Set<string>(cand.linkedServiceIds);
    const all: Array<AppCatalogCandidate> = this.searchEngine.getAllCandidates();
    const peers: Array<string> = [];
    for (let i = 0; i < all.length; i++) {
      const other: AppCatalogCandidate = all[i];
      if (other.stableId === stableId || other.linkedServiceIds.length === 0) {
        continue;
      }
      for (let j = 0; j < other.linkedServiceIds.length; j++) {
        if (targetServices.has(other.linkedServiceIds[j])) {
          if (peers.indexOf(other.name) < 0) {
            peers.push(other.name);
          }
          break;
        }
      }
    }
    return peers;
  }

  private getServiceTitleForDisplay(serviceId: string): string {
    const item = SmartRoutingRules.findServiceItemById(this.serviceGroupsDoc, serviceId);
    return item !== null && item.titleZh.length > 0 ? item.titleZh : serviceId;
  }

  private getEffectiveServiceNodeOverride(serviceId: string): ServiceNodeOverrideRecord | null {
    for (let i = 0; i < this.serviceNodeOverrides.length; i++) {
      if (this.serviceNodeOverrides[i].serviceId === serviceId && this.serviceNodeOverrides[i].profileId.length > 0) {
        return this.serviceNodeOverrides[i];
      }
    }
    return null;
  }

  private upsertServiceNodeOverride(serviceId: string, profileId: string, profileNameHint: string, nowMs: number): void {
    const cleanSid: string = serviceId.trim();
    const cleanPid: string = profileId.trim();
    if (cleanSid.length === 0) {
      return;
    }
    if (cleanPid.length === 0) {
      for (let i = this.serviceNodeOverrides.length - 1; i >= 0; i--) {
        if (this.serviceNodeOverrides[i].serviceId === cleanSid) {
          this.serviceNodeOverrides.splice(i, 1);
        }
      }
      return;
    }
    const cleanName: string = profileNameHint.trim().length > 0 ? profileNameHint.trim() : cleanPid;
    for (let i = 0; i < this.serviceNodeOverrides.length; i++) {
      if (this.serviceNodeOverrides[i].serviceId === cleanSid) {
        this.serviceNodeOverrides[i] = {
          serviceId: cleanSid,
          profileId: cleanPid,
          profileNameHint: cleanName,
          updatedAtMs: nowMs
        };
        return;
      }
    }
    this.serviceNodeOverrides.push({
      serviceId: cleanSid,
      profileId: cleanPid,
      profileNameHint: cleanName,
      updatedAtMs: nowMs
    });
  }

  private pruneUnusedServiceNodeOverrides(candidateServiceIds: Array<string>): void {
    const stillActiveServices: Set<string> = new Set<string>();
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.policy !== 'force_vpn') {
        continue;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      if (cand === null) {
        continue;
      }
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        stillActiveServices.add(cand.linkedServiceIds[j]);
      }
    }
    for (let i = 0; i < candidateServiceIds.length; i++) {
      const sid: string = candidateServiceIds[i];
      if (!stillActiveServices.has(sid)) {
        for (let k = this.serviceNodeOverrides.length - 1; k >= 0; k--) {
          if (this.serviceNodeOverrides[k].serviceId === sid) {
            this.serviceNodeOverrides.splice(k, 1);
          }
        }
      }
    }
  }

  /**
   * Detects manual "走 VPN" website rules (suffix or exact) that outrank the dedicated-node rules of
   * `serviceIds`. Only services that actually carry a dedicated node are analysed; returns null when
   * no dedicated node is bound or no manual proxy rule overlaps.
   */
  private analyzeDedicatedNodeProxyOverride(serviceIds: Array<string>): DedicatedNodeProxyOverride | null {
    if (this.userProxyDomains.length === 0 && this.userProxyExactDomains.length === 0) {
      return null;
    }
    const boundServiceIds: Array<string> = [];
    const nodeNames: Array<string> = [];
    for (let i = 0; i < serviceIds.length; i++) {
      const ov: ServiceNodeOverrideRecord | null = this.getEffectiveServiceNodeOverride(serviceIds[i]);
      if (ov === null) {
        continue;
      }
      boundServiceIds.push(serviceIds[i]);
      const label: string = ov.profileNameHint.trim().length > 0 ? ov.profileNameHint.trim() : ov.profileId;
      if (nodeNames.indexOf(label) < 0) {
        nodeNames.push(label);
      }
    }
    if (boundServiceIds.length === 0) {
      return null;
    }
    const analysis: ServiceDirectOverrideAnalysis = SmartRoutingRules.analyzeServiceDirectOverrides(
      this.serviceGroupsDoc,
      boundServiceIds,
      this.userProxyDomains,
      this.userProxyExactDomains
    );
    if (analysis.overrideSeverity === 'none') {
      return null;
    }
    return {
      analysis: analysis,
      nodeNames: nodeNames
    };
  }

  /**
   * Explain a conflict immediately after a dedicated node is saved. This
   * uses the same service bindings as the two-layer audit, including shared services.
   */
  public describeDedicatedNodeProxyConflictZh(stableId: string): string {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null || cand.linkedServiceIds.length === 0) {
      return '';
    }
    const nodeOverride: DedicatedNodeProxyOverride | null = this.analyzeDedicatedNodeProxyOverride(cand.linkedServiceIds);
    if (nodeOverride === null) {
      return '';
    }
    return `已保存专用节点。你手动设为走 VPN 的网站（${nodeOverride.analysis.conflictingDirectDomains.join('、')}）仍走主节点。如需改走专用节点，请移除这些网站的手动规则。`;
  }

  private syncDerivedExceptionSummaries(): void {
    SplitTunnelStore.syncExceptionSummariesInRecords(
      this.appExceptions,
      this.serviceNodeOverrides,
      this.searchEngine
    );
  }

  private computeConflictSnapshotHash(): string {
    const parts: Array<string> = [];
    const exCopy: Array<AppExceptionRecord> = this.appExceptions.slice();
    exCopy.sort((a: AppExceptionRecord, b: AppExceptionRecord) => (a.stableId < b.stableId ? -1 : (a.stableId > b.stableId ? 1 : 0)));
    for (let i = 0; i < exCopy.length; i++) {
      parts.push(`ex:${exCopy[i].stableId}=${exCopy[i].policy}`);
    }
    const ovCopy: Array<ServiceNodeOverrideRecord> = this.serviceNodeOverrides.slice();
    ovCopy.sort((a: ServiceNodeOverrideRecord, b: ServiceNodeOverrideRecord) => (a.serviceId < b.serviceId ? -1 : (a.serviceId > b.serviceId ? 1 : 0)));
    for (let i = 0; i < ovCopy.length; i++) {
      parts.push(`ov:${ovCopy[i].serviceId}=${ovCopy[i].profileId}`);
    }
    return parts.join('|');
  }

  public getServiceNodeOverrides(): Array<ServiceNodeOverrideRecord> {
    return this.cloneServiceNodeOverrides(this.serviceNodeOverrides);
  }

  /**
   * Checks real serviceId AND resolved domain overlap at SERVICE GRANULARITY BEFORE changing an app's dedicated node.
   *
   * Service-level exit split guarantee (P0 #3):
   * - Changing YouTube (`['google_youtube']`) from A -> B affects ONLY `google_youtube`.
   * - If Google TV binds `['google_play', 'google_youtube']` and Play Store binds `['google_play']` both on A:
   *   - Google TV is flagged for its overlapping `google_youtube` service while explicitly noting its sibling
   *     `google_play` service stays on A!
   *   - Play Store (`google_play` only) is NOT touched and stays on Node A!
   */
  public previewAppTargetNodeAssignment(
    stableId: string,
    rawProfileId: string,
    rawProfileNameHint: string = ''
  ): AppTargetNodeConflictPreview {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    const cleanProfileId: string = rawProfileId.trim();
    const cleanProfileName: string = cleanProfileId.length > 0
      ? (rawProfileNameHint.trim().length > 0 ? rawProfileNameHint.trim() : cleanProfileId)
      : '跟随当前主节点';
    const snapHash: string = this.computeConflictSnapshotHash();

    if (cand === null || cand.linkedServiceIds.length === 0) {
      return {
        stableId: stableId,
        appName: cand !== null ? cand.name : stableId,
        targetProfileId: cleanProfileId,
        targetProfileName: cleanProfileName,
        hasConflict: false,
        overlappingApps: [],
        coSharingCatalogApps: [],
        sharedServiceIds: [],
        sharedDomainsSample: [],
        summaryZh: '',
        cannotSeparateNoticeZh: '',
        conflictSnapshotHash: snapHash
      };
    }

    const candServiceSet: Set<string> = new Set<string>(cand.linkedServiceIds);
    const candDomains: Array<string> = this.collectDomainsForServiceIds(cand.linkedServiceIds);
    const coSharingCatalogApps: Array<string> = this.getSharedServicePeersForApp(stableId);
    const overlappingApps: Array<SharedServiceNodeConflictItem> = [];
    const allSharedServiceIds: Array<string> = [];
    const allSharedDomains: Array<string> = [];

    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.stableId === stableId) {
        continue;
      }
      const otherCand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      if (otherCand === null || otherCand.linkedServiceIds.length === 0) {
        continue;
      }

      const sharedSids: Array<string> = [];
      const unaffectedSids: Array<string> = [];
      for (let j = 0; j < otherCand.linkedServiceIds.length; j++) {
        const sid: string = otherCand.linkedServiceIds[j];
        if (candServiceSet.has(sid)) {
          sharedSids.push(sid);
          if (allSharedServiceIds.indexOf(sid) < 0) {
            allSharedServiceIds.push(sid);
          }
        } else {
          unaffectedSids.push(sid);
        }
      }

      const otherDomains: Array<string> = this.collectDomainsForServiceIds(otherCand.linkedServiceIds);
      const sharedDoms: Array<string> = [];
      for (let a = 0; a < candDomains.length; a++) {
        for (let b = 0; b < otherDomains.length; b++) {
          if (SplitTunnelStore.domainsOverlap(candDomains[a], otherDomains[b])) {
            const sample: string = candDomains[a];
            if (sharedDoms.indexOf(sample) < 0) {
              sharedDoms.push(sample);
            }
            if (allSharedDomains.indexOf(sample) < 0) {
              allSharedDomains.push(sample);
            }
            break;
          }
        }
      }

      if (sharedSids.length === 0 && sharedDoms.length === 0) {
        continue;
      }

      // Compare strictly at the overlapping service level!
      let sharedDiffers: boolean = ex.policy === 'force_direct';
      let sharedCurrentPid: string = '';
      const sharedCurrentLabels: Array<string> = [];
      if (ex.policy === 'force_vpn') {
        const checkSids: Array<string> = sharedSids.length > 0 ? sharedSids : otherCand.linkedServiceIds;
        for (let s = 0; s < checkSids.length; s++) {
          const ov: ServiceNodeOverrideRecord | null = this.getEffectiveServiceNodeOverride(checkSids[s]);
          const curPid: string = ov !== null ? ov.profileId : '';
          const curName: string = ov !== null ? ov.profileNameHint : '跟随当前主节点';
          if (curPid !== cleanProfileId) {
            sharedDiffers = true;
            if (sharedCurrentPid.length === 0) {
              sharedCurrentPid = curPid;
            }
          }
          const lbl: string = checkSids.length > 1
            ? `${this.getServiceTitleForDisplay(checkSids[s])}：${curName}`
            : curName;
          if (sharedCurrentLabels.indexOf(lbl) < 0) {
            sharedCurrentLabels.push(lbl);
          }
        }
      } else {
        sharedCurrentLabels.push('不用 VPN（直连）');
      }

      if (sharedDiffers) {
        let partialNote: string = '';
        if (unaffectedSids.length > 0 && ex.policy === 'force_vpn') {
          const keptParts: Array<string> = [];
          for (let u = 0; u < unaffectedSids.length; u++) {
            const ov: ServiceNodeOverrideRecord | null = this.getEffectiveServiceNodeOverride(unaffectedSids[u]);
            const keptNode: string = ov !== null ? ov.profileNameHint : '跟随当前主节点';
            keptParts.push(`${this.getServiceTitleForDisplay(unaffectedSids[u])}保持「${keptNode}」`);
          }
          const changedTitles: Array<string> = [];
          for (let s = 0; s < sharedSids.length; s++) {
            changedTitles.push(this.getServiceTitleForDisplay(sharedSids[s]));
          }
          partialNote = `仅影响共用部分（${changedTitles.join('、')}），${otherCand.name} 的其余服务（${keptParts.join('、')}）保持不变。`;
        }
        overlappingApps.push({
          stableId: otherCand.stableId,
          appName: otherCand.name,
          sharedServiceIds: sharedSids,
          unaffectedServiceIds: unaffectedSids,
          sharedDomainsSample: sharedDoms.slice(0, 4),
          currentPolicy: ex.policy,
          currentProfileId: sharedCurrentPid,
          currentProfileName: sharedCurrentLabels.join('；'),
          partialImpactNoteZh: partialNote
        });
      }
    }

    const sampleDomains: Array<string> = (allSharedDomains.length > 0 ? allSharedDomains : candDomains).slice(0, 4);
    const cannotSeparateNoticeZh: string = coSharingCatalogApps.length > 0
      ? `「${cand.name}」与 ${coSharingCatalogApps.join('、')} 共用部分网站域名（如 ${sampleDomains.join('、')}），共用服务会按服务粒度同步走同一节点，未共用的其他服务保持原出口不变。`
      : '';

    let summaryZh: string = '';
    if (overlappingApps.length > 0) {
      const affectedDesc: Array<string> = [];
      for (let i = 0; i < overlappingApps.length; i++) {
        const item: SharedServiceNodeConflictItem = overlappingApps[i];
        const partialSuffix: string = item.partialImpactNoteZh !== undefined && item.partialImpactNoteZh.length > 0
          ? `（${item.partialImpactNoteZh}）`
          : `（当前：${item.currentProfileName}）`;
        affectedDesc.push(`${item.appName}${partialSuffix}`);
      }
      summaryZh = `将「${cand.name}」改为「${cleanProfileName}」会影响共用相同网站服务的应用：${affectedDesc.join('；')}。未共用的其他服务不会改出口，请确认是否继续。`;
    }

    return {
      stableId: stableId,
      appName: cand.name,
      targetProfileId: cleanProfileId,
      targetProfileName: cleanProfileName,
      hasConflict: overlappingApps.length > 0,
      overlappingApps: overlappingApps,
      coSharingCatalogApps: coSharingCatalogApps,
      sharedServiceIds: allSharedServiceIds,
      sharedDomainsSample: sampleDomains,
      summaryZh: summaryZh,
      cannotSeparateNoticeZh: cannotSeparateNoticeZh,
      conflictSnapshotHash: snapHash
    };
  }

  /**
   * Assigns a dedicated exit node (profileId) to an individual app's website services
   * (e.g. LinkedIn -> US node, Google Photos -> Singapore node), or clears back to
   * "跟随当前主节点" when profileId is empty.
   *
   * Service-level exit split & atomic rollback (P0 #3):
   * - Updates ONLY `cand.linkedServiceIds` in `serviceNodeOverrides` so multi-service peers
   *   (e.g. Google TV binding `google_play` + `google_youtube`) split cleanly without ever
   *   clobbering unrelated sibling services (`google_play` / Play Store stays untouched on Node A!).
   * - Re-verifies live conflict state right before confirming (`expectedConflictHash`); refuses
   *   stale confirmations without mutating state.
   * - Rolls back 100% of exceptions, overrides, and confirmation baselines on persist failure.
   */
  public setAppTargetNode(
    stableId: string,
    rawProfileId: string,
    rawProfileNameHint: string = '',
    selfBundleName: string = '',
    confirmSharedOverwrite: boolean = false,
    expectedConflictHash: string = ''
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
    if (cand.linkedServiceIds.length === 0) {
      return {
        ok: false,
        errorMessage: `当前暂时无法为“${cand.name}”单独指定专用节点，仅支持已内置网站分流规则的应用（如领英、Google 相册、Facebook、X 等）。`,
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }

    const cleanProfileId: string = rawProfileId.trim();
    const cleanNameHint: string = rawProfileNameHint.trim().replace(/[\r\n\t]+/g, ' ').substring(0, 48);
    const trimmedSelf: string = selfBundleName.trim();

    const conflictPreview: AppTargetNodeConflictPreview = this.previewAppTargetNodeAssignment(
      stableId,
      cleanProfileId,
      cleanNameHint
    );
    if (
      confirmSharedOverwrite &&
      expectedConflictHash.trim().length > 0 &&
      conflictPreview.conflictSnapshotHash !== expectedConflictHash.trim()
    ) {
      return {
        ok: false,
        errorMessage: '应用专用节点在确认前已发生变化，请重新核对最新影响后再确认。',
        affectedCount: conflictPreview.overlappingApps.length,
        skippedUnverifiedCount: 0,
        requiresConfirmation: true
      };
    }
    if (conflictPreview.hasConflict && !confirmSharedOverwrite) {
      return {
        ok: false,
        errorMessage: conflictPreview.summaryZh,
        affectedCount: conflictPreview.overlappingApps.length,
        skippedUnverifiedCount: 0,
        requiresConfirmation: true
      };
    }

    // Full rollback snapshot in case persist() fails
    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const prevPreManual: SplitEditableSnapshot | null = this.preManualPresetSnapshot;
    const rollbackAll = (): void => {
      this.applyEditableSnapshotInMemory(prevSnap);
      this.preManualPresetSnapshot = prevPreManual;
    };

    let existingIdx: number = -1;
    for (let i = 0; i < this.appExceptions.length; i++) {
      if (this.appExceptions[i].stableId === stableId) {
        existingIdx = i;
        break;
      }
    }

    const nowMs: number = Date.now();

    if (cleanProfileId.length === 0) {
      // Clear ONLY this app's linked services back to primary default node — sibling services stay untouched!
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        this.upsertServiceNodeOverride(cand.linkedServiceIds[j], '', '', nowMs);
      }
      if (existingIdx >= 0) {
        this.appExceptions[existingIdx].updatedAtMs = nowMs;
      }
      this.syncDerivedExceptionSummaries();
      this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
      if (!this.persist()) {
        rollbackAll();
        return {
          ok: false,
          errorMessage: '保存恢复默认节点设置失败，已恢复原配置。',
          affectedCount: 0,
          skippedUnverifiedCount: 0,
          requiresConfirmation: false
        };
      }
      const chk: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
      return {
        ok: true,
        errorMessage: '',
        affectedCount: cand.linkedServiceIds.length,
        skippedUnverifiedCount: 0,
        requiresConfirmation: chk.requiresScopeConfirmation
      };
    }

    // Ensure the app has an active `force_vpn` rule in memory first WITHOUT intermediate disk write!
    if (existingIdx < 0 || this.appExceptions[existingIdx].policy !== 'force_vpn') {
      const baseRes: SplitMutationResult = this.setAppExceptionInternal(stableId, 'force_vpn', trimmedSelf, true);
      if (!baseRes.ok) {
        rollbackAll();
        return baseRes;
      }
    }

    // Update ONLY `cand.linkedServiceIds` in serviceNodeOverrides!
    // Never overwrite sibling services of multi-service co-sharing peers (e.g. Google TV's google_play stays on Node A!).
    const effectiveName: string = cleanNameHint.length > 0 ? cleanNameHint : cleanProfileId;
    for (let j = 0; j < cand.linkedServiceIds.length; j++) {
      this.upsertServiceNodeOverride(cand.linkedServiceIds[j], cleanProfileId, effectiveName, nowMs);
    }

    // If a co-sharing peer was previously `force_direct` strictly on these shared services, switch its policy on confirmation
    const directConflictIds: Set<string> = new Set<string>();
    for (let i = 0; i < conflictPreview.overlappingApps.length; i++) {
      if (conflictPreview.overlappingApps[i].currentPolicy === 'force_direct') {
        directConflictIds.add(conflictPreview.overlappingApps[i].stableId);
      }
    }
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.stableId === stableId) {
        ex.updatedAtMs = nowMs;
      } else if (directConflictIds.has(ex.stableId)) {
        ex.policy = 'force_vpn';
        ex.updatedAtMs = nowMs;
      }
    }

    this.syncDerivedExceptionSummaries();
    this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    if (!this.persist()) {
      rollbackAll();
      return {
        ok: false,
        errorMessage: '保存专用节点设置失败，已自动恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: cand.linkedServiceIds.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * Returns the AUTHORITATIVE effective dedicated node ID for `stableId` matching actual compiled
   * sing-box service bindings:
   * - Single-node apps or uniform multi-service apps return that exact profileId.
   * - Multi-service apps whose services are split across DIFFERENT nodes (e.g. Google TV with
   *   google_play -> A and google_youtube -> B) return '' here (use getAppServiceNodeBindings /
   *   getAppTargetProfileName to inspect each service's exact exit).
   */
  public getAppTargetProfileId(stableId: string): string {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand !== null && cand.linkedServiceIds.length > 0) {
      const bindings: Array<AppServiceNodeBinding> = this.getServiceNodeBindings();
      const pids: Array<string> = [];
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        const sid: string = cand.linkedServiceIds[j];
        let matchedPid: string = '';
        for (let b = 0; b < bindings.length; b++) {
          if (bindings[b].serviceId === sid && bindings[b].profileId.length > 0) {
            matchedPid = bindings[b].profileId;
            break;
          }
        }
        if (pids.indexOf(matchedPid) < 0) {
          pids.push(matchedPid);
        }
      }
      if (pids.length === 1) {
        return pids[0];
      }
      return '';
    }
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.stableId === stableId && ex.policy === 'force_vpn' && typeof ex.targetProfileId === 'string') {
        return ex.targetProfileId.trim();
      }
    }
    return '';
  }

  public getAppTargetProfileName(stableId: string): string {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand !== null && cand.linkedServiceIds.length > 0) {
      const bindings: Array<AppServiceNodeBinding> = this.getServiceNodeBindings();
      const distinctPids: Array<string> = [];
      const perServiceParts: Array<string> = [];
      let singleName: string = '';
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        const sid: string = cand.linkedServiceIds[j];
        let matchedPid: string = '';
        let matchedName: string = '跟随当前主节点';
        for (let b = 0; b < bindings.length; b++) {
          if (bindings[b].serviceId === sid && bindings[b].profileId.length > 0) {
            matchedPid = bindings[b].profileId;
            matchedName = bindings[b].profileName.length > 0 ? bindings[b].profileName : bindings[b].profileId;
            break;
          }
        }
        if (distinctPids.indexOf(matchedPid) < 0) {
          distinctPids.push(matchedPid);
        }
        if (matchedPid.length > 0 && singleName.length === 0) {
          singleName = matchedName;
        }
        perServiceParts.push(`${this.getServiceTitleForDisplay(sid)}：${matchedName}`);
      }
      if (distinctPids.length === 1) {
        return distinctPids[0].length > 0 ? singleName : '';
      }
      // Split across multiple exits (e.g. Google TV: Google Play -> A, YouTube -> B)
      return `分服务出口（${perServiceParts.join('；')}）`;
    }
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (
        ex.stableId === stableId &&
        ex.policy === 'force_vpn' &&
        typeof ex.targetProfileId === 'string' &&
        ex.targetProfileId.trim().length > 0
      ) {
        return typeof ex.targetProfileNameHint === 'string' && ex.targetProfileNameHint.trim().length > 0
          ? ex.targetProfileNameHint.trim()
          : ex.targetProfileId.trim();
      }
    }
    return '';
  }

  /**
   * Builds deterministic per-service node routing bindings directly from authoritative `serviceNodeOverrides`
   * scoped strictly to services referenced by active `force_vpn` app exceptions.
   */
  public getServiceNodeBindings(): Array<AppServiceNodeBinding> {
    return SplitTunnelStore.buildServiceNodeBindingsFromRecords(
      this.appExceptions,
      this.serviceNodeOverrides,
      this.searchEngine
    );
  }

  public getRawServiceNodeBindingKeys(): Array<string> {
    const bindings: Array<AppServiceNodeBinding> = this.getServiceNodeBindings();
    const keys: Array<string> = [];
    for (let i = 0; i < bindings.length; i++) {
      keys.push(`${bindings[i].serviceId}=${bindings[i].profileId}`);
    }
    return SplitScopeFingerprint.normalizeSortedUnique(keys, false);
  }

  public getAppsReferencingProfiles(profileIds: Array<string>): Array<string> {
    const targetSet: Set<string> = new Set<string>();
    for (let i = 0; i < profileIds.length; i++) {
      const pid: string = profileIds[i].trim();
      if (pid.length > 0) {
        targetSet.add(pid);
      }
    }
    if (targetSet.size === 0) {
      return [];
    }
    const matchingServiceIds: Set<string> = new Set<string>();
    for (let i = 0; i < this.serviceNodeOverrides.length; i++) {
      if (targetSet.has(this.serviceNodeOverrides[i].profileId)) {
        matchingServiceIds.add(this.serviceNodeOverrides[i].serviceId);
      }
    }
    const appNames: Array<string> = [];
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.policy !== 'force_vpn') {
        continue;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      const name: string = cand !== null ? cand.name : ex.stableId;
      const pid: string = typeof ex.targetProfileId === 'string' ? ex.targetProfileId.trim() : '';
      let referencesTarget: boolean = pid.length > 0 && targetSet.has(pid);
      if (!referencesTarget && cand !== null) {
        for (let j = 0; j < cand.linkedServiceIds.length; j++) {
          if (matchingServiceIds.has(cand.linkedServiceIds[j])) {
            referencesTarget = true;
            break;
          }
        }
      }
      if (referencesTarget && appNames.indexOf(name) < 0) {
        appNames.push(name);
      }
    }
    return appNames;
  }

  public hasAnyProfileReferences(profileIds: Array<string>): boolean {
    const targetSet: Set<string> = new Set<string>();
    for (let i = 0; i < profileIds.length; i++) {
      const pid: string = profileIds[i].trim();
      if (pid.length > 0) {
        targetSet.add(pid);
      }
    }
    if (targetSet.size === 0) {
      return false;
    }
    for (let i = 0; i < this.serviceNodeOverrides.length; i++) {
      if (targetSet.has(this.serviceNodeOverrides[i].profileId)) {
        return true;
      }
    }
    for (let i = 0; i < this.confirmedServiceNodeOverridesSnapshot.length; i++) {
      if (targetSet.has(this.confirmedServiceNodeOverridesSnapshot[i].profileId)) {
        return true;
      }
    }
    for (let i = 0; i < this.appExceptions.length; i++) {
      const targetId: string | undefined = this.appExceptions[i].targetProfileId;
      const pid: string = typeof targetId === 'string' ? targetId.trim() : '';
      if (pid.length > 0 && targetSet.has(pid)) {
        return true;
      }
    }
    for (let i = 0; i < this.confirmedAppExceptionsSnapshot.length; i++) {
      const targetId: string | undefined = this.confirmedAppExceptionsSnapshot[i].targetProfileId;
      const pid: string = typeof targetId === 'string' ? targetId.trim() : '';
      if (pid.length > 0 && targetSet.has(pid)) {
        return true;
      }
    }
    if (this.preManualPresetSnapshot !== null) {
      const snap: SplitEditableSnapshot = this.preManualPresetSnapshot;
      if (Array.isArray(snap.serviceNodeOverrides)) {
        for (let i = 0; i < snap.serviceNodeOverrides.length; i++) {
          if (targetSet.has(snap.serviceNodeOverrides[i].profileId)) {
            return true;
          }
        }
      }
      if (Array.isArray(snap.confirmedServiceNodeOverridesSnapshot)) {
        for (let i = 0; i < snap.confirmedServiceNodeOverridesSnapshot.length; i++) {
          if (targetSet.has(snap.confirmedServiceNodeOverridesSnapshot[i].profileId)) {
            return true;
          }
        }
      }
      if (Array.isArray(snap.appExceptions)) {
        for (let i = 0; i < snap.appExceptions.length; i++) {
          const targetId: string | undefined = snap.appExceptions[i].targetProfileId;
          const pid: string = typeof targetId === 'string' ? targetId.trim() : '';
          if (pid.length > 0 && targetSet.has(pid)) {
            return true;
          }
        }
      }
      if (Array.isArray(snap.confirmedAppExceptionsSnapshot)) {
        for (let i = 0; i < snap.confirmedAppExceptionsSnapshot.length; i++) {
          const targetId: string | undefined = snap.confirmedAppExceptionsSnapshot[i].targetProfileId;
          const pid: string = typeof targetId === 'string' ? targetId.trim() : '';
          if (pid.length > 0 && targetSet.has(pid)) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /**
   * Atomically cleans ALL references to deleted profileId(s) across:
   * - authoritative `serviceNodeOverrides` (preserving unrelated services, e.g. Google Play on Node A!)
   * - `appExceptions` (reverting only removed bindings to follow primary node, NEVER switching to direct!)
   * - `confirmedServiceNodeOverridesSnapshot` & `confirmedAppExceptionsSnapshot` (preventing restart/revert resurrection!)
   * - `preManualPresetSnapshot` (preventing 1-click undo resurrection!)
   * Persists ONCE and rolls back completely if storage write fails.
   */
  public clearDeletedProfileAssignmentsDetailed(
    deletedProfileIds: Array<string>,
    selfBundleName: string = ''
  ): DeletedProfileCleanupResult {
    const targetSet: Set<string> = new Set<string>();
    for (let i = 0; i < deletedProfileIds.length; i++) {
      const pid: string = deletedProfileIds[i].trim();
      if (pid.length > 0) {
        targetSet.add(pid);
      }
    }
    if (targetSet.size === 0) {
      return {
        ok: true,
        affectedApps: [],
        clearedServiceIds: [],
        persisted: false,
        errorMessage: ''
      };
    }

    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const prevPreManual: SplitEditableSnapshot | null = this.preManualPresetSnapshot !== null
      ? this.sanitizeEditableSnapshot(this.preManualPresetSnapshot)
      : null;

    const affectedApps: Array<string> = this.getAppsReferencingProfiles(deletedProfileIds);
    const clearedServiceIds: Array<string> = [];
    const nowMs: number = Date.now();
    let mutated: boolean = false;

    const nextOverrides: Array<ServiceNodeOverrideRecord> = [];
    for (let i = 0; i < this.serviceNodeOverrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = this.serviceNodeOverrides[i];
      if (targetSet.has(ov.profileId.trim())) {
        if (clearedServiceIds.indexOf(ov.serviceId) < 0) {
          clearedServiceIds.push(ov.serviceId);
        }
        mutated = true;
      } else {
        nextOverrides.push(ov);
      }
    }
    this.serviceNodeOverrides = nextOverrides;

    const nextConfirmedOverrides: Array<ServiceNodeOverrideRecord> = [];
    for (let i = 0; i < this.confirmedServiceNodeOverridesSnapshot.length; i++) {
      const ov: ServiceNodeOverrideRecord = this.confirmedServiceNodeOverridesSnapshot[i];
      if (targetSet.has(ov.profileId.trim())) {
        mutated = true;
      } else {
        nextConfirmedOverrides.push(ov);
      }
    }
    this.confirmedServiceNodeOverridesSnapshot = nextConfirmedOverrides;

    const clearedServiceSet: Set<string> = new Set<string>(clearedServiceIds);
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      const pid: string = typeof ex.targetProfileId === 'string' ? ex.targetProfileId.trim() : '';
      let touched: boolean = false;
      if (pid.length > 0 && targetSet.has(pid)) {
        ex.targetProfileId = '';
        ex.targetProfileNameHint = '';
        touched = true;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      if (!touched && cand !== null) {
        for (let j = 0; j < cand.linkedServiceIds.length; j++) {
          if (clearedServiceSet.has(cand.linkedServiceIds[j])) {
            touched = true;
            break;
          }
        }
      }
      if (touched) {
        ex.updatedAtMs = nowMs;
        mutated = true;
        const name: string = cand !== null ? cand.name : ex.stableId;
        if (affectedApps.indexOf(name) < 0) {
          affectedApps.push(name);
        }
      }
    }

    for (let i = 0; i < this.confirmedAppExceptionsSnapshot.length; i++) {
      const ex: AppExceptionRecord = this.confirmedAppExceptionsSnapshot[i];
      const pid: string = typeof ex.targetProfileId === 'string' ? ex.targetProfileId.trim() : '';
      if (pid.length > 0 && targetSet.has(pid)) {
        ex.targetProfileId = '';
        ex.targetProfileNameHint = '';
        ex.updatedAtMs = nowMs;
        mutated = true;
      }
    }

    if (SplitTunnelStore.scrubDeletedProfilesInSnapshot(this.preManualPresetSnapshot, deletedProfileIds, this.searchEngine)) {
      mutated = true;
    }

    if (!mutated) {
      return {
        ok: true,
        affectedApps: affectedApps,
        clearedServiceIds: clearedServiceIds,
        persisted: false,
        errorMessage: ''
      };
    }

    this.syncDerivedExceptionSummaries();
    SplitTunnelStore.syncExceptionSummariesInRecords(
      this.confirmedAppExceptionsSnapshot,
      this.confirmedServiceNodeOverridesSnapshot,
      this.searchEngine
    );
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName.trim());
    if (!this.persist()) {
      this.applyEditableSnapshotInMemory(prevSnap);
      this.preManualPresetSnapshot = prevPreManual;
      return {
        ok: false,
        affectedApps: [],
        clearedServiceIds: [],
        persisted: false,
        errorMessage: '保存已删除节点的分流解绑结果失败，请检查分流页专用节点设置。'
      };
    }
    return {
      ok: true,
      affectedApps: affectedApps,
      clearedServiceIds: clearedServiceIds,
      persisted: true,
      errorMessage: ''
    };
  }

  /**
   * Cleans up per-app and per-service node assignments whose referenced profileId(s) were deleted,
   * reverting ONLY those bindings cleanly to "跟随当前主节点" without losing their VPN rule or
   * altering unrelated service bindings.
   */
  public clearDeletedProfileAssignments(
    deletedProfileIds: Array<string>,
    selfBundleName: string = ''
  ): Array<string> {
    const res: DeletedProfileCleanupResult = this.clearDeletedProfileAssignmentsDetailed(
      deletedProfileIds,
      selfBundleName
    );
    return res.ok ? res.affectedApps : [];
  }

  public removeAppException(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    return this.setAppException(stableId, 'auto', selfBundleName);
  }

  private capturePreSafePlanIfUnset(reasonAppStableId: string, reasonAppName: string): void {
    if (this.preSafePlanScopeSnapshot !== null) {
      return;
    }
    this.preSafePlanScopeSnapshot = {
      mode: this.mode,
      selectedBundles: this.selectedBundles.slice(),
      routingPolicy: this.routingPolicy,
      reasonAppStableId: reasonAppStableId,
      reasonAppName: reasonAppName,
      savedAtMs: Date.now()
    };
  }

  public getPreSafePlanScopeSnapshot(): PreSafePlanScopeSnapshot | null {
    if (this.preSafePlanScopeSnapshot === null) {
      return null;
    }
    return {
      mode: this.preSafePlanScopeSnapshot.mode,
      selectedBundles: this.preSafePlanScopeSnapshot.selectedBundles.slice(),
      routingPolicy: this.preSafePlanScopeSnapshot.routingPolicy,
      reasonAppStableId: this.preSafePlanScopeSnapshot.reasonAppStableId,
      reasonAppName: this.preSafePlanScopeSnapshot.reasonAppName,
      savedAtMs: this.preSafePlanScopeSnapshot.savedAtMs
    };
  }

  /**
   * Explicitly restores the overall scope/policy captured BEFORE entering a conflict safe plan
   * (e.g. reverting from "只选 QQ + 全部代理" back to the user's prior "只管华为浏览器 + 自动选择").
   * NEVER invoked silently when removing a single-app rule; triggers scope confirmation whenever
   * restoring widens scope relative to the currently confirmed baseline.
   */
  public restorePreSafePlanScope(
    clearAppExceptionStableId: string = '',
    selfBundleName: string = ''
  ): SplitMutationResult {
    if (this.preSafePlanScopeSnapshot === null) {
      return {
        ok: false,
        errorMessage: '没有可恢复的此前上网方式记录。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const target: PreSafePlanScopeSnapshot = this.preSafePlanScopeSnapshot;
    const trimmedSelf: string = selfBundleName.trim();

    if (clearAppExceptionStableId.length > 0) {
      for (let i = this.appExceptions.length - 1; i >= 0; i--) {
        if (this.appExceptions[i].stableId === clearAppExceptionStableId) {
          this.appExceptions.splice(i, 1);
        }
      }
    }

    this.mode = target.mode;
    this.selectedBundles = target.selectedBundles.slice();
    this.routingPolicy = target.routingPolicy;
    this.preSafePlanScopeSnapshot = null;
    this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * User-confirmed feasible mode for domestic force_vpn apps (e.g., QQ -> VPN while WeChat stays Direct):
   * Switches to ALLOW_LIST containing ONLY verified force_vpn bundles + routingPolicy = 'global_proxy',
   * so force_vpn apps genuinely route through VPN even for CN IPs/domains, while WeChat and all other
   * unselected apps bypass VPN cleanly at HarmonyOS OS Layer 1!
   * Records preSafePlanScopeSnapshot so the user can explicitly preview & restore their previous mode later.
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
    let reasonId: string = '';
    let reasonName: string = '指定应用';
    for (let i = 0; i < audit.items.length; i++) {
      if (audit.items[i].effectiveStatus === 'blocked_cn_overlap_conflict') {
        reasonId = audit.items[i].stableId;
        reasonName = audit.items[i].name;
        break;
      }
    }
    this.capturePreSafePlanIfUnset(reasonId, reasonName);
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
    let reasonId: string = '';
    let reasonName: string = '指定应用';
    for (let i = 0; i < audit.items.length; i++) {
      if (audit.items[i].effectiveStatus === 'blocked_layer1_all_apps_direct_conflict') {
        reasonId = audit.items[i].stableId;
        reasonName = audit.items[i].name;
        break;
      }
    }
    this.capturePreSafePlanIfUnset(reasonId, reasonName);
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
   * Captures the user's prior mode BEFORE mutating selectedBundles, records the app as force_vpn,
   * switches strictly to ALLOW_LIST containing ONLY verified force_vpn apps + global_proxy
   * (NEVER silently expanding to all apps), and requires explicit confirmation.
   */
  public applySafeForceVpnPlanForCandidate(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(stableId);
    const trimmedSelf: string = selfBundleName.trim();
    if (cand === null || verifiedBundle.length === 0) {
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
    // Capture prior scope BEFORE setAppException adds QQ to selectedBundles!
    this.capturePreSafePlanIfUnset(stableId, cand.name);
    const setRes: SplitMutationResult = this.setAppException(stableId, 'force_vpn', trimmedSelf);
    if (!setRes.ok) {
      return setRes;
    }
    return this.applyFeasibleAllowListForForceVpnApps(trimmedSelf);
  }

  /**
   * Safe conflict resolution when user wants a verified app (e.g. 微信) to bypass VPN while in ALL_APPS:
   * Captures prior scope, records force_direct, and switches cleanly from ALL_APPS to BYPASS_LIST excluding verified direct apps.
   */
  public applySafeForceDirectPlanForCandidate(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(stableId);
    if (cand === null || verifiedBundle.length === 0) {
      return {
        ok: false,
        errorMessage: '暂时无法识别这个应用，设置还没生效。',
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    this.capturePreSafePlanIfUnset(stableId, cand.name);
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
   * Adds a verified native HarmonyOS app (e.g. QQ, 微信, 哔哩哔哩, 淘宝) into the existing ALLOW_LIST
   * so it follows smart routing (CN direct + overseas VPN) WHILE PRESERVING existing selections
   * such as Huawei Browser!
   * - Captures preSafePlanScopeSnapshot BEFORE mutating so canceling restores the exact prior scope.
   * - Never silently confirms: expanding ALLOW_LIST always requires bound user confirmation.
   * - Respects API 26 256-app cap and excludes LinkFlow self bundle.
   */
  public addNativeAppToSmartScope(stableId: string, selfBundleName: string = ''): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    const verifiedBundle: string = this.resolveVerifiedBundleForCandidate(stableId);
    const trimmedSelf: string = selfBundleName.trim();
    if (cand === null || verifiedBundle.length === 0) {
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
    if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.indexOf(verifiedBundle) >= 0) {
      const alreadyCheck: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
      return {
        ok: true,
        errorMessage: '',
        affectedCount: this.selectedBundles.length,
        skippedUnverifiedCount: 0,
        requiresConfirmation: alreadyCheck.requiresScopeConfirmation
      };
    }
    if (this.mode === SplitTunnelMode.ALLOW_LIST && this.selectedBundles.length >= API26_MAX_SPLIT_APPS) {
      return {
        ok: false,
        errorMessage: `当前系统单次最多选择 ${API26_MAX_SPLIT_APPS} 个应用，请先移除其他项后再添加。`,
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }

    this.capturePreSafePlanIfUnset(stableId, cand.name);
    if (this.mode === SplitTunnelMode.BYPASS_LIST) {
      const exIdx: number = this.selectedBundles.indexOf(verifiedBundle);
      if (exIdx >= 0) {
        this.selectedBundles.splice(exIdx, 1);
      }
    } else if (this.mode === SplitTunnelMode.ALLOW_LIST) {
      if (this.selectedBundles.indexOf(verifiedBundle) < 0) {
        this.selectedBundles.push(verifiedBundle);
      }
    }
    if (this.routingPolicy !== 'overseas_proxy') {
      this.routingPolicy = 'overseas_proxy';
    }
    this.reconcileConfirmedBaselineAfterShrink(trimmedSelf);
    this.persist();
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(trimmedSelf);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: this.selectedBundles.length,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * User-confirmed optional upgrade from conservative browser-only ALLOW_LIST to ALL_APPS + smart CN-direct
   * so service domain rules apply across all traffic inside the managed scope.
   * Always records preSafePlanScopeSnapshot and requires explicit confirmation (NEVER silent!).
   */
  public applyExpandToAllAppsForServiceCandidate(
    stableId: string,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null || cand.linkedServiceIds.length === 0) {
      return {
        ok: false,
        errorMessage: '未找到对应的服务规则。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    this.capturePreSafePlanIfUnset(stableId, cand.name);
    this.mode = SplitTunnelMode.ALL_APPS;
    this.routingPolicy = 'overseas_proxy';
    return this.setAppException(stableId, 'force_vpn', selfBundleName);
  }

  public static isSimpleSmartScope(mode: SplitTunnelMode, policy: RoutingFallbackPolicy, trusted: Array<string>): boolean {
    return mode === SplitTunnelMode.ALLOW_LIST && policy === 'overseas_proxy' &&
      trusted.length === SIMPLE_SMART_BUNDLES.length &&
      SIMPLE_SMART_BUNDLES.every((name: string): boolean => trusted.indexOf(name) >= 0);
  }

  private hasConfirmedSmartScope(): boolean {
    return this.confirmedScopeSnapshot !== null && SplitTunnelStore.isSimpleSmartScope(this.confirmedScopeSnapshot.mode,
      this.confirmedScopeSnapshot.routingPolicy, this.confirmedScopeSnapshot.trustedApplications);
  }

  // Same preset validation as the advanced checkboxes. No discovery, inferred app or extra host.
  private selectSimpleSmartPresets(selfBundleName: string): boolean {
    this.manualPresetSelections = [];
    for (let i = 0; i < SIMPLE_SMART_BUNDLES.length; i++) {
      const name: string = SIMPLE_SMART_BUNDLES[i];
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateByPresetBundleName(name);
      if (cand === null || AppSearchEngine.resolveSelectablePresetBundle(cand) !== name ||
        !AppSearchEngine.isKnownCatalogBundleName(name) || name === selfBundleName.trim()) {
        return false;
      }
      this.upsertManualPresetSelectionRecord(cand, name);
    }
    this.mode = SplitTunnelMode.ALLOW_LIST;
    this.selectedBundles = SIMPLE_SMART_BUNDLES.slice();
    this.routingPolicy = 'overseas_proxy';
    return true;
  }

  private simpleSmartScopeKey(mode: SplitTunnelMode, bundles: Array<string>, policy: RoutingFallbackPolicy): string {
    const scope: CanonicalSplitScope = SplitScopeFingerprint.canonicalize(mode,
      mode === SplitTunnelMode.ALLOW_LIST ? bundles : [],
      mode === SplitTunnelMode.BYPASS_LIST ? bundles : [], '', policy, [], [], []);
    return SplitScopeFingerprint.computeFingerprint(scope);
  }

  // Never filter a partially stale exclusion list: removing even one exclusion widens the tunnel.
  private copySimpleSmartOrigin(raw: SimpleSmartOrigin | null | undefined): SimpleSmartOrigin | null {
    if (raw === null || raw === undefined || !Array.isArray(raw.selectedBundles) ||
      raw.selectedBundles.length > API26_MAX_SPLIT_APPS ||
      (raw.mode !== SplitTunnelMode.ALLOW_LIST && raw.mode !== SplitTunnelMode.BYPASS_LIST &&
        raw.mode !== SplitTunnelMode.ALL_APPS) ||
      (raw.routingPolicy !== 'overseas_proxy' && raw.routingPolicy !== 'global_proxy' &&
        raw.routingPolicy !== 'designated_only') ||
      SplitTunnelStore.isSimpleSmartScope(raw.mode, raw.routingPolicy, raw.selectedBundles) ||
      !Array.isArray(raw.manualPresetSelections) || raw.manualPresetSelections.length > API26_MAX_SPLIT_APPS ||
      (raw.mode === SplitTunnelMode.ALLOW_LIST && raw.selectedBundles.length === 0)) {
      return null;
    }
    const names: Array<string> = [];
    for (let i = 0; i < raw.selectedBundles.length; i++) {
      const name: string = raw.selectedBundles[i];
      if (typeof name !== 'string' || !VpnConfigRules.isValidBundleName(name) || names.indexOf(name) >= 0) {
        return null;
      }
      names.push(name);
    }
    if (raw.scopeKey !== this.simpleSmartScopeKey(raw.mode, names, raw.routingPolicy)) {
      return null;
    }
    for (let i = 0; i < raw.manualPresetSelections.length; i++) {
      if (!raw.manualPresetSelections[i] || typeof raw.manualPresetSelections[i].bundleName !== 'string') {
        return null;
      }
    }
    const presets: Array<ManualPresetSelectionRecord> = this.sanitizeManualPresetSelections(raw.manualPresetSelections);
    if (presets.length !== raw.manualPresetSelections.length) {
      return null;
    }
    return { mode: raw.mode, selectedBundles: names, routingPolicy: raw.routingPolicy, scopeKey: raw.scopeKey,
      manualPresetSelections: presets };
  }

  private restorableSimpleSmartOrigin(): SimpleSmartOrigin | null {
    if (!SplitTunnelStore.isSimpleSmartScope(this.mode, this.routingPolicy, this.selectedBundles) ||
      !this.hasConfirmedSmartScope()) {
      return null;
    }
    const origin: SimpleSmartOrigin | null = this.copySimpleSmartOrigin(this.simpleSmartOrigin);
    if (origin === null) {
      return null;
    }
    const known: Map<string, string> = this.getKnownBundleNameMap();
    for (let i = 0; i < origin.selectedBundles.length; i++) {
      const name: string = origin.selectedBundles[i];
      if (!known.has(name)) {
        return null;
      }
    }
    return origin;
  }

  public getSimpleSmartOffTarget(): string {
    return this.restorableSimpleSmartOrigin() === null ? 'browser' : 'restore';
  }

  public getSimpleSmartOffSummary(locale: string = 'zh-Hans'): string {
    const origin: SimpleSmartOrigin | null = this.restorableSimpleSmartOrigin();
    const en: boolean = locale.startsWith('en');
    const hant: boolean = locale === 'zh-Hant';
    if (origin === null) {
      return en ? 'Huawei Browser only, routed by website' :
        (hant ? '僅華為瀏覽器，按網站自動分流' : '仅华为浏览器，按网站自动分流');
    }
    const count: number = origin.selectedBundles.length;
    let scope: string = en ? 'All apps on this phone' : (hant ? '手機上的全部應用' : '手机上的全部应用');
    if (origin.mode === SplitTunnelMode.ALLOW_LIST) {
      if (count === 1 && origin.selectedBundles[0] === DEFAULT_CONSERVATIVE_BUNDLE) {
        scope = en ? 'Huawei Browser only' : (hant ? '僅華為瀏覽器' : '仅华为浏览器');
      } else {
        scope = en ? `Only the ${count} previously selected ${count === 1 ? 'app' : 'apps'}` :
          (hant ? `僅原來選中的 ${count} 個應用` : `仅原来选中的 ${count} 个应用`);
      }
    } else if (origin.mode === SplitTunnelMode.BYPASS_LIST && count > 0) {
      scope = en ? `All apps except the ${count} previously excluded ${count === 1 ? 'app' : 'apps'}` :
        (hant ? `排除原來的 ${count} 個應用，其餘應用` : `排除原来的 ${count} 个应用，其余应用`);
    }
    if (en) {
      const strategy: string = origin.routingPolicy === 'global_proxy' ? 'all traffic through the node' :
        (origin.routingPolicy === 'designated_only' ? 'only specified websites through the node' : 'routed by website');
      return `${scope}, ${strategy}`;
    }
    if (hant) {
      const strategy: string = origin.routingPolicy === 'global_proxy' ? '全部透過節點連線' :
        (origin.routingPolicy === 'designated_only' ? '只有指定網站透過節點連線' : '按網站自動分流');
      return `${scope}，${strategy}`;
    }
    const policy: string = origin.routingPolicy === 'global_proxy' ? '全部通过节点联网' :
      (origin.routingPolicy === 'designated_only' ? '只有指定网站通过节点联网' : '按网站自动分流');
    return `${scope}，${policy}`;
  }

  /**
   * Called only after the user confirms the displayed scope. Never persist an intermediate draft,
   * reuse the advanced undo slots, or bind unrelated pending edits to the simple confirmation.
   */
  public applySimpleSmartChoice(enable: boolean, selfBundleName: string = ''): SplitMutationResult {
    const before: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    if (!before.valid || before.requiresScopeConfirmation) {
      return { ok: false, errorMessage: before.requiresScopeConfirmation ?
        '请先在高级设置中确认或取消待处理的更改。' : '请先在高级设置中检查原分流设置。',
        affectedCount: 0, skippedUnverifiedCount: 0, requiresConfirmation: before.requiresScopeConfirmation };
    }
    const active: boolean = SplitTunnelStore.isSimpleSmartScope(before.mode, before.routingPolicy, before.trustedApplications);
    if (enable === active) {
      return { ok: true, errorMessage: '', affectedCount: 0, skippedUnverifiedCount: 0, requiresConfirmation: false };
    }
    const previous: SplitEditableSnapshot = this.captureEditableSnapshot();
    let committed: boolean = false;
    let errorMessage: string = '分流范围校验失败，已保留原设置。';
    try {
      if (enable) {
        const origin: SimpleSmartOrigin = {
          mode: this.mode, selectedBundles: this.selectedBundles.slice(), routingPolicy: this.routingPolicy,
          manualPresetSelections: this.cloneManualPresetSelections(this.manualPresetSelections),
          scopeKey: this.simpleSmartScopeKey(this.mode, this.selectedBundles, this.routingPolicy)
        };
        this.simpleSmartOrigin = this.copySimpleSmartOrigin(origin);
        if (this.simpleSmartOrigin === null || !this.selectSimpleSmartPresets(selfBundleName)) {
          return { ok: false, errorMessage: errorMessage, affectedCount: 0,
            skippedUnverifiedCount: 0, requiresConfirmation: false };
        }
      } else {
        const origin: SimpleSmartOrigin | null = this.restorableSimpleSmartOrigin();
        this.mode = origin === null ? SplitTunnelMode.ALLOW_LIST : origin.mode;
        this.selectedBundles = origin === null ? [DEFAULT_CONSERVATIVE_BUNDLE] : origin.selectedBundles.slice();
        this.routingPolicy = origin === null ? 'overseas_proxy' : origin.routingPolicy;
        this.manualPresetSelections = origin === null ? [] : origin.manualPresetSelections;
        this.syncManualPresetRecordsToSelectedBundles();
        this.simpleSmartOrigin = null;
      }
      this.bindCurrentScope(selfBundleName);
      const target: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
      const exact: boolean = SplitTunnelStore.isSimpleSmartScope(target.mode, target.routingPolicy, target.trustedApplications);
      if (exact === enable && (!enable || (target.manualPresetSelectionActive && target.blockedApplications.length === 0)) &&
        target.valid && target.scopeExpansionConfirmed && !target.requiresScopeConfirmation &&
        target.candidateScopeFingerprint === this.confirmedScopeFingerprint) {
        errorMessage = '分流设置保存失败，已保留原设置。';
        committed = this.persist();
      }
    } catch (_) {
      committed = false;
    } finally {
      if (!committed) {
        // writeTextAtomic left the original document intact. Roll back RAM without a second write.
        this.applyEditableSnapshotInMemory(previous);
      }
    }
    return { ok: committed, errorMessage: committed ? '' : errorMessage, affectedCount: committed ? 1 : 0,
      skippedUnverifiedCount: 0, requiresConfirmation: false };
  }

  /**
   * One-tap upgrade from conservative browser-only ALLOW_LIST to whole-device ALL_APPS + smart
   * routing ("国内直连、海外 App 走 VPN"). Always snapshots prior scope for clean cancel/restore
   * and enforces explicit user confirmation (NEVER silently widens VPN scope).
   */
  public enableAllAppsSmartMode(selfBundleName: string = ''): SplitMutationResult {
    const smartPrevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const smartPrevPreSafe: PreSafePlanScopeSnapshot | null = this.preSafePlanScopeSnapshot;
    this.capturePreSafePlanIfUnset('all_apps_smart', '手机全部 App');
    this.mode = SplitTunnelMode.ALL_APPS;
    // The one-tap promise is "国内直连、海外走 VPN" for every app. Keeping a prior `global_proxy`
    // (or `designated_only`) would send domestic sites and their DNS through the proxy (or nothing
    // through it), contradicting what the confirmation tells the user.
    this.routingPolicy = 'overseas_proxy';
    if (!this.persist()) {
      this.applyEditableSnapshotInMemory(smartPrevSnap);
      this.preSafePlanScopeSnapshot = smartPrevPreSafe;
      return {
        ok: false,
        errorMessage: '保存全部应用智能分流设置失败，已恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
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
   * Removes or excludes a verified installed app from VPN right from the "当前走代理的 App" list:
   * - In ALLOW_LIST: unselects the app (never leaving an empty allow-list silently).
   * - In ALL_APPS: switches to BYPASS_LIST and adds the app to the exclusion list.
   * - In BYPASS_LIST: adds the app to the exclusion list.
   */
  public quickExcludeInstalledApp(
    bundleName: string,
    stableId: string = '',
    selfBundleName: string = ''
  ): SplitMutationResult {
    const cleanBundle: string = bundleName.trim();
    if (cleanBundle.length === 0) {
      return {
        ok: false,
        errorMessage: '该应用尚未核实鸿蒙应用标识，无法单独排除。',
        affectedCount: 0,
        skippedUnverifiedCount: 1,
        requiresConfirmation: false
      };
    }
    if (this.mode === SplitTunnelMode.ALLOW_LIST) {
      return this.toggleAppSelection(cleanBundle, selfBundleName);
    }
    const cleanStableId: string = stableId.trim();
    if (this.mode === SplitTunnelMode.ALL_APPS) {
      if (cleanStableId.length > 0 && this.searchEngine.getCandidateById(cleanStableId) !== null) {
        const safeRes: SplitMutationResult = this.applySafeForceDirectPlanForCandidate(cleanStableId, selfBundleName);
        if (safeRes.ok) {
          return safeRes;
        }
      }
      this.mode = SplitTunnelMode.BYPASS_LIST;
      this.selectedBundles = [cleanBundle];
      this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
      this.persist();
      const checkAll: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
      return {
        ok: true,
        errorMessage: '',
        affectedCount: 1,
        skippedUnverifiedCount: 0,
        requiresConfirmation: checkAll.requiresScopeConfirmation
      };
    }
    // Already in BYPASS_LIST: append excluded bundle without touching prior excluded apps.
    if (this.selectedBundles.indexOf(cleanBundle) < 0) {
      this.selectedBundles.push(cleanBundle);
    }
    if (cleanStableId.length > 0 && this.searchEngine.getCandidateById(cleanStableId) !== null) {
      this.setAppException(cleanStableId, 'force_direct', selfBundleName);
    } else {
      this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
      this.persist();
    }
    const checkBypass: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: checkBypass.requiresScopeConfirmation
    };
  }

  /**
   * User-confirmed action to remove ONLY the specific manual direct domains (suffix and/or exact)
   * that override a website service rule (e.g., removing manual direct `whatsapp.com` or exact `web.whatsapp.com`
   * after user confirmation).
   * Removing direct domains widens proxy coverage, so bound scope confirmation is enforced automatically.
   */
  public removeConflictingDirectDomainsForCandidate(
    stableId: string,
    selfBundleName: string = ''
  ): SplitMutationResult {
    const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(stableId);
    if (cand === null || cand.linkedServiceIds.length === 0) {
      return {
        ok: false,
        errorMessage: '未找到该项对应的网站规则冲突。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const analysis: ServiceDirectOverrideAnalysis = SmartRoutingRules.analyzeServiceDirectOverrides(
      this.serviceGroupsDoc,
      cand.linkedServiceIds,
      this.userDirectDomains,
      this.userDirectExactDomains
    );
    const suffixConflicts: Array<string> = analysis.conflictingDirectSuffixDomains !== undefined
      ? analysis.conflictingDirectSuffixDomains
      : analysis.conflictingDirectDomains;
    const exactConflicts: Array<string> = analysis.conflictingDirectExactDomains !== undefined
      ? analysis.conflictingDirectExactDomains
      : [];
    if (suffixConflicts.length === 0 && exactConflicts.length === 0) {
      return {
        ok: false,
        errorMessage: '当前没有与该网站规则冲突的手动直连域名。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    let removedCount: number = 0;
    for (let i = 0; i < suffixConflicts.length; i++) {
      const target: string = suffixConflicts[i];
      const idx: number = this.userDirectDomains.indexOf(target);
      if (idx >= 0) {
        this.userDirectDomains.splice(idx, 1);
        removedCount += 1;
      }
    }
    for (let i = 0; i < exactConflicts.length; i++) {
      const targetExact: string = exactConflicts[i];
      const idxExact: number = this.userDirectExactDomains.indexOf(targetExact);
      if (idxExact >= 0) {
        this.userDirectExactDomains.splice(idxExact, 1);
        removedCount += 1;
      }
    }
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    if (!this.persist()) {
      this.applyEditableSnapshotInMemory(prevSnap);
      return {
        ok: false,
        errorMessage: '保存直连冲突移除失败，已恢复原规则。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: removedCount,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  /**
   * Returns strictly user-manually-selected service IDs (excluding appException-derived linkedServiceIds).
   */
  public getManualEnabledServiceIds(): Array<string> {
    return this.enabledServiceIds.slice();
  }

  /**
   * Returns a bundleName -> human Chinese app name map from verified catalog identities, overrides, and presets,
   * so user-facing summaries NEVER expose raw package names.
   */
  public getKnownBundleNameMap(): Map<string, string> {
    const map: Map<string, string> = new Map<string, string>();
    map.set(DEFAULT_CONSERVATIVE_BUNDLE, '华为浏览器');
    const allCands: Array<AppCatalogCandidate> = this.searchEngine.getAllCandidates();
    for (let i = 0; i < allCands.length; i++) {
      const pb: string = AppSearchEngine.resolveSelectablePresetBundle(allCands[i]);
      if (pb.length > 0 && !map.has(pb)) {
        map.set(pb, allCands[i].name);
      }
    }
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
   * (mode + effective apps + routingPolicy + effective explicit services + user domain exceptions),
   * while storing user-manual enabledServiceIds SEPARATELY from appException-derived linkedServiceIds!
   */
  public setScopeExpansionConfirmed(confirmed: boolean, selfBundleName: string = ''): void {
    if (!confirmed) {
      this.confirmedScopeFingerprint = '';
      this.confirmedScopeSnapshot = null;
      this.confirmedManualEnabledServiceIds = [];
      this.confirmedContainerDerivedServiceIds = [];
      this.confirmedAppExceptionsSnapshot = [];
      this.confirmedServiceNodeOverridesSnapshot = [];
      this.confirmedPreSafePlanScopeSnapshot = null;
      this.persist();
      return;
    }
    this.bindCurrentScope(selfBundleName);
    this.persist();
  }

  private bindCurrentScope(selfBundleName: string): void {
    const candidate: CanonicalSplitScope = this.buildCandidateScope(selfBundleName);
    this.confirmedScopeSnapshot = this.cloneScope(candidate);
    this.confirmedScopeFingerprint = SplitScopeFingerprint.computeFingerprint(candidate);
    this.confirmedManualEnabledServiceIds = this.enabledServiceIds.slice();
    this.confirmedContainerDerivedServiceIds = this.containerDerivedServiceIds.slice();
    this.confirmedAppExceptionsSnapshot = this.cloneAppExceptions(this.appExceptions);
    this.confirmedServiceNodeOverridesSnapshot = this.cloneServiceNodeOverrides(this.serviceNodeOverrides);
    this.confirmedPreSafePlanScopeSnapshot = this.getPreSafePlanScopeSnapshot();
  }

  /**
   * Cancels an unconfirmed scope expansion and cleanly restores the previously confirmed
   * scope (or the conservative browser-only default if no wider scope was ever confirmed).
   *
   * Critical invariant (Bug 4 fix):
   * - Restores `this.enabledServiceIds` strictly from `this.confirmedManualEnabledServiceIds`
   *   (NEVER copying exception-derived services like `whatsapp_core` into user manual services!).
   * - Restores `this.appExceptions` (including bundle ownership flags) so reverting an exception later
   *   NEVER deletes apps (such as QQ) that the user originally selected manually!
   * - Restores `this.preSafePlanScopeSnapshot` from `this.confirmedPreSafePlanScopeSnapshot` so cancelling
   *   a pending safe plan clears it, while cancelling a widening restore keeps it intact.
   */
  public cancelPendingScopeExpansion(): boolean {
    const hasConfirmed: boolean = this.confirmedScopeSnapshot !== null;
    const target: CanonicalSplitScope = hasConfirmed && this.confirmedScopeSnapshot !== null
      ? this.cloneScope(this.confirmedScopeSnapshot)
      : SplitScopeFingerprint.createConservativeBaseline();
    if (!hasConfirmed) {
      // The conservative browser-only default never stores a confirmed snapshot, yet the user may
      // already have narrowed it (manual direct sites, "only designated websites"). Cancelling a
      // pending expansion must return to THAT state, never to a factory default that silently
      // drops direct exceptions or widens website-only mode back to smart routing.
      if (this.conservativeScopeBaseline !== null) {
        target.routingPolicy = this.conservativeScopeBaseline.routingPolicy;
        target.userDirectDomains = this.conservativeScopeBaseline.userDirectDomains.slice();
        target.userDirectExactDomains = this.conservativeScopeBaseline.userDirectExactDomains.slice();
      } else {
        // Legacy documents without a recorded baseline: direct exceptions and website-only mode
        // only ever narrow the tunnel, so keeping the live values can never widen scope.
        target.routingPolicy = this.routingPolicy === 'designated_only' ? 'designated_only' : 'overseas_proxy';
        target.userDirectDomains = this.userDirectDomains.slice();
        target.userDirectExactDomains = this.userDirectExactDomains.slice();
      }
    }
    const cancelPrevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    const cancelPrevPreManual: SplitEditableSnapshot | null = this.preManualPresetSnapshot;
    const cancelPrevPreSafe: PreSafePlanScopeSnapshot | null = this.preSafePlanScopeSnapshot;

    this.mode = target.mode;
    if (target.mode === SplitTunnelMode.ALLOW_LIST) {
      this.selectedBundles = target.trustedApplications.slice();
    } else if (target.mode === SplitTunnelMode.BYPASS_LIST) {
      this.selectedBundles = target.blockedApplications.slice();
    } else {
      this.selectedBundles = [];
    }
    this.routingPolicy = target.routingPolicy;
    this.enabledServiceIds = hasConfirmed
      ? this.confirmedManualEnabledServiceIds.slice()
      : [];
    this.containerDerivedServiceIds = hasConfirmed
      ? this.confirmedContainerDerivedServiceIds.slice()
      : [];
    this.userProxyDomains = target.userProxyDomains.slice();
    this.userDirectDomains = target.userDirectDomains.slice();
    this.userProxyExactDomains = target.userProxyExactDomains !== undefined ? target.userProxyExactDomains.slice() : [];
    this.userDirectExactDomains = target.userDirectExactDomains !== undefined ? target.userDirectExactDomains.slice() : [];
    this.appExceptions = hasConfirmed
      ? this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot)
      : [];
    this.serviceNodeOverrides = hasConfirmed
      ? this.cloneServiceNodeOverrides(this.confirmedServiceNodeOverridesSnapshot)
      : [];
    this.preSafePlanScopeSnapshot = hasConfirmed
      ? this.sanitizePreSafePlanSnapshot(this.confirmedPreSafePlanScopeSnapshot)
      : null;
    this.syncManualPresetRecordsToSelectedBundles();
    if (!hasConfirmed) {
      this.preManualPresetSnapshot = null;
    }
    if (!this.persist()) {
      this.applyEditableSnapshotInMemory(cancelPrevSnap);
      this.preManualPresetSnapshot = cancelPrevPreManual;
      this.preSafePlanScopeSnapshot = cancelPrevPreSafe;
      return false;
    }
    return true;
  }

  public setMode(newMode: SplitTunnelMode, explicitUserConfirmation: boolean = false, selfBundleName: string = ''): void {
    if (this.mode === SplitTunnelMode.ALL_APPS && newMode === SplitTunnelMode.BYPASS_LIST) {
      // ALL_APPS excludes nothing, and `selectedBundles` is unused while it is active, so whatever
      // is left there is a stale allow-list from an earlier mode. Reusing it as the exclusion list
      // would silently push those apps (typically Huawei Browser) OUT of the tunnel.
      this.selectedBundles = [];
      this.syncManualPresetRecordsToSelectedBundles();
    }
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

  // User-direct suffixes win before both exact and suffix proxy rules in route and DNS.
  // Walk whole labels so google.com covers mail.google.com, never notgoogle.com.
  private static coveredBySuffix(domain: string, suffixes: Set<string>): boolean {
    let candidate: string = domain;
    while (candidate.length > 0) {
      if (suffixes.has(candidate)) {
        return true;
      }
      const dot: number = candidate.indexOf('.');
      if (dot < 0) {
        break;
      }
      candidate = candidate.substring(dot + 1);
    }
    return false;
  }

  private checkProxyDomainConflict(
    domain: string,
    matchMode: 'suffix' | 'exact',
    removedDirectSuffix: string = ''
  ): SplitMutationResult | null {
    // Evaluate the resulting rule set before editing any settings or confirmation state.
    // A same-kind replacement removes the old rule. An exact direct rule cannot mask a whole suffix.
    const remaining: Set<string> = new Set<string>(this.userDirectDomains);
    remaining.delete(removedDirectSuffix);
    if (matchMode === 'suffix') {
      remaining.delete(domain);
    }
    if (!SplitTunnelStore.coveredBySuffix(domain, remaining)) {
      return null;
    }
    return {
      ok: false,
      errorMessage: '这个网站已被直连规则覆盖。请先修改或移除对应的直连规则，再设置用 VPN。',
      affectedCount: 0,
      skippedUnverifiedCount: 0,
      requiresConfirmation: false
    };
  }

  public addUserDomainException(
    domain: string,
    target: 'direct' | 'proxy',
    selfBundleName: string = '',
    matchMode: 'suffix' | 'exact' = 'suffix'
  ): SplitMutationResult {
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
    if (target === 'proxy') {
      const conflict: SplitMutationResult | null = this.checkProxyDomainConflict(norm, matchMode);
      if (conflict !== null) {
        return conflict;
      }
    }
    const prevDirectSuffix: Array<string> = this.userDirectDomains.slice();
    const prevProxySuffix: Array<string> = this.userProxyDomains.slice();
    const prevDirectExact: Array<string> = this.userDirectExactDomains.slice();
    const prevProxyExact: Array<string> = this.userProxyExactDomains.slice();
    const prevConfirmedFp: string = this.confirmedScopeFingerprint;
    const prevConfirmedSnap: CanonicalSplitScope | null = this.confirmedScopeSnapshot !== null
      ? this.cloneScope(this.confirmedScopeSnapshot)
      : null;
    const prevConfirmedManualSvcs: Array<string> = this.confirmedManualEnabledServiceIds.slice();
    const prevConfirmedExceptions: Array<AppExceptionRecord> = this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot);
    const prevConfirmedPreSafe: PreSafePlanScopeSnapshot | null = this.sanitizePreSafePlanSnapshot(this.confirmedPreSafePlanScopeSnapshot);

    if (matchMode === 'exact') {
      if (target === 'direct') {
        const oppIdx: number = this.userProxyExactDomains.indexOf(norm);
        if (oppIdx >= 0) {
          this.userProxyExactDomains.splice(oppIdx, 1);
        }
        if (this.userDirectExactDomains.indexOf(norm) < 0) {
          this.userDirectExactDomains.push(norm);
        }
        this.userDirectExactDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userDirectExactDomains, true);
      } else {
        const oppIdx: number = this.userDirectExactDomains.indexOf(norm);
        if (oppIdx >= 0) {
          this.userDirectExactDomains.splice(oppIdx, 1);
        }
        if (this.userProxyExactDomains.indexOf(norm) < 0) {
          this.userProxyExactDomains.push(norm);
        }
        this.userProxyExactDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userProxyExactDomains, true);
      }
    } else if (target === 'direct') {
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
    if (!this.persist()) {
      this.userDirectDomains = prevDirectSuffix;
      this.userProxyDomains = prevProxySuffix;
      this.userDirectExactDomains = prevDirectExact;
      this.userProxyExactDomains = prevProxyExact;
      this.confirmedScopeFingerprint = prevConfirmedFp;
      this.confirmedScopeSnapshot = prevConfirmedSnap;
      this.confirmedManualEnabledServiceIds = prevConfirmedManualSvcs;
      this.confirmedAppExceptionsSnapshot = prevConfirmedExceptions;
      this.confirmedPreSafePlanScopeSnapshot = prevConfirmedPreSafe;
      return {
        ok: false,
        errorMessage: '保存手动网站规则失败，已自动恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public removeUserDomainException(
    domain: string,
    target: 'direct' | 'proxy',
    selfBundleName: string = '',
    matchMode: 'suffix' | 'exact' = 'suffix'
  ): SplitMutationResult {
    const norm: string = domain.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
    const arr: Array<string> = matchMode === 'exact'
      ? (target === 'direct' ? this.userDirectExactDomains : this.userProxyExactDomains)
      : (target === 'direct' ? this.userDirectDomains : this.userProxyDomains);
    const idx: number = arr.indexOf(norm);
    if (idx < 0) {
      return { ok: false, errorMessage: '未找到该手动网站规则。', affectedCount: 0, skippedUnverifiedCount: 0, requiresConfirmation: false };
    }
    const prevDirectSuffix: Array<string> = this.userDirectDomains.slice();
    const prevProxySuffix: Array<string> = this.userProxyDomains.slice();
    const prevDirectExact: Array<string> = this.userDirectExactDomains.slice();
    const prevProxyExact: Array<string> = this.userProxyExactDomains.slice();
    const prevConfirmedFp: string = this.confirmedScopeFingerprint;
    const prevConfirmedSnap: CanonicalSplitScope | null = this.confirmedScopeSnapshot !== null
      ? this.cloneScope(this.confirmedScopeSnapshot)
      : null;
    const prevConfirmedManualSvcs: Array<string> = this.confirmedManualEnabledServiceIds.slice();
    const prevConfirmedExceptions: Array<AppExceptionRecord> = this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot);
    const prevConfirmedPreSafe: PreSafePlanScopeSnapshot | null = this.sanitizePreSafePlanSnapshot(this.confirmedPreSafePlanScopeSnapshot);

    arr.splice(idx, 1);
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    if (!this.persist()) {
      this.userDirectDomains = prevDirectSuffix;
      this.userProxyDomains = prevProxySuffix;
      this.userDirectExactDomains = prevDirectExact;
      this.userProxyExactDomains = prevProxyExact;
      this.confirmedScopeFingerprint = prevConfirmedFp;
      this.confirmedScopeSnapshot = prevConfirmedSnap;
      this.confirmedManualEnabledServiceIds = prevConfirmedManualSvcs;
      this.confirmedAppExceptionsSnapshot = prevConfirmedExceptions;
      this.confirmedPreSafePlanScopeSnapshot = prevConfirmedPreSafe;
      return {
        ok: false,
        errorMessage: '保存移除结果失败，已自动恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const check: EffectiveSplitResolution = this.resolveEffectiveSplitConfig(selfBundleName);
    return {
      ok: true,
      errorMessage: '',
      affectedCount: 1,
      skippedUnverifiedCount: 0,
      requiresConfirmation: check.requiresScopeConfirmation
    };
  }

  public updateUserDomainException(
    oldDomain: string,
    oldTarget: 'direct' | 'proxy',
    oldMatchMode: 'suffix' | 'exact',
    newDomain: string,
    newTarget: 'direct' | 'proxy',
    newMatchMode: 'suffix' | 'exact',
    selfBundleName: string = ''
  ): SplitMutationResult {
    const oldNorm: string = oldDomain.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
    const newNorm: string = newDomain.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
    if (!SmartRoutingRules.isValidDomainRule(newNorm)) {
      return {
        ok: false,
        errorMessage: '请输入合法的域名（例如 example.com），不要包含协议头或路径。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
    const oldArr: Array<string> = oldMatchMode === 'exact'
      ? (oldTarget === 'direct' ? this.userDirectExactDomains : this.userProxyExactDomains)
      : (oldTarget === 'direct' ? this.userDirectDomains : this.userProxyDomains);
    const oldIdx: number = oldArr.indexOf(oldNorm);
    if (oldIdx < 0) {
      return {
        ok: false,
        errorMessage: '原手动网站规则不存在，请刷新后重试。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }

    if (newTarget === 'proxy') {
      const removed: string = oldTarget === 'direct' && oldMatchMode === 'suffix' ? oldNorm : '';
      const conflict: SplitMutationResult | null = this.checkProxyDomainConflict(newNorm, newMatchMode, removed);
      if (conflict !== null) {
        return conflict;
      }
    }
    const prevDirectSuffix: Array<string> = this.userDirectDomains.slice();
    const prevProxySuffix: Array<string> = this.userProxyDomains.slice();
    const prevDirectExact: Array<string> = this.userDirectExactDomains.slice();
    const prevProxyExact: Array<string> = this.userProxyExactDomains.slice();
    const prevConfirmedFp: string = this.confirmedScopeFingerprint;
    const prevConfirmedSnap: CanonicalSplitScope | null = this.confirmedScopeSnapshot !== null
      ? this.cloneScope(this.confirmedScopeSnapshot)
      : null;
    const prevConfirmedManualSvcs: Array<string> = this.confirmedManualEnabledServiceIds.slice();
    const prevConfirmedExceptions: Array<AppExceptionRecord> = this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot);
    const prevConfirmedPreSafe: PreSafePlanScopeSnapshot | null = this.sanitizePreSafePlanSnapshot(this.confirmedPreSafePlanScopeSnapshot);

    oldArr.splice(oldIdx, 1);
    if (newMatchMode === 'exact') {
      if (newTarget === 'direct') {
        const oppIdx: number = this.userProxyExactDomains.indexOf(newNorm);
        if (oppIdx >= 0) {
          this.userProxyExactDomains.splice(oppIdx, 1);
        }
        this.userDirectExactDomains.push(newNorm);
        this.userDirectExactDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userDirectExactDomains, true);
      } else {
        const oppIdx: number = this.userDirectExactDomains.indexOf(newNorm);
        if (oppIdx >= 0) {
          this.userDirectExactDomains.splice(oppIdx, 1);
        }
        this.userProxyExactDomains.push(newNorm);
        this.userProxyExactDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userProxyExactDomains, true);
      }
    } else if (newTarget === 'direct') {
      const oppIdx: number = this.userProxyDomains.indexOf(newNorm);
      if (oppIdx >= 0) {
        this.userProxyDomains.splice(oppIdx, 1);
      }
      this.userDirectDomains.push(newNorm);
      this.userDirectDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userDirectDomains, true);
    } else {
      const oppIdx: number = this.userDirectDomains.indexOf(newNorm);
      if (oppIdx >= 0) {
        this.userDirectDomains.splice(oppIdx, 1);
      }
      this.userProxyDomains.push(newNorm);
      this.userProxyDomains = SplitScopeFingerprint.normalizeSortedUnique(this.userProxyDomains, true);
    }

    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);
    if (!this.persist()) {
      this.userDirectDomains = prevDirectSuffix;
      this.userProxyDomains = prevProxySuffix;
      this.userDirectExactDomains = prevDirectExact;
      this.userProxyExactDomains = prevProxyExact;
      this.confirmedScopeFingerprint = prevConfirmedFp;
      this.confirmedScopeSnapshot = prevConfirmedSnap;
      this.confirmedManualEnabledServiceIds = prevConfirmedManualSvcs;
      this.confirmedAppExceptionsSnapshot = prevConfirmedExceptions;
      this.confirmedPreSafePlanScopeSnapshot = prevConfirmedPreSafe;
      return {
        ok: false,
        errorMessage: '保存修改后的网站规则失败，已自动恢复原配置。',
        affectedCount: 0,
        skippedUnverifiedCount: 0,
        requiresConfirmation: false
      };
    }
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
   * Atomically imports compatible Clash DOMAIN (exact) and DOMAIN-SUFFIX rules into user rules
   * without silently altering existing conflicting manual rules. Any validation error or persist()
   * failure rolls back 100% of changes so partial imports never pollute split-tunnel state.
   */
  public importClashDomainRulesAtomically(
    directSuffixes: Array<string>,
    proxySuffixes: Array<string>,
    directExacts: Array<string> = [],
    proxyExacts: Array<string> = [],
    selfBundleName: string = ''
  ): ClashRuleImportBatchResult {
    const normalizeAndValidate = (rawList: Array<string>): Array<string> | null => {
      const out: Array<string> = [];
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < rawList.length; i++) {
        const norm: string = rawList[i].trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
        if (norm.length === 0) {
          continue;
        }
        if (!SmartRoutingRules.isValidDomainRule(norm)) {
          return null;
        }
        if (!seen.has(norm)) {
          seen.add(norm);
          out.push(norm);
        }
      }
      return out;
    };

    const cleanDirectSuffix: Array<string> | null = normalizeAndValidate(directSuffixes);
    const cleanProxySuffix: Array<string> | null = normalizeAndValidate(proxySuffixes);
    const cleanDirectExact: Array<string> | null = normalizeAndValidate(directExacts);
    const cleanProxyExact: Array<string> | null = normalizeAndValidate(proxyExacts);
    if (
      cleanDirectSuffix === null ||
      cleanProxySuffix === null ||
      cleanDirectExact === null ||
      cleanProxyExact === null
    ) {
      return {
        ok: false,
        addedDirectSuffixCount: 0,
        addedProxySuffixCount: 0,
        addedDirectExactCount: 0,
        addedProxyExactCount: 0,
        skippedConflictCount: 0,
        rolledBack: true,
        errorMessage: '导入的 Clash 规则中包含不合法域名，已完整回滚本次规则导入。'
      };
    }

    const prevDirectSuffix: Array<string> = this.userDirectDomains.slice();
    const prevProxySuffix: Array<string> = this.userProxyDomains.slice();
    const prevDirectExact: Array<string> = this.userDirectExactDomains.slice();
    const prevProxyExact: Array<string> = this.userProxyExactDomains.slice();
    const prevConfirmedFp: string = this.confirmedScopeFingerprint;
    const prevConfirmedSnap: CanonicalSplitScope | null = this.confirmedScopeSnapshot !== null
      ? this.cloneScope(this.confirmedScopeSnapshot)
      : null;
    const prevConfirmedManual: Array<string> = this.confirmedManualEnabledServiceIds.slice();
    const prevConfirmedEx: Array<AppExceptionRecord> = this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot);
    const prevConfirmedPreSafe: PreSafePlanScopeSnapshot | null = this.sanitizePreSafePlanSnapshot(
      this.confirmedPreSafePlanScopeSnapshot
    );

    const existingDirectAll: Set<string> = new Set<string>(prevDirectSuffix);
    for (let i = 0; i < prevDirectExact.length; i++) {
      existingDirectAll.add(prevDirectExact[i]);
    }
    const existingProxyAll: Set<string> = new Set<string>(prevProxySuffix);
    for (let i = 0; i < prevProxyExact.length; i++) {
      existingProxyAll.add(prevProxyExact[i]);
    }

    // Preserve previously saved proxy hosts even when an imported direct suffix is a parent.
    const incomingDirect: Set<string> = new Set<string>(cleanDirectSuffix);
    const blockedDirect: Set<string> = new Set<string>();
    existingProxyAll.forEach((host: string): void => {
      let parent: string = host;
      while (parent.indexOf('.') >= 0) {
        parent = parent.substring(parent.indexOf('.') + 1);
        if (incomingDirect.has(parent)) {
          blockedDirect.add(parent);
        }
      }
    });

    const nextDirectSuffix: Array<string> = prevDirectSuffix.slice();
    const nextProxySuffix: Array<string> = prevProxySuffix.slice();
    const nextDirectExact: Array<string> = prevDirectExact.slice();
    const nextProxyExact: Array<string> = prevProxyExact.slice();

    let addedDirectSuffix: number = 0;
    let addedProxySuffix: number = 0;
    let addedDirectExact: number = 0;
    let addedProxyExact: number = 0;
    let skippedConflicts: number = 0;

    for (let i = 0; i < cleanDirectSuffix.length; i++) {
      const dom: string = cleanDirectSuffix[i];
      if (nextDirectSuffix.indexOf(dom) >= 0) {
        continue;
      }
      if (existingProxyAll.has(dom) || blockedDirect.has(dom)) {
        skippedConflicts += 1;
        continue;
      }
      nextDirectSuffix.push(dom);
      existingDirectAll.add(dom);
      addedDirectSuffix += 1;
    }
    for (let i = 0; i < cleanDirectExact.length; i++) {
      const dom: string = cleanDirectExact[i];
      if (nextDirectExact.indexOf(dom) >= 0) {
        continue;
      }
      if (existingProxyAll.has(dom)) {
        skippedConflicts += 1;
        continue;
      }
      nextDirectExact.push(dom);
      existingDirectAll.add(dom);
      addedDirectExact += 1;
    }
    const directSuffixSet: Set<string> = new Set<string>(nextDirectSuffix);
    for (let i = 0; i < cleanProxySuffix.length; i++) {
      const dom: string = cleanProxySuffix[i];
      if (nextProxySuffix.indexOf(dom) >= 0) {
        continue;
      }
      if (existingDirectAll.has(dom) || SplitTunnelStore.coveredBySuffix(dom, directSuffixSet)) {
        skippedConflicts += 1;
        continue;
      }
      nextProxySuffix.push(dom);
      existingProxyAll.add(dom);
      addedProxySuffix += 1;
    }
    for (let i = 0; i < cleanProxyExact.length; i++) {
      const dom: string = cleanProxyExact[i];
      if (nextProxyExact.indexOf(dom) >= 0) {
        continue;
      }
      if (existingDirectAll.has(dom) || SplitTunnelStore.coveredBySuffix(dom, directSuffixSet)) {
        skippedConflicts += 1;
        continue;
      }
      nextProxyExact.push(dom);
      existingProxyAll.add(dom);
      addedProxyExact += 1;
    }

    const totalAdded: number = addedDirectSuffix + addedProxySuffix + addedDirectExact + addedProxyExact;
    if (totalAdded === 0) {
      return {
        ok: true,
        addedDirectSuffixCount: 0,
        addedProxySuffixCount: 0,
        addedDirectExactCount: 0,
        addedProxyExactCount: 0,
        skippedConflictCount: skippedConflicts,
        rolledBack: false,
        errorMessage: ''
      };
    }

    this.userDirectDomains = SplitScopeFingerprint.normalizeSortedUnique(nextDirectSuffix, true);
    this.userProxyDomains = SplitScopeFingerprint.normalizeSortedUnique(nextProxySuffix, true);
    this.userDirectExactDomains = SplitScopeFingerprint.normalizeSortedUnique(nextDirectExact, true);
    this.userProxyExactDomains = SplitScopeFingerprint.normalizeSortedUnique(nextProxyExact, true);
    this.reconcileConfirmedBaselineAfterShrink(selfBundleName);

    const persisted: boolean = this.persist();
    if (!persisted) {
      this.userDirectDomains = prevDirectSuffix;
      this.userProxyDomains = prevProxySuffix;
      this.userDirectExactDomains = prevDirectExact;
      this.userProxyExactDomains = prevProxyExact;
      this.confirmedScopeFingerprint = prevConfirmedFp;
      this.confirmedScopeSnapshot = prevConfirmedSnap;
      this.confirmedManualEnabledServiceIds = prevConfirmedManual;
      this.confirmedAppExceptionsSnapshot = prevConfirmedEx;
      this.confirmedPreSafePlanScopeSnapshot = prevConfirmedPreSafe;
      return {
        ok: false,
        addedDirectSuffixCount: 0,
        addedProxySuffixCount: 0,
        addedDirectExactCount: 0,
        addedProxyExactCount: 0,
        skippedConflictCount: skippedConflicts,
        rolledBack: true,
        errorMessage: '持久化保存 Clash 兼容规则失败，已完整回滚到导入前状态。'
      };
    }

    return {
      ok: true,
      addedDirectSuffixCount: addedDirectSuffix,
      addedProxySuffixCount: addedProxySuffix,
      addedDirectExactCount: addedDirectExact,
      addedProxyExactCount: addedProxyExact,
      skippedConflictCount: skippedConflicts,
      rolledBack: false,
      errorMessage: ''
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

  /** Keeps only real, distinct ids; a damaged stored list must never break the app list. */
  private static sanitizeFavoriteIds(raw: Array<string>): Array<string> {
    const out: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < raw.length && out.length < MAX_FAVORITE_APP_IDS; i++) {
      const item: string = raw[i];
      if (typeof item !== 'string') {
        continue;
      }
      const id: string = item.trim();
      if (id.length === 0 || seen.has(id)) {
        continue;
      }
      seen.add(id);
      out.push(id);
    }
    return out;
  }

  public getFavoriteAppIds(): Array<string> {
    return this.favoriteIds.slice();
  }

  public isFavoriteApp(itemId: string): boolean {
    return this.favoriteIds.indexOf(itemId.trim()) >= 0;
  }

  /** Starred catalog apps, in the order they were starred. */
  public getFavoriteCatalogApps(): Array<AppSearchResultItem> {
    return this.searchEngine.getAppsByStableIds(this.favoriteIds, this.verifiedIdentityOverrides);
  }

  /**
   * Stars or un-stars one app. Touches ONLY the favorites: scope, exceptions, dedicated nodes and
   * scope confirmation stay exactly as they are. When the change cannot be saved it is rolled
   * back, so what the list shows is always what a restart will show.
   */
  public toggleFavoriteDetailed(itemId: string): AppFavoriteToggleResult {
    const id: string = itemId.trim();
    if (id.length === 0) {
      return { ok: false, isFavorite: false, errorMessage: '无法识别要收藏的应用。' };
    }
    const idx: number = this.favoriteIds.indexOf(id);
    const wasFav: boolean = idx >= 0;
    if (!wasFav && this.favoriteIds.length >= MAX_FAVORITE_APP_IDS) {
      return { ok: false, isFavorite: false, errorMessage: `最多收藏 ${MAX_FAVORITE_APP_IDS} 个应用，请先取消一些再收藏。` };
    }
    const prevIds: Array<string> = this.favoriteIds.slice();
    const prevManualFavs: Array<boolean> = [];
    for (let i = 0; i < this.manualApps.length; i++) {
      prevManualFavs.push(this.manualApps[i].isFavorite);
    }

    const nowFav: boolean = !wasFav;
    if (wasFav) {
      this.favoriteIds.splice(idx, 1);
    } else {
      this.favoriteIds.push(id);
    }
    for (let i = 0; i < this.manualApps.length; i++) {
      if (this.manualApps[i].id === id) {
        this.manualApps[i].isFavorite = nowFav;
      }
    }
    if (!this.persist()) {
      this.favoriteIds = prevIds;
      for (let i = 0; i < this.manualApps.length && i < prevManualFavs.length; i++) {
        this.manualApps[i].isFavorite = prevManualFavs[i];
      }
      return { ok: false, isFavorite: wasFav, errorMessage: '保存收藏失败，已恢复原样，请稍后再试。' };
    }
    return { ok: true, isFavorite: nowFav, errorMessage: '' };
  }

  public toggleFavorite(itemId: string): boolean {
    return this.toggleFavoriteDetailed(itemId).isFavorite;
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
    return SplitTunnelStore.collectExplicitServiceIds(
      this.enabledServiceIds, this.containerDerivedServiceIds, this.appExceptions, this.searchEngine
    );
  }

  /** Keep draft prediction, backup preview and the active routing scope in sync. */
  public static explicitServicesFromSnapshot(snap: SplitEditableSnapshot): Array<string> {
    return SplitTunnelStore.collectExplicitServiceIds(
      Array.isArray(snap.enabledServiceIds) ? snap.enabledServiceIds : [],
      Array.isArray(snap.containerDerivedServiceIds) ? snap.containerDerivedServiceIds : [],
      Array.isArray(snap.appExceptions) ? snap.appExceptions : [],
      SplitTunnelStore.getSharedSearchEngine()
    );
  }

  private static collectExplicitServiceIds(
    manual: Array<string>, derived: Array<string>, exceptions: Array<AppExceptionRecord>, engine: AppSearchEngine
  ): Array<string> {
    const merged: Array<string> = manual.concat(derived);
    for (let i = 0; i < exceptions.length; i++) {
      const ex: AppExceptionRecord = exceptions[i];
      if (ex.policy !== 'force_vpn') {
        continue;
      }
      const cand: AppCatalogCandidate | null = engine.getCandidateById(ex.stableId);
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

    // Unified catalog-driven web carrier check (matches SplitPlainLanguagePresenter & LocalRoutePredictor):
    // recognizes all catalog browsers in ALLOW_LIST, container-only scopes (DroiTong / EasyAbroad),
    // and enforces BYPASS_LIST exclusion honesty for Huawei Browser.
    const webCarriers: CapturedWebCarrierSummary = AppSearchEngine.resolveCapturedWebCarriers(
      this.mode,
      this.mode === SplitTunnelMode.ALLOW_LIST ? this.selectedBundles : [],
      this.mode === SplitTunnelMode.BYPASS_LIST ? this.selectedBundles : []
    );
    const sharedContainerCaptured: boolean = webCarriers.hasAnyWebCarrier;

    // Final effective core routing targets (needed to detect Bug 5 designated_only zero/partial proxy coverage)
    const effectiveExplicitServiceIds: Array<string> = this.getEffectiveExplicitServiceIds();
    const resolvedAllServices: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(
      this.serviceGroupsDoc,
      effectiveExplicitServiceIds
    );
    const totalDesignatedProxyTargets: number = resolvedAllServices.effectiveIds.length +
      this.userProxyDomains.length +
      this.userProxyExactDomains.length;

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
              partialEffective: false,
              layer1Ok: false,
              layer2Ok: this.routingPolicy === 'global_proxy' || (!cand.hasCnOverlapRisk && this.routingPolicy !== 'designated_only'),
              linkedServiceIds: cand.linkedServiceIds.slice(),
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `系统应用层尚未将“${cand.name}”纳入 VPN 范围，当前指定走 VPN 尚未生效。`,
              feasibleActionZh: '将已核验应用纳入仅所选或移出排除列表并确认范围后生效。',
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
              partialEffective: false,
              layer1Ok: true,
              layer2Ok: false,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `核心规则冲突：“${cand.name}”服务器位于国内地址段，当前处于非全部代理模式，仍会将其送回直连（严禁伪造生效或扩大代理整个厂商域）。`,
              feasibleActionZh: '可改用经确认的安全方案：仅所选（纳入已核验指定走 VPN 的应用）+ 全部走 VPN，微信等其余国内应用照常直接上网。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else if (this.routingPolicy === 'designated_only' && totalDesignatedProxyTargets === 0) {
            // Bug 5 fix: designated_only with ZERO selected services/proxy domains routes EVERYTHING direct!
            conflictCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'blocked_designated_only_no_proxy_rules',
              effective: false,
              partialEffective: false,
              layer1Ok: true,
              layer2Ok: false,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `当前处于「只让指定网站用 VPN」模式且未勾选任何网站或代理域名，即使把“${cand.name}”纳入范围，所有访问仍会按默认规则直连，设置尚未生效。`,
              feasibleActionZh: '切换为「自动选择（推荐）」，或在高级设置中勾选需要走 VPN 的网站。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else if (this.routingPolicy === 'designated_only') {
            // Bug 5 fix: designated_only with some services only proxies those selected sites, NOT the whole app!
            conflictCount += 1;
            items.push({
              stableId: cand.stableId,
              name: cand.name,
              category: cand.category,
              policy: ex.policy,
              identityStatus: idStatus,
              verifiedBundleName: verifiedBundle,
              installStateZh: installZh,
              effectiveStatus: 'partial_designated_only_scope',
              effective: false,
              partialEffective: true,
              layer1Ok: true,
              layer2Ok: false,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `当前处于「只让指定网站用 VPN」模式：“${cand.name}”里只有已选的 ${totalDesignatedProxyTargets} 项网站会走 VPN，其余网站仍会直接打开。`,
              feasibleActionZh: '如需自动区分国内外网站，请改为「自动选择（推荐）」；如需全部走 VPN，请改为「所管应用全部用 VPN」。',
              disambiguationNoteZh: cand.disambiguationNoteZh
            });
          } else {
            const verifiedOverride: ServiceDirectOverrideAnalysis | null = cand.linkedServiceIds.length > 0
              ? SmartRoutingRules.analyzeServiceDirectOverrides(
                this.serviceGroupsDoc,
                cand.linkedServiceIds,
                this.userDirectDomains,
                this.userDirectExactDomains
              )
              : null;
            if (verifiedOverride !== null && verifiedOverride.overrideSeverity !== 'none') {
              conflictCount += 1;
              const isFull: boolean = verifiedOverride.overrideSeverity === 'full';
              items.push({
                stableId: cand.stableId,
                name: cand.name,
                category: cand.category,
                policy: ex.policy,
                identityStatus: idStatus,
                verifiedBundleName: verifiedBundle,
                installStateZh: installZh,
                effectiveStatus: isFull ? 'blocked_overridden_by_user_direct' : 'partial_overridden_by_user_direct',
                effective: false,
                partialEffective: !isFull,
                layer1Ok: true,
                layer2Ok: false,
                linkedServiceIds: cand.linkedServiceIds.slice(),
                conflictingDirectDomains: verifiedOverride.conflictingDirectDomains.slice(),
                overriddenRuleDomains: verifiedOverride.overriddenRuleDomains.slice(),
                remainingProxyDomains: verifiedOverride.remainingProxyDomains.slice(),
                reasonZh: isFull
                  ? `这条设置被已有的手动直连规则（${verifiedOverride.conflictingDirectDomains.join('、')}）覆盖，${cand.name} 相关域名仍会直接打开。`
                  : `只有部分网站使用 VPN：你手动设为直连的 ${verifiedOverride.conflictingDirectDomains.join('、')} 优先级更高，其余（如 ${verifiedOverride.remainingProxyDomains.slice(0, 2).join('、')}）才走 VPN。`,
                feasibleActionZh: '可查看冲突并保留手动直连，或在确认后移除冲突的手动直连域名。',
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
                partialEffective: false,
                layer1Ok: true,
                layer2Ok: true,
                linkedServiceIds: cand.linkedServiceIds.slice(),
                conflictingDirectDomains: [],
                overriddenRuleDomains: [],
                remainingProxyDomains: [],
                reasonZh: `应用层与核心规则均已就绪：“${cand.name}”将按当前规则经代理转发。`,
                feasibleActionZh: '',
                disambiguationNoteZh: cand.disambiguationNoteZh
              });
            }
          }
        } else if (cand.linkedServiceIds.length > 0) {
          const itemTargetPid: string = this.getAppTargetProfileId(ex.stableId);
          const itemTargetName: string = this.getAppTargetProfileName(ex.stableId);
          if (!sharedContainerCaptured) {
            conflictCount += 1;
            const excludedByBypass: boolean = this.mode === SplitTunnelMode.BYPASS_LIST;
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
              partialEffective: false,
              layer1Ok: false,
              layer2Ok: true,
              linkedServiceIds: cand.linkedServiceIds.slice(),
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: excludedByBypass
                ? `当前“排除所选应用”已将全部已收录浏览器和兼容容器排除在外，${cand.name} 对应网站流量不会进入隧道，设置尚未生效。`
                : `当前未将浏览器或兼容容器纳入管理范围，${cand.name} 对应网站流量不会进入隧道，设置尚未生效。`,
              feasibleActionZh: excludedByBypass
                ? '将需要使用的浏览器或兼容容器移出排除列表，即可让对应网站走 VPN。'
                : '将浏览器或兼容容器纳入管理范围，即可让对应网站规则生效。',
              disambiguationNoteZh: cand.disambiguationNoteZh,
              targetProfileId: itemTargetPid,
              targetProfileName: itemTargetName
            });
          } else {
            // Check whether higher-priority userDirectDomains or userDirectExactDomains override this service!
            const overrideCheck: ServiceDirectOverrideAnalysis = SmartRoutingRules.analyzeServiceDirectOverrides(
              this.serviceGroupsDoc,
              cand.linkedServiceIds,
              this.userDirectDomains,
              this.userDirectExactDomains
            );
            if (overrideCheck.overrideSeverity === 'full') {
              conflictCount += 1;
              items.push({
                stableId: cand.stableId,
                name: cand.name,
                category: cand.category,
                policy: ex.policy,
                identityStatus: idStatus,
                verifiedBundleName: '',
                installStateZh: installZh,
                effectiveStatus: 'blocked_overridden_by_user_direct',
                effective: false,
                partialEffective: false,
                layer1Ok: true,
                layer2Ok: false,
                linkedServiceIds: cand.linkedServiceIds.slice(),
                conflictingDirectDomains: overrideCheck.conflictingDirectDomains.slice(),
                overriddenRuleDomains: overrideCheck.overriddenRuleDomains.slice(),
                remainingProxyDomains: [],
                reasonZh: `这条设置被已有的手动直连规则（${overrideCheck.conflictingDirectDomains.join('、')}）完全覆盖，${cand.name} 相关网站仍会直接打开，设置尚未生效。`,
                feasibleActionZh: '可查看冲突并保持原手动直连规则，或在确认后移除冲突的手动直连域名。',
                disambiguationNoteZh: cand.disambiguationNoteZh,
                targetProfileId: itemTargetPid,
                targetProfileName: itemTargetName
              });
            } else if (overrideCheck.overrideSeverity === 'partial') {
              conflictCount += 1;
              items.push({
                stableId: cand.stableId,
                name: cand.name,
                category: cand.category,
                policy: ex.policy,
                identityStatus: idStatus,
                verifiedBundleName: '',
                installStateZh: installZh,
                effectiveStatus: 'partial_overridden_by_user_direct',
                effective: false,
                partialEffective: true,
                layer1Ok: true,
                layer2Ok: false,
                linkedServiceIds: cand.linkedServiceIds.slice(),
                conflictingDirectDomains: overrideCheck.conflictingDirectDomains.slice(),
                overriddenRuleDomains: overrideCheck.overriddenRuleDomains.slice(),
                remainingProxyDomains: overrideCheck.remainingProxyDomains.slice(),
                reasonZh: `只有部分网站使用 VPN：你手动设为直连的 ${overrideCheck.conflictingDirectDomains.join('、')} 优先级更高，对应网站仍会直接打开，其余（如 ${overrideCheck.remainingProxyDomains.slice(0, 2).join('、')}）才走 VPN。`,
                feasibleActionZh: '可查看冲突并保留手动直连，或在确认后移除冲突的手动直连域名让全部对应网站走 VPN。',
                disambiguationNoteZh: cand.disambiguationNoteZh,
                targetProfileId: itemTargetPid,
                targetProfileName: itemTargetName
              });
            } else if (
              this.mode === SplitTunnelMode.BYPASS_LIST &&
              webCarriers.excludedBrowserBundles.length > 0
            ) {
              // Partial web-carrier exclusion in BYPASS_LIST (e.g. Huawei Browser excluded while Quark/UC/QQ/DroiTong/EasyAbroad remain active):
              // NEVER claim Huawei Browser took effect, and honestly surface remaining unexcluded carriers!
              conflictCount += 1;
              const nodeOverride: DedicatedNodeProxyOverride | null = this.analyzeDedicatedNodeProxyOverride(cand.linkedServiceIds);
              const nodeSuffixZh: string = nodeOverride !== null
                ? `。手动设为走 VPN 的网站（${nodeOverride.analysis.conflictingDirectDomains.join('、')}）仍走主节点，移除相应手动规则后才会使用专用节点`
                : (itemTargetName.length > 0 ? `，并指定通过「${itemTargetName}」联网` : '');
              const excludedNames: string = webCarriers.excludedBrowserNames !== undefined &&
                webCarriers.excludedBrowserNames.length > 0
                ? webCarriers.excludedBrowserNames.join('、')
                : '华为浏览器';
              const remainingNames: string = webCarriers.capturedBrowserNames
                .concat(webCarriers.capturedContainerNames)
                .slice(0, 4)
                .join('、');
              items.push({
                stableId: cand.stableId,
                name: cand.name,
                category: cand.category,
                policy: ex.policy,
                identityStatus: idStatus,
                verifiedBundleName: '',
                installStateZh: installZh,
                effectiveStatus: 'partial_web_carriers_excluded_in_bypass',
                effective: false,
                partialEffective: true,
                layer1Ok: true,
                layer2Ok: nodeOverride === null,
                linkedServiceIds: cand.linkedServiceIds.slice(),
                conflictingDirectDomains: nodeOverride !== null ? nodeOverride.analysis.conflictingDirectDomains.slice() : [],
                overriddenRuleDomains: nodeOverride !== null ? nodeOverride.analysis.overriddenRuleDomains.slice() : [],
                remainingProxyDomains: nodeOverride !== null ? nodeOverride.analysis.remainingProxyDomains.slice() : [],
                reasonZh: `已将${excludedNames}排除在外（其中的 ${cand.name} 网站不会走 VPN），但其余未排除的浏览器或容器（如 ${remainingNames}）里的对应网站会按规则走 VPN${nodeSuffixZh}。`,
                feasibleActionZh: !webCarriers.hasDefaultBrowser
                  ? '若你使用华为浏览器访问该网站，可将其移出排除列表；若使用未排除的浏览器或容器则可直接生效。'
                  : '若你使用已排除的浏览器访问该网站，可将其移出排除列表。',
                disambiguationNoteZh: cand.disambiguationNoteZh,
                targetProfileId: itemTargetPid,
                targetProfileName: itemTargetName
              });
            } else {
              effectiveCount += 1;
              const nodeSuffixZh: string = itemTargetName.length > 0
                ? `，并指定通过「${itemTargetName}」联网`
                : '';
              let carrierReasonZh: string = `独立服务规则已就绪（经华为浏览器）：仅影响浏览器里的 ${cand.name} 网站${nodeSuffixZh}，不影响独立的 ${cand.name} 应用。`;
              if (this.mode === SplitTunnelMode.ALLOW_LIST && !webCarriers.hasBrowser && webCarriers.hasContainerHost) {
                carrierReasonZh = `独立服务规则已就绪（经已选容器 ${webCarriers.capturedContainerNames.join('、')}）：仅影响所选容器内的 ${cand.name} 对应连接${nodeSuffixZh}，不影响其他普通应用。`;
              } else if (this.mode === SplitTunnelMode.ALLOW_LIST && webCarriers.hasBrowser && !webCarriers.hasContainerHost) {
                carrierReasonZh = `独立服务规则已就绪（经${webCarriers.capturedBrowserNames.join('、')}）：仅影响已选浏览器里的 ${cand.name} 网站${nodeSuffixZh}，不影响独立的 ${cand.name} 应用。`;
              } else if (this.mode === SplitTunnelMode.ALLOW_LIST && webCarriers.hasBrowser && webCarriers.hasContainerHost) {
                const names: string = webCarriers.capturedBrowserNames.concat(webCarriers.capturedContainerNames).join('、');
                carrierReasonZh = `独立服务规则已就绪（经${names}）：仅影响已选范围里的 ${cand.name} 对应连接${nodeSuffixZh}，不影响未选中的其他应用。`;
              } else if (this.mode === SplitTunnelMode.BYPASS_LIST) {
                carrierReasonZh = `独立服务规则已就绪（除已排除应用外的其余应用）：未排除的浏览器与容器访问 ${cand.name} 对应域名时将按此规则走代理${nodeSuffixZh}，已排除应用保持直连。`;
              } else if (this.mode === SplitTunnelMode.ALL_APPS) {
                carrierReasonZh = `独立服务规则已就绪（全应用模式）：手机上所有应用访问 ${cand.name} 对应域名时都会按此规则走代理${nodeSuffixZh}。`;
              }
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
                partialEffective: false,
                layer1Ok: true,
                layer2Ok: true,
                linkedServiceIds: cand.linkedServiceIds.slice(),
                conflictingDirectDomains: [],
                overriddenRuleDomains: [],
                remainingProxyDomains: [],
                reasonZh: carrierReasonZh,
                feasibleActionZh: '',
                disambiguationNoteZh: cand.disambiguationNoteZh,
                targetProfileId: itemTargetPid,
                targetProfileName: itemTargetName
              });
            }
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
            partialEffective: false,
            layer1Ok: false,
            layer2Ok: false,
            linkedServiceIds: [],
            conflictingDirectDomains: [],
            overriddenRuleDomains: [],
            remainingProxyDomains: [],
            reasonZh: `暂时无法识别“${cand.name}”，设置还没生效（绝不猜测 Android 包名，也不强制代理整个厂商域名）。`,
            feasibleActionZh: '待官方目录更新或真机核验真实鸿蒙身份后自动生效；如需访问网页版，可在高级设置中按域名配置。',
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
              partialEffective: false,
              layer1Ok: true,
              layer2Ok: true,
              linkedServiceIds: [],
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `“${cand.name}”已排除在 VPN 之外，将直接上网。`,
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
              partialEffective: false,
              layer1Ok: false,
              layer2Ok: cand.hasCnOverlapRisk && this.routingPolicy !== 'global_proxy',
              linkedServiceIds: [],
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `当前处于「手机上全部应用」模式，无法单独把“${cand.name}”排除出 VPN，设置尚未生效。`,
              feasibleActionZh: '可切换为「排除所选应用」并将已核验的直连应用加入排除列表（需确认）。',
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
              partialEffective: false,
              layer1Ok: false,
              layer2Ok: false,
              linkedServiceIds: [],
              conflictingDirectDomains: [],
              overriddenRuleDomains: [],
              remainingProxyDomains: [],
              reasonZh: `尚未将“${cand.name}”排除出 VPN 范围，请从仅所选列表移出或加入排除列表。`,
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
            partialEffective: false,
            layer1Ok: false,
            layer2Ok: cand.hasCnOverlapRisk && this.routingPolicy !== 'global_proxy',
            linkedServiceIds: [],
            conflictingDirectDomains: [],
            overriddenRuleDomains: [],
            remainingProxyDomains: [],
            reasonZh: `暂时无法识别“${cand.name}”，设置还没生效。`,
            feasibleActionZh: '待真实鸿蒙应用身份核验后自动绑定系统排除列表。',
            disambiguationNoteZh: cand.disambiguationNoteZh
          });
        }
      }
    }

    // Manual "走 VPN" website rules (Priority 2) are compiled BEFORE per-service dedicated-node rules
    // (Priority 4) for both route and DNS. A dedicated node that looks "生效" while e.g. linkedin.com
    // is manually pinned to the primary node would be a lie, so downgrade it to an explicit conflict
    // (precedence itself is intentionally preserved: the user's manual rule keeps winning).
    for (let i = 0; i < items.length; i++) {
      const it: AppExceptionAuditItem = items[i];
      if (!it.effective || it.policy !== 'force_vpn' || it.linkedServiceIds.length === 0) {
        continue;
      }
      const nodeOverride: DedicatedNodeProxyOverride | null = this.analyzeDedicatedNodeProxyOverride(it.linkedServiceIds);
      if (nodeOverride === null) {
        continue;
      }
      const isFullNodeOverride: boolean = nodeOverride.analysis.overrideSeverity === 'full';
      const conflictZh: string = nodeOverride.analysis.conflictingDirectDomains.join('、');
      const nodeZh: string = nodeOverride.nodeNames.join('、');
      effectiveCount -= 1;
      conflictCount += 1;
      it.effective = false;
      it.partialEffective = !isFullNodeOverride;
      it.layer2Ok = false;
      it.effectiveStatus = isFullNodeOverride
        ? 'blocked_node_overridden_by_user_proxy'
        : 'partial_node_overridden_by_user_proxy';
      it.conflictingDirectDomains = nodeOverride.analysis.conflictingDirectDomains.slice();
      it.overriddenRuleDomains = nodeOverride.analysis.overriddenRuleDomains.slice();
      it.remainingProxyDomains = nodeOverride.analysis.remainingProxyDomains.slice();
      it.reasonZh = isFullNodeOverride
        ? `专用节点「${nodeZh}」尚未生效：你手动设为走 VPN 的 ${conflictZh} 优先级更高，${it.name} 对应网站及其域名解析仍走当前主节点。`
        : `专用节点「${nodeZh}」只对部分网站生效：你手动设为走 VPN 的 ${conflictZh} 优先级更高，这些网站及其域名解析仍走当前主节点，其余（如 ${nodeOverride.analysis.remainingProxyDomains.slice(0, 2).join('、')}）才走专用节点。`;
      it.feasibleActionZh = '可保留手动走 VPN 规则（继续使用主节点），或在「手动指定网站」里移除上述网站后让专用节点接管。';
    }

    const canOfferAllow: boolean = hasCnOverlapConflict && feasibleAllowSet.length > 0;
    const canOfferBypass: boolean = hasAllAppsDirectConflict && feasibleBypassSet.length > 0;

    let summaryZh: string = '当前未配置单独应用规则，按默认分流规则自动联网。';
    if (items.length > 0) {
      summaryZh = `共 ${items.length} 项单独设置：可生效 ${effectiveCount} 项，存在冲突 ${conflictCount} 项，暂无法识别 ${unverifiedCount} 项。`;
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
    const serviceNodeBindings: Array<AppServiceNodeBinding> = this.getServiceNodeBindings();
    const rawServiceNodeBindingKeys: Array<string> = this.getRawServiceNodeBindingKeys();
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
          serviceNodeBindings: serviceNodeBindings,
          rawServiceNodeBindingKeys: rawServiceNodeBindingKeys,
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
          serviceNodeBindings: serviceNodeBindings,
          rawServiceNodeBindingKeys: rawServiceNodeBindingKeys,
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
        userDirectExactDomains: this.userDirectExactDomains.slice(),
        userProxyExactDomains: this.userProxyExactDomains.slice(),
        serviceNodeBindings: serviceNodeBindings,
        rawServiceNodeBindingKeys: rawServiceNodeBindingKeys,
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

    let allTrustedCatalogKnown: boolean = this.mode === SplitTunnelMode.ALLOW_LIST &&
      validation.trustedApplications.length > 0;
    if (allTrustedCatalogKnown) {
      for (let i = 0; i < validation.trustedApplications.length; i++) {
        if (!AppSearchEngine.isKnownCatalogBundleName(validation.trustedApplications[i])) {
          allTrustedCatalogKnown = false;
          break;
        }
      }
    }
    const manualPresetActive: boolean = allTrustedCatalogKnown && this.manualPresetSelections.length > 0;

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
        userDirectExactDomains: this.userDirectExactDomains.slice(),
        userProxyExactDomains: this.userProxyExactDomains.slice(),
        serviceNodeBindings: serviceNodeBindings,
        rawServiceNodeBindingKeys: rawServiceNodeBindingKeys,
        manualPresetSelectionActive: manualPresetActive,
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
      userDirectExactDomains: this.userDirectExactDomains.slice(),
      userProxyExactDomains: this.userProxyExactDomains.slice(),
      serviceNodeBindings: serviceNodeBindings,
      rawServiceNodeBindingKeys: rawServiceNodeBindingKeys,
      manualPresetSelectionActive: manualPresetActive,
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
      this.userDirectDomains,
      this.getRawServiceNodeBindingKeys(),
      this.userProxyExactDomains,
      this.userDirectExactDomains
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
      this.confirmedManualEnabledServiceIds = [];
      this.confirmedContainerDerivedServiceIds = [];
      this.confirmedAppExceptionsSnapshot = [];
      this.confirmedServiceNodeOverridesSnapshot = [];
      this.confirmedPreSafePlanScopeSnapshot = null;
      return;
    }
    if (this.confirmedScopeSnapshot === null) {
      return;
    }
    const diff: ScopeExpansionDiff = SplitScopeFingerprint.compareAgainstBaseline(this.confirmedScopeSnapshot, candidate);
    if (diff.isStrictlyNarrowerOrEqual && candidate.mode === this.confirmedScopeSnapshot.mode) {
      this.confirmedScopeSnapshot = this.cloneScope(candidate);
      this.confirmedScopeFingerprint = diff.fingerprint;
      this.confirmedManualEnabledServiceIds = this.enabledServiceIds.slice();
      this.confirmedContainerDerivedServiceIds = this.containerDerivedServiceIds.slice();
      this.confirmedAppExceptionsSnapshot = this.cloneAppExceptions(this.appExceptions);
      this.confirmedServiceNodeOverridesSnapshot = this.cloneServiceNodeOverrides(this.serviceNodeOverrides);
      this.confirmedPreSafePlanScopeSnapshot = this.getPreSafePlanScopeSnapshot();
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

  private subtractExceptionDerivedServiceIds(
    mergedServiceIds: Array<string>,
    exceptions: Array<AppExceptionRecord>
  ): Array<string> {
    const derivedSet: Set<string> = new Set<string>();
    for (let i = 0; i < exceptions.length; i++) {
      if (exceptions[i].policy !== 'force_vpn') {
        continue;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(exceptions[i].stableId);
      if (cand !== null) {
        for (let j = 0; j < cand.linkedServiceIds.length; j++) {
          derivedSet.add(cand.linkedServiceIds[j]);
        }
      }
    }
    const manualOnly: Array<string> = [];
    for (let i = 0; i < mergedServiceIds.length; i++) {
      if (!derivedSet.has(mergedServiceIds[i])) {
        manualOnly.push(mergedServiceIds[i]);
      }
    }
    return SplitScopeFingerprint.normalizeSortedUnique(manualOnly, false);
  }

  private sanitizePreSafePlanSnapshot(raw: PreSafePlanScopeSnapshot | null | undefined): PreSafePlanScopeSnapshot | null {
    if (raw === undefined || raw === null) {
      return null;
    }
    const mode: SplitTunnelMode = (
      raw.mode === SplitTunnelMode.ALLOW_LIST ||
      raw.mode === SplitTunnelMode.BYPASS_LIST ||
      raw.mode === SplitTunnelMode.ALL_APPS
    ) ? raw.mode : SplitTunnelMode.ALLOW_LIST;
    const policy: RoutingFallbackPolicy = (
      raw.routingPolicy === 'designated_only' ||
      raw.routingPolicy === 'overseas_proxy' ||
      raw.routingPolicy === 'global_proxy'
    ) ? raw.routingPolicy : 'overseas_proxy';
    return {
      mode: mode,
      selectedBundles: Array.isArray(raw.selectedBundles)
        ? VpnConfigRules.normalizeBundleList(raw.selectedBundles)
        : [DEFAULT_CONSERVATIVE_BUNDLE],
      routingPolicy: policy,
      reasonAppStableId: typeof raw.reasonAppStableId === 'string' ? raw.reasonAppStableId : '',
      reasonAppName: typeof raw.reasonAppName === 'string' ? raw.reasonAppName : '',
      savedAtMs: typeof raw.savedAtMs === 'number' ? raw.savedAtMs : Date.now()
    };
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
        const cleanPid: string = r.policy === 'force_vpn' && typeof r.targetProfileId === 'string'
          ? r.targetProfileId.trim().substring(0, 80)
          : '';
        const cleanPName: string = cleanPid.length > 0 && typeof r.targetProfileNameHint === 'string'
          ? r.targetProfileNameHint.trim().replace(/[\r\n\t]+/g, ' ').substring(0, 48)
          : '';
        out.push({
          stableId: r.stableId,
          policy: r.policy,
          updatedAtMs: typeof r.updatedAtMs === 'number' ? r.updatedAtMs : Date.now(),
          addedToAllowListByException: r.addedToAllowListByException === true,
          addedToBypassListByException: r.addedToBypassListByException === true,
          targetProfileId: cleanPid,
          targetProfileNameHint: cleanPName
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
        updatedAtMs: src[i].updatedAtMs,
        addedToAllowListByException: src[i].addedToAllowListByException === true,
        addedToBypassListByException: src[i].addedToBypassListByException === true,
        targetProfileId: typeof src[i].targetProfileId === 'string' ? src[i].targetProfileId : '',
        targetProfileNameHint: typeof src[i].targetProfileNameHint === 'string' ? src[i].targetProfileNameHint : ''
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
    return SplitScopeFingerprint.normalizeScope(s);
  }

  private sanitizeServiceNodeOverrides(raw: Array<LegacyCompatibleServiceNodeOverrideInput>): Array<ServiceNodeOverrideRecord> {
    return SplitTunnelStore.normalizeServiceNodeOverrides(raw);
  }

  private cloneServiceNodeOverrides(src: Array<ServiceNodeOverrideRecord>): Array<ServiceNodeOverrideRecord> {
    const out: Array<ServiceNodeOverrideRecord> = [];
    for (let i = 0; i < src.length; i++) {
      out.push({
        serviceId: src[i].serviceId,
        profileId: src[i].profileId,
        profileNameHint: src[i].profileNameHint,
        updatedAtMs: src[i].updatedAtMs
      });
    }
    return out;
  }

  private seedServiceNodeOverridesFromExceptions(exceptions: Array<AppExceptionRecord>): Array<ServiceNodeOverrideRecord> {
    const sorted: Array<AppExceptionRecord> = exceptions.slice();
    sorted.sort((a: AppExceptionRecord, b: AppExceptionRecord) => b.updatedAtMs - a.updatedAtMs);
    const out: Array<ServiceNodeOverrideRecord> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < sorted.length; i++) {
      const ex: AppExceptionRecord = sorted[i];
      if (ex.policy !== 'force_vpn') {
        continue;
      }
      const pid: string = typeof ex.targetProfileId === 'string' ? ex.targetProfileId.trim() : '';
      if (pid.length === 0) {
        continue;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateById(ex.stableId);
      if (cand === null || cand.linkedServiceIds.length === 0) {
        continue;
      }
      const pName: string = typeof ex.targetProfileNameHint === 'string' && ex.targetProfileNameHint.trim().length > 0
        ? ex.targetProfileNameHint.trim()
        : pid;
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        const sid: string = cand.linkedServiceIds[j];
        if (!seen.has(sid)) {
          seen.add(sid);
          out.push({
            serviceId: sid,
            profileId: pid,
            profileNameHint: pName,
            updatedAtMs: ex.updatedAtMs
          });
        }
      }
    }
    return out;
  }

  /**
   * Captures a deep snapshot of all editable split-tunnel settings so the UI can cleanly
   * revert pending unapplied draft edits back to the currently running session's applied config.
   */
  public captureEditableSnapshot(): SplitEditableSnapshot {
    return {
      simpleSmartOrigin: this.copySimpleSmartOrigin(this.simpleSmartOrigin),
      mode: this.mode,
      selectedBundles: this.selectedBundles.slice(),
      routingPolicy: this.routingPolicy,
      enabledServiceIds: this.enabledServiceIds.slice(),
      containerDerivedServiceIds: this.containerDerivedServiceIds.slice(),
      userDirectDomains: this.userDirectDomains.slice(),
      userProxyDomains: this.userProxyDomains.slice(),
      userDirectExactDomains: this.userDirectExactDomains.slice(),
      userProxyExactDomains: this.userProxyExactDomains.slice(),
      appExceptions: this.cloneAppExceptions(this.appExceptions),
      serviceNodeOverrides: this.cloneServiceNodeOverrides(this.serviceNodeOverrides),
      confirmedScopeFingerprint: this.confirmedScopeFingerprint,
      confirmedScopeSnapshot: this.confirmedScopeSnapshot !== null ? this.cloneScope(this.confirmedScopeSnapshot) : null,
      confirmedManualEnabledServiceIds: this.confirmedManualEnabledServiceIds.slice(),
      confirmedContainerDerivedServiceIds: this.confirmedContainerDerivedServiceIds.slice(),
      confirmedAppExceptionsSnapshot: this.cloneAppExceptions(this.confirmedAppExceptionsSnapshot),
      confirmedServiceNodeOverridesSnapshot: this.cloneServiceNodeOverrides(this.confirmedServiceNodeOverridesSnapshot),
      preSafePlanScopeSnapshot: this.getPreSafePlanScopeSnapshot(),
      confirmedPreSafePlanScopeSnapshot: this.sanitizePreSafePlanSnapshot(this.confirmedPreSafePlanScopeSnapshot),
      preferredContainerHosts: this.preferredContainerHosts.slice(),
      preferredContainerServiceIds: this.preferredContainerServiceIds.slice(),
      manualPresetSelections: this.cloneManualPresetSelections(this.manualPresetSelections)
    };
  }

  private applyEditableSnapshotInMemory(snap: SplitEditableSnapshot): void {
    this.mode = snap.mode;
    this.selectedBundles = snap.selectedBundles.slice();
    this.routingPolicy = snap.routingPolicy;
    this.enabledServiceIds = snap.enabledServiceIds.slice();
    this.containerDerivedServiceIds = Array.isArray(snap.containerDerivedServiceIds)
      ? SplitScopeFingerprint.normalizeSortedUnique(snap.containerDerivedServiceIds, false)
      : [];
    this.userDirectDomains = snap.userDirectDomains.slice();
    this.userProxyDomains = snap.userProxyDomains.slice();
    this.userDirectExactDomains = Array.isArray(snap.userDirectExactDomains)
      ? SplitScopeFingerprint.normalizeSortedUnique(snap.userDirectExactDomains, true)
      : [];
    this.userProxyExactDomains = Array.isArray(snap.userProxyExactDomains)
      ? SplitScopeFingerprint.normalizeSortedUnique(snap.userProxyExactDomains, true)
      : [];
    this.appExceptions = this.cloneAppExceptions(snap.appExceptions);
    const normalizedIncomingOverrides: Array<ServiceNodeOverrideRecord> = Array.isArray(snap.serviceNodeOverrides)
      ? this.sanitizeServiceNodeOverrides(snap.serviceNodeOverrides)
      : [];
    this.serviceNodeOverrides = normalizedIncomingOverrides.length > 0 || Array.isArray(snap.serviceNodeOverrides)
      ? normalizedIncomingOverrides
      : this.seedServiceNodeOverridesFromExceptions(this.appExceptions);
    this.syncDerivedExceptionSummaries();
    this.confirmedScopeFingerprint = snap.confirmedScopeFingerprint;
    this.confirmedScopeSnapshot = snap.confirmedScopeSnapshot !== null ? this.cloneScope(snap.confirmedScopeSnapshot) : null;
    this.confirmedManualEnabledServiceIds = Array.isArray(snap.confirmedManualEnabledServiceIds)
      ? snap.confirmedManualEnabledServiceIds.slice()
      : [];
    this.confirmedContainerDerivedServiceIds = Array.isArray(snap.confirmedContainerDerivedServiceIds)
      ? SplitScopeFingerprint.normalizeSortedUnique(snap.confirmedContainerDerivedServiceIds, false)
      : [];
    this.confirmedAppExceptionsSnapshot = this.cloneAppExceptions(snap.confirmedAppExceptionsSnapshot);
    this.confirmedServiceNodeOverridesSnapshot = Array.isArray(snap.confirmedServiceNodeOverridesSnapshot)
      ? this.sanitizeServiceNodeOverrides(snap.confirmedServiceNodeOverridesSnapshot)
      : this.seedServiceNodeOverridesFromExceptions(this.confirmedAppExceptionsSnapshot);
    this.preSafePlanScopeSnapshot = this.sanitizePreSafePlanSnapshot(snap.preSafePlanScopeSnapshot);
    this.confirmedPreSafePlanScopeSnapshot = this.sanitizePreSafePlanSnapshot(snap.confirmedPreSafePlanScopeSnapshot);
    this.simpleSmartOrigin = this.hasConfirmedSmartScope() ? this.copySimpleSmartOrigin(snap.simpleSmartOrigin) : null;
    if (Array.isArray(snap.preferredContainerHosts)) {
      this.preferredContainerHosts = this.sanitizeContainerHosts(snap.preferredContainerHosts);
    }
    if (Array.isArray(snap.preferredContainerServiceIds)) {
      this.preferredContainerServiceIds = SplitScopeFingerprint.normalizeSortedUnique(snap.preferredContainerServiceIds, false);
    }
    if (Array.isArray(snap.manualPresetSelections)) {
      this.manualPresetSelections = this.sanitizeManualPresetSelections(snap.manualPresetSelections);
    } else {
      this.syncManualPresetRecordsToSelectedBundles();
    }
  }

  /**
   * Restores editable split-tunnel settings from a previously captured running-session snapshot
   * without losing confirmed authorization boundaries or altering unrelated metadata.
   */
  public restoreEditableSnapshot(snap: SplitEditableSnapshot): boolean {
    const prevSnap: SplitEditableSnapshot = this.captureEditableSnapshot();
    this.applyEditableSnapshotInMemory(snap);
    if (!this.persist()) {
      this.applyEditableSnapshotInMemory(prevSnap);
      return false;
    }
    return true;
  }

  private upsertManualPresetSelectionRecord(cand: AppCatalogCandidate, exactBundle: string): void {
    const now: number = Date.now();
    for (let i = 0; i < this.manualPresetSelections.length; i++) {
      if (this.manualPresetSelections[i].bundleName === exactBundle) {
        this.manualPresetSelections[i] = {
          stableId: cand.stableId,
          bundleName: exactBundle,
          displayName: cand.name,
          evidenceLevel: cand.evidenceLevel ?? '目录预设',
          selectedAtMs: now
        };
        return;
      }
    }
    this.manualPresetSelections.push({
      stableId: cand.stableId,
      bundleName: exactBundle,
      displayName: cand.name,
      evidenceLevel: cand.evidenceLevel ?? '目录预设',
      selectedAtMs: now
    });
  }

  private removeManualPresetSelectionRecord(exactBundle: string): void {
    for (let i = this.manualPresetSelections.length - 1; i >= 0; i--) {
      if (this.manualPresetSelections[i].bundleName === exactBundle) {
        this.manualPresetSelections.splice(i, 1);
      }
    }
  }

  private syncManualPresetRecordsToSelectedBundles(): void {
    if (this.mode !== SplitTunnelMode.ALLOW_LIST) {
      this.manualPresetSelections = [];
      return;
    }
    const kept: Array<ManualPresetSelectionRecord> = [];
    for (let i = 0; i < this.manualPresetSelections.length; i++) {
      const rec: ManualPresetSelectionRecord = this.manualPresetSelections[i];
      if (this.selectedBundles.indexOf(rec.bundleName) >= 0) {
        kept.push({
          stableId: rec.stableId,
          bundleName: rec.bundleName,
          displayName: rec.displayName,
          evidenceLevel: rec.evidenceLevel,
          selectedAtMs: rec.selectedAtMs
        });
      }
    }
    this.manualPresetSelections = kept;
  }

  private sanitizeManualPresetSelections(raw: Array<ManualPresetSelectionRecord>): Array<ManualPresetSelectionRecord> {
    const out: Array<ManualPresetSelectionRecord> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < raw.length; i++) {
      const r: ManualPresetSelectionRecord = raw[i];
      const exactBundle: string = typeof r.bundleName === 'string' ? r.bundleName.trim() : '';
      if (exactBundle.length === 0 || seen.has(exactBundle) || !AppSearchEngine.isKnownCatalogBundleName(exactBundle)) {
        continue;
      }
      const cand: AppCatalogCandidate | null = this.searchEngine.getCandidateByPresetBundleName(exactBundle);
      if (cand === null) {
        continue;
      }
      seen.add(exactBundle);
      out.push({
        stableId: cand.stableId,
        bundleName: exactBundle,
        displayName: cand.name,
        evidenceLevel: cand.evidenceLevel ?? '目录预设',
        selectedAtMs: typeof r.selectedAtMs === 'number' ? r.selectedAtMs : Date.now()
      });
    }
    return out;
  }

  private cloneManualPresetSelections(src: Array<ManualPresetSelectionRecord>): Array<ManualPresetSelectionRecord> {
    const out: Array<ManualPresetSelectionRecord> = [];
    for (let i = 0; i < src.length; i++) {
      out.push({
        stableId: src[i].stableId,
        bundleName: src[i].bundleName,
        displayName: src[i].displayName,
        evidenceLevel: src[i].evidenceLevel,
        selectedAtMs: src[i].selectedAtMs
      });
    }
    return out;
  }

  private sanitizeEditableSnapshot(raw: SplitEditableSnapshot): SplitEditableSnapshot {
    const mode: SplitTunnelMode = (
      raw.mode === SplitTunnelMode.ALLOW_LIST ||
      raw.mode === SplitTunnelMode.BYPASS_LIST ||
      raw.mode === SplitTunnelMode.ALL_APPS
    ) ? raw.mode : SplitTunnelMode.ALLOW_LIST;
    const policy: RoutingFallbackPolicy = (
      raw.routingPolicy === 'designated_only' ||
      raw.routingPolicy === 'overseas_proxy' ||
      raw.routingPolicy === 'global_proxy'
    ) ? raw.routingPolicy : 'overseas_proxy';
    const cleanExceptions: Array<AppExceptionRecord> = Array.isArray(raw.appExceptions)
      ? this.sanitizeAppExceptions(raw.appExceptions)
      : [];
    const cleanConfirmedExceptions: Array<AppExceptionRecord> = Array.isArray(raw.confirmedAppExceptionsSnapshot)
      ? this.sanitizeAppExceptions(raw.confirmedAppExceptionsSnapshot)
      : [];
    return {
      mode: mode,
      selectedBundles: Array.isArray(raw.selectedBundles)
        ? VpnConfigRules.normalizeBundleList(raw.selectedBundles)
        : [DEFAULT_CONSERVATIVE_BUNDLE],
      routingPolicy: policy,
      enabledServiceIds: Array.isArray(raw.enabledServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.enabledServiceIds, false)
        : [],
      containerDerivedServiceIds: Array.isArray(raw.containerDerivedServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.containerDerivedServiceIds, false)
        : [],
      userDirectDomains: Array.isArray(raw.userDirectDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.userDirectDomains, true)
        : [],
      userProxyDomains: Array.isArray(raw.userProxyDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.userProxyDomains, true)
        : [],
      userDirectExactDomains: Array.isArray(raw.userDirectExactDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.userDirectExactDomains, true)
        : [],
      userProxyExactDomains: Array.isArray(raw.userProxyExactDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.userProxyExactDomains, true)
        : [],
      appExceptions: cleanExceptions,
      serviceNodeOverrides: Array.isArray(raw.serviceNodeOverrides)
        ? this.sanitizeServiceNodeOverrides(raw.serviceNodeOverrides)
        : this.seedServiceNodeOverridesFromExceptions(cleanExceptions),
      confirmedScopeFingerprint: typeof raw.confirmedScopeFingerprint === 'string' ? raw.confirmedScopeFingerprint : '',
      confirmedScopeSnapshot: raw.confirmedScopeSnapshot !== undefined && raw.confirmedScopeSnapshot !== null
        ? this.cloneScope(raw.confirmedScopeSnapshot)
        : null,
      confirmedManualEnabledServiceIds: Array.isArray(raw.confirmedManualEnabledServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.confirmedManualEnabledServiceIds, false)
        : [],
      confirmedContainerDerivedServiceIds: Array.isArray(raw.confirmedContainerDerivedServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.confirmedContainerDerivedServiceIds, false)
        : [],
      confirmedAppExceptionsSnapshot: cleanConfirmedExceptions,
      confirmedServiceNodeOverridesSnapshot: Array.isArray(raw.confirmedServiceNodeOverridesSnapshot)
        ? this.sanitizeServiceNodeOverrides(raw.confirmedServiceNodeOverridesSnapshot)
        : this.seedServiceNodeOverridesFromExceptions(cleanConfirmedExceptions),
      preSafePlanScopeSnapshot: this.sanitizePreSafePlanSnapshot(raw.preSafePlanScopeSnapshot),
      confirmedPreSafePlanScopeSnapshot: this.sanitizePreSafePlanSnapshot(raw.confirmedPreSafePlanScopeSnapshot),
      simpleSmartOrigin: this.copySimpleSmartOrigin(raw.simpleSmartOrigin),
      preferredContainerHosts: Array.isArray(raw.preferredContainerHosts)
        ? this.sanitizeContainerHosts(raw.preferredContainerHosts)
        : [],
      preferredContainerServiceIds: Array.isArray(raw.preferredContainerServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.preferredContainerServiceIds, false)
        : [],
      manualPresetSelections: Array.isArray(raw.manualPresetSelections)
        ? this.sanitizeManualPresetSelections(raw.manualPresetSelections)
        : []
    };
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

  /**
   * Returns the compact 6-app shortcut grid (QQ, 微信, WhatsApp, Facebook, X, Instagram)
   * for the streamlined primary SplitTunnel screen.
   */
  public getPrimaryQuickShortcuts(): Array<AppSearchResultItem> {
    return this.searchEngine.getPrimaryQuickShortcuts(this.verifiedIdentityOverrides);
  }

  /**
   * Returns the curated mainstream overseas & common app list for the collapsible「更多应用」panel,
   * using the exact same single-app search & 3-option editor flow.
   */
  public getMoreCommonApps(): Array<AppSearchResultItem> {
    return this.searchEngine.getMoreCommonApps(this.verifiedIdentityOverrides);
  }

  /**
   * Returns the narrowing-only choices of the CURRENT scope when (and only when) it is the
   * conservative browser-only default; otherwise null (a wider scope is pending or confirmed).
   */
  private computeConservativeScopeBaseline(): ConservativeScopeBaselineRecord | null {
    const candidate: CanonicalSplitScope = this.buildCandidateScope('');
    if (!SplitScopeFingerprint.isConservativeBrowserDefault(candidate)) {
      return null;
    }
    return {
      routingPolicy: candidate.routingPolicy === 'designated_only' ? 'designated_only' : 'overseas_proxy',
      userDirectDomains: candidate.userDirectDomains.slice(),
      userDirectExactDomains: candidate.userDirectExactDomains !== undefined
        ? candidate.userDirectExactDomains.slice()
        : []
    };
  }

  private sanitizeConservativeScopeBaseline(
    raw: ConservativeScopeBaselineRecord | null | undefined
  ): ConservativeScopeBaselineRecord | null {
    if (raw === undefined || raw === null) {
      return null;
    }
    return {
      // A conservative baseline can never be wider than smart routing inside the browser.
      routingPolicy: raw.routingPolicy === 'designated_only' ? 'designated_only' : 'overseas_proxy',
      userDirectDomains: Array.isArray(raw.userDirectDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.userDirectDomains, true)
        : [],
      userDirectExactDomains: Array.isArray(raw.userDirectExactDomains)
        ? SplitScopeFingerprint.normalizeSortedUnique(raw.userDirectExactDomains, true)
        : []
    };
  }

  private persist(): boolean {
    // A pending advanced edit can still be cancelled. Retire the old restore point
    // only once another scope has actually been confirmed and written.
    const nextOrigin: SimpleSmartOrigin | null = this.hasConfirmedSmartScope() ? this.simpleSmartOrigin : null;
    const liveBaseline: ConservativeScopeBaselineRecord | null = this.computeConservativeScopeBaseline();
    const nextBaseline: ConservativeScopeBaselineRecord | null = liveBaseline !== null
      ? liveBaseline
      : this.conservativeScopeBaseline;
    const doc: StoredSplitTunnelDocument = {
      schemaVersion: 2,
      mode: this.mode,
      selectedBundles: this.selectedBundles,
      favoriteIds: this.favoriteIds,
      presetBundleOverrides: this.presetOverrides,
      manualApps: this.manualApps,
      routingPolicy: this.routingPolicy,
      enabledServiceIds: this.enabledServiceIds,
      containerDerivedServiceIds: this.containerDerivedServiceIds,
      userDirectDomains: this.userDirectDomains,
      userProxyDomains: this.userProxyDomains,
      userDirectExactDomains: this.userDirectExactDomains,
      userProxyExactDomains: this.userProxyExactDomains,
      appExceptions: this.appExceptions,
      serviceNodeOverrides: this.serviceNodeOverrides,
      verifiedIdentityOverrides: this.verifiedIdentityOverrides,
      localUserAliases: this.localUserAliases,
      pendingAppNotes: this.pendingAppNotes,
      confirmedScopeFingerprint: this.confirmedScopeFingerprint,
      confirmedScopeSnapshot: this.confirmedScopeSnapshot,
      confirmedManualEnabledServiceIds: this.confirmedManualEnabledServiceIds,
      confirmedContainerDerivedServiceIds: this.confirmedContainerDerivedServiceIds,
      confirmedAppExceptionsSnapshot: this.confirmedAppExceptionsSnapshot,
      confirmedServiceNodeOverridesSnapshot: this.confirmedServiceNodeOverridesSnapshot,
      preSafePlanScopeSnapshot: this.preSafePlanScopeSnapshot,
      confirmedPreSafePlanScopeSnapshot: this.confirmedPreSafePlanScopeSnapshot,
      preferredContainerHosts: this.preferredContainerHosts,
      preferredContainerServiceIds: this.preferredContainerServiceIds,
      manualPresetSelections: this.manualPresetSelections,
      preManualPresetSnapshot: this.preManualPresetSnapshot,
      simpleSmartOrigin: nextOrigin,
      conservativeScopeBaseline: nextBaseline,
      updatedAtMs: Date.now()
    };
    const written: boolean = this.storage.writeTextAtomic(SPLIT_TUNNEL_STORAGE_KEY, JSON.stringify(doc, null, 2));
    if (written) {
      this.conservativeScopeBaseline = nextBaseline;
      this.simpleSmartOrigin = nextOrigin;
    }
    return written;
  }
}
