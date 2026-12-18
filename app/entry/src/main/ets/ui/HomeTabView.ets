import { ConnectionState } from '../common/ProbeModels';
import type { ScopeSyncStatus } from '../core/ActiveScopeReceiptTracker';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';
import { HomeConnectionUiPolicy } from '../core/HomeConnectionUiPolicy';
import type { HomePrimaryButtonState } from '../core/HomeConnectionUiPolicy';
import type { StoredProfileMeta } from '../core/ProfileStore';
import type { PendingChangePreview, PlainSplitSummary } from '../core/SplitPlainLanguagePresenter';
import { ClientFormatters, ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct HomeTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop connectionState: ConnectionState = ConnectionState.DISCONNECTED;
  @Prop isVerifyingConnection: boolean = false;
  @Prop verifyingConnectionDetail: string = '';
  @Prop verificationStage: ConnectionVerificationStage = 'DISCONNECTED';
  @Prop feedbackMessage: string = '';
  @Prop feedbackIsError: boolean = false;
  @Prop feedbackActionLabel: string = '';
  @Prop hasProfiles: boolean = false;
  @Prop totalProfileCount: number = 0;
  @Prop selectedProfileId: string = '';
  @Prop activeProfileName: string = '';
  @Prop activeProfileMetaLine: string = '';
  @Prop quickSwitchProfiles: Array<StoredProfileMeta> = [];
  @Prop isSwitchingProfile: boolean = false;
  @Prop splitScopeSummary: string = '只管华为浏览器 · 自动选择';
  @Prop scopeSyncStatus: ScopeSyncStatus = {
    isSessionActive: false,
    hasReceipt: false,
    hasPendingChanges: false,
    activeSummaryText: '未连接（下次连接生效）',
    draftSummaryText: '只管华为浏览器 · 自动选择',
    activeFingerprint: '',
    draftFingerprint: '',
    canReconnectApply: false,
    canRevertDraft: false,
    pendingStatusBadgeZh: '下次连接生效'
  };
  @Prop activePlainSummary: PlainSplitSummary = {
    headline: '自动选择（推荐）',
    compactTag: '只管华为浏览器 · 自动选择',
    managedAppsLine: '连接后只管华为浏览器，其他 App 照常上网。',
    routingBehaviorLine: '国内网站直接打开，其他网站用 VPN。',
    explanation: '连接后只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。',
    lifecycleBadge: '下次连接生效',
    isPureConservativeDefault: true,
    isUnverifiable: false
  };
  @Prop draftPlainSummary: PlainSplitSummary = {
    headline: '自动选择（推荐）',
    compactTag: '只管华为浏览器 · 自动选择',
    managedAppsLine: '连接后只管华为浏览器，其他 App 照常上网。',
    routingBehaviorLine: '国内网站直接打开，其他网站用 VPN。',
    explanation: '连接后只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。',
    lifecycleBadge: '下次连接生效',
    isPureConservativeDefault: true,
    isUnverifiable: false
  };
  @Prop pendingChangePreview: PendingChangePreview = {
    hasPendingChanges: false,
    previousStateLine: '',
    nextImpactLine: '',
    diffBullets: [],
    canReconnectApply: false,
    canRevertDraft: false
  };
  @Prop scopeNeedsConfirmation: boolean = false;
  @Prop isReconnectingApply: boolean = false;
  @Prop connectedDurationMs: number = 0;
  @Prop hasTrafficData: boolean = false;
  @Prop rxBytes: number = 0;
  @Prop txBytes: number = 0;
  @Prop rxRateBps: number = 0;
  @Prop txRateBps: number = 0;
  @Prop lowPowerModeEnabled: boolean = true;
  @Prop isPhysicalOnline: boolean = true;
  @Prop isBusy: boolean = false;
  @Prop isStoppingBusy: boolean = false;

  onToggleConnection: () => void = () => {};
  onOpenAddProfile: () => void = () => {};
  onOpenProfilesTab: () => void = () => {};
  onQuickSwitchProfile: (profileId: string) => void = () => {};
  onOpenSplitTab: () => void = () => {};
  onReconnectApplyChanges: () => void = () => {};
  onRevertPendingDraft: () => void = () => {};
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
    return !this.isVerifyingConnection && this.connectionState === ConnectionState.CONNECTED;
  }

  private isConnectingLike(): boolean {
    return this.isVerifyingConnection ||
      this.connectionState === ConnectionState.CONNECTING ||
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
      this.isBusy,
      this.isStoppingBusy,
      this.isVerifyingConnection
    );
  }

  private buttonRingColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.DISCONNECTED) {
      return p.borderSubtle;
    }
    return ClientFormatters.stateAccentColor(this.connectionState, this.themeMode);
  }

  private orbStartColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.connectingBg;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.heroGradStart;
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
    return p.heroIdleStart;
  }

  private orbEndColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.activeBlueBg;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.heroGradEnd;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return p.activeBlueBg;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorBg;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnBg;
    }
    return p.heroIdleEnd;
  }

  private powerIconTint(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.textOnAccent;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorRed;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnAmber;
    }
    return p.primaryBlue;
  }

  private orbTitleColor(): string {
    const p: ThemePalette = this.palette();
    return this.isConnectedOrActive() ? p.textOnAccent : p.textPrimary;
  }

  private orbSubtitleColor(): string {
    const p: ThemePalette = this.palette();
    return this.isConnectedOrActive() ? p.textOnAccent : p.textMuted;
  }

  /**
   * Produces ONE authoritative, honest user-facing status summary matching ConnectionState & verificationStage.
   * Never reports "正在建立" while DISCONNECTING, never reports "业务可用" before verification,
   * never reports "断流" when ACTION_REQUIRED (auth denied / scope unconfirmed), and never leaks raw technical tags.
   */
  private resolveAuthoritativeStatusSummary(): string {
    if (this.isVerifyingConnection) {
      return this.verifyingConnectionDetail.length > 0
        ? this.verifyingConnectionDetail
        : '正在核对系统连接状态，请稍候…';
    }
    if (this.connectionState === ConnectionState.DISCONNECTED) {
      return this.effectiveTotalProfileCount() > 0 ? '已就绪 · 点击上方按钮一键建立安全连接' : '请先添加您的已授权节点配置';
    }
    if (this.connectionState === ConnectionState.DISCONNECTING) {
      return '正在断开连接并清理隧道，请稍候';
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return '正在建立 VPN 连接，可随时点击取消';
    }
    if (this.connectionState === ConnectionState.RETRYING) {
      return this.isPhysicalOnline
        ? '网络已恢复，正在自动重新连接'
        : '当前无网络连接，已暂停重试等待恢复';
    }
    if (this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return '需要完成系统 VPN 授权或确认分流范围（并非断流）';
    }
    if (this.connectionState === ConnectionState.FAILED) {
      return '连接未建立或已停止重试，请检查网络或配置后重试';
    }
    // CONNECTED: strictly distinguish saved vs active rule vs verified internet reachability
    if (this.verificationStage === 'VERIFIED_USABLE') {
      return '已连接，且已确认可以正常联网';
    }
    if (this.verificationStage === 'VERIFYING') {
      return '已连接，正在确认网页是否能正常打开…';
    }
    if (this.verificationStage === 'IDLE_NO_TRAFFIC') {
      return '已连接，当前空闲暂无业务流量';
    }
    if (this.verificationStage === 'CONFIRMED_STALLED') {
      return '检测到网络异常，正在自动尝试恢复';
    }
    return this.scopeSyncStatus.hasReceipt
      ? '已连接（分流设置已生效，暂未确认网页是否能正常打开）'
      : '已连接，正在同步分流状态（暂未确认网页是否能正常打开）';
  }

  private resolveAuthoritativeStatusColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.DISCONNECTED) {
      return p.textMuted;
    }
    if (this.connectionState === ConnectionState.DISCONNECTING || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.warnAmber;
    }
    if (this.connectionState === ConnectionState.FAILED || this.verificationStage === 'CONFIRMED_STALLED') {
      return p.errorRed;
    }
    if (this.connectionState === ConnectionState.CONNECTED && this.verificationStage === 'VERIFIED_USABLE') {
      return p.successGreen;
    }
    return p.glowBlue;
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        // Refined Top Brand Header (airy balance while keeping primary orb above the fold)
        Row({ space: 10 }) {
          Row({ space: 10 }) {
            Image($r('app.media.startIcon'))
              .width(34)
              .height(34)
              .borderRadius(9)
              .objectFit(ImageFit.Contain)
              .alt($r('app.media.ic_app_generic'))

            Column({ space: 1 }) {
              Text('LinkFlow')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
                .lineHeight(23)
              Text('安全网络连接')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .lineHeight(14)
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
          .width(ThemeMetrics.TOUCH_MIN)
          .height(ThemeMetrics.TOUCH_MIN)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.showQuickMenu ? this.palette().bgCard : Color.Transparent)
          .border({
            width: this.showQuickMenu ? 1 : 0,
            color: this.palette().borderHairline
          })
          .borderRadius(22)
          .accessibilityText(this.showQuickMenu ? '关闭快捷菜单' : '打开快捷菜单')
          .onClick(() => {
            this.showQuickMenu = !this.showQuickMenu;
          })
        }
        .width('100%')
        .padding({ left: ThemeMetrics.PAGE_H, right: 12, top: 8, bottom: 4 })

        Scroll() {
          Column({ space: ThemeMetrics.SECTION_GAP }) {
            // 1. Signature Multi-Ring Tech-Blue Power Orb (alerts & menus NEVER shift this centerpiece!)
            Column({ space: 12 }) {
              Stack() {
                // Outermost atmospheric glow ring
                Column()
                  .width(208)
                  .height(208)
                  .borderRadius(104)
                  .backgroundColor(this.isConnectedOrActive() ? this.palette().heroOuterGlow : Color.Transparent)
                  .border({
                    width: this.isConnectedOrActive() ? 1 : 0.5,
                    color: this.isConnectedOrActive() ? this.palette().haloActive : this.palette().haloIdle
                  })

                // Middle precision halo ring
                Column()
                  .width(186)
                  .height(186)
                  .borderRadius(93)
                  .backgroundColor(Color.Transparent)
                  .border({
                    width: this.isConnectedOrActive() ? 1.5 : 1,
                    color: this.isConnectedOrActive() ? this.palette().heroMidGlow : this.palette().borderHairline
                  })

                // Core interactive orb with smooth directional gradient
                Column({ space: 5 }) {
                  Image($r('app.media.ic_power_core'))
                    .width(38)
                    .height(38)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.powerIconTint())
                    .opacity(this.isConnectingLike() ? 0.72 : 1.0)
                  Text(ClientFormatters.stateDisplayTitle(this.connectionState, this.isVerifyingConnection))
                    .fontSize(20)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.orbTitleColor())
                    .lineHeight(26)
                  Text(this.resolvePrimaryButtonState().subtitleText)
                    .fontSize(11)
                    .fontColor(this.orbSubtitleColor())
                    .opacity(this.isConnectedOrActive() ? 0.88 : 1.0)
                    .textAlign(TextAlign.Center)
                    .lineHeight(15)
                    .maxLines(2)
                    .padding({ left: 12, right: 12 })
                }
                .width(164)
                .height(164)
                .borderRadius(82)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .linearGradient({
                  angle: 145,
                  colors: [[this.orbStartColor(), 0.0], [this.orbEndColor(), 1.0]]
                })
                .border({
                  width: this.isConnectedOrActive() ? 2.5 : 2,
                  color: this.buttonRingColor()
                })
                .shadow({
                  radius: this.isConnectedOrActive() ? 28 : 14,
                  color: this.isConnectedOrActive() ? this.palette().shadowActive : this.palette().shadowIdle,
                  offsetX: 0,
                  offsetY: this.isConnectedOrActive() ? 6 : 4
                })
                .enabled(this.resolvePrimaryButtonState().canTap)
                .accessibilityText(`${ClientFormatters.stateDisplayTitle(this.connectionState, this.isVerifyingConnection)}，${this.resolvePrimaryButtonState().subtitleText}`)
                .accessibilityDescription(this.resolveAuthoritativeStatusSummary())
                .onClick(() => {
                  const primary: HomePrimaryButtonState = this.resolvePrimaryButtonState();
                  if (primary.action === 'open_add_profile') {
                    this.onOpenAddProfile();
                  } else if (primary.action === 'disconnect' || primary.action === 'connect') {
                    this.onToggleConnection();
                  }
                })
              }
              .width(208)
              .height(208)
              .alignContent(Alignment.Center)

              // Single Authoritative Status Capsule (clean status dot + honest status text)
              Row({ space: 7 }) {
                Column()
                  .width(7)
                  .height(7)
                  .borderRadius(4)
                  .backgroundColor(this.resolveAuthoritativeStatusColor())
                Text(this.resolveAuthoritativeStatusSummary())
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.resolveAuthoritativeStatusColor())
                  .lineHeight(17)
                  .textAlign(TextAlign.Center)
              }
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(999)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)

              // Real Continuous Tunnel Duration (anchored to running Go core session, never UI visible time)
              Row({ space: 6 }) {
                Image($r('app.media.ic_clock'))
                  .width(14)
                  .height(14)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.isConnectedOrActive() ? this.palette().glowBlue : this.palette().textHint)
                Text('隧道连续时长')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
                Text(this.isConnectedOrActive() && this.connectedDurationMs > 0
                  ? ClientFormatters.formatDurationHms(this.connectedDurationMs)
                  : '--:--:--')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.isConnectedOrActive() ? this.palette().textPrimary : this.palette().textHint)
              }
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ top: 4, bottom: 2 })

            // 2. Non-Shifting Contextual Alerts (placed cleanly BELOW the orb!)
            if (!this.isPhysicalOnline) {
              Row({ space: 10 }) {
                Column()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(this.palette().warnAmber)
                  .margin({ top: 5 })
                Text('当前设备无物理网络连接，已暂停无效重试，待联网后自动恢复。')
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .padding(ThemeMetrics.CARD_PAD_COMPACT)
              .backgroundColor(this.palette().warnBg)
              .border({ width: 1, color: this.palette().warnBorder })
              .borderRadius(ThemeMetrics.INNER_RADIUS)
            }

            if (this.feedbackMessage.length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text(this.feedbackIsError ? '需要处理' : '状态说明')
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.feedbackIsError ? this.palette().errorRed : this.palette().glowBlue)
                    .layoutWeight(1)
                  Button('关闭')
                    .constraintSize({ minHeight: 36 })
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .backgroundColor(Color.Transparent)
                    .accessibilityText('关闭状态提示')
                    .onClick(() => {
                      this.onDismissFeedback();
                    })
                }
                .width('100%')

                Text(this.feedbackMessage)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                if (this.feedbackActionLabel.length > 0) {
                  Button(this.feedbackActionLabel)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().buttonBlue)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .onClick(() => {
                      this.onFeedbackAction();
                    })
                }
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD_COMPACT)
              .backgroundColor(this.feedbackIsError ? this.palette().errorBg : this.palette().activeBlueBg)
              .border({ width: 1, color: this.feedbackIsError ? this.palette().errorBorder : this.palette().primaryBlue })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
            }

            // 3. First-Launch Empty State OR Elevated Config + Quick Switch + Active-vs-Draft Scope Card
            if (!this.hasProfiles && !this.resolvePrimaryButtonState().isActiveSession) {
              Column({ space: 12 }) {
                Row({ space: 12 }) {
                  Row() {
                    Image($r('app.media.ic_layers_node'))
                      .width(20)
                      .height(20)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                  }
                  .width(ThemeMetrics.ICON_WELL)
                  .height(ThemeMetrics.ICON_WELL)
                  .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellBlueBg)

                  Column({ space: 2 }) {
                    Text('尚未添加连接配置')
                      .fontSize(15)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text('支持粘贴、订阅链接或二维码快速导入')
                      .fontSize(12)
                      .fontColor(this.palette().textMuted)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')

                Text('LinkFlow 不内置任何节点，也不自动读取剪贴板。请导入您自有授权的节点链接、离线订阅正文或 HTTPS 订阅地址。')
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textMuted)
                  .width('100%')

                Button('+ 添加连接配置')
                  .width('100%')
                  .constraintSize({ minHeight: 46 })
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(ThemeMetrics.INNER_RADIUS)
                  .onClick(() => {
                    this.onOpenAddProfile();
                  })
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            } else {
              Column({ space: 12 }) {
                // Active Profile Row with left tinted icon well
                Row({ space: 12 }) {
                  Row() {
                    Image($r('app.media.ic_layers_node'))
                      .width(20)
                      .height(20)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                  }
                  .width(ThemeMetrics.ICON_WELL)
                  .height(ThemeMetrics.ICON_WELL)
                  .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellBlueBg)

                  Column({ space: 2 }) {
                    Text('当前连接配置')
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                    Text(this.activeProfileName.length > 0 ? this.activeProfileName : '请选择连接配置')
                      .fontSize(15)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                      .lineHeight(20)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.activeProfileMetaLine.length > 0) {
                      Text(this.activeProfileMetaLine)
                        .fontSize(11)
                        .fontColor(this.palette().textHint)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Image($r('app.media.ic_chevron_right'))
                    .width(18)
                    .height(18)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().textHint)
                }
                .width('100%')
                .constraintSize({ minHeight: 48 })
                .alignItems(VerticalAlign.Center)
                .accessibilityText(`当前配置 ${this.activeProfileName}，点击管理全部配置`)
                .onClick(() => {
                  this.onOpenProfilesTab();
                })

                // Quick Node Switcher (Recent & Favorite nodes right on Home config card)
                if (this.quickSwitchProfiles.length > 1) {
                  Column({ space: 6 }) {
                    Text(this.isSwitchingProfile ? '正在安全切换节点…' : '快捷切换（收藏 / 最近）')
                      .fontSize(11)
                      .fontColor(this.palette().textHint)
                      .width('100%')

                    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                      ForEach(this.quickSwitchProfiles, (node: StoredProfileMeta) => {
                        Button(`${node.isFavorite === true ? '★ ' : ''}${node.name}`)
                          .constraintSize({ minHeight: 36, maxWidth: '48%' })
                          .fontSize(11)
                          .fontWeight(node.profileId === this.selectedProfileId ? 600 : FontWeight.Normal)
                          .fontColor(node.profileId === this.selectedProfileId
                            ? this.palette().textOnAccent
                            : this.palette().textSecondary)
                          .backgroundColor(node.profileId === this.selectedProfileId
                            ? this.palette().buttonBlue
                            : this.palette().bgCardSubtle)
                          .border({
                            width: node.profileId === this.selectedProfileId ? 0 : 1,
                            color: this.palette().borderHairline
                          })
                          .borderRadius(18)
                          .margin({ right: 6, bottom: 6 })
                          .enabled(!this.isSwitchingProfile && node.profileId !== this.selectedProfileId)
                          .accessibilityText(`快捷切换至节点 ${node.name}`)
                          .onClick(() => {
                            this.onQuickSwitchProfile(node.profileId);
                          })
                      }, (node: StoredProfileMeta) => `${node.profileId}_${node.isFavorite === true}_${node.profileId === this.selectedProfileId}`)
                    }
                    .width('100%')
                  }
                  .width('100%')
                }

                Divider().color(this.palette().dividerColor).strokeWidth(0.5)

                // Active-vs-Draft Split Scope Display (100% consistent plain language with SplitTunnelTabView)
                Column({ space: 8 }) {
                  Row({ space: 12 }) {
                    Row() {
                      Image($r('app.media.ic_tab_split'))
                        .width(19)
                        .height(19)
                        .objectFit(ImageFit.Contain)
                        .fillColor(this.scopeNeedsConfirmation ? this.palette().warnAmber : this.palette().txAccent)
                    }
                    .width(ThemeMetrics.ICON_WELL)
                    .height(ThemeMetrics.ICON_WELL)
                    .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                    .justifyContent(FlexAlign.Center)
                    .alignItems(VerticalAlign.Center)
                    .backgroundColor(this.scopeNeedsConfirmation
                      ? this.palette().iconWellAmberBg
                      : this.palette().iconWellPurpleBg)

                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(this.isConnectedOrActive()
                          ? (this.scopeSyncStatus.hasReceipt ? '当前分流（正在生效）' : '当前分流（暂无法核实）')
                          : (this.scopeNeedsConfirmation
                            ? '分流设置（待确认范围）'
                            : (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED
                              ? '分流设置（连接未成功）'
                              : (this.isConnectingLike()
                                ? '分流设置（连接未完成）'
                                : '分流设置（下次连接生效）'))))
                          .fontSize(11)
                          .fontColor(this.palette().textMuted)
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.isConnectedOrActive()
                          ? this.activePlainSummary.headline
                          : this.draftPlainSummary.headline)
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(this.scopeNeedsConfirmation ? this.palette().warnAmber : this.palette().glowBlue)
                          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                          .backgroundColor(this.scopeNeedsConfirmation
                            ? this.palette().warnBg
                            : this.palette().activeBlueBg)
                          .borderRadius(999)
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      Text(this.isConnectedOrActive()
                        ? this.activePlainSummary.explanation
                        : this.draftPlainSummary.explanation)
                        .fontSize(12)
                        .lineHeight(18)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')
                        .maxLines(3)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    Image($r('app.media.ic_chevron_right'))
                      .width(18)
                      .height(18)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().textHint)
                  }
                  .width('100%')
                  .constraintSize({ minHeight: 48 })
                  .alignItems(VerticalAlign.Center)
                  .accessibilityText('查看或更改分流设置')
                  .onClick(() => {
                    this.onOpenSplitTab();
                  })

                  if (this.pendingChangePreview.hasPendingChanges) {
                    Column({ space: 8 }) {
                      Text(`原状态：${this.pendingChangePreview.previousStateLine}`)
                        .fontSize(11)
                        .lineHeight(17)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')
                      Text(`改后影响：${this.pendingChangePreview.nextImpactLine}`)
                        .fontSize(11)
                        .lineHeight(17)
                        .fontWeight(600)
                        .fontColor(this.palette().warnAmber)
                        .width('100%')
                      Row({ space: 8 }) {
                        Button(this.isReconnectingApply ? '正在重新连接…' : '重新连接并生效')
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(12)
                          .fontWeight(600)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().buttonBlue)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .layoutWeight(1)
                          .enabled(this.pendingChangePreview.canReconnectApply && !this.isReconnectingApply)
                          .onClick(() => {
                            this.onReconnectApplyChanges();
                          })
                        if (this.pendingChangePreview.canRevertDraft) {
                          Button('撤销修改')
                            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                            .fontSize(12)
                            .fontColor(this.palette().textSecondary)
                            .backgroundColor(this.palette().bgCard)
                            .border({ width: 1, color: this.palette().borderSubtle })
                            .borderRadius(ThemeMetrics.PILL_RADIUS)
                            .onClick(() => {
                              this.onRevertPendingDraft();
                            })
                        }
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(12)
                    .backgroundColor(this.palette().warnBg)
                    .border({ width: 1, color: this.palette().warnBorder })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                  }
                }
                .width('100%')
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            }

            // 4. Real Rx / Tx Traffic Card — SOLE Traffic Stats Entry on Home!
            Column({ space: 12 }) {
              Row() {
                Text('实时收发与流量统计')
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Row({ space: 3 }) {
                  Text('查看日周统计')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.palette().glowBlue)
                  Image($r('app.media.ic_chevron_right'))
                    .width(14)
                    .height(14)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().glowBlue)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                // RX Sub-tile
                Row({ space: 10 }) {
                  Row() {
                    Image($r('app.media.ic_arrow_down'))
                      .width(16)
                      .height(16)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                  }
                  .width(34)
                  .height(34)
                  .borderRadius(17)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellBlueBg)

                  Column({ space: 2 }) {
                    Text('接收流量')
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                    Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.rxBytes) : '暂无数据')
                      .fontSize(17)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.hasTrafficData ? ClientFormatters.formatRate(this.rxRateBps) : '待真实转发')
                      .fontSize(10)
                      .fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .alignItems(VerticalAlign.Center)
                .layoutWeight(1)

                // TX Sub-tile
                Row({ space: 10 }) {
                  Row() {
                    Image($r('app.media.ic_arrow_up'))
                      .width(16)
                      .height(16)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().txAccent)
                  }
                  .width(34)
                  .height(34)
                  .borderRadius(17)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellPurpleBg)

                  Column({ space: 2 }) {
                    Text('发送流量')
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                    Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.txBytes) : '暂无数据')
                      .fontSize(17)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.hasTrafficData ? ClientFormatters.formatRate(this.txRateBps) : '待真实转发')
                      .fontSize(10)
                      .fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .alignItems(VerticalAlign.Center)
                .layoutWeight(1)
              }
              .width('100%')
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            .accessibilityText('实时流量统计卡片，点击进入按日按周流量统计详情')
            .onClick(() => {
              this.onOpenTrafficStats();
            })

            // 5. Quick Low-Power Mode Switch Card (with green eco-leaf icon well matching design)
            Row({ space: 12 }) {
              Row() {
                Image($r('app.media.ic_eco_leaf'))
                  .width(20)
                  .height(20)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().successGreen)
              }
              .width(ThemeMetrics.ICON_WELL)
              .height(ThemeMetrics.ICON_WELL)
              .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .backgroundColor(this.palette().iconWellGreenBg)

              Column({ space: 2 }) {
                Text('低功耗模式')
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text('降低后台活跃度，延长续航')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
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
            .constraintSize({ minHeight: 64 })
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // 6. Optional on-demand reachability verification when connected (never auto-polls in idle)
            if (this.isConnectedOrActive()) {
              Button('按需校验通道连通性')
                .width('100%')
                .constraintSize({ minHeight: 46 })
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().primaryBlue })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .accessibilityText('按需执行一次非缓存通道连通性校验')
                .onClick(() => {
                  this.onVerifyReachability();
                })
            }
          }
          .width('100%')
          .padding({ left: ThemeMetrics.PAGE_H, right: ThemeMetrics.PAGE_H, bottom: ThemeMetrics.SCROLL_BOTTOM })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')

      // Floating Quick Menu Overlay (positioned in Stack so it NEVER shifts the circular connect orb!)
      if (this.showQuickMenu) {
        Column({ space: 6 }) {
          Row({ space: 10 }) {
            Image($r('app.media.ic_activity_pulse'))
              .width(17)
              .height(17)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().textSecondary)
            Text('诊断日志')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.palette().textPrimary)
          }
          .width(148)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .padding({ left: 12, right: 12 })
          .backgroundColor(this.palette().bgCardSubtle)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .alignItems(VerticalAlign.Center)
          .accessibilityText('打开诊断日志')
          .onClick(() => {
            this.showQuickMenu = false;
            this.onOpenDiagnostics();
          })

          Row({ space: 10 }) {
            Image($r('app.media.ic_layers_node'))
              .width(17)
              .height(17)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().glowBlue)
            Text('添加配置')
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.palette().glowBlue)
          }
          .width(148)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .padding({ left: 12, right: 12 })
          .backgroundColor(this.palette().activeBlueBg)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .alignItems(VerticalAlign.Center)
          .accessibilityText('添加连接配置')
          .onClick(() => {
            this.showQuickMenu = false;
            this.onOpenAddProfile();
          })
        }
        .padding(8)
        .margin({ top: 56, right: 14 })
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(16)
        .shadow({ radius: 20, color: this.palette().shadowIdle, offsetX: 0, offsetY: 6 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
