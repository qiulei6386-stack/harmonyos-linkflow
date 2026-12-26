import { privacyLabel } from './PrivacyViews';
import type { PrivacyPage } from './PrivacyViews';
import type { AppThemeMode, AppThemePreference } from '../core/AppSettingsStore';
import type {
  BackupConflictItem,
  BackupMissingNodeBinding,
  BackupMissingNodeResolutionAction,
  BackupMissingNodeResolutionChoice,
  BackupRestorePreviewResult
} from '../core/EncryptedBackupService';
import { LocaleManager } from '../core/LocaleManager';
import type { AppLanguagePreference, LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { FAILOVER_MAX_CANDIDATES } from '../core/NodeFailoverPolicy';
import type { NodeFailoverDisabledReasonCode } from '../core/NodeFailoverPolicy';
import type { StoredProfileMeta } from '../core/ProfileStore';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

type ClearConfirmKind = '' | 'traffic' | 'logs' | 'latency';

@Component
export struct SettingsTabView {
  @Prop automaticCore: boolean = false;
  @Prop useMiniBox: boolean = false;
  @Prop coreSelectionHint: string = '';
  onCoreChoice: (mini: boolean, automatic: boolean) => void = () => {};
  @Prop allowBackgroundRun: boolean = true;
  @Prop backgroundKeepEnabled: boolean = true;
  @Prop backgroundKeepQuiet: boolean = false;
  @Prop backgroundKeepStatusText: string = '';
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
  @Prop quickSurfaceStatusText: string = '可在通知栏查看连接状态';
  @Prop appVersionDisplay: string = '版本未获取';
  @Prop settingsFeedbackText: string = '';
  @Prop settingsFeedbackIsError: boolean = false;
  @Prop availableNodes: Array<StoredProfileMeta> = [];
  // Node failover card: the saved switch, ordered backups, pin, and what happened last.
  @Prop failoverEnabled: boolean = false;
  @Prop failoverPinned: boolean = false;
  @Prop failoverCanEnable: boolean = false;
  @Prop failoverDisabledReasonCode: NodeFailoverDisabledReasonCode = 'NO_BACKUP_CANDIDATE';
  @Prop failoverCurrentPrimaryId: string = '';
  @Prop failoverSwitchSyncRev: number = 0;
  @Prop failoverPinSyncRev: number = 0;
  @Prop smartFastestOptIn: boolean = false;
  @Prop smartFastestSyncRev: number = 0;
  @Prop ipv6DualStackEnabled: boolean = false;
  @Prop ipv6DualStackSyncRev: number = 0;
  @Prop ipv6CoverageNote: string = '';
  @Prop failoverFeedbackText: string = '';
  @Prop failoverFeedbackIsError: boolean = false;
  @Prop failoverCandidateNodes: Array<StoredProfileMeta> = [];
  @Prop failoverAddableNodes: Array<StoredProfileMeta> = [];
  @Prop failoverStatusText: string = '';
  @Prop failoverLastSwitchText: string = '';
  @Prop failoverCurrentNodeText: string = '';
  @Prop backupBusy: boolean = false;
  @Prop backupExportSummaryText: string = '';
  @Prop backupStatusText: string = '';
  @Prop backupStatusIsError: boolean = false;
  @Prop pendingRestoreReconnectNotice: string = '';
  @Prop @Watch('onBackupPreviewChanged') backupRestorePreview: BackupRestorePreviewResult | null = null;

  onToggleAllowBackground: (enabled: boolean) => void = () => {};
  onToggleBackgroundKeep: (enabled: boolean) => void = () => {};
  onToggleBackgroundKeepQuiet: (enabled: boolean) => void = () => {};
  onToggleLowPower: (enabled: boolean) => void = () => {};
  onToggleAutoReconnect: (enabled: boolean) => void = () => {};
  onSetNodeFailoverEnabled: (enabled: boolean) => void = () => {};
  onAddNodeFailoverCandidate: (profileId: string) => void = () => {};
  onMoveNodeFailoverCandidate: (profileId: string, delta: number) => void = () => {};
  onRemoveNodeFailoverCandidate: (profileId: string) => void = () => {};
  onSetNodeFailoverPinned: (pinned: boolean) => void = () => {};
  onToggleSmartFastestOptIn: (enabled: boolean) => void = () => {};
  onToggleIpv6DualStack: (enabled: boolean) => void = () => {};
  onOpenProfilesTab: () => void = () => {};
  @State private showFailoverAddList: boolean = false;
  @State private failoverAddSearchQuery: string = '';
  @State private failoverAddVisibleLimit: number = 20;
  onSelectThemePreference: (pref: AppThemePreference) => void = () => {};
  onSelectLanguagePreference: (pref: AppLanguagePreference) => void = () => {};
  onExportBackupToFile: (passphrase: string) => void = () => {};
  onImportBackupFromFile: (passphrase: string) => void = () => {};
  onPreviewEncryptedRestore: (rawJson: string, passphrase: string) => void = () => {};
  onConfirmEncryptedRestore: (choices: Array<BackupMissingNodeResolutionChoice>) => void = () => {};
  onCancelEncryptedRestore: () => void = () => {};
  onOpenDiagnosticsLog: () => void = () => {};
  onExportAndPreviewDiagnostics: () => void = () => {};
  onReadPrivacy: (page: PrivacyPage) => void = () => {};
  onWithdrawConsent: () => void = () => {};
  onClearTrafficHistory: () => void = () => {};
  onClearDiagnosticsLogs: () => void = () => {};
  onClearLatencyHistory: () => void = () => {};

  @State private confirmClearKind: ClearConfirmKind = '';
  @State private showPrivacyDetails: boolean = false;
  @State private showLicenseDetails: boolean = false;
  @State private showBackupPanel: boolean = false;
  @State private showPasteRestoreFallback: boolean = false;
  @State private backupPassphraseDraft: string = '';
  @State private restoreInputDraft: string = '';
  @State private backupMissingChoices: Array<BackupMissingNodeResolutionChoice> = [];

  aboutToDisappear(): void {
    this.backupPassphraseDraft = '';
    this.restoreInputDraft = '';
    this.backupMissingChoices = [];
  }

  onBackupPreviewChanged(): void {
    const next: Array<BackupMissingNodeResolutionChoice> = [];
    if (this.backupRestorePreview !== null) {
      const list: Array<BackupMissingNodeBinding> = this.backupRestorePreview.missingNodeBindings;
      for (let i = 0; i < list.length; i++) {
        const mb: BackupMissingNodeBinding = list[i];
        next.push({
          stableId: mb.stableId,
          serviceId: mb.serviceId,
          action: 'follow_primary'
        });
      }
    }
    this.backupMissingChoices = next;
  }

  private bindingKey(mb: BackupMissingNodeBinding): string {
    return mb.serviceId !== undefined && mb.serviceId.length > 0 ? `svc:${mb.serviceId}` : `app:${mb.stableId}`;
  }

  private choiceKey(ch: BackupMissingNodeResolutionChoice): string {
    return ch.serviceId !== undefined && ch.serviceId.length > 0 ? `svc:${ch.serviceId}` : `app:${ch.stableId}`;
  }

  private getMissingChoiceAction(mb: BackupMissingNodeBinding): BackupMissingNodeResolutionAction {
    const key: string = this.bindingKey(mb);
    for (let i = 0; i < this.backupMissingChoices.length; i++) {
      if (this.choiceKey(this.backupMissingChoices[i]) === key) {
        return this.backupMissingChoices[i].action;
      }
    }
    return 'follow_primary';
  }

  private getMissingChoiceTargetId(mb: BackupMissingNodeBinding): string {
    const key: string = this.bindingKey(mb);
    for (let i = 0; i < this.backupMissingChoices.length; i++) {
      if (this.choiceKey(this.backupMissingChoices[i]) === key) {
        return this.backupMissingChoices[i].targetProfileId ?? '';
      }
    }
    return '';
  }

  private setMissingChoice(
    mb: BackupMissingNodeBinding,
    action: BackupMissingNodeResolutionAction,
    targetNode?: StoredProfileMeta
  ): void {
    const key: string = this.bindingKey(mb);
    let targetId: string | undefined = undefined;
    let targetName: string | undefined = undefined;
    if (action === 'rebind') {
      if (targetNode !== undefined) {
        targetId = targetNode.profileId;
        targetName = targetNode.name;
      } else if (this.availableNodes.length > 0) {
        targetId = this.availableNodes[0].profileId;
        targetName = this.availableNodes[0].name;
      }
    }
    const next: Array<BackupMissingNodeResolutionChoice> = [];
    let replaced: boolean = false;
    for (let i = 0; i < this.backupMissingChoices.length; i++) {
      const ch: BackupMissingNodeResolutionChoice = this.backupMissingChoices[i];
      if (this.choiceKey(ch) === key) {
        next.push({
          stableId: mb.stableId,
          serviceId: mb.serviceId,
          action: action,
          targetProfileId: targetId,
          targetProfileName: targetName
        });
        replaced = true;
      } else {
        next.push(ch);
      }
    }
    if (!replaced) {
      next.push({
        stableId: mb.stableId,
        serviceId: mb.serviceId,
        action: action,
        targetProfileId: targetId,
        targetProfileName: targetName
      });
    }
    this.backupMissingChoices = next;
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

  private failoverSwitchRenderKeys(): Array<string> {
    return [`fo_sw_${this.failoverEnabled ? '1' : '0'}_${this.failoverSwitchSyncRev}`];
  }

  private failoverPinRenderKeys(): Array<string> {
    return [`fo_pin_${this.failoverPinned ? '1' : '0'}_${this.failoverPinSyncRev}`];
  }

  private smartFastestRenderKeys(): Array<string> {
    return [`smart_fast_${this.smartFastestOptIn ? '1' : '0'}_${this.smartFastestSyncRev}`];
  }

  private ipv6DualStackRenderKeys(): Array<string> {
    return [`ipv6_ds_${this.ipv6DualStackEnabled ? '1' : '0'}_${this.ipv6DualStackSyncRev}`];
  }

  private failoverDisabledGuidanceText(): string {
    return this.failoverDisabledReasonCode === 'ONLY_CURRENT_PRIMARY'
      ? this.t().failoverOnlyPrimaryHint
      : this.t().failoverAddFirstHint;
  }

  private filteredFailoverAddableNodes(): Array<StoredProfileMeta> {
    const q: string = this.failoverAddSearchQuery.trim().toLowerCase();
    if (q.length === 0) {
      return this.failoverAddableNodes;
    }
    return this.failoverAddableNodes.filter((n: StoredProfileMeta): boolean => {
      return n.name.toLowerCase().indexOf(q) >= 0 || n.regionTag.toLowerCase().indexOf(q) >= 0;
    });
  }

  private visibleFailoverAddableNodes(): Array<StoredProfileMeta> {
    const all: Array<StoredProfileMeta> = this.filteredFailoverAddableNodes();
    const limit: number = this.failoverAddVisibleLimit > 0 ? this.failoverAddVisibleLimit : 20;
    return all.length > limit ? all.slice(0, limit) : all;
  }

  private failoverSwitchAccessibilityText(): string {
    if (!this.failoverCanEnable && !this.failoverEnabled) {
      return `${this.t().failoverSwitchLabel}：${this.failoverDisabledGuidanceText()}`;
    }
    return `${this.t().failoverSwitchLabel}：${this.failoverStatusText}`;
  }

  private themeSummarySubtitle(): string {
    if (this.locale === 'en') {
      if (this.themePreference === 'system') {
        return `Following system (${this.themeMode === 'light' ? 'Light' : 'Dark'}), synced with status bar & gesture area`;
      }
      return this.themePreference === 'light'
        ? 'Fixed Light theme across all screens, status bar & navigation bar'
        : 'Fixed Dark theme across all screens, status bar & navigation bar';
    }
    if (this.locale === 'zh-Hant') {
      if (this.themePreference === 'system') {
        return `目前跟隨系統（已套用${this.themeMode === 'light' ? '白色淺色' : '深色石墨'}），同步狀態列與手勢區`;
      }
      return this.themePreference === 'light'
        ? '已固定白色淺色主題，同步狀態列、導覽區與全部介面'
        : '已固定深色石墨主題，同步狀態列、導覽區與全部介面';
    }
    if (this.themePreference === 'system') {
      return `当前跟随系统（已应用${this.themeMode === 'light' ? '白色浅色' : '深色石墨'}），同步状态栏与手势区`;
    }
    return this.themePreference === 'light'
      ? '已固定白色浅色主题，同步状态栏、导航区与全部界面'
      : '已固定深色石墨主题，同步状态栏、导航区与全部界面';
  }

  private languageSummarySubtitle(): string {
    const followSystem: boolean = this.languagePreference === 'system';
    if (this.locale === 'en') {
      return followSystem ? 'System language · English' : 'English';
    }
    if (this.locale === 'zh-Hant') {
      return followSystem ? '跟隨系統 · 繁體中文' : '繁體中文';
    }
    return followSystem ? '跟随系统 · 简体中文' : '简体中文';
  }

  private confirmClearPrompt(kind: ClearConfirmKind): string {
    if (this.locale === 'en') {
      if (kind === 'traffic') {
        return 'Clear all local daily/weekly traffic stats and session history? (Saved nodes and routing rules stay intact.)';
      }
      if (kind === 'logs') {
        return 'Clear local diagnostic logs and internal report copies? Delete files you saved separately yourself.';
      }
      if (kind === 'latency') {
        return 'Clear latency history and smart selection samples? Saved nodes and credentials will be kept.';
      }
      return '';
    }
    if (this.locale === 'zh-Hant') {
      if (kind === 'traffic') {
        return '確認清除全部本機日/週流量統計與連線歷史？（不會刪除節點與分流規則）';
      }
      if (kind === 'logs') {
        return '清除本機診斷日誌與舊版報告副本？已另存的檔案需自行刪除。';
      }
      if (kind === 'latency') {
        return '清除全部節點的延遲記錄與智慧優選樣本？節點與憑證會保留。';
      }
      return '';
    }
    if (kind === 'traffic') {
      return '确认清除全部本地日/周流量统计与历史会话记录？（不会删除节点与分流规则）';
    }
    if (kind === 'logs') {
      return '清除本机诊断日志和旧版报告副本？已另存的文件需自行删除。';
    }
    if (kind === 'latency') {
      return '清除所有节点的延迟记录与智能优选样本？节点和凭据将保留。';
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
  private engineOption(label: string, mini: boolean, automatic: boolean) {
    Button(label)
      .fontSize(14)
      .fontWeight(this.automaticCore === automatic && this.useMiniBox === mini ? 600 : FontWeight.Normal)
      .fontColor(this.automaticCore === automatic && this.useMiniBox === mini ? this.palette().textOnAccent : this.palette().textMuted)
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
      .backgroundColor(this.automaticCore === automatic && this.useMiniBox === mini ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(ThemeMetrics.PILL_RADIUS)
      .layoutWeight(1)
      .accessibilityText(this.automaticCore === automatic && this.useMiniBox === mini ? label + (this.locale === 'en' ? ', selected' : '，已选') : label)
      .onClick(() => this.onCoreChoice(mini, automatic))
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
              .fontColor(this.settingsFeedbackIsError ? this.palette().errorRed : this.palette().successGreen)
              .width('100%')
              .padding(12)
              .backgroundColor(this.settingsFeedbackIsError ? this.palette().errorBg : this.palette().successBg)
              .border({
                width: 1,
                color: this.settingsFeedbackIsError ? this.palette().errorBorder : this.palette().successGreen
              })
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .accessibilityText(this.settingsFeedbackText)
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

          Column({ space: 8 }) {
            this.buildSectionEyebrow(this.locale === 'en' ? 'Network engine' :
              (this.locale === 'zh-Hant' ? '網路核心' : '网络内核'))
            Row({ space: 4 }) {
              this.engineOption(this.locale === 'en' ? 'Auto' : (this.locale === 'zh-Hant' ? '自動' : '自动'), false, true)
              this.engineOption('MINI-BOX', true, false)
              this.engineOption('sing-box', false, false)
            }
            .width('100%')
            .backgroundColor(this.palette().bgCard)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .padding(4)
            if (this.coreSelectionHint.length > 0) {
              Text(this.coreSelectionHint)
                .fontSize(13)
                .fontColor(this.palette().textMuted)
                .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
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
                  Text(this.t().settingsAllowBgTitle)
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().settingsAllowBgDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: this.allowBackgroundRun })
                  .selectedColor(this.palette().primaryBlue)
                  .accessibilityText(this.t().settingsAllowBgTitle)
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

              // Without the row above there is no connection in the background to keep.
              Row({ space: 12 }) {
                Row() {
                  Image($r('app.media.ic_activity_pulse'))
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
                  Text(this.t().settingsBackgroundKeepTitle)
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().settingsBackgroundKeepDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                  if (this.backgroundKeepStatusText.length > 0) {
                    Text(this.backgroundKeepStatusText)
                      .fontSize(11).lineHeight(16).fontWeight(600).fontColor(this.palette().textPrimary)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: this.backgroundKeepEnabled })
                  .selectedColor(this.palette().primaryBlue)
                  .enabled(this.allowBackgroundRun)
                  .opacity(this.allowBackgroundRun ? 1.0 : 0.45)
                  .accessibilityText(this.t().settingsBackgroundKeepTitle)
                  .onChange((isOn: boolean) => {
                    if (isOn !== this.backgroundKeepEnabled) {
                      this.onToggleBackgroundKeep(isOn);
                    }
                  })
              }
              .width('100%')
              .constraintSize({ minHeight: 64 })
              .padding(ThemeMetrics.CARD_PAD)
              .alignItems(VerticalAlign.Center)

              if (this.allowBackgroundRun && this.backgroundKeepEnabled) {
                Row({ space: 12 }) {
                  Column({ space: 3 }) {
                    Text(this.t().settingsBackgroundKeepQuietTitle)
                      .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                    Text(this.t().settingsBackgroundKeepQuietDesc)
                      .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: this.backgroundKeepQuiet })
                    .selectedColor(this.palette().primaryBlue)
                    .accessibilityText(this.t().settingsBackgroundKeepQuietTitle)
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.backgroundKeepQuiet) {
                        this.onToggleBackgroundKeepQuiet(isOn);
                      }
                    })
                }
                .width('100%')
                .padding({ left: 64, right: ThemeMetrics.CARD_PAD, bottom: ThemeMetrics.CARD_PAD })
                .alignItems(VerticalAlign.Center)
              }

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
                  Text(this.t().settingsLowPowerTitle)
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().settingsLowPowerDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: this.lowPowerModeEnabled })
                  .selectedColor(this.palette().primaryBlue)
                  .accessibilityText(this.t().settingsLowPowerTitle)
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
                  Text(this.t().settingsAutoReconnectTitle)
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().settingsAutoReconnectDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: this.autoReconnectOnNetworkSwitch })
                  .selectedColor(this.palette().primaryBlue)
                  .accessibilityText(this.t().settingsAutoReconnectTitle)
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

              Divider()
                .color(this.palette().dividerColor)
                .strokeWidth(0.5)
                .margin({ left: 64, right: ThemeMetrics.CARD_PAD })

              // Only the user can lock the card in the recent tasks, and LinkFlow cannot ask whether it is locked: no switch.
              Row({ space: 12 }) {
                Row() {
                  Image($r('app.media.ic_lock_privacy'))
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
                  Text(this.t().settingsTaskLockTitle)
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().settingsTaskLockDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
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

          // Section 2b: Node failover. Opt-in; only the user's ordered backups are ever used; pin pauses it.
          Column({ space: 6 }) {
            this.buildSectionEyebrow(this.t().failoverTitle)

            Column({ space: 10 }) {
              Row({ space: 12 }) {
                Column({ space: 3 }) {
                  Text(this.t().failoverSwitchLabel)
                    .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().failoverDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                ForEach(this.failoverSwitchRenderKeys(), (_swKey: string) => {
                  Toggle({ type: ToggleType.Switch, isOn: this.failoverEnabled })
                    .selectedColor(this.palette().primaryBlue)
                    .enabled(this.failoverCanEnable || this.failoverEnabled)
                    .opacity((this.failoverCanEnable || this.failoverEnabled) ? 1.0 : 0.45)
                    .accessibilityText(this.failoverSwitchAccessibilityText())
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.failoverEnabled) {
                        this.onSetNodeFailoverEnabled(isOn);
                      }
                    })
                }, (swKey: string) => swKey)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)

              if (!this.failoverCanEnable) {
                Column({ space: 8 }) {
                  Text(this.failoverDisabledGuidanceText())
                    .fontSize(12)
                    .lineHeight(18)
                    .fontWeight(600)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                    .accessibilityText(this.failoverDisabledGuidanceText())
                  if (this.failoverAddableNodes.length > 0 && this.failoverCandidateNodes.length < FAILOVER_MAX_CANDIDATES) {
                    Button(this.t().failoverAddCandidate)
                      .width('100%')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().glowBlue)
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .accessibilityText(this.t().failoverAddCandidate)
                      .onClick(() => {
                        this.showFailoverAddList = true;
                      })
                  } else {
                    Button(this.t().failoverOpenProfilesToAdd)
                      .width('100%')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().glowBlue)
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .accessibilityText(this.t().failoverOpenProfilesToAdd)
                      .onClick(() => {
                        this.onOpenProfilesTab();
                      })
                  }
                }
                .width('100%')
                .padding(10)
                .backgroundColor(this.palette().warnBg)
                .border({ width: 1, color: this.palette().warnAmber })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }

              if (this.failoverFeedbackText.length > 0) {
                Text(this.failoverFeedbackText)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.failoverFeedbackIsError ? this.palette().errorRed : this.palette().textSecondary)
                  .width('100%')
                  .padding(10)
                  .backgroundColor(this.failoverFeedbackIsError ? this.palette().errorBg : this.palette().bgCardSubtle)
                  .border({
                    width: 1,
                    color: this.failoverFeedbackIsError ? this.palette().errorBorder : this.palette().borderHairline
                  })
                  .borderRadius(ThemeMetrics.INNER_RADIUS)
                  .accessibilityText(this.failoverFeedbackText)
              }

              Text(this.failoverCurrentNodeText)
                .fontSize(12).lineHeight(18).fontColor(this.palette().textSecondary).width('100%')
              Text(this.failoverStatusText)
                .fontSize(12).lineHeight(18).fontColor(this.palette().textSecondary).width('100%')
                .accessibilityText(this.failoverStatusText)
              Text(this.failoverLastSwitchText)
                .fontSize(11).lineHeight(17).fontColor(this.palette().textMuted).width('100%')
                .accessibilityText(this.failoverLastSwitchText)

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Text(this.t().failoverCandidatesTitle)
                .fontSize(13).fontWeight(600).fontColor(this.palette().textPrimary).width('100%')
              if (this.failoverCandidateNodes.length === 0) {
                Text(this.t().failoverCandidatesEmpty)
                  .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted).width('100%')
              } else {
                ForEach(this.failoverCandidateNodes, (node: StoredProfileMeta, index: number) => {
                  // Name on its own line and the buttons below it, so nothing overflows on a small screen.
                  Column({ space: 6 }) {
                    Text(
                      node.profileId === this.failoverCurrentPrimaryId
                        ? `${index + 1}. ${node.name} · ${this.t().failoverCurrentPrimaryBadge}`
                        : `${index + 1}. ${node.name}`
                    )
                      .fontSize(13)
                      .fontColor(this.palette().textPrimary)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Row({ space: 8 }) {
                      Button(this.t().failoverMoveUp)
                        .fontSize(12)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(999)
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 64 })
                        .enabled(index > 0)
                        .accessibilityText(`${node.name}: ${this.t().failoverMoveUp}`)
                        .onClick(() => {
                          this.onMoveNodeFailoverCandidate(node.profileId, -1);
                        })
                      Button(this.t().failoverMoveDown)
                        .fontSize(12)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(999)
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 64 })
                        .enabled(index < this.failoverCandidateNodes.length - 1)
                        .accessibilityText(`${node.name}: ${this.t().failoverMoveDown}`)
                        .onClick(() => {
                          this.onMoveNodeFailoverCandidate(node.profileId, 1);
                        })
                      Button(this.t().failoverRemove)
                        .fontSize(12)
                        .fontColor(this.palette().errorRed)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .borderRadius(999)
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 64 })
                        .accessibilityText(`${node.name}: ${this.t().failoverRemove}`)
                        .onClick(() => {
                          this.onRemoveNodeFailoverCandidate(node.profileId);
                        })
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }, (node: StoredProfileMeta, index: number) => `${node.profileId}_${index}_${this.failoverCandidateNodes.length}`)
              }

              if (this.failoverAddableNodes.length > 0 && this.failoverCandidateNodes.length < FAILOVER_MAX_CANDIDATES) {
                Button(this.t().failoverAddCandidate)
                  .width('100%')
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(ThemeMetrics.INNER_RADIUS)
                  .accessibilityText(this.t().failoverAddCandidate)
                  .onClick(() => {
                    this.showFailoverAddList = !this.showFailoverAddList;
                  })
                if (this.showFailoverAddList) {
                  Text(LocaleManager.fillCount(this.t().failoverAddListTitle, FAILOVER_MAX_CANDIDATES))
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted).width('100%')
                  if (this.failoverAddableNodes.length > 8) {
                    TextInput({
                      placeholder: this.t().failoverAddSearchPlaceholder,
                      text: this.failoverAddSearchQuery
                    })
                      .width('100%')
                      .height(40)
                      .fontSize(13)
                      .fontColor(this.palette().textPrimary)
                      .placeholderColor(this.palette().textHint)
                      .backgroundColor(this.palette().bgCardSubtle)
                      .borderRadius(ThemeMetrics.INNER_RADIUS)
                      .accessibilityText(this.t().failoverAddSearchPlaceholder)
                      .onChange((val: string) => {
                        this.failoverAddSearchQuery = val;
                        this.failoverAddVisibleLimit = 20;
                      })
                  }
                  ForEach(this.visibleFailoverAddableNodes(), (node: StoredProfileMeta) => {
                    Text(`＋ ${node.name}`)
                      .fontSize(13)
                      .fontColor(this.palette().textPrimary)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .padding({ left: 10, right: 10 })
                      .backgroundColor(this.palette().bgCardSubtle)
                      .borderRadius(ThemeMetrics.INNER_RADIUS)
                      .accessibilityText(`${this.t().failoverAddCandidate}: ${node.name}`)
                      .onClick(() => {
                        this.onAddNodeFailoverCandidate(node.profileId);
                      })
                  }, (node: StoredProfileMeta) => node.profileId)
                  if (this.filteredFailoverAddableNodes().length > this.visibleFailoverAddableNodes().length) {
                    Button(LocaleManager.fillCount(
                      this.t().failoverShowMoreCandidates,
                      this.filteredFailoverAddableNodes().length - this.visibleFailoverAddableNodes().length
                    ))
                      .width('100%')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().glowBlue)
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(ThemeMetrics.INNER_RADIUS)
                      .onClick(() => {
                        this.failoverAddVisibleLimit += 20;
                      })
                  }
                }
              }

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Row({ space: 12 }) {
                Column({ space: 3 }) {
                  Text(this.t().failoverPinLabel)
                    .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().failoverPinDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                ForEach(this.failoverPinRenderKeys(), (_pinKey: string) => {
                  Toggle({ type: ToggleType.Switch, isOn: this.failoverPinned })
                    .selectedColor(this.palette().primaryBlue)
                    .accessibilityText(this.t().failoverPinLabel)
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.failoverPinned) {
                        this.onSetNodeFailoverPinned(isOn);
                      }
                    })
                }, (pinKey: string) => pinKey)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Row({ space: 12 }) {
                Column({ space: 3 }) {
                  Text(this.t().smartPickOptInTitle)
                    .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().smartPickOptInDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                ForEach(this.smartFastestRenderKeys(), (_sfKey: string) => {
                  Toggle({ type: ToggleType.Switch, isOn: this.smartFastestOptIn })
                    .selectedColor(this.palette().primaryBlue)
                    .accessibilityText(this.t().smartPickOptInTitle)
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.smartFastestOptIn) {
                        this.onToggleSmartFastestOptIn(isOn);
                      }
                    })
                }, (sfKey: string) => sfKey)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Row({ space: 12 }) {
                Column({ space: 3 }) {
                  Text(this.t().ipv6DualStackTitle)
                    .fontSize(14).fontWeight(600).fontColor(this.palette().textPrimary)
                  Text(this.t().ipv6DualStackDesc)
                    .fontSize(11).lineHeight(16).fontColor(this.palette().textMuted)
                  if (this.ipv6CoverageNote.length > 0) {
                    Text(this.ipv6CoverageNote)
                      .fontSize(12).lineHeight(18).fontColor(this.palette().textSecondary)
                      .accessibilityText(this.ipv6CoverageNote)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                ForEach(this.ipv6DualStackRenderKeys(), (_v6Key: string) => {
                  Toggle({ type: ToggleType.Switch, isOn: this.ipv6DualStackEnabled })
                    .selectedColor(this.palette().primaryBlue)
                    .accessibilityText(this.t().ipv6ToggleA11y)
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.ipv6DualStackEnabled) {
                        this.onToggleIpv6DualStack(isOn);
                      }
                    })
                }, (v6Key: string) => v6Key)
              }
              .width('100%')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }
          .width('100%')

          // Section 3: Running Diagnostics Summary Card linking to Screen 6 (Diagnostics Log)
          Column({ space: 6 }) {
            this.buildSectionEyebrow(this.t().settingsDiagnosticsTitle)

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

                Text(this.t().settingsDiagnosticsTitle)
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)

                Row({ space: 3 }) {
                  Text(this.t().settingsViewLogsBtn)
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
                Text(this.t().settingsDiagVpnService)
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
                Text(this.t().settingsDiagNetPerm)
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
                Text(this.t().settingsDiagPowerState)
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
                Text(this.t().settingsDiagNotifCard)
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
                  Text(this.t().settingsDiagQuickSurface)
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
            .accessibilityText(this.t().settingsDiagnosticsTitle)
            .onClick(() => {
              this.onOpenDiagnosticsLog();
            })
          }
          .width('100%')

          // Section 4: Privacy & Data Controls Card (itemized history clearing + redacted export preview)
          Column({ space: 6 }) {
            this.buildSectionEyebrow(this.t().settingsPrivacyTitle)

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

                Text(this.t().settingsPrivacyTitle)
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text(this.t().settingsPrivacySummary)
                .fontSize(12)
                .lineHeight(18)
                .fontColor(this.palette().textMuted)
                .width('100%')

              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(this.t().settingsPrivacyPolicyTitle)
                    .fontSize(14)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text(this.t().settingsPrivacyPolicyDesc)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showPrivacyDetails ? this.t().diagHidePreview : this.t().diagShowPreview)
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
              .accessibilityText(this.t().settingsPrivacyPolicyTitle)
              .onClick(() => {
                this.showPrivacyDetails = !this.showPrivacyDetails;
              })

              if (this.showPrivacyDetails) {
                Column({ space: 12 }) {
                  Text(this.t().settingsPermInternet)
                    .fontSize(13).lineHeight(20).fontColor(this.palette().textSecondary).width('100%')
                  Text(this.t().settingsPermNetworkInfo)
                    .fontSize(13).lineHeight(20).fontColor(this.palette().textSecondary).width('100%')
                  Text(this.t().settingsPermBackgroundKeep)
                    .fontSize(13).lineHeight(20).fontColor(this.palette().textSecondary).width('100%')
                  Text(this.t().settingsPermEntryQuery)
                    .fontSize(13).lineHeight(20).fontColor(this.palette().textSecondary).width('100%')
                  Text(this.t().settingsPermVpnNotif)
                    .fontSize(13).lineHeight(20).fontColor(this.palette().textSecondary).width('100%')
                  Text(this.t().settingsPermLocalStorage)
                    .fontSize(13).lineHeight(20).fontColor(this.palette().textSecondary).width('100%')
                  Text(this.t().settingsPrivacyDocLabel)
                    .copyOption(CopyOptions.LocalDevice)
                    .fontSize(13).lineHeight(20).fontWeight(FontWeight.Medium).fontColor(this.palette().textPrimary).width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }

              Button(privacyLabel(this.locale, '隐私政策', '隱私政策（簡體中文）', 'Privacy policy (Chinese)'))
                .width('100%').constraintSize({ minHeight: 46 }).fontSize(14)
                .backgroundColor(this.palette().activeBlueBg).fontColor(this.palette().primaryBlue)
                .onClick(() => this.onReadPrivacy('privacy'))
              Button(privacyLabel(this.locale, '个人信息权利与数据管理', '個人資訊權利與資料管理（簡體中文）', 'Your data rights (Chinese)'))
                .width('100%').constraintSize({ minHeight: 46 }).fontSize(14)
                .backgroundColor(this.palette().activeBlueBg).fontColor(this.palette().primaryBlue)
                .onClick(() => this.onReadPrivacy('rights'))
              Button(privacyLabel(this.locale, '撤回同意', '撤回同意', 'Withdraw consent'))
                .width('100%').constraintSize({ minHeight: 46 }).fontSize(14)
                .backgroundColor(this.palette().bgCardSubtle).fontColor(this.palette().errorRed)
                .onClick(() => this.onWithdrawConsent())

              Button(this.t().settingsExportDiagBtn)
                .width('100%')
                .constraintSize({ minHeight: 46 })
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().primaryBlue })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .accessibilityText(this.t().settingsExportDiagBtn)
                .onClick(() => {
                  this.confirmClearKind = '';
                  this.onExportAndPreviewDiagnostics();
                })

              Divider().color(this.palette().dividerColor).strokeWidth(0.5)

              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(this.t().settingsBackupCardTitle)
                    .fontSize(14)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text(this.t().settingsBackupCardDesc)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showBackupPanel ? this.t().diagHidePreview : this.t().diagShowPreview)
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
              .accessibilityText(this.t().settingsBackupTitle)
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
                  Text(this.t().settingsBackupSecurityNote)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                    .width('100%')

                  TextInput({ placeholder: this.t().settingsBackupPassphrasePlaceholder, text: this.backupPassphraseDraft })
                    .type(InputType.Password)
                    .height(ThemeMetrics.TOUCH_MIN)
                    .fontSize(13)
                    .fontColor(this.palette().textPrimary)
                    .placeholderColor(this.palette().textHint)
                    .backgroundColor(this.palette().bgInput)
                    .border({ width: 1, color: this.palette().borderSubtle })
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .accessibilityText(this.t().settingsBackupPassphrasePlaceholder)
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
                      .accessibilityText(this.backupStatusText)
                  }

                  if (this.pendingRestoreReconnectNotice.length > 0) {
                    Text(this.pendingRestoreReconnectNotice)
                      .fontSize(11)
                      .lineHeight(16)
                      .fontWeight(600)
                      .fontColor(this.palette().warnAmber)
                      .width('100%')
                      .padding(8)
                      .backgroundColor(this.palette().warnBg)
                      .border({ width: 1, color: this.palette().warnAmber })
                      .borderRadius(8)
                      .accessibilityText(this.pendingRestoreReconnectNotice)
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
                    Text(this.showPasteRestoreFallback ? this.t().settingsBackupHidePasteBtn : this.t().settingsBackupShowPasteBtn)
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().textMuted)
                      .layoutWeight(1)
                      .onClick(() => {
                        this.showPasteRestoreFallback = !this.showPasteRestoreFallback;
                      })

                    Text(this.t().settingsBackupClearBtn)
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
                      TextArea({ placeholder: this.t().settingsBackupPastePlaceholder, text: this.restoreInputDraft })
                        .height(84)
                        .fontSize(11)
                        .fontColor(this.palette().textPrimary)
                        .placeholderColor(this.palette().textHint)
                        .backgroundColor(this.palette().bgInput)
                        .border({ width: 1, color: this.palette().borderSubtle })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .accessibilityText(this.t().settingsBackupPasteA11y)
                        .onChange((val: string) => {
                          this.restoreInputDraft = val;
                        })

                      Button(this.t().settingsBackupPreviewTextBtn)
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
                        Text(this.t().settingsBackupScopeReconfirmWarn)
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
                        Column({ space: 8 }) {
                          Text(this.t().settingsBackupMissingNodesTitle)
                            .fontSize(10)
                            .lineHeight(15)
                            .fontWeight(600)
                            .fontColor(this.palette().warnAmber)
                            .width('100%')

                          ForEach(this.getBackupMissingBindings(), (mb: BackupMissingNodeBinding, mIdx: number) => {
                            Column({ space: 5 }) {
                              Text(`• ${mb.appDisplayName}（${mb.missingProfileName}）`)
                                .fontSize(11)
                                .lineHeight(15)
                                .fontWeight(600)
                                .fontColor(this.palette().textPrimary)
                                .width('100%')

                              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                                Button(this.t().settingsBackupActionFollowPrimary)
                                  .constraintSize({ minHeight: 34 })
                                  .fontSize(10)
                                  .fontWeight(this.getMissingChoiceAction(mb) === 'follow_primary' ? 600 : FontWeight.Normal)
                                  .fontColor(this.getMissingChoiceAction(mb) === 'follow_primary'
                                    ? this.palette().textOnAccent
                                    : this.palette().textSecondary)
                                  .backgroundColor(this.getMissingChoiceAction(mb) === 'follow_primary'
                                    ? this.palette().buttonBlue
                                    : this.palette().bgCard)
                                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                                  .margin({ right: 6, bottom: 4 })
                                  .onClick(() => {
                                    this.setMissingChoice(mb, 'follow_primary');
                                  })

                                Button(this.t().settingsBackupActionDisable)
                                  .constraintSize({ minHeight: 34 })
                                  .fontSize(10)
                                  .fontWeight(this.getMissingChoiceAction(mb) === 'disable_exception' ? 600 : FontWeight.Normal)
                                  .fontColor(this.getMissingChoiceAction(mb) === 'disable_exception'
                                    ? this.palette().textOnAccent
                                    : this.palette().textSecondary)
                                  .backgroundColor(this.getMissingChoiceAction(mb) === 'disable_exception'
                                    ? this.palette().errorRed
                                    : this.palette().bgCard)
                                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                                  .margin({ right: 6, bottom: 4 })
                                  .onClick(() => {
                                    this.setMissingChoice(mb, 'disable_exception');
                                  })

                                if (this.availableNodes.length > 0) {
                                  Button(this.t().settingsBackupActionRebind)
                                    .constraintSize({ minHeight: 34 })
                                    .fontSize(10)
                                    .fontWeight(this.getMissingChoiceAction(mb) === 'rebind' ? 600 : FontWeight.Normal)
                                    .fontColor(this.getMissingChoiceAction(mb) === 'rebind'
                                      ? this.palette().textOnAccent
                                      : this.palette().glowBlue)
                                    .backgroundColor(this.getMissingChoiceAction(mb) === 'rebind'
                                      ? this.palette().buttonBlue
                                      : this.palette().activeBlueBg)
                                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                                    .margin({ bottom: 4 })
                                    .onClick(() => {
                                      this.setMissingChoice(mb, 'rebind');
                                    })
                                }
                              }
                              .width('100%')

                              if (this.availableNodes.length === 0) {
                                Text(this.t().settingsBackupNoLocalNodesHint)
                                  .fontSize(10)
                                  .lineHeight(14)
                                  .fontColor(this.palette().textHint)
                                  .width('100%')
                              } else if (this.getMissingChoiceAction(mb) === 'rebind') {
                                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                                  ForEach(this.availableNodes.slice(0, 8), (node: StoredProfileMeta) => {
                                    Button(node.name)
                                      .constraintSize({ minHeight: 30 })
                                      .fontSize(10)
                                      .fontWeight(this.getMissingChoiceTargetId(mb) === node.profileId ? 600 : FontWeight.Normal)
                                      .fontColor(this.getMissingChoiceTargetId(mb) === node.profileId
                                        ? this.palette().textOnAccent
                                        : this.palette().textSecondary)
                                      .backgroundColor(this.getMissingChoiceTargetId(mb) === node.profileId
                                        ? this.palette().successGreen
                                        : this.palette().bgCard)
                                      .border({ width: 1, color: this.palette().borderHairline })
                                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                                      .margin({ right: 6, bottom: 4 })
                                      .onClick(() => {
                                        this.setMissingChoice(mb, 'rebind', node);
                                      })
                                  }, (node: StoredProfileMeta) => `rebind_${this.bindingKey(mb)}_${node.profileId}`)
                                }
                                .width('100%')
                              }
                            }
                            .width('100%')
                            .padding(8)
                            .backgroundColor(this.palette().bgCard)
                            .border({ width: 1, color: this.palette().borderHairline })
                            .borderRadius(8)
                          }, (mb: BackupMissingNodeBinding, mIdx: number) => `bmiss_${mIdx}_${this.bindingKey(mb)}_${this.getMissingChoiceAction(mb)}_${this.getMissingChoiceTargetId(mb)}`)
                        }
                        .width('100%')
                        .padding(8)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .borderRadius(8)
                      }

                      ForEach(this.getBackupConflicts(), (c: BackupConflictItem, idx: number) => {
                        Text(`• ${c.labelZh}：${c.currentValue} → ${c.incomingValue}`)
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
                        Button(this.t().settingsBackupConfirmRestoreBtn)
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(12)
                          .fontWeight(600)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().successGreen)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .layoutWeight(1)
                          .onClick(() => {
                            this.restoreInputDraft = '';
                            this.onConfirmEncryptedRestore(this.backupMissingChoices.slice());
                          })

                        Button(this.t().settingsBackupCancelRestoreBtn)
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

              Text(this.t().settingsClearHistoryHint)
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .width('100%')

              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                Button(this.t().settingsClearTrafficBtn)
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

                Button(this.t().settingsClearLogsBtn)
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

                Button(this.t().settingsClearLatencyBtn)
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
                    Button(this.t().settingsConfirmClearBtn)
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
                    Button(this.t().settingsCancelBtn)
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
            this.buildSectionEyebrow(this.t().settingsAboutTitle)

            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Column({ space: 3 }) {
                  Text(this.t().settingsLicensesTitle)
                    .fontSize(15)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text(this.t().settingsLicensesDesc)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showLicenseDetails ? this.t().diagHidePreview : this.t().diagShowPreview)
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
              .accessibilityText(this.t().settingsLicensesTitle)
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
            Text(this.t().settingsSystemLimitNote)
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

          // Real Installed Version Footer (read dynamically via bundleManager, NEVER hardcoded beta string)
          Column({ space: 3 }) {
            Text(`LinkFlow ${this.appVersionDisplay}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.palette().textMuted)
            Text(this.t().settingsCoreEngineFooter)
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
