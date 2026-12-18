import { ConnectionState } from '../common/ProbeModels';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';
import { HomeConnectionUiPolicy } from '../core/HomeConnectionUiPolicy';
import type { HomePrimaryButtonState } from '../core/HomeConnectionUiPolicy';
import { ClientFormatters, ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct HomeTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop connectionState: ConnectionState = ConnectionState.DISCONNECTED;
  @Prop verificationStage: ConnectionVerificationStage = 'DISCONNECTED';
  @Prop verificationDetail: string = '';
  @Prop feedbackMessage: string = '';
  @Prop feedbackIsError: boolean = false;
  @Prop feedbackActionLabel: string = '';
  @Prop hasProfiles: boolean = false;
  @Prop totalProfileCount: number = 0;
  @Prop activeProfileName: string = '';
  @Prop activeProfileMetaLine: string = '';
  @Prop splitScopeSummary: string = '仅华为浏览器 · 国内直连';
  @Prop scopeNeedsConfirmation: boolean = false;
  @Prop connectedDurationMs: number = 0;
  @Prop hasTrafficData: boolean = false;
  @Prop rxBytes: number = 0;
  @Prop txBytes: number = 0;
  @Prop rxRateBps: number = 0;
  @Prop txRateBps: number = 0;
  @Prop lowPowerModeEnabled: boolean = true;
  @Prop isPhysicalOnline: boolean = true;
  @Prop isBusy: boolean = false;

  onToggleConnection: () => void = () => {};
  onOpenAddProfile: () => void = () => {};
  onOpenProfilesTab: () => void = () => {};
  onOpenSplitTab: () => void = () => {};
  onOpenTrafficStats: () => void = () => {};
  onOpenDiagnostics: () => void = () => {};
  onToggleLowPower: (enabled: boolean) => void = () => {};
  onFeedbackAction: () => void = () => {};
  onDismissFeedback: () => void = () => {};
  onVerifyReachability: () => void = () => {};

  @State private showQuickMenu: boolean = false;

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private isConnectedOrActive(): boolean {
    return this.connectionState === ConnectionState.CONNECTED;
  }

  private isConnectingLike(): boolean {
    return this.connectionState === ConnectionState.CONNECTING ||
      this.connectionState === ConnectionState.RETRYING ||
      this.connectionState === ConnectionState.DISCONNECTING;
  }

  private effectiveTotalProfileCount(): number {
    if (this.totalProfileCount > 0) {
      return this.totalProfileCount;
    }
    return this.hasProfiles ? 1 : 0;
  }

  private resolvePrimaryButtonState(): HomePrimaryButtonState {
    return HomeConnectionUiPolicy.resolvePrimaryButton(
      this.connectionState,
      this.effectiveTotalProfileCount(),
      this.isPhysicalOnline,
      this.isBusy
    );
  }

  private buttonRingColor(): string {
    return ClientFormatters.stateAccentColor(this.connectionState, this.themeMode);
  }

  private buttonFillColor(): string {
    const p: ThemePalette = this.palette();
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.activeBlueBg;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return p.connectingBg;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorBg;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnBg;
    }
    return p.bgCard;
  }

  private powerIconTint(): string {
    const p: ThemePalette = this.palette();
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.primaryBlue;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorRed;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnAmber;
    }
    return p.glowBlue;
  }

  private buttonSubtitle(): string {
    return this.resolvePrimaryButtonState().subtitleText;
  }

  build() {
    Column() {
      // Brand Top Header
      Row() {
        Row({ space: 10 }) {
          Image($r('app.media.startIcon'))
            .width(34)
            .height(34)
            .objectFit(ImageFit.Contain)
            .alt($r('app.media.ic_app_generic'))
          Column({ space: 2 }) {
            Text('LinkFlow')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('安全网络连接管理')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)

        Row() {
          Image($r('app.media.ic_more_vert'))
            .width(20)
            .height(20)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textSecondary)
        }
        .width(38)
        .height(38)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.showQuickMenu ? this.palette().bgElevated : Color.Transparent)
        .borderRadius(19)
        .onClick(() => {
          this.showQuickMenu = !this.showQuickMenu;
        })
      }
      .width('100%')
      .padding({ left: 18, right: 14, top: 14, bottom: 10 })

      if (this.showQuickMenu) {
        Row({ space: 8 }) {
          Button('流量统计')
            .height(32)
            .fontSize(12)
            .fontColor(this.palette().textPrimary)
            .backgroundColor(this.palette().bgElevated)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(8)
            .layoutWeight(1)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenTrafficStats();
            })
          Button('诊断日志')
            .height(32)
            .fontSize(12)
            .fontColor(this.palette().textPrimary)
            .backgroundColor(this.palette().bgElevated)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(8)
            .layoutWeight(1)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenDiagnostics();
            })
          Button('添加配置')
            .height(32)
            .fontSize(12)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().activeBlueBg)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(8)
            .layoutWeight(1)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenAddProfile();
            })
        }
        .width('100%')
        .padding({ left: 18, right: 18, bottom: 8 })
      }

      Scroll() {
        Column({ space: 14 }) {
          // Offline physical network alert
          if (!this.isPhysicalOnline) {
            Row({ space: 8 }) {
              Text('●')
                .fontSize(12)
                .fontColor(this.palette().warnAmber)
              Text('当前设备无物理网络连接，已暂停无效重试，待联网后自动恢复。')
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
                .layoutWeight(1)
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.palette().warnBg)
            .border({ width: 1, color: this.palette().warnBorder })
            .borderRadius(12)
          }

          // Actionable feedback banner (auth denied / cancel / fail / scope confirmation / revoke)
          if (this.feedbackMessage.length > 0) {
            Column({ space: 8 }) {
              Row() {
                Text(this.feedbackIsError ? '连接提示' : '状态反馈')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.feedbackIsError ? this.palette().errorRed : this.palette().glowBlue)
                  .layoutWeight(1)
                Text('关闭')
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
                  .onClick(() => {
                    this.onDismissFeedback();
                  })
              }
              .width('100%')

              Text(this.feedbackMessage)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
                .width('100%')

              if (this.feedbackActionLabel.length > 0) {
                Button(this.feedbackActionLabel)
                  .height(34)
                  .fontSize(12)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(8)
                  .onClick(() => {
                    this.onFeedbackAction();
                  })
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.feedbackIsError ? this.palette().errorBg : this.palette().activeBlueBg)
            .border({ width: 1, color: this.feedbackIsError ? this.palette().errorBorder : this.palette().primaryBlue })
            .borderRadius(12)
          }

          // Central Big Circular Connect Button
          Column({ space: 12 }) {
            Stack() {
              // Outer ambient halo ring
              Column()
                .width(196)
                .height(196)
                .borderRadius(98)
                .backgroundColor(Color.Transparent)
                .border({
                  width: this.isConnectedOrActive() ? 2 : 1,
                  color: this.isConnectedOrActive() ? this.palette().haloActive : this.palette().haloIdle
                })

              // Core interactive circle button
              Column({ space: 8 }) {
                Image($r('app.media.ic_power_core'))
                  .width(38)
                  .height(38)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.powerIconTint())
                  .opacity(this.isConnectingLike() ? 0.72 : 1.0)
                Text(ClientFormatters.stateDisplayTitle(this.connectionState))
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text(this.buttonSubtitle())
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .width(172)
              .height(172)
              .borderRadius(86)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .backgroundColor(this.buttonFillColor())
              .border({
                width: 3,
                color: this.buttonRingColor()
              })
              .shadow({
                radius: this.isConnectedOrActive() ? 24 : 12,
                color: this.isConnectedOrActive() ? this.palette().shadowActive : this.palette().shadowIdle,
                offsetX: 0,
                offsetY: 0
              })
              .enabled(!this.isBusy)
              .onClick(() => {
                const primary: HomePrimaryButtonState = this.resolvePrimaryButtonState();
                if (primary.action === 'open_add_profile') {
                  this.onOpenAddProfile();
                } else if (primary.action === 'disconnect' || primary.action === 'connect') {
                  this.onToggleConnection();
                }
              })
            }
            .width(196)
            .height(196)
            .alignContent(Alignment.Center)

            // Honest Verification Stage Badge (strictly distinguishes tunnel/core vs verified reachability)
            if (this.connectionState !== ConnectionState.DISCONNECTED) {
              Row({ space: 6 }) {
                Text('●')
                  .fontSize(10)
                  .fontColor(ClientFormatters.verificationStageColor(this.verificationStage, this.themeMode))
                Text(ClientFormatters.verificationStageLabel(this.verificationStage))
                  .fontSize(12)
                  .fontColor(ClientFormatters.verificationStageColor(this.verificationStage, this.themeMode))
              }
              .padding({ left: 12, right: 12, top: 5, bottom: 5 })
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(14)
            }

            // Real Continuous Tunnel Duration (anchored to running Go core session, never UI visible time)
            Row({ space: 8 }) {
              Text('隧道连续时长')
                .fontSize(13)
                .fontColor(this.palette().textMuted)
              Text(this.isConnectedOrActive() && this.connectedDurationMs > 0
                ? ClientFormatters.formatDurationHms(this.connectedDurationMs)
                : '--:--:--')
                .fontSize(15)
                .fontWeight(600)
                .fontColor(this.isConnectedOrActive() ? this.palette().textPrimary : this.palette().textHint)
            }

            if (this.isConnectedOrActive() && this.verificationDetail.length > 0) {
              Text(this.verificationDetail)
                .fontSize(11)
                .fontColor(this.palette().textHint)
                .textAlign(TextAlign.Center)
                .padding({ left: 12, right: 12 })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ top: 6, bottom: 4 })

          // First-Launch Empty State OR Active Profile & Scope Card
          if (!this.hasProfiles && !this.resolvePrimaryButtonState().isActiveSession) {
            Column({ space: 10 }) {
              Text('尚未添加连接配置')
                .fontSize(15)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')
              Text('LinkFlow 不内置任何节点，也不自动读取剪贴板。请导入您自有授权的 VLESS REALITY 链接、离线订阅正文或 HTTPS 订阅地址。')
                .fontSize(12)
                .fontColor(this.palette().textMuted)
                .width('100%')
              Button('+ 添加连接配置')
                .width('100%')
                .height(42)
                .fontSize(14)
                .fontWeight(600)
                .fontColor(this.palette().textOnAccent)
                .backgroundColor(this.palette().buttonBlue)
                .borderRadius(10)
                .onClick(() => {
                  this.onOpenAddProfile();
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
          } else {
            // Active Profile Selector Card
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Column({ space: 4 }) {
                  Text('当前连接配置')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                  Text(this.activeProfileName.length > 0 ? this.activeProfileName : '请选择连接配置')
                    .fontSize(15)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.activeProfileMetaLine.length > 0) {
                    Text(this.activeProfileMetaLine)
                      .fontSize(11)
                      .fontColor(this.palette().textHint)
                  }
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
              .onClick(() => {
                this.onOpenProfilesTab();
              })

              Divider().color(this.palette().borderSubtle).strokeWidth(1)

              Row({ space: 6 }) {
                Text('作用范围')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
                Text(this.splitScopeSummary)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.scopeNeedsConfirmation ? this.palette().warnAmber : this.palette().glowBlue)
                  .layoutWeight(1)
                  .textAlign(TextAlign.End)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Image($r('app.media.ic_chevron_right'))
                  .width(16)
                  .height(16)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().textMuted)
              }
              .width('100%')
              .onClick(() => {
                this.onOpenSplitTab();
              })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
          }

          // 2-Column Real Rx / Tx Traffic Cards (tapping opens Screen 4 Traffic Stats)
          Row({ space: 12 }) {
            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Image($r('app.media.ic_arrow_down'))
                  .width(15)
                  .height(15)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().primaryBlue)
                Text('接收流量')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
              }
              Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.rxBytes) : '暂无数据')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
              Text(this.hasTrafficData ? ClientFormatters.formatRate(this.rxRateBps) : '待真实转发')
                .fontSize(11)
                .fontColor(this.palette().textHint)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .layoutWeight(1)
            .onClick(() => {
              this.onOpenTrafficStats();
            })

            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Image($r('app.media.ic_arrow_up'))
                  .width(15)
                  .height(15)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().txAccent)
                Text('发送流量')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
              }
              Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.txBytes) : '暂无数据')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
              Text(this.hasTrafficData ? ClientFormatters.formatRate(this.txRateBps) : '待真实转发')
                .fontSize(11)
                .fontColor(this.palette().textHint)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .layoutWeight(1)
            .onClick(() => {
              this.onOpenTrafficStats();
            })
          }
          .width('100%')

          // Quick Low-Power Mode Switch Card (matching design bottom card)
          Row() {
            Column({ space: 3 }) {
              Text('低功耗模式')
                .fontSize(14)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
              Text('降低后台活跃度，延长续航')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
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
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // Optional manual reachability verification entry when connected (never auto-polls in idle)
          if (this.isConnectedOrActive()) {
            Row({ space: 10 }) {
              Button('按需校验通道连通性')
                .height(36)
                .fontSize(12)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().primaryBlue })
                .borderRadius(10)
                .layoutWeight(1)
                .onClick(() => {
                  this.onVerifyReachability();
                })
              Button('查看流量趋势')
                .height(36)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
                .backgroundColor(this.palette().bgCard)
                .border({ width: 1, color: this.palette().borderSubtle })
                .borderRadius(10)
                .layoutWeight(1)
                .onClick(() => {
                  this.onOpenTrafficStats();
                })
            }
            .width('100%')
          }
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
