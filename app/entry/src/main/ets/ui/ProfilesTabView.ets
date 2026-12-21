import type {
  ClashCompatibilityPreview,
  ClashGroupModelResult,
  ClashGroupPreviewItem,
  ClashGroupRemapChoice,
  ClashGroupRemapEntry,
  ClashRuleCommitPayload,
  ClashRulePreviewItem
} from '../core/AirportSubscriptionParser';
import { ClashGroupRuntime } from '../core/ClashGroupRuntime';
import type { ClashCompatMatrixRow, ClashGroupNodeOption, ClashGroupViewRow } from '../core/ClashGroupRuntime';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type {
  ClashExecutableGroupRecord,
  ClashGroupMemberRef,
  ClashUnsupportedGroupRecord
} from '../core/ClashProxyGroupManager';
import type {
  ClashGroupsStoreDocument,
  ClashSourceGroupsDocument
} from '../core/ClashProxyGroupStore';
import { BatchLatencyScope } from '../core/BatchLatencyTestCoordinator';
import { ImportPreviewGuard } from '../core/ImportPreviewGuard';
import type { ImportRequestToken } from '../core/ImportPreviewGuard';
import { ProfileConfigManager } from '../core/ProfileConfigManager';
import type { AuthorizedOutboundProfile, AuthorizedProxyProtocol, RealityProfile } from '../core/ProfileConfigManager';
import { ProfileFileImport } from '../core/ProfileFileImport';
import type { ProfileFileImportPlan, ProfileFileReadResult } from '../core/ProfileFileImport';
import { ProfileImportParser } from '../core/ProfileImportParser';
import type {
  ImportSourceKind,
  ParsedProfileCandidate,
  ProfileImportPreview
} from '../core/ProfileImportParser';
import { ProfileStore } from '../core/ProfileStore';
import type {
  ProfileLatencyDisplayState,
  ProfileSortMode,
  StoredProfileMeta,
  StoredSubscriptionMeta,
  SubscriptionQuotaInfo,
  SubscriptionRefreshDiff
} from '../core/ProfileStore';
import { LocaleManager } from '../core/LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS, SubscriptionCheckSchedule } from '../core/SubscriptionCheckSchedule';
import type { SubscriptionBackoffEntry, SubscriptionCheckScheduleView } from '../core/SubscriptionCheckSchedule';
import { SubscriptionQuotaEvaluator } from '../core/SubscriptionQuotaEvaluator';
import type { SubscriptionQuotaEvaluation } from '../core/SubscriptionQuotaEvaluator';
import { ClientFormatters, ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct ProfilesTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  @Prop profiles: Array<StoredProfileMeta> = [];
  @Prop allSavedProfiles: Array<StoredProfileMeta> = [];
  @Prop subscriptions: Array<StoredSubscriptionMeta> = [];
  /** Running failure back-offs of subscription checks (in memory only, from the refresh coordinator). */
  @Prop subscriptionBackoffUntil: Array<SubscriptionBackoffEntry> = [];
  @Prop selectedProfileId: string = '';
  @Prop searchQuery: string = '';
  @Prop sortMode: ProfileSortMode = 'recent';
  @Prop availableOnly: boolean = false;
  @Prop @Watch('onImportModalVisibilityChanged') showImportModal: boolean = false;
  @Prop isFetchingSubscription: boolean = false;
  @Prop isScanningQr: boolean = false;
  @Prop isSwitchingProfile: boolean = false;
  @Prop isDeletingBusy: boolean = false;
  @Prop checkingLatencyProfileId: string = '';
  @Prop batchLatencyRunning: boolean = false;
  @Prop batchLatencyProgressText: string = '';
  @Prop smartPickRunning: boolean = false;
  @Prop smartPickProgressText: string = '';
  @Prop failoverPinned: boolean = false;
  @Prop pendingRefreshDiff: SubscriptionRefreshDiff | null = null;
  @Prop pendingRefreshAffectedApps: Array<string> = [];
  @Prop statusBannerText: string = '';
  @Prop statusBannerIsError: boolean = false;
  @Prop existingDedupHashes: Array<string> = [];
  @Prop existingDirectDomains: Array<string> = [];
  @Prop existingProxyDomains: Array<string> = [];
  @Prop existingDirectExactDomains: Array<string> = [];
  @Prop existingProxyExactDomains: Array<string> = [];
  @Prop clashGroupsDoc: ClashGroupsStoreDocument = {
    schemaVersion: 1,
    activeSourceId: '',
    activeGroupId: '',
    sources: []
  };
  @Prop clashGroupDedicatedConflictNote: string = '';

  onSearchChange: (q: string) => void = () => {};
  onCycleSortMode: () => void = () => {};
  onToggleAvailableOnly: (availableOnly: boolean) => void = () => {};
  onSelectProfile: (profileId: string) => void = () => {};
  onToggleFavoriteProfile: (profileId: string) => void = () => {};
  onCheckProfileLatency: (profileId: string) => void = () => {};
  onStartBatchLatencyTest: (profileIds: Array<string>, scopeLabel: string) => void = () => {};
  onCancelBatchLatencyTest: () => void = () => {};
  onSmartPickFastestNode: () => void = () => {};
  onCancelSmartPickFastestNode: () => void = () => {};
  onStartSmartPick: (profileIds: Array<string>, scopeLabel: string) => void = () => {};
  onRenameProfile: (profileId: string, newName: string) => void = () => {};
  onDeleteProfile: (profileId: string) => void = () => {};
  getProfileReferencedApps: (profileId: string) => Array<string> = () => [];
  onRefreshSubscription: (sourceId: string) => void = () => {};
  onToggleSubscriptionAutoRefresh: (sourceId: string, enabled: boolean) => void = () => {};
  onSetSubscriptionCheckInterval: (sourceId: string, intervalHours: number) => void = () => {};
  onConfirmSubscriptionRefresh: () => void = () => {};
  onCancelSubscriptionRefresh: () => void = () => {};
  onDeleteSubscription: (sourceId: string) => void = () => {};
  getSubscriptionReferencedApps: (sourceId: string) => Array<string> = () => [];
  onImportClashCompatibleRules: (
    directDomains: Array<string>,
    proxyDomains: Array<string>,
    directExactDomains: Array<string>,
    proxyExactDomains: Array<string>
  ) => void = () => {};
  onToggleImportModal: (open: boolean) => void = () => {};
  onPrivacyModeChanged: (enabled: boolean) => void = () => {};
  onRequestQrScan: (
    onResult: (ok: boolean, canceled: boolean, rawText: string, errMsg: string) => void
  ) => void = () => {};
  onRequestImportFile: (
    onResult: (res: ProfileFileReadResult) => void
  ) => void = () => {};
  onCommitParsedCandidates: (
    candidates: Array<ParsedProfileCandidate>,
    sourceKind: ImportSourceKind,
    clashRules?: ClashRuleCommitPayload,
    clashYamlText?: string,
    clashGroups?: ClashGroupModelResult
  ) => boolean = () => false;
  // Clash proxy groups (rows prepared by the page; every action is a tap).
  @Prop clashGroupRows: Array<ClashGroupViewRow> = [];
  @State private savedClashGroupsExpanded: boolean = false;
  @State private clashMatrixExpanded: boolean = false;
  @State private clashPickKey: string = '';
  onClashGroupPick: (sourceId: string, groupName: string, profileId: string) => void = () => {};
  onClashGroupSmartPick: (sourceId: string, groupName: string) => void = () => {};
  onClashGroupUseAsFailover: (sourceId: string, groupName: string) => void = () => {};
  onClashGroupDecide: (sourceId: string, groupName: string, decision: string) => void = () => {};
  onFetchAndPreviewSubscription: (
    url: string,
    subName: string,
    saveUrlForRefresh: boolean,
    onResult: (
      ok: boolean,
      body: string,
      errMsg: string,
      suggestedTitle: string,
      quotaInfo?: SubscriptionQuotaInfo
    ) => void
  ) => void = () => {};
  onCommitSubscriptionCandidates: (
    subName: string,
    httpsUrl: string,
    saveUrlForRefresh: boolean,
    candidates: Array<ParsedProfileCandidate>,
    quotaInfo?: SubscriptionQuotaInfo,
    clashRules?: ClashRuleCommitPayload,
    clashYamlText?: string,
    clashGroups?: ClashGroupModelResult
  ) => boolean = () => false;
  onSelectClashGroupMember: (sourceId: string, groupId: string, memberKey: string) => void = () => {};
  onToggleActiveClashGroup: (sourceId: string, groupId: string) => void = () => {};
  onToggleAllowClashUrlTest: (enabled: boolean) => void = () => {};

  private pendingClashYamlRaw: string = '';
  @State private routeGroupsExpanded: boolean = false;

  // Request-versioned preview guard preventing A-slow B-fast cross-source contamination
  private readonly previewGuard: ImportPreviewGuard = new ImportPreviewGuard();

  // Single-Input Universal Auto-Import State (NO upfront category/protocol/type selector!)
  @State private universalInput: string = '';
  @State private maskSensitiveInput: boolean = true;
  @State private subNameInput: string = '';
  // Default FALSE: never persist subscription URL in vault unless user explicitly opts in
  @State private saveSubUrlInVault: boolean = false;
  // Default FALSE: never auto-import Clash domain rules unless user explicitly opts in
  @State private importClashRulesOptIn: boolean = false;
  @State private clashGroupRemaps: Array<ClashGroupRemapEntry> = [];
  @State private clashGroupsExpanded: boolean = false;
  @State private pendingHttpsUrl: string = '';
  @State private pendingQuotaInfo: SubscriptionQuotaInfo | undefined = undefined;
  @State private resolvedSaveKind: ImportSourceKind = 'single_uri';
  @State private previewResult: ProfileImportPreview | null = null;
  @State private localFetchInFlight: boolean = false;
  @State private isReadingImportFile: boolean = false;
  @State private importFeedback: string = '';
  @State private importFeedbackError: boolean = false;
  @State private pendingMaskedHost: string = '';
  @State private showImportOptions: boolean = false;
  @State private showImportDetails: boolean = false;
  @State private showProfileTools: boolean = false;
  @State private expandedSubscription: string = '';
  @State private expandedProfile: string = '';

  // Collapsed Advanced Fallback: Manual single-node form
  @State private showAdvancedManualFallback: boolean = false;
  @State private manualName: string = '';
  @State private manualProtocol: AuthorizedProxyProtocol = 'vless';
  @State private manualServer: string = '';
  @State private manualPort: string = '443';
  @State private manualCredential: string = '';
  @State private manualSni: string = '';
  @State private manualRealityEnabled: boolean = true;
  @State private manualPublicKey: string = '';
  @State private manualShortId: string = '';
  @State private manualFingerprint: string = 'chrome';
  @State private manualFlow: string = 'xtls-rprx-vision';

  // Inline rename / 2-step delete confirmations (profile AND subscription)
  @State private renamingId: string = '';
  @State private renameDraft: string = '';
  @State private confirmDeleteId: string = '';
  @State private confirmDeleteSubId: string = '';

  aboutToAppear(): void {
    if (this.showImportModal) {
      this.onPrivacyModeChanged(true);
    }
  }

  aboutToDisappear(): void {
    this.clearImportForm();
    this.onCancelBatchLatencyTest();
    this.onPrivacyModeChanged(false);
  }

  onImportModalVisibilityChanged(): void {
    if (this.showImportModal) {
      this.onPrivacyModeChanged(true);
    } else {
      this.clearImportForm();
      this.onPrivacyModeChanged(false);
    }
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private buildExistingHashSet(): Set<string> {
    const set: Set<string> = new Set<string>();
    for (let i = 0; i < this.existingDedupHashes.length; i++) {
      set.add(this.existingDedupHashes[i]);
    }
    return set;
  }

  private sortModeLabel(): string {
    const b: LocalizedStringsBundle = this.t();
    if (this.sortMode === 'name') {
      return b.profilesSortName;
    }
    if (this.sortMode === 'latency') {
      return b.profilesSortLatency;
    }
    return b.profilesSortRecent;
  }

  private clearImportForm(): void {
    this.previewGuard.onCancelledOrClosed();
    this.pendingMaskedHost = '';
    this.showImportOptions = false;
    this.showImportDetails = false;
    this.clashGroupsExpanded = false;
    this.universalInput = '';
    this.maskSensitiveInput = true;
    this.subNameInput = '';
    this.saveSubUrlInVault = false;
    this.importClashRulesOptIn = false;
    this.clashGroupRemaps = [];
    this.pendingClashYamlRaw = '';
    this.pendingHttpsUrl = '';
    this.pendingQuotaInfo = undefined;
    this.resolvedSaveKind = 'single_uri';
    this.previewResult = null;
    this.localFetchInFlight = false;
    this.importFeedback = '';
    this.importFeedbackError = false;
    this.showAdvancedManualFallback = false;
    this.manualName = '';
    this.manualServer = '';
    this.manualPort = '443';
    this.manualCredential = '';
    this.manualSni = '';
    this.manualPublicKey = '';
    this.manualShortId = '';
  }

  private label(zh: string, traditional: string, en: string): string {
    return this.locale === 'en' ? en : (this.locale === 'zh-Hant' ? traditional : zh);
  }

  // Local recognition only. The one network entry is the explicit subscription button.
  private onImportTextChanged(value: string): void {
    const bulkPaste: boolean = value.length > this.universalInput.length + 1;
    this.clearImportForm();
    this.universalInput = value;
    this.maskSensitiveInput = bulkPaste || value.length === 0;
    if (bulkPaste) {
      this.runUniversalPreview();
    }
  }

  private canAddWithoutReview(preview: ProfileImportPreview): boolean {
    if (!preview.valid || preview.candidates.length === 0 || preview.invalidCount > 0 ||
      preview.truncatedCount > 0 || preview.duplicateCount > 0 || preview.warnings.length > 0 ||
      preview.errors.length > 0 || preview.requiresExplicitFetch === true) {
      return false;
    }
    if (preview.clashCompatibility !== undefined &&
      (preview.clashCompatibility.hasRules || preview.clashCompatibility.hasProxyGroups)) {
      return false;
    }
    const model: ClashGroupModelResult | undefined = preview.clashGroupModel;
    if (model !== undefined && (model.truncated || model.groups.length > 0 || model.ruleCount > 0 ||
      model.providerNames.length > 0 || model.duplicateGroupNames.length > 0)) {
      return false;
    }
    return !preview.candidates.some((node: ParsedProfileCandidate): boolean => node.profile.tlsInsecure === true);
  }

  private confirmImportAction(): void {
    if (!this.showImportModal || this.localFetchInFlight || this.isScanningQr || this.isReadingImportFile) {
      return;
    }
    if (this.previewResult !== null && this.previewResult.valid) {
      this.confirmSavePreview();
      return;
    }
    if (this.pendingHttpsUrl.length > 0) {
      this.triggerHttpsSubscriptionPreview(this.pendingHttpsUrl, this.pendingMaskedHost, true);
      return;
    }
    this.maskSensitiveInput = true;
    this.runUniversalPreview();
  }

  private confirmImportLabel(): string {
    if (this.localFetchInFlight) {
      return this.label('正在读取…', '正在讀取…', 'Reading…');
    }
    if (this.previewResult !== null && this.previewResult.valid) {
      return this.label('确认添加', '確認新增', 'Confirm');
    }
    if (this.pendingHttpsUrl.length > 0) {
      return this.label('确认读取并添加', '確認讀取並新增', 'Fetch and add');
    }
    return this.label('识别内容', '辨識內容', 'Check input');
  }


  private needsImportReview(): boolean {
    return this.previewResult !== null && this.previewResult.valid && !this.canAddWithoutReview(this.previewResult);
  }

  private importSummary(): string {
    if (this.previewResult !== null && this.previewResult.valid && this.previewResult.candidates.length > 0) {
      const count: number = this.previewResult.candidates.length;
      return count === 1 ? this.previewResult.candidates[0].displayName :
        count.toString() + this.label(' 个节点', ' 個節點', ' nodes');
    }
    return this.pendingMaskedHost;
  }

  private reviewNotice(): string {
    if (this.previewResult !== null &&
      this.previewResult.candidates.some((node: ParsedProfileCandidate): boolean => node.profile.tlsInsecure === true)) {
      return this.label('有节点跳过证书校验，连接可能被窃听。', '有節點跳過憑證驗證，連線可能被竊聽。',
        'Some nodes skip certificate checks. Connections may be intercepted.');
    }
    return this.label('请核对以下内容，再确认添加。', '請核對以下內容，再確認新增。', 'Review the details before adding.');
  }

  private editImportText(): void {
    const input: string = this.universalInput;
    this.clearImportForm();
    this.universalInput = input;
    this.maskSensitiveInput = false;
  }
  private subscriptionSchedule(sub: StoredSubscriptionMeta): SubscriptionCheckScheduleView {
    return SubscriptionCheckSchedule.describe(
      sub,
      Date.now(),
      SubscriptionCheckSchedule.findBackoffUntilMs(this.subscriptionBackoffUntil, sub.sourceId)
    );
  }

  private checkIntervalLabel(hours: number): string {
    if (hours >= 168 && hours % 24 === 0) {
      return LocaleManager.fillCount(this.t().subCheckIntervalDays, hours / 24);
    }
    return LocaleManager.fillCount(this.t().subCheckIntervalHours, hours);
  }

  private subscriptionLastCheckedLine(sub: StoredSubscriptionMeta): string {
    const view: SubscriptionCheckScheduleView = this.subscriptionSchedule(sub);
    if (view.lastCheckedAtMs <= 0) {
      return this.t().subCheckNeverChecked;
    }
    return LocaleManager.fillTemplate(
      this.t().subCheckLastChecked,
      ['time'],
      [SubscriptionCheckSchedule.formatClock(view.lastCheckedAtMs, Date.now())]
    );
  }

  // Empty while automatic checks are off. A running failure back-off is shown instead of the
  // regular next-check time, because nothing is retried before it ends.
  private subscriptionNextCheckLine(sub: StoredSubscriptionMeta): string {
    const view: SubscriptionCheckScheduleView = this.subscriptionSchedule(sub);
    if (!view.enabled) {
      return '';
    }
    if (view.backoffUntilMs > 0) {
      return LocaleManager.fillTemplate(
        this.t().subCheckBackoffUntil,
        ['time'],
        [SubscriptionCheckSchedule.formatClock(view.backoffUntilMs, Date.now())]
      );
    }
    if (view.isDueNow) {
      return this.t().subCheckDueNow;
    }
    return LocaleManager.fillTemplate(
      this.t().subCheckNextEarliest,
      ['time'],
      [SubscriptionCheckSchedule.formatClock(view.nextEarliestAtMs, Date.now())]
    );
  }

  private formatLatencyCheckedTime(tsMs: number | undefined): string {
    if (tsMs === undefined || tsMs <= 0) {
      return '未检测';
    }
    const d: Date = new Date(tsMs);
    const hh: string = d.getHours() < 10 ? `0${d.getHours()}` : `${d.getHours()}`;
    const mm: string = d.getMinutes() < 10 ? `0${d.getMinutes()}` : `${d.getMinutes()}`;
    return `${hh}:${mm}`;
  }

  private evaluateQuota(
    uploadBytes: number | undefined,
    downloadBytes: number | undefined,
    totalBytes: number | undefined,
    expireAtSec: number | undefined
  ): SubscriptionQuotaEvaluation {
    return SubscriptionQuotaEvaluator.evaluate({
      uploadBytes: uploadBytes,
      downloadBytes: downloadBytes,
      totalBytes: totalBytes,
      expireAtSec: expireAtSec
    });
  }

  private formatQuotaSummaryLine(
    uploadBytes: number | undefined,
    downloadBytes: number | undefined,
    totalBytes: number | undefined,
    expireAtSec: number | undefined
  ): string {
    const hasAnyField: boolean =
      (uploadBytes !== undefined && uploadBytes >= 0) ||
      (downloadBytes !== undefined && downloadBytes >= 0) ||
      (totalBytes !== undefined && totalBytes > 0) ||
      (expireAtSec !== undefined && expireAtSec > 0);
    if (!hasAnyField) {
      return '';
    }
    return this.evaluateQuota(uploadBytes, downloadBytes, totalBytes, expireAtSec).summaryLineZh;
  }

  private computeQuotaRatioPercent(
    uploadBytes: number | undefined,
    downloadBytes: number | undefined,
    totalBytes: number | undefined
  ): number {
    const evalRes: SubscriptionQuotaEvaluation = this.evaluateQuota(uploadBytes, downloadBytes, totalBytes, undefined);
    if (!evalRes.hasQuotaData) {
      return -1;
    }
    return Math.min(100, Math.max(2, evalRes.usedPercent));
  }

  private getCurrentVisibleProfileIds(): Array<string> {
    return BatchLatencyScope.collectFilteredProfileIds(this.profiles);
  }

  private filteredTestLabel(): string {
    return LocaleManager.fillCount(this.t().profilesTestFilteredCount, this.getCurrentVisibleProfileIds().length);
  }

  private subscriptionTestLabel(sourceId: string): string {
    return LocaleManager.fillCount(
      this.t().profilesTestSubscriptionCount,
      this.getProfileIdsForSubscription(sourceId).length
    );
  }

  // `profiles` is already narrowed by the search box and "reachable only"; a subscription test
  // must cover every saved node of that subscription, untested and failed ones included.
  private getProfileIdsForSubscription(sourceId: string): Array<string> {
    return BatchLatencyScope.collectSourceProfileIds(this.allSavedProfiles, sourceId);
  }

  private setClashGroupRemap(groupName: string, remap: ClashGroupRemapChoice): void {
    const keyUpper: string = groupName.trim().toUpperCase();
    const next: Array<ClashGroupRemapEntry> = [];
    let replaced: boolean = false;
    for (let i = 0; i < this.clashGroupRemaps.length; i++) {
      const item: ClashGroupRemapEntry = this.clashGroupRemaps[i];
      if (item.groupName.trim().toUpperCase() === keyUpper) {
        next.push({ groupName: groupName, remap: remap });
        replaced = true;
      } else {
        next.push(item);
      }
    }
    if (!replaced) {
      next.push({ groupName: groupName, remap: remap });
    }
    this.clashGroupRemaps = next;
  }

  private getAppliedClashGroupRemap(grp: ClashGroupPreviewItem): ClashGroupRemapChoice {
    if (grp.appliedRemap !== undefined) {
      return grp.appliedRemap;
    }
    return grp.defaultRemap !== undefined ? grp.defaultRemap : 'skip';
  }

  private getReconciledClashCompatibility(): ClashCompatibilityPreview | null {
    if (this.previewResult === null || this.previewResult.clashCompatibility === undefined) {
      return null;
    }
    const compat: ClashCompatibilityPreview = this.previewResult.clashCompatibility;
    if (!compat.hasProxyGroups && !compat.hasRules) {
      return null;
    }
    return ProfileImportParser.reconcileClashCompatibilityWithExisting(
      compat,
      this.existingDirectDomains,
      this.existingProxyDomains,
      this.existingDirectExactDomains,
      this.existingProxyExactDomains,
      this.clashGroupRemaps
    );
  }

  private getReconciledClashSkippedRules(): Array<ClashRulePreviewItem> {
    const compat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    if (compat === null) {
      return [];
    }
    const out: Array<ClashRulePreviewItem> = [];
    for (let i = 0; i < compat.rules.length; i++) {
      if (!compat.rules[i].importable || compat.rules[i].conflictsWithExisting) {
        out.push(compat.rules[i]);
      }
      if (out.length >= 6) {
        break;
      }
    }
    return out;
  }

  private getReconciledClashGroups(): Array<ClashGroupPreviewItem> {
    const compat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    if (compat === null) {
      return [];
    }
    return this.clashGroupsExpanded ? compat.groups : compat.groups.slice(0, 6);
  }

  private getTotalClashGroupCount(): number {
    const compat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    return compat !== null ? compat.groups.length : 0;
  }

  private hasImportableClashDomains(): boolean {
    const compat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    if (compat === null) {
      return false;
    }
    const exactCount: number = (compat.importableDirectExactDomains !== undefined ? compat.importableDirectExactDomains.length : 0) +
      (compat.importableProxyExactDomains !== undefined ? compat.importableProxyExactDomains.length : 0);
    return compat.importableDirectDomains.length + compat.importableProxyDomains.length + exactCount > 0;
  }

  private getClashCompatSummary(): string {
    const compat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    return compat !== null ? compat.summaryZh : '';
  }

  private getClashCompatWarnings(): Array<string> {
    const compat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    return compat !== null ? compat.warnings.slice(0, 5) : [];
  }

  private formatQuotaWarningBadge(sub: StoredSubscriptionMeta): string {
    const evalRes: SubscriptionQuotaEvaluation = this.evaluateQuota(
      sub.uploadBytes,
      sub.downloadBytes,
      sub.totalBytes,
      sub.expireAtSec
    );
    return evalRes.warningBadgeZh;
  }

  private isQuotaCritical(sub: StoredSubscriptionMeta): boolean {
    const evalRes: SubscriptionQuotaEvaluation = this.evaluateQuota(
      sub.uploadBytes,
      sub.downloadBytes,
      sub.totalBytes,
      sub.expireAtSec
    );
    return evalRes.quotaStatus === 'exhausted' || evalRes.expiryStatus === 'expired';
  }

  private protocolBadgeLetter(item: StoredProfileMeta): string {
    if (item.hasReality) {
      return 'R';
    }
    if (item.protocol === 'vmess') {
      return 'M';
    }
    if (item.protocol === 'tuic') {
      return 'U';
    }
    return item.protocol.substring(0, 1).toUpperCase();
  }

  private formatNodeProtocolLine(item: StoredProfileMeta): string {
    let proto: string = item.protocol.toUpperCase();
    if (item.hasReality) {
      proto = `${proto} REALITY`;
    }
    if (item.transportType !== undefined && item.transportType !== 'tcp') {
      proto = `${proto} · ${item.transportType.toUpperCase()}`;
    } else if (item.ssPluginName !== undefined && item.ssPluginName.length > 0) {
      proto = `${proto} · OBFS`;
    } else if (item.hy2ObfsType !== undefined && item.hy2ObfsType.length > 0) {
      proto = `${proto} · OBFS`;
    }
    return `已授权 ${item.maskedServer}:${item.serverPort} · ${proto}`;
  }

  private signalBarCount(item: StoredProfileMeta): number {
    const state: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(item);
    if (!state.isCurrentlyAvailable || state.effectiveMs <= 0) {
      return 0;
    }
    if (state.effectiveMs <= 160) {
      return 3;
    }
    if (state.effectiveMs <= 360) {
      return 2;
    }
    return 1;
  }

  private signalActiveColor(item: StoredProfileMeta): string {
    const p: ThemePalette = this.palette();
    const state: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(item);
    if (state.effectiveStatus === 'verified_ok') {
      return state.effectiveMs <= 220 ? p.successGreen : p.warnAmber;
    }
    if (state.effectiveStatus === 'tcp_ok') {
      return p.glowBlue;
    }
    if (state.effectiveStatus === 'legacy_unverified') {
      return p.warnAmber;
    }
    if (state.effectiveStatus === 'tcp_failed' || state.effectiveStatus === 'verified_failed') {
      return p.errorRed;
    }
    return p.borderSubtle;
  }

  private formatNodeLatencyPrimary(item: StoredProfileMeta): string {
    if (this.checkingLatencyProfileId === item.profileId) {
      return this.t().profilesLatencyTesting;
    }
    const state: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(item);
    if (state.effectiveStatus === 'verified_ok') {
      return `${this.t().profilesLatencyVerifiedPrefix} ${state.effectiveMs}ms`;
    }
    if (state.effectiveStatus === 'tcp_ok') {
      return `TCP ${state.effectiveMs}ms`;
    }
    if (state.effectiveStatus === 'legacy_unverified') {
      return `${this.t().profilesLatencyLegacyReview} ${state.effectiveMs}ms`;
    }
    if (state.effectiveStatus === 'tcp_failed') {
      return this.t().profilesLatencyTcpUnreachable;
    }
    if (state.effectiveStatus === 'verified_failed') {
      return this.t().profilesLatencyUnreachable;
    }
    // UDP nodes have no port result to show; without a real-channel result they are simply not verified.
    return state.tcpNotApplicable === true ? this.t().profilesLatencyNotVerified : this.t().profilesLatencyUnknown;
  }

  private formatNodeLatencySecondary(item: StoredProfileMeta): string {
    const state: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(item);
    if (state.effectiveStatus === 'tcp_failed') {
      const timePart: string = this.formatLatencyCheckedTime(state.tcpCheckedAtMs > 0 ? state.tcpCheckedAtMs : state.latestCheckedAtMs);
      if (state.hasNewerTcpFailureOverVerified) {
        return `${this.t().profilesLatencyNewerTcpFailedSub} · ${timePart}`;
      }
      return timePart;
    }
    if (state.effectiveStatus === 'verified_failed') {
      const timePart: string = this.formatLatencyCheckedTime(state.verifiedCheckedAtMs > 0 ? state.verifiedCheckedAtMs : state.latestCheckedAtMs);
      if (state.hasNewerVerifiedFailureOverTcp) {
        return `${this.t().profilesLatencyNewerVerifiedFailedSub} · ${timePart}`;
      }
      return timePart;
    }
    if (state.effectiveStatus === 'verified_ok') {
      const verTimePart: string = this.formatLatencyCheckedTime(state.verifiedCheckedAtMs > 0 ? state.verifiedCheckedAtMs : state.latestCheckedAtMs);
      if (state.tcpMs > 0) {
        const tcpTimePart: string = state.tcpCheckedAtMs > 0 ? ` (${this.formatLatencyCheckedTime(state.tcpCheckedAtMs)})` : '';
        return `${this.t().profilesLatencyVerifiedSub} ${verTimePart} · TCP ${state.tcpMs}ms${tcpTimePart}`;
      }
      return `${this.t().profilesLatencyVerifiedSub} · ${verTimePart}`;
    }
    if (state.effectiveStatus === 'tcp_ok') {
      const tcpTimePart: string = this.formatLatencyCheckedTime(state.tcpCheckedAtMs > 0 ? state.tcpCheckedAtMs : state.latestCheckedAtMs);
      return `${this.t().profilesLatencyTcpOnlySub} · ${tcpTimePart}`;
    }
    if (state.effectiveStatus === 'legacy_unverified') {
      return state.latestCheckedAtMs > 0
        ? `${this.t().profilesLatencyLegacyReviewSub} · ${this.formatLatencyCheckedTime(state.latestCheckedAtMs)}`
        : this.t().profilesLatencyLegacyReviewSub;
    }
    if (state.tcpNotApplicable === true) {
      return this.t().profilesLatencyNeedsConnectSub;
    }
    return this.formatLatencyCheckedTime(state.latestCheckedAtMs);
  }

  private triggerQrScanFromPanel(): void {
    if (this.isScanningQr || this.isReadingImportFile || this.localFetchInFlight) {
      return;
    }
    const scanVersion: number = this.previewGuard.getInputVersion();
    this.onRequestQrScan((ok: boolean, canceled: boolean, rawText: string, errMsg: string) => {
      if (canceled || !this.showImportModal || scanVersion !== this.previewGuard.getInputVersion()) {
        return;
      }
      if (!ok) {
        this.importFeedback = errMsg.length > 0 ? errMsg : '扫码未识别到有效内容，请重试或改为粘贴导入。';
        this.importFeedbackError = true;
        return;
      }
      this.clearImportForm();
      this.universalInput = rawText;
      this.maskSensitiveInput = true;
      this.pendingQuotaInfo = undefined;
      this.localFetchInFlight = false;

      const preview: ProfileImportPreview = ProfileImportParser.parseQrScanInput(
        rawText,
        this.buildExistingHashSet()
      );
      if (
        preview.suggestedSubName !== undefined &&
        preview.suggestedSubName.length > 0 &&
        this.subNameInput.trim().length === 0
      ) {
        this.subNameInput = preview.suggestedSubName;
      }

      // Security rule: QR scan NEVER auto-fetches HTTPS subscription URLs without explicit tap!
      if (preview.requiresExplicitFetch === true && preview.normalizedHttpsUrl !== undefined && preview.normalizedHttpsUrl.length > 0) {
        this.resolvedSaveKind = 'https_subscription';
        this.pendingHttpsUrl = preview.normalizedHttpsUrl;
        this.pendingClashYamlRaw = '';
        this.previewResult = null;
        this.pendingMaskedHost = preview.maskedSubscriptionHost ?? '';
        this.importFeedback = '';
        this.importFeedbackError = false;
        return;
      }

      this.resolvedSaveKind = preview.sourceKind;
      this.pendingHttpsUrl = '';
      this.pendingClashYamlRaw = preview.clashCompatibility !== undefined && preview.clashCompatibility.hasProxyGroups
        ? rawText
        : '';
      this.previewResult = preview;
      this.importFeedbackError = !preview.valid;
      this.importFeedback = preview.valid ? '' : (preview.duplicateCount > 0 ? '这些节点已经添加过。' : '未找到可用节点，请检查二维码。');
    });
  }

  // "Import from file": the user picks one file with the system picker. Its text goes through the
  // same preview as pasted text and is saved only after the usual explicit confirmation.
  private triggerFileImportFromPanel(): void {
    if (this.isReadingImportFile || this.isScanningQr || this.localFetchInFlight) {
      return;
    }
    this.isReadingImportFile = true;
    const fileVersion: number = this.previewGuard.getInputVersion();
    this.onRequestImportFile((res: ProfileFileReadResult) => {
      this.isReadingImportFile = false;
      if (!this.showImportModal || fileVersion !== this.previewGuard.getInputVersion()) {
        // The panel was closed while the picker was open: drop the result instead of reviving it.
        return;
      }
      if (res.cancelled) {
        // Cancelling changes nothing, not even what is already typed or previewed in this panel.
        return;
      }
      if (!res.ok) {
        this.importFeedback = `${ProfileFileImport.describeError(res.errorCode, this.t())} ${this.t().profilesImportFileUnchanged}`;
        this.importFeedbackError = true;
        return;
      }
      this.clearImportForm();
      // Keep the paste box light: a large file is previewed below, not echoed into the text field.
      this.universalInput = res.text.length <= 2000 ? res.text : '';
      this.maskSensitiveInput = true;

      const plan: ProfileFileImportPlan = ProfileFileImport.planFromText(res.text, this.buildExistingHashSet());
      if (plan.suggestedSubName.length > 0 && this.subNameInput.trim().length === 0) {
        this.subNameInput = plan.suggestedSubName;
      }
      if (plan.action === 'needs_explicit_fetch') {
        // Nothing is requested here: the address is only staged for the user's own explicit tap.
        this.resolvedSaveKind = 'https_subscription';
        this.pendingHttpsUrl = plan.stagedHttpsUrl;
        this.pendingClashYamlRaw = '';
        this.previewResult = null;
        this.pendingMaskedHost = plan.maskedHost;
        this.importFeedback = '';
        this.importFeedbackError = false;
        return;
      }
      const preview: ProfileImportPreview | null = plan.preview;
      if (preview === null) {
        return;
      }
      this.resolvedSaveKind = preview.sourceKind;
      this.pendingHttpsUrl = '';
      this.pendingClashYamlRaw = preview.clashCompatibility !== undefined && preview.clashCompatibility.hasProxyGroups
        ? res.text
        : '';
      this.previewResult = preview;
      this.importFeedbackError = !preview.valid;
      this.importFeedback = preview.valid ? '' : (preview.duplicateCount > 0 ? '这些节点已经添加过。' : this.t().profilesImportFileErrNotText);
    });
  }

  private runUniversalPreview(): void {
    this.previewGuard.onModeSwitched();
    this.pendingMaskedHost = '';
    this.showImportDetails = false;
    this.pendingQuotaInfo = undefined;
    this.localFetchInFlight = false;
    this.previewResult = null;
    this.importClashRulesOptIn = false;
    this.clashGroupRemaps = [];
    const preview: ProfileImportPreview = ProfileImportParser.parseUniversalInput(
      this.universalInput,
      this.buildExistingHashSet()
    );

    if (
      preview.suggestedSubName !== undefined &&
      preview.suggestedSubName.length > 0 &&
      this.subNameInput.trim().length === 0
    ) {
      this.subNameInput = preview.suggestedSubName;
    }

    if (preview.requiresExplicitFetch && preview.normalizedHttpsUrl !== undefined && preview.normalizedHttpsUrl.length > 0) {
      this.resolvedSaveKind = 'https_subscription';
      this.pendingHttpsUrl = preview.normalizedHttpsUrl;
      this.pendingClashYamlRaw = '';
      this.pendingMaskedHost = preview.maskedSubscriptionHost ?? '';
      this.importFeedback = '';
      this.importFeedbackError = false;
      return;
    }
    this.resolvedSaveKind = preview.sourceKind;
    this.pendingHttpsUrl = '';
    this.pendingClashYamlRaw = preview.clashCompatibility !== undefined && preview.clashCompatibility.hasProxyGroups
      ? this.universalInput
      : '';
    this.previewResult = preview;
    this.importFeedbackError = !preview.valid;
    this.importFeedback = preview.valid ? '' : (preview.duplicateCount > 0
      ? '这些节点已经添加过。'
      : (preview.detectedKind === 'http_rejected' ? '请使用 HTTPS 订阅地址。' : '未识别到有效配置，请检查粘贴内容。'));
  }

  private triggerHttpsSubscriptionPreview(normalizedUrl: string, maskedHost: string, quickAdd: boolean = false): void {
    if (this.localFetchInFlight || !this.showImportModal) {
      return;
    }
    const reqToken: ImportRequestToken = this.previewGuard.beginAsyncRequest();
    this.localFetchInFlight = true;
    this.pendingQuotaInfo = undefined;
    this.clashGroupRemaps = [];
    this.importClashRulesOptIn = false;
    this.pendingClashYamlRaw = '';
    this.pendingMaskedHost = maskedHost;
    this.importFeedback = '';
    this.importFeedbackError = false;
    this.previewResult = null;
    this.onFetchAndPreviewSubscription(
      normalizedUrl,
      this.subNameInput.trim(),
      this.saveSubUrlInVault,
      (
        ok: boolean,
        body: string,
        errMsg: string,
        suggestedTitle: string,
        quotaInfo?: SubscriptionQuotaInfo
      ) => {
        // Strict A-slow B-fast guard: discard late response if input edited, cancelled, or newer request started
        if (!this.previewGuard.tryAcceptResponse(reqToken) || !this.showImportModal ||
          (quickAdd && this.pendingHttpsUrl !== normalizedUrl)) {
          return;
        }
        this.localFetchInFlight = false;
        if (!ok) {
          this.previewResult = null;
          this.pendingQuotaInfo = undefined;
          this.pendingClashYamlRaw = '';
          this.importFeedback = errMsg.length > 0 ? errMsg : '无法读取订阅，请重试。';
          this.importFeedbackError = true;
          return;
        }
        this.pendingQuotaInfo = quotaInfo;
        if (suggestedTitle.length > 0 && this.subNameInput.trim().length === 0) {
          this.subNameInput = suggestedTitle;
        }
        const preview: ProfileImportPreview = ProfileImportParser.parseImportContent(
          body,
          'https_subscription',
          this.buildExistingHashSet()
        );
        this.clashGroupRemaps = [];
        this.importClashRulesOptIn = false;
        this.pendingClashYamlRaw = preview.clashCompatibility !== undefined && preview.clashCompatibility.hasProxyGroups
          ? body
          : '';
        this.previewResult = preview;
        this.importFeedbackError = !preview.valid;
        if (!preview.valid) {
          this.importFeedback = preview.duplicateCount > 0 ? '这些节点已经添加过。' : '订阅中没有可用节点，请检查链接。';
          return;
        }
        this.importFeedback = '';
        if (quickAdd && this.canAddWithoutReview(preview)) {
          this.confirmSavePreview();
        }
      }
    );
  }

  private runManualFallbackPreview(): void {
    this.previewGuard.onModeSwitched();
    this.localFetchInFlight = false;
    this.pendingQuotaInfo = undefined;
    this.pendingClashYamlRaw = '';
    const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
    prof.protocol = this.manualProtocol;
    prof.server = this.manualServer.trim();
    prof.serverPort = Number(this.manualPort.trim());
    prof.credential = this.manualCredential.trim();
    prof.serverName = this.manualSni.trim();
    prof.tlsEnabled = this.manualProtocol !== 'shadowsocks';
    if (this.manualProtocol === 'vless' && this.manualRealityEnabled) {
      const reality: RealityProfile = {
        publicKey: this.manualPublicKey.trim(),
        shortId: this.manualShortId.trim(),
        fingerprint: this.manualFingerprint.trim().length > 0 ? this.manualFingerprint.trim() : 'chrome',
        flow: this.manualFlow.trim()
      };
      prof.reality = reality;
    }
    const val = ProfileConfigManager.validateProfile(prof);
    if (!val.valid) {
      this.previewResult = {
        valid: false,
        sourceKind: 'manual_form',
        decodedFromBase64: false,
        totalLinesScanned: 1,
        candidates: [],
        invalidCount: 1,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: val.errors,
        warnings: [],
        failureReasons: val.errors
      };
      this.importFeedback = val.errors.join('；');
      this.importFeedbackError = true;
      return;
    }
    const cand: ParsedProfileCandidate | null = ProfileImportParser.buildManualCandidate(this.manualName, prof);
    if (cand === null) {
      this.previewResult = null;
      this.importFeedback = '手工节点校验失败，请检查参数。';
      this.importFeedbackError = true;
      return;
    }
    const existing: Set<string> = this.buildExistingHashSet();
    if (existing.has(cand.dedupHash)) {
      this.previewResult = null;
      this.importFeedback = '该节点已存在，已自动去重并保护现有配置。';
      this.importFeedbackError = true;
      return;
    }
    this.resolvedSaveKind = 'manual_form';
    this.pendingHttpsUrl = '';
    this.previewResult = {
      valid: true,
      sourceKind: 'manual_form',
      decodedFromBase64: false,
      totalLinesScanned: 1,
      candidates: [cand],
      invalidCount: 0,
      duplicateCount: 0,
      truncatedCount: 0,
      errors: [],
      warnings: [],
      failureReasons: []
    };
    this.importFeedback = '';
    this.showAdvancedManualFallback = false;
    this.importFeedbackError = false;
  }

  private confirmSavePreview(): void {
    if (!this.showImportModal || this.localFetchInFlight || this.isReadingImportFile || this.isScanningQr ||
      this.previewResult === null || !this.previewResult.valid || this.previewResult.candidates.length === 0) {
      return;
    }
    const clashCompat: ClashCompatibilityPreview | null = this.getReconciledClashCompatibility();
    const hasExactClash: boolean = clashCompat !== null &&
      ((clashCompat.importableDirectExactDomains !== undefined && clashCompat.importableDirectExactDomains.length > 0) ||
        (clashCompat.importableProxyExactDomains !== undefined && clashCompat.importableProxyExactDomains.length > 0));
    const shouldImportClashRules: boolean = this.importClashRulesOptIn &&
      clashCompat !== null &&
      (clashCompat.importableDirectDomains.length > 0 || clashCompat.importableProxyDomains.length > 0 || hasExactClash);
    let clashPayload: ClashRuleCommitPayload | undefined = undefined;
    if (shouldImportClashRules && clashCompat !== null) {
      clashPayload = {
        directDomains: clashCompat.importableDirectDomains.slice(),
        proxyDomains: clashCompat.importableProxyDomains.slice(),
        directExactDomains: clashCompat.importableDirectExactDomains !== undefined
          ? clashCompat.importableDirectExactDomains.slice()
          : [],
        proxyExactDomains: clashCompat.importableProxyExactDomains !== undefined
          ? clashCompat.importableProxyExactDomains.slice()
          : []
      };
    }
    let ok: boolean = false;
    if (this.resolvedSaveKind === 'https_subscription' && this.pendingHttpsUrl.length > 0) {
      ok = this.onCommitSubscriptionCandidates(
        this.subNameInput.trim(),
        this.pendingHttpsUrl,
        this.saveSubUrlInVault,
        this.previewResult.candidates,
        this.pendingQuotaInfo,
        clashPayload,
        this.pendingClashYamlRaw.length > 0 ? this.pendingClashYamlRaw : undefined,
        this.previewResult.clashGroupModel
      );
    } else {
      ok = this.onCommitParsedCandidates(
        this.previewResult.candidates,
        this.resolvedSaveKind,
        clashPayload,
        this.pendingClashYamlRaw.length > 0 ? this.pendingClashYamlRaw : undefined,
        this.previewResult.clashGroupModel
      );
    }
    if (ok) {
      this.clearImportForm();
      this.onToggleImportModal(false);
    } else {
      this.importFeedback = this.t().profilesCommitFailedCheckBanner;
      this.importFeedbackError = true;
    }
  }

  // A single entry combines on-demand choices and the advanced, explicit routing mode.
  // An active routing group takes precedence over single-node and backup-list actions.
  @Builder
  private buildClashGroupsSection() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.t().clashGroupsTitle)
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.palette().textMuted)
          .layoutWeight(1)
        if (this.clashGroupsDoc.activeGroupId.length > 0) {
          Text(this.t().clashGroupsActiveBadge)
            .fontSize(11)
            .fontColor(this.palette().successGreen)
        }
        Button(this.savedClashGroupsExpanded ? '▴' : '▾')
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: ThemeMetrics.TOUCH_MIN })
          .fontSize(11)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(this.palette().bgCardSubtle)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .accessibilityText(this.t().clashGroupsTitle)
          .onClick(() => {
            this.savedClashGroupsExpanded = !this.savedClashGroupsExpanded;
            this.routeGroupsExpanded = this.clashGroupsDoc.activeGroupId.length > 0 || this.clashGroupRows.length === 0;
            this.clashPickKey = '';
          })
      }
      .width('100%')

      if (this.savedClashGroupsExpanded) {
        Text(this.t().clashGroupsIntro)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textHint)
          .width('100%')
        Button(this.clashMatrixExpanded ? `${this.t().clashGroupsMatrixToggle} ▴` : `${this.t().clashGroupsMatrixToggle} ▾`)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(11)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(this.palette().bgCardSubtle)
          .borderRadius(ThemeMetrics.INNER_RADIUS)
          .accessibilityText(this.t().clashGroupsMatrixToggle)
          .onClick(() => {
            this.clashMatrixExpanded = !this.clashMatrixExpanded;
          })
        if (this.clashMatrixExpanded) {
          ForEach(ClashGroupRuntime.compatMatrix(), (row: ClashCompatMatrixRow) => {
            Text(ClashGroupRuntime.describeMatrixRow(row, this.t()))
              .fontSize(11)
              .lineHeight(16)
              .fontColor(this.palette().textSecondary)
              .width('100%')
          }, (row: ClashCompatMatrixRow) => row.topic)
        }

        if (this.clashGroupsDoc.sources.length > 0) {
          this.buildRoutingGroupsSection()
        }
        if (this.clashGroupsDoc.activeGroupId.length === 0 && this.clashGroupRows.length > 0) {
          ForEach(this.clashGroupRows, (row: ClashGroupViewRow) => {
            Column({ space: 6 }) {
              if (row.sourceNote.length > 0 || row.sourceLabel.length > 0) {
                Text(row.sourceNote.length > 0 ? `${row.sourceLabel} · ${row.sourceNote}` : row.sourceLabel)
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(row.sourceNote.length > 0 ? this.palette().warnAmber : this.palette().textMuted)
                  .width('100%')
              }
              Text(row.title)
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')
              Text(row.stateText)
                .fontSize(11)
                .lineHeight(16)
                .fontColor(row.state === 'active_primary' || row.state === 'active_failover'
                  ? this.palette().successGreen
                  : (row.state === 'needs_decision' ? this.palette().warnAmber : this.palette().textSecondary))
                .width('100%')
                .accessibilityText(`${row.title}. ${row.stateText}`)
              if (row.issuesText.length > 0) {
                Text(row.issuesText)
                  .fontSize(10)
                  .lineHeight(15)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                if (row.canPick) {
                  Button(this.t().clashActionPick)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(11)
                    .fontColor(this.palette().glowBlue)
                    .backgroundColor(this.palette().activeBlueBg)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .margin({ right: 8, bottom: 6 })
                    .accessibilityText(LocaleManager.fillTemplate(this.t().clashActionGroupA11y, ['action', 'group'], [this.t().clashActionPick, row.groupName]))
                    .onClick(() => {
                      this.clashPickKey = this.clashPickKey === row.key ? '' : row.key;
                    })
                }
                if (row.canSmartPick) {
                  Button(this.t().clashActionSmartPick)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(11)
                    .fontColor(this.palette().glowBlue)
                    .backgroundColor(this.palette().activeBlueBg)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .margin({ right: 8, bottom: 6 })
                    .enabled(this.canStartSmartPick())
                    .accessibilityText(LocaleManager.fillTemplate(this.t().clashActionGroupA11y, ['action', 'group'], [this.t().clashActionSmartPick, row.groupName]))
                    .onClick(() => {
                      this.onClashGroupSmartPick(row.sourceId, row.groupName);
                    })
                }
                if (row.canUseAsFailover) {
                  Button(this.t().clashActionUseAsFailover)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(11)
                    .fontColor(this.palette().glowBlue)
                    .backgroundColor(this.palette().activeBlueBg)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .margin({ right: 8, bottom: 6 })
                    .enabled(!this.isSwitchingProfile && !this.smartPickRunning && !this.isDeletingBusy)
                    .accessibilityText(LocaleManager.fillTemplate(this.t().clashActionGroupA11y, ['action', 'group'], [this.t().clashActionUseAsFailover, row.groupName]))
                    .onClick(() => {
                      this.onClashGroupUseAsFailover(row.sourceId, row.groupName);
                    })
                }
                if (row.isUserDecides) {
                  Button(row.decision === 'as_select' ? `✓ ${this.t().clashActionTreatAsSelect}` : this.t().clashActionTreatAsSelect)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .backgroundColor(this.palette().bgCard)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .margin({ right: 8, bottom: 6 })
                    .accessibilityText(LocaleManager.fillTemplate(this.t().clashActionGroupA11y, ['action', 'group'], [this.t().clashActionTreatAsSelect, row.groupName]))
                    .onClick(() => {
                      this.onClashGroupDecide(row.sourceId, row.groupName, 'as_select');
                    })
                  Button(row.decision === 'skip' ? `✓ ${this.t().clashActionSkip}` : this.t().clashActionSkip)
                    .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .backgroundColor(this.palette().bgCard)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .margin({ right: 8, bottom: 6 })
                    .accessibilityText(LocaleManager.fillTemplate(this.t().clashActionGroupA11y, ['action', 'group'], [this.t().clashActionSkip, row.groupName]))
                    .onClick(() => {
                      this.onClashGroupDecide(row.sourceId, row.groupName, 'skip');
                    })
                }
              }
              .width('100%')
              if (row.canPick && this.clashPickKey === row.key) {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                  ForEach(row.options, (opt: ClashGroupNodeOption) => {
                    Button(opt.selected ? `✓ ${opt.name}` : opt.name)
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(11)
                      .fontColor(opt.selected ? this.palette().successGreen : this.palette().textPrimary)
                      .backgroundColor(this.palette().bgCard)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .margin({ right: 8, bottom: 6 })
                      .enabled(!this.isSwitchingProfile && !this.smartPickRunning && !this.isDeletingBusy)
                      .accessibilityText(LocaleManager.fillTemplate(this.t().clashActionPickA11y, ['group', 'name'], [row.groupName, opt.name]))
                      .onClick(() => {
                        this.clashPickKey = '';
                        this.onClashGroupPick(row.sourceId, row.groupName, opt.profileId);
                      })
                  }, (opt: ClashGroupNodeOption) => opt.profileId)
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(10)
            .backgroundColor(this.palette().bgCardSubtle)
            .borderRadius(ThemeMetrics.INNER_RADIUS)
          }, (row: ClashGroupViewRow) => JSON.stringify(row))
        }
      }
    }
    .width('100%')
  }

  private isActiveRoutingGroup(sourceId: string, groupId: string): boolean {
    return this.clashGroupsDoc.activeSourceId === sourceId && this.clashGroupsDoc.activeGroupId === groupId;
  }

  @Builder
  private buildRoutingGroupsSection() {
    Column({ space: 8 }) {
      Row() {
        Text(`${this.t().clashGroupsSectionTitle}（${this.clashGroupsDoc.sources.length}）`)
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.palette().textMuted)
          .layoutWeight(1)
        Button(this.routeGroupsExpanded ? '▴' : '▾')
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: ThemeMetrics.TOUCH_MIN })
          .accessibilityText(this.t().clashGroupsSectionTitle)
          .fontSize(11)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(this.palette().bgCardSubtle)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .onClick(() => { this.routeGroupsExpanded = !this.routeGroupsExpanded; })
      }
      .width('100%')
      .padding({ left: 4, top: 2 })

      if (this.routeGroupsExpanded) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.t().clashProbeOptIn)
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
            Text(this.t().clashProbeHint)
              .fontSize(10)
              .lineHeight(15)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.clashGroupsDoc.allowUrlTestProbe === true })
            .selectedColor(this.palette().primaryBlue)
            .accessibilityText(this.t().clashProbeOptIn)
            .onChange((isOn: boolean) => {
              if (isOn !== (this.clashGroupsDoc.allowUrlTestProbe === true)) {
                this.onToggleAllowClashUrlTest(isOn);
              }
            })
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(12)

        if (this.clashGroupDedicatedConflictNote.length > 0) {
          Text(this.clashGroupDedicatedConflictNote)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().warnAmber)
            .width('100%')
            .padding(10)
            .backgroundColor(this.palette().warnBg)
            .borderRadius(10)
        }

        ForEach(this.clashGroupsDoc.sources, (srcDoc: ClashSourceGroupsDocument) => {
          Column({ space: 10 }) {
            Text(srcDoc.sourceName.length > 0 ? srcDoc.sourceName : srcDoc.sourceId)
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .width('100%')

            ForEach(srcDoc.executableGroups, (grp: ClashExecutableGroupRecord) => {
              Column({ space: 6 }) {
                Row({ space: 6 }) {
                  Text(grp.name)
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                  Text(grp.groupType)
                    .fontSize(10)
                    .fontColor(this.palette().glowBlue)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .backgroundColor(this.palette().activeBlueBg)
                    .borderRadius(6)
                  if (this.isActiveRoutingGroup(srcDoc.sourceId, grp.groupId)) {
                    Text(this.t().clashGroupsActiveBadge)
                      .fontSize(10)
                      .fontWeight(600)
                      .fontColor(this.palette().successGreen)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor(this.palette().successBg)
                      .borderRadius(6)
                  }
                }
                .width('100%')

                if (grp.groupType === 'select') {
                  Flex({ wrap: FlexWrap.Wrap }) {
                    ForEach(grp.members, (mem: ClashGroupMemberRef) => {
                      Button(mem.executable ? mem.displayLabel : `${mem.displayLabel} (${mem.issueNote})`)
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                        .fontSize(11)
                        .fontWeight(grp.selectedMemberKey === mem.memberKey ? 600 : 400)
                        .fontColor(
                          !mem.executable
                            ? this.palette().textHint
                            : (grp.selectedMemberKey === mem.memberKey
                              ? this.palette().textOnAccent
                              : this.palette().textSecondary)
                        )
                        .backgroundColor(
                          grp.selectedMemberKey === mem.memberKey
                            ? this.palette().primaryBlue
                            : this.palette().bgCardSubtle
                        )
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .margin({ right: 6, bottom: 6 })
                        .enabled(mem.executable && !this.smartPickRunning && !this.isSwitchingProfile && !this.isDeletingBusy)
                        .onClick(() => {
                          this.onSelectClashGroupMember(srcDoc.sourceId, grp.groupId, mem.memberKey);
                        })
                    }, (mem: ClashGroupMemberRef) => `${grp.groupId}_${mem.memberKey}_${mem.executable ? 1 : 0}`)
                  }
                  .width('100%')
                } else {
                  Text(`url-test · ${grp.urlTestIntervalSec}s · ±${grp.urlTestToleranceMs}ms`)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                }

                Button(
                  this.isActiveRoutingGroup(srcDoc.sourceId, grp.groupId)
                    ? this.t().clashGroupsDeactivateBtn
                    : this.t().clashGroupsActivateBtn
                )
                  .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                  .fontSize(11)
                  .fontWeight(600)
                  .fontColor(
                    this.isActiveRoutingGroup(srcDoc.sourceId, grp.groupId)
                      ? this.palette().warnAmber
                      : this.palette().glowBlue
                  )
                  .backgroundColor(
                    this.isActiveRoutingGroup(srcDoc.sourceId, grp.groupId)
                      ? this.palette().warnBg
                      : this.palette().activeBlueBg
                  )
                  .borderRadius(8)
                  .enabled(!this.smartPickRunning && !this.isSwitchingProfile && !this.isDeletingBusy)
                  .onClick(() => {
                    this.onToggleActiveClashGroup(
                      srcDoc.sourceId,
                      this.isActiveRoutingGroup(srcDoc.sourceId, grp.groupId) ? '' : grp.groupId
                    );
                  })
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().bgCardSubtle)
              .borderRadius(10)
            }, (grp: ClashExecutableGroupRecord) => `${grp.groupId}_${grp.selectedMemberKey}_${this.isActiveRoutingGroup(srcDoc.sourceId, grp.groupId) ? 1 : 0}`)

            if (srcDoc.unsupportedGroups.length > 0) {
              Column({ space: 4 }) {
                Text(this.t().clashGroupsUnsupportedTitle)
                  .fontSize(11)
                  .fontWeight(600)
                  .fontColor(this.palette().warnAmber)
                  .width('100%')
                ForEach(srcDoc.unsupportedGroups, (ug: ClashUnsupportedGroupRecord) => {
                  Text(`• ${ug.name} (${ug.rawType})：${ug.reasonMessage}`)
                    .fontSize(10)
                    .lineHeight(15)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                }, (ug: ClashUnsupportedGroupRecord) => `${srcDoc.sourceId}_ug_${ug.name}_${ug.reasonCode}`)
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().warnBg)
              .borderRadius(10)
            }
          }
          .width('100%')
          .padding(ThemeMetrics.CARD_PAD)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.CARD_RADIUS)
        }, (srcDoc: ClashSourceGroupsDocument) => `${srcDoc.sourceId}_${srcDoc.updatedAtMs}_${this.clashGroupsDoc.activeGroupId}`)
      }
    }
    .width('100%')
  }

  @Builder
  private buildRadioIndicator(selected: boolean) {
    Row() {
      if (selected) {
        Image($r('app.media.ic_check'))
          .width(12)
          .height(12)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().textOnAccent)
      }
    }
    .width(22)
    .height(22)
    .borderRadius(11)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(selected ? this.palette().primaryBlue : Color.Transparent)
    .border({
      width: selected ? 0 : 1.5,
      color: this.palette().borderSubtle
    })
  }

  @Builder
  private buildSignalBars(item: StoredProfileMeta) {
    Row({ space: 2 }) {
      Column()
        .width(3)
        .height(6)
        .borderRadius(1.5)
        .backgroundColor(
          this.signalBarCount(item) >= 1 ||
          ProfileStore.evaluateLatencyDisplayState(item).effectiveStatus === 'tcp_failed' ||
          ProfileStore.evaluateLatencyDisplayState(item).effectiveStatus === 'verified_failed'
            ? this.signalActiveColor(item)
            : this.palette().borderSubtle
        )
      Column()
        .width(3)
        .height(10)
        .borderRadius(1.5)
        .backgroundColor(
          this.signalBarCount(item) >= 2
            ? this.signalActiveColor(item)
            : this.palette().borderSubtle
        )
      Column()
        .width(3)
        .height(14)
        .borderRadius(1.5)
        .backgroundColor(
          this.signalBarCount(item) >= 3
            ? this.signalActiveColor(item)
            : this.palette().borderSubtle
        )
    }
    .alignItems(VerticalAlign.Bottom)
    .height(14)
  }

  @Builder
  private buildRefreshDiffPreviewCard(diff: SubscriptionRefreshDiff) {
    Column({ space: 10 }) {
      Text(`${this.t().profilesRefreshDiffTitle} · ${diff.sourceName}`)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
        .width('100%')

      Text(`+${diff.addedCount} · ~${diff.updatedCount} · -${diff.removedCount} · =${diff.unchangedCount}${diff.duplicateOtherSourceCount > 0 ? ` · dup ${diff.duplicateOtherSourceCount}` : ''}`)
        .fontSize(12)
        .fontWeight(600)
        .fontColor(this.palette().glowBlue)
        .lineHeight(18)
        .width('100%')

      if (diff.selectedProfileWillBeRemoved) {
        Text(this.t().profilesRefreshSelectedRemovedWarn)
          .fontSize(11)
          .lineHeight(17)
          .fontColor(this.palette().warnAmber)
          .width('100%')
          .padding(10)
          .backgroundColor(this.palette().warnBg)
          .border({ width: 1, color: this.palette().warnBorder })
          .borderRadius(ThemeMetrics.PILL_RADIUS)
      }

      if (this.pendingRefreshAffectedApps.length > 0) {
        Text(`${this.t().profilesRefreshAffectedAppsNotePrefix}${this.pendingRefreshAffectedApps.join('、')}${this.t().profilesRefreshAffectedAppsNoteSuffix}`)
          .fontSize(11)
          .lineHeight(17)
          .fontColor(this.palette().warnAmber)
          .width('100%')
          .padding(10)
          .backgroundColor(this.palette().warnBg)
          .border({ width: 1, color: this.palette().warnBorder })
          .borderRadius(ThemeMetrics.PILL_RADIUS)
      }

      if (diff.clashGroupDeltaSummary !== undefined && diff.clashGroupDeltaSummary.length > 0) {
        Text(diff.clashGroupDeltaSummary)
          .fontSize(11)
          .lineHeight(17)
          .fontColor(diff.activeClashGroupRemoved === true ? this.palette().errorRed : this.palette().warnAmber)
          .width('100%')
          .padding(10)
          .backgroundColor(diff.activeClashGroupRemoved === true ? this.palette().errorBg : this.palette().warnBg)
          .border({
            width: 1,
            color: diff.activeClashGroupRemoved === true ? this.palette().errorBorder : this.palette().warnBorder
          })
          .borderRadius(ThemeMetrics.PILL_RADIUS)
      }

      if (diff.addedNames.length > 0) {
        Text(`+ ${diff.addedNames.slice(0, 4).join(', ')}${diff.addedNames.length > 4 ? ` (+${diff.addedNames.length - 4})` : ''}`)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().successGreen)
          .width('100%')
      }

      if (diff.updatedNames.length > 0) {
        Text(`~ ${diff.updatedNames.slice(0, 4).join(', ')}${diff.updatedNames.length > 4 ? ` (+${diff.updatedNames.length - 4})` : ''}`)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().glowBlue)
          .width('100%')
      }

      if (diff.removedNames.length > 0) {
        Text(`- ${diff.removedNames.slice(0, 4).join(', ')}${diff.removedNames.length > 4 ? ` (+${diff.removedNames.length - 4})` : ''}`)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().errorRed)
          .width('100%')
      }

      Row({ space: 8 }) {
        Button(this.t().profilesRefreshConfirmBtn)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.palette().textOnAccent)
          .backgroundColor(this.palette().buttonBlue)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .layoutWeight(1)
          .accessibilityText(this.t().profilesRefreshConfirmBtn)
          .onClick(() => {
            this.onConfirmSubscriptionRefresh();
          })

        Button(this.t().profilesRefreshCancelBtn)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(this.palette().bgCardSubtle)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .layoutWeight(1)
          .accessibilityText(this.t().profilesRefreshCancelBtn)
          .onClick(() => {
            this.onCancelSubscriptionRefresh();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD)
    .backgroundColor(this.palette().bgCard)
    .border({ width: 1.5, color: this.palette().primaryBlue })
    .borderRadius(ThemeMetrics.CARD_RADIUS)
    .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
  }

  @Builder
  private buildImportDetails() {
    Column({ space: 8 }) {
      // Preview + Failure Reasons Card (always truthful: valid count, dedup count, invalid count & sanitized reasons)
      if (this.previewResult !== null) {
        Column({ space: 8 }) {
          Text(`识别统计：有效 ${this.previewResult.candidates.length} 条 · 去重 ${this.previewResult.duplicateCount} 条 · 失败/跳过 ${this.previewResult.invalidCount} 条${this.previewResult.detectedFormatLabel !== undefined && this.previewResult.detectedFormatLabel.length > 0 ? ` · ${this.previewResult.detectedFormatLabel}` : (this.previewResult.decodedFromBase64 ? ' · Base64 已解码' : '')}`)
            .fontSize(11)
            .lineHeight(16)
            .fontWeight(600)
            .fontColor(this.previewResult.valid ? this.palette().glowBlue : this.palette().errorRed)
            .width('100%')

          if (this.pendingQuotaInfo !== undefined &&
            this.formatQuotaSummaryLine(
              this.pendingQuotaInfo.uploadBytes,
              this.pendingQuotaInfo.downloadBytes,
              this.pendingQuotaInfo.totalBytes,
              this.pendingQuotaInfo.expireAtSec
            ).length > 0) {
            Text(`订阅额度：${this.formatQuotaSummaryLine(
              this.pendingQuotaInfo.uploadBytes,
              this.pendingQuotaInfo.downloadBytes,
              this.pendingQuotaInfo.totalBytes,
              this.pendingQuotaInfo.expireAtSec
            )}`)
              .fontSize(11)
              .fontColor(this.palette().textSecondary)
              .width('100%')
          }

          if (this.previewResult.warnings.length > 0) {
            ForEach(this.previewResult.warnings.slice(0, 3), (warnText: string, wIdx: number) => {
              Text(`提示：${warnText}`)
                .fontSize(11)
                .lineHeight(16)
                .fontColor(this.palette().warnAmber)
                .width('100%')
            }, (warnText: string, wIdx: number) => `warn_${wIdx}_${warnText}`)
          }

          if (this.previewResult.failureReasons !== undefined && this.previewResult.failureReasons.length > 0) {
            Column({ space: 4 }) {
              Text('失败/跳过原因（已脱敏）：')
                .fontSize(11)
                .fontWeight(600)
                .fontColor(this.palette().warnAmber)
                .width('100%')
              ForEach(this.previewResult.failureReasons.slice(0, 6), (reason: string, idx: number) => {
                Text(`• ${reason}`)
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')
              }, (reason: string, idx: number) => `fail_${idx}_${reason}`)
              if (this.previewResult.failureReasons.length > 6) {
                Text(`… 另有 ${this.previewResult.failureReasons.length - 6} 条失败原因已折叠`)
                  .fontSize(10)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(10)
            .backgroundColor(this.palette().warnBg)
            .border({ width: 1, color: this.palette().warnBorder })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
          }

          if (this.previewResult.valid && this.previewResult.candidates.length > 0) {
            Column({ space: 4 }) {
              ForEach(this.previewResult.candidates.slice(0, 6), (cand: ParsedProfileCandidate) => {
                Row({ space: 8 }) {
                  Text(cand.displayName)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${cand.profile.protocol.toUpperCase()}${cand.profile.transport !== undefined && cand.profile.transport.type !== 'tcp' ? `/${cand.profile.transport.type.toUpperCase()}` : ''} · ${cand.maskedServer}:${cand.profile.serverPort}`)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .width('100%')
                .padding({ top: 5, bottom: 5 })
              }, (cand: ParsedProfileCandidate) => cand.dedupHash)
            }
            .width('100%')

            if (this.previewResult.candidates.length > 6) {
              Text(`… 以及其余 ${this.previewResult.candidates.length - 6} 条已通过校验的节点`)
                .fontSize(11)
                .fontColor(this.palette().textHint)
                .width('100%')
            }

            // Clash proxy-groups & rules compatibility preview (opt-in OFF by default; never silently changes egress)
            if (this.getReconciledClashCompatibility() !== null) {
              Column({ space: 6 }) {
                Text(this.t().profilesClashPreviewTitle)
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .width('100%')
                Text(this.getClashCompatSummary())
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(this.palette().glowBlue)
                  .width('100%')

                ForEach(this.getReconciledClashGroups(), (grp: ClashGroupPreviewItem, gIdx: number) => {
                  Column({ space: 4 }) {
                    Text(`• 分组「${grp.name}」(${grp.groupType}，${grp.memberCount} 项)：${grp.reason}`)
                      .fontSize(10)
                      .lineHeight(15)
                      .fontColor(grp.requiresGroupRemap === true && this.getAppliedClashGroupRemap(grp) !== 'skip'
                        ? this.palette().glowBlue
                        : this.palette().warnAmber)
                      .width('100%')

                    if (grp.requiresGroupRemap === true) {
                      Row({ space: 6 }) {
                        Button('跳过')
                          .constraintSize({ minHeight: 32 })
                          .fontSize(10)
                          .fontWeight(this.getAppliedClashGroupRemap(grp) === 'skip' ? 600 : FontWeight.Normal)
                          .fontColor(this.getAppliedClashGroupRemap(grp) === 'skip'
                            ? this.palette().textOnAccent
                            : this.palette().textSecondary)
                          .backgroundColor(this.getAppliedClashGroupRemap(grp) === 'skip'
                            ? this.palette().buttonBlue
                            : this.palette().bgCardSubtle)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .accessibilityText(`将策略组 ${grp.name} 设为跳过`)
                          .onClick(() => {
                            this.setClashGroupRemap(grp.name, 'skip');
                          })

                        Button('跟随主节点')
                          .constraintSize({ minHeight: 32 })
                          .fontSize(10)
                          .fontWeight(this.getAppliedClashGroupRemap(grp) === 'follow_primary' ? 600 : FontWeight.Normal)
                          .fontColor(this.getAppliedClashGroupRemap(grp) === 'follow_primary'
                            ? this.palette().textOnAccent
                            : this.palette().textSecondary)
                          .backgroundColor(this.getAppliedClashGroupRemap(grp) === 'follow_primary'
                            ? this.palette().buttonBlue
                            : this.palette().bgCardSubtle)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .accessibilityText(`将策略组 ${grp.name} 显式重映射为跟随主节点`)
                          .onClick(() => {
                            this.setClashGroupRemap(grp.name, 'follow_primary');
                          })

                        Button('直连')
                          .constraintSize({ minHeight: 32 })
                          .fontSize(10)
                          .fontWeight(this.getAppliedClashGroupRemap(grp) === 'direct' ? 600 : FontWeight.Normal)
                          .fontColor(this.getAppliedClashGroupRemap(grp) === 'direct'
                            ? this.palette().textOnAccent
                            : this.palette().textSecondary)
                          .backgroundColor(this.getAppliedClashGroupRemap(grp) === 'direct'
                            ? this.palette().buttonBlue
                            : this.palette().bgCardSubtle)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .accessibilityText(`将策略组 ${grp.name} 显式重映射为直连`)
                          .onClick(() => {
                            this.setClashGroupRemap(grp.name, 'direct');
                          })
                      }
                      .width('100%')
                    }
                  }
                  .width('100%')
                }, (grp: ClashGroupPreviewItem, gIdx: number) => `cgrp_${gIdx}_${grp.name}_${this.getAppliedClashGroupRemap(grp)}`)

                if (this.getTotalClashGroupCount() > 6) {
                  Button(
                    this.clashGroupsExpanded
                      ? this.t().profilesClashCollapseGroupsBtn
                      : `${this.t().profilesClashExpandGroupsPrefix}${this.getTotalClashGroupCount()}${this.t().profilesClashExpandGroupsSuffix}`
                  )
                    .width('100%')
                    .constraintSize({ minHeight: 34 })
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().glowBlue)
                    .backgroundColor(this.palette().activeBlueBg)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                    .onClick(() => {
                      this.clashGroupsExpanded = !this.clashGroupsExpanded;
                    })
                }

                ForEach(this.getClashCompatWarnings(), (cw: string, cwIdx: number) => {
                  Text(`注意：${cw}`)
                    .fontSize(10)
                    .lineHeight(15)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                }, (cw: string, cwIdx: number) => `cw_${cwIdx}_${cw}`)

                if (this.getReconciledClashSkippedRules().length > 0) {
                  Column({ space: 2 }) {
                    Text('已跳过或冲突的规则（节选）：')
                      .fontSize(10)
                      .fontWeight(600)
                      .fontColor(this.palette().textMuted)
                      .width('100%')
                    ForEach(this.getReconciledClashSkippedRules(), (cr: ClashRulePreviewItem, rIdx: number) => {
                      Text(`• ${cr.ruleType}${cr.pattern.length > 0 ? `,${cr.pattern}` : ''}：${cr.conflictsWithExisting ? cr.conflictDetail : cr.reason}`)
                        .fontSize(10)
                        .lineHeight(15)
                        .fontColor(cr.conflictsWithExisting ? this.palette().errorRed : this.palette().textMuted)
                        .width('100%')
                    }, (cr: ClashRulePreviewItem, rIdx: number) => `cr_${rIdx}_${cr.rawLine}`)
                  }
                  .width('100%')
                }

                if (this.hasImportableClashDomains()) {
                  Row({ space: 8 }) {
                    Column({ space: 2 }) {
                      Text('同时导入兼容的网站规则（默认关闭）')
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                      Text('仅追加无冲突的 DOMAIN / DOMAIN-SUFFIX 规则，不覆盖现有手动规则，不切换当前出站节点。')
                        .fontSize(10)
                        .lineHeight(15)
                        .fontColor(this.palette().textMuted)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    Toggle({ type: ToggleType.Switch, isOn: this.importClashRulesOptIn })
                      .selectedColor(this.palette().primaryBlue)
                      .accessibilityText('是否导入兼容的 Clash 域名规则')
                      .onChange((on: boolean) => {
                        this.importClashRulesOptIn = on;
                      })
                  }
                  .width('100%')
                  .padding({ top: 4 })
                  .alignItems(VerticalAlign.Center)
                }
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
            }
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor(this.palette().bgCardSubtle)
        .border({
          width: 1,
          color: this.previewResult.valid ? this.palette().primaryBlue : this.palette().errorBorder
        })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
      }
    }
    .width('100%')
  }

  @Builder
  private buildImportPanel() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.t().profilesImportTitle)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        Button(this.t().profilesCancelBtn)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 64 })
          .fontSize(12)
          .fontColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgCardSubtle)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .accessibilityText(this.t().profilesCancelImportA11y)
          .onClick(() => {
            this.clearImportForm();
            this.onToggleImportModal(false);
          })
      }
      .width('100%')

      if (!this.showAdvancedManualFallback) {
        if (this.pendingHttpsUrl.length > 0 && (this.previewResult === null || !this.previewResult.valid)) {
          Text(this.pendingMaskedHost)
            .fontSize(19).fontWeight(600).fontColor(this.palette().textPrimary)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.saveSubUrlInVault
            ? this.label('确认后读取并加密保存地址。', '確認後讀取並加密儲存網址。', 'Fetch and store the link encrypted.')
            : this.label('确认后读取一次，不保存地址。', '確認後讀取一次，不儲存網址。', 'Fetch once without saving the link.'))
            .fontSize(13).fontColor(this.palette().textMuted)
        } else if (this.previewResult !== null && this.previewResult.valid) {
          Text(this.importSummary())
            .fontSize(19).fontWeight(600).fontColor(this.palette().textPrimary)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.needsImportReview()) {
            Text(this.reviewNotice()).fontSize(13).fontColor(this.palette().warnAmber)
          }
        } else if (this.universalInput.length === 0 || !this.maskSensitiveInput) {
          TextArea({
            placeholder: this.label('粘贴订阅链接、节点或配置内容', '貼上訂閱連結、節點或設定內容', 'Paste a subscription, node or configuration'),
            text: this.universalInput
          })
            .height(98)
            .fontSize(15)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .copyOption(CopyOptions.None)
            .enableAutoFill(false)
            .width('100%')
            .onChange((value: string) => { this.onImportTextChanged(value); })
          Text(this.t().profilesPrivacyShieldNote)
            .fontSize(12).fontColor(this.palette().textMuted).width('100%')
        }
      }

      if (this.importFeedback.length > 0) {
        Text(this.importFeedback)
          .fontColor(this.importFeedbackError ? this.palette().errorRed : this.palette().textSecondary)
          .fontSize(13).width('100%')
      }

      if (!this.showAdvancedManualFallback) {
        if (this.needsImportReview() || this.showImportDetails) {
          this.buildImportDetails()
        }

        if (this.pendingHttpsUrl.length > 0 || (this.previewResult !== null && this.previewResult.valid) ||
          (this.universalInput.trim().length > 0 && !this.maskSensitiveInput)) {
          Button(this.confirmImportLabel())
            .width('100%').constraintSize({ minHeight: 50 }).fontSize(16).fontWeight(600)
            .fontColor(this.palette().textOnAccent).backgroundColor(this.palette().buttonBlue)
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .enabled(!this.localFetchInFlight && !this.isScanningQr && !this.isReadingImportFile)
            .onClick(() => { this.confirmImportAction(); })
        }

        if (this.universalInput.length > 0 || this.pendingHttpsUrl.length > 0 || this.previewResult !== null) {
          Row({ space: 8 }) {
            if (this.maskSensitiveInput && this.universalInput.length > 0) {
              Button(this.t().profilesRevealInputBtn)
                .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(13)
                .backgroundColor(this.palette().bgCardSubtle).fontColor(this.palette().textMuted)
                .layoutWeight(1).onClick(() => { this.editImportText(); })
            }
            Button(this.t().profilesClearRepasteBtn)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(13)
              .backgroundColor(this.palette().bgCardSubtle).fontColor(this.palette().glowBlue)
              .layoutWeight(1).onClick(() => { this.clearImportForm(); })
          }
          .width('100%')
        } else {
          Button(this.isReadingImportFile ? this.t().profilesImportFileReading : this.t().profilesImportFromFileBtn)
            .width('100%').constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(14).fontColor(this.palette().glowBlue).backgroundColor(this.palette().activeBlueBg)
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .enabled(!this.isReadingImportFile && !this.isScanningQr && !this.localFetchInFlight)
            .onClick(() => { this.triggerFileImportFromPanel(); })
        }

        Button(this.label('更多选项', '更多選項', 'More options') + (this.showImportOptions ? '  ▴' : '  ▾'))
          .fontSize(13).fontColor(this.palette().textMuted).backgroundColor(this.palette().bgCard)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .enabled(!this.localFetchInFlight)
          .onClick(() => { this.showImportOptions = !this.showImportOptions; })
      }

      if (this.showImportOptions) {
        if (this.pendingHttpsUrl.length > 0) {
          Column({ space: 8 }) {
            TextInput({ placeholder: '订阅名称（可选）', text: this.subNameInput })
              .height(ThemeMetrics.TOUCH_MIN)
              .fontSize(13)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textHint)
              .backgroundColor(this.palette().bgInput)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .onChange((v: string) => {
                this.subNameInput = v;
              })

            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('加密保存地址供更新（默认关闭）')
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text(this.saveSubUrlInVault
                  ? '已开启，可手动更新。'
                  : '关闭后不保存地址。')
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.saveSubUrlInVault })
                .enabled(!this.localFetchInFlight)
                .selectedColor(this.palette().primaryBlue)
                .accessibilityText('加密保存订阅地址供更新开关')
                .onChange((on: boolean) => {
                  this.saveSubUrlInVault = on;
                })
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.palette().bgCardSubtle)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
          }
          .width('100%')
        }

        if (this.pendingHttpsUrl.length > 0 && (this.previewResult === null || !this.previewResult.valid)) {
          Button(this.label('仅读取并预览', '僅讀取並預覽', 'Preview only'))
            .width('100%').constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(14)
            .fontColor(this.palette().glowBlue).backgroundColor(this.palette().activeBlueBg)
            .enabled(!this.localFetchInFlight)
            .onClick(() => { this.triggerHttpsSubscriptionPreview(this.pendingHttpsUrl, this.pendingMaskedHost); })
        } else if (this.previewResult !== null && !this.needsImportReview()) {
          Button(this.label('查看详情', '檢視詳情', 'Show details') + (this.showImportDetails ? '  ▴' : '  ▾'))
            .width('100%').constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(14)
            .fontColor(this.palette().glowBlue).backgroundColor(this.palette().activeBlueBg)
            .onClick(() => { this.showImportDetails = !this.showImportDetails; })
        }
        Row() {
          Text('手动填写节点')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.palette().textMuted)
            .layoutWeight(1)
          Text(this.showAdvancedManualFallback ? '收起 ▴' : '展开 ▾')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.palette().glowBlue)
        }
        .width('100%')
        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          const open: boolean = !this.showAdvancedManualFallback;
          this.clearImportForm();
          this.showImportOptions = true;
          this.showAdvancedManualFallback = open;
        })

        if (this.showAdvancedManualFallback) {
          Column({ space: 8 }) {
            Row({ space: 4 }) {
              this.buildProtoPill('VLESS', 'vless')
              this.buildProtoPill('VMess', 'vmess')
              this.buildProtoPill('Trojan', 'trojan')
              this.buildProtoPill('HY2', 'hysteria2')
              this.buildProtoPill('SS', 'shadowsocks')
            }
            .width('100%')
            .padding(3)
            .backgroundColor(this.palette().segmentedTrackBg)
            .borderRadius(ThemeMetrics.INNER_RADIUS)

            TextInput({ placeholder: '显示名称（例如：新加坡 01）', text: this.manualName })
              .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
              .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
              .onChange((v: string) => { this.manualName = v; })

            Row({ space: 8 }) {
              TextInput({ placeholder: '服务器域名或 IP', text: this.manualServer })
                .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
                .enableAutoFill(false).copyOption(CopyOptions.None)
                .layoutWeight(3)
                .onChange((v: string) => { this.manualServer = v; })
              TextInput({ placeholder: '端口', text: this.manualPort })
                .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
                .layoutWeight(1)
                .onChange((v: string) => { this.manualPort = v; })
            }
            .width('100%')

            TextInput({ placeholder: (this.manualProtocol === 'vless' || this.manualProtocol === 'vmess') ? 'UUID（已遮挡）' : '密码 / 凭据（已遮挡）', text: this.manualCredential })
              .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None)
              .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
              .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
              .onChange((v: string) => { this.manualCredential = v; })

            if (this.manualProtocol !== 'shadowsocks') {
              TextInput({ placeholder: 'SNI 域名', text: this.manualSni })
                .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
                .onChange((v: string) => { this.manualSni = v; })
            }

            if (this.manualProtocol === 'vless') {
              Row() {
                Text('启用 REALITY')
                  .fontSize(13).fontColor(this.palette().textSecondary).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.manualRealityEnabled })
                  .selectedColor(this.palette().primaryBlue)
                  .onChange((on: boolean) => { this.manualRealityEnabled = on; })
              }
              .width('100%')
              .padding({ left: 2, right: 2 })

              if (this.manualRealityEnabled) {
                TextInput({ placeholder: 'REALITY 公钥 (43 位 Base64URL，已遮挡)', text: this.manualPublicKey })
                  .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None)
                  .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                  .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
                  .onChange((v: string) => { this.manualPublicKey = v; })
                Row({ space: 8 }) {
                  TextInput({ placeholder: 'Short ID (十六进制)', text: this.manualShortId })
                    .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                    .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
                    .enableAutoFill(false).copyOption(CopyOptions.None)
                    .layoutWeight(1)
                    .onChange((v: string) => { this.manualShortId = v; })
                  TextInput({ placeholder: 'uTLS 模拟特征', text: this.manualFingerprint })
                    .height(ThemeMetrics.TOUCH_MIN).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                    .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(ThemeMetrics.PILL_RADIUS)
                    .layoutWeight(1)
                    .onChange((v: string) => { this.manualFingerprint = v; })
                }
                .width('100%')
              }
            }

            Button('校验手动节点并预览')
              .width('100%').constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(13).fontWeight(600)
              .fontColor(this.palette().glowBlue).backgroundColor(this.palette().activeBlueBg)
              .border({ width: 1, color: this.palette().primaryBlue }).borderRadius(ThemeMetrics.PILL_RADIUS)
              .onClick(() => { this.runManualFallbackPreview(); })
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD)
    .backgroundColor(this.palette().bgCard)
    .border({ width: 1.5, color: this.palette().primaryBlue })
    .borderRadius(ThemeMetrics.CARD_RADIUS)
    .shadow({ radius: 14, color: this.palette().cardShadow, offsetX: 0, offsetY: 3 })
  }

  @Builder
  private buildProtoPill(label: string, proto: AuthorizedProxyProtocol) {
    Text(label)
      .fontSize(11)
      .fontWeight(this.manualProtocol === proto ? 600 : FontWeight.Normal)
      .fontColor(this.manualProtocol === proto ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: 38 })
      .backgroundColor(this.manualProtocol === proto ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(9)
      .layoutWeight(1)
      .onClick(() => {
        this.manualProtocol = proto;
      })
  }

  private t(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.locale);
  }

  private canStartSmartPick(): boolean {
    return !this.smartPickRunning && !this.batchLatencyRunning && !this.isDeletingBusy &&
      !this.isSwitchingProfile && !this.failoverPinned && this.clashGroupsDoc.activeGroupId.length === 0;
  }

  private filteredPick(): boolean {
    return this.availableOnly || this.searchQuery.trim().length > 0;
  }

  @Builder
  private buildProfileFilterButtons() {
    Button(`${this.sortModeLabel()}`)
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 84 })
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.palette().textSecondary)
      .backgroundColor(this.palette().bgCard)
      .border({ width: 1, color: this.palette().borderHairline })
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .layoutWeight(this.layoutMetrics.shouldWrapActionRow ? 0 : 1)
      .margin({ right: this.layoutMetrics.shouldWrapActionRow ? 8 : 0, bottom: this.layoutMetrics.shouldWrapActionRow ? 6 : 0 })
      .accessibilityText(this.sortModeLabel())
      .onClick(() => {
        this.onCycleSortMode();
      })

    Button(this.availableOnly ? `✓ ${this.t().profilesAvailableOnly}` : this.t().profilesAvailableOnly)
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 84 })
      .fontSize(12)
      .fontWeight(this.availableOnly ? 600 : FontWeight.Medium)
      .fontColor(this.availableOnly ? this.palette().successGreen : this.palette().textSecondary)
      .backgroundColor(this.availableOnly ? this.palette().successBg : this.palette().bgCard)
      .border({
        width: 1,
        color: this.availableOnly ? this.palette().successGreen : this.palette().borderHairline
      })
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .layoutWeight(this.layoutMetrics.shouldWrapActionRow ? 0 : 1)
      .margin({ right: this.layoutMetrics.shouldWrapActionRow ? 8 : 0, bottom: this.layoutMetrics.shouldWrapActionRow ? 6 : 0 })
      .accessibilityText(this.t().profilesAvailableOnly)
      .onClick(() => {
        this.onToggleAvailableOnly(!this.availableOnly);
      })

    Button(this.batchLatencyRunning && !this.smartPickRunning ? this.t().profilesBatchTestCancel : this.t().profilesBatchTestAction)
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 84 })
      .fontSize(12)
      .fontWeight(600)
      .fontColor(this.batchLatencyRunning ? this.palette().errorRed : this.palette().glowBlue)
      .backgroundColor(this.batchLatencyRunning ? this.palette().errorBg : this.palette().activeBlueBg)
      .border({
        width: 1,
        color: this.batchLatencyRunning ? this.palette().errorBorder : this.palette().primaryBlue
      })
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .margin({ bottom: this.layoutMetrics.shouldWrapActionRow ? 6 : 0 })
      .enabled(!this.smartPickRunning && (this.batchLatencyRunning || (this.profiles.length > 0 && !this.isDeletingBusy)))
      .accessibilityText(this.batchLatencyRunning
        ? this.t().profilesBatchTestCancel
        : `${this.filteredTestLabel()}. ${this.t().profilesTestFilteredHint}`)
      .onClick(() => {
        if (this.batchLatencyRunning) {
          this.onCancelBatchLatencyTest();
        } else {
          this.onStartBatchLatencyTest(this.getCurrentVisibleProfileIds(), this.t().profilesTestFilteredScope);
        }
      })

    Button(this.smartPickRunning ? this.t().smartPickCancelBtn
      : (this.filteredPick() ? this.t().smartPickAction : this.t().smartPickFastestBtn))
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 84 })
      .fontSize(12)
      .fontWeight(600)
      .fontColor(this.smartPickRunning ? this.palette().errorRed : this.palette().successGreen)
      .backgroundColor(this.smartPickRunning ? this.palette().errorBg : this.palette().successBg)
      .border({
        width: 1,
        color: this.smartPickRunning ? this.palette().errorBorder : this.palette().successGreen
      })
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .margin({ bottom: this.layoutMetrics.shouldWrapActionRow ? 6 : 0 })
      .enabled(this.smartPickRunning || (this.canStartSmartPick() && this.profiles.length > 0))
      .accessibilityText(this.smartPickRunning
        ? this.t().smartPickCancelBtn
        : (this.failoverPinned ? this.t().smartPickBlockedByPin
          : (this.filteredPick()
            ? LocaleManager.fillCount(this.t().smartPickFilteredAction, this.getCurrentVisibleProfileIds().length)
            : this.t().smartPickFastestBtn)))
      .onClick(() => {
        if (this.smartPickRunning) {
          if (this.batchLatencyRunning) {
            this.onCancelBatchLatencyTest();
          } else {
            this.onCancelSmartPickFastestNode();
          }
        } else if (this.filteredPick()) {
          this.onStartSmartPick(this.getCurrentVisibleProfileIds(), this.t().profilesTestFilteredScope);
        } else {
          this.onSmartPickFastestNode();
        }
      })
  }

  @Builder
  private buildProfileList() {
    Row({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.t().profilesTitle)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.profiles.length > 0) {
          Text(`${this.profiles.length}`)
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .backgroundColor(this.palette().activeBlueBg)
            .borderRadius(999)
        }
      }
      .alignItems(VerticalAlign.Center)
      .layoutWeight(1)
      if (this.allSavedProfiles.length > 0 || this.subscriptions.length > 0 || this.clashGroupRows.length > 0 ||
        this.clashGroupsDoc.sources.length > 0) {
        Button(this.showProfileTools ? this.label('收起', '收起', 'Less') : this.label('更多', '更多', 'More'))
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 64 })
          .fontSize(14).fontColor(this.palette().glowBlue).backgroundColor(this.palette().activeBlueBg)
          .onClick(() => { this.showProfileTools = !this.showProfileTools; })
      }
    }
    .width('100%')
    .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP, bottom: 8 })

    Row({ space: 10 }) {
      Button() {
        Row({ space: 8 }) {
          Image($r('app.media.ic_qr_scan'))
            .width(20).height(20).objectFit(ImageFit.Contain).fillColor(this.palette().textOnAccent)
          Text(this.t().profilesQrScanBtn)
            .fontSize(16).fontWeight(600).fontColor(this.palette().textOnAccent)
        }
      }
      .constraintSize({ minHeight: 52 }).layoutWeight(1)
      .backgroundColor(this.palette().buttonBlue).borderRadius(ThemeMetrics.INNER_RADIUS)
      .enabled(!this.isScanningQr && !this.isReadingImportFile)
      .accessibilityText(this.t().profilesQrScanBtn)
      .onClick(() => {
        this.onToggleImportModal(true);
        this.triggerQrScanFromPanel();
      })
      Button(this.t().profilesAddButton)
        .constraintSize({ minHeight: 52 }).layoutWeight(1)
        .fontSize(16).fontWeight(600).fontColor(this.palette().glowBlue)
        .backgroundColor(this.palette().activeBlueBg).borderRadius(ThemeMetrics.INNER_RADIUS)
        .enabled(!this.isScanningQr && !this.isReadingImportFile)
        .onClick(() => { this.onToggleImportModal(true); })
    }
    .width('100%')
    .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 8 })
    Column({ space: 8 }) {
      if (this.showProfileTools || this.filteredPick()) {
        Row({ space: 8 }) {
          Image($r('app.media.ic_search'))
            .width(17)
            .height(17)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textHint)
            .margin({ left: 12 })

          TextInput({ placeholder: this.t().profilesSearchPlaceholder, text: this.searchQuery })
            .height(this.layoutMetrics.minTouchTargetVp)
            .fontSize(13)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(Color.Transparent)
            .layoutWeight(1)
            .accessibilityText(this.t().profilesSearchPlaceholder)
            .onChange((val: string) => {
              this.onSearchChange(val);
            })
        }
        .width('100%')
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(14)
        .alignItems(VerticalAlign.Center)

        if (this.layoutMetrics.shouldWrapActionRow) {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
            this.buildProfileFilterButtons()
          }
          .width('100%')
        } else {
          Row({ space: 8 }) {
            this.buildProfileFilterButtons()
          }
          .width('100%')
        }

        // Says exactly what the batch button above covers right now (the list's current filter),
        // as opposed to each subscription's own "test all N" entry further down.
        if (!this.batchLatencyRunning && this.profiles.length > 0) {
          Text(this.filteredTestLabel())
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().textHint)
            .width('100%')
            .accessibilityText(`${this.filteredTestLabel()}. ${this.t().profilesTestFilteredHint}`)
        }
      }
      if (this.smartPickRunning && !this.batchLatencyRunning && this.smartPickProgressText.length > 0) {
        Row({ space: 8 }) {
          Text(this.smartPickProgressText)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().successGreen)
            .layoutWeight(1)
          Button(this.t().smartPickCancelBtn)
            .constraintSize({ minHeight: 36 })
            .fontSize(11)
            .fontColor(this.palette().errorRed)
            .backgroundColor(this.palette().errorBg)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .accessibilityText(this.t().smartPickCancelBtn)
            .onClick(() => {
              this.onCancelSmartPickFastestNode();
            })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor(this.palette().successBg)
        .border({ width: 1, color: this.palette().successGreen })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .alignItems(VerticalAlign.Center)
      }

      if (this.batchLatencyRunning && this.batchLatencyProgressText.length > 0) {
        Row({ space: 8 }) {
          Text(this.batchLatencyProgressText)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(this.palette().glowBlue)
            .layoutWeight(1)
          Button(this.t().profilesBatchTestCancel)
            .constraintSize({ minHeight: 36 })
            .fontSize(11)
            .fontColor(this.palette().errorRed)
            .backgroundColor(this.palette().errorBg)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .onClick(() => {
              this.onCancelBatchLatencyTest();
            })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor(this.palette().activeBlueBg)
        .border({ width: 1, color: this.palette().primaryBlue })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 10 })

    Scroll() {
      Column({ space: ThemeMetrics.CARD_GAP }) {
        if (this.statusBannerText.length > 0) {
          Text(this.statusBannerText)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.statusBannerIsError ? this.palette().errorRed : this.palette().successGreen)
            .width('100%')
            .padding(12)
            .backgroundColor(this.statusBannerIsError ? this.palette().errorBg : this.palette().successBg)
            .border({ width: 1, color: this.statusBannerIsError ? this.palette().errorBorder : this.palette().successGreen })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
        }

        // Subscription Refresh Diff Confirmation Card (shown BEFORE committing refresh)
        if (this.pendingRefreshDiff !== null) {
          this.buildRefreshDiffPreviewCard(this.pendingRefreshDiff)
        }
        if ((this.showProfileTools || this.clashGroupsDoc.activeGroupId.length > 0) &&
          (this.clashGroupRows.length > 0 || this.clashGroupsDoc.sources.length > 0)) {
          this.buildClashGroupsSection()
        }

        if (this.subscriptions.length > 0) {
          Column({ space: 8 }) {
            Text(this.label('我的订阅', '我的訂閱', 'Subscriptions'))
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textMuted)
              .padding({ left: 4, top: 2 })
              .width('100%')

            ForEach(this.subscriptions, (sub: StoredSubscriptionMeta) => {
              Column({ space: 10 }) {
                Row({ space: 10 }) {
                  Text(sub.name)
                    .fontSize(16).fontWeight(600).fontColor(this.palette().textPrimary)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  Text(sub.nodeCount.toString() + this.label(' 个节点', ' 個節點', ' nodes'))
                    .fontSize(13).fontColor(this.palette().textMuted)
                  Text(this.expandedSubscription === sub.sourceId ? '▴' : '▾')
                    .fontSize(16).fontColor(this.palette().glowBlue)
                }
                .width('100%').constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .onClick(() => {
                  this.confirmDeleteSubId = '';
                  this.expandedSubscription = this.expandedSubscription === sub.sourceId ? '' : sub.sourceId;
                })

                if (this.expandedSubscription === sub.sourceId) {
                  Row({ space: 8 }) {
                    Column({ space: 3 }) {
                      Text(sub.name)
                        .fontSize(14)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${sub.maskedHost} · ${sub.nodeCount} 节点 · ${ClientFormatters.formatDateTimeShort(sub.lastUpdatedAtMs)}`)
                        .fontSize(11)
                        .fontColor(this.palette().textHint)
                      Text(sub.hasSavedUrlInVault ? '已加密保存更新地址' : '未保留地址（单次导入）')
                        .fontSize(10)
                        .fontColor(this.palette().textMuted)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (this.getProfileIdsForSubscription(sub.sourceId).length > 0) {
                      Button(this.subscriptionTestLabel(sub.sourceId))
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().textSecondary)
                        .backgroundColor(this.palette().bgCardSubtle)
                        .border({ width: 1, color: this.palette().borderHairline })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.batchLatencyRunning && !this.isDeletingBusy)
                        .accessibilityText(`${sub.name}: ${this.subscriptionTestLabel(sub.sourceId)}. ${this.t().profilesTestSubscriptionHint}`)
                        .onClick(() => {
                          this.onStartBatchLatencyTest(this.getProfileIdsForSubscription(sub.sourceId), sub.name);
                        })
                    }

                    if (sub.hasSavedUrlInVault) {
                      Button('检查更新')
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(!this.isFetchingSubscription && !this.isDeletingBusy)
                        .accessibilityText(`检查订阅 ${sub.name} 的更新差异`)
                        .onClick(() => {
                          this.confirmDeleteSubId = '';
                          this.onRefreshSubscription(sub.sourceId);
                        })
                    }

                    Button('删除')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(11)
                      .fontColor(this.palette().errorRed)
                      .backgroundColor(this.palette().errorBg)
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .enabled(!this.isDeletingBusy)
                      .accessibilityText(`删除订阅 ${sub.name}`)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                        this.confirmDeleteSubId = this.confirmDeleteSubId === sub.sourceId ? '' : sub.sourceId;
                      })
                  }
                  .width('100%')

                  // Own row so the title row keeps its width on small screens.
                  if (this.getProfileIdsForSubscription(sub.sourceId).length > 1) {
                    Row() {
                      Button(this.t().smartPickAction)
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: ThemeMetrics.TOUCH_MIN })
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .enabled(this.canStartSmartPick())
                        .accessibilityText(LocaleManager.fillTemplate(this.t().smartPickActionA11y, ['scope'], [sub.name]))
                        .onClick(() => {
                          this.onStartSmartPick(this.getProfileIdsForSubscription(sub.sourceId), sub.name);
                        })
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.End)
                  }

                  if (this.formatQuotaSummaryLine(sub.uploadBytes, sub.downloadBytes, sub.totalBytes, sub.expireAtSec).length > 0) {
                    Column({ space: 5 }) {
                      if (this.formatQuotaWarningBadge(sub).length > 0) {
                        Text(this.formatQuotaWarningBadge(sub))
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(this.isQuotaCritical(sub) ? this.palette().errorRed : this.palette().warnAmber)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .backgroundColor(this.isQuotaCritical(sub) ? this.palette().errorBg : this.palette().warnBg)
                          .border({
                            width: 1,
                            color: this.isQuotaCritical(sub) ? this.palette().errorBorder : this.palette().warnBorder
                          })
                          .borderRadius(999)
                      }
                      if (this.computeQuotaRatioPercent(sub.uploadBytes, sub.downloadBytes, sub.totalBytes) >= 0) {
                        Row() {
                          Column()
                            .width(`${this.computeQuotaRatioPercent(sub.uploadBytes, sub.downloadBytes, sub.totalBytes)}%`)
                            .height(5)
                            .borderRadius(3)
                            .backgroundColor(
                              this.computeQuotaRatioPercent(sub.uploadBytes, sub.downloadBytes, sub.totalBytes) >= 85
                                ? this.palette().warnAmber
                                : this.palette().primaryBlue
                            )
                        }
                        .width('100%')
                        .height(5)
                        .borderRadius(3)
                        .backgroundColor(this.palette().bgElevated)
                      }
                      Text(this.formatQuotaSummaryLine(sub.uploadBytes, sub.downloadBytes, sub.totalBytes, sub.expireAtSec))
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.palette().glowBlue)
                        .width('100%')
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                  }

                  if (sub.hasSavedUrlInVault) {
                    Column({ space: 6 }) {
                      Row({ space: 8 }) {
                        Column({ space: 2 }) {
                          Text(this.t().subCheckSwitchTitle)
                            .fontSize(11)
                            .fontWeight(600)
                            .fontColor(this.palette().textSecondary)
                          Text(`${this.t().subCheckSwitchDesc} ${this.t().subCheckForegroundOnly}`)
                            .fontSize(10)
                            .lineHeight(14)
                            .fontColor(this.palette().textMuted)
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)

                        Toggle({ type: ToggleType.Switch, isOn: sub.autoRefreshEnabled === true })
                          .selectedColor(this.palette().primaryBlue)
                          .accessibilityText(`${sub.name}: ${this.t().subCheckSwitchTitle}`)
                          .onChange((isOn: boolean) => {
                            if (isOn !== (sub.autoRefreshEnabled === true)) {
                              this.onToggleSubscriptionAutoRefresh(sub.sourceId, isOn);
                            }
                          })
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      // Interval choice: one shared list for storage and scheduling (6/12/24/72 h, 7 days).
                      Text(this.t().subCheckIntervalTitle)
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')
                      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                        ForEach(
                          SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS,
                          (hours: number) => {
                            Button(this.checkIntervalLabel(hours))
                              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 56 })
                              .fontSize(11)
                              .fontWeight(this.subscriptionSchedule(sub).intervalHours === hours ? 600 : FontWeight.Medium)
                              .fontColor(this.subscriptionSchedule(sub).intervalHours === hours
                                ? this.palette().glowBlue
                                : this.palette().textSecondary)
                              .backgroundColor(this.subscriptionSchedule(sub).intervalHours === hours
                                ? this.palette().activeBlueBg
                                : this.palette().bgElevated)
                              .border({
                                width: 1,
                                color: this.subscriptionSchedule(sub).intervalHours === hours
                                  ? this.palette().primaryBlue
                                  : this.palette().borderHairline
                              })
                              .borderRadius(ThemeMetrics.PILL_RADIUS)
                              .margin({ right: 6, bottom: 6 })
                              .accessibilityText(`${sub.name}: ${this.t().subCheckIntervalTitle} ${this.checkIntervalLabel(hours)}`)
                              .onClick(() => {
                                if (this.subscriptionSchedule(sub).intervalHours !== hours) {
                                  this.onSetSubscriptionCheckInterval(sub.sourceId, hours);
                                }
                              })
                          },
                          (hours: number) => `${sub.sourceId}_iv_${hours}_${this.subscriptionSchedule(sub).intervalHours === hours}`
                        )
                      }
                      .width('100%')

                      Text(this.subscriptionLastCheckedLine(sub))
                        .fontSize(10)
                        .lineHeight(14)
                        .fontColor(this.palette().textMuted)
                        .width('100%')
                      if (this.subscriptionNextCheckLine(sub).length > 0) {
                        Text(this.subscriptionNextCheckLine(sub))
                          .fontSize(10)
                          .lineHeight(14)
                          .fontColor(this.subscriptionSchedule(sub).backoffUntilMs > 0
                            ? this.palette().warnAmber
                            : this.palette().textMuted)
                          .width('100%')
                      }
                    }
                    .width('100%')
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .backgroundColor(this.palette().bgCardSubtle)
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                  }

                  if (this.confirmDeleteSubId === sub.sourceId) {
                    Column({ space: 8 }) {
                      Text(`确认删除订阅“${sub.name}”？将影响旗下 ${sub.nodeCount} 个节点及受保护凭据。若包含当前连接、连接中或重试中的节点，将先安全停止并核实断开；停止失败时保留全部原数据。`)
                        .fontSize(11)
                        .lineHeight(17)
                        .fontColor(this.palette().errorRed)
                        .width('100%')

                      if (this.getSubscriptionReferencedApps(sub.sourceId).length > 0) {
                        Text(`受影响的专用节点应用：${this.getSubscriptionReferencedApps(sub.sourceId).join('、')}。确认删除后，仅这些已移除节点的绑定会改回跟随主节点（不会擅自改为直连，其他未删节点绑定保持不变）。`)
                          .fontSize(11)
                          .lineHeight(16)
                          .fontColor(this.palette().warnAmber)
                          .width('100%')
                      }

                      Row({ space: 8 }) {
                        Button(`确认删除（${sub.nodeCount} 节点）`)
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().errorRed)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .layoutWeight(1)
                          .enabled(!this.isDeletingBusy)
                          .onClick(() => {
                            this.confirmDeleteSubId = '';
                            this.onDeleteSubscription(sub.sourceId);
                          })
                        Button('取消')
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(11)
                          .fontColor(this.palette().textMuted)
                          .backgroundColor(this.palette().bgCard)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .onClick(() => {
                            this.confirmDeleteSubId = '';
                          })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().errorBg)
                    .border({ width: 1, color: this.palette().errorBorder })
                    .borderRadius(ThemeMetrics.PILL_RADIUS)
                  }
                }
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            }, (sub: StoredSubscriptionMeta) => `${sub.sourceId}_${sub.nodeCount}_${sub.lastUpdatedAtMs}_${sub.autoRefreshEnabled === true ? 1 : 0}`)
          }
          .width('100%')
        }

        // Empty State vs Flagship Node Radio Cards
        if (this.profiles.length === 0) {
          Column({ space: 10 }) {
            Row() {
              Image($r('app.media.ic_layers_node'))
                .width(24)
                .height(24)
                .objectFit(ImageFit.Contain)
                .fillColor(this.palette().glowBlue)
            }
            .width(48)
            .height(48)
            .borderRadius(14)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .backgroundColor(this.palette().iconWellBlueBg)
            Text(this.filteredPick() ? this.label('没有匹配的节点', '沒有符合的節點', 'No matching nodes') : this.t().profilesEmptyTitle)
              .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
            Text(this.filteredPick() ? this.label('请调整筛选条件', '請調整篩選條件', 'Try a different filter') : this.t().profilesEmptySubtitle)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textMuted)
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding(28)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.CARD_RADIUS)
          .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          .alignItems(HorizontalAlign.Center)
        } else {
          ForEach(this.profiles, (item: StoredProfileMeta) => {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Row({ space: 10 }) {
                  this.buildRadioIndicator(item.profileId === this.selectedProfileId)
                  Column({ space: 2 }) {
                    Text((item.isFavorite === true ? '★ ' : '') + item.name)
                      .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (item.tlsInsecure === true) {
                      Text(this.label('跳过证书校验', '跳過憑證驗證', 'Certificate checks off'))
                        .fontSize(12).fontColor(this.palette().warnAmber)
                    }
                  }
                  .alignItems(HorizontalAlign.Start).layoutWeight(1)
                }
                .layoutWeight(1).constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .enabled(!this.isSwitchingProfile && !this.isDeletingBusy)
                .accessibilityText(item.name + (item.profileId === this.selectedProfileId
                  ? this.label('，已选', '，已選', ', selected') : this.label('，点按选择', '，點按選擇', ', tap to select')))
                .onClick(() => { this.onSelectProfile(item.profileId); })
                Button(this.expandedProfile === item.profileId ? '▴' : '⋯')
                  .width(ThemeMetrics.TOUCH_MIN).height(ThemeMetrics.TOUCH_MIN).fontSize(18)
                  .fontColor(this.palette().glowBlue).backgroundColor(this.palette().bgCardSubtle)
                  .accessibilityText(item.name + this.label('，更多操作', '，更多操作', ', more actions'))
                  .onClick(() => {
                    this.confirmDeleteId = '';
                    this.renamingId = '';
                    this.expandedProfile = this.expandedProfile === item.profileId ? '' : item.profileId;
                  })
              }
              .width('100%').alignItems(VerticalAlign.Center)
              if (this.expandedProfile === item.profileId) {
                Row({ space: 12 }) {
                  // Left Rounded Protocol Badge Tile
                  Row() {
                    Text(this.protocolBadgeLetter(item))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(item.profileId === this.selectedProfileId ? this.palette().textOnAccent : this.palette().primaryBlue)
                  }
                  .width(40)
                  .height(40)
                  .borderRadius(12)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(item.profileId === this.selectedProfileId
                    ? this.palette().buttonBlue
                    : this.palette().iconWellBlueBg)

                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      if (item.isFavorite === true) {
                        Text('★')
                          .fontSize(12)
                          .fontColor(this.palette().warnAmber)
                      }
                      Text(item.name)
                        .fontSize(15)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text(item.regionTag)
                        .fontSize(10)
                        .fontWeight(600)
                        .fontColor(this.palette().glowBlue)
                        .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(999)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Text(this.formatNodeProtocolLine(item))
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    if (item.tlsInsecure === true) {
                      Text('注意：此节点跳过证书校验')
                        .fontSize(10)
                        .fontColor(this.palette().warnAmber)
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  // Right Signal Bars + Latency + Precision Radio Indicator
                  Row({ space: 10 }) {
                    Column({ space: 3 }) {
                      Row({ space: 5 }) {
                        this.buildSignalBars(item)
                        Text(this.formatNodeLatencyPrimary(item))
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(
                            ProfileStore.evaluateLatencyDisplayState(item).effectiveStatus !== 'unknown'
                              ? this.signalActiveColor(item)
                              : this.palette().textHint
                          )
                      }
                      .alignItems(VerticalAlign.Bottom)

                      Text(this.formatNodeLatencySecondary(item))
                        .fontSize(10)
                        .fontColor(this.palette().textHint)
                    }
                    .alignItems(HorizontalAlign.End)

                    this.buildRadioIndicator(item.profileId === this.selectedProfileId)
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .constraintSize({ minHeight: 54 })
                .alignItems(VerticalAlign.Center)
                .enabled(!this.isSwitchingProfile && !this.isDeletingBusy)
                .accessibilityText(`${item.name}，${item.profileId === this.selectedProfileId ? '当前选中' : '点击切换'}，${this.formatNodeLatencyPrimary(item)}`)
                .onClick(() => {
                  this.onSelectProfile(item.profileId);
                })

                Divider().color(this.palette().dividerColor).strokeWidth(0.5)

                // Inline rename editor OR 2-step delete confirm OR airy inline utility bar
                if (this.renamingId === item.profileId) {
                  Row({ space: 8 }) {
                    TextInput({ placeholder: '输入新配置名称', text: this.renameDraft })
                      .height(ThemeMetrics.TOUCH_MIN)
                      .fontSize(12)
                      .fontColor(this.palette().textPrimary)
                      .backgroundColor(this.palette().bgInput)
                      .border({ width: 1, color: this.palette().primaryBlue })
                      .borderRadius(ThemeMetrics.PILL_RADIUS)
                      .layoutWeight(1)
                      .onChange((v: string) => {
                        this.renameDraft = v;
                      })
                    Button('保存')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12).fontWeight(600).fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue).borderRadius(ThemeMetrics.PILL_RADIUS)
                      .onClick(() => {
                        this.onRenameProfile(item.profileId, this.renameDraft);
                        this.renamingId = '';
                      })
                    Button('取消')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(12).fontColor(this.palette().textMuted)
                      .backgroundColor(this.palette().bgCardSubtle).borderRadius(ThemeMetrics.PILL_RADIUS)
                      .onClick(() => {
                        this.renamingId = '';
                      })
                  }
                  .width('100%')
                } else if (this.confirmDeleteId === item.profileId) {
                  Column({ space: 8 }) {
                    Text('确认删除此节点及密钥库凭据？若当前处于连接、连接中或重试状态，将先安全停止并核实断开，停止失败则保留原数据。')
                      .fontSize(11).lineHeight(17).fontColor(this.palette().errorRed).width('100%')
                    if (this.getProfileReferencedApps(item.profileId).length > 0) {
                      Text(`受影响的专用节点应用：${this.getProfileReferencedApps(item.profileId).join('、')}。确认删除后，仅这些绑定会改回跟随主节点（不会擅自改为直连，其他未删节点绑定保持不变）。`)
                        .fontSize(11).lineHeight(16).fontColor(this.palette().warnAmber).width('100%')
                    }
                    Row({ space: 8 }) {
                      Button('确认删除')
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(12).fontWeight(600).fontColor(this.palette().textOnAccent)
                        .backgroundColor(this.palette().errorRed).borderRadius(ThemeMetrics.PILL_RADIUS)
                        .layoutWeight(1)
                        .enabled(!this.isDeletingBusy)
                        .onClick(() => {
                          this.confirmDeleteId = '';
                          this.onDeleteProfile(item.profileId);
                        })
                      Button('取消')
                        .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN }).fontSize(12).fontColor(this.palette().textMuted)
                        .backgroundColor(this.palette().bgCardSubtle).borderRadius(ThemeMetrics.PILL_RADIUS)
                        .onClick(() => {
                          this.confirmDeleteId = '';
                        })
                    }
                    .width('100%')
                  }
                  .width('100%')
                } else {
                  Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
                    Button(item.isFavorite === true ? '★ 已收藏' : '☆ 收藏')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(item.isFavorite === true ? this.palette().warnAmber : this.palette().textMuted)
                      .backgroundColor(Color.Transparent)
                      .accessibilityText(item.isFavorite === true ? `取消收藏 ${item.name}` : `收藏并置顶 ${item.name}`)
                      .onClick(() => {
                        this.onToggleFavoriteProfile(item.profileId);
                      })

                    Button(this.checkingLatencyProfileId === item.profileId ? '测速中…' : '测延迟')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().glowBlue)
                      .backgroundColor(Color.Transparent)
                      .enabled(this.checkingLatencyProfileId.length === 0)
                      .accessibilityText(`按需检测 ${item.name} 的连接延迟`)
                      .onClick(() => {
                        this.onCheckProfileLatency(item.profileId);
                      })

                    Button('重命名')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().textMuted)
                      .backgroundColor(Color.Transparent)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                        this.renamingId = item.profileId;
                        this.renameDraft = item.name;
                      })

                    Button('删除')
                      .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().errorRed)
                      .backgroundColor(Color.Transparent)
                      .enabled(!this.isDeletingBusy)
                      .onClick(() => {
                        this.renamingId = '';
                        this.confirmDeleteSubId = '';
                        this.confirmDeleteId = item.profileId;
                      })
                  }
                  .width('100%')
                }
              }
            }
            .width('100%')
            .padding({ left: ThemeMetrics.CARD_PAD, right: ThemeMetrics.CARD_PAD, top: 10, bottom: 10 })
            .backgroundColor(item.profileId === this.selectedProfileId ? this.palette().activeBlueBg : this.palette().bgCard)
            .border({
              width: item.profileId === this.selectedProfileId ? 1.5 : 1,
              color: item.profileId === this.selectedProfileId ? this.palette().primaryBlue : this.palette().borderHairline
            })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          }, (item: StoredProfileMeta) => `${item.profileId}_${item.updatedAtMs}_${item.isFavorite === true}_${item.lastVerifiedLatencyMs}_${item.lastTcpLatencyMs ?? -1}_${item.lastTcpReachable ?? 'n'}_${item.lastLatencyReachable ?? 'n'}_${item.profileId === this.selectedProfileId}`)
        }
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: ThemeMetrics.SCROLL_BOTTOM })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  build() {
    Column() {
      if (this.showImportModal) {
        Scroll() {
          Column({ space: ThemeMetrics.CARD_GAP }) {
            this.buildImportPanel()
            if (this.statusBannerIsError && this.statusBannerText.length > 0 && this.importFeedbackError) {
              Text(this.statusBannerText).fontSize(13).fontColor(this.palette().errorRed).width('100%')
            }
          }
          .width('100%')
          .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp,
            top: ThemeMetrics.HEADER_TOP, bottom: ThemeMetrics.SCROLL_BOTTOM })
        }
        .layoutWeight(1).scrollBar(BarState.Off)
      } else {
        this.buildProfileList()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
