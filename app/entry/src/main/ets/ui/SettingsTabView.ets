import type { AppThemeMode, AppThemePreference } from '../core/AppSettingsStore';
import { ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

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
  @Prop isDebugBuild: boolean = false;

  onToggleAllowBackground: (enabled: boolean) => void = () => {};
  onToggleLowPower: (enabled: boolean) => void = () => {};
  onToggleAutoReconnect: (enabled: boolean) => void = () => {};
  onSelectThemePreference: (pref: AppThemePreference) => void = () => {};
  onOpenDiagnosticsLog: () => void = () => {};
  onOpenTrafficStats: () => void = () => {};
  onOpenDebugProbe: () => void = () => {};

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

  @Builder
  private buildThemeOptionPill(label: string, target: AppThemePreference) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.themePreference === target ? 600 : FontWeight.Normal)
      .fontColor(this.themePreference === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
      .backgroundColor(this.themePreference === target ? this.palette().buttonBlue : this.palette().bgElevated)
      .border({
        width: 1,
        color: this.themePreference === target ? this.palette().primaryBlue : this.palette().borderSubtle
      })
      .borderRadius(8)
      .layoutWeight(1)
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
        Text('后台与省电')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          // Appearance Theme Selector (跟随系统 / 浅色 / 深色) synced with native window & all 6 screens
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

          // 3 Real User-Controlled Switches matching design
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
                .onChange((isOn: boolean) => {
                  if (isOn !== this.allowBackgroundRun) {
                    this.onToggleAllowBackground(isOn);
                  }
                })
            }
            .width('100%')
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
                .onChange((isOn: boolean) => {
                  if (isOn !== this.lowPowerModeEnabled) {
                    this.onToggleLowPower(isOn);
                  }
                })
            }
            .width('100%')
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
                .onChange((isOn: boolean) => {
                  if (isOn !== this.autoReconnectOnNetworkSwitch) {
                    this.onToggleAutoReconnect(isOn);
                  }
                })
            }
            .width('100%')
            .padding(14)
          }
          .width('100%')
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // Running Diagnostics Summary Card linking to Screen 6 (Diagnostics Log)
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
          .onClick(() => {
            this.onOpenDiagnosticsLog();
          })

          // Traffic Statistics Quick Entry Card (links to Screen 4)
          Row({ space: 8 }) {
            Column({ space: 3 }) {
              Text('日周流量统计')
                .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
              Text('查看按日 / 按周真实流量趋势曲线与会话历史')
                .fontSize(11).fontColor(this.palette().textMuted)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Image($r('app.media.ic_chevron_right'))
              .width(18)
              .height(18)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().textMuted)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)
          .onClick(() => {
            this.onOpenTrafficStats();
          })

          // Compliance Notice Card matching design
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

          // Isolated Debug-Only Engineering Probe Entry (STRICTLY hidden in Release builds)
          if (this.isDebugBuild) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('工程探针与调试面板（仅 Debug 构建）')
                  .fontSize(12).fontWeight(600).fontColor(this.palette().textSecondary)
                Text('隔离的阶段一/阶段二探针、Dry-Run 与 FD 观测入口，保留系统浏览器保护')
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
            .padding(12)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(12)
            .onClick(() => {
              this.onOpenDebugProbe();
            })
          }

          // About & Open Source License Footer
          Column({ space: 3 }) {
            Text('LinkFlow 1.0.0-beta.1')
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
        .padding({ left: 18, right: 18, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
