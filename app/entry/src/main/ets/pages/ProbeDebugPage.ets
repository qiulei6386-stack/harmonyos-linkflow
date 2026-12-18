import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import {
  AppVisibilityOutcome,
  ConnectionState,
  SplitTunnelMode,
  Stage1ProbePhase,
  createIdleVpnSnapshot
} from '../common/ProbeModels';
import type {
  AppVisibilityItem,
  FdBreakdownSnapshot,
  NetworkEventRecord,
  PowerSnapshot,
  ProbeEvent,
  VpnProbeSnapshot
} from '../common/ProbeModels';
import { PresetAppEntry, PresetCatalogDocument, createInitialPresetCatalog } from '../common/PresetCatalog';
import { SystemDiagnosticsParser } from '../common/SystemDiagnosticsParser';
import { VpnConfigRules } from '../common/VpnConfigRules';
import { SystemProbeService } from '../services/SystemProbeService';
import { ConnectionController } from '../core/ConnectionController';
import type { Stage2NativeProbeSummary } from '../core/ConnectionController';
import type {
  ConnectionVerificationStage,
  ExternalVerificationBaseline,
  LayeredConnectionEvidence
} from '../core/ConnectionDiagnostics';
import { NotificationCardFormatter } from '../core/NotificationCardFormatter';
import type { ConnectionStateSnapshot } from '../core/ConnectionStateMachine';
import { ProfileConfigManager } from '../core/ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  AuthorizedProxyProtocol,
  ConfigValidationResult,
  DnsPolicyConfig,
  RealityProfile,
  TunRuntimeConfig
} from '../core/ProfileConfigManager';
import type { StabilityTelemetrySnapshot } from '../core/TelemetryMetrics';
import type { TrafficRateSample } from '../core/TrafficRateTracker';

@Entry
@Component
struct ProbeDebugPage {
  @State private vpnSnapshot: VpnProbeSnapshot = createIdleVpnSnapshot();
  @State private splitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @State private bundleInput: string = '';
  @State private manualBundles: Array<string> = ['com.huawei.hmos.browser'];
  @State private inputError: string = '';
  @State private isDefaultRouteProbe: boolean = false;
  @State private appChecks: Array<AppVisibilityItem> = [];
  @State private networkEvents: Array<NetworkEventRecord> = [];
  @State private powerSnapshot: PowerSnapshot | null = null;
  @State private probeEvents: Array<ProbeEvent> = [];
  @State private exportedReportPath: string = '';
  @State private presetCatalog: PresetCatalogDocument = createInitialPresetCatalog();
  @State private uiVisible: boolean = true;

  // Stage 2 state mirrors driven strictly by ArkUI-decoupled ConnectionController
  @State private stage2State: ConnectionStateSnapshot = {
    state: ConnectionState.DISCONNECTED,
    generation: 0,
    sessionId: '',
    tunFd: -1,
    coreRunning: false,
    dataPlaneVerified: false,
    reason: '未启动阶段二核心',
    errorCode: '',
    errorMessage: '',
    updatedAtMs: 0,
    connectedSinceMs: 0,
    history: []
  };
  @State private stage2Telemetry: StabilityTelemetrySnapshot | null = null;
  @State private nativeProbe: Stage2NativeProbeSummary | null = null;
  @State private stage2Evidence: LayeredConnectionEvidence | null = null;
  @State private stage2Rates: TrafficRateSample | null = null;
  @State private stage2ConfigSummary: string = '尚未校验 Stage 2 配置';
  @State private stage2NotifyStatus: string = '通知状态待检查';
  @State private stage2ProbeUrlInput: string = '';
  @State private stage2ExportPath: string = '';
  @State private stage2DryRunMode: boolean = true;
  @State private allowFreeOsMemoryOnDrop: boolean = true;
  @State private extVerifyBaselineNote: string = '尚未采样请求前基线';
  @State private extVerifyExitMatched: boolean = true;

  // Local authorized outbound profile draft (empty by default; never logged or exported)
  @State private profileProtocol: AuthorizedProxyProtocol = 'trojan';
  @State private profileServerInput: string = '';
  @State private profilePortInput: string = '443';
  @State private profileCredentialInput: string = '';
  @State private profileSniInput: string = '';
  @State private profileTlsEnabled: boolean = true;
  @State private realityEnabled: boolean = false;
  @State private realityPublicKey: string = '';
  @State private realityShortId: string = '';
  @State private realityFingerprint: string = 'chrome';
  @State private realityVision: boolean = false;
  @State private realityUri: string = '';
  @State private loadingSubscription: boolean = false;
  @State private matchingProfiles: Array<AuthorizedOutboundProfile> = [];
  @State private choice: number = 0;
  @State private localFeedback: string = '';
  @State private localPassed: boolean = false;
  @State private profileRevision: number = 0;
  @State private validatedProfileRevision: number = -1;
  @State private profileDraftNotice: string = '未填写本地授权配置（默认空模板，不预置凭据）';

  @State private debugAccessAllowed: boolean = false;
  private suppressUriOnChange: boolean = false;
  private probeService: SystemProbeService | null = null;
  private connectionController: ConnectionController | null = null;
  private refreshTimerId: number = -1;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const svc: SystemProbeService = new SystemProbeService(ctx);
    // Strict fail-closed Release guard: never initialize or render engineering probe page in Release builds.
    if (!svc.isDebugBuild()) {
      this.debugAccessAllowed = false;
      this.getUIContext().getRouter().back();
      return;
    }
    this.debugAccessAllowed = true;
    this.probeService = svc;
    this.connectionController = new ConnectionController(this.probeService);
    this.connectionController.setOnStatePushHook(() => {
      if (this.uiVisible) {
        this.syncFromBridge();
      }
    });
    const lastExit: string | undefined = AppStorage.get<string>('linkflowLastExitSummary');
    if (lastExit !== undefined && lastExit.length > 0) {
      this.connectionController.setLastExitSummary(lastExit);
    }
    const savedProfile: AuthorizedOutboundProfile = this.connectionController.loadAuthorizedProfileDraft();
    this.fillProfile(savedProfile);
    if (ProfileConfigManager.isProfileConfigured(savedProfile)) {
      this.profileDraftNotice = `已加载本地授权配置草稿 (${savedProfile.protocol}, 已隐去凭据与地址)`;
    }
    this.probeService.startNetworkMonitor();
    this.probeService.startPowerAndThermalMonitor((snap: PowerSnapshot) => {
      this.powerSnapshot = snap;
      if (this.connectionController !== null) {
        this.connectionController.onPowerSampled(snap, this.uiVisible);
      }
    });
    this.powerSnapshot = this.probeService.samplePowerAndDevice();
    this.connectionController.onPowerSampled(this.powerSnapshot, true);
    this.nativeProbe = this.connectionController.probeNativeEnvironment();
    this.syncFromBridge();
    this.consumePendingNotificationAction();
  }

  private markProfileDirty(): void {
    this.profileRevision += 1;
    this.validatedProfileRevision = -1;
    this.localPassed = false;
  }

  private handleRealityUriInputChange(v: string, hintText: string): void {
    // Ignore programmatic clears triggered by fillProfile() so first-import validation is never wiped!
    if (v === this.realityUri) {
      return;
    }
    if (this.suppressUriOnChange && v.length === 0) {
      this.suppressUriOnChange = false;
      return;
    }
    this.suppressUriOnChange = false;
    this.realityUri = v;
    this.markProfileDirty();
    this.localFeedback = v.length > 0 ? hintText : '';
  }

  private isLocalProfileReadyForRouteToggle(): boolean {
    return this.localPassed &&
      this.validatedProfileRevision === this.profileRevision &&
      !this.stage2DryRunMode &&
      this.splitMode === SplitTunnelMode.ALLOW_LIST &&
      this.manualBundles.length === 1 &&
      this.manualBundles[0] === 'com.huawei.hmos.browser' &&
      !this.vpnSnapshot.extensionAlive;
  }

  private fillProfile(profile: AuthorizedOutboundProfile): void {
    if (this.realityUri.length > 0) {
      this.suppressUriOnChange = true;
    }
    this.realityUri = '';
    this.profileProtocol = profile.protocol;
    this.profileServerInput = profile.server;
    this.profilePortInput = profile.serverPort > 0 ? profile.serverPort.toString() : '443';
    this.profileCredentialInput = profile.credential;
    this.profileSniInput = profile.serverName;
    this.realityEnabled = profile.protocol === 'vless' && profile.reality !== undefined;
    this.profileTlsEnabled = this.realityEnabled || profile.tlsEnabled;
    this.realityPublicKey = profile.reality?.publicKey ?? '';
    this.realityShortId = profile.reality?.shortId ?? '';
    this.realityFingerprint = profile.reality?.fingerprint ?? 'chrome';
    this.realityVision = profile.reality?.flow === 'xtls-rprx-vision';
    this.markProfileDirty();
    this.stage2ConfigSummary = '尚未校验 Stage 2 配置';
  }

  private showCheck(text: string, passed: boolean): void {
    this.localFeedback = text;
    this.localPassed = passed;
    this.profileDraftNotice = text;
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 2800 });
    } catch (_err) {
      // Inline status remains available.
    }
  }

  private checkLocal(): void {
    if (this.connectionController === null) {
      this.showCheck('应用尚未就绪，请重试', false);
      return;
    }
    const targetRev: number = this.profileRevision;
    const profile: AuthorizedOutboundProfile = this.buildCurrentAuthorizedProfile();
    const dns: DnsPolicyConfig = ProfileConfigManager.createDefaultDnsPolicy();
    const tun: TunRuntimeConfig = ProfileConfigManager.createDefaultTunRuntimeConfig();
    tun.splitMode = this.splitMode;
    tun.splitBundleNames = this.manualBundles;
    const result: ConfigValidationResult = this.connectionController.validateConfiguration(
      profile,
      dns,
      tun,
      this.stage2DryRunMode
    );
    if (!result.valid) {
      this.validatedProfileRevision = -1;
      const fields: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
      const detail: string = !this.stage2DryRunMode && !fields.valid
        ? fields.errors[0]
        : '核心配置未通过，请检查上方配置检查结果';
      this.showCheck('未通过 · ' + detail, false);
    } else if (this.stage2DryRunMode) {
      this.validatedProfileRevision = targetRev;
      this.showCheck('基础校验通过 · Dry-Run 尚未使用节点', true);
    } else {
      this.validatedProfileRevision = targetRev;
      this.showCheck('节点配置校验通过 · 尚未验证联网', true);
    }
    this.syncStage2FromController();
  }

  private chooseLocal(i: number): void {
    if (i < 0 || i >= this.matchingProfiles.length) {
      return;
    }
    this.choice = i;
    this.fillProfile(this.matchingProfiles[i]);
    this.stage2DryRunMode = false;
    this.checkLocal();
  }

  // Only the visible, explicit HTTPS button can request a subscription.
  // No timer, retries, redirect, local file, or logging of URL/response.
  private async requestOnceFromPhone(): Promise<void> {
    const target: string = this.realityUri.trim();
    if (this.loadingSubscription || this.vpnSnapshot.extensionAlive) {
      return;
    }
    if (
      !/^https:\/\/[^\s\/@?#]+(?:[/?][^\s#]*)?$/i.test(target) ||
      target.length > 4096 ||
      target.indexOf('\\') >= 0 ||
      /[\x00-\x1F]/.test(target)
    ) {
      this.showCheck('仅接受手动填入的单条 HTTPS 地址，不支持 HTTP 或内嵌账号密码。', false);
      return;
    }
    this.loadingSubscription = true;
    this.matchingProfiles = [];
    this.suppressUriOnChange = true;
    this.realityUri = '';
    this.markProfileDirty();
    this.localFeedback = '正从你指定的 HTTPS 地址读取一次…';
    const client: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await client.request(target, {
        method: http.RequestMethod.GET,
        maxRedirects: 0,
        usingCache: false,
        connectTimeout: 6000,
        readTimeout: 9000,
        maxLimit: 262144,
        expectDataType: http.HttpDataType.STRING,
        header: {
          'Cache-Control': 'no-cache, no-store',
          'Pragma': 'no-cache',
          'Accept': 'text/plain, */*'
        }
      });
      if (resp.responseCode !== 200 || typeof resp.result !== 'string') {
        this.showCheck('读取失败 · HTTP ' + String(resp.responseCode) + '。请检查有效期，不跟随跳转。', false);
        return;
      }
      this.readLocalContent(resp.result as string);
    } catch (_failure) {
      this.showCheck('读取失败 · 请检查网络、地址有效期及 HTTPS 证书。可使用离线正文。', false);
    } finally {
      this.loadingSubscription = false;
      client.destroy();
    }
  }

  private importReality(): void {
    if (!this.loadingSubscription) {
      this.readLocalContent(this.realityUri);
    }
  }

  private readLocalContent(text: string): void {
    this.markProfileDirty();
    this.matchingProfiles = [];
    this.choice = 0;
    let input: string = text.trim();
    if (input.length === 0 || input.length > 262144) {
      this.showCheck('请粘贴单个节点或订阅正文，最大 256 KiB', false);
      return;
    }
    if (/^https?:/i.test(input)) {
      this.showCheck('网址请用首页的 HTTPS 单次读取按钮。也可提供离线正文。', false);
      return;
    }
    if (!/vless:\/\//i.test(input)) {
      try {
        let raw: string = input.replace(/\s/g, '').replace(/-/g, '+').replace(/_/g, '/');
        if (!/^[A-Za-z0-9+/]+={0,2}$/.test(raw)) {
          this.showCheck('需要单条 VLESS 分享链接或 Base64 订阅正文', false);
          return;
        }
        raw += '='.repeat((4 - raw.length % 4) % 4);
        const decoder: util.Base64Helper = new util.Base64Helper();
        input = util.TextDecoder.create('utf-8').decodeToString(decoder.decodeSync(raw));
      } catch (_err) {
        this.showCheck('未识别 Base64 正文，请检查是否复制完整', false);
        return;
      }
    }
    const items: Array<string> = input.split(/(?=vless:\/\/)/i);
    const found: Array<AuthorizedOutboundProfile> = [];
    for (let i: number = 0; i < items.length && found.length < 16; i++) {
      const line: string = items[i].trim().split(/[\r\n]/)[0];
      if (!/^vless:\/\//i.test(line)) {
        continue;
      }
      const profile: AuthorizedOutboundProfile | null = ProfileConfigManager.parseRealityUri(line);
      if (profile !== null) {
        found.push(profile);
      }
    }
    if (found.length === 0) {
      let detail: string = '请检查 UUID、pbk、SNI、端口与 Short ID';
      if (!/vless:\/\//i.test(input)) {
        detail = '正文内未找到 VLESS 节点';
      } else if (!/[?&]security=reality(?:&|#|$)/i.test(input)) {
        detail = '未找到 REALITY 节点';
      } else if (/[?&]type=/i.test(input) && !/[?&]type=(tcp|raw)(?:&|#|$)/i.test(input)) {
        detail = '只支持 TCP 或 RAW 传输';
      }
      this.showCheck('未导入 · ' + detail, false);
      return;
    }
    this.matchingProfiles = found;
    this.chooseLocal(0);
  }

  private startBrowserCheck(): void {
    if (
      this.connectionController === null ||
      !this.isLocalProfileReadyForRouteToggle() ||
      this.realityUri.length !== 0 ||
      !this.isDefaultRouteProbe
    ) {
      this.showCheck('请先校验节点，确认只选系统浏览器，并打开本次浏览器路由开关。', false);
      return;
    }
    const profile: AuthorizedOutboundProfile = this.buildCurrentAuthorizedProfile();
    const tun: TunRuntimeConfig = ProfileConfigManager.createDefaultTunRuntimeConfig();
    tun.splitMode = SplitTunnelMode.ALLOW_LIST;
    tun.splitBundleNames = ['com.huawei.hmos.browser'];
    if (!ProfileConfigManager.validateProfile(profile).valid || profile.reality === undefined) {
      this.showCheck('需要有效的 REALITY 配置。', false);
      return;
    }
    void this.connectionController.startStage2Session(
      profile,
      ProfileConfigManager.createDefaultDnsPolicy(),
      tun,
      this.isDefaultRouteProbe,
      false
    ).then(() => {
      this.syncFromBridge();
    });
  }

  private formatFdBreakdownLine(fd: FdBreakdownSnapshot | undefined): string {
    if (fd === undefined || fd.total < 0) {
      return 'FD 分类: 暂无数据';
    }
    const regDetail: string = (fd.regularAppSandbox !== undefined || fd.regularSystem !== undefined)
      ? `(app=${fd.regularAppSandbox ?? 0}/sys=${fd.regularSystem ?? 0}/proc=${fd.regularProcSys ?? 0}/tmp=${fd.regularTmpMem ?? 0}/oth=${fd.regularOther ?? 0})`
      : '';
    return `FD 分类 · total=${fd.total} sock=${fd.socketTotal}(tcp=${fd.tcpSockets}/udp=${fd.udpSockets}/unix=${fd.unixSockets}/nl=${fd.netlinkSockets}/oth=${fd.otherSockets}) ` +
      `pipe=${fd.pipe} epoll=${fd.anonInodeEventpoll} anon=${fd.anonInodeOther} dev=${fd.devNode} file=${fd.regularFile}${regDetail}`;
  }

  private buildCurrentAuthorizedProfile(): AuthorizedOutboundProfile {
    const port: string = this.profilePortInput.trim();
    const profile: AuthorizedOutboundProfile = {
      profileId: 'local_authorized_profile',
      label: 'Local Authorized Profile',
      protocol: this.profileProtocol,
      server: this.profileServerInput.trim(),
      serverPort: /^[0-9]{1,5}$/.test(port) ? Number(port) : 0,
      credential: this.profileCredentialInput,
      tlsEnabled: this.profileTlsEnabled,
      serverName: this.profileSniInput.trim(),
      cipherMethod: 'aes-128-gcm',
      alterId: 0
    };
    if (this.profileProtocol === 'vless' && this.realityEnabled) {
      const reality: RealityProfile = {
        publicKey: this.realityPublicKey.trim(),
        shortId: this.realityShortId.trim(),
        fingerprint: this.realityFingerprint.trim().toLowerCase(),
        flow: this.realityVision ? 'xtls-rprx-vision' : ''
      };
      profile.reality = reality;
    }
    return profile;
  }

  private verificationStageLabel(stage: ConnectionVerificationStage): string {
    switch (stage) {
      case 'DISCONNECTED':
        return '未连接';
      case 'ESTABLISHING':
        return '正在建立连接';
      case 'CORE_READY':
        return '核心已就绪 (待验证)';
      case 'VERIFYING':
        return '正在验证';
      case 'VERIFIED_USABLE':
        return '真实连接可用';
      case 'IDLE_NO_TRAFFIC':
        return '空闲暂时没有流量';
      case 'CONFIRMED_STALLED':
        return '已确认断流';
      default:
        return stage;
    }
  }

  aboutToDisappear(): void {
    this.stopRefreshTimer();
    if (this.connectionController !== null) {
      this.connectionController.dispose();
    }
    if (this.probeService !== null) {
      this.probeService.dispose();
    }
  }

  onPageShow(): void {
    this.uiVisible = true;
    if (this.probeService !== null) {
      this.powerSnapshot = this.probeService.samplePowerAndDevice();
    }
    if (this.connectionController !== null) {
      this.connectionController.onVisibilityChanged(true, this.powerSnapshot);
    }
    this.consumePendingNotificationAction();
    this.syncFromBridge();
    if (this.probeService !== null) {
      void this.probeService.refreshSnapshotWithSystemCheck().then((snap: VpnProbeSnapshot) => {
        this.vpnSnapshot = snap;
        this.syncStage2FromController();
      });
    }
    this.startRefreshTimer();
  }

  onPageHide(): void {
    if (this.realityUri.length > 0) {
      this.suppressUriOnChange = true;
      this.realityUri = '';
    }
    this.uiVisible = false;
    this.stopRefreshTimer();
    if (this.probeService !== null) {
      this.powerSnapshot = this.probeService.samplePowerAndDevice();
    }
    if (this.connectionController !== null) {
      this.connectionController.onVisibilityChanged(false, this.powerSnapshot);
    }
  }

  private consumePendingNotificationAction(): void {
    if (this.connectionController === null) {
      return;
    }
    const action: string | undefined = AppStorage.get<string>('linkflowPendingNotificationAction');
    if (action !== undefined && action.length > 0) {
      AppStorage.setOrCreate<string>('linkflowPendingNotificationAction', '');
      void this.connectionController.handleNotificationAction(action).then(() => {
        this.syncFromBridge();
      });
    }
  }

  private startRefreshTimer(): void {
    if (this.refreshTimerId !== -1) {
      return;
    }
    // Event-driven CommonEvent push handles state changes immediately; this 3s foreground-only timer
    // only refreshes live UI traffic/telemetry while screen is on and page is visible.
    this.refreshTimerId = setInterval(() => {
      const screenOn: boolean = this.powerSnapshot === null || this.powerSnapshot.isScreenActive;
      if (this.uiVisible && screenOn) {
        this.syncFromBridge();
        if (this.probeService !== null && this.vpnSnapshot.phase === Stage1ProbePhase.STOPPING) {
          void this.probeService.refreshSnapshotWithSystemCheck().then((snap: VpnProbeSnapshot) => {
            this.vpnSnapshot = snap;
            this.syncStage2FromController();
          });
        }
      }
    }, 3000);
  }

  private stopRefreshTimer(): void {
    if (this.refreshTimerId !== -1) {
      clearInterval(this.refreshTimerId);
      this.refreshTimerId = -1;
    }
  }

  private syncStage2FromController(): void {
    if (this.connectionController === null) {
      return;
    }
    this.stage2State = this.connectionController.syncStateFromRuntime();
    this.stage2Telemetry = this.connectionController.getTelemetrySnapshot();
    this.stage2Evidence = this.connectionController.getLayeredEvidence();
    this.stage2Rates = this.connectionController.getLatestTrafficRate();
    this.stage2ConfigSummary = this.connectionController.getLastConfigSummary();
    this.stage2NotifyStatus = this.connectionController.getNotificationStatus().statusNote;
  }

  private syncFromBridge(): void {
    if (this.probeService === null) {
      return;
    }
    this.vpnSnapshot = this.probeService.readSnapshot();
    this.networkEvents = this.probeService.getNetworkEvents();
    this.appChecks = this.probeService.getAppVisibilityChecks();
    const allEvents: Array<ProbeEvent> = this.probeService.readEvents();
    const start: number = allEvents.length > 25 ? allEvents.length - 25 : 0;
    const recent: Array<ProbeEvent> = [];
    for (let i = allEvents.length - 1; i >= start; i--) {
      recent.push(allEvents[i]);
    }
    this.probeEvents = recent;
    this.syncStage2FromController();
  }

  private phaseBadgeColor(phase: Stage1ProbePhase): string {
    switch (phase) {
      case Stage1ProbePhase.TUN_PROBE_ACTIVE:
        return '#2F80FF';
      case Stage1ProbePhase.REQUESTING_AUTH:
      case Stage1ProbePhase.STOPPING:
        return '#F59E0B';
      case Stage1ProbePhase.AUTH_DENIED:
      case Stage1ProbePhase.ERROR:
        return '#EF4444';
      default:
        return '#64748B';
    }
  }

  private phaseLabel(phase: Stage1ProbePhase): string {
    switch (phase) {
      case Stage1ProbePhase.IDLE:
        return '空闲（未建隧）';
      case Stage1ProbePhase.REQUESTING_AUTH:
        return '等待系统 VPN 授权 / 启动中';
      case Stage1ProbePhase.AUTH_DENIED:
        return '需用户操作（授权被拒或受限）';
      case Stage1ProbePhase.TUN_PROBE_ACTIVE:
        return 'TUN 探针已建立（阶段一未接代理内核）';
      case Stage1ProbePhase.STOPPING:
        return '正在停止 TUN 探针';
      case Stage1ProbePhase.ERROR:
        return '探测失败（见错误码）';
      default:
        return '未知状态';
    }
  }

  private addManualBundle(): void {
    const trimmed: string = this.bundleInput.trim();
    if (!VpnConfigRules.isValidBundleName(trimmed)) {
      this.inputError = '请输入合法的鸿蒙 bundleName（如 com.example.app），不可含空格或通配符';
      return;
    }
    if (this.manualBundles.indexOf(trimmed) >= 0) {
      this.inputError = '该 bundleName 已存在';
      return;
    }
    const next: Array<string> = [];
    for (let i = 0; i < this.manualBundles.length; i++) {
      next.push(this.manualBundles[i]);
    }
    next.push(trimmed);
    this.manualBundles = next;
    this.bundleInput = '';
    this.inputError = '';
  }

  private removeManualBundle(target: string): void {
    const next: Array<string> = [];
    for (let i = 0; i < this.manualBundles.length; i++) {
      if (this.manualBundles[i] !== target) {
        next.push(this.manualBundles[i]);
      }
    }
    this.manualBundles = next;
  }

  private formatTime(ms: number): string {
    if (ms <= 0) {
      return '--:--:--';
    }
    const d: Date = new Date(ms);
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mm: string = d.getMinutes().toString().padStart(2, '0');
    const ss: string = d.getSeconds().toString().padStart(2, '0');
    return `${hh}:${mm}:${ss}`;
  }

  private visibilityBadgeColor(outcome: AppVisibilityOutcome): string {
    switch (outcome) {
      case AppVisibilityOutcome.AVAILABLE:
      case AppVisibilityOutcome.OPENABLE:
        return '#22C55E';
      case AppVisibilityOutcome.NOT_OPENABLE:
        return '#94A3B8';
      case AppVisibilityOutcome.INVALID_LINK_FORMAT:
      case AppVisibilityOutcome.INVALID_PARAMETER:
        return '#FB923C';
      case AppVisibilityOutcome.SCHEME_NOT_DECLARED:
      case AppVisibilityOutcome.PERMISSION_RESTRICTED:
        return '#F59E0B';
      default:
        return '#EF4444';
    }
  }

  private connectionStateColor(state: ConnectionState): string {
    switch (state) {
      case ConnectionState.CONNECTED:
        return '#22C55E';
      case ConnectionState.CONNECTING:
      case ConnectionState.DISCONNECTING:
      case ConnectionState.RETRYING:
        return '#F59E0B';
      case ConnectionState.ACTION_REQUIRED:
        return '#FB923C';
      case ConnectionState.FAILED:
        return '#EF4444';
      default:
        return '#64748B';
    }
  }

  @Builder
  private buildSectionHeader(title: string, subtitle: string) {
    Column({ space: 2 }) {
      Text(title)
        .fontSize(15)
        .fontWeight(600)
        .fontColor('#F8FAFC')
      Text(subtitle)
        .fontSize(11)
        .fontColor('#94A3B8')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  build() {
    Column() {
      if (!this.debugAccessAllowed) {
        Column({ space: 8 }) {
          Text('仅 Debug 构建可用')
            .fontSize(15)
            .fontColor('#F8FAFC')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
      // Top header
      Row() {
        Button('返回')
          .height(32)
          .fontSize(12)
          .fontColor('#E2E8F0')
          .backgroundColor('#1A2433')
          .border({ width: 1, color: '#233044' })
          .borderRadius(8)
          .margin({ right: 10 })
          .onClick(() => {
            this.getUIContext().getRouter().back();
          })

        Column({ space: 2 }) {
          Text('LinkFlow 工程探针（仅调试构建）')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F8FAFC')
          Text('隔离调试入口 · 保留仅系统浏览器保护 · Dry-Run / FD / 探针回归')
            .fontSize(10)
            .fontColor('#94A3B8')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.uiVisible ? '前台轮询中' : '离屏已暂停')
          .fontSize(10)
          .fontColor('#4DA3FF')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .backgroundColor('#132A4A')
          .borderRadius(10)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor('#0B1018')

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 10 }) {
            Text('真机测试 · VLESS REALITY')
              .fontSize(16)
              .fontWeight(600)
              .fontColor('#F8FAFC')
              .width('100%')
            Text('仅系统浏览器 · 不自动保存草稿 · 不跟随跳转')
              .fontSize(12)
              .fontColor('#9FB3CD')
              .width('100%')
            Row({ space: 8 }) {
              TextInput({ placeholder: 'HTTPS 地址、节点或正文', text: this.realityUri })
                .type(InputType.Password)
                .enabled(!this.loadingSubscription)
                .showPasswordIcon(false)
                .enableAutoFill(false)
                .copyOption(CopyOptions.None)
                .fontSize(14)
                .backgroundColor('#0B1018')
                .placeholderColor('#90A3BB')
                .fontColor('#F0F4FA')
                .height(44)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.handleRealityUriInputChange(v, '订阅网址请点下方单次读取。节点和正文请点离线校验。');
                })
              Button('离线校验')
                .enabled(!this.loadingSubscription)
                .fontSize(13)
                .height(44)
                .backgroundColor('#206DE6')
                .onClick(() => {
                  this.importReality();
                })
            }
            .width('100%')
            Button(this.loadingSubscription ? '读取中…' : '从所填 HTTPS 地址读取一次并校验')
              .fontSize(14)
              .height(42)
              .backgroundColor('#205582')
              .width('100%')
              .enabled(!this.loadingSubscription && !this.vpnSnapshot.extensionAlive)
              .onClick(() => {
                void this.requestOnceFromPhone();
              })
            if (this.matchingProfiles.length > 1) {
              Button('REALITY 节点 ' + String(this.choice + 1) + ' / ' + String(this.matchingProfiles.length) + ' · 切换下一个')
                .enabled(!this.vpnSnapshot.extensionAlive)
                .height(34)
                .fontSize(13)
                .backgroundColor('#264565')
                .onClick(() => {
                  this.chooseLocal((this.choice + 1) % this.matchingProfiles.length);
                })
            }
            Text(this.localFeedback || '默认不联网。仅点上方单次读取时访问所填网址。')
              .fontSize(14)
              .fontColor(this.localPassed ? '#6FEAC6' : '#FFCC80')
              .width('100%')
            Row() {
              Text('仅浏览器路由  0.0.0.0/0')
                .fontSize(13)
                .fontColor('#E0EBFA')
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.isDefaultRouteProbe })
                .selectedColor('#2F80FF')
                .enabled(this.isLocalProfileReadyForRouteToggle())
                .onChange((isOn: boolean) => {
                  this.isDefaultRouteProbe = isOn;
                })
            }
            .width('100%')
            Row({ space: 8 }) {
              Button('仅浏览器启动')
                .fontSize(14)
                .height(42)
                .layoutWeight(1)
                .enabled(this.isLocalProfileReadyForRouteToggle() && this.isDefaultRouteProbe)
                .backgroundColor('#206DE6')
                .onClick(() => {
                  this.startBrowserCheck();
                })
              Button('停止并关闭路由')
                .fontSize(14)
                .height(42)
                .layoutWeight(1)
                .backgroundColor('#293A53')
                .onClick(() => {
                  this.isDefaultRouteProbe = false;
                  if (this.connectionController !== null) {
                    void this.connectionController.stopSession().then(() => {
                      this.syncFromBridge();
                    });
                  }
                })
            }
            .width('100%')
            Text(this.vpnSnapshot.dataPlaneAttached && this.vpnSnapshot.extensionAlive
              ? '核心已启动 · 请用浏览器检查能否联网'
              : (this.stage2State.errorCode ? '状态码  ' + this.stage2State.errorCode : '核心尚未启动'))
              .fontSize(12)
              .fontColor('#A9C0DD')
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)

          // 1. VPN Extension & Auth Probe Card
          Column({ space: 10 }) {
            this.buildSectionHeader(
              '1. VPN Extension 与系统授权探针',
              '实测 VpnExtensionAbility、onAuthorizationResult、protectProcessNet() 与 create()'
            )

            Row({ space: 8 }) {
              Circle({ width: 10, height: 10 })
                .fill(this.phaseBadgeColor(this.vpnSnapshot.phase))
              Text(this.phaseLabel(this.vpnSnapshot.phase))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#F8FAFC')
                .layoutWeight(1)
            }
            .width('100%')
            .padding(10)
            .backgroundColor('#1A2433')
            .borderRadius(10)

            Column({ space: 4 }) {
              Text(
                `TUN fd: ${this.vpnSnapshot.tunFd >= 0 ? this.vpnSnapshot.tunFd.toString() : '未建立 (-1)'}` +
                (this.vpnSnapshot.previousTunFd >= 0 ? ` | 上次回收 fd: ${this.vpnSnapshot.previousTunFd}` : '')
              )
                .fontSize(12)
                .fontColor('#E2E8F0')
              Text(`protectProcessNet(): ${this.vpnSnapshot.protectProcessNetStatus}`)
                .fontSize(12)
                .fontColor('#94A3B8')
              Text(
                `用户授权结果: ${this.vpnSnapshot.authorizationGranted === null ? '尚未触发' : (this.vpnSnapshot.authorizationGranted ? '已同意 (true)' : '已拒绝 (false)')}`
              )
                .fontSize(12)
                .fontColor('#94A3B8')
              Text(`状态机镜像: ${this.vpnSnapshot.connectionStateMirror} | 代理数据面: ${this.vpnSnapshot.dataPlaneAttached ? '已接入' : '未接入'} | gen=${this.vpnSnapshot.generation}`)
                .fontSize(11)
                .fontColor('#64748B')
              if (this.vpnSnapshot.lastErrorCode !== 0) {
                Text(`错误码 ${this.vpnSnapshot.lastErrorCode}: ${this.vpnSnapshot.lastErrorMessage}`)
                  .fontSize(12)
                  .fontColor('#EF4444')
              }
              Text(this.vpnSnapshot.note)
                .fontSize(11)
                .fontColor('#94A3B8')
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            // Split Tunnel Mode Selector
            Row({ space: 8 }) {
              Button('全量')
                .fontSize(12)
                .height(32)
                .backgroundColor(this.splitMode === SplitTunnelMode.ALL_APPS ? '#1E6FFF' : '#1A2433')
                .fontColor('#F8FAFC')
                .layoutWeight(1)
                .onClick(() => {
                  this.splitMode = SplitTunnelMode.ALL_APPS;
                })
              Button('白名单')
                .fontSize(12)
                .height(32)
                .backgroundColor(this.splitMode === SplitTunnelMode.ALLOW_LIST ? '#1E6FFF' : '#1A2433')
                .fontColor('#F8FAFC')
                .layoutWeight(1)
                .onClick(() => {
                  this.splitMode = SplitTunnelMode.ALLOW_LIST;
                })
              Button('黑名单')
                .fontSize(12)
                .height(32)
                .backgroundColor(this.splitMode === SplitTunnelMode.BYPASS_LIST ? '#1E6FFF' : '#1A2433')
                .fontColor('#F8FAFC')
                .layoutWeight(1)
                .onClick(() => {
                  this.splitMode = SplitTunnelMode.BYPASS_LIST;
                })
            }
            .width('100%')

            Row() {
              Text('路由接管默认路由 (0.0.0.0/0)')
                .fontSize(12)
                .fontColor('#E2E8F0')
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.isDefaultRouteProbe })
                .selectedColor('#2F80FF')
                .onChange((isOn: boolean) => {
                  this.isDefaultRouteProbe = isOn;
                })
            }
            .width('100%')

            if (this.splitMode !== SplitTunnelMode.ALL_APPS) {
              Row({ space: 8 }) {
                TextInput({
                  placeholder: '手动输入已核实的 bundleName',
                  text: this.bundleInput
                })
                  .fontSize(12)
                  .fontColor('#F8FAFC')
                  .placeholderColor('#64748B')
                  .backgroundColor('#1A2433')
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onChange((val: string) => {
                    this.bundleInput = val;
                  })
                Button('添加')
                  .fontSize(12)
                  .height(36)
                  .backgroundColor('#2F80FF')
                  .fontColor('#F8FAFC')
                  .onClick(() => {
                    this.addManualBundle();
                  })
              }
              .width('100%')

              if (this.inputError.length > 0) {
                Text(this.inputError)
                  .fontSize(11)
                  .fontColor('#EF4444')
                  .width('100%')
              }

              ForEach(this.manualBundles, (bundle: string) => {
                Row() {
                  Text(bundle)
                    .fontSize(12)
                    .fontColor('#E2E8F0')
                    .layoutWeight(1)
                  Text('移除')
                    .fontSize(11)
                    .fontColor('#EF4444')
                    .onClick(() => {
                      this.removeManualBundle(bundle);
                    })
                }
                .width('100%')
                .padding(8)
                .backgroundColor('#1A2433')
                .borderRadius(8)
              }, (bundle: string) => bundle)
            }

            Row({ space: 10 }) {
              Button('启动 VPN 探针')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .height(40)
                .backgroundColor('#1E6FFF')
                .fontColor('#F8FAFC')
                .layoutWeight(1)
                .onClick(() => {
                  if (this.probeService !== null) {
                    void this.probeService.startVpnProbe(
                      this.splitMode,
                      this.manualBundles,
                      this.isDefaultRouteProbe
                    ).then(() => {
                      this.syncFromBridge();
                    });
                  }
                })
              Button('停止 VPN 探针')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .height(40)
                .backgroundColor('#1A2433')
                .fontColor('#E2E8F0')
                .border({ width: 1, color: '#233044' })
                .layoutWeight(1)
                .onClick(() => {
                  if (this.probeService !== null) {
                    void this.probeService.stopVpnProbe().then(() => {
                      this.syncFromBridge();
                    });
                  }
                })
            }
            .width('100%')
          }
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)
          .border({ width: 1, color: '#233044' })

          // 2. App List Visibility & Preset Catalog Boundary Card
          Column({ space: 8 }) {
            this.buildSectionHeader(
              '2. 应用列表可见性与预设目录核验',
              '验证 getBundleInfoForSelf、canOpenLink 与全量包名接口限制'
            )
            Button('运行应用可见性探针')
              .fontSize(12)
              .height(36)
              .width('100%')
              .backgroundColor('#1A2433')
              .fontColor('#4DA3FF')
              .border({ width: 1, color: '#233044' })
              .onClick(() => {
                if (this.probeService !== null) {
                  void this.probeService.runAppVisibilityProbe().then((items: Array<AppVisibilityItem>) => {
                    this.appChecks = items;
                    this.syncFromBridge();
                  });
                }
              })

            ForEach(this.appChecks, (item: AppVisibilityItem) => {
              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Text(item.name)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.visibilityBadgeColor(item.outcome))
                    .layoutWeight(1)
                  Text(item.outcome)
                    .fontSize(10)
                    .fontColor(this.visibilityBadgeColor(item.outcome))
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .backgroundColor('#0B1018')
                    .borderRadius(6)
                }
                .width('100%')

                Text(item.statusText)
                  .fontSize(11)
                  .fontColor('#94A3B8')
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(8)
              .backgroundColor('#1A2433')
              .borderRadius(8)
            }, (item: AppVisibilityItem) => `${item.method}_${item.queryTarget}`)

            Text(`预设分流目录示例（版本 ${this.presetCatalog.catalogVersion}，共 ${this.presetCatalog.entries.length} 项）`)
              .fontSize(11)
              .fontColor('#94A3B8')
              .width('100%')

            ForEach(this.presetCatalog.entries, (entry: PresetAppEntry) => {
              Row() {
                Text(entry.displayName)
                  .fontSize(11)
                  .fontColor('#E2E8F0')
                  .layoutWeight(1)
                Text(entry.verificationStatus)
                  .fontSize(10)
                  .fontColor(entry.verificationStatus === 'unverified' ? '#F59E0B' : '#22C55E')
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .backgroundColor('#0B1018')
              .borderRadius(6)
            }, (entry: PresetAppEntry) => entry.id)
          }
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)
          .border({ width: 1, color: '#233044' })

          // 3. Power & Device Snapshot Card
          Column({ space: 8 }) {
            this.buildSectionHeader(
              '3. 设备信息、电量与系统省电状态',
              '基于 @kit.BasicServicesKit 实时读取真实硬件状态'
            )
            if (this.powerSnapshot !== null) {
              Column({ space: 4 }) {
                Text(`系统: ${this.powerSnapshot.osFullName} (API ${this.powerSnapshot.sdkApiVersion})`)
                  .fontSize(12)
                  .fontColor('#E2E8F0')
                Text(`电量: ${this.powerSnapshot.batterySOC}% | 温度: ${this.powerSnapshot.batteryTemperatureC}°C`)
                  .fontSize(12)
                  .fontColor('#94A3B8')
                Text(`电源模式: ${this.powerSnapshot.powerModeLabel} | 热等级: ${SystemDiagnosticsParser.labelThermalLevel(this.powerSnapshot.thermalLevel ?? -1)} | 屏幕活跃: ${this.powerSnapshot.isScreenActive}`)
                  .fontSize(12)
                  .fontColor('#94A3B8')
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(8)
              .backgroundColor('#1A2433')
              .borderRadius(8)
            }
            Button('刷新设备与电源采样')
              .fontSize(12)
              .height(36)
              .width('100%')
              .backgroundColor('#1A2433')
              .fontColor('#4DA3FF')
              .border({ width: 1, color: '#233044' })
              .onClick(() => {
                if (this.probeService !== null) {
                  this.powerSnapshot = this.probeService.samplePowerAndDevice();
                  if (this.connectionController !== null) {
                    this.connectionController.onPowerSampled(this.powerSnapshot, this.uiVisible);
                  }
                  this.syncFromBridge();
                }
              })
          }
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)
          .border({ width: 1, color: '#233044' })

          // 4. Network Switch Monitor Card
          Column({ space: 8 }) {
            this.buildSectionHeader(
              '4. Wi-Fi ↔ 蜂窝网络切换事件',
              '由 NetConnection 实时捕获，请切换 Wi-Fi / 5G 观察变化'
            )
            if (this.networkEvents.length === 0) {
              Text('暂无网络事件记录')
                .fontSize(11)
                .fontColor('#64748B')
                .width('100%')
            } else {
              ForEach(this.networkEvents, (ev: NetworkEventRecord) => {
                Text(`[${this.formatTime(ev.timestampMs)}] ${ev.eventType} net=${ev.netId} ${ev.detail}`)
                  .fontSize(11)
                  .fontColor('#E2E8F0')
                  .width('100%')
              }, (ev: NetworkEventRecord) => `${ev.timestampMs}_${ev.eventType}_${ev.netId}`)
            }
          }
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)
          .border({ width: 1, color: '#233044' })

          // 5. Sanitized Diagnostic Timeline & Export Card
          Column({ space: 8 }) {
            this.buildSectionHeader(
              '5. 脱敏诊断日志与报告导出',
              '所有导出内容自动屏蔽凭据、令牌与私钥'
            )
            Button('导出脱敏验证报告 (JSON)')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .height(40)
              .width('100%')
              .backgroundColor('#1E6FFF')
              .fontColor('#F8FAFC')
              .onClick(() => {
                if (this.probeService !== null) {
                  const path: string | null = this.probeService.exportSanitizedReport();
                  this.exportedReportPath = path !== null ? path : '导出失败';
                  this.syncFromBridge();
                }
              })

            if (this.exportedReportPath.length > 0) {
              Text(`已导出路径: ${this.exportedReportPath}`)
                .fontSize(11)
                .fontColor('#22C55E')
                .width('100%')
            }

            ForEach(this.probeEvents, (ev: ProbeEvent) => {
              Row({ space: 6 }) {
                Text(this.formatTime(ev.timestampMs))
                  .fontSize(10)
                  .fontColor('#64748B')
                Text(`[${ev.source}/${ev.category}] ${ev.message}`)
                  .fontSize(11)
                  .fontColor(ev.level === 'error' ? '#EF4444' : (ev.level === 'warn' ? '#F59E0B' : '#E2E8F0'))
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(6)
              .backgroundColor('#0B1018')
              .borderRadius(6)
            }, (ev: ProbeEvent) => ev.id)
          }
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)
          .border({ width: 1, color: '#233044' })

          // 6. Stage 2 Core Integration, 7-State Machine & Telemetry Card
          Column({ space: 10 }) {
            this.buildSectionHeader(
              '6. 阶段二：sing-box 核心集成与七态状态机',
              'Route A (GPL-3.0-or-later) · Native NAPI / OH_NetConn / TUN fd 绑定'
            )

            Row({ space: 8 }) {
              Circle({ width: 10, height: 10 })
                .fill(this.connectionStateColor(this.stage2State.state))
              Text(`七态状态: ${this.stage2State.state} (gen=${this.stage2State.generation})`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#F8FAFC')
                .layoutWeight(1)
            }
            .width('100%')
            .padding(10)
            .backgroundColor('#1A2433')
            .borderRadius(10)

            Column({ space: 3 }) {
              Text(`TUN fd: ${this.stage2State.tunFd} | coreRunning: ${this.stage2State.coreRunning} | verified: ${this.stage2State.dataPlaneVerified}`)
                .fontSize(11)
                .fontColor('#E2E8F0')
              if (this.stage2Evidence !== null) {
                Text(
                  `连接核验阶段 [${this.verificationStageLabel(this.stage2Evidence.healthAssessment.verificationStage)}]: ` +
                  `${this.stage2Evidence.healthAssessment.summary}`
                )
                  .fontSize(11)
                  .fontColor(this.stage2Evidence.healthAssessment.isFakeConnectionSuspected ? '#F59E0B' : '#4DA3FF')
                Text(
                  `五层证据 · 宿主=${this.stage2Evidence.hostApp.lifecycleState} | VPN存活=${this.stage2Evidence.vpnService.extensionAlive} | ` +
                  `核心=${this.stage2Evidence.singBoxCore.running} | TUN=${this.stage2Evidence.tunForwarding.observationState} | 端到端=${this.stage2Evidence.endToEnd.status}`
                )
                  .fontSize(11)
                  .fontColor('#94A3B8')
              }
              if (
                this.stage2Telemetry !== null &&
                this.stage2Telemetry.latestCoreMetrics !== null &&
                this.stage2Rates !== null
              ) {
                Text(
                  `实时速度 ↑${NotificationCardFormatter.formatRate(this.stage2Rates.txRateBps)} ` +
                  `↓${NotificationCardFormatter.formatRate(this.stage2Rates.rxRateBps)} | ` +
                  `累计 ↑${NotificationCardFormatter.formatBytes(this.stage2Rates.txBytes)} ` +
                  `↓${NotificationCardFormatter.formatBytes(this.stage2Rates.rxBytes)}`
                )
                  .fontSize(11)
                  .fontColor('#22C55E')
              } else {
                Text('实时速度 暂无数据 | 累计流量 暂无数据（等待核心回传真实 TUN 计数）')
                  .fontSize(11)
                  .fontColor('#94A3B8')
              }
              Text(`说明: ${this.stage2State.reason}`)
                .fontSize(11)
                .fontColor('#94A3B8')
              if (this.stage2State.errorCode.length > 0) {
                Text(`错误: ${this.stage2State.errorCode} · ${this.stage2State.errorMessage}`)
                  .fontSize(11)
                  .fontColor('#EF4444')
              }
              if (this.nativeProbe !== null) {
                Text(
                  `Native SO: ${this.nativeProbe.coreProbe.loaded ? '已加载' : '未加载'} (${this.nativeProbe.coreProbe.errorCode || this.nativeProbe.coreProbe.version}) | ` +
                  `物理出站: ${this.nativeProbe.physicalNet.ok ? `${this.nativeProbe.physicalNet.bearer}(net=${this.nativeProbe.physicalNet.netId})` : '不可用'}`
                )
                  .fontSize(11)
                  .fontColor('#4DA3FF')
              }
              Text(`配置检查: ${this.stage2ConfigSummary}`)
                .fontSize(11)
                .fontColor('#94A3B8')
              Text(`通知卡片: ${this.stage2NotifyStatus}`)
                .fontSize(11)
                .fontColor('#94A3B8')
              if (this.stage2Telemetry !== null) {
                Text(
                  `遥测 · 会话=${this.stage2Telemetry.sessionStartCount} 非计划断线=${this.stage2Telemetry.unplannedDisconnectCount} ` +
                  `假连接=${this.stage2Telemetry.fakeConnectionDetectedCount} 切网=${this.stage2Telemetry.networkSwitchCount} ` +
                  `回收=${this.stage2Telemetry.serviceReclaimCount} APP_KILLED=${this.stage2Telemetry.appKilledRecords.length}`
                )
                  .fontSize(11)
                  .fontColor('#64748B')
                Text(
                  `开销归因 · 心跳=${this.stage2Telemetry.overheadAttribution.appLayerHeartbeatCount} ` +
                  `自动测速=${this.stage2Telemetry.overheadAttribution.coreAutoProbeCount} ` +
                  `主动探测=${this.stage2Telemetry.overheadAttribution.appActiveProbeCount} ` +
                  `IO(写/跳过/增量读)=${this.stage2Telemetry.overheadAttribution.ioStats?.snapshotWritesExecuted ?? 0}/` +
                  `${this.stage2Telemetry.overheadAttribution.ioStats?.snapshotWritesSkipped ?? 0}/` +
                  `${this.stage2Telemetry.overheadAttribution.ioStats?.incrementalReads ?? 0}`
                )
                  .fontSize(11)
                  .fontColor('#64748B')
                if (this.stage2Telemetry.lastExitSummary.length > 0) {
                  Text(`上次退出: ${this.stage2Telemetry.lastExitSummary}`)
                    .fontSize(11)
                    .fontColor('#94A3B8')
                }
                if (this.stage2Telemetry.latestCoreMetrics !== null) {
                  Text(
                    `核心资源 · 接口=${this.stage2Telemetry.latestCoreMetrics.tunInterface ?? 'linkflow-fd'} ` +
                    `TUN通道=${this.stage2Telemetry.latestCoreMetrics.tunChannelAlive === false ? '异常退出' : '存活'} ` +
                    `丢包(rx/tx)=${this.stage2Telemetry.latestCoreMetrics.tunRxDrops ?? 0}/${this.stage2Telemetry.latestCoreMetrics.tunTxDrops ?? 0} ` +
                    `连接=${this.stage2Telemetry.latestCoreMetrics.activeConnections ?? 0} FD=${this.stage2Telemetry.latestCoreMetrics.openFdCount ?? -1}`
                  )
                    .fontSize(11)
                    .fontColor('#64748B')
                  Text(this.formatFdBreakdownLine(this.stage2Telemetry.latestCoreMetrics.fdBreakdown))
                    .fontSize(10)
                    .fontColor('#64748B')
                  Text(
                    `网络重置 · 原始=${this.stage2Telemetry.latestCoreMetrics.rawNetworkEvents ?? 0} ` +
                    `切网=${this.stage2Telemetry.latestCoreMetrics.networkSwitches ?? 0} ` +
                    `路由重置=${this.stage2Telemetry.latestCoreMetrics.routerResetCount ?? 0} ` +
                    `接口切换=${this.stage2Telemetry.latestCoreMetrics.interfaceResetCount ?? 0} ` +
                    `护网(ok/fail)=${this.stage2Telemetry.latestCoreMetrics.protectSuccess}/${this.stage2Telemetry.latestCoreMetrics.protectFailure} ` +
                    `离线拦拨=${this.stage2Telemetry.latestCoreMetrics.offlineDialAborts ?? 0}`
                  )
                    .fontSize(11)
                    .fontColor('#64748B')
                  Text(
                    `Go 功耗/GC · 策略=${this.stage2Telemetry.latestCoreMetrics.powerScenario ?? 'N/A'} ` +
                    `生效=${this.stage2Telemetry.latestCoreMetrics.effectivePowerMode ?? 'normal'} ` +
                    `上限=${this.stage2Telemetry.latestCoreMetrics.baseMemLimitMb ?? 40}→${this.stage2Telemetry.latestCoreMetrics.memLimitMb}MiB ` +
                    `GOGC=${this.stage2Telemetry.latestCoreMetrics.effectiveGoGc ?? 50} ` +
                    `RSS=${NotificationCardFormatter.formatBytes(this.stage2Telemetry.latestCoreMetrics.processRssBytes ?? 0)} ` +
                    `GC=${this.stage2Telemetry.latestCoreMetrics.numGc}(freeOS=${this.stage2Telemetry.latestCoreMetrics.forcedFreeOsCount ?? 0})`
                  )
                    .fontSize(11)
                    .fontColor('#64748B')
                }
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Row() {
              Text('降档触发 FreeOSMemory (用于真机功耗 A/B 实测对比)')
                .fontSize(12)
                .fontColor('#CBD5E1')
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.allowFreeOsMemoryOnDrop })
                .selectedColor('#2F80FF')
                .onChange((isOn: boolean) => {
                  this.allowFreeOsMemoryOnDrop = isOn;
                  if (this.connectionController !== null) {
                    this.connectionController.setAllowFreeOsMemoryOnDrop(isOn);
                    this.syncStage2FromController();
                  }
                })
            }
            .width('100%')

            Row() {
              Text('Dry-Run 链路验证模式 (关闭后启用本地授权节点配置)')
                .fontSize(12)
                .fontColor('#E2E8F0')
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.stage2DryRunMode })
                .selectedColor('#2F80FF')
                .onChange((isOn: boolean) => {
                  this.stage2DryRunMode = isOn;
                  if (this.realityUri.length > 0) {
                    this.suppressUriOnChange = true;
                    this.realityUri = '';
                  }
                })
            }
            .width('100%')

            if (!this.stage2DryRunMode) {
              Column({ space: 6 }) {
                Text(`本地授权节点配置 · ${this.profileDraftNotice}`)
                  .fontSize(11)
                  .fontColor('#94A3B8')
                  .width('100%')

                Row({ space: 6 }) {
                  TextInput({ placeholder: '手动粘贴单条 vless:// REALITY 链接', text: this.realityUri })
                    .type(InputType.Password)
                    .showPasswordIcon(false)
                    .enableAutoFill(false)
                    .copyOption(CopyOptions.None)
                    .fontSize(12)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#94A3B8')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onChange((v: string) => {
                      this.handleRealityUriInputChange(v, '已收到输入，请点导入并校验');
                    })
                  Button('导入并校验')
                    .fontSize(12)
                    .height(34)
                    .onClick(() => {
                      this.importReality();
                    })
                }
                .width('100%')

                Row({ space: 6 }) {
                  ForEach(['trojan', 'vless', 'shadowsocks', 'vmess'], (proto: string) => {
                    Button(proto)
                      .fontSize(10)
                      .height(28)
                      .layoutWeight(1)
                      .backgroundColor(this.profileProtocol === proto ? '#1E6FFF' : '#1A2433')
                      .fontColor('#F8FAFC')
                      .onClick(() => {
                        this.profileProtocol = proto as AuthorizedProxyProtocol;
                        this.markProfileDirty();
                      })
                  }, (proto: string) => proto)
                }
                .width('100%')

                Row({ space: 6 }) {
                  TextInput({ placeholder: '已授权服务器域名/IP', text: this.profileServerInput })
                    .type(InputType.Password)
                    .showPasswordIcon(false)
                    .enableAutoFill(false)
                    .copyOption(CopyOptions.None)
                    .fontSize(11)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#64748B')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(3)
                    .onChange((v: string) => {
                      if (v !== this.profileServerInput) {
                        this.profileServerInput = v;
                        this.markProfileDirty();
                      }
                    })
                  TextInput({ placeholder: '端口', text: this.profilePortInput })
                    .type(InputType.Number)
                    .fontSize(11)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#64748B')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onChange((v: string) => {
                      if (v !== this.profilePortInput) {
                        this.profilePortInput = v;
                        this.markProfileDirty();
                      }
                    })
                }
                .width('100%')

                TextInput({ placeholder: '已授权凭据 (Password / UUID)', text: this.profileCredentialInput })
                  .type(InputType.Password)
                  .showPasswordIcon(false)
                  .enableAutoFill(false)
                  .copyOption(CopyOptions.None)
                  .fontSize(11)
                  .fontColor('#F8FAFC')
                  .placeholderColor('#64748B')
                  .backgroundColor('#1A2433')
                  .borderRadius(8)
                  .width('100%')
                  .onChange((v: string) => {
                    if (v !== this.profileCredentialInput) {
                      this.profileCredentialInput = v;
                      this.markProfileDirty();
                    }
                  })

                Row({ space: 6 }) {
                  TextInput({
                    placeholder: this.profileProtocol === 'vless' && this.realityEnabled ? 'SNI 域名（必填）' : 'TLS SNI (留空同服务器)',
                    text: this.profileSniInput
                  })
                    .type(InputType.Password)
                    .showPasswordIcon(false)
                    .enableAutoFill(false)
                    .copyOption(CopyOptions.None)
                    .fontSize(11)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#64748B')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onChange((v: string) => {
                      if (v !== this.profileSniInput) {
                        this.profileSniInput = v;
                        this.markProfileDirty();
                      }
                    })
                  Text('TLS')
                    .fontSize(11)
                    .fontColor('#CBD5E1')
                  Toggle({ type: ToggleType.Switch, isOn: this.profileTlsEnabled })
                    .enabled(this.profileProtocol !== 'vless' || !this.realityEnabled)
                    .selectedColor('#2F80FF')
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.profileTlsEnabled) {
                        this.profileTlsEnabled = isOn;
                        this.markProfileDirty();
                      }
                    })
                }
                .width('100%')

                if (this.profileProtocol === 'vless') {
                  Row({ space: 6 }) {
                    Text('REALITY')
                      .fontSize(13)
                      .fontColor('#E2E8F0')
                    Toggle({ type: ToggleType.Switch, isOn: this.realityEnabled })
                      .selectedColor('#2F80FF')
                      .onChange((isOn: boolean) => {
                        if (isOn !== this.realityEnabled) {
                          this.realityEnabled = isOn;
                          if (isOn) {
                            this.profileTlsEnabled = true;
                          }
                          this.markProfileDirty();
                        }
                      })
                    if (this.realityEnabled) {
                      Blank()
                      Text(this.realityVision ? 'Flow · Vision' : 'Flow · 空')
                        .fontSize(12)
                        .fontColor('#E2E8F0')
                      Toggle({ type: ToggleType.Switch, isOn: this.realityVision })
                        .selectedColor('#2F80FF')
                        .onChange((isOn: boolean) => {
                          if (isOn !== this.realityVision) {
                            this.realityVision = isOn;
                            this.markProfileDirty();
                          }
                        })
                    }
                  }
                  .width('100%')
                  if (this.realityEnabled) {
                    TextInput({ placeholder: 'REALITY 公钥（pbk，43 位）', text: this.realityPublicKey })
                      .type(InputType.Password)
                      .showPasswordIcon(false)
                      .enableAutoFill(false)
                      .copyOption(CopyOptions.None)
                      .fontSize(12)
                      .fontColor('#F8FAFC')
                      .placeholderColor('#94A3B8')
                      .backgroundColor('#1A2433')
                      .borderRadius(8)
                      .width('100%')
                      .onChange((v: string) => {
                        if (v !== this.realityPublicKey) {
                          this.realityPublicKey = v;
                          this.markProfileDirty();
                        }
                      })
                    TextInput({ placeholder: 'Short ID（sid，服务端允许时可留空）', text: this.realityShortId })
                      .type(InputType.Password)
                      .showPasswordIcon(false)
                      .enableAutoFill(false)
                      .copyOption(CopyOptions.None)
                      .fontSize(12)
                      .fontColor('#F8FAFC')
                      .placeholderColor('#94A3B8')
                      .backgroundColor('#1A2433')
                      .borderRadius(8)
                      .width('100%')
                      .onChange((v: string) => {
                        if (v !== this.realityShortId) {
                          this.realityShortId = v;
                          this.markProfileDirty();
                        }
                      })
                    Row({ space: 6 }) {
                      Text('uTLS 指纹')
                        .fontSize(12)
                        .fontColor('#E2E8F0')
                      TextInput({ placeholder: 'chrome / firefox / safari', text: this.realityFingerprint })
                        .fontSize(12)
                        .fontColor('#F8FAFC')
                        .placeholderColor('#94A3B8')
                        .backgroundColor('#1A2433')
                        .borderRadius(8)
                        .layoutWeight(1)
                        .onChange((v: string) => {
                          if (v !== this.realityFingerprint) {
                            this.realityFingerprint = v;
                            this.markProfileDirty();
                          }
                        })
                    }
                    .width('100%')
                  }
                }

                Row({ space: 8 }) {
                  Button('保存本机草稿')
                    .enabled(this.realityUri.length === 0)
                    .fontSize(11)
                    .height(30)
                    .layoutWeight(1)
                    .backgroundColor('#1A2433')
                    .fontColor('#4DA3FF')
                    .border({ width: 1, color: '#233044' })
                    .onClick(() => {
                      if (this.connectionController !== null) {
                        const profile: AuthorizedOutboundProfile = this.buildCurrentAuthorizedProfile();
                        const result: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
                        if (!result.valid) {
                          this.profileDraftNotice = result.errors.join(' ');
                          return;
                        }
                        const ok: boolean = this.connectionController.saveAuthorizedProfileDraft(profile);
                        this.profileDraftNotice = ok ? '已保存至本机沙箱（脱敏导出不会包含）' : '保存失败';
                      }
                    })
                  Button('清空本地凭据')
                    .fontSize(11)
                    .height(30)
                    .layoutWeight(1)
                    .backgroundColor('#1A2433')
                    .fontColor('#F59E0B')
                    .border({ width: 1, color: '#233044' })
                    .onClick(() => {
                      this.fillProfile(ProfileConfigManager.createEmptyTemplateProfile());
                      this.matchingProfiles = [];
                      if (this.connectionController !== null) {
                        this.connectionController.clearAuthorizedProfileDraft();
                      }
                      this.localFeedback = '';
                      this.profileDraftNotice = '已清空本地草稿与运行时配置';
                    })
                }
                .width('100%')
              }
              .padding(10)
              .backgroundColor('#0F1724')
              .borderRadius(10)
              .width('100%')
            }

            Row({ space: 8 }) {
              TextInput({
                placeholder: '输入授权端到端验证 URL (https://...)，默认留空',
                text: this.stage2ProbeUrlInput
              })
                .fontSize(12)
                .fontColor('#F8FAFC')
                .placeholderColor('#64748B')
                .backgroundColor('#1A2433')
                .borderRadius(8)
                .layoutWeight(1)
                .onChange((val: string) => {
                  this.stage2ProbeUrlInput = val;
                })
              Button('验证端到端')
                .fontSize(11)
                .height(36)
                .backgroundColor('#1A2433')
                .fontColor('#4DA3FF')
                .border({ width: 1, color: '#233044' })
                .onClick(() => {
                  if (this.connectionController !== null) {
                    void this.connectionController.runAuthorizedEndToEndVerify(
                      this.stage2ProbeUrlInput,
                      true
                    ).then(() => {
                      this.syncFromBridge();
                    });
                  }
                })
            }
            .width('100%')

            Column({ space: 6 }) {
              Text(`第三方 App 真实增量核验 · ${this.extVerifyBaselineNote}`)
                .fontSize(11)
                .fontColor('#94A3B8')
                .width('100%')
              Row({ space: 6 }) {
                Text('已确认新请求命中预期代理出口（非直连/非缓存）')
                  .fontSize(11)
                  .fontColor('#CBD5E1')
                  .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.extVerifyExitMatched })
                  .selectedColor('#22C55E')
                  .onChange((isOn: boolean) => {
                    this.extVerifyExitMatched = isOn;
                  })
              }
              .width('100%')
              Row({ space: 8 }) {
                Button('1. 采样请求前基线')
                  .fontSize(11)
                  .height(32)
                  .layoutWeight(1)
                  .backgroundColor('#1A2433')
                  .fontColor('#38BDF8')
                  .border({ width: 1, color: '#233044' })
                  .onClick(() => {
                    if (this.connectionController !== null) {
                      const base: ExternalVerificationBaseline | null =
                        this.connectionController.beginExternalAppVerificationBaseline();
                      this.extVerifyBaselineNote = base !== null
                        ? `基线已采样 (gen=${base.generation}, rx=${base.beforeRxBytes}B, tx=${base.beforeTxBytes}B) -> 请用浏览器发起非缓存请求`
                        : '基线采样失败：核心或 TUN 通道未就绪';
                      this.syncFromBridge();
                    }
                  })
                Button('2. 核验新请求双向增量')
                  .fontSize(11)
                  .height(32)
                  .layoutWeight(1)
                  .backgroundColor('#1A2433')
                  .fontColor('#22C55E')
                  .border({ width: 1, color: '#233044' })
                  .onClick(() => {
                    if (this.connectionController !== null) {
                      void this.connectionController.recordExternalAppVerification(
                        0,
                        this.extVerifyExitMatched,
                        '第三方应用非缓存请求核验'
                      ).then((ev) => {
                        this.extVerifyBaselineNote = ev.status === 'VERIFIED_EXPECTED_CHANNEL'
                          ? '已通过同会话双向增量核验（基线已消费）'
                          : `核验未通过: ${ev.status}`;
                        this.syncFromBridge();
                      });
                    }
                  })
              }
              .width('100%')
            }
            .padding(8)
            .backgroundColor('#0F1724')
            .borderRadius(8)
            .width('100%')

            Row({ space: 8 }) {
              Button('探测 Native / 网卡')
                .fontSize(12)
                .height(36)
                .backgroundColor('#1A2433')
                .fontColor('#4DA3FF')
                .border({ width: 1, color: '#233044' })
                .layoutWeight(1)
                .onClick(() => {
                  if (this.connectionController !== null) {
                    this.nativeProbe = this.connectionController.probeNativeEnvironment();
                    this.syncStage2FromController();
                  }
                })
              Button('校验 Stage 2 配置')
                .fontSize(13)
                .height(40)
                .backgroundColor('#1E6FFF')
                .fontColor('#FFFFFF')
                .layoutWeight(1)
                .onClick(() => {
                  if (!this.stage2DryRunMode && this.realityUri.trim().length > 0) {
                    this.importReality();
                  } else {
                    this.checkLocal();
                  }
                })
            }
            .width('100%')

            if (this.localFeedback.length > 0) {
              Text(this.localFeedback)
                .fontSize(14)
                .fontColor(this.localPassed ? '#5BDFBA' : '#FFCC80')
                .width('100%')
                .padding(8)
                .backgroundColor('#1A2433')
                .borderRadius(6)
            }
            Text(this.isDefaultRouteProbe ? '仅浏览器 · 已选择默认路由' : '仅测试子网 · 默认路由关闭')
              .fontSize(12)
              .width('100%')
              .fontColor('#9AB8DC')

            Row({ space: 8 }) {
              Button('启动 Stage 2 核心')
                .enabled(this.realityUri.length === 0)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .height(40)
                .backgroundColor('#1E6FFF')
                .fontColor('#F8FAFC')
                .layoutWeight(1)
                .onClick(() => {
                  if (this.connectionController !== null) {
                    const profile: AuthorizedOutboundProfile = this.buildCurrentAuthorizedProfile();
                    const dnsCfg: DnsPolicyConfig = ProfileConfigManager.createDefaultDnsPolicy();
                    const tunCfg: TunRuntimeConfig = ProfileConfigManager.createDefaultTunRuntimeConfig();
                    tunCfg.splitMode = this.splitMode;
                    tunCfg.splitBundleNames = this.manualBundles;
                    void this.connectionController.startStage2Session(
                      profile,
                      dnsCfg,
                      tunCfg,
                      this.isDefaultRouteProbe,
                      this.stage2DryRunMode
                    ).then(() => {
                      this.syncFromBridge();
                    });
                  }
                })
              Button('停止核心')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .height(40)
                .backgroundColor('#1A2433')
                .fontColor('#E2E8F0')
                .border({ width: 1, color: '#233044' })
                .layoutWeight(1)
                .onClick(() => {
                  if (this.connectionController !== null) {
                    void this.connectionController.stopSession().then(() => {
                      this.syncFromBridge();
                    });
                  }
                })
            }
            .width('100%')

            Button('导出 Stage 2 脱敏遥测报告 (JSON)')
              .fontSize(12)
              .height(36)
              .width('100%')
              .backgroundColor('#1A2433')
              .fontColor('#22C55E')
              .border({ width: 1, color: '#233044' })
              .onClick(() => {
                if (this.connectionController !== null) {
                  const p: string | null = this.connectionController.exportSanitizedStage2Report();
                  this.stage2ExportPath = p !== null ? p : '导出失败';
                  this.syncStage2FromController();
                }
              })

            if (this.stage2ExportPath.length > 0) {
              Text(`阶段二报告: ${this.stage2ExportPath}`)
                .fontSize(11)
                .fontColor('#22C55E')
                .width('100%')
            }
          }
          .padding(14)
          .backgroundColor('#131B26')
          .borderRadius(14)
          .border({ width: 1, color: '#233044' })
        }
        .padding({ left: 14, right: 14, top: 6, bottom: 24 })
      }
      .layoutWeight(1)
      .backgroundColor('#0B1018')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1018')
  }
}
