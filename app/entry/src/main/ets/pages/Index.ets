import { PrivacyConsent } from '../common/PrivacyConsent';
import { PrivacyNotice, PrivacyDocument, privacyLabel } from '../ui/PrivacyViews';
import type { PrivacyPage } from '../ui/PrivacyViews';
import { common } from '@kit.AbilityKit';
import {
  SystemVpnActiveCheck,
  ConnectionState,
  SplitTunnelMode,
  Stage1ProbePhase
} from '../common/ProbeModels';
import type {
  BackgroundKeepView,
  Ipv6TunnelCoverageState,
  PowerSnapshot,
  ProbeEvent,
  VpnProbeSnapshot
} from '../common/ProbeModels';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { AppSettingsStore } from '../core/AppSettingsStore';
import { NativeCoreAdapter } from '../core/NativeCoreAdapter';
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
import type { NodeFailoverReport, StabilityTelemetrySnapshot } from '../core/TelemetryMetrics';
import { LocaleManager } from '../core/LocaleManager';
import type { AppLanguagePreference, LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { LocalRoutePredictor } from '../core/LocalRoutePredictor';
import type {
  ActiveScopeAvailability,
  LocalRouteRulePackContext,
  RoutePredictionScopeInput
} from '../core/LocalRoutePredictor';
import type { ClashGroupModelResult, ClashRuleCommitPayload } from '../core/AirportSubscriptionParser';
import { ClashGroupRuntime, ClashGroupStore } from '../core/ClashGroupRuntime';
import type {
  ClashGroupDecision,
  ClashGroupSaveResult,
  ClashGroupViewRow,
  ClashSavedGroup,
  ClashSavedSource
} from '../core/ClashGroupRuntime';
import { ProfileConfigManager } from '../core/ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  ClashCompiledGroupPlan,
  DnsPolicyConfig,
  ExtraOutboundProfileEntry,
  MiniBoxCandidateScope,
  MiniBoxNoRunnableKind,
  MiniBoxRunPlan
} from '../core/ProfileConfigManager';
import { ClashProxyGroupManager } from '../core/ClashProxyGroupManager';
import type {
  ClashExecutableGroupRecord,
  ClashGroupRefreshDiff,
  ClashPriorSourceSnapshot,
  ClashProfileResolver,
  ClashProxyGroupAnalysis,
  ClashRuntimeCompileResult,
  ClashSelectionSnapshotEntry
} from '../core/ClashProxyGroupManager';
import { ClashProxyGroupStore } from '../core/ClashProxyGroupStore';
import type {
  ClashGroupsStoreDocument,
  ClashSourceGroupsDocument
} from '../core/ClashProxyGroupStore';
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
  SubscriptionAutoRefreshSaveResult,
  SubscriptionQuotaInfo,
  SubscriptionRefreshDiff,
  SubscriptionRefreshValidation
} from '../core/ProfileStore';
import type { SubscriptionBackoffEntry } from '../core/SubscriptionCheckSchedule';
import { ProfileSwitchCoordinator } from '../core/ProfileSwitchCoordinator';
import type {
  ProfileConnectAttemptResult,
  ProfileSwitchOutcome,
  ProfileValidationCheck
} from '../core/ProfileSwitchCoordinator';
import { FAILOVER_MAX_CANDIDATES, NodeFailoverPolicy, NodeFailoverSettingsStore } from '../core/NodeFailoverPolicy';
import type {
  NodeFailoverDecision,
  NodeFailoverDisabledReasonCode,
  NodeFailoverReasonCode,
  NodeFailoverSample,
  NodeFailoverSaveResult,
  NodeFailoverSettings,
  NodeFailoverStatus,
  NodeFailoverSwitchEligibility
} from '../core/NodeFailoverPolicy';
import { FastestNodePicker, NodeQualityHistoryStore } from '../core/FastestNodePicker';
import { BackgroundKeepPresenter } from '../core/BackgroundKeepPresenter';
import { HomeRuntimePresenter } from '../core/HomeRuntimePresenter';
import type { HomeDiagnosticsView, HomeFeedbackDirective } from '../core/HomeRuntimePresenter';
import { Ipv6TunnelPolicy } from '../core/Ipv6TunnelPolicy';
import type {
  FastestPickAbortCode,
  FastestPickCandidateInput,
  FastestPickDecision,
  FastestPickRunSnapshot,
  FastestPickTestPlan,
  FastestRunnableDecision,
  NodeQualitySample,
  VerifiedRecordLike
} from '../core/FastestNodePicker';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { RoutingDecisionPresenter } from '../core/RoutingDecisionPresenter';
import type { RoutingDecisionView } from '../core/RoutingDecisionPresenter';
import { RulePackManager } from '../core/RulePackManager';
import type { RulePackBundleInput, RulePackOpResult, RulePackStatus } from '../core/RulePackManager';
import { RulePackUpdateCoordinator } from '../core/RulePackUpdateCoordinator';
import type {
  RulePackDiffPreview,
  RulePackFileReadResult,
  RulePackPreviewResult
} from '../core/RulePackUpdateCoordinator';
import { RulePackImportFileService } from '../services/RulePackImportFileService';
import { SecureCredentialVault } from '../core/SecureCredentialVault';
import { SMART_MAX_RUNNABLE_CHECKS, SmartNodeSelectionCoordinator, SmartNodeSelector } from '../core/SmartNodeSelector';
import type {
  SmartNodeSelectionDecision,
  SmartNodeSelectionProgress,
  SmartRunnableGate,
  SmartRunnableVerdict
} from '../core/SmartNodeSelector';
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
  AppFavoriteToggleResult,
  AppServiceNodeBinding,
  AppTargetNodeConflictPreview,
  ServiceNodeOverrideRecord,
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
import { VpnLossTracker } from '../core/VpnLossTracker';
import type { VpnLossRecord } from '../core/VpnLossTracker';
import type { SystemEndReturn } from '../core/SystemEndReconnectPolicy';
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
import { ProfileImportFileService } from '../services/ProfileImportFileService';
import { ProfileFileImport } from '../core/ProfileFileImport';
import type { ProfileFileReadResult } from '../core/ProfileFileImport';
import { DiagnosticsReportFileService } from '../services/DiagnosticsReportFileService';
import { DiagnosticsReportExport } from '../core/DiagnosticsReportExport';
import type {
  DiagnosticsExportStatus,
  DiagnosticsFileSaveResult,
  DiagnosticsReportBuildResult
} from '../core/DiagnosticsReportExport';
import type { BackupFileReadResult, BackupFileSaveResult } from '../services/HarmonyBackupFileService';
import { HarmonyCryptoBackupBackend } from '../services/HarmonyCryptoBackupBackend';
import { HarmonyQuickSurfaceService } from '../services/HarmonyQuickSurfaceService';
import { ProfileLatencyService } from '../services/ProfileLatencyService';
import { QrScanService } from '../services/QrScanService';
import { HarmonySha256Hasher, RawfileRulePackLoader } from '../services/RawfileRulePackLoader';
import { RulePackTrustStore, RulePackUpdate } from '../core/RulePackUpdate';
import type {
  RulePackApplyResult,
  RulePackPreview,
  RulePackPublisher,
  RulePackTrustSaveResult
} from '../core/RulePackUpdate';
import { RulePackFileService } from '../services/RulePackFileService';
import type { RulePackFileReadResult as SignedRuleFileResult } from '../services/RulePackFileService';
import { RulePackUpdateFetchService } from '../services/RulePackUpdateFetchService';
import type { RulePackFetchResult } from '../services/RulePackUpdateFetchService';
import { HarmonyRulePackSignatureVerifier } from '../services/RulePackSignatureService';
import { SandboxFileStorageBackend } from '../services/SandboxFileStorageBackend';
import { SubscriptionFetchService } from '../services/SubscriptionFetchService';
import { BackgroundKeepService } from '../services/BackgroundKeepService';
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

interface ClashGroupSyncResult {
  ok: boolean;
  note: string;
}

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
  /** Proxy groups of the fetched file, saved for this source once the update is applied. */
  clashGroupModel?: ClashGroupModelResult;
  rawClashYaml?: string;
  clashGroupDiff?: ClashGroupRefreshDiff;
}

interface FailoverSessionBlueprint {
  receiptVerified: boolean;
  planGeneration?: number;
  appliedScopeFingerprint: string;
  splitResolution: EffectiveSplitResolution;
  appliedSplitSnapshot: SplitEditableSnapshot | null;
  dnsPolicy: DnsPolicyConfig;
  mtu: number;
  acceptIpv6?: boolean;
  rulePackVersion: string;
  serviceGroupsVersion: string;
  dedicatedProfileIds: Array<string>;
  clashGroupActive?: boolean;
}

interface FailoverBlueprintCheckResult {
  ok: boolean;
  errorCode: string;
  blueprint: FailoverSessionBlueprint | null;
  extraRes: ExtraProfilesResolutionResult | null;
}

interface ActiveSwitchExecution {
  opId: number;
  kind: 'manual' | 'failover' | 'smart_pick';
  /** The node a failover leaves. */
  fromProfileId?: string;
  targetProfileId: string;
  cancelled: boolean;
  cancelReason: string;
  attemptCtrlGen: number;
  preemptedActiveSwitch?: boolean;
  blueprint: FailoverSessionBlueprint | null;
  extraEntries: Array<ExtraOutboundProfileEntry>;
}

class StoredClashProfileResolver implements ClashProfileResolver {
  private readonly store: ProfileStore;

  constructor(store: ProfileStore) {
    this.store = store;
  }

  resolveProfile(profileId: string): AuthorizedOutboundProfile | null {
    const result: ResolvedProfileResult = this.store.resolveProfileForConnect(profileId);
    return result.ok ? result.profile : null;
  }
}

// The page owns consent. A client and its stores exist only for one accepted session.
class ClientLifecycle {
  visible: boolean = false;
  show: () => void = () => {};
  hide: () => void = () => {};
  back: () => boolean = () => false;

  detach(): void {
    this.show = () => {};
    this.hide = () => {};
    this.back = () => false;
  }
}

@Component
struct LinkFlowClient {
  lifecycle: ClientLifecycle = new ClientLifecycle();
  onRevoked: (stopped: boolean) => void = () => {};
  @State private withdrawing: boolean = false;
  @State private documentPage: PrivacyPage = 'none';
  // Navigation state: 0=首页, 1=配置, 2=分流, 3=设置
  @State private activeTab: number = 0;
  @State private subPage: ActiveSubPage = 'none';
  @StorageProp('systemIsDarkMode') @Watch('onSystemThemeChanged') private systemIsDarkMode: boolean = true;
  @StorageProp('linkflowUiTrimRevision') @Watch('trimUiCaches') private uiTrimRevision: number = 0;
  @StorageProp('linkflowSystemEventRevision') @Watch('onSystemEventsReceived') private systemEventRevision: number = 0;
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
  private shownVpnLossKey: string = '';
  private shownVpnReturnKey: string = '';

  // Profiles State (totalProfileCount & allSavedNodes are ALWAYS unfiltered so search never breaks Home or per-app node picker!)
  @State private profiles: Array<StoredProfileMeta> = [];
  @State private allSavedNodes: Array<StoredProfileMeta> = [];
  @State private quickSwitchProfiles: Array<StoredProfileMeta> = [];
  @State private totalProfileCount: number = 0;
  @State private subscriptions: Array<StoredSubscriptionMeta> = [];
  @State private subscriptionBackoffUntil: Array<SubscriptionBackoffEntry> = [];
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
  @State private quickSurfaceStatusText: string = '连接后可在通知栏查看状态';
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
  private readonly smartNodeCoordinator: SmartNodeSelectionCoordinator = new SmartNodeSelectionCoordinator(this.batchLatencyCoordinator);
  private readonly autoRefreshCoordinator: SubscriptionAutoRefreshCoordinator = new SubscriptionAutoRefreshCoordinator();
  // Node failover: the policy only decides; Index acts through the same switch path as a manual choice.
  private readonly nodeFailoverPolicy: NodeFailoverPolicy = new NodeFailoverPolicy();
  private nodeFailoverStore: NodeFailoverSettingsStore | null = null;
  // Real-channel results per node for the on-demand smart pick (filled from existing checks only).
  private nodeQualityStore: NodeQualityHistoryStore | null = null;
  private activeSmartPickToken: number = 0;
  // Optional IPv6 dual stack: off by default, read when a connection starts.
  @State private ipv6TunnelCoverageText: string = '';
  // Clash proxy groups per imported source, and the rows the profiles page shows.
  private savedClashStore: ClashGroupStore | null = null;
  @State private clashGroupRows: Array<ClashGroupViewRow> = [];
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
  @State private splitFavoriteAppIds: Array<string> = [];
  @State private splitFavoriteApps: Array<AppSearchResultItem> = [];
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
  @State private rulePackImporting: boolean = false;
  @State private pendingRulePackPreview: RulePackDiffPreview | null = null;
  @State private rulePackFeedbackText: string = '';
  @State private rulePackFeedbackIsError: boolean = false;
  private rulePackHasher: HarmonySha256Hasher | null = null;
  // Independent rule pack update: trusted publishers, the checked pack waiting for "apply", messages.
  private rulePackTrustStore: RulePackTrustStore | null = null;
  private rulePackPendingPreview: RulePackPreview | null = null;
  private rulePackRequestToken: number = 0;
  @State private rulePackPublishers: Array<RulePackPublisher> = [];
  @State private rulePackPreviewLines: Array<string> = [];
  @State private rulePackPreviewReady: boolean = false;
  @State private rulePackBusy: boolean = false;
  @State private rulePackUpdateMessage: string = '';
  @State private rulePackUpdateMessageIsError: boolean = false;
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
  @State private presetMembershipVerified: boolean = false;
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
  @State private coreSelectionHint: string = '';
  @State private serviceStatusText: string = '空闲待命';
  @State private serviceStatusHealthy: boolean = true;
  @State private authStatusText: string = '待首次授权';
  @State private authStatusGranted: boolean = false;
  @State private powerModeStatusText: string = '正常模式';
  @State private backgroundKeepStatusText: string = '';
  @State private notificationStatusText: string = '等待连接发布状态卡片';
  @State private appVersionDisplay: string = '版本未获取';
  @State private settingsFeedbackText: string = '';
  @State private settingsFeedbackIsError: boolean = false;
  @State private pendingRestoreReconnectNotice: string = '';
  @State private logEvents: Array<ProbeEvent> = [];
  // Diagnostics export: one status for both entry points. Only 'saved' means a complete report was
  // written to the file the user chose; `exportedPreviewJson` is the page preview only.
  @State private diagExportStatus: DiagnosticsExportStatus = 'idle';
  @State private diagExportMessage: string = '';
  @State private exportedPreviewJson: string = '';
  @State private diagExportPreviewTruncated: boolean = false;
  // Routing decision counts for the diagnostics page (see refreshDiagRoutingDecisions).
  @State private diagRoutingDecisions: RoutingDecisionView = RoutingDecisionPresenter.empty();
  @State private failoverSettings: NodeFailoverSettings = NodeFailoverPolicy.defaultSettings();
  @State private failoverCanEnable: boolean = false;
  @State private failoverDisabledReasonCode: NodeFailoverDisabledReasonCode = 'NO_BACKUP_CANDIDATE';
  @State private failoverSwitchSyncRev: number = 0;
  @State private failoverPinSyncRev: number = 0;
  @State private smartPickRunning: boolean = false;
  @State private smartPickProgressText: string = '';
  @State private smartFastestSyncRev: number = 0;
  @State private ipv6DualStackSyncRev: number = 0;
  @State private clashGroupsDoc: ClashGroupsStoreDocument = {
    schemaVersion: 1,
    activeSourceId: '',
    activeGroupId: '',
    sources: []
  };
  @State private clashGroupDedicatedConflictNote: string = '';
  private clashGroupStore: ClashProxyGroupStore | null = null;
  private localClashImportSeq: number = 0;
  private activeRunningClashGroupName: string = '';
  private activeRunningClashGroupSummary: string = '';
  private activeSmartPickUiToken: number = 0;
  @State private failoverFeedbackText: string = '';
  @State private failoverFeedbackIsError: boolean = false;
  @State private failoverCandidateNodes: Array<StoredProfileMeta> = [];
  @State private failoverAddableNodes: Array<StoredProfileMeta> = [];
  @State private failoverStatusText: string = '';
  @State private failoverLastSwitchText: string = '';
  @State private failoverCurrentNodeText: string = '';
  private lastFailoverBlueprint: FailoverSessionBlueprint | null = null;
  private activeSwitchExec: ActiveSwitchExecution | null = null;
  // The last change of node by the running core itself that this page has followed.
  private followedNodeChange: string = '';
  private switchExecSeq: number = 0;
  private lastSyncedConnStateForWidget: ConnectionState = ConnectionState.DISCONNECTED;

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
    if (!PrivacyConsent.isAccepted(ctx)) {
      this.onRevoked(false);
      return;
    }
    this.lifecycle.back = (): boolean => this.clientBack();
    this.lifecycle.show = () => this.clientShow();
    this.lifecycle.hide = () => this.clientHide();
    const svc: SystemProbeService = new SystemProbeService(ctx);
    this.probeService = svc;
    this.appVersionDisplay = svc.getInstalledVersionDisplay();

    const fileBackend: SandboxFileStorageBackend = new SandboxFileStorageBackend(svc.getFilesDir());
    this.settingsStore = new AppSettingsStore(fileBackend);
    this.settingsSnap = this.settingsStore.initializeCorePreference(fileBackend.isEmptyClientDirectory());
    const vaultBackend: HarmonyAssetVaultBackend = new HarmonyAssetVaultBackend();
    const vault: SecureCredentialVault = new SecureCredentialVault(vaultBackend);

    const bundledRules: RulePackBundleInput | null = RawfileRulePackLoader.loadBundledBaseline(ctx);
    const shaHasher: HarmonySha256Hasher = new HarmonySha256Hasher();
    this.rulePackHasher = shaHasher;
    this.rulePackManager = new RulePackManager(
      fileBackend,
      shaHasher,
      fileBackend.getBaseDir(),
      bundledRules
    );
    this.rulePackStatus = this.rulePackManager.getStatus();
    this.serviceGroupsDoc = this.rulePackManager.getServiceGroups();
    // Starts empty: no publisher key or update server is built in, and nothing is requested here.
    this.rulePackTrustStore = new RulePackTrustStore(fileBackend, shaHasher);
    this.rulePackPublishers = this.rulePackTrustStore.load();

    this.profileStore = new ProfileStore(fileBackend, vault);
    this.clashGroupStore = new ClashProxyGroupStore(fileBackend);
    this.clashGroupsDoc = this.clashGroupStore.getSnapshot();
    this.splitStore = new SplitTunnelStore(fileBackend, this.serviceGroupsDoc);
    this.nodeFailoverStore = new NodeFailoverSettingsStore(fileBackend);
    this.failoverSettings = this.nodeFailoverStore.load();
    this.nodeFailoverPolicy.setAvailabilityCheck((id: string): boolean => this.isFailoverCandidateAvailable(id));
    this.nodeFailoverPolicy.updateSettings(this.failoverSettings);
    this.nodeQualityStore = new NodeQualityHistoryStore(fileBackend);
    this.nodeQualityStore.load();
    this.savedClashStore = new ClashGroupStore(fileBackend);
    this.savedClashStore.load();
    this.refreshDeviceAppDiscovery();

    this.trafficStore = new TrafficHistoryStore(fileBackend);
    EntryAbility.applyThemePreference(this.settingsSnap.themePreference, this.systemIsDarkMode);

    const ctrl: ConnectionController = new ConnectionController(svc);
    ctrl.setMiniBoxChoice(this.settingsSnap.useMiniBox === true, this.settingsSnap.automaticCore === true);
    this.controller = ctrl;
    ctrl.attachTrafficHistoryStore(this.trafficStore);
    ctrl.attachRulePackManager(this.rulePackManager);
    ctrl.setBackupSource((primaryId: string): Array<ExtraOutboundProfileEntry> => this.backupsForConnection(primaryId));
    ctrl.setAllowBackgroundRun(this.settingsSnap.allowBackgroundRun);
    ctrl.attachBackgroundKeep(new BackgroundKeepService(ctx, svc.getSelfBundleName(), (code: number, message: string): void => {
      svc.appendUiEvent('vpn', code === 0 ? 'info' : 'warn', code, message);
    }, (): void => this.showBackgroundKeep()));
    this.showBackgroundKeep();
    ctrl.setBackgroundKeep(this.settingsSnap.backgroundKeepEnabled !== false, this.settingsSnap.backgroundKeepQuiet === true);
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
    svc.setVpnProcessCutHook((): void => {
      this.lookAfterVpn();
      setTimeout(() => void this.checkVpnAfterCut(), 3000); // the system may take the VPN away a moment after its process
    });

    const lastExit: string | undefined = AppStorage.get<string>('linkflowLastExitSummary');
    if (lastExit !== undefined && lastExit.length > 0) {
      ctrl.setLastExitSummary(lastExit);
    }

    svc.startNetworkMonitor();
    svc.startPowerAndThermalMonitor((snap: PowerSnapshot) => {
      if (this.withdrawing) {
        return;
      }
      const wasScreenActive: boolean = this.isScreenActiveUi;
      this.lastPowerSnap = snap;
      this.isScreenActiveUi = snap.isScreenActive;
      this.powerModeStatusText = ClientFormatters.powerModeLabel(snap.powerMode);
      if (!this.uiVisible) {
        return; // the VPN process follows the screen by itself
      }
      if (this.controller !== null) {
        this.controller.onPowerSampled(snap, this.uiVisible);
      }
      if (!wasScreenActive && snap.isScreenActive && this.uiVisible) {
        this.syncRuntimeAndRefreshUi();
        void this.refreshWithOsCheck(true);
      }
      this.ensureForegroundDisplayTimerState();
    });
    this.lastPowerSnap = svc.samplePowerAndDevice();
    this.isScreenActiveUi = this.lastPowerSnap.isScreenActive;
    this.powerModeStatusText = ClientFormatters.powerModeLabel(this.lastPowerSnap.powerMode);
    ctrl.onPowerSampled(this.lastPowerSnap, true);

    // Re-attach cleanly if VPN Extension is already active across UI restart (verifies with OS before claiming CONNECTED)
    ctrl.reattachFromRuntimeIfActive();
    ctrl.recallEndedSession();
    this.refreshProfilesView();
    this.refreshSplitView();
    this.refreshTrafficStatsView();
    this.syncRuntimeAndRefreshUi();
    void this.refreshWithOsCheck();
    void this.refreshQuickSurfaceCapabilities();
    this.consumePendingNotificationAction();
    if (this.lifecycle.visible) {
      this.clientShow();
    }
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
  private clientBack(): boolean {
    if (this.withdrawing) {
      return true;
    }
    if (this.documentPage !== 'none') {
      this.documentPage = 'none';
      return true;
    }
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
      if (this.activeTab === 1) {
        this.cancelActiveSmartNodeSelection('left_profiles_tab');
      }
      this.activeTab = 0;
      this.syncRuntimeAndRefreshUi();
      return true;
    }
    return false;
  }

  private clientShow(): void {
    if (this.withdrawing) {
      return;
    }
    const returningFromBackground: boolean = this.hasBackgroundedSinceDiscovery;
    this.hasBackgroundedSinceDiscovery = false;
    if (returningFromBackground) {
      this.syncForVisibility(); // what the VPN process wrote last, before the connection is checked
      HarmonyAppVisibilityService.invalidateAutoRefreshCooldown();
      this.quickSurfaceService.invalidateFormCache();
      this.lastOsCheckCompletedAtMs = 0;
    }
    this.uiVisible = true;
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

  // What the system says about its processes, also to a page in the background.
  private onSystemEventsReceived(): void {
    this.lookAfterVpn();
  }

  // The system has said something, or has cut the connection to the VPN process. If it says that this process has ended, while
  // the app still believes in its VPN, the system is asked once what VPN there is. First comes what the process wrote last:
  // the check overwrites a record that is out of date.
  private lookAfterVpn(): void {
    this.syncForVisibility();
    if (this.controller !== null && this.controller.isVpnEndTold()) {
      void this.refreshWithOsCheck(true);
    }
  }

  // LinkFlow need not wait for the system's reason, or for an answer that does not come, to find out that the VPN is gone.
  private async checkVpnAfterCut(): Promise<void> {
    const asks = (): boolean => !this.withdrawing && this.controller !== null && this.controller.countsOnVpn();
    if (!asks()) {
      return;
    }
    await this.refreshWithOsCheck(true);
    if (asks()) {
      this.controller?.askVpnForSign(); // the VPN goes on: hold on to its process again
    }
  }

  /** What the settings page says about 「后台保活」, and what the notice of a data transfer says. */
  private showBackgroundKeep(): void {
    const view: BackgroundKeepView | null = this.controller !== null ? this.controller.getBackgroundKeepView() : null;
    if (view !== null) {
      this.controller?.getBackgroundKeep()?.setNoticeText(this.getLocalizedBundle().backgroundKeepNotice);
      this.backgroundKeepStatusText = BackgroundKeepPresenter.describe(view, Date.now(), this.getResolvedLocale());
    }
  }

  private syncForVisibility(): void {
    if (this.withdrawing) {
      return;
    }
    if (this.uiVisible) {
      this.syncRuntimeAndRefreshUi();
    } else {
      this.syncBackgroundQuickSurfaceFromController();
    }
  }

  // Release only derived off-tab lists. Do not dismantle ArkUI components,
  // alter an in-progress import, or lose the session's pinned rule generation.
  private trimUiCaches(): void {
    if (this.withdrawing) {
      return;
    }
    if (this.subPage !== 'diagnostics_log' && this.logEvents.length > 0) {
      this.logEvents = [];
    }
    if (this.activeTab === 2) {
      return;
    }
    this.splitPriorityApps = [];
    this.splitQuickShortcuts = [];
    this.splitMoreCommonApps = [];
    this.splitCatalogSearchResults = [];
    this.splitFavoriteApps = [];
    this.splitProxiedInstalledApps = [];
    this.rulePackContext = null;
    this.cachedRulePackContext = null;
    this.cachedRulePackContextKey = '';
  }

  private clientHide(): void {
    if (this.withdrawing) {
      return;
    }
    this.uiVisible = false;
    if (this.homeFeedbackActionKind === HomeRuntimePresenter.RETURNED) {
      this.clearHomeFeedback(); // the user has seen it
    }
    this.hasBackgroundedSinceDiscovery = true;
    this.stopForegroundDisplayTimer();
    this.cancelActiveBatchLatencyTest('page_hidden');
    this.cancelActiveSmartNodeSelection('page_hidden');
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
      this.syncBackgroundQuickSurfaceFromController(true); // nobody may renew the cards from now on: they say of when they are
    }
  }

  aboutToDisappear(): void {
    this.lifecycle.detach();
    this.uiVisible = false;
    this.stopForegroundDisplayTimer();
    this.cancelActiveBatchLatencyTest('page_disappear');
    this.cancelActiveSmartNodeSelection('page_disappear');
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
    if (this.withdrawing || !this.uiVisible) {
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
      this.cancelAnyInFlightSwitch('quick_surface_disconnect');
      this.lastFailoverBlueprint = null;
      this.pendingRestoreReconnectNotice = '';
      this.nodeFailoverPolicy.onUserStopped(Date.now());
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
        await this.probeService.refreshSnapshotWithSystemCheck(!this.uiVisible);
      }
      const seqBeforeReverify: number = this.runtimeSyncGeneration;
      if (this.controller !== null) {
        await this.controller.reverifyPendingStopNow();
      }
      this.lastOsCheckCompletedAtMs = Date.now();
      // If reverifyPendingStopNow() already pushed a freshly synced UI refresh via onStatePushHook,
      // avoid executing a redundant second full runtime sync for the exact same OS check cycle.
      if (this.runtimeSyncGeneration === seqBeforeReverify) {
        this.syncForVisibility();
      }
    } finally {
      this.osCheckInFlight = false;
    }
  }

  private syncRuntimeAndRefreshUi(fromPushHook: boolean = false): void {
    if (this.withdrawing) {
      return;
    }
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
    if (this.connState !== smSnap.state && smSnap.state === ConnectionState.DISCONNECTED) {
      this.coreSelectionHint = '';
    }
    this.connState = smSnap.state;
    this.isVerifyingConnection = verifyingReattach;
    this.isReattachTimedOut = reattachTimedOut;
    this.verifyingConnectionDetail = this.controller.getReattachVerificationNote();
    this.verificationStage = verifyingReattach ? 'VERIFYING' : evidence.healthAssessment.verificationStage;
    this.verificationDetail = verifyingReattach
      ? (this.verifyingConnectionDetail.length > 0 ? this.verifyingConnectionDetail : '正在核对系统连接状态…')
      : evidence.healthAssessment.summary;
    this.isPhysicalOnline = this.controller.isPhysicalNetworkAvailable();
    if (
      smSnap.state === ConnectionState.ACTION_REQUIRED ||
      smSnap.errorCode === 'AUTH_DENIED' ||
      vpnSnap.phase === Stage1ProbePhase.AUTH_DENIED ||
      this.controller.isManuallyStoppedOrRevoked()
    ) {
      this.cancelAnyInFlightSwitch(
        smSnap.errorCode === 'AUTH_DENIED' || vpnSnap.phase === Stage1ProbePhase.AUTH_DENIED
          ? 'auth_revoked'
          : 'manual_stop_or_revoked'
      );
      this.lastFailoverBlueprint = null;
    }
    // Failover reads the state this sync already has: no extra probe, timer or wake-up.
    this.evaluateNodeFailover(smSnap, evidence);
    this.recordNodeQualityFromEvidence(evidence);
    this.refreshIpv6TunnelText();
    this.showBackgroundKeep();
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

    // Diagnostics summary (Screen 5) and home feedback: pure mappings in HomeRuntimePresenter, applied
    // here. Wording lives there; this sync keeps only the connection and recovery logic.
    const diag: HomeDiagnosticsView = HomeRuntimePresenter.diagnostics({
      state: smSnap.state,
      errorCode: smSnap.errorCode,
      verifyingReattach: verifyingReattach,
      reattachTimedOut: reattachTimedOut,
      coreRunning: evidence.singBoxCore.running,
      probePhase: vpnSnap.phase,
      authorizationGranted: vpnSnap.authorizationGranted === true,
      notificationActive: notif.active,
      notificationPermissionGranted: notif.permissionGranted
    });
    this.serviceStatusText = diag.serviceStatusText;
    this.serviceStatusHealthy = diag.serviceStatusHealthy;
    this.authStatusText = diag.authStatusText;
    this.authStatusGranted = diag.authStatusGranted;
    this.notificationStatusText = diag.notificationStatusText;

    if (typeof this.returnIfSystemEndedVpn === 'function') {
      this.returnIfSystemEndedVpn();
    }
    const back: SystemEndReturn | null = this.controller.systemEnd?.current() ?? null;
    const backKey: string = back !== null ? `${back.endedAtMs}:${back.connected}` : '';
    this.controller.systemEnd?.shown(smSnap.state, Date.now());
    const loss: VpnLossRecord | null = this.controller.getVpnLoss();
    const lossKey: string = loss !== null ? `${loss.noticedAtMs}:${loss.cause}:${VpnLossTracker.shownAtMs(loss)}` : '';
    const feedback: HomeFeedbackDirective = HomeRuntimePresenter.feedback(
      {
        state: smSnap.state,
        errorCode: smSnap.errorCode,
        errorMessage: smSnap.errorMessage,
        reattachTimedOut: reattachTimedOut,
        shownIsError: this.homeFeedbackIsError,
        shownActionKind: this.homeFeedbackActionKind,
        shownSecondaryActionKind: this.homeFeedbackSecondaryActionKind,
        vpnLoss: loss === null ? null : {
          cause: loss.cause,
          timeText: NodeFailoverPolicy.formatClock(VpnLossTracker.shownAtMs(loss), Date.now()),
          alreadyShown: lossKey === this.shownVpnLossKey
        },
        vpnReturn: back === null ? null : {
          timeText: NodeFailoverPolicy.formatClock(back.endedAtMs, Date.now()),
          connected: back.connected,
          alreadyShown: backKey === this.shownVpnReturnKey
        }
      },
      (): LocalizedStringsBundle => this.getLocalizedBundle()
    );
    if (feedback.kind === 'set') {
      if (back !== null) {
        this.shownVpnReturnKey = backKey;
      } else if (smSnap.state === ConnectionState.DISCONNECTED) {
        this.shownVpnLossKey = lossKey;
      }
      this.setHomeFeedback(
        feedback.message,
        feedback.isError,
        feedback.actionLabel,
        feedback.actionKind,
        feedback.secondaryActionLabel,
        feedback.secondaryActionKind
      );
    } else if (feedback.kind === 'clear') {
      this.clearHomeFeedback();
    }

    if (smSnap.state === ConnectionState.CONNECTED) {
      // Draft edits are allowed while connected. Only a changed live receipt invalidates
      // the applied snapshot; a cold attach may adopt the saved scope after a full match.
      const receipt = this.controller.getActiveScopeReceipt(this.appliedSplitResolution ?? this.splitResolution);
      if (!verifyingReattach && !receipt.active) {
        this.appliedSplitSnapshot = null;
        this.appliedSplitResolution = null;
        this.activeRulePackContext = null;
        this.activeServiceGroupsDoc = null;
        this.activePrimaryProfileId = '';
        this.lastFailoverBlueprint = null;
      }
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
          this.activeRunningClashGroupName = '';
          this.activeRunningClashGroupSummary = '';
        }
      }
      if (receipt.active && this.appliedSplitResolution !== null) {
        this.captureFailoverBlueprintIfVerified();
      }
    } else if (
      (smSnap.state === ConnectionState.DISCONNECTED &&
        !(typeof this.controller.isRetainingRebuildPlan === 'function' &&
          this.controller.isRetainingRebuildPlan(this.lastFailoverBlueprint?.planGeneration ?? 0))) ||
      smSnap.state === ConnectionState.FAILED ||
      smSnap.state === ConnectionState.ACTION_REQUIRED
    ) {
      this.appliedSplitSnapshot = null;
      this.appliedSplitResolution = null;
      this.activeRulePackContext = null;
      this.activeServiceGroupsDoc = null;
      this.activePrimaryProfileId = '';
      this.activeRunningClashGroupName = '';
      this.activeRunningClashGroupSummary = '';
      if (
        smSnap.state === ConnectionState.DISCONNECTED ||
        smSnap.state === ConnectionState.ACTION_REQUIRED ||
        smSnap.errorCode !== 'ERR_RECOVERY_TERMINAL_L4'
      ) {
        this.lastFailoverBlueprint = null;
      }
      if (smSnap.state === ConnectionState.DISCONNECTED) {
        this.pendingRestoreReconnectNotice = '';
      }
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
    // Traffic samples and screen timers do not change application membership.
    // User edits, discovery results and searches also refresh the picker directly.
    const current = this.scopeSyncStatus.activeReceipt;
    const receiptKey: string = current === undefined ? '' :
      `${current.generation}|${current.requestId}|${current.appliedSplitMode}|${current.appliedSplitCount}|${current.appliedRoutingPolicy}|${current.appliedTrustedApplications.join(',')}`;
    const pickerKey: string = presetSyncKey + '|' + receiptKey + '|' +
      (this.appliedSplitResolution?.candidateScopeFingerprint ?? '') + '|' +
      (this.splitResolution.requiresScopeConfirmation ? 'confirm' : 'ready');
    if (pickerKey !== this.lastPresetSyncKey) {
      this.lastPresetSyncKey = pickerKey;
      this.refreshManualPresetPickerState();
    }

    if (this.subPage === 'traffic_stats') {
      this.refreshTrafficStatsView();
    } else if (this.subPage === 'diagnostics_log') {
      this.logEvents = this.probeService.readEvents();
    }
    const forceWidgetOnEnd: boolean = this.lastSyncedConnStateForWidget !== this.connState && (
      this.connState === ConnectionState.DISCONNECTED ||
      this.connState === ConnectionState.FAILED ||
      this.connState === ConnectionState.ACTION_REQUIRED
    );
    this.lastSyncedConnStateForWidget = this.connState;
    this.updateQuickSurfaceStatusText(forceWidgetOnEnd);
    this.ensureForegroundDisplayTimerState();
  }

  // ---- Independent rule pack update (split page). Only a tap imports or requests anything. ----

  private setRulePackMessage(text: string, isError: boolean): void {
    this.rulePackUpdateMessage = text;
    this.rulePackUpdateMessageIsError = isError;
  }

  private clearRulePackPreview(): void {
    this.rulePackPendingPreview = null;
    this.rulePackPreviewLines = [];
    this.rulePackPreviewReady = false;
  }

  private async handleImportRulePackFile(): Promise<void> {
    if (this.rulePackBusy || this.rulePackImporting || this.pendingRulePackPreview !== null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.rulePackBusy = true;
    let picked: SignedRuleFileResult | null = null;
    try {
      picked = await RulePackFileService.pickAndReadRulePackFile(ctx);
    } finally {
      this.rulePackBusy = false;
    }
    if (picked === null || picked.cancelled) {
      this.setRulePackMessage(bundle.rulePackCancelled, false);
      return;
    }
    if (!picked.read.ok) {
      this.setRulePackMessage(RulePackUpdate.describeError(picked.read.errorCode, '', [], 0, bundle), true);
      return;
    }
    await this.checkAndPreviewRulePack(picked.read.text, picked.read.byteLength, picked.displayFileName);
  }

  private async handleCheckRulePackUpdate(keyId: string): Promise<void> {
    if (this.rulePackBusy || this.rulePackImporting || this.pendingRulePackPreview !== null || this.rulePackTrustStore === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    let publisher: RulePackPublisher | null = null;
    const publishers: Array<RulePackPublisher> = this.rulePackTrustStore.getPublishers();
    for (let i = 0; i < publishers.length; i++) {
      if (publishers[i].keyId === keyId) {
        publisher = publishers[i];
      }
    }
    if (publisher === null || publisher.updateUrl.length === 0) {
      this.setRulePackMessage(bundle.rulePackErrFetchUrl, true);
      return;
    }
    if (!this.isPhysicalOnline) {
      this.setRulePackMessage(bundle.rulePackOffline, true);
      return;
    }
    this.rulePackBusy = true;
    this.setRulePackMessage(bundle.rulePackChecking, false);
    let fetched: RulePackFetchResult | null = null;
    try {
      // Exactly the address the user entered for this publisher, once, because the user tapped.
      fetched = await RulePackUpdateFetchService.fetchRulePack(publisher.updateUrl);
    } finally {
      this.rulePackBusy = false;
    }
    if (fetched === null || !fetched.ok) {
      this.setRulePackMessage(
        RulePackUpdate.describeError(
          fetched !== null ? fetched.errorCode : 'ERR_PACK_FETCH_NETWORK',
          '',
          [],
          fetched !== null ? fetched.httpStatus : 0,
          bundle
        ),
        true
      );
      return;
    }
    await this.checkAndPreviewRulePack(fetched.text, fetched.byteLength, fetched.maskedHost);
  }

  private async checkAndPreviewRulePack(text: string, byteLength: number, sourceLabel: string): Promise<void> {
    if (this.rulePackManager === null || this.rulePackTrustStore === null || this.splitStore === null) {
      return;
    }
    const manager: RulePackManager = this.rulePackManager;
    const split: SplitTunnelStore = this.splitStore;
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    this.rulePackRequestToken += 1;
    const myToken: number = this.rulePackRequestToken;
    this.clearRulePackPreview();
    this.rulePackBusy = true;
    this.setRulePackMessage(bundle.rulePackChecking, false);
    let preview: RulePackPreview | null = null;
    try {
      preview = await RulePackUpdate.checkPackText(text, byteLength, sourceLabel, {
        publishers: this.rulePackTrustStore.getPublishers(),
        verifier: new HarmonyRulePackSignatureVerifier(),
        activeVersion: manager.getStatus().activeVersion,
        activeCnFull: manager.getCnFullDomains(),
        activeCnSuffixes: manager.getCnDomainSuffixes(),
        activeCnCidrs: manager.getCnIpCidrs(),
        activeServices: manager.getServiceGroups(),
        protectedServiceIds: RulePackUpdate.collectProtectedServiceIds(
          split.getEnabledServiceIds(),
          split.getServiceNodeBindings().map((b: AppServiceNodeBinding): string => b.serviceId),
          split.getServiceNodeOverrides().map((o: ServiceNodeOverrideRecord): string => o.serviceId)
        ),
        structureCheck: (b: RulePackBundleInput): RulePackOpResult => manager.validateBundle(b)
      });
    } finally {
      if (myToken === this.rulePackRequestToken) {
        this.rulePackBusy = false;
      }
    }
    // A newer import or check, or "discard", owns the result.
    if (myToken !== this.rulePackRequestToken || preview === null) {
      return;
    }
    if (!preview.ok) {
      this.setRulePackMessage(
        RulePackUpdate.describeError(preview.errorCode, preview.detailCode, preview.removedProtectedServices, 0, bundle),
        true
      );
      return;
    }
    this.rulePackPendingPreview = preview;
    this.rulePackPreviewLines = RulePackUpdate.describePreview(preview, bundle);
    this.rulePackPreviewReady = true;
    this.setRulePackMessage('', false);
  }

  private handleApplyRulePackPreview(): void {
    if (this.rulePackManager === null || this.rulePackBusy || this.rulePackImporting ||
      this.pendingRulePackPreview !== null || this.rulePackTrustStore === null || this.splitStore === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const res: RulePackApplyResult = RulePackUpdate.applyPreview(
      this.rulePackPendingPreview,
      this.rulePackManager,
      this.isRulePackHeldBySession(),
      this.rulePackTrustStore.getPublishers(),
      RulePackUpdate.collectProtectedServiceIds(
        this.splitStore.getEnabledServiceIds(),
        this.splitStore.getServiceNodeBindings().map((b: AppServiceNodeBinding): string => b.serviceId),
        this.splitStore.getServiceNodeOverrides().map((o: ServiceNodeOverrideRecord): string => o.serviceId)
      )
    );
    if (!res.ok) {
      if (res.errorCode !== 'ERR_PACK_SESSION_ACTIVE') {
        this.clearRulePackPreview();
      }
      this.refreshSplitView();
      this.setRulePackMessage(RulePackUpdate.describeError(res.errorCode, '', [], 0, bundle), true);
      return;
    }
    // A successful apply has already passed the live-session gate. Keep active and backup on disk.
    this.rulePackManager.releasePinnedGenerationsExcept(0);
    this.clearRulePackPreview();
    this.serviceGroupsDoc = this.rulePackManager.getServiceGroups();
    if (this.splitStore !== null) {
      this.splitStore.setServiceGroupsDocument(this.serviceGroupsDoc);
    }
    this.cachedRulePackContextKey = '';
    this.cachedRulePackContext = null;
    // Loading chain: the split store's service groups and the route predictor switch to the new pack
    // now; sing-box reads the verified rule files when the next session starts.
    this.refreshSplitView();
    this.syncRuntimeAndRefreshUi();
    this.setRulePackMessage(LocaleManager.fillTemplate(bundle.rulePackApplied, ['to'], [res.activeVersion]), false);
  }

  private handleDiscardRulePackPreview(): void {
    this.rulePackRequestToken += 1;
    this.rulePackBusy = false;
    this.clearRulePackPreview();
    this.setRulePackMessage('', false);
  }

  private handleAddRulePackPublisher(name: string, algorithm: string, publicKeyBase64: string, updateUrl: string): void {
    if (this.rulePackTrustStore === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const res: RulePackTrustSaveResult = this.rulePackTrustStore.addPublisher(
      name,
      algorithm,
      publicKeyBase64,
      updateUrl,
      Date.now()
    );
    this.rulePackPublishers = res.publishers;
    this.setRulePackMessage(
      res.ok
        ? LocaleManager.fillTemplate(bundle.rulePackPublisherAdded, ['name'], [name.trim()])
        : RulePackUpdate.describeError(res.errorCode, '', [], 0, bundle),
      !res.ok
    );
  }

  private handleRemoveRulePackPublisher(keyId: string): void {
    if (this.rulePackTrustStore === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const res: RulePackTrustSaveResult = this.rulePackTrustStore.removePublisher(keyId);
    this.rulePackPublishers = res.publishers;
    // A waiting preview signed by a publisher who is no longer trusted cannot be applied.
    if (res.ok && this.rulePackPendingPreview !== null && this.rulePackPendingPreview.publisherKeyId === keyId) {
      this.handleDiscardRulePackPreview();
    }
    this.setRulePackMessage(
      res.ok ? bundle.rulePackPublisherRemoved : RulePackUpdate.describeError(res.errorCode, '', [], 0, bundle),
      !res.ok
    );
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
      // RulePackManager replaces these arrays on activation and rollback.
      // LocalRoutePredictor only reads them. A running session can keep its
      // original generation without cloning three additional arrays.
      cnFullDomains: this.rulePackManager.getCnFullDomains(),
      cnDomainSuffixes: this.rulePackManager.getCnDomainSuffixes(),
      cnIpCidrs: this.rulePackManager.getCnIpCidrs()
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
      if (this.connState !== snap.state && snap.state === ConnectionState.DISCONNECTED) {
        this.coreSelectionHint = '';
      }
      this.connState = snap.state;
      this.isVerifyingConnection = verifying;
      this.connectedDurationMs = (!verifying && snap.state === ConnectionState.CONNECTED)
        ? telSnap.continuousTunnelUptimeMs
        : 0;
      // A partial receipt seen only in the background must not survive into L4 recovery.
      if (!verifying && snap.state === ConnectionState.CONNECTED &&
        this.lastFailoverBlueprint?.splitResolution !== undefined &&
        !this.controller.getActiveScopeReceipt(this.lastFailoverBlueprint.splitResolution).active) {
        this.lastFailoverBlueprint = null;
      }
      // Same failover decision as the foreground sync (risk 2), before the applied state is cleared.
      this.evaluateNodeFailoverInBackground(snap);
      if (
        (snap.state === ConnectionState.DISCONNECTED &&
          !(typeof this.controller.isRetainingRebuildPlan === 'function' &&
            this.controller.isRetainingRebuildPlan(this.lastFailoverBlueprint?.planGeneration ?? 0))) ||
        snap.state === ConnectionState.FAILED ||
        snap.state === ConnectionState.ACTION_REQUIRED
      ) {
        this.appliedSplitSnapshot = null;
        this.appliedSplitResolution = null;
        this.activeRulePackContext = null;
        this.activeServiceGroupsDoc = null;
        this.activePrimaryProfileId = '';
        this.activeRunningClashGroupName = '';
        this.activeRunningClashGroupSummary = '';
        // Only a terminal same-node recovery needs the verified plan when connectivity returns.
        if (snap.state !== ConnectionState.FAILED || snap.errorCode !== 'ERR_RECOVERY_TERMINAL_L4') {
          this.lastFailoverBlueprint = null;
        }
      }
      this.scopeSyncStatus = this.controller.getScopeSyncStatus(
        this.splitResolution,
        this.appliedSplitSnapshot !== null
      );
      const forceOnDisconnect: boolean = snap.state === ConnectionState.DISCONNECTED ||
        snap.state === ConnectionState.FAILED ||
        snap.state === ConnectionState.ACTION_REQUIRED;
      this.updateQuickSurfaceStatusText(forceWidgetSync || forceOnDisconnect);
      if (typeof this.returnIfSystemEndedVpn === 'function') {
        this.returnIfSystemEndedVpn();
      }
      return;
    }
    this.updateQuickSurfaceStatusText(forceWidgetSync);
  }

  private updateQuickSurfaceStatusText(forceWidgetSync: boolean = false): void {
    if (this.withdrawing) {
      return;
    }
    const scopeCompact: string = this.activePlainSummary.managedAppsLine.length > 0
      ? this.activePlainSummary.managedAppsLine
      : this.draftPlainSummary.managedAppsLine;
    const isConnectedLike: boolean = !this.isVerifyingConnection && this.connState === ConnectionState.CONNECTED;
    const hasSelected: boolean = this.selectedProfileId.trim().length > 0;
    const widget: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData({
      state: this.connState,
      isVerifying: this.isVerifyingConnection,
      hasVerifiedReceipt: this.scopeSyncStatus.hasReceipt && !this.scopeSyncStatus.hasPendingChanges,
      scopeCompactTag: scopeCompact,
      connectedDurationMs: isConnectedLike ? this.connectedDurationMs : 0,
      seenAtMs: this.uiVisible ? 0 : Date.now(),
      locale: this.getResolvedLocale(),
      liveViewApiAvailable: this.quickSurfaceCap.liveViewSysCapAvailable,
      liveViewPermissionGranted: this.quickSurfaceCap.liveViewEnabledBySystem,
      liveViewVpnSceneApproved: this.quickSurfaceCap.liveViewVpnSceneApproved,
      liveViewUnavailableReason: this.quickSurfaceCap.liveViewUnavailableReason,
      hasSelectedProfile: hasSelected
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
      liveViewUnavailableReason: this.quickSurfaceCap.liveViewUnavailableReason,
      hasSelectedProfile: hasSelected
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
    // The preview is used only by the split page. Normal home status refreshes
    // must not rebuild its domain lists immediately after a memory warning.
    const nextRulePack: LocalRouteRulePackContext | null = this.activeTab === 2
      ? this.buildCurrentRulePackContext()
      : null;
    const draftPackKey: string = nextRulePack !== null
      ? `${nextRulePack.packVersion}:${nextRulePack.source}:${nextRulePack.verifiedSha256 ? '1' : '0'}`
      : 'null';
    const activePackKey: string = this.activeRulePackContext !== null
      ? `${this.activeRulePackContext.packVersion}:${this.activeRulePackContext.verifiedSha256 ? '1' : '0'}`
      : 'null';
    const appliedFp: string = this.appliedSplitResolution !== null
      ? this.appliedSplitResolution.candidateScopeFingerprint
      : (this.appliedSplitSnapshot !== null ? 'snap' : 'null');
    const liveGroup: boolean = this.controller !== null && this.controller.isActiveSessionClashGroup();
    const liveGroupId: string = liveGroup && this.controller !== null ? this.controller.getActiveSessionClashGroupId() : '';
    const liveGroupName: string = liveGroup && this.controller !== null ? this.controller.getActiveSessionClashGroupName() : '';
    const liveGroupKey: string = liveGroup ? `group:${liveGroupId}:${liveGroupName}` : 'single';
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
      liveGroupKey,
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
    this.refreshIpv6TunnelText();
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
        (!liveGroup || (liveGroupId.length > 0 && liveGroupName.length > 0)) &&
        this.activeServiceGroupsDoc !== null &&
        (this.rulePackManager === null || this.activeRulePackContext !== null);
      const nextActiveScopeKey: string = `${appliedFp}|${liveIpv6State}|${this.activePrimaryProfileId}|${activePackKey}|${liveGroupKey}`;
      if (hasVerifiedActiveContext && this.appliedSplitResolution !== null) {
        if (this.activeRouteScope === null || this.lastActiveRouteScopeKey !== nextActiveScopeKey) {
          this.activeRouteScope = LocalRoutePredictor.fromEffectiveResolution(
            this.appliedSplitResolution,
            liveIpv6State,
            liveGroupId,
            liveGroupName
          );
          this.lastActiveRouteScopeKey = nextActiveScopeKey;
        }
        this.activeScopeAvailability = 'available';
      } else if (hasVerifiedActiveContext && this.appliedSplitSnapshot !== null && this.probeService !== null) {
        if (this.activeRouteScope === null || this.lastActiveRouteScopeKey !== nextActiveScopeKey) {
          this.activeRouteScope = LocalRoutePredictor.fromEditableSnapshot(
            this.appliedSplitSnapshot,
            this.probeService.getSelfBundleName(),
            liveIpv6State,
            liveGroupId,
            liveGroupName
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
    this.refreshNodeFailoverLists();
    this.profiles = this.profileStore.listProfiles(
      this.profileSearchQuery,
      this.profileSortMode,
      this.profileAvailableOnly
    );
    this.quickSwitchProfiles = this.profileStore.listQuickSwitchProfiles(4);
    this.subscriptions = this.profileStore.listSubscriptions();
    this.refreshSubscriptionBackoffState();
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
    const isRunningActiveSession: boolean = this.isConnectionStateBusyForProfileMutation(this.connState);
    const activeClashRec: ClashExecutableGroupRecord | null = this.getActiveClashRoutingGroupRecord();
    const smartAutoEnabled: boolean = this.settingsSnap.smartFastestAutoOnManualConnect === true;

    // Truthful Clash group vs single-node presentation (including coexistence with pre-connect auto-pick):
    // - Running Clash group session shows the running Clash group (never pretending single node),
    //   with pending-switch notice if the user changed/deactivated group before reconnecting.
    // - Idle with Clash group selected shows the Clash group + selected member, and notes that
    //   single-node pre-connect auto-pick is paused while Clash group owns the primary route.
    if (isRunningActiveSession && this.activeRunningClashGroupName.length > 0) {
      this.activeProfileName = `策略组：${this.activeRunningClashGroupName}`;
      const pendingSuffix: string = activeClashRec === null
        ? ' · 待重连切回单节点模式'
        : (activeClashRec.name !== this.activeRunningClashGroupName ? ` · 待重连切换至策略组：${activeClashRec.name}` : '');
      const baseSummary: string = this.activeRunningClashGroupSummary.length > 0
        ? this.activeRunningClashGroupSummary
        : `Clash 策略组运行中`;
      this.activeProfileMetaLine = `${baseSummary}${pendingSuffix}`;
      return;
    }
    if (!isRunningActiveSession && activeClashRec !== null) {
      let chosenMemberLabel: string = '未选择成员';
      for (let i = 0; i < activeClashRec.members.length; i++) {
        if (activeClashRec.members[i].memberKey === activeClashRec.selectedMemberKey) {
          chosenMemberLabel = activeClashRec.members[i].displayLabel;
          break;
        }
      }
      const smartCoexistNote: string = smartAutoEnabled
        ? ' · 连接前单节点优选已暂停（以策略组为准）'
        : '';
      this.activeProfileName = `策略组：${activeClashRec.name}`;
      this.activeProfileMetaLine = `Clash ${activeClashRec.groupType} · 当前成员：${chosenMemberLabel}${smartCoexistNote}`;
      return;
    }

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
      const pendingClashSuffix: string = (isRunningActiveSession && activeClashRec !== null)
        ? ` · 待重连启用策略组：${activeClashRec.name}`
        : '';
      this.activeProfileMetaLine = `${displayMeta.protocol.toUpperCase()}${displayMeta.hasReality ? ' REALITY' : ''} · ${displayMeta.maskedServer}:${displayMeta.serverPort} · ${latLabel}${draftDivergenceSuffix}${pendingClashSuffix}`;
    } else {
      this.activeProfileName = '';
      this.activeProfileMetaLine = '';
    }
  }

  private resolveExtraOutboundsForSplit(
    splitRes: EffectiveSplitResolution,
    primaryProfileId: string,
    clashGroupActive: boolean = false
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
      const pid: string = typeof bindings[i].profileId === 'string' ? bindings[i].profileId.trim() : '';
      if (pid.length === 0 || typeof bindings[i].serviceId !== 'string' || bindings[i].serviceId.trim().length === 0) {
        return {
          ok: false, entries: [], missingProfileIds: [], errorCode: 'ERR_DEDICATED_NODE_INVALID',
          errorMessage: '指定节点信息不完整，请在分流中重新选择。'
        };
      }
      if (pid.length > 0 && targetIds.indexOf(pid) < 0) {
        targetIds.push(pid);
      }
    }
    // When an active Clash group owns 'proxy', NEVER skip a dedicated node that happens to match
    // the saved single-node selection — keep its own dedicated outbound and DNS!
    return this.profileStore.resolveExtraProfilesForRouting(targetIds, clashGroupActive ? '' : primaryProfileId);
  }

  private chooseNetworkCore(mini: boolean, automatic: boolean = false): void {
    const en: boolean = this.getResolvedLocale() === 'en';
    this.coreSelectionHint = '';
    if (this.settingsSnap?.useMiniBox === mini && this.settingsSnap?.automaticCore === automatic) {
      return;
    }
    if (this.controller === null || this.settingsStore === null || this.probeService === null ||
      this.isBusy || this.isStoppingBusy || this.isVerifyingConnection || this.withdrawing ||
      (this.controller.getStateSnapshot().state !== ConnectionState.DISCONNECTED &&
       this.controller.getStateSnapshot().state !== ConnectionState.FAILED) ||
      this.controller.hasPendingConfirmedRebuild() ||
      (this.activeSwitchExec !== undefined && this.activeSwitchExec !== null) ||
      this.probeService.getBridge().loadExtensionSnapshot().extensionAlive) {
      // A confirmed rebuild briefly shows DISCONNECTED before it relaunches the session on its own core.
      this.coreSelectionHint = en ? 'Disconnect before switching.' : '请先断开连接，再切换内核。';
      return;
    }
    if (mini) {
      if (this.profileStore === null || this.splitStore === null || this.selectedProfileId.length === 0) {
        this.coreSelectionHint = en ? 'Select a node first.' : '请先选择节点。';
        return;
      }
      const node: ResolvedProfileResult = this.profileStore.resolveSelectedProfileForConnect();
      const split: EffectiveSplitResolution = this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName());
      this.coreSelectionHint = this.miniCandidateError(node, split);
      if (this.coreSelectionHint.length > 0) {
        return;
      }
    }
    const saved = this.settingsStore.selectMiniBox(mini, automatic);
    if (!saved.ok) {
      this.coreSelectionHint = en ? 'Could not save this choice.' : '未能保存，已保留原内核。';
      return;
    }
    this.settingsSnap = saved.snapshot;
    this.controller.setMiniBoxChoice(mini, automatic);
  }

  // Only resolve the chosen candidate. Never enumerate credentials on refresh. Plans with the controller's
  // own mini-box planner (previewMiniBoxRun: same TUN, selection, node assignments and rule pack as the
  // connect path), so a core choice, a switch, a failover, a smart pick, a reconnect and the connect that
  // follows accept or refuse the same node and routing, with the same reasons.
  // `verdict` (selections): planRefused is set when the reason holds for every node (routing settings, build,
  // other exits' nodes or too many exits for any primary, DNS, MTU, rules, rule files), so a selection stops
  // instead of reading candidate after candidate. The node itself, or one exit over mini-box's limit that an
  // assigned node as the primary would not need, is the candidate's alone (miniBoxRefusesOnlyTheNode): the
  // selection goes on within its budget. The planner applies Go's exit limit before checkConfig, so a native
  // refusal below is never the limit.
  private miniCandidateError(node: ResolvedProfileResult, split: EffectiveSplitResolution,
    preserved: FailoverSessionBlueprint | null = null, verdict?: SmartRunnableVerdict): string {
    const locale: ResolvedAppLocale = this.getResolvedLocale();
    const en: boolean = locale === 'en';
    if (!node.ok || node.profile === null) {
      return node.errorMessage.length > 0 ? node.errorMessage : (en ? 'Node unavailable.' : '节点暂不可用。');
    }
    const forEveryNode = (reason: string): string => {
      if (verdict !== undefined) {
        verdict.planRefused = true;
      }
      return reason;
    };
    if (!split.valid || split.requiresScopeConfirmation || this.controller === null) {
      return forEveryNode(en ? 'Finish the routing settings first.' : '请先完成分流设置。');
    }
    if (NativeCoreAdapter.probeCoreLibrary().version.indexOf('[mini-box/1]') < 0) {
      return forEveryNode(en ? 'This build does not include mini-box.' : '当前安装包未包含 mini-box。');
    }
    const clashActive: boolean = this.hasActiveClashRoutingGroup();
    const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(split, node.profile.profileId, clashActive);
    if (!extraRes.ok) {
      // A node assigned to a service cannot be read (deleted, or the assignment is incomplete). Say what to do;
      // never repeat the store's own message, which names the node.
      return forEveryNode(ProfileConfigManager.describeMiniBoxRun({ configJson: '', refusals: ['assigned_missing'],
        rejectedPatterns: [] }, locale));
    }
    const plan: MiniBoxRunPlan = this.controller.previewMiniBoxRun(
      node.profile,
      split,
      preserved !== null ? preserved.dnsPolicy : ProfileConfigManager.createDefaultDnsPolicy(),
      preserved !== null ? preserved.mtu : this.settingsSnap.mtu,
      preserved !== null ? preserved.acceptIpv6 === true : this.settingsSnap.ipv6DualStackEnabled === true,
      extraRes.entries,
      clashActive,
      preserved !== null
    );
    if (plan.configJson.length === 0) {
      const refusal: string = ProfileConfigManager.describeMiniBoxRun(plan, locale);
      const onlyAmong: Array<string> | undefined = plan.exitLimitNodes;
      if (verdict !== undefined && onlyAmong !== undefined) {
        // One exit over the limit: only the assigned nodes the plan uses can be the primary within it. The
        // selection checks and port-tests no other candidate (same scope, bindings, pin and budget).
        verdict.onlyAmong = onlyAmong.slice();
      }
      return ProfileConfigManager.miniBoxRefusesOnlyTheNode(plan) ? refusal : forEveryNode(refusal);
    }
    return NativeCoreAdapter.checkConfig(plan.configJson).valid ? '' :
      forEveryNode(en ? 'mini-box could not read this configuration or its rule files.' : 'mini-box 未能读取该配置或规则文件。');
  }

  // One candidate of a selection, checked when its turn comes. `preserved`: a running session's verified
  // blueprint (its scope, DNS, MTU and IPv6), so a switch while connected is checked against what runs.
  private miniPickError(id: string, verdict?: SmartRunnableVerdict,
    preserved: FailoverSessionBlueprint | null = null): string {
    if (this.profileStore === null || this.splitStore === null || this.probeService === null) {
      if (verdict !== undefined) {
        verdict.planRefused = true;
      }
      return this.getResolvedLocale() === 'en' ? 'Node unavailable.' : '节点暂不可用。';
    }
    return this.miniCandidateError(this.profileStore.resolveProfileForConnect(id),
      preserved !== null ? preserved.splitResolution
        : this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName()),
      preserved, verdict);
  }

  // mini-box selections (smart pick, group pick): protocol and transport metadata first, and the scope the
  // session's own service assignments set (miniPickScope), both before any node is read or port-tested; then
  // this check one candidate at a time. Null for sing-box, which runs every saved node.
  private miniRunnableGate(preserved: FailoverSessionBlueprint | null): SmartRunnableGate | null {
    if (this.settingsSnap?.useMiniBox !== true &&
      !(preserved !== null && this.settingsSnap?.automaticCore && this.controller?.hasPinnedMiniBox())) {
      return null;
    }
    return SmartNodeSelector.miniBoxGate((id: string, verdict: SmartRunnableVerdict): string =>
      this.miniPickError(id, verdict, preserved), this.miniPickScope(preserved), this.getResolvedLocale());
  }

  // What every candidate of a pick shares: the nodes the service assignments really need, under the split and
  // rule pack the checks above use (the running session's blueprint when preserved). Nothing is read for it.
  // Not known, so nothing is left out, whenever the split, the store or the controller cannot tell.
  private miniPickScope(preserved: FailoverSessionBlueprint | null): MiniBoxCandidateScope {
    if (this.controller === null || this.splitStore === null || this.probeService === null ||
      this.hasActiveClashRoutingGroup()) {
      return ProfileConfigManager.miniBoxCandidateScope(undefined, undefined);
    }
    const split: EffectiveSplitResolution = preserved !== null ? preserved.splitResolution
      : this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName());
    return this.controller.previewMiniBoxCandidateScope(split, preserved !== null);
  }

  private hasActiveClashRoutingGroup(): boolean {
    return this.clashGroupsDoc.activeGroupId.trim().length > 0 &&
      this.clashGroupsDoc.activeSourceId.trim().length > 0;
  }

  private getActiveClashRoutingGroupRecord(): ClashExecutableGroupRecord | null {
    if (!this.hasActiveClashRoutingGroup()) {
      return null;
    }
    for (let i = 0; i < this.clashGroupsDoc.sources.length; i++) {
      const src = this.clashGroupsDoc.sources[i];
      if (src.sourceId !== this.clashGroupsDoc.activeSourceId) {
        continue;
      }
      for (let j = 0; j < src.executableGroups.length; j++) {
        if (src.executableGroups[j].groupId === this.clashGroupsDoc.activeGroupId) {
          return src.executableGroups[j];
        }
      }
    }
    return null;
  }

  private getActiveClashRoutingGroupName(): string {
    const rec: ClashExecutableGroupRecord | null = this.getActiveClashRoutingGroupRecord();
    if (rec !== null) {
      return rec.name;
    }
    return this.hasActiveClashRoutingGroup() ? this.clashGroupsDoc.activeGroupId : '';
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
    if (this.activeTab === 2) {
      this.splitPriorityApps = this.splitStore.getPriorityVerificationApps();
      this.splitQuickShortcuts = this.splitStore.getPrimaryQuickShortcuts();
      this.splitMoreCommonApps = this.splitStore.getMoreCommonApps();
      this.splitCatalogSearchResults = this.currentCatalogQuery.trim().length > 0
        ? this.splitStore.searchCatalogApps(this.currentCatalogQuery, 'all')
        : [];
      this.splitFavoriteAppIds = this.splitStore.getFavoriteAppIds();
      this.splitFavoriteApps = this.splitStore.getFavoriteCatalogApps();
    }
    this.splitAppExceptions = this.splitStore.getAppExceptions();
    this.splitPendingAppNotes = this.splitStore.getPendingAppNotes();
    this.existingDirectDomainsUi = this.splitStore.getUserDirectDomains();
    this.existingProxyDomainsUi = this.splitStore.getUserProxyDomains();
    this.existingDirectExactDomainsUi = this.splitStore.getUserDirectExactDomains();
    this.existingProxyExactDomainsUi = this.splitStore.getUserProxyExactDomains();
    this.preferredContainerHosts = this.splitStore.getPreferredContainerHosts();
    this.preferredContainerServiceIds = this.splitStore.getPreferredContainerServiceIds();
    this.splitResolution = this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName());
    if (this.activeTab === 2) {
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
    }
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
    // The extension returns the count but not the names of excluded apps.
    // A saved draft is evidence only if it exactly identifies the live scope.
    let appliedBlocked: Array<string> = [];
    const synced = this.scopeSyncStatus.activeReceipt;
    let hasReceipt: boolean = this.scopeSyncStatus.hasReceipt && activeReceipt !== null &&
      activeReceipt.active && synced !== undefined && synced.generation === activeReceipt.generation &&
      synced.requestId === activeReceipt.requestId &&
      activeReceipt.appliedScopeFingerprint === this.scopeSyncStatus.activeFingerprint;
    if (hasReceipt && activeReceipt !== null) {
      if (appliedMode === SplitTunnelMode.BYPASS_LIST) {
        const source: EffectiveSplitResolution = this.appliedSplitResolution ?? this.splitResolution;
        hasReceipt = source.valid && source.mode === appliedMode &&
          source.candidateScopeFingerprint.length > 0 &&
          source.candidateScopeFingerprint === activeReceipt.appliedScopeFingerprint &&
          source.routingPolicy === activeReceipt.appliedRoutingPolicy &&
          source.blockedApplications.length === activeReceipt.appliedSplitCount &&
          appliedTrusted.length === 0 && source.blockedApplications.length > 0 &&
          new Set<string>(source.blockedApplications).size === source.blockedApplications.length;
        if (hasReceipt) {
          appliedBlocked = source.blockedApplications;
        }
      } else if (appliedMode === SplitTunnelMode.ALLOW_LIST) {
        hasReceipt = appliedTrusted.length > 0 && appliedTrusted.length === activeReceipt.appliedSplitCount &&
          new Set<string>(appliedTrusted).size === appliedTrusted.length;
      } else {
        hasReceipt = appliedMode === SplitTunnelMode.ALL_APPS &&
          appliedTrusted.length === 0 && activeReceipt.appliedSplitCount === 0;
      }
    }
    this.presetMembershipVerified = hasReceipt;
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

  private openSplitReview(reason: string): void {
    this.splitFeedbackText = reason;
    this.splitFeedbackError = true;
    this.refreshSplitView();
    if (this.activeTab === 2) {
      this.splitShowAdvancedPage = true;
    }
  }

  private isSimpleRoutingBusy(): boolean {
    return this.isBusy || this.isReconnectingApply || this.isVerifyingConnection ||
      this.connState === ConnectionState.CONNECTING || this.connState === ConnectionState.DISCONNECTING ||
      this.connState === ConnectionState.RETRYING;
  }

  // Bind the dialog to the exact saved scope and, when connected, the verified running session.
  private smartChoiceGuard(enable: boolean): string {
    if (this.activeTab !== 2 || this.splitShowAdvancedPage || this.isSimpleRoutingBusy() ||
      this.isReattachTimedOut || this.controller === null || this.splitStore === null || this.probeService === null ||
      this.pendingContainerActionPreview !== null || this.pendingSharedNodeConflict !== null ||
      this.pendingChangePreview.hasPendingChanges) {
      return '';
    }
    const draft: EffectiveSplitResolution = this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName());
    const alreadySmart: boolean = SplitTunnelStore.isSimpleSmartScope(draft.mode, draft.routingPolicy, draft.trustedApplications);
    if (!draft.valid || draft.requiresScopeConfirmation || draft.candidateScopeFingerprint.length === 0 ||
      draft.candidateScopeFingerprint !== this.splitResolution.candidateScopeFingerprint || alreadySmart === enable) {
      return '';
    }
    const receipt = this.controller.getActiveScopeReceipt(this.connState === ConnectionState.CONNECTED ? draft : undefined);
    let key: string = draft.candidateScopeFingerprint;
    if (this.connState === ConnectionState.CONNECTED) {
      if (!receipt.active || receipt.appliedScopeFingerprint !== draft.candidateScopeFingerprint ||
        receipt.appliedSplitMode !== draft.mode || receipt.appliedRoutingPolicy !== draft.routingPolicy) {
        return '';
      }
      key += '|' + receipt.generation.toString() + '|' + receipt.requestId;
    } else if (this.connState !== ConnectionState.DISCONNECTED || receipt.active) {
      return '';
    }
    const restoreKey: string = enable ? '' : (this.splitStore.captureEditableSnapshot().simpleSmartOrigin?.scopeKey ?? '');
    return key + '|' + this.connState + '|' + this.splitStore.getSimpleSmartOffTarget() + '|' + restoreKey;
  }

  // Smart routing runs on mini-box too (ProfileConfigManager.planMiniBoxRun). Only a node mini-box cannot run
  // at all is stopped here; the routing itself is checked with the real plan on connect, with its reasons.
  private rejectUnsupportedSmartChoice(enable: boolean, bundle: LocalizedStringsBundle): boolean {
    if (!enable || this.settingsSnap?.useMiniBox !== true) {
      return false;
    }
    const node: ResolvedProfileResult | null = this.profileStore !== null
      ? this.profileStore.resolveSelectedProfileForConnect() : null;
    if (node !== null && node.ok && node.profile !== null && ProfileConfigManager.miniBoxNodeCompatible(node.profile)) {
      return false;
    }
    const english: boolean = bundle.locale === 'en';
    const traditional: boolean = bundle.locale === 'zh-Hant';
    this.getUIContext().showAlertDialog({
      message: english ?
        'The selected node cannot run on mini-box. Choose a Trojan, VLESS, Shadowsocks, VMess, Hysteria2, TUIC or AnyTLS node that mini-box supports, or switch to sing-box in Settings. Your current settings are unchanged.' :
        (traditional ? '目前節點無法用 mini-box 執行。請選擇 mini-box 支援的 Trojan、VLESS、Shadowsocks、VMess、Hysteria2、TUIC 或 AnyTLS 節點，或在設定中切換至 sing-box。原設定已保留。' :
          '当前节点无法用 mini-box 运行。请选择 mini-box 支持的 Trojan、VLESS、Shadowsocks、VMess、Hysteria2、TUIC 或 AnyTLS 节点，或在设置中切换到 sing-box。原设置已保留。'),
      autoCancel: true,
      confirm: { value: english ? 'OK' : '知道了', action: () => {} }
    });
    return true;
  }

  private requestSimpleSmart(enable: boolean): void {
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (this.rejectUnsupportedSmartChoice(enable, bundle)) {
      return;
    }
    const guard: string = this.smartChoiceGuard(enable);
    if (guard.length === 0 || this.splitStore === null) {
      this.openSplitReview(this.isReattachTimedOut ? bundle.simpleSmartUnverified : bundle.simpleSmartReview);
      return;
    }
    const reconnect: boolean = this.connState === ConnectionState.CONNECTED;
    let detail: string = bundle.simpleSmartEnableBody;
    if (!enable) {
      detail = this.splitStore.getSimpleSmartOffTarget() === 'restore'
        ? this.splitStore.getSimpleSmartOffSummary(bundle.locale)
        : bundle.simpleSmartBrowserBody;
    }
    this.getUIContext().showAlertDialog({
      title: enable ? bundle.simpleSmartEnableTitle : bundle.simpleSmartDisableTitle,
      message: detail,
      autoCancel: true,
      primaryButton: {
        value: bundle.simpleSmartCancel,
        action: () => {}
      },
      secondaryButton: {
        value: reconnect ? bundle.simpleSmartReconnect : (enable ? bundle.simpleSmartConfirmOn : bundle.simpleSmartConfirmOff),
        action: () => {
          void this.commitSimpleSmart(enable, guard, reconnect);
        }
      }
    });
  }

  private async commitSimpleSmart(enable: boolean, guard: string, reconnect: boolean): Promise<void> {
    if (this.activeTab !== 2 || this.splitShowAdvancedPage) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (this.splitStore === null || this.probeService === null || guard.length === 0 ||
      guard !== this.smartChoiceGuard(enable) || reconnect !== (this.connState === ConnectionState.CONNECTED)) {
      this.openSplitReview(bundle.simpleSmartNoChange);
      return;
    }
    if (this.rejectUnsupportedSmartChoice(enable, bundle)) {
      return;
    }
    const result: SplitMutationResult = this.splitStore.applySimpleSmartChoice(enable, this.probeService.getSelfBundleName());
    if (!result.ok || result.requiresConfirmation) {
      this.openSplitReview(result.errorMessage.length > 0 ? result.errorMessage : bundle.simpleSmartNoChange);
      return;
    }
    this.splitFeedbackText = '';
    this.splitFeedbackError = false;
    this.refreshSplitView();
    if (reconnect) {
      await this.handleReconnectApplySplitChanges();
      if (this.activeTab === 2 && (this.splitFeedbackError || this.pendingChangePreview.hasPendingChanges)) {
        this.splitShowAdvancedPage = true;
      }
    }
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
    const clashPlanRes: ClashRuntimeCompileResult | null = this.resolveActiveClashGroupPlanForConnect(splitRes);
    if (clashPlanRes !== null && !clashPlanRes.ok) {
      this.splitFeedbackText = clashPlanRes.errorMessage;
      this.splitFeedbackError = true;
      return;
    }
    const clashGroupActive: boolean = clashPlanRes !== null && clashPlanRes.ok && clashPlanRes.plan !== null;
    const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
      splitRes,
      resolved.profile.profileId,
      clashGroupActive
    );
    if (!extraRes.ok) {
      this.splitFeedbackText = extraRes.errorMessage;
      this.splitFeedbackError = true;
      return;
    }

    if (this.settingsSnap?.useMiniBox === true) {
      const reason: string = this.miniCandidateError(resolved, splitRes);
      if (reason.length > 0) {
        this.splitFeedbackText = reason;
        this.splitFeedbackError = true;
        return;
      }
    }
    this.isReconnectingApply = true;
    this.isBusy = true;
    this.cancelActiveSmartNodeSelection('reconnect_apply_split');
    this.cancelActiveFailoverSwitch('reconnect_apply_split');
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
        extraRes.entries,
        this.settingsSnap.ipv6DualStackEnabled === true,
        clashPlanRes !== null ? clashPlanRes.plan : null
      );
      const settledSnap: ConnectionStateSnapshot = await this.controller.awaitSessionSettlement(15000);
      const activeReceipt = this.controller.getActiveScopeReceipt(splitRes);
      if (settledSnap.state === ConnectionState.CONNECTED && activeReceipt.active &&
        splitRes.candidateScopeFingerprint.length > 0 &&
        activeReceipt.appliedScopeFingerprint === splitRes.candidateScopeFingerprint &&
        activeReceipt.appliedSplitMode === splitRes.mode && activeReceipt.appliedRoutingPolicy === splitRes.routingPolicy) {
        this.appliedSplitSnapshot = nextSnapSnapshot;
        this.appliedSplitResolution = splitRes;
        this.activeRulePackContext = this.buildCurrentRulePackContext();
        this.activeServiceGroupsDoc = this.serviceGroupsDoc;
        this.activePrimaryProfileId = resolved.profile.profileId;
        this.activeRunningClashGroupName = clashGroupActive ? this.getActiveClashRoutingGroupName() : '';
        this.activeRunningClashGroupSummary = (clashGroupActive && clashPlanRes !== null)
          ? clashPlanRes.effectiveDisplaySummary
          : '';
        this.pendingRestoreReconnectNotice = '';
        this.captureFailoverBlueprintIfVerified();
        this.splitFeedbackText = '已重新连接，新分流设置已生效（尚未核实网页是否能正常打开）。';
        this.splitFeedbackError = false;
      } else {
        this.lastFailoverBlueprint = null;
        this.appliedSplitSnapshot = null;
        this.appliedSplitResolution = null;
        this.activeRulePackContext = null;
        this.activeServiceGroupsDoc = null;
        this.activePrimaryProfileId = '';
        this.activeRunningClashGroupName = '';
        this.activeRunningClashGroupSummary = '';
        if (settledSnap.state === ConnectionState.CONNECTED) {
          this.splitFeedbackText = '已连接，但无法确认新分流设置已生效。请检查应用范围后重新连接。';
        } else {
          this.splitFeedbackText = settledSnap.errorMessage.length > 0
            ? `重新连接未完成，新设置尚未生效：${settledSnap.errorMessage}`
            : '重新连接尚未完成，新分流设置尚未生效，请查看首页连接状态。';
        }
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
    if (!this.splitStore.restoreEditableSnapshot(this.appliedSplitSnapshot)) {
      this.openSplitReview(this.getLocalizedBundle().simpleSmartNoChange);
      return;
    }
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
    if (this.withdrawing) {
      return;
    }
    if (this.controller === null || this.profileStore === null || this.splitStore === null || this.probeService === null) {
      return;
    }
    if (this.isVerifyingConnection || this.isReattachTimedOut ||
      (this.connState === ConnectionState.ACTION_REQUIRED && this.homeFeedbackActionKind === 'safe_disconnect')) {
      if (this.isStoppingBusy) {
        return;
      }
      this.isStoppingBusy = true;
      this.cancelAnyInFlightSwitch('user_safe_reset');
      this.lastFailoverBlueprint = null;
      this.pendingRestoreReconnectNotice = '';
      this.nodeFailoverPolicy.onUserStopped(Date.now());
      try {
        this.clearHomeFeedback();
        await this.controller.safeResetUnverifiedSession('user_safe_reset_from_home');
        this.syncRuntimeAndRefreshUi();
        this.updateQuickSurfaceStatusText(true);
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
      if (this.isStoppingBusy || this.controller.systemEnd?.isTapOutdated(Date.now()) === true) {
        return;
      }
      this.isStoppingBusy = true;
      // A manual disconnect ends every automatic step, including a failover still running.
      this.cancelAnyInFlightSwitch('user_disconnected');
      this.lastFailoverBlueprint = null;
      this.pendingRestoreReconnectNotice = '';
      this.nodeFailoverPolicy.onUserStopped(Date.now());
      try {
        this.clearHomeFeedback();
        await this.controller.stopSession();
        this.syncRuntimeAndRefreshUi();
        this.updateQuickSurfaceStatusText(true);
      } finally {
        this.isStoppingBusy = false;
      }
      return;
    }

    if (this.isBusy || this.isStoppingBusy) {
      return;
    }
    this.isBusy = true;
    // The user asked to connect: cancel any stale failover/smart-pick and arm automatic failover for this session.
    this.cancelActiveSmartNodeSelection('new_session_started');
    this.cancelActiveFailoverSwitch('new_session_started');
    this.lastFailoverBlueprint = null;
    this.pendingRestoreReconnectNotice = '';
    this.nodeFailoverPolicy.onUserStarted(Date.now());
    try {
      const clashGroupModeActive: boolean = this.hasActiveClashRoutingGroup();
      if (
        !clashGroupModeActive &&
        this.settingsSnap.smartFastestAutoOnManualConnect === true &&
        !this.failoverSettings.pinned
      ) {
        const allNodes: Array<StoredProfileMeta> = this.profileStore.listProfiles('', 'recent', false);
        const curSelId: string = this.profileStore.getSelectedProfileId();
        const dedIds: Array<string> = this.collectDedicatedBindingProfileIds();
        // mini-box: nodes it cannot run are skipped by protocol first, then the fastest fresh candidates are
        // checked one at a time, so an incompatible first place hands over to the next runnable node. A plan
        // refused for every node stops the pick; the connect below then reports it.
        const prePick: SmartNodeSelectionDecision = SmartNodeSelector.selectBestRunnableNode(
          allNodes,
          curSelId,
          false,
          dedIds,
          Date.now(),
          this.settingsSnap.useMiniBox === true
            ? SmartNodeSelector.miniBoxGate((id: string, verdict: SmartRunnableVerdict): string => this.miniPickError(id, verdict))
            : null,
          true
        );
        if (
          prePick.ok &&
          !prePick.alreadyOptimal &&
          prePick.recommendedTier === 'fresh_verified' &&
          prePick.recommendedProfileId.length > 0
        ) {
          if (this.profileStore.selectProfile(prePick.recommendedProfileId)) {
            this.refreshProfilesView();
            this.refreshNodeFailoverLists();
          }
        }
      }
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

      const clashPlanRes: ClashRuntimeCompileResult | null = this.resolveActiveClashGroupPlanForConnect(splitRes);
      if (clashPlanRes !== null && !clashPlanRes.ok) {
        this.setHomeFeedback(clashPlanRes.errorMessage, true);
        this.syncRuntimeAndRefreshUi();
        return;
      }
      const clashGroupActive: boolean = clashPlanRes !== null && clashPlanRes.ok && clashPlanRes.plan !== null;
      const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
        splitRes,
        resolved.profile.profileId,
        clashGroupActive
      );
      if (!extraRes.ok) {
        this.setHomeFeedback(extraRes.errorMessage, true, '前往分流页调整', 'open_split');
        return;
      }

      this.clearHomeFeedback();
      if (clashGroupActive && this.settingsSnap.smartFastestAutoOnManualConnect === true) {
        const grpName: string = this.getActiveClashRoutingGroupName();
        this.setHomeFeedback(`当前按已启用的 Clash 策略组「${grpName}」连接（已暂停单节点连接前优选）。`, false);
      }
      await this.startChosenConnection(resolved.profile, splitRes, clashPlanRes, extraRes.entries);
      this.refreshProfilesView();
      this.syncRuntimeAndRefreshUi();
    } finally {
      this.isBusy = false;
    }
  }

  // The start behind a tap, and behind the return of a VPN that the system has ended.
  private async startChosenConnection(
    profile: AuthorizedOutboundProfile,
    splitRes: EffectiveSplitResolution,
    clashPlanRes: ClashRuntimeCompileResult | null,
    extraEntries: Array<ExtraOutboundProfileEntry>,
    returnQuery: number = 0
  ): Promise<void> {
    if (this.controller === null || this.splitStore === null) {
      return;
    }
    const clashGroupActive: boolean = clashPlanRes !== null && clashPlanRes.ok && clashPlanRes.plan !== null;
    // Remove any legacy plaintext draft left from earlier engineering probe builds
    this.controller.clearAuthorizedProfileDraft();
    const pendingAppliedSnapshot: SplitEditableSnapshot = this.splitStore.captureEditableSnapshot();
    const pendingRulePack: LocalRouteRulePackContext | null = this.buildCurrentRulePackContext();
    const pendingServiceDoc: ServiceGroupsDocument = this.serviceGroupsDoc;

    const startSnap: ConnectionStateSnapshot = await this.controller.startFormalClientSession(
      profile,
      splitRes,
      ProfileConfigManager.createDefaultDnsPolicy(),
      this.settingsSnap.mtu,
      this.settingsSnap.lowPowerModeEnabled,
      this.settingsSnap.autoReconnectOnNetworkSwitch,
      this.settingsSnap.allowBackgroundRun,
      extraEntries,
      this.settingsSnap.ipv6DualStackEnabled === true,
      clashPlanRes !== null ? clashPlanRes.plan : null,
      false,
      returnQuery
    );
    if (startSnap.state === ConnectionState.CONNECTED && this.controller.getActiveScopeReceipt(splitRes).active) {
      this.appliedSplitSnapshot = pendingAppliedSnapshot;
      this.appliedSplitResolution = splitRes;
      this.activeRulePackContext = pendingRulePack;
      this.activeServiceGroupsDoc = pendingServiceDoc;
      this.activePrimaryProfileId = profile.profileId;
      this.activeRunningClashGroupName = clashGroupActive ? this.getActiveClashRoutingGroupName() : '';
      this.activeRunningClashGroupSummary = (clashGroupActive && clashPlanRes !== null)
        ? clashPlanRes.effectiveDisplaySummary
        : '';
      this.captureFailoverBlueprintIfVerified();
    } else if (startSnap.state !== ConnectionState.CONNECTING && startSnap.state !== ConnectionState.RETRYING) {
      this.activeRunningClashGroupName = '';
      this.activeRunningClashGroupSummary = '';
    } else {
      this.activeRunningClashGroupName = clashGroupActive ? this.getActiveClashRoutingGroupName() : '';
      this.activeRunningClashGroupSummary = (clashGroupActive && clashPlanRes !== null)
        ? clashPlanRes.effectiveDisplaySummary
        : '';
    }
  }

  // ---- The system has ended the VPN because memory ran short: the same connection again, without a tap. ----

  // Asked by every sync, and with nothing but what that sync already knows. SystemEndReconnectPolicy says which end counts.
  private returnIfSystemEndedVpn(): void {
    const ctrl: ConnectionController | null = this.controller;
    const svc: SystemProbeService | null = this.probeService;
    if (ctrl === null || svc === null || !this.canReturnNow() ||
      (!this.uiVisible && this.settingsSnap.allowBackgroundRun !== true)) {
      return;
    }
    if (ctrl.systemEnd?.take(ctrl.getSystemEndSituation(), ctrl.isAutoReconnectEnabled(), Date.now()) === true) {
      void this.returnAfterSystemEnd(ctrl, svc);
    }
  }

  // Whatever the user is doing with the connection, or is about to do with the key they opened LinkFlow with, comes first.
  private canReturnNow(): boolean {
    const keys: Array<string> = ['linkflowPendingNotificationAction', 'linkflowPendingWidgetAction'];
    return !this.withdrawing && !this.isBusy && !this.isStoppingBusy && !this.isSwitchingProfile && !this.smartPickRunning &&
      this.activeSwitchExec === null &&
      !keys.some((key: string): boolean => (AppStorage.get<string>(key) ?? '').length > 0);
  }

  private async returnAfterSystemEnd(ctrl: ConnectionController, svc: SystemProbeService): Promise<void> {
    const query: number = ctrl.systemEnd.queryId();
    const vpn: SystemVpnActiveCheck = await svc.checkSystemVpnActive();
    if (query !== ctrl.systemEnd.queryId() || this.controller !== ctrl || this.probeService !== svc) {
      return;
    }
    if (!ctrl.isAutoReconnectEnabled()) {
      ctrl.systemEnd.drop('switched_off');
    } else if (!this.canReturnNow() || (!this.uiVisible && this.settingsSnap.allowBackgroundRun !== true) ||
      !ctrl.systemEnd.holds(ctrl.getSystemEndSituation())) {
      ctrl.systemEnd.drop('superseded');
    } else if (vpn !== SystemVpnActiveCheck.NO_VPN) {
      ctrl.systemEnd.drop(vpn === SystemVpnActiveCheck.VPN_STILL_ACTIVE ? 'other_vpn' : 'unclear');
    } else {
      this.isBusy = true;
      try {
        await this.startAgain(ctrl, svc.getSelfBundleName());
      } finally {
        if (query === ctrl.systemEnd.queryId()) {
          ctrl.systemEnd.settle();
        }
        this.isBusy = false;
      }
    }
    this.syncForVisibility();
  }

  // The user's node and range as a tap would take them, but nothing is chosen anew: no faster node, and only the range that
  // the ended VPN had.
  private async startAgain(ctrl: ConnectionController, self: string): Promise<void> {
    if (this.profileStore === null || this.splitStore === null) {
      return;
    }
    const resolved: ResolvedProfileResult = this.profileStore.resolveSelectedProfileForConnect();
    const splitRes: EffectiveSplitResolution = this.splitStore.resolveEffectiveSplitConfig(self);
    if (!resolved.ok || resolved.profile === null || !splitRes.valid || splitRes.requiresScopeConfirmation) {
      ctrl.systemEnd.drop('not_ready');
      return;
    }
    if (!ctrl.systemEnd.isSameRange(splitRes.candidateScopeFingerprint)) {
      ctrl.systemEnd.drop('range_changed');
      return;
    }
    const clashPlanRes: ClashRuntimeCompileResult | null = this.resolveActiveClashGroupPlanForConnect(splitRes);
    const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
      splitRes, resolved.profile.profileId, clashPlanRes !== null && clashPlanRes.plan !== null);
    if ((clashPlanRes !== null && !clashPlanRes.ok) || !extraRes.ok) {
      ctrl.systemEnd.drop('not_ready');
      return;
    }
    this.splitResolution = splitRes;
    this.nodeFailoverPolicy.onUserStarted(Date.now());
    ctrl.systemEnd.start(!this.uiVisible, Date.now());
    await this.startChosenConnection(resolved.profile, splitRes, clashPlanRes, extraRes.entries, ctrl.systemEnd.queryId());
  }

  // A rule pack is replaced only when no session, automatic recovery or confirmed rebuild still reads the
  // rule files it started with: a rebuild briefly shows DISCONNECTED before it relaunches the same plan.
  private isRulePackHeldBySession(): boolean {
    return this.isConnectionStateBusyForProfileMutation(this.connState) ||
      (this.activeSwitchExec !== undefined && this.activeSwitchExec !== null) ||
      (this.controller !== null && this.controller.holdsSessionRuleFiles());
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
    this.cancelActiveSmartNodeSelection('profile_deleted');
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
        if (this.clashGroupStore !== null) {
          this.clashGroupsDoc = this.clashGroupStore.reconcileDeletedProfileDetailed(profileId).snapshot;
        }
        this.cancelAnyInFlightSwitch('profile_deleted');
        if (this.controller !== null) {
          this.controller.clearRetainedSessionContextForDeletedProfiles(
            [profileId],
            this.selectedProfileId.trim().length === 0
          );
        }
        this.refreshNodeFailoverView(Date.now());
        this.updateQuickSurfaceStatusText(true);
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
    this.cancelActiveSmartNodeSelection('subscription_deleted');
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
        if (this.savedClashStore !== null) {
          this.savedClashStore.removeSource(sourceId);
        }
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
        if (this.clashGroupStore !== null) {
          this.clashGroupsDoc = this.clashGroupStore.removeSourceGroupsDetailed(sourceId).snapshot;
        }
        this.cancelAnyInFlightSwitch('subscription_deleted');
        if (this.controller !== null) {
          this.controller.clearRetainedSessionContextForDeletedProfiles(
            subProfileIds,
            this.selectedProfileId.trim().length === 0
          );
        }
        this.refreshNodeFailoverView(Date.now());
        this.updateQuickSurfaceStatusText(true);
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
    // UDP (QUIC) nodes: a TCP handshake cannot tell whether they work, so none is made for them.
    const portCheckable: boolean = ProfileStore.isTcpPortCheckMeaningful(resolved.profile.protocol);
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
          if (!portCheckable) {
            return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '', notApplicable: true };
          }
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
      if (item.status === 'not_applicable') {
        // Nothing is stored: neither "port down" nor "available" would be true for this node.
        this.profileBannerText = LocaleManager.fillTemplate(this.getLocalizedBundle().latencyUdpNeedsConnect, ['name'], [targetName]);
        this.profileBannerIsError = false;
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
    // A smart pick runs on the same tester, so leaving the page or the tab stops it too.
    const wasSmartPick: boolean = this.smartPickRunning;
    this.activeSmartPickToken += 1;
    this.smartPickRunning = false;
    this.activeBatchLatencyUiToken += 1;
    this.activeSingleLatencyUiToken += 1;
    this.batchLatencyCoordinator.cancel(reason);
    this.batchLatencyRunning = false;
    this.batchLatencyProgressText = '';
    this.checkingLatencyProfileId = '';
    if (reason === 'user_cancelled') {
      this.profileBannerText = wasSmartPick
        ? this.getLocalizedBundle().smartPickCancelled
        : '已取消 TCP 延迟检测，后续迟到结果将自动丢弃。';
      this.profileBannerIsError = false;
    }
  }

  // Keeps real end-to-end results (confirmed exit, or a tunnel/DNS failure while online) per node.
  // Reads the evidence this sync already has; each check is stored once.
  private recordNodeQualityFromEvidence(evidence: LayeredConnectionEvidence): void {
    if (this.nodeQualityStore === null) {
      return;
    }
    const e2e: EndToEndEvidence = evidence.endToEnd;
    this.nodeQualityStore.recordFromEndToEnd({
      boundProfileId: e2e.boundProfileId !== undefined ? e2e.boundProfileId : '',
      status: `${e2e.status}`,
      latencyMs: e2e.latencyMs,
      checkedAtMs: e2e.checkedAtMs,
      independentEgressConfirmed: e2e.independentEgressConfirmed === true,
      physicalOnline: this.isPhysicalOnline
    });
  }

  // Settings card text: what this connection covers and when a change applies. Uses the coverage the
  // split sync already read (no extra file read here).
  private refreshIpv6TunnelText(): void {
    const live: Ipv6TunnelCoverageState = this.ipv6CoverageState;
    const applied: boolean = live === 'enabled_attached' || live === 'unsupported_by_device';
    this.ipv6TunnelCoverageText = Ipv6TunnelPolicy.describeCoverage(
      this.settingsSnap.ipv6DualStackEnabled === true,
      live,
      this.isConnectionStateBusyForProfileMutation(this.connState),
      applied,
      this.getLocalizedBundle()
    );
  }

  private realSamplesFor(profileId: string): Array<NodeQualitySample> {
    const history: Array<NodeQualitySample> = this.nodeQualityStore !== null
      ? this.nodeQualityStore.getSamples(profileId)
      : [];
    const meta: StoredProfileMeta | null = this.profileStore !== null ? this.profileStore.getProfileMeta(profileId) : null;
    const record: VerifiedRecordLike | null = meta === null ? null : {
      lastVerifiedLatencyMs: meta.lastVerifiedLatencyMs,
      lastVerifiedCheckedAtMs: meta.lastVerifiedCheckedAtMs,
      lastLatencyCheckedAtMs: meta.lastLatencyCheckedAtMs,
      lastLatencySource: meta.lastLatencySource,
      lastLatencyReachable: meta.lastLatencyReachable
    };
    return FastestNodePicker.mergeRealSamples(history, record);
  }

  // On-demand only (a button press): tests the chosen group with the shared tester (same concurrency
  // cap, cancel and late-result guard), then keeps the current node unless another one is clearly
  // better. Connected: switches through the same rollback path as a manual pick. Not connected: only
  // changes the selection. Nothing runs again on its own.
  private async handleStartSmartPick(groupIds: Array<string>, scopeLabel: string): Promise<void> {
    if (this.hasActiveClashRoutingGroup()) {
      this.profileBannerText = this.getLocalizedBundle().smartPickScopeBlocked;
      this.profileBannerIsError = true;
      return;
    }
    if (this.profileStore === null || this.splitStore === null || this.controller === null || this.probeService === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (
      this.batchLatencyRunning ||
      this.smartPickRunning ||
      this.checkingLatencyProfileId.length > 0 ||
      this.isSwitchingProfile ||
      this.isBusy ||
      this.isStoppingBusy ||
      this.isDeletingBusy
    ) {
      this.profileBannerText = bundle.smartPickBusy;
      this.profileBannerIsError = false;
      return;
    }
    if (!this.isPhysicalOnline || !this.controller.isPhysicalNetworkAvailable()) {
      this.profileBannerText = bundle.smartPickOffline;
      this.profileBannerIsError = true;
      return;
    }
    // A pinned node is never replaced by a pick, so the group is not even tested.
    if (this.failoverSettings.pinned && this.profileStore.getSelectedProfileId().length > 0) {
      this.profileBannerText = bundle.smartPickBlockedByPin;
      this.profileBannerIsError = false;
      return;
    }
    const store: ProfileStore = this.profileStore;
    const ctrl: ConnectionController = this.controller;
    const startedAt: number = Date.now();
    const currentId: string = store.getSelectedProfileId();
    // mini-box: a node its protocol or transport rules out, or one that must exceed the exit limit under the
    // service assignments the checks below use (the running session's while one runs), is neither planned into
    // the tested share, port-tested nor read. Both are applied before the share is cut to 40 (12 power saving).
    const runningAtStart: FailoverSessionBlueprint | null =
      this.isConnectionStateBusyForProfileMutation(ctrl.getStateSnapshot().state) ? this.lastFailoverBlueprint : null;
    const groupGate: SmartRunnableGate | null = this.miniRunnableGate(runningAtStart);
    if (groupGate !== null && (groupGate.planRefusal ?? '').length > 0) {
      // No node of any group can run with these assignments: say what to change, test nothing.
      this.profileBannerText = groupGate.planRefusal ?? '';
      this.profileBannerIsError = true;
      return;
    }
    let ruledOutInGroup: number = 0;
    let outsideLimitInGroup: number = 0;
    let currentOutsideLimit: boolean = false;
    const plan: FastestPickTestPlan = FastestNodePicker.planCandidates(
      groupIds,
      currentId,
      (id: string): boolean => {
        const m: StoredProfileMeta | null = store.getProfileMeta(id);
        if (m !== null && groupGate !== null && !groupGate.metaFits(m)) {
          ruledOutInGroup += 1;
          return false;
        }
        // sing-box (no gate) plans exactly as before: the exit limit is a mini-box matter only.
        if (m !== null && groupGate !== null && !SmartNodeSelector.gateAdmits(groupGate, id)) {
          outsideLimitInGroup += 1;
          currentOutsideLimit = currentOutsideLimit || id === currentId;
          return false;
        }
        return m !== null;
      },
      (id: string): boolean => FastestNodePicker.hasFreshRealEvidence(this.realSamplesFor(id), startedAt),
      (id: string): boolean => {
        const m: StoredProfileMeta | null = store.getProfileMeta(id);
        return m !== null && m.isFavorite === true;
      },
      this.settingsSnap.lowPowerModeEnabled
    );
    if (plan.ids.length === 0) {
      const emptyKind: MiniBoxNoRunnableKind = outsideLimitInGroup > 0 ? 'exit_limit' : 'node';
      this.profileBannerText = ruledOutInGroup + outsideLimitInGroup > 0
        ? ProfileConfigManager.describeMiniBoxNoRunnable(ruledOutInGroup, 0, this.getResolvedLocale(), emptyKind)
        : bundle.smartPickNoCandidates;
      this.profileBannerIsError = ruledOutInGroup + outsideLimitInGroup > 0;
      return;
    }
    const targets: Array<BatchLatencyTarget> = [];
    for (let i = 0; i < plan.ids.length; i++) {
      const meta: StoredProfileMeta | null = store.getProfileMeta(plan.ids[i]);
      if (meta !== null) {
        targets.push({ profileId: meta.profileId, label: meta.name, sourceId: meta.sourceId });
      }
    }
    this.activeBatchLatencyUiToken += 1;
    const myUiToken: number = this.activeBatchLatencyUiToken;
    this.activeSmartPickToken += 1;
    const myPickToken: number = this.activeSmartPickToken;
    const start: FastestPickRunSnapshot = {
      runToken: myUiToken,
      selectedProfileId: currentId,
      connectionEpoch: ctrl.getVerifyEpoch(),
      physicalOnline: true
    };
    // Discard results at the point of use as well as at the end of the batch. An old
    // network's measurement must not be present when the next session ranks its nodes.
    const groupStillCurrent = (): boolean => {
      return myUiToken === this.activeBatchLatencyUiToken && myPickToken === this.activeSmartPickToken &&
        this.controller === ctrl && this.profileStore === store && ctrl.getVerifyEpoch() === start.connectionEpoch &&
        ctrl.isPhysicalNetworkAvailable() && store.getSelectedProfileId() === currentId;
    };
    this.smartPickRunning = true;
    this.batchLatencyRunning = true;
    this.batchLatencyProgressText = LocaleManager.fillTemplate(
      bundle.smartPickProgress,
      ['scope', 'done', 'total'],
      [scopeLabel, '0', String(targets.length)]
    );
    const progress: BatchLatencyProgress = await this.batchLatencyCoordinator.runBatch(
      targets,
      scopeLabel,
      async (pid: string, _runId: number, cancelToken?: LatencyCancelToken): Promise<BatchLatencyProbeOutput> => {
        if (!groupStillCurrent() || cancelToken?.isCancelled() === true) {
          if (myUiToken === this.activeBatchLatencyUiToken && myPickToken === this.activeSmartPickToken) {
            this.batchLatencyCoordinator.cancel('pick_context_changed');
          }
          return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '' };
        }
        const resolved: ResolvedProfileResult = store.resolveProfileForConnect(pid);
        if ((cancelToken !== undefined && cancelToken.isCancelled()) || !resolved.ok || resolved.profile === null) {
          return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: resolved.errorMessage };
        }
        // UDP (QUIC) nodes: ranked on real-channel results only, never on a TCP handshake.
        if (!ProfileStore.isTcpPortCheckMeaningful(resolved.profile.protocol)) {
          return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '', notApplicable: true };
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
        if (p.running && groupStillCurrent()) {
          this.batchLatencyProgressText = LocaleManager.fillTemplate(
            bundle.smartPickProgress,
            ['scope', 'done', 'total'],
            [p.scopeLabel, String(p.completedCount), String(p.totalCount)]
          );
        }
      },
      (item: BatchLatencyItemResult, _runId: number) => {
        if (!groupStillCurrent() || item.status === 'not_applicable') {
          return;
        }
        // Port results only ever go to the separate TCP fields, never to the verified ones.
        store.recordTcpLatencyCheckResult(item.profileId, item.tcpLatencyMs, item.checkedAtMs);
      }
    );
    // Cancelled, superseded, page left: whoever bumped the token owns the message.
    if (myUiToken !== this.activeBatchLatencyUiToken) {
      if (myPickToken === this.activeSmartPickToken) {
        this.smartPickRunning = false;
      }
      return;
    }
    this.smartPickRunning = false;
    this.batchLatencyRunning = false;
    this.batchLatencyProgressText = '';
    this.refreshProfilesView();
    if (this.controller !== ctrl || this.profileStore !== store) {
      this.profileBannerText = bundle.smartPickAbortNetwork;
      this.profileBannerIsError = false;
      return;
    }
    const now: FastestPickRunSnapshot = {
      runToken: this.activeBatchLatencyUiToken,
      selectedProfileId: store.getSelectedProfileId(),
      connectionEpoch: ctrl.getVerifyEpoch(),
      physicalOnline: ctrl.isPhysicalNetworkAvailable()
    };
    const abort: FastestPickAbortCode = FastestNodePicker.checkRunStillValid(start, now, progress.cancelled);
    if (abort.length > 0) {
      const abortText: string = FastestNodePicker.describeAbort(abort, bundle);
      if (abortText.length > 0) {
        this.profileBannerText = abortText;
        this.profileBannerIsError = false;
      }
      return;
    }
    const inputs: Array<FastestPickCandidateInput> = progress.results.map(
      (r: BatchLatencyItemResult): FastestPickCandidateInput => {
        return {
          profileId: r.profileId,
          tcpStatus: r.status,
          tcpLatencyMs: r.tcpLatencyMs,
          realSamples: this.realSamplesFor(r.profileId)
        };
      }
    );
    const sessionActive: boolean = this.isConnectionStateBusyForProfileMutation(ctrl.getStateSnapshot().state);
    let decision: FastestPickDecision;
    if (groupGate === null) {
      decision = FastestNodePicker.decide(inputs, currentId, Date.now());
    } else {
      // Only the node the decision ends on is checked, one at a time, after the last await; while a
      // session runs, against its verified blueprint (the one the switch below keeps).
      const running: FailoverSessionBlueprint | null = sessionActive ? this.lastFailoverBlueprint : null;
      const runnable: FastestRunnableDecision = FastestNodePicker.decideRunnable(inputs, currentId, Date.now(),
        (id: string, verdict: SmartRunnableVerdict): string => this.miniPickError(id, verdict, running),
        SMART_MAX_RUNNABLE_CHECKS);
      if (runnable.planRefused) {
        this.profileBannerText = runnable.refusalReason;
        this.profileBannerIsError = true;
        return;
      }
      if (runnable.noneRunnable) {
        const noneKind: MiniBoxNoRunnableKind = runnable.onlyAmong !== undefined || outsideLimitInGroup > 0
          ? 'exit_limit' : 'node';
        this.profileBannerText = ProfileConfigManager.describeMiniBoxNoRunnable(ruledOutInGroup,
          runnable.checkedProfileIds.length, this.getResolvedLocale(), noneKind);
        this.profileBannerIsError = true;
        return;
      }
      decision = runnable.decision;
      if (currentOutsideLimit && decision.action === 'switch' && decision.reasonCode === 'PICK_SWITCH_OUTSIDE_GROUP') {
        // The current node is in the group but cannot run with these assignments: say so.
        decision.reasonCode = 'PICK_SWITCH_CURRENT_DOWN';
      }
    }
    const capNote: string = FastestNodePicker.describePlanCap(plan, bundle);
    const withCap = (text: string): string => capNote.length > 0 ? `${text} ${capNote}` : text;
    if (decision.action !== 'switch') {
      this.profileBannerText = withCap(
        FastestNodePicker.describeDecision(decision, (id: string): string => this.profileNameOf(id), bundle, sessionActive)
      );
      this.profileBannerIsError = false;
      return;
    }
    const targetId: string = decision.targetProfileId;
    const targetName: string = this.profileNameOf(targetId);
    // Pinned or a Clash group took over while the group was being tested: a pick overrides neither.
    if (this.failoverSettings.pinned) {
      this.profileBannerText = bundle.smartPickBlockedByPin;
      this.profileBannerIsError = false;
      return;
    }
    if (this.hasActiveClashRoutingGroup()) {
      this.profileBannerText = bundle.smartPickScopeBlocked;
      this.profileBannerIsError = true;
      return;
    }
    let pickExec: ActiveSwitchExecution | null = null;
    let runningBlueprint: FailoverSessionBlueprint | null = null;
    if (sessionActive) {
      if (this.isSwitchingProfile || this.isBusy || this.isStoppingBusy) {
        this.profileBannerText = bundle.smartPickBusy;
        this.profileBannerIsError = false;
        return;
      }
      // The same automated recommendation as the global pick: the switch and any rollback keep the
      // verified running session (scope, per-app nodes, DNS, MTU, IPv6); a pending split or DNS draft
      // never rides along. Checked before the running session is touched.
      const verifiedBp: FailoverBlueprintCheckResult = this.verifyFailoverPreservedBlueprint(targetId);
      if (!verifiedBp.ok || verifiedBp.blueprint === null || verifiedBp.extraRes === null) {
        if (verifiedBp.errorCode === 'ERR_FAILOVER_DEDICATED_CONFLICT') {
          this.profileBannerText = LocaleManager.fillTemplate(bundle.smartPickDedicatedBlocked, ['name'], [targetName]);
        } else if (verifiedBp.errorCode === 'ERR_FAILOVER_SCOPE_UNCONFIRMED' || verifiedBp.errorCode === 'ERR_FAILOVER_CLASH_GROUP_ACTIVE') {
          this.profileBannerText = bundle.smartPickScopeBlocked;
        } else {
          this.profileBannerText = bundle.failoverContextUnverifiedPaused;
        }
        this.profileBannerIsError = true;
        return;
      }
      runningBlueprint = verifiedBp.blueprint;
      this.switchExecSeq = (this.switchExecSeq ?? 0) + 1;
      pickExec = {
        opId: this.switchExecSeq,
        kind: 'smart_pick',
        targetProfileId: targetId,
        cancelled: false,
        cancelReason: '',
        attemptCtrlGen: 0,
        blueprint: verifiedBp.blueprint,
        extraEntries: verifiedBp.extraRes.entries
      };
      // Pinning, leaving the page, a manual choice or a new session cancel it like the global pick.
      this.activeSwitchExec = pickExec;
    }
    // Connected: stop and reconnect with rollback. Not connected: only the selection changes.
    let ok: boolean = false;
    let cancelled: boolean = false;
    let outcome: ProfileSwitchOutcome | null = null;
    this.isSwitchingProfile = true;
    try {
      outcome = await this.switchProfileWithRollback(targetId);
      cancelled = outcome.cancelled === true || (pickExec !== null && pickExec.cancelled);
      ok = !cancelled && outcome.ok && outcome.switched && outcome.activeProfileId === targetId &&
        store.getSelectedProfileId() === targetId;
    } finally {
      if (pickExec === null) {
        this.isSwitchingProfile = false;
      } else if (this.activeSwitchExec === pickExec) {
        this.activeSwitchExec = null;
        this.isSwitchingProfile = false;
      }
    }
    if (ok) {
      // The user asked for this pick: failover counts afresh and does not switch it away.
      this.nodeFailoverPolicy.onManualSelect(targetId, Date.now());
      if (runningBlueprint !== null) {
        // The session still runs the scope it was verified with; only the primary node changed.
        this.appliedSplitSnapshot = runningBlueprint.appliedSplitSnapshot;
        this.appliedSplitResolution = runningBlueprint.splitResolution;
        this.activePrimaryProfileId = targetId;
      }
    }
    this.refreshProfilesView();
    this.syncRuntimeAndRefreshUi();
    this.refreshNodeFailoverView(Date.now());
    if (cancelled) {
      // Whoever cancelled (pin, a newer choice, a stop) owns the message; a failed restore of the old
      // selection is still reported, and so is a pin that came after the old session was stopped.
      if (outcome !== null && outcome.rollbackSelectFailed === true && outcome.errorMessage.length > 0) {
        this.profileBannerText = outcome.errorMessage;
        this.profileBannerIsError = true;
      } else if (
        pickExec !== null &&
        pickExec.cancelReason === 'pinned_current_node' &&
        ctrl.getStateSnapshot().state === ConnectionState.DISCONNECTED
      ) {
        this.profileBannerText = bundle.smartPickPinnedStopped;
        this.profileBannerIsError = true;
      }
      return;
    }
    this.profileBannerText = ok
      ? withCap(FastestNodePicker.describeDecision(decision, (id: string): string => this.profileNameOf(id), bundle, sessionActive))
      : LocaleManager.fillTemplate(bundle.smartPickSwitchFailed, ['name'], [targetName]);
    this.profileBannerIsError = !ok;
  }

  private async handleStartBatchLatencyTest(profileIds: Array<string>, scopeLabel: string): Promise<void> {
    if (this.profileStore === null || profileIds.length === 0 || this.isDeletingBusy) {
      return;
    }
    if (!this.isPhysicalOnline) {
      this.profileBannerText = this.getLocalizedBundle().profilesBatchOffline;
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
    this.batchLatencyProgressText = LocaleManager.fillTemplate(
      this.getLocalizedBundle().profilesBatchProgress,
      ['scope', 'done', 'total', 'ok'],
      [scopeLabel, '0', String(targets.length), '0']
    );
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
        // UDP (QUIC) nodes are not port-checked: the result would mean nothing either way.
        if (!ProfileStore.isTcpPortCheckMeaningful(resolved.profile.protocol)) {
          return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '', notApplicable: true };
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
          this.batchLatencyProgressText = LocaleManager.fillTemplate(
            this.getLocalizedBundle().profilesBatchProgress,
            ['scope', 'done', 'total', 'ok'],
            [p.scopeLabel, String(p.completedCount), String(p.totalCount), String(p.reachableCount)]
          );
        }
      },
      (item: BatchLatencyItemResult, _runId: number) => {
        if (myUiToken !== this.activeBatchLatencyUiToken || item.status === 'not_applicable') {
          return;
        }
        store.recordTcpLatencyCheckResult(item.profileId, item.tcpLatencyMs, item.checkedAtMs, item.status === 'timeout');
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
      // Skipped UDP nodes are reported apart: they are neither in "answered" nor in "failed".
      const skippedUdp: number = progress.notApplicableCount !== undefined ? progress.notApplicableCount : 0;
      const portChecked: number = progress.totalCount - skippedUdp;
      const doneText: string = LocaleManager.fillTemplate(
        this.getLocalizedBundle().profilesBatchDone,
        ['scope', 'ok', 'total', 'timeout', 'failed'],
        [
          progress.scopeLabel,
          String(progress.reachableCount),
          String(portChecked),
          String(progress.timeoutCount),
          String(progress.failedCount)
        ]
      );
      const udpNote: string = skippedUdp > 0
        ? LocaleManager.fillTemplate(this.getLocalizedBundle().profilesBatchUdpNote, ['n'], [String(skippedUdp)])
        : '';
      this.profileBannerText = udpNote.length > 0 ? `${doneText} ${udpNote}` : doneText;
      this.profileBannerIsError = progress.reachableCount === 0 && portChecked > 0;
    }
  }

  private collectDedicatedBindingProfileIds(): Array<string> {
    if (this.splitStore === null || this.probeService === null) {
      return [];
    }
    const res: EffectiveSplitResolution = this.splitStore.resolveEffectiveSplitConfig(this.probeService.getSelfBundleName());
    const ids: Array<string> = [];
    const bindings: Array<AppServiceNodeBinding> = res.serviceNodeBindings !== undefined ? res.serviceNodeBindings : [];
    for (let i = 0; i < bindings.length; i++) {
      const pid: string = bindings[i].profileId.trim();
      if (pid.length > 0 && ids.indexOf(pid) < 0) {
        ids.push(pid);
      }
    }
    return ids;
  }

  private cancelActiveSmartNodeSelection(reason: string): void {
    if (this.smartPickRunning && this.batchLatencyRunning) {
      this.cancelActiveBatchLatencyTest(reason);
    }
    const hasSmartSwitch: boolean = this.activeSwitchExec !== null && this.activeSwitchExec.kind === 'smart_pick';
    if (!this.smartPickRunning && !this.smartNodeCoordinator.isRunning() && !hasSmartSwitch) {
      return;
    }
    // Leaving the tab or locking the screen stops a pick that is still testing (done above), but not a
    // switch it already started: the old session may already be stopped, and cancelling now would leave
    // the user disconnected. Pin, a manual choice, a new session, a stop or a revoke still cancel it.
    if (hasSmartSwitch && (reason === 'left_profiles_tab' || reason === 'page_hidden')) {
      return;
    }
    this.activeSmartPickUiToken += 1;
    this.smartNodeCoordinator.cancel(reason);
    if (this.activeSwitchExec !== null && this.activeSwitchExec.kind === 'smart_pick') {
      this.activeSwitchExec.cancelled = true;
      this.activeSwitchExec.cancelReason = reason;
    }
    this.smartPickRunning = false;
    this.smartPickProgressText = '';
    if (reason === 'user_cancelled') {
      this.profileBannerText = this.getLocalizedBundle().smartPickCancelled;
      this.profileBannerIsError = false;
    }
  }

  private handleToggleSmartFastestOptIn(enabled: boolean): void {
    if (this.settingsStore === null) {
      return;
    }
    const res = this.settingsStore.setSmartFastestAutoOnManualConnectDetailed(enabled);
    this.settingsSnap = res.snapshot;
    this.smartFastestSyncRev += 1;
    if (!res.ok) {
      this.settingsFeedbackText = this.getLocalizedBundle().smartPickSaveFailed;
      this.settingsFeedbackIsError = true;
    } else {
      this.settingsFeedbackText = '';
      this.settingsFeedbackIsError = false;
    }
    this.refreshProfilesView();
  }

  private handleToggleIpv6DualStack(enabled: boolean): void {
    if (this.settingsStore === null) {
      return;
    }
    const res = this.settingsStore.setIpv6DualStackEnabledDetailed(enabled);
    this.settingsSnap = res.snapshot;
    this.ipv6DualStackSyncRev += 1;
    this.refreshIpv6TunnelText();
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (!res.ok) {
      this.settingsFeedbackText = bundle.ipv6DualStackSaveFailed;
      this.settingsFeedbackIsError = true;
    } else if (this.isConnectionStateBusyForProfileMutation(this.connState)) {
      this.settingsFeedbackText = bundle.ipv6DualStackPendingReconnect;
      this.settingsFeedbackIsError = false;
    } else {
      this.settingsFeedbackText = '';
      this.settingsFeedbackIsError = false;
    }
  }

  private async handleSmartPickFastestNode(): Promise<void> {
    if (this.controller === null || this.profileStore === null || this.isDeletingBusy || this.batchLatencyRunning || this.smartPickRunning) {
      return;
    }
    const b: LocalizedStringsBundle = this.getLocalizedBundle();
    const store: ProfileStore = this.profileStore;
    const allNodes: Array<StoredProfileMeta> = store.listProfiles('', 'recent', false);
    const currentId: string = store.getSelectedProfileId();
    const dedicatedIds: Array<string> = this.collectDedicatedBindingProfileIds();

    if (this.hasActiveClashRoutingGroup()) {
      const grpName: string = this.getActiveClashRoutingGroupName();
      this.profileBannerText = `当前已启用 Clash 策略组「${grpName}」作为主路由，已暂停单节点智能优选；如需切回单节点请先在策略组卡片点击「改回单节点模式」。`;
      this.profileBannerIsError = true;
      return;
    }
    if (this.failoverSettings.pinned && currentId.length > 0) {
      this.profileBannerText = b.smartPickBlockedByPin;
      this.profileBannerIsError = true;
      return;
    }
    if (allNodes.length === 0) {
      return;
    }

    const ctrl: ConnectionController = this.controller;
    const startEpoch: number = ctrl.getVerifyEpoch();
    const startOnline: boolean = ctrl.isPhysicalNetworkAvailable();
    const runningForPick: boolean = this.connState === ConnectionState.CONNECTED ||
      this.connState === ConnectionState.CONNECTING || this.connState === ConnectionState.RETRYING;
    // Offline ranking may still display cached results while idle, but must never tear down
    // an existing tunnel to switch to a node that cannot be reached on this network.
    if (runningForPick && !startOnline) {
      this.profileBannerText = b.smartPickOffline;
      this.profileBannerIsError = true;
      return;
    }
    this.activeSmartPickUiToken += 1;
    const myUiToken: number = this.activeSmartPickUiToken;
    // This guard applies to ranking only. A successful controlled switch changes its own epoch.
    const pickStillCurrent = (): boolean => {
      return myUiToken === this.activeSmartPickUiToken && this.controller === ctrl && this.profileStore === store &&
        startEpoch === ctrl.getVerifyEpoch() && startOnline === ctrl.isPhysicalNetworkAvailable() &&
        currentId === store.getSelectedProfileId();
    };
    this.smartPickRunning = true;
    this.smartPickProgressText = LocaleManager.fillTemplate(
      b.smartPickRunning,
      ['done', 'total', 'ok'],
      ['0', String(allNodes.length), '0']
    );

    // While a session runs, candidates are checked against its verified blueprint (scope, DNS, MTU, IPv6),
    // the same one the switch below keeps; idle, against the settings the next connect would use.
    const pickGate: SmartRunnableGate | null = this.miniRunnableGate(runningForPick ? this.lastFailoverBlueprint : null);

    try {
      const decision: SmartNodeSelectionDecision = await this.smartNodeCoordinator.runSmartSelection(
        {
          candidates: allNodes,
          currentSelectedId: currentId,
          pinnedCurrentNode: this.failoverSettings.pinned,
          dedicatedBindingProfileIds: dedicatedIds,
          isPhysicalOnline: startOnline,
          probeIfNoFreshRecord: true,
          preferVerifiedOnPick: true,
          gate: pickGate !== null ? pickGate : undefined
        },
        async (pid: string, _runId: number, cancelToken?: LatencyCancelToken): Promise<BatchLatencyProbeOutput> => {
          const current: boolean = pickStillCurrent();
          if (!current || !startOnline || cancelToken?.isCancelled() === true) {
            if (myUiToken === this.activeSmartPickUiToken && !current) {
              this.smartNodeCoordinator.cancel('pick_context_changed');
            }
            return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '已取消检测' };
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
            startOnline,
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
        (pid: string, latencyMs: number, timedOut: boolean, checkedAtMs: number) => {
          if (!pickStillCurrent() || !startOnline) {
            if (myUiToken === this.activeSmartPickUiToken) {
              this.smartNodeCoordinator.cancel('pick_context_changed');
            }
            return;
          }
          store.recordTcpLatencyCheckResult(pid, latencyMs, checkedAtMs, timedOut);
          this.refreshProfilesView();
        },
        (progress: SmartNodeSelectionProgress) => {
          if (!pickStillCurrent()) {
            return;
          }
          if (progress.running) {
            this.smartPickProgressText = LocaleManager.fillTemplate(
              this.getLocalizedBundle().smartPickRunning,
              ['done', 'total', 'ok'],
              [String(progress.completed), String(progress.total), String(progress.reachableCount)]
            );
          }
        }
      );

      if (myUiToken !== this.activeSmartPickUiToken) {
        return;
      }
      const loc: LocalizedStringsBundle = this.getLocalizedBundle();
      if (!pickStillCurrent()) {
        this.profileBannerText = this.profileStore === store && currentId !== store.getSelectedProfileId()
          ? loc.smartPickAbortManual : (this.controller === ctrl && !ctrl.isPhysicalNetworkAvailable()
            ? loc.smartPickAbortOffline : loc.smartPickAbortNetwork);
        this.profileBannerIsError = false;
        return;
      }

      if (decision.blockedReasonCode === 'CANCELLED') {
        return;
      }
      if (this.hasActiveClashRoutingGroup()) {
        const grpName: string = this.getActiveClashRoutingGroupName();
        this.profileBannerText = `已启用 Clash 策略组「${grpName}」，已中止单节点智能优选切换。`;
        this.profileBannerIsError = true;
        return;
      }
      if (decision.blockedByPin || this.failoverSettings.pinned) {
        this.profileBannerText = loc.smartPickBlockedByPin;
        this.profileBannerIsError = true;
        return;
      }
      if (decision.blockedReasonCode === 'OFFLINE') {
        this.profileBannerText = loc.smartPickOffline;
        this.profileBannerIsError = true;
        return;
      }
      if (decision.blockedReasonCode === 'DEBOUNCED') {
        this.profileBannerText = loc.smartPickDebounced;
        this.profileBannerIsError = false;
        return;
      }
      if (decision.blockedReasonCode === 'PLAN_REFUSED') {
        // The routing plan, not a node, is what mini-box refuses: the reason says what to change.
        this.profileBannerText = decision.refusalReason ?? '';
        this.profileBannerIsError = true;
        return;
      }
      if (decision.blockedReasonCode === 'NONE_RUNNABLE') {
        // Say why, not only how many: candidates left out by the exit limit point to the assigned nodes.
        const noneKind: MiniBoxNoRunnableKind = decision.onlyAmong !== undefined || (decision.outsideLimitCount ?? 0) > 0
          ? 'exit_limit' : 'node';
        this.profileBannerText = ProfileConfigManager.describeMiniBoxNoRunnable(decision.ruledOutByMetaCount ?? 0,
          (decision.checkedProfileIds ?? []).length, this.getResolvedLocale(), noneKind);
        this.profileBannerIsError = true;
        return;
      }
      if (!decision.ok || decision.recommendedProfileId.length === 0) {
        this.profileBannerText = LocaleManager.fillTemplate(
          loc.smartPickNoUsable,
          ['timeout', 'failed', 'stale'],
          [
            String(decision.summaryCounts.timeoutCount),
            String(decision.summaryCounts.failedCount),
            String(decision.summaryCounts.staleCount)
          ]
        );
        this.profileBannerIsError = true;
        return;
      }

      const dedSuffix: string = decision.preservedDedicatedBindingCount > 0
        ? ` ${LocaleManager.fillCount(loc.smartPickDedicatedPreservedNote, decision.preservedDedicatedBindingCount)}`
        : '';
      if (decision.alreadyOptimal) {
        this.profileBannerText = `${LocaleManager.fillTemplate(
          loc.smartPickResultAlreadyOptimal,
          ['name', 'ms'],
          [decision.recommendedProfileName, String(decision.recommendedLatencyMs)]
        )}${dedSuffix}`;
        this.profileBannerIsError = false;
        return;
      }

      const isConnectedNow: boolean = this.connState === ConnectionState.CONNECTED ||
        this.connState === ConnectionState.CONNECTING ||
        this.connState === ConnectionState.RETRYING;
      let effectiveDedCount: number = decision.preservedDedicatedBindingCount;
      if (isConnectedNow) {
        if (this.isSwitchingProfile || this.isBusy || this.isStoppingBusy) {
          this.profileBannerText = '当前已有连接或切换操作正在进行，已暂停智能优选切换。';
          this.profileBannerIsError = true;
          return;
        }
        // Smart-pick is an automated recommendation: while connected it MUST preserve the verified
        // active session blueprint (dedicated node X, scope, DNS, MTU) and NEVER apply pending draft Y!
        const verifiedBp: FailoverBlueprintCheckResult = this.verifyFailoverPreservedBlueprint(
          decision.recommendedProfileId
        );
        if (!verifiedBp.ok || verifiedBp.blueprint === null || verifiedBp.extraRes === null) {
          this.profileBannerText = verifiedBp.errorCode === 'ERR_FAILOVER_CLASH_GROUP_ACTIVE'
            ? `当前已启用 Clash 策略组「${this.getActiveClashRoutingGroupName()}」作为主路由，已暂停单节点智能优选切换。`
            : loc.failoverContextUnverifiedPaused;
          this.profileBannerIsError = true;
          return;
        }
        effectiveDedCount = verifiedBp.blueprint.dedicatedProfileIds.length;
        this.switchExecSeq = (this.switchExecSeq ?? 0) + 1;
        const smartExec: ActiveSwitchExecution = {
          opId: this.switchExecSeq,
          kind: 'smart_pick',
          targetProfileId: decision.recommendedProfileId,
          cancelled: false,
          cancelReason: '',
          attemptCtrlGen: 0,
          blueprint: verifiedBp.blueprint,
          extraEntries: verifiedBp.extraRes.entries
        };
        this.activeSwitchExec = smartExec;
        this.isSwitchingProfile = true;
        let swOutcome: ProfileSwitchOutcome;
        try {
          swOutcome = await this.switchProfileWithRollback(decision.recommendedProfileId);
        } finally {
          if (this.activeSwitchExec === smartExec) {
            this.activeSwitchExec = null;
            this.isSwitchingProfile = false;
          }
        }
        this.refreshProfilesView();
        this.syncRuntimeAndRefreshUi();
        if (myUiToken !== this.activeSmartPickUiToken || swOutcome.cancelled === true || smartExec.cancelled) {
          if (swOutcome.rollbackSelectFailed === true && swOutcome.errorMessage.length > 0) {
            this.profileBannerText = swOutcome.errorMessage;
            this.profileBannerIsError = true;
          } else if (
            smartExec.cancelReason === 'pinned_current_node' &&
            this.controller !== null &&
            this.controller.getStateSnapshot().state === ConnectionState.DISCONNECTED
          ) {
            // Pinned while the old session was already stopped: say so, with the one action that helps.
            this.profileBannerText = loc.smartPickPinnedStopped;
            this.profileBannerIsError = true;
          }
          return;
        }
        if (!swOutcome.ok || !swOutcome.switched) {
          if (swOutcome.errorMessage.length > 0) {
            this.profileBannerText = swOutcome.errorMessage;
            this.profileBannerIsError = true;
          }
          return;
        }
        this.appliedSplitSnapshot = verifiedBp.blueprint.appliedSplitSnapshot;
        this.appliedSplitResolution = verifiedBp.blueprint.splitResolution;
        this.activePrimaryProfileId = decision.recommendedProfileId;
      } else {
        if (myUiToken !== this.activeSmartPickUiToken || this.failoverSettings.pinned || this.hasActiveClashRoutingGroup()) {
          return;
        }
        // mini-box: the selection already checked this node after its last await (pickGate).
        const selOk: boolean = store.selectProfile(decision.recommendedProfileId);
        if (!selOk) {
          this.profileBannerText = loc.smartPickSaveFailed;
          this.profileBannerIsError = true;
          return;
        }
        this.refreshProfilesView();
        this.refreshNodeFailoverLists();
        this.updateQuickSurfaceStatusText(true);
      }

      if (myUiToken !== this.activeSmartPickUiToken || this.failoverSettings.pinned) {
        return;
      }
      const effectiveDedSuffix: string = effectiveDedCount > 0
        ? ` ${LocaleManager.fillCount(loc.smartPickDedicatedPreservedNote, effectiveDedCount)}`
        : '';
      const baseMsg: string = decision.endToEndVerified
        ? LocaleManager.fillTemplate(
          loc.smartPickResultVerified,
          ['name', 'ms'],
          [decision.recommendedProfileName, String(decision.recommendedLatencyMs)]
        )
        : LocaleManager.fillTemplate(
          loc.smartPickResultTcpOnly,
          ['name', 'ms'],
          [decision.recommendedProfileName, String(decision.recommendedLatencyMs)]
        );
      this.profileBannerText = `${baseMsg}${effectiveDedSuffix}`;
      this.profileBannerIsError = false;
    } finally {
      if (myUiToken === this.activeSmartPickUiToken) {
        this.smartPickRunning = false;
        this.smartPickProgressText = '';
      }
    }
  }

  private cancelActiveFailoverSwitch(reason: string): void {
    if (this.activeSwitchExec !== null && this.activeSwitchExec.kind === 'failover') {
      this.activeSwitchExec.cancelled = true;
      this.activeSwitchExec.cancelReason = reason;
    }
    this.nodeFailoverPolicy.cancelPendingSwitch();
  }

  private cancelAnyInFlightSwitch(reason: string): void {
    if (this.activeSwitchExec !== null) {
      this.activeSwitchExec.cancelled = true;
      this.activeSwitchExec.cancelReason = reason;
    }
    this.cancelActiveSmartNodeSelection(reason);
    this.nodeFailoverPolicy.cancelPendingSwitch();
  }

  private isFailoverSwitchCancelled(opId: number): boolean {
    if (this.activeSwitchExec === null || this.activeSwitchExec.opId !== opId) {
      return true;
    }
    return this.activeSwitchExec.cancelled;
  }

  private captureFailoverBlueprintIfVerified(): void {
    if (this.controller === null || this.appliedSplitResolution === null) {
      return;
    }
    const receipt = this.controller.getActiveScopeReceipt(this.appliedSplitResolution);
    if (!receipt.active || receipt.appliedScopeFingerprint.trim().length === 0 ||
      receipt.appliedScopeFingerprint !== this.appliedSplitResolution.candidateScopeFingerprint) {
      this.lastFailoverBlueprint = null;
      return;
    }
    const planGeneration: number | undefined = typeof this.controller.getActiveSessionPlanGeneration === 'function'
      ? this.controller.getActiveSessionPlanGeneration()
      : undefined;
    if (planGeneration === 0) {
      this.lastFailoverBlueprint = null;
      return;
    }
    const activeDns: DnsPolicyConfig | null = typeof this.controller.getActiveSessionDnsPolicy === 'function'
      ? this.controller.getActiveSessionDnsPolicy()
      : ProfileConfigManager.createDefaultDnsPolicy();
    if (activeDns === null) {
      return;
    }
    const activeMtu: number = typeof this.controller.getActiveSessionMtu === 'function'
      ? this.controller.getActiveSessionMtu()
      : this.settingsSnap.mtu;
    const activeAcceptIpv6: boolean = typeof this.controller.getActiveSessionAcceptIpv6 === 'function'
      ? this.controller.getActiveSessionAcceptIpv6()
      : false;
    const dedIds: Array<string> = [];
    const bindings: Array<AppServiceNodeBinding> = this.appliedSplitResolution.serviceNodeBindings !== undefined
      ? this.appliedSplitResolution.serviceNodeBindings
      : [];
    for (let i = 0; i < bindings.length; i++) {
      const pid: string = bindings[i].profileId.trim();
      if (pid.length > 0 && dedIds.indexOf(pid) < 0) {
        dedIds.push(pid);
      }
    }
    const rpVer: string = this.activeRulePackContext !== null
      ? this.activeRulePackContext.packVersion
      : (this.rulePackManager !== null ? this.rulePackManager.getStatus().activeVersion : '');
    const sgVer: string = this.activeServiceGroupsDoc !== null
      ? this.activeServiceGroupsDoc.packVersion
      : this.serviceGroupsDoc.packVersion;
    this.lastFailoverBlueprint = {
      receiptVerified: true,
      planGeneration: planGeneration,
      appliedScopeFingerprint: receipt.appliedScopeFingerprint,
      splitResolution: this.appliedSplitResolution,
      appliedSplitSnapshot: this.appliedSplitSnapshot,
      dnsPolicy: activeDns,
      mtu: activeMtu > 0 ? activeMtu : this.settingsSnap.mtu,
      acceptIpv6: activeAcceptIpv6,
      rulePackVersion: rpVer,
      serviceGroupsVersion: sgVer,
      dedicatedProfileIds: dedIds,
      // Editing the saved group takes effect on reconnect. Freeze the running plan independently.
      clashGroupActive: typeof this.controller.isActiveSessionClashGroup === 'function'
        ? this.controller.isActiveSessionClashGroup()
        : (this.activeRunningClashGroupName ?? '').length > 0
    };
  }

  private verifyFailoverPreservedBlueprint(targetProfileId: string): FailoverBlueprintCheckResult {
    if (this.hasActiveClashRoutingGroup() ||
      (this.controller !== null && typeof this.controller.isActiveSessionClashGroup === 'function' &&
        this.controller.isActiveSessionClashGroup())) {
      return { ok: false, errorCode: 'ERR_FAILOVER_CLASH_GROUP_ACTIVE', blueprint: null, extraRes: null };
    }
    const bp: FailoverSessionBlueprint | null = this.lastFailoverBlueprint;
    if (bp !== null && bp.clashGroupActive === true) {
      return { ok: false, errorCode: 'ERR_FAILOVER_CLASH_GROUP_ACTIVE', blueprint: null, extraRes: null };
    }
    if (bp === null || !bp.receiptVerified || bp.appliedScopeFingerprint.trim().length === 0 || this.controller === null) {
      return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
    }
    if (typeof this.controller.getActiveSessionPlanGeneration === 'function' &&
      (bp.planGeneration === undefined || bp.planGeneration <= 0 ||
        bp.planGeneration !== this.controller.getActiveSessionPlanGeneration())) {
      return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
    }
    const splitRes: EffectiveSplitResolution = bp.splitResolution;
    if (!splitRes.valid || splitRes.requiresScopeConfirmation) {
      return { ok: false, errorCode: 'ERR_FAILOVER_SCOPE_UNCONFIRMED', blueprint: null, extraRes: null };
    }
    if (splitRes.candidateScopeFingerprint !== bp.appliedScopeFingerprint) {
      return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
    }
    const liveState: ConnectionState = this.controller.getStateSnapshot().state;
    if (liveState === ConnectionState.CONNECTED) {
      const receipt = this.controller.getActiveScopeReceipt(splitRes);
      if (
        !receipt.active ||
        receipt.appliedScopeFingerprint !== bp.appliedScopeFingerprint ||
        receipt.appliedSplitMode !== splitRes.mode ||
        receipt.appliedRoutingPolicy !== splitRes.routingPolicy
      ) {
        return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
      }
      if (typeof this.controller.getActiveSessionDnsPolicy === 'function') {
        const liveDns: DnsPolicyConfig | null = this.controller.getActiveSessionDnsPolicy();
        if (
          liveDns === null ||
          liveDns.remoteDnsServer !== bp.dnsPolicy.remoteDnsServer ||
          liveDns.bootstrapServerIp !== bp.dnsPolicy.bootstrapServerIp ||
          liveDns.remoteDnsType !== bp.dnsPolicy.remoteDnsType
        ) {
          return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
        }
      }
      if (typeof this.controller.getActiveSessionMtu === 'function') {
        const liveMtu: number = this.controller.getActiveSessionMtu();
        if (liveMtu > 0 && liveMtu !== bp.mtu) {
          return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
        }
      }
    }
    // Verify rule pack & service groups versions have not drifted from the running session's version.
    if (this.rulePackManager !== null && bp.rulePackVersion.length > 0) {
      const curRpVer: string = this.rulePackManager.getStatus().activeVersion;
      if (curRpVer.length > 0 && curRpVer !== bp.rulePackVersion) {
        return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
      }
    }
    if (bp.serviceGroupsVersion.length > 0 && this.serviceGroupsDoc.packVersion !== bp.serviceGroupsVersion) {
      return { ok: false, errorCode: 'ERR_FAILOVER_CONTEXT_UNVERIFIED', blueprint: null, extraRes: null };
    }
    const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(splitRes, targetProfileId);
    if (!extraRes.ok) {
      return { ok: false, errorCode: 'ERR_FAILOVER_DEDICATED_CONFLICT', blueprint: null, extraRes: null };
    }
    // Verify resolved dedicated profile IDs match the running blueprint (minus targetProfileId when identical).
    for (let i = 0; i < bp.dedicatedProfileIds.length; i++) {
      const expectedId: string = bp.dedicatedProfileIds[i];
      if (expectedId === targetProfileId) {
        continue;
      }
      let found: boolean = false;
      for (let j = 0; j < extraRes.entries.length; j++) {
        if (extraRes.entries[j].profileId === expectedId) {
          found = true;
          break;
        }
      }
      if (!found) {
        return { ok: false, errorCode: 'ERR_FAILOVER_DEDICATED_CONFLICT', blueprint: null, extraRes: null };
      }
    }
    return { ok: true, errorCode: '', blueprint: bp, extraRes: extraRes };
  }

  private async cleanupUnfinishedSwitchAttempt(
    ctrl: ConnectionController,
    attemptCtrlGen: number,
    reason: string,
    isRollbackPreClean: boolean = false
  ): Promise<ConnectionState> {
    if (attemptCtrlGen <= 0) {
      return ctrl.getStateSnapshot().state;
    }
    if (typeof ctrl.stopSessionIfGenerationMatches === 'function') {
      const stopped = await ctrl.stopSessionIfGenerationMatches(attemptCtrlGen, reason, isRollbackPreClean);
      return stopped.state;
    }
    const curSnap = ctrl.getStateSnapshot();
    if (curSnap.generation !== attemptCtrlGen || curSnap.state === ConnectionState.DISCONNECTED) {
      return curSnap.state;
    }
    const snap = isRollbackPreClean && typeof ctrl.stopForControlledSwitch === 'function'
      ? await ctrl.stopForControlledSwitch(reason)
      : await ctrl.stopSession();
    return snap.state;
  }

  private async handleSelectProfile(profileId: string): Promise<void> {
    if (
      this.profileStore === null ||
      this.splitStore === null ||
      this.controller === null ||
      this.probeService === null
    ) {
      return;
    }
    if (this.hasActiveClashRoutingGroup()) {
      const grpName: string = this.getActiveClashRoutingGroupName();
      this.profileBannerText = `当前已启用 Clash 策略组「${grpName}」作为主路由，已暂停单节点切换；请先在策略组卡片点击「改回单节点模式」后再选择单个节点。`;
      this.profileBannerIsError = true;
      return;
    }
    // User manual selection ALWAYS wins over an in-flight automatic failover, smart pick, or prior switch to another node.
    this.cancelActiveSmartNodeSelection('manual_select');
    let preemptedActiveSwitch: boolean = false;
    if (this.activeSwitchExec !== null) {
      if (this.activeSwitchExec.kind === 'failover') {
        this.cancelActiveFailoverSwitch('manual_select');
        this.nodeFailoverPolicy.onManualSelect(profileId, Date.now());
        preemptedActiveSwitch = !this.controller.isManuallyStoppedOrRevoked();
      } else if (this.activeSwitchExec.targetProfileId !== profileId) {
        this.cancelAnyInFlightSwitch('manual_select');
        this.nodeFailoverPolicy.onManualSelect(profileId, Date.now());
        preemptedActiveSwitch = !this.controller.isManuallyStoppedOrRevoked();
      } else if (this.isSwitchingProfile) {
        return;
      }
    } else if (this.isSwitchingProfile) {
      return;
    }
    const store: ProfileStore = this.profileStore;

    this.switchExecSeq = (this.switchExecSeq ?? 0) + 1;
    const myOpId: number = this.switchExecSeq;
    const manualExec: ActiveSwitchExecution = {
      opId: myOpId,
      kind: 'manual',
      targetProfileId: profileId,
      cancelled: false,
      cancelReason: '',
      attemptCtrlGen: 0,
      preemptedActiveSwitch: preemptedActiveSwitch,
      blueprint: null,
      extraEntries: []
    };
    this.activeSwitchExec = manualExec;
    this.isSwitchingProfile = true;
    this.profileBannerText = '';
    try {
      const outcome: ProfileSwitchOutcome = await this.switchProfileWithRollback(profileId);

      this.refreshProfilesView();
      this.syncRuntimeAndRefreshUi();

      if (outcome.cancelled === true) {
        return;
      }
      if (outcome.ok && outcome.switched) {
        // The user's own pick: automatic failover starts counting afresh and does not switch it away.
        this.nodeFailoverPolicy.onManualSelect(profileId, Date.now());
        this.refreshNodeFailoverLists();
        this.refreshNodeFailoverView(Date.now());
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
      if (this.activeSwitchExec === manualExec) {
        this.activeSwitchExec = null;
        this.isSwitchingProfile = false;
      }
    }
  }

  // Shared by a manual choice and automatic failover: pre-validates the target, stops and verifies
  // the old session, connects, and rolls back to the previous node when the target does not come up.
  private async switchProfileWithRollback(profileId: string): Promise<ProfileSwitchOutcome> {
    if (this.profileStore === null || this.splitStore === null || this.controller === null || this.probeService === null) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: '',
        finalState: this.connState,
        errorCode: 'ERR_NOT_READY',
        errorMessage: ''
      };
    }
    const store: ProfileStore = this.profileStore;
    const splitStore: SplitTunnelStore = this.splitStore;
    const ctrl: ConnectionController = this.controller;
    const selfBundle: string = this.probeService.getSelfBundleName();
    const boundExec: ActiveSwitchExecution | null = this.activeSwitchExec;
    const preserveActiveBlueprint: boolean = boundExec !== null &&
      (boundExec.kind === 'failover' || boundExec.kind === 'smart_pick') &&
      boundExec.blueprint !== null;
    const checkCancelled = (): boolean => {
      if (boundExec === null) {
        return false;
      }
      if (boundExec.cancelled) {
        return true;
      }
      if (this.activeSwitchExec !== boundExec) {
        return true;
      }
      if (boundExec.kind === 'failover' || boundExec.kind === 'smart_pick') {
        if (this.failoverSettings.pinned) {
          boundExec.cancelled = true;
          boundExec.cancelReason = boundExec.kind === 'smart_pick' ? 'pinned_current_node' : 'failover_pinned';
          return true;
        }
        if (this.hasActiveClashRoutingGroup()) {
          boundExec.cancelled = true;
          boundExec.cancelReason = 'clash_group_active';
          return true;
        }
      }
      return false;
    };
    const getCancelReason = (): string => (boundExec !== null ? boundExec.cancelReason : '');
    let attemptCtrlGen: number = 0;

    ctrl.bumpConfigRevision();
    return await ProfileSwitchCoordinator.switchProfile(profileId, {
        getCurrentState: (): ConnectionState => ctrl.getStateSnapshot().state,
        getSelectedProfileId: (): string => store.getSelectedProfileId(),
        validateCandidateProfile: (id: string): ProfileValidationCheck => {
          const r: ResolvedProfileResult = store.resolveProfileForConnect(id);
          if (this.settingsSnap?.useMiniBox === true ||
            (preserveActiveBlueprint && this.settingsSnap?.automaticCore && ctrl.hasPinnedMiniBox())) {
            const bp: FailoverSessionBlueprint | null = preserveActiveBlueprint && boundExec !== null
              ? boundExec.blueprint : null;
            const reason: string = this.miniCandidateError(r, bp !== null
              ? bp.splitResolution : splitStore.resolveEffectiveSplitConfig(selfBundle), bp);
            return { ok: reason.length === 0, errorMessage: reason };
          }
          return { ok: r.ok && r.profile !== null, errorMessage: r.errorMessage };
        },
        selectProfile: (id: string): boolean => store.selectProfile(id),
        disconnectCurrent: async (): Promise<ConnectionState> => {
          const snap = typeof ctrl.stopForControlledSwitch === 'function'
            ? await ctrl.stopForControlledSwitch('controlled_profile_switch')
            : await ctrl.stopSession();
          return snap.state;
        },
        awaitDisconnectSettlement: async (timeoutMs: number): Promise<ConnectionState> => {
          const settled = await ctrl.awaitSessionSettlement(timeoutMs);
          return settled.state;
        },
        connectProfile: async (id: string): Promise<ProfileConnectAttemptResult> => {
          if (checkCancelled()) {
            return { state: ctrl.getStateSnapshot().state, errorCode: 'ERR_SWITCH_CANCELLED', errorMessage: '' };
          }
          const r: ResolvedProfileResult = store.resolveProfileForConnect(id);
          if (!r.ok || r.profile === null) {
            return { state: ConnectionState.FAILED, errorCode: r.errorCode, errorMessage: r.errorMessage };
          }
          // During automatic failover or smart-pick, strictly preserve the running session's verified blueprint
          // (active scope, dedicated node X, domain exceptions, DNS, MTU) without applying pending draft Y!
          const preservedBp: FailoverSessionBlueprint | null = preserveActiveBlueprint && boundExec !== null
            ? boundExec.blueprint
            : null;
          const splitRes: EffectiveSplitResolution = preservedBp !== null
            ? preservedBp.splitResolution
            : splitStore.resolveEffectiveSplitConfig(selfBundle);
          const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(
            splitRes,
            r.profile.profileId,
            false
          );
          if (!extraRes.ok) {
            return {
              state: ConnectionState.FAILED,
              errorCode: extraRes.errorCode,
              errorMessage: extraRes.errorMessage
            };
          }
          const dnsPolicy: DnsPolicyConfig = preservedBp !== null
            ? preservedBp.dnsPolicy
            : ProfileConfigManager.createDefaultDnsPolicy();
          const sessionMtu: number = preservedBp !== null ? preservedBp.mtu : this.settingsSnap.mtu;
          const sessionAcceptIpv6: boolean = preservedBp !== null
            ? preservedBp.acceptIpv6 === true
            : this.settingsSnap.ipv6DualStackEnabled === true;
          const snap = await ctrl.startFormalClientSession(
            r.profile,
            splitRes,
            dnsPolicy,
            sessionMtu,
            this.settingsSnap.lowPowerModeEnabled,
            this.settingsSnap.autoReconnectOnNetworkSwitch,
            this.settingsSnap.allowBackgroundRun,
            extraRes.entries,
            sessionAcceptIpv6,
            null,
            preservedBp !== null
          );
          attemptCtrlGen = snap.generation;
          if (boundExec !== null) {
            boundExec.attemptCtrlGen = snap.generation;
          }
          return { state: snap.state, errorCode: snap.errorCode, errorMessage: snap.errorMessage };
        },
        awaitConnectSettlement: async (_id: string, timeoutMs: number): Promise<ProfileConnectAttemptResult> => {
          const settled = await ctrl.awaitSessionSettlement(timeoutMs);
          return { state: settled.state, errorCode: settled.errorCode, errorMessage: settled.errorMessage };
        },
        cleanupAttempt: async (): Promise<ConnectionState> => {
          const isRollbackPreClean: boolean = !checkCancelled();
          // Always pass isControlledSwitchCleanup=true: attempt-scoped cleanup must stop ONLY this
          // attempt's generation and must NEVER poison manuallyStoppedOrRevoked to cancel a newer
          // manual selection C (real user Disconnect already marked manuallyStoppedOrRevoked in stopSession).
          return await this.cleanupUnfinishedSwitchAttempt(
            ctrl,
            attemptCtrlGen,
            isRollbackPreClean ? 'switch_rollback_preclean' : 'switch_attempt_cleanup',
            true
          );
        },
        preemptedActiveSwitch: boundExec !== null && boundExec.preemptedActiveSwitch === true,
        isCancelled: checkCancelled,
        getCancelReason: getCancelReason,
        settlementTimeoutMs: 15000
      });
  }

  // A backup mini-box cannot run (its saved protocol or transport) is never tried on a mini-box session:
  // the attempt would spend a switch and its cooldown on a certain refusal. The full check still runs in
  // the switch itself (validateCandidateProfile / startFailoverTargetFromIdle) before anything is stopped.
  private isFailoverCandidateAvailable(profileId: string): boolean {
    if (this.profileStore === null) {
      return false;
    }
    const needsMini: boolean = this.settingsSnap?.useMiniBox === true ||
      (this.settingsSnap?.automaticCore === true && this.controller?.hasPinnedMiniBox() === true);
    if (needsMini &&
      typeof this.isFailoverBackupWithinExitLimit === 'function' && !this.isFailoverBackupWithinExitLimit(profileId)) {
      return false;
    }
    const meta: StoredProfileMeta | null = this.profileStore.getProfileMeta(profileId);
    return meta !== null && (!needsMini || ProfileConfigManager.miniBoxMetaCompatible(meta));
  }

  // A mini-box backup that must exceed the exit limit under the running session's own service assignments (its
  // verified blueprint, the one the switch keeps) would be refused by the switch's full check: it is never tried,
  // so it spends no switch, no cooldown and never touches the running tunnel. Without a verified blueprint nothing
  // is known and no backup is left out. Reads no node and opens nothing; asked only when a switch is due.
  private isFailoverBackupWithinExitLimit(profileId: string): boolean {
    const running: FailoverSessionBlueprint | null = this.lastFailoverBlueprint;
    if (running === null) {
      return true;
    }
    return ProfileConfigManager.miniBoxScopeAdmits(this.miniPickScope(running), profileId);
  }

  private profileNameOf(profileId: string): string {
    if (this.profileStore === null || profileId.length === 0) {
      return '';
    }
    const meta: StoredProfileMeta | null = this.profileStore.getProfileMeta(profileId);
    return meta !== null ? meta.name : '';
  }

  // Backup list for the settings card. Deleted nodes and non-distinct-only states are reconciled here
  // so switch state, UI text, and disk storage always agree.
  private refreshNodeFailoverLists(): void {
    if (this.nodeFailoverStore === null) {
      return;
    }
    const currentPrimaryId: string = this.profileStore !== null ? this.profileStore.getSelectedProfileId() : '';
    const allIds: Array<string> = this.allSavedNodes.map((m: StoredProfileMeta): string => m.profileId);
    if (this.nodeQualityStore !== null) {
      this.nodeQualityStore.pruneMissing(allIds);
    }
    if (this.savedClashStore !== null) {
      this.savedClashStore.pruneMissing(allIds);
    }
    // While a failover is under way the list still belongs to the node it leaves.
    const leaving: string = this.activeSwitchExec?.fromProfileId ?? '';
    const reconciled: NodeFailoverSaveResult = this.nodeFailoverStore.reconcileWithAvailableProfiles(
      allIds,
      leaving.length > 0 ? leaving : currentPrimaryId
    );
    this.failoverSettings = reconciled.settings;
    this.nodeFailoverPolicy.updateSettings(reconciled.settings);
    const elig: NodeFailoverSwitchEligibility = NodeFailoverPolicy.evaluateSwitchEligibility(
      reconciled.settings,
      currentPrimaryId,
      allIds
    );
    this.failoverCanEnable = elig.canEnable;
    this.failoverDisabledReasonCode = elig.reasonCode;
    if (!reconciled.ok && reconciled.errorCode === 'ERR_FAILOVER_PERSIST') {
      const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
      this.failoverSwitchSyncRev += 1;
      this.failoverFeedbackText = bundle.failoverSaveFailed;
      this.failoverFeedbackIsError = true;
      this.settingsFeedbackText = bundle.failoverSaveFailed;
      this.settingsFeedbackIsError = true;
    } else if (reconciled.autoDisabled === true) {
      const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
      this.failoverSwitchSyncRev += 1;
      this.failoverFeedbackText = bundle.failoverAutoDisabledNoBackup;
      this.failoverFeedbackIsError = true;
    }
    const ids: Array<string> = reconciled.settings.candidateProfileIds;
    const chosen: Array<StoredProfileMeta> = [];
    for (let i = 0; i < ids.length; i++) {
      for (let j = 0; j < this.allSavedNodes.length; j++) {
        if (this.allSavedNodes[j].profileId === ids[i]) {
          chosen.push(this.allSavedNodes[j]);
          break;
        }
      }
    }
    this.failoverCandidateNodes = chosen;
    // Never offer the current primary node as a backup candidate for itself; expose ALL addable
    // candidates (SettingsTabView provides search & pagination so node #31+ are selectable).
    this.failoverAddableNodes = this.allSavedNodes
      .filter((m: StoredProfileMeta): boolean => ids.indexOf(m.profileId) < 0 && m.profileId !== currentPrimaryId);
    const ctrl: ConnectionController | null = this.controller ?? null;
    if (ctrl !== null && typeof ctrl.setAllowedNodes === 'function') {
      ctrl.setAllowedNodes(reconciled.settings.enabled && !reconciled.settings.pinned ? [currentPrimaryId].concat(ids) : []);
    }
    this.refreshClashGroupRows();
  }

  // The backups a connection through this node carries: its core changes to them by itself, also while this page is frozen.
  // None when the user keeps the node, or a Clash group owns the route.
  private backupsForConnection(primaryId: string): Array<ExtraOutboundProfileEntry> {
    const settings: NodeFailoverSettings = this.failoverSettings;
    if (this.profileStore === null || !settings.enabled || settings.pinned || this.hasActiveClashRoutingGroup()) {
      return [];
    }
    const exec: ActiveSwitchExecution | null = this.activeSwitchExec;
    const left: string = exec !== null && exec.targetProfileId === primaryId ? (exec.fromProfileId ?? '') : '';
    return this.profileStore.resolveBackupProfiles(
      NodeFailoverPolicy.exchanged(settings.candidateProfileIds, left, primaryId), primaryId);
  }

  // The core of the running connection has gone on with a backup by itself, perhaps hours ago. The saved selection follows,
  // so that the next connection begins where this one is, and the node that was left becomes a backup in its place. Each
  // change is followed once: what the user chooses after it stands.
  private followNodeInUse(report: NodeFailoverReport, now: number): void {
    const change: string = `${report.nodes[0]}|${report.node}|${report.atMs ?? 0}`;
    if (this.profileStore === null || this.nodeFailoverStore === null || change === this.followedNodeChange) {
      return;
    }
    const store: ProfileStore = this.profileStore;
    const saved: Array<StoredProfileMeta> = store.listProfiles('', 'recent', false);
    const profileOf = (node: string): string => {
      const found: StoredProfileMeta | undefined = saved.find((m: StoredProfileMeta): boolean =>
        SmartRoutingRules.buildOutboundTagForProfile(m.profileId) === node);
      return found !== undefined ? found.profileId : '';
    };
    const inUse: string = profileOf(report.node);
    this.followedNodeChange = change;
    if (inUse.length === 0) {
      return;
    }
    const from: string = report.from !== undefined ? profileOf(report.from) : '';
    const atMs: number = report.atMs ?? 0;
    if (atMs > 0) {
      this.nodeFailoverPolicy.recordCoreSwitch(
        from, inUse, report.reason === 'answer' ? 'SWITCH_NO_ANSWER' : 'SWITCH_NO_CONNECTION', atMs, now);
    }
    const left: string = store.getSelectedProfileId();
    const changed: boolean = atMs > 0 || report.node !== report.nodes[0];
    if (!changed || left === inUse || report.nodes.indexOf(SmartRoutingRules.buildOutboundTagForProfile(left)) < 0) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const kept: boolean = store.selectProfile(inUse) && this.nodeFailoverStore.exchangeCandidate(left, inUse).ok;
    if (this.activePrimaryProfileId.length > 0) {
      this.activePrimaryProfileId = inUse;
    }
    this.refreshProfilesView();
    const moved: string = LocaleManager.fillTemplate(
      bundle.failoverMoved,
      ['time', 'from', 'to'],
      [atMs > 0 ? NodeFailoverPolicy.formatClock(atMs, now) : '', this.profileNameOf(from.length > 0 ? from : left), this.profileNameOf(inUse)]
    ).trim();
    this.setHomeFeedback(kept ? moved : `${moved} ${bundle.failoverSaveFailed}`, false);
  }

  // ---- Clash proxy groups: saved per source, shown with their real state, used only on a tap. ----

  private refreshClashGroupRows(): void {
    if (this.savedClashStore === null || this.profileStore === null) {
      this.clashGroupRows = [];
      return;
    }
    const store: ProfileStore = this.profileStore;
    this.clashGroupRows = ClashGroupRuntime.buildViewRows(
      this.savedClashStore.getSources(),
      (sourceId: string): string => {
        const sub: StoredSubscriptionMeta | null = store.getSubscriptionMeta(sourceId);
        return sub !== null ? sub.name : sourceId;
      },
      (profileId: string): string => this.profileNameOf(profileId),
      store.getSelectedProfileId(),
      this.failoverSettings.enabled,
      this.failoverSettings.candidateProfileIds,
      this.getLocalizedBundle()
    );
  }

  /**
   * Saves a file's proxy groups for the source its nodes were saved under. Group members are matched to
   * saved nodes by the same name cleaning the import uses, then by the node's content hash.
   */
  private saveClashGroupsFromCandidates(
    model: ClashGroupModelResult | undefined,
    candidates: Array<ParsedProfileCandidate>,
    sourceIdHint: string
  ): void {
    if (model === undefined || this.savedClashStore === null || model.groups.length === 0) {
      return;
    }
    const hashByName: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < candidates.length; i++) {
      if (!hashByName.has(candidates[i].displayName)) {
        hashByName.set(candidates[i].displayName, candidates[i].dedupHash);
      }
    }
    // Import and refresh return the source they committed. Never infer a different
    // subscription from duplicate nodes shared across providers.
    const sourceId: string = sourceIdHint;
    if (sourceId.length === 0) {
      return;
    }
    const idByHash: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < this.allSavedNodes.length; i++) {
      const m: StoredProfileMeta = this.allSavedNodes[i];
      if (m.sourceId === sourceId && !idByHash.has(m.dedupHash)) {
        idByHash.set(m.dedupHash, m.profileId);
      }
    }
    const res: ClashGroupSaveResult = this.savedClashStore.saveForSource(
      sourceId,
      model,
      (rawName: string): string => {
        const hash: string | undefined = hashByName.get(ProfileImportParser.sanitizeDisplayName(rawName, ''));
        return hash !== undefined ? (idByHash.get(hash) ?? '') : '';
      },
      Date.now()
    );
    if (!res.ok) {
      // Nodes are saved; only the groups could not be written. Keep the import message and add this.
      const failed: string = this.getLocalizedBundle().clashGroupSaveFailed;
      this.profileBannerText = this.profileBannerText.length > 0 ? `${this.profileBannerText} ${failed}` : failed;
      this.profileBannerIsError = true;
    }
    this.refreshClashGroupRows();
  }

  private findClashGroup(sourceId: string, groupName: string): ClashSavedGroup | null {
    if (this.savedClashStore === null) {
      return null;
    }
    const src: ClashSavedSource | null = this.savedClashStore.getSource(sourceId);
    if (src === null) {
      return null;
    }
    for (let i = 0; i < src.groups.length; i++) {
      if (src.groups[i].name === groupName) {
        return src.groups[i];
      }
    }
    return null;
  }

  // "Choose in group": the same switch as a manual pick (rollback when connected); the group remembers it.
  private async handleClashGroupPick(sourceId: string, groupName: string, profileId: string): Promise<void> {
    if (this.hasActiveClashRoutingGroup()) {
      this.profileBannerText = this.getLocalizedBundle().smartPickScopeBlocked;
      this.profileBannerIsError = true;
      return;
    }
    if (this.savedClashStore === null || this.profileStore === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const group: ClashSavedGroup | null = this.findClashGroup(sourceId, groupName);
    if (group === null || group.leafProfileIds.indexOf(profileId) < 0) {
      this.profileBannerText = bundle.clashGroupNotMember;
      this.profileBannerIsError = true;
      return;
    }
    await this.handleSelectProfile(profileId);
    if (this.profileStore.getSelectedProfileId() === profileId) {
      const res: ClashGroupSaveResult = this.savedClashStore.setSelected(sourceId, groupName, profileId);
      if (!res.ok) {
        this.profileBannerText = bundle.clashGroupSaveFailed;
        this.profileBannerIsError = true;
      }
    }
    this.refreshClashGroupRows();
  }

  // url-test: the on-demand pick inside the group's nodes (item 8), never a background test.
  private handleClashGroupSmartPick(sourceId: string, groupName: string): void {
    const group: ClashSavedGroup | null = this.findClashGroup(sourceId, groupName);
    if (group === null || group.leafProfileIds.length === 0) {
      this.profileBannerText = this.getLocalizedBundle().clashGroupNoNodes;
      this.profileBannerIsError = true;
      return;
    }
    void this.handleStartSmartPick(group.leafProfileIds, groupName);
  }

  // fallback: the group's nodes, in order, become the failover backup list (item 7). The on/off switch
  // stays as the user set it.
  private handleClashGroupUseAsFailover(sourceId: string, groupName: string): void {
    if (this.hasActiveClashRoutingGroup()) {
      this.profileBannerText = this.getLocalizedBundle().smartPickScopeBlocked;
      this.profileBannerIsError = true;
      return;
    }
    if (this.nodeFailoverStore === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const group: ClashSavedGroup | null = this.findClashGroup(sourceId, groupName);
    const ids: Array<string> = group !== null ? ClashGroupRuntime.failoverCandidatesFor(group) : [];
    if (ids.length === 0) {
      this.profileBannerText = bundle.clashGroupNoNodes;
      this.profileBannerIsError = true;
      return;
    }
    const res: NodeFailoverSaveResult = this.nodeFailoverStore.replaceCandidates(ids);
    this.applyNodeFailoverSave(res);
    this.profileBannerText = res.ok
      ? LocaleManager.fillTemplate(bundle.clashFailoverReplaced, ['name', 'n'], [groupName, String(res.settings.candidateProfileIds.length)])
      : bundle.failoverSaveFailed;
    this.profileBannerIsError = !res.ok;
    this.refreshClashGroupRows();
  }

  // load-balance has no equivalent: the user treats it as a manual choice or skips it.
  private handleClashGroupDecide(sourceId: string, groupName: string, decision: string): void {
    if (this.savedClashStore === null) {
      return;
    }
    const d: ClashGroupDecision = decision === 'as_select' ? 'as_select' : (decision === 'skip' ? 'skip' : '');
    const res: ClashGroupSaveResult = this.savedClashStore.setDecision(sourceId, groupName, d);
    if (!res.ok) {
      this.profileBannerText = this.getLocalizedBundle().clashGroupSaveFailed;
      this.profileBannerIsError = true;
    }
    this.refreshClashGroupRows();
  }

  private refreshNodeFailoverView(nowMs: number): void {
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const status: NodeFailoverStatus = this.nodeFailoverPolicy.getStatus(nowMs);
    this.failoverStatusText = NodeFailoverPolicy.describeStatus(status, bundle, nowMs);
    this.failoverLastSwitchText = NodeFailoverPolicy.describeLastSwitch(
      status.lastSwitch,
      (id: string): string => this.profileNameOf(id),
      bundle,
      nowMs
    );
    const current: string = this.profileStore !== null ? this.profileNameOf(this.profileStore.getSelectedProfileId()) : '';
    this.failoverCurrentNodeText = LocaleManager.fillTemplate(
      bundle.failoverCurrentNode,
      ['name'],
      [current.length > 0 ? current : '—']
    );
  }

  private applyNodeFailoverSave(res: NodeFailoverSaveResult, kind: 'switch' | 'pin' | 'list' = 'list'): void {
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    this.failoverSettings = res.settings;
    if (!res.settings.enabled || res.settings.pinned) {
      this.cancelActiveFailoverSwitch(!res.settings.enabled ? 'failover_disabled' : 'failover_pinned');
      if (res.settings.pinned) {
        this.cancelActiveSmartNodeSelection('pinned_current_node');
      }
    } else if (
      this.activeSwitchExec !== null &&
      this.activeSwitchExec.kind === 'failover' &&
      this.activeSwitchExec.targetProfileId.length > 0 &&
      res.settings.candidateProfileIds.indexOf(this.activeSwitchExec.targetProfileId) < 0
    ) {
      // Removing the candidate currently being tried while another backup remains MUST cancel the in-flight attempt!
      this.cancelActiveFailoverSwitch('candidate_removed');
    }
    this.nodeFailoverPolicy.updateSettings(res.settings);
    this.refreshNodeFailoverLists();
    this.refreshNodeFailoverView(Date.now());
    if (!res.ok) {
      if (kind === 'pin') {
        this.failoverPinSyncRev += 1;
      } else {
        this.failoverSwitchSyncRev += 1;
      }
      let msg: string = bundle.failoverSaveFailed;
      if (res.errorCode === 'ERR_FAILOVER_NEEDS_CANDIDATE') {
        msg = bundle.failoverNeedCandidate;
      } else if (res.errorCode === 'ERR_FAILOVER_CANNOT_ADD_CURRENT') {
        msg = bundle.failoverCannotAddCurrent;
      } else if (res.errorCode === 'ERR_FAILOVER_TOO_MANY') {
        msg = LocaleManager.fillCount(bundle.failoverTooMany, FAILOVER_MAX_CANDIDATES);
      }
      this.failoverFeedbackText = msg;
      this.failoverFeedbackIsError = true;
      this.settingsFeedbackText = msg;
      this.settingsFeedbackIsError = true;
    } else if (res.autoDisabled === true) {
      this.failoverSwitchSyncRev += 1;
      this.failoverFeedbackText = bundle.failoverAutoDisabledNoBackup;
      this.failoverFeedbackIsError = true;
      this.settingsFeedbackText = bundle.failoverAutoDisabledNoBackup;
      this.settingsFeedbackIsError = true;
    } else {
      // The core of the running connection knows only the backups it was started with. This page can use the others meanwhile.
      const ctrl: ConnectionController | null = this.controller ?? null;
      const current: string = this.profileStore !== null ? this.profileStore.getSelectedProfileId() : '';
      const waits: boolean = ctrl !== null && typeof ctrl.isSessionWithoutNode === 'function' &&
        res.settings.enabled && !res.settings.pinned && !this.hasActiveClashRoutingGroup() &&
        res.settings.candidateProfileIds.some((id: string): boolean => id !== current && ctrl.isSessionWithoutNode(id));
      this.failoverFeedbackText = waits ? bundle.failoverFromNextConnection : '';
      this.failoverFeedbackIsError = false;
    }
  }

  // Runs on every existing state sync. While a manual connect, stop or switch is running, the user's
  // action owns the session and nothing is decided. After a privacy withdrawal nothing is decided.
  private evaluateNodeFailover(smSnap: ConnectionStateSnapshot, evidence: LayeredConnectionEvidence): void {
    if (this.profileStore === null || this.withdrawing) {
      return;
    }
    const now: number = Date.now();
    this.decideNodeFailover(smSnap, evidence.endToEnd, now);
    this.refreshNodeFailoverView(now);
  }

  // Page hidden, UI process alive: the extension's state push lands in the background sync instead of
  // the foreground one (for example, same-node recovery exhausted while the screen is locked). Same
  // policy and guards, from what this push already read: no timer, probe or wake-up of its own. The
  // policy's in-flight claim and cooldown keep later pushes and the wake-up sync from switching again.
  // A fully exited UI process decides nothing: the extension keeps its own state (see the progress doc).
  private evaluateNodeFailoverInBackground(snap: ConnectionStateSnapshot): void {
    if (this.controller === null || this.profileStore === null || this.withdrawing) {
      return;
    }
    if (
      snap.state === ConnectionState.ACTION_REQUIRED ||
      snap.errorCode === 'AUTH_DENIED' ||
      this.controller.isManuallyStoppedOrRevoked()
    ) {
      // A disconnect or a revoked authorisation outranks any switch, including one still running.
      this.cancelAnyInFlightSwitch(snap.errorCode === 'AUTH_DENIED' ? 'auth_revoked' : 'manual_stop_or_revoked');
      this.lastFailoverBlueprint = null;
    }
    if (this.settingsSnap.allowBackgroundRun !== true) {
      // The user did not allow background work: the next foreground sync decides instead.
      return;
    }
    this.isPhysicalOnline = this.controller.isPhysicalNetworkAvailable();
    this.decideNodeFailover(snap, this.controller.getLastEndToEndEvidence(), Date.now());
  }

  private decideNodeFailover(smSnap: ConnectionStateSnapshot, e2e: EndToEndEvidence, now: number): void {
    if (this.profileStore === null || this.isSwitchingProfile || this.isBusy || this.isStoppingBusy) {
      return;
    }
    // Stopped by the user (also from the notification card, which the page's policy is not told about)
    // or revoked: a late FAILED/L4 never even starts a switch, in the foreground or the background. Not
    // recorded in the policy, so a new start (which clears the flag) is protected again at once.
    if (this.controller !== null && this.controller.isManuallyStoppedOrRevoked()) {
      return;
    }
    // Failures reported while a group owns the route say nothing about the saved single node.
    if ((this.controller !== null && typeof this.controller.isActiveSessionClashGroup === 'function' &&
      this.controller.isActiveSessionClashGroup()) || this.lastFailoverBlueprint?.clashGroupActive === true ||
      (typeof this.hasActiveClashRoutingGroup === 'function' && this.hasActiveClashRoutingGroup())) {
      return;
    }
    const nodes: NodeFailoverReport | null =
      this.controller !== null && typeof this.controller.getNodeFailoverReport === 'function'
        ? this.controller.getNodeFailoverReport()
        : null;
    if (nodes !== null) {
      this.followNodeInUse(nodes, now);
    }
    const sample: NodeFailoverSample = {
      activeProfileId: this.profileStore.getSelectedProfileId(),
      connectionState: `${smSnap.state}`,
      errorCode: smSnap.errorCode,
      physicalOnline: this.isPhysicalOnline,
      endToEndStatus: e2e.status,
      endToEndCheckedAtMs: e2e.checkedAtMs,
      endToEndBoundProfileId: e2e.boundProfileId !== undefined ? e2e.boundProfileId : '',
      coreHasBackups: nodes !== null && nodes.backups > 0
    };
    const decision: NodeFailoverDecision = this.nodeFailoverPolicy.evaluate(sample, now);
    if (decision.action === 'switch') {
      void this.runAutomaticFailover(decision.targetProfileId, decision.reasonCode);
    }
  }

  // Switches the primary node to one of the user's backups. Verifies and preserves the active running
  // session blueprint (confirmed scope, active per-app dedicated nodes, domain exceptions, DNS, MTU,
  // and rule pack version) without applying pending draft edits, expanding scope, or going direct.
  private async runAutomaticFailover(targetProfileId: string, reasonCode: NodeFailoverReasonCode): Promise<void> {
    if (
      this.profileStore === null ||
      this.splitStore === null ||
      this.controller === null ||
      this.probeService === null ||
      this.isSwitchingProfile ||
      this.isBusy ||
      this.isStoppingBusy
    ) {
      return;
    }
    const store: ProfileStore = this.profileStore;
    const ctrl: ConnectionController = this.controller;
    const fromProfileId: string = store.getSelectedProfileId();
    const token: number = this.nodeFailoverPolicy.beginSwitch(fromProfileId, targetProfileId, reasonCode, Date.now());
    if (token < 0) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    const targetName: string = this.profileNameOf(targetProfileId);
    this.switchExecSeq = (this.switchExecSeq ?? 0) + 1;
    const myOpId: number = this.switchExecSeq;
    const exec: ActiveSwitchExecution = {
      opId: myOpId,
      kind: 'failover',
      fromProfileId: fromProfileId,
      targetProfileId: targetProfileId,
      cancelled: false,
      cancelReason: '',
      attemptCtrlGen: 0,
      blueprint: null,
      extraEntries: []
    };
    this.activeSwitchExec = exec;
    this.isSwitchingProfile = true;
    let ok: boolean = false;
    let cancelled: boolean = false;
    let pauseForManual: boolean = false;
    let rollbackPersistFailed: boolean = false;
    let finalProfileId: string = fromProfileId;
    let errorCode: string = '';
    try {
      const verified: FailoverBlueprintCheckResult = this.verifyFailoverPreservedBlueprint(targetProfileId);
      if (!verified.ok || verified.blueprint === null || verified.extraRes === null) {
        errorCode = verified.errorCode.length > 0 ? verified.errorCode : 'ERR_FAILOVER_CONTEXT_UNVERIFIED';
        pauseForManual = true;
        return;
      }
      const splitRes: EffectiveSplitResolution = verified.blueprint.splitResolution;
      if (!splitRes.valid) {
        errorCode = 'ERR_FAILOVER_SCOPE_UNCONFIRMED';
        pauseForManual = true;
        return;
      }
      const extraRes: ExtraProfilesResolutionResult = this.resolveExtraOutboundsForSplit(splitRes, targetProfileId);
      if (!extraRes.ok) {
        errorCode = 'ERR_FAILOVER_DEDICATED_CONFLICT';
        pauseForManual = true;
        return;
      }
      exec.blueprint = verified.blueprint;
      exec.extraEntries = extraRes.entries;
      if (this.isFailoverSwitchCancelled(myOpId)) {
        cancelled = true;
        return;
      }
      this.setHomeFeedback(LocaleManager.fillTemplate(bundle.failoverSwitchingNow, ['to'], [targetName]), false);
      const stillActive: boolean = this.isConnectionStateBusyForProfileMutation(ctrl.getStateSnapshot().state);
      const outcome: ProfileSwitchOutcome = stillActive
        ? await this.switchProfileWithRollback(targetProfileId)
        : await this.startFailoverTargetFromIdle(targetProfileId, fromProfileId, splitRes, extraRes);
      if (outcome.cancelled === true || this.isFailoverSwitchCancelled(myOpId)) {
        cancelled = true;
        if (outcome.rollbackSelectFailed === true || outcome.errorCode === 'ERR_CANCEL_RESTORE_SELECT_FAILED') {
          rollbackPersistFailed = true;
          pauseForManual = true;
          finalProfileId = outcome.activeProfileId.length > 0 ? outcome.activeProfileId : store.getSelectedProfileId();
        }
        return;
      }
      ok = outcome.ok && outcome.switched && outcome.activeProfileId === targetProfileId;
      rollbackPersistFailed = outcome.rollbackSelectFailed === true || outcome.errorCode === 'ERR_ROLLBACK_SELECT_PERSIST_FAILED';
      finalProfileId = outcome.activeProfileId.length > 0 ? outcome.activeProfileId : store.getSelectedProfileId();
      errorCode = ok ? '' : (outcome.errorCode.length > 0 ? outcome.errorCode : 'ERR_SWITCH_FAILED');
      if (ok && exec.blueprint !== null) {
        // Keep applied session snapshot at the preserved blueprint (e.g. dedicated node X),
        // leaving any unapplied draft edits (e.g. Y) pending until user explicitly reconnects!
        this.appliedSplitSnapshot = exec.blueprint.appliedSplitSnapshot;
        this.appliedSplitResolution = exec.blueprint.splitResolution;
        this.activePrimaryProfileId = targetProfileId;
      }
      if (rollbackPersistFailed) {
        pauseForManual = true;
      }
    } finally {
      if (this.activeSwitchExec === exec) {
        this.activeSwitchExec = null;
        this.isSwitchingProfile = false;
      }
      if (!cancelled) {
        const recorded: boolean = this.nodeFailoverPolicy.completeSwitch(token, ok, finalProfileId, errorCode, Date.now());
        if (ok) {
          this.nodeFailoverStore?.exchangeCandidate(fromProfileId, targetProfileId);
        }
        if (pauseForManual) {
          this.nodeFailoverPolicy.pauseForManualIntervention('PAUSED_NEED_REVIEW');
        }
        this.refreshProfilesView();
        this.syncRuntimeAndRefreshUi();
        if (recorded) {
          if (ok) {
            this.setHomeFeedback(LocaleManager.fillTemplate(bundle.failoverSwitchDone, ['to'], [targetName]), false);
          } else if (rollbackPersistFailed) {
            const actualName: string = this.profileNameOf(finalProfileId);
            this.setHomeFeedback(
              LocaleManager.fillTemplate(
                bundle.failoverRollbackPersistPaused,
                ['to', 'current'],
                [targetName, actualName.length > 0 ? actualName : '—']
              ),
              true
            );
          } else if (errorCode === 'ERR_FAILOVER_CLASH_GROUP_ACTIVE') {
            this.setHomeFeedback(
              `当前已启用 Clash 策略组「${this.getActiveClashRoutingGroupName()}」作为主路由，已暂停单节点自动切换；如需自动切换备用节点请先改回单节点模式。`,
              true
            );
          } else if (errorCode === 'ERR_FAILOVER_CONTEXT_UNVERIFIED') {
            this.setHomeFeedback(bundle.failoverContextUnverifiedPaused, true);
          } else {
            this.setHomeFeedback(LocaleManager.fillTemplate(bundle.failoverSwitchFailedKeep, ['to'], [targetName]), true);
          }
        }
      } else {
        if (pauseForManual) {
          this.nodeFailoverPolicy.pauseForManualIntervention('PAUSED_NEED_REVIEW');
        }
        this.refreshProfilesView();
        this.refreshNodeFailoverLists();
        this.refreshNodeFailoverView(Date.now());
        this.syncRuntimeAndRefreshUi();
        if (rollbackPersistFailed) {
          const actualName: string = this.profileNameOf(finalProfileId);
          this.setHomeFeedback(
            LocaleManager.fillTemplate(
              bundle.failoverRollbackPersistPaused,
              ['to', 'current'],
              [targetName, actualName.length > 0 ? actualName : '—']
            ),
            true
          );
        }
      }
    }
  }

  // After the same-node recovery gave up the session has ended, so the switch coordinator would only
  // change the selection. Connect the backup here; when it does not come up, stop ONLY this half-open
  // attempt and honestly restore (or report persist failure for) the previous choice.
  private async startFailoverTargetFromIdle(
    targetProfileId: string,
    fromProfileId: string,
    splitRes: EffectiveSplitResolution,
    extraRes: ExtraProfilesResolutionResult
  ): Promise<ProfileSwitchOutcome> {
    if (this.profileStore === null || this.splitStore === null || this.controller === null) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: fromProfileId,
        finalState: this.connState,
        errorCode: 'ERR_NOT_READY',
        errorMessage: ''
      };
    }
    const store: ProfileStore = this.profileStore;
    const ctrl: ConnectionController = this.controller;
    const boundExec: ActiveSwitchExecution | null = this.activeSwitchExec;
    const isCancelledNow = (): boolean => {
      if (boundExec === null) {
        return false;
      }
      if (boundExec.cancelled || this.activeSwitchExec !== boundExec) {
        return true;
      }
      if (this.failoverSettings.pinned) {
        boundExec.cancelled = true;
        boundExec.cancelReason = 'failover_pinned';
        return true;
      }
      if (this.hasActiveClashRoutingGroup()) {
        boundExec.cancelled = true;
        boundExec.cancelReason = 'clash_group_active';
        return true;
      }
      return false;
    };
    let wroteTargetSelection: boolean = false;
    const cancelledOutcome = (): ProfileSwitchOutcome => {
      const reason: string = boundExec !== null ? boundExec.cancelReason : '';
      const baseCode: string = reason.length > 0 ? `ERR_SWITCH_CANCELLED:${reason}` : 'ERR_SWITCH_CANCELLED';
      if (
        wroteTargetSelection &&
        fromProfileId.length > 0 &&
        fromProfileId !== targetProfileId &&
        store.getSelectedProfileId() === targetProfileId
      ) {
        // Only restore previous selection if storage still holds THIS attempt's write
        // (never overwrite a user manual pick C and never auto-reconnect!).
        const restored: boolean = store.selectProfile(fromProfileId);
        if (!restored) {
          return {
            ok: false,
            switched: false,
            rolledBack: false,
            cancelled: true,
            rollbackSelectFailed: true,
            activeProfileId: store.getSelectedProfileId(),
            finalState: ctrl.getStateSnapshot().state,
            errorCode: 'ERR_CANCEL_RESTORE_SELECT_FAILED',
            errorMessage: '自动切换已取消，但恢复原主节点选择写盘失败，已暂停自动切换并保留当前实际选择。'
          };
        }
      }
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        cancelled: true,
        activeProfileId: store.getSelectedProfileId(),
        finalState: ctrl.getStateSnapshot().state,
        errorCode: baseCode,
        errorMessage: ''
      };
    };

    if (isCancelledNow()) {
      return cancelledOutcome();
    }
    const resolved: ResolvedProfileResult = store.resolveProfileForConnect(targetProfileId);
    if (!resolved.ok || resolved.profile === null) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: store.getSelectedProfileId(),
        finalState: ctrl.getStateSnapshot().state,
        errorCode: 'ERR_TARGET_PROFILE_INVALID',
        errorMessage: resolved.errorMessage
      };
    }
    if (isCancelledNow()) {
      return cancelledOutcome();
    }
    if (this.settingsSnap?.useMiniBox === true ||
      (boundExec !== null && this.settingsSnap?.automaticCore && ctrl.hasPinnedMiniBox())) {
      const reason: string = this.miniCandidateError(resolved, splitRes,
        boundExec !== null ? boundExec.blueprint : null);
      if (reason.length > 0) {
        return {
          ok: false, switched: false, rolledBack: false, activeProfileId: store.getSelectedProfileId(),
          finalState: ctrl.getStateSnapshot().state, errorCode: 'ERR_TARGET_PROFILE_INVALID', errorMessage: reason
        };
      }
    }
    if (!store.selectProfile(targetProfileId)) {
      return {
        ok: false,
        switched: false,
        rolledBack: false,
        activeProfileId: store.getSelectedProfileId(),
        finalState: ctrl.getStateSnapshot().state,
        errorCode: 'ERR_SELECT_FAILED',
        errorMessage: ''
      };
    }
    wroteTargetSelection = true;
    const preservedBp: FailoverSessionBlueprint | null = boundExec !== null ? boundExec.blueprint : null;
    const pendingAppliedSnapshot: SplitEditableSnapshot | null = preservedBp !== null
      ? preservedBp.appliedSplitSnapshot
      : this.splitStore.captureEditableSnapshot();
    const pendingRulePack: LocalRouteRulePackContext | null = this.buildCurrentRulePackContext();
    const pendingServiceDoc: ServiceGroupsDocument = this.serviceGroupsDoc;
    const dnsPolicy: DnsPolicyConfig = preservedBp !== null
      ? preservedBp.dnsPolicy
      : ProfileConfigManager.createDefaultDnsPolicy();
    const sessionMtu: number = preservedBp !== null ? preservedBp.mtu : this.settingsSnap.mtu;
    const sessionAcceptIpv6: boolean = preservedBp !== null
      ? preservedBp.acceptIpv6 === true
      : this.settingsSnap.ipv6DualStackEnabled === true;

    if (isCancelledNow()) {
      return cancelledOutcome();
    }
    let snap: ConnectionStateSnapshot = await ctrl.startFormalClientSession(
      resolved.profile,
      splitRes,
      dnsPolicy,
      sessionMtu,
      this.settingsSnap.lowPowerModeEnabled,
      this.settingsSnap.autoReconnectOnNetworkSwitch,
      this.settingsSnap.allowBackgroundRun,
      extraRes.entries,
      sessionAcceptIpv6,
      null,
      preservedBp !== null
    );
    const attemptCtrlGen: number = snap.generation;
    if (boundExec !== null) {
      boundExec.attemptCtrlGen = attemptCtrlGen;
    }
    if (isCancelledNow()) {
      await this.cleanupUnfinishedSwitchAttempt(ctrl, attemptCtrlGen, 'failover_idle_cancelled', true);
      return cancelledOutcome();
    }
    if (snap.state === ConnectionState.CONNECTING || snap.state === ConnectionState.RETRYING) {
      snap = await ctrl.awaitSessionSettlement(15000);
    }
    if (isCancelledNow()) {
      await this.cleanupUnfinishedSwitchAttempt(ctrl, attemptCtrlGen, 'failover_idle_cancelled_after_settle', true);
      return cancelledOutcome();
    }
    if (snap.state === ConnectionState.CONNECTED) {
      if (ctrl.getActiveScopeReceipt(splitRes).active) {
        this.appliedSplitSnapshot = pendingAppliedSnapshot;
        this.appliedSplitResolution = splitRes;
        this.activeRulePackContext = pendingRulePack;
        this.activeServiceGroupsDoc = pendingServiceDoc;
        this.activePrimaryProfileId = targetProfileId;
      }
      return {
        ok: true,
        switched: true,
        rolledBack: false,
        activeProfileId: targetProfileId,
        finalState: snap.state,
        errorCode: '',
        errorMessage: ''
      };
    }
    if (snap.state !== ConnectionState.DISCONNECTED) {
      if (attemptCtrlGen > 0 && typeof ctrl.stopSessionIfGenerationMatches === 'function') {
        await ctrl.stopSessionIfGenerationMatches(attemptCtrlGen, 'failover_idle_failed_cleanup');
      } else {
        await ctrl.stopSession();
      }
    }
    if (isCancelledNow()) {
      return cancelledOutcome();
    }
    if (fromProfileId.length > 0) {
      const restoredPrev: boolean = store.selectProfile(fromProfileId);
      if (!restoredPrev) {
        return {
          ok: false,
          switched: false,
          rolledBack: false,
          rollbackSelectFailed: true,
          activeProfileId: store.getSelectedProfileId(),
          finalState: ctrl.getStateSnapshot().state,
          errorCode: 'ERR_ROLLBACK_SELECT_PERSIST_FAILED',
          errorMessage: ''
        };
      }
    }
    return {
      ok: false,
      switched: false,
      rolledBack: false,
      activeProfileId: fromProfileId,
      finalState: ctrl.getStateSnapshot().state,
      errorCode: snap.errorCode.length > 0 ? snap.errorCode : 'ERR_SWITCH_FAILED',
      errorMessage: snap.errorMessage
    };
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
    clashRules?: ClashRuleCommitPayload,
    clashYamlText?: string,
    clashGroups?: ClashGroupModelResult
  ): boolean {
    if (this.profileStore === null) {
      return false;
    }
    const checkpoint: ProfileTransactionCheckpoint | null = clashRules !== undefined
      ? this.profileStore.captureTransactionCheckpoint()
      : null;
    const sessionBusy: boolean = this.isConnectionStateBusyForProfileMutation(this.connState);
    const hasLocalClashGroups: boolean = (clashYamlText !== undefined && clashYamlText.trim().length > 0) ||
      (clashGroups !== undefined && clashGroups.groups.length > 0);
    const localImportSourceId: string = hasLocalClashGroups
      ? `local_clash_${Date.now()}_${++this.localClashImportSeq}`
      : '';
    const res: ProfileMutationResult = this.profileStore.commitCandidates(
      candidates,
      sourceKind,
      localImportSourceId,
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
    const committedLocalSourceId: string = res.sourceId !== undefined && res.sourceId.length > 0
      ? res.sourceId
      : localImportSourceId;
    let clashGroupNote: string = '';
    let groupSaveFailed: boolean = false;
    if (hasLocalClashGroups && committedLocalSourceId.length > 0 && clashYamlText !== undefined) {
      const localSync: ClashGroupSyncResult = this.syncClashGroupsFromYaml(committedLocalSourceId, '本地 Clash 导入', clashYamlText);
      clashGroupNote = localSync.note;
      groupSaveFailed = !localSync.ok;
    }
    const keepRunningNote: string = sessionBusy ? '（当前连接不变）' : '';
    this.profileBannerText = `已添加 ${res.importedCount} 个节点${res.skippedDuplicateCount > 0 ? `（去重 ${res.skippedDuplicateCount} 条）` : ''}${keepRunningNote}。${clashSuffix}${clashGroupNote}`;
    this.profileBannerIsError = groupSaveFailed;
    this.saveClashGroupsFromCandidates(clashGroups, candidates, committedLocalSourceId);
    return true;
  }

  private handleCommitSubscription(
    subName: string,
    httpsUrl: string,
    saveUrl: boolean,
    candidates: Array<ParsedProfileCandidate>,
    quotaInfo?: SubscriptionQuotaInfo,
    clashRules?: ClashRuleCommitPayload,
    clashYamlText?: string,
    clashGroups?: ClashGroupModelResult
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
    const committedSubSourceId: string = res.sourceId !== undefined ? res.sourceId.trim() : '';
    let groupSaveFailed: boolean = false;
    if (committedSubSourceId.length > 0) {
      const grp: ClashGroupSyncResult = this.syncClashGroupsFromYaml(
        committedSubSourceId,
        subName || 'Clash 订阅',
        clashYamlText !== undefined ? clashYamlText : ''
      );
      groupSaveFailed = !grp.ok;
      clashSuffix = `${clashSuffix}${grp.note}`;
    }
    const vaultWarn: string = res.vaultCleanupWarning !== undefined && res.vaultCleanupWarning.length > 0
      ? res.vaultCleanupWarning
      : '';
    this.profileBannerText = `已添加 ${res.importedCount} 个节点${res.updatedCount > 0 ? `，更新 ${res.updatedCount} 个` : ''}。${clashSuffix}${vaultWarn}`;
    this.profileBannerIsError = groupSaveFailed || vaultWarn.length > 0;
    this.saveClashGroupsFromCandidates(clashGroups, candidates, committedSubSourceId);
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

  private syncClashGroupsFromYaml(sourceId: string, sourceName: string, yamlText: string): ClashGroupSyncResult {
    if (this.profileStore === null || this.clashGroupStore === null || sourceId.trim().length === 0) {
      return { ok: false, note: '策略组暂时无法保存，请稍后重试。' };
    }
    const allMeta: Array<StoredProfileMeta> = this.profileStore.listProfiles('', 'recent', false);
    const scopedProfiles: Array<StoredProfileMeta> = allMeta.filter(
      (m: StoredProfileMeta): boolean => m.sourceId === sourceId
    );
    const priorSelections = this.clashGroupStore.getPriorSelectionsForSource(sourceId);
    const hadPriorSourceGroups: boolean = this.clashGroupStore.getSourceDocument(sourceId) !== null;
    const analysis: ClashProxyGroupAnalysis = ClashProxyGroupManager.analyzeAndReconcileClashYaml(
      yamlText,
      sourceId,
      sourceName,
      scopedProfiles,
      priorSelections
    );
    if (!analysis.hasAnyProxyGroups) {
      if (hadPriorSourceGroups) {
        const cleared = this.clashGroupStore.saveSourceAnalysisDetailed(analysis);
        this.clashGroupsDoc = cleared.snapshot;
        return { ok: cleared.ok, note: cleared.ok ? '（该订阅已移除 Clash 策略组，原策略组记录已清空）' : `（${cleared.errorMessage}）` };
      }
      return { ok: true, note: '' };
    }
    const saved = this.clashGroupStore.saveSourceAnalysisDetailed(analysis);
    this.clashGroupsDoc = saved.snapshot;
    if (!saved.ok) {
      return { ok: false, note: `（${saved.errorMessage}）` };
    }
    const parts: Array<string> = [];
    if (analysis.executableGroups.length > 0) {
      parts.push(`可执行策略组 ${analysis.executableGroups.length} 个`);
    }
    if (analysis.unsupportedGroups.length > 0) {
      parts.push(`不支持策略组 ${analysis.unsupportedGroups.length} 个已明确列出`);
    }
    if (analysis.driftNotices.length > 0) {
      parts.push(`${analysis.driftNotices.length} 个策略组已选成员随更新调整`);
    }
    return { ok: true, note: parts.length > 0 ? ` Clash 策略组：${parts.join('，')}。` : '' };
  }

  private handleSelectClashGroupMember(sourceId: string, groupId: string, memberKey: string): void {
    if (this.clashGroupStore === null) {
      return;
    }
    const res = this.clashGroupStore.setGroupSelectionDetailed(sourceId, groupId, memberKey);
    this.clashGroupsDoc = res.snapshot;
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (!res.ok) {
      this.profileBannerText = res.errorMessage;
      this.profileBannerIsError = true;
    } else if (this.isConnectionStateBusyForProfileMutation(this.connState)) {
      this.profileBannerText = bundle.clashGroupsPendingReconnectNote;
      this.profileBannerIsError = false;
    } else {
      this.profileBannerText = '已保存 Clash 策略组成员选择。';
      this.profileBannerIsError = false;
    }
    this.refreshProfilesView();
  }

  private handleToggleAllowClashUrlTest(enabled: boolean): void {
    if (this.clashGroupStore === null) {
      return;
    }
    const res = this.clashGroupStore.setAllowUrlTestProbeDetailed(enabled);
    this.clashGroupsDoc = res.snapshot;
    if (!res.ok) {
      this.profileBannerText = res.errorMessage;
      this.profileBannerIsError = true;
      return;
    }
    this.profileBannerText = enabled
      ? '已开启 Clash url-test 主动测速授权（仅对显式启用且包含 url-test 的策略组在连接后生效）。'
      : '已关闭 Clash url-test 主动测速授权（若原启用组含 url-test 已自动切回单节点模式）。';
    this.profileBannerIsError = false;
    this.refreshProfilesView();
  }

  private handleToggleActiveClashGroup(sourceId: string, groupId: string): void {
    if (this.clashGroupStore === null) {
      return;
    }
    const res = this.clashGroupStore.setActiveRoutingGroupDetailed(sourceId, groupId);
    this.clashGroupsDoc = res.snapshot;
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (!res.ok) {
      this.profileBannerText = res.errorMessage;
      this.profileBannerIsError = true;
      return;
    }
    if (groupId.length > 0) {
      this.cancelActiveFailoverSwitch('clash_group_active');
      this.cancelActiveSmartNodeSelection('clash_group_active');
    }
    if (groupId.length > 0 && this.splitResolution.serviceNodeBindings !== undefined && this.splitResolution.serviceNodeBindings.length > 0) {
      this.clashGroupDedicatedConflictNote = bundle.clashGroupsDedicatedPriorityNote;
    } else {
      this.clashGroupDedicatedConflictNote = '';
    }
    if (this.isConnectionStateBusyForProfileMutation(this.connState)) {
      this.profileBannerText = bundle.clashGroupsPendingReconnectNote;
      this.profileBannerIsError = false;
    } else {
      this.profileBannerText = groupId.length > 0
        ? '已切换为主路由 Clash 策略组，点击连接后生效。'
        : '已切回单节点路由模式。';
      this.profileBannerIsError = false;
    }
    this.refreshProfilesView();
  }

  private resolveActiveClashGroupPlanForConnect(splitRes: EffectiveSplitResolution): ClashRuntimeCompileResult | null {
    if (
      this.clashGroupStore === null ||
      this.profileStore === null ||
      this.clashGroupsDoc.activeGroupId.trim().length === 0 ||
      this.clashGroupsDoc.activeSourceId.trim().length === 0
    ) {
      this.clashGroupDedicatedConflictNote = '';
      return null;
    }
    const srcDoc: ClashSourceGroupsDocument | null = this.clashGroupStore.getSourceDocument(
      this.clashGroupsDoc.activeSourceId
    );
    if (srcDoc === null) {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_SOURCE_MISSING',
        errorMessage: '已启用的 Clash 策略组所属订阅不存在，已中止连接（请切回单节点模式）。',
        plan: null,
        effectiveDisplaySummary: '',
        dedicatedConflicts: [],
        warnings: []
      };
    }
    const store: ProfileStore = this.profileStore;
    const allIds: Set<string> = new Set<string>(
      store.listProfiles('', 'recent', false).map((m: StoredProfileMeta): string => m.profileId)
    );
    const bindings: Array<AppServiceNodeBinding> = splitRes.serviceNodeBindings !== undefined
      ? splitRes.serviceNodeBindings
      : [];
    const compiled: ClashRuntimeCompileResult = ClashProxyGroupManager.compileGroupForSingBox(
      this.clashGroupsDoc.activeGroupId,
      srcDoc.executableGroups,
      new StoredClashProfileResolver(store),
      bindings,
      allIds,
      this.clashGroupsDoc.allowUrlTestProbe === true
    );
    if (compiled.dedicatedConflicts.length > 0) {
      this.clashGroupDedicatedConflictNote = compiled.dedicatedConflicts[0].message;
    } else {
      this.clashGroupDedicatedConflictNote = '';
    }
    return compiled;
  }

  // Opens the system document picker for ONE local rule-pack file, validates source/format/version/SHA-256,
  // and presents an explicit diff preview before touching active rules. Zero network access.
  private async handleImportLocalRulePack(): Promise<void> {
    if (this.rulePackImporting || this.rulePackBusy || this.rulePackPendingPreview !== null || this.rulePackManager === null || this.rulePackHasher === null) {
      return;
    }
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    this.rulePackImporting = true;
    this.rulePackFeedbackText = '';
    this.rulePackFeedbackIsError = false;
    try {
      let ctx: common.UIAbilityContext | null = null;
      try {
        ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      } catch (_ctxErr) {
        ctx = null;
      }
      if (ctx === null) {
        this.rulePackFeedbackText = '无法获取系统文件选择器上下文，当前规则未改动。';
        this.rulePackFeedbackIsError = true;
        return;
      }
      const readRes: RulePackFileReadResult = await RulePackImportFileService.pickAndReadLocalRulePackFile(ctx);
      if (readRes.cancelled) {
        this.rulePackFeedbackText = bundle.rulePackImportCancelled;
        this.rulePackFeedbackIsError = false;
        return;
      }
      if (!readRes.ok) {
        this.rulePackFeedbackText = readRes.errorMessage.length > 0
          ? readRes.errorMessage
          : '读取本地规则包失败，已保留当前规则。';
        this.rulePackFeedbackIsError = true;
        return;
      }
      const enabledServices: Array<string> = this.splitResolution.enabledServiceIds.slice();
      const sessionActive: boolean = this.isConnectionStateBusyForProfileMutation(this.connState);
      const previewRes: RulePackPreviewResult = RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
        readRes.text,
        readRes.fileName,
        readRes.byteLength,
        this.rulePackManager,
        this.rulePackHasher,
        enabledServices,
        sessionActive
      );
      if (!previewRes.ok || previewRes.preview === null) {
        this.pendingRulePackPreview = null;
        this.rulePackFeedbackText = previewRes.errorMessage.length > 0
          ? previewRes.errorMessage
          : '规则包校验失败，已保留当前规则版本。';
        this.rulePackFeedbackIsError = true;
        return;
      }
      this.pendingRulePackPreview = previewRes.preview;
      this.rulePackFeedbackText = '';
      this.rulePackFeedbackIsError = false;
    } catch (_err) {
      this.pendingRulePackPreview = null;
      this.rulePackFeedbackText = '导入本地规则包时发生异常，已保留当前规则。';
      this.rulePackFeedbackIsError = true;
    } finally {
      this.rulePackImporting = false;
    }
  }

  private handleConfirmRulePackUpdate(): void {
    if (this.rulePackBusy || this.rulePackImporting ||
      RulePackUpdate.gateRuleReplacement(this.isRulePackHeldBySession()).length > 0) {
      this.rulePackFeedbackText = this.getLocalizedBundle().rulePackNeedDisconnect;
      this.rulePackFeedbackIsError = true;
      return;
    }
    if (this.rulePackManager === null || this.pendingRulePackPreview === null) {
      return;
    }
    const preview: RulePackDiffPreview = this.pendingRulePackPreview;
    this.rulePackManager.releasePinnedGenerationsExcept(0);
    const op: RulePackOpResult = RulePackUpdateCoordinator.applyConfirmedPreview(this.rulePackManager, preview);
    this.finalizeRulePackMutation(op);
  }

  private handleApplyRulePackMutation(kind: 'rollback' | 'baseline'): void {
    if (this.rulePackBusy || this.rulePackImporting ||
      RulePackUpdate.gateRuleReplacement(this.isRulePackHeldBySession()).length > 0) {
      this.rulePackFeedbackText = this.getLocalizedBundle().rulePackNeedDisconnect;
      this.rulePackFeedbackIsError = true;
      return;
    }
    if (this.rulePackManager === null) {
      return;
    }
    this.rulePackManager.releasePinnedGenerationsExcept(0);
    const op: RulePackOpResult = kind === 'rollback'
      ? this.rulePackManager.rollbackToPrevious()
      : this.rulePackManager.resetToBundledBaseline();
    this.finalizeRulePackMutation(op);
  }

  private finalizeRulePackMutation(op: RulePackOpResult): void {
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (op.ok && this.rulePackManager !== null) {
      this.pendingRulePackPreview = null;
      this.clearRulePackPreview();
      this.serviceGroupsDoc = this.rulePackManager.getServiceGroups();
      if (this.splitStore !== null) {
        this.splitStore.setServiceGroupsDocument(this.serviceGroupsDoc);
      }
      this.cachedRulePackContextKey = '';
      this.cachedRulePackContext = null;
      this.refreshSplitView();
      this.syncRuntimeAndRefreshUi();
      const sessionActive: boolean = this.isConnectionStateBusyForProfileMutation(this.connState);
      if (sessionActive) {
        this.rulePackFeedbackText = LocaleManager.fillTemplate(
          bundle.rulePackUpdatedPendingReconnect,
          ['ver'],
          [op.activeVersion]
        );
      } else {
        this.rulePackFeedbackText = op.message;
      }
      this.rulePackFeedbackIsError = false;
      this.splitFeedbackText = this.rulePackFeedbackText;
      this.splitFeedbackError = false;
    } else {
      this.rulePackFeedbackText = op.message.length > 0 ? op.message : '规则包操作失败，已保留当前版本。';
      this.rulePackFeedbackIsError = true;
      this.splitFeedbackText = this.rulePackFeedbackText;
      this.splitFeedbackError = true;
    }
  }

  // Opens the system document picker for ONE profile file. Only reads bytes: parsing, preview and
  // the explicit confirm-to-save all stay in the import panel, and nothing is requested online.
  private async handleProfileFileImportRequest(
    onResult: (res: ProfileFileReadResult) => void
  ): Promise<void> {
    let ctx: common.UIAbilityContext | null = null;
    try {
      ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_ctxErr) {
      ctx = null;
    }
    if (ctx === null) {
      onResult(ProfileFileImport.failure('', 0, 'ERR_FILE_IMPORT_PICKER'));
      return;
    }
    let res: ProfileFileReadResult;
    try {
      res = await ProfileImportFileService.pickAndReadProfileFile(ctx);
    } catch (_pickErr) {
      res = ProfileFileImport.failure('', 0, 'ERR_FILE_IMPORT_READ');
    }
    onResult(res);
  }

  private diagnosticExportGeneration: number = 0;

  private clearDiagnosticPreview(): void {
    this.diagnosticExportGeneration += 1;
    this.diagExportStatus = 'idle';
    this.diagExportMessage = '';
    this.exportedPreviewJson = '';
    this.diagExportPreviewTruncated = false;
  }

  private historyClearFeedback(ok: boolean, zh: string, hant: string, en: string): void {
    const locale = this.getResolvedLocale();
    this.settingsFeedbackIsError = !ok;
    if (ok) {
      this.settingsFeedbackText = locale === 'en' ? en : (locale === 'zh-Hant' ? hant : zh);
      return;
    }
    this.settingsFeedbackText = locale === 'en' ? 'Some records could not be cleared. Please try again.'
      : (locale === 'zh-Hant' ? '部分記錄未能清除，請重試。' : '部分记录未能清除，请重试。');
  }

  // The ONE export path for the diagnostics page and the settings page. The controller assembles and
  // redacts the report in memory, the allowlist rebuilds it from known-safe fields,
  // and the user picks where the COMPLETE report is saved. Nothing is uploaded; the page only shows a
  // truncated preview. A second tap while the save dialog is open does nothing.
  private async exportDiagnosticsReport(): Promise<void> {
    if (this.diagExportStatus === 'saving') {
      return;
    }
    this.exportedPreviewJson = '';
    this.diagExportPreviewTruncated = false;
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (this.controller === null) {
      this.diagExportStatus = 'failed';
      this.diagExportMessage = DiagnosticsReportExport.describeBuildError('ERR_DIAG_EMPTY', bundle);
      return;
    }
    const generation: number = this.diagnosticExportGeneration;
    const exp: AnonymousDiagnosticsExport = this.controller.exportAnonymousDiagnosticsReport();
    const built: DiagnosticsReportBuildResult = DiagnosticsReportExport.buildFromSanitizedJson(exp.previewJson, Date.now());
    if (!built.ok) {
      this.diagExportStatus = built.errorCode === 'ERR_DIAG_FORBIDDEN_CONTENT' ? 'blocked' : 'failed';
      this.diagExportMessage = DiagnosticsReportExport.describeBuildError(built.errorCode, bundle);
      return;
    }
    let ctx: common.UIAbilityContext | null = null;
    try {
      ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_ctxErr) {
      ctx = null;
    }
    if (ctx === null) {
      this.diagExportStatus = 'failed';
      this.diagExportMessage = DiagnosticsReportExport.describeBuildError('ERR_DIAG_PICKER', bundle);
      return;
    }
    this.diagExportStatus = 'saving';
    this.diagExportMessage = bundle.diagSaving;
    try {
      const saved: DiagnosticsFileSaveResult = await DiagnosticsReportFileService.saveReportFile(
        ctx,
        built.fullJson,
        DiagnosticsReportExport.buildDefaultFileName(Date.now()),
        (): boolean => generation === this.diagnosticExportGeneration
      );
      if (generation !== this.diagnosticExportGeneration) {
        return;
      }
      if (saved.status === 'saved') {
        this.exportedPreviewJson = built.previewText;
        this.diagExportPreviewTruncated = built.previewTruncated;
      }
      this.diagExportStatus = saved.status;
      this.diagExportMessage = DiagnosticsReportExport.describeSaveResult(saved, this.getLocalizedBundle());
    } catch (_saveErr) {
      if (generation !== this.diagnosticExportGeneration) {
        return;
      }
      const failedRes: DiagnosticsFileSaveResult = DiagnosticsReportExport.failedSave(
        DiagnosticsReportExport.buildDefaultFileName(Date.now()),
        built.byteLength,
        'ERR_DIAG_WRITE'
      );
      this.diagExportStatus = 'failed';
      this.diagExportMessage = DiagnosticsReportExport.describeSaveResult(failedRes, this.getLocalizedBundle());
    }
  }

  private computeSubProfileIdsSnapshotHash(sourceId: string): string {
    const ids: Array<string> = this.collectSubscriptionProfileIds(sourceId).slice().sort();
    return ids.join(',');
  }

  private computeClashGroupRefreshPreview(
    sourceId: string,
    subName: string,
    yamlText: string,
    candidates: Array<ParsedProfileCandidate>
  ): ClashGroupRefreshDiff {
    if (this.profileStore === null || this.clashGroupStore === null) {
      return {
        hasGroupDelta: false,
        groupsCleared: false,
        activeGroupRemoved: false,
        activeGroupChanged: false,
        addedGroupCount: 0,
        removedGroupCount: 0,
        changedGroupCount: 0,
        summaryZh: ''
      };
    }
    const priorDoc: ClashSourceGroupsDocument | null = this.clashGroupStore.getSourceDocument(sourceId);
    let priorSnap: ClashPriorSourceSnapshot | null = null;
    if (priorDoc !== null) {
      const snapObj: ClashPriorSourceSnapshot = {
        sourceId: priorDoc.sourceId,
        executableGroups: priorDoc.executableGroups,
        unsupportedGroups: priorDoc.unsupportedGroups
      };
      priorSnap = snapObj;
    }
    const priorSelections: Array<ClashSelectionSnapshotEntry> = this.clashGroupStore.getPriorSelectionsForSource(sourceId);
    const allMeta: Array<StoredProfileMeta> = this.profileStore.listProfiles('', 'recent', false);
    const existingByDedup: Map<string, StoredProfileMeta> = new Map<string, StoredProfileMeta>();
    for (let i = 0; i < allMeta.length; i++) {
      if (allMeta[i].sourceId === sourceId) {
        existingByDedup.set(allMeta[i].dedupHash, allMeta[i]);
      }
    }
    const projectedProfiles: Array<StoredProfileMeta> = [];
    for (let i = 0; i < candidates.length; i++) {
      const c: ParsedProfileCandidate = candidates[i];
      const ex: StoredProfileMeta | undefined = existingByDedup.get(c.dedupHash);
      if (ex !== undefined) {
        projectedProfiles.push({
          profileId: ex.profileId,
          name: c.displayName,
          regionTag: c.regionTag,
          protocol: ex.protocol,
          maskedServer: c.maskedServer,
          serverPort: c.profile.serverPort,
          tlsEnabled: c.profile.tlsEnabled,
          hasReality: ex.hasReality,
          utlsFingerprint: ex.utlsFingerprint,
          flow: ex.flow,
          cipherMethod: ex.cipherMethod,
          alterId: ex.alterId,
          dedupHash: c.dedupHash,
          sourceId: sourceId,
          sourceKind: ex.sourceKind,
          createdAtMs: ex.createdAtMs,
          updatedAtMs: ex.updatedAtMs,
          lastUsedAtMs: ex.lastUsedAtMs,
          lastVerifiedLatencyMs: ex.lastVerifiedLatencyMs
        });
      } else {
        projectedProfiles.push({
          profileId: `preview_cand_${i}_${c.dedupHash.slice(0, 8)}`,
          name: c.displayName,
          regionTag: c.regionTag,
          protocol: c.profile.protocol,
          maskedServer: c.maskedServer,
          serverPort: c.profile.serverPort,
          tlsEnabled: c.profile.tlsEnabled,
          hasReality: c.profile.reality !== undefined,
          utlsFingerprint: c.profile.utlsFingerprint !== undefined ? c.profile.utlsFingerprint : '',
          flow: c.profile.flow !== undefined ? c.profile.flow : '',
          cipherMethod: c.profile.cipherMethod !== undefined ? c.profile.cipherMethod : '',
          alterId: c.profile.alterId !== undefined ? c.profile.alterId : 0,
          dedupHash: c.dedupHash,
          sourceId: sourceId,
          sourceKind: 'https_subscription',
          createdAtMs: 0,
          updatedAtMs: 0,
          lastUsedAtMs: 0,
          lastVerifiedLatencyMs: -1
        });
      }
    }
    const nextAnalysis: ClashProxyGroupAnalysis = ClashProxyGroupManager.analyzeAndReconcileClashYaml(
      yamlText,
      sourceId,
      subName,
      projectedProfiles,
      priorSelections
    );
    return ClashProxyGroupManager.computeGroupRefreshDiff(
      priorSnap,
      nextAnalysis,
      this.clashGroupsDoc.activeSourceId,
      this.clashGroupsDoc.activeGroupId
    );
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
    const gSum: string = diff.clashGroupDeltaSummary !== undefined ? diff.clashGroupDeltaSummary : '';
    const gClr: string = diff.clashGroupsCleared === true ? '1' : '0';
    const gActRem: string = diff.activeClashGroupRemoved === true ? '1' : '0';
    return `${diff.sourceId}|a=${diff.addedCount}|u=${diff.updatedCount}|r=${diff.removedCount}|selRem=${diff.selectedProfileWillBeRemoved ? '1' : '0'}|rem=${removed.join(',')}|aff=${affected.join(',')}|apps=${apps.join(',')}|gClr=${gClr}|gActRem=${gActRem}|gSum=${gSum}`;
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
      const groupDiff: ClashGroupRefreshDiff = this.computeClashGroupRefreshPreview(
        sourceId,
        subName,
        fetched.bodyText,
        parsed.candidates
      );
      if (groupDiff.hasGroupDelta) {
        diff.clashGroupDeltaSummary = groupDiff.summaryZh;
        diff.clashGroupsCleared = groupDiff.groupsCleared;
        diff.activeClashGroupRemoved = groupDiff.activeGroupRemoved;
      }
      const hasNodeDelta: boolean = diff.addedCount > 0 || diff.updatedCount > 0 || diff.removedCount > 0;
      if (!hasNodeDelta && !groupDiff.hasGroupDelta) {
        this.profileStore.updateSubscriptionMetadataOnly(sourceId, fetched.quotaInfo, Date.now());
        this.refreshProfilesView();
        // Same nodes, but the groups in the file may have changed.
        this.saveClashGroupsFromCandidates(parsed.clashGroupModel, parsed.candidates, sourceId);
        this.profileBannerText = fetched.quotaInfo !== undefined
          ? `订阅「${subName}」节点与策略组均无变化，已独立更新有效流量与到期信息。`
          : `订阅「${subName}」已是最新，无需改动节点或策略组配置。`;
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
        quotaInfo: fetched.quotaInfo,
        rawClashYaml: fetched.bodyText,
        clashGroupDiff: groupDiff,
        clashGroupModel: parsed.clashGroupModel
      };
      this.pendingRefreshDiff = diff;
      this.pendingRefreshAffectedApps = affectedApps;
      this.pendingRefreshFromAutoCheck = false;
      this.profileBannerText = hasNodeDelta
        ? `已获取订阅更新预览（+${diff.addedCount} / ~${diff.updatedCount} / -${diff.removedCount}${groupDiff.hasGroupDelta ? '，含 Clash 策略组变更' : ''}），请确认后再提交。`
        : `已检测到订阅「${subName}」仅 Clash 策略组发生变更（${groupDiff.summaryZh}），请确认后再提交。`;
      this.profileBannerIsError = groupDiff.activeGroupRemoved;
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
    const liveGroupDiff: ClashGroupRefreshDiff = this.computeClashGroupRefreshPreview(
      pending.sourceId,
      pending.subName,
      pending.rawClashYaml !== undefined ? pending.rawClashYaml : '',
      pending.candidates
    );
    if (liveGroupDiff.hasGroupDelta) {
      liveDiff.clashGroupDeltaSummary = liveGroupDiff.summaryZh;
      liveDiff.clashGroupsCleared = liveGroupDiff.groupsCleared;
      liveDiff.activeClashGroupRemoved = liveGroupDiff.activeGroupRemoved;
    }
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
        quotaInfo: pending.quotaInfo,
        rawClashYaml: pending.rawClashYaml,
        clashGroupDiff: liveGroupDiff,
        clashGroupModel: pending.clashGroupModel
      };
      this.pendingRefreshDiff = liveDiff;
      this.pendingRefreshAffectedApps = liveAffectedApps;
      this.profileBannerText = '当前活动节点、订阅成员、策略组或应用指定绑定在预览后已变化，已为您刷新最新差异预览，请重新核对后确认。';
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
    const activeGroupRemovedPlanned: boolean = pending.diff.activeClashGroupRemoved === true ||
      (pending.clashGroupDiff !== undefined && pending.clashGroupDiff.activeGroupRemoved === true);
    if (
      (affectsRunningSessionNode || pending.diff.selectedProfileWillBeRemoved || pinnedRemovedBefore.length > 0 || activeGroupRemovedPlanned) &&
      this.isConnectionStateBusyForProfileMutation(this.connState)
    ) {
      const stopped: boolean = await this.ensureSessionStoppedBeforeDelete();
      if (!stopped) {
        this.profileBannerText = activeGroupRemovedPlanned
          ? '当前已启用的主路由 Clash 策略组将被此次更新移除，但未能确认停止会话，已取消更新并保留原配置。'
          : '当前活动节点或应用指定节点将被此次更新移除/改写，但未能确认停止会话，已取消更新并保留原配置。';
        this.profileBannerIsError = true;
        return;
      }
      // Re-verify ALL invariants AGAIN after awaiting async session stop
      if (!this.revalidatePendingSubscriptionRefresh(pending)) {
        return;
      }
    }
    const hasNodeDelta: boolean = pending.diff.addedCount > 0 || pending.diff.updatedCount > 0 || pending.diff.removedCount > 0;
    if (!hasNodeDelta) {
      const refreshBody: string = pending.rawClashYaml !== undefined ? pending.rawClashYaml : '';
      const groupSync: ClashGroupSyncResult = this.syncClashGroupsFromYaml(pending.sourceId, pending.subName, refreshBody);
      if (!groupSync.ok) {
        this.profileBannerText = `策略组未更新${groupSync.note} 已保留预览，可再次确认。`;
        this.profileBannerIsError = true;
        return;
      }
      const metadataSaved: boolean = this.profileStore.updateSubscriptionMetadataOnly(pending.sourceId, pending.quotaInfo, Date.now());
      if (this.pendingRefreshPayload !== null && this.pendingRefreshPayload.previewToken === pending.previewToken) {
        this.clearPendingSubscriptionRefresh();
      }
      this.refreshProfilesView();
      const activeWarn: string = activeGroupRemovedPlanned
        ? ' 原启用的主路由策略组已移除，已切回单节点模式，请重新确认出口后再连接。'
        : '';
      const metadataWarn: string = metadataSaved ? '' : ' 订阅用量和检查时间未能保存，请稍后刷新。';
      this.profileBannerText = `订阅「${pending.subName}」策略组已同步更新${groupSync.note}${activeWarn}${metadataWarn}`;
      this.profileBannerIsError = activeGroupRemovedPlanned || !metadataSaved;
      return;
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
      // Subscription update: group members follow the new nodes; picks and decisions that still fit stay.
      this.refreshProfilesView();
      this.saveClashGroupsFromCandidates(pending.clashGroupModel, pending.candidates, pending.sourceId);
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
      if (removedIds.length > 0 && this.controller !== null) {
        this.controller.clearRetainedSessionContextForDeletedProfiles(removedIds, false);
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
    if (res.ok) {
      const refreshBody: string = pending.rawClashYaml !== undefined ? pending.rawClashYaml : '';
      const groupSync: ClashGroupSyncResult = this.syncClashGroupsFromYaml(pending.sourceId, pending.subName, refreshBody);
      if (groupSync.ok) {
        clearedNote = `${clearedNote}${groupSync.note}`;
      } else {
        cleanupWarning = `${cleanupWarning} 策略组未更新${groupSync.note} 请重新刷新订阅。`;
      }
    }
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

  private subscriptionIntervalLabel(hours: number): string {
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (hours >= 168 && hours % 24 === 0) {
      return LocaleManager.fillCount(bundle.subCheckIntervalDays, hours / 24);
    }
    return LocaleManager.fillCount(bundle.subCheckIntervalHours, hours);
  }

  // Failure back-offs live only in the coordinator's memory; mirror them for the profiles page.
  private refreshSubscriptionBackoffState(): void {
    const entries: Array<SubscriptionBackoffEntry> = [];
    for (let i = 0; i < this.subscriptions.length; i++) {
      const until: number = this.autoRefreshCoordinator.getBackoffUntilMs(this.subscriptions[i].sourceId);
      if (until > 0) {
        entries.push({ sourceId: this.subscriptions[i].sourceId, backoffUntilMs: until });
      }
    }
    this.subscriptionBackoffUntil = entries;
  }

  // Shows what was really stored. "No saved address" and "could not write" are different problems
  // with different remedies, so they get different messages.
  private reportSubscriptionCheckSave(res: SubscriptionAutoRefreshSaveResult): void {
    const bundle: LocalizedStringsBundle = this.getLocalizedBundle();
    if (res.ok) {
      this.profileBannerText = res.enabled
        ? LocaleManager.fillTemplate(bundle.subCheckSaved, ['interval'], [this.subscriptionIntervalLabel(res.intervalHours)])
        : bundle.subCheckTurnedOff;
      this.profileBannerIsError = false;
      return;
    }
    this.profileBannerText = res.errorCode === 'ERR_SUB_URL_NOT_SAVED'
      ? bundle.subCheckNeedsSavedUrl
      : bundle.subCheckSaveFailed;
    this.profileBannerIsError = true;
  }

  private handleToggleSubscriptionAutoRefresh(sourceId: string, enabled: boolean): void {
    if (this.profileStore === null) {
      return;
    }
    // The interval already chosen is kept; the store rolls everything back when the save fails.
    const res: SubscriptionAutoRefreshSaveResult = this.profileStore.setSubscriptionAutoRefreshDetailed(sourceId, enabled);
    if (
      res.ok &&
      !enabled &&
      this.pendingRefreshFromAutoCheck &&
      this.pendingRefreshPayload !== null &&
      this.pendingRefreshPayload.sourceId === sourceId
    ) {
      this.clearPendingSubscriptionRefresh();
    }
    this.refreshProfilesView();
    this.reportSubscriptionCheckSave(res);
  }

  private handleSetSubscriptionCheckInterval(sourceId: string, intervalHours: number): void {
    if (this.profileStore === null) {
      return;
    }
    const meta: StoredSubscriptionMeta | null = this.profileStore.getSubscriptionMeta(sourceId);
    if (meta === null) {
      return;
    }
    // Changing the interval never flips the switch.
    const res: SubscriptionAutoRefreshSaveResult = this.profileStore.setSubscriptionAutoRefreshDetailed(
      sourceId,
      meta.autoRefreshEnabled === true,
      intervalHours
    );
    this.refreshProfilesView();
    this.reportSubscriptionCheckSave(res);
  }

  private async checkDueSubscriptionsInForeground(): Promise<void> {
    if (this.withdrawing) {
      return;
    }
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
        const autoGroupDiff: ClashGroupRefreshDiff = this.computeClashGroupRefreshPreview(
          nextDue.sourceId,
          nextDue.sourceName,
          fetched.bodyText,
          parsed.candidates
        );
        if (autoGroupDiff.hasGroupDelta) {
          diff.clashGroupDeltaSummary = autoGroupDiff.summaryZh;
          diff.clashGroupsCleared = autoGroupDiff.groupsCleared;
          diff.activeClashGroupRemoved = autoGroupDiff.activeGroupRemoved;
        }
        const affectedApps: Array<string> = this.splitStore !== null && diff.affectedProfileIds.length > 0
          ? this.splitStore.getAppsReferencingProfiles(diff.affectedProfileIds)
          : [];
        const impact = SubscriptionAutoRefreshCoordinator.assessDiffImpact(diff, affectedApps);
        if (!impact.requiresUserConfirmation && !autoGroupDiff.hasGroupDelta) {
          // Persist real successful check timestamp + updated valid quota/expiry metadata so this
          // unchanged source will NOT repeat on the next foreground check or starve other sources!
          this.profileStore.updateSubscriptionMetadataOnly(nextDue.sourceId, fetched.quotaInfo, Date.now());
          this.refreshProfilesView();
          this.saveClashGroupsFromCandidates(parsed.clashGroupModel, parsed.candidates, nextDue.sourceId);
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
          quotaInfo: fetched.quotaInfo,
          rawClashYaml: fetched.bodyText,
          clashGroupDiff: autoGroupDiff,
          clashGroupModel: parsed.clashGroupModel
        };
        this.pendingRefreshDiff = diff;
        this.pendingRefreshAffectedApps = affectedApps;
        this.pendingRefreshFromAutoCheck = true;
        this.profileBannerText = autoGroupDiff.hasGroupDelta && !impact.requiresUserConfirmation
          ? `前台检测到订阅「${nextDue.sourceName}」Clash 策略组有变更（${autoGroupDiff.summaryZh}），请在配置页确认后再应用。`
          : `前台检测到订阅「${nextDue.sourceName}」有更新（+${diff.addedCount} / ~${diff.updatedCount} / -${diff.removedCount}），请在配置页确认差异后再应用。`;
        this.profileBannerIsError = autoGroupDiff.activeGroupRemoved;
        break;
      }
    } finally {
      this.isFetchingSubscription = false;
      // A failed check starts a back-off; show it instead of a next-check time that will not happen.
      this.refreshSubscriptionBackoffState();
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
      this.settingsFeedbackIsError = false;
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
        this.settingsFeedbackIsError = true;
        return;
      }
      this.backupRestorePreview = preview;
      this.backupStatusText = `已读取「${readRes.displayFileName}」：${preview.summaryZh}`;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = preview.summaryZh;
      this.settingsFeedbackIsError = false;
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
      this.settingsFeedbackIsError = true;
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
        this.settingsFeedbackIsError = true;
        return;
      }
      this.backupRestorePreview = preview;
      this.backupStatusText = preview.summaryZh;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = preview.summaryZh;
      this.settingsFeedbackIsError = false;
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
    const liveStateBefore: ConnectionState =
      this.controller !== null && typeof this.controller.getStateSnapshot === 'function'
        ? this.controller.getStateSnapshot().state
        : this.connState;
    const wasSessionActive: boolean = liveStateBefore === ConnectionState.CONNECTED ||
      liveStateBefore === ConnectionState.CONNECTING ||
      liveStateBefore === ConnectionState.RETRYING;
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
      this.settingsFeedbackIsError = true;
      return;
    }
    if (!res.ok && res.errorCode === 'ERR_BACKUP_REBIND_TARGET_INVALID') {
      this.backupStatusText = res.errorMessage;
      this.backupStatusIsError = true;
      this.settingsFeedbackText = res.errorMessage;
      this.settingsFeedbackIsError = true;
      return;
    }
    this.backupRestorePreview = null;
    if (res.ok) {
      const restoredSettings: AppSettingsDocument = settingsStore.getSnapshot();
      const restoredSplit: SplitEditableSnapshot = splitStore.captureEditableSnapshot();
      if (this.controller !== null) {
        this.controller.bumpConfigRevision();
      }
      // Reapply all immediate runtime preferences (allowBackgroundRun, lowPower, autoReconnect,
      // theme, locale, notification, desktop widgets) WITHOUT auto-disconnecting or auto-confirming scope.
      this.applySettingsSnapshotToRuntime(restoredSettings, true);
      const splitChangedDuringActive: boolean = wasSessionActive &&
        (JSON.stringify(priorSplit) !== JSON.stringify(restoredSplit));
      const effectiveHasPendingSplit: boolean = this.scopeSyncStatus.hasPendingChanges || splitChangedDuringActive;
      const syncPlan: RestoreRuntimeSyncPlan = AppSettingsStore.analyzeRestoreRuntimeSync(
        priorSettings,
        restoredSettings,
        wasSessionActive,
        effectiveHasPendingSplit,
        this.splitResolution.requiresScopeConfirmation
      );
      const liveStateAfter: ConnectionState =
        this.controller !== null && typeof this.controller.getStateSnapshot === 'function'
          ? this.controller.getStateSnapshot().state
          : this.connState;
      const stoppedRetryNote: string =
        liveStateBefore === ConnectionState.RETRYING && liveStateAfter === ConnectionState.FAILED
          ? '（恢复的设置关闭了自动重连，当前重试已停止）'
          : '';
      this.pendingRestoreReconnectNotice = syncPlan.reconnectNoticeZh;
      const finalSummary: string = syncPlan.reconnectNoticeZh.length > 0
        ? `${res.summaryZh}${stoppedRetryNote} ${syncPlan.reconnectNoticeZh}`
        : `${res.summaryZh}${stoppedRetryNote}`;
      this.backupStatusText = finalSummary;
      this.backupStatusIsError = false;
      this.settingsFeedbackText = finalSummary;
      this.settingsFeedbackIsError = false;
    } else {
      // Failure / rollback MUST also resync theme, locale, controller runtime prefs, notification & widgets!
      const rolledBackSettings: AppSettingsDocument = settingsStore.getSnapshot();
      this.applySettingsSnapshotToRuntime(rolledBackSettings, true);
      this.backupStatusText = res.rollbackPartialFailure
        ? `警告：${res.errorMessage}`
        : res.errorMessage;
      this.backupStatusIsError = true;
      this.settingsFeedbackText = this.backupStatusText;
      this.settingsFeedbackIsError = true;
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

    const verifyEpoch: number = this.controller.getVerifyEpoch();
    const ev: EndToEndEvidence = await this.controller.runAuthorizedEndToEndVerify(
      'https://www.gstatic.com/generate_204',
      true,
      targetProfileId,
      false
    );
    if (
      this.controller !== null && verifyEpoch === this.controller.getVerifyEpoch() &&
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
      this.splitShowAdvancedPage = true;
      this.activeTab = 2;
      this.refreshSplitView();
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
        this.cancelActiveSmartNodeSelection('left_profiles_tab');
      }
      this.subPage = 'none';
      this.splitShowAdvancedPage = false;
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
        this.settingsFeedbackIsError = false;
        this.failoverFeedbackText = '';
        this.failoverFeedbackIsError = false;
        this.refreshNodeFailoverLists();
        this.syncRuntimeAndRefreshUi();
      }
      this.ensureForegroundDisplayTimerState();
    })
  }

  private confirmWithdrawal(): void {
    const lang: ResolvedAppLocale = this.getResolvedLocale();
    this.getUIContext().showAlertDialog({
      title: privacyLabel(lang, '撤回同意？', '撤回同意？', 'Withdraw consent?'),
      message: privacyLabel(lang, '将断开 LinkFlow，停止应用匹配和自动任务。已保存的节点、订阅、设置和记录将保留。再次同意后才能继续使用。',
        '將中斷 LinkFlow，停止應用程式比對及自動工作。已儲存的節點、訂閱、設定和記錄會保留。再次同意後才能繼續使用。',
        'Disconnect LinkFlow and stop app matching and automatic tasks. Saved profiles, subscriptions, settings and history will remain on this device.'),
      autoCancel: true,
      primaryButton: { value: privacyLabel(lang, '取消', '取消', 'Cancel'), action: () => {} },
      secondaryButton: {
        value: privacyLabel(lang, '撤回同意', '撤回同意', 'Withdraw consent'),
        action: () => { void this.withdrawConsent(); }
      }
    });
  }

  private async withdrawConsent(): Promise<void> {
    if (this.withdrawing) {
      return;
    }
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (!PrivacyConsent.setAccepted(ctx, false)) {
      this.getUIContext().showAlertDialog({
        message: privacyLabel(this.getResolvedLocale(), '未能保存撤回操作，请重试或在系统设置中清除应用数据。清除会删除节点。',
          '撤回失敗，請重試。清除應用程式資料會刪除節點。', 'Withdrawal failed. Please try again. Clearing app data erases saved nodes.'),
        confirm: { value: 'OK', action: () => {} }
      });
      return;
    }
    this.withdrawing = true;
    this.uiVisible = false;
    this.stopForegroundDisplayTimer();
    this.autoRefreshCoordinator.cancelAll();
    SubscriptionFetchService.cancelForPrivacy();
    RulePackUpdateFetchService.cancelForPrivacy();
    HarmonyAppVisibilityService.cancelPendingRefresh();
    this.cancelActiveBatchLatencyTest('privacy_revoked');
    this.cancelAnyInFlightSwitch('privacy_revoked');
    this.nodeFailoverPolicy.onUserStopped(Date.now());
    this.clearDiagnosticPreview();
    EntryAbility.refreshPrivacyConsent();
    const ctrl: ConnectionController | null = this.controller;
    const svc: SystemProbeService | null = this.probeService;
    let confirmed: boolean = false;
    if (ctrl !== null && svc !== null) {
      ctrl.setOnStatePushHook(null);
      ctrl.setAutoReconnectEnabled(false);
      let timer: number = -1;
      try {
        const limit = new Promise<ConnectionStateSnapshot>((_resolve, reject) => {
          timer = setTimeout(() => reject(new Error('stop_timeout')), 8000);
        });
        await Promise.race([ctrl.safeResetUnverifiedSession('privacy_revoked'), limit]);
        confirmed = svc.getLastOsVpnCheck() === SystemVpnActiveCheck.NO_VPN;
      } catch (_err) {
        confirmed = false;
      } finally {
        if (timer >= 0) {
          clearTimeout(timer);
        }
      }
    }
    this.onRevoked(confirmed);
  }

  // The diagnostics page's routing card, read from the latest core metrics only when the page opens or is
  // refreshed: no timer, and no extra sample requested from the extension. Empty unless the core routes
  // each flow by name (mini-box smart routing, which is not offered yet).
  private refreshDiagRoutingDecisions(): void {
    this.diagRoutingDecisions = RoutingDecisionPresenter.fromTelemetry(
      this.controller !== null ? this.controller.getTelemetrySnapshot() : null,
      this.getLocalizedBundle()
    );
  }

  build() {
    Stack() {
      Column() {
        this.clientContent()
      }.width('100%').height('100%').visibility(
        this.withdrawing || this.documentPage !== 'none' ? Visibility.Hidden : Visibility.Visible)
      if (this.withdrawing) {
        Text(privacyLabel(this.getResolvedLocale(), '正在断开连接…', '正在中斷連線…', 'Disconnecting…'))
          .width('100%').height('100%').textAlign(TextAlign.Center).hitTestBehavior(HitTestMode.Block)
          .backgroundColor(this.palette().bgCanvas).fontColor(this.palette().textPrimary)
      } else if (this.documentPage !== 'none') {
        PrivacyDocument({
          page: this.documentPage, themeMode: this.resolvedThemeMode(), locale: this.getResolvedLocale(),
          onClose: () => { this.documentPage = 'none'; }
        })
      }
    }.width('100%').height('100%')
  }

  @Builder
  private clientContent() {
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
            exportStatus: this.diagExportStatus,
            exportMessage: this.diagExportMessage,
            exportedPreviewJson: this.exportedPreviewJson,
            exportPreviewTruncated: this.diagExportPreviewTruncated,
            ipv6CoverageNote: this.ipv6CoverageNote,
            routingDecisions: this.diagRoutingDecisions,
            onBack: () => {
              this.subPage = 'none';
            },
            onRefreshLogs: () => {
              if (this.probeService !== null) {
                this.logEvents = this.probeService.readEvents();
              }
              this.refreshDiagRoutingDecisions();
            },
            onExportAnonymous: () => {
              void this.exportDiagnosticsReport();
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
              this.splitShowAdvancedPage = this.splitResolution.requiresScopeConfirmation ||
                this.pendingChangePreview.hasPendingChanges || !this.splitResolution.valid;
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
              this.refreshDiagRoutingDecisions();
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
            allSavedProfiles: this.allSavedNodes,
            subscriptions: this.subscriptions,
            subscriptionBackoffUntil: this.subscriptionBackoffUntil,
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
            smartPickRunning: this.smartPickRunning,
            smartPickProgressText: this.smartPickProgressText,
            failoverPinned: this.failoverSettings.pinned,
            pendingRefreshDiff: this.pendingRefreshDiff,
            pendingRefreshAffectedApps: this.pendingRefreshAffectedApps,
            statusBannerText: this.profileBannerText,
            statusBannerIsError: this.profileBannerIsError,
            existingDedupHashes: this.existingDedupHashes,
            existingDirectDomains: this.existingDirectDomainsUi,
            existingProxyDomains: this.existingProxyDomainsUi,
            existingDirectExactDomains: this.existingDirectExactDomainsUi,
            existingProxyExactDomains: this.existingProxyExactDomainsUi,
            clashGroupsDoc: this.clashGroupsDoc,
            clashGroupDedicatedConflictNote: this.clashGroupDedicatedConflictNote,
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
              if (this.profileStore !== null) {
                const ok: boolean = this.profileStore.toggleFavorite(profileId);
                this.refreshProfilesView();
                if (!ok) {
                  this.profileBannerText = this.getLocalizedBundle().splitFavSaveFailed;
                  this.profileBannerIsError = true;
                }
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
            onSmartPickFastestNode: () => {
              void this.handleSmartPickFastestNode();
            },
            onCancelSmartPickFastestNode: () => {
              this.cancelActiveSmartNodeSelection('user_cancelled');
            },
            onStartSmartPick: (profileIds: Array<string>, scopeLabel: string) => {
              void this.handleStartSmartPick(profileIds, scopeLabel);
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
            onSetSubscriptionCheckInterval: (sourceId: string, intervalHours: number) => {
              this.handleSetSubscriptionCheckInterval(sourceId, intervalHours);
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
            onRequestImportFile: (
              onResult: (res: ProfileFileReadResult) => void
            ) => {
              void this.handleProfileFileImportRequest(onResult);
            },
            onCommitParsedCandidates: (
              candidates: Array<ParsedProfileCandidate>,
              sourceKind: ImportSourceKind,
              clashRules?: ClashRuleCommitPayload,
              clashYamlText?: string,
              clashGroups?: ClashGroupModelResult
            ): boolean => {
              return this.handleCommitCandidates(candidates, sourceKind, clashRules, clashYamlText, clashGroups);
            },
            clashGroupRows: this.clashGroupRows,
            onClashGroupPick: (sourceId: string, groupName: string, profileId: string) => {
              void this.handleClashGroupPick(sourceId, groupName, profileId);
            },
            onClashGroupSmartPick: (sourceId: string, groupName: string) => {
              this.handleClashGroupSmartPick(sourceId, groupName);
            },
            onClashGroupUseAsFailover: (sourceId: string, groupName: string) => {
              this.handleClashGroupUseAsFailover(sourceId, groupName);
            },
            onClashGroupDecide: (sourceId: string, groupName: string, decision: string) => {
              this.handleClashGroupDecide(sourceId, groupName, decision);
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
              clashRules?: ClashRuleCommitPayload,
              clashYamlText?: string,
              clashGroups?: ClashGroupModelResult
            ): boolean => {
              return this.handleCommitSubscription(subName, httpsUrl, saveUrlForRefresh, candidates, quotaInfo, clashRules, clashYamlText, clashGroups);
            },
            onSelectClashGroupMember: (sourceId: string, groupId: string, memberKey: string) => {
              this.handleSelectClashGroupMember(sourceId, groupId, memberKey);
            },
            onToggleActiveClashGroup: (sourceId: string, groupId: string) => {
              this.handleToggleActiveClashGroup(sourceId, groupId);
            },
            onToggleAllowClashUrlTest: (enabled: boolean) => {
              this.handleToggleAllowClashUrlTest(enabled);
            }
          })
        } else if (this.activeTab === 2) {
          SplitTunnelTabView({
            themeMode: this.resolvedThemeMode(),
            locale: this.getResolvedLocale(),
            layoutMetrics: this.layoutMetrics,
            showAdvancedPage: this.splitShowAdvancedPage,
            simpleRoutingBusy: this.isSimpleRoutingBusy(),
            onRequestSimpleSmart: (enable: boolean) => {
              this.requestSimpleSmart(enable);
            },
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
            favoriteAppIds: this.splitFavoriteAppIds,
            favoriteApps: this.splitFavoriteApps,
            availableNodes: this.allSavedNodes,
            nodeSubscriptions: this.subscriptions,
            primaryProfileId: this.selectedProfileId,
            draftClashGroupId: this.clashGroupsDoc.activeGroupId,
            draftClashGroupName: this.getActiveClashRoutingGroupRecord()?.name ?? '',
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
            rulePackImporting: this.rulePackImporting,
            pendingRulePackPreview: this.pendingRulePackPreview,
            rulePackFeedbackText: this.rulePackFeedbackText,
            rulePackFeedbackIsError: this.rulePackFeedbackIsError,
            rulePackPublishers: this.rulePackPublishers,
            rulePackPreviewLines: this.rulePackPreviewLines,
            rulePackPreviewReady: this.rulePackPreviewReady,
            rulePackBusy: this.rulePackBusy,
            rulePackUpdateMessage: this.rulePackUpdateMessage,
            rulePackUpdateMessageIsError: this.rulePackUpdateMessageIsError,
            rulePackSessionActive: this.isConnectionStateBusyForProfileMutation(this.connState),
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
            presetMembershipVerified: this.presetMembershipVerified,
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
            onImportLocalRulePack: () => {
              void this.handleImportLocalRulePack();
            },
            onConfirmRulePackUpdate: () => {
              this.handleConfirmRulePackUpdate();
            },
            onCancelRulePackPreview: () => {
              this.pendingRulePackPreview = null;
              this.rulePackFeedbackText = this.getLocalizedBundle().rulePackImportCancelled;
              this.rulePackFeedbackIsError = false;
            },
            onRollbackRulePack: () => {
              this.handleApplyRulePackMutation('rollback');
            },
            onResetRulePackBaseline: () => {
              this.handleApplyRulePackMutation('baseline');
            },
            onImportRulePackFile: () => {
              void this.handleImportRulePackFile();
            },
            onCheckRulePackUpdate: (keyId: string) => {
              void this.handleCheckRulePackUpdate(keyId);
            },
            onApplyRulePackPreview: () => {
              this.handleApplyRulePackPreview();
            },
            onDiscardRulePackPreview: () => {
              this.handleDiscardRulePackPreview();
            },
            onAddRulePackPublisher: (name: string, algorithm: string, publicKeyBase64: string, updateUrl: string) => {
              this.handleAddRulePackPublisher(name, algorithm, publicKeyBase64, updateUrl);
            },
            onRemoveRulePackPublisher: (keyId: string) => {
              this.handleRemoveRulePackPublisher(keyId);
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
            onToggleFavoriteApp: (stableId: string) => {
              if (this.splitStore === null) {
                return;
              }
              // Only the favorites list changes. A failed save is rolled back by the store, so the
              // refreshed list always shows what is really stored.
              const favRes: AppFavoriteToggleResult = this.splitStore.toggleFavoriteDetailed(stableId);
              if (!favRes.ok) {
                this.splitFeedbackText = this.getLocalizedBundle().splitFavSaveFailed;
                this.splitFeedbackError = true;
              }
              this.splitFavoriteAppIds = this.splitStore.getFavoriteAppIds();
              this.splitFavoriteApps = this.splitStore.getFavoriteCatalogApps();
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
            useMiniBox: this.settingsSnap.useMiniBox === true,
            coreSelectionHint: this.coreSelectionHint,
            automaticCore: this.settingsSnap.automaticCore === true,
            onCoreChoice: (mini: boolean, automatic: boolean) => this.chooseNetworkCore(mini, automatic),
            onReadPrivacy: (page: PrivacyPage) => { this.documentPage = page; },
            onWithdrawConsent: () => this.confirmWithdrawal(),
            allowBackgroundRun: this.settingsSnap.allowBackgroundRun,
            backgroundKeepEnabled: this.settingsSnap.backgroundKeepEnabled !== false,
            backgroundKeepQuiet: this.settingsSnap.backgroundKeepQuiet === true,
            backgroundKeepStatusText: this.backgroundKeepStatusText,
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
            settingsFeedbackIsError: this.settingsFeedbackIsError,
            backupBusy: this.backupBusy,
            backupExportSummaryText: this.backupExportSummaryText,
            backupStatusText: this.backupStatusText,
            backupStatusIsError: this.backupStatusIsError,
            pendingRestoreReconnectNotice: this.pendingRestoreReconnectNotice,
            backupRestorePreview: this.backupRestorePreview,
            availableNodes: this.allSavedNodes,
            failoverEnabled: this.failoverSettings.enabled,
            failoverPinned: this.failoverSettings.pinned,
            failoverCanEnable: this.failoverCanEnable,
            failoverDisabledReasonCode: this.failoverDisabledReasonCode,
            failoverCurrentPrimaryId: this.selectedProfileId,
            failoverSwitchSyncRev: this.failoverSwitchSyncRev,
            failoverPinSyncRev: this.failoverPinSyncRev,
            smartFastestOptIn: this.settingsSnap.smartFastestAutoOnManualConnect === true,
            smartFastestSyncRev: this.smartFastestSyncRev,
            ipv6DualStackEnabled: this.settingsSnap.ipv6DualStackEnabled === true,
            ipv6DualStackSyncRev: this.ipv6DualStackSyncRev,
            ipv6CoverageNote: this.ipv6TunnelCoverageText,
            failoverFeedbackText: this.failoverFeedbackText,
            failoverFeedbackIsError: this.failoverFeedbackIsError,
            failoverCandidateNodes: this.failoverCandidateNodes,
            failoverAddableNodes: this.failoverAddableNodes,
            failoverStatusText: this.failoverStatusText,
            failoverLastSwitchText: this.failoverLastSwitchText,
            failoverCurrentNodeText: this.failoverCurrentNodeText,
            onSetNodeFailoverEnabled: (enabled: boolean) => {
              if (this.nodeFailoverStore !== null) {
                const primaryId: string = this.profileStore !== null ? this.profileStore.getSelectedProfileId() : '';
                const allIds: Array<string> = this.allSavedNodes.map((m: StoredProfileMeta): string => m.profileId);
                this.applyNodeFailoverSave(
                  this.nodeFailoverStore.setEnabled(enabled, primaryId, allIds),
                  'switch'
                );
              }
            },
            onAddNodeFailoverCandidate: (profileId: string) => {
              if (this.nodeFailoverStore !== null) {
                const primaryId: string = this.profileStore !== null ? this.profileStore.getSelectedProfileId() : '';
                this.applyNodeFailoverSave(this.nodeFailoverStore.addCandidate(profileId, primaryId), 'list');
              }
            },
            onMoveNodeFailoverCandidate: (profileId: string, delta: number) => {
              if (this.nodeFailoverStore !== null) {
                this.applyNodeFailoverSave(this.nodeFailoverStore.moveCandidate(profileId, delta), 'list');
              }
            },
            onRemoveNodeFailoverCandidate: (profileId: string) => {
              if (this.nodeFailoverStore !== null) {
                const primaryId: string = this.profileStore !== null ? this.profileStore.getSelectedProfileId() : '';
                this.applyNodeFailoverSave(this.nodeFailoverStore.removeCandidate(profileId, primaryId), 'list');
              }
            },
            onSetNodeFailoverPinned: (pinned: boolean) => {
              if (this.nodeFailoverStore !== null) {
                this.applyNodeFailoverSave(this.nodeFailoverStore.setPinned(pinned), 'pin');
              }
            },
            onToggleSmartFastestOptIn: (enabled: boolean) => {
              this.handleToggleSmartFastestOptIn(enabled);
            },
            onToggleIpv6DualStack: (enabled: boolean) => {
              this.handleToggleIpv6DualStack(enabled);
            },
            onOpenProfilesTab: () => {
              this.subPage = 'none';
              this.activeTab = 1;
            },
            onToggleAllowBackground: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setAllowBackgroundRun(enabled);
              }
              if (this.controller !== null) {
                this.controller.setAllowBackgroundRun(enabled);
              }
              this.showBackgroundKeep();
            },
            onToggleBackgroundKeep: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setBackgroundKeepEnabled(enabled);
              }
              if (this.controller !== null) {
                this.controller.setBackgroundKeep(enabled, this.settingsSnap.backgroundKeepQuiet === true);
              }
              this.showBackgroundKeep();
            },
            onToggleBackgroundKeepQuiet: (enabled: boolean) => {
              if (this.settingsStore !== null) {
                this.settingsSnap = this.settingsStore.setBackgroundKeepQuiet(enabled);
              }
              if (this.controller !== null) {
                this.controller.setBackgroundKeep(this.settingsSnap.backgroundKeepEnabled !== false, enabled);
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
              this.showBackgroundKeep();
              this.updateQuickSurfaceStatusText(true);
              const label: string = pref === 'zh-Hant'
                ? '繁體中文'
                : (pref === 'en' ? 'English' : (pref === 'zh-Hans' ? '简体中文' : '跟随系统'));
              this.settingsFeedbackText = `显示语言已切换为「${label}」并已持久化保存。`;
              this.settingsFeedbackIsError = false;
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
              this.refreshDiagRoutingDecisions();
              this.subPage = 'diagnostics_log';
            },
            onExportAndPreviewDiagnostics: () => {
              if (this.probeService !== null) {
                this.logEvents = this.probeService.readEvents();
              }
              this.refreshDiagRoutingDecisions();
              // Same export as the diagnostics page; open that page first so the result is visible there.
              this.subPage = 'diagnostics_log';
              void this.exportDiagnosticsReport();
            },
            onClearTrafficHistory: () => {
              const ok: boolean = this.trafficStore !== null && this.trafficStore.clearHistory();
              this.refreshTrafficStatsView();
              this.historyClearFeedback(ok, '已清除流量与会话记录。', '已清除流量與連線記錄。', 'Traffic and session history cleared.');
            },
            onClearDiagnosticsLogs: () => {
              this.clearDiagnosticPreview();
              this.logEvents = [];
              const ok: boolean = this.probeService !== null && this.probeService.clearEvents();
              this.historyClearFeedback(ok, '已清除诊断日志和旧版报告副本。', '已清除診斷日誌和舊版報告副本。',
                'Diagnostic logs and legacy report copies cleared.');
            },
            onClearLatencyHistory: () => {
              this.cancelActiveSmartNodeSelection('history_cleared');
              this.cancelActiveBatchLatencyTest('history_cleared');
              this.controller?.invalidateInFlightVerification('history_cleared');
              const ok: boolean = this.profileStore !== null && this.profileStore.clearAllLatencyHistory();
              const qualityOk: boolean = this.nodeQualityStore !== null && this.nodeQualityStore.clearHistory();
              this.profileBannerText = '';
              this.refreshProfilesView();
              this.historyClearFeedback(ok && qualityOk, '已清除延迟记录和智能优选样本。', '已清除延遲記錄和智能優選樣本。',
                'Latency and smart selection history cleared.');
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

// Gate the entire component tree, including constructors and all page lifecycle callbacks.
@Entry
@Component
struct Index {
  private readonly lifecycle: ClientLifecycle = new ClientLifecycle();
  @State private accepted: boolean = false;
  @State private page: PrivacyPage = 'none';
  @State private warning: string = '';
  @StorageProp('systemIsDarkMode') private darkMode: boolean = true;
  @StorageProp('linkflowSystemLanguageTag') private language: string = 'zh-Hans-CN';

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private locale(): ResolvedAppLocale {
    return LocaleManager.resolveLocale('system', this.language);
  }

  aboutToAppear(): void {
    this.accepted = PrivacyConsent.isAccepted(this.ctx());
  }

  onPageShow(): void {
    this.lifecycle.visible = true;
    if (this.accepted && PrivacyConsent.isAccepted(this.ctx())) {
      this.lifecycle.show();
    } else if (this.accepted) {
      this.returnToNotice(false);
    }
  }

  onPageHide(): void {
    this.lifecycle.visible = false;
    if (this.accepted) {
      this.lifecycle.hide();
    }
  }

  onBackPress(): boolean {
    if (this.page !== 'none') {
      this.page = 'none';
      return true;
    }
    return this.accepted && this.lifecycle.back();
  }

  private agree(): void {
    if (this.accepted || this.page !== 'none') {
      return;
    }
    if (!PrivacyConsent.setAccepted(this.ctx(), true)) {
      this.warning = privacyLabel(this.locale(), '无法保存选择，请检查存储空间后重试。', '無法儲存選擇，請檢查儲存空間後重試。',
        'Could not save your choice. Check storage and try again.');
      return;
    }
    this.warning = '';
    EntryAbility.refreshPrivacyConsent();
    this.accepted = true;
  }

  private returnToNotice(stopped: boolean): void {
    this.lifecycle.detach();
    EntryAbility.applyThemePreference('system', this.darkMode);
    this.accepted = false;
    this.page = 'none';
    this.warning = stopped ? '' : privacyLabel(this.locale(),
      '请在系统设置中确认 LinkFlow 已断开，再重新连接。', '請在系統設定中確認 LinkFlow 已中斷，再重新連接。',
      'Check in system settings that LinkFlow has disconnected before reconnecting.');
  }

  build() {
    Stack() {
      if (this.accepted) {
        LinkFlowClient({
          lifecycle: this.lifecycle,
          onRevoked: (stopped: boolean) => this.returnToNotice(stopped)
        })
      } else {
        PrivacyNotice({
          themeMode: this.darkMode ? 'dark' : 'light',
          locale: this.locale(),
          warning: this.warning,
          onRead: (page: PrivacyPage) => { this.page = page; },
          onAccept: () => this.agree(),
          onExit: () => { void this.ctx().terminateSelf(); }
        }).visibility(this.page === 'none' ? Visibility.Visible : Visibility.Hidden)
        if (this.page !== 'none') {
          PrivacyDocument({
            page: this.page, themeMode: this.darkMode ? 'dark' : 'light', locale: this.locale(),
            onClose: () => { this.page = 'none'; }
          })
        }
      }
    }.width('100%').height('100%')
  }
}
