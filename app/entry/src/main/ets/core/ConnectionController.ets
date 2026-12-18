import {
  ConnectionState,
  ExtensionLifecycleState,
  Stage1ProbePhase
} from '../common/ProbeModels';
import type {
  ExtensionRuntimeSnapshot,
  PowerSnapshot,
  ProbeEvent,
  VpnProbeSnapshot
} from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import { SystemProbeService } from '../services/SystemProbeService';
import { ConnectionStateMachine } from './ConnectionStateMachine';
import type { ConnectionStateSnapshot } from './ConnectionStateMachine';
import { ConnectionDiagnostics, RateLimitedProbeGate } from './ConnectionDiagnostics';
import type {
  HostAppEvidence,
  HostAppLifecycleState,
  LayeredConnectionEvidence,
  TunForwardingEvidence
} from './ConnectionDiagnostics';
import { ConnectionNotificationService } from './ConnectionNotificationService';
import type { NotificationPublishStatus } from './ConnectionNotificationService';
import { NativeCoreAdapter } from './NativeCoreAdapter';
import type {
  NativeLibraryProbeResult,
  NativePhysicalNetResult
} from './NativeCoreAdapter';
import { ProfileConfigManager } from './ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  BuiltSingBoxConfig,
  ConfigValidationResult,
  DnsPolicyConfig,
  PowerProfileMode,
  TunRuntimeConfig
} from './ProfileConfigManager';
import { ReconnectPolicy } from './ReconnectPolicy';
import type { PowerTuningRecommendation, RecoveryDirective } from './ReconnectPolicy';
import { TelemetryMetrics } from './TelemetryMetrics';
import type { CoreRuntimeMetricsSnapshot, StabilityTelemetrySnapshot } from './TelemetryMetrics';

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
  notificationStatus: NotificationPublishStatus;
  telemetry: StabilityTelemetrySnapshot;
  nativeProbe: Stage2NativeProbeSummary | null;
  lastConfigSummary: string;
}

export class ConnectionController {
  private readonly probeService: SystemProbeService;
  private readonly stateMachine: ConnectionStateMachine;
  private readonly reconnectPolicy: ReconnectPolicy;
  private readonly telemetry: TelemetryMetrics;
  private readonly notificationService: ConnectionNotificationService;
  private readonly probeGate: RateLimitedProbeGate;

  private activeCtrlGeneration: number = 0;
  private activeStage2Mode: boolean = false;
  private lastNativeProbe: Stage2NativeProbeSummary | null = null;
  private lastConfigSummary: string = '尚未校验 Stage 2 配置';
  private lastPowerMode: PowerProfileMode = 'normal';
  private lastMemLimitMb: number = 40;
  private hostAppState: HostAppLifecycleState = 'FOREGROUND';
  private hostTransitionMs: number = Date.now();
  private uiVisible: boolean = true;
  private isScreenActive: boolean = true;
  private seenSysEventIds: Set<string> = new Set<string>();
  private retryTimerId: number = -1;
  private lastProfile: AuthorizedOutboundProfile | null = null;
  private lastDnsPolicy: DnsPolicyConfig | null = null;
  private lastTunConfig: TunRuntimeConfig | null = null;
  private lastDefaultRoute: boolean = false;
  private lastDryRun: boolean = true;
  private lastRestartReason: string = '';

  public constructor(probeService: SystemProbeService) {
    this.probeService = probeService;
    this.stateMachine = new ConnectionStateMachine();
    this.reconnectPolicy = new ReconnectPolicy(5, 1500, 60000);
    this.telemetry = new TelemetryMetrics();
    this.notificationService = new ConnectionNotificationService(probeService.getSelfBundleName());
    this.probeGate = new RateLimitedProbeGate(30000);

    this.probeService.setNetworkEventHook((eventType: string, netId: number, bearers: Array<string>) => {
      this.handleNetworkEvent(eventType, netId, bearers);
    });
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

  public getLayeredEvidence(): LayeredConnectionEvidence {
    const now: number = Date.now();
    const smSnap: ConnectionStateSnapshot = this.stateMachine.getSnapshot();
    const vpnSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();
    const telSnap: StabilityTelemetrySnapshot = this.telemetry.getSnapshot(now);
    const coreLoaded: boolean = this.lastNativeProbe !== null && this.lastNativeProbe.coreProbe.loaded;
    const coreRunning: boolean = extSnap.coreRunning === true || smSnap.coreRunning;

    const hostApp: HostAppEvidence = {
      lifecycleState: this.hostAppState,
      lastTransitionMs: this.hostTransitionMs,
      uiVisible: this.uiVisible
    };
    const tunEv: TunForwardingEvidence = ConnectionDiagnostics.assessTunForwarding(
      0,
      0,
      0,
      0,
      0,
      false
    );
    const endToEnd = ConnectionDiagnostics.classifyEndToEndOutcome(
      false,
      0,
      this.reconnectPolicy.isNetworkAvailable(),
      false,
      false,
      'End-to-end authorized request probe pending user trigger or local device verification',
      0
    );

    return ConnectionDiagnostics.buildSnapshot(
      smSnap.state,
      hostApp,
      vpnSnap,
      coreLoaded,
      coreRunning,
      telSnap.latestCoreMetrics !== null ? telSnap.latestCoreMetrics.sessionId : smSnap.generation,
      smSnap.errorCode,
      this.lastRestartReason,
      tunEv,
      endToEnd,
      telSnap.latestCoreMetrics,
      now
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

    const probe: Stage2NativeProbeSummary = this.probeNativeEnvironment();
    if (probe.coreProbe.loaded && probe.coreProbe.coreLinked) {
      const nativeCheck = NativeCoreAdapter.checkConfig(built.configJson);
      if (!nativeCheck.valid) {
        this.lastConfigSummary = `sing-box 内核校验失败: ${nativeCheck.errors.join('; ')}`;
        return nativeCheck;
      }
      this.lastConfigSummary = `通过 (ArkTS + libsingbox.so 双重校验): ${built.sanitizedSummary}`;
      return nativeCheck;
    }

    this.lastConfigSummary = `通过本地 Schema/防回环校验 (${probe.coreProbe.errorCode || 'libsingbox 未加载'}): ${built.sanitizedSummary}`;
    return built.validation;
  }

  public async startStage2Session(
    profile: AuthorizedOutboundProfile,
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig,
    isDefaultRoute: boolean,
    useDryRun: boolean
  ): Promise<ConnectionStateSnapshot> {
    this.clearRetryTimer();
    const now: number = Date.now();
    this.lastProfile = profile;
    this.lastDnsPolicy = dnsPolicy;
    this.lastTunConfig = tunConfig;
    this.lastDefaultRoute = isDefaultRoute;
    this.lastDryRun = useDryRun;

    this.telemetry.recordSessionAttempt();
    this.activeStage2Mode = true;

    const directive: RecoveryDirective = this.reconnectPolicy.onUserStartRequested();
    const gen: number = this.stateMachine.beginConnecting(`stage2_${now}`, directive.reason, now);
    this.activeCtrlGeneration = gen;
    await this.pushNotificationUpdate();

    if (directive.action === 'PAUSE_OFFLINE') {
      this.stateMachine.enterRetrying(gen, directive.reason, 'OFFLINE', directive.reason, Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    if (!useDryRun && !ProfileConfigManager.isProfileConfigured(profile)) {
      this.reconnectPolicy.onUserManualStop();
      this.stateMachine.enterActionRequired(
        gen,
        'ERR_PROFILE_UNCONFIGURED',
        '尚未配置已授权节点服务器与凭据；拒绝启动或伪造已连接（可切换至 Dry-Run 本地链路校验模式）。',
        Date.now()
      );
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    const built: BuiltSingBoxConfig = useDryRun
      ? ProfileConfigManager.buildDryRunTunDiagnosticConfig(dnsPolicy, tunConfig)
      : ProfileConfigManager.buildSingBoxConfig(profile, dnsPolicy, tunConfig);
    if (!built.valid) {
      this.reconnectPolicy.onCoreError('ERR_CONFIG_INVALID', false);
      this.stateMachine.enterFailed(gen, 'ERR_CONFIG_INVALID', built.validation.errors.join('; '), Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    const savedConfigPath: string | null = this.probeService.getBridge().saveSingBoxConfig(built.configJson);
    if (savedConfigPath === null) {
      this.reconnectPolicy.onCoreError('ERR_CONFIG_PERSIST', false);
      this.stateMachine.enterFailed(gen, 'ERR_CONFIG_PERSIST', '无法写入沙箱 sing-box 运行配置文件', Date.now());
      await this.pushNotificationUpdate();
      return this.stateMachine.getSnapshot();
    }

    const tunParts: Array<string> = tunConfig.tunAddressCidr.split('/');
    const tunAddr: string = tunParts[0];
    const prefixLen: number = tunParts.length > 1 ? Number(tunParts[1]) : 24;

    const vpnSnap: VpnProbeSnapshot = await this.probeService.startStage2VpnSession(
      tunConfig.splitMode,
      tunConfig.splitBundleNames,
      isDefaultRoute,
      savedConfigPath,
      this.lastMemLimitMb,
      useDryRun,
      this.lastPowerMode,
      tunConfig.mtu,
      tunAddr,
      Number.isInteger(prefixLen) ? prefixLen : 24
    );

    if (gen !== this.activeCtrlGeneration) {
      return this.stateMachine.getSnapshot();
    }
    this.reconcileIntoStateMachine(vpnSnap);
    await this.pushNotificationUpdate();
    return this.stateMachine.getSnapshot();
  }

  public async stopSession(): Promise<ConnectionStateSnapshot> {
    this.clearRetryTimer();
    const now: number = Date.now();
    const gen: number = this.stateMachine.getActiveGeneration();
    const directive: RecoveryDirective = this.reconnectPolicy.onUserManualStop();
    this.activeStage2Mode = false;
    this.stateMachine.beginDisconnecting(gen, directive.reason, now);
    await this.pushNotificationUpdate();

    const vpnSnap: VpnProbeSnapshot = await this.probeService.stopVpnProbe();
    const doneNow: number = Date.now();
    if (vpnSnap.phase === Stage1ProbePhase.ERROR) {
      const codeStr: string = vpnSnap.coreErrorCode ?? `VPN_${vpnSnap.lastErrorCode}`;
      this.stateMachine.enterFailed(gen, codeStr, vpnSnap.lastErrorMessage, doneNow);
      this.telemetry.recordDisconnect(`stop_error:${codeStr}`, doneNow);
      await this.pushNotificationUpdate();
    } else if (vpnSnap.phase === Stage1ProbePhase.IDLE) {
      this.stateMachine.completeDisconnected(gen, vpnSnap.note, doneNow);
      this.telemetry.recordDisconnect('user_manual_stop', doneNow);
      await this.notificationService.cancelCard();
    }
    return this.stateMachine.getSnapshot();
  }

  public async handleNotificationAction(action: string): Promise<ConnectionStateSnapshot> {
    if (action === 'disconnect') {
      return await this.stopSession();
    }
    if (action === 'reconnect' &&
      this.lastProfile !== null &&
      this.lastDnsPolicy !== null &&
      this.lastTunConfig !== null) {
      this.lastRestartReason = 'notification_reconnect';
      await this.stopSession();
      return await this.startStage2Session(
        this.lastProfile,
        this.lastDnsPolicy,
        this.lastTunConfig,
        this.lastDefaultRoute,
        this.lastDryRun
      );
    }
    return this.stateMachine.getSnapshot();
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
    if (!this.activeStage2Mode) {
      this.absorbSystemMarkers();
      return this.stateMachine.getSnapshot();
    }

    const vpnSnap: VpnProbeSnapshot = this.probeService.readSnapshot();
    this.reconcileIntoStateMachine(vpnSnap);

    if (this.lastNativeProbe !== null && this.lastNativeProbe.coreProbe.loaded) {
      const coreMetrics: CoreRuntimeMetricsSnapshot | null = NativeCoreAdapter.getCoreMetrics();
      if (coreMetrics !== null) {
        this.telemetry.updateCoreMetrics(coreMetrics);
      }
    }
    this.absorbSystemMarkers();
    void this.pushNotificationUpdate();
    return this.stateMachine.getSnapshot();
  }

  public onVisibilityChanged(isUiVisible: boolean, latestPower: PowerSnapshot | null): PowerTuningRecommendation {
    this.uiVisible = isUiVisible;
    this.hostAppState = isUiVisible ? 'FOREGROUND' : 'BACKGROUND';
    this.hostTransitionMs = Date.now();
    if (latestPower !== null) {
      this.isScreenActive = latestPower.isScreenActive;
      this.telemetry.updatePowerSnapshot(latestPower);
    }
    const sysMode: number = latestPower !== null ? latestPower.powerMode : 600;
    const rec: PowerTuningRecommendation = ReconnectPolicy.recommendedPowerTuning(isUiVisible, sysMode);
    this.applyPowerRecommendation(rec);
    return rec;
  }

  public onPowerSampled(powerSnap: PowerSnapshot, isUiVisible: boolean): PowerTuningRecommendation {
    this.uiVisible = isUiVisible;
    this.isScreenActive = powerSnap.isScreenActive;
    this.telemetry.updatePowerSnapshot(powerSnap);
    const rec: PowerTuningRecommendation = ReconnectPolicy.recommendedPowerTuning(isUiVisible, powerSnap.powerMode);
    this.applyPowerRecommendation(rec);
    return rec;
  }

  public exportSanitizedStage2Report(): string | null {
    const payload: Stage2DiagnosticReport = {
      reportVersion: '2.1.0-stage2',
      generatedAtMs: Date.now(),
      stateSnapshot: this.stateMachine.getSnapshot(),
      layeredEvidence: this.getLayeredEvidence(),
      notificationStatus: this.notificationService.getStatus(),
      telemetry: this.telemetry.getSnapshot(Date.now()),
      nativeProbe: this.lastNativeProbe,
      lastConfigSummary: Sanitizer.redactText(this.lastConfigSummary)
    };
    const path: string | null = this.probeService.getBridge().writeSanitizedStage2Report(
      JSON.stringify(payload, null, 2)
    );
    if (path !== null) {
      this.telemetry.recordMarker(`exported_stage2_report:${path}`);
    }
    return path;
  }

  public dispose(): void {
    this.clearRetryTimer();
    this.probeService.setNetworkEventHook(null);
    void this.notificationService.cancelCard();
  }

  private async pushNotificationUpdate(): Promise<void> {
    const smSnap: ConnectionStateSnapshot = this.stateMachine.getSnapshot();
    const telSnap: StabilityTelemetrySnapshot = this.telemetry.getSnapshot(Date.now());
    await this.notificationService.updateCard(
      {
        state: smSnap.state,
        connectedDurationMs: telSnap.activeSessionUptimeMs,
        rxBytes: 0,
        txBytes: 0,
        rxRateBps: 0,
        txRateBps: 0
      },
      this.isScreenActive
    );
  }

  private handleNetworkEvent(eventType: string, netId: number, bearers: Array<string>): void {
    const primaryBearer: string = bearers.length > 0 ? bearers[0] : 'UNKNOWN';
    if (eventType === 'netLost' || eventType === 'netUnavailable') {
      const directive: RecoveryDirective = this.reconnectPolicy.onNetworkLost(netId);
      if (directive.action === 'PAUSE_OFFLINE' && this.stateMachine.getState() === ConnectionState.CONNECTED) {
        this.clearRetryTimer();
        this.stateMachine.enterRetrying(
          this.activeCtrlGeneration,
          directive.reason,
          'NETWORK_LOST',
          directive.reason,
          Date.now()
        );
        this.telemetry.recordDisconnect('network_lost', Date.now());
        void this.pushNotificationUpdate();
      }
      return;
    }

    if (eventType === 'netCapabilitiesChange' && bearers.indexOf('VPN') < 0) {
      this.telemetry.recordNetworkSwitch();
      const directive: RecoveryDirective = this.reconnectPolicy.onNetworkSwitched(primaryBearer, netId);
      if (directive.action === 'NOTIFY_CORE_NET_CHANGE' &&
        this.lastNativeProbe !== null &&
        this.lastNativeProbe.coreProbe.loaded) {
        NativeCoreAdapter.notifyNetworkChange(primaryBearer, netId, true);
      }
      return;
    }

    if (eventType === 'netAvailable') {
      const directive: RecoveryDirective = this.reconnectPolicy.onNetworkAvailable(primaryBearer, netId);
      if (directive.action === 'NOTIFY_CORE_NET_CHANGE' &&
        this.lastNativeProbe !== null &&
        this.lastNativeProbe.coreProbe.loaded) {
        NativeCoreAdapter.notifyNetworkChange(primaryBearer, netId, true);
      } else if (directive.action === 'START_CONNECT') {
        this.lastRestartReason = `network_restored:${primaryBearer}`;
        this.telemetry.recordMarker(`network_restored:${primaryBearer}:${netId}`);
      }
    }
  }

  private reconcileIntoStateMachine(vpnSnap: VpnProbeSnapshot): void {
    const now: number = Date.now();
    const gen: number = this.activeCtrlGeneration;
    const extSnap: ExtensionRuntimeSnapshot = this.probeService.getBridge().loadExtensionSnapshot();

    if (vpnSnap.phase === Stage1ProbePhase.AUTH_DENIED || vpnSnap.lastErrorCode === 2203001) {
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

    if (vpnSnap.phase === Stage1ProbePhase.ERROR) {
      const errCode: string = vpnSnap.coreErrorCode !== undefined && vpnSnap.coreErrorCode.length > 0
        ? vpnSnap.coreErrorCode
        : `VPN_${vpnSnap.lastErrorCode}`;
      const recoverable: boolean = errCode !== 'CORE_LIBRARY_UNAVAILABLE' &&
        errCode !== 'ERR_CORE_NOT_LINKED' &&
        errCode !== 'ERR_CONFIG_INVALID' &&
        errCode !== 'ERR_CONFIG_MISSING' &&
        vpnSnap.lastErrorCode !== 2200001;

      const directive: RecoveryDirective = this.reconnectPolicy.onCoreError(errCode, recoverable);
      if (directive.action === 'SCHEDULE_RETRY') {
        this.telemetry.recordReconnectAttempt();
        this.stateMachine.enterRetrying(gen, directive.reason, errCode, vpnSnap.lastErrorMessage, now);
      } else {
        this.telemetry.recordDisconnect(`error:${errCode}`, now);
        this.stateMachine.enterFailed(gen, errCode, vpnSnap.lastErrorMessage, now);
      }
      return;
    }

    if (vpnSnap.tunFd >= 0) {
      this.stateMachine.attachTunDescriptor(gen, vpnSnap.tunFd, now);
    }

    if (vpnSnap.dataPlaneAttached &&
      extSnap.coreRunning === true &&
      vpnSnap.tunFd >= 0 &&
      vpnSnap.connectionStateMirror === ConnectionState.CONNECTED) {
      if (this.stateMachine.getState() !== ConnectionState.CONNECTED) {
        const wasRetry: boolean = this.reconnectPolicy.getAttemptCount() > 0;
        if (this.stateMachine.confirmConnected(gen, vpnSnap.tunFd, true, true, vpnSnap.note, now)) {
          this.reconnectPolicy.onConnectedSucceeded();
          this.telemetry.recordConnected(now, wasRetry);
        }
      }
      return;
    }

    if (vpnSnap.phase === Stage1ProbePhase.IDLE &&
      !vpnSnap.extensionAlive &&
      this.reconnectPolicy.isUserDesiringConnected() &&
      extSnap.lifecycleState === ExtensionLifecycleState.DESTROYED) {
      this.lastRestartReason = 'service_reclaimed';
      this.telemetry.recordServiceReclaim(now);
      const reclaimDir: RecoveryDirective = this.reconnectPolicy.onServiceReclaimed();
      if (reclaimDir.action === 'PAUSE_OFFLINE' || reclaimDir.action === 'SCHEDULE_RETRY') {
        this.stateMachine.enterRetrying(gen, reclaimDir.reason, 'SERVICE_RECLAIMED', reclaimDir.reason, now);
      } else if (reclaimDir.action === 'FAIL_EXHAUSTED') {
        this.stateMachine.enterFailed(gen, 'SERVICE_RECLAIMED', reclaimDir.reason, now);
      }
    }
  }

  private applyPowerRecommendation(rec: PowerTuningRecommendation): void {
    const changed: boolean = rec.powerMode !== this.lastPowerMode || rec.memLimitMb !== this.lastMemLimitMb;
    this.lastPowerMode = rec.powerMode;
    this.lastMemLimitMb = rec.memLimitMb;
    if (changed && this.lastNativeProbe !== null && this.lastNativeProbe.coreProbe.loaded) {
      NativeCoreAdapter.updatePowerMode(rec.powerMode);
      this.telemetry.recordMarker(`power_mode:${rec.powerMode}:limit=${rec.memLimitMb}MiB`);
    }
  }

  private absorbSystemMarkers(): void {
    const events: Array<ProbeEvent> = this.probeService.readEvents();
    for (let i = 0; i < events.length; i++) {
      const ev: ProbeEvent = events[i];
      if (ev.source === 'system' && !this.seenSysEventIds.has(ev.id)) {
        this.seenSysEventIds.add(ev.id);
        this.telemetry.recordMarker(`[${ev.source}] ${ev.message}`);
      }
    }
  }

  private clearRetryTimer(): void {
    if (this.retryTimerId !== -1) {
      clearTimeout(this.retryTimerId);
      this.retryTimerId = -1;
    }
  }
}
