import {
  ConnectionState,
  DesiredVpnAction,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase,
  SystemVpnActiveCheck,
  VpnDestroyResult
} from '../common/ProbeModels';
import type {
  BackgroundKeepReport,
  BackgroundKeepView,
  BackgroundKeepWish,
  CommandEnqueueResult,
  ExtensionCoreMetrics,
  ExtensionRuntimeSnapshot,
  Ipv6TunnelCoverageState,
  KeepTrafficReport,
  PowerSnapshot,
  ProbeEvent,
  RuntimeCommandReceipt,
  RuntimePreferencePatch,
  RuntimePreferenceSnapshot,
  RuntimePreferenceWriteResult,
  UiRuntimeCommand,
  UiRuntimeCommandAction,
  UiVpnControlState,
  VpnProbeRequest,
  VpnProbeSnapshot,
  VpnProcessLinkReport
} from '../common/ProbeModels';
import { RuntimeCommandQueue } from '../common/RuntimeCommandQueue';
import { Sanitizer } from '../common/Sanitizer';
import { SystemDiagnosticsParser } from '../common/SystemDiagnosticsParser';
import type { ProcessEndNotice } from '../common/SystemDiagnosticsParser';
import { VpnEventProtocol } from '../common/VpnEventProtocol';
import { VpnStateReconciler } from '../common/VpnStateReconciler';
import type { CrossProcessStatePayload } from '../common/VpnEventProtocol';
import type { BackgroundKeepService } from '../services/BackgroundKeepService';
import { SystemProbeService } from '../services/SystemProbeService';
import { ActiveScopeReceiptTracker } from './ActiveScopeReceiptTracker';
import type { ActiveRuntimeScopeReceipt, ScopeSyncStatus } from './ActiveScopeReceiptTracker';
import { ConnectionStateMachine } from './ConnectionStateMachine';
import type { ConnectionStateSnapshot } from './ConnectionStateMachine';
import { ConnectionDiagnostics, RateLimitedProbeGate } from './ConnectionDiagnostics';
import type {
  E2EChannelEligibility,
  EndToEndEvidence,
  ExternalVerificationBaseline,
  HostAppEvidence,
  HostAppLifecycleState,
  LayeredConnectionEvidence,
  TunForwardingEvidence
} from './ConnectionDiagnostics';
import { ConnectionNotificationService } from './ConnectionNotificationService';
import type { NotificationPublishStatus } from './ConnectionNotificationService';
import { EndToEndProbeService } from './EndToEndProbeService';
import { NativeCoreAdapter } from './NativeCoreAdapter';
import type {
  NativeLibraryProbeResult,
  NativePhysicalNetResult
} from './NativeCoreAdapter';
import { NetworkEventCoalescer } from './NetworkEventCoalescer';
import type { CoalescedNetworkDecision, NetworkCallbackType } from './NetworkEventCoalescer';
import { PowerPolicyEngine } from './PowerPolicyEngine';
import type { PowerPolicyDecision } from './PowerPolicyEngine';
import { ProfileConfigManager } from './ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  BuiltSingBoxConfig,
  ClashCompiledGroupPlan,
  ConfigValidationResult,
  DnsPolicyConfig,
  ExtraOutboundProfileEntry,
  Ipv6SessionPlan,
  MiniBoxCandidateScope,
  MiniBoxRunPlan,
  PowerProfileMode,
  TunRuntimeConfig
} from './ProfileConfigManager';
import { ReconnectPolicy } from './ReconnectPolicy';
import type { PowerTuningRecommendation, RecoveryDirective } from './ReconnectPolicy';
import { RebuildGateCoordinator } from './RebuildGateCoordinator';
import type {
  ConfirmedRebuildSource,
  PendingConfirmedRebuild,
  RebuildGateDecision,
  RebuildPreStartGuards
} from './RebuildGateCoordinator';
import { ReattachVerificationCoordinator } from './ReattachVerificationCoordinator';
import type { ReattachCheckTickResult, ReattachTimeoutResult } from './ReattachVerificationCoordinator';
import { RetryScheduler } from './RetryScheduler';
import { RulePackManager } from './RulePackManager';
import { StopVerificationCoordinator } from './StopVerificationCoordinator';
import type { StopVerifyTickResult } from './StopVerificationCoordinator';
import { SystemEndReconnectPolicy } from './SystemEndReconnectPolicy';
import type { SystemEndReconnectReport, SystemEndSituation } from './SystemEndReconnectPolicy';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { SmartRoutingRules } from './SmartRoutingRules';
import type { ServiceGroupsDocument, ServiceOutboundAssignment, SmartRoutingSelection } from './SmartRoutingRules';
import type { AppServiceNodeBinding, EffectiveSplitResolution } from './SplitTunnelStore';
import { TelemetryMetrics } from './TelemetryMetrics';
import type { CoreRuntimeMetricsSnapshot, NodeFailoverReport, StabilityTelemetrySnapshot } from './TelemetryMetrics';
import { TrafficHistoryStore } from './TrafficHistoryStore';
import { TrafficRateTracker } from './TrafficRateTracker';
import type { TrafficRateSample } from './TrafficRateTracker';
import { VpnLossTracker } from './VpnLossTracker';
import type { VpnLossRecord } from './VpnLossTracker';

const CONNECT_WATCHDOG_TIMEOUT_MS: number = 45000;

/**
 * A start counts from the moment its control record is written. Until then, and that can take as long as the phone is offline,
 * all records and all that the system says about them are about the session before it.
 */
class UnwrittenStart {
  private found: string = '';

  public begin(record: UiVpnControlState): void {
    this.found = UnwrittenStart.keyOf(record);
  }

  public end(): void {
    this.found = '';
  }

  public isPending(record: UiVpnControlState): boolean {
    if (this.found !== UnwrittenStart.keyOf(record)) {
      this.found = '';
    }
    return this.found.length > 0;
  }

  private static keyOf(record: UiVpnControlState): string {
    return `${record.generation}|${record.requestId}`;
  }
}

export interface Stage2NativeProbeSummary {
  probedAtMs: number;
  coreProbe: NativeLibraryProbeResult;
  physicalNet: NativePhysicalNetResult;
}

export interface Stage2DiagnosticReport {
  reportVersion: string;
  generatedAtMs: number;
  stateSnapshot: ConnectionStateSnapshot;
  layeredEvidence: LayeredConnectionEvidence;
  trafficRate: TrafficRateSample;
  notificationStatus: NotificationPublishStatus;
  telemetry: StabilityTelemetrySnapshot;
  nativeProbe: Stage2NativeProbeSummary | null;
  vpnProcessLink?: VpnProcessLinkReport | null;
  backgroundKeepEnabled?: boolean;
  backgroundKeepQuiet?: boolean;
  backgroundKeep?: BackgroundKeepReport | null;
  keepTraffic?: KeepTrafficReport | null;
  reconnectAfterSystemEnd?: SystemEndReconnectReport | null;
  lastConfigSummary: string;
}

export interface AnonymousDiagnosticsExport {
  previewJson: string;
}

export interface FreshSnapshotWaitResult {
  ok: boolean;
  invalidated: boolean;
  timedOut: boolean;
  snapshot: ExtensionRuntimeSnapshot;
}

export interface ExternalVerificationStartResult {
  ok: boolean;
  status: 'BASELINE_READY' | 'VERIFY_SAMPLE_TIMEOUT' | 'VERIFY_INVALIDATED' | 'TUNNEL_FAILURE' | 'OFFLINE_PHYSICAL';
  baseline: ExternalVerificationBaseline | null;
  detail: string;
}

export interface PendingRecoveryCommandTrack {
  generation: number;
  ctrlGeneration: number;
  uiInstanceId: string;
  seq: number;
  action: 'TRIGGER_GRADED_RECOVERY';
  errStatus: string;
  summary: string;
  sentAtMs: number;
}

export interface DetailedRuntimeCommandResult {
  ok: boolean;
  rejectedReason: string;
  errorMessage: string;
  generation: number;
  uiInstanceId: string;
  seq: number;
  action: UiRuntimeCommandAction;
}

// The rule pack generation a session was built from: its service table and fixed-version rule files.
interface SessionRuleSource {
  generation: number;
  serviceGroups: ServiceGroupsDocument | undefined;
  cnDomainsPath: string;
  cnIpPath: string;
}

const RECOVERY_RECEIPT_TIMEOUT_MS: number = 8000;

export class ConnectionController {
  private readonly probeService: SystemProbeService;
  private readonly stateMachine: ConnectionStateMachine;
  private readonly reconnectPolicy: ReconnectPolicy;
  private readonly telemetry: TelemetryMetrics;
  private readonly notificationService: ConnectionNotificationService;
  private readonly probeGate: RateLimitedProbeGate;
  private readonly rateTracker: TrafficRateTracker;
  private readonly retryScheduler: RetryScheduler;
  private readonly connectWatchdog: RetryScheduler;
  private readonly stopVerifier: StopVerificationCoordinator;
  private readonly reattachVerifier: ReattachVerificationCoordinator;
  private readonly rebuildGate: RebuildGateCoordinator;
  private readonly uiNetCoalescer: NetworkEventCoalescer;
  private readonly activeScopeTracker: ActiveScopeReceiptTracker;
  private trafficHistoryStore: TrafficHistoryStore | null = null;
  private rulePackManager: RulePackManager | null = null;
  private onStatePushHook: (() => void) | null = null;

  private opChain: Promise<void> = Promise.resolve();
  private disposed: boolean = false;
  private activeCtrlGeneration: number = 0;
  private activeExtensionGeneration: number = 0;
  private activeRequestId: string = '';
  private activeStage2Mode: boolean = false;
  private sessionEstablishedInCurrentCtrlGen: boolean = false;
  private configRevision: number = 1;
  private verifyEpoch: number = 0;
  private externalVerifyEpoch: number = 0;
  private pendingMetricsWaiters: Array<() => void> = [];
  private pendingRecoveryCmd: PendingRecoveryCommandTrack | null = null;
  private pendingRecoveryTimeoutId: number = -1;
  private manuallyStoppedOrRevoked: boolean = false;
  private controlledRebuildStopActive: boolean = false;
  private controlledRebuildStopGen: number = 0;
  private controlledRebuildStopReqId: string = '';
  private lastStopProbeSnapshot: VpnProbeSnapshot | null = null;
  private lastFormalMode: boolean = false;
  private lastScopeExpansionConfirmed: boolean = false;
  private lastConfirmedScopeFingerprint: string = '';
  private lastRequestedScopeSummary: string = '';
  private lastSmartRouting: SmartRoutingSelection | null = null;
  private lastExtraOutbounds: Array<ExtraOutboundProfileEntry> = [];
  // The user's backups for a node, asked for when a connection starts.
  private backupSource: ((primaryProfileId: string) => Array<ExtraOutboundProfileEntry>) | null = null;
  // Those the session's document carries. Its recovery and rebuilds write the same document.
  private lastBackups: Array<ExtraOutboundProfileEntry> = [];
  // What the session's core last said of its nodes: it goes on with a backup by itself, also while this page is frozen.
  private nodeReport: NodeFailoverReport | null = null;
  // Reports of this extension generation and of those before it are about earlier sessions.
  private nodeReportAfter: number = 0;
  // The node in use, by its name in the document; '' is the one named first. A rebuild goes on with it, a new start does not.
  private nodeInUse: string = '';
  // The nodes the user allows now; null until the page has said so.
  private allowedNodeIds: Array<string> | null = null;
  private lastNodesSaid: string = '';
  private lastClashGroupPlan: ClashCompiledGroupPlan | null = null;
  // The rule pack generation the current session was built from; its recovery and rebuilds read the same.
  private sessionRuleSource: SessionRuleSource | null = null;
  // The core the current session runs on, fixed when it starts; its recovery and rebuilds keep it.
  private sessionUsesMiniBox: boolean = false;
  // A same-node rebuild gets a new controller generation, but keeps its original routing plan.
  private sessionPlanGeneration: number = 0;
  private lastServiceNodeBindings: Array<string> = [];
  private lastEnforceCatalogPresetBundlesOnly: boolean = false;
  private pendingStopReason: string = '';
  private lowPowerModeEnabled: boolean = true;
  private autoReconnectEnabled: boolean = true;
  private allowBackgroundRun: boolean = true;
  private backgroundKeepEnabled: boolean | undefined = undefined; // until setBackgroundKeep says what the user has chosen
  private backgroundKeepQuiet: boolean = false;
  /** What the VPN process has said of its traffic. */
  private keepTrafficMade: KeepTrafficReport | null = null;
  /** The long-running task of the page's process. The page attaches it. */
  private backgroundKeep: BackgroundKeepService | null = null;
  private activeProfileLabel: string = '';
  private lastNativeProbe: Stage2NativeProbeSummary | null = null;
  private lastConfigSummary: string = '尚未校验连接配置';
  private lastPowerMode: PowerProfileMode = 'normal';
  private userBaseMemLimitMb: number = 40;
  private lastMemLimitMb: number = 40;
  private allowFreeOsMemoryOnDrop: boolean = true;
  private lastSystemPowerMode: number = 600;
  private lastThermalLevel: number = 0;
  private lastPowerDecision: PowerPolicyDecision = PowerPolicyEngine.evaluate({
    isUiVisible: true,
    isScreenActive: true,
    systemPowerMode: 600,
    userLowPowerMode: true,
    thermalLevel: 0,
    hasActiveTraffic: false,
    isPhysicalNetworkAvailable: true,
    userBaseMemLimitMb: 40,
    allowFreeOsMemoryOnDrop: true
  });
  private lastPowerCommandSent: string = '';
  private lastPowerCommandSessionGen: number = 0;
  private lastPendingPrefsRevision: number = 0;
  private lastRuntimePrefWriteFailed: boolean = false;
  private lastRuntimePrefWriteError: string = '';
  private hostAppState: HostAppLifecycleState = 'FOREGROUND';
  private hostTransitionMs: number = Date.now();
  private uiVisible: boolean = true;
  private isScreenActive: boolean = true;
  private seenSysEventIds: Set<string> = new Set<string>();
  private cmdSeq: number = 0;
  private uiInstanceId: string = '';
  private reattachVerificationPending: boolean = false;
  private reattachVerificationTimedOut: boolean = false;
  private reattachTimeoutReasonCode: string = '';
  private reattachBaselineExtUpdatedAtMs: number = 0;
  private reattachBaselineGeneration: number = 0;
  private reattachVerificationNote: string = '';
  private lastSyncCmdMs: number = 0;
  private displayLocale: 'zh-Hans' | 'zh-Hant' | 'en' = 'zh-Hans';
  private lastConsumedMetricsMs: number = 0;
  private lastConsumedCoreSessionId: number = 0;
  private lastCounterEpochChanged: boolean = false;
  private hasConsumedCoreMetrics: boolean = false;
  private prevTunRxBytes: number = 0;
  private prevTunTxBytes: number = 0;
  private outageStartedMs: number = 0;
  private sessionStartedAtMs: number = 0;
  private recoveryInProgress: boolean = false;

  private lastProfile: AuthorizedOutboundProfile | null = null;
  private lastDnsPolicy: DnsPolicyConfig | null = null;
  private lastTunConfig: TunRuntimeConfig | null = null;
  private lastDefaultRoute: boolean = false;
  private lastDryRun: boolean = true;
  private lastRestartReason: string = '';
  private readonly vpnLoss: VpnLossTracker = new VpnLossTracker();
  /** Whether a VPN that the system ended for memory comes back by itself. The page makes the start, as it does for a tap. */
  public readonly systemEnd: SystemEndReconnectPolicy = new SystemEndReconnectPolicy();
  /** The system has turned down the last start, and LinkFlow was in the background. */
  private startRefusedBehind: boolean = false;
  private readonly unwrittenStart: UnwrittenStart = new UnwrittenStart();
  // The UI-side relaunch that is queued or running, if any (see executeAutoRecovery).
  // Refuse work queued before an explicit cancellation, even if the switch has since been re-enabled.
  private autoRecoveryRevision: number = 0;
  // Stop also cancels queued manual starts. Disabling automatic recovery alone does not.
  private startCancellationRevision: number = 0;
  private pendingAutoRecovery: Promise<ConnectionStateSnapshot> | null = null;

  private lastEndToEnd: EndToEndEvidence = {
    status: 'UNTESTED',
    latencyMs: 0,
    checkedAtMs: 0,
    usedDirectFallback: false,
    detail: '尚未触发端到端请求核验（仅靠 VPN/TUN 无法认定可联网）'
  };
  private externalVerifyBaseline: ExternalVerificationBaseline | null = null;

  public constructor(probeService: SystemProbeService) {
    this.probeService = probeService;
    this.stateMachine = new ConnectionStateMachine();
    this.reconnectPolicy = new ReconnectPolicy(5, 1500, 60000);
    this.telemetry = new TelemetryMetrics();
    this.notificationService = new ConnectionNotificationService(probeService.getSelfBundleName());
    this.probeGate = new RateLimitedProbeGate(30000, 300000);
    this.rateTracker = new TrafficRateTracker();
    this.retryScheduler = new RetryScheduler();
    this.connectWatchdog = new RetryScheduler();
    this.stopVerifier = new StopVerificationCoordinator();
    this.reattachVerifier = new ReattachVerificationCoordinator();
    this.rebuildGate = new RebuildGateCoordinator();
    this.uiNetCoalescer = new NetworkEventCoalescer();
    this.activeScopeTracker = new ActiveScopeReceiptTracker();

    const initExt: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const initVpn: VpnProbeSnapshot = this.probeService.readSnapshot();
    this.syncObservedExtensionGeneration(initVpn.generation, initExt.generation);

    this.probeService.setNetworkEventHook((eventType: string, netId: number, bearers: Array<string>) => {
      this.handleNetworkEvent(eventType, netId, bearers);
    });
    this.rearmExtensionCommonEvent();
  }

  public setOnStatePushHook(hook: (() => void) | null): void {
    this.onStatePushHook = hook;
  }

  public setLastExitSummary(summary: string): void {
    this.telemetry.setLastExitSummary(summary);
  }

  public saveAuthorizedProfileDraft(profile: AuthorizedOutboundProfile): boolean {
    return this.probeService.getBridge().saveLocalProfileDraft(JSON.stringify(profile));
  }

  public loadAuthorizedProfileDraft(): AuthorizedOutboundProfile {
    const raw: string | null = this.probeService.getBridge().loadLocalProfileDraft();
    if (raw === null || raw.length === 0) {
      return ProfileConfigManager.createEmptyTemplateProfile();
    }
    try {
      const parsed: AuthorizedOutboundProfile = JSON.parse(raw) as AuthorizedOutboundProfile;
      if (typeof parsed.server === 'string' && typeof parsed.serverPort === 'number') {
        return parsed;
      }
    } catch (_err) {
      // fall back to empty template
    }
    return ProfileConfigManager.createEmptyTemplateProfile();
  }

  public clearAuthorizedProfileDraft(): void {
    this.probeService.getBridge().clearLocalProfileDraft();
  }

  private miniBoxChoice: boolean = false;

  private automaticCore: boolean = false;
  private sessionAutomaticCore: boolean = false;
  private pendingCoreSelection: boolean = false;

  public hasPinnedMiniBox(): boolean {
    return this.sessionRuleSource !== null && this.sessionUsesMiniBox && !this.pendingCoreSelection;
  }

  public setMiniBoxChoice(enabled: boolean, automatic: boolean = false): void {
    const changed: boolean = this.miniBoxChoice !== enabled || this.automaticCore !== automatic;
    this.automaticCore = !enabled && automatic;
    this.miniBoxChoice = enabled;
    if (changed && !this.holdsSessionRuleFiles()) {
      // The user chose another core with nothing running: a later start that would repair the old session
      // (failover from idle keeps its blueprint) takes the new core, the one every pre-check used.
      this.sessionRuleSource = null;
    }
  }

  public getStateSnapshot(): ConnectionStateSnapshot {
    return this.stateMachine.getSnapshot();
  }

  public getTelemetrySnapshot(): StabilityTelemetrySnapshot {
    return this.telemetry.getSnapshot(Date.now());
  }

  public getLastNativeProbe(): Stage2NativeProbeSummary | null {
    return this.lastNativeProbe;
  }

  public getLastConfigSummary(): string {
    return this.lastConfigSummary;
  }

  public getNotificationStatus(): NotificationPublishStatus {
    return this.notificationService.getStatus();
  }

  public getLatestTrafficRate(): TrafficRateSample {
    const latest: TrafficRateSample = this.rateTracker.getLatest();
    const now: number = Date.now();
    const isStaleRate: boolean = latest.sampledAtMs > 0 &&
      now > latest.sampledAtMs &&
      (now - latest.sampledAtMs) > 15000;
    if (isStaleRate && (!this.isScreenActive || this.reattachVerificationPending)) {
      return {
        rxBytes: latest.rxBytes,
        txBytes: latest.txBytes,
        rxDeltaBytes: 0,
        txDeltaBytes: 0,
        rxRateBps: 0,
        txRateBps: 0,
        sampledAtMs: latest.sampledAtMs,
        coreSessionId: latest.coreSessionId,
        counterEpochChanged: latest.counterEpochChanged
      };
    }
    return latest;
  }

  public getLastEndToEndEvidence(): EndToEndEvidence {
    return this.lastEndToEnd;
  }

  public isPhysicalNetworkAvailable(): boolean {
    return this.reconnectPolicy.isNetworkAvailable();
  }

  public isReattachVerificationPending(): boolean {
    return this.reattachVerificationPending === true;
  }

  public isReattachVerificationTimedOut(): boolean {
    return this.reattachVerificationTimedOut === true;
  }

  public getReattachTimeoutReasonCode(): string {
    return this.reattachTimeoutReasonCode !== undefined ? this.reattachTimeoutReasonCode : '';
  }

  /** The session that ended without this app ending it, until a new one starts or the user stops. */
  public getVpnLoss(): VpnLossRecord | null {
    return this.vpnLoss?.current() ?? null;
  }

  /** The system has said that the process of the VPN this app still believes in has ended. */
  public isVpnEndTold(): boolean {
    return this.activeStage2Mode && this.vpnLoss?.isEndTold(this.sessionStartedAtMs ?? 0, Date.now()) === true;
  }

  /** What systemEnd decides from. */
  public getSystemEndSituation(): SystemEndSituation {
    return {
      state: this.stateMachine.getState(),
      hidden: !this.uiVisible,
      loss: this.getVpnLoss(),
      lost: this.vpnLoss?.lostSession() ?? null
    };
  }

  // An explicit stop also reaches the reconcile path. It is not a loss.
  private recordVpnLoss(desiredAction: DesiredVpnAction, now: number): void {
    if (this.manuallyStoppedOrRevoked || desiredAction === DesiredVpnAction.STOP ||
      this.vpnLoss?.recordLoss(this.sessionStartedAtMs ?? 0, now) !== true) {
      return;
    }
    const loss: VpnLossRecord | null = this.getVpnLoss();
    this.telemetry.recordDisconnect(loss !== null && loss.cause === 'ended_outside' ? 'vpn_ended_outside' : 'vpn_lost', now, true);
    this.publishVpnLoss(null, now);
  }

  /** A page that starts learns of the session that ended while nobody looked. */
  public recallEndedSession(): void {
    const ended: ExtensionRuntimeSnapshot | null = this.probeService.getBridge().takeEndedSession();
    if (ended !== null) {
      this.vpnLoss.observe(ended);
      this.recordVpnLoss(DesiredVpnAction.START, Date.now());
    }
  }

  private publishVpnLoss(previous: VpnLossRecord | null, now: number): void {
    const loss: VpnLossRecord | null = this.getVpnLoss();
    if (loss === null) {
      return;
    }
    this.telemetry.recordVpnLoss(loss, previous, now);
  }

  public getReattachVerificationNote(): string {
    return this.reattachVerificationNote !== undefined ? this.reattachVerificationNote : '';
  }

  /**
   * Recheck on foreground/wake or after a foreground metrics request goes unanswered.
   * Even a recent snapshot can outlive its VPN.
   * Reuse a running check, but take a new baseline when resuming a paused check.
   */
  public beginForegroundReverificationIfStale(silentSnapshotAtMs?: number): boolean {
    if (this.disposed || !this.uiVisible || !this.isScreenActive || !this.activeStage2Mode) {
      return false;
    }
    if (this.reattachVerificationPending && this.reattachVerifier?.isPending()) {
      return true;
    }
    const state: ConnectionState = this.stateMachine.getSnapshot().state;
    if (!this.reattachVerificationPending && state !== ConnectionState.CONNECTED && state !== ConnectionState.RETRYING) {
      return false;
    }
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    // The system check that follows may replace this record. Keep what the VPN process itself last wrote.
    this.vpnLoss?.observe(extSnap);
    if (silentSnapshotAtMs !== undefined &&
      (state !== ConnectionState.CONNECTED || extSnap.updatedAtMs !== silentSnapshotAtMs ||
        extSnap.recoverySummary?.hasActiveFault === true || this.controlledRebuildStopActive)) {
      return false;
    }
    if (!this.reattachVerificationPending && (state === ConnectionState.RETRYING || silentSnapshotAtMs !== undefined)) {
      // A physical handoff can put an established session into RETRYING while disk still
      // says ACTIVE. Only recheck a record that could promote this same session. Leave
      // offline startup, a controlled STOP and the extension's L3 window untouched.
      if (!this.sessionEstablishedInCurrentCtrlGen || this.manuallyStoppedOrRevoked ||
        extSnap.generation !== this.activeExtensionGeneration || extSnap.requestId !== this.activeRequestId ||
        extSnap.lifecycleState !== ExtensionLifecycleState.ACTIVE || !extSnap.extensionAlive ||
        !extSnap.coreRunning || !extSnap.dataPlaneAttached || extSnap.tunFd < 0 ||
        extSnap.connectionStateMirror !== ConnectionState.CONNECTED ||
        VpnStateReconciler.isSameGenerationRebuildInFlight(extSnap, Date.now())) {
        return false;
      }
      const ui: UiVpnControlState = this.probeService.getBridge().loadUiControlState();
      if (ui.desiredAction !== DesiredVpnAction.START || ui.generation !== extSnap.generation ||
        ui.requestId !== extSnap.requestId) {
        return false;
      }
    }
    this.reattachVerificationPending = true;
    this.reattachVerificationTimedOut = false;
    this.reattachTimeoutReasonCode = '';
    this.reattachBaselineExtUpdatedAtMs = extSnap.updatedAtMs;
    this.reattachBaselineGeneration = extSnap.generation;
    this.reattachVerificationNote = '正在核对后台连接状态…';
    if (typeof this.probeService.invalidateOsVpnCheckCache === 'function') {
      this.probeService.invalidateOsVpnCheckCache(extSnap);
    }
    if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
      this.activeScopeTracker.clear();
    }
    this.lastSyncCmdMs = Date.now();
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true, undefined, undefined, this.uiVisible);
    if (typeof this.armBoundedReattachVerifierIfNeeded === 'function') {
      this.armBoundedReattachVerifierIfNeeded();
    }
    return true;
  }

  // The raw receipt is for displaying the actual membership. Before adopting a scope or
  // reusing it for a switch, require the same membership check as the pending-change UI.
  public getActiveScopeReceipt(expected?: EffectiveSplitResolution): ActiveRuntimeScopeReceipt {
    if (expected === undefined) {
      return this.activeScopeTracker.getReceipt();
    }
    const status: ScopeSyncStatus = this.getScopeSyncStatus(expected, false);
    if (status.activeReceipt === undefined || status.hasPendingChanges ||
      status.activeFingerprint.length === 0 || status.activeFingerprint !== expected.candidateScopeFingerprint) {
      return ActiveScopeReceiptTracker.createEmptyReceipt();
    }
    return status.activeReceipt;
  }

  public getScopeSyncStatus(
    draftResolution: EffectiveSplitResolution,
    hasRevertSnapshot: boolean
  ): ScopeSyncStatus {
    return this.activeScopeTracker.compareWithDraft(
      this.stateMachine.getState(),
      draftResolution,
      hasRevertSnapshot,
      this.reattachVerificationPending
    );
  }

  /**
   * Waits (with a strict upper timeout) for a CONNECTING / DISCONNECTING transition to settle
   * into CONNECTED, DISCONNECTED, FAILED, or ACTION_REQUIRED.
   * Used by ProfileSwitchCoordinator and verified deletion so CONNECTING is NEVER misclassified as success.
   */
  public async awaitSessionSettlement(timeoutMs: number = 15000): Promise<ConnectionStateSnapshot> {
    const boundMs: number = timeoutMs >= 500 ? timeoutMs : 500;
    const deadline: number = Date.now() + boundMs;
    while (!this.disposed) {
      const snap: ConnectionStateSnapshot = this.syncStateFromRuntime();
      if (
        snap.state === ConnectionState.CONNECTED ||
        snap.state === ConnectionState.DISCONNECTED ||
        snap.state === ConnectionState.FAILED ||
        snap.state === ConnectionState.ACTION_REQUIRED
      ) {
        return snap;
      }
      if (Date.now() >= deadline) {
        return snap;
      }
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, 250);
      });
    }
    return this.stateMachine.getSnapshot();
  }

  public getRuntimeIpv6CoverageState(): Ipv6TunnelCoverageState {
    const smState: ConnectionState = this.stateMachine.getState();
    if (smState === ConnectionState.DISCONNECTED) {
      return 'disabled_ipv4_only';
    }
    if (this.reattachVerificationPending || !this.activeStage2Mode) {
      return 'unknown';
    }
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    if (this.activeExtensionGeneration > 0 && extSnap.generation !== this.activeExtensionGeneration) {
      return 'unknown';
    }
    if (extSnap.lifecycleState === ExtensionLifecycleState.ERROR &&
      extSnap.ipv6CoverageState === 'unsupported_by_device') {
      return 'unsupported_by_device';
    }
    if (extSnap.lifecycleState === ExtensionLifecycleState.ACTIVE) {
      if (extSnap.ipv6CoverageState !== undefined) {
        return extSnap.ipv6CoverageState;
      }
      if (extSnap.appliedAcceptIpv6 !== undefined) {
        return extSnap.appliedAcceptIpv6 ? 'enabled_attached' : 'disabled_ipv4_only';
      }
    }
    return 'unknown';
  }

  public getActiveSessionProfileId(): string {
    if (!this.activeStage2Mode || this.reattachVerificationPending) {
      return '';
    }
    return this.sessionProfileId();
  }

  /** The node this session uses now: the one it was started with, or the backup its core has gone on with. */
  private sessionNode(): AuthorizedOutboundProfile | null {
    const inUse: string = this.nodeInUse ?? '';
    const backup: ExtraOutboundProfileEntry | undefined = inUse.length > 0
      ? (this.lastBackups ?? []).find((b: ExtraOutboundProfileEntry): boolean => b.outboundTag === inUse)
      : undefined;
    return backup !== undefined ? backup.profile : (this.lastProfile ?? null);
  }

  private sessionProfileId(): string {
    return this.sessionNode()?.profileId ?? '';
  }

  /** Who names the user's backups for a node when a connection starts. */
  public setBackupSource(source: ((primaryProfileId: string) => Array<ExtraOutboundProfileEntry>) | null): void {
    this.backupSource = source;
  }

  /**
   * What the core of a live, verified connection says of its nodes. Null for anything else, so that nothing old passes for
   * the present, and when the connection has no backups.
   */
  public getNodeFailoverReport(): NodeFailoverReport | null {
    return this.activeStage2Mode && !this.reattachVerificationPending &&
      this.stateMachine.getState() === ConnectionState.CONNECTED ? (this.nodeReport ?? null) : null;
  }

  /** Whether a connection is up whose core cannot change to this node by itself, because its document does not name it. */
  public isSessionWithoutNode(profileId: string): boolean {
    const nodes: Array<string> = this.nodeReport?.nodes ??
      this.lastBackups.map((b: ExtraOutboundProfileEntry): string => b.outboundTag);
    return this.activeStage2Mode && nodes.indexOf(SmartRoutingRules.buildOutboundTagForProfile(profileId)) < 0;
  }

  /**
   * The nodes the user allows: the selected one and the backups, or none to keep the node in use whatever happens. A
   * running core hears of a change at once. One taken back is never used again, also while nobody looks.
   */
  public setAllowedNodes(profileIds: Array<string>): void {
    this.allowedNodeIds = profileIds.slice();
    this.sayAllowedNodes();
  }

  private allowedNodes(nodes: Array<string>): string {
    const allowed: Array<string> = (this.allowedNodeIds ?? []).map(
      (id: string): string => SmartRoutingRules.buildOutboundTagForProfile(id));
    return nodes.filter((n: string): boolean => allowed.indexOf(n) >= 0).join(',');
  }

  private sayAllowedNodes(): void {
    const all: Array<string> = this.nodeReport?.nodes ?? this.nodesAboutToStart();
    if (all.length === 0 || !this.activeStage2Mode || (this.allowedNodeIds ?? null) === null) {
      return;
    }
    const nodes: string = this.allowedNodes(all);
    const said: string = `${this.activeExtensionGeneration}|${nodes}`;
    if (said !== this.lastNodesSaid &&
      (nodes === this.nodesInForce(all) || this.persistRuntimePreferencePatch({ failoverNodes: nodes }))) {
      this.lastNodesSaid = said;
    }
  }

  /**
   * The nodes of a connection that has been asked for, and whose core has not reported yet. The user may think better of a
   * backup and put the phone away before it does.
   */
  private nodesAboutToStart(): Array<string> {
    const started: AuthorizedOutboundProfile | null = this.lastProfile ?? null;
    return started !== null && this.lastBackups.length > 0 ? this.nodesOfDocument(started, this.lastBackups) : [];
  }

  private nodesOfDocument(first: AuthorizedOutboundProfile, backups: Array<ExtraOutboundProfileEntry>): Array<string> {
    return [SmartRoutingRules.buildOutboundTagForProfile(first.profileId)].concat(
      backups.map((b: ExtraOutboundProfileEntry): string => b.outboundTag));
  }

  /** What the running core was last told, also by a page process before this one. */
  private nodesInForce(nodes: Array<string>): string {
    const bridge = this.probeService.getBridge();
    const prefs: RuntimePreferenceSnapshot | null = bridge.loadRuntimePreferences();
    if (prefs !== null && prefs.generation === this.activeExtensionGeneration && prefs.failoverNodes !== undefined) {
      return prefs.failoverNodes;
    }
    const request: VpnProbeRequest | null = bridge.loadRequest();
    return request !== null && request.generation === this.activeExtensionGeneration && request.failoverNodes !== undefined
      ? request.failoverNodes : nodes.join(',');
  }

  /**
   * The core goes on with a backup by itself when the node in use no longer works. Only what this session's own core says
   * counts. What was found out about the node before says nothing of the one in use now.
   */
  private followNodeReport(extSnap: ExtensionRuntimeSnapshot): void {
    const report: NodeFailoverReport | undefined = TelemetryMetrics.normalizeNodeFailover(extSnap.coreMetrics?.nodeFailover);
    if (report === undefined || !this.activeStage2Mode || extSnap.generation !== this.activeExtensionGeneration ||
      extSnap.generation <= (this.nodeReportAfter ?? 0)) {
      return;
    }
    const started: AuthorizedOutboundProfile | null = this.lastProfile ?? null;
    if (started !== null && report.nodes[0] !== SmartRoutingRules.buildOutboundTagForProfile(started.profileId)) {
      return;
    }
    const before: string = (this.nodeInUse ?? '').length > 0 ? this.nodeInUse : report.nodes[0];
    this.nodeReport = report;
    this.nodeInUse = report.node;
    if (before !== report.node) {
      this.invalidateInFlightVerification(`node_replaced:${report.reason ?? ''}`);
      this.lastEndToEnd = {
        status: 'UNTESTED', checkedAtMs: 0, latencyMs: 0, usedDirectFallback: false,
        detail: '已自动换到备用节点，通道待验证。'
      };
      const label: string = this.sessionNode()?.label ?? '';
      if (label.length > 0) {
        this.activeProfileLabel = label;
      }
    }
    this.sayAllowedNodes();
  }

  public getActiveSessionPlanGeneration(): number {
    return this.activeStage2Mode && !this.reattachVerificationPending && this.lastProfile !== null
      ? this.sessionPlanGeneration
      : 0;
  }

  public isActiveSessionClashGroup(): boolean {
    return this.activeStage2Mode && this.lastClashGroupPlan !== null && this.lastClashGroupPlan !== undefined;
  }

  // The preview may identify the compiled group. Its members, credentials and runtime selection
  // are deliberately not exposed. A group edit in the UI affects the next connection only.
  public getActiveSessionClashGroupId(): string {
    return this.getActiveSessionPlanGeneration() > 0 ? (this.lastClashGroupPlan?.rootGroupId ?? '').trim() : '';
  }

  public getActiveSessionClashGroupName(): string {
    return this.getActiveSessionPlanGeneration() > 0 ? (this.lastClashGroupPlan?.rootGroupName ?? '').trim() : '';
  }

  // The stop verifier can synchronously publish DISCONNECTED just before it launches the
  // same plan. A manual stop or a profile switch clears the retained plan before that push.
  public isRetainingRebuildPlan(generation: number): boolean {
    return generation > 0 && this.controlledRebuildStopActive && !this.manuallyStoppedOrRevoked &&
      this.getActiveSessionPlanGeneration() === generation;
  }

  public getActiveSessionExtraProfileIds(): Array<string> {
    if (!this.activeStage2Mode || this.reattachVerificationPending || !Array.isArray(this.lastExtraOutbounds)) {
      return [];
    }
    const ids: Array<string> = [];
    // The node the document names first stays part of the session after its core has gone on with a backup.
    const started: string = this.lastProfile?.profileId ?? '';
    if (started.length > 0 && started !== this.sessionProfileId()) {
      ids.push(started);
    }
    for (let i = 0; i < this.lastExtraOutbounds.length; i++) {
      const pid: string = this.lastExtraOutbounds[i].profile.profileId.trim();
      if (pid.length > 0 && ids.indexOf(pid) < 0) {
        ids.push(pid);
      }
    }
    // Group members can be active even when they are not the primary or an app override.
    if (this.lastClashGroupPlan !== null && this.lastClashGroupPlan !== undefined) {
      const leaves = this.lastClashGroupPlan.leafOutbounds;
      for (let i = 0; i < leaves.length; i++) {
        const pid: string = leaves[i].profileId.trim();
        if (pid.length > 0 && ids.indexOf(pid) < 0) {
          ids.push(pid);
        }
      }
    }
    return ids;
  }

  public getActiveSessionDnsPolicy(): DnsPolicyConfig | null {
    if (this.lastDnsPolicy === null) {
      return null;
    }
    return {
      bootstrapServerIp: this.lastDnsPolicy.bootstrapServerIp,
      remoteDnsServer: this.lastDnsPolicy.remoteDnsServer,
      remoteDnsType: this.lastDnsPolicy.remoteDnsType,
      bypassPrivateCidrs: this.lastDnsPolicy.bypassPrivateCidrs
    };
  }

  public getActiveSessionMtu(): number {
    return this.lastTunConfig !== null ? this.lastTunConfig.mtu : 0;
  }

  public getActiveSessionAcceptIpv6(): boolean {
    return this.lastTunConfig !== null && this.lastTunConfig.acceptIpv6 === true;
  }

  public getActiveAppliedScopeFingerprint(): string {
    return this.lastConfirmedScopeFingerprint ?? '';
  }

  private clearRetainedSessionContext(reason: string = '', retainRoutingForSwitch: boolean = false): void {
    if (!retainRoutingForSwitch) {
      this.sessionRuleSource = null;
      this.sessionUsesMiniBox = false;
      this.sessionAutomaticCore = false;
      this.pendingCoreSelection = false;
    }
    this.lastProfile = null;
    this.lastDnsPolicy = null;
    this.lastTunConfig = null;
    this.lastSmartRouting = null;
    this.lastConfirmedScopeFingerprint = '';
    this.lastRequestedScopeSummary = '';
    this.lastExtraOutbounds = [];
    this.lastBackups = [];
    this.nodeReport = null;
    this.nodeInUse = '';
    this.lastClashGroupPlan = null;
    this.sessionPlanGeneration = 0;
    this.lastServiceNodeBindings = [];
    this.activeProfileLabel = '';
    if (reason.length > 0 && this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.recordMarker === 'function') {
      this.telemetry.recordMarker(`retained_session_context_cleared:${reason}`);
    }
  }

  public clearRetainedSessionContextForDeletedProfiles(
    deletedProfileIds: Array<string>,
    selectedProfileIdEmpty: boolean
  ): boolean {
    // A backup that is gone is in no later document of this session either. The running core was told not to use it.
    this.lastBackups = (this.lastBackups ?? []).filter(
      (b: ExtraOutboundProfileEntry): boolean => deletedProfileIds.indexOf(b.profileId) < 0);
    const curState: ConnectionState = this.stateMachine.getState();
    const isRunning: boolean = this.activeStage2Mode && (
      curState === ConnectionState.CONNECTED ||
      curState === ConnectionState.CONNECTING ||
      curState === ConnectionState.RETRYING ||
      curState === ConnectionState.DISCONNECTING
    );
    if (isRunning) {
      return false;
    }
    let matched: boolean = selectedProfileIdEmpty;
    if (!matched && this.lastProfile !== null && deletedProfileIds.indexOf(this.lastProfile.profileId) >= 0) {
      matched = true;
    }
    if (!matched && Array.isArray(this.lastExtraOutbounds)) {
      for (let i = 0; i < this.lastExtraOutbounds.length; i++) {
        const pid: string = this.lastExtraOutbounds[i].profile.profileId;
        if (deletedProfileIds.indexOf(pid) >= 0) {
          matched = true;
          break;
        }
      }
    }
    if (!matched && this.lastClashGroupPlan !== null && this.lastClashGroupPlan !== undefined) {
      const leaves = this.lastClashGroupPlan.leafOutbounds;
      for (let i = 0; i < leaves.length; i++) {
        if (deletedProfileIds.indexOf(leaves[i].profileId) >= 0) {
          matched = true;
          break;
        }
      }
    }
    if (matched) {
      this.clearRetainedSessionContext(selectedProfileIdEmpty ? 'empty_selection' : 'profile_deleted');
      return true;
    }
    return false;
  }

  public getLayeredEvidence(): LayeredConnectionEvidence {
    const now: number = Date.now();
    const smSnap: ConnectionStateSnapshot = this.stateMachine.getSnapshot();
    const vpnSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    if (!this.reattachVerificationPending) {
      this.ingestExtensionMetrics(extSnap);
    }
    const telSnap: StabilityTelemetrySnapshot = this.telemetry.getSnapshot(now);
    const coreLoaded: boolean = this.lastNativeProbe !== null && this.lastNativeProbe.coreProbe.loaded;
    const coreRunning: boolean = extSnap.coreRunning === true || smSnap.coreRunning;

    const hostApp: HostAppEvidence = {
      lifecycleState: this.hostAppState,
      lastTransitionMs: this.hostTransitionMs,
      uiVisible: this.uiVisible
    };
    const coreMetrics: CoreRuntimeMetricsSnapshot | null = telSnap.latestCoreMetrics;
    const curRx: number = coreMetrics !== null && coreMetrics.tunRxBytes !== undefined ? coreMetrics.tunRxBytes : 0;
    const curTx: number = coreMetrics !== null && coreMetrics.tunTxBytes !== undefined ? coreMetrics.tunTxBytes : 0;
    const errCount: number = coreMetrics !== null
      ? (coreMetrics.tunRxErrors ?? 0) + (coreMetrics.tunTxErrors ?? 0)
      : 0;
    const dropCount: number = coreMetrics !== null
      ? (coreMetrics.tunRxDrops ?? 0) + (coreMetrics.tunTxDrops ?? 0)
      : 0;
    const hasRecentE2EAttempt: boolean = this.lastEndToEnd.checkedAtMs > 0 && now - this.lastEndToEnd.checkedAtMs < 30000;
    const tunEv: TunForwardingEvidence = ConnectionDiagnostics.assessTunForwarding(
      curRx,
      curTx,
      this.prevTunRxBytes,
      this.prevTunTxBytes,
      errCount,
      hasRecentE2EAttempt,
      dropCount,
      this.lastCounterEpochChanged
    );

    const extMetricsTs: number = extSnap.coreMetrics !== undefined && extSnap.coreMetrics.sampledAtMs > 0
      ? extSnap.coreMetrics.sampledAtMs
      : extSnap.updatedAtMs;
    const snapshotStaleWhileScreenOff: boolean =
      !this.isScreenActive &&
      !this.reattachVerificationPending &&
      smSnap.state === ConnectionState.CONNECTED &&
      extMetricsTs > 0 &&
      now > extMetricsTs &&
      (now - extMetricsTs) > 15000;
    const effectiveState: ConnectionState =
      this.reattachVerificationPending && smSnap.state === ConnectionState.CONNECTED
        ? ConnectionState.CONNECTING
        : smSnap.state;

    return ConnectionDiagnostics.buildSnapshot(
      effectiveState,
      hostApp,
      vpnSnap,
      coreLoaded,
      coreRunning,
      coreMetrics !== null && coreMetrics.sessionId > 0 ? coreMetrics.sessionId : smSnap.generation,
      smSnap.errorCode,
      this.lastRestartReason,
      tunEv,
      this.lastEndToEnd,
      coreMetrics,
      now,
      this.reconnectPolicy.isNetworkAvailable(),
      this.getRuntimeIpv6CoverageState(),
      snapshotStaleWhileScreenOff
    );
  }

  public probeNativeEnvironment(): Stage2NativeProbeSummary {
    const coreProbe: NativeLibraryProbeResult = NativeCoreAdapter.probeCoreLibrary();
    const physicalNet: NativePhysicalNetResult = NativeCoreAdapter.probePhysicalNet();
    const summary: Stage2NativeProbeSummary = {
      probedAtMs: Date.now(),
      coreProbe: coreProbe,
      physicalNet: physicalNet
    };
    this.lastNativeProbe = summary;
    this.telemetry.recordMarker(
      `native_probe loaded=${coreProbe.loaded} err=${coreProbe.errorCode} net=${physicalNet.bearer}:${physicalNet.netId}`
    );
    return summary;
  }

  public validateConfiguration(
    profile: AuthorizedOutboundProfile,
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig,
    useDryRun: boolean
  ): ConfigValidationResult {
    const built: BuiltSingBoxConfig = useDryRun
      ? ProfileConfigManager.buildDryRunTunDiagnosticConfig(dnsPolicy, tunConfig)
      : ProfileConfigManager.buildSingBoxConfig(profile, dnsPolicy, tunConfig);

    if (!built.valid) {
      this.lastConfigSummary = `校验失败: ${built.validation.errors.join('; ')}`;
      return built.validation;
    }

    const mtuParity: ConfigValidationResult = ProfileConfigManager.validateMtuAlignment(tunConfig.mtu, built.configJson);
    if (!mtuParity.valid) {
      this.lastConfigSummary = `MTU 一致性校验失败: ${mtuParity.errors.join('; ')}`;
      return mtuParity;
    }

    const probe: Stage2NativeProbeSummary = this.probeNativeEnvironment();
    if (probe.coreProbe.loaded && probe.coreProbe.coreLinked) {
      const nativeCheck = NativeCoreAdapter.checkConfig(built.configJson);
      if (!nativeCheck.valid) {
        this.lastConfigSummary = `sing-box 内核校验失败: ${nativeCheck.errors.join('; ')}`;
        return nativeCheck;
      }
      this.lastConfigSummary = `通过 (ArkTS + MTU + libsingbox.so 校验): ${built.sanitizedSummary}`;
      return nativeCheck;
    }

    this.lastConfigSummary = `通过本地 Schema/MTU/防回环校验 (${probe.coreProbe.errorCode || 'libsingbox 未加载'}): ${built.sanitizedSummary}`;
    return built.validation;
  }

  public attachTrafficHistoryStore(store: TrafficHistoryStore | null): void {
    this.trafficHistoryStore = store;
  }

  public attachRulePackManager(manager: RulePackManager | null): void {
    this.rulePackManager = manager;
  }

  public setLowPowerMode(enabled: boolean): PowerTuningRecommendation {
    this.lowPowerModeEnabled = enabled;
    this.userBaseMemLimitMb = enabled ? 32 : 40;
    this.persistRuntimePreferencePatch({
      userLowPowerMode: this.lowPowerModeEnabled,
      userBaseMemLimitMb: this.userBaseMemLimitMb,
      allowFreeOsMemoryOnDrop: this.allowFreeOsMemoryOnDrop
    });
    return this.evaluateAndNotifyPowerPolicy(this.lastSystemPowerMode);
  }

  public getActivePowerPolicyDecision(): PowerPolicyDecision {
    return this.lastPowerDecision;
  }

  public hasPendingRuntimePrefFailure(): boolean {
    return this.lastRuntimePrefWriteFailed;
  }

  public getLastRuntimePrefWriteError(): string {
    return this.lastRuntimePrefWriteError;
  }

  public isAutoReconnectEnabled(): boolean {
    if (
      this.reconnectPolicy !== undefined &&
      this.reconnectPolicy !== null &&
      typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
    ) {
      return this.reconnectPolicy.isAutoReconnectEnabled();
    }
    return this.autoReconnectEnabled !== false;
  }

  public setAutoReconnectEnabled(enabled: boolean): void {
    this.autoReconnectEnabled = enabled;
    if (this.reconnectPolicy !== undefined && this.reconnectPolicy !== null && typeof this.reconnectPolicy.setAutoReconnectEnabled === 'function') {
      this.reconnectPolicy.setAutoReconnectEnabled(enabled);
    }
    if (!enabled) {
      this.systemEnd?.switchedOff();
      this.autoRecoveryRevision = (this.autoRecoveryRevision ?? 0) + 1;
      this.pendingAutoRecovery = null;
      if (this.retryScheduler !== undefined && this.retryScheduler !== null) {
        this.retryScheduler.cancel();
      }
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelAutoRecoveryOnly('auto_reconnect_disabled');
      }
      if (typeof this.clearPendingRecoveryCommand === 'function') {
        this.clearPendingRecoveryCommand('auto_reconnect_disabled');
      }
      if (
        this.stateMachine !== undefined &&
        this.stateMachine !== null &&
        this.stateMachine.getState() === ConnectionState.RETRYING
      ) {
        const now: number = Date.now();
        this.stateMachine.enterFailed(
          this.activeCtrlGeneration,
          'AUTO_RECONNECT_DISABLED',
          '自动重连已关闭，已停止自动恢复，请手动重新连接。',
          now
        );
        this.recoveryInProgress = false;
        this.outageStartedMs = 0;
        void this.pushNotificationUpdate();
        if (this.onStatePushHook !== null) {
          this.onStatePushHook();
        }
      }
    }
    this.persistRuntimePreferencePatch({
      autoReconnectEnabled: enabled
    });
    if (this.activeStage2Mode) {
      this.sendRuntimeCommand(
        'UPDATE_AUTO_RECONNECT',
        '',
        '',
        0,
        this.reconnectPolicy.isNetworkAvailable(),
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        enabled
      );
    }
  }

  public bumpConfigRevision(): void {
    this.autoRecoveryRevision = (this.autoRecoveryRevision ?? 0) + 1;
    this.pendingAutoRecovery = null;
    this.configRevision += 1;
    if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
      this.rebuildGate.cancelPendingRebuild('config_revision_changed');
    }
    this.invalidateInFlightVerification('config_revision_changed');
  }

  public hasPendingConfirmedRebuild(): boolean {
    return this.rebuildGate !== undefined && this.rebuildGate !== null && this.rebuildGate.hasPendingRebuild();
  }

  public getLastRebuildAbortReason(): string {
    return this.rebuildGate !== undefined && this.rebuildGate !== null ? this.rebuildGate.getLastAbortReason() : '';
  }

  public cancelPendingConfirmedRebuild(reason: string): boolean {
    return this.rebuildGate !== undefined && this.rebuildGate !== null
      ? this.rebuildGate.cancelPendingRebuild(reason)
      : false;
  }

  public setAllowBackgroundRun(enabled: boolean): void {
    this.allowBackgroundRun = enabled;
    this.backgroundKeep?.follow(this.wishForBackgroundKeep(), this.uiVisible, true);
    this.persistRuntimePreferencePatch({
      allowBackgroundRun: enabled
    });
  }

  /**
   * 「后台保活」: the VPN process makes some traffic every half hour, and the page holds a long-running task of the system.
   * `quiet` does without the task, because the system shows a notice as long as there is one.
   */
  public setBackgroundKeep(enabled: boolean, quiet: boolean): void {
    this.backgroundKeepEnabled = enabled;
    this.backgroundKeepQuiet = quiet;
    this.backgroundKeep?.follow(this.wishForBackgroundKeep(), this.uiVisible, true);
    // Every write wakes a running VPN.
    if (this.probeService.getBridge().loadRuntimePreferences()?.keepTraffic !== enabled) {
      this.persistRuntimePreferencePatch({});
    }
  }

  public attachBackgroundKeep(keep: BackgroundKeepService): void {
    this.backgroundKeep = keep;
  }

  public getBackgroundKeep(): BackgroundKeepService | null {
    return this.backgroundKeep;
  }

  /** What the settings page tells of it. */
  public getBackgroundKeepView(): BackgroundKeepView | null {
    const task: BackgroundKeepReport | undefined = this.backgroundKeep?.report();
    if (task === undefined) {
      return null;
    }
    const connected: boolean = this.stateMachine.getState() === ConnectionState.CONNECTED && !this.reattachVerificationPending;
    return {
      state: task.state,
      type: task.type,
      lastCode: task.lastCode,
      lastReason: task.lastReason,
      connected: connected,
      quiet: this.backgroundKeepQuiet && this.backgroundKeepEnabled === true && this.allowBackgroundRun,
      traffic: this.keepTrafficMade
    };
  }

  private wishForBackgroundKeep(): BackgroundKeepWish {
    const at: SystemEndSituation = this.getSystemEndSituation();
    if (this.backgroundKeepEnabled !== true || this.backgroundKeepQuiet || !this.allowBackgroundRun) {
      return 'release';
    }
    // Only a page that is not frozen hears why the VPN has ended, and can start it again.
    if (at.hidden && this.systemEnd?.mayReturn(at, this.isAutoReconnectEnabled()) === true) {
      return 'hold';
    }
    if (this.manuallyStoppedOrRevoked) {
      return at.loss === null ? 'release' : 'linger'; // it is set for a loss as well
    }
    const wanted: boolean = at.state === ConnectionState.CONNECTING || at.state === ConnectionState.CONNECTED ||
      at.state === ConnectionState.RETRYING;
    // A record from before is still being checked, or the user may try again.
    return wanted && !this.reattachVerificationPending ? 'hold' : 'linger';
  }

  public startStage2Session(
    profile: AuthorizedOutboundProfile,
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig,
    isDefaultRoute: boolean,
    useDryRun: boolean
  ): Promise<ConnectionStateSnapshot> {
    const revision: number = this.startCancellationRevision;
    return this.enqueueOp(async (): Promise<ConnectionStateSnapshot> => {
      if (this.disposed || revision !== this.startCancellationRevision) {
        return this.stateMachine.getSnapshot();
      }
      return await this.startStage2SessionInternal(profile, dnsPolicy, tunConfig, isDefaultRoute, useDryRun, false, false, false);
    });
  }

  /**
   * Formal daily client connection entry:
   * - Always runs real sing-box proxy mode (never Dry-Run).
   * - Requires a validated EffectiveSplitResolution (rejects empty/invalid allow-list or unconfirmed scope expansion).
   * - Compiles real sing-box v1.14.9 split DNS + smart routing rules using RulePackManager offline rules.
   * - Binds canonical confirmedScopeFingerprint down to VpnExtensionAbility for independent verification.
   */
  public startFormalClientSession(
    profile: AuthorizedOutboundProfile,
    splitResolution: EffectiveSplitResolution,
    dnsPolicy: DnsPolicyConfig,
    tunMtu: number,
    lowPowerMode: boolean,
    autoReconnectEnabled: boolean,
    allowBackgroundRun: boolean,
    extraOutbounds: Array<ExtraOutboundProfileEntry> = [],
    acceptIpv6: boolean = false,
    clashGroupPlan: ClashCompiledGroupPlan | null = null,
    preserveRouting: boolean = false,
    returnQuery: number = 0
  ): Promise<ConnectionStateSnapshot> {
    this.lowPowerModeEnabled = lowPowerMode;
    this.userBaseMemLimitMb = lowPowerMode ? 32 : 40;
    this.autoReconnectEnabled = autoReconnectEnabled;
    this.reconnectPolicy.setAutoReconnectEnabled(autoReconnectEnabled);
    this.allowBackgroundRun = allowBackgroundRun;

    const revision: number = this.startCancellationRevision;
    return this.enqueueOp(async (): Promise<ConnectionStateSnapshot> => {
      if (this.disposed || revision !== this.startCancellationRevision) {
        return this.stateMachine.getSnapshot();
      }
      // A stop, a new owner, a late exit notice or a settings change can overtake the queued automatic return.
      if (returnQuery > 0 && (returnQuery !== this.systemEnd.queryId() || !this.isAutoReconnectEnabled() ||
        (!this.uiVisible && !this.allowBackgroundRun) || !this.systemEnd.holds(this.getSystemEndSituation(), true))) {
        return this.stateMachine.getSnapshot();
      }
      if (!splitResolution.valid || splitResolution.requiresScopeConfirmation) {
        const now: number = Date.now();
        const gen: number = this.stateMachine.beginConnecting(`formal_reject_${now}`, splitResolution.errorCode, now);
        this.activeCtrlGeneration = gen;
        this.reconnectPolicy.onUserManualStop();
        if (splitResolution.requiresScopeConfirmation) {
          this.stateMachine.enterActionRequired(
            gen,
            splitResolution.errorCode,
            splitResolution.errorMessage,
            Date.now()
          );
        } else {
          this.stateMachine.enterFailed(
            gen,
            splitResolution.errorCode,
            splitResolution.errorMessage,
            Date.now()
          );
        }
        await this.pushNotificationUpdate();
        return this.stateMachine.getSnapshot();
      }

      const tunConfig: TunRuntimeConfig = this.buildFormalTunConfig(splitResolution, tunMtu, acceptIpv6);
      const rawNodeBindingKeys: Array<string> = splitResolution.rawServiceNodeBindingKeys !== undefined
        ? splitResolution.rawServiceNodeBindingKeys.slice()
        : [];
      const smartRouting: SmartRoutingSelection = this.buildSmartRoutingSelection(splitResolution, tunConfig.acceptIpv6 === true);
      const backupSource = this.backupSource ?? null;
      const backups: Array<ExtraOutboundProfileEntry> = backupSource !== null && clashGroupPlan === null
        ? backupSource(profile.profileId)
        : [];
      return await this.startStage2SessionInternal(
        profile,
        dnsPolicy,
        tunConfig,
        true,
        false,
        false,
        true,
        splitResolution.scopeExpansionConfirmed,
        smartRouting,
        splitResolution.confirmedScopeFingerprint,
        splitResolution.summaryText,
        extraOutbounds,
        rawNodeBindingKeys,
        splitResolution.manualPresetSelectionActive === true,
        false,
        clashGroupPlan,
        preserveRouting,
        backups
      );
    });
  }

  // One TUN shape for every formal session and for its mini-box preview.
  private buildFormalTunConfig(splitResolution: EffectiveSplitResolution, tunMtu: number, acceptIpv6: boolean): TunRuntimeConfig {
    const splitBundles: Array<string> = splitResolution.mode === SplitTunnelMode.ALLOW_LIST
      ? splitResolution.trustedApplications
      : (splitResolution.mode === SplitTunnelMode.BYPASS_LIST ? splitResolution.blockedApplications : []);
    const tunConfig: TunRuntimeConfig = {
      tunAddressCidr: '10.88.0.2/24',
      mtu: tunMtu,
      stack: 'gvisor',
      splitMode: splitResolution.mode,
      // A draft may be edited while notification IPC is outstanding. Keep the confirmed list.
      splitBundleNames: splitBundles.slice(),
      acceptIpv6: false
    };
    // IPv6 only when the user turned it on; fixed for this connection (auto-recovery reuses it).
    const ipv6Plan: Ipv6SessionPlan = ProfileConfigManager.planIpv6Session(acceptIpv6);
    if (ipv6Plan.acceptIpv6) {
      tunConfig.acceptIpv6 = true;
      tunConfig.tunIpv6AddressCidr = ipv6Plan.tunIpv6AddressCidr;
    }
    return tunConfig;
  }

  // The smart-routing selection a formal session runs with, built in one place for the connect path and the
  // mini-box preview: the same services, exceptions, node assignments and rule directory.
  private buildSmartRoutingSelection(splitResolution: EffectiveSplitResolution, acceptIpv6: boolean): SmartRoutingSelection {
    const serviceBindings: Array<AppServiceNodeBinding> = splitResolution.serviceNodeBindings !== undefined
      ? splitResolution.serviceNodeBindings
      : [];
    const outboundAssignments: Array<ServiceOutboundAssignment> = [];
    for (let i = 0; i < serviceBindings.length; i++) {
      const b: AppServiceNodeBinding = serviceBindings[i];
      outboundAssignments.push({
        serviceId: b.serviceId,
        profileId: b.profileId,
        profileName: b.profileName,
        outboundTag: b.outboundTag,
        dnsServerTag: b.dnsServerTag
      });
    }
    return {
      routingPolicy: splitResolution.routingPolicy,
      enabledServiceIds: splitResolution.enabledServiceIds.slice(),
      userDirectDomains: splitResolution.userDirectDomains.slice(),
      userProxyDomains: splitResolution.userProxyDomains.slice(),
      userDirectExactDomains: splitResolution.userDirectExactDomains !== undefined
        ? splitResolution.userDirectExactDomains.slice()
        : [],
      userProxyExactDomains: splitResolution.userProxyExactDomains !== undefined
        ? splitResolution.userProxyExactDomains.slice()
        : [],
      enableIpv6Rules: acceptIpv6,
      activeRuleSetDir: this.rulePackManager !== null ? this.rulePackManager.getStatus().activeDirPath : '',
      serviceOutboundAssignments: outboundAssignments
    };
  }

  // The exact assignments used to build the route must match the service=node pairs sent to
  // the extension for scope verification. Neither side may silently lose a service.
  private bindingsMatch(selection: SmartRoutingSelection, keys: Array<string>): boolean {
    const assignments: Array<ServiceOutboundAssignment> = selection.serviceOutboundAssignments ?? [];
    if (assignments.length !== keys.length) {
      return false;
    }
    const expected: Set<string> = new Set<string>(keys);
    const services: Set<string> = new Set<string>();
    for (let i = 0; i < assignments.length; i++) {
      const item: ServiceOutboundAssignment = assignments[i];
      if (typeof item.serviceId !== 'string' || item.serviceId.trim().length === 0 ||
        typeof item.profileId !== 'string' || item.profileId.trim().length === 0 ||
        services.has(item.serviceId) || !expected.has(item.serviceId + '=' + item.profileId)) {
        return false;
      }
      services.add(item.serviceId);
    }
    return true;
  }

  // The rule pack generation a new session is built from. Reading the paths pins that generation, so the
  // rule pack keeps its files while the session, its recovery or a rebuild may read them.
  private currentRuleSource(pinForSession: boolean = true): SessionRuleSource {
    const rpm: RulePackManager | null = this.rulePackManager;
    if (rpm === null) {
      return { generation: 0, serviceGroups: undefined, cnDomainsPath: '', cnIpPath: '' };
    }
    return {
      generation: rpm.getActiveSlotGeneration(),
      serviceGroups: rpm.getServiceGroups(),
      cnDomainsPath: rpm.getActiveCnDomainsPath(pinForSession),
      cnIpPath: rpm.getActiveCnIpPath(pinForSession)
    };
  }

  // A new session takes the active generation and the chosen core. An automatic recovery or a confirmed
  // rebuild of the same session keeps the generation it started with (pinned again) and its core, so a rule
  // update or a core choice made meanwhile only reaches the next session and the rebuilt session runs
  // exactly the configuration it had.
  private resolveSessionRuleSource(sameSession: boolean): SessionRuleSource {
    const kept: SessionRuleSource | null = this.sessionRuleSource;
    if (sameSession && kept !== null) {
      if (this.rulePackManager !== null && kept.generation > 0) {
        this.rulePackManager.pinGenerationForRunningSession(kept.generation);
      }
      return kept;
    }
    const fresh: SessionRuleSource = this.currentRuleSource();
    this.sessionRuleSource = fresh;
    // Capture intent even if starting offline. Decide once, with the real
    // rules and backups. A retry with this blueprint keeps its original core.
    // A new session after OS teardown has no blueprint and is evaluated afresh.
    this.sessionAutomaticCore = this.automaticCore === true;
    this.pendingCoreSelection = this.sessionAutomaticCore;
    this.sessionUsesMiniBox = this.miniBoxChoice || this.pendingCoreSelection;
    return fresh;
  }

  /**
   * The mini-box document a formal session would run, planned exactly as the connect path plans it: the same
   * TUN, selection, node assignments and rule pack. When `forRunningSession` (a failover keeping the running
   * blueprint) the running session's rule generation is used. Starts nothing. Index's pre-checks use it
   * before a core choice, a switch, a failover, a smart pick or a reconnect.
   */
  public previewMiniBoxRun(
    profile: AuthorizedOutboundProfile,
    splitResolution: EffectiveSplitResolution,
    dnsPolicy: DnsPolicyConfig,
    tunMtu: number,
    acceptIpv6: boolean,
    extraOutbounds: Array<ExtraOutboundProfileEntry>,
    usesClashGroups: boolean,
    forRunningSession: boolean
  ): MiniBoxRunPlan {
    const tunConfig: TunRuntimeConfig = this.buildFormalTunConfig(splitResolution, tunMtu, acceptIpv6);
    const selection: SmartRoutingSelection = this.buildSmartRoutingSelection(splitResolution, tunConfig.acceptIpv6 === true);
    if (!this.bindingsMatch(selection, splitResolution.rawServiceNodeBindingKeys ?? [])) {
      return { configJson: '', refusals: ['binding_mismatch'], rejectedPatterns: [] };
    }
    const kept: SessionRuleSource | null = this.sessionRuleSource;
    const source: SessionRuleSource = forRunningSession && kept !== null ? kept : this.currentRuleSource(false);
    return ProfileConfigManager.planMiniBoxRun({
      profile: profile,
      dns: dnsPolicy,
      tun: tunConfig,
      selection: selection,
      serviceGroups: source.serviceGroups,
      cnDomainsPath: source.cnDomainsPath,
      cnIpPath: source.cnIpPath,
      hasExtraNodes: extraOutbounds.length > 0,
      extraNodes: extraOutbounds,
      usesClashGroups: usesClashGroups
    });
  }

  /**
   * What a node selection may know about every candidate before reading or port-testing any of them, from the
   * same selection and rule pack previewMiniBoxRun plans each candidate with (ProfileConfigManager
   * .miniBoxCandidateScope: the nodes the service assignments really need, and the exit limit). Not known, so
   * nothing is left out, when the split is not confirmed or its assignments do not match what was saved: every
   * candidate's own check then refuses with that reason. Reads no node, opens nothing, pins no rule files.
   */
  public previewMiniBoxCandidateScope(splitResolution: EffectiveSplitResolution, forRunningSession: boolean): MiniBoxCandidateScope {
    if (!splitResolution.valid || splitResolution.requiresScopeConfirmation) {
      return ProfileConfigManager.miniBoxCandidateScope(undefined, undefined);
    }
    const selection: SmartRoutingSelection = this.buildSmartRoutingSelection(splitResolution, false);
    if (!this.bindingsMatch(selection, splitResolution.rawServiceNodeBindingKeys ?? [])) {
      return ProfileConfigManager.miniBoxCandidateScope(undefined, undefined);
    }
    const kept: SessionRuleSource | null = this.sessionRuleSource;
    const source: SessionRuleSource = forRunningSession && kept !== null ? kept : this.currentRuleSource(false);
    return ProfileConfigManager.miniBoxCandidateScope(selection, source.serviceGroups);
  }

  /**
   * True while this session, its automatic recovery or a confirmed rebuild may still read the rule files it
   * started with: the extension restarts its core from the same document. Replacing the rule pack waits.
   */
  public holdsSessionRuleFiles(): boolean {
    const state: ConnectionState = this.stateMachine.getState();
    // A failed or refused start that left nothing running does not hold anything.
    const sessionLive: boolean = this.activeStage2Mode && state !== ConnectionState.DISCONNECTED &&
      state !== ConnectionState.FAILED && state !== ConnectionState.ACTION_REQUIRED;
    if (sessionLive || this.recoveryInProgress || this.pendingAutoRecovery !== null ||
      this.controlledRebuildStopActive || this.hasPendingConfirmedRebuild()) {
      return true;
    }
    return this.probeService.getBridge().loadExtensionSnapshot().extensionAlive;
  }

  /**
   * Re-attaches UI controller state to a live VPN Extension after UI process cold start or recreate.
   * Never restarts an already running tunnel and NEVER auto-relaunches a stopped, revoked, or L4-failed session.
   */
  public reattachFromRuntimeIfActive(): ConnectionStateSnapshot {
    if (this.unwrittenStart?.isPending(this.probeService.getBridge().loadUiControlState()) === true) {
      return this.stateMachine.getSnapshot();
    }
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const vpnSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
    this.syncObservedExtensionGeneration(vpnSnap.generation, extSnap.generation);
    const differentOwner: boolean = VpnStateReconciler.hasOwnerConflict(vpnSnap.generation, vpnSnap.requestId, extSnap);

    const extRunningLive: boolean = !differentOwner && extSnap.extensionAlive &&
      extSnap.coreRunning === true &&
      vpnSnap.tunFd >= 0 &&
      vpnSnap.dataPlaneAttached &&
      vpnSnap.osVpnCheck !== SystemVpnActiveCheck.NO_VPN;

    if (extRunningLive && !this.activeStage2Mode) {
      const now: number = Date.now();
      this.vpnLoss?.observe(extSnap);
      this.activeStage2Mode = true;
      this.activeRequestId = extSnap.requestId;
      this.lastPowerCommandSent = '';
      this.lastPowerCommandSessionGen = 0;
      this.lastFormalMode = extSnap.requestId.startsWith('client_');
      this.lastDryRun = vpnSnap.connectionStateMirror === ConnectionState.DISCONNECTED;
      this.reattachVerificationPending = true;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = extSnap.updatedAtMs;
      this.reattachBaselineGeneration = extSnap.generation;
      this.reattachVerificationNote = '正在核对系统连接状态…';
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      const gen: number = this.stateMachine.beginConnecting(
        extSnap.requestId.length > 0 ? extSnap.requestId : `reattach_${now}`,
        'ui_cold_reattach_verifying',
        now
      );
      this.activeCtrlGeneration = gen;
      this.reconnectPolicy.onUserStartRequested();
      // Reattach requires an OS check and a new same-session extension snapshot.
      this.probeService.invalidateOsVpnCheckCache(extSnap);
      this.reconcileIntoStateMachine(vpnSnap, extSnap);
      if (this.reattachVerificationPending) {
        this.maybeRequestMetricsSync();
        if (typeof this.armBoundedReattachVerifierIfNeeded === 'function') {
          this.armBoundedReattachVerifierIfNeeded();
        }
      } else {
        void this.pushNotificationUpdate();
      }
      return this.stateMachine.getSnapshot();
    }

    if (!extRunningLive && vpnSnap.osVpnCheck === SystemVpnActiveCheck.NO_VPN && !this.isReturningByItself()) {
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.cancel();
      }
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      this.activeStage2Mode = false;
      this.activeRequestId = '';
      this.hasConsumedCoreMetrics = false;
      this.lastConsumedMetricsMs = 0;
      this.lastConsumedCoreSessionId = 0;
      this.lastCounterEpochChanged = false;
      this.prevTunRxBytes = 0;
      this.prevTunTxBytes = 0;
      this.externalVerifyBaseline = null;
      this.reconnectPolicy.onUserManualStop();
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      if (this.rateTracker !== undefined && this.rateTracker !== null) {
        this.rateTracker.reset();
      }
      if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      if (this.notificationService !== undefined && this.notificationService !== null) {
        void this.notificationService.cancelCard();
      }
    }

    // If Extension is in terminal L4 error or auth denied on cold start, reflect honestly WITHOUT starting retries
    const extStage: string = extSnap.recoverySummary !== undefined ? extSnap.recoverySummary.episodeStage : '';
    if (!differentOwner && !extRunningLive && (extSnap.lastErrorCode === -2005 || extStage === 'TERMINAL_FAILURE')) {
      this.activeStage2Mode = false;
      this.activeRequestId = '';
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.reconnectPolicy.onUserManualStop();
      const now: number = Date.now();
      const gen: number = this.stateMachine.beginConnecting(`reattach_l4_${now}`, 'terminal_l4_observed', now);
      this.activeCtrlGeneration = gen;
      this.stateMachine.enterFailed(
        gen,
        VpnStateReconciler.terminalRecoveryCode(vpnSnap, extSnap),
        extSnap.lastErrorMessage.length > 0 ? extSnap.lastErrorMessage : '上次后台恢复已达到上限，请检查网络与配置后手动重连。',
        now
      );
    }

    // If a prior stop was interrupted mid-teardown, trigger a bounded one-shot OS check on cold start
    const uiCtrl: UiVpnControlState = this.probeService.getBridge().loadUiControlState();
    if (!extRunningLive && uiCtrl.desiredAction === DesiredVpnAction.STOP && uiCtrl.phase === Stage1ProbePhase.STOPPING) {
      void this.reverifyPendingStopNow().then(() => {
        if (this.onStatePushHook !== null) {
          this.onStatePushHook();
        }
      });
    }

    return this.stateMachine.getSnapshot();
  }

  public async triggerManualReverifyNow(): Promise<ConnectionStateSnapshot> {
    if (this.disposed || !this.uiVisible || !this.isScreenActive) {
      return this.stateMachine.getSnapshot();
    }
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const sameOwner: boolean = this.activeRequestId === extSnap.requestId &&
      this.activeExtensionGeneration === extSnap.generation;
    const intent: UiVpnControlState = this.probeService.getBridge().loadUiControlState();
    const matchesStart: boolean = intent.desiredAction === DesiredVpnAction.START &&
      intent.generation === extSnap.generation && (!intent.requestId || !extSnap.requestId || intent.requestId === extSnap.requestId);
    if (matchesStart && extSnap.generation < this.activeExtensionGeneration) {
      return this.stateMachine.getSnapshot();
    }
    if (matchesStart && sameOwner && this.reattachVerificationPending && this.reattachVerifier.isPending()) {
      // Another tap must not reset the deadline or consume a backoff attempt.
      return this.stateMachine.getSnapshot();
    }
    const now: number = Date.now();
    this.reattachVerificationTimedOut = false;
    this.reattachTimeoutReasonCode = '';
    if (typeof this.probeService.invalidateOsVpnCheckCache === 'function') {
      this.probeService.invalidateOsVpnCheckCache(extSnap);
    }
    if (matchesStart && extSnap.extensionAlive && extSnap.coreRunning === true && extSnap.tunFd >= 0 && extSnap.dataPlaneAttached) {
      this.reattachVerifier.cancel();
      this.syncObservedExtensionGeneration(intent.generation, extSnap.generation);
      this.activeStage2Mode = true;
      this.activeRequestId = extSnap.requestId;
      this.reattachVerificationPending = true;
      this.reattachBaselineExtUpdatedAtMs = extSnap.updatedAtMs;
      this.reattachBaselineGeneration = extSnap.generation;
      this.reattachVerificationNote = '正在重新核对系统连接状态…';
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      if (!sameOwner || this.stateMachine.getState() !== ConnectionState.CONNECTING) {
        const gen: number = this.stateMachine.beginConnecting(
          extSnap.requestId.length > 0 ? extSnap.requestId : `reverify_${now}`,
          'user_manual_reverify',
          now
        );
        this.activeCtrlGeneration = gen;
      }
      this.lastSyncCmdMs = 0;
      // The first manual request needs the same deadline as all subsequent retries.
      this.armBoundedReattachVerifierIfNeeded();
      await this.reattachVerifier.triggerImmediateRecheck();
      return this.stateMachine.getSnapshot();
    }
    await this.probeService.refreshSnapshotWithSystemCheck();
    const res: ConnectionStateSnapshot = this.syncStateFromRuntime();
    if (this.reattachVerificationPending && typeof this.armBoundedReattachVerifierIfNeeded === 'function') {
      this.armBoundedReattachVerifierIfNeeded();
    }
    return res;
  }

  /**
   * Safely stops ONLY LinkFlow's own VPN extension and idempotently cleans LinkFlow's local
   * persisted state, receipt, rate, uptime, and notification WITHOUT affecting any other VPN app
   * or altering saved profiles / split-tunnel settings.
   */
  public safeResetUnverifiedSession(reason: string = 'user_safe_reset_unverified'): Promise<ConnectionStateSnapshot> {
    this.manuallyStoppedOrRevoked = true;
    this.clearControlledRebuildStop(`safe_reset:${reason}`);
    this.invalidateInFlightVerification(`safe_reset:${reason}`);
    if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
      this.rebuildGate.cancelPendingRebuild(`safe_reset:${reason}`);
    }
    return this.enqueueOp(async (): Promise<ConnectionStateSnapshot> => {
      this.retryScheduler.cancel();
      this.connectWatchdog.cancel();
      if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
        this.stopVerifier.cancel();
      }
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.cancel();
      }
      const now: number = Date.now();
      const gen: number = this.stateMachine.getActiveGeneration();
      this.reconnectPolicy.onUserManualStop();
      this.activeStage2Mode = false;
      this.activeRequestId = '';
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      this.pendingStopReason = '';
      this.hasConsumedCoreMetrics = false;
      this.lastConsumedMetricsMs = 0;
      this.lastConsumedCoreSessionId = 0;
      this.lastCounterEpochChanged = false;
      this.prevTunRxBytes = 0;
      this.prevTunTxBytes = 0;
      this.outageStartedMs = 0;
      this.recoveryInProgress = false;
      this.externalVerifyBaseline = null;
      if (typeof this.clearRetainedSessionContext === 'function') {
        this.clearRetainedSessionContext(`safe_reset:${reason}`);
      } else {
        this.lastProfile = null;
        this.lastDnsPolicy = null;
        this.lastTunConfig = null;
        this.lastExtraOutbounds = [];
      }
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      if (this.rateTracker !== undefined && this.rateTracker !== null) {
        this.rateTracker.reset();
      }
      if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      if (this.trafficHistoryStore !== null) {
        this.trafficHistoryStore.endActiveSession(now, reason);
      }

      const snap: VpnProbeSnapshot = typeof this.probeService.safeResetLocalSessionState === 'function'
        ? await this.probeService.safeResetLocalSessionState(reason)
        : await this.probeService.stopVpnProbe();
      const doneNow: number = Date.now();
      this.stateMachine.completeDisconnected(
        gen,
        snap.note.length > 0 ? snap.note : '已安全重置 LinkFlow 连接状态。',
        doneNow
      );
      if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.recordDisconnect === 'function') {
        this.telemetry.recordDisconnect(reason, doneNow, false);
      }
      if (this.notificationService !== undefined && this.notificationService !== null) {
        await this.notificationService.cancelCard();
      }
      return this.stateMachine.getSnapshot();
    });
  }

  /** The user has disconnected, or somebody else has ended the VPN. One that is merely lost was neither stopped nor revoked. */
  public isManuallyStoppedOrRevoked(): boolean {
    const loss: VpnLossRecord | null = this.vpnLoss?.current() ?? null;
    return this.manuallyStoppedOrRevoked === true && (loss === null || loss.cause === 'ended_outside');
  }

  private clearControlledRebuildStop(reason: string = ''): void {
    if (this.controlledRebuildStopActive && reason.length > 0 && this.telemetry !== undefined && this.telemetry !== null) {
      this.telemetry.recordMarker(`controlled_rebuild_stop_cleared:${reason}`);
    }
    this.controlledRebuildStopActive = false;
    this.controlledRebuildStopGen = 0;
    this.controlledRebuildStopReqId = '';
  }

  private isMatchingControlledRebuildStop(
    uiCtrl: UiVpnControlState,
    vpnSnap: VpnProbeSnapshot
  ): boolean {
    if (!this.controlledRebuildStopActive || this.manuallyStoppedOrRevoked) {
      return false;
    }
    // Genuine external revocation occurs while UI desiredAction is START; controlled rebuild
    // stop ALWAYS writes DesiredVpnAction.STOP with matching generation / requestId.
    if (uiCtrl.desiredAction !== DesiredVpnAction.STOP) {
      return false;
    }
    const genMatches: boolean = this.controlledRebuildStopGen <= 0 ||
      uiCtrl.generation === this.controlledRebuildStopGen ||
      vpnSnap.generation === this.controlledRebuildStopGen;
    const reqMatches: boolean = this.controlledRebuildStopReqId.length === 0 ||
      uiCtrl.requestId === this.controlledRebuildStopReqId ||
      vpnSnap.requestId === this.controlledRebuildStopReqId;
    return genMatches && reqMatches;
  }

  public stopSession(): Promise<ConnectionStateSnapshot> {
    this.manuallyStoppedOrRevoked = true;
    this.systemEnd?.sessionStopped();
    this.startCancellationRevision = (this.startCancellationRevision ?? 0) + 1;
    this.autoRecoveryRevision = (this.autoRecoveryRevision ?? 0) + 1;
    this.pendingAutoRecovery = null;
    this.clearControlledRebuildStop('user_manual_stop');
    if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
      this.rebuildGate.cancelPendingRebuild('user_manual_stop');
    }
    return this.enqueueOp(() => this.stopSessionInternal('user_manual_stop', true, true));
  }

  /**
   * Stops the active session as part of an internal controlled profile switch (manual A->B,
   * automatic failover, or smart pick) WITHOUT flagging `manuallyStoppedOrRevoked`, so an async
   * STOPPING->DISCONNECTED push hook NEVER cancels the very switch that initiated the stop.
   */
  public stopForControlledSwitch(reason: string = 'controlled_profile_switch'): Promise<ConnectionStateSnapshot> {
    this.startCancellationRevision = (this.startCancellationRevision ?? 0) + 1;
    this.autoRecoveryRevision = (this.autoRecoveryRevision ?? 0) + 1;
    this.pendingAutoRecovery = null;
    if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
      this.rebuildGate.cancelPendingRebuild(reason);
    }
    return this.enqueueOp(() => this.stopSessionInternal(reason, true, false));
  }

  /**
   * Stops ONLY the session matching `expectedCtrlGen` (used to clean up an aborted/cancelled or
   * failed switch attempt without touching a newer user session started concurrently).
   * When `isControlledSwitchCleanup` is true (cleaning up failed B before rolling back to A),
   * does NOT flag `manuallyStoppedOrRevoked` so rollback to A is never self-cancelled.
   */
  public stopSessionIfGenerationMatches(
    expectedCtrlGen: number,
    reason: string,
    isControlledSwitchCleanup: boolean = false
  ): Promise<ConnectionStateSnapshot> {
    return this.enqueueOp(async (): Promise<ConnectionStateSnapshot> => {
      if (expectedCtrlGen <= 0 || this.stateMachine.getActiveGeneration() !== expectedCtrlGen) {
        return this.stateMachine.getSnapshot();
      }
      const cur: ConnectionState = this.stateMachine.getState();
      if (cur === ConnectionState.DISCONNECTED) {
        return this.stateMachine.getSnapshot();
      }
      return await this.stopSessionInternal(reason, true, !isControlledSwitchCleanup);
    });
  }

  public hasActiveReconnectContext(): boolean {
    return this.lastProfile !== null && this.lastDnsPolicy !== null && this.lastTunConfig !== null;
  }

  /**
   * Unified stop-confirmed reconnect entry for desktop widget / cold-start notification callers
   * that supply an external launcher (e.g. Index.handleToggleConnection) using fresh persisted
   * profile + confirmed split scope. NEVER invokes onReadyToLaunch until the old session is
   * genuinely confirmed disconnected for the same (stopGeneration, ctrlGeneration, requestId).
   */
  public requestExternalConfirmedReconnect(
    source: ConfirmedRebuildSource,
    reason: string,
    onReadyToLaunch: () => void
  ): Promise<ConnectionStateSnapshot> {
    return this.requestConfirmedRebuild(source, reason, onReadyToLaunch);
  }

  public handleNotificationAction(action: string): Promise<ConnectionStateSnapshot> {
    if (action === 'disconnect') {
      this.telemetry.recordManualIntervention('notification_disconnect');
      this.systemEnd?.sessionStopped();
      this.autoRecoveryRevision = (this.autoRecoveryRevision ?? 0) + 1;
      this.pendingAutoRecovery = null;
      this.manuallyStoppedOrRevoked = true;
      this.clearControlledRebuildStop('notification_disconnect');
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelPendingRebuild('notification_disconnect');
      }
      return this.enqueueOp(() => this.stopSessionInternal('notification_disconnect', true));
    }
    if (action === 'reconnect') {
      this.telemetry.recordManualIntervention('notification_reconnect');
      return this.requestConfirmedRebuild('notification_reconnect', 'notification_reconnect');
    }
    return Promise.resolve(this.stateMachine.getSnapshot());
  }

  public isUiChannelEligibleForDirectProbe(): E2EChannelEligibility {
    const splitMode: SplitTunnelMode = this.lastTunConfig !== null
      ? this.lastTunConfig.splitMode
      : SplitTunnelMode.ALLOW_LIST;
    const splitBundles: Array<string> = this.lastTunConfig !== null
      ? this.lastTunConfig.splitBundleNames
      : [];
    return ConnectionDiagnostics.assessUiProbeChannelEligibility(
      this.lastDefaultRoute,
      splitMode,
      splitBundles,
      this.probeService.getSelfBundleName(),
      false
    );
  }

  /** Bumps on network events, session starts and stops, and config changes such as a node switch. */
  public getVerifyEpoch(): number {
    return this.verifyEpoch;
  }

  public invalidateInFlightVerification(reason: string): void {
    this.verifyEpoch = (this.verifyEpoch ?? 0) + 1;
    this.externalVerifyBaseline = null;
    this.externalVerifyEpoch = 0;
    if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.recordMarker === 'function') {
      this.telemetry.recordMarker(`verify_invalidated:${reason}:epoch=${this.verifyEpoch}`);
    }
    this.notifyMetricsWaiters();
  }

  public notifyMetricsWaiters(): void {
    if (!Array.isArray(this.pendingMetricsWaiters) || this.pendingMetricsWaiters.length === 0) {
      return;
    }
    const copy: Array<() => void> = this.pendingMetricsWaiters.slice();
    for (let i = 0; i < copy.length; i++) {
      try {
        copy[i]();
      } catch (_err) {
        // isolate individual waiter errors
      }
    }
  }

  private isSnapshotFreshForVerify(
    snap: ExtensionRuntimeSnapshot,
    minSampleSeq: number,
    minUpdatedAtMs: number,
    expectedExtGen: number,
    expectedNetEpoch: number
  ): boolean {
    if (snap.coreMetrics === undefined) {
      return false;
    }
    if (expectedExtGen > 0 && snap.generation > 0 && snap.generation !== expectedExtGen) {
      return false;
    }
    const snapNetEpoch: number = snap.networkEpoch !== undefined && snap.networkEpoch > 0
      ? snap.networkEpoch
      : expectedNetEpoch;
    if (expectedNetEpoch > 0 && snapNetEpoch !== expectedNetEpoch) {
      return false;
    }
    const snapSeq: number = snap.metricsSampleSeq !== undefined ? snap.metricsSampleSeq : 0;
    const snapTime: number = snap.coreMetrics.sampledAtMs > 0 ? snap.coreMetrics.sampledAtMs : snap.updatedAtMs;
    if (snapSeq > 0 && minSampleSeq > 0) {
      return snapSeq > minSampleSeq;
    }
    if (snapSeq > minSampleSeq) {
      return true;
    }
    return snapTime > minUpdatedAtMs || snap.updatedAtMs > minUpdatedAtMs;
  }

  private awaitFreshExtensionSnapshot(
    minSampleSeq: number,
    minUpdatedAtMs: number,
    expectedExtGen: number,
    expectedNetEpoch: number,
    expectedVerifyEpoch: number,
    timeoutMs: number = 2500
  ): Promise<FreshSnapshotWaitResult> {
    const bridge = this.probeService.getBridge();
    const immediate: ExtensionRuntimeSnapshot = bridge.loadExtensionSnapshot();
    if (this.disposed || this.verifyEpoch !== expectedVerifyEpoch) {
      return Promise.resolve<FreshSnapshotWaitResult>({
        ok: false,
        invalidated: true,
        timedOut: false,
        snapshot: immediate
      });
    }
    if (this.isSnapshotFreshForVerify(immediate, minSampleSeq, minUpdatedAtMs, expectedExtGen, expectedNetEpoch)) {
      return Promise.resolve<FreshSnapshotWaitResult>({
        ok: true,
        invalidated: false,
        timedOut: false,
        snapshot: immediate
      });
    }

    const boundedTimeout: number = timeoutMs > 50 ? timeoutMs : 50;
    return new Promise<FreshSnapshotWaitResult>((resolve: (val: FreshSnapshotWaitResult) => void) => {
      let settled: boolean = false;
      let fallbackTimerId: number = -1;
      let deadlineTimerId: number = -1;

      const finish = (ok: boolean, invalidated: boolean, timedOut: boolean, snap: ExtensionRuntimeSnapshot): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (fallbackTimerId !== -1) {
          clearTimeout(fallbackTimerId);
          fallbackTimerId = -1;
        }
        if (deadlineTimerId !== -1) {
          clearTimeout(deadlineTimerId);
          deadlineTimerId = -1;
        }
        const idx: number = this.pendingMetricsWaiters.indexOf(checkNow);
        if (idx >= 0) {
          this.pendingMetricsWaiters.splice(idx, 1);
        }
        resolve({
          ok: ok,
          invalidated: invalidated,
          timedOut: timedOut,
          snapshot: snap
        });
      };

      const checkNow = (): void => {
        if (settled) {
          return;
        }
        const cur: ExtensionRuntimeSnapshot = bridge.loadExtensionSnapshot();
        if (this.disposed || this.verifyEpoch !== expectedVerifyEpoch) {
          finish(false, true, false, cur);
          return;
        }
        if (this.isSnapshotFreshForVerify(cur, minSampleSeq, minUpdatedAtMs, expectedExtGen, expectedNetEpoch)) {
          finish(true, false, false, cur);
        }
      };

      this.pendingMetricsWaiters.push(checkNow);

      // Single bounded fallback check in case IPC event wakeup is delayed; ZERO background polling!
      const fallbackDelay: number = boundedTimeout > 350 ? 350 : Math.floor(boundedTimeout / 2);
      if (fallbackDelay > 0 && fallbackDelay < boundedTimeout) {
        fallbackTimerId = setTimeout(() => {
          fallbackTimerId = -1;
          checkNow();
        }, fallbackDelay);
      }

      deadlineTimerId = setTimeout(() => {
        deadlineTimerId = -1;
        const latest: ExtensionRuntimeSnapshot = bridge.loadExtensionSnapshot();
        if (this.disposed || this.verifyEpoch !== expectedVerifyEpoch) {
          finish(false, true, false, latest);
          return;
        }
        if (this.isSnapshotFreshForVerify(latest, minSampleSeq, minUpdatedAtMs, expectedExtGen, expectedNetEpoch)) {
          finish(true, false, false, latest);
          return;
        }
        finish(false, false, true, latest);
      }, boundedTimeout);
    });
  }

  public async runAuthorizedEndToEndVerify(
    probeUrl: string,
    forceManual: boolean,
    boundProfileId: string = '',
    independentEgressConfirmed: boolean = false,
    freshSnapshotTimeoutMs: number = 2500
  ): Promise<EndToEndEvidence> {
    const now: number = Date.now();
    const myVerifyEpoch: number = this.verifyEpoch;
    const targetProfileId: string = boundProfileId.trim().length > 0
      ? boundProfileId.trim()
      : this.sessionProfileId();
    const networkOnline: boolean = this.reconnectPolicy.isNetworkAvailable();
    if (!networkOnline) {
      this.lastEndToEnd = ConnectionDiagnostics.classifyEndToEndOutcome(
        false,
        0,
        false,
        false,
        false,
        '底层物理网络离线，未执行无效重试与探测',
        now
      );
      await this.pushNotificationUpdate();
      return this.lastEndToEnd;
    }

    const eligibility: E2EChannelEligibility = this.isUiChannelEligibleForDirectProbe();
    if (!eligibility.eligible) {
      this.lastEndToEnd = {
        status: 'CHANNEL_BYPASSED',
        latencyMs: 0,
        checkedAtMs: now,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: `${eligibility.reasonCode}: ${eligibility.detail}`
      };
      this.telemetry.recordMarker(`e2e_channel_ineligible:${eligibility.reasonCode}`);
      await this.pushNotificationUpdate();
      return this.lastEndToEnd;
    }

    if (!forceManual) {
      const allowance = this.probeGate.canRunProbe(now, this.isScreenActive, networkOnline, false);
      if (!allowance.allowed) {
        this.telemetry.recordMarker(`e2e_probe_skipped:${allowance.reason}`);
        return this.lastEndToEnd;
      }
    }

    // Step 1: Request & await a genuinely FRESH pre-probe snapshot matching (session gen, networkEpoch, metricsSampleSeq)
    const initExt: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const initSeq: number = initExt.metricsSampleSeq !== undefined ? initExt.metricsSampleSeq : 0;
    const initUpdatedAt: number = initExt.coreMetrics !== undefined && initExt.coreMetrics.sampledAtMs > 0
      ? initExt.coreMetrics.sampledAtMs
      : initExt.updatedAtMs;
    const expectedExtGen: number = this.getTargetExtensionGeneration();
    const expectedInitNetEpoch: number = initExt.networkEpoch !== undefined && initExt.networkEpoch > 0
      ? initExt.networkEpoch
      : 0;

    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    const beforeWait: FreshSnapshotWaitResult = await this.awaitFreshExtensionSnapshot(
      initSeq,
      initUpdatedAt,
      expectedExtGen,
      expectedInitNetEpoch,
      myVerifyEpoch,
      freshSnapshotTimeoutMs
    );
    if (beforeWait.invalidated || this.verifyEpoch !== myVerifyEpoch) {
      const invRes: EndToEndEvidence = {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: '检查期间发生切网、换节点或断开，已作废本次结果'
      };
      this.lastEndToEnd = invRes;
      return invRes;
    }
    if (beforeWait.timedOut || !beforeWait.ok) {
      const timeoutRes: EndToEndEvidence = {
        status: 'VERIFY_SAMPLE_TIMEOUT',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: '未获取到请求前最新流量采样（超时），未判定直连或断流，请稍后重试'
      };
      this.lastEndToEnd = timeoutRes;
      await this.pushNotificationUpdate();
      return timeoutRes;
    }

    const beforeExt: ExtensionRuntimeSnapshot = beforeWait.snapshot;
    this.syncObservedExtensionGeneration(0, beforeExt.generation);
    this.ingestExtensionMetrics(beforeExt);
    const beforeCapturedAtMs: number = Date.now();
    const beforeExtGen: number = beforeExt.generation > 0 ? beforeExt.generation : expectedExtGen;
    const beforeNetEpoch: number = beforeExt.networkEpoch !== undefined && beforeExt.networkEpoch > 0
      ? beforeExt.networkEpoch
      : 1;
    const beforeSeq: number = beforeExt.metricsSampleSeq !== undefined ? beforeExt.metricsSampleSeq : 0;
    const beforeSampledAt: number = beforeExt.coreMetrics !== undefined && beforeExt.coreMetrics.sampledAtMs > 0
      ? beforeExt.coreMetrics.sampledAtMs
      : beforeExt.updatedAtMs;
    const beforeSessionId: number = beforeExt.coreMetrics !== undefined ? beforeExt.coreMetrics.sessionId : 0;
    const beforeRx: number = beforeExt.coreMetrics !== undefined ? beforeExt.coreMetrics.tunRxBytes : 0;
    const beforeTx: number = beforeExt.coreMetrics !== undefined ? beforeExt.coreMetrics.tunTxBytes : 0;

    this.lastEndToEnd = {
      status: 'VERIFYING',
      latencyMs: 0,
      checkedAtMs: beforeCapturedAtMs,
      usedDirectFallback: false,
      boundProfileId: targetProfileId,
      detail: '正在通过预期隧道执行非缓存连接检查...'
    };
    this.telemetry.recordAppActiveProbe();
    await this.pushNotificationUpdate();

    const rawRes: EndToEndEvidence = await EndToEndProbeService.verifyAuthorizedEndpoint(probeUrl, networkOnline, 5000);
    if (this.verifyEpoch !== myVerifyEpoch || this.disposed) {
      const invLate: EndToEndEvidence = {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: '检查期间发生切网、换节点或断开，迟到结果已作废，不会记入新节点'
      };
      this.lastEndToEnd = invLate;
      return invLate;
    }
    if (rawRes.status === 'UNTESTED') {
      this.lastEndToEnd = rawRes;
      return rawRes;
    }
    if (rawRes.status === 'TARGET_ERROR') {
      const targetErrRes: EndToEndEvidence = {
        status: 'TARGET_ERROR',
        latencyMs: rawRes.latencyMs,
        checkedAtMs: rawRes.checkedAtMs,
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: rawRes.detail
      };
      this.lastEndToEnd = targetErrRes;
      await this.pushNotificationUpdate();
      return targetErrRes;
    }

    // Step 2: Request & await a genuinely FRESH post-probe snapshot with strictly newer sampleSeq/timestamp
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    const afterWait: FreshSnapshotWaitResult = await this.awaitFreshExtensionSnapshot(
      beforeSeq,
      beforeSampledAt,
      beforeExtGen,
      beforeNetEpoch,
      myVerifyEpoch,
      freshSnapshotTimeoutMs
    );
    if (afterWait.invalidated || this.verifyEpoch !== myVerifyEpoch) {
      const invAfter: EndToEndEvidence = {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: '检查期间发生切网、换节点或断开，迟到结果已作废，不会记入新节点'
      };
      this.lastEndToEnd = invAfter;
      return invAfter;
    }

    const afterExt: ExtensionRuntimeSnapshot = afterWait.snapshot;
    if (afterWait.ok) {
      this.syncObservedExtensionGeneration(0, afterExt.generation);
      this.ingestExtensionMetrics(afterExt);
    }
    const afterHasMetrics: boolean = afterWait.ok && afterExt.coreMetrics !== undefined;
    const afterSessionId: number = afterHasMetrics ? (afterExt.coreMetrics?.sessionId ?? 0) : 0;
    const afterRx: number = afterHasMetrics ? (afterExt.coreMetrics?.tunRxBytes ?? 0) : 0;
    const afterTx: number = afterHasMetrics ? (afterExt.coreMetrics?.tunTxBytes ?? 0) : 0;
    const afterNetEpoch: number = afterExt.networkEpoch !== undefined && afterExt.networkEpoch > 0
      ? afterExt.networkEpoch
      : beforeNetEpoch;

    const otherNode: boolean = this.verifyEpoch !== myVerifyEpoch; // found out from the snapshot just read
    if (afterWait.ok && (afterNetEpoch !== beforeNetEpoch || otherNode)) {
      const epochDriftRes: EndToEndEvidence = {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: targetProfileId,
        detail: otherNode ? '检查期间已自动换到备用节点，本次结果作废' : '检查期间底层物理网络已切换，旧采样已作废'
      };
      this.lastEndToEnd = epochDriftRes;
      await this.pushNotificationUpdate();
      return epochDriftRes;
    }

    const res: EndToEndEvidence = ConnectionDiagnostics.corroborateEndToEndWithTunDelta(
      rawRes,
      afterHasMetrics,
      beforeRx,
      beforeTx,
      afterRx,
      afterTx,
      beforeSessionId,
      afterSessionId,
      afterWait.ok && !afterWait.timedOut,
      independentEgressConfirmed,
      targetProfileId
    );

    const okProbe: boolean = res.status === 'VERIFIED_EXPECTED_CHANNEL' ||
      res.status === 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED' ||
      res.status === 'TARGET_ERROR' ||
      res.status === 'VERIFY_SAMPLE_TIMEOUT';
    this.probeGate.recordProbeOutcome(Date.now(), okProbe);
    this.lastEndToEnd = res;
    if (res.status === 'VERIFIED_EXPECTED_CHANNEL' && res.independentEgressConfirmed === true) {
      this.telemetry.recordEndToEndLatency(res.latencyMs);
      if (
        !res.usedDirectFallback &&
        res.corroboratedByTunDelta === true &&
        afterNetEpoch === beforeNetEpoch
      ) {
        const recSummary = afterExt.recoverySummary;
        const confirmDelivered: boolean = this.sendRuntimeCommand(
          'CONFIRM_BUSINESS_RECOVERY',
          '',
          '',
          0,
          true,
          undefined,
          undefined,
          undefined,
          undefined,
          res.checkedAtMs,
          afterSessionId,
          recSummary?.episodeId,
          recSummary?.actionId,
          beforeCapturedAtMs,
          afterNetEpoch
        );
        if (!confirmDelivered) {
          this.telemetry.recordMarker(`confirm_business_recovery_write_failed:sess=${afterSessionId}`);
        }
      }
    }

    const evidence: LayeredConnectionEvidence = this.getLayeredEvidence();
    if (
      this.activeStage2Mode &&
      evidence.healthAssessment.isFakeConnectionSuspected &&
      evidence.healthAssessment.shouldTriggerBoundedRecovery
    ) {
      await this.handleSuspectedFakeConnection(evidence.healthAssessment.summary, res.status);
    }

    await this.pushNotificationUpdate();
    return res;
  }

  /**
   * User-initiated external-app verification Step 1 (conservative default when LinkFlow itself is not in scope):
   * - Never expands VPN scope and sends zero automatic external requests.
   * - Waits for a fresh matching BEFORE snapshot from Extension so subsequent delta is accurate.
   */
  public async beginExternalAppVerificationAsync(
    boundProfileId: string = '',
    timeoutMs: number = 2500
  ): Promise<ExternalVerificationStartResult> {
    if (!this.reconnectPolicy.isNetworkAvailable()) {
      return {
        ok: false,
        status: 'OFFLINE_PHYSICAL',
        baseline: null,
        detail: '当前无可用网络，无法开始检查。'
      };
    }
    const myVerifyEpoch: number = this.verifyEpoch;
    const targetProfileId: string = boundProfileId.trim().length > 0
      ? boundProfileId.trim()
      : this.sessionProfileId();
    const initExt: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const initSeq: number = initExt.metricsSampleSeq !== undefined ? initExt.metricsSampleSeq : 0;
    const initUpdatedAt: number = initExt.coreMetrics !== undefined && initExt.coreMetrics.sampledAtMs > 0
      ? initExt.coreMetrics.sampledAtMs
      : initExt.updatedAtMs;
    const expectedExtGen: number = this.getTargetExtensionGeneration();
    const expectedNetEpoch: number = initExt.networkEpoch !== undefined && initExt.networkEpoch > 0
      ? initExt.networkEpoch
      : 0;

    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    const waitRes: FreshSnapshotWaitResult = await this.awaitFreshExtensionSnapshot(
      initSeq,
      initUpdatedAt,
      expectedExtGen,
      expectedNetEpoch,
      myVerifyEpoch,
      timeoutMs
    );
    if (waitRes.invalidated || this.verifyEpoch !== myVerifyEpoch) {
      this.externalVerifyBaseline = null;
      this.externalVerifyEpoch = 0;
      return {
        ok: false,
        status: 'VERIFY_INVALIDATED',
        baseline: null,
        detail: '检查期间发生切网、换节点或断开，已取消本次检查。'
      };
    }
    if (waitRes.timedOut || !waitRes.ok) {
      return {
        ok: false,
        status: 'VERIFY_SAMPLE_TIMEOUT',
        baseline: null,
        detail: '暂未获取到最新流量采样（超时），未判定直连或断流，请稍后再试。'
      };
    }

    const extSnap: ExtensionRuntimeSnapshot = waitRes.snapshot;
    this.syncObservedExtensionGeneration(0, extSnap.generation);
    this.ingestExtensionMetrics(extSnap);
    if (this.verifyEpoch !== myVerifyEpoch) {
      return {
        ok: false,
        status: 'VERIFY_INVALIDATED',
        baseline: null,
        detail: '检查期间已自动换到备用节点，已取消本次检查。'
      };
    }
    const em: ExtensionCoreMetrics | undefined = extSnap.coreMetrics;
    if (em === undefined || !em.running || em.tunChannelAlive === false) {
      this.externalVerifyBaseline = null;
      this.externalVerifyEpoch = 0;
      return {
        ok: false,
        status: 'TUNNEL_FAILURE',
        baseline: null,
        detail: '当前隧道或核心未就绪，请先确认连接状态。'
      };
    }
    const extGen: number = extSnap.generation > 0 ? extSnap.generation : expectedExtGen;
    const netEpoch: number = extSnap.networkEpoch !== undefined && extSnap.networkEpoch > 0
      ? extSnap.networkEpoch
      : 1;
    const recSummary = extSnap.recoverySummary;
    const baseline: ExternalVerificationBaseline = {
      generation: this.activeCtrlGeneration,
      extensionGeneration: extGen,
      coreSessionId: em.sessionId,
      networkEpoch: netEpoch,
      recoveryActionId: recSummary !== undefined ? recSummary.actionId : 0,
      recoveryCompletedAtMs: recSummary !== undefined ? recSummary.lastRecoveryCompletedAtMs : 0,
      boundProfileId: targetProfileId,
      sampleSeq: extSnap.metricsSampleSeq !== undefined ? extSnap.metricsSampleSeq : 0,
      beforeRxBytes: em.tunRxBytes,
      beforeTxBytes: em.tunTxBytes,
      capturedAtMs: Date.now()
    };
    this.externalVerifyBaseline = baseline;
    this.externalVerifyEpoch = myVerifyEpoch;
    this.telemetry.recordMarker(
      `ext_verify_async_baseline:gen=${baseline.generation}:extGen=${extGen}:sess=${baseline.coreSessionId}:netEpoch=${netEpoch}:seq=${baseline.sampleSeq ?? 0}`
    );
    return {
      ok: true,
      status: 'BASELINE_READY',
      baseline: baseline,
      detail: '已记录当前流量起点。请前往已选应用打开一个新网页，再回来查看检查结果。'
    };
  }

  /**
   * User-initiated external-app verification Step 2:
   * - Awaits a fresh AFTER snapshot strictly newer than baseline.sampleSeq / capturedAtMs.
   * - Invalidates cleanly if network switched, node switched, or session disconnected.
   * - Without independent egress confirmation, positive TUN Rx/Tx delta reports
   *   TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED ("已观察到流量，出口未确认").
   */
  public async completeExternalAppVerificationAsync(
    expectedExitMatched: boolean = false,
    independentEgressConfirmed: boolean = false,
    note: string = '',
    timeoutMs: number = 2500
  ): Promise<EndToEndEvidence> {
    const capturedBaseline: ExternalVerificationBaseline | null = this.externalVerifyBaseline;
    const boundEpoch: number = this.externalVerifyEpoch;
    const currentProfileId: string = this.sessionProfileId();
    if (capturedBaseline === null || (boundEpoch > 0 && boundEpoch !== this.verifyEpoch)) {
      this.externalVerifyBaseline = null;
      this.externalVerifyEpoch = 0;
      const invRes: EndToEndEvidence = {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: capturedBaseline?.boundProfileId ?? currentProfileId,
        detail: '检查期间已发生切网、换节点或断开，旧记录已作废，请重新开始检查'
      };
      this.lastEndToEnd = invRes;
      await this.pushNotificationUpdate();
      return invRes;
    }

    const expectedExtGen: number = capturedBaseline.extensionGeneration ?? this.getTargetExtensionGeneration();
    const expectedNetEpoch: number = capturedBaseline.networkEpoch ?? 0;
    const minSeq: number = capturedBaseline.sampleSeq ?? 0;
    const minTs: number = capturedBaseline.capturedAtMs;

    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    const waitRes: FreshSnapshotWaitResult = await this.awaitFreshExtensionSnapshot(
      minSeq,
      minTs,
      expectedExtGen,
      expectedNetEpoch,
      boundEpoch,
      timeoutMs
    );
    if (waitRes.invalidated || (boundEpoch > 0 && boundEpoch !== this.verifyEpoch)) {
      this.externalVerifyBaseline = null;
      this.externalVerifyEpoch = 0;
      const invLate: EndToEndEvidence = {
        status: 'VERIFY_INVALIDATED',
        latencyMs: 0,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        corroboratedByTunDelta: false,
        independentEgressConfirmed: false,
        boundProfileId: capturedBaseline.boundProfileId ?? currentProfileId,
        detail: '检查期间发生切网、换节点或断开，迟到结果已作废'
      };
      this.lastEndToEnd = invLate;
      await this.pushNotificationUpdate();
      return invLate;
    }

    const extSnap: ExtensionRuntimeSnapshot = waitRes.snapshot;
    if (waitRes.ok) {
      this.syncObservedExtensionGeneration(0, extSnap.generation);
      this.ingestExtensionMetrics(extSnap);
    }
    const em: ExtensionCoreMetrics | undefined = waitRes.ok ? extSnap.coreMetrics : undefined;
    const hasTelemetry: boolean = em !== undefined;
    const coreRunning: boolean = hasTelemetry && em!.running && extSnap.coreRunning === true;
    const tunAlive: boolean = hasTelemetry && em!.tunChannelAlive !== false;
    const afterRx: number = hasTelemetry ? em!.tunRxBytes : 0;
    const afterTx: number = hasTelemetry ? em!.tunTxBytes : 0;
    const curSessId: number = hasTelemetry ? em!.sessionId : 0;
    const curExtGen: number = extSnap.generation > 0 ? extSnap.generation : expectedExtGen;
    const curNetEpoch: number = extSnap.networkEpoch !== undefined && extSnap.networkEpoch > 0
      ? extSnap.networkEpoch
      : expectedNetEpoch;
    const recSummary = extSnap.recoverySummary;
    const curActionId: number = recSummary?.actionId ?? 0;
    const curRecoveryCompletedAtMs: number = recSummary?.lastRecoveryCompletedAtMs ?? 0;

    const res: EndToEndEvidence = ConnectionDiagnostics.evaluateExternalAppVerification(
      capturedBaseline,
      this.activeCtrlGeneration,
      curSessId,
      coreRunning,
      tunAlive,
      hasTelemetry,
      afterRx,
      afterTx,
      expectedExitMatched,
      0,
      note,
      Date.now(),
      curExtGen,
      curNetEpoch,
      curActionId,
      curRecoveryCompletedAtMs,
      waitRes.ok && !waitRes.timedOut,
      independentEgressConfirmed ? 'explicit_expected_exit' : 'traffic_only_unconfirmed',
      this.sessionProfileId()
    );

    this.lastEndToEnd = res;
    if (
      res.status === 'VERIFIED_EXPECTED_CHANNEL' ||
      res.status === 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED' ||
      res.status === 'VERIFY_INVALIDATED'
    ) {
      this.externalVerifyBaseline = null;
      this.externalVerifyEpoch = 0;
    }
    if (res.status === 'VERIFIED_EXPECTED_CHANNEL' && res.independentEgressConfirmed === true) {
      if (!res.usedDirectFallback && res.corroboratedByTunDelta === true) {
        this.sendRuntimeCommand(
          'CONFIRM_BUSINESS_RECOVERY',
          '',
          '',
          0,
          true,
          undefined,
          undefined,
          undefined,
          undefined,
          res.checkedAtMs,
          curSessId,
          recSummary?.episodeId,
          recSummary?.actionId,
          capturedBaseline.capturedAtMs,
          curNetEpoch
        );
      }
    }
    await this.pushNotificationUpdate();
    return res;
  }

  public cancelExternalAppVerification(): void {
    this.externalVerifyBaseline = null;
    this.externalVerifyEpoch = 0;
  }

  /**
   * Captures a fresh pre-request TUN byte baseline tied to the active UI generation,
   * Extension generation, core session, physical networkEpoch, and latest recovery action
   * before initiating a new uncached request from an included third-party app (e.g., browser).
   */
  public beginExternalAppVerificationBaseline(): ExternalVerificationBaseline | null {
    const now: number = Date.now();
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const prevExtGen: number = this.activeExtensionGeneration ?? 0;
    if (extSnap.generation > 0 && extSnap.generation >= prevExtGen) {
      this.activeExtensionGeneration = extSnap.generation;
    }
    this.ingestExtensionMetrics(extSnap);
    const em: ExtensionCoreMetrics | undefined = extSnap.coreMetrics;
    if (em === undefined || !em.running || em.tunChannelAlive === false) {
      this.externalVerifyBaseline = null;
      return null;
    }
    const extGen: number = extSnap.generation > 0
      ? extSnap.generation
      : ((this.activeExtensionGeneration ?? 0) > 0 ? this.activeExtensionGeneration : this.activeCtrlGeneration);
    const netEpoch: number = extSnap.networkEpoch !== undefined && extSnap.networkEpoch > 0
      ? extSnap.networkEpoch
      : 1;
    const recSummary = extSnap.recoverySummary;
    const baseline: ExternalVerificationBaseline = {
      generation: this.activeCtrlGeneration,
      extensionGeneration: extGen,
      coreSessionId: em.sessionId,
      networkEpoch: netEpoch,
      recoveryActionId: recSummary !== undefined ? recSummary.actionId : 0,
      recoveryCompletedAtMs: recSummary !== undefined ? recSummary.lastRecoveryCompletedAtMs : 0,
      boundProfileId: this.sessionProfileId(),
      sampleSeq: extSnap.metricsSampleSeq !== undefined ? extSnap.metricsSampleSeq : 0,
      beforeRxBytes: em.tunRxBytes,
      beforeTxBytes: em.tunTxBytes,
      capturedAtMs: now
    };
    this.externalVerifyBaseline = baseline;
    this.telemetry.recordMarker(
      `ext_verify_baseline:gen=${baseline.generation}:extGen=${extGen}:sess=${baseline.coreSessionId}:netEpoch=${netEpoch}:rx=${baseline.beforeRxBytes}:tx=${baseline.beforeTxBytes}`
    );
    return baseline;
  }

  public getExternalVerificationBaseline(): ExternalVerificationBaseline | null {
    return this.externalVerifyBaseline;
  }

  /**
   * Records a user-observed uncached request made from an included third-party app
   * (e.g., system browser after overnight lock screen), strictly verifying fresh
   * same-session, same-extension-generation, same-networkEpoch post-recovery
   * bidirectional TUN byte delta and expected exit match.
   */
  public async recordExternalAppVerification(
    latencyMs: number,
    expectedExitMatched: boolean,
    note: string
  ): Promise<EndToEndEvidence> {
    const now: number = Date.now();
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const prevExtGen: number = this.activeExtensionGeneration ?? 0;
    if (extSnap.generation > 0 && extSnap.generation >= prevExtGen) {
      this.activeExtensionGeneration = extSnap.generation;
    }
    this.ingestExtensionMetrics(extSnap);
    const em: ExtensionCoreMetrics | undefined = extSnap.coreMetrics;
    const hasTelemetry: boolean = em !== undefined;
    const coreRunning: boolean = hasTelemetry && em!.running && extSnap.coreRunning === true;
    const tunAlive: boolean = hasTelemetry && em!.tunChannelAlive !== false;
    const afterRx: number = hasTelemetry ? em!.tunRxBytes : 0;
    const afterTx: number = hasTelemetry ? em!.tunTxBytes : 0;
    const curSessId: number = hasTelemetry ? em!.sessionId : 0;
    const curExtGen: number = extSnap.generation > 0
      ? extSnap.generation
      : ((this.activeExtensionGeneration ?? 0) > 0 ? this.activeExtensionGeneration : this.activeCtrlGeneration);
    const curNetEpoch: number = extSnap.networkEpoch !== undefined && extSnap.networkEpoch > 0
      ? extSnap.networkEpoch
      : 1;
    const recSummary = extSnap.recoverySummary;
    const curActionId: number = recSummary?.actionId ?? 0;
    const curRecoveryCompletedAtMs: number = recSummary?.lastRecoveryCompletedAtMs ?? 0;
    const capturedBaseline: ExternalVerificationBaseline | null = this.externalVerifyBaseline;

    const res: EndToEndEvidence = ConnectionDiagnostics.evaluateExternalAppVerification(
      capturedBaseline,
      this.activeCtrlGeneration,
      curSessId,
      coreRunning,
      tunAlive,
      hasTelemetry,
      afterRx,
      afterTx,
      expectedExitMatched,
      latencyMs,
      note,
      now,
      curExtGen,
      curNetEpoch,
      curActionId,
      curRecoveryCompletedAtMs
    );
    this.lastEndToEnd = res;
    if (res.status === 'VERIFIED_EXPECTED_CHANNEL') {
      this.telemetry.recordEndToEndLatency(res.latencyMs);
      // Consume baseline so a subsequent request must capture a fresh baseline again.
      this.externalVerifyBaseline = null;
      if (!res.usedDirectFallback && res.corroboratedByTunDelta === true && capturedBaseline !== null) {
        this.sendRuntimeCommand(
          'CONFIRM_BUSINESS_RECOVERY',
          '',
          '',
          0,
          true,
          undefined,
          undefined,
          undefined,
          undefined,
          res.checkedAtMs,
          curSessId,
          recSummary?.episodeId,
          recSummary?.actionId,
          capturedBaseline.capturedAtMs,
          curNetEpoch
        );
      }
    }
    await this.pushNotificationUpdate();
    return res;
  }

  public canRunBoundedProbe(): boolean {
    const check = this.probeGate.canRunProbe(
      Date.now(),
      this.isScreenActive,
      this.reconnectPolicy.isNetworkAvailable(),
      false
    );
    return check.allowed;
  }

  public syncStateFromRuntime(): ConnectionStateSnapshot {
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    this.telemetry.updateIoStats(this.probeService.getBridge().getIoStats());

    if (!this.activeStage2Mode) {
      const curState: ConnectionState = this.stateMachine.getSnapshot().state;
      const pendingVerifier: boolean = this.stopVerifier !== undefined &&
        this.stopVerifier !== null &&
        this.stopVerifier.isPending();
      if (curState === ConnectionState.DISCONNECTING || pendingVerifier) {
        const stopSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
        const doneNow: number = Date.now();
        const gen: number = this.stateMachine.getActiveGeneration();
        if (stopSnap.phase === Stage1ProbePhase.ERROR) {
          if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
            this.stopVerifier.cancel();
          }
          const codeStr: string = stopSnap.coreErrorCode ?? `VPN_${stopSnap.lastErrorCode}`;
          this.stateMachine.enterFailed(gen, codeStr, stopSnap.lastErrorMessage, doneNow);
          this.telemetry.recordDisconnect(`stop_error:${codeStr}`, doneNow, false);
          void this.pushNotificationUpdate();
        } else if (stopSnap.phase === Stage1ProbePhase.IDLE) {
          if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
            this.stopVerifier.cancel();
          }
          if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
            this.reattachVerifier.cancel();
          }
          const stopReason: string = (this.pendingStopReason !== undefined && this.pendingStopReason.length > 0)
            ? this.pendingStopReason
            : 'delayed_stop_confirmed';
          this.stateMachine.completeDisconnected(gen, stopSnap.note, doneNow);
          this.telemetry.recordDisconnect(stopReason, doneNow, false);
          if (typeof this.telemetry.resetActiveSessionUptime === 'function') {
            this.telemetry.resetActiveSessionUptime();
          }
          if (this.trafficHistoryStore !== null) {
            this.trafficHistoryStore.endActiveSession(doneNow, stopReason);
          }
          this.rateTracker.reset();
          if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
            this.activeScopeTracker.clear();
          }
          void this.notificationService.cancelCard();
          this.pendingStopReason = '';
        }
      } else if (curState === ConnectionState.DISCONNECTED || curState === ConnectionState.FAILED || curState === ConnectionState.ACTION_REQUIRED) {
        if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
          this.activeScopeTracker.clear();
        }
      }
      this.absorbSystemMarkers();
      this.systemEnd?.follow(this.getSystemEndSituation(), Date.now());
      this.backgroundKeep?.follow(this.wishForBackgroundKeep(), this.uiVisible);
      return this.stateMachine.getSnapshot();
    }

    const vpnSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
    const differentOwner: boolean = VpnStateReconciler.hasOwnerConflict(vpnSnap.generation, vpnSnap.requestId, extSnap);
    if (!differentOwner) {
      this.vpnLoss?.observe(extSnap);
    }
    if (!this.reattachVerificationPending && !differentOwner) {
      this.ingestExtensionMetrics(extSnap);
    }
    this.reconcileIntoStateMachine(vpnSnap, extSnap);
    if (!differentOwner) {
      this.maybeRequestMetricsSync(undefined, extSnap);
      // Not while a record from before is being checked: its process may be gone.
      if (!this.reattachVerificationPending && typeof this.probeService.holdVpnProcess === 'function') {
        this.probeService.holdVpnProcess(extSnap);
      }
    }
    this.absorbSystemMarkers();
    if (this.startRefusedBehind === true && this.uiVisible && this.stateMachine.getState() === ConnectionState.RETRYING &&
      this.retryScheduler.hasPending()) {
      this.putOffStart(this.stateMachine.getActiveGeneration(), Date.now()); // the next try need not wait for its turn any more
    }
    this.systemEnd?.follow(this.getSystemEndSituation(), Date.now());
    this.backgroundKeep?.follow(this.wishForBackgroundKeep(), this.uiVisible);
    void this.pushNotificationUpdate();
    return this.stateMachine.getSnapshot();
  }

  /**
   * The system starts no VPN for LinkFlow in the background. systemEnd makes up for it as soon as LinkFlow is in front, and asks
   * first whether there is another VPN by then.
   */
  private putOffStart(gen: number, now: number): void {
    this.retryScheduler.cancel();
    this.reconnectPolicy.onUserManualStop();
    this.stateMachine.enterFailed(gen, 'ERR_START_REFUSED', '系统没有允许在后台启动 VPN，连接已停止。', now);
    this.systemEnd?.putOff(this.lastConfirmedScopeFingerprint ?? '', now);
  }

  public async reverifyPendingStopNow(): Promise<ConnectionStateSnapshot> {
    if (this.disposed) {
      return this.stateMachine.getSnapshot();
    }
    if (this.stopVerifier !== undefined && this.stopVerifier !== null && this.stopVerifier.isPending()) {
      await this.stopVerifier.triggerImmediateCheck();
      return this.syncStateFromRuntime();
    }
    const curState: ConnectionState = this.stateMachine.getSnapshot().state;
    const uiCtrl = this.probeService.getBridge().loadUiControlState();
    if (curState === ConnectionState.DISCONNECTING || uiCtrl.phase === Stage1ProbePhase.STOPPING) {
      await this.probeService.refreshSnapshotWithSystemCheck();
      return this.syncStateFromRuntime();
    }
    return this.stateMachine.getSnapshot();
  }

  public setAllowFreeOsMemoryOnDrop(allow: boolean): void {
    this.allowFreeOsMemoryOnDrop = allow;
    this.evaluateAndNotifyPowerPolicy(this.lastSystemPowerMode);
  }

  public isAllowFreeOsMemoryOnDrop(): boolean {
    return this.allowFreeOsMemoryOnDrop;
  }

  public onVisibilityChanged(isUiVisible: boolean, latestPower: PowerSnapshot | null): PowerTuningRecommendation {
    this.uiVisible = isUiVisible;
    this.hostAppState = isUiVisible ? 'FOREGROUND' : 'UI_HIDDEN';
    this.hostTransitionMs = Date.now();
    // Apply latest screen/power state FIRST so re-arming foreground reattach verification
    // immediately sees `isScreenActive === true` on screen wake + onPageShow!
    if (latestPower !== null) {
      this.isScreenActive = latestPower.isScreenActive;
      this.lastSystemPowerMode = latestPower.powerMode;
      if (latestPower.thermalLevel !== undefined) {
        this.lastThermalLevel = latestPower.thermalLevel;
      }
      this.telemetry.updatePowerSnapshot(latestPower);
    }
    if (isUiVisible) {
      this.backgroundKeep?.newOccasion(); // the page syncs next, and only then knows what became of the VPN
      this.rearmExtensionCommonEvent();
      if (
        (this.stopVerifier !== undefined && this.stopVerifier !== null && this.stopVerifier.isPending()) ||
        this.stateMachine.getSnapshot().state === ConnectionState.DISCONNECTING
      ) {
        void this.reverifyPendingStopNow().then(() => {
          if (this.onStatePushHook !== null) {
            this.onStatePushHook();
          }
        });
      }
      if (this.reattachVerificationPending && this.isScreenActive) {
        this.beginForegroundReverificationIfStale();
      }
    } else {
      // Stop bounded foreground recheck timer immediately on hide/screen-off (ZERO background polling!).
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.pauseForBackground();
      }
      if (
        !this.allowBackgroundRun &&
        this.activeStage2Mode &&
        this.lastFormalMode &&
        (this.stateMachine.getState() === ConnectionState.CONNECTED ||
          this.stateMachine.getState() === ConnectionState.CONNECTING ||
          this.stateMachine.getState() === ConnectionState.RETRYING)
      ) {
        this.telemetry.recordMarker('background_disallowed_graceful_stop');
        void this.stopSession();
      }
    }
    return this.evaluateAndNotifyPowerPolicy(this.lastSystemPowerMode);
  }

  public onPowerSampled(powerSnap: PowerSnapshot, isUiVisible: boolean): PowerTuningRecommendation {
    const wasScreenActive: boolean = this.isScreenActive;
    this.uiVisible = isUiVisible;
    this.isScreenActive = powerSnap.isScreenActive;
    this.lastSystemPowerMode = powerSnap.powerMode;
    if (!powerSnap.isScreenActive && this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
      this.reattachVerifier.pauseForBackground();
    }
    if (powerSnap.thermalLevel !== undefined) {
      this.lastThermalLevel = powerSnap.thermalLevel;
    }
    this.telemetry.updatePowerSnapshot(powerSnap);
    if (!wasScreenActive && powerSnap.isScreenActive && isUiVisible) {
      this.beginForegroundReverificationIfStale();
    }
    return this.evaluateAndNotifyPowerPolicy(this.lastSystemPowerMode);
  }

  public exportAnonymousDiagnosticsReport(): AnonymousDiagnosticsExport {
    this.probeService.getBridge().flushPendingEvents();
    if (this.trafficHistoryStore !== null) {
      this.trafficHistoryStore.flush(Date.now());
    }
    this.telemetry.updateIoStats(this.probeService.getBridge().getIoStats());
    const telSnap: StabilityTelemetrySnapshot = this.telemetry.getSnapshot(Date.now());
    const payload: Stage2DiagnosticReport = {
      reportVersion: '1.0.0-client-sanitized',
      generatedAtMs: Date.now(),
      stateSnapshot: this.stateMachine.getSnapshot(),
      layeredEvidence: this.getLayeredEvidence(),
      trafficRate: this.rateTracker.getLatest(),
      notificationStatus: this.notificationService.getStatus(),
      telemetry: telSnap,
      nativeProbe: this.lastNativeProbe,
      vpnProcessLink: typeof this.probeService.getVpnProcessLink === 'function' ? this.probeService.getVpnProcessLink() : null,
      reconnectAfterSystemEnd: this.systemEnd?.getReport() ?? null,
      backgroundKeepEnabled: this.backgroundKeepEnabled === true,
      backgroundKeepQuiet: this.backgroundKeepQuiet === true,
      backgroundKeep: this.backgroundKeep?.report() ?? null,
      keepTraffic: this.keepTrafficMade ?? null,
      lastConfigSummary: Sanitizer.redactText(this.lastConfigSummary)
    };
    const sanitizedJson: string = Sanitizer.redactText(JSON.stringify(payload, null, 2));
    // In memory only. The picker owns the sole destination, after the user chooses it.
    return { previewJson: sanitizedJson };
  }

  public dispose(): void {
    this.disposed = true;
    this.backgroundKeep?.dispose();
    this.invalidateInFlightVerification('controller_disposed');
    this.clearPendingRecoveryCommand('controller_disposed');
    this.retryScheduler.dispose();
    this.connectWatchdog.dispose();
    if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
      this.stopVerifier.dispose();
    }
    if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
      this.reattachVerifier.dispose();
    }
    if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
      this.rebuildGate.cancelPendingRebuild('controller_disposed');
    }
    this.onStatePushHook = null;
    this.probeService.setNetworkEventHook(null);
    this.probeService.unsubscribeExtensionState();

    // Keep the VPN status notification card alive if the independent VPN Extension
    // is still actively forwarding in the background; notify Extension that UI is gone.
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const extStillActive: boolean = extSnap.extensionAlive &&
      (extSnap.coreRunning === true || extSnap.tunFd >= 0);
    if (extStillActive) {
      this.persistRuntimePreferencePatch({
        uiVisible: false,
        allowFreeOsMemoryOnDrop: this.allowFreeOsMemoryOnDrop
      });
      this.sendRuntimeCommand('UPDATE_POWER_MODE', '', '', 0, this.reconnectPolicy.isNetworkAvailable(), undefined, undefined, false, this.allowFreeOsMemoryOnDrop);
    } else {
      void this.notificationService.cancelCard();
    }
    this.probeService.getBridge().flushPendingEvents();
  }

  private syncObservedExtensionGeneration(vpnGen: number, extGen: number): void {
    const candidate: number = extGen > vpnGen ? extGen : vpnGen;
    if (candidate > 0 && candidate >= this.activeExtensionGeneration) {
      this.activeExtensionGeneration = candidate;
    }
  }

  private getTargetExtensionGeneration(): number {
    if (this.activeExtensionGeneration > 0) {
      return this.activeExtensionGeneration;
    }
    return this.activeCtrlGeneration;
  }

  private inSyncedPushEvent: boolean = false;

  /**
   * Returns the already-synced state snapshot when invoked synchronously inside a push callback
   * that JUST completed `syncStateFromRuntime()`, avoiding redundant cross-process snapshot
   * reads and duplicate telemetry/notification work on the exact same event.
   */
  public syncOrReadStateForUi(fromPushHook: boolean = false): ConnectionStateSnapshot {
    if (fromPushHook && this.inSyncedPushEvent) {
      return this.stateMachine.getSnapshot();
    }
    return this.syncStateFromRuntime();
  }

  private rearmExtensionCommonEvent(): void {
    this.probeService.rearmExtensionStateSubscription((payload: CrossProcessStatePayload) => {
      if (this.disposed) {
        return;
      }
      const expectedExtGen: number = this.activeExtensionGeneration;
      if (expectedExtGen > 0 && !VpnEventProtocol.shouldAcceptEvent(payload.epoch, expectedExtGen)) {
        return;
      }
      if (payload.epoch > this.activeExtensionGeneration) {
        this.activeExtensionGeneration = payload.epoch;
      }
      this.notifyMetricsWaiters();
      this.syncStateFromRuntime();
      if (this.onStatePushHook !== null) {
        this.inSyncedPushEvent = true;
        try {
          this.onStatePushHook();
        } finally {
          this.inSyncedPushEvent = false;
        }
      }
    });
  }

  private enqueueOp<T>(task: () => Promise<T>): Promise<T> {
    const run = this.opChain.then(task, task);
    this.opChain = run.then(
      () => undefined,
      () => undefined
    );
    return run;
  }

  private async startStage2SessionInternal(
    profile: AuthorizedOutboundProfile,
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig,
    isDefaultRoute: boolean,
    useDryRun: boolean,
    isAutoRecovery: boolean,
    isFormalClient: boolean = false,
    scopeExpansionConfirmed: boolean = false,
    smartRouting?: SmartRoutingSelection,
    confirmedScopeFingerprint: string = '',
    requestedScopeSummary: string = '',
    extraOutbounds: Array<ExtraOutboundProfileEntry> = [],
    serviceNodeBindings: Array<string> = [],
    enforceCatalogPresetBundlesOnly: boolean = false,
    isConfirmedRebuild: boolean = false,
    clashGroupPlan: ClashCompiledGroupPlan | null = null,
    preserveRouting: boolean = false,
    backups: Array<ExtraOutboundProfileEntry> = []
  ): Promise<ConnectionStateSnapshot> {
    if (
      isConfirmedRebuild &&
      this.stopVerifier !== undefined &&
      this.stopVerifier !== null &&
      this.stopVerifier.isPending()
    ) {
      this.telemetry.recordMarker('rebuild_refused_stop_still_pending');
      return this.stateMachine.getSnapshot();
    }
    this.invalidateInFlightVerification(isAutoRecovery ? 'auto_recovery_start' : 'session_start');
    this.retryScheduler.cancel();
    this.connectWatchdog.cancel();
    if (typeof this.clearControlledRebuildStop === 'function') {
      this.clearControlledRebuildStop(isConfirmedRebuild ? 'confirmed_rebuild_started' : 'new_session_start');
    }
    if (!isConfirmedRebuild) {
      this.autoRecoveryRevision = (this.autoRecoveryRevision ?? 0) + 1;
      this.pendingAutoRecovery = null;
      this.manuallyStoppedOrRevoked = false;
      this.configRevision += 1;
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelPendingRebuild('superseded_by_new_start');
      }
    }
    if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
      this.stopVerifier.cancel();
    }
    if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
      this.reattachVerifier.cancel();
    }
    this.pendingStopReason = '';
    this.rearmExtensionCommonEvent();
    const now: number = Date.now();
    this.sessionStartedAtMs = now;
    this.vpnLoss?.clear();
    this.lastProfile = profile;
    this.lastDnsPolicy = dnsPolicy;
    this.lastTunConfig = tunConfig;
    this.lastDefaultRoute = isDefaultRoute;
    this.lastDryRun = useDryRun;
    this.lastFormalMode = isFormalClient;
    this.lastClashGroupPlan = clashGroupPlan;
    this.lastScopeExpansionConfirmed = scopeExpansionConfirmed;
    this.lastConfirmedScopeFingerprint = confirmedScopeFingerprint;
    this.lastRequestedScopeSummary = requestedScopeSummary;
    this.lastSmartRouting = smartRouting !== undefined ? smartRouting : null;
    this.lastExtraOutbounds = extraOutbounds.slice();
    this.lastBackups = backups.slice();
    // A connection that is only carried on keeps the node its core had come to.
    const carriedOn: boolean = isAutoRecovery || isConfirmedRebuild;
    this.nodeReport = null;
    this.nodeReportAfter = this.activeExtensionGeneration;
    this.nodeInUse = carriedOn ? (this.nodeInUse ?? '') : '';
    this.lastServiceNodeBindings = serviceNodeBindings.slice();
    this.lastEnforceCatalogPresetBundlesOnly = enforceCatalogPresetBundlesOnly;
    this.activeProfileLabel = profile.label.length > 0 ? profile.label : '未命名节点';

    if (!isAutoRecovery) {
      this.activeRequestId = '';
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.rateTracker.reset();
      if (typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      this.hasConsumedCoreMetrics = false;
      this.lastConsumedMetricsMs = 0;
      this.lastConsumedCoreSessionId = 0;
      this.lastCounterEpochChanged = false;
      this.prevTunRxBytes = 0;
      this.prevTunTxBytes = 0;
      this.outageStartedMs = 0;
      this.recoveryInProgress = false;
      this.externalVerifyBaseline = null;
      this.lastEndToEnd = {
        status: 'UNTESTED',
        latencyMs: 0,
        checkedAtMs: 0,
        usedDirectFallback: false,
        detail: '新会话已启动，尚未执行端到端请求核验'
      };
    } else {
      this.recoveryInProgress = true;
      this.externalVerifyBaseline = null;
    }

    this.telemetry.recordSessionAttempt();
    this.activeStage2Mode = true;

    const directive: RecoveryDirective = isAutoRecovery
      ? { action: 'START_CONNECT', delayMs: 0, attempt: this.reconnectPolicy.getAttemptCount(), reason: this.lastRestartReason || 'auto_recovery' }
      : this.reconnectPolicy.onUserStartRequested();

    const gen: number = this.stateMachine.beginConnecting(`${isFormalClient ? 'client' : 'stage2'}_${now}`, directive.reason, now);
    this.activeCtrlGeneration = gen;
    this.unwrittenStart?.begin(this.probeService.getBridge().loadUiControlState());
    if (!isConfirmedRebuild) {
      this.sessionPlanGeneration = gen;
      this.systemEnd?.sessionBegan();
      this.backgroundKeep?.follow(this.wishForBackgroundKeep(), this.uiVisible, true); // the user may lock the phone at once
    }
    this.sessionEstablishedInCurrentCtrlGen = false;
    this.retryScheduler.resetForGeneration(gen);
    this.connectWatchdog.resetForGeneration(gen);
    this.connectWatchdog.schedule(gen, CONNECT_WATCHDOG_TIMEOUT_MS, () => {
      if (
        this.disposed ||
        gen !== this.activeCtrlGeneration ||
        this.stateMachine.getState() !== ConnectionState.CONNECTING
      ) {
        return;
      }
      // Re-check latest extension & VPN runtime snapshot BEFORE tearing down:
      // never kill a session (Dry-Run or real) whose core & TUN are already running!
      const latestExt: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
      const latestVpn: VpnProbeSnapshot = this.probeService.readSnapshot();
      if (VpnStateReconciler.hasOwnerConflict(latestVpn.generation, latestVpn.requestId, latestExt)) {
        // A stale watchdog must never stop the OS tunnel of another request.
        this.stateMachine.enterActionRequired(gen, 'ERR_SESSION_CHANGED', '连接记录已变化，请重新核对连接。', Date.now());
        void this.pushNotificationUpdate();
        if (this.onStatePushHook !== null) {
          this.onStatePushHook();
        }
        return;
      }
      this.ingestExtensionMetrics(latestExt);
      if (latestExt.coreRunning === true && latestVpn.tunFd >= 0 && latestVpn.dataPlaneAttached) {
        this.reconcileIntoStateMachine(latestVpn, latestExt);
        void this.pushNotificationUpdate();
        if (this.onStatePushHook !== null) {
          this.onStatePushHook();
        }
        return;
      }
      this.telemetry.recordMarker(`connect_watchdog_timeout:gen=${gen}`);
      this.stateMachine.enterFailed(
        gen,
        'ERR_CONNECT_WATCHDOG_TIMEOUT',
        '连接阶段超过 45 秒仍未完成核心就绪，已中止本次未就绪启动等待',
        Date.now()
      );
      void this.probeService.stopVpnProbe();
      void this.pushNotificationUpdate();
      if (this.onStatePushHook !== null) {
        this.onStatePushHook();
      }
    });
    // Capture the new intent before notification IPC and before pausing offline. Its first resume
    // must not inherit a previous session or read a later choice made while waiting for the network.
    const ruleSource: SessionRuleSource = this.resolveSessionRuleSource(isAutoRecovery || isConfirmedRebuild || preserveRouting);
    const recoveryRevision: number = this.autoRecoveryRevision;
    const startRevision: number = this.startCancellationRevision;
    await this.pushNotificationUpdate();

    // A system notification may await permission or IPC. Do not stage the config or
    // call startVpn after a user cancellation while the notification was pending.
    if (isAutoRecovery && (this.disposed || gen !== this.activeCtrlGeneration ||
        this.manuallyStoppedOrRevoked || this.autoRecoveryRevision !== recoveryRevision ||
        !this.isAutoReconnectEnabled() || !this.reconnectPolicy.isUserDesiringConnected())) {
      if (!this.disposed && gen === this.activeCtrlGeneration) {
        this.connectWatchdog.cancel();
        this.recoveryInProgress = false;
        this.outageStartedMs = 0;
        this.stateMachine.enterFailed(gen, 'AUTO_RECOVERY_CANCELLED', '自动恢复已取消，请按需手动连接。', Date.now());
        void this.pushNotificationUpdate();
      }
      return this.stateMachine.getSnapshot();
    }

    // A late notification must not undo a stop/revocation, relaunch after the watchdog,
    // or touch timers owned by a different generation.
    if (this.disposed || gen !== this.activeCtrlGeneration || this.stateMachine.getState() !== ConnectionState.CONNECTING) {
      return this.stateMachine.getSnapshot();
    }
    if (this.manuallyStoppedOrRevoked || this.startCancellationRevision !== startRevision) {
      this.connectWatchdog.cancel();
      this.recoveryInProgress = false;
      return this.stateMachine.getSnapshot();
    }

    // A RESTORED event during notification IPC deliberately leaves this start in charge. Recheck
    // the current network, not the PAUSE_OFFLINE decision taken before that event.
    if (!this.reconnectPolicy.isNetworkAvailable()) {
      this.connectWatchdog.cancel();
      const autoRecOn: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
        ? this.reconnectPolicy.isAutoReconnectEnabled()
        : this.autoReconnectEnabled !== false;
      if (!autoRecOn) {
        this.reconnectPolicy.onUserManualStop();
        this.outageStartedMs = 0;
        this.recoveryInProgress = false;
        this.stateMachine.enterFailed(
          gen,
          'ERR_NETWORK_OFFLINE',
          '当前无可用网络，且已关闭自动重连；恢复网络后请手动重新连接。',
          Date.now()
        );
        await this.pushNotificationUpdate();
        return this.stateMachine.getSnapshot();
      }
      if (this.outageStartedMs === 0) {
        this.outageStartedMs = now;
      }
      this.stateMachine.enterRetrying(gen, directive.reason, 'OFFLINE', directive.reason, Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    if (!useDryRun && !ProfileConfigManager.isProfileConfigured(profile)) {
      this.connectWatchdog.cancel();
      this.reconnectPolicy.onUserManualStop();
      this.stateMachine.enterActionRequired(
        gen,
        'ERR_PROFILE_UNCONFIGURED',
        '尚未配置已授权节点服务器与凭据，请先添加并选择有效节点。',
        Date.now()
      );
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    if (isFormalClient && smartRouting !== undefined && !this.bindingsMatch(smartRouting, serviceNodeBindings)) {
      this.connectWatchdog.cancel();
      this.reconnectPolicy.onCoreError('ERR_CONFIG_INVALID', false);
      this.stateMachine.enterFailed(gen, 'ERR_CONFIG_INVALID', '指定节点与已确认的分流不一致，请重新选择。', Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }
    const svcDoc: ServiceGroupsDocument | undefined = ruleSource.serviceGroups;
    const cnDomainsPath: string = ruleSource.cnDomainsPath;
    const cnIpPath: string = ruleSource.cnIpPath;
    const built: BuiltSingBoxConfig = useDryRun
      ? ProfileConfigManager.buildDryRunTunDiagnosticConfig(dnsPolicy, tunConfig)
      : (isFormalClient && smartRouting !== undefined
        ? ProfileConfigManager.buildSingBoxConfig(
          profile,
          dnsPolicy,
          tunConfig,
          smartRouting,
          svcDoc,
          cnDomainsPath,
          cnIpPath,
          extraOutbounds,
          clashGroupPlan !== null ? clashGroupPlan : undefined,
          backups
        )
        : ProfileConfigManager.buildSingBoxConfig(profile, dnsPolicy, tunConfig));
    if (!built.valid) {
      this.connectWatchdog.cancel();
      this.reconnectPolicy.onCoreError('ERR_CONFIG_INVALID', false);
      this.stateMachine.enterFailed(gen, 'ERR_CONFIG_INVALID', built.validation.errors.join('; '), Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    const mtuParity: ConfigValidationResult = ProfileConfigManager.validateMtuAlignment(tunConfig.mtu, built.configJson);
    if (!mtuParity.valid) {
      this.connectWatchdog.cancel();
      this.reconnectPolicy.onCoreError('ERR_CONFIG_INVALID', false);
      this.stateMachine.enterFailed(gen, 'ERR_MTU_MISMATCH', mtuParity.errors.join('; '), Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    let runtimeJson: string = built.configJson;
    let carried: Array<ExtraOutboundProfileEntry> = built.backups ?? [];
    if (isFormalClient && this.pendingCoreSelection &&
      NativeCoreAdapter.probeCoreLibrary().version.indexOf('[mini-box/1]') < 0) {
      this.sessionUsesMiniBox = false;
      this.pendingCoreSelection = false;
    }
    if (isFormalClient && this.sessionUsesMiniBox === true) {
      // The same planner as Index's pre-checks, on this session's rule source and core. A refusal names its reasons and
      // fails the start: never sing-box in mini-box's name, never a dropped rule, never a direct fallback.
      const plan = (withBackups: Array<ExtraOutboundProfileEntry>): MiniBoxRunPlan => {
        if (smartRouting === undefined) {
          return { configJson: '', refusals: ['node'], rejectedPatterns: [] };
        }
        return ProfileConfigManager.planMiniBoxRun({
          profile: profile,
          dns: dnsPolicy,
          tun: tunConfig,
          selection: smartRouting,
          serviceGroups: svcDoc,
          cnDomainsPath: cnDomainsPath,
          cnIpPath: cnIpPath,
          hasExtraNodes: extraOutbounds.length > 0,
          // The same other nodes sing-box would get for the services assigned to them (several exits).
          extraNodes: extraOutbounds,
          usesClashGroups: clashGroupPlan !== null,
          backups: withBackups
        });
      };
      const reads = (p: MiniBoxRunPlan): boolean => p.configJson.length > 0 && NativeCoreAdapter.checkConfig(p.configJson).valid;
      let miniPlan: MiniBoxRunPlan = plan(backups);
      let readable: boolean = reads(miniPlan);
      if (!readable && (miniPlan.backups ?? []).length > 0) {
        miniPlan = plan([]); // the core refuses one of them: no reason not to connect
        readable = reads(miniPlan);
      }
      const miniJson: string = miniPlan.configJson;
      const planned: Array<ExtraOutboundProfileEntry> = miniPlan.backups ?? [];
      // Auto may select the already validated sing-box document only here,
      // before any config is saved or connection started. Do not sacrifice
      // a configured failover candidate just to prefer a different engine.
      const sameBackups: boolean = carried.length === planned.length &&
        carried.every((item: ExtraOutboundProfileEntry, index: number): boolean =>
          item.profileId === planned[index].profileId);
      if (this.pendingCoreSelection) {
        this.pendingCoreSelection = false;
        this.sessionUsesMiniBox = readable && sameBackups;
      }
      const backupMismatch: boolean = this.sessionAutomaticCore && !sameBackups;
      if (this.sessionUsesMiniBox && (!readable || backupMismatch)) {
        this.connectWatchdog.cancel();
        this.reconnectPolicy.onCoreError('ERR_CONFIG_INVALID', false);
        this.stateMachine.enterFailed(gen, 'ERR_CONFIG_INVALID', backupMismatch
          ? (this.displayLocale === 'en' ? 'MINI-BOX could not keep the backup nodes. Check the nodes and reconnect.'
            : 'MINI-BOX 无法保留原备用节点，请检查节点后重新连接。')
          : miniJson.length === 0
          ? ProfileConfigManager.describeMiniBoxRun(miniPlan, this.displayLocale)
          : 'mini-box 未能读取本次配置或规则文件，未启动。请重试，或在设置中切换到 sing-box。', Date.now());
        await this.pushNotificationUpdate();
        return this.stateMachine.getSnapshot();
      }
      if (this.sessionUsesMiniBox) {
        runtimeJson = miniJson;
        carried = planned;
      }
    }
    const savedConfigPath: string | null = this.probeService.getBridge().saveSingBoxConfig(runtimeJson);
    if (savedConfigPath === null) {
      this.connectWatchdog.cancel();
      this.reconnectPolicy.onCoreError('ERR_CONFIG_PERSIST', false);
      this.stateMachine.enterFailed(gen, 'ERR_CONFIG_PERSIST', '无法写入沙箱 sing-box 运行配置文件', Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    this.lastBackups = carried.slice();
    let failoverNode: string | undefined = undefined;
    let failoverNodes: string | undefined = undefined;
    if (carried.length > 0) {
      const nodes: Array<string> = this.nodesOfDocument(profile, carried);
      failoverNode = '';
      if (carriedOn) {
        if (nodes.indexOf(this.nodeInUse) < 0) {
          this.nodeInUse = nodes[0];
        }
        failoverNode = this.nodeInUse;
        failoverNodes = (this.allowedNodeIds ?? null) !== null ? this.allowedNodes(nodes) : undefined;
        const label: string = this.sessionNode()?.label ?? '';
        if (label.length > 0) {
          this.activeProfileLabel = label;
        }
      }
    } else {
      this.nodeInUse = '';
    }

    const tunParts: Array<string> = tunConfig.tunAddressCidr.split('/');
    const tunAddr: string = tunParts[0];
    const prefixLen: number = tunParts.length > 1 ? Number(tunParts[1]) : 24;
    const effectivePower: string = this.lowPowerModeEnabled ? 'power_save' : this.lastPowerMode;
    const reqPolicy: RoutingFallbackPolicy = smartRouting !== undefined ? smartRouting.routingPolicy : 'overseas_proxy';
    const reqServices: Array<string> = smartRouting !== undefined ? smartRouting.enabledServiceIds : [];
    const reqProxyDom: Array<string> = smartRouting !== undefined ? smartRouting.userProxyDomains : [];
    const reqDirectDom: Array<string> = smartRouting !== undefined ? smartRouting.userDirectDomains : [];
    const reqProxyExactDom: Array<string> = smartRouting !== undefined && smartRouting.userProxyExactDomains !== undefined
      ? smartRouting.userProxyExactDomains
      : [];
    const reqDirectExactDom: Array<string> = smartRouting !== undefined && smartRouting.userDirectExactDomains !== undefined
      ? smartRouting.userDirectExactDomains
      : [];
    // Clear previous session's dedup cache so the new session / rebuild always delivers fresh preferences.
    this.lastPowerCommandSent = '';
    this.lastPowerCommandSessionGen = 0;
    this.lastRuntimePrefWriteFailed = false;
    this.lastRuntimePrefWriteError = '';

    const startedBehind: boolean = !this.uiVisible;
    const vpnSnap: VpnProbeSnapshot = isFormalClient
      ? await this.probeService.startFormalVpnSession(
        tunConfig.splitMode,
        tunConfig.splitBundleNames,
        isDefaultRoute,
        savedConfigPath,
        this.userBaseMemLimitMb,
        effectivePower,
        tunConfig.mtu,
        tunAddr,
        Number.isInteger(prefixLen) ? prefixLen : 24,
        scopeExpansionConfirmed,
        this.isAutoReconnectEnabled(),
        confirmedScopeFingerprint,
        reqPolicy,
        reqServices,
        reqProxyDom,
        reqDirectDom,
        requestedScopeSummary,
        serviceNodeBindings,
        enforceCatalogPresetBundlesOnly,
        this.lowPowerModeEnabled,
        this.allowFreeOsMemoryOnDrop,
        this.allowBackgroundRun,
        reqProxyExactDom,
        reqDirectExactDom,
        tunConfig.acceptIpv6 === true,
        failoverNode,
        failoverNodes
      )
      : await this.probeService.startStage2VpnSession(
        tunConfig.splitMode,
        tunConfig.splitBundleNames,
        isDefaultRoute,
        savedConfigPath,
        this.userBaseMemLimitMb,
        useDryRun,
        effectivePower,
        tunConfig.mtu,
        tunAddr,
        Number.isInteger(prefixLen) ? prefixLen : 24,
        this.lowPowerModeEnabled,
        this.allowFreeOsMemoryOnDrop,
        this.allowBackgroundRun
      );

    if (gen !== this.activeCtrlGeneration) {
      return this.stateMachine.getSnapshot();
    }
    this.unwrittenStart?.end();
    const behind: boolean = startedBehind || !this.uiVisible;
    this.startRefusedBehind = behind && this.probeService.startRefused === true;
    if (this.startRefusedBehind) {
      this.probeService.getBridge().renewEndedSession();
    }
    this.systemEnd?.tried(behind);
    this.activeRequestId = vpnSnap.requestId;
    this.syncObservedExtensionGeneration(vpnSnap.generation, 0);
    this.sayAllowedNodes(); // what the user changed since the document was written
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    if (!VpnStateReconciler.hasOwnerConflict(vpnSnap.generation, vpnSnap.requestId, extSnap)) {
      this.ingestExtensionMetrics(extSnap);
    }
    this.reconcileIntoStateMachine(vpnSnap, extSnap);
    if (
      !isAutoRecovery &&
      !useDryRun &&
      this.trafficHistoryStore !== null &&
      (this.stateMachine.getState() === ConnectionState.CONNECTED ||
        this.stateMachine.getState() === ConnectionState.CONNECTING)
    ) {
      this.trafficHistoryStore.startSession(this.activeProfileLabel, now);
    }
    await this.pushNotificationUpdate();
    if (this.startRefusedBehind === true && !this.uiVisible && this.onStatePushHook !== null) {
      this.onStatePushHook(); // no event follows that would tell the cards
    }
    return this.stateMachine.getSnapshot();
  }

  private async stopSessionInternal(
    reason: string,
    clearDesire: boolean,
    markManualStop: boolean = true
  ): Promise<ConnectionStateSnapshot> {
    if (typeof this.invalidateInFlightVerification === 'function') {
      this.invalidateInFlightVerification(`stop:${reason}`);
    }
    if (typeof this.clearPendingRecoveryCommand === 'function') {
      this.clearPendingRecoveryCommand(`stop:${reason}`);
    }
    this.vpnLoss?.clear();
    this.retryScheduler.cancel();
    this.connectWatchdog.cancel();
    if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
      this.stopVerifier.cancel();
    }
    if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
      this.reattachVerifier.cancel();
    }
    // Nothing is left to verify. A check that is still under way finds no VPN, and must not take that for a loss.
    this.reattachVerificationPending = false;
    this.reattachVerificationTimedOut = false;
    this.reattachTimeoutReasonCode = '';
    this.reattachBaselineExtUpdatedAtMs = 0;
    this.reattachVerificationNote = '';
    this.externalVerifyBaseline = null;
    this.lastStopProbeSnapshot = null;
    const now: number = Date.now();
    const gen: number = this.stateMachine.getActiveGeneration();
    this.pendingStopReason = reason;
    if (clearDesire) {
      this.systemEnd?.sessionStopped();
      if (markManualStop) {
        this.manuallyStoppedOrRevoked = true;
        this.backgroundKeep?.follow(this.wishForBackgroundKeep(), this.uiVisible);
        if (typeof this.clearControlledRebuildStop === 'function') {
          this.clearControlledRebuildStop(`manual_stop:${reason}`);
        }
      } else {
        this.controlledRebuildStopActive = true;
        this.controlledRebuildStopGen = this.activeExtensionGeneration;
        this.controlledRebuildStopReqId = this.activeRequestId;
      }
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelPendingRebuild(markManualStop ? `manual_stop:${reason}` : `controlled_stop:${reason}`);
      }
      this.reconnectPolicy.onUserManualStop();
      this.activeStage2Mode = false;
      this.sessionEstablishedInCurrentCtrlGen = false;
      this.activeRequestId = '';
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.hasConsumedCoreMetrics = false;
      this.lastConsumedMetricsMs = 0;
      this.lastConsumedCoreSessionId = 0;
      this.lastCounterEpochChanged = false;
      this.prevTunRxBytes = 0;
      this.prevTunTxBytes = 0;
      this.outageStartedMs = 0;
      this.recoveryInProgress = false;
      if (typeof this.clearRetainedSessionContext === 'function') {
        this.clearRetainedSessionContext(`stop:${reason}`, !markManualStop);
      } else {
        this.lastProfile = null;
        this.lastDnsPolicy = null;
        this.lastTunConfig = null;
        this.lastExtraOutbounds = [];
      }
      this.probeService.getBridge().clearRuntimeSingBoxConfig();
    }
    this.stateMachine.beginDisconnecting(gen, reason, now);
    await this.pushNotificationUpdate();

    const vpnSnap: VpnProbeSnapshot = await this.probeService.stopVpnProbe();
    this.lastStopProbeSnapshot = vpnSnap;
    const doneNow: number = Date.now();
    if (clearDesire && this.trafficHistoryStore !== null) {
      this.trafficHistoryStore.endActiveSession(doneNow, reason);
    }
    if (vpnSnap.phase === Stage1ProbePhase.ERROR) {
      const codeStr: string = vpnSnap.coreErrorCode ?? `VPN_${vpnSnap.lastErrorCode}`;
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelPendingRebuild(`stop_error:${codeStr}`);
      }
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.stateMachine.enterFailed(gen, codeStr, vpnSnap.lastErrorMessage, doneNow);
      this.telemetry.recordDisconnect(`stop_error:${codeStr}`, doneNow, false);
      this.pendingStopReason = '';
      await this.pushNotificationUpdate();
    } else if (vpnSnap.phase === Stage1ProbePhase.IDLE) {
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.stateMachine.completeDisconnected(gen, vpnSnap.note, doneNow);
      this.telemetry.recordDisconnect(reason, doneNow, false);
      if (typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      this.pendingStopReason = '';
      if (clearDesire) {
        this.rateTracker.reset();
        await this.notificationService.cancelCard();
      }
    } else if (
      vpnSnap.phase === Stage1ProbePhase.STOPPING &&
      this.stopVerifier !== undefined &&
      this.stopVerifier !== null
    ) {
      // Delayed OS BEARER_VPN teardown: arm bounded per-(requestId, generation) verifier (ZERO endless polling!)
      const stopGen: number = vpnSnap.generation;
      const stopReqId: string = vpnSnap.requestId;
      this.stopVerifier.beginVerification(
        stopGen,
        gen,
        stopReqId,
        clearDesire,
        reason,
        {
          performSystemCheck: (expectedGen: number, expectedReqId: string): Promise<VpnProbeSnapshot> =>
            this.probeService.reconcilePendingStopWithSystemCheck(expectedGen, expectedReqId),
          readExtensionSnapshot: (): ExtensionRuntimeSnapshot =>
            this.probeService.getBridge().loadExtensionSnapshot(),
          readUiControlState: (): UiVpnControlState =>
            this.probeService.getBridge().loadUiControlState(),
          getCurrentCtrlGeneration: (): number => this.stateMachine.getActiveGeneration(),
          onOutcome: (outcome: StopVerifyTickResult): void => {
            this.handleStopVerifyOutcome(outcome, clearDesire, reason);
          }
        }
      );
    }
    return this.stateMachine.getSnapshot();
  }

  private handleStopVerifyOutcome(
    outcome: StopVerifyTickResult,
    clearDesire: boolean,
    reason: string
  ): void {
    if (this.disposed) {
      return;
    }
    const pendingBefore: PendingConfirmedRebuild | null =
      this.rebuildGate !== undefined && this.rebuildGate !== null
        ? this.rebuildGate.getPendingRebuild()
        : null;
    if (outcome.outcome === 'superseded') {
      if (this.rebuildGate !== undefined && this.rebuildGate !== null && pendingBefore !== null) {
        const supDec: RebuildGateDecision = this.rebuildGate.onStopVerificationSettled(
          'superseded',
          outcome.stopGeneration,
          outcome.ctrlGeneration,
          outcome.requestId,
          this.buildRebuildPreStartGuards(pendingBefore.onReadyToLaunch !== undefined)
        );
        if (supDec.kind === 'abort') {
          this.telemetry.recordMarker(`rebuild_aborted:${supDec.reason}`);
        }
      }
      return;
    }
    const curGen: number = this.stateMachine.getActiveGeneration();
    if (curGen !== outcome.ctrlGeneration) {
      // Stale/late receipt from an older session: MUST NEVER trigger or corrupt a newer session!
      return;
    }
    const now: number = Date.now();
    if (outcome.outcome === 'confirmed_stopped') {
      const note: string = outcome.snapshot !== null && outcome.snapshot.note.length > 0
        ? outcome.snapshot.note
        : '延迟复核确认系统 VPN 路由已撤销，断开完成。';
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.cancel();
      }
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.stateMachine.completeDisconnected(curGen, note, now);
      this.telemetry.recordDisconnect(reason, now, false);
      if (typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      this.pendingStopReason = '';

      const verifiedRevision: number = this.autoRecoveryRevision;
      let rebuildDecision: RebuildGateDecision | null = null;
      if (this.rebuildGate !== undefined && this.rebuildGate !== null && pendingBefore !== null) {
        rebuildDecision = this.rebuildGate.onStopVerificationSettled(
          'confirmed_stopped',
          outcome.stopGeneration,
          outcome.ctrlGeneration,
          outcome.requestId,
          this.buildRebuildPreStartGuards(pendingBefore.onReadyToLaunch !== undefined)
        );
      }

      if (clearDesire) {
        this.rateTracker.reset();
        if (this.trafficHistoryStore !== null) {
          this.trafficHistoryStore.endActiveSession(now, reason);
        }
        void this.notificationService.cancelCard();
      } else {
        void this.pushNotificationUpdate();
      }
      if (this.onStatePushHook !== null) {
        this.onStatePushHook();
      }

      if (rebuildDecision !== null) {
        if (rebuildDecision.kind === 'launch_once' && rebuildDecision.pending !== null) {
          const toLaunch: PendingConfirmedRebuild = rebuildDecision.pending;
          this.telemetry.recordMarker(`rebuild_launching_after_stop_confirm:${toLaunch.source}:id=${toLaunch.rebuildId}`);
          if (toLaunch.onReadyToLaunch !== undefined) {
            toLaunch.onReadyToLaunch();
          } else {
            void this.enqueueOp(() => {
              if (toLaunch.requireAutoReconnectEnabled &&
                  (verifiedRevision !== this.autoRecoveryRevision || curGen !== this.activeCtrlGeneration)) {
                return Promise.resolve(this.stateMachine.getSnapshot());
              }
              return this.launchConfirmedRebuildIfStillValid(toLaunch);
            });
          }
        } else if (rebuildDecision.kind === 'abort') {
          if (typeof this.clearControlledRebuildStop === 'function') {
            this.clearControlledRebuildStop(`rebuild_aborted:${rebuildDecision.reason}`);
          }
          this.telemetry.recordMarker(`rebuild_aborted:${rebuildDecision.reason}`);
          this.recoveryInProgress = false;
        }
      } else if (clearDesire && typeof this.clearControlledRebuildStop === 'function') {
        this.clearControlledRebuildStop('manual_stop_verified');
      }
      return;
    }

    if (outcome.outcome === 'explicit_failure' || outcome.outcome === 'timeout') {
      if (typeof this.clearControlledRebuildStop === 'function') {
        this.clearControlledRebuildStop(`stop_${outcome.outcome}`);
      }
      if (this.rebuildGate !== undefined && this.rebuildGate !== null && pendingBefore !== null) {
        const failDec: RebuildGateDecision = this.rebuildGate.onStopVerificationSettled(
          outcome.outcome,
          outcome.stopGeneration,
          outcome.ctrlGeneration,
          outcome.requestId,
          this.buildRebuildPreStartGuards(pendingBefore.onReadyToLaunch !== undefined)
        );
        if (failDec.kind === 'abort') {
          this.telemetry.recordMarker(`rebuild_aborted:${failDec.reason}`);
        }
      }
      if (outcome.outcome === 'timeout') {
        this.probeService.recordStopVerifyTimeout(
          outcome.stopGeneration,
          outcome.requestId,
          outcome.errorMessage
        );
      }
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      this.recoveryInProgress = false;
      this.stateMachine.enterFailed(curGen, outcome.errorCode, outcome.errorMessage, now);
      this.telemetry.recordDisconnect(`stop_${outcome.outcome}:${outcome.errorCode}`, now, false);
      this.pendingStopReason = '';
      void this.pushNotificationUpdate();
      if (this.onStatePushHook !== null) {
        this.onStatePushHook();
      }
    }
  }

  private promptManualReconnectMissingContext(source: string, reason: string): ConnectionStateSnapshot {
    if (typeof this.clearControlledRebuildStop === 'function') {
      this.clearControlledRebuildStop(`missing_context:${source}`);
    }
    this.retryScheduler.cancel();
    this.recoveryInProgress = false;
    this.reconnectPolicy.onUserManualStop();
    const now: number = Date.now();
    this.telemetry.recordMarker(`reconnect_context_missing:${source}:${reason}`);
    const curState: ConnectionState = this.stateMachine.getState();
    let gen: number = this.stateMachine.getActiveGeneration();
    if (curState === ConnectionState.DISCONNECTED) {
      gen = this.stateMachine.beginConnecting(`missing_ctx_${now}`, `${source}:${reason}`, now);
      this.activeCtrlGeneration = gen;
    }
    this.stateMachine.enterActionRequired(
      gen,
      'ERR_RECONNECT_CONTEXT_MISSING',
      '缺少上次连接的节点或分流信息。请先安全断开，再确认设置并重新连接。',
      now
    );
    void this.pushNotificationUpdate();
    if (this.onStatePushHook !== null) {
      this.onStatePushHook();
    }
    return this.stateMachine.getSnapshot();
  }

  private buildRebuildPreStartGuards(forExternalCaller: boolean = false): RebuildPreStartGuards {
    const scopeValid: boolean = forExternalCaller
      ? true
      : (this.lastTunConfig !== null &&
        (this.lastTunConfig.splitMode !== SplitTunnelMode.ALLOW_LIST ||
          this.lastTunConfig.splitBundleNames.length > 0));
    const isConservativeBrowserOnly: boolean = this.lastTunConfig !== null &&
      this.lastTunConfig.splitMode === SplitTunnelMode.ALLOW_LIST &&
      this.lastTunConfig.splitBundleNames.length === 1 &&
      this.lastTunConfig.splitBundleNames[0] === 'com.huawei.hmos.browser';
    const scopeConfirmed: boolean = forExternalCaller
      ? true
      : (!this.lastFormalMode || this.lastScopeExpansionConfirmed || isConservativeBrowserOnly);
    const autoRecOn: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
      ? this.reconnectPolicy.isAutoReconnectEnabled()
      : this.autoReconnectEnabled !== false;
    return {
      disposed: this.disposed,
      networkAvailable: this.reconnectPolicy.isNetworkAvailable(),
      userDesiresConnected: forExternalCaller
        ? !this.manuallyStoppedOrRevoked
        : this.reconnectPolicy.isUserDesiringConnected(),
      autoReconnectEnabled: autoRecOn,
      scopeValid: scopeValid,
      scopeConfirmed: scopeConfirmed,
      currentConfigRevision: this.configRevision,
      manuallyStoppedOrRevoked: this.manuallyStoppedOrRevoked
    };
  }

  private requestConfirmedRebuild(
    source: ConfirmedRebuildSource,
    reason: string,
    onReadyToLaunch?: () => void
  ): Promise<ConnectionStateSnapshot> {
    const requestedGen: number = this.activeCtrlGeneration;
    const requestedRevision: number = this.autoRecoveryRevision;
    return this.enqueueOp(async (): Promise<ConnectionStateSnapshot> => {
      const isAuto: boolean = source === 'auto_recovery';
      const forExternal: boolean = onReadyToLaunch !== undefined;
      if (this.disposed) {
        return this.stateMachine.getSnapshot();
      }
      if (isAuto) {
        const autoRecOn: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
          ? this.reconnectPolicy.isAutoReconnectEnabled()
          : this.autoReconnectEnabled !== false;
        if (
          requestedGen !== this.activeCtrlGeneration ||
          requestedRevision !== this.autoRecoveryRevision ||
          !this.activeStage2Mode ||
          !autoRecOn ||
          !this.reconnectPolicy.isUserDesiringConnected() ||
          this.manuallyStoppedOrRevoked ||
          !this.reconnectPolicy.isNetworkAvailable()
        ) {
          this.telemetry.recordMarker(`rebuild_skipped_pre_stop:${reason}`);
          return this.stateMachine.getSnapshot();
        }
        // The network can return before a frozen page receives the external stop event. Reconcile a matching
        // onDestroy receipt before touching the tunnel. A paused start, our own rebuild or an older request
        // must not inherit this stop. Loss notices alone never veto or initiate a connection.
        if (this.sessionEstablishedInCurrentCtrlGen && !this.controlledRebuildStopActive &&
          this.activeRequestId.length > 0) {
          const ext: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
          if (ext.generation === this.activeExtensionGeneration && ext.requestId === this.activeRequestId &&
            !ext.extensionAlive && (ext.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
              (ext.lifecycleState === ExtensionLifecycleState.DESTROYED && ext.destroyResult !== VpnDestroyResult.NONE) ||
              (ext.lifecycleState === ExtensionLifecycleState.ERROR && ext.destroyResult === VpnDestroyResult.FAILED))) {
            return this.syncStateFromRuntime();
          }
        }
        if (this.lastProfile === null || this.lastDnsPolicy === null || this.lastTunConfig === null) {
          return this.promptManualReconnectMissingContext(source, reason);
        }
      } else {
        if (!forExternal && !this.hasActiveReconnectContext()) {
          return this.promptManualReconnectMissingContext(source, reason);
        }
        // Explicit user-initiated reconnect from notification/widget clears prior manual-stop flag
        this.manuallyStoppedOrRevoked = false;
        if (!forExternal && !this.reconnectPolicy.isUserDesiringConnected()) {
          this.reconnectPolicy.onUserStartRequested();
        }
      }

      const expectedCfgRev: number = this.configRevision;
      this.lastRestartReason = reason;

      // Check whether there is an active or stopping old session that MUST be confirmed stopped first
      const curState: ConnectionState = this.stateMachine.getState();
      const needsStopFirst: boolean =
        curState === ConnectionState.CONNECTED ||
        curState === ConnectionState.CONNECTING ||
        curState === ConnectionState.RETRYING ||
        curState === ConnectionState.DISCONNECTING ||
        (this.stopVerifier !== undefined && this.stopVerifier !== null && this.stopVerifier.isPending());

      if (!needsStopFirst) {
        const preGuardErr: string = RebuildGateCoordinator.checkPreStartGuards(
          isAuto,
          expectedCfgRev,
          this.buildRebuildPreStartGuards(forExternal)
        );
        if (preGuardErr.length > 0) {
          this.telemetry.recordMarker(`rebuild_aborted_idle:${preGuardErr}`);
          return this.stateMachine.getSnapshot();
        }
        if (isAuto) {
          this.telemetry.recordReconnectAttempt();
        }
        if (onReadyToLaunch !== undefined) {
          onReadyToLaunch();
          return this.stateMachine.getSnapshot();
        }
        return await this.launchConfirmedRebuildInternal(isAuto);
      }

      // Count auto-recovery attempt ONCE at the unified gate (no duplicate counting on stop+start!)
      if (isAuto) {
        this.telemetry.recordReconnectAttempt();
      }

      const stopReason: string = isAuto ? `recovery_preclean:${reason}` : reason;
      const stopCtrlGen: number = this.stateMachine.getActiveGeneration();
      // Record controlled pre-clean stop identity BEFORE stopping so reconcileIntoStateMachine
      // NEVER misclassifies our own STOP + NO_VPN release as an external VPN revocation.
      this.controlledRebuildStopActive = true;
      this.controlledRebuildStopGen = this.activeExtensionGeneration;
      this.controlledRebuildStopReqId = this.activeRequestId;
      await this.stopSessionInternal(stopReason, false);
      if (isAuto && (requestedGen !== this.activeCtrlGeneration ||
          requestedRevision !== this.autoRecoveryRevision)) {
        if (requestedGen === this.activeCtrlGeneration) {
          this.clearControlledRebuildStop('auto_recovery_superseded');
          this.recoveryInProgress = false;
        }
        return this.stateMachine.getSnapshot();
      }
      const stopSnap: VpnProbeSnapshot | null = this.lastStopProbeSnapshot;

      if (stopSnap === null || stopSnap.phase === Stage1ProbePhase.ERROR) {
        if (typeof this.clearControlledRebuildStop === 'function') {
          this.clearControlledRebuildStop(`stop_error:${source}`);
        }
        this.telemetry.recordMarker(`rebuild_aborted:stop_error:${source}`);
        this.recoveryInProgress = false;
        return this.stateMachine.getSnapshot();
      }

      this.controlledRebuildStopGen = stopSnap.generation;
      this.controlledRebuildStopReqId = stopSnap.requestId;

      if (stopSnap.phase === Stage1ProbePhase.IDLE) {
        // Immediate OS confirmation -> re-verify ALL live guards before allowing ONE rebuild!
        const postGuardErr: string = RebuildGateCoordinator.checkPreStartGuards(
          isAuto,
          expectedCfgRev,
          this.buildRebuildPreStartGuards(forExternal)
        );
        if (postGuardErr.length > 0) {
          if (typeof this.clearControlledRebuildStop === 'function') {
            this.clearControlledRebuildStop(`aborted_after_immediate_stop:${postGuardErr}`);
          }
          this.telemetry.recordMarker(`rebuild_aborted_after_immediate_stop:${postGuardErr}`);
          this.recoveryInProgress = false;
          return this.stateMachine.getSnapshot();
        }
        if (onReadyToLaunch !== undefined) {
          onReadyToLaunch();
          return this.stateMachine.getSnapshot();
        }
        return await this.launchConfirmedRebuildInternal(isAuto);
      }

      // Delayed OS release (Stage1ProbePhase.STOPPING): arm non-blocking rebuild gate and RELEASE
      // enqueueOp immediately so manual disconnect / cancel / revoke can preempt without deadlock!
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        const pending: PendingConfirmedRebuild = this.rebuildGate.armPendingRebuild(
          source,
          reason,
          stopSnap.generation,
          stopCtrlGen,
          stopSnap.requestId,
          expectedCfgRev,
          Date.now(),
          onReadyToLaunch
        );
        this.telemetry.recordMarker(
          `rebuild_waiting_stop_confirm:${source}:id=${pending.rebuildId}:stopGen=${stopSnap.generation}:req=${stopSnap.requestId}`
        );
      }
      return this.stateMachine.getSnapshot();
    });
  }

  private async launchConfirmedRebuildIfStillValid(pending: PendingConfirmedRebuild): Promise<ConnectionStateSnapshot> {
    const guardErr: string = RebuildGateCoordinator.checkPreStartGuards(
      pending.requireAutoReconnectEnabled,
      pending.configRevision,
      this.buildRebuildPreStartGuards(false)
    );
    if (guardErr.length > 0) {
      if (typeof this.clearControlledRebuildStop === 'function') {
        this.clearControlledRebuildStop(`aborted_before_launch:${guardErr}`);
      }
      this.telemetry.recordMarker(`rebuild_aborted_before_launch:${guardErr}`);
      this.recoveryInProgress = false;
      return this.stateMachine.getSnapshot();
    }
    return await this.launchConfirmedRebuildInternal(pending.source === 'auto_recovery');
  }

  private async launchConfirmedRebuildInternal(isAutoRecovery: boolean): Promise<ConnectionStateSnapshot> {
    if (
      this.lastProfile === null ||
      this.lastDnsPolicy === null ||
      this.lastTunConfig === null
    ) {
      return this.promptManualReconnectMissingContext(
        isAutoRecovery ? 'auto_recovery' : 'notification_reconnect',
        'launch_missing_context'
      );
    }
    return await this.startStage2SessionInternal(
      this.lastProfile,
      this.lastDnsPolicy,
      this.lastTunConfig,
      this.lastDefaultRoute,
      this.lastDryRun,
      isAutoRecovery,
      this.lastFormalMode,
      this.lastScopeExpansionConfirmed,
      this.lastSmartRouting ?? undefined,
      this.lastConfirmedScopeFingerprint ?? '',
      this.lastRequestedScopeSummary ?? '',
      this.lastExtraOutbounds,
      this.lastServiceNodeBindings,
      this.lastEnforceCatalogPresetBundlesOnly,
      true,
      this.lastClashGroupPlan,
      false,
      this.lastBackups
    );
  }

  private executeAutoRecovery(reason: string): Promise<ConnectionStateSnapshot> {
    // A network that flaps while a relaunch is still queued or running gets that same relaunch, never a
    // second one queued behind it that would stop the session the first one is bringing up.
    if (this.pendingAutoRecovery !== undefined && this.pendingAutoRecovery !== null) {
      if (this.telemetry !== undefined && this.telemetry !== null) {
        this.telemetry.recordMarker(`auto_recovery_coalesced:${reason}`);
      }
      return this.pendingAutoRecovery;
    }
    const run: Promise<ConnectionStateSnapshot> = this.executeAutoRecoveryOnce(reason);
    this.pendingAutoRecovery = run;
    const release = (): void => {
      if (this.pendingAutoRecovery === run) {
        this.pendingAutoRecovery = null;
      }
    };
    run.then(release, release);
    return run;
  }

  private executeAutoRecoveryOnce(reason: string): Promise<ConnectionStateSnapshot> {
    if (typeof this.requestConfirmedRebuild === 'function') {
      return this.requestConfirmedRebuild('auto_recovery', reason);
    }
    return this.enqueueOp(async (): Promise<ConnectionStateSnapshot> => {
      if (
        this.disposed ||
        !this.activeStage2Mode ||
        !this.reconnectPolicy.isUserDesiringConnected() ||
        !this.reconnectPolicy.isNetworkAvailable() ||
        this.lastProfile === null ||
        this.lastDnsPolicy === null ||
        this.lastTunConfig === null
      ) {
        return this.stateMachine.getSnapshot();
      }
      this.telemetry.recordReconnectAttempt();
      await this.stopSessionInternal(`preclean_before_recovery:${reason}`, false);
      return await this.startStage2SessionInternal(
        this.lastProfile,
        this.lastDnsPolicy,
        this.lastTunConfig,
        this.lastDefaultRoute,
        this.lastDryRun,
        true,
        this.lastFormalMode,
        this.lastScopeExpansionConfirmed,
        this.lastSmartRouting ?? undefined,
        this.lastConfirmedScopeFingerprint ?? '',
        this.lastRequestedScopeSummary ?? '',
        this.lastExtraOutbounds,
        this.lastServiceNodeBindings,
        this.lastEnforceCatalogPresetBundlesOnly,
        true,
        this.lastClashGroupPlan,
        false,
        this.lastBackups
      );
    });
  }

  public hasPendingRecoveryReceipt(): boolean {
    return this.pendingRecoveryCmd !== null;
  }

  private clearPendingRecoveryCommand(reason: string): void {
    if (this.pendingRecoveryTimeoutId >= 0) {
      clearTimeout(this.pendingRecoveryTimeoutId);
      this.pendingRecoveryTimeoutId = -1;
    }
    if (this.pendingRecoveryCmd !== null) {
      this.telemetry.recordMarker(`pending_recovery_cleared:${reason}:seq=${this.pendingRecoveryCmd.seq}`);
      this.pendingRecoveryCmd = null;
    }
  }

  private findReceiptInSnapshot(
    extSnap: ExtensionRuntimeSnapshot,
    track: PendingRecoveryCommandTrack
  ): RuntimeCommandReceipt | null {
    const receipts: Array<RuntimeCommandReceipt> = RuntimeCommandQueue.extractReceiptsFromSnapshot(extSnap);
    return RuntimeCommandQueue.findMatchingReceipt(
      receipts,
      track.generation,
      track.uiInstanceId,
      track.seq,
      track.action
    );
  }

  private reclaimAckedCommandsFromSnapshot(extSnap: ExtensionRuntimeSnapshot, now: number): void {
    if (extSnap.generation <= 0) {
      return;
    }
    const receipts: Array<RuntimeCommandReceipt> = RuntimeCommandQueue.extractReceiptsFromSnapshot(extSnap);
    if (receipts.length === 0) {
      return;
    }
    const bridge = this.probeService !== null && typeof this.probeService.getBridge === 'function'
      ? this.probeService.getBridge()
      : null;
    if (bridge !== null && typeof bridge.reclaimAckedCriticalCommandsFromUi === 'function') {
      bridge.reclaimAckedCriticalCommandsFromUi(extSnap.generation, receipts, now);
    }
  }

  private reconcilePendingRecoveryReceipt(extSnap: ExtensionRuntimeSnapshot, now: number): boolean {
    if (typeof this.reclaimAckedCommandsFromSnapshot === 'function') {
      this.reclaimAckedCommandsFromSnapshot(extSnap, now);
    }
    const track: PendingRecoveryCommandTrack | null = this.pendingRecoveryCmd;
    if (track === null) {
      return false;
    }
    // Preempt immediately if user stopped/revoked, session generation changed, or auto-reconnect was disabled
    const autoRecEnabled: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
      ? this.reconnectPolicy.isAutoReconnectEnabled()
      : this.autoReconnectEnabled !== false;
    if (
      this.disposed ||
      this.manuallyStoppedOrRevoked ||
      !this.reconnectPolicy.isUserDesiringConnected() ||
      !autoRecEnabled ||
      track.ctrlGeneration !== this.activeCtrlGeneration
    ) {
      this.clearPendingRecoveryCommand('preempted_before_receipt');
      return false;
    }

    const matched: RuntimeCommandReceipt | null = this.findReceiptInSnapshot(extSnap, track);
    if (matched === null) {
      if ((now - track.sentAtMs) >= RECOVERY_RECEIPT_TIMEOUT_MS) {
        this.clearPendingRecoveryCommand('receipt_timeout');
        this.telemetry.recordMarker(`fake_conn_recovery_receipt_timeout:seq=${track.seq}:${track.errStatus}`);
        this.stateMachine.enterFailed(
          this.activeCtrlGeneration,
          'ERR_RECOVERY_RECEIPT_TIMEOUT',
          `等待 VPN 扩展受理恢复指令超时（${track.errStatus}），请手动重新连接。`,
          now
        );
        void this.pushNotificationUpdate();
        if (this.onStatePushHook !== null) {
          this.onStatePushHook();
        }
        return true;
      }
      return false;
    }

    this.clearPendingRecoveryCommand(`receipt_${matched.outcome}`);
    if (matched.outcome === 'accepted') {
      this.telemetry.recordMarker(`fake_conn_recovery_receipt_accepted:seq=${matched.seq}:${matched.reason}`);
      this.stateMachine.enterRetrying(
        this.activeCtrlGeneration,
        `Extension accepted graded recovery (${track.errStatus}, seq=${matched.seq})`,
        `FAKE_${track.errStatus}`,
        track.summary,
        now
      );
    } else {
      this.telemetry.recordMarker(`fake_conn_recovery_receipt_rejected:seq=${matched.seq}:${matched.reason}`);
      this.stateMachine.enterFailed(
        this.activeCtrlGeneration,
        'ERR_RECOVERY_CMD_REJECTED',
        `VPN 扩展拒绝恢复指令（${matched.reason}），请手动重新连接。`,
        now
      );
    }
    void this.pushNotificationUpdate();
    if (this.onStatePushHook !== null) {
      this.onStatePushHook();
    }
    return true;
  }

  private async handleSuspectedFakeConnection(summary: string, errStatus: string): Promise<void> {
    const now: number = Date.now();
    this.telemetry.recordFakeConnectionDetected(`${errStatus}:${summary}`, now);
    if (this.outageStartedMs === 0) {
      this.outageStartedMs = now;
    }

    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    this.lastRestartReason = `fake_conn:${errStatus}`;
    const autoRecEnabled: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
      ? this.reconnectPolicy.isAutoReconnectEnabled()
      : this.autoReconnectEnabled !== false;

    // When VPN Extension is alive, delegate L1(outbound reset) -> L2(core restart) -> L3(TUN rebuild) to Extension!
    // CRITICAL (P0 #4): Writing to disk alone NEVER proves Extension accepted or executed recovery.
    // Wait for matching Extension receipt (generation, uiInstanceId, seq, action) via event push or
    // single bounded timeout (zero high-frequency polling!) before entering RETRYING.
    if (extSnap.extensionAlive) {
      if (!autoRecEnabled || this.manuallyStoppedOrRevoked || !this.reconnectPolicy.isUserDesiringConnected()) {
        this.telemetry.recordMarker(`fake_conn_recovery_suppressed_auto_reconnect_off:${errStatus}`);
        return;
      }
      const sendRes: DetailedRuntimeCommandResult = this.sendRuntimeCommandDetailed(
        'TRIGGER_GRADED_RECOVERY',
        '',
        'RESET',
        0,
        true,
        `FAKE_${errStatus}`,
        summary
      );
      if (!sendRes.ok) {
        const failCode: string = sendRes.rejectedReason === 'ERR_CMD_QUEUE_FULL'
          ? 'ERR_CMD_QUEUE_FULL'
          : 'ERR_RECOVERY_CMD_WRITE_FAILED';
        this.telemetry.recordMarker(`fake_conn_cmd_write_failed:${failCode}:${errStatus}`);
        this.stateMachine.enterFailed(
          this.activeCtrlGeneration,
          failCode,
          sendRes.rejectedReason === 'ERR_CMD_QUEUE_FULL'
            ? `恢复指令队列已满，未能投递恢复请求（${errStatus}），请手动重新连接。`
            : `恢复指令写入失败，未能通知 VPN 扩展恢复（${errStatus}）`,
          now
        );
        await this.pushNotificationUpdate();
        return;
      }
      this.clearPendingRecoveryCommand('superseded_by_newer_fault');
      this.pendingRecoveryCmd = {
        generation: sendRes.generation,
        ctrlGeneration: this.activeCtrlGeneration,
        uiInstanceId: sendRes.uiInstanceId,
        seq: sendRes.seq,
        action: 'TRIGGER_GRADED_RECOVERY',
        errStatus: errStatus,
        summary: summary,
        sentAtMs: now
      };
      // Check immediately in case Extension already persisted a synchronous receipt
      const latestExtSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
      if (this.reconcilePendingRecoveryReceipt(latestExtSnap, now)) {
        return;
      }
      // Arm a SINGLE bounded timeout (zero polling!) so missing/stalled receipts fail honestly
      const expectedSeq: number = sendRes.seq;
      const expectedCtrlGen: number = this.activeCtrlGeneration;
      this.pendingRecoveryTimeoutId = setTimeout(() => {
        this.pendingRecoveryTimeoutId = -1;
        if (
          this.disposed ||
          this.pendingRecoveryCmd === null ||
          this.pendingRecoveryCmd.seq !== expectedSeq ||
          this.pendingRecoveryCmd.ctrlGeneration !== expectedCtrlGen
        ) {
          return;
        }
        const checkSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
        this.reconcilePendingRecoveryReceipt(checkSnap, Date.now());
      }, RECOVERY_RECEIPT_TIMEOUT_MS);
      return;
    }

    // Fallback when Extension is no longer alive: NEVER enter RETRYING or count retries if auto-reconnect is OFF!
    const gen: number = this.activeCtrlGeneration;
    if (!autoRecEnabled) {
      this.retryScheduler.cancel();
      this.telemetry.recordMarker(`fake_conn_manual_required_auto_reconnect_off:${errStatus}`);
      this.stateMachine.enterFailed(
        gen,
        `FAKE_${errStatus}`,
        '自动重连已关闭，连接已中断，请手动重新连接。',
        now
      );
      await this.pushNotificationUpdate();
      return;
    }
    const directive: RecoveryDirective = this.reconnectPolicy.onCoreError(`FAKE_${errStatus}`, true);
    if (directive.action === 'SCHEDULE_RETRY') {
      this.stateMachine.enterRetrying(gen, directive.reason, `FAKE_${errStatus}`, summary, now);
      this.scheduleBoundedRetry(directive.delayMs, `fake_connection_recovery:${errStatus}`);
    } else if (directive.action === 'FAIL_EXHAUSTED') {
      await this.stopSessionInternal(`fake_conn_exhausted:${errStatus}`, true);
      this.stateMachine.enterFailed(gen, `FAKE_${errStatus}`, directive.reason, Date.now());
    }
  }

  private scheduleBoundedRetry(delayMs: number, reason: string): void {
    const autoRecEnabled: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
      ? this.reconnectPolicy.isAutoReconnectEnabled()
      : this.autoReconnectEnabled !== false;
    if (delayMs < 0 || this.disposed || !autoRecEnabled || !this.reconnectPolicy.isNetworkAvailable()) {
      this.retryScheduler.cancel();
      return;
    }
    const expectedGen: number = this.activeCtrlGeneration;
    this.retryScheduler.schedule(expectedGen, delayMs, () => {
      const stillAutoRec: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
        ? this.reconnectPolicy.isAutoReconnectEnabled()
        : this.autoReconnectEnabled !== false;
      if (
        !this.disposed &&
        stillAutoRec &&
        !this.manuallyStoppedOrRevoked &&
        expectedGen === this.activeCtrlGeneration &&
        this.reconnectPolicy.isUserDesiringConnected() &&
        this.reconnectPolicy.isNetworkAvailable()
      ) {
        void this.executeAutoRecovery(reason);
      }
    });
  }

  private ingestExtensionMetrics(extSnap: ExtensionRuntimeSnapshot): void {
    const em: ExtensionCoreMetrics | undefined = extSnap.coreMetrics;
    if (em === undefined) {
      return;
    }
    this.keepTrafficMade = em.keepTraffic ?? null;
    const snap: CoreRuntimeMetricsSnapshot = {
      sessionId: em.sessionId,
      toolchainPatchId: em.toolchainPatchId,
      running: em.running,
      tunChannelAlive: em.tunChannelAlive,
      uptimeMs: em.uptimeMs,
      tunInterface: em.tunInterface,
      tunRxBytes: em.tunRxBytes,
      tunTxBytes: em.tunTxBytes,
      tunRxPackets: em.tunRxPackets,
      tunTxPackets: em.tunTxPackets,
      tunRxErrors: em.tunRxErrors,
      tunTxErrors: em.tunTxErrors,
      tunRxDrops: em.tunRxDrops,
      tunTxDrops: em.tunTxDrops,
      activeConnections: em.activeConnections,
      connectionLifecycle: em.connectionLifecycle,
      openFdCount: em.openFdCount,
      fdBreakdown: em.fdBreakdown,
      startCount: em.startCount ?? 0,
      startFailureCount: em.startFailureCount ?? 0,
      stopCount: em.stopCount ?? 0,
      rawNetworkEvents: em.rawNetworkEvents ?? 0,
      networkSwitches: em.networkSwitches ?? 0,
      coreResetCount: em.coreResetCount ?? 0,
      routerResetCount: em.routerResetCount ?? 0,
      interfaceResetCount: em.interfaceResetCount ?? 0,
      interfaceRefreshCount: em.interfaceRefreshCount ?? 0,
      interfaceEnumCount: em.interfaceEnumCount ?? 0,
      interfaceAddrQueryCount: em.interfaceAddrQueryCount ?? 0,
      interfaceRefreshSkipped: em.interfaceRefreshSkipped ?? 0,
      lastInterfaceCount: em.lastInterfaceCount ?? 0,
      protectSuccess: em.protectSuccess,
      protectFailure: em.protectFailure,
      offlineDialAborts: em.offlineDialAborts ?? 0,
      heapAllocBytes: em.heapAllocBytes,
      heapSysBytes: em.heapSysBytes,
      processRssBytes: em.processRssBytes ?? 0,
      processMemory: em.processMemory,
      oomScoreAdj: em.oomScoreAdj,
      heldByClient: em.heldByClient,
      clientChangedAtMs: em.clientChangedAtMs,
      numGoroutine: em.numGoroutine,
      numGc: em.numGc,
      numForcedGc: em.numForcedGc ?? 0,
      gcPauseTotalNs: em.gcPauseTotalNs ?? 0,
      gcCpuFraction: em.gcCpuFraction ?? 0,
      forcedFreeOsCount: em.forcedFreeOsCount ?? 0,
      freeOsDebouncedCount: em.freeOsDebouncedCount ?? 0,
      effectivePowerMode: em.effectivePowerMode ?? this.lastPowerMode,
      baseMemLimitMb: em.baseMemLimitMb ?? this.userBaseMemLimitMb,
      memLimitMb: em.memLimitMb,
      effectiveGoGc: em.effectiveGoGc ?? 50,
      powerScenario: em.powerScenario ?? '',
      memoryWarnings: em.memoryWarnings,
      memoryRelief: em.memoryRelief,
      thermalLevel: em.thermalLevel ?? this.lastThermalLevel,
      lastErrorCode: em.lastErrorCode
    };
    if (em.routingDecisions !== undefined) {
      snap.routingDecisions = em.routingDecisions;
    }
    if (em.nodeFailover !== undefined) {
      snap.nodeFailover = TelemetryMetrics.normalizeNodeFailover(em.nodeFailover);
      this.followNodeReport(extSnap);
    }
    const metricsAnchorMs: number = em.sampledAtMs > 0
      ? em.sampledAtMs
      : (extSnap.updatedAtMs > 0 ? extSnap.updatedAtMs : Date.now());
    this.telemetry.updateCoreMetrics(snap, metricsAnchorMs);
    this.hasConsumedCoreMetrics = true;

    if (em.sampledAtMs > this.lastConsumedMetricsMs) {
      const prevRate: TrafficRateSample = this.rateTracker.getLatest();
      const updatedRate: TrafficRateSample = this.rateTracker.update(
        em.tunRxBytes,
        em.tunTxBytes,
        em.sampledAtMs,
        em.sessionId
      );
      this.lastConsumedMetricsMs = em.sampledAtMs;
      this.lastConsumedCoreSessionId = em.sessionId;
      this.lastCounterEpochChanged = updatedRate.counterEpochChanged;
      if (updatedRate.counterEpochChanged) {
        this.prevTunRxBytes = em.tunRxBytes;
        this.prevTunTxBytes = em.tunTxBytes;
      } else {
        this.prevTunRxBytes = prevRate.rxBytes;
        this.prevTunTxBytes = prevRate.txBytes;
        if (
          this.trafficHistoryStore !== null &&
          !this.lastDryRun &&
          (updatedRate.rxDeltaBytes > 0 || updatedRate.txDeltaBytes > 0)
        ) {
          this.trafficHistoryStore.recordRealTrafficDelta(
            em.sampledAtMs,
            updatedRate.rxDeltaBytes,
            updatedRate.txDeltaBytes,
            this.activeProfileLabel,
            prevRate.sampledAtMs
          );
        }
      }
    }
  }

  private maybeRequestMetricsSync(nowMs?: number, snapshot?: ExtensionRuntimeSnapshot): void {
    const now: number = nowMs !== undefined ? nowMs : Date.now();
    if (!this.uiVisible || !this.isScreenActive || !this.activeStage2Mode) {
      return;
    }
    let minIntervalMs: number = 3000;
    if (this.reattachVerificationPending) {
      // When the bounded foreground reattach verifier is actively running its backoff schedule,
      // let it own SYNC_METRICS emission instead of spamming every 1.5s indefinitely.
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null && this.reattachVerifier.isPending()) {
        return;
      }
      minIntervalMs = 3000;
    } else {
      const policyIntervalMs: number = this.lastPowerDecision !== undefined
        ? this.lastPowerDecision.metricsSyncIntervalMs
        : 3000;
      if (policyIntervalMs <= 0) {
        return;
      }
      minIntervalMs = policyIntervalMs;
    }
    if (now - this.lastSyncCmdMs < minIntervalMs) {
      return;
    }
    // An abrupt extension exit cannot post a teardown. The live dashboard may stay open
    // indefinitely without a foreground edge. Reuse its next scheduled metrics request to
    // verify ownership after two stale windows and an unanswered request. Idle
    // traffic is normal: SYNC_METRICS forces a fresh snapshot even with zero byte deltas.
    if (snapshot !== undefined && !this.reattachVerificationPending && snapshot.updatedAtMs > 0 &&
      this.lastSyncCmdMs > snapshot.updatedAtMs &&
      now - snapshot.updatedAtMs >= 2 * VpnStateReconciler.REATTACH_FRESHNESS_WINDOW_MS) {
      const previous: UiRuntimeCommand | null = this.probeService.getBridge().loadUiRuntimeCommand();
      if (previous !== null && previous.action === 'SYNC_METRICS' &&
        previous.generation === this.activeExtensionGeneration && previous.uiInstanceId === this.uiInstanceId &&
        previous.updatedAtMs > snapshot.updatedAtMs && this.beginForegroundReverificationIfStale(snapshot.updatedAtMs)) {
        return;
      }
    }
    this.lastSyncCmdMs = now;
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true, undefined, undefined, this.uiVisible);
  }

  /** This page counts on a VPN that is there: connected, or its process sees to it that it works again. */
  public countsOnVpn(): boolean {
    const state: ConnectionState = this.stateMachine.getState();
    return state === ConnectionState.CONNECTED || (state === ConnectionState.RETRYING && !this.isReturningByItself());
  }

  /** This page is about to start the VPN again: in a moment, or as soon as there is a network. Until then there is none. */
  private isReturningByItself(): boolean {
    return this.stateMachine.getState() === ConnectionState.RETRYING &&
      (this.retryScheduler.hasPending() || this.reconnectPolicy.isWaitingForNetwork());
  }

  /** Has the VPN process write its record once. A hidden page asks for that only when it has lost the connection to it. */
  public askVpnForSign(): void {
    this.lastSyncCmdMs = Date.now();
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true, undefined, undefined, this.uiVisible);
  }

  private ensureUiInstanceId(): string {
    if (this.uiInstanceId === undefined || this.uiInstanceId.length === 0) {
      const randSuffix: number = Math.floor(Math.random() * 1000000000);
      this.uiInstanceId = `ui_${Date.now()}_${randSuffix}`;
    }
    return this.uiInstanceId;
  }

  private persistRuntimePreferencePatch(patch: RuntimePreferencePatch): boolean {
    const bridge = this.probeService.getBridge();
    if (typeof bridge.mergeRuntimePreferences !== 'function') {
      return true;
    }
    const targetGen: number = this.activeStage2Mode ? this.getTargetExtensionGeneration() : 0;
    const fullPatch: RuntimePreferencePatch = {
      generation: patch.generation !== undefined ? patch.generation : targetGen,
      uiInstanceId: this.ensureUiInstanceId(),
      userLowPowerMode: patch.userLowPowerMode,
      userBaseMemLimitMb: patch.userBaseMemLimitMb,
      autoReconnectEnabled: patch.autoReconnectEnabled,
      allowBackgroundRun: patch.allowBackgroundRun,
      allowFreeOsMemoryOnDrop: patch.allowFreeOsMemoryOnDrop,
      uiVisible: patch.uiVisible,
      failoverNodes: patch.failoverNodes,
      keepTraffic: this.backgroundKeepEnabled // with every write, so that none that failed is missed
    };
    const res: RuntimePreferenceWriteResult = bridge.mergeRuntimePreferences(fullPatch, Date.now());
    if (!res.ok) {
      this.lastRuntimePrefWriteFailed = true;
      this.lastRuntimePrefWriteError = res.errorMessage.length > 0 ? res.errorMessage : 'runtime_prefs_write_failed';
      this.telemetry.recordMarker(`runtime_prefs_write_failed:${this.lastRuntimePrefWriteError}`);
      return false;
    }
    this.lastRuntimePrefWriteFailed = false;
    this.lastRuntimePrefWriteError = '';
    this.lastPendingPrefsRevision = res.snapshot.prefsRevision;
    return true;
  }

  private sendRuntimeCommandDetailed(
    action: 'SYNC_METRICS' | 'UPDATE_POWER_MODE' | 'RESET_NETWORK' | 'TRIGGER_GRADED_RECOVERY' | 'CONFIRM_BUSINESS_RECOVERY' | 'UPDATE_AUTO_RECONNECT',
    powerMode: string,
    netType: string,
    netId: number,
    netAvailable: boolean,
    recoveryErrorCode?: string,
    recoveryReason?: string,
    uiVisible?: boolean,
    allowFreeOsMemory?: boolean,
    verifiedAtMs?: number,
    coreSessionId?: number,
    recoveryEpisodeId?: number,
    recoveryActionId?: number,
    baselineCapturedAtMs?: number,
    networkEpoch?: number,
    autoReconnectEnabled?: boolean,
    userLowPowerMode?: boolean,
    userBaseMemLimitMb?: number
  ): DetailedRuntimeCommandResult {
    const uiId: string = typeof this.ensureUiInstanceId === 'function'
      ? this.ensureUiInstanceId()
      : (this.uiInstanceId ?? 'ui_ext');
    const bridge = this.probeService.getBridge();
    const prevCmd: UiRuntimeCommand | null = bridge.loadUiRuntimeCommand();
    if (prevCmd !== null && prevCmd !== undefined && prevCmd.seq > this.cmdSeq) {
      this.cmdSeq = prevCmd.seq;
    }
    this.cmdSeq += 1;
    const targetGen: number = (this.activeExtensionGeneration !== undefined && this.activeExtensionGeneration > 0)
      ? this.activeExtensionGeneration
      : this.activeCtrlGeneration;
    const attachPrefsRev: number | undefined = (action === 'UPDATE_AUTO_RECONNECT' || action === 'UPDATE_POWER_MODE') &&
      typeof this.lastPendingPrefsRevision === 'number' &&
      this.lastPendingPrefsRevision > 0
      ? this.lastPendingPrefsRevision
      : undefined;
    const cmd: UiRuntimeCommand = {
      seq: this.cmdSeq,
      uiInstanceId: uiId,
      generation: targetGen,
      action: action,
      powerMode: powerMode.length > 0 ? powerMode : undefined,
      uiVisible: uiVisible,
      allowFreeOsMemory: allowFreeOsMemory,
      userLowPowerMode: userLowPowerMode,
      userBaseMemLimitMb: userBaseMemLimitMb,
      autoReconnectEnabled: autoReconnectEnabled,
      prefsRevision: attachPrefsRev,
      netType: netType.length > 0 ? netType : undefined,
      netId: netId,
      netAvailable: netAvailable,
      recoveryErrorCode: recoveryErrorCode,
      recoveryReason: recoveryReason,
      verifiedAtMs: verifiedAtMs,
      baselineCapturedAtMs: baselineCapturedAtMs,
      networkEpoch: networkEpoch,
      coreSessionId: coreSessionId,
      recoveryEpisodeId: recoveryEpisodeId,
      recoveryActionId: recoveryActionId,
      updatedAtMs: Date.now()
    };
    if (typeof bridge.saveUiRuntimeCommandDetailed === 'function') {
      const enqRes: CommandEnqueueResult = bridge.saveUiRuntimeCommandDetailed(cmd);
      const delivered: boolean = enqRes.ok && !enqRes.droppedOldest;
      if (!delivered) {
        const rejReason: string = enqRes.rejectedReason !== undefined && enqRes.rejectedReason.length > 0
          ? enqRes.rejectedReason
          : 'ERR_CMD_WRITE_FAILED';
        this.telemetry.recordMarker(`runtime_cmd_write_failed:${action}:${rejReason}:gen=${targetGen}:seq=${this.cmdSeq}`);
        return {
          ok: false,
          rejectedReason: rejReason,
          errorMessage: enqRes.errorMessage,
          generation: targetGen,
          uiInstanceId: uiId,
          seq: this.cmdSeq,
          action: action
        };
      }
      return {
        ok: true,
        rejectedReason: '',
        errorMessage: '',
        generation: targetGen,
        uiInstanceId: uiId,
        seq: this.cmdSeq,
        action: action
      };
    }
    const saved: boolean = bridge.saveUiRuntimeCommand(cmd);
    if (saved === false) {
      this.telemetry.recordMarker(`runtime_cmd_write_failed:${action}:gen=${targetGen}:seq=${this.cmdSeq}`);
      return {
        ok: false,
        rejectedReason: 'ERR_CMD_WRITE_FAILED',
        errorMessage: 'saveUiRuntimeCommand_returned_false',
        generation: targetGen,
        uiInstanceId: uiId,
        seq: this.cmdSeq,
        action: action
      };
    }
    return {
      ok: true,
      rejectedReason: '',
      errorMessage: '',
      generation: targetGen,
      uiInstanceId: uiId,
      seq: this.cmdSeq,
      action: action
    };
  }

  private sendRuntimeCommand(
    action: 'SYNC_METRICS' | 'UPDATE_POWER_MODE' | 'RESET_NETWORK' | 'TRIGGER_GRADED_RECOVERY' | 'CONFIRM_BUSINESS_RECOVERY' | 'UPDATE_AUTO_RECONNECT',
    powerMode: string,
    netType: string,
    netId: number,
    netAvailable: boolean,
    recoveryErrorCode?: string,
    recoveryReason?: string,
    uiVisible?: boolean,
    allowFreeOsMemory?: boolean,
    verifiedAtMs?: number,
    coreSessionId?: number,
    recoveryEpisodeId?: number,
    recoveryActionId?: number,
    baselineCapturedAtMs?: number,
    networkEpoch?: number,
    autoReconnectEnabled?: boolean,
    userLowPowerMode?: boolean,
    userBaseMemLimitMb?: number
  ): boolean {
    if (typeof this.sendRuntimeCommandDetailed === 'function') {
      return this.sendRuntimeCommandDetailed(
        action,
        powerMode,
        netType,
        netId,
        netAvailable,
        recoveryErrorCode,
        recoveryReason,
        uiVisible,
        allowFreeOsMemory,
        verifiedAtMs,
        coreSessionId,
        recoveryEpisodeId,
        recoveryActionId,
        baselineCapturedAtMs,
        networkEpoch,
        autoReconnectEnabled,
        userLowPowerMode,
        userBaseMemLimitMb
      ).ok;
    }
    const uiId: string = typeof this.ensureUiInstanceId === 'function'
      ? this.ensureUiInstanceId()
      : (this.uiInstanceId ?? 'ui_ext');
    const prevCmd: UiRuntimeCommand | null = this.probeService.getBridge().loadUiRuntimeCommand();
    if (prevCmd !== null && prevCmd !== undefined && prevCmd.seq > this.cmdSeq) {
      this.cmdSeq = prevCmd.seq;
    }
    this.cmdSeq += 1;
    const targetGen: number = (this.activeExtensionGeneration !== undefined && this.activeExtensionGeneration > 0)
      ? this.activeExtensionGeneration
      : this.activeCtrlGeneration;
    const cmd: UiRuntimeCommand = {
      seq: this.cmdSeq,
      uiInstanceId: uiId,
      generation: targetGen,
      action: action,
      powerMode: powerMode.length > 0 ? powerMode : undefined,
      uiVisible: uiVisible,
      allowFreeOsMemory: allowFreeOsMemory,
      userLowPowerMode: userLowPowerMode,
      userBaseMemLimitMb: userBaseMemLimitMb,
      autoReconnectEnabled: autoReconnectEnabled,
      netType: netType.length > 0 ? netType : undefined,
      netId: netId,
      netAvailable: netAvailable,
      recoveryErrorCode: recoveryErrorCode,
      recoveryReason: recoveryReason,
      verifiedAtMs: verifiedAtMs,
      baselineCapturedAtMs: baselineCapturedAtMs,
      networkEpoch: networkEpoch,
      coreSessionId: coreSessionId,
      recoveryEpisodeId: recoveryEpisodeId,
      recoveryActionId: recoveryActionId,
      updatedAtMs: Date.now()
    };
    const saved: boolean = this.probeService.getBridge().saveUiRuntimeCommand(cmd);
    if (saved === false) {
      this.telemetry.recordMarker(`runtime_cmd_write_failed:${action}:gen=${targetGen}:seq=${this.cmdSeq}`);
      return false;
    }
    return true;
  }

  public setDisplayLocale(locale: 'zh-Hans' | 'zh-Hant' | 'en'): void {
    if (this.displayLocale === locale) {
      return;
    }
    this.displayLocale = locale;
    void this.pushNotificationUpdate();
  }

  private async pushNotificationUpdate(): Promise<void> {
    if (this.reattachVerificationPending) {
      return;
    }
    const smSnap: ConnectionStateSnapshot = this.stateMachine.getSnapshot();
    const telSnap: StabilityTelemetrySnapshot = this.telemetry.getSnapshot(Date.now());
    const rates: TrafficRateSample = this.rateTracker.getLatest();
    const loc: 'zh-Hans' | 'zh-Hant' | 'en' = this.displayLocale;

    let hint: string = '';
    if (smSnap.state === ConnectionState.CONNECTED) {
      const evidence: LayeredConnectionEvidence = this.getLayeredEvidence();
      const stage = evidence.healthAssessment.verificationStage;
      if (stage === 'VERIFIED_USABLE') {
        hint = loc === 'en' ? 'Verified' : (loc === 'zh-Hant' ? '連線可用' : '真实连接可用');
      } else if (stage === 'VERIFYING') {
        hint = loc === 'en' ? 'Verifying' : (loc === 'zh-Hant' ? '正在驗證' : '正在验证');
      } else if (stage === 'CONFIRMED_STALLED') {
        hint = loc === 'en' ? 'Stalled' : (loc === 'zh-Hant' ? '疑似中斷' : '疑似断流');
      } else if (stage === 'IDLE_NO_TRAFFIC') {
        hint = loc === 'en' ? 'Idle' : (loc === 'zh-Hant' ? '閒置無流量' : '空闲无流量');
      } else {
        hint = loc === 'en' ? 'Ready · Unverified' : (loc === 'zh-Hant' ? '已就緒·待驗證' : '核心已就绪·待验证');
      }
    }

    await this.notificationService.updateCard(
      {
        state: smSnap.state,
        connectedDurationMs: smSnap.state === ConnectionState.CONNECTED ? telSnap.continuousTunnelUptimeMs : 0,
        rxBytes: rates.rxBytes,
        txBytes: rates.txBytes,
        rxRateBps: rates.rxRateBps,
        txRateBps: rates.txRateBps,
        hasTrafficData: this.hasConsumedCoreMetrics,
        healthHint: hint,
        locale: loc,
        seenAtMs: this.uiVisible ? 0 : Date.now()
      },
      this.isScreenActive
    );
  }

  private handleNetworkEvent(eventType: string, netId: number, bearers: Array<string>): void {
    let cbType: NetworkCallbackType;
    if (eventType === 'netAvailable' || (eventType === 'initial_default_net' && netId > 0)) {
      cbType = 'netAvailable';
    } else if (eventType === 'netCapabilitiesChange') {
      cbType = 'netCapabilitiesChange';
    } else if (eventType === 'netLost') {
      cbType = 'netLost';
    } else if (eventType === 'netUnavailable' || (eventType === 'initial_default_net' && netId === 0)) {
      cbType = 'netUnavailable';
    } else {
      return;
    }

    const decision: CoalescedNetworkDecision = this.uiNetCoalescer.evaluate(cbType, netId, bearers);
    if (!decision.shouldNotifyCore) {
      return;
    }

    this.invalidateInFlightVerification(`network_event:${cbType}:${decision.changeKind}`);
    // This observation necessarily predates this RESTORED callback, even if
    // both fall in the same clock tick. Never claim verified connectivity.
    if (decision.changeKind === 'RESTORED' && this.lastEndToEnd?.status === 'OFFLINE_PHYSICAL') {
      this.lastEndToEnd = {
        status: 'UNTESTED', checkedAtMs: 0, latencyMs: 0, usedDirectFallback: false,
        detail: '网络已恢复，通道待验证。'
      };
    }
    const now: number = Date.now();
    const primaryBearer: string = decision.effectiveBearer;
    if (cbType === 'netLost' || cbType === 'netUnavailable') {
      const directive: RecoveryDirective = this.reconnectPolicy.onNetworkLost(netId);
      if (directive.action === 'PAUSE_OFFLINE') {
        this.retryScheduler.cancel();
        if (this.outageStartedMs === 0) {
          this.outageStartedMs = now;
        }
        if (this.stateMachine.getState() === ConnectionState.CONNECTED) {
          this.stateMachine.enterRetrying(
            this.activeCtrlGeneration,
            directive.reason,
            'NETWORK_LOST',
            directive.reason,
            now
          );
          // Preserve continuousTunnelSinceMs across transient physical handoffs while Go core stays alive
          this.telemetry.recordDisconnect('network_lost', now, true, true);
          void this.pushNotificationUpdate();
        }
      }
      // The page (foreground or background) sees the outage begin: a failover that has to wait for the
      // network knows it is waiting. One call per real change, never on a timer.
      if (decision.changeKind === 'OFFLINE' && !this.disposed && this.onStatePushHook !== null) {
        this.onStatePushHook();
      }
      return;
    }

    // Extension owns physical NetConnection callbacks directly; UI only records switch telemetry
    // and avoids echoing duplicate RESET_NETWORK commands that would reset the core twice.
    if (cbType === 'netCapabilitiesChange' && decision.changeKind !== 'RESTORED') {
      this.telemetry.recordNetworkSwitch();
      this.reconnectPolicy.onNetworkSwitched(primaryBearer, decision.effectiveNetId);
      return;
    }

    const directive: RecoveryDirective = this.reconnectPolicy.onNetworkAvailable(primaryBearer, decision.effectiveNetId);
    const autoRecForNet: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
      ? this.reconnectPolicy.isAutoReconnectEnabled()
      : this.autoReconnectEnabled !== false;
    if (directive.action === 'START_CONNECT' && this.activeStage2Mode && autoRecForNet) {
      const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
      // A start that is still coming up (the new extension has not reported in yet) serves this return
      // too: relaunching now would stop it and start over on every flap of the network.
      const startUnderway: boolean = this.stateMachine.getState() === ConnectionState.CONNECTING;
      // Only relaunch Extension from UI if Extension is no longer alive; otherwise Extension recovers autonomously.
      if (!extSnap.extensionAlive && !startUnderway) {
        this.lastRestartReason = `network_restored:${primaryBearer}`;
        this.telemetry.recordMarker(`network_restored:${primaryBearer}:${decision.effectiveNetId}`);
        void this.executeAutoRecovery(this.lastRestartReason);
      }
    }
    // The network is back (the stale offline result was already discarded above): the page decides
    // again on the live state by itself (for example the one backup switch that waited after same-node
    // recovery gave up), with no extension push or wake-up needed. One call per real return
    // (duplicates are coalesced above), never on a timer.
    if (decision.changeKind === 'RESTORED' && !this.disposed && this.onStatePushHook !== null) {
      this.onStatePushHook();
    }
  }

  private reconcileIntoStateMachine(vpnSnap: VpnProbeSnapshot, extSnap: ExtensionRuntimeSnapshot): void {
    if (this.unwrittenStart?.isPending(this.probeService.getBridge().loadUiControlState()) === true) {
      return;
    }
    const now: number = Date.now();
    const gen: number = this.activeCtrlGeneration;
    const obsExtGen: number = extSnap.generation > vpnSnap.generation ? extSnap.generation : vpnSnap.generation;
    const prevExtGen: number = this.activeExtensionGeneration ?? 0;
    if (obsExtGen > 0 && obsExtGen >= prevExtGen) {
      this.activeExtensionGeneration = obsExtGen;
    }

    if (vpnSnap.phase === Stage1ProbePhase.AUTH_DENIED || vpnSnap.lastErrorCode === 2203001) {
      const authStamp: string = `auth:${gen}:${vpnSnap.updatedAtMs}`;
      if (!this.retryScheduler.markErrorProcessed(authStamp)) {
        return;
      }
      this.connectWatchdog.cancel();
      this.retryScheduler.cancel();
      this.manuallyStoppedOrRevoked = true;
      if (typeof this.clearControlledRebuildStop === 'function') {
        this.clearControlledRebuildStop('auth_denied');
      }
      if (typeof this.clearPendingRecoveryCommand === 'function') {
        this.clearPendingRecoveryCommand('auth_denied');
      }
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelPendingRebuild('auth_denied');
      }
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      if (typeof this.clearRetainedSessionContext === 'function') {
        this.clearRetainedSessionContext('auth_denied');
      } else {
        this.lastProfile = null;
        this.lastDnsPolicy = null;
        this.lastTunConfig = null;
        this.lastExtraOutbounds = [];
      }
      this.reconnectPolicy.onAuthDenied();
      this.telemetry.recordAuthDenied();
      this.stateMachine.enterActionRequired(
        gen,
        'AUTH_DENIED',
        vpnSnap.note.length > 0 ? vpnSnap.note : '用户拒绝系统 VPN 授权',
        now
      );
      return;
    }

    const differentOwner: boolean = VpnStateReconciler.hasOwnerConflict(vpnSnap.generation, vpnSnap.requestId, extSnap);
    if (differentOwner && vpnSnap.phase === Stage1ProbePhase.REQUESTING_AUTH) {
      // Preserve the watchdog for a new START. An already connected controller
      // belongs to the previous request and must relinquish its retry context.
      const prior: ConnectionState = this.stateMachine.getState();
      if (prior === ConnectionState.CONNECTED || prior === ConnectionState.RETRYING) {
        this.retryScheduler.cancel();
        this.reconnectPolicy.onUserManualStop();
        this.activeScopeTracker?.clear();
        this.clearRetainedSessionContext('request_replaced');
        this.activeStage2Mode = false;
        this.activeRequestId = '';
        this.stateMachine.enterActionRequired(gen, 'ERR_SESSION_CHANGED', '连接记录已变化，请重新核对连接。', now);
      }
      return;
    }
    if (!differentOwner && typeof this.reconcilePendingRecoveryReceipt === 'function') {
      this.reconcilePendingRecoveryReceipt(extSnap, now);
    }

    const extEpisodeStage: string = extSnap.recoverySummary !== undefined ? extSnap.recoverySummary.episodeStage : '';
    // An extension that gave up leaves its error until it has stopped, which may be after the next START. It says nothing about
    // that one.
    const leftBehind: boolean = extSnap.generation < vpnSnap.generation;
    const isExtTerminalL4: boolean = !differentOwner && !leftBehind &&
      (extSnap.lastErrorCode === -2005 || extEpisodeStage === 'TERMINAL_FAILURE');
    // The extension uses ERROR/RETRYING with no error code for its bounded L3 marker.
    // Keep the UI in recovery, hand off cleanly from foreground reattach verification if pending
    // (so a ~9.5s reattach timeout NEVER wipes a valid same-gen 45s L3 rebuild!), and leave the
    // only retry budget and timeout to the extension.
    if (
      !isExtTerminalL4 &&
      !this.manuallyStoppedOrRevoked &&
      vpnSnap.phase === Stage1ProbePhase.ERROR &&
      vpnSnap.connectionStateMirror === ConnectionState.RETRYING &&
      vpnSnap.lastErrorCode === 0 &&
      extSnap.generation === vpnSnap.generation &&
      (this.activeExtensionGeneration <= 0 || extSnap.generation === this.activeExtensionGeneration) &&
      extSnap.requestId === vpnSnap.requestId &&
      VpnStateReconciler.isSameGenerationRebuildInFlight(extSnap, now)
    ) {
      if (this.reattachVerificationPending) {
        if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
          this.reattachVerifier.cancel();
        }
        this.reattachVerificationPending = false;
        this.reattachVerificationTimedOut = false;
        this.reattachTimeoutReasonCode = '';
        this.reattachBaselineExtUpdatedAtMs = 0;
        this.reattachVerificationNote = '';
      }
      this.retryScheduler.cancel();
      this.connectWatchdog.cancel();
      if (this.stateMachine.getState() !== ConnectionState.RETRYING) {
        this.stateMachine.enterRetrying(gen, '正在重建 VPN 隧道', '', '', now);
      }
      return;
    }
    // The VPN process repairs its core by itself, without taking the VPN down. A page that nobody looks at only says so, however
    // long that takes: its own way is a new VPN, which the system may refuse to a page in the background.
    if (this.uiVisible === false && !isExtTerminalL4 && !differentOwner && !leftBehind && !this.manuallyStoppedOrRevoked &&
      vpnSnap.phase === Stage1ProbePhase.ERROR && VpnStateReconciler.isRepairingItself(extSnap)) {
      this.retryScheduler.cancel();
      this.connectWatchdog.cancel();
      if (this.stateMachine.getState() !== ConnectionState.RETRYING) {
        this.stateMachine.enterRetrying(gen, '已受理分级恢复，等待执行', '', '', now);
      }
      return;
    }
    const staleRebuildMarkerNoVpn: boolean =
      !isExtTerminalL4 &&
      vpnSnap.phase === Stage1ProbePhase.ERROR &&
      vpnSnap.connectionStateMirror === ConnectionState.RETRYING &&
      vpnSnap.lastErrorCode === 0 &&
      (vpnSnap.coreErrorCode === undefined || vpnSnap.coreErrorCode.length === 0) &&
      extSnap.rebuildMarker !== undefined &&
      extSnap.rebuildMarker !== null &&
      vpnSnap.osVpnCheck === SystemVpnActiveCheck.NO_VPN &&
      !VpnStateReconciler.isSameGenerationRebuildInFlight(extSnap, now);
    // onDestroy ran, but the system refused to release a tunnel that it had already removed. That is an ended
    // session, not a core error worth another attempt.
    const teardownRefused: boolean = !differentOwner &&
      extSnap.lifecycleState === ExtensionLifecycleState.ERROR &&
      extSnap.destroyResult === VpnDestroyResult.FAILED &&
      !extSnap.extensionAlive &&
      this.sessionEstablishedInCurrentCtrlGen === true &&
      this.probeService.getBridge().loadUiControlState().desiredAction === DesiredVpnAction.START;
    // The system has started the VPN process again, which has no configuration then. The page that started the session starts it
    // again (below). To one that has only taken it on, or that must not reconnect by itself, the VPN is gone, like any other that
    // the system has ended.
    const endedWithItsProcess: boolean = !differentOwner && !leftBehind &&
      extSnap.lastErrorCode === -2002 && extSnap.coreErrorCode === 'ERR_CONFIG_MISSING' &&
      extSnap.generation === this.activeExtensionGeneration &&
      (this.reattachVerificationPending === true || this.stateMachine.getState() === ConnectionState.CONNECTED ||
        this.stateMachine.getState() === ConnectionState.RETRYING) &&
      typeof this.hasActiveReconnectContext === 'function' && (!this.hasActiveReconnectContext() ||
        (typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function' && !this.reconnectPolicy.isAutoReconnectEnabled()));
    if (!staleRebuildMarkerNoVpn && !teardownRefused && !endedWithItsProcess &&
      (vpnSnap.phase === Stage1ProbePhase.ERROR || isExtTerminalL4)) {
      const errCode: string = isExtTerminalL4
        ? VpnStateReconciler.terminalRecoveryCode(vpnSnap, extSnap)
        : (vpnSnap.coreErrorCode !== undefined && vpnSnap.coreErrorCode.length > 0
          ? vpnSnap.coreErrorCode
          : (!leftBehind && extSnap.coreErrorCode !== undefined && extSnap.coreErrorCode.length > 0
            ? extSnap.coreErrorCode
            : `VPN_${vpnSnap.lastErrorCode}`));
      const stampTs: number = vpnSnap.updatedAtMs >= extSnap.updatedAtMs ? vpnSnap.updatedAtMs : extSnap.updatedAtMs;
      const errorStamp: string = `err:${gen}:${stampTs}:${errCode}`;
      if (!this.retryScheduler.markErrorProcessed(errorStamp)) {
        return;
      }
      this.connectWatchdog.cancel();
      // An established session never loses its config inside one extension instance: L2/L3 recovery
      // reuses the in-memory copy. ERR_CONFIG_MISSING for that same session therefore means the
      // system restarted the extension, and the new instance cannot reload the handoff file that
      // was erased after first use. Only the UI can stage it again, so this is a service reclaim
      // for the bounded auto-recovery, not a terminal failure. A first start stays terminal.
      const extRestartedAfterEstablished: boolean =
        errCode === 'ERR_CONFIG_MISSING' &&
        extSnap.lastErrorCode === -2002 &&
        (this.stateMachine.getState() === ConnectionState.CONNECTED || this.sessionEstablishedInCurrentCtrlGen === true) &&
        (this.activeExtensionGeneration <= 0 || extSnap.generation === this.activeExtensionGeneration) &&
        !this.manuallyStoppedOrRevoked &&
        this.reconnectPolicy.isUserDesiringConnected() &&
        (typeof this.hasActiveReconnectContext !== 'function' || this.hasActiveReconnectContext());
      if (errCode === 'ERR_CONFIG_MISSING' && !extRestartedAfterEstablished && this.stateMachine.getState() === ConnectionState.FAILED) {
        return; // It had given up before that process was started again. What this page says about it still holds.
      }
      const nonRecoverable: boolean = !extRestartedAfterEstablished && (
        vpnSnap.lastErrorCode === 401 ||
        vpnSnap.lastErrorCode === 2203001 ||
        vpnSnap.lastErrorCode === -2002 ||
        vpnSnap.lastErrorCode === -2003 ||
        vpnSnap.lastErrorCode === -2005 ||
        (!leftBehind && (extSnap.lastErrorCode === -2005 || extEpisodeStage === 'TERMINAL_FAILURE')) ||
        errCode === 'ERR_MTU_MISMATCH' ||
        errCode === 'ERR_IPV6_UNSUPPORTED' ||
        errCode === 'ERR_IPV6_MISMATCH' ||
        errCode === 'ERR_CONFIG_MISSING' ||
        errCode === 'ERR_CORE_STATUS_UNAVAILABLE' ||
        errCode === 'ERR_TUN_REMOVED' ||
        errCode === 'ERR_VPN_DESTROY_FAILED' ||
        errCode === 'ERR_RECOVERY_RATE_LIMITED' ||
        errCode === 'ERR_RECOVERY_TERMINAL_L4' ||
        errCode === 'ERR_TUN_REBUILD_TIMEOUT' ||
        errCode === 'ERR_TUN_REBUILD_FAILED' ||
        errCode === 'ERR_NO_REAL_PROFILE' ||
        errCode === 'ERR_ALLOW_LIST_EMPTY');
      const recoverable: boolean = !nonRecoverable;

      const baseErrMsg: string = vpnSnap.lastErrorMessage.length > 0
        ? vpnSnap.lastErrorMessage
        : (extSnap.lastErrorMessage.length > 0 ? extSnap.lastErrorMessage : '连接恢复已终止，需要人工检查后重新连接');

      const autoRecEnabled: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
        ? this.reconnectPolicy.isAutoReconnectEnabled()
        : this.autoReconnectEnabled !== false;

      if (!autoRecEnabled) {
        this.retryScheduler.cancel();
        if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
          this.rebuildGate.cancelAutoRecoveryOnly('auto_reconnect_disabled');
        }
        if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
          this.activeScopeTracker.clear();
        }
        this.telemetry.recordDisconnect(`error_manual_required:${errCode}`, now, false);
        this.stateMachine.enterFailed(
          gen,
          errCode,
          `${baseErrMsg}（自动重连已关闭，请手动重新连接）`,
          now
        );
        return;
      }

      const directive: RecoveryDirective = this.reconnectPolicy.onCoreError(errCode, recoverable);
      if (directive.action === 'SCHEDULE_RETRY') {
        if (this.outageStartedMs === 0) {
          this.outageStartedMs = now;
        }
        // NOTE: Do NOT call recordReconnectAttempt() here — requestConfirmedRebuild('auto_recovery')
        // records it ONCE when the actual recovery attempt executes (eliminates double-counting!).
        this.stateMachine.enterRetrying(gen, directive.reason, errCode, baseErrMsg, now);
        this.scheduleBoundedRetry(directive.delayMs, `core_error:${errCode}`);
      } else if (directive.action === 'PAUSE_OFFLINE') {
        // Nothing has failed for good: the return of the network starts the connection again.
        if (this.outageStartedMs === 0) {
          this.outageStartedMs = now;
        }
        this.retryScheduler.cancel();
        this.stateMachine.enterRetrying(gen, directive.reason, errCode, baseErrMsg, now);
      } else {
        this.retryScheduler.cancel();
        if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
          this.activeScopeTracker.clear();
        }
        this.telemetry.recordDisconnect(`error:${errCode}`, now, recoverable);
        if (recoverable && this.startRefusedBehind === true) {
          this.putOffStart(gen, now);
        } else {
          this.stateMachine.enterFailed(gen, errCode, baseErrMsg, now);
        }
      }
      return;
    }

    const verifyingReattach: boolean = this.reattachVerificationPending === true;

    // P0 Stale-Reattach Clearance: when OS confirms NO_VPN (or persisted extension is already ended)
    // during cold-start/upgrade/foreground verification, idempotently clear stale connection, receipt,
    // uptime, rate, timers, runtime config, and notification WITHOUT auto-relaunching a dead session.
    if (
      (verifyingReattach || staleRebuildMarkerNoVpn) &&
      (vpnSnap.osVpnCheck === SystemVpnActiveCheck.NO_VPN ||
        teardownRefused ||
        (vpnSnap.phase === Stage1ProbePhase.IDLE && !vpnSnap.extensionAlive))
    ) {
      this.recordVpnLoss(this.probeService.getBridge().loadUiControlState().desiredAction, now);
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.cancel();
      }
      if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
        this.stopVerifier.cancel();
      }
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      this.activeStage2Mode = false;
      this.activeRequestId = '';
      this.hasConsumedCoreMetrics = false;
      this.lastConsumedMetricsMs = 0;
      this.lastConsumedCoreSessionId = 0;
      this.lastCounterEpochChanged = false;
      this.prevTunRxBytes = 0;
      this.prevTunTxBytes = 0;
      this.outageStartedMs = 0;
      this.recoveryInProgress = false;
      this.externalVerifyBaseline = null;
      if (typeof this.clearRetainedSessionContext === 'function') {
        this.clearRetainedSessionContext('stale_reattach_no_vpn');
      } else {
        this.lastProfile = null;
        this.lastDnsPolicy = null;
        this.lastTunConfig = null;
        this.lastExtraOutbounds = [];
      }
      this.connectWatchdog.cancel();
      this.retryScheduler.cancel();
      this.reconnectPolicy.onUserManualStop();
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      if (this.rateTracker !== undefined && this.rateTracker !== null) {
        this.rateTracker.reset();
      }
      if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      if (this.trafficHistoryStore !== undefined && this.trafficHistoryStore !== null) {
        this.trafficHistoryStore.endActiveSession(now, 'stale_reattach_no_vpn');
      }
      if (typeof this.probeService.getBridge().clearRuntimeSingBoxConfig === 'function') {
        this.probeService.getBridge().clearRuntimeSingBoxConfig();
      }
      this.stateMachine.completeDisconnected(
        gen,
        vpnSnap.note.length > 0 ? vpnSnap.note : '系统确认当前无本应用 VPN 隧道，已清理旧连接状态。',
        now
      );
      if (this.notificationService !== undefined && this.notificationService !== null) {
        void this.notificationService.cancelCard();
      }
      return;
    }

    if (vpnSnap.tunFd >= 0 && !verifyingReattach) {
      this.stateMachine.attachTunDescriptor(gen, vpnSnap.tunFd, now);
    }

    // Dry-Run diagnostic mode: once local TUN + sing-box core are genuinely running, cancel the 45s
    // startup watchdog and complete startup cleanly while remaining DISCONNECTED (never faking CONNECTED).
    if (
      this.lastDryRun &&
      vpnSnap.dataPlaneAttached &&
      extSnap.coreRunning === true &&
      vpnSnap.tunFd >= 0 &&
      vpnSnap.connectionStateMirror === ConnectionState.DISCONNECTED
    ) {
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.cancel();
      }
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      this.connectWatchdog.cancel();
      this.retryScheduler.clearProcessedErrors();
      this.retryScheduler.cancel();
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      const dryNote: string = vpnSnap.note.length > 0
        ? vpnSnap.note
        : `Dry-Run 本地 TUN + sing-box 核心运行中 (fd=${vpnSnap.tunFd}，未连接远端代理)`;
      this.stateMachine.confirmDryRunCoreReady(gen, vpnSnap.tunFd, true, dryNote, now);
      return;
    }

    if (
      vpnSnap.dataPlaneAttached &&
      extSnap.coreRunning === true &&
      vpnSnap.tunFd >= 0 &&
      vpnSnap.connectionStateMirror === ConnectionState.CONNECTED
    ) {
      if (verifyingReattach) {
        const osConfirmedActive: boolean = vpnSnap.osVpnCheck === SystemVpnActiveCheck.VPN_STILL_ACTIVE;
        // OS presence alone does not identify the VPN owner. A pre-wake sample, even if
        // only a few milliseconds old, cannot stand in for a new LinkFlow response.
        const hasResponse: boolean = !differentOwner && extSnap.extensionAlive &&
          extSnap.generation === this.reattachBaselineGeneration &&
          extSnap.generation === this.activeExtensionGeneration &&
          extSnap.requestId === this.activeRequestId &&
          extSnap.updatedAtMs > this.reattachBaselineExtUpdatedAtMs;
        if (!osConfirmedActive || !hasResponse) {
          // Unknown OS state or uncorroborated VPN (could belong to another VPN app):
          // NEVER report CONNECTED and NEVER emit an active split-tunnel receipt.
          this.reattachVerificationNote = osConfirmedActive
            ? '检测到系统 VPN，但未收到 LinkFlow 核心最新回应（可能为其他 VPN），暂不标记为已连接'
            : '正在核对系统连接状态（暂未获得系统确认），暂不标记为已连接';
          if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
            this.activeScopeTracker.clear();
          }
          return;
        }
        if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
          this.reattachVerifier.cancel();
        }
        this.reattachVerificationPending = false;
        this.reattachVerificationTimedOut = false;
        this.reattachTimeoutReasonCode = '';
        this.reattachBaselineExtUpdatedAtMs = 0;
        this.reattachVerificationNote = '';
        this.ingestExtensionMetrics(extSnap);
        this.stateMachine.attachTunDescriptor(gen, vpnSnap.tunFd, now);
      }

      this.connectWatchdog.cancel();
      const recSummary = extSnap.recoverySummary;
      const recStage: string = recSummary !== undefined ? recSummary.episodeStage : '';
      const extRecoveryPendingExecution: boolean =
        recSummary !== undefined &&
        recSummary.hasActiveFault === true &&
        (recStage === 'RECOVERY_SCHEDULED' || recStage === 'RECOVERY_IN_FLIGHT' || recStage === 'OFFLINE_PAUSED');
      if (extRecoveryPendingExecution) {
        // Extension accepted/scheduled graded recovery (e.g. L1 armed for backoff delay) while the
        // old core is still running and wrote an ACTIVE receipt snapshot. Keep RETRYING and NEVER
        // promote back to CONNECTED or call recordRecoveryCompleted before recovery actually runs!
        if (this.stateMachine.getState() !== ConnectionState.RETRYING) {
          this.stateMachine.enterRetrying(gen, '已受理分级恢复，等待执行', '', '', now);
        }
        return;
      }
      const extFaultUnresolved: boolean =
        recSummary !== undefined &&
        recSummary.hasActiveFault === true &&
        recStage === 'AWAITING_VERIFICATION';
      if (this.stateMachine.getState() !== ConnectionState.CONNECTED) {
        const wasRetry: boolean = this.recoveryInProgress || this.reconnectPolicy.getAttemptCount() > 0;
        const coreReadyNote: string = vpnSnap.note.length > 0
          ? vpnSnap.note
          : '核心已就绪 (TUN + sing-box 运行中，等待端到端核验)';
        if (this.stateMachine.confirmConnected(gen, vpnSnap.tunFd, true, true, coreReadyNote, now)) {
          this.sessionEstablishedInCurrentCtrlGen = true;
          this.retryScheduler.clearProcessedErrors();
          this.retryScheduler.cancel();
          this.reconnectPolicy.onConnectedSucceeded();
          this.telemetry.recordConnected(now, wasRetry);
          if (this.outageStartedMs > 0 && !extFaultUnresolved) {
            this.telemetry.recordRecoveryCompleted(now - this.outageStartedMs, now);
            this.outageStartedMs = 0;
          }
          if (!extFaultUnresolved) {
            this.recoveryInProgress = false;
          }
        }
      } else if (this.outageStartedMs > 0 && !extFaultUnresolved) {
        // Fault episode transitioned from AWAITING_VERIFICATION -> IDLE on confirmed business recovery.
        this.telemetry.recordRecoveryCompleted(now - this.outageStartedMs, now);
        this.outageStartedMs = 0;
        this.recoveryInProgress = false;
      }
      if (this.stateMachine.getState() === ConnectionState.CONNECTED && typeof this.probeService.syncControlStateConnected === 'function') {
        const syncGen: number = this.activeExtensionGeneration > 0 ? this.activeExtensionGeneration : vpnSnap.generation;
        this.probeService.syncControlStateConnected(syncGen, this.activeRequestId, extSnap.activeSplitMode);
      }
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.reconcileFromRuntime(
          this.stateMachine.getState(),
          this.activeExtensionGeneration,
          this.activeRequestId,
          extSnap,
          vpnSnap
        );
      }
      return;
    }

    const latestUiCtrl: UiVpnControlState = this.probeService.getBridge().loadUiControlState();
    const isRecordedControlledRebuildRelease: boolean =
      typeof this.isMatchingControlledRebuildStop === 'function' &&
      this.isMatchingControlledRebuildStop(latestUiCtrl, vpnSnap);
    const externalNoVpnTermination: boolean =
      !isRecordedControlledRebuildRelease &&
      vpnSnap.osVpnCheck === SystemVpnActiveCheck.NO_VPN &&
      vpnSnap.phase === Stage1ProbePhase.IDLE &&
      !vpnSnap.extensionAlive &&
      (extSnap.lifecycleState !== ExtensionLifecycleState.DESTROYED ||
        latestUiCtrl.desiredAction !== DesiredVpnAction.START);

    if (
      isRecordedControlledRebuildRelease &&
      vpnSnap.osVpnCheck === SystemVpnActiveCheck.NO_VPN &&
      vpnSnap.phase === Stage1ProbePhase.IDLE &&
      !vpnSnap.extensionAlive
    ) {
      this.telemetry.recordMarker(
        `controlled_rebuild_stop_preserved:gen=${latestUiCtrl.generation}:req=${latestUiCtrl.requestId}`
      );
      return;
    }

    // The extension went through onDestroy although this app did not stop it: system settings, withdrawn consent or
    // another VPN app. Whoever it was, starting the tunnel again would override them. A low-memory kill does not run
    // onDestroy, so this record is never evidence of one.
    const endedOutside: boolean = !externalNoVpnTermination &&
      !differentOwner &&
      !vpnSnap.extensionAlive &&
      this.reconnectPolicy.isUserDesiringConnected() &&
      latestUiCtrl.desiredAction === DesiredVpnAction.START &&
      (teardownRefused || (vpnSnap.phase === Stage1ProbePhase.IDLE &&
        (extSnap.lifecycleState === ExtensionLifecycleState.DESTROYED ||
          extSnap.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED)));
    const autoRecEnabled: boolean = typeof this.reconnectPolicy.isAutoReconnectEnabled === 'function'
      ? this.reconnectPolicy.isAutoReconnectEnabled()
      : this.autoReconnectEnabled !== false;

    // Silent OS VPN disappearance (system revocation, abnormal exit, or NO_VPN cleared stale session)
    if (externalNoVpnTermination || endedOutside || endedWithItsProcess) {
      this.recordVpnLoss(latestUiCtrl.desiredAction, now);
      // Re-enabling automatic recovery later cannot restore consent for this ended session.
      if (endedOutside && typeof this.probeService.settleControlStateEnded === 'function') {
        this.probeService.settleControlStateEnded(latestUiCtrl.generation, latestUiCtrl.requestId);
      }
      this.manuallyStoppedOrRevoked = true;
      if (typeof this.clearControlledRebuildStop === 'function') {
        this.clearControlledRebuildStop('os_vpn_revoked_or_ended');
      }
      if (this.rebuildGate !== undefined && this.rebuildGate !== null) {
        this.rebuildGate.cancelPendingRebuild('os_vpn_revoked_or_ended');
      }
      if (this.reattachVerifier !== undefined && this.reattachVerifier !== null) {
        this.reattachVerifier.cancel();
      }
      if (this.stopVerifier !== undefined && this.stopVerifier !== null) {
        this.stopVerifier.cancel();
      }
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      this.activeStage2Mode = false;
      this.activeRequestId = '';
      this.hasConsumedCoreMetrics = false;
      this.lastConsumedMetricsMs = 0;
      this.lastConsumedCoreSessionId = 0;
      this.lastCounterEpochChanged = false;
      this.prevTunRxBytes = 0;
      this.prevTunTxBytes = 0;
      this.outageStartedMs = 0;
      this.recoveryInProgress = false;
      this.externalVerifyBaseline = null;
      if (typeof this.clearRetainedSessionContext === 'function') {
        this.clearRetainedSessionContext('os_vpn_revoked_or_ended');
      } else {
        this.lastProfile = null;
        this.lastDnsPolicy = null;
        this.lastTunConfig = null;
        this.lastExtraOutbounds = [];
      }
      this.connectWatchdog.cancel();
      this.retryScheduler.cancel();
      this.reconnectPolicy.onUserManualStop();
      if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
        this.activeScopeTracker.clear();
      }
      if (this.rateTracker !== undefined && this.rateTracker !== null) {
        this.rateTracker.reset();
      }
      if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.resetActiveSessionUptime === 'function') {
        this.telemetry.resetActiveSessionUptime();
      }
      if (this.trafficHistoryStore !== undefined && this.trafficHistoryStore !== null) {
        this.trafficHistoryStore.endActiveSession(now, 'os_vpn_revoked_or_ended');
      }
      if (typeof this.probeService.getBridge().clearRuntimeSingBoxConfig === 'function') {
        this.probeService.getBridge().clearRuntimeSingBoxConfig();
      }
      if (endedOutside && !autoRecEnabled && extSnap.destroyResult === VpnDestroyResult.NONE &&
        vpnSnap.osVpnCheck === SystemVpnActiveCheck.UNAVAILABLE) {
        // No teardown confirmation and no system check. Keep the manual prompt without retaining a START.
        this.stateMachine.enterFailed(
          gen, 'SERVICE_RECLAIMED', '后台 VPN 已结束，自动重连已关闭，请手动重新连接。', now
        );
      } else {
        this.stateMachine.completeDisconnected(
          gen,
          vpnSnap.note.length > 0 ? vpnSnap.note : '系统确认当前无本应用 VPN 隧道，已收敛为未连接。',
          now
        );
      }
      if (this.notificationService !== undefined && this.notificationService !== null) {
        void this.notificationService.cancelCard();
      }
      return;
    }
  }

  private armBoundedReattachVerifierIfNeeded(): void {
    if (
      this.disposed ||
      !this.reattachVerificationPending ||
      !this.uiVisible ||
      !this.isScreenActive ||
      this.reattachVerifier === undefined ||
      this.reattachVerifier === null ||
      this.reattachVerifier.isPending()
    ) {
      return;
    }
    const ctrlGen: number = this.activeCtrlGeneration;
    const extGen: number = this.activeExtensionGeneration;
    const reqId: string = this.activeRequestId;
    this.reattachVerifier.beginVerification(ctrlGen, extGen, reqId, {
      performRecheck: (expectedCtrlGen: number, expectedExtGen: number, expectedReqId: string): Promise<ReattachCheckTickResult> =>
        this.performBoundedReattachRecheck(expectedCtrlGen, expectedExtGen, expectedReqId),
      getCurrentCtrlGeneration: (): number => this.activeCtrlGeneration,
      isUiVisible: (): boolean => this.uiVisible && this.isScreenActive && !this.disposed,
      onSettled: (): void => {
        if (!this.disposed && this.onStatePushHook !== null) {
          this.onStatePushHook();
        }
      },
      onTimeout: (timeoutRes: ReattachTimeoutResult): void => {
        this.handleReattachVerifyTimeout(timeoutRes);
      }
    });
  }

  private async performBoundedReattachRecheck(
    expectedCtrlGen: number,
    expectedExtGen: number,
    expectedReqId: string
  ): Promise<ReattachCheckTickResult> {
    if (
      this.disposed ||
      !this.reattachVerificationPending ||
      expectedCtrlGen !== this.activeCtrlGeneration ||
      (expectedReqId.length > 0 && this.activeRequestId.length > 0 && this.activeRequestId !== expectedReqId)
    ) {
      return {
        outcome: 'superseded',
        osVpnCheck: SystemVpnActiveCheck.UNAVAILABLE,
        hasExtensionResponse: false,
        note: ''
      };
    }

    this.lastSyncCmdMs = Date.now();
    this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true, undefined, undefined, this.uiVisible);
    const refreshed: VpnProbeSnapshot = await this.probeService.refreshSnapshotWithSystemCheck();

    if (
      this.disposed ||
      !this.reattachVerificationPending ||
      expectedCtrlGen !== this.activeCtrlGeneration ||
      expectedReqId !== this.activeRequestId ||
      (expectedExtGen > 0 && this.activeExtensionGeneration !== expectedExtGen)
    ) {
      return {
        outcome: 'superseded',
        osVpnCheck: refreshed.osVpnCheck ?? SystemVpnActiveCheck.UNAVAILABLE,
        hasExtensionResponse: false,
        note: ''
      };
    }

    const snap: ConnectionStateSnapshot = this.syncStateFromRuntime();
    const extAfter: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const hasExtResp: boolean = extAfter.extensionAlive && extAfter.generation === expectedExtGen &&
      extAfter.requestId === expectedReqId && extAfter.updatedAtMs > this.reattachBaselineExtUpdatedAtMs;

    if (!this.reattachVerificationPending) {
      if (snap.state === ConnectionState.CONNECTED) {
        return {
          outcome: 'verified_connected',
          osVpnCheck: refreshed.osVpnCheck ?? SystemVpnActiveCheck.UNAVAILABLE,
          hasExtensionResponse: true,
          note: snap.reason
        };
      }
      return {
        outcome: 'confirmed_disconnected',
        osVpnCheck: refreshed.osVpnCheck ?? SystemVpnActiveCheck.UNAVAILABLE,
        hasExtensionResponse: hasExtResp,
        note: snap.reason
      };
    }

    return {
      outcome: 'still_pending',
      osVpnCheck: refreshed.osVpnCheck ?? SystemVpnActiveCheck.UNAVAILABLE,
      hasExtensionResponse: hasExtResp,
      note: this.reattachVerificationNote
    };
  }

  private handleReattachVerifyTimeout(result: ReattachTimeoutResult): void {
    if (
      this.disposed ||
      !this.reattachVerificationPending ||
      result.ctrlGeneration !== this.activeCtrlGeneration
    ) {
      return;
    }
    const now: number = Date.now();
    // Before clearing the session on reattach timeout (~9.5s), check if the SAME extension generation
    // has a genuine unexpired L3 TUN rebuild marker in flight (up to 45s) and has NOT been stopped/revoked.
    const latestExt: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const latestUi: UiVpnControlState = this.probeService.getBridge().loadUiControlState();
    if (typeof this.probeService.retireTimedOutStartCheck === 'function') {
      this.probeService.retireTimedOutStartCheck(result.extGeneration, result.requestId, latestUi);
    }
    const rebuildMarker = latestExt.rebuildMarker;
    const validSameGenRebuildMarker: boolean =
      rebuildMarker !== undefined &&
      rebuildMarker !== null &&
      typeof rebuildMarker.operationId === 'number' &&
      rebuildMarker.operationId > 0 &&
      rebuildMarker.generation === latestExt.generation &&
      typeof rebuildMarker.startedAtMs === 'number' &&
      typeof rebuildMarker.deadlineAtMs === 'number' &&
      rebuildMarker.startedAtMs > 0 &&
      rebuildMarker.startedAtMs <= now &&
      rebuildMarker.deadlineAtMs > now &&
      (now - rebuildMarker.startedAtMs) < 45000;
    const sameGenRebuildActive: boolean =
      !this.manuallyStoppedOrRevoked &&
      latestUi.desiredAction !== DesiredVpnAction.STOP &&
      (this.activeExtensionGeneration <= 0 || latestExt.generation === this.activeExtensionGeneration) &&
      (this.activeRequestId.length === 0 || latestExt.requestId.length === 0 || latestExt.requestId === this.activeRequestId) &&
      validSameGenRebuildMarker;
    if (sameGenRebuildActive) {
      this.reattachVerificationPending = false;
      this.reattachVerificationTimedOut = false;
      this.reattachTimeoutReasonCode = '';
      this.reattachBaselineExtUpdatedAtMs = 0;
      this.reattachVerificationNote = '';
      if (this.stateMachine.getState() !== ConnectionState.RETRYING) {
        this.stateMachine.enterRetrying(this.activeCtrlGeneration, '正在重建 VPN 隧道', '', '', now);
      }
      if (this.onStatePushHook !== null) {
        this.onStatePushHook();
      }
      return;
    }
    const gen: number = this.activeCtrlGeneration;
    this.reattachVerificationPending = false;
    this.reattachVerificationTimedOut = true;
    this.activeStage2Mode = false;
    if (typeof this.clearRetainedSessionContext === 'function') {
      this.clearRetainedSessionContext('reattach_verify_timeout');
    } else {
      this.lastProfile = null;
      this.lastDnsPolicy = null;
      this.lastTunConfig = null;
      this.lastExtraOutbounds = [];
    }
    this.connectWatchdog.cancel();
    this.retryScheduler.cancel();
    this.reconnectPolicy.onUserManualStop();
    if (this.activeScopeTracker !== undefined && this.activeScopeTracker !== null) {
      this.activeScopeTracker.clear();
    }
    if (this.rateTracker !== undefined && this.rateTracker !== null) {
      this.rateTracker.reset();
    }
    if (this.telemetry !== undefined && this.telemetry !== null && typeof this.telemetry.resetActiveSessionUptime === 'function') {
      this.telemetry.resetActiveSessionUptime();
    }

    const otherVpnSuspected: boolean =
      result.lastOsVpnCheck === SystemVpnActiveCheck.VPN_STILL_ACTIVE && !result.hasExtensionResponse;
    const errCode: string = otherVpnSuspected
      ? 'ERR_REATTACH_OTHER_VPN_OR_NO_REPLY'
      : 'ERR_REATTACH_OS_UNAVAILABLE';
    const errMsg: string = otherVpnSuspected
      ? '系统存在 VPN，但多次核对未收到 LinkFlow 回应（可能为其他 VPN）。暂未标记为已连接，可点击重新核对或安全断开重置。'
      : '多次核对仍无法确认系统 VPN 状态，暂未标记为已连接。可点击重新核对或安全断开重置。';
    if (otherVpnSuspected) {
      this.vpnLoss?.noteOtherVpn(now);
    }
    this.reattachTimeoutReasonCode = errCode;
    this.reattachVerificationNote = errMsg;
    this.stateMachine.enterActionRequired(gen, errCode, errMsg, now);
    if (this.notificationService !== undefined && this.notificationService !== null) {
      void this.notificationService.cancelCard();
    }
    if (this.onStatePushHook !== null) {
      this.onStatePushHook();
    }
  }

  private evaluateAndNotifyPowerPolicy(systemPowerMode: number): PowerTuningRecommendation {
    this.lastSystemPowerMode = systemPowerMode;
    const now: number = Date.now();
    const rates: TrafficRateSample = this.rateTracker.getLatest();
    // Distinguish idle long-lived sockets from active byte transfer AND ignore stale pre-sleep rate samples.
    const rateSampleFresh: boolean = rates.sampledAtMs > 0 && now >= rates.sampledAtMs && (now - rates.sampledAtMs) <= 15000;
    const hasActiveTraffic: boolean = rateSampleFresh && (rates.rxRateBps > 0 || rates.txRateBps > 0);
    const decision: PowerPolicyDecision = PowerPolicyEngine.evaluate({
      isUiVisible: this.uiVisible,
      isScreenActive: this.isScreenActive,
      systemPowerMode: systemPowerMode,
      userLowPowerMode: this.lowPowerModeEnabled,
      thermalLevel: this.lastThermalLevel,
      hasActiveTraffic: hasActiveTraffic,
      isPhysicalNetworkAvailable: this.reconnectPolicy.isNetworkAvailable(),
      userBaseMemLimitMb: this.userBaseMemLimitMb,
      allowFreeOsMemoryOnDrop: this.allowFreeOsMemoryOnDrop
    });

    this.lastPowerDecision = decision;
    this.probeService.getBridge().setLogFlushIntervalMs(decision.logFlushIntervalMs);
    const targetGen: number = this.getTargetExtensionGeneration();
    const hintKey: string = `gen=${targetGen}|${decision.coreCommandMode}|ui=${this.uiVisible}|free=${this.allowFreeOsMemoryOnDrop}|userLp=${this.lowPowerModeEnabled}|base=${this.userBaseMemLimitMb}`;
    const changed: boolean = hintKey !== this.lastPowerCommandSent ||
      this.lastPowerCommandSessionGen !== targetGen ||
      this.lastRuntimePrefWriteFailed;
    this.lastPowerMode = decision.corePowerMode;
    this.lastMemLimitMb = decision.effectiveMemLimitMb;

    if (changed && this.activeStage2Mode) {
      const prefsOk: boolean = this.persistRuntimePreferencePatch({
        generation: targetGen,
        userLowPowerMode: this.lowPowerModeEnabled,
        userBaseMemLimitMb: this.userBaseMemLimitMb,
        allowFreeOsMemoryOnDrop: this.allowFreeOsMemoryOnDrop,
        uiVisible: this.uiVisible
      });
      const cmdOk: boolean = this.sendRuntimeCommand(
        'UPDATE_POWER_MODE',
        decision.coreCommandMode,
        '',
        0,
        true,
        undefined,
        undefined,
        this.uiVisible,
        this.allowFreeOsMemoryOnDrop,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        this.lowPowerModeEnabled,
        this.userBaseMemLimitMb
      );
      if (prefsOk && cmdOk) {
        this.lastPowerCommandSent = hintKey;
        this.lastPowerCommandSessionGen = targetGen;
      }
      this.telemetry.recordMarker(
        `power_hint:${decision.scenario}:gen=${targetGen}:cmd=${decision.coreCommandMode}:base=${decision.userBaseMemLimitMb}MiB:eff=${decision.effectiveMemLimitMb}MiB:prefsOk=${prefsOk}:cmdOk=${cmdOk}`
      );
    }
    return {
      powerMode: decision.corePowerMode,
      memLimitMb: decision.effectiveMemLimitMb,
      uiPollingEnabled: decision.uiRefreshIntervalMs > 0
    };
  }

  private absorbSystemMarkers(): void {
    const events: Array<ProbeEvent> = this.probeService.readEvents();
    for (let i = 0; i < events.length; i++) {
      const ev: ProbeEvent = events[i];
      if (ev.source === 'system' && !this.seenSysEventIds.has(ev.id)) {
        this.seenSysEventIds.add(ev.id);
        const occurredAtMs: number = ev.occurredAtMs ?? 0;
        const receivedAtMs: number = ev.receivedAtMs ?? ev.timestampMs;
        const ended: ProcessEndNotice | null = SystemDiagnosticsParser.readEndNotice(ev.message, occurredAtMs, receivedAtMs);
        if (ended !== null && occurredAtMs > 0) {
          // The system may deliver the same end again, under a new event id.
          const key: string = `end:${ended.kind}:${occurredAtMs}:${ended.role}:${ended.reason}`;
          if (this.seenSysEventIds.has(key)) {
            continue;
          }
          this.seenSysEventIds.add(key);
        }
        if (ended !== null) {
          const before: VpnLossRecord | null = this.vpnLoss?.current() ?? null;
          if (this.vpnLoss?.takeNotice(ended) === true) {
            this.publishVpnLoss(before, Date.now());
          }
        }
        if (ev.message.indexOf('APP_KILLED') >= 0) {
          const delayMs: number = occurredAtMs > 0 && receivedAtMs >= occurredAtMs
            ? receivedAtMs - occurredAtMs
            : -1;
          this.telemetry.recordAppKilled({
            occurredAtMs: occurredAtMs,
            receivedAtMs: receivedAtMs,
            deliveryDelayMs: delayMs,
            isDelayedDelivery: delayMs > 5000,
            reason: ev.message,
            foreground: ended !== null ? ended.foreground : null
          });
          // A kill may concern the UI, the extension or an earlier session. It can explain a loss that was already
          // established. It is never a reason to end a session, and only a loss that it explains can bring a VPN back
          // (SystemEndReconnectPolicy).
          if (occurredAtMs > 0 && this.sessionStartedAtMs > 0 && occurredAtMs < this.sessionStartedAtMs) {
            this.telemetry.recordMarker(`historical_app_killed:occurred=${occurredAtMs}:received=${receivedAtMs}`);
          }
        } else if (ev.message.indexOf('BATTERY_USAGE') >= 0) {
          this.telemetry.recordBatteryUsage(ev.message);
        } else if (ev.message.indexOf('LastExit:') >= 0) {
          this.telemetry.setLastExitSummary(ev.message);
        }
        this.telemetry.recordMarker(`[${ev.source}] ${ev.message}`);
      }
    }
  }
}
