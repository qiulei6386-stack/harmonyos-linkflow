import { common } from '@kit.AbilityKit';
import {
  AppVisibilityOutcome,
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
import { VpnConfigRules } from '../common/VpnConfigRules';
import { SystemProbeService } from '../services/SystemProbeService';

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

  private probeService: SystemProbeService | null = null;
  private refreshTimerId: number = -1;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.probeService = new SystemProbeService(ctx);
    this.probeService.startNetworkMonitor();
    this.powerSnapshot = this.probeService.samplePowerAndDevice();
    this.syncFromBridge();
  }

  aboutToDisappear(): void {
    this.stopRefreshTimer();
    if (this.probeService !== null) {
      this.probeService.dispose();
    }
  }

  onPageShow(): void {
    this.uiVisible = true;
    this.syncFromBridge();
    if (this.probeService !== null) {
      void this.probeService.refreshSnapshotWithSystemCheck().then((snap: VpnProbeSnapshot) => {
        this.vpnSnapshot = snap;
      });
    }
    this.startRefreshTimer();
  }

  onPageHide(): void {
    this.uiVisible = false;
    this.stopRefreshTimer();
  }

  private startRefreshTimer(): void {
    if (this.refreshTimerId !== -1) {
      return;
    }
    this.refreshTimerId = setInterval(() => {
      if (this.uiVisible) {
        this.syncFromBridge();
        if (this.probeService !== null && this.vpnSnapshot.phase === Stage1ProbePhase.STOPPING) {
          void this.probeService.refreshSnapshotWithSystemCheck().then((snap: VpnProbeSnapshot) => {
            this.vpnSnapshot = snap;
          });
        }
      }
    }, 1200);
  }

  private stopRefreshTimer(): void {
    if (this.refreshTimerId !== -1) {
      clearInterval(this.refreshTimerId);
      this.refreshTimerId = -1;
    }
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
          Text('LinkFlow · 阶段一验证探针')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F8FAFC')
          Text('HarmonyOS 7.0 (API 26) 官方能力与真机实测台')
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
                Text(`电源模式: ${this.powerSnapshot.powerModeLabel} | 屏幕活跃: ${this.powerSnapshot.isScreenActive}`)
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
