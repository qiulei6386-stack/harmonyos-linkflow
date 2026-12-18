import { ConnectionState } from '../common/ProbeModels';
import type { ScopeSyncStatus } from '../core/ActiveScopeReceiptTracker';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';
import { HomeConnectionUiPolicy } from '../core/HomeConnectionUiPolicy';
import type { HomePrimaryButtonState } from '../core/HomeConnectionUiPolicy';
import type { StoredProfileMeta } from '../core/ProfileStore';
import type { PendingChangePreview, PlainSplitSummary } from '../core/SplitPlainLanguagePresenter';
import { ClientFormatters, ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct HomeTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop connectionState: ConnectionState = ConnectionState.DISCONNECTED;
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
      this.isBusy,
      this.isStoppingBusy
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

  /**
   * Produces ONE authoritative, honest user-facing status summary matching ConnectionState & verificationStage.
   * Never reports "正在建立" while DISCONNECTING, never reports "业务可用" before verification,
   * never reports "断流" when ACTION_REQUIRED (auth denied / scope unconfirmed), and never leaks raw technical tags.
   */
  private resolveAuthoritativeStatusSummary(): string {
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
        // Compact Top Brand Header (reduced whitespace so primary button sits cleanly above the fold)
        Row() {
          Row({ space: 8 }) {
            Image($r('app.media.startIcon'))
              .width(30)
              .height(30)
              .objectFit(ImageFit.Contain)
              .alt($r('app.media.ic_app_generic'))
            Column({ space: 1 }) {
              Text('LinkFlow')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text('安全网络连接')
                .fontSize(10)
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
          .width(44)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.showQuickMenu ? this.palette().bgElevated : Color.Transparent)
          .borderRadius(22)
          .accessibilityText(this.showQuickMenu ? '关闭快捷菜单' : '打开快捷菜单')
          .onClick(() => {
            this.showQuickMenu = !this.showQuickMenu;
          })
        }
        .width('100%')
        .padding({ left: 16, right: 10, top: 6, bottom: 4 })

        Scroll() {
          Column({ space: 12 }) {
            // 1. Anchored Central Blue Circular Connect Button (alerts & menus NEVER shift this button down!)
            Column({ space: 10 }) {
              Stack() {
                // Outer ambient halo ring
                Column()
                  .width(184)
                  .height(184)
                  .borderRadius(92)
                  .backgroundColor(Color.Transparent)
                  .border({
                    width: this.isConnectedOrActive() ? 2 : 1,
                    color: this.isConnectedOrActive() ? this.palette().haloActive : this.palette().haloIdle
                  })

                // Core interactive circle button
                Column({ space: 6 }) {
                  Image($r('app.media.ic_power_core'))
                    .width(34)
                    .height(34)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.powerIconTint())
                    .opacity(this.isConnectingLike() ? 0.72 : 1.0)
                  Text(ClientFormatters.stateDisplayTitle(this.connectionState))
                    .fontSize(19)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                  Text(this.resolvePrimaryButtonState().subtitleText)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .textAlign(TextAlign.Center)
                    .maxLines(2)
                    .padding({ left: 10, right: 10 })
                }
                .width(162)
                .height(162)
                .borderRadius(81)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .backgroundColor(this.buttonFillColor())
                .border({
                  width: 3,
                  color: this.buttonRingColor()
                })
                .shadow({
                  radius: this.isConnectedOrActive() ? 22 : 10,
                  color: this.isConnectedOrActive() ? this.palette().shadowActive : this.palette().shadowIdle,
                  offsetX: 0,
                  offsetY: 0
                })
                .enabled(this.resolvePrimaryButtonState().canTap)
                .accessibilityText(`${ClientFormatters.stateDisplayTitle(this.connectionState)}，${this.resolvePrimaryButtonState().subtitleText}`)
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
              .width(184)
              .height(184)
              .alignContent(Alignment.Center)

              // Single Authoritative Status Summary (no contradictory second badge, no raw technical IDs)
              Text(this.resolveAuthoritativeStatusSummary())
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.resolveAuthoritativeStatusColor())
                .textAlign(TextAlign.Center)
                .width('100%')
                .padding({ left: 8, right: 8 })

              // Real Continuous Tunnel Duration (anchored to running Go core session, never UI visible time)
              Row({ space: 8 }) {
                Text('隧道连续时长')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
                Text(this.isConnectedOrActive() && this.connectedDurationMs > 0
                  ? ClientFormatters.formatDurationHms(this.connectedDurationMs)
                  : '--:--:--')
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.isConnectedOrActive() ? this.palette().textPrimary : this.palette().textHint)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ top: 2, bottom: 2 })

            // 2. Non-Shifting Contextual Alerts (placed cleanly BELOW the circle button!)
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

            if (this.feedbackMessage.length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text(this.feedbackIsError ? '需要处理' : '状态说明')
                    .fontSize(12)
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
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                if (this.feedbackActionLabel.length > 0) {
                  Button(this.feedbackActionLabel)
                    .constraintSize({ minHeight: 44 })
                    .fontSize(12)
                    .fontWeight(600)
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

            // 3. First-Launch Empty State OR Config + Quick Switch + Active-vs-Draft Scope Card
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
                  .constraintSize({ minHeight: 44 })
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
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(14)
            } else {
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Column({ space: 3 }) {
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
                    .fillColor(this.palette().textMuted)
                }
                .width('100%')
                .constraintSize({ minHeight: 48 })
                .accessibilityText(`当前配置 ${this.activeProfileName}，点击管理全部配置`)
                .onClick(() => {
                  this.onOpenProfilesTab();
                })

                // Quick Node Switcher (Recent & Favorite nodes right on Home config card)
                if (this.quickSwitchProfiles.length > 1) {
                  Column({ space: 6 }) {
                    Text(this.isSwitchingProfile ? '正在安全切换节点…' : '快捷切换（收藏 / 最近）')
                      .fontSize(10)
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
                            : this.palette().bgElevated)
                          .border({
                            width: 1,
                            color: node.profileId === this.selectedProfileId
                              ? this.palette().primaryBlue
                              : this.palette().borderSubtle
                          })
                          .borderRadius(8)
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

                Divider().color(this.palette().borderSubtle).strokeWidth(1)

                // Active-vs-Draft Split Scope Display (100% consistent plain language with SplitTunnelTabView)
                Column({ space: 6 }) {
                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(this.isConnectedOrActive()
                        ? (this.scopeSyncStatus.hasReceipt ? '当前分流（正在生效）' : '当前分流（暂无法核实）')
                        : (this.scopeNeedsConfirmation
                          ? '分流设置（待确认范围 · 还没生效）'
                          : (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED
                            ? '分流设置（连接未成功 · 还没生效）'
                            : (this.isConnectingLike()
                              ? '分流设置（连接未完成 · 暂未生效）'
                              : '分流设置（下次连接生效）'))))
                        .fontSize(12)
                        .fontColor(this.palette().textMuted)
                        .layoutWeight(1)
                      Text(this.isConnectedOrActive()
                        ? this.activePlainSummary.headline
                        : this.draftPlainSummary.headline)
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.scopeNeedsConfirmation ? this.palette().warnAmber : this.palette().glowBlue)
                      Image($r('app.media.ic_chevron_right'))
                        .width(16)
                        .height(16)
                        .objectFit(ImageFit.Contain)
                        .fillColor(this.palette().textMuted)
                    }
                    .width('100%')

                    Text(this.isConnectedOrActive()
                      ? this.activePlainSummary.explanation
                      : this.draftPlainSummary.explanation)
                      .fontSize(11)
                      .fontColor(this.palette().textSecondary)
                      .width('100%')
                      .maxLines(3)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('100%')
                  .constraintSize({ minHeight: 44 })
                  .accessibilityText('查看或更改分流设置')
                  .onClick(() => {
                    this.onOpenSplitTab();
                  })

                  if (this.pendingChangePreview.hasPendingChanges) {
                    Column({ space: 6 }) {
                      Text(`原状态：${this.pendingChangePreview.previousStateLine}`)
                        .fontSize(11)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')
                      Text(`改后影响：${this.pendingChangePreview.nextImpactLine}`)
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().warnAmber)
                        .width('100%')
                      Row({ space: 8 }) {
                        Button(this.isReconnectingApply ? '正在重新连接…' : '重新连接并生效')
                          .constraintSize({ minHeight: 44 })
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().buttonBlue)
                          .borderRadius(8)
                          .layoutWeight(1)
                          .enabled(this.pendingChangePreview.canReconnectApply && !this.isReconnectingApply)
                          .onClick(() => {
                            this.onReconnectApplyChanges();
                          })
                        if (this.pendingChangePreview.canRevertDraft) {
                          Button('撤销修改')
                            .constraintSize({ minHeight: 44 })
                            .fontSize(11)
                            .fontColor(this.palette().textSecondary)
                            .backgroundColor(this.palette().bgElevated)
                            .border({ width: 1, color: this.palette().borderSubtle })
                            .borderRadius(8)
                            .onClick(() => {
                              this.onRevertPendingDraft();
                            })
                        }
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().warnBg)
                    .border({ width: 1, color: this.palette().warnBorder })
                    .borderRadius(10)
                  }
                }
                .width('100%')
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(14)
            }

            // 4. Real Rx / Tx Traffic Card — SOLE Traffic Stats Entry on Home!
            Column({ space: 8 }) {
              Row() {
                Text('实时收发与流量统计')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Text('查看日周统计 ›')
                  .fontSize(11)
                  .fontColor(this.palette().glowBlue)
              }
              .width('100%')

              Row({ space: 12 }) {
                Column({ space: 4 }) {
                  Row({ space: 5 }) {
                    Image($r('app.media.ic_arrow_down'))
                      .width(14)
                      .height(14)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                    Text('接收流量')
                      .fontSize(12)
                      .fontColor(this.palette().textMuted)
                  }
                  Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.rxBytes) : '暂无数据')
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
                  Text(this.hasTrafficData ? ClientFormatters.formatRate(this.rxRateBps) : '待真实转发')
                    .fontSize(11)
                    .fontColor(this.palette().textHint)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Column({ space: 4 }) {
                  Row({ space: 5 }) {
                    Image($r('app.media.ic_arrow_up'))
                      .width(14)
                      .height(14)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().txAccent)
                    Text('发送流量')
                      .fontSize(12)
                      .fontColor(this.palette().textMuted)
                  }
                  Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.txBytes) : '暂无数据')
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
                  Text(this.hasTrafficData ? ClientFormatters.formatRate(this.txRateBps) : '待真实转发')
                    .fontSize(11)
                    .fontColor(this.palette().textHint)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .accessibilityText('实时流量统计卡片，点击进入按日按周流量统计详情')
            .onClick(() => {
              this.onOpenTrafficStats();
            })

            // 5. Quick Low-Power Mode Switch Card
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
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            // 6. Optional on-demand reachability verification when connected (never auto-polls in idle)
            if (this.isConnectedOrActive()) {
              Button('按需校验通道连通性')
                .width('100%')
                .constraintSize({ minHeight: 44 })
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().primaryBlue })
                .borderRadius(10)
                .accessibilityText('按需执行一次非缓存通道连通性校验')
                .onClick(() => {
                  this.onVerifyReachability();
                })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 20 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')

      // Floating Quick Menu Overlay (positioned in Stack so it NEVER shifts the circular connect button!)
      if (this.showQuickMenu) {
        Column({ space: 6 }) {
          Button('诊断日志')
            .width(136)
            .constraintSize({ minHeight: 44 })
            .fontSize(12)
            .fontColor(this.palette().textPrimary)
            .backgroundColor(this.palette().bgElevated)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(8)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenDiagnostics();
            })
          Button('添加配置')
            .width(136)
            .constraintSize({ minHeight: 44 })
            .fontSize(12)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().activeBlueBg)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(8)
            .onClick(() => {
              this.showQuickMenu = false;
              this.onOpenAddProfile();
            })
        }
        .padding(8)
        .margin({ top: 52, right: 14 })
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(12)
        .shadow({ radius: 14, color: this.palette().shadowIdle, offsetX: 0, offsetY: 4 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
