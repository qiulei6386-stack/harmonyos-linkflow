import type { AppThemeMode, AppThemePreference } from '../core/AppSettingsStore';
import type {
  BackupConflictItem,
  BackupMissingNodeBinding,
  BackupRestorePreviewResult
} from '../core/EncryptedBackupService';
import { LocaleManager } from '../core/LocaleManager';
import type { AppLanguagePreference, LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

type ClearConfirmKind = '' | 'traffic' | 'logs' | 'latency';

@Component
export struct SettingsTabView {
  @Prop allowBackgroundRun: boolean = true;
  @Prop lowPowerModeEnabled: boolean = true;
  @Prop autoReconnectOnNetworkSwitch: boolean = true;
  @Prop themePreference: AppThemePreference = 'system';
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop languagePreference: AppLanguagePreference = 'system';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  @Prop serviceStatusText: string = '空闲待命';
  @Prop serviceStatusHealthy: boolean = true;
  @Prop authStatusText: string = '待首次授权';
  @Prop authStatusGranted: boolean = false;
  @Prop powerModeStatusText: string = '正常模式';
  @Prop notificationStatusText: string = '等待连接发布状态卡片';
  @Prop quickSurfaceStatusText: string = '已就绪（桌面卡片/实况窗待真机验证，不可用时自动退回标准通知）';
  @Prop appVersionDisplay: string = '版本未获取';
  @Prop settingsFeedbackText: string = '';
  @Prop isDebugBuild: boolean = false;
  @Prop backupBusy: boolean = false;
  @Prop backupExportSummaryText: string = '';
  @Prop backupStatusText: string = '';
  @Prop backupStatusIsError: boolean = false;
  @Prop backupRestorePreview: BackupRestorePreviewResult | null = null;

  onToggleAllowBackground: (enabled: boolean) => void = () => {};
  onToggleLowPower: (enabled: boolean) => void = () => {};
  onToggleAutoReconnect: (enabled: boolean) => void = () => {};
  onSelectThemePreference: (pref: AppThemePreference) => void = () => {};
  onSelectLanguagePreference: (pref: AppLanguagePreference) => void = () => {};
  onExportBackupToFile: (passphrase: string) => void = () => {};
  onImportBackupFromFile: (passphrase: string) => void = () => {};
  onPreviewEncryptedRestore: (rawJson: string, passphrase: string) => void = () => {};
  onConfirmEncryptedRestore: () => void = () => {};
  onCancelEncryptedRestore: () => void = () => {};
  onOpenDiagnosticsLog: () => void = () => {};
  onExportAndPreviewDiagnostics: () => void = () => {};
  onClearTrafficHistory: () => void = () => {};
  onClearDiagnosticsLogs: () => void = () => {};
  onClearLatencyHistory: () => void = () => {};
  onOpenDebugProbe: () => void = () => {};

  @State private confirmClearKind: ClearConfirmKind = '';
  @State private showPrivacyDetails: boolean = false;
  @State private showLicenseDetails: boolean = false;
  @State private showBackupPanel: boolean = false;
  @State private showPasteRestoreFallback: boolean = false;
  @State private backupPassphraseDraft: string = '';
  @State private restoreInputDraft: string = '';

  aboutToDisappear(): void {
    this.backupPassphraseDraft = '';
    this.restoreInputDraft = '';
  }

  private getBackupConflicts(): Array<BackupConflictItem> {
    return this.backupRestorePreview !== null ? this.backupRestorePreview.conflicts : [];
  }

  private getBackupMissingBindings(): Array<BackupMissingNodeBinding> {
    return this.backupRestorePreview !== null ? this.backupRestorePreview.missingNodeBindings : [];
  }

  private getBackupReentryItems(): Array<string> {
    return this.backupRestorePreview !== null ? this.backupRestorePreview.requiresReentryItems : [];
  }

  private getBackupPreviewSummary(): string {
    return this.backupRestorePreview !== null ? this.backupRestorePreview.summaryZh : '';
  }

  private requiresBackupLocalReconfirm(): boolean {
    return this.backupRestorePreview !== null && this.backupRestorePreview.requiresLocalScopeReconfirmation === true;
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private t(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.locale);
  }

  private themeSummarySubtitle(): string {
    if (this.themePreference === 'system') {
      return `当前跟随系统（已应用${this.themeMode === 'light' ? '白色浅色' : '深色石墨'}），同步状态栏与手势区`;
    }
    return this.themePreference === 'light'
      ? '已固定白色浅色主题，同步状态栏、导航区与全部界面'
      : '已固定深色石墨主题，同步状态栏、导航区与全部界面';
  }

  private languageSummarySubtitle(): string {
    if (this.languagePreference === 'zh-Hant') {
      return '已選擇繁體中文（已同步六介面、通知與桌面卡片；系統語言自動切換待真機核驗）';
    }
    if (this.languagePreference === 'en') {
      return 'English selected (all 6 screens, notifications & widget synced; OS locale change pending device test)';
    }
    if (this.languagePreference === 'zh-Hans') {
      return '已固定简体中文显示，支持简体中文、繁體中文与 English 即时切换';
    }
    return `跟随系统语言（当前解析：${this.locale}），支持简体中文 / 繁體中文 / English 即时切换`;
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
  private buildSectionEyebrow(title: string) {
    Text(title)
      .fontSize(12)
      .fontWeight(600)
      .fontColor(this.palette().textMuted)
      .padding({ left: 6, top: 4, bottom: 2 })
      .width('100%')
  }

  @Builder
  private buildStatusIndicatorDot(dotColor: string, haloBg: string) {
    Row() {
      Column()
        .width(8)
        .height(8)
        .borderRadius(4)
        .backgroundColor(dotColor)
    }
    .width(18)
    .height(18)
    .borderRadius(9)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(haloBg)
  }

  @Builder
  private buildThemeOptionPill(label: string, target: AppThemePreference) {
    Text(label)
      .fontSize(13)
      .fontWeight(this.themePreference === target ? 600 : FontWeight.Normal)
      .fontColor(this.themePreference === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 68 })
      .padding({ left: 8, right: 8 })
      .backgroundColor(this.themePreference === target ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(ThemeMetrics.PILL_RADIUS)
      .layoutWeight(this.layoutMetrics.shouldWrapActionRow ? 0 : 1)
      .animation({ duration: 200, curve: Curve.FastOutSlowIn })
      .accessibilityText(label)
      .onClick(() => {
        if (this.themePreference !== target) {
          this.onSelectThemePreference(target);
        }
      })
  }

  @Builder
  private buildLanguageOptionPill(label: string, target: AppLanguagePreference) {
    Text(label)
      .fontSize(11)
      .fontWeight(this.languagePreference === target ? 600 : FontWeight.Normal)
      .fontColor(this.languagePreference === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 64 })
      .padding({ left: 8, right: 8 })
      .backgroundColor(this.languagePreference === target ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(ThemeMetrics.PILL_RADIUS)
      .layoutWeight(this.layoutMetrics.shouldWrapActionRow ? 0 : 1)
      .animation({ duration: 200, curve: Curve.FastOutSlowIn })
      .accessibilityText(label)
      .onClick(() => {
        if (this.languagePreference !== target) {
          this.onSelectLanguagePreference(target);
        }
      })
  }

  build() {
    Column() {
      // Flagship Header
      Row() {
        Text(this.t().settingsTitle)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP, bottom: 10 })

      Scroll() {
        Column({ space: ThemeMetrics.CARD_GAP }) {
          if (this.settingsFeedbackText.length > 0) {
            Text(this.settingsFeedbackText)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().successGreen)
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().successBg)
              .border({ width: 1, color: this.palette().successGreen })
              .borderRadius(ThemeMetrics.INNER_RADIUS)
          }

          // Section 1: Appearance Theme & Language Selector
          Column({ space: 6 }) {
            this.buildSectionEyebrow(this.t().settingsAppearanceTitle)

            Column({ space: 12 }) {
              Column({ space: 3 }) {
                Text(this.t().settingsAppearanceTitle)
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text(this.themeSummarySubtitle())
                  .fontSize(12)
                  .lineHeight(17)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')

              if (this.layoutMetrics.shouldWrapActionRow) {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                  this.buildThemeOptionPill(this.t().settingsThemeSystem, 'system')
                  this.buildThemeOptionPill(this.t().settingsThemeLight, 'light')
                  this.buildThemeOptionPill(this.t().settingsThemeDark, 'dark')
                }
                .width('100%')
                .padding(4)
                .backgroundColor(this.palette().segmentedTrackBg)
                .borderRadius(14)
              } else {
                Row({ space: 4 }) {
                  this.buildThemeOptionPill(this.t().settingsThemeSystem, 'system')
                  this.buildThemeOptionPill(this.t().settingsThemeLight, 'light')
                  this.buildThemeOptionPill(this.t().settingsThemeDark, 'dark')
                }
                .width('100%')
                .padding(4)
                .backgroundColor(this.palette().segmentedTrackBg)
                .borderRadius(14)
              }

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Column({ space: 3 }) {
                Text(this.t().settingsLanguageTitle)
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text(this.languageSummarySubtitle())
                  .fontSize(12)
                  .lineHeight(17)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')

              if (this.layoutMetrics.shouldWrapActionRow) {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                  this.buildLanguageOptionPill(this.t().languageLabelSystem, 'system')
                  this.buildLanguageOptionPill(this.t().languageLabelZhHans, 'zh-Hans')
                  this.buildLanguageOptionPill(this.t().languageLabelZhHant, 'zh-Hant')
                  this.buildLanguageOptionPill(this.t().languageLabelEn, 'en')
                }
                .width('100%')
                .padding(4)
                .backgroundColor(this.palette().segmentedTrackBg)
                .borderRadius(14)
              } else {
                Row({ space: 4 }) {
                  this.buildLanguageOptionPill(this.t().languageLabelSystem, 'system')
                  this.buildLanguageOptionPill(this.t().languageLabelZhHans, 'zh-Hans')
                  this.buildLanguageOptionPill(this.t().languageLabelZhHant, 'zh-Hant')
                  this.buildLanguageOptionPill(this.t().languageLabelEn, 'en')
                }
                .width('100%')
                .padding(4)
                .backgroundColor(this.palette().segmentedTrackBg)
                .borderRadius(14)
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }
          .width('100%')

          // Section 2: Background & Power Switches (with tinted icon wells & inset hairline dividers)
          Column({ space: 6 }) {
            this.buildSectionEyebrow(this.t().settingsBackgroundPowerTitle)

            Column({ space: 0 }) {
              Row({ space: 12 }) {
                Row() {
                  Image($r('app.media.ic_shield_bg'))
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

                Column({ space: 3 }) {
                  Text('允许后台运行')
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text('在后台维持连接与分流规则（受系统策略限制）；关闭后切至后台将安全断开')
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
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
              .constraintSize({ minHeight: 64 })
              .padding(ThemeMetrics.CARD_PAD)
              .alignItems(VerticalAlign.Center)

              Divider()
                .color(this.palette().dividerColor)
                .strokeWidth(0.5)
                .margin({ left: 64, right: ThemeMetrics.CARD_PAD })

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

                Column({ space: 3 }) {
                  Text('低功耗模式')
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text('降低后台活跃度与内存占用，熄屏空闲自动降档，减少电量消耗')
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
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
              .alignItems(VerticalAlign.Center)

              Divider()
                .color(this.palette().dividerColor)
                .strokeWidth(0.5)
                .margin({ left: 64, right: ThemeMetrics.CARD_PAD })

              Row({ space: 12 }) {
                Row() {
                  Image($r('app.media.ic_refresh_sync'))
                    .width(19)
                    .height(19)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().txAccent)
                }
                .width(ThemeMetrics.ICON_WELL)
                .height(ThemeMetrics.ICON_WELL)
                .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.palette().iconWellPurpleBg)

                Column({ space: 3 }) {
                  Text('网络切换时自动重连')
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text('在 Wi-Fi 与移动数据切换后自动恢复连接，无网络时暂停无效拨号')
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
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
              .constraintSize({ minHeight: 64 })
              .padding(ThemeMetrics.CARD_PAD)
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }
          .width('100%')

          // Section 3: Running Diagnostics Summary Card linking to Screen 6 (Diagnostics Log)
          Column({ space: 6 }) {
            this.buildSectionEyebrow('运行状态')

            Column({ space: 12 }) {
              Row({ space: 10 }) {
                Row() {
                  Image($r('app.media.ic_activity_pulse'))
                    .width(19)
                    .height(19)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().primaryBlue)
                }
                .width(32)
                .height(32)
                .borderRadius(10)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.palette().iconWellBlueBg)

                Text('运行诊断')
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)

                Row({ space: 3 }) {
                  Text('查看日志')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.palette().glowBlue)
                  Image($r('app.media.ic_chevron_right'))
                    .width(15)
                    .height(15)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().glowBlue)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Row({ space: 10 }) {
                this.buildStatusIndicatorDot(
                  this.serviceStatusHealthy ? this.palette().successGreen : this.palette().warnAmber,
                  this.serviceStatusHealthy ? this.palette().iconWellGreenBg : this.palette().iconWellAmberBg
                )
                Text('连接服务')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Text(this.serviceStatusText)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.serviceStatusHealthy ? this.palette().textPrimary : this.palette().warnAmber)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                this.buildStatusIndicatorDot(
                  this.authStatusGranted ? this.palette().successGreen : this.palette().textHint,
                  this.authStatusGranted ? this.palette().iconWellGreenBg : this.palette().bgCardSubtle
                )
                Text('网络权限')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Text(this.authStatusText)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.authStatusGranted ? this.palette().successGreen : this.palette().textMuted)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                this.buildStatusIndicatorDot(this.palette().primaryBlue, this.palette().iconWellBlueBg)
                Text('系统省电状态')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Text(this.powerModeStatusText)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.palette().textPrimary)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                this.buildStatusIndicatorDot(this.palette().txAccent, this.palette().iconWellPurpleBg)
                Text('通知状态卡片')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Text(this.notificationStatusText)
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                this.buildStatusIndicatorDot(this.palette().primaryBlue, this.palette().iconWellBlueBg)
                Column({ space: 2 }) {
                  Text('桌面卡片与实况窗')
                    .fontSize(13)
                    .fontColor(this.palette().textSecondary)
                  Text(this.quickSurfaceStatusText)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            .accessibilityText('运行诊断摘要，点击查看详细脱敏日志')
            .onClick(() => {
              this.onOpenDiagnosticsLog();
            })
          }
          .width('100%')

          // Section 4: Privacy & Data Controls Card (itemized history clearing + redacted export preview)
          Column({ space: 6 }) {
            this.buildSectionEyebrow('隐私与数据')

            Column({ space: 12 }) {
              Row({ space: 10 }) {
                Row() {
                  Image($r('app.media.ic_lock_privacy'))
                    .width(18)
                    .height(18)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().primaryBlue)
                }
                .width(32)
                .height(32)
                .borderRadius(10)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.palette().iconWellBlueBg)

                Text('隐私与数据控制')
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text('节点凭据仅存于系统安全密钥库；绝不自动读取剪贴板、绝不上传已安装应用清单或搜索关键词；订阅更新地址默认不保存。')
                .fontSize(12)
                .lineHeight(18)
                .fontColor(this.palette().textMuted)
                .width('100%')

              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text('隐私说明与权限用途')
                    .fontSize(14)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text('查看数据边界、系统权限用途与隐私政策说明')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showPrivacyDetails ? '收起 ▴' : '查看 ▾')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(999)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)
              .accessibilityText('展开或收起隐私说明与系统权限用途')
              .onClick(() => {
                this.showPrivacyDetails = !this.showPrivacyDetails;
              })

              if (this.showPrivacyDetails) {
                Column({ space: 6 }) {
                  Text('• 联网权限（ohos.permission.INTERNET）：仅用于在您主动开启连接后转发所选应用的网络请求，以及在您点击「读取」时单次拉取订阅。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('• 网络状态权限（ohos.permission.GET_NETWORK_INFO）：仅用于感知 Wi-Fi 与移动网络切换、核对系统 VPN 接口状态，实现断网暂停与复网恢复。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('• 受限公开入口查询：仅按本机声明清单检测常用应用打开入口，不申请全机应用列表权限，不收集或上传应用清单与搜索词。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('• 系统 VPN 与通知授权：均通过系统弹窗由您逐项授权，随时可在系统设置中撤回；未授权或撤权后不会后台自拉起。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('• 本地存储与导出：所有节点凭据由系统安全存储加密保存；匿名诊断导出前会自动脱敏，不含账号、密码、UUID、服务器地址或订阅链接。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('隐私说明文档：https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/release-candidate-checklist.md')
                    .fontSize(11).lineHeight(17).fontWeight(FontWeight.Medium).fontColor(this.palette().glowBlue).width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }

              Button('脱敏诊断导出并预览')
                .width('100%')
                .constraintSize({ minHeight: 46 })
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().primaryBlue })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .accessibilityText('生成并预览匿名脱敏诊断报告')
                .onClick(() => {
                  this.confirmClearKind = '';
                  this.onExportAndPreviewDiagnostics();
                })

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text('加密备份与恢复（不含凭据）')
                    .fontSize(14)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text('导出或恢复主题、语言与分流偏好，默认排除节点凭据、订阅地址与本机密钥')
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showBackupPanel ? '收起 ▴' : '打开 ▾')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(999)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)
              .accessibilityText('展开或收起加密备份与恢复面板')
              .onClick(() => {
                this.showBackupPanel = !this.showBackupPanel;
                if (!this.showBackupPanel) {
                  this.backupPassphraseDraft = '';
                  this.restoreInputDraft = '';
                  this.showPasteRestoreFallback = false;
                  this.onCancelEncryptedRestore();
                }
              })

              if (this.showBackupPanel) {
                Column({ space: 10 }) {
                  Text('安全说明：通过系统文件选择器完整保存或打开加密备份文件（PBKDF2-SHA256 + AES-256-GCM）。仅导出可编辑偏好，默认不含节点密码、UUID、服务器地址、订阅链接、设备信息与旧设备范围确认记录。')
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                    .width('100%')

                  TextInput({ placeholder: '输入至少 8 位备份口令（用于加密保存或解密恢复）', text: this.backupPassphraseDraft })
                    .type(InputType.Password)
                    .height(ThemeMetrics.TOUCH_MIN)
                    .fontSize(13)
                    .fontColor(this.palette().textPrimary)
                    .placeholderColor(this.palette().textHint)
                    .backgroundColor(this.palette().bgInput)
                    .border({ width: 1, color: this.palette().borderSubtle })
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .accessibilityText('备份加密或解密口令输入框')
                    .onChange((val: string) => {
                      this.backupPassphraseDraft = val;
                    })

                  if (this.layoutMetrics.shouldWrapActionRow) {
                    Column({ space: 8 }) {
                      Button(this.backupBusy ? '...' : this.t().settingsBackupExportBtn)
                        .width('100%')
                        .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().textOnAccent)
                        .backgroundColor(this.palette().buttonBlue)
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.backupBusy)
                        .accessibilityText(this.t().settingsBackupExportBtn)
                        .onClick(() => {
                          this.onExportBackupToFile(this.backupPassphraseDraft);
                          this.backupPassphraseDraft = '';
                        })

                      Button(this.backupBusy ? '...' : this.t().settingsBackupImportBtn)
                        .width('100%')
                        .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .border({ width: 1, color: this.palette().primaryBlue })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.backupBusy)
                        .accessibilityText(this.t().settingsBackupImportBtn)
                        .onClick(() => {
                          this.onImportBackupFromFile(this.backupPassphraseDraft);
                          this.backupPassphraseDraft = '';
                        })
                    }
                    .width('100%')
                  } else {
                    Row({ space: 8 }) {
                      Button(this.backupBusy ? '...' : this.t().settingsBackupExportBtn)
                        .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().textOnAccent)
                        .backgroundColor(this.palette().buttonBlue)
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.backupBusy)
                        .layoutWeight(1)
                        .accessibilityText(this.t().settingsBackupExportBtn)
                        .onClick(() => {
                          this.onExportBackupToFile(this.backupPassphraseDraft);
                          this.backupPassphraseDraft = '';
                        })

                      Button(this.backupBusy ? '...' : this.t().settingsBackupImportBtn)
                        .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .border({ width: 1, color: this.palette().primaryBlue })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.backupBusy)
                        .layoutWeight(1)
                        .accessibilityText(this.t().settingsBackupImportBtn)
                        .onClick(() => {
                          this.onImportBackupFromFile(this.backupPassphraseDraft);
                          this.backupPassphraseDraft = '';
                        })
                    }
                    .width('100%')
                  }

                  if (this.backupStatusText.length > 0) {
                    Text(this.backupStatusText)
                      .fontSize(11)
                      .lineHeight(16)
                      .fontColor(this.backupStatusIsError ? this.palette().errorRed : this.palette().successGreen)
                      .width('100%')
                  }

                  if (this.backupExportSummaryText.length > 0) {
                    Column({ space: 4 }) {
                      Text(this.backupExportSummaryText)
                        .fontSize(11)
                        .lineHeight(16)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .width('100%')
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().bgCard)
                    .border({ width: 1, color: this.palette().borderHairline })
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                  }

                  Row({ space: 8 }) {
                    Text(this.showPasteRestoreFallback ? '收起文本粘贴恢复 ▴' : '高级：粘贴完整密文恢复 ▾')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().textMuted)
                      .layoutWeight(1)
                      .onClick(() => {
                        this.showPasteRestoreFallback = !this.showPasteRestoreFallback;
                      })

                    Text('清空')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().textMuted)
                      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.backupPassphraseDraft = '';
                        this.restoreInputDraft = '';
                        this.onCancelEncryptedRestore();
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  if (this.showPasteRestoreFallback) {
                    Column({ space: 8 }) {
                      TextArea({ placeholder: '粘贴完整加密备份文本，再点下方“校验并预览”', text: this.restoreInputDraft })
                        .height(84)
                        .fontSize(11)
                        .fontColor(this.palette().textPrimary)
                        .placeholderColor(this.palette().textHint)
                        .backgroundColor(this.palette().bgInput)
                        .border({ width: 1, color: this.palette().borderSubtle })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .accessibilityText('加密备份密文输入框')
                        .onChange((val: string) => {
                          this.restoreInputDraft = val;
                        })

                      Button('校验并预览文本恢复差异')
                        .width('100%')
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .border({ width: 1, color: this.palette().primaryBlue })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.backupBusy)
                        .onClick(() => {
                          this.onPreviewEncryptedRestore(this.restoreInputDraft, this.backupPassphraseDraft);
                          this.backupPassphraseDraft = '';
                        })
                    }
                    .width('100%')
                  }

                  if (this.backupRestorePreview !== null) {
                    Column({ space: 6 }) {
                      Text(this.getBackupPreviewSummary())
                        .fontSize(11)
                        .lineHeight(16)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .width('100%')

                      if (this.requiresBackupLocalReconfirm()) {
                        Text('注意：此备份包含扩大范围或全应用模式。恢复不会沿用旧设备授权，连接前必须在本机重新确认应用范围。')
                          .fontSize(10)
                          .lineHeight(15)
                          .fontWeight(600)
                          .fontColor(this.palette().warnAmber)
                          .width('100%')
                          .padding(8)
                          .backgroundColor(this.palette().warnBg)
                          .borderRadius(8)
                      }

                      if (this.getBackupMissingBindings().length > 0) {
                        Column({ space: 2 }) {
                          Text('本机缺少以下应用原指定的节点（恢复后自动改为跟随主节点，防止误连）：')
                            .fontSize(10)
                            .lineHeight(15)
                            .fontWeight(600)
                            .fontColor(this.palette().warnAmber)
                            .width('100%')
                          ForEach(this.getBackupMissingBindings(), (mb: BackupMissingNodeBinding, mIdx: number) => {
                            Text(`• ${mb.appDisplayName}：原节点「${mb.missingProfileName}」在本机不存在`)
                              .fontSize(10)
                              .lineHeight(15)
                              .fontColor(this.palette().textSecondary)
                              .width('100%')
                          }, (mb: BackupMissingNodeBinding, mIdx: number) => `bmiss_${mIdx}_${mb.missingProfileId}`)
                        }
                        .width('100%')
                        .padding(8)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .borderRadius(8)
                      }

                      ForEach(this.getBackupConflicts(), (c: BackupConflictItem, idx: number) => {
                        Text(`• ${c.labelZh}：当前「${c.currentValue}」→ 恢复为「${c.incomingValue}」`)
                          .fontSize(10)
                          .lineHeight(15)
                          .fontColor(this.palette().warnAmber)
                          .width('100%')
                      }, (c: BackupConflictItem, idx: number) => `bconf_${idx}_${c.field}`)

                      ForEach(this.getBackupReentryItems(), (tip: string, tIdx: number) => {
                        Text(`• ${tip}`)
                          .fontSize(10)
                          .lineHeight(15)
                          .fontColor(this.palette().textMuted)
                          .width('100%')
                      }, (tip: string, tIdx: number) => `btip_${tIdx}`)

                      Row({ space: 8 }) {
                        Button('确认恢复配置')
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(12)
                          .fontWeight(600)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().successGreen)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .layoutWeight(1)
                          .onClick(() => {
                            this.restoreInputDraft = '';
                            this.onConfirmEncryptedRestore();
                          })

                        Button('取消保留现状')
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(12)
                          .fontColor(this.palette().textMuted)
                          .backgroundColor(this.palette().bgCard)
                          .border({ width: 1, color: this.palette().borderHairline })
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .layoutWeight(1)
                          .onClick(() => {
                            this.onCancelEncryptedRestore();
                          })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().bgCard)
                    .border({ width: 1, color: this.palette().primaryBlue })
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                  }
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Text('分项清除本地历史记录（均保留已保存节点与分流设置）')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .width('100%')

              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                Button('清除流量与会话')
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.confirmClearKind === 'traffic' ? this.palette().textOnAccent : this.palette().errorRed)
                  .backgroundColor(this.confirmClearKind === 'traffic' ? this.palette().errorRed : this.palette().errorBg)
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.confirmClearKind = this.confirmClearKind === 'traffic' ? '' : 'traffic';
                  })

                Button('清除诊断日志')
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.confirmClearKind === 'logs' ? this.palette().textOnAccent : this.palette().errorRed)
                  .backgroundColor(this.confirmClearKind === 'logs' ? this.palette().errorRed : this.palette().errorBg)
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.confirmClearKind = this.confirmClearKind === 'logs' ? '' : 'logs';
                  })

                Button('清除延迟记录')
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.confirmClearKind === 'latency' ? this.palette().textOnAccent : this.palette().errorRed)
                  .backgroundColor(this.confirmClearKind === 'latency' ? this.palette().errorRed : this.palette().errorBg)
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .margin({ bottom: 8 })
                  .onClick(() => {
                    this.confirmClearKind = this.confirmClearKind === 'latency' ? '' : 'latency';
                  })
              }
              .width('100%')

              if (this.confirmClearKind.length > 0) {
                Column({ space: 8 }) {
                  Text(this.confirmClearPrompt(this.confirmClearKind))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(this.palette().errorRed)
                    .width('100%')
                  Row({ space: 8 }) {
                    Button('确认清除')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().errorRed)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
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
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontColor(this.palette().textMuted)
                      .backgroundColor(this.palette().bgCard)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .onClick(() => {
                        this.confirmClearKind = '';
                      })
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().errorBg)
                .border({ width: 1, color: this.palette().errorBorder })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }
          .width('100%')

          // Section 5: Open-Source Licenses & Corresponding Source Card (GPL-3.0-or-later compliance)
          Column({ space: 6 }) {
            this.buildSectionEyebrow('关于与开源许可')

            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Column({ space: 3 }) {
                  Text('开源许可与对应源码')
                    .fontSize(15)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text('GPL-3.0-or-later · sing-box v1.14.9 · MIT 离线规则包')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showLicenseDetails ? '收起 ▴' : '详情 ▾')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(999)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)
              .accessibilityText('展开或收起开源许可与对应源码说明')
              .onClick(() => {
                this.showLicenseDetails = !this.showLicenseDetails;
              })

              if (this.showLicenseDetails) {
                Column({ space: 6 }) {
                  Text('• LinkFlow HarmonyOS 客户端与内置 sing-box v1.14.9 核心依据 GNU GPL-3.0-or-later 许可发布（详见仓库根目录 LICENSE 与 THIRD_PARTY_NOTICES.md）。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('• 离线国内直连与服务域名规则包依据 MIT 许可构建，许可证原文见仓库 third_party/licenses/（v2fly-domain-list-community-MIT.txt、gaoyifan-china-operator-ip-MIT.txt）。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('• 工具链锁定与补丁（ohos-go v1.26.5-beta1 FD 释放补丁）及构建脚本均随对应源码公开，见 third_party/sing-box-lock.json 与 third_party/patches/。')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().textSecondary).width('100%')
                  Text('对应源码（LinkFlow）：https://github.com/qiulei6386-stack/harmonyos-linkflow')
                    .fontSize(11).lineHeight(17).fontWeight(FontWeight.Medium).fontColor(this.palette().glowBlue).width('100%')
                  Text('核心对应版本（sing-box v1.14.9）：https://github.com/SagerNet/sing-box/tree/v1.14.9')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().glowBlue).width('100%')
                  Text('工具链对应版本（ohos-go v1.26.5-beta1）：https://github.com/star4277/ohos-go/tree/v1.26.5-beta1')
                    .fontSize(11).lineHeight(17).fontColor(this.palette().glowBlue).width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }
          .width('100%')

          // Compliance Notice Card (crisp vector info icon replacing raw Unicode glyph)
          Row({ space: 10 }) {
            Image($r('app.media.ic_info_circle'))
              .width(18)
              .height(18)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().glowBlue)
              .margin({ top: 1 })
            Text('上述功能的实际可用性取决于 HarmonyOS 的系统策略与设备设置，不提供、也不尝试绕过操作系统的限制。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textMuted)
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .padding(ThemeMetrics.CARD_PAD_COMPACT)
          .backgroundColor(this.palette().bgCardSubtle)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(14)

          // Isolated Debug-Only Engineering Entry (STRICTLY hidden in Release builds; target page also fail-closed)
          if (this.isDebugBuild) {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('开发者调试与底层验证面板（仅 Debug 构建）')
                  .fontSize(13).fontWeight(600).fontColor(this.palette().textSecondary)
                Text('隔离的底层隧道、Dry-Run 与资源诊断入口，保留系统浏览器白名单保护')
                  .fontSize(11).lineHeight(16).fontColor(this.palette().textHint)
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
            .constraintSize({ minHeight: 56 })
            .padding(ThemeMetrics.CARD_PAD_COMPACT)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(14)
            .onClick(() => {
              this.onOpenDebugProbe();
            })
          }

          // Real Installed Version Footer (read dynamically via bundleManager, NEVER hardcoded beta string)
          Column({ space: 3 }) {
            Text(`LinkFlow ${this.appVersionDisplay}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.palette().textMuted)
            Text('核心引擎：sing-box v1.14.9（GPL-3.0-or-later）')
              .fontSize(11)
              .fontColor(this.palette().textHint)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ top: 8, bottom: 12 })
        }
        .width('100%')
        .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: ThemeMetrics.SCROLL_BOTTOM })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
