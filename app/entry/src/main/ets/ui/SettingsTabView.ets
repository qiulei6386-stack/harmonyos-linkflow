import type { AppThemeMode, AppThemePreference } from '../core/AppSettingsStore';
import { ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

type ClearConfirmKind = '' | 'traffic' | 'logs' | 'latency';

@Component
export struct SettingsTabView {
  @Prop allowBackgroundRun: boolean = true;
  @Prop lowPowerModeEnabled: boolean = true;
  @Prop autoReconnectOnNetworkSwitch: boolean = true;
  @Prop themePreference: AppThemePreference = 'system';
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop serviceStatusText: string = '空闲待命';
  @Prop serviceStatusHealthy: boolean = true;
  @Prop authStatusText: string = '待首次授权';
  @Prop authStatusGranted: boolean = false;
  @Prop powerModeStatusText: string = '正常模式';
  @Prop notificationStatusText: string = '等待连接发布状态卡片';
  @Prop appVersionDisplay: string = '1.0.0';
  @Prop settingsFeedbackText: string = '';
  @Prop isDebugBuild: boolean = false;

  onToggleAllowBackground: (enabled: boolean) => void = () => {};
  onToggleLowPower: (enabled: boolean) => void = () => {};
  onToggleAutoReconnect: (enabled: boolean) => void = () => {};
  onSelectThemePreference: (pref: AppThemePreference) => void = () => {};
  onOpenDiagnosticsLog: () => void = () => {};
  onExportAndPreviewDiagnostics: () => void = () => {};
  onClearTrafficHistory: () => void = () => {};
  onClearDiagnosticsLogs: () => void = () => {};
  onClearLatencyHistory: () => void = () => {};
  onOpenDebugProbe: () => void = () => {};

  @State private confirmClearKind: ClearConfirmKind = '';
  @State private showLicenseDetails: boolean = false;

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private themeSummarySubtitle(): string {
    if (this.themePreference === 'system') {
      return `当前跟随系统（已应用${this.themeMode === 'light' ? '白色浅色' : '深色石墨'}），同步状态栏与手势区`;
    }
    return this.themePreference === 'light'
      ? '已固定白色浅色主题，同步状态栏、导航区与全部界面'
      : '已固定深色石墨主题，同步状态栏、导航区与全部界面';
  }

  private confirmClearPrompt(kind: ClearConfirmKind): string {
    if (kind === 'traffic') {
      return '确认清除全部本地日/周流量统计与历史会话记录？（不会删除节点与分流规则）';
    }
    if (kind === 'logs') {
      return '确认清除全部本地脱敏运行诊断日志？（不会影响当前连接与配置）';
    }
    if (kind === 'latency') {
      return '确认清除全部节点的历史延迟检测记录与检测时间？（节点与凭据均保留）';
    }
    return '';
  }

  @Builder
  private buildThemeOptionPill(label: string, target: AppThemePreference) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.themePreference === target ? 600 : FontWeight.Normal)
      .fontColor(this.themePreference === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: 44 })
      .backgroundColor(this.themePreference === target ? this.palette().buttonBlue : this.palette().bgElevated)
      .border({
        width: 1,
        color: this.themePreference === target ? this.palette().primaryBlue : this.palette().borderSubtle
      })
      .borderRadius(8)
      .layoutWeight(1)
      .accessibilityText(`切换外观主题为${label}`)
      .onClick(() => {
        if (this.themePreference !== target) {
          this.onSelectThemePreference(target);
        }
      })
  }

  build() {
    Column() {
      // Header
      Row() {
        Text('设置与隐私')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          if (this.settingsFeedbackText.length > 0) {
            Text(this.settingsFeedbackText)
              .fontSize(12)
              .fontColor(this.palette().successGreen)
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().successBg)
              .border({ width: 1, color: this.palette().successGreen })
              .borderRadius(10)
          }

          // 1. Appearance Theme Selector (跟随系统 / 浅色 / 深色) synced with native window & all 6 screens
          Column({ space: 10 }) {
            Column({ space: 2 }) {
              Text('界面外观主题')
                .fontSize(14)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
              Text(this.themeSummarySubtitle())
                .fontSize(11)
                .fontColor(this.palette().textMuted)
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Row({ space: 8 }) {
              this.buildThemeOptionPill('跟随系统', 'system')
              this.buildThemeOptionPill('浅色', 'light')
              this.buildThemeOptionPill('深色', 'dark')
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 2. Background & Power Switches
          Column({ space: 0 }) {
            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text('允许后台运行')
                  .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
                Text('在后台维持连接与分流规则（受系统策略限制）；关闭后切至后台将安全断开')
                  .fontSize(11).fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.allowBackgroundRun })
                .selectedColor(this.palette().primaryBlue)
                .accessibilityText('允许后台运行开关')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.allowBackgroundRun) {
                    this.onToggleAllowBackground(isOn);
                  }
                })
            }
            .width('100%')
            .constraintSize({ minHeight: 56 })
            .padding(14)

            Divider().color(this.palette().borderSubtle).strokeWidth(1)

            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text('低功耗模式')
                  .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
                Text('降低后台活跃度与内存占用，熄屏空闲自动降档，减少电量消耗')
                  .fontSize(11).fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.lowPowerModeEnabled })
                .selectedColor(this.palette().primaryBlue)
                .accessibilityText('低功耗模式开关')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.lowPowerModeEnabled) {
                    this.onToggleLowPower(isOn);
                  }
                })
            }
            .width('100%')
            .constraintSize({ minHeight: 56 })
            .padding(14)

            Divider().color(this.palette().borderSubtle).strokeWidth(1)

            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text('网络切换时自动重连')
                  .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
                Text('在 Wi-Fi 与移动数据切换后自动恢复连接，无网络时暂停无效拨号')
                  .fontSize(11).fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.autoReconnectOnNetworkSwitch })
                .selectedColor(this.palette().primaryBlue)
                .accessibilityText('网络切换自动重连开关')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.autoReconnectOnNetworkSwitch) {
                    this.onToggleAutoReconnect(isOn);
                  }
                })
            }
            .width('100%')
            .constraintSize({ minHeight: 56 })
            .padding(14)
          }
          .width('100%')
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 3. Running Diagnostics Summary Card linking to Screen 6 (Diagnostics Log)
          Column({ space: 10 }) {
            Row({ space: 6 }) {
              Text('运行诊断')
                .fontSize(15)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
              Text('查看日志')
                .fontSize(12)
                .fontColor(this.palette().glowBlue)
              Image($r('app.media.ic_chevron_right'))
                .width(15)
                .height(15)
                .objectFit(ImageFit.Contain)
                .fillColor(this.palette().glowBlue)
            }
            .width('100%')

            Divider().color(this.palette().borderSubtle).strokeWidth(1)

            Row() {
              Row({ space: 8 }) {
                Text('●')
                  .fontSize(10)
                  .fontColor(this.serviceStatusHealthy ? this.palette().successGreen : this.palette().warnAmber)
                Text('连接服务')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
              }
              .layoutWeight(1)
              Text(this.serviceStatusText)
                .fontSize(13)
                .fontColor(this.serviceStatusHealthy ? this.palette().textPrimary : this.palette().warnAmber)
            }
            .width('100%')

            Row() {
              Row({ space: 8 }) {
                Text('●')
                  .fontSize(10)
                  .fontColor(this.authStatusGranted ? this.palette().successGreen : this.palette().textMuted)
                Text('网络权限')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
              }
              .layoutWeight(1)
              Text(this.authStatusText)
                .fontSize(13)
                .fontColor(this.authStatusGranted ? this.palette().successGreen : this.palette().textMuted)
            }
            .width('100%')

            Row() {
              Row({ space: 8 }) {
                Text('●')
                  .fontSize(10)
                  .fontColor(this.palette().primaryBlue)
                Text('系统省电状态')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
              }
              .layoutWeight(1)
              Text(this.powerModeStatusText)
                .fontSize(13)
                .fontColor(this.palette().textPrimary)
            }
            .width('100%')

            Row() {
              Row({ space: 8 }) {
                Text('●')
                  .fontSize(10)
                  .fontColor(this.palette().glowBlue)
                Text('通知状态卡片')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
              }
              .layoutWeight(1)
              Text(this.notificationStatusText)
                .fontSize(12)
                .fontColor(this.palette().textMuted)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)
          .accessibilityText('运行诊断摘要，点击查看详细脱敏日志')
          .onClick(() => {
            this.onOpenDiagnosticsLog();
          })

          // 4. Privacy & Data Controls Card (itemized history clearing + redacted export preview)
          Column({ space: 10 }) {
            Text('隐私与数据控制')
              .fontSize(15)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .width('100%')

            Text('节点凭据仅存于系统安全密钥库；绝不自动读取剪贴板、绝不上传已安装应用清单或搜索关键词；订阅更新地址默认不保存。')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
              .width('100%')

            Button('脱敏诊断导出并预览')
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().glowBlue)
              .backgroundColor(this.palette().activeBlueBg)
              .border({ width: 1, color: this.palette().primaryBlue })
              .borderRadius(10)
              .accessibilityText('生成并预览匿名脱敏诊断报告')
              .onClick(() => {
                this.confirmClearKind = '';
                this.onExportAndPreviewDiagnostics();
              })

            Divider().color(this.palette().borderSubtle).strokeWidth(1)

            Text('分项清除本地历史记录（均保留已保存节点与分流设置）')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
              .width('100%')

            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
              Button('清除流量与会话')
                .constraintSize({ minHeight: 44 })
                .fontSize(11)
                .fontColor(this.confirmClearKind === 'traffic' ? this.palette().textOnAccent : this.palette().errorRed)
                .backgroundColor(this.confirmClearKind === 'traffic' ? this.palette().errorRed : this.palette().errorBg)
                .borderRadius(8)
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.confirmClearKind = this.confirmClearKind === 'traffic' ? '' : 'traffic';
                })

              Button('清除诊断日志')
                .constraintSize({ minHeight: 44 })
                .fontSize(11)
                .fontColor(this.confirmClearKind === 'logs' ? this.palette().textOnAccent : this.palette().errorRed)
                .backgroundColor(this.confirmClearKind === 'logs' ? this.palette().errorRed : this.palette().errorBg)
                .borderRadius(8)
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.confirmClearKind = this.confirmClearKind === 'logs' ? '' : 'logs';
                })

              Button('清除延迟记录')
                .constraintSize({ minHeight: 44 })
                .fontSize(11)
                .fontColor(this.confirmClearKind === 'latency' ? this.palette().textOnAccent : this.palette().errorRed)
                .backgroundColor(this.confirmClearKind === 'latency' ? this.palette().errorRed : this.palette().errorBg)
                .borderRadius(8)
                .margin({ bottom: 8 })
                .onClick(() => {
                  this.confirmClearKind = this.confirmClearKind === 'latency' ? '' : 'latency';
                })
            }
            .width('100%')

            if (this.confirmClearKind.length > 0) {
              Column({ space: 8 }) {
                Text(this.confirmClearPrompt(this.confirmClearKind))
                  .fontSize(11)
                  .fontColor(this.palette().errorRed)
                  .width('100%')
                Row({ space: 8 }) {
                  Button('确认清除')
                    .constraintSize({ minHeight: 44 })
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().errorRed)
                    .borderRadius(8)
                    .layoutWeight(1)
                    .onClick(() => {
                      const target: ClearConfirmKind = this.confirmClearKind;
                      this.confirmClearKind = '';
                      if (target === 'traffic') {
                        this.onClearTrafficHistory();
                      } else if (target === 'logs') {
                        this.onClearDiagnosticsLogs();
                      } else if (target === 'latency') {
                        this.onClearLatencyHistory();
                      }
                    })
                  Button('取消')
                    .constraintSize({ minHeight: 44 })
                    .fontSize(12)
                    .fontColor(this.palette().textMuted)
                    .backgroundColor(this.palette().bgElevated)
                    .borderRadius(8)
                    .onClick(() => {
                      this.confirmClearKind = '';
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().errorBg)
              .border({ width: 1, color: this.palette().errorBorder })
              .borderRadius(10)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 5. Open-Source Licenses & Corresponding Source Card (GPL-3.0-or-later compliance)
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('开源许可与对应源码')
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text('GPL-3.0-or-later · sing-box v1.14.9 · MIT 离线规则包')
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(this.showLicenseDetails ? '收起 ▴' : '详情 ▾')
                .fontSize(11)
                .fontColor(this.palette().glowBlue)
            }
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .accessibilityText('展开或收起开源许可与对应源码说明')
            .onClick(() => {
              this.showLicenseDetails = !this.showLicenseDetails;
            })

            if (this.showLicenseDetails) {
              Column({ space: 6 }) {
                Text('• LinkFlow HarmonyOS 客户端与内置 sing-box v1.14.9 核心依据 GNU GPL-3.0-or-later 许可发布。')
                  .fontSize(11).fontColor(this.palette().textSecondary).width('100%')
                Text('• 离线国内直连与服务域名规则包依据 MIT 许可构建（详见仓库 third_party/ 与 LICENSES/）。')
                  .fontSize(11).fontColor(this.palette().textSecondary).width('100%')
                Text('• 工具链修复（ohos-go FD 释放补丁）及完整构建脚本均随对应源码公开。')
                  .fontSize(11).fontColor(this.palette().textSecondary).width('100%')
                Text('对应源码仓库：https://github.com/qiulei6386-stack/harmonyos-linkflow')
                  .fontSize(11).fontWeight(FontWeight.Medium).fontColor(this.palette().glowBlue).width('100%')
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().bgElevated)
              .borderRadius(10)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 6. Compliance Notice Card
          Row({ space: 10 }) {
            Text('ⓘ')
              .fontSize(16)
              .fontColor(this.palette().glowBlue)
            Text('上述功能的实际可用性取决于 HarmonyOS 的系统策略与设备设置，不提供、也不尝试绕过操作系统的限制。')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
              .layoutWeight(1)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgElevated)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(12)

          // 7. Isolated Debug-Only Engineering Entry (STRICTLY hidden in Release builds; target page also fail-closed)
          if (this.isDebugBuild) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('开发者调试与底层验证面板（仅 Debug 构建）')
                  .fontSize(12).fontWeight(600).fontColor(this.palette().textSecondary)
                Text('隔离的底层隧道、Dry-Run 与资源诊断入口，保留系统浏览器白名单保护')
                  .fontSize(10).fontColor(this.palette().textHint)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Image($r('app.media.ic_chevron_right'))
                .width(16)
                .height(16)
                .objectFit(ImageFit.Contain)
                .fillColor(this.palette().textHint)
            }
            .width('100%')
            .constraintSize({ minHeight: 52 })
            .padding(12)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(12)
            .onClick(() => {
              this.onOpenDebugProbe();
            })
          }

          // 8. Real Installed Version Footer (read dynamically via bundleManager, NEVER hardcoded beta string)
          Column({ space: 3 }) {
            Text(`LinkFlow ${this.appVersionDisplay}`)
              .fontSize(12)
              .fontColor(this.palette().textMuted)
            Text('核心引擎：sing-box v1.14.9（GPL-3.0-or-later）')
              .fontSize(10)
              .fontColor(this.palette().textHint)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ top: 6, bottom: 10 })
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
}
