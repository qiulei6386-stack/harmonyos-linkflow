import { ConnectionState, SplitTunnelMode } from '../common/ProbeModels';
import type { Ipv6TunnelCoverageState } from '../common/ProbeModels';
import { CONSERVATIVE_BROWSER_BUNDLE } from '../common/SplitScopeFingerprint';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { ScopeSyncStatus } from '../core/ActiveScopeReceiptTracker';
import { AppSearchEngine } from '../core/AppSearchEngine';
import type { AppSearchResultItem } from '../core/AppSearchEngine';
import type { AppThemeMode } from '../core/AppSettingsStore';
import {
  CONTAINER_HOST_PRESETS,
  CONTAINER_RECOMMENDED_SERVICES
} from '../core/ContainerHostPreset';
import type {
  ContainerHostId,
  ContainerHostPresetDef,
  ContainerHostRoutingMode,
  ContainerRecommendedServiceItem
} from '../core/ContainerHostPreset';
import type { ProbedAppPresenceItem, VisibilityEntryStatus } from '../core/HarmonyNativeAppProbeCatalog';
import type { RulePackStatus } from '../core/RulePackManager';
import type { RulePackDiffPreview } from '../core/RulePackUpdateCoordinator';
import { RulePackUpdate } from '../core/RulePackUpdate';
import type { RulePackPublisher } from '../core/RulePackUpdate';
import { NodePickerModel, NODE_PICKER_ALL_SOURCES } from '../core/NodePickerModel';
import type {
  NodePickerRow,
  NodePickerSourceOption,
  NodePickerStatusTone,
  NodePickerView
} from '../core/NodePickerModel';
import type { StoredProfileMeta, StoredSubscriptionMeta } from '../core/ProfileStore';
import type { ServiceGroupDefinition, ServiceGroupsDocument, ServiceRuleItem } from '../core/SmartRoutingRules';
import { SplitPlainLanguagePresenter } from '../core/SplitPlainLanguagePresenter';
import type {
  AppPlainOptionPlan,
  PendingChangePreview,
  PlainAppOptionChoice,
  PlainConflictSafePlan,
  PlainCustomRuleRow,
  PlainPresetCardStatus,
  PlainPresetStatusTone,
  PlainScopeModeOption,
  PlainSplitSummary,
  PreSafePlanRestorePreview,
  ProxiedInstalledAppRow,
  SafePlanActionKind
} from '../core/SplitPlainLanguagePresenter';
import { SplitTunnelStore } from '../core/SplitTunnelStore';
import type {
  AppExceptionPolicy,
  AppExceptionRecord,
  AppServiceNodeBinding,
  AppTargetNodeConflictPreview,
  ContainerHostActionMode,
  ContainerHostChangePreview,
  EffectiveSplitResolution,
  ManualPresetConfirmationPreview,
  PendingAppNoteRecord,
  PreSafePlanScopeSnapshot,
  SelectablePresetAppItem,
  SharedServiceNodeConflictItem,
  SplitAppItem
} from '../core/SplitTunnelStore';
import { LocaleManager } from '../core/LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { LocalRoutePredictor } from '../core/LocalRoutePredictor';
import type {
  ActiveScopeAvailability,
  LocalRouteComparisonResult,
  LocalRoutePredictionResult,
  LocalRouteRulePackContext,
  RoutePredictionAppInput,
  RoutePredictionScopeInput
} from '../core/LocalRoutePredictor';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

interface EnabledServicePreviewItem {
  id: string;
  titleZh: string;
  iconKey: string;
  autoDependency: boolean;
}

@Component
export struct SplitTunnelTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  @Prop showAdvancedPage: boolean = false;
  @Prop simpleRoutingBusy: boolean = false;
  @State private showWebsiteRules: boolean = false;
  @State private simpleToggleEpoch: number = 0;
  onRequestSimpleSmart: (enable: boolean) => void = () => {};
  @Prop @Watch('onRouteContextChanged') connectionState: ConnectionState = ConnectionState.DISCONNECTED;
  @Prop @Watch('onRouteContextChanged') isVerifyingConnection: boolean = false;
  @Prop @Watch('onRouteContextChanged') isReattachTimedOut: boolean = false;
  @Prop @Watch('onRouteContextChanged') splitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @Prop @Watch('onRouteContextChanged') routingPolicy: RoutingFallbackPolicy = 'overseas_proxy';
  @Prop allApps: Array<SplitAppItem> = [];
  @Prop detectedNativeAppNames: Array<string> = [];
  @Prop probedPresenceItems: Array<ProbedAppPresenceItem> = [];
  @Prop proxiedInstalledApps: Array<ProxiedInstalledAppRow> = [];
  @Prop priorityApps: Array<AppSearchResultItem> = [];
  @Prop quickShortcutApps: Array<AppSearchResultItem> = [];
  @Prop moreCommonApps: Array<AppSearchResultItem> = [];
  @Prop catalogSearchResults: Array<AppSearchResultItem> = [];
  /** Starred app ids (SplitTunnelStore.favoriteIds). These are APP favorites, never node favorites. */
  @Prop favoriteAppIds: Array<string> = [];
  @Prop favoriteApps: Array<AppSearchResultItem> = [];
  @Prop @Watch('onRouteContextChanged') availableNodes: Array<StoredProfileMeta> = [];
  /** Saved subscriptions, used only to filter and label nodes in the shared node picker. */
  @Prop nodeSubscriptions: Array<StoredSubscriptionMeta> = [];
  @Prop @Watch('onRouteContextChanged') primaryProfileId: string = '';
  @Prop @Watch('onRouteContextChanged') draftClashGroupId: string = '';
  @Prop @Watch('onRouteContextChanged') draftClashGroupName: string = '';
  @Prop appExceptions: Array<AppExceptionRecord> = [];
  @Prop pendingAppNotes: Array<PendingAppNoteRecord> = [];
  @Prop suggestionDraftPreview: string = '';
  @Prop @Watch('onRouteContextChanged') serviceGroups: ServiceGroupsDocument = {
    schemaVersion: 1,
    packVersion: '2026.12.18-r3',
    groups: []
  };
  @Prop @Watch('onRouteContextChanged') scopeSyncStatus: ScopeSyncStatus = {
    isSessionActive: false,
    hasReceipt: false,
    hasPendingChanges: false,
    activeSummaryText: '已选择，连接后生效',
    draftSummaryText: '只管华为浏览器 · 按网站自动选择',
    activeFingerprint: '',
    draftFingerprint: '',
    canReconnectApply: false,
    canRevertDraft: false,
    pendingStatusBadgeZh: '已选择，连接后生效'
  };
  @Prop activePlainSummary: PlainSplitSummary = {
    headline: '自动选择（推荐）',
    compactTag: '只管华为浏览器 · 按网站自动选择',
    managedAppsLine: '连接后只管华为浏览器，其他 App 照常上网。',
    routingBehaviorLine: '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。',
    explanation: '连接后只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。',
    lifecycleBadge: '已选择，连接后生效',
    nextActionLine: '下一步：前往首页点击连接按钮即可生效；如需调整范围，可点下方「选择应用」。',
    accessibilitySummary: '已选择，连接后生效。连接后只管华为浏览器。按网站自动选择直连或 VPN。',
    isPureConservativeDefault: true,
    isUnverifiable: false
  };
  @Prop draftPlainSummary: PlainSplitSummary = {
    headline: '自动选择（推荐）',
    compactTag: '只管华为浏览器 · 按网站自动选择',
    managedAppsLine: '连接后只管华为浏览器，其他 App 照常上网。',
    routingBehaviorLine: '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。',
    explanation: '连接后只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。',
    lifecycleBadge: '已选择，连接后生效',
    nextActionLine: '下一步：前往首页点击连接按钮即可生效；如需调整范围，可点下方「选择应用」。',
    accessibilitySummary: '已选择，连接后生效。连接后只管华为浏览器。按网站自动选择直连或 VPN。',
    isPureConservativeDefault: true,
    isUnverifiable: false
  };
  @Prop pendingChangePreview: PendingChangePreview = {
    hasPendingChanges: false,
    previousStateLine: '',
    nextImpactLine: '',
    diffBullets: [],
    canReconnectApply: false,
    canRevertDraft: false
  };
  @Prop preSafePlanSnapshot: PreSafePlanScopeSnapshot | null = null;
  @Prop preSafePlanPreview: PreSafePlanRestorePreview = {
    available: false,
    reasonAppStableId: '',
    reasonAppName: '',
    currentModeLine: '',
    previousModeLine: '',
    differenceSummary: '',
    impactNote: '',
    requiresScopeConfirmationHint: false
  };
  @Prop expansionImpactLines: Array<string> = [];
  @Prop @Watch('onRouteContextChanged') resolution: EffectiveSplitResolution = {
    valid: true,
    mode: SplitTunnelMode.ALLOW_LIST,
    trustedApplications: [CONSERVATIVE_BROWSER_BUNDLE],
    blockedApplications: [],
    routingPolicy: 'overseas_proxy',
    enabledServiceIds: [],
    effectiveServiceIds: [],
    userDirectDomains: [],
    userProxyDomains: [],
    userDirectExactDomains: [],
    userProxyExactDomains: [],
    serviceNodeBindings: [],
    isExpandedBeyondConservativeDefault: false,
    scopeExpansionConfirmed: true,
    confirmedScopeFingerprint: '',
    candidateScopeFingerprint: '',
    requiresScopeConfirmation: false,
    expansionDiff: {
      fingerprint: '',
      isConservativeDefault: true,
      isExpandedBeyondBaseline: false,
      isStrictlyNarrowerOrEqual: true,
      modeExpanded: false,
      routingExpanded: false,
      addedTrustedApps: [],
      removedBlockedApps: [],
      addedServiceIds: [],
      addedProxyDomains: [],
      removedDirectDomains: [],
      addedProxyExactDomains: [],
      removedDirectExactDomains: [],
      impactLines: []
    },
    sharedContainerWarnings: [],
    twoLayerAudit: {
      items: [],
      effectiveCount: 0,
      conflictCount: 0,
      unverifiedCount: 0,
      hasCnOverlapConflict: false,
      hasAllAppsDirectConflict: false,
      canOfferFeasibleAllowListMode: false,
      feasibleAllowListBundles: [],
      canOfferFeasibleBypassListMode: false,
      feasibleBypassListBundles: [],
      summaryZh: ''
    },
    summaryText: '只管华为浏览器 · 自动选择',
    errorCode: '',
    errorMessage: ''
  };
  @Prop rulePackStatus: RulePackStatus = {
    ready: true,
    source: 'bundled_offline',
    activeVersion: '2026.12.18-r3',
    backupVersion: '',
    hasRollbackBackup: false,
    verifiedSha256: true,
    activeDirPath: '',
    stats: {
      cnDomainSuffixCount: 0,
      cnDomainFullCount: 0,
      cnIpv4CidrCount: 0,
      cnIpv6CidrCount: 0,
      serviceGroupCount: 8,
      serviceItemCount: 55
    },
    upstreams: [],
    lastOperationNote: ''
  };
  @Prop rulePackImporting: boolean = false;
  @Prop pendingRulePackPreview: RulePackDiffPreview | null = null;
  @Prop rulePackFeedbackText: string = '';
  @Prop rulePackFeedbackIsError: boolean = false;
  @Prop rulePackPublishers: Array<RulePackPublisher> = [];
  @Prop rulePackPreviewLines: Array<string> = [];
  @Prop rulePackPreviewReady: boolean = false;
  @Prop rulePackBusy: boolean = false;
  @Prop rulePackUpdateMessage: string = '';
  @Prop rulePackUpdateMessageIsError: boolean = false;
  /** Rules are replaced only while no session runs. */
  @Prop rulePackSessionActive: boolean = false;
  @State private rpLegacyExpanded: boolean = false;
  @State private rpAddExpanded: boolean = false;
  @State private rpAddName: string = '';
  @State private rpAddKey: string = '';
  @State private rpAddUrl: string = '';
  @State private rpAddAlgorithm: string = 'ed25519';
  @Prop api26DisclosureText: string = '';
  @Prop feedbackMessage: string = '';
  @Prop feedbackIsError: boolean = false;
  @Prop isReconnectingApply: boolean = false;
  @Prop preferredContainerHosts: Array<ContainerHostId> = [];
  @Prop preferredContainerServiceIds: Array<string> = [];
  @Prop isRefreshingAppDiscovery: boolean = false;
  @Prop discoveryLastUpdatedAtMs: number = 0;
  @Prop discoveryVendorManifestNoteZh: string = '';
  @Prop selectablePresetApps: Array<SelectablePresetAppItem> = [];
  @Prop selectedPresetApps: Array<SelectablePresetAppItem> = [];
  @Prop easyAbroadChecked: boolean = false;
  @Prop droiTongChecked: boolean = false;
  @Prop hasManualRevertSnapshot: boolean = false;
  @Prop appliedTrustedApplications: Array<string> = [];
  @Prop appliedSplitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @Prop appliedBlockedApplications: Array<string> = [];
  @Prop manualConfirmationPreview: ManualPresetConfirmationPreview = {
    hasManualPresetSelection: false,
    finalAppNames: [],
    finalBundleNames: [],
    willReplacePriorScope: false,
    priorScopeSummaryZh: '只管华为浏览器 · 按网站自动选择',
    routingPolicy: 'overseas_proxy',
    routingPolicyLabelZh: '按网站自动选择直连或 VPN',
    unifiedMultiAppNoticeZh: '',
    hostBackgroundTrafficNoteZh: '',
    lanDirectDisclosureZh: '',
    reconnectRequirementZh: '',
    warningLines: [],
    canOneClickRevert: false
  };
  @Prop pendingContainerActionPreview: ContainerHostChangePreview | null = null;
  @Prop pendingSharedNodeConflict: AppTargetNodeConflictPreview | null = null;
  @Prop @Watch('onRouteContextChanged') activeRouteScope: RoutePredictionScopeInput | null = null;
  @Prop @Watch('onRouteContextChanged') activeScopeAvailability: ActiveScopeAvailability = 'disconnected';
  @Prop @Watch('onRouteContextChanged') activePrimaryProfileId: string = '';
  @Prop @Watch('onRouteContextChanged') rulePackContext: LocalRouteRulePackContext | null = null;
  @Prop @Watch('onRouteContextChanged') activeRulePackContext: LocalRouteRulePackContext | null = null;
  @Prop @Watch('onRouteContextChanged') activeServiceGroupsDoc: ServiceGroupsDocument | null = null;
  @Prop @Watch('onRouteContextChanged') ipv6CoverageState: Ipv6TunnelCoverageState = 'disabled_ipv4_only';
  @Prop ipv6CoverageNote: string = '';

  onRecheckConnection: () => void = () => {};
  onRefreshAppDiscovery: () => void = () => {};
  onToggleContainerHostPref: (hostId: ContainerHostId, enabled: boolean) => void = () => {};
  onToggleContainerServicePref: (serviceId: string) => void = () => {};
  onToggleContainerHostCheckbox: (hostId: ContainerHostId, checked: boolean) => void = () => {};
  onRequestContainerHostPlan: (hostId: ContainerHostId, routingMode: ContainerHostRoutingMode) => void = () => {};
  onPreviewContainerHostAction: (
    hostId: ContainerHostId,
    actionMode: ContainerHostActionMode,
    routingPolicy: 'global_proxy' | 'overseas_proxy' | null
  ) => void = () => {};
  onConfirmContainerHostAction: () => void = () => {};
  onCancelContainerHostAction: () => void = () => {};
  onConfirmSharedNodeConflict: () => void = () => {};
  onCancelSharedNodeConflict: () => void = () => {};
  onToggleManualPresetApp: (stableId: string, selected: boolean) => void = () => {};
  onSetManualRoutingPolicy: (policy: 'global_proxy' | 'overseas_proxy') => void = () => {};
  onPresetPickerQueryChanged: (query: string) => void = () => {};
  onRevertManualPresetChanges: () => void = () => {};
  onToggleAdvancedPage: (open: boolean) => void = () => {};
  onReconnectApplyChanges: () => void = () => {};
  onRevertPendingDraft: () => void = () => {};
  onApplyOneTapSmartCnDirect: () => void = () => {};
  onSelectRoutingPolicy: (policy: RoutingFallbackPolicy) => void = () => {};
  onToggleServiceGroup: (groupId: string, enable: boolean) => void = () => {};
  onToggleServiceItem: (serviceId: string, enable: boolean) => void = () => {};
  onSelectMode: (mode: SplitTunnelMode) => void = () => {};
  onConfirmScopeExpansion: () => void = () => {};
  onCancelScopeExpansion: () => void = () => {};
  onResetConservativeDefault: () => void = () => {};
  onEnableAllAppsSmartMode: () => void = () => {};
  onQuickExcludeInstalledApp: (bundleName: string, stableId: string) => void = () => {};
  onRevokeSelectedApp: (bundleName: string) => void = () => {};
  onAddDomainException: (domain: string, target: 'direct' | 'proxy', matchMode?: 'suffix' | 'exact') => void = () => {};
  onRemoveDomainException: (domain: string, target: 'direct' | 'proxy', matchMode?: 'suffix' | 'exact') => void = () => {};
  onUpdateDomainException: (
    oldDomain: string,
    oldTarget: 'direct' | 'proxy',
    oldMatchMode: 'suffix' | 'exact',
    newDomain: string,
    newTarget: 'direct' | 'proxy',
    newMatchMode: 'suffix' | 'exact'
  ) => void = () => {};
  onImportLocalRulePack: () => void = () => {};
  onConfirmRulePackUpdate: () => void = () => {};
  onCancelRulePackPreview: () => void = () => {};
  onRollbackRulePack: () => void = () => {};
  onResetRulePackBaseline: () => void = () => {};
  onImportRulePackFile: () => void = () => {};
  onCheckRulePackUpdate: (keyId: string) => void = () => {};
  onApplyRulePackPreview: () => void = () => {};
  onDiscardRulePackPreview: () => void = () => {};
  onAddRulePackPublisher: (name: string, algorithm: string, publicKeyBase64: string, updateUrl: string) => void = () => {};
  onRemoveRulePackPublisher: (keyId: string) => void = () => {};
  onCatalogQueryChanged: (query: string, category: string) => void = () => {};
  onEnableReferenceIdentity: (stableId: string) => void = () => {};
  onProbeSingleNativeApp: (stableId: string) => void = () => {};
  onToggleNativeAppInScope: (bundleName: string) => void = () => {};
  onSetAppException: (stableId: string, policy: AppExceptionPolicy) => void = () => {};
  onSetAppTargetNode: (stableId: string, profileId: string, profileName: string) => void = () => {};
  onToggleFavoriteApp: (stableId: string) => void = () => {};
  onApplySafePlanForApp: (stableId: string, actionKind: SafePlanActionKind) => void = () => {};
  onRestorePreSafePlanScope: (clearAppStableId: string) => void = () => {};
  onSavePendingAppNote: (publicAppName: string) => void = () => {};
  onRemovePendingAppNote: (noteId: string) => void = () => {};
  onBuildAnonymousSuggestion: (publicAppName: string) => void = () => {};

  // Local UI state for collapsible "当前走代理的 App", "选择应用", "选择哪些应用使用 VPN", single-row search,
  // 3-way app picker, collapsible「更多应用」list, per-app target node selector, conflict inspection,
  // pre-safe-plan restore preview, and local-only route predictor ("会走哪条线路").
  @State private showPresetAppPicker: boolean = false;
  @State private presetPickerQuery: string = '';
  @State private showAllPresetPickerRows: boolean = false;
  @State private showProxiedAppsCard: boolean = true;
  @State private showUninstalledProbedApps: boolean = false;
  @State private showScopePicker: boolean = false;
  @State private showMoreCommonApps: boolean = false;
  @State private appFavoritesOnly: boolean = false;
  @State private catalogSearchQuery: string = '';
  @State private expandedAppPickerId: string = '';
  @State private expandedNodePickerAppId: string = '';
  @State private nodePickerKeyword: string = '';
  @State private nodePickerSourceId: string = NODE_PICKER_ALL_SOURCES;
  @State private nodePickerFavoritesOnly: boolean = false;
  @State private expandedConflictRowId: string = '';
  @State private confirmingConflictRemovalId: string = '';
  @State private confirmingPickerConflictId: string = '';
  @State private showPreSafePlanRestoreConfirm: boolean = false;
  @State private expandedGroupId: string = '';
  @State private showPriorityGuide: boolean = false;
  @State private domainInputDraft: string = '';
  @State private domainExceptionTarget: 'direct' | 'proxy' = 'direct';
  @State private domainExceptionMatchMode: 'suffix' | 'exact' = 'suffix';
  @State private editingDomainOriginal: string = '';
  @State private editingDomainOriginalTarget: 'direct' | 'proxy' = 'direct';
  @State private editingDomainOriginalMatchMode: 'suffix' | 'exact' = 'suffix';
  // Pure transient in-memory state for local route prediction (never persisted, logged, or transmitted)
  @State private routeCheckDomainInput: string = '';
  @State private routeCheckAppQuery: string = '';
  @State private routeCheckSelectedAppKey: string = 'b:com.huawei.hmos.browser';
  @State private routeCheckSelectedAppLabel: string = '华为浏览器';
  @State private routeCheckSelectedAppBundle: string = CONSERVATIVE_BROWSER_BUNDLE;
  @State private routeCheckSelectedAppIsHost: boolean = false;
  @State private routeCheckSelectedAppWebsiteOnly: boolean = false;
  @State private routeCheckWebCarrierBundle: string = CONSERVATIVE_BROWSER_BUNDLE;
  @State private routeCheckResult: LocalRouteComparisonResult | null = null;
  private lastRouteContextKey: string = '';

  private computeRouteContextSemanticKey(): string {
    const activeRuleVer: string = this.activeRulePackContext !== null
      ? `${this.activeRulePackContext.packVersion}:${this.activeRulePackContext.verifiedSha256}`
      : '';
    const draftRuleVer: string = this.rulePackContext !== null
      ? `${this.rulePackContext.packVersion}:${this.rulePackContext.verifiedSha256}`
      : '';
    const activeSvcVer: string = this.activeServiceGroupsDoc !== null
      ? this.activeServiceGroupsDoc.packVersion
      : '';
    const activeScopePart: string = this.activeRouteScope !== null
      ? `${this.activeRouteScope.mode}|${this.activeRouteScope.routingPolicy}|${this.activeRouteScope.trustedApplications.join(',')}|${this.activeRouteScope.blockedApplications.join(',')}|${this.activeRouteScope.enabledServiceIds.join(',')}|${this.activeRouteScope.userDirectDomains.join(',')}|${this.activeRouteScope.userProxyDomains.join(',')}|${this.activeRouteScope.userDirectExactDomains.join(',')}|${this.activeRouteScope.userProxyExactDomains.join(',')}|${this.activeRouteScope.serviceNodeBindings.map((b: AppServiceNodeBinding) => `${b.serviceId}=${b.profileId}`).join(',')}|${this.activeRouteScope.ipv6CoverageState ?? ''}`
      : 'null';
    const nodeSig: string = this.availableNodes
      .map((n: StoredProfileMeta) => `${n.profileId}:${n.name}`)
      .join(',');
    return [
      this.resolution.candidateScopeFingerprint,
      this.resolution.valid ? '1' : '0',
      this.primaryProfileId,
      this.activePrimaryProfileId,
      this.draftClashGroupId,
      this.draftClashGroupName,
      this.activeRouteScope?.clashGroupId ?? '',
      this.activeRouteScope?.clashGroupName ?? '',
      this.activeScopeAvailability,
      this.ipv6CoverageState,
      this.locale,
      this.serviceGroups.packVersion,
      activeSvcVer,
      draftRuleVer,
      activeRuleVer,
      activeScopePart,
      nodeSig
    ].join('||');
  }

  private onRouteContextChanged(): void {
    const nextKey: string = this.computeRouteContextSemanticKey();
    if (nextKey === this.lastRouteContextKey) {
      return;
    }
    this.lastRouteContextKey = nextKey;
    this.routeCheckResult = null;
  }

  aboutToDisappear(): void {
    this.rpAddName = '';
    this.rpAddKey = '';
    this.rpAddUrl = '';
    this.rpAddExpanded = false;
    this.rpLegacyExpanded = false;
    this.routeCheckDomainInput = '';
    this.routeCheckAppQuery = '';
    this.routeCheckResult = null;
    this.lastRouteContextKey = '';
  }

  private buildRouteOptionKey(opt: RoutePredictionAppInput): string {
    if (opt.bundleName.trim().length > 0) {
      return `b:${opt.bundleName.trim()}`;
    }
    if (opt.stableId !== undefined && opt.stableId.trim().length > 0) {
      return `s:${opt.stableId.trim()}`;
    }
    return `l:${opt.label}`;
  }

  private getRoutePredictorCatalogOptions(): Array<RoutePredictionAppInput> {
    const prioritized: Array<string> = this.splitMode === SplitTunnelMode.ALLOW_LIST
      ? this.resolution.trustedApplications
      : (this.splitMode === SplitTunnelMode.BYPASS_LIST ? this.resolution.blockedApplications : []);
    return LocalRoutePredictor.buildCatalogAppInputs(prioritized, this.routeCheckAppQuery, 18);
  }

  private getRoutePredictorWebCarrierOptions(): Array<RoutePredictionAppInput> {
    const out: Array<RoutePredictionAppInput> = [];
    const browsers: Array<string> = LocalRoutePredictor.getCatalogBrowserBundles();
    for (let i = 0; i < browsers.length; i++) {
      const b: string = browsers[i];
      out.push({
        label: AppSearchEngine.getCatalogBundleDisplayName(b) || b,
        bundleName: b,
        isContainerHost: false,
        websiteOnly: false
      });
    }
    const containers: Array<string> = LocalRoutePredictor.getCatalogContainerHostBundles();
    for (let i = 0; i < containers.length; i++) {
      const c: string = containers[i];
      out.push({
        label: AppSearchEngine.getCatalogBundleDisplayName(c) || c,
        bundleName: c,
        isContainerHost: true,
        websiteOnly: false
      });
    }
    return out;
  }

  private selectRoutePredictorApp(opt: RoutePredictionAppInput): void {
    this.routeCheckSelectedAppKey = this.buildRouteOptionKey(opt);
    this.routeCheckSelectedAppLabel = opt.label;
    this.routeCheckSelectedAppBundle = opt.bundleName.trim();
    this.routeCheckSelectedAppIsHost = opt.isContainerHost === true;
    this.routeCheckSelectedAppWebsiteOnly = opt.websiteOnly === true || opt.bundleName.trim().length === 0;
    this.routeCheckResult = null;
  }

  private runLocalRoutePrediction(): void {
    const cleaned: string = LocalRoutePredictor.normalizeTargetInput(this.routeCheckDomainInput);
    if (cleaned.length === 0) {
      this.routeCheckResult = null;
      return;
    }
    let appInput: RoutePredictionAppInput;
    if (this.routeCheckSelectedAppWebsiteOnly) {
      const carrierBundle: string = this.routeCheckWebCarrierBundle.trim();
      const carrierName: string = carrierBundle.length > 0
        ? (AppSearchEngine.getCatalogBundleDisplayName(carrierBundle) || carrierBundle)
        : '';
      appInput = {
        label: carrierName.length > 0
          ? `${this.routeCheckSelectedAppLabel}（经${carrierName}）`
          : this.routeCheckSelectedAppLabel,
        bundleName: carrierBundle,
        isContainerHost: carrierBundle.length > 0 && AppSearchEngine.isCatalogContainerHostBundle(carrierBundle),
        websiteOnly: true
      };
    } else {
      appInput = {
        label: this.routeCheckSelectedAppLabel,
        bundleName: this.routeCheckSelectedAppBundle,
        isContainerHost: this.routeCheckSelectedAppIsHost,
        websiteOnly: false
      };
    }
    const draftScope: RoutePredictionScopeInput = LocalRoutePredictor.fromEffectiveResolution(
      this.resolution,
      this.ipv6CoverageState,
      this.draftClashGroupId,
      this.draftClashGroupName
    );
    this.lastRouteContextKey = this.computeRouteContextSemanticKey();
    this.routeCheckResult = LocalRoutePredictor.compareActiveAndDraft(
      cleaned,
      appInput,
      this.activeRouteScope,
      draftScope,
      this.availableNodes,
      this.primaryProfileId,
      this.serviceGroups,
      this.locale,
      this.rulePackContext,
      this.activeScopeAvailability,
      this.activePrimaryProfileId,
      this.activeRulePackContext,
      this.activeServiceGroupsDoc
    );
  }

  private routeCategoryColor(cat: string): string {
    const p: ThemePalette = this.palette();
    if (cat === 'predicted_direct' || cat === 'outside_app_scope') {
      return p.successGreen;
    }
    if (cat === 'predicted_primary_vpn' || cat === 'predicted_dedicated_node') {
      return p.glowBlue;
    }
    if (cat === 'blocked_invalid_node' || cat === 'blocked_invalid_scope') {
      return p.errorRed;
    }
    return p.warnAmber;
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private resolveIconResource(iconKey: string): Resource {
    switch (iconKey) {
      case 'app_hmos_browser':
        return $r('app.media.ic_app_hmos_browser');
      case 'app_qq':
        return $r('app.media.ic_app_qq');
      case 'app_wechat':
        return $r('app.media.ic_app_wechat');
      case 'app_whatsapp':
        return $r('app.media.ic_app_whatsapp');
      case 'app_wecom':
        return $r('app.media.ic_app_wecom');
      case 'svc_smart':
        return $r('app.media.ic_svc_smart');
      case 'svc_openai':
        return $r('app.media.ic_svc_openai');
      case 'svc_google':
        return $r('app.media.ic_svc_google');
      case 'svc_gemini':
        return $r('app.media.ic_svc_gemini');
      case 'svc_google_search':
        return $r('app.media.ic_svc_google_search');
      case 'svc_gmail':
        return $r('app.media.ic_svc_gmail');
      case 'svc_youtube':
        return $r('app.media.ic_svc_youtube');
      case 'svc_google_maps':
        return $r('app.media.ic_svc_google_maps');
      case 'svc_google_photos':
        return $r('app.media.ic_svc_google_photos');
      case 'svc_google_drive':
        return $r('app.media.ic_svc_google_drive');
      case 'svc_google_docs':
        return $r('app.media.ic_svc_google_docs');
      case 'svc_google_calendar':
        return $r('app.media.ic_svc_google_calendar');
      case 'svc_google_translate':
        return $r('app.media.ic_svc_google_translate');
      case 'svc_google_meet':
        return $r('app.media.ic_svc_google_meet');
      default:
        return $r('app.media.ic_app_generic');
    }
  }

  private getExceptionPolicy(stableId: string): AppExceptionPolicy {
    for (let i = 0; i < this.appExceptions.length; i++) {
      if (this.appExceptions[i].stableId === stableId) {
        return this.appExceptions[i].policy;
      }
    }
    return 'auto';
  }

  private resolveServiceDisplayTitle(serviceId: string): string {
    for (let g = 0; g < this.serviceGroups.groups.length; g++) {
      const items: Array<ServiceRuleItem> = this.serviceGroups.groups[g].services;
      for (let i = 0; i < items.length; i++) {
        if (items[i].id === serviceId && items[i].titleZh.trim().length > 0) {
          return items[i].titleZh.trim();
        }
      }
    }
    return serviceId;
  }

  private resolveNodeDisplayNameById(profileId: string, fallbackHint: string = ''): string {
    const cleanId: string = profileId.trim();
    if (cleanId.length === 0) {
      return '跟随当前主节点';
    }
    for (let i = 0; i < this.availableNodes.length; i++) {
      if (this.availableNodes[i].profileId === cleanId && this.availableNodes[i].name.trim().length > 0) {
        return this.availableNodes[i].name.trim();
      }
    }
    if (fallbackHint.trim().length > 0) {
      return fallbackHint.trim();
    }
    return cleanId;
  }

  private getDistinctLinkedServiceProfileIds(stableId: string): Array<string> {
    const linkedIds: Array<string> = this.findLinkedServiceIdsForApp(stableId);
    if (linkedIds.length === 0) {
      return [];
    }
    const bindings = this.resolution.serviceNodeBindings !== undefined ? this.resolution.serviceNodeBindings : [];
    const distinctPids: Array<string> = [];
    for (let j = 0; j < linkedIds.length; j++) {
      const sid: string = linkedIds[j];
      let matchedPid: string = '';
      for (let b = 0; b < bindings.length; b++) {
        if (bindings[b].serviceId === sid && bindings[b].profileId.trim().length > 0) {
          matchedPid = bindings[b].profileId.trim();
          break;
        }
      }
      if (distinctPids.indexOf(matchedPid) < 0) {
        distinctPids.push(matchedPid);
      }
    }
    return distinctPids;
  }

  private isMultiServiceSplitExit(stableId: string): boolean {
    return this.getDistinctLinkedServiceProfileIds(stableId).length > 1;
  }

  private getPerServiceNodeBreakdownText(stableId: string): string {
    const linkedIds: Array<string> = this.findLinkedServiceIdsForApp(stableId);
    if (linkedIds.length === 0) {
      return '';
    }
    const bindings = this.resolution.serviceNodeBindings !== undefined ? this.resolution.serviceNodeBindings : [];
    const parts: Array<string> = [];
    for (let j = 0; j < linkedIds.length; j++) {
      const sid: string = linkedIds[j];
      let matchedPid: string = '';
      let matchedHint: string = '';
      for (let b = 0; b < bindings.length; b++) {
        if (bindings[b].serviceId === sid && bindings[b].profileId.trim().length > 0) {
          matchedPid = bindings[b].profileId.trim();
          matchedHint = bindings[b].profileName;
          break;
        }
      }
      const nodeLabel: string = this.resolveNodeDisplayNameById(matchedPid, matchedHint);
      parts.push(`${this.resolveServiceDisplayTitle(sid)}：${nodeLabel}`);
    }
    return parts.join('；');
  }

  private getAssignedNodeId(stableId: string): string {
    const linkedIds: Array<string> = this.findLinkedServiceIdsForApp(stableId);
    if (linkedIds.length > 0) {
      const distinctPids: Array<string> = this.getDistinctLinkedServiceProfileIds(stableId);
      // Multi-service app split across different nodes (e.g. Google TV: google_play -> A, google_youtube -> B):
      // NEVER pretend the first binding is the single whole-app node!
      if (distinctPids.length === 1) {
        return distinctPids[0];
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

  private findLinkedServiceIdsForApp(stableId: string): Array<string> {
    const pools: Array<Array<AppSearchResultItem>> = [
      this.quickShortcutApps,
      this.moreCommonApps,
      this.priorityApps,
      this.catalogSearchResults
    ];
    for (let p = 0; p < pools.length; p++) {
      const list: Array<AppSearchResultItem> = pools[p];
      for (let i = 0; i < list.length; i++) {
        if (list[i].candidate.stableId === stableId) {
          return list[i].candidate.linkedServiceIds;
        }
      }
    }
    const cand = SplitTunnelStore.getSharedSearchEngine().getCandidateById(stableId);
    if (cand !== null) {
      return cand.linkedServiceIds;
    }
    return [];
  }

  private getAssignedNodeName(stableId: string): string {
    if (this.isMultiServiceSplitExit(stableId)) {
      return `分服务出口（${this.getPerServiceNodeBreakdownText(stableId)}）`;
    }
    const pid: string = this.getAssignedNodeId(stableId);
    if (pid.length === 0) {
      return '';
    }
    for (let i = 0; i < this.availableNodes.length; i++) {
      if (this.availableNodes[i].profileId === pid) {
        return this.availableNodes[i].name;
      }
    }
    const bindings = this.resolution.serviceNodeBindings !== undefined ? this.resolution.serviceNodeBindings : [];
    for (let b = 0; b < bindings.length; b++) {
      if (bindings[b].profileId === pid && bindings[b].profileName.trim().length > 0) {
        return bindings[b].profileName.trim();
      }
    }
    for (let i = 0; i < this.appExceptions.length; i++) {
      const ex: AppExceptionRecord = this.appExceptions[i];
      if (ex.stableId === stableId && typeof ex.targetProfileNameHint === 'string' && ex.targetProfileNameHint.trim().length > 0) {
        return ex.targetProfileNameHint.trim();
      }
    }
    return pid;
  }

  // One node picker is open at a time; every opening starts unfiltered so a leftover search from
  // another app can never make the node list look empty.
  private toggleNodePicker(key: string): void {
    this.expandedNodePickerAppId = this.expandedNodePickerAppId === key ? '' : key;
    this.resetNodePickerFilters();
  }

  private closeNodePicker(): void {
    this.expandedNodePickerAppId = '';
    this.resetNodePickerFilters();
  }

  private resetNodePickerFilters(): void {
    this.nodePickerKeyword = '';
    this.nodePickerSourceId = NODE_PICKER_ALL_SOURCES;
    this.nodePickerFavoritesOnly = false;
  }

  private nodePickerView(assignedProfileId: string): NodePickerView {
    return NodePickerModel.buildView(
      this.availableNodes,
      this.nodeSubscriptions,
      {
        keyword: this.nodePickerKeyword,
        sourceId: this.nodePickerSourceId,
        favoritesOnly: this.nodePickerFavoritesOnly
      },
      this.primaryProfileId,
      assignedProfileId,
      this.t()
    );
  }

  private nodePickerToneColor(tone: NodePickerStatusTone): string {
    if (tone === 'ok') {
      return this.palette().successGreen;
    }
    if (tone === 'error') {
      return this.palette().errorRed;
    }
    if (tone === 'warn') {
      return this.palette().warnAmber;
    }
    return this.palette().textMuted;
  }

  private displayedPrimarySummary(): PlainSplitSummary {
    if (this.isVerifyingConnection || this.isReattachTimedOut || this.connectionState === ConnectionState.CONNECTED) {
      return this.activePlainSummary;
    }
    return this.draftPlainSummary;
  }

  private currentScopeShortBadge(): string {
    if (SplitPlainLanguagePresenter.isBrowserOnlyScope(this.resolution)) {
      return '只管华为浏览器';
    }
    if (this.splitMode === SplitTunnelMode.ALLOW_LIST) {
      return `只管 ${this.resolution.trustedApplications.length} 个应用`;
    }
    if (this.splitMode === SplitTunnelMode.BYPASS_LIST) {
      const excludedCount: number = SplitPlainLanguagePresenter.filterUserBlockedApps(
        this.resolution.blockedApplications
      ).length;
      return excludedCount > 0
        ? `绕过名单（排除 ${excludedCount} 个）`
        : '绕过名单（暂未排除）';
    }
    return '全机应用（手机全部应用）';
  }

  private isBroadScopeMode(): boolean {
    return this.splitMode === SplitTunnelMode.ALL_APPS || this.splitMode === SplitTunnelMode.BYPASS_LIST;
  }

  private isProbedApp(stableId: string): boolean {
    for (let i = 0; i < this.probedPresenceItems.length; i++) {
      if (this.probedPresenceItems[i].stableId === stableId) {
        return true;
      }
    }
    return false;
  }

  private getProbedEntryStatus(stableId: string): VisibilityEntryStatus {
    for (let i = 0; i < this.probedPresenceItems.length; i++) {
      const item: ProbedAppPresenceItem = this.probedPresenceItems[i];
      if (item.stableId === stableId) {
        return item.entryStatus;
      }
    }
    return 'no_probe';
  }

  private isProbedInstalled(stableId: string): boolean {
    return this.getProbedEntryStatus(stableId) === 'entry_reachable';
  }

  private isEntryInstalledOnDevice(entry: AppSearchResultItem): boolean {
    // Strictly derived from latest structured probe evidence; historical overrides NEVER fake live presence.
    return this.getProbedEntryStatus(entry.candidate.stableId) === 'entry_reachable';
  }

  private isEntryUninstalledLocked(entry: AppSearchResultItem): boolean {
    const status: VisibilityEntryStatus = this.getProbedEntryStatus(entry.candidate.stableId);
    if (status !== 'not_found') {
      return false;
    }
    if (this.getExceptionPolicy(entry.candidate.stableId) !== 'auto') {
      return false;
    }
    if (entry.candidate.linkedServiceIds.length > 0) {
      return false;
    }
    if (entry.effectiveIdentityStatus === 'device_verified') {
      return false;
    }
    return this.isProbedApp(entry.candidate.stableId);
  }

  private uninstalledProbedApps(): Array<ProbedAppPresenceItem> {
    const out: Array<ProbedAppPresenceItem> = [];
    for (let i = 0; i < this.probedPresenceItems.length; i++) {
      // Only explicit `not_found` goes here; `query_failed` and `no_probe` MUST NOT be falsely called uninstalled!
      if (this.probedPresenceItems[i].entryStatus === 'not_found') {
        out.push(this.probedPresenceItems[i]);
      }
    }
    return out;
  }

  private installedProbedCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.probedPresenceItems.length; i++) {
      if (this.probedPresenceItems[i].entryStatus === 'entry_reachable') {
        count += 1;
      }
    }
    return count;
  }

  private isContainerHostPreferred(hostId: ContainerHostId): boolean {
    return this.preferredContainerHosts.indexOf(hostId) >= 0;
  }

  private isContainerHostSelected(hostId: ContainerHostId): boolean {
    return hostId === 'easyabroad' ? this.easyAbroadChecked : this.droiTongChecked;
  }

  private isContainerHostApplied(preset: ContainerHostPresetDef): boolean {
    const candidateBundle: string = preset.verifiedBundleName.trim().length > 0
      ? preset.verifiedBundleName.trim()
      : preset.thirdPartyClueBundleName.trim();
    if (
      this.isVerifyingConnection ||
      this.connectionState !== ConnectionState.CONNECTED ||
      !this.scopeSyncStatus.hasReceipt ||
      candidateBundle.length === 0
    ) {
      return false;
    }
    if (this.appliedSplitMode === SplitTunnelMode.ALL_APPS) {
      return true;
    }
    if (this.appliedSplitMode === SplitTunnelMode.BYPASS_LIST) {
      return this.appliedBlockedApplications.indexOf(candidateBundle) < 0;
    }
    return this.appliedTrustedApplications.indexOf(candidateBundle) >= 0;
  }

  private containerHostCardStatus(preset: ContainerHostPresetDef): PlainPresetCardStatus {
    const selected: boolean = this.isContainerHostSelected(preset.id);
    return SplitPlainLanguagePresenter.buildPresetAppCardStatus({
      displayName: preset.displayName,
      selected: selected,
      appliedInActiveSession: this.isContainerHostApplied(preset),
      isConnected: this.connectionState === ConnectionState.CONNECTED,
      hasVerifiedReceipt: this.scopeSyncStatus.hasReceipt,
      hasPendingChanges: this.pendingChangePreview.hasPendingChanges,
      requiresScopeConfirmation: this.resolution.requiresScopeConfirmation,
      isVerifyingConnection: this.isVerifyingConnection,
      isReattachTimedOut: this.isReattachTimedOut,
      entryStatus: this.getProbedEntryStatus(preset.stableId),
      isContainerHost: true,
      connectionState: this.connectionState,
      scopeMode: this.splitMode,
      excludedInBypass: this.splitMode === SplitTunnelMode.BYPASS_LIST && !selected
    });
  }

  private displayedPresetPickerItems(): Array<SelectablePresetAppItem> {
    if (this.presetPickerQuery.trim().length > 0 || this.showAllPresetPickerRows) {
      return this.selectablePresetApps;
    }
    return this.selectablePresetApps.slice(0, 36);
  }

  private presetToneColor(tone: PlainPresetStatusTone): string {
    const p: ThemePalette = this.palette();
    if (tone === 'active') {
      return p.successGreen;
    }
    if (tone === 'pending') {
      return p.glowBlue;
    }
    if (tone === 'warn') {
      return p.warnAmber;
    }
    return p.textMuted;
  }

  private presetToneBg(tone: PlainPresetStatusTone): string {
    const p: ThemePalette = this.palette();
    if (tone === 'active') {
      return p.successBg;
    }
    if (tone === 'pending') {
      return p.activeBlueBg;
    }
    if (tone === 'warn') {
      return p.warnBg;
    }
    return p.bgCard;
  }

  private presetBadgeColor(badge: string): string {
    const p: ThemePalette = this.palette();
    if (badge.indexOf('开启分流') >= 0 || badge === '已检测到入口') {
      return p.successGreen;
    }
    if (badge === '已选择，连接后生效' || badge === '正在核对连接' || badge === '连接中，稍后生效' || badge === '正在断开') {
      return p.glowBlue;
    }
    if (badge === '已修改，重连后生效' || badge === '待确认范围' || badge === '未能确认，请重新检查') {
      return p.warnAmber;
    }
    return p.textMuted;
  }

  private presetBadgeBg(badge: string): string {
    const p: ThemePalette = this.palette();
    if (badge.indexOf('开启分流') >= 0 || badge === '已检测到入口') {
      return p.successBg;
    }
    if (badge === '已选择，连接后生效' || badge === '正在核对连接' || badge === '连接中，稍后生效' || badge === '正在断开') {
      return p.activeBlueBg;
    }
    if (badge === '已修改，重连后生效' || badge === '待确认范围' || badge === '未能确认，请重新检查') {
      return p.warnBg;
    }
    return p.bgCard;
  }

  private isContainerServicePreferred(serviceId: string): boolean {
    return this.preferredContainerServiceIds.indexOf(serviceId) >= 0;
  }

  private quickChipStatusLabel(entry: AppSearchResultItem): string {
    const policy: AppExceptionPolicy = this.getExceptionPolicy(entry.candidate.stableId);
    const assignedNode: string = this.getAssignedNodeName(entry.candidate.stableId);
    const entryStatus: VisibilityEntryStatus = this.getProbedEntryStatus(entry.candidate.stableId);
    const installed: boolean = entryStatus === 'entry_reachable';
    if (entryStatus === 'query_failed') {
      return '查询受限';
    }
    if (this.isEntryUninstalledLocked(entry)) {
      return '未查到入口';
    }
    if (entry.candidate.variantType === 'shared_container' && entry.effectiveIdentityStatus !== 'device_verified') {
      return '兼容容器';
    }
    if (entry.candidate.referenceBundleName !== undefined) {
      if (installed) {
        return policy === 'auto' ? '已检测到入口' : '已设置规则';
      }
      if (entry.effectiveIdentityStatus !== 'device_verified') {
        return policy === 'auto' ? '已收录预设' : '旧规则待处理';
      }
      return policy === 'auto' ? '已启用预设' : '已设置规则';
    }
    if (policy === 'force_vpn') {
      if (assignedNode.length > 0) {
        return assignedNode;
      }
      if (entry.candidate.linkedServiceIds.length > 0 && entry.effectiveIdentityStatus !== 'device_verified') {
        return this.isBroadScopeMode()
          ? (installed ? '入口可达 · 走代理' : 'App 规则')
          : '仅网站用 VPN';
      }
      return '总是用 VPN';
    }
    if (policy === 'force_direct') {
      return '不用 VPN';
    }
    if (installed) {
      return this.isBroadScopeMode() ? '已检测到 · 走代理' : '已检测到入口';
    }
    if (entry.effectiveIdentityStatus === 'device_verified') {
      return '已核实';
    }
    if (entry.candidate.linkedServiceIds.length > 0) {
      return this.isBroadScopeMode() ? 'App 规则' : '支持网站分流';
    }
    return entryStatus === 'no_probe' ? '暂不可自动检测' : '未查到入口';
  }

  private quickChipStatusColor(entry: AppSearchResultItem): string {
    const p: ThemePalette = this.palette();
    if (this.isEntryUninstalledLocked(entry)) {
      return p.textHint;
    }
    const policy: AppExceptionPolicy = this.getExceptionPolicy(entry.candidate.stableId);
    if (policy === 'force_vpn') {
      return p.glowBlue;
    }
    if (policy === 'force_direct') {
      return p.successGreen;
    }
    if (this.getProbedEntryStatus(entry.candidate.stableId) === 'query_failed') {
      return p.warnAmber;
    }
    if (this.isEntryInstalledOnDevice(entry) || entry.effectiveIdentityStatus === 'device_verified') {
      return p.successGreen;
    }
    if (entry.candidate.linkedServiceIds.length > 0 && this.isBroadScopeMode()) {
      return p.glowBlue;
    }
    return p.textMuted;
  }

  private unselectedDetectedNativeApps(): Array<SplitAppItem> {
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < this.allApps.length; i++) {
      const app: SplitAppItem = this.allApps[i];
      if (!app.selected && app.verificationStatus === 'device_verified' && app.bundleName.length > 0) {
        out.push(app);
      }
    }
    return out;
  }

  private searchSectionNativeApps(): Array<AppSearchResultItem> {
    const out: Array<AppSearchResultItem> = [];
    const list: Array<AppSearchResultItem> = this.catalogSearchResults.slice(0, 12);
    for (let i = 0; i < list.length; i++) {
      const item: AppSearchResultItem = list[i];
      if (item.effectiveIdentityStatus === 'device_verified' || item.candidate.referenceBundleName !== undefined) {
        out.push(item);
      }
    }
    return out;
  }

  private searchSectionWebsiteServices(): Array<AppSearchResultItem> {
    const out: Array<AppSearchResultItem> = [];
    const list: Array<AppSearchResultItem> = this.catalogSearchResults.slice(0, 12);
    for (let i = 0; i < list.length; i++) {
      const item: AppSearchResultItem = list[i];
      if (
        item.effectiveIdentityStatus !== 'device_verified' &&
        item.candidate.referenceBundleName === undefined &&
        item.candidate.linkedServiceIds.length > 0
      ) {
        out.push(item);
      }
    }
    return out;
  }

  private searchSectionUnverified(): Array<AppSearchResultItem> {
    const out: Array<AppSearchResultItem> = [];
    const list: Array<AppSearchResultItem> = this.catalogSearchResults.slice(0, 12);
    for (let i = 0; i < list.length; i++) {
      const item: AppSearchResultItem = list[i];
      if (
        item.effectiveIdentityStatus !== 'device_verified' &&
        item.candidate.referenceBundleName === undefined &&
        item.candidate.linkedServiceIds.length === 0
      ) {
        out.push(item);
      }
    }
    return out;
  }

  private isFavoriteAppId(stableId: string): boolean {
    return this.favoriteAppIds.indexOf(stableId) >= 0;
  }

  // Favorites-only view: every starred app, or the starred ones among the current search results.
  private displayedFavoriteApps(): Array<AppSearchResultItem> {
    if (this.catalogSearchQuery.trim().length === 0) {
      return this.favoriteApps;
    }
    const out: Array<AppSearchResultItem> = [];
    for (let i = 0; i < this.catalogSearchResults.length; i++) {
      if (this.isFavoriteAppId(this.catalogSearchResults[i].candidate.stableId)) {
        out.push(this.catalogSearchResults[i]);
      }
    }
    return out;
  }

  private displayedQuickShortcuts(): Array<AppSearchResultItem> {
    if (this.quickShortcutApps.length > 0) {
      return this.quickShortcutApps;
    }
    return this.priorityApps;
  }

  private shortcutRowItems(startIdx: number, endIdx: number): Array<AppSearchResultItem> {
    const src: Array<AppSearchResultItem> = this.displayedQuickShortcuts();
    const out: Array<AppSearchResultItem> = [];
    const safeEnd: number = endIdx < src.length ? endIdx : src.length;
    for (let i = startIdx; i < safeEnd; i++) {
      out.push(src[i]);
    }
    return out;
  }

  private isServiceExplicitlyEnabled(serviceId: string): boolean {
    return this.resolution.enabledServiceIds.indexOf(serviceId) >= 0;
  }

  private isServiceAutoIncluded(serviceId: string): boolean {
    return this.resolution.enabledServiceIds.indexOf(serviceId) < 0 &&
      this.resolution.effectiveServiceIds.indexOf(serviceId) >= 0;
  }

  private isGroupAnyEnabled(group: ServiceGroupDefinition): boolean {
    for (let i = 0; i < group.services.length; i++) {
      if (this.isServiceExplicitlyEnabled(group.services[i].id)) {
        return true;
      }
    }
    return false;
  }

  private countGroupSelected(group: ServiceGroupDefinition): number {
    let count: number = 0;
    for (let i = 0; i < group.services.length; i++) {
      const sid: string = group.services[i].id;
      if (this.isServiceExplicitlyEnabled(sid) || this.isServiceAutoIncluded(sid)) {
        count += 1;
      }
    }
    return count;
  }

  private selectedNativeApps(): Array<SplitAppItem> {
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < this.allApps.length; i++) {
      const item: SplitAppItem = this.allApps[i];
      if (item.bundleName.length > 0 && item.selected) {
        out.push(item);
      }
    }
    return out;
  }

  private enabledServicePreviewList(): Array<EnabledServicePreviewItem> {
    const out: Array<EnabledServicePreviewItem> = [];
    for (let g = 0; g < this.serviceGroups.groups.length; g++) {
      const grp: ServiceGroupDefinition = this.serviceGroups.groups[g];
      for (let s = 0; s < grp.services.length; s++) {
        const svc: ServiceRuleItem = grp.services[s];
        const explicit: boolean = this.isServiceExplicitlyEnabled(svc.id);
        const autoDep: boolean = this.isServiceAutoIncluded(svc.id);
        if (explicit || autoDep) {
          out.push({
            id: svc.id,
            titleZh: svc.titleZh,
            iconKey: svc.iconKey,
            autoDependency: autoDep
          });
        }
      }
    }
    return out;
  }

  private policyExplanationAdvanced(): string {
    if (this.routingPolicy === 'designated_only') {
      return this.t().splitPolicyDesignatedDesc;
    }
    if (this.routingPolicy === 'overseas_proxy') {
      return this.t().splitPolicyOverseasDesc;
    }
    return this.t().splitPolicyGlobalDesc;
  }

  /** One app row of the "more apps" list and of the favorites-only list; expands into the app card. */
  @Builder
  private buildAppListRow(entry: AppSearchResultItem) {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Image(this.resolveIconResource(entry.candidate.iconKey))
          .width(28)
          .height(28)
          .borderRadius(7)
          .objectFit(ImageFit.Contain)
          .alt($r('app.media.ic_app_generic'))

        Text(entry.candidate.name)
          .fontSize(13)
          .fontWeight(this.isEntryInstalledOnDevice(entry) ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.isEntryUninstalledLocked(entry)
            ? this.palette().textHint
            : (this.isEntryInstalledOnDevice(entry)
              ? this.palette().textPrimary
              : this.palette().textSecondary))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.isFavoriteAppId(entry.candidate.stableId)) {
          Text('★')
            .fontSize(12)
            .fontColor(this.palette().warnAmber)
        }

        Text(this.quickChipStatusLabel(entry))
          .fontSize(10)
          .fontColor(this.quickChipStatusColor(entry))
          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          .backgroundColor(this.palette().bgCard)
          .borderRadius(999)

        if (!this.isEntryUninstalledLocked(entry)) {
          Text(this.expandedAppPickerId === entry.candidate.stableId ? '收起 ▴' : '设置 ▾')
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .backgroundColor(this.expandedAppPickerId === entry.candidate.stableId
        ? this.palette().activeBlueBg
        : (this.isEntryInstalledOnDevice(entry)
          ? this.palette().bgElevated
          : this.palette().bgCardSubtle))
      .border({
        width: this.expandedAppPickerId === entry.candidate.stableId ? 1.5 : 1,
        color: this.expandedAppPickerId === entry.candidate.stableId
          ? this.palette().primaryBlue
          : (this.isEntryInstalledOnDevice(entry)
            ? this.palette().borderSubtle
            : this.palette().borderHairline)
      })
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .opacity(this.isEntryUninstalledLocked(entry)
        ? 0.42
        : (this.isEntryInstalledOnDevice(entry) ? 1.0 : 0.72))
      .enabled(!this.isEntryUninstalledLocked(entry))
      .accessibilityText(
        `${entry.candidate.name}，${this.quickChipStatusLabel(entry)}${this.isFavoriteAppId(entry.candidate.stableId) ? `，${this.t().splitFavMarked}` : ''}`
      )
      .onClick(() => {
        if (!this.isEntryUninstalledLocked(entry)) {
          this.expandedAppPickerId = this.expandedAppPickerId === entry.candidate.stableId
            ? ''
            : entry.candidate.stableId;
        }
      })

      if (this.expandedAppPickerId === entry.candidate.stableId && !this.isEntryUninstalledLocked(entry)) {
        this.buildPlainAppOptionCard(entry)
      }
    }
    .width('100%')
  }

  /**
   * The ONE node picker behind every "pick a node" entry on this page.
   * `assignedProfileId` is the node this entry currently uses ('' = follows the main node);
   * `multiExitNote` is non-empty when the entry's services are split across several nodes.
   * `onPick` receives the stable profile id ('' = follow the main node) and the node name.
   */
  @Builder
  private buildSharedNodePicker(
    ownerKey: string,
    ownerName: string,
    assignedProfileId: string,
    multiExitNote: string,
    onPick: (profileId: string, profileName: string) => void
  ) {
    Column({ space: 6 }) {
      if (multiExitNote.length > 0) {
        Text(multiExitNote)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().warnAmber)
          .width('100%')
      }

      // Always offered, whatever the search and filters below say.
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.t().nodePickerFollowPrimaryTitle)
            .fontSize(12)
            .fontWeight(multiExitNote.length === 0 && assignedProfileId.length === 0 ? 600 : FontWeight.Medium)
            .fontColor(this.palette().textPrimary)
          Text(this.t().nodePickerFollowPrimaryDesc)
            .fontSize(11)
            .fontColor(this.palette().textMuted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(multiExitNote.length === 0 && assignedProfileId.length === 0 ? '✓' : this.t().nodePickerUseAction)
          .fontSize(12)
          .fontWeight(600)
          .fontColor(
            multiExitNote.length === 0 && assignedProfileId.length === 0
              ? this.palette().primaryBlue
              : this.palette().glowBlue
          )
      }
      .width('100%')
      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor(
        multiExitNote.length === 0 && assignedProfileId.length === 0
          ? this.palette().activeBlueBg
          : this.palette().bgElevated
      )
      .border({
        width: 1,
        color: multiExitNote.length === 0 && assignedProfileId.length === 0
          ? this.palette().primaryBlue
          : this.palette().borderSubtle
      })
      .borderRadius(8)
      .accessibilityText(LocaleManager.fillTemplate(this.t().nodePickerFollowA11y, ['owner'], [ownerName]))
      .onClick(() => {
        onPick('', '');
        this.closeNodePicker();
      })

      if (this.availableNodes.length === 0) {
        Text(this.t().nodePickerNoSavedNodes)
          .fontSize(11)
          .fontColor(this.palette().warnAmber)
          .width('100%')
          .padding({ left: 4, right: 4, top: 2, bottom: 2 })
      } else {
        TextInput({ placeholder: this.t().nodePickerSearchPlaceholder, text: this.nodePickerKeyword })
          .height(ThemeMetrics.TOUCH_MIN)
          .fontSize(13)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textHint)
          .backgroundColor(this.palette().bgElevated)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(8)
          .width('100%')
          .accessibilityText(this.t().nodePickerSearchPlaceholder)
          .onChange((val: string) => {
            this.nodePickerKeyword = val;
          })

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
          ForEach(
            this.nodePickerView(assignedProfileId).sources,
            (opt: NodePickerSourceOption) => {
              Button(`${opt.label} ${opt.nodeCount}`)
                .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .fontSize(11)
                .fontWeight(this.nodePickerSourceId === opt.sourceId ? 600 : FontWeight.Medium)
                .fontColor(this.nodePickerSourceId === opt.sourceId ? this.palette().glowBlue : this.palette().textSecondary)
                .backgroundColor(this.nodePickerSourceId === opt.sourceId ? this.palette().activeBlueBg : this.palette().bgElevated)
                .border({
                  width: 1,
                  color: this.nodePickerSourceId === opt.sourceId ? this.palette().primaryBlue : this.palette().borderSubtle
                })
                .borderRadius(ThemeMetrics.PILL_RADIUS)
                .margin({ right: 6, bottom: 6 })
                .accessibilityText(`${opt.label} ${opt.nodeCount}`)
                .onClick(() => {
                  this.nodePickerSourceId = opt.sourceId;
                })
            },
            (opt: NodePickerSourceOption) => `${ownerKey}_src_${opt.sourceId}_${opt.nodeCount}_${this.nodePickerSourceId === opt.sourceId}`
          )
          if (this.nodePickerView(assignedProfileId).favoriteCount > 0 || this.nodePickerFavoritesOnly) {
            Button(this.t().nodePickerFavoritesOnly)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(11)
              .fontWeight(this.nodePickerFavoritesOnly ? 600 : FontWeight.Medium)
              .fontColor(this.nodePickerFavoritesOnly ? this.palette().glowBlue : this.palette().textSecondary)
              .backgroundColor(this.nodePickerFavoritesOnly ? this.palette().activeBlueBg : this.palette().bgElevated)
              .border({
                width: 1,
                color: this.nodePickerFavoritesOnly ? this.palette().primaryBlue : this.palette().borderSubtle
              })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .margin({ right: 6, bottom: 6 })
              .accessibilityText(this.t().nodePickerFavoritesOnly)
              .onClick(() => {
                this.nodePickerFavoritesOnly = !this.nodePickerFavoritesOnly;
              })
          }
        }
        .width('100%')

        Text(LocaleManager.fillTemplate(
          this.t().nodePickerMatchCount,
          ['n', 'total'],
          [
            String(this.nodePickerView(assignedProfileId).matchedCount),
            String(this.nodePickerView(assignedProfileId).totalCount)
          ]
        ))
          .fontSize(11)
          .fontColor(this.palette().textHint)
          .width('100%')

        if (this.nodePickerView(assignedProfileId).rows.length === 0) {
          Text(this.t().nodePickerNoMatch)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().warnAmber)
            .width('100%')
          Button(this.t().nodePickerClearFilters)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().activeBlueBg)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .accessibilityText(this.t().nodePickerClearFilters)
            .onClick(() => {
              this.resetNodePickerFilters();
            })
        } else {
          ForEach(
            this.nodePickerView(assignedProfileId).rows,
            (row: NodePickerRow) => {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                    Text(row.name)
                      .fontSize(12)
                      .fontWeight(row.isAssigned ? 600 : FontWeight.Medium)
                      .fontColor(this.palette().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ right: 6 })
                    if (row.isAssigned) {
                      Text(this.t().nodePickerAssignedBadge)
                        .fontSize(10)
                        .fontColor(this.palette().glowBlue)
                        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(4)
                        .margin({ right: 4 })
                    }
                    if (row.isPrimary) {
                      Text(this.t().nodePickerPrimaryBadge)
                        .fontSize(10)
                        .fontColor(this.palette().textSecondary)
                        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                        .backgroundColor(this.palette().bgCardSubtle)
                        .borderRadius(4)
                        .margin({ right: 4 })
                    }
                    if (row.isFavorite) {
                      Text(`★ ${this.t().nodePickerFavoriteBadge}`)
                        .fontSize(10)
                        .fontColor(this.palette().warnAmber)
                    }
                  }
                  .width('100%')
                  Text(row.metaLabel)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  // The most recent check result; an older value is only ever shown below as an old record.
                  Text(row.statusLabel)
                    .fontSize(11)
                    .fontWeight(row.statusTone === 'error' ? 600 : FontWeight.Regular)
                    .fontColor(this.nodePickerToneColor(row.statusTone))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (row.staleNote.length > 0) {
                    Text(row.staleNote)
                      .fontSize(10)
                      .lineHeight(14)
                      .fontColor(this.palette().textHint)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(row.isAssigned ? '✓' : this.t().nodePickerUseAction)
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(row.isAssigned ? this.palette().primaryBlue : this.palette().glowBlue)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor(row.isAssigned ? this.palette().activeBlueBg : this.palette().bgElevated)
              .border({
                width: 1,
                color: row.isAssigned ? this.palette().primaryBlue : this.palette().borderSubtle
              })
              .borderRadius(8)
              .accessibilityText(
                `${LocaleManager.fillTemplate(this.t().nodePickerPickA11y, ['owner', 'node'], [ownerName, row.name])}. ${row.statusLabel}${row.staleNote.length > 0 ? `. ${row.staleNote}` : ''}`
              )
              .onClick(() => {
                onPick(row.profileId, row.name);
                this.closeNodePicker();
              })
            },
            (row: NodePickerRow) => `${ownerKey}_node_${row.profileId}_${row.isAssigned}_${row.isPrimary}_${row.isFavorite}_${row.statusLabel}_${row.staleNote}_${row.metaLabel}`
          )
          if (this.nodePickerView(assignedProfileId).hiddenCount > 0) {
            Text(LocaleManager.fillCount(
              this.t().nodePickerMoreHidden,
              this.nodePickerView(assignedProfileId).hiddenCount
            ))
              .fontSize(11)
              .lineHeight(16)
              .fontColor(this.palette().textHint)
              .width('100%')
          }
        }
      }
    }
    .width('100%')
  }

  @Builder
  private buildRadioIndicator(selected: boolean, enabled: boolean) {
    Row() {
      if (selected) {
        Image($r('app.media.ic_check'))
          .width(11)
          .height(11)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().textOnAccent)
      }
    }
    .width(20)
    .height(20)
    .borderRadius(10)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(selected ? this.palette().primaryBlue : Color.Transparent)
    .border({
      width: selected ? 0 : 1.5,
      color: enabled ? this.palette().borderSubtle : this.palette().borderHairline
    })
  }

  @Builder
  private buildCheckboxIndicator(checked: boolean) {
    Row() {
      if (checked) {
        Image($r('app.media.ic_check'))
          .width(12)
          .height(12)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().textOnAccent)
      }
    }
    .width(22)
    .height(22)
    .borderRadius(6)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(checked ? this.palette().primaryBlue : Color.Transparent)
    .border({
      width: checked ? 0 : 1.5,
      color: this.palette().borderSubtle
    })
  }

  /**
   * Plain-language Scope Expansion Confirmation or Blocked Config Banner.
   * Zero jargon; explicitly states final selected apps, whether replacing prior scope,
   * host background traffic & isolated child process / IPv6 caveats, and reconnect requirement.
   */
  @Builder
  private buildPlainScopeConfirmationOrErrorBanner() {
    if (this.resolution.requiresScopeConfirmation) {
      Column({ space: 10 }) {
        Text(this.manualConfirmationPreview.hasManualPresetSelection
          ? this.t().splitConfirmManualTitle
          : this.t().splitConfirmExpandedTitle)
          .fontSize(15)
          .fontWeight(600)
          .fontColor(this.palette().warnAmber)
          .width('100%')

        Text(this.t().splitConfirmSubtitle)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.palette().textSecondary)
          .width('100%')

        Column({ space: 4 }) {
          if (this.manualConfirmationPreview.hasManualPresetSelection && this.manualConfirmationPreview.warningLines.length > 0) {
            ForEach(this.manualConfirmationPreview.warningLines, (line: string) => {
              Text(`• ${line}`)
                .fontSize(12)
                .lineHeight(18)
                .fontColor(this.palette().textPrimary)
                .width('100%')
            }, (line: string, idx: number) => `mprev_${idx}_${line}`)
          } else {
            ForEach(this.expansionImpactLines, (line: string) => {
              Text(`• ${line}`)
                .fontSize(12)
                .lineHeight(18)
                .fontColor(this.palette().textPrimary)
                .width('100%')
            }, (line: string, idx: number) => `exp_${idx}_${line}`)
          }
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

        Row({ space: 8 }) {
          Button(this.t().splitConfirmApproveBtn)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().textOnAccent)
            .backgroundColor(this.palette().buttonBlue)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .accessibilityText(this.t().splitConfirmApproveBtn)
            .onClick(() => {
              this.onConfirmScopeExpansion();
            })
          Button(this.t().splitConfirmCancelBtn)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .accessibilityText(this.t().splitConfirmCancelBtn)
            .onClick(() => {
              this.onCancelScopeExpansion();
            })
        }
        .width('100%')

        if (this.hasManualRevertSnapshot) {
          Button(this.t().splitConfirmRevertAllBtn)
            .width('100%')
            .constraintSize({ minHeight: 40 })
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .onClick(() => {
              this.onRevertManualPresetChanges();
            })
        }
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().warnBg)
      .border({ width: 1, color: this.palette().warnBorder })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
    } else if (!this.resolution.valid && this.resolution.errorMessage.length > 0) {
      Column({ space: 10 }) {
        Text(this.t().splitEmptyAppsTitle)
          .fontSize(15)
          .fontWeight(600)
          .fontColor(this.palette().errorRed)
          .width('100%')
        Text(this.resolution.errorCode === 'ERR_SPLIT_ALLOW_LIST_EMPTY'
          ? this.t().splitEmptyAppsBody
          : this.draftPlainSummary.explanation)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.palette().textSecondary)
          .width('100%')
        Row({ space: 8 }) {
          if (this.hasManualRevertSnapshot) {
            Button(this.t().splitOneClickRevertBtn)
              .layoutWeight(1)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textOnAccent)
              .backgroundColor(this.palette().buttonBlue)
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .onClick(() => {
                this.onRevertManualPresetChanges();
              })
          }
          Button(this.t().splitResetDefaultBtn)
            .layoutWeight(1)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.hasManualRevertSnapshot ? this.palette().textSecondary : this.palette().textOnAccent)
            .backgroundColor(this.hasManualRevertSnapshot ? this.palette().bgCard : this.palette().buttonBlue)
            .border({ width: this.hasManualRevertSnapshot ? 1 : 0, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .onClick(() => {
              this.onResetConservativeDefault();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().errorBg)
      .border({ width: 1, color: this.palette().errorBorder })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
    }
  }

  /**
   * Plain-language "原状态 vs 改后影响" card shown when user edits split settings while connected.
   * Buttons strictly read 「重新连接并生效」 and 「撤销修改」.
   */
  @Builder
  private buildConnectedPendingChangesCard() {
    if (this.pendingChangePreview.hasPendingChanges) {
      Column({ space: 10 }) {
        Text(this.t().splitPendingReconnectTitle)
          .fontSize(14)
          .fontWeight(600)
          .fontColor(this.palette().warnAmber)
          .width('100%')

        Column({ space: 4 }) {
          Text(this.t().splitPendingPrevStateLabel)
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().textMuted)
            .width('100%')
          Text(this.pendingChangePreview.previousStateLine)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.palette().textSecondary)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

        Column({ space: 4 }) {
          Text('改后影响（重连后按此运行）')
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .width('100%')
          Text(this.pendingChangePreview.nextImpactLine)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.palette().textPrimary)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

        Row({ space: 8 }) {
          Button(this.isReconnectingApply ? '正在重新连接…' : '重新连接并生效')
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().textOnAccent)
            .backgroundColor(this.palette().buttonBlue)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .enabled(this.pendingChangePreview.canReconnectApply && !this.isReconnectingApply)
            .accessibilityText('重新连接并让新的分流设置生效')
            .onClick(() => {
              this.onReconnectApplyChanges();
            })

          if (this.pendingChangePreview.canRevertDraft) {
            Button('撤销修改')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontColor(this.palette().textSecondary)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .enabled(!this.isReconnectingApply)
              .accessibilityText('撤销刚才的修改并保持当前生效设置')
              .onClick(() => {
                this.onRevertPendingDraft();
              })
          }
        }
        .width('100%')
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().warnBg)
      .border({ width: 1, color: this.palette().warnBorder })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
    }
  }

  /**
   * Bug 3 UI: Explicitly distinguishes removing a single-app rule from restoring the overall
   * prior mode/scope (e.g. reverting from "只管 QQ · 全部用 VPN" back to "只管华为浏览器 · 自动选择"),
   * with mandatory preview, confirmation, and cancel (NEVER silent!).
   */
  @Builder
  private buildPreSafePlanRestoreCard() {
    if (this.preSafePlanPreview.available) {
      Column({ space: 10 }) {
        Text('提示：你之前切换了整体上网方式')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().glowBlue)
          .width('100%')

        Text(this.preSafePlanPreview.differenceSummary)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.palette().textSecondary)
          .width('100%')

        Column({ space: 5 }) {
          Text(this.preSafePlanPreview.currentModeLine)
            .fontSize(12)
            .lineHeight(17)
            .fontWeight(600)
            .fontColor(this.palette().textPrimary)
            .width('100%')
          Text(this.preSafePlanPreview.previousModeLine)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().textMuted)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

        if (!this.showPreSafePlanRestoreConfirm) {
          Button('预览并恢复之前的上网方式')
            .width('100%')
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .accessibilityText('预览恢复之前的整体上网方式')
            .onClick(() => {
              this.showPreSafePlanRestoreConfirm = true;
            })
        } else {
          Text(this.preSafePlanPreview.impactNote)
            .fontSize(11)
            .lineHeight(17)
            .fontColor(this.palette().warnAmber)
            .width('100%')

          Row({ space: 8 }) {
            Button('确认恢复之前的上网方式')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textOnAccent)
              .backgroundColor(this.palette().buttonBlue)
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .onClick(() => {
                this.showPreSafePlanRestoreConfirm = false;
                this.onRestorePreSafePlanScope(this.preSafePlanPreview.reasonAppStableId);
              })

            Button('取消，保持现状')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontColor(this.palette().textSecondary)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .onClick(() => {
                this.showPreSafePlanRestoreConfirm = false;
              })
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().activeBlueBg)
      .border({ width: 1, color: this.palette().primaryBlue })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
    }
  }

  private canStartRulePackOperation(): boolean {
    return !this.rulePackBusy && !this.rulePackImporting && !this.rulePackPreviewReady &&
      this.pendingRulePackPreview === null;
  }

  // Independent rule pack update: trusted publishers, import from a file, check a trusted address,
  // preview, then apply while disconnected. Nothing here requests or imports anything without a tap.
  @Builder
  private buildRulePackUpdateSection() {
    Column({ space: 8 }) {
      Text(this.t().rulePackUpdateIntro)
        .fontSize(11)
        .lineHeight(16)
        .fontColor(this.palette().textSecondary)
        .width('100%')

      Text(this.t().rulePackPublishersTitle)
        .fontSize(12)
        .fontWeight(600)
        .fontColor(this.palette().textPrimary)
        .width('100%')

      if (this.rulePackPublishers.length === 0) {
        Text(this.t().rulePackNoPublisher)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().warnAmber)
          .width('100%')
      }

      ForEach(this.rulePackPublishers, (p: RulePackPublisher) => {
        Column({ space: 6 }) {
          Text(LocaleManager.fillTemplate(
            this.t().rulePackPublisherLine,
            ['name', 'key', 'host'],
            [p.name, p.keyId, p.updateUrl.length > 0 ? RulePackUpdate.maskUrlHost(p.updateUrl) : this.t().rulePackPublisherNoUrl]
          ))
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().textSecondary)
            .width('100%')
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End, alignItems: ItemAlign.Center }) {
            if (p.updateUrl.length > 0) {
              Button(this.t().rulePackCheckUpdate)
                .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .fontSize(11)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .borderRadius(ThemeMetrics.PILL_RADIUS)
                .margin({ right: 8, bottom: 4 })
                .enabled(this.canStartRulePackOperation())
                .accessibilityText(LocaleManager.fillTemplate(
                  this.t().rulePackCheckUpdateA11y,
                  ['host'],
                  [RulePackUpdate.maskUrlHost(p.updateUrl)]
                ))
                .onClick(() => {
                  this.onCheckRulePackUpdate(p.keyId);
                })
            }
            Button(this.t().rulePackRemovePublisher)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(11)
              .fontColor(this.palette().errorRed)
              .backgroundColor(this.palette().errorBg)
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .margin({ bottom: 4 })
              .enabled(this.canStartRulePackOperation())
              .accessibilityText(`${this.t().rulePackRemovePublisher} ${p.name}`)
              .onClick(() => {
                this.onRemoveRulePackPublisher(p.keyId);
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCardSubtle)
        .borderRadius(ThemeMetrics.INNER_RADIUS)
      }, (p: RulePackPublisher) => p.keyId)

      Button(this.rpAddExpanded ? `${this.t().rulePackAddPublisher} ▴` : `${this.t().rulePackAddPublisher} ▾`)
        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
        .width('100%')
        .fontSize(11)
        .fontColor(this.palette().textSecondary)
        .backgroundColor(this.palette().bgElevated)
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .accessibilityText(this.t().rulePackAddPublisher)
        .onClick(() => {
          this.rpAddExpanded = !this.rpAddExpanded;
        })

      if (this.rpAddExpanded) {
        Column({ space: 6 }) {
          TextInput({ text: this.rpAddName, placeholder: this.t().rulePackAddName })
            .width('100%')
            .height(ThemeMetrics.TOUCH_MIN)
            .fontSize(12)
            .maxLength(40)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .accessibilityText(this.t().rulePackAddName)
            .onChange((val: string) => {
              this.rpAddName = val;
            })
          Row({ space: 8 }) {
            Button(this.rpAddAlgorithm === 'ed25519' ? '✓ Ed25519' : 'Ed25519')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .layoutWeight(1)
              .fontSize(11)
              .fontColor(this.rpAddAlgorithm === 'ed25519' ? this.palette().glowBlue : this.palette().textSecondary)
              .backgroundColor(this.rpAddAlgorithm === 'ed25519' ? this.palette().activeBlueBg : this.palette().bgCard)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .onClick(() => {
                this.rpAddAlgorithm = 'ed25519';
              })
            Button(this.rpAddAlgorithm === 'ecdsa-p256-sha256' ? '✓ ECDSA P-256' : 'ECDSA P-256')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .layoutWeight(1)
              .fontSize(11)
              .fontColor(this.rpAddAlgorithm === 'ecdsa-p256-sha256' ? this.palette().glowBlue : this.palette().textSecondary)
              .backgroundColor(this.rpAddAlgorithm === 'ecdsa-p256-sha256' ? this.palette().activeBlueBg : this.palette().bgCard)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .onClick(() => {
                this.rpAddAlgorithm = 'ecdsa-p256-sha256';
              })
          }
          .width('100%')
          TextArea({ text: this.rpAddKey, placeholder: this.t().rulePackAddKey })
            .width('100%')
            .height(88)
            .fontSize(11)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .accessibilityText(this.t().rulePackAddKey)
            .onChange((val: string) => {
              this.rpAddKey = val;
            })
          TextInput({ text: this.rpAddUrl, placeholder: this.t().rulePackAddUrl })
            .width('100%')
            .height(ThemeMetrics.TOUCH_MIN)
            .fontSize(12)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .accessibilityText(this.t().rulePackAddUrl)
            .onChange((val: string) => {
              this.rpAddUrl = val;
            })
          Button(this.t().rulePackAddConfirm)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .width('100%')
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().activeBlueBg)
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .enabled(this.canStartRulePackOperation() && this.rpAddName.trim().length > 0 && this.rpAddKey.trim().length > 0)
            .accessibilityText(this.t().rulePackAddConfirm)
            .onClick(() => {
              this.onAddRulePackPublisher(this.rpAddName, this.rpAddAlgorithm, this.rpAddKey, this.rpAddUrl);
            })
        }
        .width('100%')
      }

      Button(this.t().rulePackImportFile)
        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
        .width('100%')
        .fontSize(12)
        .fontWeight(600)
        .fontColor(this.palette().glowBlue)
        .backgroundColor(this.palette().activeBlueBg)
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .enabled(this.canStartRulePackOperation() && this.rulePackPublishers.length > 0)
        .accessibilityText(`${this.t().rulePackImportFile}. ${this.t().rulePackImportHint}`)
        .onClick(() => {
          this.onImportRulePackFile();
        })
      Text(this.t().rulePackImportHint)
        .fontSize(10)
        .lineHeight(15)
        .fontColor(this.palette().textHint)
        .width('100%')

      if (this.rulePackPreviewReady) {
        Column({ space: 6 }) {
          Text(this.t().rulePackPreviewTitle)
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().textPrimary)
            .width('100%')
          ForEach(this.rulePackPreviewLines, (line: string) => {
            Text(line)
              .fontSize(11)
              .lineHeight(16)
              .fontColor(this.palette().textSecondary)
              .width('100%')
          }, (line: string, idx: number) => `${idx}:${line}`)
          if (this.rulePackSessionActive) {
            Text(this.t().rulePackNeedDisconnect)
              .fontSize(11)
              .lineHeight(16)
              .fontColor(this.palette().warnAmber)
              .width('100%')
          }
          Row({ space: 8 }) {
            Button(this.t().rulePackApply)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .layoutWeight(1)
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().successGreen)
              .backgroundColor(this.palette().successBg)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .enabled(!this.rulePackSessionActive && !this.rulePackBusy && !this.rulePackImporting &&
                this.pendingRulePackPreview === null)
              .accessibilityText(this.rulePackSessionActive
                ? `${this.t().rulePackApply}. ${this.t().rulePackNeedDisconnect}`
                : `${this.t().rulePackApply}. ${this.t().rulePackPreviewEffect}`)
              .onClick(() => {
                this.onApplyRulePackPreview();
              })
            Button(this.t().rulePackDiscard)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .layoutWeight(1)
              .fontSize(12)
              .fontColor(this.palette().textSecondary)
              .backgroundColor(this.palette().bgElevated)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .accessibilityText(this.t().rulePackDiscard)
              .onClick(() => {
                this.onDiscardRulePackPreview();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCardSubtle)
        .border({ width: 1, color: this.palette().primaryBlue })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
      }

      if (this.rulePackUpdateMessage.length > 0) {
        Text(this.rulePackUpdateMessage)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.rulePackUpdateMessageIsError ? this.palette().errorRed : this.palette().successGreen)
          .width('100%')
          .accessibilityText(this.rulePackUpdateMessage)
      }
    }
    .width('100%')
  }

  /**
   * Renders the capability-gated 3-option picker for a single app:
   * ONLY 「自动选择（推荐）」「总是用 VPN」「不用 VPN」 + 1 concrete effect line each.
   * Un-realizable options are disabled and clearly explained; website rules are explicitly separated from whole App.
   */
  @Builder
  private buildPlainAppOptionCard(item: AppSearchResultItem) {
    this.buildEvaluatedPlanCard(
      item,
      SplitPlainLanguagePresenter.evaluateAppOptionPlan(
        item,
        this.getExceptionPolicy(item.candidate.stableId),
        this.resolution,
        this.allApps,
        this.serviceGroups,
        this.preSafePlanSnapshot,
        this.getAssignedNodeId(item.candidate.stableId),
        this.getAssignedNodeName(item.candidate.stableId)
      )
    )
  }

  @Builder
  private buildEvaluatedPlanCard(item: AppSearchResultItem, plan: AppPlainOptionPlan) {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Image(this.resolveIconResource(item.candidate.iconKey))
          .width(38)
          .height(38)
          .borderRadius(10)
          .objectFit(ImageFit.Contain)
          .alt($r('app.media.ic_app_generic'))

        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(plan.appName)
              .fontSize(15)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(plan.scopeKindBadge)
              .fontSize(10)
              .fontWeight(600)
              .fontColor(plan.hasConflict
                ? this.palette().warnAmber
                : (plan.isIdentityVerified
                  ? this.palette().successGreen
                  : (plan.isWebsiteRuleOnly ? this.palette().glowBlue : this.palette().warnAmber)))
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .backgroundColor(plan.hasConflict
                ? this.palette().warnBg
                : (plan.isIdentityVerified
                  ? this.palette().successBg
                  : (plan.isWebsiteRuleOnly ? this.palette().activeBlueBg : this.palette().warnBg)))
              .borderRadius(999)
          }
          .alignItems(VerticalAlign.Center)

          if (plan.statusNotice.length > 0) {
            Text(plan.statusNotice)
              .fontSize(11)
              .lineHeight(16)
              .fontColor(plan.hasConflict || !plan.isIdentityVerified ? this.palette().warnAmber : this.palette().textMuted)
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // Star: only adds or removes this app from the favorites list, nothing about routing changes.
        Button(this.isFavoriteAppId(item.candidate.stableId) ? '★' : '☆')
          .constraintSize({ minWidth: ThemeMetrics.TOUCH_MIN, minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(18)
          .fontColor(this.isFavoriteAppId(item.candidate.stableId) ? this.palette().warnAmber : this.palette().textMuted)
          .backgroundColor(Color.Transparent)
          .accessibilityText(LocaleManager.fillTemplate(
            this.isFavoriteAppId(item.candidate.stableId) ? this.t().splitFavRemoveA11y : this.t().splitFavAddA11y,
            ['app'],
            [plan.appName]
          ))
          .onClick(() => {
            this.onToggleFavoriteApp(item.candidate.stableId);
          })
      }
      .width('100%')

      if (!plan.isIdentityVerified && item.candidate.variantType === 'native_app' && item.candidate.linkedServiceIds.length === 0) {
        Row({ space: 8 }) {
          Button('检测本机是否安装')
            .layoutWeight(1)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().successGreen)
            .backgroundColor(this.palette().successBg)
            .border({ width: 1, color: this.palette().successGreen })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .accessibilityText(`按需检测本机是否安装 ${plan.appName}，不改变分流范围`)
            .onClick(() => {
              this.onProbeSingleNativeApp(plan.stableId);
            })

          if (item.candidate.referenceBundleName !== undefined && plan.currentPolicy === 'auto') {
            Button('使用已核对的标识')
              .layoutWeight(1)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().glowBlue)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().primaryBlue })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .accessibilityText(`使用 ${plan.appName} 已核对的标识，分流范围不变`)
              .onClick(() => {
                this.onEnableReferenceIdentity(plan.stableId);
              })
          }
        }
        .width('100%')
      }

      // Bug 2: Explicit conflict details block when higher-priority manual direct rules override this app's websites
      if (plan.conflictingDomainsText.length > 0) {
        Column({ space: 4 }) {
          Text(`优先级更高的手动直连网站：${plan.conflictingDomainsText}`)
            .fontSize(11)
            .lineHeight(17)
            .fontWeight(600)
            .fontColor(this.palette().warnAmber)
            .width('100%')
          if (plan.remainingProxyDomainsText.length > 0) {
            Text(`其余仍会走 VPN 的网站：${plan.remainingProxyDomainsText}`)
              .fontSize(11)
              .lineHeight(17)
              .fontColor(this.palette().textSecondary)
              .width('100%')
          }
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().warnBg)
        .border({ width: 1, color: this.palette().warnBorder })
        .borderRadius(ThemeMetrics.PILL_RADIUS)
      }

      // Strictly 3 plain choices with 1-line concrete effect; only realizable options are clickable!
      ForEach(plan.options, (opt: PlainAppOptionChoice) => {
        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Row({ space: 6 }) {
              Text(opt.label)
                .fontSize(13)
                .fontWeight(opt.selected ? 600 : FontWeight.Medium)
                .fontColor(opt.enabled ? this.palette().textPrimary : this.palette().textHint)
              if (opt.selected) {
                Text('当前已选')
                  .fontSize(10)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(999)
              } else if (!opt.enabled) {
                Text('暂不可用')
                  .fontSize(10)
                  .fontColor(this.palette().textHint)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                  .backgroundColor(this.palette().bgCard)
                  .borderRadius(999)
              }
            }
            Text(opt.effectLine)
              .fontSize(11)
              .lineHeight(17)
              .fontColor(opt.enabled ? this.palette().textSecondary : this.palette().textHint)
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          this.buildRadioIndicator(opt.selected, opt.enabled)
        }
        .width('100%')
        .constraintSize({ minHeight: 54 })
        .padding(12)
        .backgroundColor(opt.selected
          ? this.palette().activeBlueBg
          : (opt.enabled ? this.palette().bgCard : this.palette().bgCanvas))
        .border({
          width: opt.selected ? 1.5 : 1,
          color: opt.selected ? this.palette().primaryBlue : this.palette().borderHairline
        })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .opacity(opt.enabled ? 1.0 : 0.72)
        .enabled(opt.enabled)
        .accessibilityText(`${plan.appName}，${opt.label}，${opt.effectLine}`)
        .onClick(() => {
          if (opt.enabled) {
            this.onSetAppException(plan.stableId, opt.policy);
          }
        })
      }, (opt: PlainAppOptionChoice) => `${plan.stableId}_${opt.policy}_${opt.enabled}_${opt.selected}_${plan.targetProfileId ?? ''}`)

      // Optional per-app dedicated node picker (e.g. LinkedIn -> US node, Google Photos -> Singapore node)
      if (plan.canSelectTargetNode === true) {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text('指定节点（可选）')
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
              Text(
                plan.targetProfileName !== undefined && plan.targetProfileName.length > 0
                  ? `当前已指定：${plan.targetProfileName}`
                  : '当前跟随主节点（默认）'
              )
                .fontSize(11)
                .fontColor(
                  plan.targetProfileName !== undefined && plan.targetProfileName.length > 0
                    ? this.palette().glowBlue
                    : this.palette().textMuted
                )
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.expandedNodePickerAppId === plan.stableId ? '收起' : '选择节点')
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().glowBlue)
          }
          .width('100%')
          .constraintSize({ minHeight: 44 })
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .backgroundColor(this.palette().bgCard)
          .border({
            width: 1,
            color: plan.targetProfileId !== undefined && plan.targetProfileId.length > 0
              ? this.palette().primaryBlue
              : this.palette().borderSubtle
          })
          .borderRadius(10)
          .accessibilityText(`为 ${plan.appName} 选择指定节点`)
          .onClick(() => {
            this.toggleNodePicker(plan.stableId);
          })

          if (this.expandedNodePickerAppId === plan.stableId) {
            Column({ space: 6 }) {
              if (plan.nodeAssignmentNote !== undefined && plan.nodeAssignmentNote.length > 0) {
                Text(plan.nodeAssignmentNote)
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
                  .width('100%')
              }

              this.buildSharedNodePicker(
                plan.stableId,
                plan.appName,
                plan.targetProfileId ?? '',
                this.isMultiServiceSplitExit(plan.stableId)
                  ? `当前为分服务出口：${this.getPerServiceNodeBreakdownText(plan.stableId)}。点下方任意节点可将全部关联服务统一切换（若影响其他应用会先提示确认）。`
                  : '',
                (profileId: string, profileName: string): void => {
                  this.onSetAppTargetNode(plan.stableId, profileId, profileName);
                }
              )
            }
            .width('100%')
            .padding(8)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(10)
          }
        }
        .width('100%')
      } else if (plan.nodeAssignmentNote !== undefined && plan.nodeAssignmentNote.length > 0) {
        Text(plan.nodeAssignmentNote)
          .fontSize(11)
          .fontColor(this.palette().textMuted)
          .width('100%')
          .padding({ left: 2, right: 2 })
      }

      // Feasible next step for unverified apps
      if (plan.feasibleNextStep.length > 0 && plan.safePlans.length === 0) {
        Text(`下一步建议：${plan.feasibleNextStep}`)
          .fontSize(11)
          .fontColor(this.palette().textMuted)
          .width('100%')
          .padding({ left: 2, right: 2 })
      }

      // Safe conflict resolution plan(s) with explicit impact preview (e.g. QQ vs CN-direct, Bug 2 manual direct override, Bug 5 designated_only)
      ForEach(plan.safePlans, (sp: PlainConflictSafePlan) => {
        Column({ space: 6 }) {
          Text(sp.title)
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .width('100%')
          Text(sp.impactPreview)
            .fontSize(11)
            .fontColor(this.palette().textSecondary)
            .width('100%')

          if (sp.actionKind === 'remove_conflicting_direct_domains') {
            if (this.confirmingPickerConflictId === plan.stableId) {
              Row({ space: 8 }) {
                Button('确认移除冲突直连')
                  .constraintSize({ minHeight: 44 })
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.confirmingPickerConflictId = '';
                    this.onApplySafePlanForApp(plan.stableId, sp.actionKind);
                  })
                Button('取消，保留手动直连')
                  .constraintSize({ minHeight: 44 })
                  .fontSize(12)
                  .fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCard)
                  .border({ width: 1, color: this.palette().borderSubtle })
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.confirmingPickerConflictId = '';
                  })
              }
              .width('100%')
            } else {
              Row({ space: 8 }) {
                Button('移除冲突直连（需确认）')
                  .constraintSize({ minHeight: 44 })
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.confirmingPickerConflictId = plan.stableId;
                  })
                Button('保留当前手动直连')
                  .constraintSize({ minHeight: 44 })
                  .fontSize(12)
                  .fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCard)
                  .border({ width: 1, color: this.palette().borderSubtle })
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.confirmingPickerConflictId = '';
                    this.expandedAppPickerId = '';
                  })
              }
              .width('100%')
            }
          } else {
            Button(sp.buttonLabel)
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textOnAccent)
              .backgroundColor(this.palette().buttonBlue)
              .borderRadius(8)
              .onClick(() => {
                this.onApplySafePlanForApp(plan.stableId, sp.actionKind);
              })
          }
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().activeBlueBg)
        .border({ width: 1, color: this.palette().primaryBlue })
        .borderRadius(10)
      }, (sp: PlainConflictSafePlan) => `${plan.stableId}_${sp.actionKind}_${this.confirmingPickerConflictId === plan.stableId}`)
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD_COMPACT)
    .backgroundColor(this.palette().bgCardSubtle)
    .border({ width: 1, color: this.palette().borderHairline })
    .borderRadius(16)
  }

  @Builder
  private buildPolicyPillAdvanced(label: string, target: RoutingFallbackPolicy) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.routingPolicy === target ? 600 : FontWeight.Normal)
      .fontColor(this.routingPolicy === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: 40 })
      .padding({ top: 8, bottom: 8, left: 6, right: 6 })
      .backgroundColor(this.routingPolicy === target ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(9)
      .layoutWeight(1)
      .onClick(() => {
        if (this.routingPolicy !== target) {
          this.onSelectRoutingPolicy(target);
        }
      })
  }

  @Builder
  private buildRoutePredictionBlock(sectionTitle: string, res: LocalRoutePredictionResult) {
    Column({ space: 4 }) {
      Text(sectionTitle)
        .fontSize(11)
        .fontWeight(600)
        .fontColor(this.palette().textMuted)
        .width('100%')
      Text(res.outboundLabel)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.routeCategoryColor(res.category))
        .width('100%')
      Text(res.reasonSummary)
        .fontSize(11)
        .lineHeight(16)
        .fontColor(this.palette().textSecondary)
        .width('100%')
      if (res.dnsSummary.length > 0) {
        Text(`DNS: ${res.dnsSummary}`)
          .fontSize(10)
          .fontColor(this.palette().textHint)
          .width('100%')
      }
      if (res.rulePackVersion.length > 0 || res.outboundTag.length > 0) {
        Text(`${res.outboundTag.length > 0 ? `出口标识：${res.outboundTag}` : ''}${res.outboundTag.length > 0 && res.rulePackVersion.length > 0 ? ' · ' : ''}${res.rulePackVersion.length > 0 ? `规则包 v${res.rulePackVersion}` : ''}`)
          .fontSize(10)
          .fontColor(this.palette().textHint)
          .width('100%')
      }
      if (res.caveatSummary.length > 0) {
        Text(res.caveatSummary)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().warnAmber)
          .width('100%')
      }
    }
    .width('100%')
    .padding(10)
    .backgroundColor(this.palette().bgCardSubtle)
    .border({ width: 1, color: this.palette().borderHairline })
    .borderRadius(ThemeMetrics.INNER_RADIUS)
  }

  @Builder
  private buildLocalRoutePredictorCard() {
    Column({ space: 10 }) {
      Text(this.t().splitRouteCheckTitle)
        .fontSize(15)
        .fontWeight(600)
        .fontColor(this.palette().textPrimary)
        .width('100%')

      Text(this.t().splitRouteCheckSubtitle)
        .fontSize(12)
        .lineHeight(17)
        .fontColor(this.palette().textMuted)
        .width('100%')

      if (this.ipv6CoverageNote.length > 0) {
        Text(this.ipv6CoverageNote)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textHint)
          .width('100%')
      }

      TextInput({
        text: this.routeCheckAppQuery,
        placeholder: this.t().splitRouteFilterPlaceholder
      })
        .width('100%')
        .height(ThemeMetrics.TOUCH_MIN)
        .fontSize(12)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textHint)
        .backgroundColor(this.palette().bgInput)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .onChange((val: string) => {
          this.routeCheckAppQuery = val;
        })

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
        ForEach(this.getRoutePredictorCatalogOptions(), (preset: RoutePredictionAppInput) => {
          Button(preset.label)
            .constraintSize({ minHeight: 36 })
            .fontSize(11)
            .fontWeight(this.routeCheckSelectedAppKey === this.buildRouteOptionKey(preset) ? 600 : FontWeight.Normal)
            .fontColor(this.routeCheckSelectedAppKey === this.buildRouteOptionKey(preset)
              ? this.palette().textOnAccent
              : this.palette().textSecondary)
            .backgroundColor(this.routeCheckSelectedAppKey === this.buildRouteOptionKey(preset)
              ? this.palette().buttonBlue
              : this.palette().bgCardSubtle)
            .border({
              width: this.routeCheckSelectedAppKey === this.buildRouteOptionKey(preset) ? 0 : 1,
              color: this.palette().borderHairline
            })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.selectRoutePredictorApp(preset);
            })
        }, (preset: RoutePredictionAppInput) => `rp_${this.buildRouteOptionKey(preset)}_${this.routeCheckSelectedAppKey === this.buildRouteOptionKey(preset)}`)
      }
      .width('100%')

      if (this.routeCheckSelectedAppWebsiteOnly) {
        Column({ space: 6 }) {
          Text(this.t().splitRouteWebCarrierPrompt)
            .fontSize(11)
            .fontColor(this.palette().textSecondary)
            .width('100%')
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
            ForEach(this.getRoutePredictorWebCarrierOptions(), (carrier: RoutePredictionAppInput) => {
              Button(carrier.label)
                .constraintSize({ minHeight: 34 })
                .fontSize(11)
                .fontWeight(this.routeCheckWebCarrierBundle === carrier.bundleName ? 600 : FontWeight.Normal)
                .fontColor(this.routeCheckWebCarrierBundle === carrier.bundleName
                  ? this.palette().textOnAccent
                  : this.palette().textSecondary)
                .backgroundColor(this.routeCheckWebCarrierBundle === carrier.bundleName
                  ? this.palette().buttonBlue
                  : this.palette().bgCardSubtle)
                .border({
                  width: this.routeCheckWebCarrierBundle === carrier.bundleName ? 0 : 1,
                  color: this.palette().borderHairline
                })
                .borderRadius(ThemeMetrics.PILL_RADIUS)
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  this.routeCheckWebCarrierBundle = carrier.bundleName;
                  this.routeCheckResult = null;
                })
            }, (carrier: RoutePredictionAppInput) => `rpc_${carrier.bundleName}_${this.routeCheckWebCarrierBundle === carrier.bundleName}`)
          }
          .width('100%')
        }
        .width('100%')
        .padding(8)
        .backgroundColor(this.palette().bgCardSubtle)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
      }

      TextInput({
        text: this.routeCheckDomainInput,
        placeholder: this.t().splitRouteCheckPlaceholder
      })
        .width('100%')
        .height(ThemeMetrics.TOUCH_MIN)
        .fontSize(13)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textHint)
        .backgroundColor(this.palette().bgInput)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .onChange((val: string) => {
          this.routeCheckDomainInput = val;
          this.routeCheckResult = null;
        })
        .onSubmit(() => {
          this.runLocalRoutePrediction();
        })

      Row({ space: 8 }) {
        Button(this.t().splitRouteCheckBtn)
          .layoutWeight(1)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(13)
          .fontWeight(600)
          .fontColor(this.palette().textOnAccent)
          .backgroundColor(this.palette().buttonBlue)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .enabled(this.routeCheckDomainInput.trim().length > 0)
          .onClick(() => {
            this.runLocalRoutePrediction();
          })

        Button(this.t().splitRouteCheckClearBtn)
          .constraintSize({ minWidth: 72, minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(this.palette().bgCardSubtle)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .enabled(this.routeCheckDomainInput.length > 0 || this.routeCheckAppQuery.length > 0 || this.routeCheckResult !== null)
          .onClick(() => {
            this.routeCheckDomainInput = '';
            this.routeCheckAppQuery = '';
            this.routeCheckResult = null;
          })
      }
      .width('100%')

      if (this.routeCheckResult !== null) {
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            Text(`${this.routeCheckResult.appLabel} · ${this.routeCheckResult.normalizedTarget}`)
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.routeCheckResult.differsFromActive) {
              Text(this.t().splitRouteCheckDiffBadge)
                .fontSize(10)
                .fontWeight(600)
                .fontColor(this.palette().warnAmber)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .backgroundColor(this.palette().warnBg)
                .borderRadius(999)
            }
          }
          .width('100%')

          if (this.routeCheckResult.activeResult !== null) {
            this.buildRoutePredictionBlock(
              this.t().splitRouteCheckActiveLabel,
              this.routeCheckResult.activeResult
            )
          }

          this.buildRoutePredictionBlock(
            this.t().splitRouteCheckDraftLabel,
            this.routeCheckResult.draftResult
          )

          Text(this.routeCheckResult.disclosureText)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().textHint)
            .width('100%')
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD)
    .backgroundColor(this.palette().bgCard)
    .border({ width: 1, color: this.palette().borderHairline })
    .borderRadius(ThemeMetrics.CARD_RADIUS)
    .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
  }

  @Builder
  private buildAdvancedTab(label: string, websites: boolean) {
    Button(label)
      .layoutWeight(1)
      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
      .fontSize(15)
      .fontWeight(600)
      .fontColor(this.showWebsiteRules === websites ? this.palette().textOnAccent : this.palette().textSecondary)
      .backgroundColor(this.showWebsiteRules === websites ? this.palette().buttonBlue : Color.Transparent)
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .accessibilityText(label)
      .onClick(() => {
        if (this.showWebsiteRules && !websites) {
          this.routeCheckDomainInput = '';
          this.routeCheckAppQuery = '';
          this.routeCheckResult = null;
        }
        this.showWebsiteRules = websites;
      })
  }

  @Builder
  private buildAdvancedHeader() {
    Column() {
      Row({ space: 12 }) {
        Row() {
          Image($r('app.media.ic_arrow_back'))
            .width(18)
            .height(18)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textPrimary)
        }
        .width(ThemeMetrics.TOUCH_MIN)
        .height(ThemeMetrics.TOUCH_MIN)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(22)
        .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        .accessibilityText(this.t().splitAdvancedBackA11y)
        .onClick(() => {
          this.showWebsiteRules = false;
          this.routeCheckDomainInput = '';
          this.routeCheckAppQuery = '';
          this.routeCheckResult = null;
          this.onToggleAdvancedPage(false);
        })

        Column({ space: 2 }) {
          Text(this.t().splitAdvancedAction)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP, bottom: 10 })

      Row({ space: 4 }) {
        this.buildAdvancedTab(this.t().simpleSmartApps, false)
        this.buildAdvancedTab(this.t().simpleSmartRules, true)
      }
      .width('100%')
      .padding(4)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(ThemeMetrics.CARD_RADIUS)
      .margin({ bottom: 12 })
    }
    .width('100%')
  }

  /**
   * Secondary Subpage ("高级设置"):
   * Houses local route prediction ("会走哪条线路"), advanced website service groups, custom domains,
   * routing policy details, offline rule pack SHA-256/rollback, and HarmonyOS technical disclosures.
   */
  @Builder
  private buildWebsiteSettings() {
    Column() {
      this.buildAdvancedHeader()
      Scroll() {
        Column({ space: ThemeMetrics.CARD_GAP }) {
          this.buildPlainScopeConfirmationOrErrorBanner()
          this.buildConnectedPendingChangesCard()

          if (this.feedbackMessage.length > 0) {
            Text(this.feedbackMessage)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.feedbackIsError ? this.palette().warnAmber : this.palette().successGreen)
              .width('100%')
              .padding(12)
              .backgroundColor(this.feedbackIsError ? this.palette().warnBg : this.palette().successBg)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
          }

          // 0. Local-Only Route Predictor ("会走哪条线路")
          this.buildLocalRoutePredictorCard()

          // 1. Routing Policy Selector (Advanced)
          Column({ space: 12 }) {
            Row() {
              Text('默认网站分流方式')
                .fontSize(15)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
              Text(this.showPriorityGuide ? '收起说明 ▴' : '技术说明 ▾')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.palette().glowBlue)
                .padding({ top: 6, bottom: 6, left: 6 })
                .onClick(() => {
                  this.showPriorityGuide = !this.showPriorityGuide;
                })
            }
            .width('100%')

            Row({ space: 4 }) {
              this.buildPolicyPillAdvanced('仅指定网站', 'designated_only')
              this.buildPolicyPillAdvanced('自动选择', 'overseas_proxy')
              this.buildPolicyPillAdvanced('全部用 VPN', 'global_proxy')
            }
            .width('100%')
            .padding(4)
            .backgroundColor(this.palette().segmentedTrackBg)
            .borderRadius(ThemeMetrics.INNER_RADIUS)

            Text(this.policyExplanationAdvanced())
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textMuted)
              .width('100%')

            Button('一键启用常用海外服务（ChatGPT + Google 全家桶）')
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().glowBlue)
              .backgroundColor(this.palette().activeBlueBg)
              .border({ width: 1, color: this.palette().primaryBlue })
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .onClick(() => {
                this.onApplyOneTapSmartCnDirect();
              })

            if (this.showPriorityGuide) {
              Column({ space: 6 }) {
                Text('路由与分流 DNS 匹配优先级：')
                  .fontSize(11)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .width('100%')
                Text('1. 用户手动直连网站（最高优先：直连 + 本地 DNS）\n2. 用户手动代理网站（走当前主节点 + 远端加密 DNS，优先于应用/服务专用节点）\n3. 局域网与私网地址 / 本地域名（直连 + 本地 DNS）\n4. 已勾选海外服务规则与专用节点指定（精确域名优先于泛域名，各走对应出口与远端 DNS）\n5. 国内域名与国内 BGP IPv4/IPv6 地址段（直连 + 本地 DNS）\n6. 其余与未识别流量：按上方默认策略转发')
                  .fontSize(11)
                  .lineHeight(18)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')
                Text(`边界说明：规则基于开源域名与 BGP IPv4/IPv6 数据，无法用域名精确证明应用国别；独立 DoH+ECH 或第三方共享 CDN 域名可能退化为按目标 IP 判断。${this.ipv6CoverageNote.length > 0 ? this.ipv6CoverageNote : ''}`)
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgCardSubtle)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
            }
          }
          .width('100%')
          .padding(ThemeMetrics.CARD_PAD)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.CARD_RADIUS)
          .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

          // 2. Expandable Overseas Website Service Groups (ChatGPT/OpenAI, Google Suite, etc.)
          ForEach(this.serviceGroups.groups, (group: ServiceGroupDefinition) => {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Image(this.resolveIconResource(group.iconKey))
                  .width(36)
                  .height(36)
                  .borderRadius(9)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(group.titleZh)
                      .fontSize(14)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text(`${this.countGroupSelected(group)}/${group.services.length}`)
                      .fontSize(10)
                      .fontColor(this.palette().glowBlue)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(6)
                  }
                  Text(group.subtitleZh)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .onClick(() => {
                  this.expandedGroupId = this.expandedGroupId === group.id ? '' : group.id;
                })

                Toggle({ type: ToggleType.Switch, isOn: this.isGroupAnyEnabled(group) })
                  .selectedColor(this.palette().primaryBlue)
                  .onChange((isOn: boolean) => {
                    if (isOn !== this.isGroupAnyEnabled(group)) {
                      this.onToggleServiceGroup(group.id, isOn);
                    }
                  })
              }
              .width('100%')

              Row() {
                Text(group.requiresSharedContainerNotice ? '仅影响浏览器里的对应网站 · 点击展开子项' : '点击展开子服务')
                  .fontSize(11)
                  .fontColor(this.palette().textHint)
                  .layoutWeight(1)
                Text(this.expandedGroupId === group.id ? '收起 ▴' : '展开 ▾')
                  .fontSize(11)
                  .fontColor(this.palette().glowBlue)
              }
              .width('100%')
              .constraintSize({ minHeight: 36 })
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.expandedGroupId = this.expandedGroupId === group.id ? '' : group.id;
              })

              if (this.expandedGroupId === group.id) {
                if (group.sharedContainerNoticeZh.length > 0) {
                  Text(`浏览器网站影响说明：${group.sharedContainerNoticeZh}`)
                    .fontSize(11)
                    .fontColor(this.palette().glowBlue)
                    .width('100%')
                    .padding(8)
                    .backgroundColor(this.palette().activeBlueBg)
                    .borderRadius(8)
                }

                ForEach(group.services, (svc: ServiceRuleItem) => {
                  Column({ space: 4 }) {
                    Row({ space: 10 }) {
                      Image(this.resolveIconResource(svc.iconKey))
                        .width(28)
                        .height(28)
                        .borderRadius(7)
                        .objectFit(ImageFit.Contain)
                        .alt($r('app.media.ic_app_generic'))

                      Column({ space: 2 }) {
                        Row({ space: 6 }) {
                          Text(svc.titleZh)
                            .fontSize(13)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(this.palette().textPrimary)
                          if (this.isServiceAutoIncluded(svc.id)) {
                            Text('自动联动')
                              .fontSize(9)
                              .fontColor(this.palette().successGreen)
                              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                              .backgroundColor(this.palette().successBg)
                              .borderRadius(4)
                          }
                        }
                        Text(svc.subtitleZh)
                          .fontSize(10)
                          .fontColor(this.palette().textMuted)
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)

                      Toggle({
                        type: ToggleType.Switch,
                        isOn: this.isServiceExplicitlyEnabled(svc.id) || this.isServiceAutoIncluded(svc.id)
                      })
                        .selectedColor(this.palette().primaryBlue)
                        .onChange((isOn: boolean) => {
                          const currentExplicit: boolean = this.isServiceExplicitlyEnabled(svc.id);
                          if (isOn !== currentExplicit) {
                            this.onToggleServiceItem(svc.id, isOn);
                          }
                        })
                    }
                    .width('100%')

                    if (svc.sharedCdnNoteZh.length > 0) {
                      Text(svc.sharedCdnNoteZh)
                        .fontSize(10)
                        .fontColor(this.palette().textHint)
                        .width('100%')
                        .padding({ left: 38 })
                    }
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor(this.palette().bgElevated)
                  .borderRadius(10)
                }, (svc: ServiceRuleItem) => `${svc.id}_${this.isServiceExplicitlyEnabled(svc.id)}_${this.isServiceAutoIncluded(svc.id)}`)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
          }, (group: ServiceGroupDefinition) => `${group.id}_${this.expandedGroupId === group.id}_${this.countGroupSelected(group)}`)

          // 3. Custom Website Domain Rules (Suffix + Exact Hostname)
          Column({ space: 8 }) {
            Text(
              `手动网站域名规则（直接打开 ${this.resolution.userDirectDomains.length + (this.resolution.userDirectExactDomains !== undefined ? this.resolution.userDirectExactDomains.length : 0)} / 用 VPN ${this.resolution.userProxyDomains.length + (this.resolution.userProxyExactDomains !== undefined ? this.resolution.userProxyExactDomains.length : 0)}）`
            )
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .width('100%')

            Row({ space: 8 }) {
              Button('直接打开')
                .constraintSize({ minHeight: 40 }).fontSize(12)
                .fontColor(this.domainExceptionTarget === 'direct' ? this.palette().textOnAccent : this.palette().textMuted)
                .backgroundColor(this.domainExceptionTarget === 'direct' ? this.palette().buttonBlue : this.palette().bgElevated)
                .borderRadius(8).layoutWeight(1)
                .onClick(() => { this.domainExceptionTarget = 'direct'; })
              Button('总是用 VPN')
                .constraintSize({ minHeight: 40 }).fontSize(12)
                .fontColor(this.domainExceptionTarget === 'proxy' ? this.palette().textOnAccent : this.palette().textMuted)
                .backgroundColor(this.domainExceptionTarget === 'proxy' ? this.palette().buttonBlue : this.palette().bgElevated)
                .borderRadius(8).layoutWeight(1)
                .onClick(() => { this.domainExceptionTarget = 'proxy'; })
            }
            .width('100%')

            Row({ space: 8 }) {
              Button('整站及子域名')
                .constraintSize({ minHeight: 36 }).fontSize(11)
                .fontColor(this.domainExceptionMatchMode === 'suffix' ? this.palette().textOnAccent : this.palette().textMuted)
                .backgroundColor(this.domainExceptionMatchMode === 'suffix' ? this.palette().buttonBlue : this.palette().bgElevated)
                .borderRadius(8).layoutWeight(1)
                .onClick(() => { this.domainExceptionMatchMode = 'suffix'; })
              Button('仅精确主机名')
                .constraintSize({ minHeight: 36 }).fontSize(11)
                .fontColor(this.domainExceptionMatchMode === 'exact' ? this.palette().textOnAccent : this.palette().textMuted)
                .backgroundColor(this.domainExceptionMatchMode === 'exact' ? this.palette().buttonBlue : this.palette().bgElevated)
                .borderRadius(8).layoutWeight(1)
                .onClick(() => { this.domainExceptionMatchMode = 'exact'; })
            }
            .width('100%')

            Row({ space: 8 }) {
              TextInput({
                placeholder: this.domainExceptionMatchMode === 'exact'
                  ? '输入精确主机名，例如 api.example.com'
                  : '输入网站域名，例如 example.com',
                text: this.domainInputDraft
              })
                .height(44).fontSize(12).fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textHint).backgroundColor(this.palette().bgInput)
                .border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8).layoutWeight(1)
                .onChange((v: string) => { this.domainInputDraft = v; })
              Button(this.editingDomainOriginal.length > 0 ? '保存' : '添加')
                .constraintSize({ minWidth: 64, minHeight: 44 }).fontSize(12).fontColor(this.palette().textOnAccent)
                .backgroundColor(this.palette().buttonBlue).borderRadius(8)
                .onClick(() => {
                  if (this.editingDomainOriginal.length > 0) {
                    this.onUpdateDomainException(
                      this.editingDomainOriginal,
                      this.editingDomainOriginalTarget,
                      this.editingDomainOriginalMatchMode,
                      this.domainInputDraft,
                      this.domainExceptionTarget,
                      this.domainExceptionMatchMode
                    );
                    this.editingDomainOriginal = '';
                  } else {
                    this.onAddDomainException(this.domainInputDraft, this.domainExceptionTarget, this.domainExceptionMatchMode);
                  }
                  this.domainInputDraft = '';
                })
              if (this.editingDomainOriginal.length > 0) {
                Button('取消')
                  .constraintSize({ minWidth: 56, minHeight: 44 }).fontSize(12).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(8)
                  .onClick(() => {
                    this.editingDomainOriginal = '';
                    this.domainInputDraft = '';
                  })
              }
            }
            .width('100%')

            ForEach(this.resolution.userDirectDomains, (dom: string) => {
              Row({ space: 6 }) {
                Text(`直接打开 · 整站 · ${dom}`).fontSize(12).fontColor(this.palette().successGreen).layoutWeight(1)
                Button('编辑')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCard).borderRadius(6)
                  .onClick(() => {
                    this.editingDomainOriginal = dom;
                    this.editingDomainOriginalTarget = 'direct';
                    this.editingDomainOriginalMatchMode = 'suffix';
                    this.domainInputDraft = dom;
                    this.domainExceptionTarget = 'direct';
                    this.domainExceptionMatchMode = 'suffix';
                  })
                Button('移除')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(6)
                  .onClick(() => { this.onRemoveDomainException(dom, 'direct', 'suffix'); })
              }
              .width('100%').padding(8).backgroundColor(this.palette().bgElevated).borderRadius(8)
            }, (dom: string) => `dx_${dom}`)

            ForEach(this.resolution.userDirectExactDomains ?? [], (dom: string) => {
              Row({ space: 6 }) {
                Text(`直接打开 · 仅精确主机名 · ${dom}`).fontSize(12).fontColor(this.palette().successGreen).layoutWeight(1)
                Button('编辑')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCard).borderRadius(6)
                  .onClick(() => {
                    this.editingDomainOriginal = dom;
                    this.editingDomainOriginalTarget = 'direct';
                    this.editingDomainOriginalMatchMode = 'exact';
                    this.domainInputDraft = dom;
                    this.domainExceptionTarget = 'direct';
                    this.domainExceptionMatchMode = 'exact';
                  })
                Button('移除')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(6)
                  .onClick(() => { this.onRemoveDomainException(dom, 'direct', 'exact'); })
              }
              .width('100%').padding(8).backgroundColor(this.palette().bgElevated).borderRadius(8)
            }, (dom: string) => `dxe_${dom}`)

            ForEach(this.resolution.userProxyDomains, (dom: string) => {
              Row({ space: 6 }) {
                Text(`用 VPN · 整站 · ${dom}`).fontSize(12).fontColor(this.palette().glowBlue).layoutWeight(1)
                Button('编辑')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCard).borderRadius(6)
                  .onClick(() => {
                    this.editingDomainOriginal = dom;
                    this.editingDomainOriginalTarget = 'proxy';
                    this.editingDomainOriginalMatchMode = 'suffix';
                    this.domainInputDraft = dom;
                    this.domainExceptionTarget = 'proxy';
                    this.domainExceptionMatchMode = 'suffix';
                  })
                Button('移除')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(6)
                  .onClick(() => { this.onRemoveDomainException(dom, 'proxy', 'suffix'); })
              }
              .width('100%').padding(8).backgroundColor(this.palette().bgElevated).borderRadius(8)
            }, (dom: string) => `px_${dom}`)

            ForEach(this.resolution.userProxyExactDomains ?? [], (dom: string) => {
              Row({ space: 6 }) {
                Text(`用 VPN · 仅精确主机名 · ${dom}`).fontSize(12).fontColor(this.palette().glowBlue).layoutWeight(1)
                Button('编辑')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCard).borderRadius(6)
                  .onClick(() => {
                    this.editingDomainOriginal = dom;
                    this.editingDomainOriginalTarget = 'proxy';
                    this.editingDomainOriginalMatchMode = 'exact';
                    this.domainInputDraft = dom;
                    this.domainExceptionTarget = 'proxy';
                    this.domainExceptionMatchMode = 'exact';
                  })
                Button('移除')
                  .constraintSize({ minWidth: 48, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(6)
                  .onClick(() => { this.onRemoveDomainException(dom, 'proxy', 'exact'); })
              }
              .width('100%').padding(8).backgroundColor(this.palette().bgElevated).borderRadius(8)
            }, (dom: string) => `pxe_${dom}`)

            if (this.enabledServicePreviewList().length > 0) {
              Divider().color(this.palette().borderSubtle).strokeWidth(1)
              Text(`已启用网站服务规则（${this.enabledServicePreviewList().length} 项）`)
                .fontSize(11).fontColor(this.palette().textMuted).width('100%')
              ForEach(this.enabledServicePreviewList(), (sp: EnabledServicePreviewItem) => {
                Row({ space: 8 }) {
                  Text(sp.autoDependency ? `${sp.titleZh}（自动联动）` : sp.titleZh)
                    .fontSize(11).fontColor(this.palette().textSecondary).layoutWeight(1)
                  if (!sp.autoDependency) {
                    Button('关闭')
                      .constraintSize({ minWidth: 52, minHeight: 32 }).fontSize(10)
                      .fontColor(this.palette().textSecondary).backgroundColor(this.palette().bgElevated).borderRadius(6)
                      .onClick(() => { this.onToggleServiceItem(sp.id, false); })
                  }
                }
                .width('100%')
              }, (sp: EnabledServicePreviewItem) => `sp_${sp.id}_${sp.autoDependency}`)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 4. Local pending app notes (待核验备注 — purely local, zero routing effect)
          if (this.pendingAppNotes.length > 0) {
            Column({ space: 8 }) {
              Text(`本地待核验备注（${this.pendingAppNotes.length} 项，不生成流量规则）`)
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')
              ForEach(this.pendingAppNotes, (note: PendingAppNoteRecord) => {
                Row() {
                  Text(`• ${note.publicAppName}（待核验）`)
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .layoutWeight(1)
                  Text('移除')
                    .fontSize(11)
                    .fontColor(this.palette().errorRed)
                    .padding({ left: 8, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.onRemovePendingAppNote(note.id);
                    })
                }
                .width('100%')
              }, (note: PendingAppNoteRecord) => note.id)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
          }

          // 5. Offline Rule Pack Version, SHA-256 & Rollback
          Column({ space: 8 }) {
            Row() {
              Text('本地离线规则包与版本')
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
              Text(this.rulePackStatus.verifiedSha256 ? 'SHA-256 已校验' : '内置基线')
                .fontSize(10)
                .fontColor(this.rulePackStatus.verifiedSha256 ? this.palette().successGreen : this.palette().warnAmber)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor(this.rulePackStatus.verifiedSha256 ? this.palette().successBg : this.palette().warnBg)
                .borderRadius(6)
            }
            .width('100%')

            Text(`版本：v${this.rulePackStatus.activeVersion} · 国内域名 ${this.rulePackStatus.stats.cnDomainSuffixCount} 条 · 国内 IPv4 ${this.rulePackStatus.stats.cnIpv4CidrCount} 段 / IPv6 ${this.rulePackStatus.stats.cnIpv6CidrCount} 段`)
              .fontSize(11)
              .fontColor(this.palette().textSecondary)
              .width('100%')

            Text('来源：MIT 许可开源规则（v2fly/domain-list-community 与 china-operator-ip），离线内置可用、无后台高频探测。')
              .fontSize(10)
              .fontColor(this.palette().textHint)
              .width('100%')

            if (this.rulePackStatus.lastOperationNote.length > 0) {
              Text(this.rulePackStatus.lastOperationNote)
                .fontSize(10)
                .fontColor(this.palette().textMuted)
                .width('100%')
            }

            if (this.rulePackFeedbackText.length > 0) {
              Text(this.rulePackFeedbackText)
                .fontSize(11)
                .fontWeight(500)
                .fontColor(this.rulePackFeedbackIsError ? this.palette().errorRed : this.palette().successGreen)
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor(this.rulePackFeedbackIsError ? this.palette().errorBg : this.palette().successBg)
                .borderRadius(8)
            }

            this.buildRulePackUpdateSection()

            Button(this.rpLegacyExpanded ? `${this.t().rulePackLegacyTitle} ▴` : `${this.t().rulePackLegacyTitle} ▾`)
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontColor(this.palette().textSecondary)
              .backgroundColor(this.palette().bgElevated)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .accessibilityText(this.t().rulePackLegacyTitle)
              .enabled(this.canStartRulePackOperation())
              .onClick(() => { this.rpLegacyExpanded = !this.rpLegacyExpanded; })

            if (this.rpLegacyExpanded || this.pendingRulePackPreview !== null || this.rulePackImporting) {
              Text(this.t().rulePackRemoteUnconfigured)
                .fontSize(12)
                .fontColor(this.palette().warnAmber)
                .lineHeight(18)
                .width('100%')
              Button(this.rulePackImporting ? this.t().rulePackImportingBtn : this.t().rulePackImportLocalBtn)
                .width('100%')
                .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().borderSubtle })
                .borderRadius(10)
                .enabled(this.canStartRulePackOperation())
                .onClick(() => { this.onImportLocalRulePack(); })
            }

            if (this.pendingRulePackPreview !== null) {
              Column({ space: 6 }) {
                Row({ space: 6 }) {
                  Text(this.t().rulePackPreviewTitle)
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                  Text(this.pendingRulePackPreview.versionRelation === 'upgrade'
                    ? this.t().rulePackVersionUpgrade
                    : (this.pendingRulePackPreview.versionRelation === 'downgrade'
                      ? this.t().rulePackVersionDowngrade
                      : this.t().rulePackVersionSame))
                    .fontSize(10)
                    .fontColor(this.pendingRulePackPreview.versionRelation === 'downgrade'
                      ? this.palette().warnAmber
                      : this.palette().glowBlue)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .backgroundColor(this.pendingRulePackPreview.versionRelation === 'downgrade'
                      ? this.palette().warnBg
                      : this.palette().activeBlueBg)
                    .borderRadius(6)
                }
                .width('100%')

                Text(`文件：${this.pendingRulePackPreview.fileName} · 来源：${this.pendingRulePackPreview.sourceLabel} · SHA-256 通过`)
                  .fontSize(10)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                Text(`版本变更：v${this.pendingRulePackPreview.currentVersion} → v${this.pendingRulePackPreview.candidateVersion}`)
                  .fontSize(11)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .width('100%')

                Text(
                  `国内域名后缀：${this.pendingRulePackPreview.diff.cnDomainSuffixBefore} → ${this.pendingRulePackPreview.diff.cnDomainSuffixAfter} (+${this.pendingRulePackPreview.diff.cnDomainSuffixAdded} / -${this.pendingRulePackPreview.diff.cnDomainSuffixRemoved})`
                )
                  .fontSize(10)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                Text(
                  `国内 IPv4：${this.pendingRulePackPreview.diff.cnIpv4Before} → ${this.pendingRulePackPreview.diff.cnIpv4After} (+${this.pendingRulePackPreview.diff.cnIpv4Added} / -${this.pendingRulePackPreview.diff.cnIpv4Removed}) · IPv6：${this.pendingRulePackPreview.diff.cnIpv6Before} → ${this.pendingRulePackPreview.diff.cnIpv6After} (+${this.pendingRulePackPreview.diff.cnIpv6Added} / -${this.pendingRulePackPreview.diff.cnIpv6Removed})`
                )
                  .fontSize(10)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                Text(
                  `网站服务：${this.pendingRulePackPreview.diff.serviceItemBefore} → ${this.pendingRulePackPreview.diff.serviceItemAfter} (+${this.pendingRulePackPreview.diff.serviceItemAdded} / -${this.pendingRulePackPreview.diff.serviceItemRemoved})`
                )
                  .fontSize(10)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                if (this.pendingRulePackPreview.versionRelation === 'downgrade') {
                  Text(this.t().rulePackDowngradeWarn)
                    .fontSize(10)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                }
                if (this.pendingRulePackPreview.removedEnabledServiceIds.length > 0) {
                  Text(this.t().rulePackRemovedServicesWarn.replace('{n}', `${this.pendingRulePackPreview.removedEnabledServiceIds.length}`))
                    .fontSize(10)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                }
                if (this.rulePackSessionActive) {
                  Text(this.t().rulePackReconnectNeededNote)
                    .fontSize(10)
                    .fontColor(this.palette().glowBlue)
                    .width('100%')
                }

                Row({ space: 8 }) {
                  Button(this.t().rulePackPreviewCancelBtn)
                    .constraintSize({ minHeight: 40 })
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .backgroundColor(this.palette().bgElevated)
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onClick(() => { this.onCancelRulePackPreview(); })
                  Button(this.t().rulePackPreviewConfirmBtn)
                    .constraintSize({ minHeight: 40 })
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().primaryBlue)
                    .borderRadius(8)
                    .layoutWeight(1)
                    .enabled(!this.rulePackSessionActive && !this.rulePackImporting && !this.rulePackBusy &&
                      !this.rulePackPreviewReady)
                    .onClick(() => { this.onConfirmRulePackUpdate(); })
                }
                .width('100%')
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().bgElevated)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(10)
            }

            if (this.rulePackSessionActive && !this.rulePackPreviewReady && this.pendingRulePackPreview === null) {
              Text(this.t().rulePackNeedDisconnect)
                .fontSize(11)
                .fontColor(this.palette().warnAmber)
                .lineHeight(16)
                .width('100%')
            }
            Row({ space: 8 }) {
              if (this.rulePackStatus.hasRollbackBackup) {
                Button(this.t().rulePackRollback.replace('{ver}', this.rulePackStatus.backupVersion))
                  .constraintSize({ minHeight: 40 }).fontSize(11).fontColor(this.palette().warnAmber)
                  .backgroundColor(this.palette().warnBg).borderRadius(8).layoutWeight(1)
                  .enabled(!this.rulePackSessionActive && this.canStartRulePackOperation())
                  .onClick(() => { this.onRollbackRulePack(); })
              }
              Button(this.t().rulePackRestoreBuiltin)
                .constraintSize({ minHeight: 40 }).fontSize(11).fontColor(this.palette().textSecondary)
                .backgroundColor(this.palette().bgElevated).borderRadius(8).layoutWeight(1)
                .enabled(!this.rulePackSessionActive && this.canStartRulePackOperation())
                .onClick(() => { this.onResetRulePackBaseline(); })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 6. Technical HarmonyOS API 26 Visibility Boundary Disclosure (kept cleanly in Advanced!)
          Column({ space: 6 }) {
            Text('系统能力与应用识别说明（HarmonyOS 7.0 API 26）')
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .width('100%')
            Text(this.api26DisclosureText.length > 0
              ? this.api26DisclosureText
              : 'HarmonyOS 7.0 普通第三方应用无法枚举全机应用。LinkFlow 不要求手填包名，不猜测 Android 包名，无法读取系统图标时显示明确的中性分类占位图，绝不假冒第三方官方商标。')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
              .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(12)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }

  @Builder
  private buildContainerHostCard(preset: ContainerHostPresetDef, status: PlainPresetCardStatus) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        this.buildCheckboxIndicator(this.isContainerHostSelected(preset.id))

        Column({ space: 2 }) {
          Text(preset.id === 'easyabroad' ? '出境易（出镜易）' : '卓易通')
            .fontSize(14)
            .fontWeight(600)
            .fontColor(this.palette().textPrimary)
          Text(status.nextStepText)
            .fontSize(11)
            .fontColor(this.palette().textMuted)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // Single authoritative primary status pill (NEVER stacks 3 badges side-by-side)
        Text(status.primaryStatusText)
          .fontSize(10)
          .fontWeight(600)
          .fontColor(this.presetToneColor(status.tone))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .backgroundColor(this.presetToneBg(status.tone))
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(999)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .constraintSize({ minHeight: 46 })
      .alignItems(VerticalAlign.Center)
      .accessibilityText(status.accessibilityLabel)
      .accessibilityDescription(status.detailNote)
      .onClick(() => {
        this.onToggleContainerHostCheckbox(preset.id, !this.isContainerHostSelected(preset.id));
      })

      // Honest plain detail: separates installation visibility, manual selection, applied rules, and container boundaries
      Text(status.detailNote)
        .fontSize(11)
        .lineHeight(16)
        .fontColor(this.palette().textSecondary)
        .width('100%')

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
        Button(
          this.splitMode === SplitTunnelMode.ALL_APPS
            ? '已在全部应用范围内'
            : (this.splitMode === SplitTunnelMode.BYPASS_LIST
              ? (this.isContainerHostSelected(preset.id) ? '已在当前范围内' : '移出排除并纳入 VPN')
              : (this.isContainerHostSelected(preset.id) ? '已在当前名单中' : '添加到当前名单'))
        )
          .constraintSize({ minHeight: 40 })
          .fontSize(11)
          .fontWeight(600)
          .fontColor(this.isContainerHostSelected(preset.id) ? this.palette().successGreen : this.palette().glowBlue)
          .backgroundColor(this.isContainerHostSelected(preset.id) ? this.palette().successBg : this.palette().bgCard)
          .border({
            width: 1,
            color: this.isContainerHostSelected(preset.id) ? this.palette().successGreen : this.palette().primaryBlue
          })
          .borderRadius(ThemeMetrics.INNER_RADIUS)
          .margin({ right: 8, bottom: 6 })
          .accessibilityText(`将 ${preset.displayName} 纳入当前应用范围并保留原有设置`)
          .onClick(() => {
            this.onPreviewContainerHostAction(preset.id, 'add_to_current', null);
          })

        Button('仅使用这个容器（全走节点）')
          .constraintSize({ minHeight: 40 })
          .fontSize(11)
          .fontWeight(this.isContainerHostSelected(preset.id) && this.routingPolicy === 'global_proxy' ? 600 : FontWeight.Medium)
          .fontColor(this.isContainerHostSelected(preset.id) && this.routingPolicy === 'global_proxy'
            ? this.palette().textOnAccent
            : this.palette().textPrimary)
          .backgroundColor(this.isContainerHostSelected(preset.id) && this.routingPolicy === 'global_proxy'
            ? this.palette().buttonBlue
            : this.palette().bgCard)
          .border({ width: 1, color: this.palette().primaryBlue })
          .borderRadius(ThemeMetrics.INNER_RADIUS)
          .margin({ right: 8, bottom: 6 })
          .accessibilityText(`仅使用 ${preset.displayName} 且全部走所选节点，会先预览原范围变化`)
          .onClick(() => {
            this.onPreviewContainerHostAction(preset.id, 'only_this_container', 'global_proxy');
          })

        Button('仅此容器按网站自动')
          .constraintSize({ minHeight: 40 })
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.palette().glowBlue)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.INNER_RADIUS)
          .margin({ bottom: 6 })
          .accessibilityText(`仅使用 ${preset.displayName} 并按网站自动选择直连或 VPN`)
          .onClick(() => {
            this.onPreviewContainerHostAction(preset.id, 'only_this_container', 'overseas_proxy');
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(11)
    .backgroundColor(this.isContainerHostSelected(preset.id)
      ? this.palette().activeBlueBg
      : this.palette().bgCardSubtle)
    .border({
      width: this.isContainerHostSelected(preset.id) ? 1.5 : 1,
      color: this.isContainerHostSelected(preset.id)
        ? this.palette().primaryBlue
        : this.palette().borderHairline
    })
    .borderRadius(ThemeMetrics.INNER_RADIUS)
  }

  @Builder
  private buildPendingContainerActionPreviewCard() {
    if (this.pendingContainerActionPreview !== null) {
      Column({ space: 8 }) {
        Text(`确认容器范围调整 · ${this.pendingContainerActionPreview.hostDisplayName}`)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .width('100%')

        Text(this.pendingContainerActionPreview.summaryZh)
          .fontSize(12)
          .lineHeight(18)
          .fontWeight(600)
          .fontColor(this.palette().glowBlue)
          .width('100%')

        Text(`当前应用名单：${this.pendingContainerActionPreview.currentAppNames.length > 0 ? this.pendingContainerActionPreview.currentAppNames.join('、') : '未选择应用'}`)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textSecondary)
          .width('100%')

        Text(`调整后名单：${this.pendingContainerActionPreview.nextAppNames.join('、')}`)
          .fontSize(11)
          .lineHeight(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.palette().textPrimary)
          .width('100%')

        if (this.pendingContainerActionPreview.removedAppNames.length > 0) {
          Text(`将移出原名单：${this.pendingContainerActionPreview.removedAppNames.join('、')}（取消可完整保留原名单）`)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().warnAmber)
            .width('100%')
        }

        if (!this.pendingContainerActionPreview.canApply && this.pendingContainerActionPreview.blockedReasonZh.length > 0) {
          Text(this.pendingContainerActionPreview.blockedReasonZh)
            .fontSize(11)
            .lineHeight(17)
            .fontColor(this.palette().errorRed)
            .width('100%')
            .padding(8)
            .backgroundColor(this.palette().errorBg)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
        }

        Text(this.pendingContainerActionPreview.caveatZh)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textMuted)
          .width('100%')

        Row({ space: 8 }) {
          if (this.pendingContainerActionPreview.canApply) {
            Button('确认应用调整')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textOnAccent)
              .backgroundColor(this.palette().buttonBlue)
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .onClick(() => {
                this.onConfirmContainerHostAction();
              })
          }

          Button('取消保留原名单')
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .backgroundColor(this.palette().bgCardSubtle)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .onClick(() => {
              this.onCancelContainerHostAction();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().bgCard)
      .border({ width: 1.5, color: this.palette().primaryBlue })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
      .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
    }
  }

  @Builder
  private buildPendingSharedNodeConflictCard() {
    if (this.pendingSharedNodeConflict !== null) {
      Column({ space: 8 }) {
        Text('共用网站域名冲突确认')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().warnAmber)
          .width('100%')

        Text(this.pendingSharedNodeConflict.summaryZh)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.palette().textPrimary)
          .width('100%')

        if (this.pendingSharedNodeConflict.cannotSeparateNoticeZh.length > 0) {
          Text(this.pendingSharedNodeConflict.cannotSeparateNoticeZh)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().textMuted)
            .width('100%')
        }

        ForEach(this.pendingSharedNodeConflict.overlappingApps, (ov: SharedServiceNodeConflictItem, idx: number) => {
          Text(
            ov.partialImpactNoteZh !== undefined && ov.partialImpactNoteZh.length > 0
              ? `• ${ov.appName}：${ov.partialImpactNoteZh}`
              : `• 受影响应用：${ov.appName}（原设置：${ov.currentProfileName}，共用域名：${ov.sharedDomainsSample.join('、')}）`
          )
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().warnAmber)
            .width('100%')
        }, (ov: SharedServiceNodeConflictItem, idx: number) => `shov_${idx}_${ov.stableId}`)

        Row({ space: 8 }) {
          Button(`确认同步改用「${this.pendingSharedNodeConflict.targetProfileName}」`)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().textOnAccent)
            .backgroundColor(this.palette().buttonBlue)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .onClick(() => {
              this.onConfirmSharedNodeConflict();
            })

          Button('取消保留原设置')
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .backgroundColor(this.palette().bgCardSubtle)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .onClick(() => {
              this.onCancelSharedNodeConflict();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().bgCard)
      .border({ width: 1.5, color: this.palette().warnAmber })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
      .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
    }
  }

  @Builder
  private buildAdvancedSubpage() {
    if (this.showWebsiteRules) {
      this.buildWebsiteSettings()
    } else {
      Column() {
        this.buildAdvancedHeader()
        Scroll() {
          Column({ space: ThemeMetrics.CARD_GAP }) {
            // Top Priority: Scope Expansion Confirmation or Blocked Config Banner
            this.buildPlainScopeConfirmationOrErrorBanner()

            // Container Host Action Preview (添加到当前名单 vs 仅使用这个容器)
            this.buildPendingContainerActionPreviewCard()

            // Shared-Service / Shared-Domain Per-App Dedicated Node Conflict Confirmation
            this.buildPendingSharedNodeConflictCard()

            // Pending Changes Diff Card (原状态 vs 改后影响 + 重新连接并生效 / 撤销修改)
            this.buildConnectedPendingChangesCard()

            // Bug 3: Explicit distinction between removing a single-app rule vs restoring prior overall mode
            this.buildPreSafePlanRestoreCard()

            if (this.feedbackMessage.length > 0) {
              Text(this.feedbackMessage)
                .fontSize(12)
                .lineHeight(18)
                .fontColor(this.feedbackIsError ? this.palette().warnAmber : this.palette().successGreen)
                .width('100%')
                .padding(12)
                .backgroundColor(this.feedbackIsError ? this.palette().warnBg : this.palette().successBg)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
            }

            // CARD 1: Answers Q1 (哪些应用走 VPN), Q2 (怎样联网), and Q3 (何时生效 / 下一步点哪里)
            Column({ space: 12 }) {
              Row({ space: 12 }) {
                Image(this.resolveIconResource('svc_smart'))
                  .width(40)
                  .height(40)
                  .borderRadius(12)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))

                Column({ space: 3 }) {
                  Text(this.displayedPrimarySummary().headline)
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .width('100%')
                  Text(this.pendingChangePreview.hasPendingChanges
                    ? '已修改，重连后生效（下方仍显示当前生效设置）'
                    : this.displayedPrimarySummary().lifecycleBadge)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.pendingChangePreview.hasPendingChanges ||
                      this.resolution.requiresScopeConfirmation ||
                      this.isReattachTimedOut ||
                      this.displayedPrimarySummary().isUnverifiable
                      ? this.palette().warnAmber
                      : (!this.isVerifyingConnection && this.scopeSyncStatus.isSessionActive && this.scopeSyncStatus.hasReceipt
                        ? this.palette().successGreen
                        : this.palette().textMuted))
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')

              // Exact plain-language status explanation (NEVER misleads browser-only users!)
              Text(this.displayedPrimarySummary().explanation)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.palette().textPrimary)
                .lineHeight(21)
                .width('100%')

              // Crisp 3-row breakdown: 管哪些应用 / 怎样联网 / 下一步
              Column({ space: 8 }) {
                Row({ space: 10 }) {
                  Text('管哪些应用')
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().textMuted)
                    .constraintSize({ minWidth: 64 })
                  Text(this.displayedPrimarySummary().managedAppsLine)
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(this.palette().textSecondary)
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                Divider().color(this.palette().dividerColor).strokeWidth(0.5)

                Row({ space: 10 }) {
                  Text('怎样联网')
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().textMuted)
                    .constraintSize({ minWidth: 64 })
                  Text(this.displayedPrimarySummary().routingBehaviorLine)
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(this.palette().textSecondary)
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                Divider().color(this.palette().dividerColor).strokeWidth(0.5)

                Row({ space: 10 }) {
                  Text('下一步')
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().glowBlue)
                    .constraintSize({ minWidth: 64 })
                  Text(this.displayedPrimarySummary().nextActionLine)
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(this.palette().textSecondary)
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgCardSubtle)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .accessibilityText(this.displayedPrimarySummary().accessibilitySummary)

              if (this.displayedPrimarySummary().isUnverifiable || this.isReattachTimedOut) {
                Button('重新检查连接状态')
                  .width('100%')
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(ThemeMetrics.INNER_RADIUS)
                  .accessibilityText('重新检查系统 VPN 连接状态与生效分流范围')
                  .onClick(() => {
                    this.onRecheckConnection();
                  })
              }

              Row({ space: 8 }) {
                Column()
                  .width(7)
                  .height(7)
                  .borderRadius(4)
                  .backgroundColor(this.detectedNativeAppNames.length > 0 ? this.palette().successGreen : this.palette().textMuted)
                Text(
                  this.detectedNativeAppNames.length > 0
                    ? `已检测到 ${this.installedProbedCount() > 0 ? this.installedProbedCount() : this.detectedNativeAppNames.length} 款本机应用：${this.detectedNativeAppNames.slice(0, 5).join('、')}${this.detectedNativeAppNames.length > 5 ? ' 等' : ''}`
                    : '暂未检测到更多本机应用入口，仍可手动勾选预设'
                )
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Button(this.isRefreshingAppDiscovery ? '刷新中…' : '刷新状态')
                  .constraintSize({ minHeight: 32 })
                  .fontSize(11)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .backgroundColor(this.palette().bgCard)
                  .border({ width: 1, color: this.palette().borderHairline })
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .enabled(!this.isRefreshingAppDiscovery)
                  .accessibilityText('手动刷新本机应用检测状态')
                  .onClick(() => {
                    this.onRefreshAppDiscovery();
                  })
              }
              .width('100%')
              .padding({ left: 10, right: 8, top: 6, bottom: 6 })
              .backgroundColor(this.palette().bgCardSubtle)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .alignItems(VerticalAlign.Center)

              // Compatibility container presets: 出境易 (alias 出镜易) and 卓易通 (independent checkboxes, single primary status)
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Text('兼容容器（出境易 / 卓易通）')
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                  Text('勾选后确认生效')
                    .fontSize(10)
                    .fontWeight(600)
                    .fontColor(this.palette().glowBlue)
                }
                .width('100%')

                ForEach(CONTAINER_HOST_PRESETS, (preset: ContainerHostPresetDef) => {
                  this.buildContainerHostCard(preset, this.containerHostCardStatus(preset))
                }, (preset: ContainerHostPresetDef) => `container_${preset.id}_${this.isContainerHostSelected(preset.id)}_${this.routingPolicy}_${this.isContainerHostApplied(preset)}_${this.pendingChangePreview.hasPendingChanges}_${this.isVerifyingConnection}_${this.isReattachTimedOut}_${this.connectionState}_${this.getProbedEntryStatus(preset.stableId)}`)

                if (this.splitMode === SplitTunnelMode.ALLOW_LIST && this.selectedPresetApps.length > 1) {
                  Text(`当前已多选 ${this.selectedPresetApps.length} 款应用，同一方式（${this.routingPolicy === 'global_proxy' ? '所选应用都走 VPN' : '按网站自动选择直连或 VPN'}）统一适用于全部勾选项。`)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                } else if (this.splitMode === SplitTunnelMode.BYPASS_LIST && this.selectedPresetApps.length > 0) {
                  Text(`当前已排除 ${this.selectedPresetApps.length} 款应用直接上网，同一方式（${this.routingPolicy === 'global_proxy' ? '其余未排除应用都走 VPN' : '除已排除应用外按网站自动选择直连或 VPN'}）适用于除已排除应用外的其余应用。`)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                } else if (this.splitMode === SplitTunnelMode.ALL_APPS) {
                  Text(`当前为全部应用模式，同一方式（${this.routingPolicy === 'global_proxy' ? '全部应用都走 VPN' : '全部应用按网站自动选择直连或 VPN'}）适用于手机上全部应用。`)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                }

                if (this.preferredContainerHosts.length > 0 || this.easyAbroadChecked || this.droiTongChecked) {
                  Column({ space: 6 }) {
                    Text('常用海外服务规则（在已确认范围内自动匹配）')
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().textSecondary)
                      .width('100%')
                    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                      ForEach(CONTAINER_RECOMMENDED_SERVICES, (svc: ContainerRecommendedServiceItem) => {
                        Button(svc.labelZh)
                          .constraintSize({ minHeight: 30 })
                          .fontSize(10)
                          .fontColor(this.isContainerServicePreferred(svc.serviceId) ? this.palette().textOnAccent : this.palette().textSecondary)
                          .backgroundColor(this.isContainerServicePreferred(svc.serviceId) ? this.palette().buttonBlue : this.palette().bgCardSubtle)
                          .border({ width: 1, color: this.isContainerServicePreferred(svc.serviceId) ? this.palette().buttonBlue : this.palette().borderHairline })
                          .borderRadius(999)
                          .margin({ right: 6, bottom: 6 })
                          .onClick(() => {
                            this.onToggleContainerServicePref(svc.serviceId);
                          })
                      }, (svc: ContainerRecommendedServiceItem) => `csvc_${svc.serviceId}_${this.isContainerServicePreferred(svc.serviceId)}`)
                    }
                    .width('100%')
                  }
                  .width('100%')
                }

                if (this.discoveryVendorManifestNoteZh.length > 0) {
                  Text(this.discoveryVendorManifestNoteZh)
                    .fontSize(10)
                    .lineHeight(14)
                    .fontColor(this.palette().textHint)
                    .width('100%')
                }
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.INNER_RADIUS)

              // Prominent 1-tap CTA to upgrade from browser-only to whole-device App VPN (still requires explicit confirmation!)
              if (SplitPlainLanguagePresenter.isBrowserOnlyScope(this.resolution)) {
                Column({ space: 6 }) {
                  Button('开启全部 App 用 VPN（智能分流 · 需确认）')
                    .width('100%')
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().buttonBlue)
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .accessibilityText('开启手机上全部应用使用 VPN 智能分流，需要确认后生效')
                    .onClick(() => {
                      this.onEnableAllAppsSmartMode();
                    })
                  Text('让手机上已安装的 App（含海外 App）都进入 VPN：国内直连，海外自动走代理。')
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                }
                .width('100%')
              }

              if (this.draftPlainSummary.isPureConservativeDefault) {
                Row({ space: 6 }) {
                  Image($r('app.media.ic_check'))
                    .width(13)
                    .height(13)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().successGreen)
                  Text('默认只管华为浏览器，可直接连接；想指定出境易、卓易通或其他预设应用可直接勾选。')
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().successGreen)
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              } else {
                Row({ space: 8 }) {
                  if (this.hasManualRevertSnapshot) {
                    Button('一键撤回手动选择')
                      .layoutWeight(1)
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().warnAmber)
                      .backgroundColor(this.palette().warnBg)
                      .border({ width: 1, color: this.palette().warnBorder })
                      .borderRadius(ThemeMetrics.INNER_RADIUS)
                      .onClick(() => {
                        this.onRevertManualPresetChanges();
                      })
                  }
                  Button('恢复默认（只管华为浏览器）')
                    .layoutWeight(1)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().glowBlue)
                    .backgroundColor(this.palette().activeBlueBg)
                    .border({ width: 1, color: this.palette().primaryBlue })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .accessibilityText('恢复默认分流设置：只管华为浏览器并自动选择')
                    .onClick(() => {
                      this.onResetConservativeDefault();
                    })
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1.5, color: this.palette().primaryBlue })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // CARD 1.2: Prominent 「选择应用」 Entry — search & multi-select ALL 157 HarmonyOS preset apps!
            // Unprobed / not_found / query_failed presets remain 100% selectable (NEVER greyed out or hidden).
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Row() {
                  Image($r('app.media.ic_layers_node'))
                    .width(19)
                    .height(19)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().primaryBlue)
                }
                .width(ThemeMetrics.ICON_WELL)
                .height(ThemeMetrics.ICON_WELL)
                .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.palette().iconWellBlueBg)

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text('选择应用')
                      .fontSize(15)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text(
                      this.splitMode === SplitTunnelMode.ALL_APPS
                        ? `全部应用已覆盖 · 共 ${this.selectablePresetApps.length} 款预设`
                        : (this.splitMode === SplitTunnelMode.BYPASS_LIST
                          ? `已排除 ${this.selectedPresetApps.length} 款 · 共 ${this.selectablePresetApps.length} 款预设`
                          : `已选 ${this.selectedPresetApps.length} 款 · 共 ${this.selectablePresetApps.length} 款预设`)
                    )
                      .fontSize(10)
                      .fontWeight(600)
                      .fontColor(this.palette().glowBlue)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(999)
                  }
                  Text('支持出境易、卓易通及 157 款鸿蒙常用预设直接勾选，无需等自动检测成功')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showPresetAppPicker ? '收起 ▴' : '展开 ▾')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(999)
              }
              .width('100%')
              .constraintSize({ minHeight: 48 })
              .alignItems(VerticalAlign.Center)
              .accessibilityText(`选择应用，当前列表 ${this.selectedPresetApps.length} 项`)
              .onClick(() => {
                this.showPresetAppPicker = !this.showPresetAppPicker;
              })

              // Always show currently checked (ALLOW_LIST) or excluded (BYPASS_LIST) preset apps as removable chips
              if (this.selectedPresetApps.length > 0) {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                  ForEach(this.selectedPresetApps, (sel: SelectablePresetAppItem) => {
                    Row({ space: 5 }) {
                      Text(sel.displayName)
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                      Text(sel.primaryStatusLabelZh)
                        .fontSize(9)
                        .fontColor(this.presetBadgeColor(sel.primaryStatusLabelZh))
                      Text('×')
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(this.palette().textMuted)
                    }
                    .padding({ left: 10, right: 8, top: 5, bottom: 5 })
                    .backgroundColor(this.palette().bgElevated)
                    .border({ width: 1, color: this.palette().primaryBlue })
                    .borderRadius(999)
                    .margin({ right: 6, bottom: 6 })
                    .accessibilityText(
                      this.splitMode === SplitTunnelMode.BYPASS_LIST
                        ? `将 ${sel.displayName} 移出排除名单`
                        : `取消勾选 ${sel.displayName}`
                    )
                    .onClick(() => {
                      this.onToggleManualPresetApp(
                        sel.stableId,
                        this.splitMode === SplitTunnelMode.BYPASS_LIST
                      );
                    })
                  }, (sel: SelectablePresetAppItem) => `selchip_${sel.stableId}_${sel.primaryStatusCode}_${sel.appliedInActiveSession}_${this.splitMode}`)
                }
                .width('100%')
              }

              if (this.showPresetAppPicker) {
                // Routing mode toggle strictly scoped to the current SplitTunnelMode (never implies ALL_APPS in BYPASS_LIST)
                Row({ space: 8 }) {
                  Button(
                    this.splitMode === SplitTunnelMode.BYPASS_LIST
                      ? '其余应用都走 VPN'
                      : (this.splitMode === SplitTunnelMode.ALL_APPS ? '全部应用都走 VPN' : '所选应用都走 VPN')
                  )
                    .layoutWeight(1)
                    .constraintSize({ minHeight: 38 })
                    .fontSize(12)
                    .fontWeight(this.routingPolicy === 'global_proxy' ? 600 : FontWeight.Medium)
                    .fontColor(this.routingPolicy === 'global_proxy' ? this.palette().textOnAccent : this.palette().textPrimary)
                    .backgroundColor(this.routingPolicy === 'global_proxy' ? this.palette().buttonBlue : this.palette().bgCardSubtle)
                    .border({ width: 1, color: this.routingPolicy === 'global_proxy' ? this.palette().primaryBlue : this.palette().borderHairline })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .accessibilityText(
                      this.splitMode === SplitTunnelMode.BYPASS_LIST
                        ? '除已排除应用外的其余应用都走 VPN'
                        : (this.splitMode === SplitTunnelMode.ALL_APPS ? '全部应用都走 VPN' : '所选应用都走 VPN')
                    )
                    .onClick(() => {
                      this.onSetManualRoutingPolicy('global_proxy');
                    })
                  Button('按网站自动选择')
                    .layoutWeight(1)
                    .constraintSize({ minHeight: 38 })
                    .fontSize(12)
                    .fontWeight(this.routingPolicy === 'overseas_proxy' ? 600 : FontWeight.Medium)
                    .fontColor(this.routingPolicy === 'overseas_proxy' ? this.palette().textOnAccent : this.palette().glowBlue)
                    .backgroundColor(this.routingPolicy === 'overseas_proxy' ? this.palette().buttonBlue : this.palette().bgCardSubtle)
                    .border({ width: 1, color: this.routingPolicy === 'overseas_proxy' ? this.palette().primaryBlue : this.palette().borderHairline })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .accessibilityText('按网站自动选择直连或 VPN')
                    .onClick(() => {
                      this.onSetManualRoutingPolicy('overseas_proxy');
                    })
                }
                .width('100%')

                Text(
                  this.splitMode === SplitTunnelMode.BYPASS_LIST
                    ? (this.routingPolicy === 'global_proxy'
                      ? '除已排除应用外的其余应用都走 VPN（仅本地局域网保持直连），节点故障不自动直连；已排除应用直接上网。'
                      : '除已排除应用外的其余应用按网站自动选择直连或 VPN：国内网站与局域网直连，其他海外网站自动走 VPN；已排除应用直接上网。')
                    : (this.splitMode === SplitTunnelMode.ALL_APPS
                      ? (this.routingPolicy === 'global_proxy'
                        ? '手机上全部应用都走 VPN（仅本地局域网保持直连），节点故障不自动直连。'
                        : '手机上全部应用按网站自动选择直连或 VPN：国内网站与局域网直连，其他海外网站自动走 VPN。')
                      : (this.routingPolicy === 'global_proxy'
                        ? '所选应用都走 VPN：仅对已勾选应用生效（仅本地局域网保持直连），节点故障不自动直连；未勾选的其他应用不受影响。'
                        : '按网站自动选择直连或 VPN：仅对已勾选应用生效，国内网站与局域网直连，其他海外网站自动走 VPN；未勾选的其他应用不受影响。'))
                )
                  .fontSize(10)
                  .lineHeight(15)
                  .fontColor(this.palette().textMuted)
                  .width('100%')

                Row({ space: 8 }) {
                  Row({ space: 8 }) {
                    Image($r('app.media.ic_search'))
                      .width(15)
                      .height(15)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().textHint)
                      .margin({ left: 10 })

                    TextInput({
                      placeholder: '按名称或别名搜索 157 款预设：出境易/出镜易、卓易通、原神、微信、铁路12306…',
                      text: this.presetPickerQuery
                    })
                      .height(ThemeMetrics.TOUCH_MIN)
                      .fontSize(12)
                      .fontColor(this.palette().textPrimary)
                      .placeholderColor(this.palette().textHint)
                      .backgroundColor(Color.Transparent)
                      .layoutWeight(1)
                      .accessibilityText('搜索 157 款鸿蒙预设应用以手动勾选')
                      .onChange((val: string) => {
                        this.presetPickerQuery = val;
                        this.onPresetPickerQueryChanged(val);
                      })
                  }
                  .layoutWeight(1)
                  .backgroundColor(this.palette().bgInput)
                  .border({ width: 1, color: this.palette().borderHairline })
                  .borderRadius(12)
                  .alignItems(VerticalAlign.Center)

                  if (this.presetPickerQuery.trim().length > 0) {
                    Button('清空')
                      .constraintSize({ minWidth: 52, minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontColor(this.palette().textMuted)
                      .backgroundColor(this.palette().bgCardSubtle)
                      .borderRadius(ThemeMetrics.INNER_RADIUS)
                      .onClick(() => {
                        this.presetPickerQuery = '';
                        this.onPresetPickerQueryChanged('');
                      })
                  }
                }
                .width('100%')

                if (this.selectablePresetApps.length === 0) {
                  Text(`预设列表中暂未匹配到“${this.presetPickerQuery.trim()}”。仅有网站规则、未收录鸿蒙预设标识的海外应用请在下方「单独设置一个应用」中配置，本页不会编造或套用安卓标识。`)
                    .fontSize(11)
                    .lineHeight(17)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().warnBg)
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                } else {
                  ForEach(this.displayedPresetPickerItems(), (pItem: SelectablePresetAppItem) => {
                    Row({ space: 10 }) {
                      this.buildCheckboxIndicator(pItem.selected)

                      Image(this.resolveIconResource(pItem.iconKey))
                        .width(30)
                        .height(30)
                        .borderRadius(8)
                        .objectFit(ImageFit.Contain)
                        .alt($r('app.media.ic_app_generic'))

                      Column({ space: 3 }) {
                        Row({ space: 6 }) {
                          Text(pItem.displayName)
                            .fontSize(13)
                            .fontWeight(pItem.selected ? FontWeight.Bold : FontWeight.Medium)
                            .fontColor(this.palette().textPrimary)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .layoutWeight(1)

                          // Single primary status pill per preset row (zero multi-badge stacking)
                          Text(pItem.primaryStatusLabelZh)
                            .fontSize(9)
                            .fontWeight(600)
                            .fontColor(this.presetBadgeColor(pItem.primaryStatusLabelZh))
                            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                            .backgroundColor(this.presetBadgeBg(pItem.primaryStatusLabelZh))
                            .borderRadius(999)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)

                        Text(pItem.detailNoteZh)
                          .fontSize(10)
                          .lineHeight(14)
                          .fontColor(this.palette().textMuted)
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                    }
                    .width('100%')
                    .constraintSize({ minHeight: 54 })
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .backgroundColor(pItem.selected ? this.palette().activeBlueBg : this.palette().bgCardSubtle)
                    .border({
                      width: pItem.selected ? 1.5 : 1,
                      color: pItem.selected ? this.palette().primaryBlue : this.palette().borderHairline
                    })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .opacity(1.0)
                    .enabled(true)
                    .accessibilityText(`${pItem.displayName}，${pItem.primaryStatusLabelZh}。${pItem.nextStepZh}`)
                    .accessibilityDescription(pItem.detailNoteZh)
                    .onClick(() => {
                      this.onToggleManualPresetApp(pItem.stableId, !pItem.selected);
                    })
                  }, (pItem: SelectablePresetAppItem) => `preset_${pItem.stableId}_${pItem.selected}_${pItem.primaryStatusLabelZh}_${pItem.entryStatus}_${pItem.appliedInActiveSession}`)

                  if (this.presetPickerQuery.trim().length === 0 && !this.showAllPresetPickerRows && this.selectablePresetApps.length > 36) {
                    Button(`展开全部 ${this.selectablePresetApps.length} 款预设应用 ▾`)
                      .width('100%')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().glowBlue)
                      .backgroundColor(this.palette().bgCardSubtle)
                      .border({ width: 1, color: this.palette().borderHairline })
                      .borderRadius(ThemeMetrics.INNER_RADIUS)
                      .onClick(() => {
                        this.showAllPresetPickerRows = true;
                      })
                  }
                }

                Text('说明：此处 157 款均具备已收录的鸿蒙应用预设，系统可能查不到安装状态但仍可直接手动选择；自动刷新仅作提示，绝不会覆盖你的手动勾选。')
                  .fontSize(10)
                  .lineHeight(15)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // CARD 1.5: Dedicated 「当前走代理的 App」 — ONLY shows apps installed on THIS phone & currently proxied!
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Row() {
                  Image($r('app.media.ic_shield_bg'))
                    .width(19)
                    .height(19)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().successGreen)
                }
                .width(ThemeMetrics.ICON_WELL)
                .height(ThemeMetrics.ICON_WELL)
                .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.palette().successBg)

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(`当前走代理的 App（${this.proxiedInstalledApps.length}）`)
                      .fontSize(15)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text('仅显示本机已安装')
                      .fontSize(10)
                      .fontWeight(600)
                      .fontColor(this.palette().successGreen)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor(this.palette().successBg)
                      .borderRadius(999)
                  }
                  Text(this.isBroadScopeMode()
                    ? '以下已安装应用均已纳入 VPN 代理，未装的应用不会出现在这里'
                    : '当前只列出已纳入且本机已安装的应用，未装的应用不会显示')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showProxiedAppsCard ? '收起 ▴' : '展开 ▾')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              }
              .width('100%')
              .constraintSize({ minHeight: 48 })
              .alignItems(VerticalAlign.Center)
              .accessibilityText(`当前走代理的 App，共 ${this.proxiedInstalledApps.length} 款本机已安装应用`)
              .onClick(() => {
                this.showProxiedAppsCard = !this.showProxiedAppsCard;
              })

              if (this.showProxiedAppsCard) {
                if (this.proxiedInstalledApps.length === 0) {
                  Text('当前范围内暂未检测到本机已安装的走代理应用。请点击上方「开启全部 App 用 VPN」或在下方添加本机已安装应用。')
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().bgCardSubtle)
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                } else {
                  ForEach(this.proxiedInstalledApps, (appRow: ProxiedInstalledAppRow) => {
                    Column({ space: 8 }) {
                      Row({ space: 10 }) {
                        Stack({ alignContent: Alignment.BottomEnd }) {
                          Image(this.resolveIconResource(appRow.iconKey))
                            .width(34)
                            .height(34)
                            .borderRadius(9)
                            .objectFit(ImageFit.Contain)
                            .alt($r('app.media.ic_app_generic'))
                          Column()
                            .width(9)
                            .height(9)
                            .borderRadius(5)
                            .backgroundColor(this.palette().successGreen)
                            .border({ width: 1.5, color: this.palette().bgElevated })
                        }

                        Column({ space: 3 }) {
                          Row({ space: 6 }) {
                            Text(appRow.displayName)
                              .fontSize(14)
                              .fontWeight(FontWeight.Bold)
                              .fontColor(this.palette().textPrimary)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                            Text(appRow.proxyBadge)
                              .fontSize(10)
                              .fontWeight(600)
                              .fontColor(appRow.targetProfileName.length > 0
                                ? this.palette().glowBlue
                                : this.palette().successGreen)
                              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                              .backgroundColor(appRow.targetProfileName.length > 0
                                ? this.palette().activeBlueBg
                                : this.palette().successBg)
                              .borderRadius(999)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                          }
                          Text(appRow.detailLine)
                            .fontSize(11)
                            .lineHeight(16)
                            .fontColor(this.palette().textSecondary)
                            .maxLines(2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)

                        Row({ space: 6 }) {
                          if (appRow.canSelectNode) {
                            Button(this.expandedNodePickerAppId === `proxied_${appRow.stableId}` ? '收起' : '选节点')
                              .constraintSize({ minWidth: 54, minHeight: 36 })
                              .fontSize(11)
                              .fontWeight(600)
                              .fontColor(this.palette().glowBlue)
                              .backgroundColor(this.palette().activeBlueBg)
                              .border({ width: 1, color: this.palette().primaryBlue })
                              .borderRadius(ThemeMetrics.PILL_RADIUS)
                              .accessibilityText(`为 ${appRow.displayName} 选择专用节点`)
                              .onClick(() => {
                                this.toggleNodePicker(`proxied_${appRow.stableId}`);
                              })
                          }
                          if (appRow.canQuickExclude) {
                            Button(this.splitMode === SplitTunnelMode.ALLOW_LIST ? '移出' : '不用 VPN')
                              .constraintSize({ minWidth: 56, minHeight: 36 })
                              .fontSize(11)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(this.palette().textSecondary)
                              .backgroundColor(this.palette().bgCard)
                              .border({ width: 1, color: this.palette().borderSubtle })
                              .borderRadius(ThemeMetrics.PILL_RADIUS)
                              .accessibilityText(`${this.splitMode === SplitTunnelMode.ALLOW_LIST ? '将' : '设置'} ${appRow.displayName} ${this.splitMode === SplitTunnelMode.ALLOW_LIST ? '移出代理列表' : '不用 VPN'}`)
                              .onClick(() => {
                                this.onQuickExcludeInstalledApp(appRow.bundleName, appRow.stableId);
                              })
                          }
                        }
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      // Inline dedicated node picker for installed proxied overseas apps (e.g. LinkedIn -> US, Google Photos -> SG)
                      if (appRow.canSelectNode && this.expandedNodePickerAppId === `proxied_${appRow.stableId}`) {
                        Column({ space: 6 }) {
                          this.buildSharedNodePicker(
                            `proxied_${appRow.stableId}`,
                            appRow.displayName,
                            this.getAssignedNodeId(appRow.stableId),
                            this.isMultiServiceSplitExit(appRow.stableId)
                              ? `当前为分服务出口：${this.getPerServiceNodeBreakdownText(appRow.stableId)}`
                              : '',
                            (profileId: string, profileName: string): void => {
                              this.onSetAppTargetNode(appRow.stableId, profileId, profileName);
                            }
                          )
                        }
                        .width('100%')
                        .padding(8)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .border({ width: 1, color: this.palette().borderSubtle })
                        .borderRadius(10)
                      }
                    }
                    .width('100%')
                    .padding(12)
                    .backgroundColor(this.palette().bgElevated)
                    .border({ width: 1, color: this.palette().borderSubtle })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .opacity(1.0)
                  }, (appRow: ProxiedInstalledAppRow) => `proxied_app_${appRow.stableId}_${appRow.proxyBadge}_${this.expandedNodePickerAppId === 'proxied_' + appRow.stableId}_${this.splitMode}`)
                }

                Text(this.isBroadScopeMode()
                  ? '提示：受鸿蒙系统权限限制，应用无法读取全机安装清单，此处只显示已检测到本机安装的应用；开启「全部 App 用 VPN」后，手机上其余已安装的海外 App 也会同样自动走代理。'
                  : '提示：此处只显示本机已安装且在当前代理范围内的应用，未安装的应用不会显示。')
                  .fontSize(10)
                  .lineHeight(15)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // CARD 2: Prominent Entry #1 — 「选择哪些应用使用 VPN」
            Column({ space: 10 }) {
              Row({ space: 12 }) {
                Row() {
                  Image($r('app.media.ic_layers_node'))
                    .width(19)
                    .height(19)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().primaryBlue)
                }
                .width(ThemeMetrics.ICON_WELL)
                .height(ThemeMetrics.ICON_WELL)
                .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.palette().iconWellBlueBg)

                Column({ space: 2 }) {
                  Text('选择哪些应用使用 VPN')
                    .fontSize(15)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text(`当前：${this.currentScopeShortBadge()}`)
                    .fontSize(12)
                    .fontColor(this.palette().glowBlue)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showScopePicker ? '收起 ▴' : '更改 ▾')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(999)
              }
              .width('100%')
              .constraintSize({ minHeight: 48 })
              .alignItems(VerticalAlign.Center)
              .accessibilityText(`选择哪些应用使用 VPN，当前为 ${this.currentScopeShortBadge()}`)
              .onClick(() => {
                this.showScopePicker = !this.showScopePicker;
              })

              if (this.showScopePicker) {
                ForEach(
                  SplitPlainLanguagePresenter.buildScopeModeOptions(this.resolution),
                  (opt: PlainScopeModeOption) => {
                    Row({ space: 10 }) {
                      Column({ space: 3 }) {
                        Text(opt.title)
                          .fontSize(13)
                          .fontWeight(opt.selected ? 600 : FontWeight.Medium)
                          .fontColor(this.palette().textPrimary)
                        Text(opt.subtitle)
                          .fontSize(11)
                          .lineHeight(17)
                          .fontColor(this.palette().textMuted)
                          .width('100%')
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)

                      this.buildRadioIndicator(opt.selected, true)
                    }
                    .width('100%')
                    .constraintSize({ minHeight: 54 })
                    .padding(12)
                    .backgroundColor(opt.selected ? this.palette().activeBlueBg : this.palette().bgCardSubtle)
                    .border({
                      width: opt.selected ? 1.5 : 1,
                      color: opt.selected ? this.palette().primaryBlue : this.palette().borderHairline
                    })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .accessibilityText(`${opt.title}，${opt.subtitle}`)
                    .onClick(() => {
                      if (opt.presetKey === 'browser_default') {
                        this.onResetConservativeDefault();
                      } else {
                        this.onSelectMode(opt.mode);
                      }
                    })
                  },
                  (opt: PlainScopeModeOption) => `${opt.presetKey}_${opt.selected}`
                )

                // Deepened, interactive list of currently selected/excluded installed apps
                if (this.splitMode !== SplitTunnelMode.ALL_APPS && this.selectedNativeApps().length > 0) {
                  Column({ space: 6 }) {
                    Text(this.splitMode === SplitTunnelMode.ALLOW_LIST
                      ? '本机已安装且已选中的管理应用（加深可操作）：'
                      : '本机已安装且已排除（不用 VPN）的应用：')
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().textSecondary)
                      .width('100%')

                    ForEach(this.selectedNativeApps(), (sel: SplitAppItem) => {
                      Row({ space: 10 }) {
                        Image(this.resolveIconResource(sel.iconKey))
                          .width(28)
                          .height(28)
                          .borderRadius(7)
                          .objectFit(ImageFit.Contain)
                          .alt($r('app.media.ic_app_generic'))
                        Text(sel.displayName)
                          .fontSize(13)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(this.palette().textPrimary)
                          .layoutWeight(1)
                        Button(this.splitMode === SplitTunnelMode.ALLOW_LIST ? '移出' : '取消排除')
                          .constraintSize({ minWidth: 56, minHeight: 36 })
                          .fontSize(11)
                          .fontColor(this.palette().textSecondary)
                          .backgroundColor(this.palette().bgCard)
                          .border({ width: 1, color: this.palette().borderSubtle })
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .onClick(() => {
                            this.onRevokeSelectedApp(sel.bundleName);
                          })
                      }
                      .width('100%')
                      .padding(10)
                      .backgroundColor(this.palette().bgElevated)
                      .border({ width: 1, color: this.palette().borderSubtle })
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .opacity(1.0)
                    }, (sel: SplitAppItem) => `scope_sel_${sel.id}_${this.splitMode}`)
                  }
                  .width('100%')
                }

                // Deepened, interactive chips for other installed HarmonyOS native apps
                if (this.splitMode !== SplitTunnelMode.ALL_APPS && this.unselectedDetectedNativeApps().length > 0) {
                  Column({ space: 6 }) {
                    Text(this.splitMode === SplitTunnelMode.ALLOW_LIST
                      ? '本机已安装的可添加应用（加深显示，点选加入需确认）：'
                      : '本机已安装的可排除应用（点选加入排除后直接上网）：')
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().successGreen)
                      .width('100%')

                    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                      ForEach(this.unselectedDetectedNativeApps(), (cand: SplitAppItem) => {
                        Button(`+ ${cand.displayName}`)
                          .constraintSize({ minHeight: 36 })
                          .fontSize(12)
                          .fontWeight(600)
                          .fontColor(this.palette().textPrimary)
                          .backgroundColor(this.palette().bgElevated)
                          .border({ width: 1.5, color: this.palette().primaryBlue })
                          .borderRadius(999)
                          .margin({ right: 6, bottom: 6 })
                          .opacity(1.0)
                          .accessibilityText(`${this.splitMode === SplitTunnelMode.ALLOW_LIST ? '添加' : '排除'} ${cand.displayName}`)
                          .onClick(() => {
                            this.onToggleNativeAppInScope(cand.bundleName);
                          })
                      }, (cand: SplitAppItem) => `scope_add_${cand.id}_${this.splitMode}`)
                    }
                    .width('100%')
                  }
                  .width('100%')
                }

                // Collapsible greyed-out & disabled section for probed apps with explicit `not_found` (never query_failed or no_probe)
                if (this.uninstalledProbedApps().length > 0) {
                  Column({ space: 6 }) {
                    Row() {
                      Text(`未发现公开入口的应用（${this.uninstalledProbedApps().length} 款 · 灰色不可操作）`)
                        .fontSize(11)
                        .fontColor(this.palette().textHint)
                        .layoutWeight(1)
                      Text(this.showUninstalledProbedApps ? '收起 ▴' : '查看 ▾')
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                    }
                    .width('100%')
                    .constraintSize({ minHeight: 36 })
                    .alignItems(VerticalAlign.Center)
                    .onClick(() => {
                      this.showUninstalledProbedApps = !this.showUninstalledProbedApps;
                    })

                    if (this.showUninstalledProbedApps) {
                      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                        ForEach(this.uninstalledProbedApps(), (missing: ProbedAppPresenceItem) => {
                          Button(`${missing.displayName} · 未发现入口`)
                            .constraintSize({ minHeight: 34 })
                            .fontSize(11)
                            .fontColor(this.palette().textHint)
                            .backgroundColor(this.palette().bgCardSubtle)
                            .border({ width: 1, color: this.palette().borderHairline })
                            .borderRadius(999)
                            .margin({ right: 6, bottom: 6 })
                            .opacity(0.42)
                            .enabled(false)
                        }, (missing: ProbedAppPresenceItem) => `uninst_${missing.stableId}`)
                      }
                      .width('100%')
                    }
                  }
                  .width('100%')
                }
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // CARD 3: Prominent Entry #2 — 「单独设置一个应用」 (Answers Q3: 如何单独改一个应用)
            Column({ space: 12 }) {
              Row({ space: 8 }) {
                Text('单独设置一个应用')
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text('入口可达加深 · 未发现置灰')
                  .fontSize(10)
                  .fontColor(this.palette().textMuted)
              }
              .width('100%')

              Row({ space: 8 }) {
                Row({ space: 8 }) {
                  Image($r('app.media.ic_search'))
                    .width(16)
                    .height(16)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().textHint)
                    .margin({ left: 12 })

                  TextInput({
                    placeholder: '搜应用或简称：Facebook / FB、X / 推特、Messenger、IG、QQ、微信、WhatsApp',
                    text: this.catalogSearchQuery
                  })
                    .height(ThemeMetrics.TOUCH_MIN)
                    .fontSize(12)
                    .fontColor(this.palette().textPrimary)
                    .placeholderColor(this.palette().textHint)
                    .backgroundColor(Color.Transparent)
                    .layoutWeight(1)
                    .accessibilityText('本地搜索常用应用名称或简称以单独设置分流')
                    .onChange((val: string) => {
                      this.catalogSearchQuery = val;
                      this.onCatalogQueryChanged(val, 'all');
                    })
                }
                .layoutWeight(1)
                .backgroundColor(this.palette().bgInput)
                .border({ width: 1, color: this.palette().borderHairline })
                .borderRadius(14)
                .alignItems(VerticalAlign.Center)

                if (this.catalogSearchQuery.trim().length > 0) {
                  Button('清空')
                    .constraintSize({ minWidth: 56, minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(12)
                    .fontColor(this.palette().textMuted)
                    .backgroundColor(this.palette().bgCardSubtle)
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .onClick(() => {
                      this.catalogSearchQuery = '';
                      this.onCatalogQueryChanged('', 'all');
                    })
                }
              }
              .width('100%')

              // Favorites-only switch. It narrows what this chooser LISTS; it never changes routing.
              Row({ space: 8 }) {
                Button(`${this.appFavoritesOnly ? '★' : '☆'} ${this.t().splitFavOnlyToggle}`)
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(12)
                  .fontWeight(this.appFavoritesOnly ? 600 : FontWeight.Medium)
                  .fontColor(this.appFavoritesOnly ? this.palette().glowBlue : this.palette().textSecondary)
                  .backgroundColor(this.appFavoritesOnly ? this.palette().activeBlueBg : this.palette().bgCardSubtle)
                  .border({
                    width: 1,
                    color: this.appFavoritesOnly ? this.palette().primaryBlue : this.palette().borderHairline
                  })
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .accessibilityText(`${this.t().splitFavOnlyToggle}. ${this.t().splitFavListHint}`)
                  .onClick(() => {
                    this.appFavoritesOnly = !this.appFavoritesOnly;
                  })
                Text(LocaleManager.fillCount(this.t().splitFavCount, this.favoriteApps.length))
                  .fontSize(11)
                  .fontColor(this.palette().textHint)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              if (this.appFavoritesOnly) {
                Column({ space: 6 }) {
                  Text(this.t().splitFavListHint)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                    .width('100%')

                  if (this.displayedFavoriteApps().length === 0) {
                    Text(this.catalogSearchQuery.trim().length > 0
                      ? LocaleManager.fillTemplate(this.t().splitFavEmptyForQuery, ['q'], [this.catalogSearchQuery.trim()])
                      : this.t().splitFavEmpty)
                      .fontSize(12)
                      .lineHeight(18)
                      .fontColor(this.palette().warnAmber)
                      .width('100%')
                  } else {
                    ForEach(this.displayedFavoriteApps(), (entry: AppSearchResultItem) => {
                      this.buildAppListRow(entry)
                    }, (entry: AppSearchResultItem) => `fav_${entry.candidate.stableId}_${this.expandedAppPickerId === entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}_${entry.effectiveIdentityStatus}_${this.splitMode}_${this.isEntryInstalledOnDevice(entry)}_${this.resolution.candidateScopeFingerprint}`)
                  }
                }
                .width('100%')
              } else if (this.catalogSearchQuery.trim().length === 0) {
                // Empty search: show compact 6-app quick shortcuts +「更多应用」with deepened installed vs greyed uninstalled visuals
                Row({ space: 8 }) {
                  ForEach(this.shortcutRowItems(0, 3), (entry: AppSearchResultItem) => {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Column({ space: 5 }) {
                        Image(this.resolveIconResource(entry.candidate.iconKey))
                          .width(34)
                          .height(34)
                          .borderRadius(9)
                          .objectFit(ImageFit.Contain)
                          .alt($r('app.media.ic_app_generic'))
                        Text(entry.candidate.name)
                          .fontSize(12)
                          .fontWeight(this.isEntryInstalledOnDevice(entry) ? FontWeight.Bold : FontWeight.Medium)
                          .fontColor(this.isEntryUninstalledLocked(entry)
                            ? this.palette().textHint
                            : (this.isEntryInstalledOnDevice(entry)
                              ? this.palette().textPrimary
                              : this.palette().textSecondary))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.quickChipStatusLabel(entry))
                          .fontSize(10)
                          .fontColor(this.quickChipStatusColor(entry))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .width('100%')
                      .constraintSize({ minHeight: 82 })
                      .padding({ top: 10, bottom: 10, left: 6, right: 6 })
                      .justifyContent(FlexAlign.Center)
                      .alignItems(HorizontalAlign.Center)

                      if (this.getExceptionPolicy(entry.candidate.stableId) !== 'auto') {
                        Column()
                          .width(7)
                          .height(7)
                          .borderRadius(4)
                          .margin({ top: 8, right: 8 })
                          .backgroundColor(this.getExceptionPolicy(entry.candidate.stableId) === 'force_vpn'
                            ? this.palette().primaryBlue
                            : this.palette().successGreen)
                      } else if (this.isEntryInstalledOnDevice(entry)) {
                        Column()
                          .width(7)
                          .height(7)
                          .borderRadius(4)
                          .margin({ top: 8, right: 8 })
                          .backgroundColor(this.palette().successGreen)
                      }
                    }
                    .layoutWeight(1)
                    .backgroundColor(this.expandedAppPickerId === entry.candidate.stableId
                      ? this.palette().activeBlueBg
                      : (this.isEntryInstalledOnDevice(entry)
                        ? this.palette().bgElevated
                        : this.palette().bgCardSubtle))
                    .border({
                      width: this.expandedAppPickerId === entry.candidate.stableId
                        ? 1.5
                        : (this.isEntryInstalledOnDevice(entry) ? 1.2 : 1),
                      color: this.expandedAppPickerId === entry.candidate.stableId
                        ? this.palette().primaryBlue
                        : (this.isEntryInstalledOnDevice(entry)
                          ? this.palette().borderSubtle
                          : this.palette().borderHairline)
                    })
                    .borderRadius(14)
                    .opacity(this.isEntryUninstalledLocked(entry)
                      ? 0.42
                      : (this.isEntryInstalledOnDevice(entry) ? 1.0 : 0.72))
                    .enabled(!this.isEntryUninstalledLocked(entry))
                    .accessibilityText(`${entry.candidate.name}，${this.quickChipStatusLabel(entry)}`)
                    .onClick(() => {
                      if (!this.isEntryUninstalledLocked(entry)) {
                        this.expandedAppPickerId = this.expandedAppPickerId === entry.candidate.stableId
                          ? ''
                          : entry.candidate.stableId;
                      }
                    })
                  }, (entry: AppSearchResultItem) => `qs1_${entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}_${this.expandedAppPickerId === entry.candidate.stableId}_${entry.effectiveIdentityStatus}_${this.splitMode}_${this.isEntryInstalledOnDevice(entry)}`)
                }
                .width('100%')

                if (this.shortcutRowItems(3, 6).length > 0) {
                  Row({ space: 8 }) {
                    ForEach(this.shortcutRowItems(3, 6), (entry: AppSearchResultItem) => {
                      Stack({ alignContent: Alignment.TopEnd }) {
                        Column({ space: 5 }) {
                          Image(this.resolveIconResource(entry.candidate.iconKey))
                            .width(34)
                            .height(34)
                            .borderRadius(9)
                            .objectFit(ImageFit.Contain)
                            .alt($r('app.media.ic_app_generic'))
                          Text(entry.candidate.name)
                            .fontSize(12)
                            .fontWeight(this.isEntryInstalledOnDevice(entry) ? FontWeight.Bold : FontWeight.Medium)
                            .fontColor(this.isEntryUninstalledLocked(entry)
                              ? this.palette().textHint
                              : (this.isEntryInstalledOnDevice(entry)
                                ? this.palette().textPrimary
                                : this.palette().textSecondary))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(this.quickChipStatusLabel(entry))
                            .fontSize(10)
                            .fontColor(this.quickChipStatusColor(entry))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }
                        .width('100%')
                        .constraintSize({ minHeight: 82 })
                        .padding({ top: 10, bottom: 10, left: 6, right: 6 })
                        .justifyContent(FlexAlign.Center)
                        .alignItems(HorizontalAlign.Center)

                        if (this.getExceptionPolicy(entry.candidate.stableId) !== 'auto') {
                          Column()
                            .width(7)
                            .height(7)
                            .borderRadius(4)
                            .margin({ top: 8, right: 8 })
                            .backgroundColor(this.getExceptionPolicy(entry.candidate.stableId) === 'force_vpn'
                              ? this.palette().primaryBlue
                              : this.palette().successGreen)
                        } else if (this.isEntryInstalledOnDevice(entry)) {
                          Column()
                            .width(7)
                            .height(7)
                            .borderRadius(4)
                            .margin({ top: 8, right: 8 })
                            .backgroundColor(this.palette().successGreen)
                        }
                      }
                      .layoutWeight(1)
                      .backgroundColor(this.expandedAppPickerId === entry.candidate.stableId
                        ? this.palette().activeBlueBg
                        : (this.isEntryInstalledOnDevice(entry)
                          ? this.palette().bgElevated
                          : this.palette().bgCardSubtle))
                      .border({
                        width: this.expandedAppPickerId === entry.candidate.stableId
                          ? 1.5
                          : (this.isEntryInstalledOnDevice(entry) ? 1.2 : 1),
                        color: this.expandedAppPickerId === entry.candidate.stableId
                          ? this.palette().primaryBlue
                          : (this.isEntryInstalledOnDevice(entry)
                            ? this.palette().borderSubtle
                            : this.palette().borderHairline)
                      })
                      .borderRadius(14)
                      .opacity(this.isEntryUninstalledLocked(entry)
                        ? 0.42
                        : (this.isEntryInstalledOnDevice(entry) ? 1.0 : 0.72))
                      .enabled(!this.isEntryUninstalledLocked(entry))
                      .accessibilityText(`${entry.candidate.name}，${this.quickChipStatusLabel(entry)}`)
                      .onClick(() => {
                        if (!this.isEntryUninstalledLocked(entry)) {
                          this.expandedAppPickerId = this.expandedAppPickerId === entry.candidate.stableId
                            ? ''
                            : entry.candidate.stableId;
                        }
                      })
                    }, (entry: AppSearchResultItem) => `qs2_${entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}_${this.expandedAppPickerId === entry.candidate.stableId}_${entry.effectiveIdentityStatus}_${this.splitMode}_${this.isEntryInstalledOnDevice(entry)}`)
                  }
                  .width('100%')
                }

                ForEach(this.displayedQuickShortcuts(), (entry: AppSearchResultItem) => {
                  if (this.expandedAppPickerId === entry.candidate.stableId && !this.isEntryUninstalledLocked(entry)) {
                    this.buildPlainAppOptionCard(entry)
                  }
                }, (entry: AppSearchResultItem) => `pick_${entry.candidate.stableId}_${entry.effectiveIdentityStatus}_${this.expandedAppPickerId === entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}_${this.resolution.candidateScopeFingerprint}`)

                if (this.moreCommonApps.length > 0) {
                  Button(this.showMoreCommonApps
                    ? '收起更多应用 ▴'
                    : `更多应用（Messenger、Threads、Reddit 等 ${this.moreCommonApps.length} 个） ▾`)
                    .width('100%')
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.palette().glowBlue)
                    .backgroundColor(this.palette().bgCardSubtle)
                    .border({ width: 1, color: this.palette().borderHairline })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                    .accessibilityText(this.showMoreCommonApps ? '收起更多常用应用列表' : '展开更多常用应用并选择单独设置')
                    .onClick(() => {
                      this.showMoreCommonApps = !this.showMoreCommonApps;
                    })

                  if (this.showMoreCommonApps) {
                    Column({ space: 6 }) {
                      Text('手机上已安装的应用会加深显示并可直接设置；未安装的原生应用置灰不可操作。')
                        .fontSize(11)
                        .lineHeight(16)
                        .fontColor(this.palette().textMuted)
                        .width('100%')

                      ForEach(this.moreCommonApps, (entry: AppSearchResultItem) => {
                        this.buildAppListRow(entry)
                      }, (entry: AppSearchResultItem) => `more_${entry.candidate.stableId}_${this.expandedAppPickerId === entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}_${entry.effectiveIdentityStatus}_${this.splitMode}_${this.isEntryInstalledOnDevice(entry)}_${this.isFavoriteAppId(entry.candidate.stableId)}_${this.resolution.candidateScopeFingerprint}`)
                    }
                    .width('100%')
                  }
                }
              } else if (this.catalogSearchResults.length === 0) {
                Column({ space: 8 }) {
                  Text(`本地列表里暂未找到“${this.catalogSearchQuery.trim()}”`)
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                  Text('不用手动填写应用标识，也不会上传你的搜索内容或手机应用列表。')
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                  Row({ space: 8 }) {
                    Button('记在本地备忘')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .layoutWeight(1)
                      .onClick(() => {
                        this.onSavePendingAppNote(this.catalogSearchQuery.trim());
                      })
                    Button('生成建议收录草稿')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontColor(this.palette().textSecondary)
                      .backgroundColor(this.palette().bgCard)
                      .border({ width: 1, color: this.palette().borderHairline })
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .layoutWeight(1)
                      .onClick(() => {
                        this.onBuildAnonymousSuggestion(this.catalogSearchQuery.trim());
                      })
                  }
                  .width('100%')
                  if (this.suggestionDraftPreview.length > 0) {
                    Text(this.suggestionDraftPreview)
                      .fontSize(10)
                      .fontColor(this.palette().glowBlue)
                      .width('100%')
                  }
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .border({ width: 1, color: this.palette().warnBorder })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              } else {
                Column({ space: 10 }) {
                  if (this.searchSectionNativeApps().length > 0) {
                    Text(`本机应用（${this.searchSectionNativeApps().length}）`)
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().successGreen)
                      .width('100%')
                    ForEach(this.searchSectionNativeApps(), (item: AppSearchResultItem) => {
                      if (this.isEntryUninstalledLocked(item)) {
                        Row({ space: 10 }) {
                          Image(this.resolveIconResource(item.candidate.iconKey))
                            .width(32)
                            .height(32)
                            .borderRadius(8)
                            .objectFit(ImageFit.Contain)
                            .alt($r('app.media.ic_app_generic'))
                          Column({ space: 2 }) {
                            Text(item.candidate.name)
                              .fontSize(14)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(this.palette().textHint)
                            Text('系统暂未查到打开入口，暂不可单独设置（可在上方「选择应用」手动勾选预设）')
                              .fontSize(11)
                              .fontColor(this.palette().textHint)
                          }
                          .alignItems(HorizontalAlign.Start)
                          .layoutWeight(1)
                          Text('未查到入口')
                            .fontSize(10)
                            .fontColor(this.palette().textHint)
                            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                            .backgroundColor(this.palette().bgCard)
                            .borderRadius(999)
                        }
                        .width('100%')
                        .padding(12)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .border({ width: 1, color: this.palette().borderHairline })
                        .borderRadius(14)
                        .opacity(0.42)
                        .enabled(false)
                      } else {
                        this.buildPlainAppOptionCard(item)
                      }
                    }, (item: AppSearchResultItem) => `sr_nat_${item.candidate.stableId}_${this.getExceptionPolicy(item.candidate.stableId)}_${item.effectiveIdentityStatus}_${this.isEntryInstalledOnDevice(item)}_${this.resolution.candidateScopeFingerprint}`)
                  }

                  if (this.searchSectionWebsiteServices().length > 0) {
                    Text(this.isBroadScopeMode()
                      ? `海外 App 与规则（${this.searchSectionWebsiteServices().length}）`
                      : `海外应用与网站规则（${this.searchSectionWebsiteServices().length}）`)
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().glowBlue)
                      .width('100%')
                    ForEach(this.searchSectionWebsiteServices(), (item: AppSearchResultItem) => {
                      this.buildPlainAppOptionCard(item)
                    }, (item: AppSearchResultItem) => `sr_web_${item.candidate.stableId}_${this.getExceptionPolicy(item.candidate.stableId)}_${item.effectiveIdentityStatus}_${this.isEntryInstalledOnDevice(item)}_${this.resolution.candidateScopeFingerprint}`)
                  }

                  if (this.searchSectionUnverified().length > 0) {
                    Text(`暂未查到入口或待核实（${this.searchSectionUnverified().length}）`)
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().warnAmber)
                      .width('100%')
                    ForEach(this.searchSectionUnverified(), (item: AppSearchResultItem) => {
                      if (this.isEntryUninstalledLocked(item)) {
                        Row({ space: 10 }) {
                          Image(this.resolveIconResource(item.candidate.iconKey))
                            .width(32)
                            .height(32)
                            .borderRadius(8)
                            .objectFit(ImageFit.Contain)
                            .alt($r('app.media.ic_app_generic'))
                          Column({ space: 2 }) {
                            Text(item.candidate.name)
                              .fontSize(14)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(this.palette().textHint)
                            Text('系统暂未查到打开入口，暂不可单独设置')
                              .fontSize(11)
                              .fontColor(this.palette().textHint)
                          }
                          .alignItems(HorizontalAlign.Start)
                          .layoutWeight(1)
                          Text('未查到入口')
                            .fontSize(10)
                            .fontColor(this.palette().textHint)
                            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                            .backgroundColor(this.palette().bgCard)
                            .borderRadius(999)
                        }
                        .width('100%')
                        .padding(12)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .border({ width: 1, color: this.palette().borderHairline })
                        .borderRadius(14)
                        .opacity(0.42)
                        .enabled(false)
                      } else {
                        this.buildPlainAppOptionCard(item)
                      }
                    }, (item: AppSearchResultItem) => `sr_unk_${item.candidate.stableId}_${this.getExceptionPolicy(item.candidate.stableId)}_${item.effectiveIdentityStatus}_${this.isEntryInstalledOnDevice(item)}_${this.resolution.candidateScopeFingerprint}`)
                  }
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // CARD 4: Customized Apps List with 1-tap 「改回自动」
            Column({ space: 8 }) {
              Row() {
                Text(`已单独设置的应用（${this.resolution.twoLayerAudit.items.length}）`)
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text('可一键改回自动')
                  .fontSize(11)
                  .fontColor(this.palette().textHint)
              }
              .width('100%')

              if (this.resolution.twoLayerAudit.items.length === 0) {
                Text('还没有单独设置过应用，当前按上方的默认分流规则运行。')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
                  .width('100%')
                  .padding({ top: 4, bottom: 4 })
              } else {
                ForEach(
                  SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
                    this.resolution,
                    this.scopeSyncStatus,
                    this.connectionState
                  ),
                  (row: PlainCustomRuleRow) => {
                    Column({ space: 6 }) {
                      Row({ space: 8 }) {
                        Text(row.name)
                          .fontSize(14)
                          .fontWeight(600)
                          .fontColor(this.palette().textPrimary)
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Button('改回自动')
                          .constraintSize({ minHeight: 44 })
                          .fontSize(12)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.palette().errorRed)
                          .backgroundColor(this.palette().bgCard)
                          .border({ width: 1, color: this.palette().borderSubtle })
                          .borderRadius(8)
                          .accessibilityText(`将 ${row.name} 改回自动选择`)
                          .onClick(() => {
                            this.closeNodePicker();
                            this.onSetAppException(row.stableId, 'auto');
                          })
                      }
                      .width('100%')

                      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                        Text(row.policyLabel)
                          .fontSize(10)
                          .fontColor(row.policy === 'force_vpn' ? this.palette().glowBlue : this.palette().successGreen)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .backgroundColor(row.policy === 'force_vpn' ? this.palette().activeBlueBg : this.palette().successBg)
                          .borderRadius(6)
                          .margin({ right: 6, bottom: 4 })
                        Text(row.statusBadge)
                          .fontSize(10)
                          .fontColor(row.isEffective
                            ? this.palette().successGreen
                            : (row.isReadyForNextConnect ? this.palette().glowBlue : this.palette().warnAmber))
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .backgroundColor(row.isEffective
                            ? this.palette().successBg
                            : (row.isReadyForNextConnect ? this.palette().activeBlueBg : this.palette().warnBg))
                          .borderRadius(6)
                          .margin({ right: 6, bottom: 4 })
                        if (row.targetProfileName !== undefined && row.targetProfileName.length > 0) {
                          Text(`节点：${row.targetProfileName}`)
                            .fontSize(10)
                            .fontWeight(600)
                            .fontColor(this.palette().glowBlue)
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .backgroundColor(this.palette().activeBlueBg)
                            .border({ width: 1, color: this.palette().primaryBlue })
                            .borderRadius(6)
                            .margin({ bottom: 4 })
                        }
                      }
                      .width('100%')

                      Text(row.detailLine)
                        .fontSize(12)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')

                      if (
                        row.policy === 'force_vpn' &&
                        (row.canSelectTargetNode === true || row.isWebsiteRuleOnly) &&
                        (row.isEffective || row.isReadyForNextConnect || row.isPartialEffective)
                      ) {
                        Column({ space: 6 }) {
                          Row({ space: 8 }) {
                            Text(
                              row.targetProfileName !== undefined && row.targetProfileName.length > 0
                                ? `当前专用节点：${row.targetProfileName}`
                                : '当前节点：跟随主节点（默认）'
                            )
                              .fontSize(11)
                              .fontColor(this.palette().textMuted)
                              .layoutWeight(1)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                            Text(this.expandedNodePickerAppId === `row_${row.stableId}` ? '收起' : '更换节点')
                              .fontSize(11)
                              .fontWeight(600)
                              .fontColor(this.palette().glowBlue)
                          }
                          .width('100%')
                          .constraintSize({ minHeight: 44 })
                          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                          .backgroundColor(this.palette().bgCard)
                          .border({ width: 1, color: this.palette().borderSubtle })
                          .borderRadius(8)
                          .accessibilityText(`为 ${row.name} 更换专用节点`)
                          .onClick(() => {
                            this.toggleNodePicker(`row_${row.stableId}`);
                          })

                          if (this.expandedNodePickerAppId === `row_${row.stableId}`) {
                            Column({ space: 6 }) {
                              this.buildSharedNodePicker(
                                `row_${row.stableId}`,
                                row.name,
                                this.getAssignedNodeId(row.stableId),
                                this.isMultiServiceSplitExit(row.stableId)
                                  ? `当前为分服务出口：${this.getPerServiceNodeBreakdownText(row.stableId)}`
                                  : '',
                                (profileId: string, profileName: string): void => {
                                  this.onSetAppTargetNode(row.stableId, profileId, profileName);
                                }
                              )
                            }
                            .width('100%')
                            .padding(8)
                            .backgroundColor(this.palette().bgCard)
                            .border({ width: 1, color: this.palette().borderSubtle })
                            .borderRadius(8)
                          }
                        }
                        .width('100%')
                      }

                      if (row.feasibleNextStep.length > 0 && row.safePlanActionKind === 'none') {
                        Text(row.feasibleNextStep)
                          .fontSize(11)
                          .fontColor(this.palette().textMuted)
                          .width('100%')
                      }

                      // Bug 2: User-direct override conflict inspector — inspect, keep manual direct, or confirm removal
                      if (row.conflictingDomainsText.length > 0 && row.needsSafePlanConfirmation) {
                        Column({ space: 6 }) {
                          Row({ space: 8 }) {
                            Button(this.expandedConflictRowId === row.stableId ? '收起冲突' : '查看冲突')
                              .constraintSize({ minHeight: 40 })
                              .fontSize(11)
                              .fontWeight(600)
                              .fontColor(this.palette().warnAmber)
                              .backgroundColor(this.palette().bgCard)
                              .border({ width: 1, color: this.palette().warnBorder })
                              .borderRadius(8)
                              .layoutWeight(1)
                              .onClick(() => {
                                this.expandedConflictRowId = this.expandedConflictRowId === row.stableId ? '' : row.stableId;
                              })
                            Button('保留当前手动直连')
                              .constraintSize({ minHeight: 40 })
                              .fontSize(11)
                              .fontColor(this.palette().textSecondary)
                              .backgroundColor(this.palette().bgCard)
                              .border({ width: 1, color: this.palette().borderSubtle })
                              .borderRadius(8)
                              .layoutWeight(1)
                              .onClick(() => {
                                this.expandedConflictRowId = '';
                                this.confirmingConflictRemovalId = '';
                              })
                          }
                          .width('100%')

                          if (this.expandedConflictRowId === row.stableId) {
                            Column({ space: 6 }) {
                              Text(`优先级更高的手动直连网站：${row.conflictingDomainsText}`)
                                .fontSize(11)
                                .fontWeight(600)
                                .fontColor(this.palette().warnAmber)
                                .width('100%')
                              if (row.remainingProxyDomainsText.length > 0) {
                                Text(`其余仍会走 VPN 的网站：${row.remainingProxyDomainsText}`)
                                  .fontSize(11)
                                  .fontColor(this.palette().textSecondary)
                                  .width('100%')
                              }

                              if (this.confirmingConflictRemovalId === row.stableId) {
                                Text(row.safePlanImpactPreview)
                                  .fontSize(11)
                                  .fontColor(this.palette().textSecondary)
                                  .width('100%')
                                Row({ space: 8 }) {
                                  Button('确认移除冲突直连')
                                    .constraintSize({ minHeight: 44 })
                                    .fontSize(12)
                                    .fontWeight(600)
                                    .fontColor(this.palette().textOnAccent)
                                    .backgroundColor(this.palette().buttonBlue)
                                    .borderRadius(8)
                                    .layoutWeight(1)
                                    .onClick(() => {
                                      this.confirmingConflictRemovalId = '';
                                      this.expandedConflictRowId = '';
                                      this.onApplySafePlanForApp(row.stableId, row.safePlanActionKind);
                                    })
                                  Button('取消，保留手动直连')
                                    .constraintSize({ minHeight: 44 })
                                    .fontSize(12)
                                    .fontColor(this.palette().textSecondary)
                                    .backgroundColor(this.palette().bgCard)
                                    .border({ width: 1, color: this.palette().borderSubtle })
                                    .borderRadius(8)
                                    .layoutWeight(1)
                                    .onClick(() => {
                                      this.confirmingConflictRemovalId = '';
                                    })
                                }
                                .width('100%')
                              } else {
                                Button('移除冲突直连（需确认）')
                                  .width('100%')
                                  .constraintSize({ minHeight: 44 })
                                  .fontSize(12)
                                  .fontWeight(600)
                                  .fontColor(this.palette().textOnAccent)
                                  .backgroundColor(this.palette().buttonBlue)
                                  .borderRadius(8)
                                  .onClick(() => {
                                    this.confirmingConflictRemovalId = row.stableId;
                                  })
                              }
                            }
                            .width('100%')
                            .padding(8)
                            .backgroundColor(this.palette().bgCard)
                            .borderRadius(8)
                          }
                        }
                        .width('100%')
                        .padding(8)
                        .backgroundColor(this.palette().warnBg)
                        .border({ width: 1, color: this.palette().warnBorder })
                        .borderRadius(8)
                      } else if (row.safePlanActionKind !== 'none') {
                        Column({ space: 6 }) {
                          Text(row.safePlanImpactPreview)
                            .fontSize(11)
                            .fontColor(this.palette().textSecondary)
                            .width('100%')
                          Button(row.safePlanButtonLabel)
                            .width('100%')
                            .constraintSize({ minHeight: 44 })
                            .fontSize(12)
                            .fontWeight(600)
                            .fontColor(this.palette().textOnAccent)
                            .backgroundColor(this.palette().buttonBlue)
                            .borderRadius(8)
                            .onClick(() => {
                              this.onApplySafePlanForApp(row.stableId, row.safePlanActionKind);
                            })
                        }
                        .width('100%')
                        .padding(8)
                        .backgroundColor(this.palette().activeBlueBg)
                        .border({ width: 1, color: this.palette().primaryBlue })
                        .borderRadius(8)
                      }
                    }
                    .width('100%')
                    .padding(12)
                    .backgroundColor(this.palette().bgCardSubtle)
                    .border({
                      width: 1,
                      color: row.isEffective || row.isReadyForNextConnect
                        ? this.palette().borderHairline
                        : this.palette().warnBorder
                    })
                    .borderRadius(14)
                  },
                  (row: PlainCustomRuleRow) => `${row.stableId}_${row.policy}_${row.statusBadge}_${row.targetProfileName ?? ''}_${this.expandedNodePickerAppId === 'row_' + row.stableId}_${this.expandedConflictRowId === row.stableId}_${this.confirmingConflictRemovalId === row.stableId}`
                )
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }
          .width('100%')
          .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: ThemeMetrics.SCROLL_BOTTOM })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.palette().bgCanvas)
    }
  }

  private t(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.locale);
  }

  private smartSwitchOn(): boolean {
    if (this.isVerifyingConnection || this.isReattachTimedOut) {
      return false;
    }
    if (this.connectionState === ConnectionState.CONNECTED || this.scopeSyncStatus.isSessionActive) {
      if (!this.scopeSyncStatus.hasReceipt) {
        return false;
      }
      // A cold reattach can verify the running application list even when the
      // previous node and rule-pack context for route prediction are unknown.
      const live = this.scopeSyncStatus.activeReceipt;
      if (live !== undefined) {
        return live.active && live.appliedScopeFingerprint.length > 0 &&
          live.appliedSplitCount === live.appliedTrustedApplications.length &&
          SplitTunnelStore.isSimpleSmartScope(live.appliedSplitMode, live.appliedRoutingPolicy,
            live.appliedTrustedApplications);
      }
      return this.activeRouteScope !== null &&
        SplitTunnelStore.isSimpleSmartScope(this.activeRouteScope.mode, this.activeRouteScope.routingPolicy,
          this.activeRouteScope.trustedApplications);
    }
    return this.resolution.valid && !this.resolution.requiresScopeConfirmation &&
      SplitTunnelStore.isSimpleSmartScope(this.splitMode, this.routingPolicy, this.resolution.trustedApplications);
  }

  private smartSwitchKeys(): Array<string> {
    return [`smart_${this.smartSwitchOn() ? '1' : '0'}_${this.simpleToggleEpoch}`];
  }

  private requestSmartToggle(enable: boolean): void {
    if (enable === this.smartSwitchOn()) {
      return;
    }
    // Rebind to the saved value immediately, including when the system dialog is dismissed.
    this.simpleToggleEpoch += 1;
    if (!this.simpleRoutingBusy) {
      this.onRequestSimpleSmart(enable);
    }
  }

  @Builder
  private buildSimpleRouting() {
    Column() {
      Row() {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_tab_settings'))
            .width(22)
            .height(22)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textSecondary)
        }
        .width(46)
        .height(46)
        .backgroundColor(this.palette().bgCard)
        .accessibilityText(this.t().splitAdvancedAction)
        .onClick(() => {
          this.showWebsiteRules = false;
          this.onToggleAdvancedPage(true);
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding({ right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP })

      Scroll() {
        Column({ space: 22 }) {
          Image($r('app.media.ic_svc_smart'))
            .width(76)
            .height(76)
            .objectFit(ImageFit.Contain)
            .accessibilityLevel('no')

          Text(this.t().splitTitle)
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.requestSmartToggle(!this.smartSwitchOn());
            })

          ForEach(this.smartSwitchKeys(), (_key: string) => {
            Toggle({ type: ToggleType.Switch, isOn: this.smartSwitchOn() })
              .width(64)
              .height(38)
              .selectedColor(this.palette().primaryBlue)
              .enabled(!this.simpleRoutingBusy)
              .accessibilityText(this.t().splitTitle)
              .accessibilityDescription(this.t().simpleSmartHint)
              .onChange((enable: boolean) => {
                this.requestSmartToggle(enable);
              })
          }, (key: string) => key)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 20, left: 20, right: 20, bottom: 82 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Center)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }

  build() {
    if (this.showAdvancedPage) {
      this.buildAdvancedSubpage()
    } else {
      this.buildSimpleRouting()
    }
  }
}
