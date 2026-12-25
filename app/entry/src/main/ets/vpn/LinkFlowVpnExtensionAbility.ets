import { vpnExtension, VpnExtensionAbility, connection } from '@kit.NetworkKit';
import { AbilityConstant, Configuration, EnvironmentCallback, Want } from '@kit.AbilityKit';
import { BusinessError, commonEventManager, power, thermal } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import type { WatchEvent } from '@kit.CoreFileKit';
import { rpc } from '@kit.IPCKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ConnectionState,
  DesiredVpnAction,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase,
  TUNNEL_REBUILD_MARKER_TTL_MS,
  VpnDestroyResult
} from '../common/ProbeModels';
import type {
  TunnelRebuildMarker,
  CriticalCommandQueueDocument,
  ExtensionCoreMetrics,
  ExtensionRecoverySummary,
  ExtensionRuntimeSnapshot,
  KeepTrafficReport,
  MemoryWarningOutcome,
  MemoryReliefSnapshot,
  MemoryWarningRecord,
  ProbeEvent,
  RuntimeCommandReceipt,
  RuntimePreferenceSnapshot,
  UiRuntimeCommand,
  UiVpnControlState,
  VpnProbeRequest
} from '../common/ProbeModels';
import { PrivacyConsent } from '../common/PrivacyConsent';
import { ProbeBridge } from '../common/ProbeBridge';
import { RuntimeCommandQueue } from '../common/RuntimeCommandQueue';
import type { CommandEvaluationOutcome, InitialPreferencesResolution } from '../common/RuntimeCommandQueue';
import { SplitScopeFingerprint } from '../common/SplitScopeFingerprint';
import type { CanonicalSplitScope, RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { API26_MAX_SPLIT_APPS, VpnConfigRules } from '../common/VpnConfigRules';
import type { TunParityResult, ValidatedVpnDescriptor } from '../common/VpnConfigRules';
import {
  VPN_EVENT_CODE_CONNECTING,
  VPN_EVENT_CODE_CORE_READY,
  VPN_EVENT_CODE_DISCONNECTED,
  VPN_EVENT_CODE_ERROR,
  VPN_EVENT_CODE_POWER_APPLIED,
  VPN_EVENT_CODE_RECOVERY,
  VPN_EVENT_CODE_RUNNING,
  VPN_LINK_PARAM,
  VPN_STATE_COMMON_EVENT,
  VpnEventProtocol
} from '../common/VpnEventProtocol';
import { NativeCoreAdapter } from '../core/NativeCoreAdapter';
import type { NativeCoreActionResult } from '../core/NativeCoreAdapter';
import { GradedRecoveryExecutor } from '../core/GradedRecoveryExecutor';
import type { GradedRecoveryStats } from '../core/GradedRecoveryExecutor';
import { NetworkEventCoalescer, NetworkLossHistory } from '../core/NetworkEventCoalescer';
import type { CoalescedNetworkDecision } from '../core/NetworkEventCoalescer';
import { PowerPolicyEngine } from '../core/PowerPolicyEngine';
import type { PowerPolicyDecision, PowerScenario, TrafficActivityAssessment } from '../core/PowerPolicyEngine';
// This process must stay small in the background: no search catalog, profile builder or rule compiler here.
import { CatalogBundleNames } from '../core/CatalogBundleNames';
import type { CoreRuntimeMetricsSnapshot } from '../core/TelemetryMetrics';
import { KeepTraffic } from '../services/KeepTraffic';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowVpnExt';
const MAX_HANDLED_ONESHOT_KEYS: number = 64;
const MAX_SETTLED_DESTROY_CLAIMS: number = 8;
// A network observer whose registration failed is tried again at most this many times per session, and only from
// a wake this session already handles (screen on, UI foreground): never from a timer or a poll.
const NETWORK_OBSERVER_MAX_REARMS: number = 3;
// The only exit classes written to the event log. Any other text is replaced by the word unknown.
const CORE_EXIT_CAUSES: Array<string> = ['eof', 'descriptor', 'device', 'backend', 'other'];
// The system itself took the tunnel away: the user turned the VPN off in system settings, another VPN took over
// or a policy removed it. The extension cannot tell which, so it never brings the VPN back by itself.
const TUN_REMOVED_CAUSES: Array<string> = ['eof', 'descriptor'];
// Function names and a fixed class only; the core never passes on a crash message.
const PREVIOUS_CRASH_FORMAT: RegExp = /^[a-z_]{1,40}( at [A-Za-z0-9_.()*\[\]<, -]{1,240})?$/;

interface SafePropsDigest {
  interfaceName: string;
  dnsSignature: string;
  routeSignature: string;
}

interface SharedDestroyOutcome {
  ok: boolean;
  errorCode: number;
  errorMessage: string;
}

interface DestroyClaimEntry {
  promise: Promise<SharedDestroyOutcome>;
  settled: boolean;
  outcome: SharedDestroyOutcome | null;
}

export default class LinkFlowVpnExtensionAbility extends VpnExtensionAbility {
  // The native core and its exit listener belong to the process, not to one ability instance.
  private static liveInstance: LinkFlowVpnExtensionAbility | null = null;
  private vpnConnection: vpnExtension.VpnConnection | null = null;
  private netConn: connection.NetConnection | null = null;
  private networkObserverSeq: number = 0;
  // Set only when a registration failed (an intentional unregister clears it); counted per session generation.
  private networkObserverFailed: boolean = false;
  private networkObserverRearms: number = 0;
  private networkObserverRearmGeneration: number = 0;
  private cmdWatcher: fileIo.Watcher | null = null;
  private commandWatcherSeq: number = 0;
  private powerEventSubscriber: commonEventManager.CommonEventSubscriber | null = null;
  private powerSubSeq: number = 0;
  private pressureListenerId: number = -1;
  private memoryWarnings: MemoryWarningRecord | null = null;
  private thermalCallbackRegistered: boolean = false;
  private thermalCallback: ((level: thermal.ThermalLevel) => void) | null = null;
  private bridge: ProbeBridge | null = null;
  private currentTunFd: number = -1;
  private currentTunMtu: number = 1400;
  private appliedAcceptIpv6: boolean = false;
  private ipv6CoverageState: 'disabled_ipv4_only' | 'enabled_attached' | 'unsupported_by_device' | 'unknown' = 'unknown';
  private metricsSampleSeq: number = 0;
  private appliedSplitCount: number = 0;
  private appliedTrustedApplications: Array<string> = [];
  private appliedScopeFingerprint: string = '';
  private appliedRoutingPolicy: 'designated_only' | 'overseas_proxy' | 'global_proxy' = 'overseas_proxy';
  private appliedScopeSummary: string = '';
  private currentDryRun: boolean = false;
  private activeRequestId: string = '';
  private activeGeneration: number = 0;
  private activeSplitMode: SplitTunnelMode = SplitTunnelMode.ALL_APPS;
  private protectStatus: string = 'not_tested';
  private destroying: boolean = false;
  private rebuildingTunnel: boolean = false;
  private activeRebuildOpId: number = 0;
  private pausedOfflineRebuildId: number = 0;
  private coreRunning: boolean = false;
  private coreEnabledForSession: boolean = false;
  private extEventSeq: number = 0;
  private lastHandledCmdSeq: number = 0;
  private lastCriticalCmdSeq: number = 0;
  private lastMetricsVisibilitySeq: number = 0;
  private lastHandledCmdAction: string = '';
  private lastHandledUiInstanceId: string = '';
  private lastHandledCmdUpdatedAtMs: number = 0;
  private appliedPrefsRevision: number = 0;
  // The nodes the core may use, as it was last told; undefined while nothing was said since the connection began.
  private allowedNodes: string | undefined = undefined;
  private appliedPrefsUpdatedAtMs: number = 0;
  private readonly handledOneShotCmdKeys: Array<string> = [];
  private recentCommandReceipts: Array<RuntimeCommandReceipt> = [];
  private lastCoreMetrics: ExtensionCoreMetrics | null = null;
  private expectedCoreSessionId: number = 0;
  private previousCrashReported: boolean = false;
  private heldByClient: boolean = false;
  private clientChangedAtMs: number = 0;
  // 「后台保活」, and what makes its traffic. null: the user has not wanted it since this process began.
  private keepTrafficWanted: boolean = false;
  private keepTraffic: KeepTraffic | null = null;
  private activeWant: Want | null = null;
  private activeRequest: VpnProbeRequest | null = null;
  private activeSingBoxConfigJson: string = '';
  private activeMemLimitMb: number = 40;
  private uiVisibleHint: boolean = true;
  // The screen is on, nobody looks at LinkFlow, and the core sleeps on until the first traffic.
  private coreHeldAsleep: boolean = false;
  private allowFreeOsMemoryOnDrop: boolean = true;
  private autoReconnectEnabled: boolean = true;
  private allowBackgroundRun: boolean = true;
  private isPhysicalNetAvailable: boolean = true;
  private sharedResolvers: string = ''; // what the running core was told and for which network; empty: nothing
  private lastScreenActive: boolean = true;
  private screenEventAtMs: number = -1;
  private lastSystemPowerMode: number = 600;
  private thermalEventAtMs: number = -1;
  private lastPowerEventSampleAtMs: number = -1;
  private lastPowerSampleWasScreenEdge: boolean = false;
  private suspendedTransferAtMs: number = 0;
  private lastPowerScenario: PowerScenario = 'FOREGROUND_VISIBLE';
  private lastEffectivePowerCommand: string = 'normal';
  private lastAppliedPowerBaseMb: number = 0;
  private lastThermalLevel: number = 0;
  private prevObservedCoreSessionId: number = 0;
  private prevObservedRxBytes: number = 0;
  private prevObservedTxBytes: number = 0;
  private prevObservedAtMs: number = -1;
  private lastTrafficActiveAtMs: number = 0;
  private screenOffIdleTimerId: number = -1;
  private screenOffTimerSeq: number = 0;
  private cooldownStartRxBytes: number = 0;
  private cooldownStartTxBytes: number = 0;
  private screenOffCooldownStep: number = 0;
  private screenOffCooldownScheduledAtMs: number = 0;
  private screenOffCooldownPlannedDelayMs: number = 0;
  private lastScreenOffTimerDeferralMs: number = 0;
  private userLowPowerHint: boolean = false;
  private recoveryBaselineCaptured: boolean = false;
  private recoveryBaselineSessionId: number = 0;
  private recoveryBaselineNetworkEpoch: number = 0;
  private recoveryBaselineCapturedAtMs: number = 0;
  private recoveryBaselineRxBytes: number = 0;
  private recoveryBaselineTxBytes: number = 0;
  private recoveryBaselineRxPackets: number = 0;
  private recoveryBaselineTxPackets: number = 0;
  private recoveryBaselineProtectSuccess: number = 0;
  private recoveryBaselineProtectFailure: number = 0;
  private readonly netCoalescer: NetworkEventCoalescer = new NetworkEventCoalescer();
  private recoveryExecutor: GradedRecoveryExecutor | null = null;
  private activeRebuildMarker: TunnelRebuildMarker | null = null;
  /**
   * Bounded shared single-destroy map ensuring every VpnConnection handle calls destroy() AT MOST ONCE,
   * all concurrent cleanup/onDestroy waiters receive the exact same outcome (never stuck in TEARDOWN_STARTED),
   * and settled entries are evicted beyond MAX_SETTLED_DESTROY_CLAIMS so memory stays O(1) bounded.
   */
  private destroyClaims: Map<vpnExtension.VpnConnection, DestroyClaimEntry> =
    new Map<vpnExtension.VpnConnection, DestroyClaimEntry>();
  private pendingTerminalCleanup: vpnExtension.VpnConnection | null = null;
  /** Once consumed, RAM rebuilds and delayed teardown must leave all later handoffs alone. */
  private consumedConfigToken: string = '';
  /** What the process before this one wrote last. The system may start it again after it has ended it, for the same session. */
  private recordBefore: ExtensionRuntimeSnapshot | null = null;

  onCreate(want: Want): void {
    // The VPN had ended when the page connected to it. The user has not started another one.
    if (want.parameters !== undefined && want.parameters !== null && want.parameters[VPN_LINK_PARAM] === true) {
      return;
    }
    this.beginSession(want);
  }

  // Every start arrives here, after onCreate or without it. An ability that only a connection had created begins now.
  onRequest(want: Want, _startId: number): void {
    if (this.activeRequest === null) {
      this.beginSession(want);
    }
  }

  // As long as another process of LinkFlow is connected, the system ranks this one behind it and not among those nobody
  // needs (VpnProcessLink). The object answers no requests.
  onConnect(_want: Want): rpc.RemoteObject {
    this.noteClient(true);
    return new rpc.RemoteObject('linkflow.vpn');
  }

  // The VPN belongs to the user's start, not to the connection: it goes on when the page's process ends.
  onDisconnect(_want: Want): void {
    this.noteClient(false);
  }

  // When memory runs short the page's process may go first and this one soon after it, with nothing written in between.
  private noteClient(held: boolean): void {
    this.heldByClient = held;
    this.clientChangedAtMs = Date.now();
    const snapshot: ExtensionRuntimeSnapshot | null = this.ownLiveSnapshot(this.activeGeneration, this.expectedCoreSessionId);
    if (snapshot !== null && snapshot.coreMetrics !== undefined) {
      snapshot.coreMetrics.heldByClient = held;
      snapshot.coreMetrics.clientChangedAtMs = this.clientChangedAtMs;
      this.saveExtensionSnapshot(snapshot, true);
    }
  }

  /** Without a core there is no VPN to keep, so it also follows wherever the core begins or ends. */
  private wantKeepTraffic(wanted: boolean): void {
    this.keepTrafficWanted = wanted;
    if (this.keepTraffic === null) {
      this.keepTraffic = new KeepTraffic(
        (): boolean => this.keepTrafficWanted && this.allowBackgroundRun && this.coreRunning && !this.destroying,
        (made: KeepTrafficReport): void => this.noteKeepTraffic(made),
        (): boolean => {
          // Recheck just before a scheduled connection, even if the file watcher missed a change.
          if (!PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant) || this.bridge === null) {
            return false;
          }
          const prefs: RuntimePreferenceSnapshot | null = this.bridge.loadRuntimePreferences();
          return prefs !== null && prefs.keepTraffic === true && prefs.allowBackgroundRun;
        }
      );
    }
    this.keepTraffic.follow();
  }

  // Written down at once: this process can be ended at any time, and nothing else is written while the phone is locked.
  private noteKeepTraffic(made: KeepTrafficReport): void {
    if (this.destroying) {
      return;
    }
    this.recordEvent('vpn', made.lastCode === 0 ? 'info' : 'warn', made.lastCode,
      `[ext] keep_traffic runs=${made.runs} failures=${made.failures} bytes=${made.bytes}`);
    const snapshot: ExtensionRuntimeSnapshot | null = this.ownLiveSnapshot(this.activeGeneration, this.expectedCoreSessionId);
    if (snapshot !== null && snapshot.coreMetrics !== undefined) {
      snapshot.coreMetrics.keepTraffic = made;
      this.saveExtensionSnapshot(snapshot, true);
    }
  }

  private beginSession(want: Want): void {
    if (!PrivacyConsent.isAccepted(this.context)) {
      return;
    }
    // Check the callback before taking ownership of a staged file or changing any live session.
    const bridge: ProbeBridge = new ProbeBridge(this.context.filesDir, 'ext');
    bridge.ensureDir();
    const request: VpnProbeRequest | null = bridge.loadRequest();
    const uiState: UiVpnControlState = bridge.loadUiControlState();
    if (request === null || !PrivacyConsent.isCurrent(this.context, request.privacyGrant) ||
        !this.matchesStartWant(want, request) ||
        uiState.desiredAction !== DesiredVpnAction.START ||
        uiState.generation !== request.generation || uiState.requestId !== request.requestId) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Ignored VPN creation without a matching current START request.');
      return;
    }

    this.takeOverProcess();

    this.bridge = bridge;
    const myGen: number = request.generation;
    this.pendingTerminalCleanup = null;
    this.destroying = false;
    this.rebuildingTunnel = false;
    this.activeRebuildOpId = 0;
    this.pausedOfflineRebuildId = 0;
    this.activeRebuildMarker = null;
    this.coreRunning = false;
    this.lastHandledCmdSeq = 0;
    this.lastCriticalCmdSeq = 0;
    this.lastMetricsVisibilitySeq = 0;
    this.lastHandledCmdAction = '';
    this.lastHandledUiInstanceId = '';
    this.lastHandledCmdUpdatedAtMs = 0;
    this.appliedPrefsRevision = 0;
    this.handledOneShotCmdKeys.length = 0;
    this.recentCommandReceipts = [];
    this.consumedConfigToken = '';
    this.activeRequest = null;
    this.lastCoreMetrics = null;
    this.memoryWarnings = null;
    this.expectedCoreSessionId = 0;
    this.activeSingBoxConfigJson = '';
    this.prevObservedCoreSessionId = 0;
    this.prevObservedRxBytes = 0;
    this.prevObservedTxBytes = 0;
    this.prevObservedAtMs = -1;
    this.lastTrafficActiveAtMs = 0;
    this.lastAppliedPowerBaseMb = 0;
    this.lastScreenActive = true;
    this.screenEventAtMs = -1;
    this.thermalEventAtMs = -1;
    this.lastPowerEventSampleAtMs = -1;
    this.suspendedTransferAtMs = 0;
    this.isPhysicalNetAvailable = true;
    this.screenOffCooldownStep = 0;
    this.screenOffCooldownScheduledAtMs = 0;
    this.screenOffCooldownPlannedDelayMs = 0;
    this.lastScreenOffTimerDeferralMs = 0;
    this.userLowPowerHint = false;
    this.allowBackgroundRun = true;
    this.recoveryBaselineCaptured = false;
    this.recoveryBaselineNetworkEpoch = 0;
    this.recoveryBaselineCapturedAtMs = 0;
    this.cancelScreenOffIdleCooldown();
    this.netCoalescer.reset();
    this.activeWant = want;
    this.activeRequest = request;
    this.activeGeneration = myGen;
    this.activeRequestId = request.requestId;
    this.hydrateHandledCommandsForSameGeneration(myGen);
    this.activeSplitMode = request.splitMode;
    this.coreEnabledForSession = request.enableSingBoxCore === true;
    this.currentDryRun = request.isDryRunOnly === true;
    this.currentTunMtu = request.mtu;
    this.resolveInitialUserPreferences(request, myGen);
    this.appliedSplitCount = 0;
    this.appliedTrustedApplications = [];
    this.appliedScopeFingerprint = '';
    this.appliedRoutingPolicy = request.routingPolicy ?? 'overseas_proxy';
    this.appliedScopeSummary = '';
    this.protectStatus = 'pending';

    this.ensureRecoveryExecutor();
    if (this.recoveryExecutor !== null) {
      const startEpoch: number = this.netCoalescer.getStats().networkEpoch;
      this.recoveryExecutor.startSession(
        myGen,
        true,
        0,
        startEpoch > 0 ? startEpoch : 1,
        this.autoReconnectEnabled
      );
    }

    const createdSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.CREATED,
      Stage1ProbePhase.REQUESTING_AUTH,
      ConnectionState.CONNECTING,
      true
    );
    createdSnap.note = this.coreEnabledForSession
      ? 'VpnExtensionAbility.onCreate started (Stage 2 sing-box mode).'
      : 'VpnExtensionAbility.onCreate started (Stage 1 TUN probe mode).';
    this.recordBefore = bridge.loadExtensionSnapshot();
    this.saveExtensionSnapshot(createdSnap);
    this.publishStateEvent(VPN_EVENT_CODE_CONNECTING, createdSnap.note);

    this.recordEvent(
      'vpn',
      'info',
      0,
      `VpnExtensionAbility.onCreate invoked (bundle=${want.bundleName ?? 'self'}, gen=${myGen}, core=${this.coreEnabledForSession})`
    );
    this.registerNetworkObserver();
    this.registerCommandWatcher();
    if (this.stopOnRevocation()) {
      return;
    }
    this.registerPowerAndThermalObservers();
    this.watchCoreExit(myGen);
    void this.initializeProbeTunnel(want, request, myGen);
  }

  // A locked, idle session samples nothing. A packet loop that ended by itself would stay unseen until the
  // next unlock, with every app still routed into a tunnel nobody reads. The core announces that once.
  private watchCoreExit(gen: number): void {
    if (typeof NativeCoreAdapter.setCoreExitListener !== 'function') {
      return;
    }
    const watching: boolean = NativeCoreAdapter.setCoreExitListener((sessionId: number): void => {
      this.onCoreExitAnnounced(gen, sessionId);
    });
    if (!watching) {
      this.recordEvent('vpn', 'warn', 0, '[ext] core exit event unavailable; exits are seen on the next sample only');
    }
  }

  private onCoreExitAnnounced(gen: number, sessionId: number): void {
    if (this.destroying || gen !== this.activeGeneration || !this.coreRunning ||
        sessionId !== this.expectedCoreSessionId ||
        !PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant)) {
      return;
    }
    // The announcement is only a reason to look. The sample every other check uses decides.
    const raw: CoreRuntimeMetricsSnapshot | null = NativeCoreAdapter.getCoreMetrics();
    const reported: string = raw !== null && raw.lastExitCause !== undefined ? raw.lastExitCause : '';
    const cause: string = CORE_EXIT_CAUSES.indexOf(reported) >= 0 ? reported : 'unknown';
    this.recordEvent('vpn', 'warn', 0,
      `[ext] core_exit_announced cause=${cause} screen=${this.lastScreenActive} scenario=${this.lastPowerScenario}`);
    // The user's stop may already be on disk while onDestroy is still on its way: nothing to recover then.
    if (this.recoveryIntentMatches(gen)) {
      if (raw === null) {
        // Told that the core ended and unable to read it: a connection must not be claimed on old data.
        this.rejectUnconfirmedCoreStart(gen);
      } else {
        this.captureAndPersistCoreMetrics('core_exit_announced', raw);
      }
      this.releaseEndedSession(gen);
    }
    if (this.bridge !== null) {
      this.bridge.flushPendingEvents();
    }
  }

  onDestroy(): void {
    // A rejected onCreate owns no connection, native core, handoff file or runtime snapshot.
    // Guard repeated onDestroy calls idempotently so core isn't stopped twice and snapshots aren't overwritten.
    if (this.activeRequest === null || this.destroying) {
      return;
    }
    const now: number = Date.now();
    this.destroying = true;
    if (LinkFlowVpnExtensionAbility.liveInstance === this) {
      LinkFlowVpnExtensionAbility.liveInstance = null;
    }
    // The final snapshot is written after native shutdown. Record that
    // destruction began even if execution never gets that far.
    try {
      if (this.bridge !== null && PrivacyConsent.isCurrent(this.context, this.activeRequest.privacyGrant)) {
        this.recordEvent('vpn', 'info', 0, 'vpn_teardown_entered gen=' + this.activeGeneration);
        this.bridge.flushPendingEvents();
      }
    } catch (_err) {
      // Recording a diagnostic must never prevent resource release.
    }
    this.pendingTerminalCleanup = null;
    this.cancelScreenOffIdleCooldown();
    this.keepTraffic?.follow();
    if (this.recoveryExecutor !== null) {
      this.recoveryExecutor.onUserManualStop();
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'LinkFlowVpnExtensionAbility onDestroy (gen=%{public}d, fd=%{public}d, core=%{public}s)',
      this.activeGeneration, this.currentTunFd, String(this.coreRunning));

    this.unregisterPowerAndThermalObservers();
    this.unregisterCommandWatcher();
    this.unregisterNetworkObserver();

    if (typeof NativeCoreAdapter.setCoreExitListener === 'function') {
      NativeCoreAdapter.setCoreExitListener(null);
    }

    // Stop sing-box engine BEFORE closing or destroying TUN fd so goroutines unwind cleanly.
    if (this.coreRunning || this.coreEnabledForSession) {
      const coreStop: NativeCoreActionResult = NativeCoreAdapter.stopCore();
      this.coreRunning = false;
      this.recordEvent(
        'vpn',
        coreStop.ok ? 'info' : 'warn',
        0,
        `NativeCoreAdapter.stopCore onDestroy ok=${coreStop.ok} detail=${coreStop.detail} err=${coreStop.errorCode}`
      );
    }

    const prevFd: number = this.currentTunFd;
    const conn: vpnExtension.VpnConnection | null = this.vpnConnection;
    const myGen: number = this.activeGeneration;
    const reqId: string = this.activeRequestId;
    this.currentTunFd = -1;
    this.vpnConnection = null;
    this.lastCoreMetrics = null;
    this.activeSingBoxConfigJson = '';
    this.appliedSplitCount = 0;
    this.appliedAcceptIpv6 = false;
    this.ipv6CoverageState = 'unknown';
    this.appliedTrustedApplications = [];
    this.appliedScopeFingerprint = '';
    this.appliedScopeSummary = '';
    // A late destroy cannot touch the next session. On a failed setup, erase
    // only the file assigned to this request, never the current global path.
    if (this.consumedConfigToken.length === 0 && this.bridge !== null &&
        this.activeRequest !== null && this.activeRequest.generation === myGen &&
        this.activeRequest.singBoxConfigPath !== undefined && this.activeRequest.singBoxConfigPath.length > 0) {
      this.bridge.clearRuntimeSingBoxConfig(this.activeRequest.singBoxConfigPath);
    }
    this.consumedConfigToken = '';

    // Synchronously persist teardown marker BEFORE any await or process termination.
    const teardownSnap: ExtensionRuntimeSnapshot = {
      generation: myGen,
      requestId: reqId,
      lifecycleState: ExtensionLifecycleState.TEARDOWN_STARTED,
      phase: Stage1ProbePhase.STOPPING,
      connectionStateMirror: ConnectionState.DISCONNECTING,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      previousTunFd: prevFd,
      tunMtu: this.currentTunMtu,
      appliedAcceptIpv6: false,
      ipv6CoverageState: 'unknown',
      metricsSampleSeq: this.metricsSampleSeq,
      protectProcessNetStatus: this.protectStatus,
      activeSplitMode: this.activeSplitMode,
      appliedSplitCount: 0,
      appliedTrustedApplications: [],
      appliedScopeFingerprint: '',
      appliedScopeSummary: '',
      extensionAlive: false,
      destroyResult: conn !== null ? VpnDestroyResult.PENDING : VpnDestroyResult.SUCCEEDED,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: now,
      note: `onDestroy entered synchronously (previousTunFd=${prevFd}).`
    };
    this.saveExtensionSnapshot(teardownSnap);
    this.publishStateEvent(VPN_EVENT_CODE_DISCONNECTED, teardownSnap.note);
    this.recordEvent('vpn', 'info', 0, `VpnExtensionAbility.onDestroy entered (previousTunFd=${prevFd})`);

    if (conn !== null) {
      void this.finalizeDestroy(conn, prevFd, myGen, reqId);
    } else {
      const doneSnap: ExtensionRuntimeSnapshot = this.buildDestroyedSnapshot(
        myGen,
        reqId,
        prevFd,
        'VpnExtensionAbility destroyed (no active VpnConnection).'
      );
      this.saveExtensionSnapshot(doneSnap);
      this.recordEvent('vpn', 'info', 0, 'VpnExtensionAbility.onDestroy completed (no handle)');
    }
    if (this.bridge !== null) {
      this.bridge.flushPendingEvents();
    }
  }

  // If the system starts a successor before it delivers the old instance's destroy callback, finish the old
  // session now and in order. Its own late callback then finds nothing left to do and cannot stop this core.
  private takeOverProcess(): void {
    const previous: LinkFlowVpnExtensionAbility | null = LinkFlowVpnExtensionAbility.liveInstance;
    LinkFlowVpnExtensionAbility.liveInstance = this;
    if (previous !== null && previous !== this) {
      previous.onDestroy();
    }
  }

  private stopOnRevocation(): boolean {
    if (PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant)) {
      return false;
    }
    this.onDestroy();
    return true;
  }

  private async initializeProbeTunnel(
    want: Want,
    request: VpnProbeRequest,
    myGen: number,
    rebuildOpId: number = 0
  ): Promise<void> {
    const ownerRequestId: string = this.activeRequestId;
    const stillValid = (): boolean => {
      if (this.destroying || this.activeGeneration !== myGen || this.activeRequestId !== ownerRequestId ||
          !PrivacyConsent.isCurrent(this.context, request.privacyGrant)) {
        return false;
      }
      if (rebuildOpId > 0) {
        if (this.activeRebuildOpId !== rebuildOpId) {
          return false;
        }
        if (this.recoveryExecutor === null || !this.recoveryExecutor.isTunnelRebuildOperationActive(myGen, rebuildOpId)) {
          return false;
        }
      }
      return true;
    };

    // UI commits STOP before the OS dispatches onDestroy. Re-read only on
    // setup IPC boundaries. A pending permission reply is valid for START.
    const ownsSetup = (): boolean => {
      if (!stillValid()) {
        return false;
      }
      if (rebuildOpId > 0 && typeof this.recoveryIntentMatches === 'function') {
        if (!this.recoveryIntentMatches(myGen)) {
          return false;
        }
        this.syncRuntimePreferencesFromBridge('rebuild_ipc_return', false);
        return this.autoReconnectEnabled && stillValid();
      }
      if (this.bridge === null || typeof this.bridge.loadUiControlState !== 'function') {
        return true;
      }
      const ui: UiVpnControlState = this.bridge.loadUiControlState();
      return ui.generation === myGen && ui.requestId === ownerRequestId &&
        ui.desiredAction === DesiredVpnAction.START && ui.authorizationGranted !== false;
    };
    if (!stillValid()) {
      return;
    }

    const selfBundle: string = want.bundleName ?? 'com.qiulei.linkflow';
    const descriptor: ValidatedVpnDescriptor = VpnConfigRules.buildProbeDescriptor(request, selfBundle);

    const scopedToBrowser: boolean = descriptor.trustedApplications.length === 1 &&
      descriptor.trustedApplications[0] === 'com.huawei.hmos.browser' &&
      descriptor.blockedApplications.length === 0;
    const realProxyMode: boolean = request.enableSingBoxCore === true && request.isDryRunOnly === false;
    const isFormalClientSession: boolean = realProxyMode && request.isProbeSession === false;

    if (!isFormalClientSession) {
      // Independent engineering probe & Dry-Run boundary (preserved strictly):
      // only system browser allowed, and non-proxy modes MUST keep default route disabled.
      if (!scopedToBrowser || (request.isDefaultRoute && !realProxyMode)) {
        descriptor.errors.push('本机探针/调试模式仅允许系统浏览器。基础探针和 Dry-Run 必须关闭默认路由。');
        descriptor.valid = false;
      }
    } else {
      // Formal daily client boundary (3rd independent enforcement layer inside VPN Extension):
      // 1. Invalid/empty ALLOW_LIST MUST be rejected (never silently falling back to global).
      // 2. Self bundleName MUST NOT appear in ALLOW_LIST.
      // 3. API 26 256-entry cap & mutually exclusive trustedApplications/blockedApplications MUST hold.
      // 4. Expanding scope beyond the conservative browser-only default requires explicit confirmation
      //    strictly bound to the EXACT canonical scope fingerprint (prevents confirmation reuse!).
      if (descriptor.trustedApplications.length > 0 && descriptor.blockedApplications.length > 0) {
        descriptor.errors.push('trustedApplications 与 blockedApplications 不允许同时下发。');
        descriptor.valid = false;
      }
      if (
        descriptor.trustedApplications.length > API26_MAX_SPLIT_APPS ||
        descriptor.blockedApplications.length > API26_MAX_SPLIT_APPS
      ) {
        descriptor.errors.push(`单列表应用数量超过 HarmonyOS API 26 的 ${API26_MAX_SPLIT_APPS} 上限。`);
        descriptor.valid = false;
      }
      if (
        request.splitMode === SplitTunnelMode.ALLOW_LIST &&
        (descriptor.trustedApplications.length === 0 || descriptor.trustedApplications.indexOf(selfBundle) >= 0)
      ) {
        descriptor.errors.push('仅所选应用白名单无效或包含应用自身，已拒绝连接（严禁静默转为全量模式）。');
        descriptor.valid = false;
      }
      if (request.enforceCatalogPresetBundlesOnly === true) {
        for (let i = 0; i < descriptor.trustedApplications.length; i++) {
          const b: string = descriptor.trustedApplications[i];
          if (!CatalogBundleNames.isKnown(b)) {
            descriptor.errors.push(`发现非目录收录的应用标识（${b}），已拒绝下发至系统 VPN（严禁未知注入）。`);
            descriptor.valid = false;
          }
        }
        for (let i = 0; i < descriptor.blockedApplications.length; i++) {
          const b: string = descriptor.blockedApplications[i];
          if (b !== selfBundle && !CatalogBundleNames.isKnown(b)) {
            descriptor.errors.push(`发现非目录收录的排除应用标识（${b}），已拒绝下发至系统 VPN。`);
            descriptor.valid = false;
          }
        }
      }
      const reqPolicy: RoutingFallbackPolicy = request.routingPolicy === 'designated_only' ||
        request.routingPolicy === 'overseas_proxy' ||
        request.routingPolicy === 'global_proxy'
        ? request.routingPolicy
        : 'overseas_proxy';
      const reqServices: Array<string> = Array.isArray(request.enabledServiceIds) ? request.enabledServiceIds : [];
      const reqProxyDom: Array<string> = Array.isArray(request.userProxyDomains) ? request.userProxyDomains : [];
      const reqDirectDom: Array<string> = Array.isArray(request.userDirectDomains) ? request.userDirectDomains : [];
      const reqProxyExactDom: Array<string> = Array.isArray(request.userProxyExactDomains)
        ? request.userProxyExactDomains
        : [];
      const reqDirectExactDom: Array<string> = Array.isArray(request.userDirectExactDomains)
        ? request.userDirectExactDomains
        : [];
      const reqNodeBindings: Array<string> = Array.isArray(request.serviceNodeBindings)
        ? request.serviceNodeBindings
        : [];
      const canonicalScope: CanonicalSplitScope = SplitScopeFingerprint.canonicalize(
        request.splitMode,
        descriptor.trustedApplications,
        descriptor.blockedApplications,
        selfBundle,
        reqPolicy,
        reqServices,
        reqProxyDom,
        reqDirectDom,
        reqNodeBindings,
        reqProxyExactDom,
        reqDirectExactDom
      );
      const expectedFp: string = SplitScopeFingerprint.computeFingerprint(canonicalScope);
      const isConservativeScope: boolean = SplitScopeFingerprint.isConservativeBrowserDefault(canonicalScope);
      const providedFp: string = typeof request.confirmedScopeFingerprint === 'string'
        ? request.confirmedScopeFingerprint.trim()
        : '';
      // Legacy browser-only requests may omit a fingerprint. If one was supplied
      // it must describe the actual list, even after a partial browser-only handoff.
      if (isConservativeScope && providedFp.length > 0 && providedFp !== expectedFp) {
        descriptor.errors.push('实际应用名单与已确认的范围不符，请重新确认分流设置。');
        descriptor.valid = false;
      }
      if (!isConservativeScope) {
        if (request.scopeExpansionConfirmed !== true) {
          descriptor.errors.push('扩大分流范围超出默认系统浏览器保护范围，必须先经用户明确确认与授权。');
          descriptor.valid = false;
        } else if (providedFp.length === 0 || providedFp !== expectedFp) {
          descriptor.errors.push(
            `分流确认指纹不匹配（expected=${expectedFp}, got=${providedFp || 'empty'}），已拒绝复用历史确认，请重新确认当前作用范围。`
          );
          descriptor.valid = false;
        }
      }
    }

    if (!descriptor.valid) {
      const failSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        Stage1ProbePhase.ERROR,
        ConnectionState.FAILED,
        false
      );
      failSnap.lastErrorCode = 401;
      failSnap.lastErrorMessage = descriptor.errors.join('; ');
      failSnap.note = 'Pre-flight config validation failed before calling VpnConnection.create().';
      this.saveExtensionSnapshot(failSnap);
      this.recordEvent('vpn', 'error', 401, failSnap.lastErrorMessage);
      return;
    }

    let singBoxConfigJson: string = '';
    if (request.enableSingBoxCore === true) {
      const fromMemory: boolean = this.activeSingBoxConfigJson !== undefined && this.activeSingBoxConfigJson.length > 0;
      const configPath: string = request.singBoxConfigPath ?? '';
      const loadedConfig: string | null = fromMemory ? this.activeSingBoxConfigJson
        : (this.bridge !== null && configPath.length > 0 ? this.bridge.loadSingBoxConfig(configPath) : null);
      if (loadedConfig === null || loadedConfig.trim().length === 0) {
        const cfgErrSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ERROR,
          Stage1ProbePhase.ERROR,
          ConnectionState.FAILED,
          false
        );
        cfgErrSnap.lastErrorCode = -2002;
        cfgErrSnap.coreErrorCode = 'ERR_CONFIG_MISSING';
        cfgErrSnap.lastErrorMessage = 'Missing sing-box config JSON in sandbox for Stage 2 session.';
        cfgErrSnap.note = cfgErrSnap.lastErrorMessage;
        this.saveExtensionSnapshot(cfgErrSnap);
        if (this.recordBefore !== null && this.bridge !== null) { // that session has ended, and only a page can start it again
          this.bridge.setEndedSessionAside(this.recordBefore, this.bridge.loadUiControlState().updatedAtMs);
        }
        this.recordEvent('vpn', 'error', -2002, cfgErrSnap.lastErrorMessage);
        return;
      }
      singBoxConfigJson = loadedConfig;
      this.activeSingBoxConfigJson = loadedConfig;
      if (!fromMemory && configPath.length > 0 && this.bridge !== null) {
        const match: RegExpExecArray | null = /\/singbox_runtime_config_([a-zA-Z0-9_]+)[.]json$/.exec(configPath);
        this.consumedConfigToken = match !== null ? match[1] : '';
        this.bridge.clearRuntimeSingBoxConfig(configPath);
      }
    }

    let localConn: vpnExtension.VpnConnection | null = null;
    try {
      localConn = vpnExtension.createVpnConnection(this.context);
    } catch (err) {
      if (!stillValid()) {
        return;
      }
      const error: BusinessError = err as BusinessError;
      const errSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        Stage1ProbePhase.ERROR,
        ConnectionState.FAILED,
        false
      );
      errSnap.lastErrorCode = error.code ?? -1;
      errSnap.lastErrorMessage = error.message ?? 'createVpnConnection failed';
      errSnap.note = 'Failed to create VpnConnection handle.';
      this.saveExtensionSnapshot(errSnap);
      this.recordEvent('vpn', 'error', errSnap.lastErrorCode, errSnap.lastErrorMessage);
      return;
    }

    if (!stillValid()) {
      await this.destroyAbandonedConnection(localConn, -1, myGen, 'after createVpnConnection', rebuildOpId, ownerRequestId);
      return;
    }
    // Stop must be able to join cleanup while protectProcessNet or create is
    // pending, including the replacement half of an L3 rebuild.
    this.vpnConnection = localConn;

    // Step 1: Process-level physical network protection (API 22+)
    try {
      await localConn.protectProcessNet();
      if (stillValid()) {
        this.protectStatus = 'ok (API 22+ protectProcessNet succeeded)';
        this.recordEvent('vpn', 'info', 0, 'VpnConnection.protectProcessNet() succeeded');
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      if (stillValid()) {
        this.protectStatus = `error code=${code}: ${error.message ?? 'unknown'}`;
        this.recordEvent('vpn', 'warn', code, `protectProcessNet() failed: ${this.protectStatus}`);
      }
    }

    if (!ownsSetup()) {
      await this.destroyAbandonedConnection(localConn, -1, myGen, 'after protectProcessNet', rebuildOpId, ownerRequestId);
      return;
    }

    // Step 2: Construct typed VpnConfig (never setting both trustedApplications and blockedApplications)
    const vpnRoutes: Array<connection.RouteInfo> = [];
    for (let i = 0; i < descriptor.routes.length; i++) {
      const r = descriptor.routes[i];
      const routeEntry: connection.RouteInfo = {
        interface: '',
        destination: {
          address: {
            address: r.destinationAddress,
            family: r.family,
            port: 0
          },
          prefixLength: r.prefixLength
        },
        gateway: {
          address: '',
          family: r.family,
          port: 0
        },
        hasGateway: false,
        isDefaultRoute: r.isDefaultRoute
      };
      vpnRoutes.push(routeEntry);
    }

    const tunAddressList: Array<connection.LinkAddress> = [
      {
        address: {
          address: descriptor.tunAddress,
          family: 1,
          port: 0
        },
        prefixLength: descriptor.prefixLength
      }
    ];
    if (descriptor.acceptIpv6 === true) {
      tunAddressList.push({
        address: {
          address: 'fd88:1088::2',
          family: 2,
          port: 0
        },
        prefixLength: 126
      });
    }

    const vpnConfig: vpnExtension.VpnConfig = {
      addresses: tunAddressList,
      routes: vpnRoutes,
      dnsAddresses: descriptor.dnsAddresses,
      mtu: descriptor.mtu,
      isIPv4Accepted: descriptor.acceptIpv4,
      isIPv6Accepted: descriptor.acceptIpv6,
      isInternal: false,
      isBlocking: false
    };

    let splitCount: number = 0;
    if (descriptor.trustedApplications.length > 0) {
      vpnConfig.trustedApplications = descriptor.trustedApplications;
      splitCount = descriptor.trustedApplications.length;
    } else if (descriptor.blockedApplications.length > 0) {
      vpnConfig.blockedApplications = descriptor.blockedApplications;
      splitCount = descriptor.blockedApplications.length;
    }
    this.appliedSplitCount = splitCount;
    this.currentTunMtu = descriptor.mtu;

    // Step 3: Call VpnConnection.create(vpnConfig) to obtain real TUN file descriptor
    try {
      const tunFd: number = await localConn.create(vpnConfig);

      // Critical race guard: if onDestroy(), generation rollover, OR L3 45s timeout -> L4 occurred
      // while create() was awaiting OS IPC, NEVER start core or write ACTIVE; destroy ONLY localConn!
      if (!ownsSetup()) {
        await this.destroyAbandonedConnection(localConn, tunFd, myGen, 'after VpnConnection.create', rebuildOpId, ownerRequestId);
        return;
      }

      this.vpnConnection = localConn;
      this.currentTunFd = tunFd;
      this.appliedAcceptIpv6 = descriptor.acceptIpv6 === true;
      this.ipv6CoverageState = descriptor.acceptIpv6 === true
        ? 'enabled_attached'
        : 'disabled_ipv4_only';
      this.recordEvent('vpn', 'info', 0, `VpnConnection.create() succeeded, tunFd=${tunFd}, mtu=${vpnConfig.mtu}, acceptIpv6=${this.appliedAcceptIpv6}`);

      // Step 4A: Stage 1 TUN-only probe mode (explicitly not CONNECTED)
      if (request.enableSingBoxCore !== true) {
        const activeSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ACTIVE,
          Stage1ProbePhase.TUN_PROBE_ACTIVE,
          ConnectionState.DISCONNECTED,
          true
        );
        activeSnap.tunFd = tunFd;
        activeSnap.appliedSplitCount = splitCount;
        activeSnap.note = `TUN interface created (fd=${tunFd}). Stage 1 probe mode: no proxy core attached.`;
        this.saveExtensionSnapshot(activeSnap);
        return;
      }

      const runSharedDestroy = async (conn: vpnExtension.VpnConnection): Promise<SharedDestroyOutcome> => {
        if (typeof this.destroyConnectionOnce === 'function') {
          return await this.destroyConnectionOnce(conn);
        }
        try {
          await conn.destroy();
          return { ok: true, errorCode: 0, errorMessage: '' };
        } catch (dErr) {
          const de: BusinessError = dErr as BusinessError;
          return { ok: false, errorCode: de.code ?? -1, errorMessage: de.message ?? 'VpnConnection.destroy() failed' };
        }
      };

      // Step 4B: Enforce VpnConfig <-> sing-box TUN MTU parity (ClashBox #158 regression guard)
      const mtuCheck: TunParityResult = VpnConfigRules.validateMtuAlignment(vpnConfig.mtu ?? descriptor.mtu, singBoxConfigJson);
      const ipv6Check: TunParityResult = VpnConfigRules.validateIpv6Alignment(descriptor.acceptIpv6 === true, singBoxConfigJson);
      if (!mtuCheck.valid || !ipv6Check.valid) {
        const mismatchCode: string = !mtuCheck.valid ? 'ERR_MTU_MISMATCH' : 'ERR_IPV6_MISMATCH';
        const mtuErr: string = (!mtuCheck.valid ? mtuCheck.errors : ipv6Check.errors).join('; ');
        this.recordEvent('vpn', 'error', -2003, `TUN parity check failed [${mismatchCode}]: ${mtuErr}; releasing TUN fd=${tunFd}`);
        const destroyOutcome: SharedDestroyOutcome = await runSharedDestroy(localConn);
        if (!destroyOutcome.ok) {
          this.recordEvent(
            'vpn',
            'error',
            destroyOutcome.errorCode,
            `TUN parity cleanup destroy() failed [${mismatchCode}] code=${destroyOutcome.errorCode}: ${destroyOutcome.errorMessage}`
          );
        }
        if (this.vpnConnection === localConn) {
          this.vpnConnection = null;
        }
        // Re-check validity AFTER async destroy() so onDestroy() or a newer generation is NEVER clobbered!
        if (!stillValid()) {
          return;
        }
        this.currentTunFd = -1;
        this.coreRunning = false;
        this.appliedAcceptIpv6 = false;
        this.ipv6CoverageState = 'unknown';

        const mtuFailSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ERROR,
          Stage1ProbePhase.ERROR,
          ConnectionState.FAILED,
          false
        );
        mtuFailSnap.tunFd = -1;
        mtuFailSnap.previousTunFd = tunFd;
        mtuFailSnap.appliedSplitCount = splitCount;
        mtuFailSnap.destroyResult = destroyOutcome.ok ? VpnDestroyResult.SUCCEEDED : VpnDestroyResult.FAILED;
        mtuFailSnap.lastErrorCode = destroyOutcome.ok ? -2003 : destroyOutcome.errorCode;
        mtuFailSnap.coreErrorCode = mismatchCode;
        mtuFailSnap.lastErrorMessage = destroyOutcome.ok
          ? mtuErr
          : `${mtuErr}; destroy() failed (code=${destroyOutcome.errorCode}): ${destroyOutcome.errorMessage}`;
        mtuFailSnap.note = destroyOutcome.ok
          ? `Released TUN fd=${tunFd} due to ${mismatchCode}.`
          : `TUN parity failure (${mismatchCode}) and destroy() rejected (code=${destroyOutcome.errorCode}).`;
        this.saveExtensionSnapshot(mtuFailSnap);
        this.publishStateEvent(VPN_EVENT_CODE_ERROR, mtuFailSnap.lastErrorMessage);
        return;
      }

      // Re-verify right before invoking NativeCoreAdapter.startCore() so an expired L3 op NEVER starts core!
      if (!stillValid()) {
        await this.destroyAbandonedConnection(localConn, tunFd, myGen, 'before startCore', rebuildOpId, ownerRequestId);
        return;
      }

      // Refresh merged user preferences right before starting core so cold start, new session,
      // and L3 rebuild all inherit the latest low-power / memory / auto-reconnect settings on tick 1.
      if (rebuildOpId === 0 && typeof this.syncRuntimePreferencesFromBridge === 'function') {
        this.syncRuntimePreferencesFromBridge('before_start_core', false);
      }

      // create() awaited OS IPC. Preference sync can invalidate this L3 operation.
      // A user-initiated connection has no rebuild operation and stays available.
      if (rebuildOpId > 0 && (this.autoReconnectEnabled === false || !stillValid() || !this.recoveryIntentMatches(myGen))) {
        await this.destroyAbandonedConnection(localConn, tunFd, myGen, 'after rebuild preference sync', rebuildOpId, ownerRequestId);
        return;
      }

      if (rebuildOpId === 0 && request.failoverNode !== undefined) {
        this.sayNodes(request, request.failoverNode);
      }

      // Step 4C: Stage 2 Mode -> Attach real sing-box core via NAPI + dlopen("libsingbox.so")
      const workDir: string = `${this.context.filesDir}/singbox_work`;
      const cacheDir: string = `${this.context.cacheDir}/singbox_cache`;
      const memLimit: number = this.activeMemLimitMb >= 24
        ? this.activeMemLimitMb
        : (request.memLimitMb !== undefined && request.memLimitMb > 0 ? request.memLimitMb : 40);
      const startRes: NativeCoreActionResult = NativeCoreAdapter.startCore(
        tunFd,
        singBoxConfigJson,
        workDir,
        cacheDir,
        memLimit
      );

      if (!startRes.ok || !startRes.running) {
        // Fail-closed: tear down the TUN fd cleanly so no orphan VPN route remains without core data plane!
        const errCodeStr: string = startRes.errorCode.length > 0 ? startRes.errorCode : 'ERR_CORE_START_FAILED';
        const errMsgStr: string = startRes.errorMessage.length > 0
          ? startRes.errorMessage
          : 'libsingbox.so failed to start with real TUN fd';
        this.recordEvent('vpn', 'error', -2001, `sing-box startCore failed [${errCodeStr}]: ${errMsgStr}; releasing TUN fd=${tunFd}`);
        const destroyOutcome: SharedDestroyOutcome = await runSharedDestroy(localConn);
        if (!destroyOutcome.ok) {
          this.recordEvent(
            'vpn',
            'error',
            destroyOutcome.errorCode,
            `startCore cleanup destroy() failed [${errCodeStr}] code=${destroyOutcome.errorCode}: ${destroyOutcome.errorMessage}`
          );
        }
        if (this.vpnConnection === localConn) {
          this.vpnConnection = null;
        }
        if (!stillValid()) {
          return;
        }
        this.currentTunFd = -1;
        this.coreRunning = false;
        this.appliedAcceptIpv6 = false;
        this.ipv6CoverageState = 'unknown';

        const coreFailSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ERROR,
          Stage1ProbePhase.ERROR,
          ConnectionState.FAILED,
          false
        );
        coreFailSnap.tunFd = -1;
        coreFailSnap.previousTunFd = tunFd;
        coreFailSnap.appliedSplitCount = splitCount;
        coreFailSnap.coreRunning = false;
        coreFailSnap.dataPlaneAttached = false;
        coreFailSnap.destroyResult = destroyOutcome.ok ? VpnDestroyResult.SUCCEEDED : VpnDestroyResult.FAILED;
        coreFailSnap.lastErrorCode = destroyOutcome.ok ? -2001 : destroyOutcome.errorCode;
        coreFailSnap.coreErrorCode = errCodeStr;
        coreFailSnap.lastErrorMessage = destroyOutcome.ok
          ? `${errCodeStr}: ${errMsgStr}`
          : `${errCodeStr}: ${errMsgStr}; destroy() failed (code=${destroyOutcome.errorCode}): ${destroyOutcome.errorMessage}`;
        coreFailSnap.note = destroyOutcome.ok
          ? `Real TUN fd=${tunFd} was acquired and released cleanly after sing-box core reported ${errCodeStr}.`
          : `sing-box core failed (${errCodeStr}) and destroy() rejected (code=${destroyOutcome.errorCode}).`;
        this.saveExtensionSnapshot(coreFailSnap);
        this.publishStateEvent(VPN_EVENT_CODE_ERROR, coreFailSnap.lastErrorMessage);
        return;
      }

      // Final check before publishing ACTIVE: if invalidated synchronously, tear down cleanly.
      if (!stillValid()) {
        NativeCoreAdapter.stopCore();
        await this.destroyAbandonedConnection(localConn, tunFd, myGen, 'after startCore', rebuildOpId, ownerRequestId);
        return;
      }

      this.coreRunning = true;
      this.shareNetworkResolvers(true);
      if (!Number.isSafeInteger(startRes.sessionId) || startRes.sessionId <= 0) {
        this.expectedCoreSessionId = 0;
        this.rejectUnconfirmedCoreStart(myGen);
        return;
      }
      this.expectedCoreSessionId = startRes.sessionId;
      this.appliedTrustedApplications = descriptor.trustedApplications.slice();
      this.appliedScopeFingerprint = typeof request.confirmedScopeFingerprint === 'string'
        ? request.confirmedScopeFingerprint.trim()
        : '';
      this.appliedRoutingPolicy = request.routingPolicy ?? 'overseas_proxy';
      this.appliedScopeSummary = typeof request.requestedScopeSummary === 'string'
        ? request.requestedScopeSummary.trim()
        : '';
      // Never reset an active unresolved fault episode during an L3 TUN rebuild;
      // only real fresh business traffic (or E2E confirmation) may close the fault episode.
      if (rebuildOpId === 0 && !this.rebuildingTunnel && this.recoveryExecutor !== null) {
        this.recoveryExecutor.markHealthy();
      }
      const isDryRun: boolean = request.isDryRunOnly === true;
      this.currentDryRun = isDryRun;
      const readyNote: string = isDryRun
        ? `Dry-run local TUN + sing-box core active (fd=${tunFd}, mtu=${vpnConfig.mtu}, no remote proxy configured).`
        : `sing-box core ready on real TUN fd=${tunFd} (mtu=${vpnConfig.mtu}); awaiting E2E channel verification.`;
      // Keep the startup snapshot provisional until the newly started core confirms a live TUN.
      this.lastCoreMetrics = null;
      const starting: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.CREATED, Stage1ProbePhase.TUN_PROBE_ACTIVE, ConnectionState.CONNECTING, true
      );
      starting.tunFd = tunFd;
      starting.coreRunning = false;
      starting.note = 'Waiting for initial core and TUN state';
      this.saveExtensionSnapshot(starting);
      const bootReason: string = rebuildOpId > 0 ? 'tunnel_rebuilt' : 'session_started';
      let ready: boolean = this.reevaluateExtensionPowerPolicy(bootReason, 0, readyNote);
      if (!ready && this.coreRunning && !this.destroying) {
        ready = this.captureAndPersistCoreMetrics(readyNote, undefined, true);
      }
      if (!this.coreRunning || !stillValid()) {
        return;
      }
      if (!ready) {
        this.rejectUnconfirmedCoreStart(myGen);
        return;
      }
      this.keepTraffic?.follow();
      this.publishStateEvent(
        isDryRun ? VPN_EVENT_CODE_CORE_READY : VPN_EVENT_CODE_RUNNING,
        readyNote
      );
      this.recordEvent('vpn', 'info', 0, `sing-box core started (sessionId=${startRes.sessionId}, tunFd=${tunFd}, mtu=${vpnConfig.mtu}, dryRun=${isDryRun}, userLowPower=${this.userLowPowerHint}, baseMemMb=${this.activeMemLimitMb})`);
    } catch (err) {
      if (!ownsSetup()) {
        await this.destroyAbandonedConnection(localConn, -1, myGen, 'catch VpnConnection.create', rebuildOpId, ownerRequestId);
        return;
      }
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      // An initial refusal ends this attempt even if a queued recovery command arrives while destroy() waits.
      // L3 retains its operation ID through cleanup so its owner can publish the refusal below.
      if (rebuildOpId === 0 && errCode === 2203001 && this.recoveryExecutor !== null) {
        this.recoveryExecutor.onAuthorizationRevoked();
        this.releaseEndedSession(myGen);
      }
      // Cleanly destroy localConn on create() rejection (including L3 rebuild handles) through shared
      // single-destroy ownership so no handle leaks, no handle is double-destroyed, and any concurrent
      // onDestroy() shares the exact same destroy() outcome instead of stalling in TEARDOWN_STARTED.
      let destroyOutcome: SharedDestroyOutcome;
      if (typeof this.destroyConnectionOnce === 'function') {
        destroyOutcome = await this.destroyConnectionOnce(localConn);
      } else {
        try {
          await localConn.destroy();
          destroyOutcome = { ok: true, errorCode: 0, errorMessage: '' };
        } catch (dErr) {
          const de: BusinessError = dErr as BusinessError;
          destroyOutcome = { ok: false, errorCode: de.code ?? -1, errorMessage: de.message ?? 'VpnConnection.destroy() failed' };
        }
      }
      if (!destroyOutcome.ok) {
        this.recordEvent(
          'vpn',
          'error',
          destroyOutcome.errorCode,
          `create() rejection cleanup destroy() failed code=${destroyOutcome.errorCode}: ${destroyOutcome.errorMessage}`
        );
      }
      if (this.vpnConnection === localConn) {
        this.vpnConnection = null;
      }
      if (!ownsSetup()) {
        return;
      }
      const rawErrMsg: string = typeof error.message === 'string' ? error.message : '';
      const isConfirmedIpv6Unsup: boolean = typeof this.isConfirmedIpv6UnsupportedError === 'function'
        ? this.isConfirmedIpv6UnsupportedError(errCode, rawErrMsg, descriptor.acceptIpv6 === true)
        : (
          descriptor.acceptIpv6 === true &&
          errCode !== 2200002 &&
          errCode !== 2200003 &&
          errCode !== 2203001 &&
          errCode !== 2203002 &&
          /(ipv6|inet6|af_inet6|ip6|dual[\s_-]?stack|address[\s_-]?family|family\s*=?\s*2)/i.test(rawErrMsg.trim().toLowerCase())
        );
      this.appliedTrustedApplications = [];
      this.appliedAcceptIpv6 = false;
      this.ipv6CoverageState = isConfirmedIpv6Unsup ? 'unsupported_by_device' : 'unknown';
      if (rebuildOpId > 0 && this.recoveryExecutor !== null) {
        if (errCode === 2203001) {
          this.recoveryExecutor.onAuthorizationRevoked();
        } else if (this.isPhysicalNetAvailable === false && destroyOutcome.ok && !isConfirmedIpv6Unsup &&
                   errCode !== 2200001 && errCode !== 2203002) {
          // The executor publishes the single OFFLINE_PAUSED decision from the
          // finally block of the rebuild. A transient FAILED push would start a UI retry.
          return;
        }
      }
      const failSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        errCode === 2203001 ? Stage1ProbePhase.AUTH_DENIED : Stage1ProbePhase.ERROR,
        errCode === 2203001 ? ConnectionState.ACTION_REQUIRED : ConnectionState.FAILED,
        true
      );
      failSnap.tunFd = -1;
      failSnap.appliedSplitCount = 0;
      failSnap.appliedTrustedApplications = [];
      failSnap.destroyResult = destroyOutcome.ok ? VpnDestroyResult.SUCCEEDED : VpnDestroyResult.FAILED;
      failSnap.lastErrorCode = errCode;
      // A creation conflict gets one bounded look at this process's own earlier destroy() results; nothing is asked
      // of the system and no connection other than localConn (already cleaned up above) is touched.
      const ownReleaseUnconfirmed: boolean = errCode === 2203002 &&
        typeof this.hadUnconfirmedOwnRelease === 'function' && this.hadUnconfirmedOwnRelease(localConn);
      const explainedNote: string = this.explainVpnError(
        errCode, request.splitMode === SplitTunnelMode.ALLOW_LIST, ownReleaseUnconfirmed);
      if (isConfirmedIpv6Unsup) {
        failSnap.ipv6CoverageState = 'unsupported_by_device';
        failSnap.coreErrorCode = 'ERR_IPV6_UNSUPPORTED';
        failSnap.lastErrorMessage = `当前设备或系统暂不支持 IPv6 双栈 VPN 隧道（错误码 ${errCode}），已中止本次双栈连接并保留原配置与分流规则（未静默绕过规则）。请在设置中关闭“可选 IPv6 双栈”后重新连接。`;
        failSnap.note = failSnap.lastErrorMessage;
      } else {
        failSnap.lastErrorMessage = errCode === 2200001 && request.splitMode === SplitTunnelMode.ALLOW_LIST
          ? explainedNote
          : (rawErrMsg.length > 0 ? rawErrMsg : explainedNote);
        failSnap.note = explainedNote;
      }
      if (!destroyOutcome.ok) {
        failSnap.note = `${failSnap.note} (cleanup destroy() rejected code=${destroyOutcome.errorCode}: ${destroyOutcome.errorMessage})`;
      }
      this.saveExtensionSnapshot(failSnap);
      this.publishStateEvent(VPN_EVENT_CODE_ERROR, failSnap.note);
      this.recordEvent('vpn', 'error', errCode, `VpnConnection.create() failed code=${errCode}: ${failSnap.lastErrorMessage}`);
    }
  }

  /**
   * Classifies a VpnConnection.create() rejection as IPv6-unsupported ONLY when dual-stack was requested
   * AND explicit IPv6/address-family error evidence exists.
   * NEVER misclassifies transient VPN service unavailability (2200002), internal/permission errors (2200003),
   * authorization denial (2203001), or another active VPN conflict (2203002) as device IPv6 unsupport!
   */
  private isConfirmedIpv6UnsupportedError(
    errCode: number,
    rawMessage: string,
    acceptIpv6: boolean
  ): boolean {
    if (!acceptIpv6) {
      return false;
    }
    if (errCode === 2200002 || errCode === 2200003 || errCode === 2203001 || errCode === 2203002) {
      return false;
    }
    const lower: string = rawMessage.trim().toLowerCase();
    if (lower.length === 0) {
      return false;
    }
    // A malformed IPv6 prefix, address or route is not proof of a device limitation.
    const subjectFirst: RegExp = /\b(ipv6|af_inet6|inet6|ip6|dual[\s_-]?stack|address[\s_-]?family)\b(?:\s+address\s+family)?\s*[:=-]?\s*(?:is\s+)?(?:unsupported|not\s+supported)(?:$|[.,:;()]|\s+(?:by|on|in)\s)/;
    const reasonFirst: RegExp = /\b(?:unsupported|does\s+not\s+support|no\s+support\s+for)\s+(?:ipv6|af_inet6|inet6|ip6|dual[\s_-]?stack|address[\s_-]?family)\b(?:\s+address\s+family)?(?:$|[.,:;()])/;
    const localized: RegExp = /(?:不支持\s*(?:ipv6|af_inet6|双栈|地址族)(?:$|[，。,:：；（）()])|(?:ipv6|af_inet6|双栈|地址族)\s*(?:暂)?不受?支持)/;
    return subjectFirst.test(lower) || reasonFirst.test(lower) || localized.test(lower);
  }

  private destroyConnectionOnce(conn: vpnExtension.VpnConnection): Promise<SharedDestroyOutcome> {
    if (this.destroyClaims === undefined || this.destroyClaims === null) {
      this.destroyClaims = new Map<vpnExtension.VpnConnection, DestroyClaimEntry>();
    }
    const existing: DestroyClaimEntry | undefined = this.destroyClaims.get(conn);
    if (existing !== undefined) {
      return existing.promise;
    }
    // Install the pending result before calling into the OS. A synchronous
    // onDestroy callback must join this very promise, even if destroy throws.
    let settle: (value: SharedDestroyOutcome) => void = (_value: SharedDestroyOutcome): void => {};
    const promised: Promise<SharedDestroyOutcome> = new Promise<SharedDestroyOutcome>(
      (resolve: (value: SharedDestroyOutcome) => void): void => {
        settle = resolve;
      }
    );
    const entry: DestroyClaimEntry = {
      promise: promised,
      settled: false,
      outcome: null
    };
    this.destroyClaims.set(conn, entry);
    // A timeout may land either before destroy() starts (late create) or
    // while destroy() is pending (old handle). Only the owner may complete
    // a pending terminal receipt. A normal stop has its own finalizer.
    if (!this.destroying && this.vpnConnection === conn) {
      const ownerGen: number = this.activeGeneration;
      const ownerId: string = this.activeRequestId;
      promised.then((outcome: SharedDestroyOutcome) => {
        if (this.destroying || this.coreRunning || this.vpnConnection !== conn ||
            this.activeGeneration !== ownerGen || this.activeRequestId !== ownerId ||
            this.pendingTerminalCleanup !== conn || this.bridge === null) {
          return;
        }
        this.pendingTerminalCleanup = null;
        const current: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
        if (current.generation === ownerGen && current.requestId === ownerId &&
            current.lifecycleState === ExtensionLifecycleState.ERROR &&
            current.connectionStateMirror === ConnectionState.FAILED &&
            current.destroyResult === VpnDestroyResult.PENDING) {
          current.destroyResult = outcome.ok ? VpnDestroyResult.SUCCEEDED : VpnDestroyResult.FAILED;
          this.saveExtensionSnapshot(current, true);
        }
      });
    }
    const runDestroy = async (): Promise<void> => {
      let res: SharedDestroyOutcome;
      try {
        await conn.destroy();
        res = { ok: true, errorCode: 0, errorMessage: '' };
      } catch (err) {
        const error: BusinessError | null | undefined = err as BusinessError | null | undefined;
        res = {
          ok: false,
          errorCode: error?.code ?? -1,
          errorMessage: error?.message ?? 'VpnConnection.destroy() failed'
        };
      }
      entry.settled = true;
      entry.outcome = res;
      settle(res);
      this.pruneSettledDestroyClaims(conn);
    };
    void runDestroy();
    return promised;
  }

  // Whether an earlier LinkFlow handle of this process had its destroy() rejected (at most MAX_SETTLED_DESTROY_CLAIMS
  // settled results are kept, so this is bounded). Evidence for a 2203002 explanation only: it never closes anything.
  private hadUnconfirmedOwnRelease(except: vpnExtension.VpnConnection): boolean {
    if (this.destroyClaims === undefined || this.destroyClaims === null) {
      return false;
    }
    let found: boolean = false;
    this.destroyClaims.forEach((entry: DestroyClaimEntry, key: vpnExtension.VpnConnection) => {
      if (key !== except && entry.settled && entry.outcome !== null && !entry.outcome.ok) {
        found = true;
      }
    });
    return found;
  }

  private pruneSettledDestroyClaims(keepConn?: vpnExtension.VpnConnection): void {
    if (
      this.destroyClaims === undefined ||
      this.destroyClaims === null ||
      this.destroyClaims.size <= MAX_SETTLED_DESTROY_CLAIMS
    ) {
      return;
    }
    const toDelete: Array<vpnExtension.VpnConnection> = [];
    let excess: number = this.destroyClaims.size - MAX_SETTLED_DESTROY_CLAIMS;
    this.destroyClaims.forEach((val: DestroyClaimEntry, key: vpnExtension.VpnConnection) => {
      if (excess > 0 && val.settled && key !== keepConn) {
        toDelete.push(key);
        excess -= 1;
      }
    });
    for (let i = 0; i < toDelete.length; i++) {
      this.destroyClaims.delete(toDelete[i]);
    }
  }

  /**
   * Cleans up an abandoned VpnConnection handle.
   * When rebuildOpId > 0 (an expired L3 rebuild after L4 timeout / manual stop / gen rollover),
   * destroys ONLY its own temporary handle WITHOUT stopping a newer core or overwriting L4 ERROR state!
   */
  private async destroyAbandonedConnection(
    conn: vpnExtension.VpnConnection,
    tunFd: number,
    myGen: number,
    stage: string,
    rebuildOpId: number = 0,
    ownerRequestId: string = ''
  ): Promise<void> {
    const runDestroy = async (): Promise<SharedDestroyOutcome> => {
      if (typeof this.destroyConnectionOnce === 'function') {
        return await this.destroyConnectionOnce(conn);
      }
      try {
        await conn.destroy();
        return { ok: true, errorCode: 0, errorMessage: '' };
      } catch (dErr) {
        const de: BusinessError = dErr as BusinessError;
        return { ok: false, errorCode: de.code ?? -1, errorMessage: de.message ?? 'VpnConnection.destroy() failed' };
      }
    };
    if (rebuildOpId > 0) {
      const destroyOutcome: SharedDestroyOutcome = await runDestroy();
      if (destroyOutcome.ok) {
        this.recordEvent(
          'vpn',
          'warn',
          0,
          `Expired L3 rebuild opId=${rebuildOpId} (${stage}, gen=${myGen}, fd=${tunFd}) cleaned temporary handle only without starting core or overwriting L4 state`
        );
      } else {
        this.recordEvent(
          'vpn',
          'warn',
          destroyOutcome.errorCode,
          `destroyAbandonedConnection expired L3 opId=${rebuildOpId} (${stage}) failed: ${destroyOutcome.errorMessage}`
        );
      }
      if (destroyOutcome.ok && this.vpnConnection === conn && this.activeGeneration === myGen) {
        this.vpnConnection = null;
        this.currentTunFd = -1;
      }
      if (this.bridge !== null) {
        this.bridge.flushPendingEvents();
      }
      return;
    }

    const ownsHandle = (): boolean => this.activeGeneration === myGen &&
      this.activeRequestId === ownerRequestId && this.vpnConnection === conn;
    if (this.coreRunning && ownsHandle()) {
      NativeCoreAdapter.stopCore();
      this.coreRunning = false;
    }
    const destroyOutcome: SharedDestroyOutcome = await runDestroy();
    if (destroyOutcome.ok) {
      this.recordEvent('vpn', 'warn', 0, `Aborted stale setup (${stage}, gen=${myGen}, fd=${tunFd}) and destroyed handle`);
    } else {
      this.recordEvent(
        'vpn',
        'warn',
        destroyOutcome.errorCode,
        `destroyAbandonedConnection (${stage}) failed: ${destroyOutcome.errorMessage}`
      );
    }
    if (ownsHandle()) {
      this.vpnConnection = null;
      this.currentTunFd = -1;
    }
    // Never clobber a newer generation's snapshot, an explicit DESTROYED snapshot, or a prior destroy failure!
    const existingDisk: ExtensionRuntimeSnapshot | null = this.bridge !== null && typeof this.bridge.loadExtensionSnapshot === 'function'
      ? this.bridge.loadExtensionSnapshot()
      : null;
    const newerGenOnDisk: boolean = this.activeGeneration !== myGen || this.activeRequestId !== ownerRequestId ||
      (existingDisk !== null && (existingDisk.generation > myGen ||
        (existingDisk.generation === myGen && !!existingDisk.requestId && existingDisk.requestId !== ownerRequestId)));
    const sameGenAlreadyTerminal: boolean = existingDisk !== null &&
      existingDisk.generation === myGen &&
      (
        existingDisk.destroyResult === VpnDestroyResult.FAILED ||
        (destroyOutcome.ok && existingDisk.lifecycleState === ExtensionLifecycleState.DESTROYED)
      );
    if (!newerGenOnDisk && !sameGenAlreadyTerminal) {
      if (!destroyOutcome.ok) {
        const failSnap: ExtensionRuntimeSnapshot = {
          generation: myGen,
          requestId: this.activeRequestId,
          lifecycleState: ExtensionLifecycleState.ERROR,
          phase: Stage1ProbePhase.ERROR,
          connectionStateMirror: ConnectionState.FAILED,
          dataPlaneAttached: false,
          coreRunning: false,
          tunFd: -1,
          previousTunFd: tunFd,
          tunMtu: this.currentTunMtu,
          appliedAcceptIpv6: false,
          ipv6CoverageState: 'unknown',
          metricsSampleSeq: this.metricsSampleSeq,
          protectProcessNetStatus: this.protectStatus,
          activeSplitMode: this.activeSplitMode,
          appliedSplitCount: 0,
          appliedTrustedApplications: [],
          appliedScopeFingerprint: '',
          appliedScopeSummary: '',
          extensionAlive: false,
          destroyResult: VpnDestroyResult.FAILED,
          lastErrorCode: destroyOutcome.errorCode,
          lastErrorMessage: destroyOutcome.errorMessage,
          updatedAtMs: Date.now(),
          note: `Stale VPN setup destroy() rejected (${stage}, code=${destroyOutcome.errorCode}).`
        };
        this.saveExtensionSnapshot(failSnap);
      } else {
        const destroyedSnap: ExtensionRuntimeSnapshot = this.buildDestroyedSnapshot(
          myGen,
          this.activeRequestId,
          tunFd,
          `Stale VPN setup aborted (${stage}) and handle destroyed cleanly.`
        );
        this.saveExtensionSnapshot(destroyedSnap);
      }
    }
    if (this.bridge !== null) {
      this.bridge.flushPendingEvents();
    }
  }

  private async finalizeDestroy(
    conn: vpnExtension.VpnConnection,
    prevFd: number,
    myGen: number,
    reqId: string
  ): Promise<void> {
    try {
      // Share the single in-flight/settled destroy() promise even if failure cleanup already started it,
      // so onDestroy() ALWAYS finishes its terminal snapshot and NEVER stalls in TEARDOWN_STARTED!
      let destroyOutcome: SharedDestroyOutcome;
      if (typeof this.destroyConnectionOnce === 'function') {
        destroyOutcome = await this.destroyConnectionOnce(conn);
      } else {
        try {
          await conn.destroy();
          destroyOutcome = { ok: true, errorCode: 0, errorMessage: '' };
        } catch (dErr) {
          const de: BusinessError = dErr as BusinessError;
          destroyOutcome = { ok: false, errorCode: de.code ?? -1, errorMessage: de.message ?? 'VpnConnection.destroy() failed' };
        }
      }
      const existingDisk: ExtensionRuntimeSnapshot | null = this.bridge !== null && typeof this.bridge.loadExtensionSnapshot === 'function'
        ? this.bridge.loadExtensionSnapshot()
        : null;
      if (this.activeGeneration !== myGen || this.activeRequestId !== reqId ||
          (existingDisk !== null && (existingDisk.generation > myGen ||
            (existingDisk.generation === myGen && (existingDisk.requestId ?? '').length > 0 &&
             existingDisk.requestId !== reqId)))) {
        return;
      }
      if (destroyOutcome.ok) {
        this.recordEvent('vpn', 'info', 0, `VpnConnection.destroy() succeeded (previousTunFd=${prevFd})`);
        const doneSnap: ExtensionRuntimeSnapshot = this.buildDestroyedSnapshot(
          myGen,
          reqId,
          prevFd,
          `VpnExtensionAbility destroyed and VpnConnection.destroy() succeeded (previousTunFd=${prevFd}).`
        );
        this.saveExtensionSnapshot(doneSnap);
        this.recordEvent('vpn', 'info', 0, 'VpnExtensionAbility.onDestroy completed');
      } else {
        this.recordEvent('vpn', 'error', destroyOutcome.errorCode, `VpnConnection.destroy() failed code=${destroyOutcome.errorCode}: ${destroyOutcome.errorMessage}`);
        const failSnap: ExtensionRuntimeSnapshot = {
          generation: myGen,
          requestId: reqId,
          lifecycleState: ExtensionLifecycleState.ERROR,
          phase: Stage1ProbePhase.ERROR,
          connectionStateMirror: ConnectionState.FAILED,
          dataPlaneAttached: false,
          coreRunning: false,
          tunFd: -1,
          previousTunFd: prevFd,
          tunMtu: this.currentTunMtu,
          appliedAcceptIpv6: false,
          ipv6CoverageState: 'unknown',
          metricsSampleSeq: this.metricsSampleSeq,
          protectProcessNetStatus: this.protectStatus,
          activeSplitMode: this.activeSplitMode,
          appliedSplitCount: 0,
          appliedTrustedApplications: [],
          appliedScopeFingerprint: '',
          appliedScopeSummary: '',
          extensionAlive: false,
          destroyResult: VpnDestroyResult.FAILED,
          lastErrorCode: destroyOutcome.errorCode,
          lastErrorMessage: destroyOutcome.errorMessage,
          updatedAtMs: Date.now(),
          note: `VpnConnection.destroy() rejected (code=${destroyOutcome.errorCode}).`
        };
        this.saveExtensionSnapshot(failSnap);
      }
    } finally {
      if (this.bridge !== null) {
        this.bridge.flushPendingEvents();
      }
    }
  }

  private buildRecoverySummary(): ExtensionRecoverySummary | undefined {
    if (this.recoveryExecutor === null) {
      return undefined;
    }
    const st: GradedRecoveryStats = this.recoveryExecutor.getStats();
    return {
      episodeId: st.episodeId,
      pausedRebuildOperationId: st.episodeStage === 'OFFLINE_PAUSED' && this.pausedOfflineRebuildId > 0
        ? this.pausedOfflineRebuildId : undefined,
      actionId: st.lastCompletedActionId,
      lastRecoveryCompletedAtMs: st.lastRecoveryCompletedAtMs,
      lastRecoveryNetworkEpoch: st.lastRecoveryNetworkEpoch,
      pendingRebuildOpId: st.pendingRebuildOpId,
      rejectedConfirmCount: st.rejectedConfirmCount,
      episodeStage: st.episodeStage,
      hasActiveFault: st.hasActiveFault,
      l1Calls: st.outboundResetCalls,
      l2Calls: st.coreRestartCalls,
      l3Calls: st.tunRebuildCalls,
      l4Calls: st.terminalFailureCalls,
      episodesRecovered: st.episodesRecoveredCount,
      rateLimitedCount: st.rateLimitedCount,
      lastTriggerReason: st.lastTriggerReason,
      lastFailureReason: st.lastFailureReason
    };
  }

  private buildBaseSnapshot(
    lifecycle: ExtensionLifecycleState,
    phase: Stage1ProbePhase,
    stateMirror: ConnectionState,
    alive: boolean
  ): ExtensionRuntimeSnapshot {
    const coalescerEpoch: number = this.netCoalescer.getStats().networkEpoch;
    const effectiveNetEpoch: number = coalescerEpoch > 0
      ? coalescerEpoch
      : (this.recoveryExecutor !== null ? this.recoveryExecutor.getStats().activeNetworkEpoch : 1);
    return {
      generation: this.activeGeneration,
      requestId: this.activeRequestId,
      lifecycleState: lifecycle,
      phase: phase,
      connectionStateMirror: stateMirror,
      dataPlaneAttached: false,
      coreRunning: this.coreRunning,
      tunFd: -1,
      previousTunFd: -1,
      tunMtu: this.currentTunMtu,
      appliedAcceptIpv6: lifecycle === ExtensionLifecycleState.ACTIVE ? (this.appliedAcceptIpv6 === true) : false,
      ipv6CoverageState: lifecycle === ExtensionLifecycleState.ACTIVE
        ? (this.ipv6CoverageState ?? 'unknown')
        : (lifecycle === ExtensionLifecycleState.ERROR && this.ipv6CoverageState === 'unsupported_by_device'
          ? 'unsupported_by_device'
          : 'unknown'),
      metricsSampleSeq: this.metricsSampleSeq ?? 0,
      protectProcessNetStatus: this.protectStatus,
      activeSplitMode: this.activeSplitMode,
      appliedSplitCount: this.appliedSplitCount,
      appliedTrustedApplications: lifecycle === ExtensionLifecycleState.ACTIVE && Array.isArray(this.appliedTrustedApplications)
        ? this.appliedTrustedApplications.slice()
        : [],
      appliedScopeFingerprint: lifecycle === ExtensionLifecycleState.ACTIVE ? this.appliedScopeFingerprint : '',
      appliedRoutingPolicy: lifecycle === ExtensionLifecycleState.ACTIVE ? this.appliedRoutingPolicy : undefined,
      appliedScopeSummary: lifecycle === ExtensionLifecycleState.ACTIVE ? this.appliedScopeSummary : '',
      appliedPrefsRevision: this.appliedPrefsRevision,
      appliedUserLowPowerMode: this.userLowPowerHint,
      appliedAutoReconnectEnabled: this.autoReconnectEnabled,
      lastHandledCmdSeq: this.lastHandledCmdSeq,
      lastHandledCmdAction: this.lastHandledCmdAction,
      lastCommandReceipts: Array.isArray(this.recentCommandReceipts) ? this.recentCommandReceipts.slice() : [],
      extensionAlive: alive,
      destroyResult: VpnDestroyResult.NONE,
      lastErrorCode: 0,
      lastErrorMessage: '',
      networkEpoch: effectiveNetEpoch,
      coreMetrics: this.lastCoreMetrics ?? undefined,
      recoverySummary: this.buildRecoverySummary(),
      // Carried on every non-ACTIVE snapshot written while an L3 rebuild is in flight (CREATED /
      // RETRYING steps of the recreate path), and dropped as soon as the tunnel is ACTIVE again.
      rebuildMarker: lifecycle !== ExtensionLifecycleState.ACTIVE ? this.currentRebuildMarker() : undefined,
      updatedAtMs: Date.now(),
      note: ''
    };
  }

  private currentRebuildMarker(): TunnelRebuildMarker | undefined {
    const marker: TunnelRebuildMarker | null | undefined = this.activeRebuildMarker;
    if (marker === undefined || marker === null) {
      return undefined;
    }
    if (marker.generation !== this.activeGeneration || marker.deadlineAtMs <= Date.now()) {
      return undefined;
    }
    return {
      generation: marker.generation,
      operationId: marker.operationId,
      startedAtMs: marker.startedAtMs,
      deadlineAtMs: marker.deadlineAtMs
    };
  }

  /**
   * Durably records "generation `gen` is rebuilding its TUN (operation `operationId`)" BEFORE the
   * old tunnel is torn down. Returns false when the marker could not be written, in which case the
   * caller must not destroy the old tunnel under an unprotected window.
   */
  private persistRebuildMarkerBeforeTeardown(gen: number, operationId: number, reason: string): boolean {
    const startedAt: number = Date.now();
    this.activeRebuildMarker = {
      generation: gen,
      operationId: operationId,
      startedAtMs: startedAt,
      deadlineAtMs: startedAt + TUNNEL_REBUILD_MARKER_TTL_MS
    };
    const markerSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.ERROR,
      Stage1ProbePhase.ERROR,
      ConnectionState.RETRYING,
      true
    );
    markerSnap.tunFd = this.currentTunFd;
    markerSnap.previousTunFd = this.currentTunFd;
    markerSnap.dataPlaneAttached = false;
    markerSnap.note = `L3 TUN rebuild in flight (opId=${operationId}, gen=${gen}); old tunnel about to be replaced (${reason}).`;
    if (this.bridge === null) {
      return false;
    }
    return this.bridge.saveExtensionSnapshot(markerSnap, true);
  }

  private buildDestroyedSnapshot(
    myGen: number,
    reqId: string,
    prevFd: number,
    note: string
  ): ExtensionRuntimeSnapshot {
    const coalescerEpoch: number = this.netCoalescer.getStats().networkEpoch;
    const effectiveNetEpoch: number = coalescerEpoch > 0
      ? coalescerEpoch
      : (this.recoveryExecutor !== null ? this.recoveryExecutor.getStats().activeNetworkEpoch : 1);
    return {
      generation: myGen,
      requestId: reqId,
      lifecycleState: ExtensionLifecycleState.DESTROYED,
      phase: Stage1ProbePhase.IDLE,
      connectionStateMirror: ConnectionState.DISCONNECTED,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      previousTunFd: prevFd,
      tunMtu: this.currentTunMtu,
      appliedAcceptIpv6: false,
      ipv6CoverageState: 'unknown',
      metricsSampleSeq: this.metricsSampleSeq,
      protectProcessNetStatus: this.protectStatus,
      activeSplitMode: this.activeSplitMode,
      appliedSplitCount: 0,
      appliedTrustedApplications: [],
      appliedScopeFingerprint: '',
      appliedScopeSummary: '',
      lastHandledCmdSeq: this.lastHandledCmdSeq,
      lastHandledCmdAction: this.lastHandledCmdAction,
      lastCommandReceipts: Array.isArray(this.recentCommandReceipts) ? this.recentCommandReceipts.slice() : [],
      extensionAlive: false,
      destroyResult: VpnDestroyResult.SUCCEEDED,
      lastErrorCode: 0,
      lastErrorMessage: '',
      networkEpoch: effectiveNetEpoch,
      recoverySummary: this.buildRecoverySummary(),
      updatedAtMs: Date.now(),
      note: note
    };
  }

  // A missing start identity cannot be recovered by sampling an arbitrary session.
  // With a valid identity, try one more read before rejecting a missing snapshot.
  // Local telemetry trouble is not evidence against a remote node.
  // After a final failure or a refused authorization this process stays alive until the user acts, often for a whole
  // night. The recovery executor then refuses every further step until a new start, so the node configuration and the
  // network, screen, power and thermal observers have no reader left: each event would only wake the process to write a
  // log line. A core that still runs keeps all of them, and so does any session that can still be recovered (paused
  // offline, automatic reconnect switched off, a failed first setup). The command watcher stays for stop and consent.
  private releaseEndedSession(gen: number): void {
    if (this.destroying || gen !== this.activeGeneration || this.coreRunning || this.recoveryExecutor === null) {
      return;
    }
    const stats: GradedRecoveryStats = this.recoveryExecutor.getStats();
    if (stats.episodeStage !== 'TERMINAL_FAILURE' && stats.authorizationValid) {
      return;
    }
    this.activeSingBoxConfigJson = '';
    this.cancelScreenOffIdleCooldown();
    this.keepTraffic?.follow();
    this.unregisterPowerAndThermalObservers();
    this.unregisterNetworkObserver();
  }

  private rejectUnconfirmedCoreStart(gen: number): void {
    this.endSessionForUser(gen, 'ERR_CORE_STATUS_UNAVAILABLE', '无法确认本次连接状态，已停止连接。请重新连接。');
  }

  // Ends the session for good: the core is stopped, our own VPN handle is released once and only the user can
  // connect again. Neither the core nor the tunnel is restarted from here.
  private endSessionForUser(gen: number, code: string, note: string): void {
    if (this.destroying || gen !== this.activeGeneration || !this.coreRunning) {
      return;
    }
    const conn: vpnExtension.VpnConnection | null = this.vpnConnection;
    const requestId: string = this.activeRequestId;
    const prevFd: number = this.currentTunFd;
    this.cancelScreenOffIdleCooldown();
    NativeCoreAdapter.stopCore();
    this.coreRunning = false;
    this.keepTraffic?.follow();
    this.currentTunFd = -1;
    this.lastCoreMetrics = null;
    if (conn !== null) {
      // Keep the handle until the shared destroy resolves so onDestroy can join it.
      this.destroyConnectionOnce(conn).then((result: SharedDestroyOutcome) => {
        if (this.activeGeneration !== gen || this.activeRequestId !== requestId || this.destroying ||
            this.vpnConnection !== conn || this.coreRunning) {
          return;
        }
        if (result.ok) {
          this.vpnConnection = null;
        } else {
          this.recordEvent('vpn', 'error', result.errorCode, 'VPN cleanup was not confirmed after startup failure');
        }
      });
    }
    if (this.destroying || gen !== this.activeGeneration || this.activeRequestId !== requestId) {
      return;
    }
    if (this.recoveryExecutor !== null && this.autoReconnectEnabled) {
      this.recoveryExecutor.reportFault(gen, `no_status:${gen}:${this.expectedCoreSessionId}`, code, note);
      if (this.recoveryExecutor.getStats().episodeStage === 'TERMINAL_FAILURE') {
        return;
      }
    }
    const failed: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.ERROR, Stage1ProbePhase.ERROR, ConnectionState.FAILED, true);
    failed.lastErrorCode = -2006;
    this.pendingTerminalCleanup = conn;
    failed.destroyResult = conn !== null ? VpnDestroyResult.PENDING : VpnDestroyResult.NONE;
    failed.previousTunFd = prevFd;
    failed.coreErrorCode = code;
    failed.lastErrorMessage = note;
    failed.note = note;
    this.saveExtensionSnapshot(failed, true);
    this.publishStateEvent(VPN_EVENT_CODE_ERROR, note);
  }

  // Reuse the validated sample and its timestamp. Reading the core again here
  // could accidentally move the baseline past the first new packets.
  private capturePostRecoveryBaseline(raw: CoreRuntimeMetricsSnapshot, networkEpoch: number, now: number): void {
    this.recoveryBaselineSessionId = raw.sessionId;
    this.recoveryBaselineNetworkEpoch = networkEpoch;
    this.recoveryBaselineCapturedAtMs = now;
    this.recoveryBaselineRxBytes = raw.tunRxBytes ?? 0;
    this.recoveryBaselineTxBytes = raw.tunTxBytes ?? 0;
    this.recoveryBaselineRxPackets = raw.tunRxPackets ?? 0;
    this.recoveryBaselineTxPackets = raw.tunTxPackets ?? 0;
    this.recoveryBaselineProtectSuccess = raw.protectSuccess;
    this.recoveryBaselineProtectFailure = raw.protectFailure;
    this.recoveryBaselineCaptured = true;
  }

  private captureAndPersistCoreMetrics(
    triggerReason: string,
    preSampledRaw?: CoreRuntimeMetricsSnapshot | null,
    forceSnapshotWrite: boolean = false
  ): boolean {
    if (!this.coreRunning || this.destroying || this.currentTunFd < 0) {
      return false;
    }
    const raw: CoreRuntimeMetricsSnapshot | null = preSampledRaw !== undefined && preSampledRaw !== null
      ? preSampledRaw
      : NativeCoreAdapter.getCoreMetrics();
    if (raw === null || (this.expectedCoreSessionId > 0 && raw.sessionId !== this.expectedCoreSessionId)) {
      return false;
    }
    // Accept explicit errors immediately, but partial telemetry cannot attest to a live session.
    if (this.expectedCoreSessionId > 0 && raw.running !== false && raw.tunChannelAlive !== false &&
        (raw.running !== true || raw.tunChannelAlive !== true)) {
      return false;
    }
    if (raw.previousCrash !== undefined && this.previousCrashReported !== true) {
      this.previousCrashReported = true;
      if (PREVIOUS_CRASH_FORMAT.test(raw.previousCrash)) {
        this.recordEvent('vpn', 'error', 0, `[ext] the previous VPN process ended in a core crash: ${raw.previousCrash}`);
      }
    }
    const now: number = Date.now();
    const curRx: number = raw.tunRxBytes ?? 0;
    const curTx: number = raw.tunTxBytes ?? 0;
    const coalescerEpoch: number = this.netCoalescer.getStats().networkEpoch;
    const curNetEpoch: number = coalescerEpoch > 0
      ? coalescerEpoch
      : (this.recoveryExecutor !== null ? this.recoveryExecutor.getStats().activeNetworkEpoch : 1);
    // Never subtract cumulative counters across core restarts or TUN rebuilds (sessionId epoch change).
    if (this.prevObservedCoreSessionId > 0 && raw.sessionId > 0 && raw.sessionId !== this.prevObservedCoreSessionId) {
      this.prevObservedCoreSessionId = raw.sessionId;
      this.prevObservedRxBytes = curRx;
      this.prevObservedTxBytes = curTx;
      this.lastTrafficActiveAtMs = 0;
    } else {
      // A metrics request must use the same transfer threshold as an idle check.
      if (this.isPhysicalNetAvailable !== false && (curRx > this.prevObservedRxBytes || curTx > this.prevObservedTxBytes) &&
        (this.lastScreenActive !== false || PowerPolicyEngine.evaluateTrafficActivity(
          curRx, curTx, this.prevObservedRxBytes, this.prevObservedTxBytes, 0, now, false, this.coreRunning,
          0, undefined, false, false, this.prevObservedAtMs >= 0 ? now - this.prevObservedAtMs : 0
        ).bytesMoved)) {
        this.lastTrafficActiveAtMs = now;
      }
      this.prevObservedRxBytes = curRx;
      this.prevObservedTxBytes = curTx;
      if (raw.sessionId > 0) {
        this.prevObservedCoreSessionId = raw.sessionId;
      }
    }
    this.prevObservedAtMs = now;
    if (this.recoveryExecutor !== null && raw.sessionId > 0) {
      this.recoveryExecutor.setCoreSessionId(raw.sessionId);
    }

    const tunAlive: boolean = raw.tunChannelAlive !== false;
    const coreActuallyRunning: boolean = raw.running === true && tunAlive;

    // Close an awaiting fault episode ONLY when genuine fresh same-session, same-network-epoch,
    // post-recovery bidirectional proxied traffic has flowed through TUN + protected upstream sockets.
    if (
      coreActuallyRunning &&
      this.isPhysicalNetAvailable &&
      this.recoveryExecutor !== null &&
      raw.sessionId > 0
    ) {
      const recStats: GradedRecoveryStats = this.recoveryExecutor.getStats();
      if (recStats.episodeStage === 'AWAITING_VERIFICATION') {
        const baselineStale: boolean = !this.recoveryBaselineCaptured ||
          raw.sessionId !== this.recoveryBaselineSessionId ||
          this.recoveryBaselineNetworkEpoch !== curNetEpoch ||
          (recStats.lastRecoveryCompletedAtMs > 0 && this.recoveryBaselineCapturedAtMs < recStats.lastRecoveryCompletedAtMs);
        if (baselineStale) {
          this.capturePostRecoveryBaseline(raw, curNetEpoch, now);
        } else {
          const curRxPkt: number = raw.tunRxPackets ?? 0;
          const curTxPkt: number = raw.tunTxPackets ?? 0;
          const rxDelta: number = curRx >= this.recoveryBaselineRxBytes ? curRx - this.recoveryBaselineRxBytes : 0;
          const txDelta: number = curTx >= this.recoveryBaselineTxBytes ? curTx - this.recoveryBaselineTxBytes : 0;
          const rxPktDelta: number = curRxPkt >= this.recoveryBaselineRxPackets ? curRxPkt - this.recoveryBaselineRxPackets : 0;
          const txPktDelta: number = curTxPkt >= this.recoveryBaselineTxPackets ? curTxPkt - this.recoveryBaselineTxPackets : 0;
          const protOkDelta: number = raw.protectSuccess >= this.recoveryBaselineProtectSuccess
            ? raw.protectSuccess - this.recoveryBaselineProtectSuccess
            : 0;
          const protFailDelta: number = raw.protectFailure >= this.recoveryBaselineProtectFailure
            ? raw.protectFailure - this.recoveryBaselineProtectFailure
            : 0;
          if (
            rxDelta >= 256 &&
            txDelta >= 128 &&
            rxPktDelta >= 2 &&
            txPktDelta >= 2 &&
            protOkDelta > 0 &&
            protFailDelta === 0
          ) {
            const confirmed: boolean = this.recoveryExecutor.confirmBusinessRecovery({
              generation: this.activeGeneration,
              coreRunning: true,
              tunChannelAlive: true,
              networkAvailable: true,
              freshBidirectionalTraffic: true,
              verifiedEndToEnd: false,
              usedDirectFallback: false,
              verifiedAtMs: now,
              baselineCapturedAtMs: this.recoveryBaselineCapturedAtMs,
              networkEpoch: curNetEpoch,
              episodeId: recStats.episodeId,
              actionId: recStats.lastCompletedActionId,
              coreSessionId: raw.sessionId
            });
            if (confirmed) {
              this.recoveryBaselineCaptured = false;
              this.recordEvent(
                'vpn',
                'info',
                0,
                `[ext] GradedRecovery business_recovery_confirmed (ep=${recStats.episodeId}, act=${recStats.lastCompletedActionId}, sess=${raw.sessionId}, netEpoch=${curNetEpoch}, +rx=${rxDelta}B, +tx=${txDelta}B, +prot=${protOkDelta})`
              );
            }
          }
        }
      }
    }

    // Only an acknowledged locked-transfer command may finish the current
    // cooldown. Power-save and thermal constraints remain in force while idle.
    if (coreActuallyRunning && !this.lastScreenActive && raw.effectivePowerMode === 'screen_off' &&
      (this.lastEffectivePowerCommand === 'screen_off_active' || this.lastEffectivePowerCommand === 'screen_off_active:nofree')) {
      if (this.lastPowerScenario === 'SCREEN_OFF_ACTIVE_TRAFFIC') {
        this.lastPowerScenario = 'SCREEN_OFF_IDLE';
      }
      // A deferred sample can include bytes from before the native quiet window.
      this.lastTrafficActiveAtMs = 0;
      this.screenOffCooldownStep = 0;
      this.lastEffectivePowerCommand = this.allowFreeOsMemoryOnDrop ? 'screen_off' : 'screen_off:nofree';
      this.cancelScreenOffIdleCooldown();
      if (this.bridge !== null) {
        this.bridge.setLogFlushIntervalMs(60000);
      }
    }

    const metrics: ExtensionCoreMetrics = {
      sessionId: raw.sessionId,
      toolchainPatchId: raw.toolchainPatchId,
      running: coreActuallyRunning,
      tunChannelAlive: tunAlive,
      uptimeMs: raw.uptimeMs,
      tunInterface: raw.tunInterface ?? 'linkflow-fd',
      tunRxBytes: curRx,
      tunTxBytes: curTx,
      tunRxPackets: raw.tunRxPackets ?? 0,
      tunTxPackets: raw.tunTxPackets ?? 0,
      tunRxErrors: raw.tunRxErrors ?? 0,
      tunTxErrors: raw.tunTxErrors ?? 0,
      tunRxDrops: raw.tunRxDrops ?? 0,
      tunTxDrops: raw.tunTxDrops ?? 0,
      activeConnections: raw.activeConnections ?? 0,
      connectionLifecycle: raw.connectionLifecycle,
      startCount: raw.startCount,
      startFailureCount: raw.startFailureCount,
      stopCount: raw.stopCount,
      protectSuccess: raw.protectSuccess,
      protectFailure: raw.protectFailure,
      heapAllocBytes: raw.heapAllocBytes,
      heapSysBytes: raw.heapSysBytes,
      processRssBytes: raw.processRssBytes ?? 0,
      processMemory: raw.processMemory,
      oomScoreAdj: raw.oomScoreAdj,
      heldByClient: this.heldByClient,
      clientChangedAtMs: this.clientChangedAtMs,
      numGoroutine: raw.numGoroutine,
      numGc: raw.numGc,
      numForcedGc: raw.numForcedGc ?? 0,
      gcPauseTotalNs: raw.gcPauseTotalNs ?? 0,
      gcCpuFraction: raw.gcCpuFraction ?? 0,
      forcedFreeOsCount: raw.forcedFreeOsCount ?? 0,
      freeOsDebouncedCount: raw.freeOsDebouncedCount ?? 0,
      effectivePowerMode: raw.effectivePowerMode ?? this.lastEffectivePowerCommand,
      baseMemLimitMb: raw.baseMemLimitMb ?? this.activeMemLimitMb,
      memLimitMb: raw.memLimitMb,
      effectiveGoGc: raw.effectiveGoGc ?? 50,
      powerScenario: this.lastPowerScenario,
      thermalLevel: this.lastThermalLevel,
      openFdCount: raw.openFdCount ?? -1,
      fdBreakdown: raw.fdBreakdown,
      rawNetworkEvents: raw.rawNetworkEvents ?? 0,
      networkSwitches: raw.networkSwitches ?? 0,
      coreResetCount: raw.coreResetCount ?? 0,
      routerResetCount: raw.routerResetCount ?? 0,
      interfaceResetCount: raw.interfaceResetCount ?? 0,
      interfaceRefreshCount: raw.interfaceRefreshCount ?? 0,
      interfaceEnumCount: raw.interfaceEnumCount ?? 0,
      interfaceAddrQueryCount: raw.interfaceAddrQueryCount ?? 0,
      interfaceRefreshSkipped: raw.interfaceRefreshSkipped ?? 0,
      lastInterfaceCount: raw.lastInterfaceCount ?? 0,
      offlineDialAborts: raw.offlineDialAborts ?? 0,
      lastErrorCode: raw.lastErrorCode,
      sampledAtMs: now
    };
    if (this.memoryWarnings !== null && this.memoryWarnings !== undefined) {
      metrics.memoryWarnings = this.memoryWarnings;
    }
    const traffic: KeepTrafficReport | undefined = this.keepTraffic?.report();
    if (traffic !== undefined && traffic.runs > 0) {
      metrics.keepTraffic = traffic;
    }
    if (raw.memoryRelief !== undefined) {
      metrics.memoryRelief = raw.memoryRelief;
    }
    if (coreActuallyRunning && raw.nodeFailover !== undefined) {
      metrics.nodeFailover = raw.nodeFailover;
    }
    if (coreActuallyRunning && raw.routingDecisions !== undefined) {
      metrics.routingDecisions = raw.routingDecisions;
    }
    this.lastCoreMetrics = metrics;
    this.metricsSampleSeq = (this.metricsSampleSeq ?? 0) + 1;

    if (!coreActuallyRunning && raw.lastExitCause !== undefined &&
        TUN_REMOVED_CAUSES.indexOf(raw.lastExitCause) >= 0) {
      this.recordEvent('vpn', 'error', -2006, `[ext] tunnel removed by the system (cause=${raw.lastExitCause})`);
      this.endSessionForUser(this.activeGeneration, 'ERR_TUN_REMOVED',
        '系统已收回 VPN 隧道，LinkFlow 没有自动重连。请确认后重新连接。');
      return false;
    }
    if (!coreActuallyRunning) {
      if (this.screenOffIdleTimerId >= 0) {
        this.cancelScreenOffIdleCooldown(true);
      }
      this.coreRunning = false;
      const errCode: string = raw.lastErrorCode !== undefined && raw.lastErrorCode.length > 0
        ? raw.lastErrorCode
        : 'ERR_TUN_IO_EXITED';
      const errNote: string = `Detected unexpected core/TUN channel exit (${errCode}).`;
      const deadSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        Stage1ProbePhase.ERROR,
        ConnectionState.RETRYING,
        true
      );
      deadSnap.tunFd = this.currentTunFd;
      deadSnap.dataPlaneAttached = false;
      deadSnap.coreRunning = false;
      deadSnap.coreErrorCode = errCode;
      deadSnap.lastErrorCode = -2006;
      deadSnap.lastErrorMessage = errNote;
      deadSnap.coreMetrics = metrics;
      deadSnap.note = errNote;
      this.recordEvent('vpn', 'error', -2006, `[ext] ${errNote}`);
      if (this.recoveryExecutor !== null && this.autoReconnectEnabled !== false) {
        this.recoveryExecutor.reportFault(
          this.activeGeneration,
          `tun_exit:${raw.sessionId}:${errCode}`,
          errCode,
          errNote,
          'LEVEL_2_CORE_RESTART'
        );
        // A terminal handler already persisted and announced the definitive result.
        // The L3 owner also reports its own outcome as the rebuild unwinds.
        const stage: string = this.recoveryExecutor.getStats().episodeStage;
        if (stage === 'TERMINAL_FAILURE' || (stage === 'RECOVERY_IN_FLIGHT' &&
            this.rebuildingTunnel && this.activeRebuildOpId > 0)) {
          return false;
        }
        deadSnap.recoverySummary = this.buildRecoverySummary();
      }
      this.saveExtensionSnapshot(deadSnap);
      this.publishStateEvent(VPN_EVENT_CODE_ERROR, errNote);
      return false;
    }

    // Never let a metrics sync overwrite an active L4 TERMINAL_FAILURE snapshot with ACTIVE / CONNECTED!
    const inTerminalL4: boolean = this.recoveryExecutor !== null &&
      this.recoveryExecutor.getStats().episodeStage === 'TERMINAL_FAILURE';
    if (inTerminalL4) {
      if (typeof this.persistReceiptsSnapshotWhenNotRunning === 'function') {
        this.persistReceiptsSnapshotWhenNotRunning(triggerReason);
      }
      return false;
    }

    const snap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.ACTIVE,
      Stage1ProbePhase.TUN_PROBE_ACTIVE,
      this.currentDryRun ? ConnectionState.DISCONNECTED : ConnectionState.CONNECTED,
      true
    );
    snap.tunFd = this.currentTunFd;
    snap.dataPlaneAttached = true;
    snap.coreRunning = true;
    snap.coreMetrics = metrics;
    snap.note = triggerReason;
    const saved: boolean = this.saveExtensionSnapshot(snap, forceSnapshotWrite);
    if (saved && triggerReason === 'ui_sync_metrics') {
      this.publishStateEvent(VPN_EVENT_CODE_RUNNING, `metrics_synced:${this.metricsSampleSeq}`);
    }
    return saved;
  }

  // UI STOP is durable before onDestroy is delivered. Read it only at a
  // recovery boundary. An old extension must never act on a new request.
  private recoveryIntentMatches(gen: number): boolean {
    if (gen !== this.activeGeneration || this.destroying || this.bridge === null) {
      return false;
    }
    const ui: UiVpnControlState = this.bridge.loadUiControlState();
    if (ui.generation === gen && ui.requestId === this.activeRequestId &&
        ui.desiredAction === DesiredVpnAction.START && ui.authorizationGranted !== false) {
      return true;
    }
    if (this.recoveryExecutor !== null) {
      if (ui.authorizationGranted === false) {
        this.recoveryExecutor.onAuthorizationRevoked();
      } else {
        this.recoveryExecutor.onUserManualStop();
      }
    }
    return false;
  }

  // Called once on transition, or on an explicit foreground status request.
  // Do not keep a periodic timer, refresh old metrics or claim a working tunnel.
  private persistPausedRebuild(gen: number, operationId: number, notify: boolean): void {
    if (operationId <= 0 || gen !== this.activeGeneration || this.destroying || this.currentTunFd >= 0 ||
        this.coreRunning || !this.autoReconnectEnabled || this.bridge === null || this.recoveryExecutor === null ||
        !PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant)) {
      return;
    }
    const stats: GradedRecoveryStats = this.recoveryExecutor.getStats();
    const draining: boolean = !notify && stats.episodeStage === 'RECOVERY_SCHEDULED' &&
      stats.networkAvailable && this.rebuildingTunnel && this.activeRebuildOpId === operationId;
    if (stats.generation !== gen || !stats.userDesiresConnected || !stats.authorizationValid ||
        (stats.episodeStage !== 'OFFLINE_PAUSED' && !draining) || !stats.hasActiveFault || !stats.autoReconnectEnabled) {
      return;
    }
    if (!this.recoveryIntentMatches(gen)) {
      return;
    }
    const prev: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (prev.generation !== gen || prev.requestId !== this.activeRequestId || !prev.extensionAlive ||
        prev.lifecycleState !== ExtensionLifecycleState.ERROR || prev.lastErrorCode !== 0 ||
        prev.connectionStateMirror !== ConnectionState.RETRYING ||
        (prev.rebuildMarker?.operationId !== operationId &&
         prev.recoverySummary?.pausedRebuildOperationId !== operationId)) {
      return;
    }
    this.pausedOfflineRebuildId = operationId;
    const paused: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.ERROR, Stage1ProbePhase.ERROR, ConnectionState.RETRYING, true);
    paused.coreMetrics = undefined;
    paused.rebuildMarker = undefined;
    paused.previousTunFd = prev.previousTunFd;
    if (draining) {
      // The network returned before the expired OS call left. The executor
      // bounds this wait. Only the original pause may issue the marker once.
      if (prev.recoverySummary?.pausedRebuildOperationId !== operationId || prev.rebuildMarker !== undefined) {
        return;
      }
      const startedAt: number = Date.now();
      paused.rebuildMarker = {
        generation: gen, operationId: operationId, startedAtMs: startedAt,
        deadlineAtMs: startedAt + TUNNEL_REBUILD_MARKER_TTL_MS
      };
      paused.note = '网络已恢复，正在等待旧隧道释放。';
    } else {
      paused.note = '网络不可用，等待恢复。';
    }
    if (this.bridge.saveExtensionSnapshot(paused, true) && notify) {
      this.publishStateEvent(VPN_EVENT_CODE_RECOVERY, paused.note);
    }
  }

  private ensureRecoveryExecutor(): void {
    if (this.recoveryExecutor !== null) {
      return;
    }
    this.recoveryExecutor = new GradedRecoveryExecutor({
      resetOutbound: (reason: string, gen: number): boolean => {
        if (this.destroying || gen !== this.activeGeneration || !this.coreRunning ||
            !PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant)) {
          return false;
        }
        // A scheduled recovery reset must respect a disabled preference even if the watcher is late.
        if (typeof this.syncRuntimePreferencesFromBridge === 'function') {
          this.syncRuntimePreferencesFromBridge('before_l1_outbound_reset', false);
        }
        if (this.autoReconnectEnabled === false || !this.recoveryIntentMatches(gen)) {
          return false;
        }
        const activeNetId: number = this.netCoalescer.getStats().activePhysicalNetId;
        const res: NativeCoreActionResult = NativeCoreAdapter.notifyNetworkChange('RESET', activeNetId, true);
        this.recordEvent(
          'vpn',
          res.ok ? 'info' : 'warn',
          0,
          `[ext] GradedRecovery L1 outbound reset ok=${res.ok} reason=${reason}`
        );
        if (res.ok) {
          this.publishStateEvent(VPN_EVENT_CODE_RECOVERY, `L1 outbound reset ok (${reason})`);
        }
        return res.ok;
      },
      restartCore: (reason: string, gen: number): boolean => {
        if (
          this.destroying ||
          !PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant) ||
          gen !== this.activeGeneration ||
          this.currentTunFd < 0 ||
          this.activeSingBoxConfigJson.length === 0
        ) {
          return false;
        }
        // A newer preference may have reached disk during backoff before the watcher fires.
        if (typeof this.syncRuntimePreferencesFromBridge === 'function') {
          this.syncRuntimePreferencesFromBridge('before_l2_core_restart', false);
        }
        if (this.autoReconnectEnabled === false || !this.recoveryIntentMatches(gen)) {
          return false;
        }
        if (this.screenOffIdleTimerId >= 0) {
          this.cancelScreenOffIdleCooldown(true);
        }
        NativeCoreAdapter.stopCore();
        this.coreRunning = false;
        const workDir: string = `${this.context.filesDir}/singbox_work`;
        const cacheDir: string = `${this.context.cacheDir}/singbox_cache`;
        const startRes: NativeCoreActionResult = NativeCoreAdapter.startCore(
          this.currentTunFd,
          this.activeSingBoxConfigJson,
          workDir,
          cacheDir,
          this.activeMemLimitMb
        );
        this.coreRunning = startRes.ok && startRes.running;
        this.shareNetworkResolvers(true);
        this.lastCoreMetrics = null;
        if (this.coreRunning && (!Number.isSafeInteger(startRes.sessionId) || startRes.sessionId <= 0)) {
          this.expectedCoreSessionId = 0;
          this.rejectUnconfirmedCoreStart(gen);
          return false;
        }
        this.expectedCoreSessionId = startRes.sessionId;
        this.recordEvent(
          'vpn',
          this.coreRunning ? 'info' : 'warn',
          0,
          `[ext] GradedRecovery L2 core hot-restart (reuse tunFd=${this.currentTunFd}) ok=${this.coreRunning} err=${startRes.errorCode} reason=${reason}`
        );
        if (this.coreRunning) {
          let confirmed: boolean = this.reevaluateExtensionPowerPolicy('core_restarted', 0, 'core_restarted');
          if (!confirmed && this.coreRunning && !this.destroying && gen === this.activeGeneration) {
            confirmed = this.captureAndPersistCoreMetrics('core_restarted', undefined, true);
          }
          if (!this.coreRunning || this.destroying || gen !== this.activeGeneration) {
            return false;
          }
          if (!confirmed) {
            this.rejectUnconfirmedCoreStart(gen);
            return false;
          }
          this.keepTraffic?.follow();
          this.publishStateEvent(VPN_EVENT_CODE_RECOVERY, `L2 core hot-restart ok (${reason})`);
        }
        return this.coreRunning;
      },
      rebuildTunnel: (reason: string, gen: number, operationId?: number): boolean => {
        if (
          this.destroying ||
          !PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant) ||
          this.rebuildingTunnel ||
          gen !== this.activeGeneration ||
          this.activeWant === null ||
          this.activeRequest === null
        ) {
          return false;
        }
        // Recheck before persisting an L3 marker or tearing down the running tunnel.
        if (typeof this.syncRuntimePreferencesFromBridge === 'function') {
          this.syncRuntimePreferencesFromBridge('before_l3_tunnel_rebuild', false);
        }
        if (this.autoReconnectEnabled === false || !this.recoveryIntentMatches(gen)) {
          return false;
        }
        const opId: number = operationId ?? 0;
        this.recordEvent('vpn', 'warn', 0, `[ext] GradedRecovery L3 bounded TUN rebuild started opId=${opId} reason=${reason}`);
        this.publishStateEvent(VPN_EVENT_CODE_RECOVERY, `L3 bounded TUN rebuild (${reason})`);
        void this.rebuildTunnelForRecovery(reason, gen, opId);
        return true;
      },
      onRebuildPausedOffline: (gen: number, operationId: number): void => {
        if (this.bridge !== null) {
          this.persistPausedRebuild(gen, operationId, true);
        }
      },
      onRecoveryActionCompleted: (tier: string, actionId: number, gen: number): void => {
        if (this.destroying || gen !== this.activeGeneration || !this.coreRunning) {
          return;
        }
        // The next same-session sample establishes the verification baseline.
        // It cannot double as proof of a successful request.
        this.recoveryBaselineCaptured = false;
        this.captureAndPersistCoreMetrics(`recovery_completed:${tier}:act=${actionId}`);
      },
      onTerminalFailure: (errorCode: string, reason: string, gen: number): void => {
        if (this.destroying || gen !== this.activeGeneration) {
          return;
        }
        // Immediately invalidate any in-flight L3 opId so late destroy/create resolutions never start core or write ACTIVE.
        const pendingRebuildHandle: boolean = this.rebuildingTunnel && this.activeRebuildOpId > 0 &&
          this.currentTunFd < 0 && !this.coreRunning;
        this.activeRebuildOpId = 0;
        this.rebuildingTunnel = false;
        this.activeRebuildMarker = null;
        // A late deadline must not turn a persisted user STOP into a fault.
        if (this.bridge !== null && typeof this.bridge.loadUiControlState === 'function' &&
            !this.recoveryIntentMatches(gen)) {
          return;
        }
        this.recordEvent('vpn', 'error', -2005, `[ext] GradedRecovery L4 terminal failure [${errorCode}]: ${reason}`);
        const failSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ERROR,
          Stage1ProbePhase.ERROR,
          ConnectionState.FAILED,
          true
        );
        failSnap.tunFd = this.currentTunFd;
        failSnap.coreRunning = this.coreRunning;
        failSnap.dataPlaneAttached = this.coreRunning && this.currentTunFd >= 0;
        failSnap.lastErrorCode = -2005;
        failSnap.coreErrorCode = errorCode;
        if (errorCode === 'ERR_VPN_DESTROY_FAILED') {
          failSnap.destroyResult = VpnDestroyResult.FAILED;
        } else if ((errorCode === 'ERR_CORE_STATUS_UNAVAILABLE' || errorCode === 'ERR_TUN_REMOVED' || pendingRebuildHandle) &&
                   this.vpnConnection !== null) {
          this.pendingTerminalCleanup = this.vpnConnection;
          failSnap.destroyResult = VpnDestroyResult.PENDING;
        }
        failSnap.lastErrorMessage = reason;
        failSnap.note = reason;
        this.saveExtensionSnapshot(failSnap);
        this.publishStateEvent(VPN_EVENT_CODE_ERROR, reason);
        this.releaseEndedSession(gen);
      }
    });
  }

  private async rebuildTunnelForRecovery(reason: string, gen: number, operationId: number): Promise<void> {
    if (
      this.destroying ||
      this.rebuildingTunnel ||
      gen !== this.activeGeneration ||
      this.activeWant === null ||
      this.activeRequest === null
    ) {
      if (this.recoveryExecutor !== null) {
        this.recoveryExecutor.onTunnelRebuildOutcome(gen, false, `${reason}:aborted_pre_start`, operationId);
      }
      return;
    }
    this.rebuildingTunnel = true;
    this.pausedOfflineRebuildId = 0;
    this.activeRebuildOpId = operationId;
    const ownerRequestId: string = this.activeRequestId;
    let rebuiltOk: boolean = false;
    try {
      // Marker FIRST, teardown second: `pendingRebuildOpId` used to live only in memory, so a
      // foreground NO_VPN check landing between destroy() and the new create() callback pinned
      // this very generation to DESTROYED and every later ACTIVE write-back was rejected.
      if (!this.persistRebuildMarkerBeforeTeardown(gen, operationId, reason)) {
        this.recordEvent('vpn', 'warn', 0, `[ext] L3 rebuild opId=${operationId} aborted: rebuild marker could not be persisted (old tunnel kept)`);
        return;
      }
      if (this.screenOffIdleTimerId >= 0) {
        this.cancelScreenOffIdleCooldown(true);
      }
      if (this.coreRunning) {
        NativeCoreAdapter.stopCore();
        this.coreRunning = false;
      }
      const oldConn: vpnExtension.VpnConnection | null = this.vpnConnection;
      this.currentTunFd = -1;
      this.lastCoreMetrics = null;
      if (oldConn !== null) {
        // Keep the handle visible to onDestroy while the OS is releasing it.
        // Releasing this handle is a prerequisite for creating a replacement.
        let released: boolean = false;
        if (typeof this.destroyConnectionOnce === 'function') {
          const oldDestroy: SharedDestroyOutcome = await this.destroyConnectionOnce(oldConn);
          released = oldDestroy.ok;
          if (!oldDestroy.ok) {
            this.recordEvent(
              'vpn',
              'warn',
              oldDestroy.errorCode,
              `[ext] L3 old connection cleanup failed, code=${oldDestroy.errorCode}`
            );
          }
        } else {
          try {
            await oldConn.destroy();
            released = true;
          } catch (_destroyErr) {
            released = false;
          }
        }
        if (this.destroying || this.activeGeneration !== gen || this.activeRequestId !== ownerRequestId ||
            this.vpnConnection !== oldConn) {
          return;
        }
        if (this.activeRebuildOpId === operationId && !this.recoveryIntentMatches(gen)) {
          if (released) {
            this.vpnConnection = null;
          }
          return;
        }
        if (this.activeRebuildOpId === operationId) {
          this.syncRuntimePreferencesFromBridge('after_rebuild_release', false);
        }
        if (!released) {
          if (this.recoveryExecutor !== null && this.activeRebuildOpId === operationId &&
              this.recoveryIntentMatches(gen)) {
            this.recoveryExecutor.reportFault(gen, `destroy_failed:${gen}:${operationId}`,
              'ERR_VPN_DESTROY_FAILED', '旧连接未能释放，请检查系统 VPN 状态后再连接。');
          }
          return;
        }
        this.vpnConnection = null;
      }
      // If L3 45s timeout -> L4 or generation rollover happened while oldConn.destroy() was pending,
      // abort immediately WITHOUT creating a new handle, starting core, or writing ACTIVE!
      const stillActiveAfterDestroy: boolean = !this.destroying &&
        gen === this.activeGeneration &&
        this.activeRebuildOpId === operationId &&
        this.recoveryExecutor !== null &&
        this.recoveryExecutor.isTunnelRebuildOperationActive(gen, operationId);
      if (!stillActiveAfterDestroy || !this.recoveryIntentMatches(gen)) {
        this.recordEvent('vpn', 'warn', 0, `[ext] Expired L3 rebuild opId=${operationId} aborted after oldConn.destroy (gen=${gen})`);
        return;
      }
      await this.initializeProbeTunnel(this.activeWant, this.activeRequest, gen, operationId);
      const stillActiveAfterCreate: boolean = !this.destroying &&
        gen === this.activeGeneration &&
        this.activeRebuildOpId === operationId &&
        this.recoveryExecutor !== null &&
        this.recoveryExecutor.isTunnelRebuildOperationActive(gen, operationId);
      rebuiltOk = stillActiveAfterCreate && this.coreRunning && this.currentTunFd >= 0;
      this.recordEvent('vpn', rebuiltOk ? 'info' : 'warn', 0, `[ext] GradedRecovery L3 TUN rebuild finished opId=${operationId} ok=${rebuiltOk} reason=${reason}`);
    } finally {
      const stillOwner: boolean = this.activeGeneration === gen && this.activeRequestId === ownerRequestId;
      if (
        stillOwner &&
        this.activeRebuildMarker !== undefined &&
        this.activeRebuildMarker !== null &&
        this.activeRebuildMarker.operationId === operationId
      ) {
        this.activeRebuildMarker = null;
      }
      if (stillOwner && this.activeRebuildOpId === operationId) {
        this.activeRebuildOpId = 0;
        this.rebuildingTunnel = false;
        if (!rebuiltOk && typeof this.finishCancelledRebuild === 'function') {
          this.finishCancelledRebuild(gen, operationId);
        }
      }
      if (stillOwner && this.recoveryExecutor !== null) {
        this.recoveryExecutor.onTunnelRebuildOutcome(gen, rebuiltOk, reason, operationId);
        this.releaseEndedSession(gen);
      }
    }
  }

  // Disabling then re-enabling retry does not resurrect a cancelled operation.
  // Offline cancellation can also arrive after the OS call has already settled.
  private finishCancelledRebuild(gen: number, operationId: number): void {
    if (operationId <= 0 || this.destroying || this.rebuildingTunnel || this.activeGeneration !== gen ||
        this.coreRunning || this.currentTunFd >= 0 || this.bridge === null || this.recoveryExecutor === null ||
        !PrivacyConsent.isCurrent(this.context, this.activeRequest?.privacyGrant)) {
      return;
    }
    const st: GradedRecoveryStats = this.recoveryExecutor.getStats();
    if (st.generation !== gen || st.episodeStage !== 'IDLE' || st.hasActiveFault || !st.userDesiresConnected ||
        !st.authorizationValid || !this.recoveryIntentMatches(gen)) {
      return;
    }
    const prev: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (prev.generation !== gen || prev.requestId !== this.activeRequestId ||
        prev.lifecycleState !== ExtensionLifecycleState.ERROR || prev.lastErrorCode !== 0 ||
        prev.connectionStateMirror !== ConnectionState.RETRYING ||
        (prev.rebuildMarker?.operationId ?? prev.recoverySummary?.pausedRebuildOperationId) !== operationId) {
      return;
    }
    const cancelled: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.ERROR, Stage1ProbePhase.ERROR, ConnectionState.FAILED, true);
    cancelled.coreErrorCode = 'ERR_TUN_REBUILD_FAILED';
    cancelled.lastErrorMessage = '自动重连已取消，请重新连接。';
    cancelled.note = cancelled.lastErrorMessage;
    if (this.saveExtensionSnapshot(cancelled, true)) {
      this.pausedOfflineRebuildId = 0;
      this.publishStateEvent(VPN_EVENT_CODE_ERROR, cancelled.note);
    }
  }

  private hydrateHandledCommandsForSameGeneration(myGen: number): void {
    if (this.bridge === null || myGen <= 0) {
      return;
    }
    const existingSnap: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (existingSnap.generation !== myGen ||
        (existingSnap.requestId && this.activeRequestId && existingSnap.requestId !== this.activeRequestId)) {
      return;
    }
    const priorReceipts: Array<RuntimeCommandReceipt> = RuntimeCommandQueue.extractReceiptsFromSnapshot(existingSnap);
    if (priorReceipts.length === 0) {
      return;
    }
    this.recentCommandReceipts = priorReceipts.slice();
    const keys: Array<string> = RuntimeCommandQueue.buildHandledKeysFromReceipts(priorReceipts, myGen);
    for (let i = 0; i < keys.length; i++) {
      if (this.handledOneShotCmdKeys.indexOf(keys[i]) < 0) {
        this.recordOneShotCommandHandled(keys[i]);
      }
    }
    // Single-writer discipline: Extension NEVER writes ui_runtime_cmd_queue.json; UI reclaims
    // receipt-confirmed slots from persisted `lastCommandReceipts`.
  }

  private resolveInitialUserPreferences(request: VpnProbeRequest, myGen: number): void {
    const persisted: RuntimePreferenceSnapshot | null = this.bridge !== null
      ? this.bridge.loadRuntimePreferences()
      : null;
    const resolved: InitialPreferencesResolution = RuntimeCommandQueue.resolveInitialPreferences(
      request,
      persisted,
      myGen
    );
    this.userLowPowerHint = resolved.userLowPowerMode;
    this.activeMemLimitMb = resolved.userBaseMemLimitMb;
    this.autoReconnectEnabled = resolved.autoReconnectEnabled;
    this.allowBackgroundRun = resolved.allowBackgroundRun;
    this.allowFreeOsMemoryOnDrop = resolved.allowFreeOsMemoryOnDrop;
    this.uiVisibleHint = resolved.uiVisible;
    if (persisted?.keepTraffic === true || this.keepTrafficWanted) {
      this.wantKeepTraffic(persisted?.keepTraffic === true);
    }
    this.appliedPrefsRevision = resolved.appliedPrefsRevision;
    this.appliedPrefsUpdatedAtMs = resolved.source === 'persisted_newer' && persisted !== null
      ? persisted.updatedAtMs
      : (typeof request.createdAtMs === 'number' ? request.createdAtMs : 0);
    this.recordEvent(
      'power',
      'info',
      0,
      `[ext] InitialPrefs resolved source=${resolved.source} rev=${resolved.appliedPrefsRevision} gen=${myGen} ` +
      `lowPower=${this.userLowPowerHint} memMb=${this.activeMemLimitMb} autoReconnect=${this.autoReconnectEnabled}`
    );
  }

  private syncRuntimePreferencesFromBridge(triggerReason: string, reevaluateAndPersist: boolean): boolean {
    if (this.bridge === null || this.destroying) {
      return false;
    }
    const prefs: RuntimePreferenceSnapshot | null = this.bridge.loadRuntimePreferences();
    if (prefs === null || prefs === undefined) {
      return false;
    }
    if (prefs.generation > 0 && this.activeGeneration > 0 && prefs.generation !== this.activeGeneration) {
      return false;
    }
    if (prefs.prefsRevision <= this.appliedPrefsRevision) {
      return false;
    }

    const prevUiVisible: boolean = this.uiVisibleHint;
    const prevAutoReconnect: boolean = this.autoReconnectEnabled;
    const prevUserLowPower: boolean = this.userLowPowerHint;
    const prevMemMb: number = this.activeMemLimitMb;

    this.appliedPrefsRevision = prefs.prefsRevision;
    this.appliedPrefsUpdatedAtMs = prefs.updatedAtMs > 0 ? prefs.updatedAtMs : this.appliedPrefsUpdatedAtMs;
    this.userLowPowerHint = prefs.userLowPowerMode;
    this.activeMemLimitMb = prefs.userBaseMemLimitMb >= 24
      ? Math.round(prefs.userBaseMemLimitMb)
      : (this.userLowPowerHint ? 32 : 40);
    this.autoReconnectEnabled = prefs.autoReconnectEnabled;
    this.allowBackgroundRun = prefs.allowBackgroundRun;
    this.allowFreeOsMemoryOnDrop = prefs.allowFreeOsMemoryOnDrop;
    this.uiVisibleHint = prefs.uiVisible;
    if (prefs.failoverNodes !== undefined) {
      this.allowNodes(prefs.failoverNodes);
    }
    if (prefs.keepTraffic === true || this.keepTrafficWanted) {
      this.wantKeepTraffic(prefs.keepTraffic === true);
    }

    if (this.recoveryExecutor !== null && prevAutoReconnect !== this.autoReconnectEnabled) {
      this.recoveryExecutor.setAutoReconnectEnabled(this.autoReconnectEnabled);
      if (!this.autoReconnectEnabled && this.pausedOfflineRebuildId > 0) {
        this.finishCancelledRebuild(this.activeGeneration, this.pausedOfflineRebuildId);
      }
    }

    this.recordEvent(
      'power',
      'info',
      0,
      `[ext] RuntimePrefs applied rev=${prefs.prefsRevision} gen=${this.activeGeneration} ` +
      `lowPower=${this.userLowPowerHint} (was=${prevUserLowPower}) memMb=${this.activeMemLimitMb} (was=${prevMemMb}) ` +
      `autoReconnect=${this.autoReconnectEnabled} uiVisible=${this.uiVisibleHint} reason=${triggerReason}`
    );

    if (reevaluateAndPersist) {
      const resumedForeground: boolean = !prevUiVisible && this.uiVisibleHint;
      // The synchronous power sample can acknowledge this revision itself. Keep one
      // immediate fallback on transient native sampling or file-write failures.
      const prefsNote: string = `prefs_applied:rev=${prefs.prefsRevision}`;
      const saved: boolean = this.reevaluateExtensionPowerPolicy(
        resumedForeground ? 'ui_foreground_resume' : triggerReason, 0, prefsNote
      );
      if (this.coreRunning && !saved) {
        this.captureAndPersistCoreMetrics(prefsNote, undefined, true);
      }
    }
    return true;
  }

  /**
   * Tells the core about its nodes before it starts for a request. A connection the user starts begins with the node the
   * user selected, one that is carried on with the node it had come to. A restart within the session needs none of this: the
   * core remembers for as long as the process lives.
   */
  private sayNodes(request: VpnProbeRequest, node: string): void {
    this.allowedNodes = undefined;
    NativeCoreAdapter.notifyNetworkChange(node.length > 0 ? `NODES|=${node}` : 'NODES|*', 0, false);
    // The user may have changed the list since the request was written.
    const prefs: RuntimePreferenceSnapshot | null = this.bridge !== null ? this.bridge.loadRuntimePreferences() : null;
    const allowed: string | undefined = prefs !== null && prefs.generation === request.generation &&
      prefs.failoverNodes !== undefined ? prefs.failoverNodes : request.failoverNodes;
    if (allowed !== undefined) {
      this.allowNodes(allowed);
    }
  }

  /** The user may take a node back while the connection runs, and allow it again. */
  private allowNodes(nodes: string): void {
    if (nodes !== this.allowedNodes) {
      this.allowedNodes = NativeCoreAdapter.notifyNetworkChange(`NODES|${nodes}`, 0, false).ok ? nodes : undefined;
    }
  }

  private handleRuntimePreferenceUpdate(): void {
    this.syncRuntimePreferencesFromBridge('ui_runtime_prefs_watcher', true);
  }

  private recordOneShotCommandHandled(key: string): void {
    this.handledOneShotCmdKeys.push(key);
    while (this.handledOneShotCmdKeys.length > MAX_HANDLED_ONESHOT_KEYS) {
      this.handledOneShotCmdKeys.shift();
    }
  }

  private recordCommandReceipt(cmd: UiRuntimeCommand, outcome: 'accepted' | 'rejected', reason: string): void {
    this.recentCommandReceipts = RuntimeCommandQueue.appendReceipt(this.recentCommandReceipts, {
      seq: cmd.seq,
      uiInstanceId: cmd.uiInstanceId ?? '',
      generation: cmd.generation,
      action: cmd.action,
      outcome: outcome,
      reason: reason,
      handledAtMs: Date.now()
    });
  }

  private registerCommandWatcher(): void {
    this.unregisterCommandWatcher();
    if (this.bridge === null) {
      return;
    }
    const seq: number = this.commandWatcherSeq;
    const generation: number = this.activeGeneration;
    try {
      const watcher: fileIo.Watcher = fileIo.createWatcher(
        this.bridge.getBaseDir(),
        0x80 | 0x08 | 0x02 | 0x200, // MOVED_TO, CLOSE_WRITE, MODIFY and DELETE
        (ev: WatchEvent) => {
          if (this.destroying || seq !== this.commandWatcherSeq ||
            generation !== this.activeGeneration || ev.fileName === undefined) {
            return;
          }
          if (ev.fileName.endsWith(PrivacyConsent.FILE_NAME)) {
            // Reuse the existing watcher. No timer or per-packet disk I/O.
            this.stopOnRevocation();
            return;
          }
          if (ev.fileName.indexOf('ui_runtime_prefs.json') >= 0) {
            this.handleRuntimePreferenceUpdate();
          } else if (ev.fileName.indexOf('ui_runtime_cmd_queue.json') >= 0) {
            this.handleCriticalCommandQueue();
          } else if (ev.fileName.indexOf('ui_runtime_command.json') >= 0) {
            this.handleUiRuntimeCommand();
          }
        }
      );
      this.cmdWatcher = watcher;
      watcher.start();
    } catch (err) {
      this.unregisterCommandWatcher();
      const error: BusinessError = err as BusinessError;
      this.recordEvent('vpn', 'warn', error.code ?? -1, '[ext] registerCommandWatcher failed');
      return;
    }
    // A transient initial read failure must leave the watcher alive for
    // subsequent commands and privacy revocation events.
    try {
      this.handleCriticalCommandQueue();
    } catch (_err) {
      this.recordEvent('vpn', 'warn', -1, '[ext] initial command queue read failed');
    }
  }

  private unregisterCommandWatcher(): void {
    this.commandWatcherSeq += 1;
    if (this.cmdWatcher === null) {
      return;
    }
    try {
      this.cmdWatcher.stop();
    } catch (_err) {
      // ignore stop failure during teardown
    }
    this.cmdWatcher = null;
  }

  private buildReceiptFingerprint(): string {
    if (!Array.isArray(this.recentCommandReceipts) || this.recentCommandReceipts.length === 0) {
      return '0';
    }
    const last: RuntimeCommandReceipt = this.recentCommandReceipts[this.recentCommandReceipts.length - 1];
    return `${this.recentCommandReceipts.length}:${last.generation}:${last.uiInstanceId}:${last.seq}:${last.action}:${last.outcome}:${last.handledAtMs}`;
  }

  private persistReceiptsSnapshotWhenNotRunning(reason: string): void {
    if (this.bridge === null || this.destroying || this.activeGeneration <= 0) {
      return;
    }
    const existing: ExtensionRuntimeSnapshot | null = typeof this.bridge.loadExtensionSnapshot === 'function'
      ? this.bridge.loadExtensionSnapshot()
      : null;
    // An older session instance must NEVER overwrite a newer session's snapshot on disk.
    if (existing !== null && (existing.generation > this.activeGeneration ||
        (existing.generation === this.activeGeneration && existing.requestId && this.activeRequestId &&
         existing.requestId !== this.activeRequestId))) {
      return;
    }
    const latestReceipts: Array<RuntimeCommandReceipt> = Array.isArray(this.recentCommandReceipts)
      ? this.recentCommandReceipts.slice()
      : [];

    if (existing !== null && existing.generation === this.activeGeneration) {
      const existingHasError: boolean =
        existing.lifecycleState === ExtensionLifecycleState.ERROR ||
        existing.phase === Stage1ProbePhase.ERROR ||
        existing.phase === Stage1ProbePhase.AUTH_DENIED ||
        existing.connectionStateMirror === ConnectionState.FAILED ||
        existing.connectionStateMirror === ConnectionState.ACTION_REQUIRED ||
        existing.lastErrorCode !== 0 ||
        (existing.coreErrorCode !== undefined && existing.coreErrorCode.length > 0);
      const existingIsRetrying: boolean =
        existing.connectionStateMirror === ConnectionState.RETRYING ||
        existing.rebuildMarker !== undefined;
      const existingIsEnded: boolean =
        existing.lifecycleState === ExtensionLifecycleState.DESTROYED ||
        existing.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
        existing.connectionStateMirror === ConnectionState.DISCONNECTED;
      const existingCoreStopped: boolean = existing.coreRunning === false;

      if (existingHasError || existingIsRetrying || existingIsEnded || existingCoreStopped) {
        const preservedRecovery: ExtensionRecoverySummary | undefined =
          existing.recoverySummary !== undefined && existing.recoverySummary.episodeStage === 'TERMINAL_FAILURE'
            ? existing.recoverySummary
            : (typeof this.buildRecoverySummary === 'function'
              ? this.buildRecoverySummary()
              : existing.recoverySummary);
        const preservedSnap: ExtensionRuntimeSnapshot = {
          generation: existing.generation,
          requestId: existing.requestId,
          lifecycleState: existing.lifecycleState,
          phase: existing.phase,
          connectionStateMirror: existing.connectionStateMirror,
          dataPlaneAttached: false,
          coreRunning: false,
          tunFd: existing.tunFd,
          previousTunFd: existing.previousTunFd,
          tunMtu: existing.tunMtu,
          appliedAcceptIpv6: existing.appliedAcceptIpv6,
          ipv6CoverageState: existing.ipv6CoverageState,
          metricsSampleSeq: existing.metricsSampleSeq,
          protectProcessNetStatus: existing.protectProcessNetStatus,
          activeSplitMode: existing.activeSplitMode,
          appliedSplitCount: existing.appliedSplitCount,
          appliedTrustedApplications: Array.isArray(existing.appliedTrustedApplications)
            ? existing.appliedTrustedApplications.slice()
            : [],
          appliedScopeFingerprint: existing.appliedScopeFingerprint,
          appliedRoutingPolicy: existing.appliedRoutingPolicy,
          appliedScopeSummary: existing.appliedScopeSummary,
          appliedPrefsRevision: this.appliedPrefsRevision,
          appliedUserLowPowerMode: this.userLowPowerHint,
          appliedAutoReconnectEnabled: this.autoReconnectEnabled,
          lastHandledCmdSeq: this.lastHandledCmdSeq,
          lastHandledCmdAction: this.lastHandledCmdAction,
          lastCommandReceipts: latestReceipts,
          extensionAlive: existing.extensionAlive,
          destroyResult: existing.destroyResult,
          lastErrorCode: existing.lastErrorCode,
          coreErrorCode: existing.coreErrorCode,
          lastErrorMessage: existing.lastErrorMessage,
          networkEpoch: existing.networkEpoch,
          coreMetrics: existing.coreMetrics,
          recoverySummary: preservedRecovery,
          rebuildMarker: existing.rebuildMarker,
          // Keep existing timestamp on terminal ERROR/DESTROYED snapshots so UI does not re-trigger error stamps.
          updatedAtMs: (existingHasError || existingIsEnded) && existing.updatedAtMs > 0
            ? existing.updatedAtMs
            : Date.now(),
          note: existing.note.length > 0 ? existing.note : reason
        };
        this.saveExtensionSnapshot(preservedSnap, true);
        if (!existingIsEnded && typeof this.publishStateEvent === 'function') {
          this.publishStateEvent(
            existingHasError ? VPN_EVENT_CODE_ERROR : VPN_EVENT_CODE_RECOVERY,
            preservedSnap.note
          );
        }
        return;
      }
    }

    const summary: ExtensionRecoverySummary | undefined = typeof this.buildRecoverySummary === 'function'
      ? this.buildRecoverySummary()
      : undefined;
    const isTerminalL4: boolean = summary !== undefined && summary.episodeStage === 'TERMINAL_FAILURE';
    const isRecovering: boolean = this.rebuildingTunnel === true || (
      summary !== undefined && (
        summary.episodeStage === 'RECOVERY_SCHEDULED' ||
        summary.episodeStage === 'RECOVERY_IN_FLIGHT' ||
        summary.episodeStage === 'OFFLINE_PAUSED' ||
        summary.episodeStage === 'AWAITING_VERIFICATION'
      )
    );
    const lifecycle: ExtensionLifecycleState = (isTerminalL4 || isRecovering)
      ? ExtensionLifecycleState.ERROR
      : ExtensionLifecycleState.CREATED;
    const phase: Stage1ProbePhase = (isTerminalL4 || isRecovering)
      ? Stage1ProbePhase.ERROR
      : Stage1ProbePhase.REQUESTING_AUTH;
    const stateMirror: ConnectionState = isTerminalL4
      ? ConnectionState.FAILED
      : (isRecovering ? ConnectionState.RETRYING : ConnectionState.CONNECTING);
    const snap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(lifecycle, phase, stateMirror, true);
    snap.tunFd = this.currentTunFd;
    snap.coreRunning = false;
    snap.dataPlaneAttached = false;
    if (isTerminalL4) {
      snap.lastErrorCode = -2005;
      // No original failure snapshot survived. A receipt alone cannot justify starting a backup.
      snap.coreErrorCode = 'ERR_RECOVERY_CAUSE_UNKNOWN';
      snap.lastErrorMessage = summary !== undefined && summary.lastFailureReason.length > 0
        ? summary.lastFailureReason
        : reason;
    }
    snap.note = reason;
    this.saveExtensionSnapshot(snap, true);
    if (typeof this.publishStateEvent === 'function') {
      this.publishStateEvent(isTerminalL4 ? VPN_EVENT_CODE_ERROR : VPN_EVENT_CODE_RECOVERY, reason);
    }
  }

  private handleCriticalCommandQueue(): void {
    if (this.bridge === null || this.destroying) {
      return;
    }
    if (this.activeGeneration > 0 && typeof this.bridge.loadExtensionSnapshot === 'function') {
      const diskSnap: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
      if (diskSnap.generation > this.activeGeneration ||
          (diskSnap.generation === this.activeGeneration && diskSnap.requestId && this.activeRequestId &&
           diskSnap.requestId !== this.activeRequestId)) {
        return;
      }
    }
    this.syncRuntimePreferencesFromBridge('critical_queue_piggyback', true);
    const queueDoc: CriticalCommandQueueDocument = this.bridge.loadCriticalCommandQueue();
    if (queueDoc.entries.length === 0) {
      return;
    }
    if (this.activeGeneration > 0 && queueDoc.generation > this.activeGeneration) {
      return;
    }
    const receiptBefore: string = typeof this.buildReceiptFingerprint === 'function'
      ? this.buildReceiptFingerprint()
      : '';
    let processedAny: boolean = false;
    for (let i = 0; i < queueDoc.entries.length; i++) {
      if (this.processSingleUiRuntimeCommand(queueDoc.entries[i], true)) {
        processedAny = true;
      }
    }
    const receiptAfter: string = typeof this.buildReceiptFingerprint === 'function'
      ? this.buildReceiptFingerprint()
      : '';
    const receiptsChanged: boolean = receiptAfter !== receiptBefore;
    // Single-writer discipline: Extension NEVER writes ui_runtime_cmd_queue.json.
    // Extension persists canonical `lastCommandReceipts` in extension_snapshot.json so the
    // UI process (sole writer of ui_runtime_cmd_queue.json) can verify receipts & reclaim slots.
    if ((processedAny || receiptsChanged) && !this.destroying) {
      if (this.coreRunning) {
        this.captureAndPersistCoreMetrics('critical_queue_drained', undefined, true);
        if (receiptsChanged && typeof this.publishStateEvent === 'function') {
          this.publishStateEvent(VPN_EVENT_CODE_RECOVERY, 'critical_queue_receipts_updated');
        }
      } else if (receiptsChanged && typeof this.persistReceiptsSnapshotWhenNotRunning === 'function') {
        this.persistReceiptsSnapshotWhenNotRunning('critical_queue_receipts_updated');
      }
    }
  }

  private handleUiRuntimeCommand(): void {
    if (this.bridge === null || this.destroying) {
      return;
    }
    // Capture metrics before draining the FIFO. A write between these independent reads
    // cannot make a newer metrics request jump ahead of an earlier queued command.
    const cmd: UiRuntimeCommand | null = this.bridge.loadUiRuntimeCommand();
    if (typeof this.syncRuntimePreferencesFromBridge === 'function') {
      this.syncRuntimePreferencesFromBridge('cmd_piggyback', true);
    }
    if (typeof this.handleCriticalCommandQueue === 'function') {
      this.handleCriticalCommandQueue();
    }

    if (cmd === null || cmd === undefined) {
      return;
    }
    if (typeof this.processSingleUiRuntimeCommand === 'function') {
      this.processSingleUiRuntimeCommand(cmd, false);
      return;
    }
    if (cmd.generation !== this.activeGeneration || cmd.seq <= this.lastHandledCmdSeq) {
      return;
    }
    this.lastHandledCmdSeq = cmd.seq;
    this.lastHandledCmdAction = cmd.action;
    if (cmd.action === 'CONFIRM_BUSINESS_RECOVERY' && this.recoveryExecutor !== null) {
      const tunAlive: boolean = this.lastCoreMetrics !== null
        ? this.lastCoreMetrics.tunChannelAlive !== false
        : (this.coreRunning && this.currentTunFd >= 0);
      const sampleVerifiedAtMs: number = cmd.verifiedAtMs !== undefined && cmd.verifiedAtMs > 0
        ? cmd.verifiedAtMs
        : cmd.updatedAtMs;
      const confirmed: boolean = this.recoveryExecutor.confirmBusinessRecovery({
        generation: cmd.generation,
        coreRunning: this.coreRunning,
        tunChannelAlive: tunAlive,
        networkAvailable: this.isPhysicalNetAvailable,
        freshBidirectionalTraffic: true,
        verifiedEndToEnd: true,
        usedDirectFallback: false,
        verifiedAtMs: sampleVerifiedAtMs,
        baselineCapturedAtMs: cmd.baselineCapturedAtMs,
        networkEpoch: cmd.networkEpoch,
        episodeId: cmd.recoveryEpisodeId,
        actionId: cmd.recoveryActionId,
        coreSessionId: cmd.coreSessionId
      });
      if (confirmed) {
        this.recoveryBaselineCaptured = false;
      }
      if (this.coreRunning) {
        this.captureAndPersistCoreMetrics('confirm_business_recovery', undefined, true);
      }
    }
  }

  private processSingleUiRuntimeCommand(cmd: UiRuntimeCommand, isCriticalQueue: boolean): boolean {
    if (this.activeGeneration > 0 && cmd.generation > this.activeGeneration) {
      // Never let a dying older session reject or overwrite a newer session's command.
      return false;
    }
    // The two files can arrive in either order, including after a transient read failure.
    // Only another critical command can make a FIFO entry stale within the same UI.
    const critical: boolean = cmd.action !== 'SYNC_METRICS';
    const seqFloor: number = critical && this.lastHandledCmdAction === 'SYNC_METRICS'
      ? (this.lastCriticalCmdSeq ?? 0) : this.lastHandledCmdSeq;
    const evalRes: CommandEvaluationOutcome = RuntimeCommandQueue.evaluateCommand(
      cmd,
      this.activeGeneration,
      this.lastHandledUiInstanceId,
      seqFloor,
      this.lastHandledCmdUpdatedAtMs,
      this.handledOneShotCmdKeys,
      this.destroying
    );
    if (!evalRes.accepted) {
      // The UI can reclaim a stale, out-of-order command only after receiving a terminal receipt.
      // Never overwrite an earlier result or write the same rejection on every watcher event.
      if (isCriticalQueue && evalRes.reason !== 'rejected_duplicate_oneshot' &&
          RuntimeCommandQueue.findMatchingReceipt(this.recentCommandReceipts, cmd.generation,
            cmd.uiInstanceId ?? '', cmd.seq, cmd.action) === null) {
        this.recordCommandReceipt(cmd, 'rejected', evalRes.reason);
      }
      return false;
    }

    this.recordOneShotCommandHandled(evalRes.oneShotKey);
    const changedUi: boolean = evalRes.nextLastUiInstanceId !== this.lastHandledUiInstanceId;
    if (changedUi) {
      this.lastCriticalCmdSeq = 0;
      this.lastMetricsVisibilitySeq = 0;
    }
    if (critical) {
      this.lastCriticalCmdSeq = evalRes.nextLastSeq;
    }
    if (changedUi || evalRes.nextLastSeq > this.lastHandledCmdSeq) {
      this.lastHandledCmdSeq = evalRes.nextLastSeq;
      this.lastHandledCmdAction = cmd.action;
    }
    this.lastHandledUiInstanceId = evalRes.nextLastUiInstanceId;
    this.lastHandledCmdUpdatedAtMs = evalRes.nextLastUpdatedAtMs;

    if ((cmd.action === 'CONFIRM_BUSINESS_RECOVERY' || cmd.action === 'TRIGGER_GRADED_RECOVERY') &&
        this.recoveryExecutor === null) {
      this.recordCommandReceipt(cmd, 'rejected', 'recovery_executor_unavailable');
      return true;
    }
    if (cmd.action === 'UPDATE_AUTO_RECONNECT') {
      const appliedRev: number = typeof this.appliedPrefsRevision === 'number' ? this.appliedPrefsRevision : 0;
      const appliedTs: number = typeof this.appliedPrefsUpdatedAtMs === 'number' ? this.appliedPrefsUpdatedAtMs : 0;
      const cmdRev: number = typeof cmd.prefsRevision === 'number' ? cmd.prefsRevision : 0;
      const staleByRev: boolean = appliedRev > 0 && cmdRev > 0 && cmdRev < appliedRev;
      const staleByTs: boolean = appliedRev > 0 && cmdRev === 0 && appliedTs > 0 && cmd.updatedAtMs > 0 && cmd.updatedAtMs < appliedTs;
      if (staleByRev || staleByTs) {
        this.recordCommandReceipt(
          cmd,
          'rejected',
          staleByRev ? `rejected_stale_prefs_revision:${cmdRev}<${appliedRev}` : 'rejected_stale_prefs_timestamp'
        );
        return true;
      }
      if (cmd.autoReconnectEnabled !== undefined) {
        this.autoReconnectEnabled = cmd.autoReconnectEnabled;
        if (cmdRev > appliedRev) {
          this.appliedPrefsRevision = cmdRev;
        }
        if (cmd.updatedAtMs > appliedTs) {
          this.appliedPrefsUpdatedAtMs = cmd.updatedAtMs;
        }
        if (this.recoveryExecutor !== null) {
          this.recoveryExecutor.setAutoReconnectEnabled(this.autoReconnectEnabled);
          if (!this.autoReconnectEnabled && this.pausedOfflineRebuildId > 0) {
            this.finishCancelledRebuild(this.activeGeneration, this.pausedOfflineRebuildId);
          }
        }
        this.recordCommandReceipt(cmd, 'accepted', `auto_reconnect=${this.autoReconnectEnabled}`);
        this.recordEvent(
          'vpn',
          'info',
          0,
          `[ext] UPDATE_AUTO_RECONNECT enabled=${this.autoReconnectEnabled} (gen=${this.activeGeneration}, seq=${cmd.seq})`
        );
        if (this.coreRunning) {
          this.captureAndPersistCoreMetrics('update_auto_reconnect', undefined, true);
        }
      } else {
        this.recordCommandReceipt(cmd, 'rejected', 'missing_auto_reconnect_value');
      }
      return true;
    }

    if (cmd.action === 'CONFIRM_BUSINESS_RECOVERY' && this.recoveryExecutor !== null) {
      const tunAlive: boolean = this.lastCoreMetrics !== null
        ? this.lastCoreMetrics.tunChannelAlive !== false
        : (this.coreRunning && this.currentTunFd >= 0);
      const sampleVerifiedAtMs: number = cmd.verifiedAtMs !== undefined && cmd.verifiedAtMs > 0
        ? cmd.verifiedAtMs
        : cmd.updatedAtMs;
      const confirmed: boolean = this.recoveryExecutor.confirmBusinessRecovery({
        generation: cmd.generation,
        coreRunning: this.coreRunning,
        tunChannelAlive: tunAlive,
        networkAvailable: this.isPhysicalNetAvailable,
        freshBidirectionalTraffic: true,
        verifiedEndToEnd: true,
        usedDirectFallback: false,
        verifiedAtMs: sampleVerifiedAtMs,
        baselineCapturedAtMs: cmd.baselineCapturedAtMs,
        networkEpoch: cmd.networkEpoch,
        episodeId: cmd.recoveryEpisodeId,
        actionId: cmd.recoveryActionId,
        coreSessionId: cmd.coreSessionId
      });
      if (confirmed) {
        this.recoveryBaselineCaptured = false;
        this.recordCommandReceipt(cmd, 'accepted', 'business_recovery_confirmed');
        this.recordEvent('vpn', 'info', 0, `[ext] GradedRecovery business_recovery_confirmed (ui_e2e seq=${cmd.seq}, gen=${cmd.generation}, netEpoch=${cmd.networkEpoch ?? 0}, verifiedAt=${sampleVerifiedAtMs})`);
        this.captureAndPersistCoreMetrics('business_recovery_confirmed');
      } else {
        this.recordCommandReceipt(cmd, 'rejected', 'stale_or_mismatched_recovery_confirmation');
        this.recordEvent('vpn', 'warn', 0, `[ext] GradedRecovery rejected stale/mismatched ui_e2e confirmation (seq=${cmd.seq}, cmdGen=${cmd.generation}, activeGen=${this.activeGeneration}, netEpoch=${cmd.networkEpoch ?? 0}, verifiedAt=${sampleVerifiedAtMs})`);
      }
      return true;
    }

    if (cmd.action === 'TRIGGER_GRADED_RECOVERY' && this.recoveryExecutor !== null) {
      if (!this.autoReconnectEnabled) {
        this.recordCommandReceipt(cmd, 'rejected', 'rejected_auto_reconnect_disabled');
        this.recordEvent('vpn', 'info', 0, `[ext] TRIGGER_GRADED_RECOVERY rejected because autoReconnectEnabled=false (seq=${cmd.seq})`);
        return true;
      }
      const stamp: string = `cmd:${cmd.seq}:${cmd.recoveryErrorCode ?? 'FAULT'}`;
      const outcome = this.recoveryExecutor.reportFault(
        this.activeGeneration,
        stamp,
        cmd.recoveryErrorCode ?? 'FAKE_CONNECTION',
        cmd.recoveryReason ?? 'ui_triggered_recovery',
        this.coreRunning ? 'LEVEL_1_OUTBOUND_RESET' : 'LEVEL_2_CORE_RESTART'
      );
      const recStatsAfter: GradedRecoveryStats = this.recoveryExecutor.getStats();
      // Distinguish genuine rejection (terminal L4 / disabled / stopped) from active deferral/coalescing
      // (OFFLINE_PAUSED, RECOVERY_SCHEDULED, RECOVERY_IN_FLIGHT) so Controller does NOT falsely enter FAILED!
      const acceptedOrDeferred: boolean = outcome.scheduled || (
        recStatsAfter.hasActiveFault && (
          recStatsAfter.episodeStage === 'OFFLINE_PAUSED' ||
          recStatsAfter.episodeStage === 'RECOVERY_SCHEDULED' ||
          recStatsAfter.episodeStage === 'RECOVERY_IN_FLIGHT'
        )
      );
      const receiptDetail: string = outcome.scheduled
        ? `tier=${outcome.tier}:delayMs=${outcome.delayMs}:stage=${recStatsAfter.episodeStage}`
        : (acceptedOrDeferred
          ? `deferred:${recStatsAfter.episodeStage}:tier=${outcome.tier}`
          : `rejected:${recStatsAfter.episodeStage}:tier=${outcome.tier}`);
      this.recordCommandReceipt(
        cmd,
        acceptedOrDeferred ? 'accepted' : 'rejected',
        receiptDetail
      );
      this.recordEvent(
        'vpn',
        'warn',
        0,
        `[ext] TRIGGER_GRADED_RECOVERY tier=${outcome.tier} delayMs=${outcome.delayMs} scheduled=${outcome.scheduled} stage=${recStatsAfter.episodeStage}`
      );
      return true;
    }

    if (cmd.action === 'UPDATE_POWER_MODE') {
      const appliedRev: number = typeof this.appliedPrefsRevision === 'number' ? this.appliedPrefsRevision : 0;
      const appliedTs: number = typeof this.appliedPrefsUpdatedAtMs === 'number' ? this.appliedPrefsUpdatedAtMs : 0;
      const cmdRev: number = typeof cmd.prefsRevision === 'number' ? cmd.prefsRevision : 0;
      const staleByRev: boolean = appliedRev > 0 && cmdRev > 0 && cmdRev < appliedRev;
      const staleByTs: boolean = appliedRev > 0 && cmdRev === 0 && appliedTs > 0 && cmd.updatedAtMs > 0 && cmd.updatedAtMs < appliedTs;
      if (staleByRev || staleByTs) {
        this.recordCommandReceipt(
          cmd,
          'rejected',
          staleByRev ? `rejected_stale_prefs_revision:${cmdRev}<${appliedRev}` : 'rejected_stale_prefs_timestamp'
        );
        return true;
      }
      const prevUiVisible: boolean = this.uiVisibleHint;
      if (cmd.uiVisible !== undefined && cmd.seq > (this.lastMetricsVisibilitySeq ?? 0)) {
        this.uiVisibleHint = cmd.uiVisible;
      }
      if (cmd.allowFreeOsMemory !== undefined) {
        this.allowFreeOsMemoryOnDrop = cmd.allowFreeOsMemory;
      }
      if (cmd.userLowPowerMode !== undefined) {
        this.userLowPowerHint = cmd.userLowPowerMode;
        if (cmd.userBaseMemLimitMb !== undefined && cmd.userBaseMemLimitMb > 0) {
          this.activeMemLimitMb = cmd.userBaseMemLimitMb;
        } else {
          this.activeMemLimitMb = this.userLowPowerHint ? 32 : 40;
        }
      } else if (cmd.userBaseMemLimitMb !== undefined && cmd.userBaseMemLimitMb > 0) {
        this.activeMemLimitMb = cmd.userBaseMemLimitMb;
      }
      if (cmdRev > appliedRev) {
        this.appliedPrefsRevision = cmdRev;
      }
      if (cmd.updatedAtMs > appliedTs) {
        this.appliedPrefsUpdatedAtMs = cmd.updatedAtMs;
      }
      this.recordCommandReceipt(cmd, 'accepted', `lowPower=${this.userLowPowerHint}:uiVisible=${this.uiVisibleHint}`);
      const resumedForeground: boolean = !prevUiVisible && this.uiVisibleHint;
      this.reevaluateExtensionPowerPolicy(resumedForeground ? 'ui_foreground_resume' : 'ui_power_hint');
      return true;
    }

    if (!this.coreRunning) {
      if (cmd.action === 'SYNC_METRICS' && this.pausedOfflineRebuildId > 0) {
        this.persistPausedRebuild(this.activeGeneration, this.pausedOfflineRebuildId, false);
      } else if (isCriticalQueue) {
        this.recordCommandReceipt(cmd, 'rejected', 'core_not_running');
      }
      return true;
    }
    if (cmd.action === 'RESET_NETWORK') {
      const res: NativeCoreActionResult = NativeCoreAdapter.notifyNetworkChange(
        cmd.netType ?? 'RESET',
        cmd.netId ?? 0,
        cmd.netAvailable !== false
      );
      this.recordCommandReceipt(cmd, res.ok ? 'accepted' : 'rejected', res.detail);
      this.recordEvent(
        'network',
        res.ok ? 'info' : 'warn',
        0,
        `[ext] RESET_NETWORK command executed ok=${res.ok} detail=${res.detail}`
      );
      this.captureAndPersistCoreMetrics('network_reset_command');
      return true;
    }
    if (cmd.action === 'SYNC_METRICS') {
      if (cmd.uiVisible !== undefined) {
        this.lastMetricsVisibilitySeq = cmd.seq;
        this.uiVisibleHint = cmd.uiVisible;
      }
      if (this.coreHeldAsleep && this.uiVisibleHint &&
          this.reevaluateExtensionPowerPolicy('ui_foreground_resume', 0, 'ui_sync_metrics')) {
        return true;
      }
      this.captureAndPersistCoreMetrics('ui_sync_metrics', undefined, true);
    }
    return true;
  }

  private noteMemoryWarning(critical: boolean, outcome: MemoryWarningOutcome, now: number, releases: number): void {
    const before: MemoryWarningRecord | null = this.memoryWarnings;
    this.memoryWarnings = {
      count: (before?.count ?? 0) + 1,
      criticalCount: (before?.criticalCount ?? 0) + (critical ? 1 : 0),
      acceptedCount: (before?.acceptedCount ?? 0) + (outcome === 'accepted' ? 1 : 0),
      lastAtMs: now,
      lastCritical: critical,
      lastOutcome: outcome,
      releasesBefore: outcome === 'accepted' ? releases : (before?.releasesBefore ?? 0)
    };
  }

  // The stored record of this session, to annotate it: its state, timestamps and sample sequence stay as they are until the
  // next ordinary sample, because an event does not prove that the tunnel is still alive.
  private ownLiveSnapshot(generation: number, session: number): ExtensionRuntimeSnapshot | null {
    if (generation !== this.activeGeneration || this.expectedCoreSessionId !== session ||
        LinkFlowVpnExtensionAbility.liveInstance !== this || this.destroying || this.rebuildingTunnel ||
        !this.coreRunning || this.bridge === null) {
      return null;
    }
    const snapshot: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (snapshot.generation !== generation || snapshot.requestId !== this.activeRequestId ||
        snapshot.lifecycleState !== ExtensionLifecycleState.ACTIVE || !snapshot.extensionAlive ||
        !snapshot.coreRunning || snapshot.coreMetrics === undefined || snapshot.coreMetrics.sessionId !== session) {
      return null;
    }
    return snapshot;
  }

  // Leave the system callback before doing any I/O.
  private async saveMemoryWarning(seq: number, generation: number, session: number): Promise<void> {
    await Promise.resolve();
    if (seq !== this.powerSubSeq || this.memoryWarnings === null) {
      return;
    }
    const snapshot: ExtensionRuntimeSnapshot | null = this.ownLiveSnapshot(generation, session);
    if (snapshot === null || snapshot.coreMetrics === undefined) {
      return;
    }
    snapshot.coreMetrics.memoryWarnings = this.memoryWarnings;
    const relief: MemoryReliefSnapshot | null = NativeCoreAdapter.getMemoryRelief(session);
    if (relief !== null) {
      snapshot.coreMetrics.memoryRelief = relief;
    }
    this.saveExtensionSnapshot(snapshot, true);
  }

  private registerPowerAndThermalObservers(): void {
    this.unregisterPowerAndThermalObservers();
    const mySubSeq: number = ++this.powerSubSeq;
    // The UI runs in a different process. Listen here for this extension's own lifetime.
    const pressureGen: number = this.activeGeneration;
    // Throttle delivery per observer and per core. Go owns the actual release cooldown.
    let hintSession: number = 0;
    let hintAtMs: number = -1;
    let hintCritical: boolean = false;
    let hintQueued: boolean = false;
    // The process can be gone right after a warning, and nothing else is written while the phone is locked.
    let savedAtMs: number = -1;
    let savedCritical: boolean = false;
    try {
      const callback: EnvironmentCallback = {
        onConfigurationUpdated: (_config: Configuration): void => {},
        onMemoryLevel: (level: AbilityConstant.MemoryLevel): void => {
          if (mySubSeq !== this.powerSubSeq || pressureGen !== this.activeGeneration ||
              LinkFlowVpnExtensionAbility.liveInstance !== this || this.destroying) {
            return;
          }
          if (level !== AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW &&
              level !== AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL &&
              level !== AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_LOW &&
              level !== AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_CRITICAL) {
            return;
          }
          const session: number = this.expectedCoreSessionId;
          const critical: boolean = level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL ||
            level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_CRITICAL;
          const now: number = Date.now();
          if (this.rebuildingTunnel || !this.coreRunning || this.lastAppliedPowerBaseMb <= 0 || session <= 0) {
            this.noteMemoryWarning(critical, 'not_ready', now, 0);
            return;
          }
          // A core that sleeps on behind a lit lock screen can give memory back, and knows best whether it still sleeps.
          if ((this.lastScreenActive && !this.coreHeldAsleep) || !this.allowFreeOsMemoryOnDrop) {
            this.noteMemoryWarning(critical, 'in_use', now, 0);
            return;
          }
          if (session === hintSession && hintAtMs >= 0 && now >= hintAtMs) {
            // A declined LOW may immediately escalate once. Coalesce other bursts for
            // one second. A queued sample can still be skipped due to active traffic.
            const escalation: boolean = critical && !hintCritical;
            const spacingMs: number = hintQueued ? (escalation ? 1000 : 15000) : (escalation ? 0 : 1000);
            if (now - hintAtMs < spacingMs) {
              this.noteMemoryWarning(critical, 'too_soon', now, 0);
              return;
            }
          }
          // No retry timers or polling. Only the next real warning can request a sample.
          hintSession = session;
          hintAtMs = now;
          hintCritical = critical;
          // The native metrics path can wait for locks, scan socket tables and
          // allocate under pressure. Dispatch relief first and use the last
          // known counter only. Acceptance does not confirm a release.
          hintQueued = NativeCoreAdapter.requestMemoryRelief(session);
          this.noteMemoryWarning(critical, hintQueued ? 'accepted' : 'refused', now,
            this.lastCoreMetrics?.sessionId === session ? (this.lastCoreMetrics.forcedFreeOsCount ?? 0) : 0);
          if (this.bridge !== null && (savedAtMs < 0 || now < savedAtMs ||
              now - savedAtMs >= 15000 || (critical && !savedCritical))) {
            savedAtMs = now;
            savedCritical = critical;
            this.saveMemoryWarning(mySubSeq, pressureGen, session).catch(() => {
              // The next ordinary sample also carries this record.
            });
          }
        }
      };
      this.pressureListenerId = this.context.getApplicationContext().on('environment', callback);
    } catch (_err) {
      this.pressureListenerId = -1;
    }
    try {
      const subInfo: commonEventManager.CommonEventSubscribeInfo = {
        events: [
          commonEventManager.Support.COMMON_EVENT_SCREEN_OFF,
          commonEventManager.Support.COMMON_EVENT_SCREEN_ON,
          commonEventManager.Support.COMMON_EVENT_POWER_SAVE_MODE_CHANGED,
          commonEventManager.Support.COMMON_EVENT_THERMAL_LEVEL_CHANGED
        ]
      };
      commonEventManager.createSubscriber(
        subInfo,
        (createErr: BusinessError, subscriber: commonEventManager.CommonEventSubscriber) => {
          if (this.destroying || mySubSeq !== this.powerSubSeq) {
            return;
          }
          if (createErr || subscriber === undefined || subscriber === null) {
            this.recordEvent('power', 'warn', createErr?.code ?? -1, '[ext] createSubscriber for power/screen/thermal failed');
            return;
          }
          this.powerEventSubscriber = subscriber;
          commonEventManager.subscribe(
            subscriber,
            (subErr: BusinessError, data: commonEventManager.CommonEventData) => {
              if (subErr || this.destroying || mySubSeq !== this.powerSubSeq) {
                return;
              }
              const evName: string = data?.event ?? 'unknown';
              if (evName === commonEventManager.Support.COMMON_EVENT_SCREEN_OFF) {
                this.uiVisibleHint = false;
                if (this.screenOffIdleTimerId < 0) {
                  this.screenOffCooldownStep = 0;
                }
              } else if (evName === commonEventManager.Support.COMMON_EVENT_SCREEN_ON) {
                this.screenOffCooldownStep = 0;
                this.cancelScreenOffIdleCooldown();
              }
              this.reevaluateExtensionPowerPolicy(`sys_event:${evName}`);
            }
          );
        }
      );
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.recordEvent('power', 'warn', error.code ?? -1, '[ext] registerPowerAndThermalObservers commonEvent exception');
    }

    try {
      const initialLevel: number = Number(thermal.getLevel());
      if (Number.isInteger(initialLevel) && initialLevel >= 0 && initialLevel <= 7) {
        this.lastThermalLevel = initialLevel;
      }
    } catch (_initialError) {
      // A missing initial sample must not prevent later thermal notifications.
    }
    try {
      const cb = (level: thermal.ThermalLevel): void => {
        if (this.destroying || mySubSeq !== this.powerSubSeq) {
          return;
        }
        const reportedLevel: number = Number(level);
        if (!Number.isInteger(reportedLevel) || reportedLevel < 0 || reportedLevel > 7) {
          return;
        }
        this.reevaluateExtensionPowerPolicy(`thermal_cb:${reportedLevel}`, 0, '', reportedLevel);
      };
      this.thermalCallback = cb;
      thermal.registerThermalLevelCallback(cb);
      this.thermalCallbackRegistered = true;
    } catch (_thermalErr) {
      this.recordEvent('power', 'info', 0, '[ext] thermal.registerThermalLevelCallback skipped on this runtime');
    }
  }

  private unregisterPowerAndThermalObservers(): void {
    this.powerSubSeq += 1;
    const pressureId: number = this.pressureListenerId;
    this.pressureListenerId = -1;
    if (pressureId >= 0) {
      try {
        this.context.getApplicationContext().off('environment', pressureId).catch((_err: BusinessError) => {});
      } catch (_err) {
        // Any late callback is already invalidated by the observer sequence.
      }
    }
    this.lastPowerEventSampleAtMs = -1;
    this.thermalEventAtMs = -1;
    if (this.powerEventSubscriber !== null) {
      const sub: commonEventManager.CommonEventSubscriber = this.powerEventSubscriber;
      this.powerEventSubscriber = null;
      try {
        commonEventManager.unsubscribe(sub, (_err: BusinessError) => {
          // best-effort unsubscribe
        });
      } catch (_err) {
        // ignore unsubscribe error during teardown
      }
    }
    if (this.thermalCallbackRegistered) {
      this.thermalCallbackRegistered = false;
      try {
        thermal.unregisterThermalLevelCallback();
      } catch (_err) {
        // ignore unregister error during teardown
      }
      this.thermalCallback = null;
    }
  }

  private scheduleScreenOffIdleCooldown(delayMs: number): void {
    this.cancelScreenOffIdleCooldown();
    if (this.destroying || !this.coreRunning || !this.isPhysicalNetAvailable) {
      return;
    }
    const expectedGen: number = this.activeGeneration;
    const timerSeq: number = this.screenOffTimerSeq;
    const scheduledAt: number = Date.now();
    this.cooldownStartRxBytes = this.prevObservedRxBytes;
    this.cooldownStartTxBytes = this.prevObservedTxBytes;
    this.screenOffCooldownScheduledAtMs = scheduledAt;
    this.screenOffCooldownPlannedDelayMs = delayMs;
    this.screenOffIdleTimerId = setTimeout(() => {
      // A cancelled callback can already be queued when we unlock and lock
      // again within one VPN session. It must not clear the new timer handle.
      if (timerSeq !== this.screenOffTimerSeq || this.destroying ||
        expectedGen !== this.activeGeneration || !this.coreRunning) {
        return;
      }
      this.screenOffTimerSeq += 1;
      this.screenOffIdleTimerId = -1;
      const actualElapsed: number = Date.now() - scheduledAt;
      this.lastScreenOffTimerDeferralMs = actualElapsed > delayMs ? actualElapsed - delayMs : 0;
      // A wall-clock rollback must not turn a five-minute trickle into an active transfer.
      const observedMs: number = delayMs + this.lastScreenOffTimerDeferralMs;
      this.reevaluateExtensionPowerPolicy('screen_off_idle_cooldown', observedMs);
    }, delayMs);
  }

  private cancelScreenOffIdleCooldown(forRecovery: boolean = false): void {
    if (forRecovery && this.screenOffIdleTimerId >= 0 && this.screenOffCooldownStep > 0 &&
        this.isPhysicalNetAvailable && !this.lastScreenActive) {
      // Remember a measured transfer for one bounded post-restart check.
      // No byte counters or timer callbacks cross the restart.
      this.suspendedTransferAtMs = Date.now();
    }
    this.screenOffTimerSeq += 1;
    if (this.screenOffIdleTimerId !== -1) {
      clearTimeout(this.screenOffIdleTimerId);
      this.screenOffIdleTimerId = -1;
    }
    this.screenOffCooldownScheduledAtMs = 0;
    this.screenOffCooldownPlannedDelayMs = 0;
  }

  // True only after a running snapshot was persisted. Callers that need an
  // acknowledgement can then skip a duplicate native sample and atomic write.
  private reevaluateExtensionPowerPolicy(
    triggerReason: string,
    observationWindowMs: number = 0,
    snapshotNote: string = '',
    reportedThermalLevel?: number
  ): boolean {
    if (this.destroying) {
      this.cancelScreenOffIdleCooldown();
      return false;
    }
    if (this.networkObserverFailed === true && (triggerReason === 'ui_foreground_resume' ||
      triggerReason === `sys_event:${commonEventManager.Support.COMMON_EVENT_SCREEN_ON}`)) {
      // The only moments a failed network observer is tried again (bounded): wakes this session already handles.
      this.rearmNetworkObserverIfFailed(triggerReason);
    }
    let isScreenActive: boolean = true;
    const now: number = Date.now();
    const previousThermal: number = this.lastThermalLevel;
    const previousPowerMode: number = this.lastSystemPowerMode;
    let sysPowerMode: number = this.lastSystemPowerMode ?? 600;
    let thermalLevel: number = this.lastThermalLevel;
    try {
      isScreenActive = power.isActive();
    } catch (_err) {
      isScreenActive = this.lastScreenActive;
    }
    try {
      sysPowerMode = Number(power.getPowerMode());
      this.lastSystemPowerMode = sysPowerMode;
    } catch (_err) {
      // Keep the last known mode during a transient query failure.
    }
    const thermalAgeMs: number = now - this.thermalEventAtMs;
    if (reportedThermalLevel !== undefined && Number.isFinite(reportedThermalLevel)) {
      thermalLevel = reportedThermalLevel;
      this.lastThermalLevel = thermalLevel;
      this.thermalEventAtMs = now;
    } else if (!(this.thermalEventAtMs >= 0 && thermalAgeMs >= 0 && thermalAgeMs < 100)) {
      try {
        const queried: number = Number(thermal.getLevel());
        if (Number.isInteger(queried) && queried >= 0 && queried <= 7) {
          thermalLevel = queried;
          this.lastThermalLevel = thermalLevel;
        }
      } catch (_err) {
        // retain cached thermal level
      }
    }

    const isScreenOffEdge: boolean = triggerReason === `sys_event:${commonEventManager.Support.COMMON_EVENT_SCREEN_OFF}`;
    const isScreenOnEdge: boolean = triggerReason === `sys_event:${commonEventManager.Support.COMMON_EVENT_SCREEN_ON}`;
    const isScreenEvent: boolean = isScreenOffEdge || isScreenOnEdge;
    const isWakeEvent: boolean = isScreenOnEdge || triggerReason === 'ui_foreground_resume';
    const freshForeground: boolean = triggerReason === 'ui_foreground_resume' && this.uiVisibleHint &&
      isScreenActive && this.appliedPrefsUpdatedAtMs > this.screenEventAtMs && this.appliedPrefsUpdatedAtMs <= now;
    if (isScreenEvent) {
      isScreenActive = isScreenOnEdge;
    } else if (!freshForeground && this.screenEventAtMs >= 0 && now >= this.screenEventAtMs && now - this.screenEventAtMs < 1000) {
      isScreenActive = this.lastScreenActive;
    }
    // Reuse a successful read for identical system notifications in a fixed window.
    // Always process a first screen edge, foreground resume, preference or network event.
    const isPowerEvent: boolean = isScreenEvent || reportedThermalLevel !== undefined ||
      triggerReason === `sys_event:${commonEventManager.Support.COMMON_EVENT_POWER_SAVE_MODE_CHANGED}` ||
      triggerReason === `sys_event:${commonEventManager.Support.COMMON_EVENT_THERMAL_LEVEL_CHANGED}`;
    const previousSample: number = this.lastPowerEventSampleAtMs;
    if (isPowerEvent && (!isScreenEvent || this.lastPowerSampleWasScreenEdge) &&
      snapshotNote.length === 0 && this.coreRunning && previousSample >= 0 &&
      now >= previousSample && now - previousSample < 100 && previousThermal === thermalLevel &&
      previousPowerMode === sysPowerMode && isScreenActive === this.lastScreenActive) {
      return false;
    }
    this.lastPowerEventSampleAtMs = -1;
    if (isScreenEvent) {
      this.screenEventAtMs = now;
    }
    this.lastScreenActive = isScreenActive;

    let curRx: number = this.prevObservedRxBytes;
    let curTx: number = this.prevObservedTxBytes;
    let epochChanged: boolean = false;
    let sampledRaw: CoreRuntimeMetricsSnapshot | null = null;
    if (this.coreRunning) {
      sampledRaw = NativeCoreAdapter.getCoreMetrics();
      if (sampledRaw !== null && this.expectedCoreSessionId > 0 &&
        sampledRaw.sessionId !== this.expectedCoreSessionId) {
        sampledRaw = null;
      }
      if (sampledRaw !== null) {
        // A dead TUN must be reported even when the policy itself did not change.
        if (sampledRaw.running === false || sampledRaw.tunChannelAlive === false) {
          return this.captureAndPersistCoreMetrics(triggerReason, sampledRaw);
        }
        if (isPowerEvent && sampledRaw.running === true && sampledRaw.tunChannelAlive === true) {
          this.lastPowerEventSampleAtMs = now;
          this.lastPowerSampleWasScreenEdge = isScreenEvent;
        }
        curRx = sampledRaw.tunRxBytes ?? 0;
        curTx = sampledRaw.tunTxBytes ?? 0;
        if (this.prevObservedCoreSessionId > 0 && sampledRaw.sessionId > 0 && sampledRaw.sessionId !== this.prevObservedCoreSessionId) {
          epochChanged = true;
          this.prevObservedCoreSessionId = sampledRaw.sessionId;
        } else if (sampledRaw.sessionId > 0) {
          this.prevObservedCoreSessionId = sampledRaw.sessionId;
        }
      }
    }

    const isCoreBootReason: boolean = triggerReason === 'session_started' ||
      triggerReason === 'tunnel_rebuilt' ||
      triggerReason === 'core_restarted';
    // Preferences, metrics and thermal events may arrive between the lock
    // edge and the timer. Keep both the original deadline and the byte window.
    const restored: boolean = triggerReason === 'net:RESTORED' || triggerReason === 'net:HARD_SWITCH';
    const freshWindow: boolean = epochChanged || this.isPhysicalNetAvailable === false || restored;
    // The last scheduled traffic sample may predate this handoff by five
    // minutes. Reuse the existing edge sample to detect an ongoing transfer,
    // but never credit bytes queued during the outage or from another core.
    if ((triggerReason === 'net:HARD_SWITCH' || triggerReason === 'net:OFFLINE') &&
        !isScreenActive && this.screenOffIdleTimerId >= 0 && this.coreRunning && !epochChanged &&
        sampledRaw !== null && (sampledRaw.activeConnections ?? 0) > 0 &&
        PowerPolicyEngine.evaluateTrafficActivity(curRx, curTx, this.cooldownStartRxBytes,
          this.cooldownStartTxBytes, 0, now, false, true, 0, undefined, false, true,
          now - this.screenOffCooldownScheduledAtMs).bytesMoved) {
      this.suspendedTransferAtMs = now;
    }
    // A restarted core can have live flows before the first byte sample. Give
    // these flows one short check, without reusing the dead session's totals.
    const restarting: boolean = triggerReason === 'core_restarted' || triggerReason === 'tunnel_rebuilt';
    const restartedFlow: boolean = restarting && sampledRaw !== null && (sampledRaw.activeConnections ?? 0) > 0;
    const resumeCheck: boolean = !isScreenActive && this.coreRunning && this.isPhysicalNetAvailable &&
      (restartedFlow || (this.suspendedTransferAtMs > 0 && (restarting || (restored && !epochChanged))));
    const recentActivity: number = resumeCheck ? (restartedFlow ? now : this.suspendedTransferAtMs) :
      (freshWindow ? 0 : this.lastTrafficActiveAtMs);
    if (restored || epochChanged || isScreenActive || isCoreBootReason) {
      this.suspendedTransferAtMs = 0;
    }
    const keepCooldown: boolean = !isScreenActive && this.coreRunning && !freshWindow &&
      !isCoreBootReason && this.screenOffIdleTimerId >= 0;
    const checkWindow: boolean = triggerReason === 'screen_off_idle_cooldown' && !freshWindow && !isScreenActive;
    // The screen was on for a moment and the core slept through it: there was no traffic to wait for.
    const coreAsleep: boolean = sampledRaw !== null && sampledRaw.effectivePowerMode === 'screen_off';
    const sleptOn: boolean = isScreenOffEdge && this.coreHeldAsleep && coreAsleep;
    const baselineRx: number = freshWindow ? curRx : (checkWindow ? this.cooldownStartRxBytes : this.prevObservedRxBytes);
    const baselineTx: number = freshWindow ? curTx : (checkWindow ? this.cooldownStartTxBytes : this.prevObservedTxBytes);
    const sinceSampleMs: number = this.prevObservedAtMs >= 0 ? now - this.prevObservedAtMs : 0;
    const trafficEval: TrafficActivityAssessment = PowerPolicyEngine.evaluateTrafficActivity(
      curRx,
      curTx,
      baselineRx,
      baselineTx,
      checkWindow || sleptOn ? 0 : recentActivity,
      now,
      isScreenActive,
      this.coreRunning,
      this.screenOffCooldownStep,
      undefined,
      isScreenOffEdge || resumeCheck,
      !sleptOn && sampledRaw !== null && (sampledRaw.activeConnections ?? 0) > 0,
      checkWindow ? observationWindowMs : sinceSampleMs
    );
    this.prevObservedRxBytes = curRx;
    this.prevObservedTxBytes = curTx;
    if (sampledRaw !== null) {
      this.prevObservedAtMs = now;
    }
    const hasActiveTraffic: boolean = keepCooldown || trafficEval.hasActiveTraffic;

    if (!keepCooldown) {
      this.lastTrafficActiveAtMs = trafficEval.nextLastTrafficActiveAtMs;
      this.screenOffCooldownStep = trafficEval.nextCooldownStep;
      if (trafficEval.shouldScheduleIdleCooldown) {
        this.scheduleScreenOffIdleCooldown(trafficEval.idleCooldownDelayMs);
      } else {
        this.cancelScreenOffIdleCooldown();
      }
    }

    const decision: PowerPolicyDecision = PowerPolicyEngine.evaluate({
      isUiVisible: this.uiVisibleHint && isScreenActive,
      isScreenActive: isScreenActive,
      systemPowerMode: sysPowerMode,
      userLowPowerMode: this.userLowPowerHint,
      thermalLevel: thermalLevel,
      hasActiveTraffic: hasActiveTraffic,
      isPhysicalNetworkAvailable: this.isPhysicalNetAvailable,
      userBaseMemLimitMb: this.activeMemLimitMb,
      allowFreeOsMemoryOnDrop: this.allowFreeOsMemoryOnDrop
    });

    if (this.bridge !== null) {
      this.bridge.setLogFlushIntervalMs(decision.logFlushIntervalMs);
    }

    // StartCore already receives the requested base. A later preference
    // change needs an explicit base even if thermal throttling masks the mode.
    if (isCoreBootReason) {
      this.lastAppliedPowerBaseMb = this.activeMemLimitMb;
    }
    const baseChanged: boolean = this.lastAppliedPowerBaseMb > 0 &&
      this.lastAppliedPowerBaseMb !== decision.userBaseMemLimitMb;
    const uiOpened: boolean = this.coreHeldAsleep && isScreenActive && this.uiVisibleHint;
    const modeChanged: boolean = baseChanged || uiOpened || decision.coreCommandMode !== this.lastEffectivePowerCommand ||
      decision.scenario !== this.lastPowerScenario;
    this.lastPowerScenario = decision.scenario;

    if (!this.coreRunning) {
      this.lastEffectivePowerCommand = decision.coreCommandMode;
      return false;
    }
    if (!modeChanged && !isCoreBootReason && !isWakeEvent && snapshotNote.length === 0) {
      return false;
    }

    let applyOk: boolean = true;
    // A notification or a glance at the clock lights the screen for seconds. Until traffic passes, or somebody opens
    // LinkFlow, that is no reason to wake a sleeping core. It applies the command itself with the first packets.
    const holdAsleep: boolean = coreAsleep && isScreenActive && !this.uiVisibleHint && !baseChanged && !isCoreBootReason;
    let coreUnchanged: boolean = false;
    if (modeChanged || isCoreBootReason) {
      const command: string = baseChanged
        ? `${decision.coreCommandMode}:base=${decision.userBaseMemLimitMb}`
        : decision.coreCommandMode;
      let applyRes: NativeCoreActionResult = NativeCoreAdapter.updatePowerMode(holdAsleep ? `${command}:wait` : command);
      const held: boolean = holdAsleep && applyRes.ok;
      if (holdAsleep && !held) {
        applyRes = NativeCoreAdapter.updatePowerMode(command);
      }
      applyOk = applyRes.ok;
      coreUnchanged = applyOk && (held || (sleptOn && !baseChanged));
      if (!applyOk) {
        this.lastPowerEventSampleAtMs = -1;
      }
      if (applyRes.ok) {
        this.lastAppliedPowerBaseMb = decision.userBaseMemLimitMb;
        this.lastEffectivePowerCommand = decision.coreCommandMode;
        this.coreHeldAsleep = held;
      }
      const deferralNote: string = triggerReason === 'screen_off_idle_cooldown'
        ? ` osDeferralMs=${this.lastScreenOffTimerDeferralMs}`
        : '';
      this.recordEvent(
        'power',
        applyOk ? 'info' : 'warn',
        0,
        `[ext] PowerPolicy trigger=${triggerReason} scenario=${decision.scenario} cmd=${decision.coreCommandMode}${held ? ':wait' : ''} ` +
        `base=${decision.userBaseMemLimitMb}MiB eff=${decision.effectiveMemLimitMb}MiB gogc=${decision.effectiveGoGc} ` +
        `screen=${isScreenActive} ui=${this.uiVisibleHint} thermal=${thermalLevel} traffic=${hasActiveTraffic} ` +
        `deltaB=${trafficEval.deltaBytes} edgeReset=${trafficEval.edgeBaselineReset === true} ` +
        `trickleIgnored=${trafficEval.trickleIgnored} step=${this.screenOffCooldownStep} ` +
        `cooldownMs=${trafficEval.idleCooldownDelayMs}${deferralNote} ok=${applyOk}`
      );
    }
    const appliedPowerUpdate: boolean = !coreUnchanged && (modeChanged || isCoreBootReason);
    if (coreUnchanged && sleptOn) {
      // The snapshot from the moment the screen lit up still says it all.
      if (decision.scenario === 'SCREEN_OFF_IDLE' && this.bridge !== null) {
        this.bridge.flushPendingEvents();
      }
      return true;
    }
    // Refresh metrics snapshot immediately on state transitions, SCREEN_ON wake, and foreground resume
    // (eliminates 240s post-sleep snapshot staleness while keeping ZERO background polling during sleep!).
    // Reuse sampledRaw when power mode did not change to avoid redundant /proc/self/fd + /proc/net/* scans.
    const saved: boolean = this.captureAndPersistCoreMetrics(
      snapshotNote.length > 0 ? snapshotNote : `power:${decision.scenario}:${decision.coreCommandMode}:${triggerReason}`,
      appliedPowerUpdate ? null : sampledRaw,
      snapshotNote.length > 0
    );
    if (!saved) {
      this.lastPowerEventSampleAtMs = -1;
    }
    if (appliedPowerUpdate && applyOk && this.coreRunning && !this.destroying && (!isCoreBootReason || saved)) {
      this.publishStateEvent(VPN_EVENT_CODE_POWER_APPLIED, `${decision.scenario} (${decision.coreCommandMode})`);
    }
    // Flush buffered routine logs once upon entering SCREEN_OFF_IDLE so overnight idle performs minimal disk I/O.
    if (decision.scenario === 'SCREEN_OFF_IDLE' && modeChanged && this.bridge !== null) {
      this.bridge.flushPendingEvents();
    }
    return saved;
  }

  private matchesStartWant(want: Want, request: VpnProbeRequest): boolean {
    if (!Number.isInteger(request.generation) || request.generation <= 0 ||
        typeof request.requestId !== 'string' || request.requestId.trim().length === 0) {
      return false;
    }
    // HarmonyOS may restart the extension without either parameter. A UI start supplies both.
    if (want.parameters === undefined || want.parameters === null) {
      return true;
    }
    const generation: Object | undefined = want.parameters['probeGeneration'];
    const requestId: Object | undefined = want.parameters['probeRequestId'];
    if (generation === undefined && requestId === undefined) {
      return true;
    }
    return typeof generation === 'number' && generation === request.generation &&
      typeof requestId === 'string' && requestId === request.requestId;
  }

  private registerNetworkObserver(): void {
    this.unregisterNetworkObserver();
    const seq: number = this.networkObserverSeq;
    const generation: number = this.activeGeneration;
    const losses: NetworkLossHistory = new NetworkLossHistory();
    let pendingId: number = 0;
    let pendingSeq: number = 0;
    // unregister is asynchronous. Reject stale events before they can change
    // the shared network epoch, log a fault or touch the replacement tunnel.
    const isCurrent = (): boolean => !this.destroying &&
      seq === this.networkObserverSeq && generation === this.activeGeneration;
    // Whether this observer already holds usable information about the default physical network, and whether the
    // subscriptions are in place (the bounded check below needs both; the SDK delivers the register callback
    // asynchronously).
    let observed: boolean = false;
    let subscribed: boolean = false;
    // Only a decision that changed this observer's view of the default physical network (available, switched,
    // restored or really lost) counts. This VPN, a secondary network, empty capabilities, properties, a pending
    // lookup, a duplicate or a stale loss are noise: they leave the one bounded check of the registration in place.
    const noteDefault = (decision: CoalescedNetworkDecision): void => {
      if (decision.changeKind !== 'NONE') {
        observed = true;
      }
    };
    try {
      const conn: connection.NetConnection = connection.createNetConnection();
      const available = (netHandle: connection.NetHandle, bearers: Array<string>): void => {
        if (!isCurrent() || bearers.length === 0) {
          return;
        }
        const digest: SafePropsDigest = bearers.indexOf('VPN') >= 0
          ? { interfaceName: '', dnsSignature: '', routeSignature: '' }
          : this.readSafeNetDigest(netHandle);
        const isDefPhysical: boolean = this.isDefaultPhysicalNet(netHandle.netId);
        const decision: CoalescedNetworkDecision = this.netCoalescer.evaluate(
          'netAvailable',
          netHandle.netId,
          bearers,
          digest.dnsSignature,
          digest.interfaceName,
          digest.routeSignature,
          isDefPhysical
        );
        noteDefault(decision);
        if (decision.shouldNotifyCore) {
          losses.confirm(netHandle.netId);
        }
        if (decision.shouldNotifyCore || pendingId === netHandle.netId) {
          pendingId = 0;
        }
        this.applyCoalescedNetworkDecision('netAvailable', netHandle.netId, decision);
      };
      // SDK 26 (@ohos.net.connection, NetConnection): register first, then subscribe. Both happen in this one
      // synchronous turn, so no callback can run in between; an event the system raised before the subscriptions
      // took hold is covered by one bounded check once the registration succeeds (reconcileDefaultPhysicalNet).
      this.netConn = conn;
      conn.register((err: BusinessError) => {
        if (!isCurrent()) {
          return;
        }
        if (err) {
          this.unregisterNetworkObserver();
          this.networkObserverFailed = true;
          this.recordEvent('network', 'warn', err.code ?? -1, `[ext] NetConnection.register err=${err.code}`);
          return;
        }
        if (subscribed && !observed) {
          this.reconcileDefaultPhysicalNet(available);
        }
      });
      // An error that escapes a system callback ends this process and the VPN with it, so events that arrive
      // without the data they are about are skipped in each handler below.
      conn.on('netAvailable', (netHandle: connection.NetHandle) => {
        if (!isCurrent() || !netHandle || netHandle.netId <= 0) {
          return;
        }
        const bearers: Array<string> = this.readSafeNetBearers(netHandle);
        if (bearers.length > 0) {
          available(netHandle, bearers);
          return;
        }
        // A newly created VPN may announce itself before capabilities are ready.
        // Coalesce this one-shot query. A loss or a superseding event wins.
        const id: number = netHandle.netId;
        if (pendingId === id || id === this.netCoalescer.getStats().activePhysicalNetId) {
          return;
        }
        const query: number = ++pendingSeq;
        pendingId = id;
        try {
          connection.getNetCapabilities(netHandle).then((caps: connection.NetCapabilities) => {
            if (!isCurrent() || pendingSeq !== query || pendingId !== id) {
              return;
            }
            pendingId = 0;
            available(netHandle, this.mapBearers(caps.bearerTypes));
          }).catch(() => {
            if (pendingSeq === query) {
              pendingId = 0;
            }
          });
        } catch (_err) {
          pendingId = 0;
        }
      });
      conn.on('netCapabilitiesChange', (data: connection.NetCapabilityInfo) => {
        if (!isCurrent() || !data || !data.netHandle || !data.netCap || !data.netCap.bearerTypes) {
          return;
        }
        const bearers: Array<string> = this.mapBearers(data.netCap.bearerTypes);
        if (bearers.length === 0) {
          return;
        }
        const isVpn: boolean = bearers.indexOf('VPN') >= 0;
        const needsProof: boolean = losses.needsProof(data.netHandle.netId);
        const isDefPhysical: boolean = this.isDefaultPhysicalNet(data.netHandle.netId, needsProof);
        // A stale positive report must not consume a newer netAvailable lookup.
        if (!isVpn && needsProof && !isDefPhysical) {
          return;
        }
        const digest: SafePropsDigest = isVpn
          ? { interfaceName: '', dnsSignature: '', routeSignature: '' }
          : this.readSafeNetDigest(data.netHandle);
        const decision: CoalescedNetworkDecision = this.netCoalescer.evaluate(
          'netCapabilitiesChange',
          data.netHandle.netId,
          bearers,
          digest.dnsSignature,
          digest.interfaceName,
          digest.routeSignature,
          isDefPhysical
        );
        noteDefault(decision);
        if (decision.shouldNotifyCore) {
          losses.confirm(data.netHandle.netId);
        }
        if (decision.shouldNotifyCore || (isVpn && pendingId === data.netHandle.netId)) {
          pendingId = 0;
        }
        this.applyCoalescedNetworkDecision('netCapabilitiesChange', data.netHandle.netId, decision);
      });
      try {
        conn.on('netConnectionPropertiesChange', (data: connection.NetConnectionPropertyInfo) => {
          if (!isCurrent() || !data || !data.netHandle) {
            return;
          }
          const ifName: string = (data.connectionProperties?.interfaceName ?? '').toLowerCase();
          if (ifName.indexOf('vpn') >= 0 || ifName.indexOf('tun') >= 0) {
            return;
          }
          const bearers: Array<string> = this.readSafeNetBearers(data.netHandle);
          if (bearers.indexOf('VPN') >= 0 ||
              (bearers.length === 0 && data.netHandle.netId !== this.netCoalescer.getStats().activePhysicalNetId)) {
            return;
          }
          const needsProof: boolean = losses.needsProof(data.netHandle.netId);
          const isDefPhysical: boolean = this.isDefaultPhysicalNet(data.netHandle.netId, needsProof);
          if (needsProof && !isDefPhysical) {
            return;
          }
          const digest: SafePropsDigest = this.extractSafePropsDigest(data.connectionProperties);
          const decision: CoalescedNetworkDecision = this.netCoalescer.evaluate(
            'netConnectionPropertiesChange',
            data.netHandle.netId,
            bearers,
            digest.dnsSignature,
            digest.interfaceName,
            digest.routeSignature,
            isDefPhysical
          );
          if (decision.shouldNotifyCore) {
            losses.confirm(data.netHandle.netId);
            pendingId = 0;
          }
          this.applyCoalescedNetworkDecision('netConnectionPropertiesChange', data.netHandle.netId, decision);
          if (data.netHandle.netId === this.netCoalescer.getStats().activePhysicalNetId) {
            // A new network often learns its resolvers after it is announced; that is no change to the core.
            this.shareNetworkResolvers(false, data.connectionProperties);
          }
        });
      } catch (_err) {
        this.recordEvent('network', 'info', 0, '[ext] netConnectionPropertiesChange subscription skipped');
      }
      conn.on('netLost', (netHandle: connection.NetHandle) => {
        if (!isCurrent() || !netHandle) {
          return;
        }
        // An earlier netAvailable can have been correctly filtered as secondary.
        // If it is now the default, hand off directly even if no more events arrive.
        losses.record(netHandle.netId);
        if (pendingId === netHandle.netId) {
          pendingId = 0;
        }
        if (this.adoptNewPhysicalDefault(netHandle.netId)) {
          observed = true;
          losses.confirm(this.netCoalescer.getStats().activePhysicalNetId);
          pendingId = 0;
          return;
        }
        // A real loss is information (no check may bring that network back afterwards); the loss of a secondary
        // network, or a repeat while already offline, is not.
        const decision: CoalescedNetworkDecision = this.netCoalescer.evaluate('netLost', netHandle.netId, [], '', '', '');
        noteDefault(decision);
        this.applyCoalescedNetworkDecision('netLost', netHandle.netId, decision);
      });
      conn.on('netUnavailable', () => {
        if (!isCurrent()) {
          return;
        }
        pendingId = 0;
        const decision: CoalescedNetworkDecision = this.netCoalescer.evaluate('netUnavailable', 0, [], '', '', '');
        noteDefault(decision);
        this.applyCoalescedNetworkDecision('netUnavailable', 0, decision);
      });
      subscribed = true;
    } catch (err) {
      // A synchronous failure (creation, register or a subscription): nothing stays registered, and the failure
      // is kept for a bounded retry from a later wake (rearmNetworkObserverIfFailed).
      const stillCurrent: boolean = isCurrent();
      this.unregisterNetworkObserver();
      if (stillCurrent) {
        this.networkObserverFailed = true;
      }
      const error: BusinessError = err as BusinessError;
      this.recordEvent('network', 'warn', error.code ?? -1, '[ext] registerNetworkObserver exception');
    }
  }

  // One bounded look at the default network, once per registration and only while nothing usable about the default
  // physical network has arrived (noise such as this VPN or a secondary network does not count): a physical default
  // (Wi-Fi, cellular, Ethernet; never this VPN) takes the same path a netAvailable takes, which ignores a network it
  // already knows and restores one after an offline spell. None, the VPN itself or a failed query change nothing:
  // a loss is only ever taken from netLost or netUnavailable, which keep their own meaning, and after a real loss
  // this check does not run, so a lagging read cannot bring the lost network back.
  private reconcileDefaultPhysicalNet(available: (netHandle: connection.NetHandle, bearers: Array<string>) => void): void {
    let handle: connection.NetHandle;
    try {
      handle = connection.getDefaultNetSync();
    } catch (_err) {
      return;
    }
    if (handle.netId <= 0) {
      return;
    }
    const bearers: Array<string> = this.readSafeNetBearers(handle);
    if (bearers.indexOf('VPN') >= 0 ||
      (bearers.indexOf('WIFI') < 0 && bearers.indexOf('CELLULAR') < 0 && bearers.indexOf('ETHERNET') < 0)) {
      return;
    }
    available(handle, bearers);
  }

  // Tries a failed network observer again from a wake this session already handles, at most
  // NETWORK_OBSERVER_MAX_REARMS times per session generation. Nothing after a stop, a revocation or a destroy.
  private rearmNetworkObserverIfFailed(reason: string): void {
    if (!this.networkObserverFailed || this.netConn !== null || this.destroying || this.activeGeneration <= 0 ||
      this.activeRequest === null) {
      return;
    }
    if (this.networkObserverRearmGeneration !== this.activeGeneration) {
      this.networkObserverRearmGeneration = this.activeGeneration;
      this.networkObserverRearms = 0;
    }
    if (this.networkObserverRearms >= NETWORK_OBSERVER_MAX_REARMS) {
      return;
    }
    this.networkObserverRearms += 1;
    this.recordEvent('network', 'info', 0,
      `[ext] network observer re-armed on ${reason} (${this.networkObserverRearms}/${NETWORK_OBSERVER_MAX_REARMS})`);
    this.registerNetworkObserver();
  }

  private adoptNewPhysicalDefault(lostId: number): boolean {
    if (lostId <= 0 || !this.isPhysicalNetAvailable) {
      return false;
    }
    const activeId: number = this.netCoalescer.getStats().activePhysicalNetId;
    if (activeId > 0 && activeId !== lostId) {
      return false;
    }
    let handle: connection.NetHandle;
    try {
      handle = connection.getDefaultNetSync();
    } catch (_err) {
      return false;
    }
    if (handle.netId <= 0 || handle.netId === lostId) {
      return false;
    }
    const bearers: Array<string> = this.readSafeNetBearers(handle);
    if (bearers.indexOf('VPN') >= 0 ||
        (bearers.indexOf('WIFI') < 0 && bearers.indexOf('CELLULAR') < 0 && bearers.indexOf('ETHERNET') < 0)) {
      return false;
    }
    const digest: SafePropsDigest = this.readSafeNetDigest(handle);
    const decision: CoalescedNetworkDecision = this.netCoalescer.evaluate(
      'netAvailable', handle.netId, bearers, digest.dnsSignature, digest.interfaceName, digest.routeSignature, true
    );
    if (!decision.shouldNotifyCore || !decision.effectiveAvailable) {
      return false;
    }
    this.applyCoalescedNetworkDecision('netAvailable', handle.netId, decision);
    return true;
  }

  private isDefaultPhysicalNet(candidateNetId: number, lostMetadata: boolean = false): boolean {
    if (candidateNetId <= 0) {
      return false;
    }
    try {
      const defNet: connection.NetHandle = connection.getDefaultNetSync();
      // Late properties for a lost network require fresh proof. A new
      // netAvailable is sufficient even when the system default is the VPN.
      if (lostMetadata) {
        return defNet.netId === candidateNetId;
      }
      if (defNet.netId <= 0) {
        return true;
      }
      if (defNet.netId === candidateNetId) {
        return true;
      }
      const defBearers: Array<string> = this.readSafeNetBearers(defNet);
      if (defBearers.indexOf('VPN') >= 0) {
        return true;
      }
      return false;
    } catch (_err) {
      return !lostMetadata;
    }
  }

  private applyCoalescedNetworkDecision(
    eventLabel: string,
    rawNetId: number,
    decision: CoalescedNetworkDecision
  ): void {
    // Duplicate callbacks are counted by the coalescer. Avoid a log and a
    // bridge write per ignored event when network properties are noisy.
    if (this.destroying || decision.changeKind === 'NONE') {
      return;
    }
    const level: 'info' | 'warn' = decision.changeKind === 'OFFLINE' ? 'warn' : 'info';
    this.recordEvent(
      'network',
      level,
      0,
      `[ext] ${eventLabel} netId=${rawNetId} kind=${decision.changeKind} decision=${decision.reason} notify=${decision.shouldNotifyCore}`
    );
    const prevNetAvail: boolean = this.isPhysicalNetAvailable;
    const switchedDuringTransfer: boolean = prevNetAvail && this.screenOffIdleTimerId >= 0 &&
      !this.lastScreenActive && this.screenOffCooldownStep > 0;
    if (prevNetAvail && (decision.changeKind === 'OFFLINE' || decision.changeKind === 'HARD_SWITCH')) {
      this.suspendedTransferAtMs = switchedDuringTransfer ? this.lastTrafficActiveAtMs : 0;
    }
    if (decision.changeKind === 'OFFLINE') {
      this.isPhysicalNetAvailable = false;
      if (this.recoveryExecutor !== null) {
        const rePause: boolean = this.pausedOfflineRebuildId > 0 &&
          this.recoveryExecutor.getStats().episodeStage === 'RECOVERY_SCHEDULED';
        this.recoveryExecutor.setNetworkAvailable(false, decision.networkEpoch);
        if (rePause) {
          this.persistPausedRebuild(this.activeGeneration, this.pausedOfflineRebuildId, true);
        }
      }
    } else if (decision.changeKind === 'RESTORED' || decision.changeKind === 'HARD_SWITCH') {
      this.isPhysicalNetAvailable = true;
      if (this.recoveryExecutor !== null) {
        // Resumes ONLY if a genuine fault episode was previously deferred while offline;
        // normal healthy switches NEVER trigger or consume fault recovery tiers.
        this.recoveryExecutor.setNetworkAvailable(true, decision.networkEpoch);
      }
    } else if (decision.changeKind === 'SOFT_DNS_ROUTE') {
      if (this.recoveryExecutor !== null) {
        this.recoveryExecutor.onNetworkEpochChanged(decision.networkEpoch);
      }
    }
    if (prevNetAvail !== this.isPhysicalNetAvailable ||
      (decision.changeKind === 'HARD_SWITCH' && this.screenOffIdleTimerId >= 0)) {
      this.reevaluateExtensionPowerPolicy(`net:${decision.changeKind}`);
    }
    if (!decision.shouldNotifyCore) {
      return;
    }
    if (!this.coreRunning) {
      // If core previously exited unexpectedly while offline, trigger L2 restart once network returns.
      if (
        decision.effectiveAvailable &&
        this.coreEnabledForSession &&
        this.autoReconnectEnabled !== false &&
        !this.destroying &&
        this.currentTunFd >= 0 &&
        this.recoveryExecutor !== null
      ) {
        this.recoveryExecutor.reportFault(
          this.activeGeneration,
          `core_down_restore:${Date.now()}:${decision.effectiveNetId}`,
          'ERR_CORE_NOT_RUNNING',
          'core_not_running_on_network_restore',
          'LEVEL_2_CORE_RESTART'
        );
      }
      return;
    }
    if (decision.effectiveAvailable) {
      this.shareNetworkResolvers(); // first: the notification makes the core look names up again
    }
    const payload: string = decision.coreNetPayload.length > 0
      ? decision.coreNetPayload
      : decision.effectiveBearer;
    const res: NativeCoreActionResult = NativeCoreAdapter.notifyNetworkChange(
      decision.physicalIdentityChanged === true ? `${payload}|physical` : payload,
      decision.effectiveNetId,
      decision.effectiveAvailable
    );
    if (!res.ok && this.recoveryExecutor !== null && this.autoReconnectEnabled !== false && decision.effectiveAvailable) {
      this.recoveryExecutor.reportFault(
        this.activeGeneration,
        `net_notify_fail:${Date.now()}:${res.errorCode}`,
        res.errorCode.length > 0 ? res.errorCode : 'ERR_NET_NOTIFY',
        res.errorMessage,
        'LEVEL_1_OUTBOUND_RESET'
      );
    }
    this.captureAndPersistCoreMetrics(`${eventLabel}:${decision.changeKind}:${decision.effectiveNetId}`);
  }

  // Tells the core the resolvers of the physical network itself. It asks them for names of the local network, and when
  // the public resolver does not answer (core/mini-box/directdns). The addresses go to the core in this process only:
  // never into a log, an event or a snapshot. An unchanged list is not told again; a core that just started knows none.
  private shareNetworkResolvers(started: boolean = false, known?: connection.ConnectionProperties): void {
    if (started) {
      this.sharedResolvers = '';
    }
    const netId: number = this.netCoalescer.getStats().activePhysicalNetId;
    if (!this.coreRunning || this.destroying || netId <= 0) {
      return;
    }
    const addresses: Array<string> = [];
    try {
      let props: connection.ConnectionProperties | undefined = known;
      if (props === undefined) {
        const handle: connection.NetHandle | undefined =
          connection.getAllNetsSync().find((net: connection.NetHandle): boolean => net.netId === netId);
        props = handle !== undefined ? connection.getConnectionPropertiesSync(handle) : undefined;
      }
      const dnses: Array<connection.NetAddress> = props?.dnses ?? [];
      for (let i = 0; i < dnses.length; i++) {
        const address: string = (dnses[i]?.address ?? '').trim();
        if (/^[0-9A-Fa-f:.]{2,45}$/.test(address) && addresses.indexOf(address) < 0) {
          addresses.push(address);
        }
      }
    } catch (_err) {
      // Unknown: those of the network before are of no use here, so the core forgets them.
      addresses.length = 0;
    }
    const list: string = addresses.length > 0 ? `${netId}|${addresses.join(',')}` : '';
    if (list === this.sharedResolvers) {
      return;
    }
    const res: NativeCoreActionResult = NativeCoreAdapter.notifyNetworkChange(`RESOLVERS|${addresses.join(',')}`, netId, true);
    this.sharedResolvers = res.ok ? list : '';
  }

  private readSafeNetBearers(netHandle: connection.NetHandle): Array<string> {
    try {
      const caps: connection.NetCapabilities = connection.getNetCapabilitiesSync(netHandle);
      return this.mapBearers(caps.bearerTypes);
    } catch (_err) {
      return [];
    }
  }

  private readSafeNetDigest(netHandle: connection.NetHandle): SafePropsDigest {
    try {
      const props: connection.ConnectionProperties = connection.getConnectionPropertiesSync(netHandle);
      return this.extractSafePropsDigest(props);
    } catch (_err) {
      return { interfaceName: '', dnsSignature: '', routeSignature: '' };
    }
  }

  private extractSafePropsDigest(props: connection.ConnectionProperties | undefined | null): SafePropsDigest {
    if (props === undefined || props === null) {
      return { interfaceName: '', dnsSignature: '', routeSignature: '' };
    }
    const ifName: string = props.interfaceName ?? '';
    const dnsSeen: Set<string> = new Set<string>();
    const dnsList: Array<string> = [];
    if (props.dnses !== undefined && props.dnses !== null) {
      for (let i = 0; i < props.dnses.length; i++) {
        const addr: string = (props.dnses[i]?.address ?? '').trim();
        if (addr.length > 0 && !dnsSeen.has(addr)) {
          dnsSeen.add(addr);
          dnsList.push(addr);
        }
      }
    }
    dnsList.sort();

    // Hash ONLY default routes (isDefaultRoute === true) to ignore transient IPv6 link-local /
    // neighbor / per-prefix route churn that otherwise causes redundant SOFT_DNS_ROUTE resets.
    const routeSeen: Set<string> = new Set<string>();
    const routeList: Array<string> = [];
    if (props.routes !== undefined && props.routes !== null) {
      for (let i = 0; i < props.routes.length; i++) {
        const r = props.routes[i];
        if (!r || !r.isDefaultRoute) {
          continue;
        }
        const dst: string = r.destination?.address?.address ?? '';
        const plen: number = r.destination?.prefixLength ?? 0;
        const gw: string = r.gateway?.address ?? '';
        const tuple: string = `${dst}/${plen}>${gw}:D`;
        if (!routeSeen.has(tuple)) {
          routeSeen.add(tuple);
          routeList.push(tuple);
        }
      }
    }
    routeList.sort();

    // Hash DNS and default-route tuples so ISP IPs/gateways never leave the device in logs or snapshots.
    const dnsSig: string = dnsList.length > 0 ? `d${dnsList.length}:${this.hashString(dnsList.join(','))}` : '';
    const routeSig: string = routeList.length > 0 ? `r${routeList.length}:${this.hashString(routeList.join(','))}` : '';
    return {
      interfaceName: ifName,
      dnsSignature: dnsSig,
      routeSignature: routeSig
    };
  }

  private hashString(raw: string): string {
    let hash: number = 5381;
    for (let i = 0; i < raw.length; i++) {
      hash = (((hash << 5) - hash) + raw.charCodeAt(i)) >>> 0;
    }
    return hash.toString(16);
  }

  private unregisterNetworkObserver(): void {
    this.networkObserverSeq += 1;
    // An intentional unregister (stop, destroy, a new registration) is not a failure to retry.
    this.networkObserverFailed = false;
    if (this.netConn === null) {
      return;
    }
    try {
      this.netConn.unregister((_err: BusinessError) => {
        // best-effort cleanup
      });
    } catch (_err) {
      // ignore unregister exception during teardown
    }
    this.netConn = null;
  }

  private mapBearers(types: Array<connection.NetBearType>): Array<string> {
    const labels: Array<string> = [];
    for (let i = 0; i < types.length; i++) {
      const t: connection.NetBearType = types[i];
      if (t === connection.NetBearType.BEARER_CELLULAR) {
        labels.push('CELLULAR');
      } else if (t === connection.NetBearType.BEARER_WIFI) {
        labels.push('WIFI');
      } else if (t === connection.NetBearType.BEARER_ETHERNET) {
        labels.push('ETHERNET');
      } else if (t === connection.NetBearType.BEARER_VPN) {
        labels.push('VPN');
      } else {
        labels.push(`OTHER(${t})`);
      }
    }
    return labels;
  }

  // `ownReleaseUnconfirmed`: this process saw an earlier LinkFlow handle's destroy() rejected (hadUnconfirmedOwnRelease).
  private explainVpnError(code: number, isAllowListScope: boolean = false, ownReleaseUnconfirmed: boolean = false): string {
    switch (code) {
      case 2200001:
        return isAllowListScope
          ? '2200001: 系统拒绝了当前应用分流配置（所选预设应用可能未在本机安装，或系统未接受该应用标识）。已保持断开，未自动退回全设备代理；可取消勾选对应应用或一键撤回。'
          : '2200001: Invalid parameter value in VpnConfig.';
      case 2200002:
        return '2200002: Cannot connect to VPN system service.';
      case 2200003:
        // A system internal error. It alone proves neither a leftover session nor missing IPv6 support.
        return '2200003: The VPN system service reported an internal error; the code alone does not show the cause.';
      case 2203001:
        return '2203001: VPN creation denied (check device user type / non-GUEST).';
      case 2203002:
        // The system already holds a VPN: an earlier session it has not released, or another app's. Only this
        // process's own destroy() results can tell the first apart, and no other connection is ever closed.
        return ownReleaseUnconfirmed
          ? '2203002: The system already holds a VPN. An earlier LinkFlow release was not confirmed by the system, so it may still be held; another VPN app is also possible. No existing VPN was closed.'
          : '2203002: The system already holds a VPN: an earlier LinkFlow session not yet released, or another VPN app. No existing VPN was closed.';
      default:
        return isAllowListScope
          ? `VPN error code=${code}（系统未接受当前所选应用范围，未自动退回全设备代理）`
          : `VPN error code=${code}`;
    }
  }

  private saveExtensionSnapshot(snapshot: ExtensionRuntimeSnapshot, forceWrite: boolean = false): boolean {
    if (this.bridge === null) {
      return false;
    }
    return forceWrite ? this.bridge.saveExtensionSnapshot(snapshot, true) : this.bridge.saveExtensionSnapshot(snapshot);
  }

  private publishStateEvent(code: number, note: string): void {
    try {
      const selfBundle: string = this.context.extensionAbilityInfo?.bundleName ?? 'com.qiulei.linkflow';
      const data: string = VpnEventProtocol.serializePayload({
        epoch: this.activeGeneration,
        requestId: this.activeRequestId,
        code: code,
        tunFd: this.currentTunFd,
        coreRunning: this.coreRunning,
        note: note,
        sentAtMs: Date.now()
      });
      commonEventManager.publish(
        VPN_STATE_COMMON_EVENT,
        {
          bundleName: selfBundle,
          code: code,
          data: data
        },
        (_err: BusinessError) => {
          // best-effort state push; atomic snapshot remains source of truth on reconcile
        }
      );
    } catch (_err) {
      // never interrupt VPN lifecycle on CommonEvent publish failure
    }
  }

  private recordEvent(
    category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system',
    level: 'info' | 'warn' | 'error',
    code: number,
    message: string
  ): void {
    const now: number = Date.now();
    this.extEventSeq += 1;
    hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s] code=%{public}d %{public}s', category, code, message);
    if (this.bridge !== null) {
      const event: ProbeEvent = {
        id: `ext_${now}_${this.extEventSeq}`,
        timestampMs: now,
        category: category,
        source: 'extension',
        level: level,
        code: code,
        message: message
      };
      this.bridge.appendEvent(event);
    }
  }
}
