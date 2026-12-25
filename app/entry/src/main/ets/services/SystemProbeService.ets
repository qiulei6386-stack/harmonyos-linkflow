import { vpnExtension, connection } from '@kit.NetworkKit';
import { NetworkLossHistory } from '../core/NetworkEventCoalescer';
import { Want, bundleManager, common } from '@kit.AbilityKit';
import { BusinessError, batteryInfo, commonEventManager, deviceInfo, power, thermal } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppVisibilityOutcome,
  ConnectionState,
  DesiredVpnAction,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase,
  SystemVpnActiveCheck,
  VpnDestroyResult,
  createDefaultExtensionSnapshot,
  createDefaultUiControlState
} from '../common/ProbeModels';
import type {
  AppVisibilityItem,
  ExtensionRuntimeSnapshot,
  NetworkEventRecord,
  PowerSnapshot,
  ProbeEvent,
  UiRuntimeCommand,
  UiVpnControlState,
  VpnProbeRequest,
  VpnProbeSnapshot,
  VpnProcessLinkReport
} from '../common/ProbeModels';
import { PrivacyConsent } from '../common/PrivacyConsent';
import { ProbeBridge } from '../common/ProbeBridge';
import { VpnConfigRules } from '../common/VpnConfigRules';
import { VpnStateReconciler } from '../common/VpnStateReconciler';
import { AppVisibilityClassifier } from '../common/AppVisibilityClassifier';
import { SystemDiagnosticsParser } from '../common/SystemDiagnosticsParser';
import { VPN_STATE_COMMON_EVENT, VpnEventProtocol } from '../common/VpnEventProtocol';
import type { CrossProcessStatePayload } from '../common/VpnEventProtocol';
import { VpnProcessLink } from './VpnProcessLink';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowProbeSvc';
const VPN_EXT_ABILITY_NAME: string = 'LinkFlowVpnExtensionAbility';
// A network monitor whose registration failed is started again at most this many times per service, and only from
// a wake the UI already handles (screen on, foreground): never from a timer or a poll.
const NETWORK_MONITOR_MAX_REARMS: number = 3;

export class SystemProbeService {
  private readonly privacyGrant: string;
  private readonly context: common.UIAbilityContext;
  private readonly bridge: ProbeBridge;
  private vpnProcessLink: VpnProcessLink | null = null;
  private vpnProcessCutHook: (() => void) | null = null;
  /** The system itself has turned down the last request to start the VPN. */
  public startRefused: boolean = false;
  private vpnObserver: vpnExtension.VpnObserver | null = null;
  private authCallbackRegistered: boolean = false;
  private netConn: connection.NetConnection | null = null;
  private networkMonitorSeq: number = 0;
  // Set only when a registration failed (an intentional stop clears it).
  private networkMonitorFailed: boolean = false;
  private networkMonitorRearms: number = 0;
  private extEventSubscriber: commonEventManager.CommonEventSubscriber | null = null;
  private extSubSeq: number = 0;
  private powerEventSubscriber: commonEventManager.CommonEventSubscriber | null = null;
  private powerSubSeq: number = 0;
  private thermalCallbackRegistered: boolean = false;
  private disposed: boolean = false;
  private selfBundleName: string = 'com.qiulei.linkflow';
  private networkEvents: Array<NetworkEventRecord> = [];
  private appVisibilityChecks: Array<AppVisibilityItem> = [];
  private lastPowerSnapshot: PowerSnapshot | null = null;
  private screenEventAtMs: number = -1;
  private thermalEventAtMs: number = -1;
  private thermalSampleAtMs: number = -1;
  private lastThermalLevel: number = -1;
  private lastSystemPowerMode: number = -1;
  private sessionGeneration: number = 0;
  private lastOsVpnCheck: SystemVpnActiveCheck = SystemVpnActiveCheck.UNAVAILABLE;
  private lastOsVpnCheckGen: number = 0;
  private lastOsVpnCheckRequestId: string = '';
  private inFlightOsCheckKey: string = '';
  private inFlightOsCheckPromise: Promise<SystemVpnActiveCheck> | null = null;
  private retiredStartCheckEpoch: number = 0;
  private pauseCheckKey: string = '';
  private pauseCheckPromise: Promise<number> | null = null;
  private uiEventSeq: number = 0;
  private onNetworkEventHook: ((eventType: string, netId: number, bearers: Array<string>) => void) | null = null;

  public constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.bridge = new ProbeBridge(context.filesDir, 'ui');
    this.selfBundleName = context.abilityInfo.bundleName;

    this.privacyGrant = PrivacyConsent.grant(context);
    if (this.privacyGrant.length === 0) {
      return;
    }
    const prevUi: UiVpnControlState = this.bridge.loadUiControlState();
    const prevExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    this.sessionGeneration = Math.max(prevUi.generation, prevExt.generation);
    this.vpnProcessLink = new VpnProcessLink(context, this.selfBundleName, VPN_EXT_ABILITY_NAME, (code: number, message: string): void => {
      this.appendUiEvent('vpn', code === 0 ? 'info' : 'warn', code, message);
    }, (): void => {
      if (this.vpnProcessCutHook !== null) {
        this.vpnProcessCutHook();
      }
    });
  }

  public getBridge(): ProbeBridge {
    return this.bridge;
  }

  public getVpnProcessLink(): VpnProcessLinkReport | null {
    return this.vpnProcessLink !== null ? this.vpnProcessLink.report() : null;
  }

  /** The system has cut the connection to the VPN process, most often because that process is gone. */
  public setVpnProcessCutHook(hook: (() => void) | null): void {
    this.vpnProcessCutHook = hook;
  }

  /** Holds on to the VPN process (see VpnProcessLink) once it has written something for the session the user wants. */
  public holdVpnProcess(ext: ExtensionRuntimeSnapshot): void {
    if (this.vpnProcessLink === null || !ext.extensionAlive ||
      (ext.lifecycleState !== ExtensionLifecycleState.CREATED && ext.lifecycleState !== ExtensionLifecycleState.ACTIVE)) {
      return;
    }
    const ui: UiVpnControlState = this.bridge.loadUiControlState();
    if (ui.desiredAction === DesiredVpnAction.START && ui.generation === ext.generation && ui.requestId === ext.requestId) {
      this.vpnProcessLink.hold(ext.generation, ext.requestId, ext.updatedAtMs);
    }
  }

  public getLastOsVpnCheck(): SystemVpnActiveCheck {
    return this.lastOsVpnCheck;
  }

  public invalidateOsVpnCheckCache(baseline?: ExtensionRuntimeSnapshot): void {
    // A pre-hide NO_VPN must not be shared by a post-wake check with a newer
    // baseline: that caller could otherwise erase the newer ACTIVE snapshot.
    if (baseline !== undefined && this.inFlightOsCheckPromise) {
      this.retireTimedOutStartCheck(baseline.generation, baseline.requestId, this.bridge.loadUiControlState());
    }
    this.lastOsVpnCheck = SystemVpnActiveCheck.UNAVAILABLE;
    this.lastOsVpnCheckGen = 0;
    this.lastOsVpnCheckRequestId = '';
  }

  public retireTimedOutStartCheck(generation: number, requestId: string, ui: UiVpnControlState): void {
    // Only detach the expired START. Never discard a newer check or an active STOP.
    if (ui.desiredAction !== DesiredVpnAction.START || ui.generation !== generation ||
      (ui.requestId.length > 0 && requestId.length > 0 && ui.requestId !== requestId)) {
      return;
    }
    const key: string = `${generation}|${ui.requestId}|${DesiredVpnAction.START}|${generation}|${requestId}`;
    if (this.inFlightOsCheckPromise && this.inFlightOsCheckKey === key) {
      this.retiredStartCheckEpoch = (this.retiredStartCheckEpoch ?? 0) + 1;
      this.inFlightOsCheckPromise = null;
      this.inFlightOsCheckKey = '';
    }
  }

  public setNetworkEventHook(
    hook: ((eventType: string, netId: number, bearers: Array<string>) => void) | null
  ): void {
    this.onNetworkEventHook = hook;
  }

  /**
   * Re-arms app-private CommonEvent subscription on connect & foreground resume so
   * subscriptions dropped while UI was backgrounded/frozen are cleanly restored.
   */
  public rearmExtensionStateSubscription(
    onPush: (payload: CrossProcessStatePayload) => void
  ): void {
    this.unsubscribeExtensionState();
    if (this.disposed) {
      return;
    }
    // Connect and foreground resume are also the UI's own chance to restore a network monitor whose registration failed.
    if (this.networkMonitorFailed === true) {
      this.rearmNetworkMonitorIfFailed('resume');
    }
    const mySeq: number = ++this.extSubSeq;
    try {
      const subInfo: commonEventManager.CommonEventSubscribeInfo = {
        events: [VPN_STATE_COMMON_EVENT],
        publisherBundleName: this.selfBundleName
      };
      commonEventManager.createSubscriber(subInfo).then((subscriber: commonEventManager.CommonEventSubscriber) => {
        if (this.disposed || mySeq !== this.extSubSeq) {
          return;
        }
        this.extEventSubscriber = subscriber;
        commonEventManager.subscribe(subscriber, (err: BusinessError, data: commonEventManager.CommonEventData) => {
          if (this.disposed || mySeq !== this.extSubSeq || (err && err.code !== 0)) {
            return;
          }
          const parsed: CrossProcessStatePayload | null = VpnEventProtocol.parsePayload(data.data);
          if (parsed !== null) {
            onPush(parsed);
          }
        });
      }).catch((err: BusinessError) => {
        if (this.disposed || mySeq !== this.extSubSeq) {
          return;
        }
        this.appendUiEvent('vpn', 'warn', err.code ?? -1, '[ui] CommonEvent createSubscriber failed');
      });
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('vpn', 'warn', error.code ?? -1, '[ui] rearmExtensionStateSubscription exception');
    }
  }

  public unsubscribeExtensionState(): void {
    this.extSubSeq += 1;
    const sub: commonEventManager.CommonEventSubscriber | null = this.extEventSubscriber;
    this.extEventSubscriber = null;
    if (sub === null) {
      return;
    }
    try {
      commonEventManager.unsubscribe(sub, (_err: BusinessError) => {
        // best-effort cleanup
      });
    } catch (_err) {
      // ignore cleanup error
    }
  }

  public getSelfBundleName(): string {
    return this.selfBundleName;
  }

  public getFilesDir(): string {
    return this.context.filesDir;
  }

  /**
   * Returns the real installed HAP versionName and versionCode read from HarmonyOS bundleManager.
   * Never fabricates or hardcodes a formal release version when reading fails.
   */
  public getInstalledVersionDisplay(): string {
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
      );
      const name: string = typeof info.versionName === 'string' && info.versionName.trim().length > 0
        ? info.versionName.trim()
        : '';
      const code: number = typeof info.versionCode === 'number' && info.versionCode > 0
        ? info.versionCode
        : 0;
      if (name.length > 0) {
        return code > 0 ? `${name} (${code})` : name;
      }
      if (code > 0) {
        return `Build ${code}`;
      }
      return '版本未获取';
    } catch (_err) {
      return '版本未获取';
    }
  }

  public clearEvents(): boolean {
    this.networkEvents = [];
    this.appVisibilityChecks = [];
    return this.bridge.clearEvents();
  }

  public readSnapshot(): VpnProbeSnapshot {
    const uiCtrl: UiVpnControlState = this.bridge.loadUiControlState();
    const extSnap: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    const latestGen: number = Math.max(uiCtrl.generation, extSnap.generation);
    const ownerChanged: boolean = this.lastOsVpnCheckGen === uiCtrl.generation &&
      (this.lastOsVpnCheckRequestId ?? '').length > 0 && (uiCtrl.requestId ?? '').length > 0 &&
      this.lastOsVpnCheckRequestId !== uiCtrl.requestId;
    const effectiveOsCheck: SystemVpnActiveCheck =
      ownerChanged || (this.lastOsVpnCheckGen !== undefined && this.lastOsVpnCheckGen > 0 && latestGen > this.lastOsVpnCheckGen)
        ? SystemVpnActiveCheck.UNAVAILABLE
        : this.lastOsVpnCheck;
    return this.bridge.loadReconciledSnapshot(effectiveOsCheck);
  }

  private currentPauseSession(ui: UiVpnControlState, ext: ExtensionRuntimeSnapshot): boolean {
    return !this.disposed && ui.desiredAction === DesiredVpnAction.START && !ui.stopConfirmedBySystem &&
      ui.phase !== Stage1ProbePhase.AUTH_DENIED && ui.phase !== Stage1ProbePhase.STOPPING &&
      ui.phase !== Stage1ProbePhase.ERROR && ui.generation === ext.generation && ui.requestId === ext.requestId &&
      this.sessionGeneration <= ui.generation && PrivacyConsent.isCurrent(this.context, this.privacyGrant);
  }

  private authorizedPause(ui: UiVpnControlState): boolean {
    const prefs = this.bridge.loadRuntimePreferences();
    return ui.authorizationGranted === true && (prefs === null || prefs.generation < ui.generation ||
      (prefs.generation === ui.generation && prefs.autoReconnectEnabled));
  }

  // One foreground challenge, never a heartbeat. A metrics command lives outside the critical
  // FIFO. Keep the current UI identity and any pending visibility hint when coalescing it.
  private async checkPausedExtension(ext: ExtensionRuntimeSnapshot): Promise<number> {
    const key: string = `${ext.generation}|${ext.requestId}|${ext.recoverySummary?.pausedRebuildOperationId}`;
    if (this.pauseCheckPromise !== null && this.pauseCheckKey === key) {
      return this.pauseCheckPromise;
    }
    const previous: UiRuntimeCommand | null = this.bridge.loadUiRuntimeCommand();
    const queue = this.bridge.loadCriticalCommandQueue();
    if (queue.generation > ext.generation || (previous !== null && previous.generation > ext.generation)) {
      return -1;
    }
    if (previous !== null && previous.action !== 'SYNC_METRICS') {
      return 0;
    }
    const handled: number = ext.lastHandledCmdSeq ?? 0;
    let floor: number = Math.max(handled, previous?.seq ?? 0);
    let pendingVisibility: boolean | undefined = previous !== null && previous.generation === ext.generation &&
      previous.seq > handled ? previous.uiVisible : undefined;
    for (let i = 0; i < queue.entries.length; i++) {
      const queued: UiRuntimeCommand = queue.entries[i];
      floor = Math.max(floor, queued.seq);
      if (queued.generation === ext.generation && queued.action === 'UPDATE_POWER_MODE' &&
        queued.uiVisible !== undefined && queued.seq > (previous?.seq ?? 0)) {
        pendingVisibility = undefined;
      }
    }
    const command: UiRuntimeCommand = {
      generation: ext.generation, seq: floor + 1, action: 'SYNC_METRICS', updatedAtMs: Date.now(),
      uiVisible: pendingVisibility
    };
    if (!this.bridge.saveUiRuntimeCommandDetailed(command).ok) {
      return 0;
    }
    const wait: Promise<number> = new Promise<number>((resolve: (value: number) => void) => {
      setTimeout(() => { resolve(command.seq); }, 750);
    });
    this.pauseCheckKey = key;
    this.pauseCheckPromise = wait;
    try {
      return await wait;
    } finally {
      if (this.pauseCheckPromise === wait) {
        this.pauseCheckPromise = null;
        this.pauseCheckKey = '';
      }
    }
  }

  /** @param unseen a page in the background asks: what it finds out has yet to reach the user (ProbeBridge.setEndedSessionAside). */
  public async refreshSnapshotWithSystemCheck(unseen: boolean = false): Promise<VpnProbeSnapshot> {
    if (!unseen && typeof this.bridge.forgetEndedSession === 'function') {
      this.bridge.forgetEndedSession();
    }
    const current: VpnProbeSnapshot = this.readSnapshot();
    const uiControl: UiVpnControlState = this.bridge.loadUiControlState();
    const extBefore: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    const hasPersistedActiveExt: boolean = extBefore.extensionAlive ||
      extBefore.tunFd >= 0 ||
      extBefore.lifecycleState === ExtensionLifecycleState.ACTIVE ||
      extBefore.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
      extBefore.phase === Stage1ProbePhase.STOPPING ||
      extBefore.coreRunning === true;
    const hasPersistedActiveUi: boolean =
      uiControl.desiredAction === DesiredVpnAction.START &&
      (uiControl.phase === Stage1ProbePhase.TUN_PROBE_ACTIVE ||
        uiControl.connectionStateMirror === ConnectionState.CONNECTED);
    const needsOsCheck: boolean =
      current.phase === Stage1ProbePhase.STOPPING ||
      current.phase === Stage1ProbePhase.TUN_PROBE_ACTIVE ||
      (uiControl.desiredAction === DesiredVpnAction.STOP && uiControl.phase === Stage1ProbePhase.STOPPING) ||
      (uiControl.desiredAction !== DesiredVpnAction.STOP && (hasPersistedActiveExt || hasPersistedActiveUi));

    if (needsOsCheck) {
      const checkGen: number = uiControl.generation;
      const checkReqId: string = uiControl.requestId;
      const checkAction: DesiredVpnAction = uiControl.desiredAction;
      const checkExtGen: number = extBefore.generation;
      const checkExtReqId: string = extBefore.requestId;
      const checkExtLifecycle: ExtensionLifecycleState = extBefore.lifecycleState;
      const checkExtUpdatedAtMs: number = extBefore.updatedAtMs;
      const checkKey: string = `${checkGen}|${checkReqId}|${checkAction}|${checkExtGen}|${checkExtReqId}`;
      const checkEpoch: number = this.retiredStartCheckEpoch ?? 0;

      let osCheck: SystemVpnActiveCheck;
      if (
        this.inFlightOsCheckPromise !== undefined &&
        this.inFlightOsCheckPromise !== null &&
        this.inFlightOsCheckKey === checkKey
      ) {
        osCheck = await this.inFlightOsCheckPromise;
      } else {
        const osPromise: Promise<SystemVpnActiveCheck> = this.checkSystemVpnActive();
        this.inFlightOsCheckKey = checkKey;
        this.inFlightOsCheckPromise = osPromise;
        try {
          osCheck = await osPromise;
        } finally {
          if (this.inFlightOsCheckPromise === osPromise) {
            this.inFlightOsCheckPromise = null;
            this.inFlightOsCheckKey = '';
          }
        }
      }

      if (checkAction === DesiredVpnAction.START && checkEpoch !== (this.retiredStartCheckEpoch ?? 0)) {
        return this.readSnapshot();
      }
      let latestUi: UiVpnControlState = this.bridge.loadUiControlState();
      let latestExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
      const uiSessionReplaced: boolean =
        latestUi.generation !== checkGen ||
        latestUi.desiredAction !== checkAction ||
        (checkReqId.length > 0 && latestUi.requestId !== checkReqId);
      const extRequestChanged: boolean =
        checkExtReqId.length > 0 &&
        latestExt.requestId.length > 0 &&
        latestExt.requestId !== checkExtReqId;
      const extLifecycleChanged: boolean = latestExt.lifecycleState !== checkExtLifecycle;
      const sameSessionActivated: boolean =
        !uiSessionReplaced &&
        latestExt.generation === checkExtGen &&
        !extRequestChanged &&
        checkExtLifecycle !== ExtensionLifecycleState.ACTIVE &&
        latestExt.lifecycleState === ExtensionLifecycleState.ACTIVE &&
        latestExt.extensionAlive;
      const extSessionReplaced: boolean =
        latestExt.generation > checkExtGen ||
        extRequestChanged ||
        (extLifecycleChanged && !sameSessionActivated);
      const sameSessionHeartbeat: boolean =
        !uiSessionReplaced &&
        !extSessionReplaced &&
        latestExt.generation === checkExtGen &&
        latestExt.extensionAlive &&
        latestExt.lifecycleState === ExtensionLifecycleState.ACTIVE &&
        latestExt.updatedAtMs > checkExtUpdatedAtMs;

      if (uiSessionReplaced || extSessionReplaced) {
        // Stale async OS result: a newer session started or the extension changed lifecycle/request;
        // never clobber the newer session or overwrite lastOsVpnCheck with outdated results.
        return this.readSnapshot();
      }

      // Do not retire a fresh start, clear its staged configuration or
      // consume another request's teardown result on a generation collision.
      const differentOwner: boolean = VpnStateReconciler.hasOwnerConflict(latestUi.generation, latestUi.requestId, latestExt);
      if (differentOwner && latestUi.desiredAction === DesiredVpnAction.START) {
        return this.readSnapshot();
      }

      if (!differentOwner && (sameSessionHeartbeat || sameSessionActivated) && osCheck === SystemVpnActiveCheck.NO_VPN) {
        // Ambiguous race: OS returned NO_VPN while the exact same live extension just activated or
        // emitted a fresh ACTIVE heartbeat. Do NOT destructively wipe disk or poison cache with NO_VPN;
        // leave UNAVAILABLE so a bounded follow-up OS check confirms cleanly.
        return this.readSnapshot();
      }

      // NO_VPN is expected while an offline L3 waits with no TUN. A stale disk record alone
      // cannot earn another window: require a new, same-operation metrics receipt.
      let abandonedPause: boolean = false;
      const paused: boolean = latestExt.recoverySummary?.episodeStage === 'OFFLINE_PAUSED' &&
        VpnStateReconciler.isPausedOfflineRebuild(latestExt);
      if (osCheck === SystemVpnActiveCheck.NO_VPN && paused && latestUi.desiredAction === DesiredVpnAction.START) {
        if (!this.currentPauseSession(latestUi, latestExt)) {
          return this.readSnapshot();
        }
        const now: number = Date.now();
        let live: boolean = this.authorizedPause(latestUi);
        if (live && !VpnStateReconciler.isSameGenerationRebuildInFlight(latestExt, now)) {
          const opId: number = latestExt.recoverySummary?.pausedRebuildOperationId ?? 0;
          const uiStamp: number = latestUi.updatedAtMs;
          const expected: number = await this.checkPausedExtension(latestExt);
          latestUi = this.bridge.loadUiControlState();
          latestExt = this.bridge.loadExtensionSnapshot();
          if (expected < 0 || latestUi.generation !== checkGen || latestUi.requestId !== checkReqId ||
            latestUi.updatedAtMs !== uiStamp || !this.currentPauseSession(latestUi, latestExt) ||
            !this.authorizedPause(latestUi) ||
            !VpnStateReconciler.isPausedOfflineRebuild(latestExt) ||
            latestExt.recoverySummary?.pausedRebuildOperationId !== opId) {
            return this.readSnapshot();
          }
          live = expected > 0 && latestExt.updatedAtMs >= now &&
            latestExt.lastHandledCmdAction === 'SYNC_METRICS' && (latestExt.lastHandledCmdSeq ?? 0) >= expected &&
            VpnStateReconciler.isSameGenerationRebuildInFlight(latestExt, Date.now());
        }
        if (live) {
          osCheck = SystemVpnActiveCheck.UNAVAILABLE;
        } else {
          abandonedPause = true;
        }
      } else if (
        osCheck === SystemVpnActiveCheck.NO_VPN &&
        !paused &&
        latestUi.desiredAction !== DesiredVpnAction.STOP &&
        VpnStateReconciler.isSameGenerationRebuildInFlight(latestExt, Date.now())
      ) {
        osCheck = SystemVpnActiveCheck.UNAVAILABLE;
      }

      // Same-session heartbeat with VPN_STILL_ACTIVE corroborates (never supersedes!) the OS result!
      this.lastOsVpnCheck = osCheck;
      this.lastOsVpnCheckGen = Math.max(latestUi.generation, latestExt.generation);
      this.lastOsVpnCheckRequestId = latestUi.requestId;

      if (
        latestUi.desiredAction === DesiredVpnAction.STOP &&
        latestUi.generation === checkGen &&
        (checkReqId.length === 0 || latestUi.requestId === checkReqId) &&
        osCheck === SystemVpnActiveCheck.NO_VPN
      ) {
        const staleAbandonedStop: boolean = !differentOwner &&
          !latestUi.stopConfirmedBySystem &&
          latestUi.lastErrorCode === 0 &&
          latestExt.destroyResult !== VpnDestroyResult.FAILED &&
          (!latestExt.extensionAlive ||
            (latestExt.updatedAtMs > 0 && (Date.now() - latestExt.updatedAtMs) > 15000));
        if (latestUi.stopConfirmedBySystem || staleAbandonedStop) {
          if (latestUi.stopConfirmedBySystem && typeof this.finalizeExtensionSnapshotAfterOsStop === 'function') {
            this.finalizeExtensionSnapshotAfterOsStop(latestUi.generation, latestUi.requestId);
          } else if (staleAbandonedStop) {
            const settledGen: number = Math.max(latestUi.generation, latestExt.generation);
            const prevFd: number = latestExt.previousTunFd >= 0
              ? latestExt.previousTunFd
              : (latestExt.tunFd >= 0 ? latestExt.tunFd : -1);
            const abandonedExt: ExtensionRuntimeSnapshot = {
              generation: settledGen,
              requestId: latestExt.requestId.length > 0 ? latestExt.requestId : latestUi.requestId,
              lifecycleState: ExtensionLifecycleState.DESTROYED,
              phase: Stage1ProbePhase.IDLE,
              connectionStateMirror: ConnectionState.DISCONNECTED,
              dataPlaneAttached: false,
              coreRunning: false,
              tunFd: -1,
              previousTunFd: prevFd,
              tunMtu: latestExt.tunMtu,
              protectProcessNetStatus: latestExt.protectProcessNetStatus,
              activeSplitMode: latestExt.activeSplitMode,
              appliedSplitCount: 0,
              appliedTrustedApplications: [],
              appliedScopeFingerprint: '',
              appliedScopeSummary: '',
              extensionAlive: false,
              destroyResult: VpnDestroyResult.NONE,
              lastErrorCode: 0,
              lastErrorMessage: '',
              updatedAtMs: Date.now(),
              note: `OS verified NO_VPN after interrupted stop; cleared stale STOPPING snapshot (gen=${settledGen}).`
            };
            try {
              this.bridge.saveExtensionSnapshot(abandonedExt);
              this.bridge.clearRuntimeSingBoxConfig();
            } catch (_abandonedErr) {
              // ignore read-only test doubles
            }
          }
          const postStopExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
          if (differentOwner || postStopExt.destroyResult !== VpnDestroyResult.FAILED) {
            const settledUi: UiVpnControlState = {
              generation: latestUi.generation,
              requestId: latestUi.requestId,
              desiredAction: latestUi.stopConfirmedBySystem ? DesiredVpnAction.STOP : DesiredVpnAction.NONE,
              phase: Stage1ProbePhase.IDLE,
              connectionStateMirror: ConnectionState.DISCONNECTED,
              authorizationGranted: latestUi.authorizationGranted,
              activeSplitMode: latestUi.activeSplitMode,
              stopConfirmedBySystem: latestUi.stopConfirmedBySystem,
              lastErrorCode: 0,
              lastErrorMessage: '',
              updatedAtMs: Date.now(),
              note: latestUi.stopConfirmedBySystem
                ? `stopVpnExtensionAbility confirmed and delayed OS check verified NO_VPN (gen=${latestUi.generation}).`
                : `Interrupted stop converged to IDLE/DISCONNECTED after OS verified NO_VPN (gen=${latestUi.generation}).`
            };
            try {
              this.bridge.saveUiControlState(settledUi);
              if (typeof this.appendUiEvent === 'function') {
                this.appendUiEvent('vpn', 'info', 0, `Delayed stop verification converged to IDLE/DISCONNECTED (gen=${latestUi.generation})`);
              }
            } catch (_settleErr) {
              // ignore read-only test doubles
            }
          }
        }
      } else if (
        latestUi.desiredAction !== DesiredVpnAction.STOP &&
        osCheck === SystemVpnActiveCheck.NO_VPN
      ) {
        const sameSessionConfigMissingReclaim: boolean =
          latestUi.desiredAction === DesiredVpnAction.START &&
          latestExt.generation === latestUi.generation &&
          (latestUi.requestId.length === 0 || latestExt.requestId.length === 0 || latestExt.requestId === latestUi.requestId) &&
          latestExt.lifecycleState === ExtensionLifecycleState.ERROR &&
          latestExt.lastErrorCode === -2002 &&
          latestExt.coreErrorCode === 'ERR_CONFIG_MISSING';
        const claimsAlreadyActiveTunnel: boolean = latestExt.lifecycleState === ExtensionLifecycleState.ACTIVE &&
          (latestExt.extensionAlive || latestExt.tunFd >= 0 || latestExt.dataPlaneAttached || latestExt.coreRunning === true);
        const staleAbandonedTeardown: boolean =
          (latestExt.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
            latestExt.phase === Stage1ProbePhase.STOPPING) &&
          latestExt.destroyResult !== VpnDestroyResult.FAILED;
        const staleAbandonedStartup: boolean =
          latestExt.lifecycleState === ExtensionLifecycleState.CREATED &&
          latestExt.extensionAlive &&
          latestExt.updatedAtMs > 0 &&
          (Date.now() - latestExt.updatedAtMs) > 30000;
        const staleAbandonedUiControl: boolean =
          !sameSessionConfigMissingReclaim &&
          latestUi.desiredAction === DesiredVpnAction.START &&
          (latestUi.phase === Stage1ProbePhase.TUN_PROBE_ACTIVE ||
            latestUi.connectionStateMirror === ConnectionState.CONNECTED);
        if (!sameSessionConfigMissingReclaim && (abandonedPause || claimsAlreadyActiveTunnel || staleAbandonedTeardown || staleAbandonedStartup || staleAbandonedUiControl)) {
          const settledGen: number = Math.max(latestUi.generation, latestExt.generation);
          const prevFd: number = latestExt.previousTunFd >= 0
            ? latestExt.previousTunFd
            : (latestExt.tunFd >= 0 ? latestExt.tunFd : -1);
          const now: number = Date.now();
          const clearedExt: ExtensionRuntimeSnapshot = {
            generation: settledGen,
            requestId: latestExt.requestId.length > 0 ? latestExt.requestId : latestUi.requestId,
            lifecycleState: ExtensionLifecycleState.DESTROYED,
            phase: Stage1ProbePhase.IDLE,
            connectionStateMirror: ConnectionState.DISCONNECTED,
            dataPlaneAttached: false,
            coreRunning: false,
            tunFd: -1,
            previousTunFd: prevFd,
            tunMtu: latestExt.tunMtu,
            protectProcessNetStatus: latestExt.protectProcessNetStatus,
            activeSplitMode: latestExt.activeSplitMode,
            appliedSplitCount: 0,
            appliedTrustedApplications: [],
            appliedScopeFingerprint: '',
            appliedScopeSummary: '',
            extensionAlive: false,
            // Do NOT fabricate VpnDestroyResult.SUCCEEDED when the prior tunnel vanished externally.
            destroyResult: VpnDestroyResult.NONE,
            lastErrorCode: 0,
            lastErrorMessage: '',
            updatedAtMs: now,
            note: `OS verified zero active BEARER_VPN networks; cleared stale persisted active snapshot (gen=${settledGen}, previousTunFd=${prevFd}).`
          };
          const clearedUi: UiVpnControlState = {
            generation: settledGen,
            requestId: latestUi.requestId,
            desiredAction: DesiredVpnAction.NONE,
            phase: Stage1ProbePhase.IDLE,
            connectionStateMirror: ConnectionState.DISCONNECTED,
            authorizationGranted: latestUi.authorizationGranted,
            activeSplitMode: latestUi.activeSplitMode,
            stopConfirmedBySystem: false,
            lastErrorCode: 0,
            lastErrorMessage: '',
            updatedAtMs: now,
            note: `OS verified NO_VPN during startup/foreground check; cleared stale active session (gen=${settledGen}).`
          };
          try {
            if (unseen) {
              this.bridge.setEndedSessionAside(latestExt, now);
            }
            this.bridge.saveExtensionSnapshot(clearedExt);
            this.bridge.saveUiControlState(clearedUi);
            this.bridge.clearRuntimeSingBoxConfig();
            if (typeof this.appendUiEvent === 'function') {
              this.appendUiEvent('vpn', 'info', 0, `Cleared stale active VPN snapshot after OS verified NO_VPN (gen=${settledGen})`);
            }
          } catch (_persistErr) {
            // Read-only test doubles still reconcile authoritatively through VpnStateReconciler.
          }
          // The VPN process may have ended just before the page asked for it. Then the connection has created one for nothing.
          // One that still lives notes the end of the connection in its record, so it has to find the cleared one.
          this.vpnProcessLink?.release();
        }
      }
    }
    return this.readSnapshot();
  }

  /**
   * Synchronizes ui_vpn_control.json ONCE from REQUESTING_AUTH/CONNECTING to TUN_PROBE_ACTIVE/CONNECTED
   * ONLY after the live same-session extension is genuinely ACTIVE and ConnectionController has verified
   * the session. Keeps control file consistent with extension & UI without extra disk writes,
   * without touching STOP/error/auth-denied states, and without replacing generation or requestId.
   */
  public syncControlStateConnected(
    expectedGen: number,
    expectedRequestId: string,
    activeSplitMode: SplitTunnelMode
  ): boolean {
    const currentUi: UiVpnControlState = this.bridge.loadUiControlState();
    const currentExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (currentUi.desiredAction !== DesiredVpnAction.START) {
      return false;
    }
    if (
      currentUi.phase === Stage1ProbePhase.AUTH_DENIED ||
      currentUi.phase === Stage1ProbePhase.ERROR ||
      currentUi.lastErrorCode !== 0
    ) {
      return false;
    }
    if (expectedGen > 0 && currentUi.generation !== expectedGen) {
      return false;
    }
    if (
      expectedRequestId.length > 0 &&
      currentUi.requestId.length > 0 &&
      currentUi.requestId !== expectedRequestId
    ) {
      return false;
    }
    const extLiveActive: boolean =
      currentExt.generation >= currentUi.generation &&
      (currentExt.generation !== currentUi.generation || (currentUi.requestId ?? '').length === 0 ||
        (currentExt.requestId ?? '').length === 0 || currentExt.requestId === currentUi.requestId) &&
      currentExt.extensionAlive &&
      currentExt.lifecycleState === ExtensionLifecycleState.ACTIVE &&
      currentExt.coreRunning === true &&
      currentExt.dataPlaneAttached &&
      currentExt.tunFd >= 0 &&
      currentExt.lastErrorCode === 0;
    if (!extLiveActive) {
      return false;
    }
    // Zero redundant disk writes once already converged to CONNECTED
    if (
      currentUi.phase === Stage1ProbePhase.TUN_PROBE_ACTIVE &&
      currentUi.connectionStateMirror === ConnectionState.CONNECTED &&
      currentUi.authorizationGranted === true &&
      currentUi.activeSplitMode === activeSplitMode
    ) {
      return false;
    }
    const syncedUi: UiVpnControlState = {
      generation: currentUi.generation,
      requestId: currentUi.requestId,
      desiredAction: DesiredVpnAction.START,
      phase: Stage1ProbePhase.TUN_PROBE_ACTIVE,
      connectionStateMirror: ConnectionState.CONNECTED,
      authorizationGranted: true,
      activeSplitMode: activeSplitMode,
      stopConfirmedBySystem: false,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: `Verified active VPN session synchronized (gen=${currentUi.generation}).`
    };
    try {
      return this.bridge.saveUiControlState(syncedUi);
    } catch (_syncErr) {
      return false;
    }
  }

  /** The VPN was ended outside this app: the stored wish to stay connected ends with it. */
  public settleControlStateEnded(generation: number, requestId: string): void {
    const current: UiVpnControlState = this.bridge.loadUiControlState();
    if (current.desiredAction !== DesiredVpnAction.START || current.generation !== generation ||
      current.requestId !== requestId) {
      return;
    }
    this.vpnProcessLink?.release();
    const ended: UiVpnControlState = {
      generation: current.generation,
      requestId: current.requestId,
      desiredAction: DesiredVpnAction.NONE,
      phase: Stage1ProbePhase.IDLE,
      connectionStateMirror: ConnectionState.DISCONNECTED,
      authorizationGranted: current.authorizationGranted,
      activeSplitMode: current.activeSplitMode,
      stopConfirmedBySystem: false,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: `VPN ended outside LinkFlow (gen=${generation}).`
    };
    this.bridge.saveUiControlState(ended);
  }

  public async reconcilePendingStopWithSystemCheck(
    expectedStopGen: number,
    expectedRequestId: string
  ): Promise<VpnProbeSnapshot> {
    const beforeUi: UiVpnControlState = this.bridge.loadUiControlState();
    if (
      beforeUi.desiredAction !== DesiredVpnAction.STOP ||
      beforeUi.generation !== expectedStopGen ||
      (expectedRequestId.length > 0 && beforeUi.requestId !== expectedRequestId)
    ) {
      return this.readSnapshot();
    }
    const osCheck: SystemVpnActiveCheck = await this.checkSystemVpnActive();
    const afterUi: UiVpnControlState = this.bridge.loadUiControlState();
    // Stale callback guard: if a newer session started while checkSystemVpnActive() was awaiting, ignore!
    if (
      afterUi.desiredAction !== DesiredVpnAction.STOP ||
      afterUi.generation !== expectedStopGen ||
      (expectedRequestId.length > 0 && afterUi.requestId !== expectedRequestId)
    ) {
      return this.readSnapshot();
    }
    this.lastOsVpnCheck = osCheck;
    this.lastOsVpnCheckGen = Math.max(afterUi.generation, this.bridge.loadExtensionSnapshot().generation);
    this.lastOsVpnCheckRequestId = afterUi.requestId;
    if (afterUi.stopConfirmedBySystem && osCheck === SystemVpnActiveCheck.NO_VPN) {
      this.finalizeExtensionSnapshotAfterOsStop(afterUi.generation, afterUi.requestId);
      const latestExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
      const unrelatedFailure: boolean = VpnStateReconciler.hasOwnerConflict(afterUi.generation, afterUi.requestId, latestExt);
      if (unrelatedFailure || latestExt.destroyResult !== VpnDestroyResult.FAILED) {
        const settledUi: UiVpnControlState = {
          generation: afterUi.generation,
          requestId: afterUi.requestId,
          desiredAction: DesiredVpnAction.STOP,
          phase: Stage1ProbePhase.IDLE,
          connectionStateMirror: ConnectionState.DISCONNECTED,
          authorizationGranted: afterUi.authorizationGranted,
          activeSplitMode: afterUi.activeSplitMode,
          stopConfirmedBySystem: true,
          lastErrorCode: 0,
          lastErrorMessage: '',
          updatedAtMs: Date.now(),
          note: `stopVpnExtensionAbility confirmed and bounded re-check verified NO_VPN (gen=${afterUi.generation}).`
        };
        this.bridge.saveUiControlState(settledUi);
        this.appendUiEvent('vpn', 'info', 0, `Bounded stop re-check converged to IDLE/DISCONNECTED (gen=${afterUi.generation})`);
      }
    }
    return this.bridge.loadReconciledSnapshot(this.lastOsVpnCheck);
  }

  public recordStopVerifyTimeout(stopGen: number, reqId: string, errorMessage: string): void {
    const latestUi: UiVpnControlState = this.bridge.loadUiControlState();
    if (
      latestUi.desiredAction !== DesiredVpnAction.STOP ||
      latestUi.generation !== stopGen ||
      (reqId.length > 0 && latestUi.requestId !== reqId)
    ) {
      return;
    }
    const latestExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (latestExt.destroyResult === VpnDestroyResult.FAILED) {
      return;
    }
    const timeoutUi: UiVpnControlState = {
      generation: latestUi.generation,
      requestId: latestUi.requestId,
      desiredAction: DesiredVpnAction.STOP,
      phase: Stage1ProbePhase.ERROR,
      connectionStateMirror: ConnectionState.FAILED,
      authorizationGranted: latestUi.authorizationGranted,
      activeSplitMode: latestUi.activeSplitMode,
      stopConfirmedBySystem: false,
      lastErrorCode: -2010,
      lastErrorMessage: errorMessage,
      updatedAtMs: Date.now(),
      note: errorMessage
    };
    this.bridge.saveUiControlState(timeoutUi);
    this.appendUiEvent('vpn', 'error', -2010, errorMessage);
  }

  private finalizeExtensionSnapshotAfterOsStop(stopGen: number, reqId: string): void {
    const latestExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    // Never overwrite an explicit VpnConnection.destroy() failure reported by the extension.
    if (latestExt.destroyResult === VpnDestroyResult.FAILED) {
      return;
    }
    // Guard against clobbering a newer session started after this stop generation.
    if (latestExt.generation > stopGen ||
        (latestExt.generation === stopGen && reqId.length > 0 && (latestExt.requestId ?? '').length > 0 &&
          latestExt.requestId !== reqId)) {
      return;
    }
    const needsTerminalSync: boolean = latestExt.extensionAlive ||
      latestExt.tunFd >= 0 ||
      latestExt.coreRunning === true ||
      latestExt.dataPlaneAttached ||
      latestExt.lifecycleState === ExtensionLifecycleState.ACTIVE ||
      latestExt.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
      latestExt.phase === Stage1ProbePhase.STOPPING ||
      latestExt.connectionStateMirror === ConnectionState.DISCONNECTING ||
      (latestExt.appliedScopeFingerprint !== undefined && latestExt.appliedScopeFingerprint.length > 0);
    if (!needsTerminalSync) {
      return;
    }
    const prevFd: number = latestExt.previousTunFd >= 0
      ? latestExt.previousTunFd
      : (latestExt.tunFd >= 0 ? latestExt.tunFd : -1);
    const finalized: ExtensionRuntimeSnapshot = {
      generation: Math.max(stopGen, latestExt.generation),
      requestId: reqId.length > 0 ? reqId : latestExt.requestId,
      lifecycleState: ExtensionLifecycleState.DESTROYED,
      phase: Stage1ProbePhase.IDLE,
      connectionStateMirror: ConnectionState.DISCONNECTED,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      previousTunFd: prevFd,
      tunMtu: latestExt.tunMtu,
      protectProcessNetStatus: latestExt.protectProcessNetStatus,
      activeSplitMode: latestExt.activeSplitMode,
      appliedSplitCount: 0,
      appliedTrustedApplications: [],
      appliedScopeFingerprint: '',
      appliedScopeSummary: '',
      extensionAlive: false,
      destroyResult: VpnDestroyResult.SUCCEEDED,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: `Extension stopped and OS confirmed zero active BEARER_VPN networks (previousTunFd=${prevFd}).`
    };
    this.bridge.saveExtensionSnapshot(finalized);
    this.bridge.clearRuntimeSingBoxConfig();
  }

  public readEvents(): Array<ProbeEvent> {
    return this.bridge.loadEvents();
  }

  public getNetworkEvents(): Array<NetworkEventRecord> {
    return this.networkEvents;
  }

  public getAppVisibilityChecks(): Array<AppVisibilityItem> {
    return this.appVisibilityChecks;
  }

  public getLastPowerSnapshot(): PowerSnapshot | null {
    return this.lastPowerSnapshot;
  }

  public async checkSystemVpnActive(): Promise<SystemVpnActiveCheck> {
    try {
      const nets: Array<connection.NetHandle> = await connection.getAllNets();
      let hadCapQueryError: boolean = false;
      for (let i = 0; i < nets.length; i++) {
        const handle: connection.NetHandle = nets[i];
        try {
          const caps: connection.NetCapabilities = await connection.getNetCapabilities(handle);
          if (caps.bearerTypes.indexOf(connection.NetBearType.BEARER_VPN) >= 0) {
            return SystemVpnActiveCheck.VPN_STILL_ACTIVE;
          }
        } catch (_capErr) {
          // Incomplete capability query (permission/transient IPC error); do NOT falsely claim NO_VPN.
          hadCapQueryError = true;
        }
      }
      if (hadCapQueryError) {
        if (typeof this.appendUiEvent === 'function') {
          this.appendUiEvent('vpn', 'warn', -1, 'checkSystemVpnActive incomplete: getNetCapabilities failed for one or more handles');
        }
        return SystemVpnActiveCheck.UNAVAILABLE;
      }
      return SystemVpnActiveCheck.NO_VPN;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      if (typeof this.appendUiEvent === 'function') {
        this.appendUiEvent('vpn', 'warn', error.code ?? -1, `checkSystemVpnActive unavailable code=${error.code ?? -1}`);
      }
      return SystemVpnActiveCheck.UNAVAILABLE;
    }
  }

  public async startVpnProbe(
    splitMode: SplitTunnelMode,
    rawBundles: Array<string>,
    isDefaultRoute: boolean
  ): Promise<VpnProbeSnapshot> {
    return this.startVpnInternal(
      splitMode,
      rawBundles,
      isDefaultRoute,
      false,
      '',
      40,
      false,
      'normal',
      1400,
      '10.88.0.2',
      24,
      true,
      false,
      true
    );
  }

  public async startStage2VpnSession(
    splitMode: SplitTunnelMode,
    rawBundles: Array<string>,
    isDefaultRoute: boolean,
    singBoxConfigPath: string,
    memLimitMb: number,
    isDryRunOnly: boolean,
    desiredPowerMode: string,
    mtu: number,
    tunAddress: string,
    prefixLength: number,
    userLowPowerMode?: boolean,
    allowFreeOsMemoryOnDrop: boolean = true,
    allowBackgroundRun: boolean = true
  ): Promise<VpnProbeSnapshot> {
    return this.startVpnInternal(
      splitMode,
      rawBundles,
      isDefaultRoute,
      true,
      singBoxConfigPath,
      memLimitMb,
      isDryRunOnly,
      desiredPowerMode,
      mtu,
      tunAddress,
      prefixLength,
      true,
      false,
      true,
      '',
      'overseas_proxy',
      [],
      [],
      [],
      '',
      [],
      false,
      userLowPowerMode,
      allowFreeOsMemoryOnDrop,
      allowBackgroundRun
    );
  }

  public async startFormalVpnSession(
    splitMode: SplitTunnelMode,
    rawBundles: Array<string>,
    isDefaultRoute: boolean,
    singBoxConfigPath: string,
    memLimitMb: number,
    desiredPowerMode: string,
    mtu: number,
    tunAddress: string,
    prefixLength: number,
    scopeExpansionConfirmed: boolean,
    autoReconnectEnabled: boolean,
    confirmedScopeFingerprint: string = '',
    routingPolicy: 'designated_only' | 'overseas_proxy' | 'global_proxy' = 'overseas_proxy',
    enabledServiceIds: Array<string> = [],
    userProxyDomains: Array<string> = [],
    userDirectDomains: Array<string> = [],
    requestedScopeSummary: string = '',
    serviceNodeBindings: Array<string> = [],
    enforceCatalogPresetBundlesOnly: boolean = false,
    userLowPowerMode?: boolean,
    allowFreeOsMemoryOnDrop: boolean = true,
    allowBackgroundRun: boolean = true,
    userProxyExactDomains: Array<string> = [],
    userDirectExactDomains: Array<string> = [],
    acceptIpv6Requested: boolean = false,
    failoverNode?: string,
    failoverNodes?: string
  ): Promise<VpnProbeSnapshot> {
    return this.startVpnInternal(
      splitMode,
      rawBundles,
      isDefaultRoute,
      true,
      singBoxConfigPath,
      memLimitMb,
      false,
      desiredPowerMode,
      mtu,
      tunAddress,
      prefixLength,
      false,
      scopeExpansionConfirmed,
      autoReconnectEnabled,
      confirmedScopeFingerprint,
      routingPolicy,
      enabledServiceIds,
      userProxyDomains,
      userDirectDomains,
      requestedScopeSummary,
      serviceNodeBindings,
      enforceCatalogPresetBundlesOnly,
      userLowPowerMode,
      allowFreeOsMemoryOnDrop,
      allowBackgroundRun,
      userProxyExactDomains,
      userDirectExactDomains,
      acceptIpv6Requested,
      failoverNode,
      failoverNodes
    );
  }

  private async startVpnInternal(
    splitMode: SplitTunnelMode,
    rawBundles: Array<string>,
    isDefaultRoute: boolean,
    enableSingBoxCore: boolean,
    singBoxConfigPath: string,
    memLimitMb: number,
    isDryRunOnly: boolean,
    desiredPowerMode: string,
    mtu: number,
    tunAddress: string,
    prefixLength: number,
    isProbeSession: boolean,
    scopeExpansionConfirmed: boolean,
    autoReconnectEnabled: boolean,
    confirmedScopeFingerprint: string = '',
    routingPolicy: 'designated_only' | 'overseas_proxy' | 'global_proxy' = 'overseas_proxy',
    enabledServiceIds: Array<string> = [],
    userProxyDomains: Array<string> = [],
    userDirectDomains: Array<string> = [],
    requestedScopeSummary: string = '',
    serviceNodeBindings: Array<string> = [],
    enforceCatalogPresetBundlesOnly: boolean = false,
    userLowPowerMode?: boolean,
    allowFreeOsMemoryOnDrop: boolean = true,
    allowBackgroundRun: boolean = true,
    userProxyExactDomains: Array<string> = [],
    userDirectExactDomains: Array<string> = [],
    acceptIpv6Requested: boolean = false,
    failoverNode?: string,
    failoverNodes?: string
  ): Promise<VpnProbeSnapshot> {
    const denyStart = (): VpnProbeSnapshot => {
      if (enableSingBoxCore && singBoxConfigPath.length > 0) {
        this.bridge.clearRuntimeSingBoxConfig(singBoxConfigPath);
      }
      return VpnStateReconciler.reconcile(createDefaultUiControlState(), createDefaultExtensionSnapshot(),
        SystemVpnActiveCheck.UNAVAILABLE);
    };
    if (this.disposed || !PrivacyConsent.isCurrent(this.context, this.privacyGrant)) {
      return denyStart();
    }
    this.vpnProcessLink?.release();
    const myGen: number = ++this.sessionGeneration;
    this.lastOsVpnCheck = SystemVpnActiveCheck.UNAVAILABLE;
    this.lastOsVpnCheckGen = 0;
    this.lastOsVpnCheckRequestId = '';
    const now: number = Date.now();
    const resolvedUserLowPower: boolean = userLowPowerMode !== undefined
      ? userLowPowerMode
      : (desiredPowerMode === 'power_save' || desiredPowerMode === 'screen_off');
    const resolvedBaseMemMb: number = memLimitMb >= 24 ? Math.round(memLimitMb) : (resolvedUserLowPower ? 32 : 40);
    const currentPersistedPrefs = this.bridge.loadRuntimePreferences();
    const requestPrefsRevision: number = currentPersistedPrefs !== null ? currentPersistedPrefs.prefsRevision : 0;
    const request: VpnProbeRequest = {
      privacyGrant: this.privacyGrant,
      requestId: `${isProbeSession ? 'probe' : 'client'}_${now}_${myGen}`,
      generation: myGen,
      createdAtMs: now,
      tunAddress: tunAddress,
      prefixLength: prefixLength,
      mtu: mtu,
      dnsAddresses: ['223.5.5.5'],
      splitMode: splitMode,
      splitBundleNames: rawBundles,
      includeSelfInSplit: false,
      isDefaultRoute: isDefaultRoute,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: enableSingBoxCore,
      singBoxConfigPath: singBoxConfigPath,
      memLimitMb: resolvedBaseMemMb,
      isDryRunOnly: isDryRunOnly,
      desiredPowerMode: desiredPowerMode,
      userLowPowerMode: resolvedUserLowPower,
      userBaseMemLimitMb: resolvedBaseMemMb,
      allowFreeOsMemoryOnDrop: allowFreeOsMemoryOnDrop,
      allowBackgroundRun: allowBackgroundRun,
      prefsRevision: requestPrefsRevision,
      isProbeSession: isProbeSession,
      scopeExpansionConfirmed: scopeExpansionConfirmed,
      confirmedScopeFingerprint: confirmedScopeFingerprint,
      requestedScopeSummary: requestedScopeSummary,
      routingPolicy: routingPolicy,
      enabledServiceIds: enabledServiceIds.slice(),
      userProxyDomains: userProxyDomains.slice(),
      userDirectDomains: userDirectDomains.slice(),
      userProxyExactDomains: userProxyExactDomains.slice(),
      userDirectExactDomains: userDirectExactDomains.slice(),
      serviceNodeBindings: serviceNodeBindings.slice(),
      autoReconnectEnabled: autoReconnectEnabled,
      enforceCatalogPresetBundlesOnly: enforceCatalogPresetBundlesOnly
    };
    // IPv6 is asked of the system only for a formal default-route session whose plan accepted it.
    request.acceptIpv6 = acceptIpv6Requested === true && isDefaultRoute && !isProbeSession;
    if (failoverNode !== undefined) {
      request.failoverNode = failoverNode;
      request.failoverNodes = failoverNodes;
    }

    const discardStaged = (): void => {
      if (enableSingBoxCore && singBoxConfigPath.length > 0) {
        this.bridge.clearRuntimeSingBoxConfig(singBoxConfigPath);
      }
    };
    const validation = VpnConfigRules.buildProbeDescriptor(request, this.selfBundleName);
    if (!validation.valid) {
      discardStaged();
      const invalidUi: UiVpnControlState = {
        generation: myGen,
        requestId: request.requestId,
        desiredAction: DesiredVpnAction.START,
        phase: Stage1ProbePhase.ERROR,
        connectionStateMirror: ConnectionState.FAILED,
        authorizationGranted: null,
        activeSplitMode: splitMode,
        stopConfirmedBySystem: false,
        lastErrorCode: 401,
        lastErrorMessage: validation.errors.join('; '),
        updatedAtMs: now,
        note: 'Local pre-flight validation rejected invalid VpnConfig parameters.'
      };
      this.bridge.saveUiControlState(invalidUi);
      this.appendUiEvent('vpn', 'error', 401, invalidUi.lastErrorMessage);
      return this.readSnapshot();
    }

    const want: Want = {
      bundleName: this.selfBundleName,
      abilityName: VPN_EXT_ABILITY_NAME,
      parameters: {
        probeRequestId: request.requestId,
        probeGeneration: myGen
      }
    };

    // Guard repeated start/stop cycles: if previous extension is still marked active, stop cleanly first. So is one that
    // has failed: the system would hand it this start instead of creating a new one, and it would begin nothing.
    const priorExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    if (priorExt.extensionAlive || priorExt.tunFd >= 0 || priorExt.lifecycleState === ExtensionLifecycleState.ERROR) {
      this.appendUiEvent('vpn', 'info', 0, `Pre-start cleanup stopping previous extension (gen=${priorExt.generation})`);
      try {
        await vpnExtension.stopVpnExtensionAbility(want);
      } catch (_preStopErr) {
        // Ignore if extension was already stopped
      }
      if (myGen !== this.sessionGeneration) {
        discardStaged();
        this.appendUiEvent('vpn', 'warn', 0, `Superseded start gen=${myGen} during pre-start stop`);
        return this.readSnapshot();
      }
    }

    this.lastOsVpnCheck = SystemVpnActiveCheck.UNAVAILABLE;
    if (this.disposed || !PrivacyConsent.isCurrent(this.context, this.privacyGrant)) {
      return denyStart();
    }
    if (!this.bridge.saveRequest(request)) {
      discardStaged();
      const failed: UiVpnControlState = {
        generation: myGen,
        requestId: request.requestId,
        desiredAction: DesiredVpnAction.START,
        phase: Stage1ProbePhase.ERROR,
        connectionStateMirror: ConnectionState.FAILED,
        authorizationGranted: null,
        activeSplitMode: splitMode,
        stopConfirmedBySystem: false,
        lastErrorCode: -2002,
        lastErrorMessage: '无法保存启动请求，请检查可用存储空间后重试。',
        updatedAtMs: Date.now(),
        note: 'Could not persist VPN start request.'
      };
      this.bridge.saveUiControlState(failed);
      this.appendUiEvent('vpn', 'error', failed.lastErrorCode, failed.lastErrorMessage);
      return this.readSnapshot();
    }
    const prefsRes = this.bridge.mergeRuntimePreferences(
      {
        generation: myGen,
        userLowPowerMode: resolvedUserLowPower,
        userBaseMemLimitMb: resolvedBaseMemMb,
        autoReconnectEnabled: autoReconnectEnabled,
        allowBackgroundRun: allowBackgroundRun,
        allowFreeOsMemoryOnDrop: allowFreeOsMemoryOnDrop
      },
      now
    );
    if (!prefsRes.ok) {
      this.appendUiEvent('power', 'warn', -1, `Initial runtime prefs snapshot write failed: ${prefsRes.errorMessage}`);
    }
    this.ensureAuthObserver();

    const pendingUi: UiVpnControlState = {
      generation: myGen,
      requestId: request.requestId,
      desiredAction: DesiredVpnAction.START,
      phase: Stage1ProbePhase.REQUESTING_AUTH,
      connectionStateMirror: ConnectionState.CONNECTING,
      authorizationGranted: null,
      activeSplitMode: splitMode,
      stopConfirmedBySystem: false,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: 'Requesting system VPN authorization / starting VpnExtensionAbility...'
    };
    if (!this.bridge.saveUiControlState(pendingUi)) {
      // An extension can only claim a request with the same persisted START identity.
      discardStaged();
      if (this.bridge.loadUiControlState().generation > myGen) {
        return this.readSnapshot();
      }
      pendingUi.phase = Stage1ProbePhase.ERROR;
      pendingUi.connectionStateMirror = ConnectionState.FAILED;
      pendingUi.lastErrorCode = -2002;
      pendingUi.lastErrorMessage = '无法保存连接状态，请检查可用存储空间后重试。';
      pendingUi.note = 'Could not persist VPN start intent.';
      this.appendUiEvent('vpn', 'error', pendingUi.lastErrorCode, pendingUi.lastErrorMessage);
      return VpnStateReconciler.reconcile(pendingUi, this.bridge.loadExtensionSnapshot(), SystemVpnActiveCheck.UNAVAILABLE);
    }
    this.appendUiEvent('vpn', 'info', 0, `startVpnExtensionAbility requested (splitMode=${splitMode}, gen=${myGen})`);
    this.startRefused = false;

    try {
      await vpnExtension.startVpnExtensionAbility(want);
      if (this.disposed || !PrivacyConsent.isCurrent(this.context, this.privacyGrant)) {
        return denyStart();
      }
      if (myGen !== this.sessionGeneration) {
        discardStaged();
        this.appendUiEvent('vpn', 'warn', 0, `Ignored stale start completion gen=${myGen} < current=${this.sessionGeneration}`);
        return this.readSnapshot();
      }
      this.appendUiEvent('vpn', 'info', 0, `startVpnExtensionAbility Promise resolved (gen=${myGen})`);
    } catch (err) {
      if (this.disposed || !PrivacyConsent.isCurrent(this.context, this.privacyGrant)) {
        return denyStart();
      }
      discardStaged();
      if (myGen !== this.sessionGeneration) {
        return this.readSnapshot();
      }
      this.startRefused = true;
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      const errMsg: string = error.message ?? 'startVpnExtensionAbility failed';
      const failUi: UiVpnControlState = {
        generation: myGen,
        requestId: request.requestId,
        desiredAction: DesiredVpnAction.START,
        phase: Stage1ProbePhase.ERROR,
        connectionStateMirror: ConnectionState.FAILED,
        authorizationGranted: null,
        activeSplitMode: splitMode,
        stopConfirmedBySystem: false,
        lastErrorCode: errCode,
        lastErrorMessage: errMsg,
        updatedAtMs: Date.now(),
        note: 'startVpnExtensionAbility rejected by system.'
      };
      this.bridge.saveUiControlState(failUi);
      this.appendUiEvent('vpn', 'error', errCode, `startVpnExtensionAbility failed code=${errCode}: ${errMsg}`);
    }

    return this.readSnapshot();
  }

  public async stopVpnProbe(): Promise<VpnProbeSnapshot> {
    const prevUi: UiVpnControlState = this.bridge.loadUiControlState();
    const prevExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    const stopGen: number = ++this.sessionGeneration;
    const reqId: string = prevUi.requestId.length > 0 ? prevUi.requestId : prevExt.requestId;

    const stoppingUi: UiVpnControlState = {
      generation: stopGen,
      requestId: reqId,
      desiredAction: DesiredVpnAction.STOP,
      phase: Stage1ProbePhase.STOPPING,
      connectionStateMirror: ConnectionState.DISCONNECTING,
      authorizationGranted: prevUi.authorizationGranted,
      activeSplitMode: prevUi.activeSplitMode,
      stopConfirmedBySystem: false,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: 'Calling vpnExtension.stopVpnExtensionAbility() and verifying teardown...'
    };
    this.bridge.saveUiControlState(stoppingUi);
    // Discard the cancelled handoff synchronously. A later START may stage a new file during the OS call.
    this.bridge.clearRuntimeSingBoxConfig();
    this.vpnProcessLink?.release();
    this.appendUiEvent('vpn', 'info', 0, `stopVpnExtensionAbility requested (gen=${stopGen})`);

    const want: Want = {
      bundleName: this.selfBundleName,
      abilityName: VPN_EXT_ABILITY_NAME
    };

    try {
      await vpnExtension.stopVpnExtensionAbility(want);
      if (stopGen !== this.sessionGeneration) {
        this.appendUiEvent('vpn', 'warn', 0, `Superseded stop gen=${stopGen} by newer action gen=${this.sessionGeneration}`);
        return this.readSnapshot();
      }
      const osCheck: SystemVpnActiveCheck = await this.checkSystemVpnActive();
      if (stopGen !== this.sessionGeneration) {
        return this.readSnapshot();
      }
      this.lastOsVpnCheck = osCheck;
      this.lastOsVpnCheckGen = Math.max(stopGen, this.bridge.loadExtensionSnapshot().generation);
      this.lastOsVpnCheckRequestId = reqId;

      if (osCheck === SystemVpnActiveCheck.NO_VPN) {
        this.finalizeExtensionSnapshotAfterOsStop(stopGen, reqId);
      }

      const confirmedUi: UiVpnControlState = {
        generation: stopGen,
        requestId: reqId,
        desiredAction: DesiredVpnAction.STOP,
        phase: osCheck === SystemVpnActiveCheck.VPN_STILL_ACTIVE ? Stage1ProbePhase.STOPPING : Stage1ProbePhase.IDLE,
        connectionStateMirror: osCheck === SystemVpnActiveCheck.VPN_STILL_ACTIVE
          ? ConnectionState.DISCONNECTING
          : ConnectionState.DISCONNECTED,
        authorizationGranted: prevUi.authorizationGranted,
        activeSplitMode: prevUi.activeSplitMode,
        stopConfirmedBySystem: true,
        lastErrorCode: 0,
        lastErrorMessage: '',
        updatedAtMs: Date.now(),
        note: `stopVpnExtensionAbility succeeded (osVpnCheck=${osCheck}).`
      };
      this.bridge.saveUiControlState(confirmedUi);
      this.appendUiEvent('vpn', 'info', 0, `stopVpnExtensionAbility succeeded (gen=${stopGen}, osVpnCheck=${osCheck})`);
    } catch (err) {
      if (stopGen !== this.sessionGeneration) {
        return this.readSnapshot();
      }
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      const errMsg: string = error.message ?? 'stopVpnExtensionAbility failed';
      const osCheck: SystemVpnActiveCheck = await this.checkSystemVpnActive();
      if (stopGen !== this.sessionGeneration) {
        return this.readSnapshot();
      }
      this.lastOsVpnCheck = osCheck;
      this.lastOsVpnCheckGen = Math.max(stopGen, this.bridge.loadExtensionSnapshot().generation);
      this.lastOsVpnCheckRequestId = reqId;

      const failedStopUi: UiVpnControlState = {
        generation: stopGen,
        requestId: reqId,
        desiredAction: DesiredVpnAction.STOP,
        phase: Stage1ProbePhase.ERROR,
        connectionStateMirror: ConnectionState.FAILED,
        authorizationGranted: prevUi.authorizationGranted,
        activeSplitMode: prevUi.activeSplitMode,
        stopConfirmedBySystem: false,
        lastErrorCode: errCode,
        lastErrorMessage: errMsg,
        updatedAtMs: Date.now(),
        note: `stopVpnExtensionAbility failed code=${errCode} (osVpnCheck=${osCheck}).`
      };
      this.bridge.saveUiControlState(failedStopUi);
      this.appendUiEvent('vpn', 'error', errCode, `stopVpnExtensionAbility failed code=${errCode}: ${errMsg} (osVpnCheck=${osCheck})`);
    }

    return this.bridge.loadReconciledSnapshot(this.lastOsVpnCheck);
  }

  /**
   * Safely stops ONLY LinkFlow's own VpnExtensionAbility and idempotently clears LinkFlow's local
   * persisted stale/unverified state WITHOUT touching any other app's active VPN or altering
   * user profiles / split-tunnel settings.
   */
  public async safeResetLocalSessionState(reason: string): Promise<VpnProbeSnapshot> {
    const prevUi: UiVpnControlState = this.bridge.loadUiControlState();
    const prevExt: ExtensionRuntimeSnapshot = this.bridge.loadExtensionSnapshot();
    const resetGen: number = ++this.sessionGeneration;
    const reqId: string = prevUi.requestId.length > 0 ? prevUi.requestId : prevExt.requestId;
    const want: Want = {
      bundleName: this.selfBundleName,
      abilityName: VPN_EXT_ABILITY_NAME
    };

    // The path may belong to a newer request by the time the stop promise resolves.
    this.bridge.clearRuntimeSingBoxConfig();
    this.vpnProcessLink?.release();
    try {
      await vpnExtension.stopVpnExtensionAbility(want);
    } catch (_ignoreStopErr) {
      // Extension may already be stopped/reclaimed; safe reset only affects LinkFlow's own extension.
    }
    if (resetGen !== this.sessionGeneration) {
      return this.readSnapshot();
    }

    const osCheck: SystemVpnActiveCheck = await this.checkSystemVpnActive();
    if (resetGen !== this.sessionGeneration) {
      return this.readSnapshot();
    }
    this.lastOsVpnCheck = osCheck;
    this.lastOsVpnCheckGen = resetGen;
    this.lastOsVpnCheckRequestId = reqId;

    const now: number = Date.now();
    const prevFd: number = prevExt.previousTunFd >= 0
      ? prevExt.previousTunFd
      : (prevExt.tunFd >= 0 ? prevExt.tunFd : -1);
    const resetExt: ExtensionRuntimeSnapshot = {
      generation: resetGen,
      requestId: reqId,
      lifecycleState: ExtensionLifecycleState.DESTROYED,
      phase: Stage1ProbePhase.IDLE,
      connectionStateMirror: ConnectionState.DISCONNECTED,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      previousTunFd: prevFd,
      tunMtu: prevExt.tunMtu,
      protectProcessNetStatus: prevExt.protectProcessNetStatus,
      activeSplitMode: prevExt.activeSplitMode,
      appliedSplitCount: 0,
      appliedTrustedApplications: [],
      appliedScopeFingerprint: '',
      appliedScopeSummary: '',
      extensionAlive: false,
      destroyResult: osCheck === SystemVpnActiveCheck.NO_VPN ? VpnDestroyResult.SUCCEEDED : VpnDestroyResult.NONE,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: now,
      note: osCheck === SystemVpnActiveCheck.VPN_STILL_ACTIVE
        ? `已安全重置 LinkFlow 本地会话状态（系统仍存在其他 VPN，未影响其他应用）。`
        : `已安全停止 LinkFlow 并清理本地会话状态（${reason}）。`
    };
    const resetUi: UiVpnControlState = {
      generation: resetGen,
      requestId: reqId,
      desiredAction: DesiredVpnAction.NONE,
      phase: Stage1ProbePhase.IDLE,
      connectionStateMirror: ConnectionState.DISCONNECTED,
      authorizationGranted: prevUi.authorizationGranted,
      activeSplitMode: prevUi.activeSplitMode,
      stopConfirmedBySystem: osCheck === SystemVpnActiveCheck.NO_VPN,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: now,
      note: resetExt.note
    };
    this.bridge.saveExtensionSnapshot(resetExt, true);
    this.bridge.saveUiControlState(resetUi);
    if (typeof this.appendUiEvent === 'function') {
      this.appendUiEvent('vpn', 'info', 0, `safeResetLocalSessionState completed (gen=${resetGen}, osCheck=${osCheck}, reason=${reason})`);
    }
    return this.readSnapshot();
  }

  public async runAppVisibilityProbe(): Promise<Array<AppVisibilityItem>> {
    const items: Array<AppVisibilityItem> = [];

    // 1. Self bundle info (allowed for all apps without extra permission)
    try {
      const flags: number = bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION;
      const info: bundleManager.BundleInfo = await bundleManager.getBundleInfoForSelf(flags);
      items.push(
        AppVisibilityClassifier.classifySelfBundleSuccess(info.name, info.versionName, info.versionCode)
      );
      this.appendUiEvent('app_visibility', 'info', 0, `getBundleInfoForSelf ok: ${info.name}`);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      const errMsg: string = error.message ?? 'getBundleInfoForSelf failed';
      items.push(
        AppVisibilityClassifier.classifySelfBundleError(this.selfBundleName, errCode, errMsg)
      );
      this.appendUiEvent('app_visibility', 'error', errCode, `getBundleInfoForSelf err=${errCode}: ${errMsg}`);
    }

    // 2. Declared querySchemes probes (both valid HarmonyOS scheme:// URI format and opaque mailto diagnostic)
    const probes: Array<[string, string]> = [
      ['canOpenLink (https://example.com)', 'https://example.com'],
      ['canOpenLink (mailto:// 规范格式)', 'mailto://'],
      ['canOpenLink (mailto:test@example.com 格式诊断)', 'mailto:test@example.com']
    ];
    for (let i = 0; i < probes.length; i++) {
      const label: string = probes[i][0];
      const target: string = probes[i][1];
      try {
        const canOpen: boolean = bundleManager.canOpenLink(target);
        const item: AppVisibilityItem = AppVisibilityClassifier.classifyCanOpenLinkSuccess(label, target, canOpen);
        items.push(item);
        this.appendUiEvent('app_visibility', 'info', 0, `canOpenLink(${target}) => ${canOpen} [${item.outcome}]`);
      } catch (err) {
        const error: BusinessError = err as BusinessError;
        const errCode: number = error.code ?? -1;
        const errMsg: string = error.message ?? 'canOpenLink threw error';
        const item: AppVisibilityItem = AppVisibilityClassifier.classifyCanOpenLinkError(label, target, errCode, errMsg);
        items.push(item);
        const level: 'info' | 'warn' | 'error' = item.outcome === AppVisibilityOutcome.INVALID_LINK_FORMAT ? 'info' : 'warn';
        this.appendUiEvent('app_visibility', level, errCode, `canOpenLink(${target}) err=${errCode} [${item.outcome}]: ${errMsg}`);
      }
    }

    // 3. Full installed app enumeration boundary (no privileged permission held)
    items.push(AppVisibilityClassifier.buildPrivilegedEnumerationBoundaryItem());
    this.appendUiEvent(
      'app_visibility',
      'info',
      0,
      'Full installed bundle enumeration intentionally not claimed (system/privileged only)'
    );

    this.appVisibilityChecks = items;
    return items;
  }

  public startNetworkMonitor(): void {
    if (this.disposed || this.netConn !== null) {
      return;
    }
    const seq: number = ++this.networkMonitorSeq;
    this.networkMonitorFailed = false;
    let observed: boolean = false;
    // Set once the four subscriptions are in place; the default network the start-up read found (-1: read failed).
    let subscribed: boolean = false;
    let sampledId: number = -1;
    let activeId: number = 0;
    const losses: NetworkLossHistory = new NetworkLossHistory();
    let pendingId: number = 0;
    let pendingSeq: number = 0;
    const current = (): boolean => !this.disposed && seq === this.networkMonitorSeq;
    const acceptPhysical = (id: number, bearers: Array<string>, capabilitiesOnly: boolean): boolean => {
      if (id === pendingId && bearers.indexOf('VPN') >= 0) {
        pendingId = 0;
      }
      if (id <= 0 || bearers.length === 0 || bearers.indexOf('VPN') >= 0) {
        return false;
      }
      // A secondary network may report capabilities while the default is unchanged.
      // Only query the system for a different candidate, never for a repeated signal.
      if (id !== activeId) {
        const needsProof: boolean = capabilitiesOnly && losses.needsProof(id);
        try {
          const primary: connection.NetHandle = connection.getDefaultNetSync();
          // After an explicit netLost, delayed metadata alone is not proof that
          // this network exists again when only a VPN (or no default) is visible.
          if (needsProof && primary.netId !== id) {
            return false;
          }
          if (primary.netId > 0 && primary.netId !== id) {
            const types: Array<string> = this.mapBearers(connection.getNetCapabilitiesSync(primary).bearerTypes);
            if (types.indexOf('VPN') < 0) {
              return false;
            }
          }
        } catch (_err) {
          // Fresh availability can arrive before a default. Late metadata cannot
          // prove a return and must not cancel an outstanding availability query.
          if (needsProof) {
            return false;
          }
        }
      }
      observed = true;
      pendingId = 0;
      activeId = id;
      losses.confirm(id);
      return true;
    };
    try {
      const conn: connection.NetConnection = connection.createNetConnection();
      // SDK 26 (@ohos.net.connection, NetConnection): register first, then subscribe, both in this one synchronous
      // turn. The start-up read below covers the state at start; a default that changed before the subscriptions
      // took hold is covered by one bounded check once the registration succeeds (reconcileDefaultPhysicalNet).
      this.netConn = conn;
      conn.register((err: BusinessError) => {
        if (!current()) {
          return;
        }
        if (err) {
          this.stopNetworkMonitor();
          this.networkMonitorFailed = true;
          this.appendUiEvent('network', 'warn', err.code ?? -1, `UI NetConnection.register failed code=${err.code}`);
          return;
        }
        this.appendUiEvent('network', 'info', 0, 'UI NetConnection registered');
        if (!subscribed || observed) {
          return;
        }
        const seenId: number = this.reconcileDefaultPhysicalNet(sampledId, acceptPhysical);
        if (seenId === 0 && sampledId !== 0) {
          // An explicit "no default network" (a successful read: a failed read or a VPN default is not this) makes
          // the start-up read stale, still pending or already reported, and any capability lookup still running.
          // Drop them and report the offline start once; a start-up read of 0 has already reported it.
          observed = true;
          activeId = 0;
          pendingId = 0;
          this.recordUiNetworkEvent('initial_default_net', 0, [], 'No active default network at registration');
        }
      });
      conn.on('netAvailable', (netHandle: connection.NetHandle) => {
        if (!current()) {
          return;
        }
        let bearers: Array<string> = [];
        try {
          const caps: connection.NetCapabilities = connection.getNetCapabilitiesSync(netHandle);
          bearers = this.mapBearers(caps.bearerTypes);
        } catch (_err) {
          bearers = [];
        }
        if (bearers.length === 0) {
          // An unknown default may be our VPN. Never resume retries just from
          // its ID. Try once, ignoring results superseded by a newer event.
          const id: number = netHandle.netId;
          if (id <= 0 || id === pendingId || id === activeId) {
            return;
          }
          pendingId = id;
          const query: number = ++pendingSeq;
          try {
            connection.getNetCapabilities(netHandle).then((caps: connection.NetCapabilities) => {
              if (!current() || query !== pendingSeq || id !== pendingId) {
                return;
              }
              pendingId = 0;
              const types: Array<string> = this.mapBearers(caps.bearerTypes);
              if (acceptPhysical(id, types, false)) {
                this.recordUiNetworkEvent('netAvailable', id, types, `bearers=${types.join(',')}`);
              }
            }).catch(() => {
              if (query === pendingSeq) {
                pendingId = 0;
              }
            });
          } catch (_err) {
            pendingId = 0;
          }
          return;
        }
        if (!acceptPhysical(netHandle.netId, bearers, false)) {
          return;
        }
        this.recordUiNetworkEvent('netAvailable', netHandle.netId, bearers, `bearers=${bearers.join(',')}`);
      });
      conn.on('netCapabilitiesChange', (info: connection.NetCapabilityInfo) => {
        if (!current()) {
          return;
        }
        const bearers: Array<string> = this.mapBearers(info.netCap.bearerTypes);
        if (!acceptPhysical(info.netHandle.netId, bearers, true)) {
          return;
        }
        this.recordUiNetworkEvent('netCapabilitiesChange', info.netHandle.netId, bearers, `bearers=${bearers.join(',')}`);
      });
      conn.on('netLost', (netHandle: connection.NetHandle) => {
        if (!current()) {
          return;
        }
        losses.record(netHandle.netId);
        if (netHandle.netId === pendingId) {
          pendingId = 0;
        }
        if (activeId > 0 && netHandle.netId > 0 && netHandle.netId !== activeId) {
          return;
        }
        // Available(B) can precede promotion of B to default. The system may
        // report only lost(A) afterwards. Adopt a confirmed physical successor
        // before announcing an outage, including while the initial read is pending.
        if (netHandle.netId > 0) {
          try {
            const primary: connection.NetHandle = connection.getDefaultNetSync();
            if (primary.netId > 0 && primary.netId !== netHandle.netId) {
              const types: Array<string> = this.mapBearers(connection.getNetCapabilitiesSync(primary).bearerTypes);
              if (types.indexOf('VPN') < 0 &&
                  (types.indexOf('WIFI') >= 0 || types.indexOf('CELLULAR') >= 0 || types.indexOf('ETHERNET') >= 0)) {
                observed = true;
                pendingId = 0;
                activeId = primary.netId;
                losses.confirm(activeId);
                this.recordUiNetworkEvent('netAvailable', activeId, types, `bearers=${types.join(',')}`);
                return;
              }
            }
          } catch (_err) {
            // Never infer a replacement from an unavailable or unknown default.
          }
        }
        observed = true;
        activeId = 0;
        this.recordUiNetworkEvent('netLost', netHandle.netId, [], 'Network lost');
      });
      conn.on('netUnavailable', () => {
        if (!current()) {
          return;
        }
        observed = true;
        activeId = 0;
        pendingId = 0;
        this.recordUiNetworkEvent('netUnavailable', 0, [], 'Network unavailable');
      });
      subscribed = true;
      if (current() && !observed) {
        sampledId = this.sampleCurrentDefaultNet((): boolean => current() && !observed);
      }
    } catch (err) {
      if (!current()) {
        return;
      }
      // A synchronous failure (creation, register or a subscription): nothing stays registered, and the failure
      // is kept for a bounded retry from a later wake (rearmNetworkMonitorIfFailed).
      this.stopNetworkMonitor();
      this.networkMonitorFailed = true;
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('network', 'error', error.code ?? -1, `startNetworkMonitor error: ${error.message ?? ''}`);
    }
  }

  // One bounded look at the default network, after a registration nothing usable has followed yet. A physical default
  // (Wi-Fi, cellular, Ethernet; never a VPN) that is no longer the one the start-up read found (its event was raised
  // before the subscriptions took hold) takes the netAvailable path; a VPN or a failed query change nothing.
  // Returns the default network ID read (0: explicitly none, which the caller reports), or -1 when the read failed.
  private reconcileDefaultPhysicalNet(
    sampledId: number,
    accept: (id: number, bearers: Array<string>, capabilitiesOnly: boolean) => boolean
  ): number {
    let handle: connection.NetHandle;
    let bearers: Array<string> = [];
    try {
      handle = connection.getDefaultNetSync();
      if (handle.netId < 0) {
        return -1;
      }
      if (handle.netId === 0 || handle.netId === sampledId) {
        return handle.netId;
      }
      bearers = this.mapBearers(connection.getNetCapabilitiesSync(handle).bearerTypes);
    } catch (_err) {
      return -1;
    }
    if (bearers.indexOf('VPN') >= 0 ||
      (bearers.indexOf('WIFI') < 0 && bearers.indexOf('CELLULAR') < 0 && bearers.indexOf('ETHERNET') < 0)) {
      return handle.netId;
    }
    if (accept(handle.netId, bearers, false)) {
      this.recordUiNetworkEvent('netAvailable', handle.netId, bearers, `bearers=${bearers.join(',')}`);
    }
    return handle.netId;
  }

  // Tries a failed monitor again from a wake the UI already handles (screen on, foreground), at most
  // NETWORK_MONITOR_MAX_REARMS times for this service: never from a timer, a poll or after dispose.
  private rearmNetworkMonitorIfFailed(reason: string): void {
    if (this.networkMonitorFailed !== true || this.disposed || this.netConn !== null ||
      this.networkMonitorRearms >= NETWORK_MONITOR_MAX_REARMS) {
      return;
    }
    this.networkMonitorRearms += 1;
    this.appendUiEvent('network', 'info', 0,
      `[ui] network monitor re-armed on ${reason} (${this.networkMonitorRearms}/${NETWORK_MONITOR_MAX_REARMS})`);
    this.startNetworkMonitor();
  }

  public stopNetworkMonitor(): void {
    this.networkMonitorSeq += 1;
    // An intentional stop (dispose, a new start) is not a failure to retry.
    this.networkMonitorFailed = false;
    if (this.netConn === null) {
      return;
    }
    try {
      this.netConn.unregister((_err: BusinessError) => {
        // clean unregister
      });
    } catch (_err) {
      // ignore
    }
    this.netConn = null;
  }

  public startPowerAndThermalMonitor(onPowerChange: (snap: PowerSnapshot) => void): void {
    this.stopPowerAndThermalMonitor();
    if (this.disposed) {
      return;
    }
    const mySeq: number = ++this.powerSubSeq;
    try {
      const subInfo: commonEventManager.CommonEventSubscribeInfo = {
        events: [
          commonEventManager.Support.COMMON_EVENT_POWER_SAVE_MODE_CHANGED,
          commonEventManager.Support.COMMON_EVENT_THERMAL_LEVEL_CHANGED,
          commonEventManager.Support.COMMON_EVENT_SCREEN_OFF,
          commonEventManager.Support.COMMON_EVENT_SCREEN_ON
        ]
      };
      commonEventManager.createSubscriber(subInfo).then((subscriber: commonEventManager.CommonEventSubscriber) => {
        if (this.disposed || mySeq !== this.powerSubSeq) {
          return;
        }
        this.powerEventSubscriber = subscriber;
        commonEventManager.subscribe(subscriber, (err: BusinessError, data: commonEventManager.CommonEventData) => {
          if (this.disposed || mySeq !== this.powerSubSeq || (err && err.code !== 0)) {
            return;
          }
          const evName: string = data?.event ?? 'unknown';
          if (evName === commonEventManager.Support.COMMON_EVENT_THERMAL_LEVEL_CHANGED) {
            this.notifyThermalSample(onPowerChange);
            return;
          }
          const snap: PowerSnapshot = this.samplePowerAndDevice();
          // The synchronous query can lag the screen event. Honor both edges even on query failure.
          if (evName === commonEventManager.Support.COMMON_EVENT_SCREEN_OFF) {
            snap.isScreenActive = false;
            this.screenEventAtMs = snap.sampledAtMs;
          } else if (evName === commonEventManager.Support.COMMON_EVENT_SCREEN_ON) {
            snap.isScreenActive = true;
            this.screenEventAtMs = snap.sampledAtMs;
            if (this.networkMonitorFailed === true) {
              this.rearmNetworkMonitorIfFailed('screen_on');
            }
          }
          this.appendUiEvent('power', 'info', 0, `[ui] system power/thermal event=${evName} mode=${snap.powerModeLabel} thermal=${SystemDiagnosticsParser.labelThermalLevel(snap.thermalLevel ?? -1)}`);
          onPowerChange(snap);
        });
      }).catch((err: BusinessError) => {
        if (this.disposed || mySeq !== this.powerSubSeq) {
          return;
        }
        this.appendUiEvent('power', 'warn', err.code ?? -1, '[ui] power/thermal CommonEvent createSubscriber failed');
      });
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('power', 'warn', error.code ?? -1, '[ui] startPowerAndThermalMonitor exception');
    }

    try {
      thermal.registerThermalLevelCallback((level: thermal.ThermalLevel) => {
        if (this.disposed || mySeq !== this.powerSubSeq) {
          return;
        }
        const reported: number = Number(level);
        if (!Number.isInteger(reported) || reported < 0 || reported > 7) {
          return;
        }
        this.thermalEventAtMs = Date.now();
        this.lastThermalLevel = reported;
        this.notifyThermalSample(onPowerChange);
      });
      this.thermalCallbackRegistered = true;
    } catch (_thermalErr) {
      // ignore if thermal callback unsupported on runtime
    }
  }

  public stopPowerAndThermalMonitor(): void {
    this.powerSubSeq += 1;
    this.screenEventAtMs = -1;
    this.thermalEventAtMs = -1;
    this.thermalSampleAtMs = -1;
    const sub: commonEventManager.CommonEventSubscriber | null = this.powerEventSubscriber;
    this.powerEventSubscriber = null;
    if (sub !== null) {
      try {
        commonEventManager.unsubscribe(sub, (_err: BusinessError) => {
          // best-effort cleanup
        });
      } catch (_err) {
        // ignore cleanup error
      }
    }
    if (this.thermalCallbackRegistered) {
      this.thermalCallbackRegistered = false;
      try {
        thermal.unregisterThermalLevelCallback();
      } catch (_err) {
        // ignore cleanup error
      }
    }
  }

  public samplePowerAndDevice(): PowerSnapshot {
    return this.readPowerSnapshot(false);
  }

  private notifyThermalSample(onPowerChange: (snap: PowerSnapshot) => void): void {
    const previous: PowerSnapshot | null = this.lastPowerSnapshot;
    const snap: PowerSnapshot = this.readPowerSnapshot(true);
    if (snap !== previous) {
      onPowerChange(snap);
    }
  }

  private readPowerSnapshot(thermalOnly: boolean): PowerSnapshot {
    let soc: number = -1;
    let tempC: number = -1;
    let charging: number = -1;
    let pMode: number = -1;
    let active: boolean = true;
    let thermalLvl: number = -1;

    try {
      pMode = power.getPowerMode();
      this.lastSystemPowerMode = pMode;
    } catch (err) {
      pMode = this.lastSystemPowerMode ?? -1;
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('power', 'warn', error.code ?? -1, 'power.getPowerMode failed');
    }
    try {
      active = power.isActive();
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      active = this.lastPowerSnapshot === null ? true : this.lastPowerSnapshot.isScreenActive;
      this.appendUiEvent('power', 'warn', error.code ?? -1, 'power.isActive failed');
    }

    const thermalAgeMs: number = Date.now() - this.thermalEventAtMs;
    if (!(this.thermalEventAtMs >= 0 && thermalAgeMs >= 0 && thermalAgeMs < 100)) {
      try {
        const reported: number = Number(thermal.getLevel());
        if (Number.isInteger(reported) && reported >= 0 && reported <= 7) {
          this.lastThermalLevel = reported;
        }
      } catch (_thermalErr) {
        // A failed query must not override a known thermal limit.
      }
    }
    thermalLvl = this.lastThermalLevel ?? -1;

    // A temperature or power event can follow the screen event before isActive catches up.
    const sampledAtMs: number = Date.now();
    const edgeAgeMs: number = sampledAtMs - this.screenEventAtMs;
    if (this.screenEventAtMs >= 0 && edgeAgeMs >= 0 && edgeAgeMs < 1000 && this.lastPowerSnapshot !== null) {
      active = this.lastPowerSnapshot.isScreenActive;
    }
    // A thermal callback and a common event may describe the same change.
    // Reuse only within a fixed window. Screen/power broadcasts and direct reads
    // always collect a fresh sample, even while the UI is hidden.
    const previous: PowerSnapshot | null = this.lastPowerSnapshot;
    const ageMs: number = sampledAtMs - this.thermalSampleAtMs;
    if (thermalOnly && this.thermalSampleAtMs >= 0 && ageMs >= 0 && ageMs < 100 &&
      previous !== null && previous.isScreenActive === active &&
      previous.powerMode === pMode && previous.thermalLevel === thermalLvl) {
      return previous;
    }
    this.thermalSampleAtMs = thermalOnly ? sampledAtMs : -1;
    try {
      soc = batteryInfo.batterySOC;
      tempC = Math.round((batteryInfo.batteryTemperature / 10) * 10) / 10;
      charging = batteryInfo.chargingStatus;
    } catch (err) {
      this.thermalSampleAtMs = -1;
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('power', 'warn', error.code ?? -1, 'batteryInfo read failed');
    }
    const snap: PowerSnapshot = {
      sampledAtMs: sampledAtMs,
      batterySOC: soc,
      batteryTemperatureC: tempC,
      chargingStatus: charging,
      powerMode: pMode,
      powerModeLabel: this.labelPowerMode(pMode),
      thermalLevel: thermalLvl,
      isScreenActive: active,
      osFullName: deviceInfo.osFullName,
      sdkApiVersion: deviceInfo.sdkApiVersion
    };
    this.lastPowerSnapshot = snap;
    this.appendUiEvent(
      'power',
      'info',
      0,
      `Power sample SOC=${soc}% temp=${tempC}C mode=${snap.powerModeLabel} thermal=${SystemDiagnosticsParser.labelThermalLevel(thermalLvl)} api=${snap.sdkApiVersion}`
    );
    return snap;
  }

  public dispose(): void {
    this.disposed = true;
    this.vpnProcessLink?.release();
    this.vpnProcessLink = null;
    this.vpnProcessCutHook = null;
    this.onNetworkEventHook = null;
    this.stopNetworkMonitor();
    this.stopPowerAndThermalMonitor();
    this.unsubscribeExtensionState();
    this.bridge.flushPendingEvents();
    if (this.vpnObserver !== null && this.authCallbackRegistered) {
      try {
        this.vpnObserver.offAuthorizationResult();
      } catch (_err) {
        // ignore
      }
      this.authCallbackRegistered = false;
    }
  }

  private ensureAuthObserver(): void {
    try {
      if (this.vpnObserver === null) {
        this.vpnObserver = vpnExtension.createVpnObserver();
      }
      if (!this.authCallbackRegistered) {
        this.vpnObserver.onAuthorizationResult((granted: boolean) => {
          if (this.disposed || !PrivacyConsent.isCurrent(this.context, this.privacyGrant)) {
            return;
          }
          const currentUi: UiVpnControlState = this.bridge.loadUiControlState();
          // Do not let an old auth callback overwrite a newer STOP request or idle state.
          if (currentUi.desiredAction !== DesiredVpnAction.START) {
            this.appendUiEvent('auth', 'info', 0, `Ignoring auth callback (granted=${granted}) because desiredAction=${currentUi.desiredAction}`);
            return;
          }
          currentUi.authorizationGranted = granted;
          currentUi.updatedAtMs = Date.now();
          if (!granted) {
            currentUi.phase = Stage1ProbePhase.AUTH_DENIED;
            currentUi.connectionStateMirror = ConnectionState.ACTION_REQUIRED;
            currentUi.note = 'User declined system VPN authorization dialog. Manual action required.';
            this.bridge.saveUiControlState(currentUi);
            this.appendUiEvent('auth', 'warn', 0, 'VPN authorization declined by user -> ACTION_REQUIRED');
          } else {
            this.bridge.saveUiControlState(currentUi);
            this.appendUiEvent('auth', 'info', 0, 'VPN authorization granted by user');
          }
        });
        this.authCallbackRegistered = true;
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('auth', 'warn', error.code ?? -1, `VpnObserver registration failed code=${error.code ?? -1}`);
    }
  }

  // Returns the default network ID it read (0: none), or -1 when the read failed.
  private sampleCurrentDefaultNet(isCurrent: () => boolean): number {
    try {
      const handle: connection.NetHandle = connection.getDefaultNetSync();
      if (handle.netId === 0) {
        this.recordUiNetworkEvent('initial_default_net', 0, [], 'No active default network');
        return 0;
      }
      connection.getNetCapabilities(handle).then((caps: connection.NetCapabilities) => {
        if (!isCurrent()) {
          return;
        }
        const bearers: Array<string> = this.mapBearers(caps.bearerTypes);
        this.recordUiNetworkEvent('initial_default_net', handle.netId, bearers, `Initial default bearers=${bearers.join(',')}`);
      }).catch((err: BusinessError) => {
        if (!isCurrent()) {
          return;
        }
        this.appendUiEvent('network', 'warn', err.code ?? -1, `getNetCapabilities err=${err.code ?? -1}`);
      });
      return handle.netId;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('network', 'warn', error.code ?? -1, `getDefaultNetSync err=${error.code ?? -1}`);
      return -1;
    }
  }

  private recordUiNetworkEvent(
    eventType: string,
    netId: number,
    bearers: Array<string>,
    detail: string
  ): void {
    // Keep forwarding to the coalescer so that a new observer or a fresh controller
    // still sees the first edge. Only suppress duplicate diagnostic I/O.
    const last: NetworkEventRecord | undefined = this.networkEvents[this.networkEvents.length - 1];
    if (last !== undefined && last.netId === netId && last.eventType === eventType && last.detail === detail) {
      if (this.onNetworkEventHook !== null) {
        this.onNetworkEventHook(eventType, netId, bearers);
      }
      return;
    }
    const rec: NetworkEventRecord = {
      timestampMs: Date.now(),
      source: 'ui',
      eventType: eventType,
      bearerTypes: bearers,
      netId: netId,
      detail: detail
    };
    this.networkEvents.push(rec);
    if (this.networkEvents.length > 100) {
      this.networkEvents.shift();
    }
    this.appendUiEvent('network', 'info', 0, `[ui] ${eventType} netId=${netId} ${detail}`);
    if (this.onNetworkEventHook !== null) {
      this.onNetworkEventHook(eventType, netId, bearers);
    }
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

  private labelPowerMode(mode: number): string {
    if (mode === power.DevicePowerMode.MODE_POWER_SAVE) {
      return '省电模式 (MODE_POWER_SAVE)';
    }
    if (mode === power.DevicePowerMode.MODE_EXTREME_POWER_SAVE) {
      return '超级省电 (MODE_EXTREME_POWER_SAVE)';
    }
    if (mode === power.DevicePowerMode.MODE_PERFORMANCE) {
      return '性能模式 (MODE_PERFORMANCE)';
    }
    if (mode === power.DevicePowerMode.MODE_NORMAL) {
      return '标准模式 (MODE_NORMAL)';
    }
    return `未知 (${mode})`;
  }

  public appendUiEvent(
    category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system',
    level: 'info' | 'warn' | 'error',
    code: number,
    message: string
  ): void {
    const now: number = Date.now();
    this.uiEventSeq += 1;
    hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s] code=%{public}d %{public}s', category, code, message);
    const event: ProbeEvent = {
      id: `ui_${now}_${this.uiEventSeq}`,
      timestampMs: now,
      category: category,
      source: 'ui',
      level: level,
      code: code,
      message: message
    };
    this.bridge.appendEvent(event);
  }
}
