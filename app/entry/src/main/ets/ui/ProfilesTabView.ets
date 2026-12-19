import type {
  ClashCompatibilityPreview,
  ClashGroupPreviewItem,
  ClashGroupRemapChoice,
  ClashGroupRemapEntry,
  ClashRuleCommitPayload,
  ClashRulePreviewItem
} from '../core/AirportSubscriptionParser';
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
  ProfileImportPreview,
  UniversalInputKind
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
    clashYamlText?: string
  ) => boolean = () => false;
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
    clashYamlText?: string
  ) => boolean = () => false;
  onSelectClashGroupMember: (sourceId: string, groupId: string, memberKey: string) => void = () => {};
  onToggleActiveClashGroup: (sourceId: string, groupId: string) => void = () => {};
  onToggleAllowClashUrlTest: (enabled: boolean) => void = () => {};

  private pendingClashYamlRaw: string = '';
  @State private savedClashGroupsExpanded: boolean = true;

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

  private currentDetectedKind(): UniversalInputKind {
    return ProfileImportParser.classifyUniversalInput(this.universalInput);
  }

  private detectedKindHintLabel(): string {
    const kind: UniversalInputKind = this.currentDetectedKind();
    switch (kind) {
      case 'https_subscription':
        return '已识别：机场 HTTPS 订阅地址（支持普通链接与 sub/clash/sing-box 扫码链接，仅点击下方“读取订阅并预览”后单次拉取）';
      case 'http_rejected':
        return '安全拦截：拒绝明文 HTTP 链接，请使用加密 HTTPS 订阅地址';
      case 'clash_yaml_subscription':
        return '已识别：Clash / Mihomo YAML 机场订阅（纯本地解析，不发起网络请求）';
      case 'singbox_json_subscription':
        return '已识别：sing-box JSON 机场订阅（纯本地解析，不发起网络请求）';
      case 'sip008_json_subscription':
        return '已识别：Shadowsocks SIP008 订阅（纯本地解析，不发起网络请求）';
      case 'single_uri':
        return '已识别：单条节点链接（支持 VLESS / VMess / Trojan / SS / Hysteria2 / TUIC / AnyTLS）';
      case 'base64_subscription':
        return '已识别：Base64 机场订阅正文（纯本地解码校验，不发起网络请求）';
      case 'plaintext_subscription':
        return '已识别：明文多节点订阅正文（纯本地校验并自动去重）';
      case 'mixed_multiline':
        return '已识别：混合多行内容（将逐行识别协议、展开内嵌 Base64、校验并去重）';
      default:
        return '无需先选类型：直接粘贴或扫码导入机场订阅（Base64 / Clash YAML / sing-box JSON / HTTPS 链接）或单条节点';
    }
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
    return this.t().profilesLatencyUnknown;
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
    return this.formatLatencyCheckedTime(state.latestCheckedAtMs);
  }

  private triggerQrScanFromPanel(): void {
    if (this.isScanningQr || this.localFetchInFlight) {
      return;
    }
    this.onRequestQrScan((ok: boolean, canceled: boolean, rawText: string, errMsg: string) => {
      if (canceled) {
        return;
      }
      if (!ok) {
        this.importFeedback = errMsg.length > 0 ? errMsg : '扫码未识别到有效内容，请重试或改为粘贴导入。';
        this.importFeedbackError = true;
        return;
      }
      this.previewGuard.onInputEdited();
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
        this.importFeedback = `已扫码识别机场订阅地址（${preview.maskedSubscriptionHost ?? ''}），请确认下方保存选项后点击“读取订阅并预览”。`;
        this.importFeedbackError = false;
        return;
      }

      this.resolvedSaveKind = preview.sourceKind;
      this.pendingHttpsUrl = '';
      this.pendingClashYamlRaw = preview.clashCompatibility !== undefined && preview.clashCompatibility.hasProxyGroups
        ? rawText
        : '';
      this.previewResult = preview;
      if (preview.valid) {
        const fmtNote: string = preview.detectedFormatLabel !== undefined && preview.detectedFormatLabel.length > 0
          ? `（${preview.detectedFormatLabel}）`
          : '';
        this.importFeedback = `扫码识别成功${fmtNote}：有效 ${preview.candidates.length} 条，请核对预览后确认保存。`;
        this.importFeedbackError = false;
      } else {
        this.importFeedback = preview.errors.length > 0 ? preview.errors.join('；') : '二维码内容不是有效的订阅或节点配置。';
        this.importFeedbackError = true;
      }
    });
  }

  // "Import from file": the user picks one file with the system picker. Its text goes through the
  // same preview as pasted text and is saved only after the usual explicit confirmation.
  private triggerFileImportFromPanel(): void {
    if (this.isReadingImportFile || this.isScanningQr || this.localFetchInFlight) {
      return;
    }
    this.isReadingImportFile = true;
    this.onRequestImportFile((res: ProfileFileReadResult) => {
      this.isReadingImportFile = false;
      if (!this.showImportModal) {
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
      // A late answer of an earlier subscription request must not overwrite this file's preview.
      this.previewGuard.onModeSwitched();
      this.localFetchInFlight = false;
      this.pendingQuotaInfo = undefined;
      this.clashGroupRemaps = [];
      this.importClashRulesOptIn = false;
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
        this.importFeedback = LocaleManager.fillTemplate(
          this.t().profilesImportFileNeedsFetch,
          ['file', 'host'],
          [res.displayFileName, plan.maskedHost]
        );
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
      if (preview.valid) {
        this.importFeedback = LocaleManager.fillTemplate(
          this.t().profilesImportFileLoaded,
          ['file', 'n'],
          [res.displayFileName, String(preview.candidates.length)]
        );
        this.importFeedbackError = false;
      } else {
        const reason: string = preview.errors.length > 0 ? preview.errors.join('；') : this.t().profilesImportFileErrNotText;
        this.importFeedback = `${LocaleManager.fillTemplate(
          this.t().profilesImportFileInvalid,
          ['file', 'reason'],
          [res.displayFileName, reason]
        )} ${this.t().profilesImportFileUnchanged}`;
        this.importFeedbackError = true;
      }
    });
  }

  private runUniversalPreview(): void {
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
      this.triggerHttpsSubscriptionPreview(preview.normalizedHttpsUrl, preview.maskedSubscriptionHost ?? '');
      return;
    }

    // Cancel any previous async HTTPS fetch so late responses cannot overwrite this local preview
    this.previewGuard.onModeSwitched();
    this.localFetchInFlight = false;
    this.pendingQuotaInfo = undefined;
    this.resolvedSaveKind = preview.sourceKind;
    this.pendingHttpsUrl = '';
    this.clashGroupRemaps = [];
    this.importClashRulesOptIn = false;
    this.pendingClashYamlRaw = preview.clashCompatibility !== undefined && preview.clashCompatibility.hasProxyGroups
      ? this.universalInput
      : '';
    this.previewResult = preview;
    if (preview.valid) {
      const fmtNote: string = preview.detectedFormatLabel !== undefined && preview.detectedFormatLabel.length > 0
        ? `（${preview.detectedFormatLabel}）`
        : (preview.decodedFromBase64 ? '（已自动 Base64 解码）' : '');
      const skipNote: string = preview.invalidCount > 0 ? `，失败/跳过 ${preview.invalidCount} 条` : '';
      const dupNote: string = preview.duplicateCount > 0 ? `，去重 ${preview.duplicateCount} 条` : '';
      this.importFeedback = `自动识别成功${fmtNote}：有效 ${preview.candidates.length} 条${dupNote}${skipNote}`;
      this.importFeedbackError = false;
    } else {
      this.importFeedback = preview.errors.length > 0 ? preview.errors.join('；') : '未识别到可保存的有效节点。';
      this.importFeedbackError = true;
    }
  }

  private triggerHttpsSubscriptionPreview(normalizedUrl: string, maskedHost: string): void {
    const reqToken: ImportRequestToken = this.previewGuard.beginAsyncRequest();
    this.localFetchInFlight = true;
    this.pendingQuotaInfo = undefined;
    this.clashGroupRemaps = [];
    this.importClashRulesOptIn = false;
    this.pendingClashYamlRaw = '';
    this.importFeedback = `正在单次读取 ${maskedHost} 的 HTTPS 订阅（不跟随跳转）…`;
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
        if (!this.previewGuard.tryAcceptResponse(reqToken)) {
          return;
        }
        this.localFetchInFlight = false;
        if (!ok) {
          this.previewResult = null;
          this.pendingQuotaInfo = undefined;
          this.pendingClashYamlRaw = '';
          this.importFeedback = errMsg;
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
        if (preview.valid) {
          const fmtNote: string = preview.detectedFormatLabel !== undefined && preview.detectedFormatLabel.length > 0
            ? `（${preview.detectedFormatLabel}）`
            : '';
          this.importFeedback = `读取并解析成功${fmtNote}：有效 ${preview.candidates.length} 条${preview.duplicateCount > 0 ? `，去重 ${preview.duplicateCount} 条` : ''}${preview.invalidCount > 0 ? `，跳过无效 ${preview.invalidCount} 条` : ''}，请确认后保存。`;
          this.importFeedbackError = false;
        } else {
          this.importFeedback = preview.errors.join('；');
          this.importFeedbackError = true;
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
    this.importFeedback = '校验通过，请确认预览后保存至平台安全存储。';
    this.importFeedbackError = false;
  }

  private confirmSavePreview(): void {
    if (this.previewResult === null || !this.previewResult.valid || this.previewResult.candidates.length === 0) {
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
        this.pendingClashYamlRaw.length > 0 ? this.pendingClashYamlRaw : undefined
      );
    } else {
      ok = this.onCommitParsedCandidates(
        this.previewResult.candidates,
        this.resolvedSaveKind,
        clashPayload,
        this.pendingClashYamlRaw.length > 0 ? this.pendingClashYamlRaw : undefined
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

      // Privacy Shield Callout
      Row({ space: 8 }) {
        Image($r('app.media.ic_lock_privacy'))
          .width(15)
          .height(15)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().glowBlue)
          .margin({ top: 2 })
        Text(this.t().profilesPrivacyShieldNote)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textMuted)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor(this.palette().bgCardSubtle)
      .borderRadius(ThemeMetrics.PILL_RADIUS)

      // Native ScanKit QR Import Button (supports live camera + photo gallery QR image, zero extra CAMERA permission)
      Button() {
        Row({ space: 8 }) {
          Image($r('app.media.ic_qr_scan'))
            .width(18)
            .height(18)
            .fillColor(this.palette().glowBlue)
            .objectFit(ImageFit.Contain)
          Text(this.isScanningQr ? this.t().profilesQrScanningBtn : this.t().profilesQrScanBtn)
            .fontSize(13)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
        }
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ minHeight: 46 })
      .backgroundColor(this.palette().activeBlueBg)
      .border({ width: 1, color: this.palette().primaryBlue })
      .borderRadius(ThemeMetrics.INNER_RADIUS)
      .enabled(!this.isScanningQr && !this.localFetchInFlight)
      .accessibilityText(this.t().profilesQrScanA11y)
      .onClick(() => {
        this.triggerQrScanFromPanel();
      })

      // Import from a file the user picks with the system picker (.txt / .yaml / .yml / .json).
      // No storage permission, no automatic request for addresses inside the file.
      Button(this.isReadingImportFile ? this.t().profilesImportFileReading : this.t().profilesImportFromFileBtn)
        .width('100%')
        .constraintSize({ minHeight: 46 })
        .fontSize(13)
        .fontWeight(600)
        .fontColor(this.palette().glowBlue)
        .backgroundColor(this.palette().bgCardSubtle)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .enabled(!this.isReadingImportFile && !this.isScanningQr && !this.localFetchInFlight)
        .accessibilityText(`${this.t().profilesImportFromFileBtn}. ${this.t().profilesImportFileHint}`)
        .onClick(() => {
          this.triggerFileImportFromPanel();
        })
      Text(this.t().profilesImportFileHint)
        .fontSize(11)
        .lineHeight(16)
        .fontColor(this.palette().textHint)
        .width('100%')

      // Live format detection chip (ZERO upfront type/category/protocol selector!)
      Text(this.detectedKindHintLabel())
        .fontSize(11)
        .lineHeight(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.currentDetectedKind() === 'http_rejected' ? this.palette().errorRed : this.palette().glowBlue)
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .backgroundColor(this.currentDetectedKind() === 'http_rejected' ? this.palette().errorBg : this.palette().activeBlueBg)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

      // Masked vs Visible Sensitive Input Control (protects pasted tokens/UUIDs/subscription URLs)
      if (this.universalInput.length > 0 && this.maskSensitiveInput) {
        Column({ space: 8 }) {
          Text(`${this.t().profilesSensitiveMaskedPrefix}${this.universalInput.length}${this.t().profilesSensitiveMaskedSuffix}`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.palette().textPrimary)
            .width('100%')
          Text('••••••••••••••••••••••••••••••••')
            .fontSize(12)
            .fontColor(this.palette().textHint)
            .width('100%')
          Row({ space: 8 }) {
            Button(this.t().profilesRevealInputBtn)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontColor(this.palette().glowBlue)
              .backgroundColor(this.palette().activeBlueBg)
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .onClick(() => {
                this.maskSensitiveInput = false;
              })
            Button(this.t().profilesClearRepasteBtn)
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontColor(this.palette().errorRed)
              .backgroundColor(this.palette().errorBg)
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .onClick(() => {
                this.previewGuard.onInputEdited();
                this.universalInput = '';
                this.pendingHttpsUrl = '';
                this.pendingClashYamlRaw = '';
                this.pendingQuotaInfo = undefined;
                this.previewResult = null;
                this.clashGroupsExpanded = false;
                this.localFetchInFlight = false;
                this.importFeedback = '';
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .backgroundColor(this.palette().bgInput)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(ThemeMetrics.INNER_RADIUS)
      } else {
        Column({ space: 6 }) {
          TextArea({
            placeholder: '直接粘贴机场订阅地址（https:// / sub:// / clash://）、Clash YAML、sing-box JSON、Base64 正文，或节点链接（vless / vmess / trojan / ss / hy2 / tuic / anytls）',
            text: this.universalInput
          })
            .height(116)
            .fontSize(12)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.INNER_RADIUS)
            .copyOption(CopyOptions.None)
            .enableAutoFill(false)
            .width('100%')
            .accessibilityText('统一导入配置输入框')
            .onChange((val: string) => {
              this.previewGuard.onInputEdited();
              this.universalInput = val;
              this.pendingHttpsUrl = '';
              this.pendingClashYamlRaw = '';
              this.previewResult = null;
              this.localFetchInFlight = false;
              this.importFeedback = '';
            })

          if (this.universalInput.length > 0) {
            Row({ space: 8 }) {
              Button('遮挡敏感内容')
                .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .fontSize(11)
                .fontColor(this.palette().textSecondary)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.PILL_RADIUS)
                .onClick(() => {
                  this.maskSensitiveInput = true;
                })
              Button('清空')
                .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.PILL_RADIUS)
                .onClick(() => {
                  this.previewGuard.onInputEdited();
                  this.universalInput = '';
                  this.pendingHttpsUrl = '';
                  this.pendingClashYamlRaw = '';
                  this.previewResult = null;
                  this.localFetchInFlight = false;
                  this.importFeedback = '';
                })
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
          }
        }
        .width('100%')
      }

      // Optional HTTPS metadata controls appear prominently when HTTPS subscription URL is detected
      // Explicit opt-in: "加密保存地址供更新" defaults to OFF (false)!
      if (this.currentDetectedKind() === 'https_subscription') {
        Column({ space: 8 }) {
          TextInput({ placeholder: '订阅名称（可选，例如：主力订阅）', text: this.subNameInput })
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
                ? '已开启：订阅地址仅加密存入系统密钥库，便于日后手动检查更新。'
                : '默认关闭：仅本次单次拉取节点，不留存订阅 URL，最大程度保护隐私。')
                .fontSize(11)
                .lineHeight(16)
                .fontColor(this.palette().textMuted)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.saveSubUrlInVault })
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

      // Single explicit trigger button (HTTPS only fetches after user explicitly taps here!)
      Button(
        this.localFetchInFlight
          ? '正在单次读取订阅…'
          : (this.currentDetectedKind() === 'https_subscription'
            ? '读取订阅并预览'
            : '自动识别并预览')
      )
        .width('100%')
        .constraintSize({ minHeight: 46 })
        .fontSize(14)
        .fontWeight(600)
        .fontColor(this.palette().textOnAccent)
        .backgroundColor(this.palette().buttonBlue)
        .borderRadius(ThemeMetrics.INNER_RADIUS)
        .enabled(!this.localFetchInFlight)
        .accessibilityText(this.currentDetectedKind() === 'https_subscription' ? '读取订阅并预览' : '自动识别并预览')
        .onClick(() => {
          if (this.universalInput.length > 0) {
            this.maskSensitiveInput = true;
          }
          this.runUniversalPreview();
        })

      if (this.importFeedback.length > 0) {
        Text(this.importFeedback)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.importFeedbackError ? this.palette().errorRed : this.palette().successGreen)
          .width('100%')
      }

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

            Button(`确认安全保存（${this.previewResult.candidates.length} 条）`)
              .width('100%')
              .constraintSize({ minHeight: 46 })
              .fontSize(14)
              .fontWeight(600)
              .fontColor(this.palette().textOnAccent)
              .backgroundColor(this.palette().successGreen)
              .borderRadius(ThemeMetrics.INNER_RADIUS)
              .margin({ top: 4 })
              .accessibilityText(`确认安全保存 ${this.previewResult.candidates.length} 条节点`)
              .onClick(() => {
                this.confirmSavePreview();
              })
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

      // Collapsed Advanced Fallback: Manual single-node entry (hidden by default)
      Divider().color(this.palette().dividerColor).strokeWidth(0.5)

      Row() {
        Text('高级回退：手动填写单个节点')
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
        this.previewGuard.onModeSwitched();
        this.localFetchInFlight = false;
        this.previewResult = null;
        this.showAdvancedManualFallback = !this.showAdvancedManualFallback;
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

    Button(this.batchLatencyRunning ? this.t().profilesBatchTestCancel : this.t().profilesBatchTestAction)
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
      .enabled(this.batchLatencyRunning || (this.profiles.length > 0 && !this.isDeletingBusy))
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

    Button(this.smartPickRunning ? this.t().smartPickCancelBtn : this.t().smartPickFastestBtn)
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
      .enabled(this.smartPickRunning || (this.allSavedProfiles.length > 0 && !this.isDeletingBusy && !this.batchLatencyRunning))
      .accessibilityText(this.smartPickRunning
        ? this.t().smartPickCancelBtn
        : (this.failoverPinned ? this.t().smartPickBlockedByPin : this.t().smartPickFastestBtn))
      .onClick(() => {
        if (this.smartPickRunning) {
          this.onCancelSmartPickFastestNode();
        } else {
          this.onSmartPickFastestNode();
        }
      })
  }

  build() {
    Column() {
      // Flagship Header with count pill, QR scan button, and '+' action button (all >=44x44)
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

        Button() {
          Image($r('app.media.ic_qr_scan'))
            .width(19)
            .height(19)
            .fillColor(this.palette().textPrimary)
            .objectFit(ImageFit.Contain)
        }
        .width(this.layoutMetrics.minTouchTargetVp)
        .height(this.layoutMetrics.minTouchTargetVp)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(22)
        .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        .enabled(!this.isScanningQr)
        .accessibilityText('扫码导入机场订阅或节点')
        .onClick(() => {
          if (!this.showImportModal) {
            this.onToggleImportModal(true);
          }
          this.triggerQrScanFromPanel();
        })

        Button('+')
          .width(this.layoutMetrics.minTouchTargetVp)
          .height(this.layoutMetrics.minTouchTargetVp)
          .fontSize(22)
          .fontColor(this.showImportModal ? this.palette().textOnAccent : this.palette().textPrimary)
          .backgroundColor(this.showImportModal ? this.palette().buttonBlue : this.palette().bgCard)
          .border({
            width: this.showImportModal ? 0 : 1,
            color: this.palette().borderHairline
          })
          .borderRadius(22)
          .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
          .accessibilityText(this.t().profilesAddButton)
          .onClick(() => {
            this.onToggleImportModal(!this.showImportModal);
          })
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP, bottom: 8 })

      // Refined Search Bar (with leading vector search icon) + Sort & Filter Chips
      Column({ space: 8 }) {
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

        if (this.smartPickRunning && this.smartPickProgressText.length > 0) {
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

          if (this.showImportModal) {
            this.buildImportPanel()
          }

          // Saved HTTPS Subscriptions Section (with honest quota remaining/expiry badges, per-group TCP test, opt-in auto-refresh & 2-step delete confirmation)
          if (this.subscriptions.length > 0) {
            Column({ space: 8 }) {
              Text(`已保存订阅来源（${this.subscriptions.length}）`)
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().textMuted)
                .padding({ left: 4, top: 2 })
                .width('100%')

              ForEach(this.subscriptions, (sub: StoredSubscriptionMeta) => {
                Column({ space: 10 }) {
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

          // Clash Proxy Groups Section (executable select / url-test + explicit unsupported disclosure)
          if (this.clashGroupsDoc.sources.length > 0) {
            Column({ space: 8 }) {
              Row() {
                Text(`${this.t().clashGroupsSectionTitle}（${this.clashGroupsDoc.sources.length}）`)
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textMuted)
                  .layoutWeight(1)
                Button(this.savedClashGroupsExpanded ? '收起' : '展开')
                  .constraintSize({ minHeight: 32 })
                  .fontSize(11)
                  .fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgCardSubtle)
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .onClick(() => { this.savedClashGroupsExpanded = !this.savedClashGroupsExpanded; })
              }
              .width('100%')
              .padding({ left: 4, top: 2 })

              if (this.savedClashGroupsExpanded) {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text('允许 Clash url-test 主动测速（默认关闭）')
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text('开启后才允许包含 url-test 的策略组按有界间隔（≥300s）执行 sing-box 主动测速；关闭时仅执行纯手动 select 组，绝不私自联网测速。')
                      .fontSize(10)
                      .lineHeight(15)
                      .fontColor(this.palette().textMuted)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.clashGroupsDoc.allowUrlTestProbe === true })
                    .selectedColor(this.palette().primaryBlue)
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
                          if (this.clashGroupsDoc.activeGroupId === grp.groupId) {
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
                                .constraintSize({ minHeight: 34 })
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
                                .enabled(mem.executable)
                                .onClick(() => {
                                  this.onSelectClashGroupMember(srcDoc.sourceId, grp.groupId, mem.memberKey);
                                })
                            }, (mem: ClashGroupMemberRef) => `${grp.groupId}_${mem.memberKey}_${mem.executable ? 1 : 0}`)
                          }
                          .width('100%')
                        } else {
                          Text(`sing-box urltest · 间隔 ${grp.urlTestIntervalSec}s · 容差 ${grp.urlTestToleranceMs}ms · ${grp.members.length} 成员`)
                            .fontSize(11)
                            .fontColor(this.palette().textMuted)
                            .width('100%')
                        }

                        Button(
                          this.clashGroupsDoc.activeGroupId === grp.groupId
                            ? this.t().clashGroupsDeactivateBtn
                            : this.t().clashGroupsActivateBtn
                        )
                          .constraintSize({ minHeight: 36 })
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(
                            this.clashGroupsDoc.activeGroupId === grp.groupId
                              ? this.palette().warnAmber
                              : this.palette().glowBlue
                          )
                          .backgroundColor(
                            this.clashGroupsDoc.activeGroupId === grp.groupId
                              ? this.palette().warnBg
                              : this.palette().activeBlueBg
                          )
                          .borderRadius(8)
                          .onClick(() => {
                            this.onToggleActiveClashGroup(
                              srcDoc.sourceId,
                              this.clashGroupsDoc.activeGroupId === grp.groupId ? '' : grp.groupId
                            );
                          })
                      }
                      .width('100%')
                      .padding(10)
                      .backgroundColor(this.palette().bgCardSubtle)
                      .borderRadius(10)
                    }, (grp: ClashExecutableGroupRecord) => `${grp.groupId}_${grp.selectedMemberKey}_${this.clashGroupsDoc.activeGroupId === grp.groupId ? 1 : 0}`)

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

              Text(this.availableOnly
                ? '暂无已测得可用的节点'
                : (this.searchQuery.trim().length > 0 ? '未找到匹配的连接配置' : '暂无已保存的连接配置'))
                .fontSize(15)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
              Text(this.availableOnly
                ? '请关闭“仅看可用”筛选，并对节点按需点击“测延迟”获取最新可达性（不常驻后台轮询）。'
                : (this.searchQuery.trim().length > 0
                  ? '请尝试更换搜索关键词。'
                  : '点击右上角扫码图标或下方“+ 添加连接配置”，支持机场订阅链接、Clash YAML、sing-box JSON、Base64 与二维码导入。'))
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
              .width('100%')
              .padding({ left: ThemeMetrics.CARD_PAD, right: ThemeMetrics.CARD_PAD, top: 14, bottom: 6 })
              .backgroundColor(item.profileId === this.selectedProfileId ? this.palette().activeBlueBg : this.palette().bgCard)
              .border({
                width: item.profileId === this.selectedProfileId ? 1.5 : 1,
                color: item.profileId === this.selectedProfileId ? this.palette().primaryBlue : this.palette().borderHairline
              })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            }, (item: StoredProfileMeta) => `${item.profileId}_${item.updatedAtMs}_${item.isFavorite === true}_${item.lastVerifiedLatencyMs}_${item.lastTcpLatencyMs ?? -1}_${item.lastTcpReachable ?? 'n'}_${item.lastLatencyReachable ?? 'n'}_${item.profileId === this.selectedProfileId}`)
          }

          // Bottom Primary Add Button matching design
          Button(`+ ${this.t().profilesAddButton}`)
            .width('100%')
            .constraintSize({ minHeight: 50 })
            .fontSize(14)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            .accessibilityText('添加连接配置')
            .onClick(() => {
              this.onToggleImportModal(true);
            })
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
