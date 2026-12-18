import { ConnectionState } from '../common/ProbeModels';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';
import { HomeConnectionUiPolicy } from '../core/HomeConnectionUiPolicy';
import type { HomePrimaryButtonState } from '../core/HomeConnectionUiPolicy';
import { ClientFormatters, ThemeColors } from './ThemeTokens';

@Component
export struct HomeTabView {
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
    return ClientFormatters.stateAccentColor(this.connectionState);
  }

  private buttonFillColor(): string {
    if (this.connectionState === ConnectionState.CONNECTED) {
      return ThemeColors.ACTIVE_BLUE_BG;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return '#11223B';
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return ThemeColors.ERROR_BG;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return ThemeColors.WARN_BG;
    }
    return ThemeColors.BG_CARD;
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
          Column({ space: 2 }) {
            Text('LinkFlow')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeColors.TEXT_PRIMARY)
            Text('安全网络连接管理')
              .fontSize(11)
              .fontColor(ThemeColors.TEXT_MUTED)
          }
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)

        Button('⋮')
          .width(38)
          .height(38)
          .fontSize(20)
          .fontColor(ThemeColors.TEXT_SECONDARY)
          .backgroundColor(this.showQuickMenu ? ThemeColors.BG_ELEVATED : Color.Transparent)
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
            .fontColor(ThemeColors.TEXT_PRIMARY)
            .backgroundColor(ThemeColors.BG_ELEVATED)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(8)
            .layoutWeight(1)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenTrafficStats();
            })
          Button('诊断日志')
            .height(32)
            .fontSize(12)
            .fontColor(ThemeColors.TEXT_PRIMARY)
            .backgroundColor(ThemeColors.BG_ELEVATED)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(8)
            .layoutWeight(1)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenDiagnostics();
            })
          Button('添加配置')
            .height(32)
            .fontSize(12)
            .fontColor(ThemeColors.GLOW_BLUE)
            .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
            .border({ width: 1, color: ThemeColors.PRIMARY_BLUE })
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
                .fontColor(ThemeColors.WARN_AMBER)
              Text('当前设备无物理网络连接，已暂停无效重试，待联网后自动恢复。')
                .fontSize(12)
                .fontColor(ThemeColors.TEXT_SECONDARY)
                .layoutWeight(1)
            }
            .width('100%')
            .padding(12)
            .backgroundColor(ThemeColors.WARN_BG)
            .border({ width: 1, color: '#614212' })
            .borderRadius(12)
          }

          // Actionable feedback banner (auth denied / cancel / fail / scope confirmation / revoke)
          if (this.feedbackMessage.length > 0) {
            Column({ space: 8 }) {
              Row() {
                Text(this.feedbackIsError ? '连接提示' : '状态反馈')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.feedbackIsError ? ThemeColors.ERROR_RED : ThemeColors.GLOW_BLUE)
                  .layoutWeight(1)
                Text('关闭')
                  .fontSize(11)
                  .fontColor(ThemeColors.TEXT_MUTED)
                  .onClick(() => {
                    this.onDismissFeedback();
                  })
              }
              .width('100%')

              Text(this.feedbackMessage)
                .fontSize(12)
                .fontColor(ThemeColors.TEXT_SECONDARY)
                .width('100%')

              if (this.feedbackActionLabel.length > 0) {
                Button(this.feedbackActionLabel)
                  .height(34)
                  .fontSize(12)
                  .fontColor(ThemeColors.TEXT_PRIMARY)
                  .backgroundColor(ThemeColors.BUTTON_BLUE)
                  .borderRadius(8)
                  .onClick(() => {
                    this.onFeedbackAction();
                  })
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.feedbackIsError ? ThemeColors.ERROR_BG : ThemeColors.ACTIVE_BLUE_BG)
            .border({ width: 1, color: this.feedbackIsError ? '#6E222A' : ThemeColors.PRIMARY_BLUE })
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
                  color: this.isConnectedOrActive() ? '#294DA3FF' : '#1A233044'
                })

              // Core interactive circle button
              Column({ space: 8 }) {
                Text(this.isConnectedOrActive() ? '⏻' : (this.isConnectingLike() ? '◌' : '⏻'))
                  .fontSize(42)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isConnectedOrActive() ? ThemeColors.TEXT_PRIMARY : ThemeColors.GLOW_BLUE)
                Text(ClientFormatters.stateDisplayTitle(this.connectionState))
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(ThemeColors.TEXT_PRIMARY)
                Text(this.buttonSubtitle())
                  .fontSize(11)
                  .fontColor(ThemeColors.TEXT_MUTED)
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
                radius: this.isConnectedOrActive() ? 28 : 14,
                color: this.isConnectedOrActive() ? '#772F80FF' : '#331E6FFF',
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
                  .fontColor(ClientFormatters.verificationStageColor(this.verificationStage))
                Text(ClientFormatters.verificationStageLabel(this.verificationStage))
                  .fontSize(12)
                  .fontColor(ClientFormatters.verificationStageColor(this.verificationStage))
              }
              .padding({ left: 12, right: 12, top: 5, bottom: 5 })
              .backgroundColor(ThemeColors.BG_CARD)
              .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
              .borderRadius(14)
            }

            // Real Connection Duration (never fabricated when disconnected)
            Row({ space: 8 }) {
              Text('连接时长')
                .fontSize(13)
                .fontColor(ThemeColors.TEXT_MUTED)
              Text(this.isConnectedOrActive() && this.connectedDurationMs > 0
                ? ClientFormatters.formatDurationHms(this.connectedDurationMs)
                : '--:--:--')
                .fontSize(15)
                .fontWeight(600)
                .fontColor(this.isConnectedOrActive() ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_HINT)
            }

            if (this.isConnectedOrActive() && this.verificationDetail.length > 0) {
              Text(this.verificationDetail)
                .fontSize(11)
                .fontColor(ThemeColors.TEXT_HINT)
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
                .fontColor(ThemeColors.TEXT_PRIMARY)
                .width('100%')
              Text('LinkFlow 不内置任何节点，也不自动读取剪贴板。请导入您自有授权的 VLESS REALITY 链接、离线订阅正文或 HTTPS 订阅地址。')
                .fontSize(12)
                .fontColor(ThemeColors.TEXT_MUTED)
                .width('100%')
              Button('+ 添加连接配置')
                .width('100%')
                .height(42)
                .fontSize(14)
                .fontWeight(600)
                .fontColor(ThemeColors.TEXT_PRIMARY)
                .backgroundColor(ThemeColors.BUTTON_BLUE)
                .borderRadius(10)
                .onClick(() => {
                  this.onOpenAddProfile();
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)
          } else {
            // Active Profile Selector Card
            Column({ space: 10 }) {
              Row() {
                Column({ space: 4 }) {
                  Text('当前连接配置')
                    .fontSize(11)
                    .fontColor(ThemeColors.TEXT_MUTED)
                  Text(this.activeProfileName.length > 0 ? this.activeProfileName : '请选择连接配置')
                    .fontSize(15)
                    .fontWeight(600)
                    .fontColor(ThemeColors.TEXT_PRIMARY)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.activeProfileMetaLine.length > 0) {
                    Text(this.activeProfileMetaLine)
                      .fontSize(11)
                      .fontColor(ThemeColors.TEXT_HINT)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text('›')
                  .fontSize(22)
                  .fontColor(ThemeColors.TEXT_MUTED)
              }
              .width('100%')
              .onClick(() => {
                this.onOpenProfilesTab();
              })

              Divider().color(ThemeColors.BORDER_SUBTLE).strokeWidth(1)

              Row() {
                Text('作用范围')
                  .fontSize(12)
                  .fontColor(ThemeColors.TEXT_MUTED)
                Text(this.splitScopeSummary)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.scopeNeedsConfirmation ? ThemeColors.WARN_AMBER : ThemeColors.GLOW_BLUE)
                  .layoutWeight(1)
                  .textAlign(TextAlign.End)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(' ›')
                  .fontSize(14)
                  .fontColor(ThemeColors.TEXT_MUTED)
              }
              .width('100%')
              .onClick(() => {
                this.onOpenSplitTab();
              })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)
          }

          // 2-Column Real Rx / Tx Traffic Cards (tapping opens Screen 4 Traffic Stats)
          Row({ space: 12 }) {
            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Text('↓')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(ThemeColors.PRIMARY_BLUE)
                Text('接收流量')
                  .fontSize(12)
                  .fontColor(ThemeColors.TEXT_MUTED)
              }
              Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.rxBytes) : '暂无数据')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.hasTrafficData ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_HINT)
              Text(this.hasTrafficData ? ClientFormatters.formatRate(this.rxRateBps) : '待真实转发')
                .fontSize(11)
                .fontColor(ThemeColors.TEXT_HINT)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)
            .layoutWeight(1)
            .onClick(() => {
              this.onOpenTrafficStats();
            })

            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Text('↑')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#7C8CFF')
                Text('发送流量')
                  .fontSize(12)
                  .fontColor(ThemeColors.TEXT_MUTED)
              }
              Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.txBytes) : '暂无数据')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.hasTrafficData ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_HINT)
              Text(this.hasTrafficData ? ClientFormatters.formatRate(this.txRateBps) : '待真实转发')
                .fontSize(11)
                .fontColor(ThemeColors.TEXT_HINT)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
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
                .fontColor(ThemeColors.TEXT_PRIMARY)
              Text('降低后台活跃度，延长续航')
                .fontSize(11)
                .fontColor(ThemeColors.TEXT_MUTED)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.lowPowerModeEnabled })
              .selectedColor(ThemeColors.PRIMARY_BLUE)
              .onChange((isOn: boolean) => {
                if (isOn !== this.lowPowerModeEnabled) {
                  this.onToggleLowPower(isOn);
                }
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(ThemeColors.BG_CARD)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(14)

          // Optional manual reachability verification entry when connected (never auto-polls in idle)
          if (this.isConnectedOrActive()) {
            Row({ space: 10 }) {
              Button('按需校验通道连通性')
                .height(36)
                .fontSize(12)
                .fontColor(ThemeColors.GLOW_BLUE)
                .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
                .border({ width: 1, color: ThemeColors.PRIMARY_BLUE })
                .borderRadius(10)
                .layoutWeight(1)
                .onClick(() => {
                  this.onVerifyReachability();
                })
              Button('查看流量趋势')
                .height(36)
                .fontSize(12)
                .fontColor(ThemeColors.TEXT_SECONDARY)
                .backgroundColor(ThemeColors.BG_CARD)
                .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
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
    .backgroundColor(ThemeColors.BG_CANVAS)
  }
}
