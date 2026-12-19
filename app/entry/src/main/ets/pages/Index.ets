import { common } from '@kit.AbilityKit';
import {
  ConnectionState,
  SplitTunnelMode,
  Stage1ProbePhase
} from '../common/ProbeModels';
import type { Ipv6TunnelCoverageState, PowerSnapshot, ProbeEvent, VpnProbeSnapshot } from '../common/ProbeModels';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { AppSettingsStore } from '../core/AppSettingsStore';
import type {
  AppSettingsDocument,
  AppThemeMode,
  AppThemePreference,
  RestoreRuntimeSyncPlan
} from '../core/AppSettingsStore';
import { BatchLatencyTestCoordinator, LatencyCancelToken } from '../core/BatchLatencyTestCoordinator';
import type {
  BatchLatencyItemResult,
  BatchLatencyProbeOutput,
  BatchLatencyProgress,
  BatchLatencyTarget
} from '../core/BatchLatencyTestCoordinator';
import EntryAbility from '../entryability/EntryAbility';
import type { ScopeSyncStatus } from '../core/ActiveScopeReceiptTracker';
import type { AppCatalogCandidate } from '../core/AppSearchCatalogData';
import type { AnonymousAppSuggestionDraft, AppSearchResultItem } from '../core/AppSearchEngine';
import { ConnectionController } from '../core/ConnectionController';
import { BACKUP_MIN_PASSPHRASE_LENGTH, EncryptedBackupService } from '../core/EncryptedBackupService';
import type {
  BackupExportResult,
  BackupMissingNodeResolutionChoice,
  BackupRestoreApplyResult,
  BackupRestorePreviewResult
} from '../core/EncryptedBackupService';
import { PowerDrivenRefreshScheduler } from '../core/PowerDrivenRefreshScheduler';
import type { AnonymousDiagnosticsExport, ExternalVerificationStartResult } from '../core/ConnectionController';
import { ConnectionDiagnostics } from '../core/ConnectionDiagnostics';
import type {
  ConnectionVerificationStage,
  E2EChannelEligibility,
  EndToEndEvidence,
  LayeredConnectionEvidence
} from '../core/ConnectionDiagnostics';
import type { ConnectionStateSnapshot } from '../core/ConnectionStateMachine';
import type { StabilityTelemetrySnapshot } from '../core/TelemetryMetrics';
import { LocaleManager } from '../core/LocaleManager';
import type { AppLanguagePreference, LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { LocalRoutePredictor } from '../core/LocalRoutePredictor';
import type {
  ActiveScopeAvailability,
  LocalRouteRulePackContext,
  RoutePredictionScopeInput
} from '../core/LocalRoutePredictor';
import type { ClashRuleCommitPayload } from '../core/AirportSubscriptionParser';
import { ProfileConfigManager } from '../core/ProfileConfigManager';
import { ProfileImportParser } from '../core/ProfileImportParser';
import type { ImportSourceKind, ParsedProfileCandidate } from '../core/ProfileImportParser';
import { ProfileStore } from '../core/ProfileStore';
import type {
  ExtraProfilesResolutionResult,
  ProfileDeleteResult,
  ProfileLatencyDisplayState,
  ProfileMutationResult,
  ProfileSortMode,
  ProfileTransactionCheckpoint,
  ProfileTransactionRollbackResult,
  ResolvedProfileResult,
  StoredProfileMeta,
  StoredSubscriptionMeta,
  SubscriptionQuotaInfo,
  SubscriptionRefreshDiff,
  SubscriptionRefreshValidation
} from '../core/ProfileStore';
import { ProfileSwitchCoordinator } from '../core/ProfileSwitchCoordinator';
import type { ProfileConnectAttemptResult, ProfileValidationCheck } from '../core/ProfileSwitchCoordinator';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { RulePackManager } from '../core/RulePackManager';
import type { RulePackBundleInput, RulePackOpResult, RulePackStatus } from '../core/RulePackManager';
import { SecureCredentialVault } from '../core/SecureCredentialVault';
import { SmartRoutingRules } from '../core/SmartRoutingRules';
import type { ServiceGroupsDocument } from '../core/SmartRoutingRules';
import { SplitPlainLanguagePresenter } from '../core/SplitPlainLanguagePresenter';
import type {
  PendingChangePreview,
  PlainSplitSummary,
  PreSafePlanRestorePreview,
  ProxiedInstalledAppRow,
  SafePlanActionKind
} from '../core/SplitPlainLanguagePresenter';
import { DEFAULT_CONSERVATIVE_BUNDLE, SplitTunnelStore } from '../core/SplitTunnelStore';
import type {
  AppExceptionPolicy,
  AppExceptionRecord,
  AppServiceNodeBinding,
  AppTargetNodeConflictPreview,
  ClashRuleImportBatchResult,
  ContainerHostActionMode,
  ContainerHostChangePreview,
  DeletedProfileCleanupResult,
  EffectiveSplitResolution,
  ManualPresetConfirmationPreview,
  PendingAppNoteRecord,
  PreSafePlanScopeSnapshot,
  SelectablePresetAppItem,
  SplitAppItem,
  SplitEditableSnapshot,
  SplitMutationResult
} from '../core/SplitTunnelStore';
import { SubscriptionAutoRefreshCoordinator } from '../core/SubscriptionAutoRefreshCoordinator';
import type { AutoRefreshDueCandidate } from '../core/SubscriptionAutoRefreshCoordinator';
import { TrafficHistoryStore } from '../core/TrafficHistoryStore';
import type { TrafficPeriodView } from '../core/TrafficHistoryStore';
import type { TrafficRateSample } from '../core/TrafficRateTracker';
import { WidgetAndLiveViewAdapter } from '../core/WidgetAndLiveViewAdapter';
import type {
  DesktopWidgetCardData,
  FormBindingPayload,
  LiveViewStatusPayload,
  QuickSurfaceCapabilityState
} from '../core/WidgetAndLiveViewAdapter';
import type { ContainerHostId, ContainerHostRoutingMode } from '../core/ContainerHostPreset';
import type { ProbedAppPresenceItem, SingleAppProbeResult } from '../core/HarmonyNativeAppProbeCatalog';
import { HarmonyAppVisibilityService } from '../services/HarmonyAppVisibilityService';
import type { AppDiscoveryReport } from '../services/HarmonyAppVisibilityService';
import { HarmonyAssetVaultBackend } from '../services/HarmonyAssetVaultBackend';
import { HarmonyBackupFileService } from '../services/HarmonyBackupFileService';
import type { BackupFileReadResult, BackupFileSaveResult } from '../services/HarmonyBackupFileService';
import { HarmonyCryptoBackupBackend } from '../services/HarmonyCryptoBackupBackend';
import { HarmonyQuickSurfaceService } from '../services/HarmonyQuickSurfaceService';
import { ProfileLatencyService } from '../services/ProfileLatencyService';
import { QrScanService } from '../services/QrScanService';
import { HarmonySha256Hasher, RawfileRulePackLoader } from '../services/RawfileRulePackLoader';
import { SandboxFileStorageBackend } from '../services/SandboxFileStorageBackend';
import { SubscriptionFetchService } from '../services/SubscriptionFetchService';
import { SystemProbeService } from '../services/SystemProbeService';
import { DiagnosticsLogView } from '../ui/DiagnosticsLogView';
import { HomeTabView } from '../ui/HomeTabView';
import { ProfilesTabView } from '../ui/ProfilesTabView';
import { SettingsTabView } from '../ui/SettingsTabView';
import { SplitTunnelTabView } from '../ui/SplitTunnelTabView';
import { ClientFormatters, ThemeColors } from '../ui/ThemeTokens';
import type { ThemePalette } from '../ui/ThemeTokens';
import { TrafficStatsView } from '../ui/TrafficStatsView';

type ActiveSubPage = 'none' | 'traffic_stats' | 'diagnostics_log';

interface PendingSubscriptionRefresh {
  previewToken: number;
  sourceId: string;
  sourceRevision: number;
  requireAutoRefreshEnabled: boolean;
  subName: string;
  savedUrl: string;
  selectedProfileIdAtPreview: string;
  profileIdsSnapshotHash: string;
  diffSignature: string;
  candidates: Array<ParsedProfileCandidate>;
  diff: SubscriptionRefreshDiff;
  quotaInfo?: SubscriptionQuotaInfo;
}

@Entry
@Component
struct Index {
  // Navigation state: 0=首页, 1=配置, 2=分流, 3=设置
  @State private activeTab: number = 0;
  @State private subPage: ActiveSubPage = 'none';
  @StorageProp('systemIsDarkMode') @Watch('onSystemThemeChanged') private systemIsDarkMode: boolean = true;
  @StorageProp('linkflowSystemLanguageTag') @Watch('onSystemConfigChanged') private systemLanguageTag: string = 'zh-Hans-CN';
  @StorageProp('linkflowSystemFontScale') @Watch('onSystemConfigChanged') private systemFontScale: number = 1.0;
  @StorageProp('linkflowBottomAvoidVp') @Watch('onWindowMetricsChanged') private bottomAvoidVp: number = 0;
  @StorageProp('linkflowWindowWidthVp') @Watch('onWindowMetricsChanged') private windowWidthVp: number = 360;
  @StorageProp('linkflowWindowHeightVp') @Watch('onWindowMetricsChanged') private windowHeightVp: number = 780;

  // Connection & Runtime State (strictly bound to ConnectionController + VPN Extension)
  @State private connState: ConnectionState = ConnectionState.DISCONNECTED;
  @State private isVerifyingConnection: boolean = false;
  @State private isReattachTimedOut: boolean = false;
  @State private verifyingConnectionDetail: string = '';
  @State private verificationStage: ConnectionVerificationStage = 'DISCONNECTED';
  @State private verificationDetail: string = '';
  @State private connectedDurationMs: number = 0;
  @State private hasTrafficData: boolean = false;
  @State private rxBytes: number = 0;
  @State private txBytes: number = 0;
  @State private rxRateBps: number = 0;
  @State private txRateBps: number = 0;
  @State private isPhysicalOnline: boolean = true;
  @State private isBusy: boolean = false;
  @State private isStoppingBusy: boolean = false;
  @State private isSwitchingProfile: boolean = false;
  @State private isDeletingBusy: boolean = false;
  @State private isFetchingSubscription: boolean = false;
  @State private isScanningQr: boolean = false;
  private osCheckInFlight: boolean = false;

  // User Feedback Banner on Home
  @State private homeFeedbackMessage: string = '';
  @State private homeFeedbackIsError: boolean = false;
  @State private homeFeedbackActionLabel: string = '';
  private homeFeedbackActionKind: string = '';
  @State private homeFeedbackSecondaryActionLabel: string = '';
  private homeFeedbackSecondaryActionKind: string = '';

  // Profiles State (totalProfileCount & allSavedNodes are ALWAYS unfiltered so search never breaks Home or per-app node picker!)
  @State private profiles: Array<StoredProfileMeta> = [];
  @State private allSavedNodes: Array<StoredProfileMeta> = [];
  @State private quickSwitchProfiles: Array<StoredProfileMeta> = [];
  @State private totalProfileCount: number = 0;
  @State private subscriptions: Array<StoredSubscriptionMeta> = [];
  @State private selectedProfileId: string = '';
  @State private activeProfileName: string = '';
  @State private activeProfileMetaLine: string = '';
  @State private profileSearchQuery: string = '';
  @State private profileSortMode: ProfileSortMode = 'recent';
  @State private profileAvailableOnly: boolean = false;
  @State private checkingLatencyProfileId: string = '';
  @State private batchLatencyRunning: boolean = false;
  @State private batchLatencyProgressText: string = '';
  private activeBatchLatencyUiToken: number = 0;
  private activeSingleLatencyUiToken: number = 0;
  @State private showImportModal: boolean = false;
  @State private pendingRefreshDiff: SubscriptionRefreshDiff | null = null;
  @State private pendingRefreshAffectedApps: Array<string> = [];
  private pendingRefreshPayload: PendingSubscriptionRefresh | null = null;
  private subscriptionPreviewToken: number = 0;
  private pendingRefreshFromAutoCheck: boolean = false;
  @State private profileBannerText: string = '';
  @State private profileBannerIsError: boolean = false;
  @State private existingDedupHashes: Array<string> = [];
  @State private existingDirectDomainsUi: Array<string> = [];
  @State private existingProxyDomainsUi: Array<string> = [];
  @State private existingDirectExactDomainsUi: Array<string> = [];
  @State private existingProxyExactDomainsUi: Array<string> = [];
  @State private quickSurfaceStatusText: string = '已就绪（桌面卡片/实况窗待真机验证，不可用时自动退回标准通知）';
  @State private backupBusy: boolean = false;
  @State private backupExportSummaryText: string = '';
  @State private backupStatusText: string = '';
  @State private backupStatusIsError: boolean = false;
  @State private backupRestorePreview: BackupRestorePreviewResult | null = null;
  @State private layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  private readonly batchLatencyCoordinator: BatchLatencyTestCoordinator = new BatchLatencyTestCoordinator(3);
  private readonly autoRefreshCoordinator: SubscriptionAutoRefreshCoordinator = new SubscriptionAutoRefreshCoordinator();
  private readonly backupService: EncryptedBackupService = new EncryptedBackupService(new HarmonyCryptoBackupBackend());
  private readonly quickSurfaceService: HarmonyQuickSurfaceService = new HarmonyQuickSurfaceService();
  private quickSurfaceCap: QuickSurfaceCapabilityState = WidgetAndLiveViewAdapter.createDefaultCapabilities();

  // Split-Tunnel & Smart Routing State (no 6-category toggle cards; background-indexed search + exceptions)
  @State private splitShowAdvancedPage: boolean = false;
  @State private splitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @State private splitRoutingPolicy: RoutingFallbackPolicy = 'overseas_proxy';
  @State private splitAllApps: Array<SplitAppItem> = [];
  @State private splitPriorityApps: Array<AppSearchResultItem> = [];
  @State private splitQuickShortcuts: Array<AppSearchResultItem> = [];
  @State private splitMoreCommonApps: Array<AppSearchResultItem> = [];
  @State private splitCatalogSearchResults: Array<AppSearchResultItem> = [];
  @State private splitAppExceptions: Array<AppExceptionRecord> = [];
  @State private splitPendingAppNotes: Array<PendingAppNoteRecord> = [];
  @State private splitSuggestionDraftPreview: string = '';
  @State private isReconnectingApply: boolean = false;
  @State private scopeSyncStatus: ScopeSyncStatus = {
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
  @State private activePlainSummary: PlainSplitSummary = {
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
  @State private draftPlainSummary: PlainSplitSummary = {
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
  @State private pendingChangePreview: PendingChangePreview = {
    hasPendingChanges: false,
    previousStateLine: '',
    nextImpactLine: '',
    diffBullets: [],
    canReconnectApply: false,
    canRevertDraft: false
  };
  @State private pendingContainerActionPreview: ContainerHostChangePreview | null = null;
  @State private pendingSharedNodeConflict: AppTargetNodeConflictPreview | null = null;
  private pendingSharedNodeTargetUpdatedAtMs: number = 0;
  @State private preSafePlanSnapshot: PreSafePlanScopeSnapshot | null = null;
  @State private preSafePlanPreview: PreSafePlanRestorePreview = {
    available: false,
    reasonAppStableId: '',
    reasonAppName: '',
    currentModeLine: '',
    previousModeLine: '',
    differenceSummary: '',
    impactNote: '',
    requiresScopeConfirmationHint: false
  };
  @State private expansionImpactLines: Array<string> = [];
  private currentCatalogQuery: string = '';
  private appliedSplitSnapshot: SplitEditableSnapshot | null = null;
  private appliedSplitResolution: EffectiveSplitResolution | null = null;
  @State private activeRouteScope: RoutePredictionScopeInput | null = null;
  @State private activeScopeAvailability: ActiveScopeAvailability = 'disconnected';
  @State private activePrimaryProfileId: string = '';
  @State private rulePackContext: LocalRouteRulePackContext | null = null;
  @State private activeRulePackContext: LocalRouteRulePackContext | null = null;
  @State private activeServiceGroupsDoc: ServiceGroupsDocument | null = null;
  private cachedRulePackContextKey: string = '';
  private cachedRulePackContext: LocalRouteRulePackContext | null = null;
  private lastPlainSplitSyncKey: string = '';
  private lastActiveRouteScopeKey: string = '';
  private runtimeSyncGeneration: number = 0;
  @State private ipv6CoverageState: Ipv6TunnelCoverageState = 'disabled_ipv4_only';
  @State private ipv6CoverageNote: string = '';
  @State private serviceGroupsDoc: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups();
  @State private rulePackStatus: RulePackStatus = {
    ready: true,
    source: 'builtin_fallback',
    activeVersion: 'builtin-fallback',
    backupVersion: '',
    hasRollbackBackup: false,
    verifiedSha256: false,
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
  @State private api26DisclosureText: string = HarmonyAppVisibilityService.API26_BOUNDARY_DISCLOSURE_ZH;
  @State private splitDetectedNativeAppNames: Array<string> = [];
  @State private splitProbedPresenceItems: Array<ProbedAppPresenceItem> = [];
  @State private splitProxiedInstalledApps: Array<ProxiedInstalledAppRow> = [];
  @State private preferredContainerHosts: Array<ContainerHostId> = [];
  @State private preferredContainerServiceIds: Array<string> = [];
  @State private isRefreshingAppDiscovery: boolean = false;
  @State private discoveryLastUpdatedAtMs: number = 0;
  @State private discoveryVendorManifestNoteZh: string = '';
  @State private selectablePresetApps: Array<SelectablePresetAppItem> = [];
  @State private selectedPresetApps: Array<SelectablePresetAppItem> = [];
  @State private easyAbroadChecked: boolean = false;
  @State private droiTongChecked: boolean = false;
  @State private hasManualRevertSnapshot: boolean = false;
  @State private appliedTrustedApplications: Array<string> = [];
  @State private appliedSplitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @State private appliedBlockedApplications: Array<string> = [];
  private currentPresetPickerQuery: string = '';
  @State private manualConfirmationPreview: ManualPresetConfirmationPreview = {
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
  @State private splitResolution: EffectiveSplitResolution = {
    valid: true,
    mode: SplitTunnelMode.ALLOW_LIST,
    trustedApplications: [DEFAULT_CONSERVATIVE_BUNDLE],
    blockedApplications: [],
    routingPolicy: 'overseas_proxy',
    enabledServiceIds: [],
    effectiveServiceIds: [],
    userDirectDomains: [],
    userProxyDomains: [],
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
  @State private splitFeedbackText: string = '';
  @State private splitFeedbackError: boolean = false;

  // Traffic Stats State (Screen 4)
  @State private statsPeriodKind: 'daily' | 'weekly' = 'daily';
  @State private statsAnchorMs: number = Date.now();
  @State private statsPeriodView: TrafficPeriodView = {
    periodKind: 'daily',
    titleLabel: '',
    hasData: false,
    totalRxBytes: 0,
    totalTxBytes: 0,
    totalDurationMs: 0,
    points: [],
    sessions: []
  };

  // Settings & Diagnostics State (Screens 5 & 6)
  @State private settingsSnap: AppSettingsDocument = AppSettingsStore.createDefaults();
  @State private serviceStatusText: string = '空闲待命';
  @State private serviceStatusHealthy: boolean = true;
  @State private authStatusText: string = '待首次授权';
  @State private authStatusGranted: boolean = false;
  @State private powerModeStatusText: string = '正常模式';
  @State private notificationStatusText: string = '等待连接发布状态卡片';
  @State private isDebugBuild: boolean = false;
  @State private appVersionDisplay: string = '版本未获取';
  @State private settingsFeedbackText: string = '';
  @State private logEvents: Array<ProbeEvent> = [];
  @State private exportedReportPath: string = '';
  @State private exportedPreviewJson: string = '';

  // Core Services & Stores
  private probeService: SystemProbeService | null = null;
  private controller: ConnectionController | null = null;
  private profileStore: ProfileStore | null = null;
  private splitStore: SplitTunnelStore | null = null;
  private rulePackManager: RulePackManager | null = null;
  private trafficStore: TrafficHistoryStore | null = null;
  private settingsStore: AppSettingsStore | null = null;
  @State private uiVisible: boolean = true;
  @State private isScreenActiveUi: boolean = true;
  private readonly fgRefreshScheduler: PowerDrivenRefreshScheduler = new PowerDrivenRefreshScheduler();
  private lastPowerSnap: PowerSnapshot | null = null;
  private hasBackgroundedSinceDiscovery: boolean = false;
  private lastOsCheckCompletedAtMs: number = 0;
  private lastPresetSyncKey: string = '';

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const svc: SystemProbeService = new SystemProbeService(ctx);
    this.probeService = svc;
    this.isDebugBuild = svc.isDebugBuild();
    this.appVersionDisplay = svc.getInstalledVersionDisplay();

    const fileBackend: SandboxFileStorageBackend = new SandboxFileStorageBackend(svc.getFilesDir());
    const vaultBackend: HarmonyAssetVaultBackend = new HarmonyAssetVaultBackend();
    const vault: SecureCredentialVault = new SecureCredentialVault(vaultBackend);

    const bundledRules: RulePackBundleInput | null = RawfileRulePackLoader.loadBundledBaseline(ctx);
    const shaHasher: HarmonySha256Hasher = new HarmonySha256Hasher();
    this.rulePackManager = new RulePackManager(
      fileBackend,
      shaHasher,
      fileBackend.getBaseDir(),
      bundledRules
    );
    this.rulePackStatus = this.rulePackManager.getStatus();
    this.serviceGroupsDoc = this.rulePackManager.getServiceGroups();

    this.profileStore = new ProfileStore(fileBackend, vault);
    this.splitStore = new SplitTunnelStore(fileBackend, this.serviceGroupsDoc);
    this.refreshDeviceAppDiscovery();

    this.trafficStore = new TrafficHistoryStore(fileBackend);
    this.settingsStore = new AppSettingsStore(fileBackend);
    this.settingsSnap = this.settingsStore.getSnapshot();
    EntryAbility.applyThemePreference(this.settingsSnap.themePreference, this.systemIsDarkMode);

    const ctrl: ConnectionController = new ConnectionController(svc);
    this.controller = ctrl;
    ctrl.attachTrafficHistoryStore(this.trafficStore);
    ctrl.attachRulePackManager(this.rulePackManager);
    ctrl.setAllowBackgroundRun(this.settingsSnap.allowBackgroundRun);
    ctrl.setLowPowerMode(this.settingsSnap.lowPowerModeEnabled);
    ctrl.setAutoReconnectEnabled(this.settingsSnap.autoReconnectOnNetworkSwitch);
    ctrl.setAllowFreeOsMemoryOnDrop(this.settingsSnap.allowFreeOsMemoryOnDrop);
    ctrl.setDisplayLocale(this.getResolvedLocale());
    this.recomputeLayoutMetrics();

    ctrl.setOnStatePushHook(() => {
      if (this.uiVisible) {
        this.syncRuntimeAndRefreshUi(true);
      } else {
        this.syncBackgroundQuickSurfaceFromController(false, true);
      }
    });

    const lastExit: string | undefined = AppStorage.get<string>('linkflowLastExitSummary');
    if (lastExit !== undefined && lastExit.length > 0) {
      ctrl.setLastExitSummary(lastExit);
    }

    svc.startNetworkMonitor();
    svc.startPowerAndThermalMonitor((snap: PowerSnapshot) => {
      this.lastPowerSnap = snap;
      this.isScreenActiveUi = snap.isScreenActive;
      this.powerModeStatusText = ClientFormatters.powerModeLabel(snap.powerMode);
      if (this.controller !== null) {
        this.controller.onPowerSampled(snap, this.uiVisible);
      }
      this.ensureForegroundDisplayTimerState();
    });
    this.lastPowerSnap = svc.samplePowerAndDevice();
    this.isScreenActiveUi = this.lastPowerSnap.isScreenActive;
    this.powerModeStatusText = ClientFormatters.powerModeLabel(this.lastPowerSnap.powerMode);
    ctrl.onPowerSampled(this.lastPowerSnap, true);

    // Re-attach cleanly if VPN Extension is already active across UI restart (verifies with OS before claiming CONNECTED)
    ctrl.reattachFromRuntimeIfActive();
    this.refreshProfilesView();
    this.refreshSplitView();
    this.refreshTrafficStatsView();
    this.syncRuntimeAndRefreshUi();
    void this.refreshWithOsCheck();
    void this.refreshQuickSurfaceCapabilities();
    this.consumePendingNotificationAction();
  }

  /**
   * Lawfully refreshes local app-entry visibility via declared module.json5 querySchemes:
   * shows cached snapshot first, runs asynchronously in batches, deduplicates overlapping calls,
   * cancels stale results on hide/disappear, and NEVER polls in the background or launches other apps.
   */
  private refreshDeviceAppDiscovery(forceManual: boolean = false): void {
    if (this.splitStore === null) {
      return;
    }
    const cached: AppDiscoveryReport | null = HarmonyAppVisibilityService.getCachedReport();
    if (cached !== null && this.splitProbedPresenceItems.length === 0) {
      this.applyDiscoveryReport(cached);
    }
    this.isRefreshingAppDiscovery = true;
    void HarmonyAppVisibilityService.discoverLocalCapabilityAsync(forceManual).then(
      (discovery: AppDiscoveryReport | null) => {
        this.isRefreshingAppDiscovery = false;
        if (discovery === null || this.splitStore === null) {
          return;
        }
        this.applyDiscoveryReport(discovery);
        if (this.activeTab === 2) {
          this.refreshSplitView();
        }
      }
    ).catch(() => {
      this.isRefreshingAppDiscovery = false;
    });
  }

  private applyDiscoveryReport(discovery: AppDiscoveryReport): void {
    if (this.splitStore === null) {
      return;
    }
    this.api26DisclosureText = discovery.api26BoundaryDisclosureZh;
    this.splitDetectedNativeAppNames = discovery.detectedAppNames.slice();
    this.splitProbedPresenceItems = discovery.probedPresenceItems.slice();
    this.discoveryLastUpdatedAtMs = discovery.probedAtMs;
    this.discoveryVendorManifestNoteZh = typeof discovery.vendorManifestNoteZh === 'string'
      ? discovery.vendorManifestNoteZh
      : '';
    this.splitStore.setDiscoveredNativeApps(discovery.discoveredApps);
    const selfBundle: string = this.probeService !== null ? this.probeService.getSelfBundleName() : '';
    this.splitStore.mergeDetectedNativeIdentities(discovery.verifiedIdentities, selfBundle);
  }

  /**
   * Hardware/gesture back handling: prioritizes closing open modals & secondary subpages
   * before returning to the Home tab or letting the system exit the page.
   */
  onBackPress(): boolean {
    if (this.showImportModal) {
      this.showImportModal = false;
      EntryAbility.setWindowPrivacyMode(false);
      return true;
    }
    if (this.pendingRefreshDiff !== null) {
      this.handleCancelSubscriptionRefresh();
      return true;
    }
    if (this.subPage !== 'none') {
      this.subPage = 'none';
      return true;
    }
    if (this.activeTab === 2 && this.splitShowAdvancedPage) {
      this.splitShowAdvancedPage = false;
      return true;
    }
    if (this.activeTab !== 0) {
      this.activeTab = 0;
      this.syncRuntimeAndRefreshUi();
      return true;
    }
    return false;
  }

  onPageShow(): void {
    this.uiVisible = true;
    const returningFromBackground: boolean = this.hasBackgroundedSinceDiscovery;
    this.hasBackgroundedSinceDiscovery = false;
    if (returningFromBackground) {
      HarmonyAppVisibilityService.invalidateAutoRefreshCooldown();
      this.quickSurfaceService.invalidateFormCache();
      this.lastOsCheckCompletedAtMs = 0;
    }
    if (!this.showImportModal) {
      EntryAbility.setWindowPrivacyMode(false);
    }
    if (this.probeService !== null) {
      this.lastPowerSnap = this.probeService.samplePowerAndDevice();
      this.isScreenActiveUi = this.lastPowerSnap.isScreenActive;
      this.powerModeStatusText = ClientFormatters.powerModeLabel(this.lastPowerSnap.powerMode);
    }
    this.refreshDeviceAppDiscovery(false);
    if (this.activeTab === 2) {
      this.refreshSplitView();
    }
    if (this.controller !== null) {
      this.controller.onVisibilityChanged(true, this.lastPowerSnap);
      this.controller.beginForegroundReverificationIfStale();
      this.controller.reattachFromRuntimeIfActive();
    }
    this.syncRuntimeAndRefreshUi();
    void this.refreshWithOsCheck(returningFromBackground);
    void this.refreshQuickSurfaceCapabilities();
    this.consumePendingNotificationAction();
    this.startForegroundDisplayTimer();
    void this.checkDueSubscriptionsInForeground();
  }

  onPageHide(): void {
    this.uiVisible = false;
    this.hasBackgroundedSinceDiscovery = true;
    this.stopForegroundDisplayTimer();
    this.cancelActiveBatchLatencyTest('page_hidden');
    this.autoRefreshCoordinator.cancelAll();
    HarmonyAppVisibilityService.cancelPendingRefresh();
    this.isRefreshingAppDiscovery = false;
    if (this.showImportModal) {
      // Keep window privacy mode ON during backgrounding so task-switcher snapshot stays protected
      // while closing the modal immediately wipes sensitive draft inputs via @Watch.
      EntryAbility.setWindowPrivacyMode(true);
      this.showImportModal = false;
    } else {
      EntryAbility.setWindowPrivacyMode(false);
    }
    if (this.trafficStore !== null) {
      this.trafficStore.flush(Date.now());
    }
    if (this.controller !== null) {
      this.controller.onVisibilityChanged(false, this.lastPowerSnap);
      this.syncBackgroundQuickSurfaceFromController(false);
    }
  }

  aboutToDisappear(): void {
    this.uiVisible = false;
    this.stopForegroundDisplayTimer();
    this.cancelActiveBatchLatencyTest('page_disappear');
    this.autoRefreshCoordinator.cancelAll();
    HarmonyAppVisibilityService.cancelPendingRefresh();
    this.isRefreshingAppDiscovery = false;
    EntryAbility.setWindowPrivacyMode(false);
    if (this.trafficStore !== null) {
      this.trafficStore.flush(Date.now());
    }
    if (this.controller !== null) {
      this.controller.dispose();
      this.controller = null;
    }
    if (this.probeService !== null) {
      this.probeService.dispose();
      this.probeService = null;
    }
  }

  private shouldRunForegroundDisplayTimer(): boolean {
    if (!this.uiVisible) {
      return false;
    }
    if (this.lastPowerSnap !== null && !this.lastPowerSnap.isScreenActive) {
      return false;
    }
    if (this.isVerifyingConnection || this.isBusy || this.isStoppingBusy) {
      return true;
    }
    const sessionActive: boolean =
      this.connState === ConnectionState.CONNECTED ||
      this.connState === ConnectionState.CONNECTING ||
      this.connState === ConnectionState.RETRYING ||
      this.connState === ConnectionState.DISCONNECTING;
    if (!sessionActive) {
      return false;
    }
    // Only poll foreground telemetry on screens displaying live duration/speed/stats;
    // static tabs (Profiles / Split / Settings) and static subpages stay purely event-driven.
    return (this.activeTab === 0 && this.subPage === 'none') || this.subPage === 'traffic_stats';
  }

  private ensureForegroundDisplayTimerState(): void {
    const screenActive: boolean = this.lastPowerSnap === null || this.lastPowerSnap.isScreenActive;
    const isLiveTelemetryScreen: boolean = (this.activeTab === 0 && this.subPage === 'none') || this.subPage === 'traffic_stats';
    const policyUiIntervalMs: number = this.controller !== null
      ? this.controller.getActivePowerPolicyDecision().uiRefreshIntervalMs
      : (this.settingsSnap.lowPowerModeEnabled ? 5000 : 3000);
    this.fgRefreshScheduler.reconcile(
      {
        uiVisible: this.uiVisible,
        isScreenActive: screenActive,
        isLiveTelemetryScreen: isLiveTelemetryScreen,
        connectionState: this.connState,
        isVerifyingConnection: this.isVerifyingConnection,
        isBusy: this.isBusy,
        isStoppingBusy: this.isStoppingBusy,
        policyUiRefreshIntervalMs: policyUiIntervalMs
      },
      () => {
        this.consumePendingNotificationAction();
        this.syncRuntimeAndRefreshUi();
      }
    );
  }

  private startForegroundDisplayTimer(): void {
    this.ensureForegroundDisplayTimerState();
  }

  private stopForegroundDisplayTimer(): void {
    this.fgRefreshScheduler.stop();
  }

  private consumePendingNotificationAction(): void {
    const action: string | undefined = AppStorage.get<string>('linkflowPendingNotificationAction');
    if (action !== undefined && action.length > 0) {
      AppStorage.setOrCreate<string>('linkflowPendingNotificationAction', '');
      if (action === 'disconnect' || action === 'reconnect') {
        void this.handleQuickSurfaceAction(action);
        return;
      }
    }

    const widgetAction: string | undefined = AppStorage.get<string>('linkflowPendingWidgetAction');
    if (widgetAction === undefined || widgetAction.length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>('linkflowPendingWidgetAction', '');
    if (widgetAction === 'open_app') {
      this.activeTab = 0;
      this.subPage = 'none';
      return;
    }
    if (widgetAction === 'disconnect' || widgetAction === 'reconnect' || widgetAction === 'connect') {
      void this.handleQuickSurfaceAction(widgetAction);
    }
  }

  /**
   * Unified handler for desktop widget & notification quick actions (`connect`, `reconnect`, `disconnect`).
   * - On cold start (when controller.lastProfile is null), reconnect & connect BOTH route through
   *   the shared Home connection flow reading persisted selected profile + latest confirmed split scope,
   *   surfacing actionable guidance if profile is missing, scope requires confirmation, or auth is needed.
   * - Always awaits old session teardown before reconnecting and forces widget cleanup on disconnect.
   */
  private async handleQuickSurfaceAction(action: 'connect' | 'reconnect' | 'disconnect'): Promise<void> {
    this.activeTab = 0;
    this.subPage = 'none';
    if (this.controller === null) {
      return;
    }

    if (action === 'disconnect') {
      if (this.isStoppingBusy) {
        return;
      }
      this.isStoppingBusy = true;
      try {
        await this.controller.handleNotificationAction('disconnect');
        this.syncRuntimeAndRefreshUi();
        this.updateQuickSurfaceStatusText(true);
      } finally {
        this.isStoppingBusy = false;
      }
      return;
    }

    if (action === 'connect') {
      if (
        !this.isBusy &&
        !this.isStoppingBusy &&
        !this.isVerifyingConnection &&
        (this.connState === ConnectionState.DISCONNECTED ||
          this.connState === ConnectionState.FAILED ||
          this.connState === ConnectionState.ACTION_REQUIRED)
      ) {
        await this.handleToggleConnection();
        this.updateQuickSurfaceStatusText(true);
      }
      return;
    }

    // action === 'reconnect': MUST go through the unified stop-confirmed rebuild gate!
    // Never start a new session until the old session is confirmed disconnected for the same
    // (stopGeneration, ctrlGeneration, requestId); stop failure/timeout/manual cancel aborts cleanly.
    if (this.isBusy || this.isStoppingBusy) {
      return;
    }
    if (this.isVerifyingConnection || this.isReattachTimedOut) {
      this.isStoppingBusy = true;
      try {
        await this.controller.safeResetUnverifiedSession('quick_surface_reconnect_reset');
        this.syncRuntimeAndRefreshUi();
        if (this.connState !== ConnectionState.DISCONNECTED) {
          this.setHomeFeedback('旧连接尚未确认断开，已取消快捷重连，请稍后手动重试。', true);
          this.updateQuickSurfaceStatusText(true);
          return;
        }
      } finally {
        this.isStoppingBusy = false;
      }
      await this.handleToggleConnection();
      this.updateQuickSurfaceStatusText(true);
      return;
    }

    const ctrl: ConnectionController = this.controller;
    let inReconnectRequestCall: boolean = true;
    let deferredLaunchPending: boolean = false;
    let launchedOnce: boolean = false;
    const triggerReconnectLaunchOnce = (): void => {
      if (launchedOnce) {
        return;
      }
      this.syncRuntimeAndRefreshUi();
      if (
        this.isBusy ||
        this.isStoppingBusy ||
        ctrl.isManuallyStoppedOrRevoked() ||
        (this.connState !== ConnectionState.DISCONNECTED &&
          this.connState !== ConnectionState.FAILED &&
          this.connState !== ConnectionState.ACTION_REQUIRED)
      ) {
        return;
      }
      launchedOnce = true;
      void this.handleToggleConnection().then(() => {
        this.updateQuickSurfaceStatusText(true);
      });
    };

    this.isStoppingBusy = true;
    try {
      await ctrl.requestExternalConfirmedReconnect('widget_reconnect', 'widget_reconnect', () => {
        // Invoked AT MOST ONCE after old session stop is confirmed (immediately or via delayed StopVerifier).
        // When invoked synchronously while isStoppingBusy=true, defer until after finally releases the guard.
        if (inReconnectRequestCall) {
          deferredLaunchPending = true;
          return;
        }
        triggerReconnectLaunchOnce();
      });
      this.syncRuntimeAndRefreshUi();
      if (!deferredLaunchPending && ctrl.hasPendingConfirmedRebuild()) {
        this.setHomeFeedback('正在等待旧隧道确认释放，释放完成后将自动重新连接（期间可点击断开取消）。', false);
      }
      this.updateQuickSurfaceStatusText(true);
    } finally {
      inReconnectRequestCall = false;
      this.isStoppingBusy = false;
    }

    if (deferredLaunchPending) {
      triggerReconnectLaunchOnce();
    }
  }

  private async refreshWithOsCheck(force: boolean = false): Promise<void> {
    if (this.osCheckInFlight) {
      return;
    }
    const nowMs: number = Date.now();
    if (!force && this.lastOsCheckCompletedAtMs > 0 && (nowMs - this.lastOsCheckCompletedAtMs) < 1200) {
      return;
    }
    this.osCheckInFlight = true;
    try {
      if (this.probeService !== null) {
        await this.probeService.refreshSnapshotWithSystemCheck();
      }
      const seqBeforeReverify: number = this.runtimeSyncGeneration;
      if (this.controller !== null) {
        await this.controller.reverifyPendingStopNow();
      }
      this.lastOsCheckCompletedAtMs = Date.now();
      // If reverifyPendingStopNow() already pushed a freshly synced UI refresh via onStatePushHook,
      // avoid executing a redundant second full runtime sync for the exact same OS check cycle.
      if (this.runtimeSyncGeneration === seqBeforeReverify) {
        this.syncRuntimeAndRefreshUi(false);
      }
    } finally {
      this.osCheckInFlight = false;
    }
  }

  private syncRuntimeAndRefreshUi(fromPushHook: boolean = false): void {
    if (this.controller === null || this.probeService === null) {
      return;
    }
    this.runtimeSyncGeneration += 1;
    const smSnap: ConnectionStateSnapshot = this.controller.syncOrReadStateForUi(fromPushHook);
    const vpnSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
    const evidence: LayeredConnectionEvidence = this.controller.getLayeredEvidence();
    const rates: TrafficRateSample = this.controller.getLatestTrafficRate();
    const tel = this.controller.getTelemetrySnapshot();
    const notif = this.controller.getNotificationStatus();

    const verifyingReattach: boolean = this.controller.isReattachVerificationPending();
    const reattachTimedOut: boolean = this.controller.isReattachVerificationTimedOut();
    this.connState = smSnap.state;
    this.isVerifyingConnection = verifyingReattach;
    this.isReattachTimedOut = reattachTimedOut;
    this.verifyingConnectionDetail = this.controller.getReattachVerificationNote();
    this.verificationStage = verifyingReattach ? 'VERIFYING' : evidence.healthAssessment.verificationStage;
    this.verificationDetail = verifyingReattach
      ? (this.verifyingConnectionDetail.length > 0 ? this.verifyingConnectionDetail : '正在核对系统连接状态…')
      : evidence.healthAssessment.summary;
    this.isPhysicalOnline = this.controller.isPhysicalNetworkAvailable();
    const isVerifiedConnected: boolean = !verifyingReattach && smSnap.state === ConnectionState.CONNECTED;
    this.connectedDurationMs = isVerifiedConnected
      ? tel.continuousTunnelUptimeMs
      : 0;

    const hasCoreMetrics: boolean = tel.latestCoreMetrics !== null;
    this.hasTrafficData = !verifyingReattach && hasCoreMetrics && (isVerifiedConnected || rates.rxBytes > 0 || rates.txBytes > 0);
    this.rxBytes = verifyingReattach ? 0 : rates.rxBytes;
    this.txBytes = verifyingReattach ? 0 : rates.txBytes;
    this.rxRateBps = isVerifiedConnected ? rates.rxRateBps : 0;
    this.txRateBps = isVerifiedConnected ? rates.txRateBps : 0;

    // Update truthful diagnostic summary for Screen 5
    if (verifyingReattach) {
      this.serviceStatusText = '正在核对连接';
      this.serviceStatusHealthy = true;
    } else if (reattachTimedOut) {
      this.serviceStatusText = '核对超时未确认';
      this.serviceStatusHealthy = false;
    } else if (smSnap.state === ConnectionState.CONNECTED) {
      this.serviceStatusText = evidence.singBoxCore.running ? '运行中' : '状态同步中';
      this.serviceStatusHealthy = evidence.singBoxCore.running;
    } else if (smSnap.state === ConnectionState.CONNECTING || smSnap.state === ConnectionState.RETRYING) {
      this.serviceStatusText = '建立/恢复中';
      this.serviceStatusHealthy = true;
    } else if (smSnap.state === ConnectionState.FAILED || smSnap.state === ConnectionState.ACTION_REQUIRED) {
      this.serviceStatusText = '异常需检查';
      this.serviceStatusHealthy = false;
    } else {
      this.serviceStatusText = '空闲待命';
      this.serviceStatusHealthy = true;
    }

    if (vpnSnap.phase === Stage1ProbePhase.AUTH_DENIED || smSnap.errorCode === 'AUTH_DENIED') {
      this.authStatusText = '已拒绝授权';
      this.authStatusGranted = false;
    } else if (vpnSnap.authorizationGranted === true || smSnap.state === ConnectionState.CONNECTED) {
      this.authStatusText = '已授权';
      this.authStatusGranted = true;
    } else {
      this.authStatusText = '待首次授权';
      this.authStatusGranted = false;
    }

    if (notif.active) {
      this.notificationStatusText = '已发布（支持断开/重连）';
    } else if (!notif.permissionGranted) {
      this.notificationStatusText = '未授通知权限（已降级）';
    } else {
      this.notificationStatusText = '空闲未发布';
    }

    // Surface clear user-facing feedback on auth denial, revocation, timeout, or failure (raw technical codes stay in diagnostics log)
    if (reattachTimedOut && smSnap.state === ConnectionState.ACTION_REQUIRED) {
      const timeoutMsg: string = smSnap.errorMessage.length > 0
        ? smSnap.errorMessage
        : '多次核对仍无法确认系统 VPN 状态，暂未标记为已连接。可点击重新核对或安全断开重置。';
      this.setHomeFeedback(
        timeoutMsg,
        true,
        '重新核对',
        'reverify_connection',
        '安全断开',
        'safe_disconnect'
      );
    } else if (smSnap.state === ConnectionState.ACTION_REQUIRED && smSnap.errorCode === 'ERR_RECONNECT_CONTEXT_MISSING') {
      this.setHomeFeedback(smSnap.errorMessage, true, '安全断开', 'safe_disconnect');
    } else if (smSnap.state === ConnectionState.ACTION_REQUIRED && smSnap.errorMessage.length > 0) {
      this.setHomeFeedback(smSnap.errorMessage, true, smSnap.errorCode === 'ERR_SCOPE_CONFIRMATION_REQUIRED' ? '前往应用分流确认' : '重新连接', smSnap.errorCode === 'ERR_SCOPE_CONFIRMATION_REQUIRED' ? 'open_split' : 'retry_connect');
    } else if (smSnap.state === ConnectionState.FAILED && smSnap.errorMessage.length > 0) {
      this.setHomeFeedback(smSnap.errorMessage, true, '重新连接', 'retry_connect');
    } else if (
      (smSnap.state === ConnectionState.CONNECTED && this.homeFeedbackIsError) ||
      (smSnap.state === ConnectionState.DISCONNECTED &&
        (this.homeFeedbackActionKind === 'reverify_connection' || this.homeFeedbackActionKind === 'safe_disconnect' ||
          this.homeFeedbackSecondaryActionKind === 'safe_disconnect'))
    ) {
      this.clearHomeFeedback();
    }

    if (smSnap.state === ConnectionState.CONNECTED) {
      const receipt = this.controller.getActiveScopeReceipt();
      if (
        receipt.active &&
        this.appliedSplitSnapshot === null &&
        this.splitStore !== null &&
        receipt.appliedScopeFingerprint.length > 0 &&
        receipt.appliedScopeFingerprint === this.splitResolution.candidateScopeFingerprint
      ) {
        this.appliedSplitSnapshot = this.splitStore.captureEditableSnapshot();
        this.appliedSplitResolution = this.splitResolution;
        const liveProfileId: string = this.controller.getActiveSessionProfileId();
        if (liveProfileId.length > 0) {
          this.activePrimaryProfileId = liveProfileId;
          if (this.activeRulePackContext === null) {
            this.activeRulePackContext = this.buildCurrentRulePackContext();
          }
          if (this.activeServiceGroupsDoc === null) {
            this.activeServiceGroupsDoc = this.serviceGroupsDoc;
          }
        } else {
          // Cold-reattached session without verified live primary node / rule pack snapshot:
          // leave active predictor metadata empty so route predictor reports unknown instead of draft.
          this.activePrimaryProfileId = '';
          this.activeRulePackContext = null;
          this.activeServiceGroupsDoc = null;
        }
      }
    } else if (
      smSnap.state === ConnectionState.DISCONNECTED ||
      smSnap.state === ConnectionState.FAILED ||
      smSnap.state === ConnectionState.ACTION_REQUIRED
    ) {
      this.appliedSplitSnapshot = null;
      this.appliedSplitResolution = null;
      this.activeRulePackContext = null;
      this.activeServiceGroupsDoc = null;
      this.activePrimaryProfileId = '';
      if (this.homeFeedbackActionKind === 'complete_external_verify') {
        this.clearHomeFeedback();
      }
    }
    this.scopeSyncStatus = this.controller.getScopeSyncStatus(
      this.splitResolution,
      this.appliedSplitSnapshot !== null
    );
    this.refreshPlainSplitPresentations();
    const presetSyncKey: string = `${this.connState}|${this.isVerifyingConnection}|${this.isReattachTimedOut}|${this.scopeSyncStatus.hasReceipt}|${this.scopeSyncStatus.hasPendingChanges}|${this.scopeSyncStatus.activeFingerprint}|${this.splitResolution.candidateScopeFingerprint}`;
    if (this.activeTab === 2 || presetSyncKey !== this.lastPresetSyncKey) {
      this.lastPresetSyncKey = presetSyncKey;
      this.refreshManualPresetPickerState();
    }

    if (this.subPage === 'traffic_stats') {
      this.refreshTrafficStatsView();
    } else if (this.subPage === 'diagnostics_log') {
      this.logEvents = this.probeService.readEvents();
    }
    this.updateQuickSurfaceStatusText();
    this.ensureForegroundDisplayTimerState();
  }

  private buildCurrentRulePackContext(): LocalRouteRulePackContext | null {
    if (this.rulePackManager === null) {
      this.cachedRulePackContextKey = '';
      this.cachedRulePackContext = null;
      return null;
    }
    const status: RulePackStatus = this.rulePackManager.getStatus();
    const cacheKey: string = `${status.activeVersion}|${status.source}|${status.verifiedSha256 ? '1' : '0'}`;
    if (this.cachedRulePackContext !== null && this.cachedRulePackContextKey === cacheKey) {
      return this.cachedRulePackContext;
    }
    const built: LocalRouteRulePackContext = {
      packVersion: status.activeVersion,
      source: status.source,
      verifiedSha256: status.verifiedSha256,
      cnFullDomains: this.rulePackManager.getCnFullDomains().slice(),
      cnDomainSuffixes: this.rulePackManager.getCnDomainSuffixes().slice(),
      cnIpCidrs: this.rulePackManager.getCnIpCidrs().slice()
    };
    this.cachedRulePackContextKey = cacheKey;
    this.cachedRulePackContext = built;
    return built;
  }

  private getResolvedLocale(): ResolvedAppLocale {
    if (this.settingsSnap.languagePreference === undefined) {
      return LocaleManager.resolveLocale('system', this.systemLanguageTag);
    }
    return LocaleManager.resolveLocale(this.settingsSnap.languagePreference, this.systemLanguageTag);
  }

  private getLocalizedBundle(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.settingsSnap.languagePreference ?? 'system', this.systemLanguageTag);
  }

  private async refreshQuickSurfaceCapabilities(): Promise<void> {
    const filesDir: string = this.probeService !== null ? this.probeService.getFilesDir() : '';
    const cap: QuickSurfaceCapabilityState = await this.quickSurfaceService.probeCapabilitiesAsync(filesDir);
    this.quickSurfaceCap = cap;
    this.updateQuickSurfaceStatusText(true);
  }

  /**
   * Synchronizes desktop widget / quick surface state while the UI is backgrounded by reading the
   * latest live ConnectionController snapshot (never stale pre-hide @State values) without waking
   * foreground timers or heavy chart/log views.
   */
  private syncBackgroundQuickSurfaceFromController(
    forceWidgetSync: boolean = false,
    fromPushHook: boolean = false
  ): void {
    if (this.controller !== null) {
      const snap: ConnectionStateSnapshot = this.controller.syncOrReadStateForUi(fromPushHook);
      const telSnap: StabilityTelemetrySnapshot = this.controller.getTelemetrySnapshot();
      const verifying: boolean = this.controller.isReattachVerificationPending();
      this.connState = snap.state;
      this.isVerifyingConnection = verifying;
      this.connectedDurationMs = (!verifying && snap.state === ConnectionState.CONNECTED)
        ? telSnap.continuousTunnelUptimeMs
        : 0;
      if (
        snap.state === ConnectionState.DISCONNECTED ||
        snap.state === ConnectionState.FAILED ||
        snap.state === ConnectionState.ACTION_REQUIRED
      ) {
        this.appliedSplitSnapshot = null;
        this.appliedSplitResolution = null;
        this.activeRulePackContext = null;
        this.activeServiceGroupsDoc = null;
        this.activePrimaryProfileId = '';
      }
      this.scopeSyncStatus = this.controller.getScopeSyncStatus(
        this.splitResolution,
        this.appliedSplitSnapshot !== null
      );
      const forceOnDisconnect: boolean = snap.state === ConnectionState.DISCONNECTED ||
        snap.state === ConnectionState.FAILED ||
        snap.state === ConnectionState.ACTION_REQUIRED;
      this.updateQuickSurfaceStatusText(forceWidgetSync || forceOnDisconnect);
      return;
    }
    this.updateQuickSurfaceStatusText(forceWidgetSync);
  }

  private updateQuickSurfaceStatusText(forceWidgetSync: boolean = false): void {
    const scopeCompact: string = this.activePlainSummary.managedAppsLine.length > 0
      ? this.activePlainSummary.managedAppsLine
      : this.draftPlainSummary.managedAppsLine;
    const isConnectedLike: boolean = !this.isVerifyingConnection && this.connState === ConnectionState.CONNECTED;
    const widget: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData({
      state: this.connState,
      isVerifying: this.isVerifyingConnection,
      hasVerifiedReceipt: this.scopeSyncStatus.hasReceipt && !this.scopeSyncStatus.hasPendingChanges,
      scopeCompactTag: scopeCompact,
      connectedDurationMs: isConnectedLike ? this.connectedDurationMs : 0,
      locale: this.getResolvedLocale(),
      liveViewApiAvailable: this.quickSurfaceCap.liveViewSysCapAvailable,
      liveViewPermissionGranted: this.quickSurfaceCap.liveViewEnabledBySystem,
      liveViewVpnSceneApproved: this.quickSurfaceCap.liveViewVpnSceneApproved,
      liveViewUnavailableReason: this.quickSurfaceCap.liveViewUnavailableReason
    });
    const liveView: LiveViewStatusPayload = WidgetAndLiveViewAdapter.buildLiveViewPayload({
      state: this.connState,
      isVerifying: this.isVerifyingConnection,
      hasVerifiedReceipt: this.scopeSyncStatus.hasReceipt && !this.scopeSyncStatus.hasPendingChanges,
      scopeCompactTag: scopeCompact,
      connectedDurationMs: isConnectedLike ? this.connectedDurationMs : 0,
      locale: this.getResolvedLocale(),
      liveViewApiAvailable: this.quickSurfaceCap.liveViewSysCapAvailable,
      liveViewPermissionGranted: this.quickSurfaceCap.liveViewEnabledBySystem,
      liveViewVpnSceneApproved: this.quickSurfaceCap.liveViewVpnSceneApproved,
      liveViewUnavailableReason: this.quickSurfaceCap.liveViewUnavailableReason
    });
    this.quickSurfaceStatusText = WidgetAndLiveViewAdapter.formatQuickSurfaceSummary(
      widget,
      liveView,
      this.quickSurfaceCap
    );
    const filesDir: string = this.probeService !== null ? this.probeService.getFilesDir() : '';
    if (filesDir.length > 0) {
      const formPayload: FormBindingPayload = WidgetAndLiveViewAdapter.toFormBindingPayload(
        widget,
        this.resolvedThemeMode() === 'dark'
      );
      void this.quickSurfaceService.syncDesktopWidgetFormsAsync(filesDir, formPayload, forceWidgetSync);
    }
  }

  private refreshPlainSplitPresentations(force: boolean = false): void {
    const liveIpv6State: Ipv6TunnelCoverageState = this.controller !== null
      ? this.controller.getRuntimeIpv6CoverageState()
      : 'disabled_ipv4_only';
    const resolvedLocale: ResolvedAppLocale = this.getResolvedLocale();
    const nextRulePack: LocalRouteRulePackContext | null = this.buildCurrentRulePackContext();
    const draftPackKey: string = nextRulePack !== null
      ? `${nextRulePack.packVersion}:${nextRulePack.source}:${nextRulePack.verifiedSha256 ? '1' : '0'}`
      : 'null';
    const activePackKey: string = this.activeRulePackContext !== null
      ? `${this.activeRulePackContext.packVersion}:${this.activeRulePackContext.verifiedSha256 ? '1' : '0'}`
      : 'null';
    const appliedFp: string = this.appliedSplitResolution !== null
      ? this.appliedSplitResolution.candidateScopeFingerprint
      : (this.appliedSplitSnapshot !== null ? 'snap' : 'null');
    const plainSyncKey: string = [
      this.connState,
      this.isVerifyingConnection ? '1' : '0',
      this.isReattachTimedOut ? '1' : '0',
      this.verifyingConnectionDetail,
      this.scopeSyncStatus.hasReceipt ? '1' : '0',
      this.scopeSyncStatus.hasPendingChanges ? '1' : '0',
      this.scopeSyncStatus.activeFingerprint,
      this.splitResolution.candidateScopeFingerprint,
      appliedFp,
      this.activePrimaryProfileId,
      liveIpv6State,
      resolvedLocale,
      draftPackKey,
      activePackKey,
      this.serviceGroupsDoc.packVersion,
      this.activeServiceGroupsDoc !== null ? this.activeServiceGroupsDoc.packVersion : 'null',
      String(this.splitAllApps.length)
    ].join('|');
    if (!force && plainSyncKey === this.lastPlainSplitSyncKey) {
      return;
    }
    this.lastPlainSplitSyncKey = plainSyncKey;

    const knownMap: Map<string, string> = this.splitStore !== null
      ? this.splitStore.getKnownBundleNameMap()
      : new Map<string, string>();
    this.ipv6CoverageState = liveIpv6State;
    this.ipv6CoverageNote = ConnectionDiagnostics.describeIpv6Boundary(liveIpv6State, resolvedLocale);
    if (this.rulePackContext !== nextRulePack) {
      this.rulePackContext = nextRulePack;
    }

    this.draftPlainSummary = SplitPlainLanguagePresenter.buildPlainSummary(
      this.splitResolution,
      false,
      false,
      this.splitAllApps,
      knownMap,
      this.connState === ConnectionState.CONNECTED ? ConnectionState.DISCONNECTED : this.connState,
      false
    );

    if (this.isVerifyingConnection) {
      const verifyExp: string = '正在核对系统 VPN 连接状态，核对完成前不显示分流已生效。';
      const verifyNext: string = '下一步：请稍候，核对完成后自动更新状态；也可点击安全断开。';
      this.activePlainSummary = {
        headline: '正在核对连接',
        compactTag: '正在核对连接',
        managedAppsLine: this.draftPlainSummary.managedAppsLine,
        routingBehaviorLine: this.verifyingConnectionDetail.length > 0
          ? this.verifyingConnectionDetail
          : '正在确认系统 VPN 是否运行，核对完成前不显示分流已生效。',
        explanation: verifyExp,
        lifecycleBadge: '正在核对连接',
        nextActionLine: verifyNext,
        accessibilitySummary: `正在核对连接。${verifyExp}${verifyNext}`,
        isPureConservativeDefault: false,
        isUnverifiable: true
      };
    } else if (this.isReattachTimedOut) {
      const timeoutExp: string = '多次核对仍未能确认系统 VPN 是否属于当前连接，暂未标记为已开启分流。';
      const timeoutNext: string = '下一步：点击下方「重新检查连接状态」，或回首页点击「安全断开」重置。';
      this.activePlainSummary = {
        headline: '未能确认连接状态',
        compactTag: '未能确认，请重新检查',
        managedAppsLine: this.draftPlainSummary.managedAppsLine,
        routingBehaviorLine: '系统查询受限或未收到核心回应，暂不能确认当前分流是否生效。',
        explanation: timeoutExp,
        lifecycleBadge: '未能确认，请重新检查',
        nextActionLine: timeoutNext,
        accessibilitySummary: `未能确认，请重新检查。${timeoutExp}${timeoutNext}`,
        isPureConservativeDefault: false,
        isUnverifiable: true
      };
    } else if (this.connState === ConnectionState.CONNECTED) {
      if (this.scopeSyncStatus.hasReceipt && this.appliedSplitResolution !== null) {
        this.activePlainSummary = SplitPlainLanguagePresenter.buildPlainSummary(
          this.appliedSplitResolution,
          true,
          true,
          this.splitAllApps,
          knownMap,
          ConnectionState.CONNECTED,
          this.scopeSyncStatus.hasPendingChanges
        );
      } else if (this.scopeSyncStatus.hasReceipt && !this.scopeSyncStatus.hasPendingChanges) {
        this.activePlainSummary = SplitPlainLanguagePresenter.buildPlainSummary(
          this.splitResolution,
          true,
          true,
          this.splitAllApps,
          knownMap,
          ConnectionState.CONNECTED,
          false
        );
      } else if (this.scopeSyncStatus.hasReceipt) {
        const sanitizedActive: string = SplitPlainLanguagePresenter.sanitizeLegacySummary(
          this.scopeSyncStatus.activeSummaryText
        );
        const pendingExp: string = `当前连接正按原设置运行：${sanitizedActive}。`;
        const pendingNext: string = '下一步：点击上方「重新连接并生效」，或点「撤销修改」保持原状。';
        this.activePlainSummary = {
          headline: '正在按原设置运行',
          compactTag: sanitizedActive,
          managedAppsLine: sanitizedActive,
          routingBehaviorLine: '你已修改分流设置，重新连接后会按新设置运行。',
          explanation: pendingExp,
          lifecycleBadge: '已修改，重连后生效',
          nextActionLine: pendingNext,
          accessibilitySummary: `已修改，重连后生效。${pendingExp}${pendingNext}`,
          isPureConservativeDefault: false,
          isUnverifiable: false
        };
      } else {
        this.activePlainSummary = SplitPlainLanguagePresenter.buildPlainSummary(
          this.splitResolution,
          true,
          false,
          this.splitAllApps,
          knownMap,
          ConnectionState.CONNECTED,
          false
        );
      }
    } else {
      this.activePlainSummary = this.draftPlainSummary;
    }

    const sessionIsDisconnectedLike: boolean = !this.isVerifyingConnection &&
      !this.isReattachTimedOut &&
      (this.connState === ConnectionState.DISCONNECTED ||
        this.connState === ConnectionState.FAILED ||
        this.connState === ConnectionState.ACTION_REQUIRED);
    if (sessionIsDisconnectedLike) {
      if (this.activeRouteScope !== null) {
        this.activeRouteScope = null;
      }
      this.lastActiveRouteScopeKey = 'disconnected';
      this.activeScopeAvailability = 'disconnected';
    } else if (
      !this.isVerifyingConnection &&
      !this.isReattachTimedOut &&
      this.connState === ConnectionState.CONNECTED &&
      this.scopeSyncStatus.hasReceipt
    ) {
      const hasVerifiedActiveContext: boolean = this.activePrimaryProfileId.trim().length > 0 &&
        this.activeServiceGroupsDoc !== null &&
        (this.rulePackContext === null || this.activeRulePackContext !== null);
      const nextActiveScopeKey: string = `${appliedFp}|${liveIpv6State}|${this.activePrimaryProfileId}|${activePackKey}`;
      if (hasVerifiedActiveContext && this.appliedSplitResolution !== null) {
        if (this.activeRouteScope === null || this.lastActiveRouteScopeKey !== nextActiveScopeKey) {
          this.activeRouteScope = LocalRoutePredictor.fromEffectiveResolution(
            this.appliedSplitResolution,
            liveIpv6State
          );
          this.lastActiveRouteScopeKey = nextActiveScopeKey;
        }
        this.activeScopeAvailability = 'available';
      } else if (hasVerifiedActiveContext && this.appliedSplitSnapshot !== null && this.probeService !== null) {
        if (this.activeRouteScope === null || this.lastActiveRouteScopeKey !== nextActiveScopeKey) {
          this.activeRouteScope = LocalRoutePredictor.fromEditableSnapshot(
            this.appliedSplitSnapshot,
            this.probeService.getSelfBundleName(),
            liveIpv6State
          );
          this.lastActiveRouteScopeKey = nextActiveScopeKey;
        }
        this.activeScopeAvailability = 'available';
      } else {
        // Never substitute draft config, draft node, or draft rule pack when active session snapshot is unavailable!
        if (this.activeRouteScope !== null) {
          this.activeRouteScope = null;
        }
        this.lastActiveRouteScopeKey = 'unavailable_unknown';
        this.activeScopeAvailability = 'unavailable_unknown';
      }
    } else {
      if (this.activeRouteScope !== null) {
        this.activeRouteScope = null;
      }
      this.lastActiveRouteScopeKey = 'unavailable_unknown';
      this.activeScopeAvailability = 'unavailable_unknown';
    }

    this.pendingChangePreview = SplitPlainLanguagePresenter.buildPendingChangePreview(
      this.scopeSyncStatus,
      this.splitResolution,
      this.appliedSplitResolution,
      this.splitAllApps,
      this.serviceGroupsDoc,
      knownMap
    );
    this.preSafePlanSnapshot = this.splitStore !== null
      ? this.splitStore.getPreSafePlanScopeSnapshot()
      : null;
    this.preSafePlanPreview = SplitPlainLanguagePresenter.buildPreSafePlanRestorePreview(
      this.preSafePlanSnapshot,
      this.splitResolution,
      this.splitAllApps,
      knownMap
    );
    this.expansionImpactLines = SplitPlainLanguagePresenter.buildPlainExpansionImpactLines(
      this.splitResolution,
      this.splitAllApps,
      this.serviceGroupsDoc,
      knownMap
    );
  }

  private setHomeFeedback(
    message: string,
    isError: boolean,
    actionLabel: string = '',
    actionKind: string = '',
    secondaryActionLabel: string = '',
    secondaryActionKind: string = ''
  ): void {
    this.homeFeedbackMessage = message;
    this.homeFeedbackIsError = isError;
    this.homeFeedbackActionLabel = actionLabel;
    this.homeFeedbackActionKind = actionKind;
    this.homeFeedbackSecondaryActionLabel = secondaryActionLabel;
    this.homeFeedbackSecondaryActionKind = secondaryActionKind;
  }

  private clearHomeFeedback(): void {
    this.homeFeedbackMessage = '';
    this.homeFeedbackIsError = false;
    this.homeFeedbackActionLabel = '';
    this.homeFeedbackActionKind = '';
    this.homeFeedbackSecondaryActionLabel = '';
    this.homeFeedbackSecondaryActionKind = '';
  }

  private getRunningSessionPrimaryProfileId(): string {
    if (
      this.controller === null ||
      !this.isConnectionStateBusyForProfileMutation(this.connState)
    ) {
      return '';
    }
    return this.controller.getActiveSessionProfileId();
  }

  private getRunningSessionProtectedProfileIds(): Array<string> {
    if (
      this.controller === null ||
      !this.isConnectionStateBusyForProfileMutation(this.connState)
    ) {
      return [];
    }
    const ids: Array<string> = [];
    const primaryId: string = this.controller.getActiveSessionProfileId();
    if (primaryId.length > 0) {
      ids.push(primaryId);
    }
    const extraIds: Array<string> = this.controller.getActiveSessionExtraProfileIds();
    for (let i = 0; i < extraIds.length; i++) {
      if (ids.indexOf(extraIds[i]) < 0) {
        ids.push(extraIds[i]);
      }
    }
    return ids;
  }

  private refreshProfilesView(): void {
    if (this.profileStore === null) {
      return;
    }
    this.totalProfileCount = this.profileStore.getProfileCount();
    this.allSavedNodes = this.profileStore.listProfiles('', 'recent', false);
    this.profiles = this.profileStore.listProfiles(
      this.profileSearchQuery,
      this.profileSortMode,
      this.profileAvailableOnly
    );
    this.quickSwitchProfiles = this.profileStore.listQuickSwitchProfiles(4);
    this.subscriptions = this.profileStore.listSubscriptions();
    this.selectedProfileId = this.profileStore.getSelectedProfileId();
    const hashes: Array<string> = [];
    this.profileStore.getExistingDedupHashes().forEach((h: string) => {
      hashes.push(h);
    });
    this.existingDedupHashes = hashes;

    const selMeta: StoredProfileMeta | null = this.profileStore.getSelectedProfileMeta();
    const runningPrimaryId: string = this.getRunningSessionPrimaryProfileId();
    const runningMeta: StoredProfileMeta | null = runningPrimaryId.length > 0
      ? this.profileStore.getProfileMeta(runningPrimaryId)
      : null;
    const displayMeta: StoredProfileMeta | null = runningMeta !== null ? runningMeta : selMeta;
    if (displayMeta !== null) {
      this.activeProfileName = displayMeta.name;
      const latState: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(displayMeta);
      let latLabel: string = this.getLocalizedBundle().profilesLatencyUnknown;
      if (latState.effectiveStatus === 'verified_ok') {
        latLabel = `${this.getLocalizedBundle().profilesLatencyVerifiedPrefix} ${latState.effectiveMs} ms`;
      } else if (latState.effectiveStatus === 'tcp_ok') {
        latLabel = `TCP ${latState.effectiveMs} ms`;
      } else if (latState.effectiveStatus === 'legacy_unverified') {
        latLabel = `${this.getLocalizedBundle().profilesLatencyLegacyReview} ${latState.effectiveMs} ms`;
      } else if (latState.effectiveStatus === 'tcp_failed') {
        latLabel = this.getLocalizedBundle().profilesLatencyTcpUnreachable;
      } else if (latState.effectiveStatus === 'verified_failed') {
        latLabel = this.getLocalizedBundle().profilesLatencyUnreachable;
      }
      const draftDivergenceSuffix: string = (
        runningMeta !== null &&
        selMeta !== null &&
        selMeta.profileId !== runningMeta.profileId
      ) ? ` · 待选：${selMeta.name}` : '';
      this.activeProfileMetaLine = `${displayMeta.protocol.toUpperCase()}${displayMeta.hasReality ? ' REALITY' : ''} · ${displayMeta.maskedServer}:${displayMeta.serverPort} · ${latLabel}${draftDivergenceSuffix}`;
    } else {
      this.activeProfileName = '';
      this.activeProfileMetaLine = '';
    }
  }

  private resolveExtraOutboundsForSplit(
    splitRes: EffectiveSplitResolution,
    primaryProfileId: string
  ): ExtraProfilesResolutionResult {
    if (this.profileStore === null) {
      return {
        ok: false,
        entries: [],
        missingProfileIds: [],
        errorCode: 'ERR_STORE_UNAVAILABLE',
        errorMessage: '配置存储尚未初始化，无法读取应用指定节点。'
      };
    }
    const bindings: Array<AppServiceNodeBinding> = splitRes.serviceNodeBindings !== undefined
      ? splitRes.serviceNodeBindings
      : [];
    const targetIds: Array<string> = [];
    for (let i = 0; i < bindings.length; i++) {
      const pid: string = bindings[i].profileId.trim();
      if (pid.length > 0 && targetIds.indexOf(pid) < 0) {
        targetIds.push(pid);
      }
    }
    return this.profileStore.resolveExtraProfilesForRouting(targetIds, primaryProfileId);
  }

  private collectSubscriptionProfileIds(sourceId: string): Array<string> {
    if (this.profileStore === null || sourceId.length === 0) {
      return [];
    }
    const all: Array<StoredProfileMeta> = this.profileStore.listProfiles('', 'recent', false);
    const ids: Array<string> = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].sourceId === sourceId) {
        ids.push(all[i].profileId);
      }
    }
    return ids;
  }

  private refreshSplitView(): void {
    if (this.splitStore === null || this.probeService === null) {
      return;
    }
    if (this.rulePackManager !== null) {
      this.rulePackStatus = this.rulePackManager.getStatus();
      this.serviceGroupsDoc = this.rulePackManager.getServiceGroups();
      this.splitStore.setServiceGroupsDocument(this.serviceGroupsDoc);
    }
    this.splitMode = this.splitStore.getMode();
    this.splitRoutingPolicy = this.splitStore.getRoutingPolicy();
    this.splitAllApps = this.splitStore.getAllApps();
    this.splitPriorityApps = this.splitStore.getPriorityVerificationApps();
    this.splitQuickShortcuts = this.splitStore.getPrimaryQuickShortcuts();
    this.splitMoreCommonApps = this.splitStore.getMoreCommonApps();
    this.splitCatalogSearchResults = this.currentCatalogQuery.trim().length > 0
      ? this.splitStore.searchCatalogApps(this.currentCatalogQuery, 'all')
      : [];
    this.splitAppExceptions = this.splitStore.getAppExceptions();
    this.splitPendingAppNotes = this.splitStore.getPendingAppNotes();
    this.existingDirectDomainsUi = this.splitStore.getUserDirectDomains();
    this.existingProxyDomainsUi = this.splitStore.getUserProxyDomains();
    this.existingDirectExactDomainsUi = this.splitStore.getUserDirectExactDomains();
    this.existingProxyExactDomainsUi = this.splitStore.getUserProxyExactDomains();
    this.preferredContainerHosts = this.splitStore.getPreferredContainerHosts();
    this.preferredContainerServiceIds = this.splitStore.getPreferredContainerServiceIds();
    this.splitResolution = this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName());
    const serviceLinkedStableIds: Array<string> = [];
    const allCandidates: Array<AppCatalogCandidate> = this.splitStore.getAppSearchEngine().getAllCandidates();
    for (let i = 0; i < allCandidates.length; i++) {
      if (allCandidates[i].linkedServiceIds.length > 0) {
        serviceLinkedStableIds.push(allCandidates[i].stableId);
      }
    }
    this.splitProxiedInstalledApps = SplitPlainLanguagePresenter.buildProxiedInstalledApps(
      this.splitProbedPresenceItems,
      this.splitResolution,
      serviceLinkedStableIds
    );
    if (this.controller !== null) {
      this.scopeSyncStatus = this.controller.getScopeSyncStatus(
        this.splitResolution,
        this.appliedSplitSnapshot !== null
      );
    }
    this.refreshPlainSplitPresentations(true);
    this.refreshManualPresetPickerState();
  }

  private buildEntryStatusMap(): Map<string, string> {
    const map: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < this.splitProbedPresenceItems.length; i++) {
      const item: ProbedAppPresenceItem = this.splitProbedPresenceItems[i];
      map.set(item.stableId, item.entryStatus);
    }
    return map;
  }

  private refreshManualPresetPickerState(): void {
    if (this.splitStore === null || this.probeService === null) {
      return;
    }
    const selfBundle: string = this.probeService.getSelfBundleName();
    const isLiveConnected: boolean = this.connState === ConnectionState.CONNECTED && !this.isVerifyingConnection;
    const activeReceipt = this.controller !== null
      ? this.controller.getActiveScopeReceipt()
      : null;
    const appliedTrusted: Array<string> = activeReceipt !== null
      ? activeReceipt.appliedTrustedApplications
      : [];
    const appliedMode: SplitTunnelMode = activeReceipt !== null
      ? activeReceipt.appliedSplitMode
      : SplitTunnelMode.ALLOW_LIST;
    const appliedBlocked: Array<string> = this.appliedSplitResolution !== null
      ? this.appliedSplitResolution.blockedApplications
      : [];
    const hasReceipt: boolean = this.scopeSyncStatus.hasReceipt;
    const entryMap: Map<string, string> = this.buildEntryStatusMap();

    this.appliedTrustedApplications = appliedTrusted.slice();
    this.appliedSplitMode = appliedMode;
    this.appliedBlockedApplications = appliedBlocked.slice();
    const hasPending: boolean = this.scopeSyncStatus.hasPendingChanges;
    const needsConfirm: boolean = this.splitResolution.requiresScopeConfirmation;
    this.selectablePresetApps = this.splitStore.getSelectablePresetApps(
      this.currentPresetPickerQuery,
      entryMap,
      appliedTrusted,
      isLiveConnected,
      hasReceipt,
      hasPending,
      needsConfirm,
      this.isVerifyingConnection,
      this.isReattachTimedOut,
      appliedMode,
      appliedBlocked
    );
    const allPresets: Array<SelectablePresetAppItem> = this.currentPresetPickerQuery.trim().length === 0
      ? this.selectablePresetApps
      : this.splitStore.getSelectablePresetApps(
        '',
        entryMap,
        appliedTrusted,
        isLiveConnected,
        hasReceipt,
        hasPending,
        needsConfirm,
        this.isVerifyingConnection,
        this.isReattachTimedOut,
        appliedMode,
        appliedBlocked
      );
    const selectedList: Array<SelectablePresetAppItem> = [];
    const currentMode: SplitTunnelMode = this.splitStore.getMode();
    for (let i = 0; i < allPresets.length; i++) {
      if (currentMode === SplitTunnelMode.ALLOW_LIST && allPresets[i].selected) {
        selectedList.push(allPresets[i]);
      } else if (currentMode === SplitTunnelMode.BYPASS_LIST && allPresets[i].scopeCoverageState === 'excluded_bypass') {
        selectedList.push(allPresets[i]);
      }
    }
    this.selectedPresetApps = selectedList;
    this.easyAbroadChecked = this.splitStore.isContainerHostChecked('easyabroad');
    this.droiTongChecked = this.splitStore.isContainerHostChecked('droitong');
    this.hasManualRevertSnapshot = this.splitStore.hasPreManualPresetSnapshot();
    this.manualConfirmationPreview = this.splitStore.buildManualPresetConfirmationPreview(selfBundle, isLiveConnected);
  }

  private async handleReconnectApplySplitChanges(): Promise<void> {
    if (
      this.controller === null ||
      this.profileStore === null ||
      this.splitStore === null ||
      this.probeService === null ||
      this.isReconnectingApply ||
      this.isBusy
    ) {
      return;
    }
    const resolved: ResolvedProfileResult = this.profileStore.resolveSelectedProfileForConnect();
    if (!resolved.ok || resolved.profile === null) {
      this.splitFeedbackText = resolved.errorCode === 'ERR_NO_PROFILE_SELECTED' && this.totalProfileCount > 0
        ? this.getLocalizedBundle().profilesChooseBeforeConnecting
        : (resolved.errorMessage.length > 0 ? resolved.errorMessage : '请先在配置页选择有效节点。');
      this.splitFeedbackError = true;
      return;
    }
    const splitRes: EffectiveSplitResolution = this.splitStore.resolveEffectiveSplitConfig(
      this.probeService.getSelfBundleName()
    );
    this.splitResolution = splitRes;
    if (!splitRes.valid) {
      this.splitFeedbackText = splitRes.requiresScopeConfirmation
        ? '请先在上方确认扩大后的范围，再重新连接生效。'
        : '当前分流设置不可用，请调整后再重新连接。';
      this.splitFeedbackError = true;
      this.refreshPlainSplitPresentations();
      return;
    }
    const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
      splitRes,
      resolved.profile.profileId
    );
    if (!extraRes.ok) {
      this.splitFeedbackText = extraRes.errorMessage;
      this.splitFeedbackError = true;
      return;
    }

    this.isReconnectingApply = true;
    this.isBusy = true;
    try {
      await this.controller.stopSession();
      const stoppedSnap: ConnectionStateSnapshot = await this.controller.awaitSessionSettlement(8000);
      if (stoppedSnap.state !== ConnectionState.DISCONNECTED) {
        this.splitFeedbackText = '原连接尚未确认断开，已取消重连，新设置尚未生效。';
        this.splitFeedbackError = true;
        this.syncRuntimeAndRefreshUi();
        return;
      }
      const nextSnapSnapshot: SplitEditableSnapshot = this.splitStore.captureEditableSnapshot();
      await this.controller.startFormalClientSession(
        resolved.profile,
        splitRes,
        ProfileConfigManager.createDefaultDnsPolicy(),
        this.settingsSnap.mtu,
        this.settingsSnap.lowPowerModeEnabled,
        this.settingsSnap.autoReconnectOnNetworkSwitch,
        this.settingsSnap.allowBackgroundRun,
        extraRes.entries
      );
      const settledSnap: ConnectionStateSnapshot = await this.controller.awaitSessionSettlement(15000);
      const activeReceipt = this.controller.getActiveScopeReceipt();
      if (settledSnap.state === ConnectionState.CONNECTED && activeReceipt.active) {
        this.appliedSplitSnapshot = nextSnapSnapshot;
        this.appliedSplitResolution = splitRes;
        this.activeRulePackContext = this.buildCurrentRulePackContext();
        this.activeServiceGroupsDoc = this.serviceGroupsDoc;
        this.activePrimaryProfileId = resolved.profile.profileId;
        this.splitFeedbackText = '已重新连接，新分流设置已生效（尚未核实网页是否能正常打开）。';
        this.splitFeedbackError = false;
      } else {
        this.appliedSplitSnapshot = null;
        this.appliedSplitResolution = null;
        this.activeRulePackContext = null;
        this.activeServiceGroupsDoc = null;
        this.activePrimaryProfileId = '';
        this.splitFeedbackText = settledSnap.errorMessage.length > 0
          ? `重新连接未完成，新设置尚未生效：${settledSnap.errorMessage}`
          : '重新连接尚未完成，新分流设置尚未生效，请查看首页连接状态。';
        this.splitFeedbackError = true;
      }
      this.syncRuntimeAndRefreshUi();
      this.refreshSplitView();
    } finally {
      this.isReconnectingApply = false;
      this.isBusy = false;
    }
  }

  private handleRevertPendingSplitDraft(): void {
    if (this.splitStore === null || this.appliedSplitSnapshot === null) {
      return;
    }
    this.splitStore.restoreEditableSnapshot(this.appliedSplitSnapshot);
    this.refreshSplitView();
    this.splitFeedbackText = '已撤销修改，继续保持当前正在生效的设置。';
    this.splitFeedbackError = false;
  }

  private refreshTrafficStatsView(): void {
    if (this.trafficStore === null) {
      return;
    }
    this.statsPeriodView = this.statsPeriodKind === 'daily'
      ? this.trafficStore.getDailyView(this.statsAnchorMs)
      : this.trafficStore.getWeeklyView(this.statsAnchorMs);
  }

  private canStepStatsForward(): boolean {
    const todayKey: string = TrafficHistoryStore.formatDayKey(Date.now());
    const curKey: string = TrafficHistoryStore.formatDayKey(this.statsAnchorMs);
    return curKey < todayKey;
  }

  private async handleToggleConnection(): Promise<void> {
    if (this.controller === null || this.profileStore === null || this.splitStore === null || this.probeService === null) {
      return;
    }
    if (this.isVerifyingConnection || this.isReattachTimedOut ||
      (this.connState === ConnectionState.ACTION_REQUIRED && this.homeFeedbackActionKind === 'safe_disconnect')) {
      if (this.isStoppingBusy) {
        return;
      }
      this.isStoppingBusy = true;
      try {
        this.clearHomeFeedback();
        await this.controller.safeResetUnverifiedSession('user_safe_reset_from_home');
        this.syncRuntimeAndRefreshUi();
      } finally {
        this.isStoppingBusy = false;
      }
      return;
    }
    const isCancelOrStop: boolean = this.connState === ConnectionState.CONNECTED ||
      this.connState === ConnectionState.CONNECTING ||
      this.connState === ConnectionState.RETRYING ||
      this.connState === ConnectionState.DISCONNECTING;
    if (isCancelOrStop) {
      if (this.isStoppingBusy) {
        return;
      }
      this.isStoppingBusy = true;
      try {
        this.clearHomeFeedback();
        await this.controller.stopSession();
        this.syncRuntimeAndRefreshUi();
      } finally {
        this.isStoppingBusy = false;
      }
      return;
    }

    if (this.isBusy || this.isStoppingBusy) {
      return;
    }
    this.isBusy = true;
    try {
      const resolved: ResolvedProfileResult = this.profileStore.resolveSelectedProfileForConnect();
      if (!resolved.ok || resolved.profile === null) {
        const prompt: string = resolved.errorCode === 'ERR_NO_PROFILE_SELECTED' && this.totalProfileCount > 0
          ? this.getLocalizedBundle().profilesChooseBeforeConnecting : resolved.errorMessage;
        this.setHomeFeedback(prompt, true, '前往配置页', 'open_profiles');
        return;
      }

      const splitRes: EffectiveSplitResolution = this.splitStore.resolveEffectiveSplitConfig(
        this.probeService.getSelfBundleName()
      );
      this.splitResolution = splitRes;
      this.refreshPlainSplitPresentations();
      if (!splitRes.valid) {
        this.setHomeFeedback(
          splitRes.requiresScopeConfirmation
            ? '分流范围已扩大，请先前往分流页确认后再连接。'
            : '当前分流设置尚未完成，请前往分流页调整后再连接。',
          true,
          splitRes.requiresScopeConfirmation ? '前往分流页确认范围' : '前往分流页调整',
          'open_split'
        );
        return;
      }

      const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
        splitRes,
        resolved.profile.profileId
      );
      if (!extraRes.ok) {
        this.setHomeFeedback(extraRes.errorMessage, true, '前往分流页调整', 'open_split');
        return;
      }

      this.clearHomeFeedback();
      // Remove any legacy plaintext draft left from earlier engineering probe builds
      this.controller.clearAuthorizedProfileDraft();
      const pendingAppliedSnapshot: SplitEditableSnapshot = this.splitStore.captureEditableSnapshot();
      const pendingRulePack: LocalRouteRulePackContext | null = this.buildCurrentRulePackContext();
      const pendingServiceDoc: ServiceGroupsDocument = this.serviceGroupsDoc;

      const startSnap: ConnectionStateSnapshot = await this.controller.startFormalClientSession(
        resolved.profile,
        splitRes,
        ProfileConfigManager.createDefaultDnsPolicy(),
        this.settingsSnap.mtu,
        this.settingsSnap.lowPowerModeEnabled,
        this.settingsSnap.autoReconnectOnNetworkSwitch,
        this.settingsSnap.allowBackgroundRun,
        extraRes.entries
      );
      if (startSnap.state === ConnectionState.CONNECTED && this.controller.getActiveScopeReceipt().active) {
        this.appliedSplitSnapshot = pendingAppliedSnapshot;
        this.appliedSplitResolution = splitRes;
        this.activeRulePackContext = pendingRulePack;
        this.activeServiceGroupsDoc = pendingServiceDoc;
        this.activePrimaryProfileId = resolved.profile.profileId;
      }
      this.syncRuntimeAndRefreshUi();
    } finally {
      this.isBusy = false;
    }
  }

  private isConnectionStateBusyForProfileMutation(state: ConnectionState): boolean {
    return state === ConnectionState.CONNECTED ||
      state === ConnectionState.CONNECTING ||
      state === ConnectionState.RETRYING ||
      state === ConnectionState.DISCONNECTING;
  }

  private async ensureSessionStoppedBeforeDelete(): Promise<boolean> {
    if (this.controller === null) {
      return true;
    }
    const curState: ConnectionState = this.controller.getStateSnapshot().state;
    if (!this.isConnectionStateBusyForProfileMutation(curState)) {
      return true;
    }
    await this.controller.stopSession();
    const settled: ConnectionStateSnapshot = await this.controller.awaitSessionSettlement(8000);
    this.syncRuntimeAndRefreshUi();
    return settled.state === ConnectionState.DISCONNECTED;
  }

  private showReselectionHintIfNeeded(): void {
    if (this.totalProfileCount > 0 && this.selectedProfileId.length === 0) {
      this.profileBannerText = this.getLocalizedBundle().profilesChooseBeforeConnecting + ' ' + this.profileBannerText;
    }
  }

  private async handleDeleteProfile(profileId: string): Promise<void> {
    if (this.profileStore === null || this.isDeletingBusy) {
      return;
    }
    this.cancelActiveBatchLatencyTest('profile_deleted');
    this.isDeletingBusy = true;
    try {
      const referencedApps: Array<string> = this.splitStore !== null
        ? this.splitStore.getAppsReferencingProfiles([profileId])
        : [];
      const runningIds: Array<string> = this.getRunningSessionProtectedProfileIds();
      const affectsRunning: boolean = (
        profileId === this.selectedProfileId ||
        runningIds.indexOf(profileId) >= 0 ||
        referencedApps.length > 0
      ) && this.isConnectionStateBusyForProfileMutation(this.connState);
      if (affectsRunning) {
        const stopped: boolean = await this.ensureSessionStoppedBeforeDelete();
        if (!stopped) {
          this.profileBannerText = '无法确认停止当前活动/连接中/重试中的会话，已取消删除并保留原配置与凭据。';
          this.profileBannerIsError = true;
          return;
        }
      }
      const deletedMetaBefore: StoredProfileMeta | null = this.profileStore.getProfileMeta(profileId);
      const delRes: ProfileDeleteResult = this.profileStore.deleteProfileDetailed(profileId);
      if (delRes.ok) {
        this.pendingSharedNodeConflict = null;
        this.pendingSharedNodeTargetUpdatedAtMs = 0;
        if (
          this.pendingRefreshPayload !== null &&
          (
            (deletedMetaBefore !== null && deletedMetaBefore.sourceId === this.pendingRefreshPayload.sourceId) ||
            this.pendingRefreshPayload.selectedProfileIdAtPreview === profileId
          )
        ) {
          this.clearPendingSubscriptionRefresh();
        }
        let clearedNote: string = '';
        let cleanupFailed: boolean = false;
        let cleanupErrMsg: string = '';
        if (this.splitStore !== null && this.probeService !== null) {
          // Unconditionally scrub active, confirmed, undo (preManualPresetSnapshot), and appliedSplitSnapshot!
          const cleanupRes: DeletedProfileCleanupResult = this.splitStore.clearDeletedProfileAssignmentsDetailed(
            [profileId],
            this.probeService.getSelfBundleName()
          );
          SplitTunnelStore.scrubDeletedProfilesInSnapshot(this.appliedSplitSnapshot, [profileId]);
          if (cleanupRes.ok) {
            this.refreshSplitView();
            const names: Array<string> = cleanupRes.affectedApps.length > 0 ? cleanupRes.affectedApps : referencedApps;
            if (names.length > 0) {
              clearedNote = `（已将 ${names.join('、')} 的已删节点绑定改回跟随主节点，其余应用绑定保持不变）`;
            }
          } else {
            cleanupFailed = true;
            cleanupErrMsg = cleanupRes.errorMessage;
          }
        }
        this.refreshProfilesView();
        const vaultWarn: string = !delRes.vaultCleanupOk && delRes.errorMessage.length > 0
          ? `；${delRes.errorMessage}`
          : '';
        if (cleanupFailed) {
          this.profileBannerText = `节点已删除，但清理分流专用节点绑定写入失败：${cleanupErrMsg}${vaultWarn}`;
          this.profileBannerIsError = true;
        } else if (!delRes.vaultCleanupOk) {
          this.profileBannerText = `${delRes.errorMessage}${clearedNote}`;
          this.profileBannerIsError = true;
        } else {
          this.profileBannerText = `已安全删除配置并清除系统密钥库中的关联凭据${clearedNote}。`;
          this.profileBannerIsError = false;
        }
        this.showReselectionHintIfNeeded();
      } else {
        this.profileBannerText = delRes.errorMessage.length > 0
          ? delRes.errorMessage
          : '删除配置写入失败，已保留原配置与密钥库凭据。';
        this.profileBannerIsError = true;
      }
    } finally {
      this.isDeletingBusy = false;
    }
  }

  private async handleDeleteSubscription(sourceId: string): Promise<void> {
    if (this.profileStore === null || this.isDeletingBusy) {
      return;
    }
    this.cancelActiveBatchLatencyTest('subscription_deleted');
    this.isDeletingBusy = true;
    try {
      const subProfileIds: Array<string> = this.collectSubscriptionProfileIds(sourceId);
      const affectedCount: number = subProfileIds.length;
      const referencedApps: Array<string> = this.splitStore !== null
        ? this.splitStore.getAppsReferencingProfiles(subProfileIds)
        : [];
      const runningIds: Array<string> = this.getRunningSessionProtectedProfileIds();
      let containsRunningSessionNode: boolean = false;
      for (let i = 0; i < runningIds.length; i++) {
        if (
          subProfileIds.indexOf(runningIds[i]) >= 0 ||
          this.profileStore.subscriptionContainsProfile(sourceId, runningIds[i])
        ) {
          containsRunningSessionNode = true;
          break;
        }
      }
      const affectsRunning: boolean = (
        containsRunningSessionNode ||
        this.profileStore.subscriptionContainsProfile(sourceId, this.selectedProfileId) ||
        referencedApps.length > 0
      ) && this.isConnectionStateBusyForProfileMutation(this.connState);
      if (affectsRunning) {
        const stopped: boolean = await this.ensureSessionStoppedBeforeDelete();
        if (!stopped) {
          this.profileBannerText = '该订阅包含当前正在连接、运行或重试的节点，未能确认停止会话，已保留全部原数据与凭据。';
          this.profileBannerIsError = true;
          return;
        }
      }
      if (this.pendingRefreshPayload !== null && this.pendingRefreshPayload.sourceId === sourceId) {
        this.clearPendingSubscriptionRefresh();
      }
      const delRes: ProfileDeleteResult = this.profileStore.deleteSubscriptionSourceDetailed(sourceId);
      if (delRes.ok) {
        this.pendingSharedNodeConflict = null;
        this.pendingSharedNodeTargetUpdatedAtMs = 0;
        let clearedNote: string = '';
        let cleanupFailed: boolean = false;
        let cleanupErrMsg: string = '';
        if (this.splitStore !== null && this.probeService !== null && subProfileIds.length > 0) {
          // Unconditionally scrub active, confirmed, undo (preManualPresetSnapshot), and appliedSplitSnapshot!
          const cleanupRes: DeletedProfileCleanupResult = this.splitStore.clearDeletedProfileAssignmentsDetailed(
            subProfileIds,
            this.probeService.getSelfBundleName()
          );
          SplitTunnelStore.scrubDeletedProfilesInSnapshot(this.appliedSplitSnapshot, subProfileIds);
          if (cleanupRes.ok) {
            this.refreshSplitView();
            const names: Array<string> = cleanupRes.affectedApps.length > 0 ? cleanupRes.affectedApps : referencedApps;
            if (names.length > 0) {
              clearedNote = `，并将 ${names.join('、')} 的已删节点绑定改回跟随主节点`;
            }
          } else {
            cleanupFailed = true;
            cleanupErrMsg = cleanupRes.errorMessage;
          }
        }
        this.refreshProfilesView();
        const vaultWarn: string = !delRes.vaultCleanupOk && delRes.errorMessage.length > 0
          ? `；${delRes.errorMessage}`
          : '';
        if (cleanupFailed) {
          this.profileBannerText = `订阅及旗下 ${affectedCount} 个节点已删除，但分流专用节点解绑保存失败：${cleanupErrMsg}${vaultWarn}`;
          this.profileBannerIsError = true;
        } else if (!delRes.vaultCleanupOk) {
          this.profileBannerText = `${delRes.errorMessage}${clearedNote}`;
          this.profileBannerIsError = true;
        } else {
          this.profileBannerText = `已安全删除订阅及其关联的 ${affectedCount} 个节点和密钥库条目${clearedNote}。`;
          this.profileBannerIsError = false;
        }
        this.showReselectionHintIfNeeded();
      } else {
        this.profileBannerText = delRes.errorMessage.length > 0
          ? delRes.errorMessage
          : '删除订阅写入失败，已保留原订阅及节点凭据。';
        this.profileBannerIsError = true;
      }
    } finally {
      this.isDeletingBusy = false;
    }
  }

  private async handleCheckProfileLatency(profileId: string): Promise<void> {
    if (this.profileStore === null || this.checkingLatencyProfileId.length > 0 || this.batchLatencyRunning) {
      return;
    }
    const store: ProfileStore = this.profileStore;
    const meta: StoredProfileMeta | null = store.getProfileMeta(profileId);
    const resolved: ResolvedProfileResult = store.resolveProfileForConnect(profileId);
    if (!resolved.ok || resolved.profile === null) {
      this.profileBannerText = resolved.errorMessage.length > 0 ? resolved.errorMessage : '无法读取该节点参数，延迟未知。';
      this.profileBannerIsError = true;
      return;
    }
    const targetName: string = meta !== null ? meta.name : (resolved.meta !== null ? resolved.meta.name : '节点');
    const targetSourceId: string = meta !== null ? meta.sourceId : '';
    const serverHost: string = resolved.profile.server;
    const serverPort: number = resolved.profile.serverPort;
    this.activeSingleLatencyUiToken += 1;
    const mySingleToken: number = this.activeSingleLatencyUiToken;
    this.checkingLatencyProfileId = profileId;
    try {
      const item: BatchLatencyItemResult = await this.batchLatencyCoordinator.runSingle(
        {
          profileId: profileId,
          label: targetName,
          sourceId: targetSourceId
        },
        async (_pid: string, _runId: number, cancelToken?: LatencyCancelToken): Promise<BatchLatencyProbeOutput> => {
          const probeRes = await ProfileLatencyService.probeTcpEndpoint(
            serverHost,
            serverPort,
            this.isPhysicalOnline,
            3500,
            cancelToken
          );
          return {
            reachable: probeRes.ok && probeRes.latencyMs > 0,
            latencyMs: probeRes.latencyMs,
            timedOut: !probeRes.ok && probeRes.detail.indexOf('超时') >= 0,
            errorMessage: probeRes.detail
          };
        }
      );
      if (mySingleToken !== this.activeSingleLatencyUiToken || item.status === 'cancelled') {
        return;
      }
      store.recordTcpLatencyCheckResult(profileId, item.tcpLatencyMs, item.checkedAtMs);
      this.refreshProfilesView();
      this.profileBannerText = item.status === 'tcp_reachable'
        ? `TCP 端口检测完成：${targetName} ${item.tcpLatencyMs}ms（仅端口握手，不代表代理通道已验证）`
        : `${targetName}：${item.errorMessage.length > 0 ? item.errorMessage : 'TCP 不可达'}`;
      this.profileBannerIsError = item.status !== 'tcp_reachable';
    } finally {
      if (mySingleToken === this.activeSingleLatencyUiToken) {
        this.checkingLatencyProfileId = '';
      }
    }
  }

  private cancelActiveBatchLatencyTest(reason: string): void {
    if (
      !this.batchLatencyRunning &&
      !this.batchLatencyCoordinator.isRunning() &&
      this.checkingLatencyProfileId.length === 0
    ) {
      return;
    }
    this.activeBatchLatencyUiToken += 1;
    this.activeSingleLatencyUiToken += 1;
    this.batchLatencyCoordinator.cancel(reason);
    this.batchLatencyRunning = false;
    this.batchLatencyProgressText = '';
    this.checkingLatencyProfileId = '';
    if (reason === 'user_cancelled') {
      this.profileBannerText = '已取消 TCP 延迟检测，后续迟到结果将自动丢弃。';
      this.profileBannerIsError = false;
    }
  }

  private async handleStartBatchLatencyTest(profileIds: Array<string>, scopeLabel: string): Promise<void> {
    if (this.profileStore === null || profileIds.length === 0 || this.isDeletingBusy) {
      return;
    }
    if (!this.isPhysicalOnline) {
      this.profileBannerText = '当前无物理网络，无法执行批量 TCP 延迟检测。';
      this.profileBannerIsError = true;
      return;
    }
    const store: ProfileStore = this.profileStore;
    const targets: Array<BatchLatencyTarget> = [];
    for (let i = 0; i < profileIds.length; i++) {
      const meta: StoredProfileMeta | null = store.getProfileMeta(profileIds[i]);
      if (meta !== null) {
        targets.push({
          profileId: meta.profileId,
          label: meta.name,
          sourceId: meta.sourceId
        });
      }
    }
    if (targets.length === 0) {
      return;
    }
    this.activeBatchLatencyUiToken += 1;
    const myUiToken: number = this.activeBatchLatencyUiToken;
    this.batchLatencyRunning = true;
    this.batchLatencyProgressText = `正在批量检测「${scopeLabel}」(0/${targets.length}) · 仅 TCP 端口连通，不代表代理可用`;
    const progress: BatchLatencyProgress = await this.batchLatencyCoordinator.runBatch(
      targets,
      scopeLabel,
      async (pid: string, _runId: number, cancelToken?: LatencyCancelToken): Promise<BatchLatencyProbeOutput> => {
        if (cancelToken !== undefined && cancelToken.isCancelled()) {
          return {
            reachable: false,
            latencyMs: -1,
            timedOut: false,
            errorMessage: '已取消检测'
          };
        }
        const resolved: ResolvedProfileResult = store.resolveProfileForConnect(pid);
        if (!resolved.ok || resolved.profile === null) {
          return {
            reachable: false,
            latencyMs: -1,
            timedOut: false,
            errorMessage: resolved.errorMessage.length > 0 ? resolved.errorMessage : '节点参数不可读'
          };
        }
        const probeRes = await ProfileLatencyService.probeTcpEndpoint(
          resolved.profile.server,
          resolved.profile.serverPort,
          this.isPhysicalOnline,
          3500,
          cancelToken
        );
        return {
          reachable: probeRes.ok && probeRes.latencyMs > 0,
          latencyMs: probeRes.latencyMs,
          timedOut: !probeRes.ok && probeRes.detail.indexOf('超时') >= 0,
          errorMessage: probeRes.detail
        };
      },
      (p: BatchLatencyProgress) => {
        if (myUiToken !== this.activeBatchLatencyUiToken) {
          return;
        }
        if (p.running) {
          this.batchLatencyProgressText = `批量测速「${p.scopeLabel}」${p.completedCount}/${p.totalCount}（TCP 连通 ${p.reachableCount} · 仅端口握手，不代表代理可用）`;
        }
      },
      (item: BatchLatencyItemResult, _runId: number) => {
        if (myUiToken !== this.activeBatchLatencyUiToken) {
          return;
        }
        store.recordTcpLatencyCheckResult(item.profileId, item.tcpLatencyMs, item.checkedAtMs);
        this.refreshProfilesView();
      }
    );
    // Crucial race guard: if user cancelled and immediately restarted another batch,
    // an older runBatch resolving late MUST NOT clear the newer batch's running flag or progress!
    if (myUiToken !== this.activeBatchLatencyUiToken) {
      return;
    }
    this.batchLatencyRunning = false;
    this.batchLatencyProgressText = '';
    if (!progress.cancelled) {
      this.profileBannerText = `批量 TCP 延迟检测完成（${progress.scopeLabel}）：连通 ${progress.reachableCount} / ${progress.totalCount}，超时 ${progress.timeoutCount}，失败 ${progress.failedCount}（仅 TCP 端口握手，代理可用需实际连接验证）。`;
      this.profileBannerIsError = progress.reachableCount === 0 && progress.totalCount > 0;
    }
  }

  private async handleSelectProfile(profileId: string): Promise<void> {
    if (
      this.profileStore === null ||
      this.splitStore === null ||
      this.controller === null ||
      this.probeService === null ||
      this.isSwitchingProfile
    ) {
      return;
    }
    const store: ProfileStore = this.profileStore;
    const splitStore: SplitTunnelStore = this.splitStore;
    const ctrl: ConnectionController = this.controller;
    const selfBundle: string = this.probeService.getSelfBundleName();
    ctrl.bumpConfigRevision();

    this.isSwitchingProfile = true;
    this.profileBannerText = '';
    try {
      const outcome = await ProfileSwitchCoordinator.switchProfile(profileId, {
        getCurrentState: (): ConnectionState => ctrl.getStateSnapshot().state,
        getSelectedProfileId: (): string => store.getSelectedProfileId(),
        validateCandidateProfile: (id: string): ProfileValidationCheck => {
          const r: ResolvedProfileResult = store.resolveProfileForConnect(id);
          return { ok: r.ok && r.profile !== null, errorMessage: r.errorMessage };
        },
        selectProfile: (id: string): boolean => store.selectProfile(id),
        disconnectCurrent: async (): Promise<ConnectionState> => {
          const snap = await ctrl.stopSession();
          return snap.state;
        },
        awaitDisconnectSettlement: async (timeoutMs: number): Promise<ConnectionState> => {
          const settled = await ctrl.awaitSessionSettlement(timeoutMs);
          return settled.state;
        },
        connectProfile: async (id: string): Promise<ProfileConnectAttemptResult> => {
          const r: ResolvedProfileResult = store.resolveProfileForConnect(id);
          if (!r.ok || r.profile === null) {
            return { state: ConnectionState.FAILED, errorCode: r.errorCode, errorMessage: r.errorMessage };
          }
          const splitRes: EffectiveSplitResolution = splitStore.resolveEffectiveSplitConfig(selfBundle);
          const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
            splitRes,
            r.profile.profileId
          );
          if (!extraRes.ok) {
            return {
              state: ConnectionState.FAILED,
              errorCode: extraRes.errorCode,
              errorMessage: extraRes.errorMessage
            };
          }
          const snap = await ctrl.startFormalClientSession(
            r.profile,
            splitRes,
            ProfileConfigManager.createDefaultDnsPolicy(),
            this.settingsSnap.mtu,
            this.settingsSnap.lowPowerModeEnabled,
            this.settingsSnap.autoReconnectOnNetworkSwitch,
            this.settingsSnap.allowBackgroundRun,
            extraRes.entries
          );
          return { state: snap.state, errorCode: snap.errorCode, errorMessage: snap.errorMessage };
        },
        awaitConnectSettlement: async (_id: string, timeoutMs: number): Promise<ProfileConnectAttemptResult> => {
          const settled = await ctrl.awaitSessionSettlement(timeoutMs);
          return { state: settled.state, errorCode: settled.errorCode, errorMessage: settled.errorMessage };
        },
        settlementTimeoutMs: 15000
      });

      this.refreshProfilesView();
      this.syncRuntimeAndRefreshUi();

      if (outcome.ok && outcome.switched) {
        if (
          this.pendingRefreshPayload !== null &&
          this.pendingRefreshPayload.selectedProfileIdAtPreview !== store.getSelectedProfileId()
        ) {
          this.clearPendingSubscriptionRefresh();
        }
        const meta = store.getSelectedProfileMeta();
        this.profileBannerText = `已切换至：${meta !== null ? meta.name : '新配置'}`;
        this.profileBannerIsError = false;
      } else if (!outcome.ok && outcome.errorMessage.length > 0) {
        this.profileBannerText = outcome.errorMessage;
        this.profileBannerIsError = true;
      }
    } finally {
      this.isSwitchingProfile = false;
    }
  }

  private formatCheckpointRollbackFailure(
    rb: ProfileTransactionRollbackResult | null,
    prefixReason: string
  ): string {
    if (rb !== null && rb.ok) {
      return `${prefixReason}，已完整回滚本次导入的节点与凭据。`;
    }
    const detail: string = rb !== null && rb.failedSteps.length > 0
      ? `（失败步骤：${rb.failedSteps.slice(0, 3).join('、')}）`
      : '';
    return `${prefixReason}，但自动回滚未能完整恢复原配置或凭据${detail}，请检查存储空间并核对配置列表。`;
  }

  private handleCommitCandidates(
    candidates: Array<ParsedProfileCandidate>,
    sourceKind: ImportSourceKind,
    clashRules?: ClashRuleCommitPayload
  ): boolean {
    if (this.profileStore === null) {
      return false;
    }
    const checkpoint: ProfileTransactionCheckpoint | null = clashRules !== undefined
      ? this.profileStore.captureTransactionCheckpoint()
      : null;
    const sessionBusy: boolean = this.isConnectionStateBusyForProfileMutation(this.connState);
    const res: ProfileMutationResult = this.profileStore.commitCandidates(
      candidates,
      sourceKind,
      '',
      !sessionBusy
    );
    if (!res.ok) {
      this.refreshProfilesView();
      this.profileBannerText = res.errorMessage;
      this.profileBannerIsError = true;
      return false;
    }
    this.pendingSharedNodeConflict = null;
    let clashSuffix: string = '';
    if (clashRules !== undefined) {
      if (this.splitStore === null || this.probeService === null) {
        const rb: ProfileTransactionRollbackResult | null = checkpoint !== null
          ? this.profileStore.rollbackTransactionCheckpointDetailed(checkpoint)
          : null;
        this.refreshProfilesView();
        this.profileBannerText = this.formatCheckpointRollbackFailure(rb, '分流存储尚未就绪');
        this.profileBannerIsError = true;
        return false;
      }
      const ruleRes: ClashRuleImportBatchResult = this.splitStore.importClashDomainRulesAtomically(
        clashRules.directDomains,
        clashRules.proxyDomains,
        clashRules.directExactDomains,
        clashRules.proxyExactDomains,
        this.probeService.getSelfBundleName()
      );
      this.refreshSplitView();
      if (!ruleRes.ok) {
        const rb: ProfileTransactionRollbackResult | null = checkpoint !== null
          ? this.profileStore.rollbackTransactionCheckpointDetailed(checkpoint)
          : null;
        this.refreshProfilesView();
        this.profileBannerText = this.formatCheckpointRollbackFailure(
          rb,
          `Clash 网站规则写入失败（${ruleRes.errorMessage}）`
        );
        this.profileBannerIsError = true;
        return false;
      }
      const addedDirect: number = ruleRes.addedDirectSuffixCount + ruleRes.addedDirectExactCount;
      const addedProxy: number = ruleRes.addedProxySuffixCount + ruleRes.addedProxyExactCount;
      if (addedDirect + addedProxy > 0 || ruleRes.skippedConflictCount > 0) {
        clashSuffix = ` 同时导入 Clash 网站规则（直连 +${addedDirect}，代理 +${addedProxy}${ruleRes.skippedConflictCount > 0 ? `，保留冲突原规则 ${ruleRes.skippedConflictCount} 条` : ''}）。`;
      }
    }
    this.refreshProfilesView();
    const keepRunningNote: string = sessionBusy ? '（当前连接继续使用原节点，如需切换请手动点选）' : '';
    this.profileBannerText = `已安全保存 ${res.importedCount} 个配置至平台密钥库${res.skippedDuplicateCount > 0 ? `（去重 ${res.skippedDuplicateCount} 条）` : ''}${keepRunningNote}。${clashSuffix}`;
    this.profileBannerIsError = false;
    return true;
  }

  private handleCommitSubscription(
    subName: string,
    httpsUrl: string,
    saveUrl: boolean,
    candidates: Array<ParsedProfileCandidate>,
    quotaInfo?: SubscriptionQuotaInfo,
    clashRules?: ClashRuleCommitPayload
  ): boolean {
    if (this.profileStore === null) {
      return false;
    }
    const checkpoint: ProfileTransactionCheckpoint | null = clashRules !== undefined
      ? this.profileStore.captureTransactionCheckpoint()
      : null;
    const res: ProfileMutationResult = this.profileStore.commitSubscriptionImport(
      subName,
      httpsUrl,
      saveUrl,
      candidates,
      undefined,
      quotaInfo
    );
    if (!res.ok) {
      this.refreshProfilesView();
      this.profileBannerText = res.errorMessage;
      this.profileBannerIsError = true;
      return false;
    }
    this.pendingSharedNodeConflict = null;
    this.pendingSharedNodeTargetUpdatedAtMs = 0;
    let clashSuffix: string = '';
    if (clashRules !== undefined) {
      if (this.splitStore === null || this.probeService === null) {
        const rb: ProfileTransactionRollbackResult | null = checkpoint !== null
          ? this.profileStore.rollbackTransactionCheckpointDetailed(checkpoint)
          : null;
        this.refreshProfilesView();
        this.profileBannerText = this.formatCheckpointRollbackFailure(rb, '分流存储尚未就绪');
        this.profileBannerIsError = true;
        return false;
      }
      const ruleRes: ClashRuleImportBatchResult = this.splitStore.importClashDomainRulesAtomically(
        clashRules.directDomains,
        clashRules.proxyDomains,
        clashRules.directExactDomains,
        clashRules.proxyExactDomains,
        this.probeService.getSelfBundleName()
      );
      this.refreshSplitView();
      if (!ruleRes.ok) {
        const rb: ProfileTransactionRollbackResult | null = checkpoint !== null
          ? this.profileStore.rollbackTransactionCheckpointDetailed(checkpoint)
          : null;
        this.refreshProfilesView();
        this.profileBannerText = this.formatCheckpointRollbackFailure(
          rb,
          `Clash 网站规则写入失败（${ruleRes.errorMessage}）`
        );
        this.profileBannerIsError = true;
        return false;
      }
      const addedDirect: number = ruleRes.addedDirectSuffixCount + ruleRes.addedDirectExactCount;
      const addedProxy: number = ruleRes.addedProxySuffixCount + ruleRes.addedProxyExactCount;
      if (addedDirect + addedProxy > 0 || ruleRes.skippedConflictCount > 0) {
        clashSuffix = ` 同时导入 Clash 网站规则（直连 +${addedDirect}，代理 +${addedProxy}${ruleRes.skippedConflictCount > 0 ? `，保留冲突原规则 ${ruleRes.skippedConflictCount} 条` : ''}）。`;
      }
    }
    this.refreshProfilesView();
    const vaultWarn: string = res.vaultCleanupWarning !== undefined && res.vaultCleanupWarning.length > 0
      ? res.vaultCleanupWarning
      : '';
    this.profileBannerText = `订阅导入完成：新增 ${res.importedCount} 条，更新 ${res.updatedCount} 条（凭据已受安全存储保护）。${clashSuffix}${vaultWarn}`;
    this.profileBannerIsError = vaultWarn.length > 0;
    return true;
  }

  private async handleQrScanRequest(
    onResult: (ok: boolean, canceled: boolean, rawText: string, errMsg: string) => void
  ): Promise<void> {
    if (this.isScanningQr) {
      return;
    }
    this.isScanningQr = true;
    try {
      let ctx: common.UIAbilityContext | null = null;
      try {
        ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      } catch (_ctxErr) {
        ctx = null;
      }
      const res = await QrScanService.scanQrCode(ctx);
      onResult(res.ok, res.canceled, res.rawText, res.errorMessage);
    } finally {
      this.isScanningQr = false;
    }
  }

  private computeSubProfileIdsSnapshotHash(sourceId: string): string {
    const ids: Array<string> = this.collectSubscriptionProfileIds(sourceId).slice().sort();
    return ids.join(',');
  }

  private computeSubscriptionDiffSignature(
    diff: SubscriptionRefreshDiff,
    affectedApps: Array<string>
  ): string {
    const removed: Array<string> = diff.removedProfileIds !== undefined
      ? diff.removedProfileIds.slice().sort()
      : [];
    const affected: Array<string> = diff.affectedProfileIds !== undefined
      ? diff.affectedProfileIds.slice().sort()
      : [];
    const apps: Array<string> = affectedApps.slice().sort();
    return `${diff.sourceId}|a=${diff.addedCount}|u=${diff.updatedCount}|r=${diff.removedCount}|selRem=${diff.selectedProfileWillBeRemoved ? '1' : '0'}|rem=${removed.join(',')}|aff=${affected.join(',')}|apps=${apps.join(',')}`;
  }

  private async handleRefreshSubscription(sourceId: string): Promise<void> {
    if (this.profileStore === null || this.isFetchingSubscription) {
      return;
    }
    const metaBefore: StoredSubscriptionMeta | null = this.profileStore.getSubscriptionMeta(sourceId);
    if (metaBefore === null) {
      this.profileBannerText = '该订阅已不存在，无法刷新。';
      this.profileBannerIsError = true;
      return;
    }
    const expectedRev: number = metaBefore.revision !== undefined && metaBefore.revision > 0 ? metaBefore.revision : 1;
    const savedUrl: string | null = this.profileStore.loadSubscriptionUrlFromVault(sourceId);
    if (savedUrl === null) {
      this.profileBannerText = '该订阅未在安全存储中保留更新地址，请手动重新导入正文。';
      this.profileBannerIsError = true;
      return;
    }
    if (!this.autoRefreshCoordinator.tryBeginManualRefresh(sourceId)) {
      this.profileBannerText = '该订阅正在检查更新中，请稍候…';
      this.profileBannerIsError = false;
      return;
    }
    this.isFetchingSubscription = true;
    this.clearPendingSubscriptionRefresh();
    const fetchToken: number = this.subscriptionPreviewToken;
    this.profileBannerText = '正在拉取最新 HTTPS 订阅并计算变更差异…';
    this.profileBannerIsError = false;
    let succeeded: boolean = false;
    try {
      const fetched = await SubscriptionFetchService.fetchHttpsSubscription(savedUrl);
      // Re-verify source existence, revision, token, and URL right after async fetch completes
      if (this.profileStore === null || fetchToken !== this.subscriptionPreviewToken) {
        return;
      }
      const afterFetchCheck: SubscriptionRefreshValidation = this.profileStore.verifySubscriptionForRefresh(
        sourceId,
        expectedRev,
        savedUrl,
        false
      );
      if (!afterFetchCheck.valid) {
        this.profileBannerText = afterFetchCheck.reasonZh;
        this.profileBannerIsError = true;
        return;
      }
      if (!fetched.ok) {
        this.profileBannerText = fetched.errorMessage;
        this.profileBannerIsError = true;
        return;
      }
      const parsed = ProfileImportParser.parseImportContent(fetched.bodyText, 'https_subscription');
      if (!parsed.valid) {
        this.profileBannerText = parsed.errors.join('；');
        this.profileBannerIsError = true;
        return;
      }
      succeeded = true;
      const latestMeta: StoredSubscriptionMeta | null = this.profileStore.getSubscriptionMeta(sourceId);
      const subName: string = latestMeta !== null ? latestMeta.name : metaBefore.name;
      const diff: SubscriptionRefreshDiff = this.profileStore.computeSubscriptionRefreshDiff(
        sourceId,
        parsed.candidates
      );
      const hasNodeDelta: boolean = diff.addedCount > 0 || diff.updatedCount > 0 || diff.removedCount > 0;
      if (!hasNodeDelta) {
        this.profileStore.updateSubscriptionMetadataOnly(sourceId, fetched.quotaInfo, Date.now());
        this.refreshProfilesView();
        this.profileBannerText = fetched.quotaInfo !== undefined
          ? `订阅「${subName}」节点列表无变化，已独立更新有效流量与到期信息。`
          : `订阅「${subName}」已是最新，无需改动节点配置。`;
        this.profileBannerIsError = false;
        return;
      }
      const affectedApps: Array<string> = this.splitStore !== null && diff.affectedProfileIds.length > 0
        ? this.splitStore.getAppsReferencingProfiles(diff.affectedProfileIds)
        : [];
      this.subscriptionPreviewToken += 1;
      this.pendingRefreshPayload = {
        previewToken: this.subscriptionPreviewToken,
        sourceId: sourceId,
        sourceRevision: afterFetchCheck.currentRevision,
        requireAutoRefreshEnabled: false,
        subName: subName,
        savedUrl: savedUrl,
        selectedProfileIdAtPreview: this.profileStore.getSelectedProfileId(),
        profileIdsSnapshotHash: this.computeSubProfileIdsSnapshotHash(sourceId),
        diffSignature: this.computeSubscriptionDiffSignature(diff, affectedApps),
        candidates: parsed.candidates,
        diff: diff,
        quotaInfo: fetched.quotaInfo
      };
      this.pendingRefreshDiff = diff;
      this.pendingRefreshAffectedApps = affectedApps;
      this.pendingRefreshFromAutoCheck = false;
      this.profileBannerText = `已获取订阅更新预览（+${diff.addedCount} / ~${diff.updatedCount} / -${diff.removedCount}），请确认后再提交。`;
      this.profileBannerIsError = false;
    } finally {
      this.autoRefreshCoordinator.finishManualRefresh(sourceId, succeeded);
      this.isFetchingSubscription = false;
    }
  }

  private clearPendingSubscriptionRefresh(): void {
    this.subscriptionPreviewToken += 1;
    this.pendingRefreshPayload = null;
    this.pendingRefreshDiff = null;
    this.pendingRefreshAffectedApps = [];
    this.pendingRefreshFromAutoCheck = false;
  }

  private revalidatePendingSubscriptionRefresh(
    pending: PendingSubscriptionRefresh
  ): boolean {
    if (this.profileStore === null) {
      this.clearPendingSubscriptionRefresh();
      return false;
    }
    if (
      this.pendingRefreshPayload === null ||
      this.pendingRefreshPayload.previewToken !== pending.previewToken ||
      pending.previewToken !== this.subscriptionPreviewToken
    ) {
      // NEVER call clearPendingSubscriptionRefresh() here: a stale preview callback must NOT
      // clear a newer active preview that already replaced it!
      if (this.pendingRefreshPayload === null) {
        this.profileBannerText = '订阅更新预览已取消或过期，已中止旧提交。';
        this.profileBannerIsError = true;
      }
      return false;
    }
    const sourceCheck: SubscriptionRefreshValidation = this.profileStore.verifySubscriptionForRefresh(
      pending.sourceId,
      pending.sourceRevision,
      pending.savedUrl,
      pending.requireAutoRefreshEnabled
    );
    if (!sourceCheck.valid) {
      this.clearPendingSubscriptionRefresh();
      this.profileBannerText = sourceCheck.reasonZh;
      this.profileBannerIsError = true;
      return false;
    }
    const liveSelectedId: string = this.profileStore.getSelectedProfileId();
    const liveProfileIdsHash: string = this.computeSubProfileIdsSnapshotHash(pending.sourceId);
    const liveDiff: SubscriptionRefreshDiff = this.profileStore.computeSubscriptionRefreshDiff(
      pending.sourceId,
      pending.candidates
    );
    const liveAffectedApps: Array<string> = this.splitStore !== null && liveDiff.affectedProfileIds.length > 0
      ? this.splitStore.getAppsReferencingProfiles(liveDiff.affectedProfileIds)
      : [];
    const liveDiffSig: string = this.computeSubscriptionDiffSignature(liveDiff, liveAffectedApps);
    if (
      liveSelectedId !== pending.selectedProfileIdAtPreview ||
      liveProfileIdsHash !== pending.profileIdsSnapshotHash ||
      liveDiffSig !== pending.diffSignature
    ) {
      // Refresh preview card honestly with latest diff & affected apps instead of applying stale preview!
      this.subscriptionPreviewToken += 1;
      this.pendingRefreshPayload = {
        previewToken: this.subscriptionPreviewToken,
        sourceId: pending.sourceId,
        sourceRevision: sourceCheck.currentRevision,
        requireAutoRefreshEnabled: pending.requireAutoRefreshEnabled,
        subName: pending.subName,
        savedUrl: pending.savedUrl,
        selectedProfileIdAtPreview: liveSelectedId,
        profileIdsSnapshotHash: liveProfileIdsHash,
        diffSignature: liveDiffSig,
        candidates: pending.candidates,
        diff: liveDiff,
        quotaInfo: pending.quotaInfo
      };
      this.pendingRefreshDiff = liveDiff;
      this.pendingRefreshAffectedApps = liveAffectedApps;
      this.profileBannerText = '当前活动节点、订阅成员或应用指定绑定在预览后已变化，已为您刷新最新差异预览，请重新核对后确认。';
      this.profileBannerIsError = true;
      return false;
    }
    return true;
  }

  private async handleConfirmSubscriptionRefresh(): Promise<void> {
    if (this.profileStore === null || this.pendingRefreshPayload === null) {
      return;
    }
    const pending: PendingSubscriptionRefresh = this.pendingRefreshPayload;
    // Re-verify source, previewToken, active selection, profile set, diff, and affected apps BEFORE stopping session
    if (!this.revalidatePendingSubscriptionRefresh(pending)) {
      return;
    }
    const removedIdsPlanned: Array<string> = pending.diff.removedProfileIds !== undefined
      ? pending.diff.removedProfileIds.slice()
      : [];
    const affectedIdsPlanned: Array<string> = pending.diff.affectedProfileIds !== undefined
      ? pending.diff.affectedProfileIds.slice()
      : removedIdsPlanned;
    const pinnedRemovedBefore: Array<string> = this.splitStore !== null && removedIdsPlanned.length > 0
      ? this.splitStore.getAppsReferencingProfiles(removedIdsPlanned)
      : [];
    const runningIds: Array<string> = this.getRunningSessionProtectedProfileIds();
    let affectsRunningSessionNode: boolean = false;
    for (let i = 0; i < runningIds.length; i++) {
      if (
        removedIdsPlanned.indexOf(runningIds[i]) >= 0 ||
        affectedIdsPlanned.indexOf(runningIds[i]) >= 0
      ) {
        affectsRunningSessionNode = true;
        break;
      }
    }
    const subIdsBefore: Array<string> = this.collectSubscriptionProfileIds(pending.sourceId);
    if (
      (affectsRunningSessionNode || pending.diff.selectedProfileWillBeRemoved || pinnedRemovedBefore.length > 0) &&
      this.isConnectionStateBusyForProfileMutation(this.connState)
    ) {
      const stopped: boolean = await this.ensureSessionStoppedBeforeDelete();
      if (!stopped) {
        this.profileBannerText = '当前活动节点或应用指定节点将被此次更新移除/改写，但未能确认停止会话，已取消更新并保留原配置。';
        this.profileBannerIsError = true;
        return;
      }
      // Re-verify ALL invariants AGAIN after awaiting async session stop
      if (!this.revalidatePendingSubscriptionRefresh(pending)) {
        return;
      }
    }
    const res: ProfileMutationResult = this.profileStore.commitSubscriptionImport(
      pending.subName,
      pending.savedUrl,
      true,
      pending.candidates,
      pending.sourceId,
      pending.quotaInfo,
      pending.sourceRevision,
      true
    );
    if (this.pendingRefreshPayload !== null && this.pendingRefreshPayload.previewToken === pending.previewToken) {
      this.clearPendingSubscriptionRefresh();
    }
    if (res.ok) {
      this.pendingSharedNodeConflict = null;
      this.pendingSharedNodeTargetUpdatedAtMs = 0;
    }
    let clearedNote: string = '';
    let cleanupWarning: string = '';
    if (res.ok && this.splitStore !== null && this.probeService !== null && subIdsBefore.length > 0) {
      const subIdsAfter: Array<string> = this.collectSubscriptionProfileIds(pending.sourceId);
      const removedIds: Array<string> = [];
      for (let i = 0; i < subIdsBefore.length; i++) {
        if (subIdsAfter.indexOf(subIdsBefore[i]) < 0) {
          removedIds.push(subIdsBefore[i]);
        }
      }
      if (removedIds.length > 0) {
        const affectedApps: Array<string> = this.splitStore.getAppsReferencingProfiles(removedIds);
        // Unconditionally scrub active, confirmed, undo (preManualPresetSnapshot), and appliedSplitSnapshot!
        const cleanupRes: DeletedProfileCleanupResult = this.splitStore.clearDeletedProfileAssignmentsDetailed(
          removedIds,
          this.probeService.getSelfBundleName()
        );
        SplitTunnelStore.scrubDeletedProfilesInSnapshot(this.appliedSplitSnapshot, removedIds);
        if (cleanupRes.ok) {
          this.refreshSplitView();
          const names: Array<string> = cleanupRes.affectedApps.length > 0 ? cleanupRes.affectedApps : affectedApps;
          if (names.length > 0) {
            clearedNote = `，并将 ${names.join('、')} 的已移除节点绑定改回跟随主节点`;
          }
        } else {
          cleanupWarning = `（但分流专用节点解绑保存失败：${cleanupRes.errorMessage}）`;
        }
      }
    }
    this.refreshProfilesView();
    const vaultWarn: string = res.vaultCleanupWarning !== undefined && res.vaultCleanupWarning.length > 0
      ? res.vaultCleanupWarning
      : '';
    if (res.ok && (cleanupWarning.length > 0 || vaultWarn.length > 0)) {
      this.profileBannerText = `订阅已更新：新增 ${res.importedCount} 条，保留更新 ${res.updatedCount} 条（移除 ${pending.diff.removedCount} 条${clearedNote}）${cleanupWarning}${vaultWarn}`;
      this.profileBannerIsError = true;
    } else {
      this.profileBannerText = res.ok
        ? `订阅已更新：新增 ${res.importedCount} 条，保留更新 ${res.updatedCount} 条（移除 ${pending.diff.removedCount} 条${clearedNote}）。`
        : res.errorMessage;
      this.profileBannerIsError = !res.ok;
    }
    if (res.ok && pending.diff.selectedProfileWillBeRemoved) {
      this.showReselectionHintIfNeeded();
    }
  }

  private handleCancelSubscriptionRefresh(): void {
    const cancelledPayload: PendingSubscriptionRefresh | null = this.pendingRefreshPayload;
    const fromAuto: boolean = this.pendingRefreshFromAutoCheck;
    this.clearPendingSubscriptionRefresh();
    if (fromAuto && cancelledPayload !== null && this.profileStore !== null) {
      const stillValid: SubscriptionRefreshValidation = this.profileStore.verifySubscriptionForRefresh(
        cancelledPayload.sourceId,
        cancelledPayload.sourceRevision,
        cancelledPayload.savedUrl,
        true
      );
      if (stillValid.valid) {
        // Advance check timestamp so cancelling an auto-check preview does not loop-prompt or starve other sources.
        this.profileStore.updateSubscriptionMetadataOnly(cancelledPayload.sourceId, undefined, Date.now());
        this.refreshProfilesView();
      }
    }
    this.profileBannerText = '已取消订阅更新，原配置与受保护凭据未受影响。';
    this.profileBannerIsError = false;
  }

  private handleToggleSubscriptionAutoRefresh(sourceId: string, enabled: boolean): void {
    if (this.profileStore === null) {
      return;
    }
    const ok: boolean = this.profileStore.setSubscriptionAutoRefresh(sourceId, enabled, 24);
    if (
      ok &&
      !enabled &&
      this.pendingRefreshFromAutoCheck &&
      this.pendingRefreshPayload !== null &&
      this.pendingRefreshPayload.sourceId === sourceId
    ) {
      this.clearPendingSubscriptionRefresh();
    }
    this.refreshProfilesView();
    if (ok) {
      this.profileBannerText = enabled
        ? '已开启前台到期自动检查更新（每 24 小时仅前台触发，有变动会先展示差异供您确认）。'
        : '已关闭该订阅的前台到期自动检查更新。';
      this.profileBannerIsError = false;
    } else {
      this.profileBannerText = '该订阅未加密保存更新地址，无法开启自动检查更新。';
      this.profileBannerIsError = true;
    }
  }

  private async checkDueSubscriptionsInForeground(): Promise<void> {
    if (
      this.profileStore === null ||
      !this.uiVisible ||
      !this.isScreenActiveUi ||
      !this.isPhysicalOnline ||
      this.isFetchingSubscription ||
      this.pendingRefreshPayload !== null
    ) {
      return;
    }
    const dueList: Array<AutoRefreshDueCandidate> = this.autoRefreshCoordinator.findDueSubscriptions(
      this.profileStore.listSubscriptions(),
      this.uiVisible,
      this.isScreenActiveUi,
      this.isPhysicalOnline
    );
    if (dueList.length === 0) {
      return;
    }

    this.isFetchingSubscription = true;
    try {
      // Fair serial check across ALL due sources (oldest-checked first). Unchanged sources persist
      // their real check timestamp & updated quota/expiry metadata and proceed to the next source;
      // sources with real node changes pause cleanly for user diff confirmation.
      for (let idx = 0; idx < dueList.length; idx++) {
        if (
          this.profileStore === null ||
          !this.uiVisible ||
          !this.isScreenActiveUi ||
          !this.isPhysicalOnline ||
          this.pendingRefreshPayload !== null
        ) {
          break;
        }
        const nextDue: AutoRefreshDueCandidate = dueList[idx];
        const metaBefore: StoredSubscriptionMeta | null = this.profileStore.getSubscriptionMeta(nextDue.sourceId);
        if (metaBefore === null || metaBefore.autoRefreshEnabled !== true) {
          continue;
        }
        const expectedRev: number = metaBefore.revision !== undefined && metaBefore.revision > 0 ? metaBefore.revision : 1;
        const gen: number = this.autoRefreshCoordinator.tryBeginRefresh(nextDue.sourceId);
        if (gen < 0) {
          continue;
        }
        const savedUrl: string | null = this.profileStore.loadSubscriptionUrlFromVault(nextDue.sourceId);
        if (savedUrl === null) {
          this.autoRefreshCoordinator.markFailure(nextDue.sourceId, gen);
          continue;
        }
        this.profileStore.markSubscriptionAutoRefreshAttempt(nextDue.sourceId, Date.now());
        const fetched = await SubscriptionFetchService.fetchHttpsSubscription(savedUrl);
        if (this.profileStore === null || !this.uiVisible || gen !== this.autoRefreshCoordinator.getGeneration()) {
          this.autoRefreshCoordinator.markFailure(nextDue.sourceId, gen);
          break;
        }
        // Re-verify source existence, revision, URL, and auto-refresh flag right after async fetch completes
        const afterFetchCheck: SubscriptionRefreshValidation = this.profileStore.verifySubscriptionForRefresh(
          nextDue.sourceId,
          expectedRev,
          savedUrl,
          true
        );
        if (!afterFetchCheck.valid) {
          this.autoRefreshCoordinator.markFailure(nextDue.sourceId, gen);
          continue;
        }
        if (!fetched.ok) {
          this.autoRefreshCoordinator.markFailure(nextDue.sourceId, gen);
          continue;
        }
        const parsed = ProfileImportParser.parseImportContent(fetched.bodyText, 'https_subscription');
        if (!parsed.valid) {
          this.autoRefreshCoordinator.markFailure(nextDue.sourceId, gen);
          continue;
        }
        if (!this.autoRefreshCoordinator.markSuccess(nextDue.sourceId, gen)) {
          break;
        }
        const diff: SubscriptionRefreshDiff = this.profileStore.computeSubscriptionRefreshDiff(
          nextDue.sourceId,
          parsed.candidates
        );
        const affectedApps: Array<string> = this.splitStore !== null && diff.affectedProfileIds.length > 0
          ? this.splitStore.getAppsReferencingProfiles(diff.affectedProfileIds)
          : [];
        const impact = SubscriptionAutoRefreshCoordinator.assessDiffImpact(diff, affectedApps);
        if (!impact.requiresUserConfirmation) {
          // Persist real successful check timestamp + updated valid quota/expiry metadata so this
          // unchanged source will NOT repeat on the next foreground check or starve other sources!
          this.profileStore.updateSubscriptionMetadataOnly(nextDue.sourceId, fetched.quotaInfo, Date.now());
          this.refreshProfilesView();
          continue;
        }
        this.subscriptionPreviewToken += 1;
        this.pendingRefreshPayload = {
          previewToken: this.subscriptionPreviewToken,
          sourceId: nextDue.sourceId,
          sourceRevision: afterFetchCheck.currentRevision,
          requireAutoRefreshEnabled: true,
          subName: nextDue.sourceName,
          savedUrl: savedUrl,
          selectedProfileIdAtPreview: this.profileStore.getSelectedProfileId(),
          profileIdsSnapshotHash: this.computeSubProfileIdsSnapshotHash(nextDue.sourceId),
          diffSignature: this.computeSubscriptionDiffSignature(diff, affectedApps),
          candidates: parsed.candidates,
          diff: diff,
          quotaInfo: fetched.quotaInfo
        };
        this.pendingRefreshDiff = diff;
        this.pendingRefreshAffectedApps = affectedApps;
        this.pendingRefreshFromAutoCheck = true;
        this.profileBannerText = `前台检测到订阅「${nextDue.sourceName}」有更新（+${diff.addedCount} / ~${diff.updatedCount} / -${diff.removedCount}），请在配置页确认差异后再应用。`;
        this.profileBannerIsError = false;
        break;
      }
    } finally {
      this.isFetchingSubscription = false;
    }
  }

  private handleImportClashCompatibleRules(
    directDomains: Array<string>,
    proxyDomains: Array<string>,
    directExactDomains: Array<string> = [],
    proxyExactDomains: Array<string> = []
  ): void {
    if (this.splitStore === null || this.probeService === null) {
      return;
    }
    const selfBundle: string = this.probeService.getSelfBundleName();
    const res: ClashRuleImportBatchResult = this.splitStore.importClashDomainRulesAtomically(
      directDomains,
      proxyDomains,
      directExactDomains,
      proxyExactDomains,
      selfBundle
    );
    this.refreshSplitView();
    if (!res.ok) {
      this.profileBannerText = `${this.profileBannerText} ${res.errorMessage}`;
      this.profileBannerIsError = true;
      return;
    }
    const addedDirectTotal: number = res.addedDirectSuffixCount + res.addedDirectExactCount;
    const addedProxyTotal: number = res.addedProxySuffixCount + res.addedProxyExactCount;
    if (addedDirectTotal + addedProxyTotal > 0 || res.skippedConflictCount > 0) {
      const exactNote: string = (res.addedDirectExactCount + res.addedProxyExactCount) > 0
        ? `，含精确主机名 ${res.addedDirectExactCount + res.addedProxyExactCount} 条`
        : '';
      this.profileBannerText = `${this.profileBannerText} 已附加导入 Clash 兼容域名规则（直连 +${addedDirectTotal}，代理 +${addedProxyTotal}${exactNote}${res.skippedConflictCount > 0 ? `，保留冲突原规则 ${res.skippedConflictCount} 条` : ''}）。`;
    }
  }

  private collectExistingProfileIds(): Array<string> {
    if (this.profileStore === null) {
      return [];
    }
    const list: Array<StoredProfileMeta> = this.profileStore.listProfiles('', 'recent', false);
    const ids: Array<string> = [];
    for (let i = 0; i < list.length; i++) {
      ids.push(list[i].profileId);
    }
    return ids;
  }

  private async handleExportBackupToFile(passphrase: string): Promise<void> {
    if (this.backupBusy) {
      return;
    }
    if (this.settingsStore === null || this.splitStore === null || this.profileStore === null) {
      this.backupStatusText = '本地存储尚未就绪，无法生成加密备份。';
      this.backupStatusIsError = true;
      return;
    }
    if (passphrase.length < BACKUP_MIN_PASSPHRASE_LENGTH) {
      this.backupStatusText = `备份加密口令长度至少需要 ${BACKUP_MIN_PASSPHRASE_LENGTH} 个字符。`;
      this.backupStatusIsError = true;
      return;
    }
    let ctx: common.UIAbilityContext | null = null;
    try {
      ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_ctxErr) {
      ctx = null;
    }
    if (ctx === null) {
      this.backupStatusText = '无法获取系统文件保存上下文，请回到主界面后重试。';
      this.backupStatusIsError = true;
      return;
    }
    this.backupBusy = true;
    this.backupStatusText = '正在使用系统加密模块生成加密备份…';
    this.backupStatusIsError = false;
    try {
      const exp: BackupExportResult = await this.backupService.exportEncryptedBackupAsync(
        passphrase,
        this.settingsStore.getSnapshot(),
        this.splitStore.captureEditableSnapshot(),
        this.profileStore.listProfiles('', 'recent', false)
      );
      if (!exp.ok) {
        this.backupExportSummaryText = '';
        this.backupStatusText = exp.errorMessage;
        this.backupStatusIsError = true;
        return;
      }
      const saveRes: BackupFileSaveResult = await HarmonyBackupFileService.saveEncryptedBackupFile(
        ctx,
        exp.envelopeJson
      );
      if (saveRes.cancelled) {
        this.backupStatusText = '已取消保存备份文件（未写出任何数据）。';
        this.backupStatusIsError = false;
        return;
      }
      if (!saveRes.ok) {
        this.backupStatusText = saveRes.errorMessage;
        this.backupStatusIsError = true;
        return;
      }
      this.backupExportSummaryText = `文件：${saveRes.displayFileName}（${saveRes.bytesWritten} B） · SHA-256 前缀 ${exp.envelopeSha256.substring(0, 16)}… · 已排除节点凭据、订阅地址、密钥与本机授权记录`;
      this.backupStatusText = `完整加密备份已保存到「${saveRes.displayFileName}」。`;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = this.backupStatusText;
    } finally {
      this.backupBusy = false;
    }
  }

  private async handleImportBackupFromFile(passphrase: string): Promise<void> {
    if (this.backupBusy) {
      return;
    }
    if (this.settingsStore === null || this.splitStore === null) {
      this.backupStatusText = '本地存储尚未就绪，无法校验备份。';
      this.backupStatusIsError = true;
      return;
    }
    if (passphrase.length < BACKUP_MIN_PASSPHRASE_LENGTH) {
      this.backupStatusText = `请先输入至少 ${BACKUP_MIN_PASSPHRASE_LENGTH} 个字符的备份解密口令，再选择文件。`;
      this.backupStatusIsError = true;
      return;
    }
    let ctx: common.UIAbilityContext | null = null;
    try {
      ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_ctxErr) {
      ctx = null;
    }
    if (ctx === null) {
      this.backupStatusText = '无法获取系统文件选择上下文，请回到主界面后重试。';
      this.backupStatusIsError = true;
      return;
    }
    this.backupRestorePreview = null;
    this.backupBusy = true;
    this.backupStatusText = '正在读取所选备份文件…';
    this.backupStatusIsError = false;
    try {
      const readRes: BackupFileReadResult = await HarmonyBackupFileService.pickAndReadEncryptedBackupFile(ctx);
      if (readRes.cancelled) {
        this.backupRestorePreview = null;
        this.backupStatusText = '已取消选择备份文件。';
        this.backupStatusIsError = false;
        return;
      }
      if (!readRes.ok) {
        this.backupRestorePreview = null;
        this.backupStatusText = readRes.errorMessage;
        this.backupStatusIsError = true;
        return;
      }
      this.backupStatusText = `正在解密并校验「${readRes.displayFileName}」（${readRes.bytesRead} B）…`;
      const preview: BackupRestorePreviewResult = await this.backupService.previewEncryptedRestoreAsync(
        readRes.contentText,
        passphrase,
        this.settingsStore.getSnapshot(),
        this.splitStore.captureEditableSnapshot(),
        this.collectExistingProfileIds()
      );
      if (!preview.ok) {
        this.backupRestorePreview = null;
        this.backupStatusText = preview.errorMessage;
        this.backupStatusIsError = true;
        this.settingsFeedbackText = preview.errorMessage;
        return;
      }
      this.backupRestorePreview = preview;
      this.backupStatusText = `已读取「${readRes.displayFileName}」：${preview.summaryZh}`;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = preview.summaryZh;
    } finally {
      this.backupBusy = false;
    }
  }

  private async handlePreviewEncryptedRestore(rawJson: string, passphrase: string): Promise<void> {
    if (this.backupBusy) {
      return;
    }
    if (this.settingsStore === null || this.splitStore === null) {
      this.backupStatusText = '本地存储尚未就绪，无法校验备份。';
      this.backupStatusIsError = true;
      this.settingsFeedbackText = this.backupStatusText;
      return;
    }
    this.backupRestorePreview = null;
    this.backupBusy = true;
    this.backupStatusText = '正在解密并校验备份内容…';
    this.backupStatusIsError = false;
    try {
      const preview: BackupRestorePreviewResult = await this.backupService.previewEncryptedRestoreAsync(
        rawJson,
        passphrase,
        this.settingsStore.getSnapshot(),
        this.splitStore.captureEditableSnapshot(),
        this.collectExistingProfileIds()
      );
      if (!preview.ok) {
        this.backupRestorePreview = null;
        this.backupStatusText = preview.errorMessage;
        this.backupStatusIsError = true;
        this.settingsFeedbackText = preview.errorMessage;
        return;
      }
      this.backupRestorePreview = preview;
      this.backupStatusText = preview.summaryZh;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = preview.summaryZh;
    } finally {
      this.backupBusy = false;
    }
  }

  private applySettingsSnapshotToRuntime(
    snap: AppSettingsDocument,
    forceQuickSurface: boolean = true
  ): void {
    this.settingsSnap = snap;
    EntryAbility.applyThemePreference(snap.themePreference, this.systemIsDarkMode);
    if (this.controller !== null) {
      this.controller.setAllowBackgroundRun(snap.allowBackgroundRun);
      this.controller.setLowPowerMode(snap.lowPowerModeEnabled);
      this.controller.setAutoReconnectEnabled(snap.autoReconnectOnNetworkSwitch);
      this.controller.setAllowFreeOsMemoryOnDrop(snap.allowFreeOsMemoryOnDrop);
      this.controller.setDisplayLocale(this.getResolvedLocale());
    }
    this.refreshSplitView();
    this.syncRuntimeAndRefreshUi();
    this.ensureForegroundDisplayTimerState();
    this.updateQuickSurfaceStatusText(forceQuickSurface);
  }

  private handleConfirmEncryptedRestore(choices: Array<BackupMissingNodeResolutionChoice>): void {
    const preview: BackupRestorePreviewResult | null = this.backupRestorePreview;
    if (
      this.backupBusy ||
      this.settingsStore === null ||
      this.splitStore === null ||
      preview === null ||
      !preview.ok ||
      preview.payload === null
    ) {
      return;
    }
    const settingsStore: AppSettingsStore = this.settingsStore;
    const splitStore: SplitTunnelStore = this.splitStore;
    const priorSettings: AppSettingsDocument = settingsStore.getSnapshot();
    const priorSplit: SplitEditableSnapshot = splitStore.captureEditableSnapshot();
    const expectedHash: string = preview.liveBaselineHash !== undefined ? preview.liveBaselineHash : '';
    const wasSessionActive: boolean = this.connState === ConnectionState.CONNECTED ||
      this.connState === ConnectionState.CONNECTING ||
      this.connState === ConnectionState.RETRYING;
    const res: BackupRestoreApplyResult = EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      choices,
      priorSettings,
      priorSplit,
      expectedHash,
      this.collectExistingProfileIds(),
      (nextSettings: AppSettingsDocument): boolean => settingsStore.restoreSnapshot(nextSettings),
      (nextSplit: SplitEditableSnapshot): boolean => splitStore.restoreEditableSnapshot(nextSplit)
    );
    if (!res.ok && (res.errorCode === 'ERR_BACKUP_PREVIEW_STALE' || res.errorCode === 'ERR_BACKUP_UNRESOLVED_MISSING_NODE')) {
      const refreshed: BackupRestorePreviewResult = EncryptedBackupService.refreshPreviewAgainstLiveConfig(
        preview,
        priorSettings,
        priorSplit,
        this.collectExistingProfileIds()
      );
      if (refreshed.ok) {
        this.backupRestorePreview = refreshed;
        this.backupStatusText = res.errorMessage;
        this.settingsFeedbackText = res.errorMessage;
      } else {
        this.backupRestorePreview = null;
        this.backupStatusText = refreshed.errorMessage.length > 0 ? refreshed.errorMessage : res.errorMessage;
        this.settingsFeedbackText = this.backupStatusText;
      }
      this.backupStatusIsError = true;
      return;
    }
    if (!res.ok && res.errorCode === 'ERR_BACKUP_REBIND_TARGET_INVALID') {
      this.backupStatusText = res.errorMessage;
      this.backupStatusIsError = true;
      this.settingsFeedbackText = res.errorMessage;
      return;
    }
    this.backupRestorePreview = null;
    if (res.ok) {
      const restoredSettings: AppSettingsDocument = settingsStore.getSnapshot();
      if (this.controller !== null) {
        this.controller.bumpConfigRevision();
      }
      // Reapply all immediate runtime preferences (allowBackgroundRun, lowPower, autoReconnect,
      // theme, locale, notification, desktop widgets) WITHOUT auto-disconnecting or auto-confirming scope.
      this.applySettingsSnapshotToRuntime(restoredSettings, true);
      const syncPlan: RestoreRuntimeSyncPlan = AppSettingsStore.analyzeRestoreRuntimeSync(
        priorSettings,
        restoredSettings,
        wasSessionActive,
        this.scopeSyncStatus.hasPendingChanges,
        this.splitResolution.requiresScopeConfirmation
      );
      const finalSummary: string = syncPlan.reconnectNoticeZh.length > 0
        ? `${res.summaryZh} ${syncPlan.reconnectNoticeZh}`
        : res.summaryZh;
      this.backupStatusText = finalSummary;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = finalSummary;
    } else {
      // Failure / rollback MUST also resync theme, locale, controller runtime prefs, notification & widgets!
      const rolledBackSettings: AppSettingsDocument = settingsStore.getSnapshot();
      this.applySettingsSnapshotToRuntime(rolledBackSettings, true);
      this.backupStatusText = res.rollbackPartialFailure
        ? `警告：${res.errorMessage}`
        : res.errorMessage;
      this.backupStatusIsError = true;
      this.settingsFeedbackText = this.backupStatusText;
    }
  }

  private handleCancelEncryptedRestore(): void {
    this.backupRestorePreview = null;
    this.backupStatusText = '已取消恢复预览，原设置与分流未改变。';
    this.backupStatusIsError = false;
  }

  private async handleVerifyReachability(): Promise<void> {
    if (this.controller === null) {
      return;
    }
    if (this.connState !== ConnectionState.CONNECTED || this.isVerifyingConnection) {
      this.setHomeFeedback('当前尚未建立稳定连接，请先连接完成后再检查。', false);
      return;
    }
    const targetProfileId: string = this.selectedProfileId;
    const eligibility: E2EChannelEligibility = this.controller.isUiChannelEligibleForDirectProbe();
    if (!eligibility.eligible) {
      // Conservative default (e.g. browser-only scope excluding LinkFlow itself):
      // NEVER expand scope silently; start user-initiated external-app verification flow instead!
      const startRes: ExternalVerificationStartResult = await this.controller.beginExternalAppVerificationAsync(
        targetProfileId
      );
      if (startRes.ok) {
        this.setHomeFeedback(
          '当前仅为你选择的应用启用了 VPN（不含 LinkFlow 自身），已记录当前流量起点。请去已选应用打开一个新网页，再回来点「查看检查结果」。',
          false,
          '查看检查结果',
          'complete_external_verify',
          '取消',
          'cancel_external_verify'
        );
      } else if (startRes.status === 'VERIFY_SAMPLE_TIMEOUT') {
        this.setHomeFeedback('暂未获取到最新流量采样，未判定直连或断流，请稍后再试。', false);
      } else {
        this.setHomeFeedback(startRes.detail, false);
      }
      this.syncRuntimeAndRefreshUi();
      return;
    }

    const ev: EndToEndEvidence = await this.controller.runAuthorizedEndToEndVerify(
      'https://www.gstatic.com/generate_204',
      true,
      targetProfileId,
      false
    );
    if (
      ev.status === 'VERIFIED_EXPECTED_CHANNEL' &&
      ev.independentEgressConfirmed === true &&
      ev.boundProfileId === targetProfileId &&
      this.selectedProfileId === targetProfileId &&
      this.connState === ConnectionState.CONNECTED &&
      ev.latencyMs > 0 &&
      this.profileStore !== null &&
      targetProfileId.length > 0
    ) {
      this.profileStore.recordVerifiedLatency(targetProfileId, ev.latencyMs);
      this.refreshProfilesView();
      this.setHomeFeedback(`连接检查通过（${ev.latencyMs} ms，已核实预期出口与同会话双向流量增量）。`, false);
    } else if (ev.status === 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED') {
      this.setHomeFeedback(
        '已观察到流量，出口未确认（总收发增量仅说明隧道有流量经过，不能将其他后台流量视为该应用或指定出口已验证）。',
        false
      );
    } else if (ev.status === 'VERIFY_SAMPLE_TIMEOUT') {
      this.setHomeFeedback('暂未获取到最新流量采样，未判定直连或断流，请稍后重新检查。', false);
    } else if (ev.status === 'VERIFY_INVALIDATED') {
      this.setHomeFeedback('检查期间发生了切网、换节点或断开，旧结果已作废，未写入当前节点。', false);
    } else if (ev.status === 'TARGET_ERROR') {
      this.setHomeFeedback(ev.detail, false);
    } else if (ev.status === 'CHANNEL_BYPASSED') {
      const fallbackStart: ExternalVerificationStartResult = await this.controller.beginExternalAppVerificationAsync(
        targetProfileId
      );
      if (fallbackStart.ok) {
        this.setHomeFeedback(
          '当前应用范围不包含 LinkFlow 自身，已记录流量起点。请去已选应用打开新网页，再回来点「查看检查结果」。',
          false,
          '查看检查结果',
          'complete_external_verify',
          '取消',
          'cancel_external_verify'
        );
      } else {
        this.setHomeFeedback(fallbackStart.detail, false);
      }
    } else {
      this.setHomeFeedback(ev.detail, true);
    }
    this.syncRuntimeAndRefreshUi();
  }

  private async handleCompleteExternalVerify(): Promise<void> {
    if (this.controller === null) {
      return;
    }
    const ev: EndToEndEvidence = await this.controller.completeExternalAppVerificationAsync(
      false,
      false,
      '用户在已选应用打开新页面'
    );
    if (ev.status === 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED') {
      this.setHomeFeedback(
        '已观察到流量，出口未确认（总收发增量仅证明隧道有流量经过，不能将其他后台流量当成该应用或指定出口已验证）。',
        false
      );
    } else if (ev.status === 'VERIFY_SAMPLE_TIMEOUT') {
      this.setHomeFeedback(
        '暂未获取到最新流量采样，未判定直连或断流，请稍后再点「查看检查结果」。',
        false,
        '查看检查结果',
        'complete_external_verify',
        '取消',
        'cancel_external_verify'
      );
    } else if (ev.status === 'VERIFY_INVALIDATED') {
      this.setHomeFeedback('检查期间发生了切网、换节点或断开，旧记录已作废。', false);
    } else if (ev.status === 'CHANNEL_BYPASSED') {
      this.setHomeFeedback(
        '尚未观察到新的隧道流量增长，请确认已在已选应用中打开未缓存新页面，再重试检查（未判定断流）。',
        false,
        '再次查看结果',
        'complete_external_verify',
        '取消',
        'cancel_external_verify'
      );
    } else {
      this.setHomeFeedback(ev.detail, true);
    }
    this.syncRuntimeAndRefreshUi();
  }

  private handleFeedbackAction(): void {
    this.dispatchFeedbackActionKind(this.homeFeedbackActionKind);
  }

  private handleFeedbackSecondaryAction(): void {
    this.dispatchFeedbackActionKind(this.homeFeedbackSecondaryActionKind);
  }

  private dispatchFeedbackActionKind(kind: string): void {
    if (kind === 'open_profiles') {
      this.activeTab = 1;
      this.showImportModal = true;
      this.clearHomeFeedback();
    } else if (kind === 'open_split') {
      this.activeTab = 2;
      this.clearHomeFeedback();
    } else if (kind === 'retry_connect') {
      void this.handleToggleConnection();
    } else if (kind === 'complete_external_verify') {
      void this.handleCompleteExternalVerify();
    } else if (kind === 'cancel_external_verify') {
      if (this.controller !== null) {
        this.controller.cancelExternalAppVerification();
      }
      this.clearHomeFeedback();
    } else if (kind === 'reverify_connection' && this.controller !== null) {
      this.clearHomeFeedback();
      void this.controller.triggerManualReverifyNow().then(() => {
        this.syncRuntimeAndRefreshUi();
      });
    } else if (kind === 'safe_disconnect' && this.controller !== null) {
      if (this.isStoppingBusy) {
        return;
      }
      this.isStoppingBusy = true;
      this.clearHomeFeedback();
      void this.controller.safeResetUnverifiedSession('user_safe_reset_timeout').then(() => {
        this.syncRuntimeAndRefreshUi();
      }).finally(() => {
        this.isStoppingBusy = false;
      });
    }
  }

  private handleSavedTargetNode(res: SplitMutationResult, stableId: string, profileId: string, hint: string): void {
    this.handleApplySplitMutation(res, hint);
    if (res.ok && profileId.trim().length > 0 && this.splitStore !== null) {
      const warning: string = this.splitStore.describeDedicatedNodeProxyConflictZh(stableId);
      if (warning.length > 0) {
        this.splitFeedbackText = warning + (res.requiresConfirmation ? '请先在上方确认范围。' : '');
        this.splitFeedbackError = true;
      }
    }
  }

  private handleApplySplitMutation(res: SplitMutationResult, successHint: string): void {
    if (res.ok && this.controller !== null) {
      this.controller.bumpConfigRevision();
    }
    this.refreshSplitView();
    const timingSuffix: string = this.scopeSyncStatus.isSessionActive ? '重新连接后生效' : '下次连接生效';
    if (!res.ok) {
      this.splitFeedbackText = res.errorMessage;
      this.splitFeedbackError = true;
    } else if (res.requiresConfirmation) {
      this.splitFeedbackText = `${successHint}；范围已扩大，请在上方确认后再使用。`;
      this.splitFeedbackError = false;
    } else if (res.skippedUnverifiedCount > 0) {
      this.splitFeedbackText = '暂时无法识别这个应用，设置还没生效。';
      this.splitFeedbackError = true;
    } else {
      this.splitFeedbackText = `${successHint}（${timingSuffix}）。`;
      this.splitFeedbackError = false;
    }
  }

  private resolvedThemeMode(): AppThemeMode {
    return AppSettingsStore.resolveEffectiveTheme(this.settingsSnap.themePreference, this.systemIsDarkMode);
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.resolvedThemeMode());
  }

  onSystemThemeChanged(): void {
    EntryAbility.applyThemePreference(this.settingsSnap.themePreference, this.systemIsDarkMode);
    this.updateQuickSurfaceStatusText(false);
  }

  private recomputeLayoutMetrics(): void {
    this.layoutMetrics = ResponsiveLayoutPolicy.compute({
      windowWidthVp: this.windowWidthVp > 0 ? this.windowWidthVp : 360,
      windowHeightVp: this.windowHeightVp > 0 ? this.windowHeightVp : 780,
      fontScale: this.systemFontScale > 0 ? this.systemFontScale : 1.0,
      bottomSafeInsetVp: this.bottomAvoidVp > 0 ? this.bottomAvoidVp : 0
    });
  }

  onSystemConfigChanged(): void {
    this.recomputeLayoutMetrics();
    if (this.controller !== null) {
      this.controller.setDisplayLocale(this.getResolvedLocale());
    }
    this.updateQuickSurfaceStatusText(false);
  }

  onWindowMetricsChanged(): void {
    this.recomputeLayoutMetrics();
  }

  @Builder
  private buildBottomTabItem(tabIdx: number, iconRes: Resource, label: string) {
    Column({ space: 3 }) {
      Row() {
        Image(iconRes)
          .width(21)
          .height(21)
          .objectFit(ImageFit.Contain)
          .fillColor(this.activeTab === tabIdx && this.subPage === 'none'
            ? this.palette().primaryBlue
            : this.palette().textMuted)
          .scale({
            x: this.activeTab === tabIdx && this.subPage === 'none' ? 1.06 : 1.0,
            y: this.activeTab === tabIdx && this.subPage === 'none' ? 1.06 : 1.0
          })
          .animation({ duration: 200, curve: Curve.FastOutSlowIn })
          .alt($r('app.media.ic_app_generic'))
      }
      .width(52)
      .height(30)
      .borderRadius(15)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.activeTab === tabIdx && this.subPage === 'none'
        ? this.palette().tabPillBg
        : Color.Transparent)
      .animation({ duration: 220, curve: Curve.FastOutSlowIn })

      Text(label)
        .fontSize(11)
        .lineHeight(14)
        .fontWeight(this.activeTab === tabIdx && this.subPage === 'none' ? 600 : FontWeight.Normal)
        .fontColor(this.activeTab === tabIdx && this.subPage === 'none'
          ? this.palette().primaryBlue
          : this.palette().textMuted)
    }
    .layoutWeight(1)
    .height(62)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText(`${label}标签页${this.activeTab === tabIdx && this.subPage === 'none' ? '，当前已选中' : ''}`)
    .onClick(() => {
      if (this.activeTab === 1 && tabIdx !== 1) {
        this.cancelActiveBatchLatencyTest('left_profiles_tab');
      }
      this.subPage = 'none';
      this.activeTab = tabIdx;
      if (tabIdx === 0) {
        this.syncRuntimeAndRefreshUi();
      } else if (tabIdx === 1) {
        this.refreshProfilesView();
      } else if (tabIdx === 2) {
        this.refreshDeviceAppDiscovery();
        this.refreshSplitView();
      } else if (tabIdx === 3) {
        this.settingsFeedbackText = '';
        this.syncRuntimeAndRefreshUi();
      }
      this.ensureForegroundDisplayTimerState();
    })
  }

  build() {
    Column() {
      // Main Content Area (6 Real Screens: 4 primary tabs + 2 subpages)
      Column() {
        if (this.subPage === 'traffic_stats') {
          TrafficStatsView({
            themeMode: this.resolvedThemeMode(),
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            periodView: this.statsPeriodView,
            activeSessionDurationMs: this.connectedDurationMs,
            canStepForward: this.canStepStatsForward(),
            onBack: () => {
              this.subPage = 'none';
              this.ensureForegroundDisplayTimerState();
            },
            onSwitchPeriod: (kind: 'daily' | 'weekly') => {
              this.statsPeriodKind = kind;
              this.refreshTrafficStatsView();
            },
            onStepDate: (deltaDays: number) => {
              const candidate: number = this.statsAnchorMs + deltaDays * 86400000;
              const now: number = Date.now();
              this.statsAnchorMs = candidate > now ? now : candidate;
              this.refreshTrafficStatsView();
            }
          })
        } else if (this.subPage === 'diagnostics_log') {
          DiagnosticsLogView({
            themeMode: this.resolvedThemeMode(),
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            events: this.logEvents,
            exportedPath: this.exportedReportPath,
            exportedPreviewJson: this.exportedPreviewJson,
            ipv6CoverageNote: this.ipv6CoverageNote,
            onBack: () => {
              this.subPage = 'none';
            },
            onRefreshLogs: () => {
              if (this.probeService !== null) {
                this.logEvents = this.probeService.readEvents();
              }
            },
            onExportAnonymous: () => {
              if (this.controller !== null) {
                const exp: AnonymousDiagnosticsExport = this.controller.exportAnonymousDiagnosticsReport();
                this.exportedReportPath = exp.path ?? '导出失败：沙箱文件写入不可用';
                this.exportedPreviewJson = exp.previewJson;
              }
            }
          })
        } else if (this.activeTab === 0) {
          HomeTabView({
            themeMode: this.resolvedThemeMode(),
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            uiVisible: this.uiVisible && this.isScreenActiveUi && this.activeTab === 0 && this.subPage === 'none',
            connectionState: this.connState,
            isVerifyingConnection: this.isVerifyingConnection,
            isReattachTimedOut: this.isReattachTimedOut,
            verifyingConnectionDetail: this.verifyingConnectionDetail,
            verificationStage: this.verificationStage,
            feedbackMessage: this.homeFeedbackMessage,
            feedbackIsError: this.homeFeedbackIsError,
            feedbackActionLabel: this.homeFeedbackActionLabel,
            feedbackSecondaryActionLabel: this.homeFeedbackSecondaryActionLabel,
            hasProfiles: this.totalProfileCount > 0,
            totalProfileCount: this.totalProfileCount,
            selectedProfileId: this.selectedProfileId,
            activeProfileName: this.activeProfileName,
            activeProfileMetaLine: this.activeProfileMetaLine,
            quickSwitchProfiles: this.quickSwitchProfiles,
            isSwitchingProfile: this.isSwitchingProfile,
            splitScopeSummary: this.splitResolution.summaryText,
            scopeSyncStatus: this.scopeSyncStatus,
            activePlainSummary: this.activePlainSummary,
            draftPlainSummary: this.draftPlainSummary,
            pendingChangePreview: this.pendingChangePreview,
            scopeNeedsConfirmation: this.splitResolution.requiresScopeConfirmation || !this.splitResolution.valid,
            isReconnectingApply: this.isReconnectingApply,
            connectedDurationMs: this.connectedDurationMs,
            hasTrafficData: this.hasTrafficData,
            rxBytes: this.rxBytes,
            txBytes: this.txBytes,
            rxRateBps: this.rxRateBps,
            txRateBps: this.txRateBps,
            lowPowerModeEnabled: this.settingsSnap.lowPowerModeEnabled,
            isPhysicalOnline: this.isPhysicalOnline,
            isBusy: this.isBusy,
            isStoppingBusy: this.isStoppingBusy,
            ipv6CoverageNote: this.ipv6CoverageNote,
            onToggleConnection: () => {
              void this.handleToggleConnection();
            },
            onOpenAddProfile: () => {
              this.activeTab = 1;
              this.showImportModal = true;
            },
            onOpenProfilesTab: () => {
              this.activeTab = 1;
              this.refreshProfilesView();
            },
            onQuickSwitchProfile: (profileId: string) => {
              void this.handleSelectProfile(profileId);
            },
            onOpenSplitTab: () => {
              this.activeTab = 2;
              this.refreshDeviceAppDiscovery();
              this.refreshSplitView();
            },
            onReconnectApplyChanges: () => {
              void this.handleReconnectApplySplitChanges();
            },
            onRevertPendingDraft: () => {
              this.handleRevertPendingSplitDraft();
            },
            onOpenTrafficStats: () => {
              this.statsAnchorMs = Date.now();
              this.refreshTrafficStatsView();
              this.subPage = 'traffic_stats';
            },
            onOpenDiagnostics: () => {
              if (this.probeService !== null) {
                this.logEvents = this.probeService.readEvents();
              }
              this.subPage = 'diagnostics_log';
            },
            onToggleLowPower: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setLowPowerModeEnabled(enabled);
              }
              if (this.controller !== null) {
                this.controller.setLowPowerMode(enabled);
                this.ensureForegroundDisplayTimerState();
              }
            },
            onFeedbackAction: () => {
              this.handleFeedbackAction();
            },
            onFeedbackSecondaryAction: () => {
              this.handleFeedbackSecondaryAction();
            },
            onDismissFeedback: () => {
              this.clearHomeFeedback();
            },
            onVerifyReachability: () => {
              void this.handleVerifyReachability();
            }
          })
        } else if (this.activeTab === 1) {
          ProfilesTabView({
            themeMode: this.resolvedThemeMode(),
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            profiles: this.profiles,
            subscriptions: this.subscriptions,
            selectedProfileId: this.selectedProfileId,
            searchQuery: this.profileSearchQuery,
            sortMode: this.profileSortMode,
            availableOnly: this.profileAvailableOnly,
            showImportModal: this.showImportModal,
            isFetchingSubscription: this.isFetchingSubscription,
            isScanningQr: this.isScanningQr,
            isSwitchingProfile: this.isSwitchingProfile,
            isDeletingBusy: this.isDeletingBusy,
            checkingLatencyProfileId: this.checkingLatencyProfileId,
            batchLatencyRunning: this.batchLatencyRunning,
            batchLatencyProgressText: this.batchLatencyProgressText,
            pendingRefreshDiff: this.pendingRefreshDiff,
            pendingRefreshAffectedApps: this.pendingRefreshAffectedApps,
            statusBannerText: this.profileBannerText,
            statusBannerIsError: this.profileBannerIsError,
            existingDedupHashes: this.existingDedupHashes,
            existingDirectDomains: this.existingDirectDomainsUi,
            existingProxyDomains: this.existingProxyDomainsUi,
            existingDirectExactDomains: this.existingDirectExactDomainsUi,
            existingProxyExactDomains: this.existingProxyExactDomainsUi,
            onSearchChange: (q: string) => {
              this.profileSearchQuery = q;
              this.refreshProfilesView();
            },
            onCycleSortMode: () => {
              if (this.profileSortMode === 'recent') {
                this.profileSortMode = 'name';
              } else if (this.profileSortMode === 'name') {
                this.profileSortMode = 'latency';
              } else {
                this.profileSortMode = 'recent';
              }
              this.refreshProfilesView();
            },
            onToggleAvailableOnly: (avail: boolean) => {
              this.profileAvailableOnly = avail;
              this.refreshProfilesView();
            },
            onSelectProfile: (profileId: string) => {
              void this.handleSelectProfile(profileId);
            },
            onToggleFavoriteProfile: (profileId: string) => {
              if (this.profileStore !== null && this.profileStore.toggleFavorite(profileId)) {
                this.refreshProfilesView();
              }
            },
            onCheckProfileLatency: (profileId: string) => {
              void this.handleCheckProfileLatency(profileId);
            },
            onStartBatchLatencyTest: (profileIds: Array<string>, scopeLabel: string) => {
              void this.handleStartBatchLatencyTest(profileIds, scopeLabel);
            },
            onCancelBatchLatencyTest: () => {
              this.cancelActiveBatchLatencyTest('user_cancelled');
            },
            onRenameProfile: (profileId: string, newName: string) => {
              if (this.profileStore !== null && this.profileStore.renameProfile(profileId, newName)) {
                this.refreshProfilesView();
                this.profileBannerText = '已更新配置名称。';
                this.profileBannerIsError = false;
              }
            },
            onDeleteProfile: (profileId: string) => {
              void this.handleDeleteProfile(profileId);
            },
            getProfileReferencedApps: (profileId: string): Array<string> => {
              return this.splitStore !== null ? this.splitStore.getAppsReferencingProfiles([profileId]) : [];
            },
            onRefreshSubscription: (sourceId: string) => {
              void this.handleRefreshSubscription(sourceId);
            },
            onToggleSubscriptionAutoRefresh: (sourceId: string, enabled: boolean) => {
              this.handleToggleSubscriptionAutoRefresh(sourceId, enabled);
            },
            onConfirmSubscriptionRefresh: () => {
              void this.handleConfirmSubscriptionRefresh();
            },
            onCancelSubscriptionRefresh: () => {
              this.handleCancelSubscriptionRefresh();
            },
            onDeleteSubscription: (sourceId: string) => {
              void this.handleDeleteSubscription(sourceId);
            },
            getSubscriptionReferencedApps: (sourceId: string): Array<string> => {
              return this.splitStore !== null
                ? this.splitStore.getAppsReferencingProfiles(this.collectSubscriptionProfileIds(sourceId))
                : [];
            },
            onImportClashCompatibleRules: (
              directDomains: Array<string>,
              proxyDomains: Array<string>,
              directExactDomains: Array<string>,
              proxyExactDomains: Array<string>
            ) => {
              this.handleImportClashCompatibleRules(directDomains, proxyDomains, directExactDomains, proxyExactDomains);
            },
            onToggleImportModal: (open: boolean) => {
              this.showImportModal = open;
            },
            onPrivacyModeChanged: (enabled: boolean) => {
              if (enabled) {
                EntryAbility.setWindowPrivacyMode(true);
              } else if (this.uiVisible) {
                EntryAbility.setWindowPrivacyMode(false);
              }
            },
            onRequestQrScan: (
              onResult: (ok: boolean, canceled: boolean, rawText: string, errMsg: string) => void
            ) => {
              void this.handleQrScanRequest(onResult);
            },
            onCommitParsedCandidates: (
              candidates: Array<ParsedProfileCandidate>,
              sourceKind: ImportSourceKind,
              clashRules?: ClashRuleCommitPayload
            ): boolean => {
              return this.handleCommitCandidates(candidates, sourceKind, clashRules);
            },
            onFetchAndPreviewSubscription: (
              url: string,
              _subName: string,
              _saveUrl: boolean,
              onResult: (
                ok: boolean,
                body: string,
                errMsg: string,
                suggestedTitle: string,
                quotaInfo?: SubscriptionQuotaInfo
              ) => void
            ) => {
              this.isFetchingSubscription = true;
              void SubscriptionFetchService.fetchHttpsSubscription(url).then((res) => {
                this.isFetchingSubscription = false;
                onResult(res.ok, res.bodyText, res.errorMessage, res.suggestedTitle, res.quotaInfo);
              });
            },
            onCommitSubscriptionCandidates: (
              subName: string,
              httpsUrl: string,
              saveUrlForRefresh: boolean,
              candidates: Array<ParsedProfileCandidate>,
              quotaInfo?: SubscriptionQuotaInfo,
              clashRules?: ClashRuleCommitPayload
            ): boolean => {
              return this.handleCommitSubscription(subName, httpsUrl, saveUrlForRefresh, candidates, quotaInfo, clashRules);
            }
          })
        } else if (this.activeTab === 2) {
          SplitTunnelTabView({
            themeMode: this.resolvedThemeMode(),
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            showAdvancedPage: this.splitShowAdvancedPage,
            connectionState: this.isVerifyingConnection ? ConnectionState.CONNECTING : this.connState,
            isVerifyingConnection: this.isVerifyingConnection,
            isReattachTimedOut: this.isReattachTimedOut,
            splitMode: this.splitMode,
            routingPolicy: this.splitRoutingPolicy,
            allApps: this.splitAllApps,
            detectedNativeAppNames: this.splitDetectedNativeAppNames,
            probedPresenceItems: this.splitProbedPresenceItems,
            proxiedInstalledApps: this.splitProxiedInstalledApps,
            priorityApps: this.splitPriorityApps,
            quickShortcutApps: this.splitQuickShortcuts,
            moreCommonApps: this.splitMoreCommonApps,
            catalogSearchResults: this.splitCatalogSearchResults,
            availableNodes: this.allSavedNodes,
            primaryProfileId: this.selectedProfileId,
            appExceptions: this.splitAppExceptions,
            pendingAppNotes: this.splitPendingAppNotes,
            suggestionDraftPreview: this.splitSuggestionDraftPreview,
            serviceGroups: this.serviceGroupsDoc,
            scopeSyncStatus: this.scopeSyncStatus,
            activePlainSummary: this.activePlainSummary,
            draftPlainSummary: this.draftPlainSummary,
            pendingChangePreview: this.pendingChangePreview,
            preSafePlanSnapshot: this.preSafePlanSnapshot,
            preSafePlanPreview: this.preSafePlanPreview,
            expansionImpactLines: this.expansionImpactLines,
            resolution: this.splitResolution,
            rulePackStatus: this.rulePackStatus,
            api26DisclosureText: this.api26DisclosureText,
            feedbackMessage: this.splitFeedbackText,
            feedbackIsError: this.splitFeedbackError,
            isReconnectingApply: this.isReconnectingApply,
            preferredContainerHosts: this.preferredContainerHosts,
            preferredContainerServiceIds: this.preferredContainerServiceIds,
            isRefreshingAppDiscovery: this.isRefreshingAppDiscovery,
            discoveryLastUpdatedAtMs: this.discoveryLastUpdatedAtMs,
            discoveryVendorManifestNoteZh: this.discoveryVendorManifestNoteZh,
            selectablePresetApps: this.selectablePresetApps,
            selectedPresetApps: this.selectedPresetApps,
            easyAbroadChecked: this.easyAbroadChecked,
            droiTongChecked: this.droiTongChecked,
            hasManualRevertSnapshot: this.hasManualRevertSnapshot,
            appliedTrustedApplications: this.appliedTrustedApplications,
            appliedSplitMode: this.appliedSplitMode,
            appliedBlockedApplications: this.appliedBlockedApplications,
            manualConfirmationPreview: this.manualConfirmationPreview,
            pendingContainerActionPreview: this.pendingContainerActionPreview,
            pendingSharedNodeConflict: this.pendingSharedNodeConflict,
            activeRouteScope: this.activeRouteScope,
            activeScopeAvailability: this.activeScopeAvailability,
            activePrimaryProfileId: this.activePrimaryProfileId,
            rulePackContext: this.rulePackContext,
            activeRulePackContext: this.activeRulePackContext,
            activeServiceGroupsDoc: this.activeServiceGroupsDoc,
            ipv6CoverageState: this.ipv6CoverageState,
            ipv6CoverageNote: this.ipv6CoverageNote,
            onRecheckConnection: () => {
              if (this.controller !== null) {
                void this.controller.triggerManualReverifyNow().then(() => {
                  this.syncRuntimeAndRefreshUi();
                });
              } else {
                void this.refreshWithOsCheck(true);
              }
            },
            onRefreshAppDiscovery: () => {
              this.refreshDeviceAppDiscovery(true);
              this.splitFeedbackError = false;
              this.splitFeedbackText = '正在刷新本机应用检测状态（不会改动你的手动勾选）…';
            },
            onToggleContainerHostPref: (hostId: ContainerHostId, enabled: boolean) => {
              if (this.splitStore !== null) {
                this.splitStore.setPreferredContainerHost(hostId, enabled);
                this.refreshSplitView();
                const name: string = hostId === 'easyabroad' ? '出境易' : '卓易通';
                this.splitFeedbackError = false;
                this.splitFeedbackText = enabled
                  ? `已记录常用提示「${name}」，不会自动修改已选名单。`
                  : `已取消「${name}」常用提示。`;
              }
            },
            onToggleContainerServicePref: (serviceId: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const current: Array<string> = this.splitStore.getPreferredContainerServiceIds();
                const turningOn: boolean = current.indexOf(serviceId) < 0;
                const res = this.splitStore.toggleContainerRecommendedService(
                  serviceId,
                  turningOn,
                  this.probeService.getSelfBundleName()
                );
                this.handleApplySplitMutation(
                  res,
                  turningOn ? '已启用该常用服务规则（仅在已确认范围内生效）' : '已取消该常用服务规则（手动设置不受影响）'
                );
              }
            },
            onToggleContainerHostCheckbox: (hostId: ContainerHostId, checked: boolean) => {
              if (this.splitStore === null || this.probeService === null) {
                return;
              }
              const selfBundle: string = this.probeService.getSelfBundleName();
              // NEVER silently replace Huawei Browser, ALL_APPS, or BYPASS_LIST on checkbox toggle!
              if (checked) {
                this.pendingContainerActionPreview = this.splitStore.previewContainerHostAction(
                  hostId,
                  'add_to_current',
                  null,
                  selfBundle
                );
                this.splitFeedbackText = '请在上方预览范围变化并确认，或点击取消保留原名单。';
                this.splitFeedbackError = false;
                return;
              }
              this.pendingContainerActionPreview = null;
              const res: SplitMutationResult = this.splitStore.selectContainerHostPreset(
                hostId,
                false,
                null,
                false,
                selfBundle
              );
              const name: string = hostId === 'easyabroad' ? '出境易' : '卓易通';
              this.handleApplySplitMutation(res, `已从名单中取消「${name}」`);
            },
            onRequestContainerHostPlan: (hostId: ContainerHostId, routingMode: ContainerHostRoutingMode) => {
              if (this.splitStore === null || this.probeService === null) {
                return;
              }
              const selfBundle: string = this.probeService.getSelfBundleName();
              const policy: 'global_proxy' | 'overseas_proxy' = routingMode === 'host_all_to_node'
                ? 'global_proxy'
                : 'overseas_proxy';
              // Host-exclusive all-to-node MUST preview explicit replace-only scope instead of silently altering mixed lists
              const actionMode: ContainerHostActionMode = policy === 'global_proxy'
                ? 'only_this_container'
                : 'add_to_current';
              this.pendingContainerActionPreview = this.splitStore.previewContainerHostAction(
                hostId,
                actionMode,
                policy,
                selfBundle
              );
              this.splitFeedbackText = this.pendingContainerActionPreview.canApply
                ? '请在上方核对容器调整前后的名单与影响并确认。'
                : this.pendingContainerActionPreview.blockedReasonZh;
              this.splitFeedbackError = !this.pendingContainerActionPreview.canApply;
            },
            onPreviewContainerHostAction: (
              hostId: ContainerHostId,
              actionMode: ContainerHostActionMode,
              routingPolicy: 'global_proxy' | 'overseas_proxy' | null
            ) => {
              if (this.splitStore === null || this.probeService === null) {
                return;
              }
              const preview: ContainerHostChangePreview = this.splitStore.previewContainerHostAction(
                hostId,
                actionMode,
                routingPolicy,
                this.probeService.getSelfBundleName()
              );
              this.pendingContainerActionPreview = preview;
              this.splitFeedbackText = preview.canApply
                ? '已生成范围变化预览，确认后才会修改当前名单，取消无副作用。'
                : preview.blockedReasonZh;
              this.splitFeedbackError = !preview.canApply;
            },
            onConfirmContainerHostAction: () => {
              if (
                this.splitStore === null ||
                this.probeService === null ||
                this.pendingContainerActionPreview === null
              ) {
                return;
              }
              const preview: ContainerHostChangePreview = this.pendingContainerActionPreview;
              const selfBundle: string = this.probeService.getSelfBundleName();
              // Re-verify live scope immediately before committing
              const freshPreview: ContainerHostChangePreview = this.splitStore.previewContainerHostAction(
                preview.hostId,
                preview.actionMode,
                preview.routingPolicy,
                selfBundle
              );
              if (!freshPreview.canApply) {
                this.pendingContainerActionPreview = freshPreview;
                this.splitFeedbackText = freshPreview.blockedReasonZh;
                this.splitFeedbackError = true;
                return;
              }
              this.pendingContainerActionPreview = null;
              const replaceScope: boolean = freshPreview.actionMode === 'only_this_container';
              const res: SplitMutationResult = this.splitStore.selectContainerHostPreset(
                freshPreview.hostId,
                true,
                freshPreview.routingPolicy,
                replaceScope,
                selfBundle
              );
              this.handleApplySplitMutation(
                res,
                `${freshPreview.summaryZh}，确认范围后连接或重连生效`
              );
            },
            onCancelContainerHostAction: () => {
              this.pendingContainerActionPreview = null;
              this.splitFeedbackText = '已取消容器范围调整，原应用名单与分流设置未变。';
              this.splitFeedbackError = false;
            },
            onConfirmSharedNodeConflict: () => {
              if (
                this.splitStore === null ||
                this.probeService === null ||
                this.pendingSharedNodeConflict === null
              ) {
                return;
              }
              const conflict: AppTargetNodeConflictPreview = this.pendingSharedNodeConflict;
              const targetPid: string = conflict.targetProfileId.trim();
              let verifiedName: string = conflict.targetProfileName;
              if (targetPid.length > 0) {
                if (this.profileStore === null) {
                  this.pendingSharedNodeConflict = null;
                  this.pendingSharedNodeTargetUpdatedAtMs = 0;
                  this.splitFeedbackText = '配置存储尚未就绪，已取消本次专用节点变更。';
                  this.splitFeedbackError = true;
                  return;
                }
                const liveMeta: StoredProfileMeta | null = this.profileStore.getProfileMeta(targetPid);
                const liveResolved: ResolvedProfileResult = this.profileStore.resolveProfileForConnect(targetPid);
                if (liveMeta === null || !liveResolved.ok || liveResolved.profile === null) {
                  this.pendingSharedNodeConflict = null;
                  this.pendingSharedNodeTargetUpdatedAtMs = 0;
                  this.splitFeedbackText = '待确认的专用节点已被删除或凭据不可用，已取消本次变更，请重新选择可用节点。';
                  this.splitFeedbackError = true;
                  return;
                }
                if (
                  this.pendingSharedNodeTargetUpdatedAtMs > 0 &&
                  liveMeta.updatedAtMs !== this.pendingSharedNodeTargetUpdatedAtMs
                ) {
                  this.pendingSharedNodeTargetUpdatedAtMs = liveMeta.updatedAtMs;
                  this.pendingSharedNodeConflict = this.splitStore.previewAppTargetNodeAssignment(
                    conflict.stableId,
                    targetPid,
                    liveMeta.name
                  );
                  this.splitFeedbackText = '所选专用节点在预览后已更新，已为您刷新最新影响预览，请重新核对后确认。';
                  this.splitFeedbackError = true;
                  return;
                }
                verifiedName = liveMeta.name;
              }
              const selfBundle: string = this.probeService.getSelfBundleName();
              const res: SplitMutationResult = this.splitStore.setAppTargetNode(
                conflict.stableId,
                targetPid,
                verifiedName,
                selfBundle,
                true,
                conflict.conflictSnapshotHash ?? ''
              );
              if (!res.ok && res.requiresConfirmation) {
                // Live config changed before confirmation — refresh preview instead of blindly overwriting!
                this.pendingSharedNodeConflict = this.splitStore.previewAppTargetNodeAssignment(
                  conflict.stableId,
                  targetPid,
                  verifiedName
                );
                this.splitFeedbackText = res.errorMessage;
                this.splitFeedbackError = true;
                return;
              }
              this.pendingSharedNodeConflict = null;
              this.pendingSharedNodeTargetUpdatedAtMs = 0;
              const label: string = targetPid.length > 0
                ? `已按服务更新专用节点：${verifiedName}（未共用的其他服务保持原节点）`
                : '已将所选服务改回跟随当前主节点';
              this.handleSavedTargetNode(res, conflict.stableId, conflict.targetProfileId, label);
            },
            onCancelSharedNodeConflict: () => {
              this.pendingSharedNodeConflict = null;
              this.pendingSharedNodeTargetUpdatedAtMs = 0;
              this.splitFeedbackText = '已取消修改，保留原有专用节点设置。';
              this.splitFeedbackError = false;
            },
            onToggleManualPresetApp: (stableId: string, selected: boolean) => {
              if (this.splitStore === null || this.probeService === null) {
                return;
              }
              const res: SplitMutationResult = this.splitStore.toggleManualPresetApp(
                stableId,
                selected,
                false,
                this.probeService.getSelfBundleName()
              );
              this.handleApplySplitMutation(
                res,
                selected
                  ? '已勾选预设应用，确认范围后连接或重连生效'
                  : '已取消勾选该应用'
              );
            },
            onSetManualRoutingPolicy: (policy: 'global_proxy' | 'overseas_proxy') => {
              if (this.splitStore === null || this.probeService === null) {
                return;
              }
              const res: SplitMutationResult = this.splitStore.setManualSelectedRoutingPolicy(
                policy,
                this.probeService.getSelfBundleName()
              );
              const label: string = policy === 'global_proxy'
                ? '已设为「所选应用都走 VPN」（需确认范围）'
                : '已设为「按网站自动选择直连或 VPN」';
              this.handleApplySplitMutation(res, label);
            },
            onPresetPickerQueryChanged: (query: string) => {
              this.currentPresetPickerQuery = query;
              this.refreshManualPresetPickerState();
            },
            onRevertManualPresetChanges: () => {
              if (this.splitStore === null || this.probeService === null) {
                return;
              }
              const res: SplitMutationResult = this.splitStore.revertManualPresetChanges(
                this.probeService.getSelfBundleName()
              );
              this.handleApplySplitMutation(res, '已一键撤回手动选应用更改，原有名单、规则与指定节点已恢复');
            },
            onToggleAdvancedPage: (open: boolean) => {
              this.splitShowAdvancedPage = open;
            },
            onReconnectApplyChanges: () => {
              void this.handleReconnectApplySplitChanges();
            },
            onRevertPendingDraft: () => {
              this.handleRevertPendingSplitDraft();
            },
            onApplyOneTapSmartCnDirect: () => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.applyOneTapSmartCnDirect(this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(res, '已勾选 ChatGPT 与 Google 常用网站规则');
              }
            },
            onSelectRoutingPolicy: (policy: RoutingFallbackPolicy) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.setRoutingPolicy(policy, this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(res, '已更新网站分流方式');
              }
            },
            onToggleServiceGroup: (groupId: string, enable: boolean) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.toggleServiceGroup(groupId, enable, this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(res, enable ? '已启用该网站服务组' : '已关闭该网站服务组');
              }
            },
            onToggleServiceItem: (serviceId: string, enable: boolean) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.toggleServiceItem(serviceId, enable, this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(res, enable ? '已启用该网站规则' : '已关闭该网站规则');
              }
            },
            onSelectMode: (mode: SplitTunnelMode) => {
              if (this.splitStore !== null && this.probeService !== null) {
                this.splitStore.setMode(mode, false, this.probeService.getSelfBundleName());
                this.refreshSplitView();
                const timing: string = this.scopeSyncStatus.isSessionActive ? '重新连接后生效' : '下次连接生效';
                this.splitFeedbackText = this.splitResolution.requiresScopeConfirmation
                  ? '范围已扩大，请在上方查看影响并确认。'
                  : `已保存应用范围设置（${timing}）。`;
                this.splitFeedbackError = false;
              }
            },
            onConfirmScopeExpansion: () => {
              if (this.splitStore !== null && this.probeService !== null) {
                this.splitStore.setScopeExpansionConfirmed(true, this.probeService.getSelfBundleName());
                this.refreshSplitView();
                this.splitFeedbackText = this.scopeSyncStatus.isSessionActive
                  ? '已确认新的分流范围，请点击「重新连接并生效」。'
                  : '已确认新的分流范围，下次连接生效。';
                this.splitFeedbackError = false;
              }
            },
            onCancelScopeExpansion: () => {
              if (this.splitStore !== null) {
                this.splitStore.cancelPendingScopeExpansion();
                this.refreshSplitView();
                this.splitFeedbackText = '已取消扩大范围，继续保持原设置。';
                this.splitFeedbackError = false;
              }
            },
            onResetConservativeDefault: () => {
              if (this.splitStore !== null) {
                this.splitStore.resetToConservativeDefault(true);
                this.refreshSplitView();
                this.splitFeedbackText = this.scopeSyncStatus.isSessionActive
                  ? '已恢复默认设置（只管华为浏览器 · 自动选择），请点击「重新连接并生效」。'
                  : '已恢复默认设置（只管华为浏览器 · 自动选择），下次连接生效。';
                this.splitFeedbackError = false;
              }
            },
            onEnableAllAppsSmartMode: () => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.enableAllAppsSmartMode(this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(
                  res,
                  '已准备开启全部 App 用 VPN（国内直连、海外走代理），请在上方查看影响并确认'
                );
              }
            },
            onQuickExcludeInstalledApp: (bundleName: string, stableId: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.quickExcludeInstalledApp(
                  bundleName,
                  stableId,
                  this.probeService.getSelfBundleName()
                );
                this.handleApplySplitMutation(
                  res,
                  this.splitMode === SplitTunnelMode.ALLOW_LIST
                    ? '已将该应用移出代理范围'
                    : '已将该应用设为不用 VPN'
                );
              }
            },
            onRevokeSelectedApp: (bundleName: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.toggleAppSelection(bundleName, this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(res, '已更新应用列表');
              }
            },
            onToggleNativeAppInScope: (bundleName: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.toggleAppSelection(bundleName, this.probeService.getSelfBundleName());
                this.handleApplySplitMutation(res, '已更新应用范围（请在上方查看影响并确认）');
              }
            },
            onAddDomainException: (domain: string, target: 'direct' | 'proxy', matchMode?: 'suffix' | 'exact') => {
              if (this.splitStore !== null && this.probeService !== null) {
                const mode: 'suffix' | 'exact' = matchMode === 'exact' ? 'exact' : 'suffix';
                const res = this.splitStore.addUserDomainException(domain, target, this.probeService.getSelfBundleName(), mode);
                const modeLabel: string = mode === 'exact' ? '精确主机名' : '网站';
                this.handleApplySplitMutation(
                  res,
                  target === 'direct' ? `已添加直接打开的${modeLabel}规则` : `已添加用 VPN 的${modeLabel}规则`
                );
              }
            },
            onRemoveDomainException: (domain: string, target: 'direct' | 'proxy', matchMode?: 'suffix' | 'exact') => {
              if (this.splitStore !== null && this.probeService !== null) {
                const mode: 'suffix' | 'exact' = matchMode === 'exact' ? 'exact' : 'suffix';
                const res = this.splitStore.removeUserDomainException(domain, target, this.probeService.getSelfBundleName(), mode);
                this.handleApplySplitMutation(res, '已移除手动网站规则');
              }
            },
            onUpdateDomainException: (
              oldDomain: string,
              oldTarget: 'direct' | 'proxy',
              oldMatchMode: 'suffix' | 'exact',
              newDomain: string,
              newTarget: 'direct' | 'proxy',
              newMatchMode: 'suffix' | 'exact'
            ) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.updateUserDomainException(
                  oldDomain,
                  oldTarget,
                  oldMatchMode,
                  newDomain,
                  newTarget,
                  newMatchMode,
                  this.probeService.getSelfBundleName()
                );
                this.handleApplySplitMutation(res, '已更新手动网站规则');
              }
            },
            onRollbackRulePack: () => {
              if (this.rulePackManager !== null) {
                const op: RulePackOpResult = this.rulePackManager.rollbackToPrevious();
                this.refreshSplitView();
                this.splitFeedbackText = op.message;
                this.splitFeedbackError = !op.ok;
              }
            },
            onResetRulePackBaseline: () => {
              if (this.rulePackManager !== null) {
                const op: RulePackOpResult = this.rulePackManager.resetToBundledBaseline();
                this.refreshSplitView();
                this.splitFeedbackText = op.message;
                this.splitFeedbackError = !op.ok;
              }
            },
            onCatalogQueryChanged: (query: string, category: string) => {
              this.currentCatalogQuery = query;
              this.splitSuggestionDraftPreview = '';
              if (this.splitStore !== null) {
                this.splitCatalogSearchResults = query.trim().length > 0
                  ? this.splitStore.searchCatalogApps(query, category)
                  : [];
              }
            },
            onProbeSingleNativeApp: (stableId: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const probeRes: SingleAppProbeResult = HarmonyAppVisibilityService.probeSingleCandidate(stableId);
                if (probeRes.status === 'detected' && probeRes.identityRecord !== null) {
                  this.splitStore.mergeDetectedNativeIdentities(
                    [probeRes.identityRecord],
                    this.probeService.getSelfBundleName()
                  );
                  this.refreshDeviceAppDiscovery();
                  this.refreshSplitView();
                } else if (probeRes.status === 'detected_presence_only') {
                  this.refreshDeviceAppDiscovery();
                  this.refreshSplitView();
                }
                this.splitFeedbackError = probeRes.status === 'permission_or_error_unknown';
                this.splitFeedbackText = probeRes.messageZh;
              }
            },
            onEnableReferenceIdentity: (stableId: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const error: string = this.splitStore.enableReferenceIdentity(stableId, this.probeService.getSelfBundleName());
                this.refreshSplitView();
                this.splitFeedbackError = error.length > 0;
                this.splitFeedbackText = error.length > 0 ? error : '已使用核对过的标识，分流范围未变。请另选联网方式。';
              }
            },
            onSetAppException: (stableId: string, policy: AppExceptionPolicy) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.setAppException(stableId, policy, this.probeService.getSelfBundleName());
                const label: string = policy === 'auto'
                  ? '已移除该应用的单独设置'
                  : (policy === 'force_vpn' ? '已保存为总是用 VPN' : '已保存为不用 VPN');
                this.handleApplySplitMutation(res, label);
                if (res.ok && policy === 'auto' && this.preSafePlanPreview.available && !res.requiresConfirmation) {
                  this.splitFeedbackText = '已移除该应用的单独设置；整体上网方式暂未改变，如需恢复之前的方式请在上方预览确认。';
                  this.splitFeedbackError = false;
                }
              }
            },
            onSetAppTargetNode: (stableId: string, profileId: string, profileName: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const preview: AppTargetNodeConflictPreview = this.splitStore.previewAppTargetNodeAssignment(
                  stableId,
                  profileId,
                  profileName
                );
                if (preview.hasConflict) {
                  this.pendingSharedNodeConflict = preview;
                  const metaAtPreview: StoredProfileMeta | null =
                    this.profileStore !== null && profileId.trim().length > 0
                      ? this.profileStore.getProfileMeta(profileId.trim())
                      : null;
                  this.pendingSharedNodeTargetUpdatedAtMs = metaAtPreview !== null ? metaAtPreview.updatedAtMs : 0;
                  this.splitFeedbackText = preview.summaryZh;
                  this.splitFeedbackError = true;
                  return;
                }
                this.pendingSharedNodeConflict = null;
                this.pendingSharedNodeTargetUpdatedAtMs = 0;
                const res = this.splitStore.setAppTargetNode(
                  stableId,
                  profileId,
                  profileName,
                  this.probeService.getSelfBundleName(),
                  false
                );
                const label: string = profileId.trim().length > 0
                  ? `已指定节点：${profileName}${preview.cannotSeparateNoticeZh.length > 0 ? `（${preview.cannotSeparateNoticeZh}）` : ''}`
                  : '已改回跟随当前主节点';
                this.handleSavedTargetNode(res, stableId, profileId, label);
              }
            },
            onApplySafePlanForApp: (stableId: string, actionKind: SafePlanActionKind) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const selfBundle: string = this.probeService.getSelfBundleName();
                if (actionKind === 'allow_list_all_vpn') {
                  const res = this.splitStore.applySafeForceVpnPlanForCandidate(stableId, selfBundle);
                  this.handleApplySplitMutation(res, '已准备安全方案：只让指定应用全部用 VPN');
                } else if (actionKind === 'add_app_follow_smart') {
                  const res = this.splitStore.addNativeAppToSmartScope(stableId, selfBundle);
                  this.handleApplySplitMutation(res, '已准备加入分流范围并保留原有应用，请在上方查看影响并确认');
                } else if (actionKind === 'expand_to_all_apps_smart') {
                  const res = this.splitStore.applyExpandToAllAppsForServiceCandidate(stableId, selfBundle);
                  this.handleApplySplitMutation(res, '已准备开启手机上全部应用的智能分流，请在上方查看影响并确认');
                } else if (actionKind === 'bypass_list_direct') {
                  const res = this.splitStore.applySafeForceDirectPlanForCandidate(stableId, selfBundle);
                  this.handleApplySplitMutation(res, '已切换为「排除所选应用」以让该应用不用 VPN');
                } else if (actionKind === 'include_browser_for_web') {
                  const res = this.splitStore.includeBrowserAndEnableWebRule(stableId, selfBundle);
                  this.handleApplySplitMutation(res, '已将华为浏览器加入范围并启用该网站规则');
                } else if (actionKind === 'remove_conflicting_direct_domains') {
                  const res = this.splitStore.removeConflictingDirectDomainsForCandidate(stableId, selfBundle);
                  this.handleApplySplitMutation(res, '已移除冲突的手动直连网站');
                } else if (actionKind === 'switch_to_auto_select') {
                  const res = this.splitStore.setRoutingPolicy('overseas_proxy', selfBundle);
                  this.handleApplySplitMutation(res, '已切换为自动选择（推荐）');
                }
              }
            },
            onRestorePreSafePlanScope: (clearAppStableId: string) => {
              if (this.splitStore !== null && this.probeService !== null) {
                const res = this.splitStore.restorePreSafePlanScope(
                  clearAppStableId,
                  this.probeService.getSelfBundleName()
                );
                this.handleApplySplitMutation(res, '已恢复之前的整体上网方式');
              }
            },
            onSavePendingAppNote: (publicAppName: string) => {
              if (this.splitStore !== null) {
                const rec = this.splitStore.saveLocalPendingAppNote(publicAppName);
                this.refreshSplitView();
                this.splitFeedbackText = rec !== null
                  ? `已仅在本机记下“${rec.publicAppName}”（不会上传，也不会改联网方式）。`
                  : '请输入有效应用名称。';
                this.splitFeedbackError = rec === null;
              }
            },
            onRemovePendingAppNote: (noteId: string) => {
              if (this.splitStore !== null) {
                this.splitStore.removeLocalPendingAppNote(noteId);
                this.refreshSplitView();
              }
            },
            onBuildAnonymousSuggestion: (publicAppName: string) => {
              if (this.splitStore !== null) {
                const draft: AnonymousAppSuggestionDraft | null = this.splitStore.buildAnonymousSuggestionDraft(publicAppName);
                if (draft !== null) {
                  this.splitSuggestionDraftPreview = `草稿已生成（仅本机预览，不会自动发送）：应用名="${draft.publicAppName}" · 目录=${draft.catalogVersion} · ${draft.privacyNoticeZh}`;
                }
              }
            }
          })
        } else {
          SettingsTabView({
            allowBackgroundRun: this.settingsSnap.allowBackgroundRun,
            lowPowerModeEnabled: this.settingsSnap.lowPowerModeEnabled,
            autoReconnectOnNetworkSwitch: this.settingsSnap.autoReconnectOnNetworkSwitch,
            themePreference: this.settingsSnap.themePreference,
            themeMode: this.resolvedThemeMode(),
            languagePreference: this.settingsSnap.languagePreference,
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            serviceStatusText: this.serviceStatusText,
            serviceStatusHealthy: this.serviceStatusHealthy,
            authStatusText: this.authStatusText,
            authStatusGranted: this.authStatusGranted,
            powerModeStatusText: this.powerModeStatusText,
            notificationStatusText: this.notificationStatusText,
            quickSurfaceStatusText: this.quickSurfaceStatusText,
            appVersionDisplay: this.appVersionDisplay,
            settingsFeedbackText: this.settingsFeedbackText,
            isDebugBuild: this.isDebugBuild,
            backupBusy: this.backupBusy,
            backupExportSummaryText: this.backupExportSummaryText,
            backupStatusText: this.backupStatusText,
            backupStatusIsError: this.backupStatusIsError,
            backupRestorePreview: this.backupRestorePreview,
            availableNodes: this.allSavedNodes,
            onToggleAllowBackground: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setAllowBackgroundRun(enabled);
              }
              if (this.controller !== null) {
                this.controller.setAllowBackgroundRun(enabled);
              }
            },
            onToggleLowPower: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setLowPowerModeEnabled(enabled);
              }
              if (this.controller !== null) {
                this.controller.setLowPowerMode(enabled);
                this.ensureForegroundDisplayTimerState();
              }
            },
            onToggleAutoReconnect: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setAutoReconnectOnNetworkSwitch(enabled);
              }
              if (this.controller !== null) {
                this.controller.setAutoReconnectEnabled(enabled);
              }
            },
            onSelectThemePreference: (pref: AppThemePreference) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setThemePreference(pref);
              }
              EntryAbility.applyThemePreference(pref, this.systemIsDarkMode);
              this.updateQuickSurfaceStatusText(false);
            },
            onSelectLanguagePreference: (pref: AppLanguagePreference) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setLanguagePreference(pref);
              }
              if (this.controller !== null) {
                this.controller.setDisplayLocale(this.getResolvedLocale());
              }
              this.updateQuickSurfaceStatusText(true);
              const label: string = pref === 'zh-Hant'
                ? '繁體中文'
                : (pref === 'en' ? 'English' : (pref === 'zh-Hans' ? '简体中文' : '跟随系统'));
              this.settingsFeedbackText = `显示语言已切换为「${label}」并已持久化保存。`;
            },
            onExportBackupToFile: (passphrase: string) => {
              void this.handleExportBackupToFile(passphrase);
            },
            onImportBackupFromFile: (passphrase: string) => {
              void this.handleImportBackupFromFile(passphrase);
            },
            onPreviewEncryptedRestore: (rawJson: string, passphrase: string) => {
              void this.handlePreviewEncryptedRestore(rawJson, passphrase);
            },
            onConfirmEncryptedRestore: (choices: Array<BackupMissingNodeResolutionChoice>) => {
              this.handleConfirmEncryptedRestore(choices);
            },
            onCancelEncryptedRestore: () => {
              this.handleCancelEncryptedRestore();
            },
            onOpenDiagnosticsLog: () => {
              if (this.probeService !== null) {
                this.logEvents = this.probeService.readEvents();
              }
              this.subPage = 'diagnostics_log';
            },
            onExportAndPreviewDiagnostics: () => {
              if (this.probeService !== null) {
                this.logEvents = this.probeService.readEvents();
              }
              if (this.controller !== null) {
                const exp: AnonymousDiagnosticsExport = this.controller.exportAnonymousDiagnosticsReport();
                this.exportedReportPath = exp.path ?? '导出失败：沙箱文件写入不可用';
                this.exportedPreviewJson = exp.previewJson;
              }
              this.subPage = 'diagnostics_log';
            },
            onClearTrafficHistory: () => {
              if (this.trafficStore !== null) {
                this.trafficStore.clearHistory();
                this.refreshTrafficStatsView();
                this.settingsFeedbackText = '已清除本地流量统计与历史会话记录（节点与分流规则未受影响）。';
              }
            },
            onClearDiagnosticsLogs: () => {
              if (this.probeService !== null) {
                this.probeService.clearEvents();
                this.logEvents = [];
                this.exportedReportPath = '';
                this.exportedPreviewJson = '';
                this.settingsFeedbackText = '已清除本地脱敏诊断日志。';
              }
            },
            onClearLatencyHistory: () => {
              if (this.profileStore !== null) {
                this.profileStore.clearAllLatencyHistory();
                this.refreshProfilesView();
                this.settingsFeedbackText = '已清除全部节点的延迟检测记录（节点与密钥库凭据未受影响）。';
              }
            },
            onOpenDebugProbe: () => {
              if (this.isDebugBuild) {
                this.getUIContext().getRouter().pushUrl({ url: 'pages/ProbeDebugPage' }).catch(() => {
                  // ignore router errors if route unavailable
                });
              }
            }
          })
        }
      }
      .width('100%')
      .constraintSize({
        maxWidth: this.layoutMetrics.contentMaxWidthVp > 0 ? this.layoutMetrics.contentMaxWidthVp : '100%'
      })
      .layoutWeight(1)

      // Persistent 4-Tab Bottom Navigation Bar: single-layer bottom avoidance via expandSafeArea
      // (NEVER double-padded with bottomAvoidVp; tabBarBg extends cleanly behind gesture pill).
      Column() {
        Row() {
          this.buildBottomTabItem(0, $r('app.media.ic_tab_home'), this.getLocalizedBundle().tabHome)
          this.buildBottomTabItem(1, $r('app.media.ic_tab_profiles'), this.getLocalizedBundle().tabProfiles)
          this.buildBottomTabItem(2, $r('app.media.ic_tab_split'), this.getLocalizedBundle().tabSplit)
          this.buildBottomTabItem(3, $r('app.media.ic_tab_settings'), this.getLocalizedBundle().tabSettings)
        }
        .width('100%')
        .constraintSize({
          maxWidth: this.layoutMetrics.contentMaxWidthVp > 0 ? this.layoutMetrics.contentMaxWidthVp : '100%'
        })
        .height(62)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .backgroundColor(this.palette().tabBarBg)
      .border({ width: { top: 0.5 }, color: this.palette().borderHairline })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(this.palette().bgCanvas)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const nextW: number = typeof newArea.width === 'number' ? newArea.width : Number(newArea.width);
      const nextH: number = typeof newArea.height === 'number' ? newArea.height : Number(newArea.height);
      if (Number.isFinite(nextW) && nextW > 0 && Number.isFinite(nextH) && nextH > 0) {
        this.layoutMetrics = ResponsiveLayoutPolicy.compute({
          windowWidthVp: nextW,
          windowHeightVp: nextH,
          fontScale: this.systemFontScale > 0 ? this.systemFontScale : 1.0,
          bottomSafeInsetVp: this.bottomAvoidVp > 0 ? this.bottomAvoidVp : 0
        });
      }
    })
  }
}
