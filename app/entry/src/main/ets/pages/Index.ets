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
  TunRuntimeConfig
} from '../core/ProfileConfigManager';
import type { StabilityTelemetrySnapshot } from '../core/TelemetryMetrics';
import type { TrafficRateSample } from '../core/TrafficRateTracker';

@Entry
@Component
struct Index {
  @State private vpnSnapshot: VpnProbeSnapshot = createIdleVpnSnapshot();
  @State private splitMode: SplitTunnelMode = SplitTunnelMode.ALL_APPS;
  @State private bundleInput: string = '';
  @State private manualBundles: Array<string> = [];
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

  // Local authorized outbound profile draft (empty by default; never logged or exported)
  @State private profileProtocol: AuthorizedProxyProtocol = 'trojan';
  @State private profileServerInput: string = '';
  @State private profilePortInput: string = '443';
  @State private profileCredentialInput: string = '';
  @State private profileSniInput: string = '';
  @State private profileTlsEnabled: boolean = true;
  @State private profileDraftNotice: string = '未填写本地授权配置（默认空模板，不预置凭据）';

  private probeService: SystemProbeService | null = null;
  private connectionController: ConnectionController | null = null;
  private refreshTimerId: number = -1;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.probeService = new SystemProbeService(ctx);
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
    this.profileProtocol = savedProfile.protocol;
    this.profileServerInput = savedProfile.server;
    this.profilePortInput = savedProfile.serverPort > 0 ? `${savedProfile.serverPort}` : '443';
    this.profileCredentialInput = savedProfile.credential;
    this.profileSniInput = savedProfile.serverName;
    this.profileTlsEnabled = savedProfile.tlsEnabled;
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

  private buildCurrentAuthorizedProfile(): AuthorizedOutboundProfile {
    const parsedPort: number = Number(this.profilePortInput.trim());
    const safePort: number = Number.isInteger(parsedPort) && parsedPort > 0 && parsedPort <= 65535 ? parsedPort : 443;
    return {
      profileId: 'local_authorized_profile',
      label: 'Local Authorized Profile',
      protocol: this.profileProtocol,
      server: this.profileServerInput.trim(),
      serverPort: safePort,
      credential: this.profileCredentialInput,
      tlsEnabled: this.profileTlsEnabled,
      serverName: this.profileSniInput.trim().length > 0 ? this.profileSniInput.trim() : this.profileServerInput.trim(),
      cipherMethod: 'aes-128-gcm',
      alterId: 0
    };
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
      // Top header
      Row() {
        Column({ space: 2 }) {
          Text('LinkFlow · 阶段一回归 & 阶段二内核')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F8FAFC')
          Text('HarmonyOS 7.0 (API 26) · 路线 A (sing-box + 内置 TUN)')
            .fontSize(11)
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
                    `核心资源 · 接口=${this.stage2Telemetry.latestCoreMetrics.tunInterface ?? 'vpn-tun'} ` +
                    `丢包(rx/tx)=${this.stage2Telemetry.latestCoreMetrics.tunRxDrops ?? 0}/${this.stage2Telemetry.latestCoreMetrics.tunTxDrops ?? 0} ` +
                    `连接=${this.stage2Telemetry.latestCoreMetrics.activeConnections ?? 0} FD=${this.stage2Telemetry.latestCoreMetrics.openFdCount ?? -1}`
                  )
                    .fontSize(11)
                    .fontColor('#64748B')
                  Text(
                    `网络重置 · 原始=${this.stage2Telemetry.latestCoreMetrics.rawNetworkEvents ?? 0} ` +
                    `路由软重置=${this.stage2Telemetry.latestCoreMetrics.routerResetCount ?? 0} ` +
                    `接口硬切换=${this.stage2Telemetry.latestCoreMetrics.interfaceResetCount ?? 0} ` +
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
                })
            }
            .width('100%')

            if (!this.stage2DryRunMode) {
              Column({ space: 6 }) {
                Text(`本地授权节点配置（仅存本机沙箱，严禁入库/进日志）· ${this.profileDraftNotice}`)
                  .fontSize(11)
                  .fontColor('#94A3B8')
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
                      })
                  }, (proto: string) => proto)
                }
                .width('100%')

                Row({ space: 6 }) {
                  TextInput({ placeholder: '已授权服务器域名/IP', text: this.profileServerInput })
                    .fontSize(11)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#64748B')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(3)
                    .onChange((v: string) => {
                      this.profileServerInput = v;
                    })
                  TextInput({ placeholder: '端口', text: this.profilePortInput })
                    .fontSize(11)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#64748B')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onChange((v: string) => {
                      this.profilePortInput = v;
                    })
                }
                .width('100%')

                TextInput({ placeholder: '已授权凭据 (Password / UUID)', text: this.profileCredentialInput })
                  .type(InputType.Password)
                  .fontSize(11)
                  .fontColor('#F8FAFC')
                  .placeholderColor('#64748B')
                  .backgroundColor('#1A2433')
                  .borderRadius(8)
                  .width('100%')
                  .onChange((v: string) => {
                    this.profileCredentialInput = v;
                  })

                Row({ space: 6 }) {
                  TextInput({ placeholder: 'TLS SNI (留空同服务器)', text: this.profileSniInput })
                    .fontSize(11)
                    .fontColor('#F8FAFC')
                    .placeholderColor('#64748B')
                    .backgroundColor('#1A2433')
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onChange((v: string) => {
                      this.profileSniInput = v;
                    })
                  Text('TLS')
                    .fontSize(11)
                    .fontColor('#CBD5E1')
                  Toggle({ type: ToggleType.Switch, isOn: this.profileTlsEnabled })
                    .selectedColor('#2F80FF')
                    .onChange((isOn: boolean) => {
                      this.profileTlsEnabled = isOn;
                    })
                }
                .width('100%')

                Row({ space: 8 }) {
                  Button('保存本机草稿')
                    .fontSize(11)
                    .height(30)
                    .layoutWeight(1)
                    .backgroundColor('#1A2433')
                    .fontColor('#4DA3FF')
                    .border({ width: 1, color: '#233044' })
                    .onClick(() => {
                      if (this.connectionController !== null) {
                        const ok: boolean = this.connectionController.saveAuthorizedProfileDraft(
                          this.buildCurrentAuthorizedProfile()
                        );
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
                      this.profileServerInput = '';
                      this.profilePortInput = '443';
                      this.profileCredentialInput = '';
                      this.profileSniInput = '';
                      if (this.connectionController !== null) {
                        this.connectionController.clearAuthorizedProfileDraft();
                      }
                      this.profileDraftNotice = '已清空本地授权凭据';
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

            Button('记录第三方 App 核验通过 (需核心 TUN 双向计数 > 0)')
              .fontSize(11)
              .height(32)
              .width('100%')
              .backgroundColor('#1A2433')
              .fontColor('#38BDF8')
              .border({ width: 1, color: '#233044' })
              .onClick(() => {
                if (this.connectionController !== null) {
                  void this.connectionController.recordExternalAppVerification(
                    0,
                    '第三方应用非缓存请求核验'
                  ).then(() => {
                    this.syncFromBridge();
                  });
                }
              })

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
                .fontSize(12)
                .height(36)
                .backgroundColor('#1A2433')
                .fontColor('#4DA3FF')
                .border({ width: 1, color: '#233044' })
                .layoutWeight(1)
                .onClick(() => {
                  if (this.connectionController !== null) {
                    const profile: AuthorizedOutboundProfile = this.buildCurrentAuthorizedProfile();
                    const dnsCfg: DnsPolicyConfig = ProfileConfigManager.createDefaultDnsPolicy();
                    const tunCfg: TunRuntimeConfig = ProfileConfigManager.createDefaultTunRuntimeConfig();
                    tunCfg.splitMode = this.splitMode;
                    tunCfg.splitBundleNames = this.manualBundles;
                    const res: ConfigValidationResult = this.connectionController.validateConfiguration(
                      profile,
                      dnsCfg,
                      tunCfg,
                      this.stage2DryRunMode
                    );
                    this.stage2ConfigSummary = res.valid
                      ? this.connectionController.getLastConfigSummary()
                      : `配置无效: ${res.errors.join('; ')}`;
                    this.syncStage2FromController();
                  }
                })
            }
            .width('100%')

            Row({ space: 8 }) {
              Button('启动 Stage 2 核心')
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
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1018')
  }
}
