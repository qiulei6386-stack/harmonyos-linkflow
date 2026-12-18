import { SplitTunnelMode } from '../common/ProbeModels';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { PresetCategoryId, PresetCategoryMeta } from '../common/PresetCatalog';
import { CONSERVATIVE_BROWSER_BUNDLE } from '../common/SplitScopeFingerprint';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { AppSearchResultItem } from '../core/AppSearchEngine';
import type { RulePackStatus } from '../core/RulePackManager';
import type { ServiceGroupDefinition, ServiceGroupsDocument, ServiceRuleItem } from '../core/SmartRoutingRules';
import type {
  AppExceptionAuditItem,
  AppExceptionPolicy,
  AppExceptionRecord,
  EffectiveSplitResolution,
  PendingAppNoteRecord,
  SplitAppItem
} from '../core/SplitTunnelStore';
import { ClientFormatters, ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

interface EnabledServicePreviewItem {
  id: string;
  titleZh: string;
  iconKey: string;
  autoDependency: boolean;
}

@Component
export struct SplitTunnelTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop splitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @Prop routingPolicy: RoutingFallbackPolicy = 'overseas_proxy';
  @Prop categories: Array<PresetCategoryMeta> = [];
  @Prop allApps: Array<SplitAppItem> = [];
  @Prop batchOneApps: Array<AppSearchResultItem> = [];
  @Prop catalogCategories: Array<string> = [];
  @Prop catalogSearchResults: Array<AppSearchResultItem> = [];
  @Prop appExceptions: Array<AppExceptionRecord> = [];
  @Prop pendingAppNotes: Array<PendingAppNoteRecord> = [];
  @Prop suggestionDraftPreview: string = '';
  @Prop serviceGroups: ServiceGroupsDocument = {
    schemaVersion: 1,
    packVersion: '2026.12.18-r1',
    groups: []
  };
  @Prop resolution: EffectiveSplitResolution = {
    valid: true,
    mode: SplitTunnelMode.ALLOW_LIST,
    trustedApplications: [CONSERVATIVE_BROWSER_BUNDLE],
    blockedApplications: [],
    routingPolicy: 'overseas_proxy',
    enabledServiceIds: [],
    effectiveServiceIds: [],
    userDirectDomains: [],
    userProxyDomains: [],
    isExpandedBeyondConservativeDefault: false,
    scopeExpansionConfirmed: true,
    confirmedScopeFingerprint: '',
    candidateScopeFingerprint: '',
    requiresScopeConfirmation: false,
    expansionDiff: {
      fingerprint: '',
      isConservativeDefault: true,
      isExpandedBeyondBaseline: false,
      isStrictlyNarrowerOrEqual: true,
      modeExpanded: false,
      routingExpanded: false,
      addedTrustedApps: [],
      removedBlockedApps: [],
      addedServiceIds: [],
      addedProxyDomains: [],
      removedDirectDomains: [],
      impactLines: []
    },
    sharedContainerWarnings: [],
    twoLayerAudit: {
      items: [],
      effectiveCount: 0,
      conflictCount: 0,
      unverifiedCount: 0,
      hasCnOverlapConflict: false,
      hasAllAppsDirectConflict: false,
      canOfferFeasibleAllowListMode: false,
      feasibleAllowListBundles: [],
      canOfferFeasibleBypassListMode: false,
      feasibleBypassListBundles: [],
      summaryZh: '当前未配置应用级例外，按智能分流规则自动路由。'
    },
    summaryText: '仅华为浏览器 · 国内直连',
    errorCode: '',
    errorMessage: ''
  };
  @Prop rulePackStatus: RulePackStatus = {
    ready: true,
    source: 'bundled_offline',
    activeVersion: '2026.12.18-r1',
    backupVersion: '',
    hasRollbackBackup: false,
    verifiedSha256: true,
    activeDirPath: '',
    stats: {
      cnDomainSuffixCount: 0,
      cnDomainFullCount: 0,
      cnIpv4CidrCount: 0,
      cnIpv6CidrCount: 0,
      serviceGroupCount: 0,
      serviceItemCount: 0
    },
    upstreams: [],
    lastOperationNote: ''
  };
  @Prop api26DisclosureText: string = '';
  @Prop feedbackMessage: string = '';
  @Prop feedbackIsError: boolean = false;

  onApplyOneTapSmartCnDirect: () => void = () => {};
  onSelectRoutingPolicy: (policy: RoutingFallbackPolicy) => void = () => {};
  onToggleServiceGroup: (groupId: string, enable: boolean) => void = () => {};
  onToggleServiceItem: (serviceId: string, enable: boolean) => void = () => {};
  onSelectMode: (mode: SplitTunnelMode) => void = () => {};
  onConfirmScopeExpansion: () => void = () => {};
  onCancelScopeExpansion: () => void = () => {};
  onResetConservativeDefault: () => void = () => {};
  onSelectAllApps: (selectAll: boolean) => void = () => {};
  onToggleCategory: (categoryId: PresetCategoryId, enable: boolean) => void = () => {};
  onTogglePresetOrApp: (itemId: string) => void = () => {};
  onRevokeSelectedApp: (bundleName: string) => void = () => {};
  onToggleFavorite: (itemId: string) => void = () => {};
  onAddDomainException: (domain: string, target: 'direct' | 'proxy') => void = () => {};
  onRemoveDomainException: (domain: string, target: 'direct' | 'proxy') => void = () => {};
  onRollbackRulePack: () => void = () => {};
  onResetRulePackBaseline: () => void = () => {};
  onCatalogQueryChanged: (query: string, category: string) => void = () => {};
  onSetAppException: (stableId: string, policy: AppExceptionPolicy) => void = () => {};
  onApplyFeasibleAllowListMode: () => void = () => {};
  onApplyFeasibleBypassListMode: () => void = () => {};
  onSavePendingAppNote: (publicAppName: string) => void = () => {};
  onRemovePendingAppNote: (noteId: string) => void = () => {};
  onBuildAnonymousSuggestion: (publicAppName: string) => void = () => {};

  @State private activeSubTab: 'smart' | 'apps' = 'smart';
  @State private searchQuery: string = '';
  @State private catalogSearchQuery: string = '';
  @State private selectedCatalogCategory: string = 'all';
  @State private showCatalogSearchPanel: boolean = false;
  @State private favoritesOnly: boolean = false;
  @State private expandedGroupId: string = 'group_google';
  @State private expandedCategory: string = 'browser';
  @State private showPriorityGuide: boolean = false;
  @State private showDomainExceptions: boolean = false;
  @State private domainInputDraft: string = '';
  @State private domainExceptionTarget: 'direct' | 'proxy' = 'direct';

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private resolveIconResource(iconKey: string): Resource {
    switch (iconKey) {
      case 'app_hmos_browser':
        return $r('app.media.ic_app_hmos_browser');
      case 'app_qq':
        return $r('app.media.ic_app_qq');
      case 'app_wechat':
        return $r('app.media.ic_app_wechat');
      case 'app_whatsapp':
        return $r('app.media.ic_app_whatsapp');
      case 'app_wecom':
        return $r('app.media.ic_app_wecom');
      case 'svc_smart':
        return $r('app.media.ic_svc_smart');
      case 'svc_openai':
        return $r('app.media.ic_svc_openai');
      case 'svc_google':
        return $r('app.media.ic_svc_google');
      case 'svc_gemini':
        return $r('app.media.ic_svc_gemini');
      case 'svc_google_search':
        return $r('app.media.ic_svc_google_search');
      case 'svc_gmail':
        return $r('app.media.ic_svc_gmail');
      case 'svc_youtube':
        return $r('app.media.ic_svc_youtube');
      case 'svc_google_maps':
        return $r('app.media.ic_svc_google_maps');
      case 'svc_google_photos':
        return $r('app.media.ic_svc_google_photos');
      case 'svc_google_drive':
        return $r('app.media.ic_svc_google_drive');
      case 'svc_google_docs':
        return $r('app.media.ic_svc_google_docs');
      case 'svc_google_calendar':
        return $r('app.media.ic_svc_google_calendar');
      case 'svc_google_translate':
        return $r('app.media.ic_svc_google_translate');
      case 'svc_google_meet':
        return $r('app.media.ic_svc_google_meet');
      default:
        return $r('app.media.ic_app_generic');
    }
  }

  private getExceptionPolicy(stableId: string): AppExceptionPolicy {
    for (let i = 0; i < this.appExceptions.length; i++) {
      if (this.appExceptions[i].stableId === stableId) {
        return this.appExceptions[i].policy;
      }
    }
    return 'auto';
  }

  private exceptionPolicyLabel(policy: AppExceptionPolicy): string {
    if (policy === 'force_vpn') {
      return '指定走 VPN';
    }
    if (policy === 'force_direct') {
      return '指定直连';
    }
    return '跟随智能';
  }

  private auditStatusLabel(item: AppExceptionAuditItem): string {
    if (item.effectiveStatus === 'effective_native_and_core') {
      return '两层已生效';
    }
    if (item.effectiveStatus === 'effective_service_rule_shared_container') {
      return '服务规则已生效';
    }
    if (item.effectiveStatus === 'blocked_cn_overlap_conflict') {
      return '国内规则冲突·未生效';
    }
    if (item.effectiveStatus === 'blocked_layer1_all_apps_direct_conflict') {
      return '全量接管冲突·未生效';
    }
    if (item.effectiveStatus === 'blocked_layer1_not_captured') {
      return '应用层未接管·未生效';
    }
    return '身份未核验·未生效';
  }

  private categoryIconKey(catId: PresetCategoryId): string {
    switch (catId) {
      case 'browser':
        return 'app_hmos_browser';
      case 'ai_tools':
        return 'svc_openai';
      case 'mail':
        return 'svc_gmail';
      case 'maps':
        return 'svc_google_maps';
      case 'video':
        return 'svc_youtube';
      default:
        return 'app_generic';
    }
  }

  private policyDisplayTitle(policy: RoutingFallbackPolicy): string {
    if (policy === 'designated_only') {
      return '仅指定服务';
    }
    if (policy === 'overseas_proxy') {
      return '国内直连';
    }
    return '全部代理';
  }

  private policyExplanation(): string {
    if (this.routingPolicy === 'designated_only') {
      return '仅指定服务模式：只有您勾选的境外服务（如 ChatGPT、Google 全家桶）和自定义代理例外经代理转发；其余国内与未识别流量一律直连，最保守省流。';
    }
    if (this.routingPolicy === 'overseas_proxy') {
      return '智能分流（国内直连·境外默认代理）：局域网、国内域名、国内 IPv4/IPv6 与直连例外直连，国内解析走本地 DNS；指定境外服务及未命中直连规则的其余境外/未识别流量经代理与远端加密 DNS 转发。';
    }
    return '全部代理模式：除局域网/私网与您设置的直连例外外，其余全部流量经代理转发（扩大范围需重新确认）。';
  }

  private isServiceExplicitlyEnabled(serviceId: string): boolean {
    return this.resolution.enabledServiceIds.indexOf(serviceId) >= 0;
  }

  private isServiceAutoIncluded(serviceId: string): boolean {
    return this.resolution.enabledServiceIds.indexOf(serviceId) < 0 &&
      this.resolution.effectiveServiceIds.indexOf(serviceId) >= 0;
  }

  private isGroupAnyEnabled(group: ServiceGroupDefinition): boolean {
    for (let i = 0; i < group.services.length; i++) {
      if (this.isServiceExplicitlyEnabled(group.services[i].id)) {
        return true;
      }
    }
    return false;
  }

  private countGroupSelected(group: ServiceGroupDefinition): number {
    let count: number = 0;
    for (let i = 0; i < group.services.length; i++) {
      const sid: string = group.services[i].id;
      if (this.isServiceExplicitlyEnabled(sid) || this.isServiceAutoIncluded(sid)) {
        count += 1;
      }
    }
    return count;
  }

  private selectedNativeApps(): Array<SplitAppItem> {
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < this.allApps.length; i++) {
      const item: SplitAppItem = this.allApps[i];
      if (item.bundleName.length > 0 && item.selected) {
        out.push(item);
      }
    }
    return out;
  }

  private enabledServicePreviewList(): Array<EnabledServicePreviewItem> {
    const out: Array<EnabledServicePreviewItem> = [];
    for (let g = 0; g < this.serviceGroups.groups.length; g++) {
      const grp: ServiceGroupDefinition = this.serviceGroups.groups[g];
      for (let s = 0; s < grp.services.length; s++) {
        const svc: ServiceRuleItem = grp.services[s];
        const explicit: boolean = this.isServiceExplicitlyEnabled(svc.id);
        const autoDep: boolean = this.isServiceAutoIncluded(svc.id);
        if (explicit || autoDep) {
          out.push({
            id: svc.id,
            titleZh: svc.titleZh,
            iconKey: svc.iconKey,
            autoDependency: autoDep
          });
        }
      }
    }
    return out;
  }

  private appsInCategory(catId: PresetCategoryId): Array<SplitAppItem> {
    const q: string = this.searchQuery.trim().toLowerCase();
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < this.allApps.length; i++) {
      const a: SplitAppItem = this.allApps[i];
      if (a.category !== catId || a.isManual) {
        continue;
      }
      if (this.favoritesOnly && !a.isFavorite) {
        continue;
      }
      if (
        q.length > 0 &&
        a.displayName.toLowerCase().indexOf(q) < 0 &&
        a.subtitleZh.toLowerCase().indexOf(q) < 0
      ) {
        continue;
      }
      out.push(a);
    }
    return out;
  }

  private isCategorySelected(catId: PresetCategoryId): boolean {
    for (let i = 0; i < this.allApps.length; i++) {
      const a: SplitAppItem = this.allApps[i];
      if (a.category === catId && !a.isManual && a.selected) {
        return true;
      }
    }
    return false;
  }

  private isItemSelectable(item: SplitAppItem): boolean {
    return item.bundleName.length > 0 || item.linkedServiceIds.length > 0;
  }

  private availabilityBadgeText(item: SplitAppItem): string {
    if (item.availability === 'verified_selectable') {
      return '原生已验证';
    }
    if (item.linkedServiceIds.length > 0) {
      return '服务规则·共享容器';
    }
    return 'API 26 权限不可枚举';
  }

  private availabilityBadgeColor(item: SplitAppItem): string {
    if (item.availability === 'verified_selectable') {
      return this.palette().successGreen;
    }
    if (item.linkedServiceIds.length > 0) {
      return this.palette().glowBlue;
    }
    return this.palette().warnAmber;
  }

  private availabilityBadgeBg(item: SplitAppItem): string {
    if (item.availability === 'verified_selectable') {
      return this.palette().successBg;
    }
    if (item.linkedServiceIds.length > 0) {
      return this.palette().activeBlueBg;
    }
    return this.palette().warnBg;
  }

  @Builder
  private buildModeSelectorPill(label: string, target: SplitTunnelMode) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.splitMode === target ? 600 : FontWeight.Normal)
      .fontColor(this.splitMode === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .padding({ top: 8, bottom: 8 })
      .backgroundColor(this.splitMode === target ? this.palette().buttonBlue : this.palette().bgCard)
      .border({ width: 1, color: this.splitMode === target ? this.palette().primaryBlue : this.palette().borderSubtle })
      .borderRadius(10)
      .layoutWeight(1)
      .onClick(() => {
        if (this.splitMode !== target) {
          this.onSelectMode(target);
        }
      })
  }

  @Builder
  private buildPolicyPill(label: string, target: RoutingFallbackPolicy) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.routingPolicy === target ? 600 : FontWeight.Normal)
      .fontColor(this.routingPolicy === target ? this.palette().textPrimary : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .padding({ top: 8, bottom: 8 })
      .backgroundColor(this.routingPolicy === target ? this.palette().activeBlueBg : this.palette().bgCanvas)
      .border({ width: 1, color: this.routingPolicy === target ? this.palette().primaryBlue : this.palette().borderSubtle })
      .borderRadius(10)
      .layoutWeight(1)
      .onClick(() => {
        if (this.routingPolicy !== target) {
          this.onSelectRoutingPolicy(target);
        }
      })
  }

  build() {
    Column() {
      // Header
      Row() {
        Column({ space: 2 }) {
          Text('智能分流')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
          Text(this.resolution.summaryText)
            .fontSize(11)
            .fontColor(this.palette().textMuted)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.policyDisplayTitle(this.routingPolicy))
          .fontSize(11)
          .fontWeight(600)
          .fontColor(this.palette().glowBlue)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .backgroundColor(this.palette().activeBlueBg)
          .borderRadius(10)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      // Two User-Oriented Sub-Tabs: 智能分流 | 应用选择 (ZERO manual bundleName tab!)
      Row() {
        Column({ space: 6 }) {
          Text('智能分流与服务')
            .fontSize(14)
            .fontWeight(this.activeSubTab === 'smart' ? 600 : FontWeight.Normal)
            .fontColor(this.activeSubTab === 'smart' ? this.palette().glowBlue : this.palette().textMuted)
          Column()
            .width('72%')
            .height(2)
            .backgroundColor(this.activeSubTab === 'smart' ? this.palette().primaryBlue : Color.Transparent)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.activeSubTab = 'smart';
        })

        Column({ space: 6 }) {
          Text('应用范围与预览')
            .fontSize(14)
            .fontWeight(this.activeSubTab === 'apps' ? 600 : FontWeight.Normal)
            .fontColor(this.activeSubTab === 'apps' ? this.palette().glowBlue : this.palette().textMuted)
          Column()
            .width('72%')
            .height(2)
            .backgroundColor(this.activeSubTab === 'apps' ? this.palette().primaryBlue : Color.Transparent)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.activeSubTab = 'apps';
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          // Bound Scope Expansion Confirmation Card (shows concrete added impact + Confirm / Cancel restore!)
          if (this.resolution.requiresScopeConfirmation) {
            Column({ space: 8 }) {
              Text('需重新确认扩大后的分流范围')
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().warnAmber)
                .width('100%')
              Text(`当前范围（${this.resolution.summaryText}）已超出上次授权基线，确认将严格绑定本次模式、应用与服务规则，后续继续扩大时仍需再次确认：`)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
                .width('100%')

              ForEach(this.resolution.expansionDiff.impactLines, (line: string) => {
                Text(`• ${line}`)
                  .fontSize(11)
                  .fontColor(this.palette().textPrimary)
                  .width('100%')
              }, (line: string, idx: number) => `${idx}_${line}`)

              ForEach(this.resolution.sharedContainerWarnings, (warn: string) => {
                Text(`ⓘ ${warn}`)
                  .fontSize(11)
                  .fontColor(this.palette().glowBlue)
                  .width('100%')
              }, (warn: string, idx: number) => `${idx}_${warn}`)

              Row({ space: 8 }) {
                Button('确认授权此范围')
                  .height(36)
                  .fontSize(12)
                  .fontWeight(600)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.onConfirmScopeExpansion();
                  })
                Button('取消并保留原配置')
                  .height(36)
                  .fontSize(12)
                  .fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated)
                  .border({ width: 1, color: this.palette().borderSubtle })
                  .borderRadius(8)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.onCancelScopeExpansion();
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().warnBg)
            .border({ width: 1, color: this.palette().warnAmber })
            .borderRadius(14)
          } else if (!this.resolution.valid && this.resolution.errorMessage.length > 0) {
            Column({ space: 8 }) {
              Text('分流配置校验未通过（已阻止连接）')
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().errorRed)
                .width('100%')
              Text(this.resolution.errorMessage)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
                .width('100%')
              Button('恢复保守默认（仅华为浏览器）')
                .height(34)
                .fontSize(12)
                .fontColor(this.palette().textOnAccent)
                .backgroundColor(this.palette().buttonBlue)
                .borderRadius(8)
                .onClick(() => {
                  this.onResetConservativeDefault();
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().errorBg)
            .border({ width: 1, color: this.palette().errorRed })
            .borderRadius(14)
          }

          if (this.feedbackMessage.length > 0) {
            Text(this.feedbackMessage)
              .fontSize(12)
              .fontColor(this.feedbackIsError ? this.palette().warnAmber : this.palette().successGreen)
              .width('100%')
              .padding(10)
              .backgroundColor(this.feedbackIsError ? this.palette().warnBg : this.palette().successBg)
              .borderRadius(10)
          }

          if (this.activeSubTab === 'smart') {
            // 1. One-Tap Smart CN Direct Hero Card
            Column({ space: 10 }) {
              Row({ space: 12 }) {
                Image(this.resolveIconResource('svc_smart'))
                  .width(42)
                  .height(42)
                  .borderRadius(10)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))
                Column({ space: 3 }) {
                  Text('智能分流（国内直连）')
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                  Text('国内网站/IPv4/IPv6 与局域网直连，一键启用 ChatGPT 与 Google 全家桶分流及分流 DNS')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')

              Button('一键启用智能分流（国内直连）')
                .width('100%')
                .height(40)
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().textOnAccent)
                .backgroundColor(this.palette().buttonBlue)
                .borderRadius(10)
                .onClick(() => {
                  this.onApplyOneTapSmartCnDirect();
                })

              Text('不会静默扩大应用接管范围：仍保持您当前所选的应用范围，扩大前必经您明确确认。')
                .fontSize(10)
                .fontColor(this.palette().textHint)
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(14)

            // 1.5 Smart-Mode Direct App Exceptions + Batch-1 Icon Strip + Optional Local 120-App Search
            Column({ space: 10 }) {
              Row() {
                Column({ space: 2 }) {
                  Text('智能模式下的应用例外')
                    .fontSize(14)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                  Text('点选常用图标或本地搜索（支持拼音/别名，绝不要求填包名，不上传搜索词）')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.showCatalogSearchPanel ? '收起搜索 ▴' : '搜索 120 应用 ▾')
                  .fontSize(11)
                  .fontWeight(600)
                  .fontColor(this.palette().glowBlue)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .backgroundColor(this.palette().activeBlueBg)
                  .borderRadius(8)
                  .onClick(() => {
                    this.showCatalogSearchPanel = !this.showCatalogSearchPanel;
                    if (this.showCatalogSearchPanel) {
                      this.onCatalogQueryChanged(this.catalogSearchQuery, this.selectedCatalogCategory);
                    }
                  })
              }
              .width('100%')

              // Batch-1 Quick Icon Strip (QQ, 微信, WhatsApp, ChatGPT, Google, 华为浏览器...)
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.batchOneApps, (entry: AppSearchResultItem) => {
                    Column({ space: 4 }) {
                      Image(this.resolveIconResource(entry.candidate.iconKey))
                        .width(34)
                        .height(34)
                        .borderRadius(9)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))
                      Text(entry.candidate.name)
                        .fontSize(11)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.exceptionPolicyLabel(this.getExceptionPolicy(entry.candidate.stableId)))
                        .fontSize(9)
                        .fontColor(
                          this.getExceptionPolicy(entry.candidate.stableId) === 'force_vpn'
                            ? this.palette().glowBlue
                            : (this.getExceptionPolicy(entry.candidate.stableId) === 'force_direct'
                              ? this.palette().successGreen
                              : this.palette().textMuted)
                        )
                    }
                    .width(74)
                    .padding({ top: 8, bottom: 8, left: 4, right: 4 })
                    .alignItems(HorizontalAlign.Center)
                    .backgroundColor(
                      this.getExceptionPolicy(entry.candidate.stableId) !== 'auto'
                        ? this.palette().activeBlueBg
                        : this.palette().bgCanvas
                    )
                    .border({
                      width: 1,
                      color: this.getExceptionPolicy(entry.candidate.stableId) === 'force_vpn'
                        ? this.palette().primaryBlue
                        : (this.getExceptionPolicy(entry.candidate.stableId) === 'force_direct'
                          ? this.palette().successGreen
                          : this.palette().borderSubtle)
                    })
                    .borderRadius(10)
                    .onClick(() => {
                      const cur: AppExceptionPolicy = this.getExceptionPolicy(entry.candidate.stableId);
                      const next: AppExceptionPolicy = cur === 'auto'
                        ? 'force_vpn'
                        : (cur === 'force_vpn' ? 'force_direct' : 'auto');
                      this.onSetAppException(entry.candidate.stableId, next);
                    })
                  }, (entry: AppSearchResultItem) => `${entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              // Active Exceptions & Two-Layer Audit Summary
              if (this.resolution.twoLayerAudit.items.length > 0) {
                Column({ space: 8 }) {
                  Text(this.resolution.twoLayerAudit.summaryZh)
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().textSecondary)
                    .width('100%')

                  ForEach(this.resolution.twoLayerAudit.items, (auditItem: AppExceptionAuditItem) => {
                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(auditItem.name)
                          .fontSize(13)
                          .fontWeight(600)
                          .fontColor(this.palette().textPrimary)
                        Text(this.exceptionPolicyLabel(auditItem.policy))
                          .fontSize(10)
                          .fontColor(auditItem.policy === 'force_vpn' ? this.palette().glowBlue : this.palette().successGreen)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .backgroundColor(auditItem.policy === 'force_vpn' ? this.palette().activeBlueBg : this.palette().successBg)
                          .borderRadius(6)
                        Text(this.auditStatusLabel(auditItem))
                          .fontSize(10)
                          .fontColor(auditItem.effective ? this.palette().successGreen : this.palette().warnAmber)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .backgroundColor(auditItem.effective ? this.palette().successBg : this.palette().warnBg)
                          .borderRadius(6)
                        Blank()
                        Text('恢复智能')
                          .fontSize(11)
                          .fontColor(this.palette().errorRed)
                          .onClick(() => {
                            this.onSetAppException(auditItem.stableId, 'auto');
                          })
                      }
                      .width('100%')

                      Text(auditItem.reasonZh)
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                        .width('100%')
                      Text(`身份：${auditItem.identityStatus === 'device_verified' ? '已核验鸿蒙身份' : '候选项（未核验）'} · ${auditItem.installStateZh}`)
                        .fontSize(10)
                        .fontColor(this.palette().textHint)
                        .width('100%')
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().bgCanvas)
                    .border({
                      width: 1,
                      color: auditItem.effective ? this.palette().borderSubtle : this.palette().warnAmber
                    })
                    .borderRadius(10)
                  }, (auditItem: AppExceptionAuditItem) => `${auditItem.stableId}_${auditItem.policy}_${auditItem.effectiveStatus}`)

                  if (this.resolution.twoLayerAudit.canOfferFeasibleAllowListMode) {
                    Button('改用经确认的“仅所选 + 核心全部代理”可行模式')
                      .width('100%')
                      .height(36)
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue)
                      .borderRadius(8)
                      .onClick(() => {
                        this.onApplyFeasibleAllowListMode();
                      })
                  }
                  if (this.resolution.twoLayerAudit.canOfferFeasibleBypassListMode) {
                    Button('改用经确认的“绕过所选”模式以确保直连生效')
                      .width('100%')
                      .height(36)
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue)
                      .borderRadius(8)
                      .onClick(() => {
                        this.onApplyFeasibleBypassListMode();
                      })
                  }
                }
                .width('100%')
              }

              // Optional Local 120-App Search & Disambiguation Panel
              if (this.showCatalogSearchPanel) {
                Column({ space: 8 }) {
                  TextInput({
                    placeholder: '本地搜索应用名 / 拼音 / 简称（如 QQ、微信、WA、企微、B站、GPT）',
                    text: this.catalogSearchQuery
                  })
                    .width('100%')
                    .height(38)
                    .fontSize(12)
                    .fontColor(this.palette().textPrimary)
                    .placeholderColor(this.palette().textHint)
                    .backgroundColor(this.palette().bgCanvas)
                    .border({ width: 1, color: this.palette().borderSubtle })
                    .borderRadius(8)
                    .onChange((val: string) => {
                      this.catalogSearchQuery = val;
                      this.onCatalogQueryChanged(val, this.selectedCatalogCategory);
                    })

                  Scroll() {
                    Row({ space: 6 }) {
                      Text('全部 120')
                        .fontSize(11)
                        .fontColor(this.selectedCatalogCategory === 'all' ? this.palette().textOnAccent : this.palette().textMuted)
                        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                        .backgroundColor(this.selectedCatalogCategory === 'all' ? this.palette().buttonBlue : this.palette().bgCanvas)
                        .borderRadius(12)
                        .onClick(() => {
                          this.selectedCatalogCategory = 'all';
                          this.onCatalogQueryChanged(this.catalogSearchQuery, 'all');
                        })
                      ForEach(this.catalogCategories, (cat: string) => {
                        Text(cat)
                          .fontSize(11)
                          .fontColor(this.selectedCatalogCategory === cat ? this.palette().textOnAccent : this.palette().textMuted)
                          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                          .backgroundColor(this.selectedCatalogCategory === cat ? this.palette().buttonBlue : this.palette().bgCanvas)
                          .borderRadius(12)
                          .onClick(() => {
                            this.selectedCatalogCategory = cat;
                            this.onCatalogQueryChanged(this.catalogSearchQuery, cat);
                          })
                      }, (cat: string) => cat)
                    }
                  }
                  .scrollable(ScrollDirection.Horizontal)
                  .scrollBar(BarState.Off)
                  .width('100%')

                  if (this.catalogSearchResults.length === 0 && this.catalogSearchQuery.trim().length > 0) {
                    Column({ space: 8 }) {
                      Text(`本地 120 应用目录暂未收录“${this.catalogSearchQuery.trim()}”`)
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().warnAmber)
                        .width('100%')
                      Text('LinkFlow 不要求手填包名，也不猜测 Android 包名或上传您的设备清单。您可选择以下本机处理方式：')
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                        .width('100%')
                      Row({ space: 8 }) {
                        Button('保存本地待核验备注')
                          .height(34)
                          .fontSize(11)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().buttonBlue)
                          .borderRadius(8)
                          .layoutWeight(1)
                          .onClick(() => {
                            this.onSavePendingAppNote(this.catalogSearchQuery.trim());
                          })
                        Button('生成仅含应用名建议草稿')
                          .height(34)
                          .fontSize(11)
                          .fontColor(this.palette().textSecondary)
                          .backgroundColor(this.palette().bgElevated)
                          .border({ width: 1, color: this.palette().borderSubtle })
                          .borderRadius(8)
                          .layoutWeight(1)
                          .onClick(() => {
                            this.onBuildAnonymousSuggestion(this.catalogSearchQuery.trim());
                          })
                      }
                      .width('100%')
                      if (this.suggestionDraftPreview.length > 0) {
                        Text(this.suggestionDraftPreview)
                          .fontSize(10)
                          .fontColor(this.palette().glowBlue)
                          .width('100%')
                      }
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().bgCanvas)
                    .border({ width: 1, color: this.palette().warnAmber })
                    .borderRadius(10)
                  } else {
                    ForEach(this.catalogSearchResults.slice(0, 18), (item: AppSearchResultItem) => {
                      Column({ space: 6 }) {
                        Row({ space: 10 }) {
                          Image(this.resolveIconResource(item.candidate.iconKey))
                            .width(34)
                            .height(34)
                            .borderRadius(8)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))
                          Column({ space: 2 }) {
                            Row({ space: 6 }) {
                              Text(item.candidate.name)
                                .fontSize(13)
                                .fontWeight(600)
                                .fontColor(this.palette().textPrimary)
                              Text(item.candidate.category)
                                .fontSize(10)
                                .fontColor(this.palette().textMuted)
                            }
                            Text(`${item.effectiveIdentityStatus === 'device_verified' ? '身份已核验' : '未核验身份'} · ${item.installStateZh}`)
                              .fontSize(10)
                              .fontColor(item.effectiveIdentityStatus === 'device_verified' ? this.palette().successGreen : this.palette().textHint)
                          }
                          .alignItems(HorizontalAlign.Start)
                          .layoutWeight(1)
                        }
                        .width('100%')

                        Text(item.candidate.disambiguationNoteZh)
                          .fontSize(10)
                          .fontColor(this.palette().textMuted)
                          .width('100%')

                        Row({ space: 6 }) {
                          Text('跟随智能')
                            .fontSize(11)
                            .textAlign(TextAlign.Center)
                            .fontColor(this.getExceptionPolicy(item.candidate.stableId) === 'auto' ? this.palette().textPrimary : this.palette().textMuted)
                            .padding({ top: 5, bottom: 5 })
                            .backgroundColor(this.getExceptionPolicy(item.candidate.stableId) === 'auto' ? this.palette().bgElevated : this.palette().bgCard)
                            .border({ width: 1, color: this.getExceptionPolicy(item.candidate.stableId) === 'auto' ? this.palette().primaryBlue : this.palette().borderSubtle })
                            .borderRadius(7)
                            .layoutWeight(1)
                            .onClick(() => {
                              this.onSetAppException(item.candidate.stableId, 'auto');
                            })
                          Text('指定走 VPN')
                            .fontSize(11)
                            .textAlign(TextAlign.Center)
                            .fontColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_vpn' ? this.palette().textOnAccent : this.palette().textMuted)
                            .padding({ top: 5, bottom: 5 })
                            .backgroundColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_vpn' ? this.palette().buttonBlue : this.palette().bgCard)
                            .border({ width: 1, color: this.getExceptionPolicy(item.candidate.stableId) === 'force_vpn' ? this.palette().primaryBlue : this.palette().borderSubtle })
                            .borderRadius(7)
                            .layoutWeight(1)
                            .onClick(() => {
                              this.onSetAppException(item.candidate.stableId, 'force_vpn');
                            })
                          Text('指定直连')
                            .fontSize(11)
                            .textAlign(TextAlign.Center)
                            .fontColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_direct' ? this.palette().textPrimary : this.palette().textMuted)
                            .padding({ top: 5, bottom: 5 })
                            .backgroundColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_direct' ? this.palette().successBg : this.palette().bgCard)
                            .border({ width: 1, color: this.getExceptionPolicy(item.candidate.stableId) === 'force_direct' ? this.palette().successGreen : this.palette().borderSubtle })
                            .borderRadius(7)
                            .layoutWeight(1)
                            .onClick(() => {
                              this.onSetAppException(item.candidate.stableId, 'force_direct');
                            })
                        }
                        .width('100%')
                      }
                      .width('100%')
                      .padding(10)
                      .backgroundColor(this.palette().bgCanvas)
                      .border({ width: 1, color: this.palette().borderSubtle })
                      .borderRadius(10)
                    }, (item: AppSearchResultItem) => `${item.candidate.stableId}_${this.getExceptionPolicy(item.candidate.stableId)}_${item.effectiveIdentityStatus}`)
                  }

                  if (this.pendingAppNotes.length > 0) {
                    Column({ space: 4 }) {
                      Text(`本地待核验备注（${this.pendingAppNotes.length} 项，不生成流量规则）：`)
                        .fontSize(10)
                        .fontColor(this.palette().textHint)
                        .width('100%')
                      ForEach(this.pendingAppNotes, (note: PendingAppNoteRecord) => {
                        Row() {
                          Text(`• ${note.publicAppName}`)
                            .fontSize(11)
                            .fontColor(this.palette().textSecondary)
                            .layoutWeight(1)
                          Text('移除')
                            .fontSize(10)
                            .fontColor(this.palette().errorRed)
                            .onClick(() => {
                              this.onRemovePendingAppNote(note.id);
                            })
                        }
                        .width('100%')
                      }, (note: PendingAppNoteRecord) => note.id)
                    }
                    .width('100%')
                    .padding(8)
                    .backgroundColor(this.palette().bgCanvas)
                    .borderRadius(8)
                  }
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            // 2. Fallback Policy Selector (仅指定服务 vs 境外默认代理 vs 全部代理)
            Column({ space: 10 }) {
              Row() {
                Text('未命中与其余流量策略')
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text(this.showPriorityGuide ? '收起说明 ▴' : '优先级与边界 ▾')
                  .fontSize(11)
                  .fontColor(this.palette().glowBlue)
                  .onClick(() => {
                    this.showPriorityGuide = !this.showPriorityGuide;
                  })
              }
              .width('100%')

              Row({ space: 8 }) {
                this.buildPolicyPill('仅指定服务', 'designated_only')
                this.buildPolicyPill('国内直连·境外代理', 'overseas_proxy')
                this.buildPolicyPill('全部代理', 'global_proxy')
              }
              .width('100%')

              Text(this.policyExplanation())
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .width('100%')

              if (this.showPriorityGuide) {
                Column({ space: 6 }) {
                  Text('路由与分流 DNS 匹配优先级：')
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().textPrimary)
                    .width('100%')
                  Text('1. 用户直连例外（直连 + 本地 DNS）\n2. 用户代理例外（代理 + 远端加密 DNS）\n3. 局域网与私网地址 / 本地域名（直连 + 本地 DNS）\n4. 已勾选境外服务规则组（代理 + 远端加密 DNS）\n5. 国内域名与国内 BGP IPv4/IPv6 地址段（直连 + 本地 DNS）\n6. 其余与未识别流量：按“仅指定服务（直连）”或“境外默认代理（代理）”兜底')
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .width('100%')
                  Text('诚实边界说明：规则基于开源域名与 BGP IPv4/IPv6 数据，无法用域名精确证明应用国别；若浏览器或应用启用独立加密 DNS（DoH）且开启 ECH 隐藏 SNI，或与境外业务共用第三方 CDN 域名，分流可能退化为按目标 IP 判断。规则解析异常时将拒绝回退为不安全的全量放行。')
                    .fontSize(10)
                    .fontColor(this.palette().textHint)
                    .width('100%')
                }
                .width('100%')
                .padding(10)
                .backgroundColor(this.palette().bgCanvas)
                .borderRadius(10)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            // 3. Expandable Overseas Service Groups (ChatGPT/OpenAI + Google 全家桶 12 sub-services)
            ForEach(this.serviceGroups.groups, (group: ServiceGroupDefinition) => {
              Column({ space: 10 }) {
                Row({ space: 10 }) {
                  Image(this.resolveIconResource(group.iconKey))
                    .width(38)
                    .height(38)
                    .borderRadius(10)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))

                  Column({ space: 2 }) {
                    Row({ space: 6 }) {
                      Text(group.titleZh)
                        .fontSize(14)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                      Text(`${this.countGroupSelected(group)}/${group.services.length}`)
                        .fontSize(10)
                        .fontColor(this.palette().glowBlue)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(6)
                    }
                    Text(group.subtitleZh)
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.expandedGroupId = this.expandedGroupId === group.id ? '' : group.id;
                  })

                  Toggle({ type: ToggleType.Switch, isOn: this.isGroupAnyEnabled(group) })
                    .selectedColor(this.palette().primaryBlue)
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.isGroupAnyEnabled(group)) {
                        this.onToggleServiceGroup(group.id, isOn);
                      }
                    })
                }
                .width('100%')

                // Expand / Collapse Row
                Row() {
                  Text(group.requiresSharedContainerNotice ? '共享容器/网页规则 · 点击展开子服务' : '点击展开子服务')
                    .fontSize(11)
                    .fontColor(this.palette().textHint)
                    .layoutWeight(1)
                  Text(this.expandedGroupId === group.id ? '收起 ▴' : '展开全部 ▾')
                    .fontSize(11)
                    .fontColor(this.palette().glowBlue)
                }
                .width('100%')
                .onClick(() => {
                  this.expandedGroupId = this.expandedGroupId === group.id ? '' : group.id;
                })

                if (this.expandedGroupId === group.id) {
                  if (group.sharedContainerNoticeZh.length > 0) {
                    Text(`共享容器影响预告：${group.sharedContainerNoticeZh}`)
                      .fontSize(11)
                      .fontColor(this.palette().glowBlue)
                      .width('100%')
                      .padding(8)
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(8)
                  }

                  ForEach(group.services, (svc: ServiceRuleItem) => {
                    Column({ space: 4 }) {
                      Row({ space: 10 }) {
                        Image(this.resolveIconResource(svc.iconKey))
                          .width(30)
                          .height(30)
                          .borderRadius(8)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))

                        Column({ space: 2 }) {
                          Row({ space: 6 }) {
                            Text(svc.titleZh)
                              .fontSize(13)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(this.palette().textPrimary)
                            if (this.isServiceAutoIncluded(svc.id)) {
                              Text('自动联动')
                                .fontSize(9)
                                .fontColor(this.palette().successGreen)
                                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                                .backgroundColor(this.palette().successBg)
                                .borderRadius(4)
                            }
                          }
                          Text(svc.subtitleZh)
                            .fontSize(10)
                            .fontColor(this.palette().textMuted)
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)

                        Toggle({
                          type: ToggleType.Switch,
                          isOn: this.isServiceExplicitlyEnabled(svc.id) || this.isServiceAutoIncluded(svc.id)
                        })
                          .selectedColor(this.palette().primaryBlue)
                          .onChange((isOn: boolean) => {
                            const currentExplicit: boolean = this.isServiceExplicitlyEnabled(svc.id);
                            if (isOn !== currentExplicit) {
                              this.onToggleServiceItem(svc.id, isOn);
                            }
                          })
                      }
                      .width('100%')

                      if (svc.sharedCdnNoteZh.length > 0) {
                        Text(svc.sharedCdnNoteZh)
                          .fontSize(10)
                          .fontColor(this.palette().textHint)
                          .width('100%')
                          .padding({ left: 40 })
                      }
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor(this.palette().bgCanvas)
                    .borderRadius(10)
                  }, (svc: ServiceRuleItem) => `${svc.id}_${this.isServiceExplicitlyEnabled(svc.id)}_${this.isServiceAutoIncluded(svc.id)}`)
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(14)
            }, (group: ServiceGroupDefinition) => `${group.id}_${this.expandedGroupId === group.id}_${this.countGroupSelected(group)}`)

            // 4. Optional User Domain Exceptions Card (NOT bundleName — pure website domain exceptions)
            Column({ space: 8 }) {
              Row() {
                Text(`自定义域名例外（直连 ${this.resolution.userDirectDomains.length} / 代理 ${this.resolution.userProxyDomains.length}）`)
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text(this.showDomainExceptions ? '收起 ▴' : '管理 ▾')
                  .fontSize(11)
                  .fontColor(this.palette().glowBlue)
              }
              .width('100%')
              .onClick(() => {
                this.showDomainExceptions = !this.showDomainExceptions;
              })

              if (this.showDomainExceptions) {
                Row({ space: 8 }) {
                  Button('加入直连例外')
                    .height(30).fontSize(11)
                    .fontColor(this.domainExceptionTarget === 'direct' ? this.palette().textOnAccent : this.palette().textMuted)
                    .backgroundColor(this.domainExceptionTarget === 'direct' ? this.palette().buttonBlue : this.palette().bgElevated)
                    .borderRadius(8).layoutWeight(1)
                    .onClick(() => { this.domainExceptionTarget = 'direct'; })
                  Button('加入代理例外')
                    .height(30).fontSize(11)
                    .fontColor(this.domainExceptionTarget === 'proxy' ? this.palette().textOnAccent : this.palette().textMuted)
                    .backgroundColor(this.domainExceptionTarget === 'proxy' ? this.palette().buttonBlue : this.palette().bgElevated)
                    .borderRadius(8).layoutWeight(1)
                    .onClick(() => { this.domainExceptionTarget = 'proxy'; })
                }
                .width('100%')

                Row({ space: 8 }) {
                  TextInput({ placeholder: '输入网站域名，例如 example.com', text: this.domainInputDraft })
                    .height(36).fontSize(12).fontColor(this.palette().textPrimary)
                    .placeholderColor(this.palette().textHint).backgroundColor(this.palette().bgCanvas)
                    .border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8).layoutWeight(1)
                    .onChange((v: string) => { this.domainInputDraft = v; })
                  Button('添加')
                    .height(36).fontSize(12).fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().buttonBlue).borderRadius(8)
                    .onClick(() => {
                      this.onAddDomainException(this.domainInputDraft, this.domainExceptionTarget);
                      this.domainInputDraft = '';
                    })
                }
                .width('100%')

                ForEach(this.resolution.userDirectDomains, (dom: string) => {
                  Row() {
                    Text(`直连 · ${dom}`).fontSize(12).fontColor(this.palette().successGreen).layoutWeight(1)
                    Button('撤销')
                      .height(26).fontSize(10).fontColor(this.palette().textSecondary)
                      .backgroundColor(this.palette().bgElevated).borderRadius(6)
                      .onClick(() => { this.onRemoveDomainException(dom, 'direct'); })
                  }
                  .width('100%').padding(8).backgroundColor(this.palette().bgCanvas).borderRadius(8)
                }, (dom: string) => `dx_${dom}`)

                ForEach(this.resolution.userProxyDomains, (dom: string) => {
                  Row() {
                    Text(`代理 · ${dom}`).fontSize(12).fontColor(this.palette().glowBlue).layoutWeight(1)
                    Button('撤销')
                      .height(26).fontSize(10).fontColor(this.palette().textSecondary)
                      .backgroundColor(this.palette().bgElevated).borderRadius(6)
                      .onClick(() => { this.onRemoveDomainException(dom, 'proxy'); })
                  }
                  .width('100%').padding(8).backgroundColor(this.palette().bgCanvas).borderRadius(8)
                }, (dom: string) => `px_${dom}`)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            // 5. Offline Rule Pack Status & Rollback Card (Zero background polling)
            Column({ space: 8 }) {
              Row() {
                Text('本地离线规则包')
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text(this.rulePackStatus.verifiedSha256 ? 'SHA-256 已校验' : '兜底基线')
                  .fontSize(10)
                  .fontColor(this.rulePackStatus.verifiedSha256 ? this.palette().successGreen : this.palette().warnAmber)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .backgroundColor(this.rulePackStatus.verifiedSha256 ? this.palette().successBg : this.palette().warnBg)
                  .borderRadius(6)
              }
              .width('100%')

              Text(`版本：v${this.rulePackStatus.activeVersion} · 国内域名 ${this.rulePackStatus.stats.cnDomainSuffixCount} 条 · 国内 IPv4 ${this.rulePackStatus.stats.cnIpv4CidrCount} 段 / IPv6 ${this.rulePackStatus.stats.cnIpv6CidrCount} 段`)
                .fontSize(11)
                .fontColor(this.palette().textSecondary)
                .width('100%')

              Text('来源：MIT 许可开源规则（v2fly/domain-list-community 与 china-operator-ip），离线内置可用、无后台高频探测；更新需通过完整 SHA-256 校验，失败自动保留原版本。')
                .fontSize(10)
                .fontColor(this.palette().textHint)
                .width('100%')

              if (this.rulePackStatus.lastOperationNote.length > 0) {
                Text(this.rulePackStatus.lastOperationNote)
                  .fontSize(10)
                  .fontColor(this.palette().textMuted)
                  .width('100%')
              }

              Row({ space: 8 }) {
                if (this.rulePackStatus.hasRollbackBackup) {
                  Button(`回退 v${this.rulePackStatus.backupVersion}`)
                    .height(32).fontSize(11).fontColor(this.palette().warnAmber)
                    .backgroundColor(this.palette().warnBg).borderRadius(8).layoutWeight(1)
                    .onClick(() => { this.onRollbackRulePack(); })
                }
                Button('校验并恢复内置离线基线')
                  .height(32).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(8).layoutWeight(1)
                  .onClick(() => { this.onResetRulePackBaseline(); })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
          } else {
            // ================= SUB-TAB 2: Native App Selection & Preview (ZERO manual ID input!) =================
            // 1. 3 App Capture Modes
            Row({ space: 8 }) {
              this.buildModeSelectorPill('仅所选', SplitTunnelMode.ALLOW_LIST)
              this.buildModeSelectorPill('绕过所选', SplitTunnelMode.BYPASS_LIST)
              this.buildModeSelectorPill('全量模式', SplitTunnelMode.ALL_APPS)
            }
            .width('100%')

            // 2. Selected Preview Card (with 1-tap revoke per app & per service!)
            Column({ space: 8 }) {
              Row() {
                Text('当前生效范围预览')
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text(`${ClientFormatters.splitModeLabel(this.splitMode)} · 上限 256`)
                  .fontSize(10)
                  .fontColor(this.palette().glowBlue)
              }
              .width('100%')

              if (this.splitMode === SplitTunnelMode.ALL_APPS) {
                Text('全量模式：设备所有第三方应用流量进入隧道，由“智能分流”规则决定直连或代理（LinkFlow 自身出站由系统逐套接字保护防回环）。')
                  .fontSize(11)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')
              } else {
                if (this.selectedNativeApps().length === 0) {
                  Text(this.splitMode === SplitTunnelMode.ALLOW_LIST
                    ? '当前未选择任何可用原生应用（仅所选模式下空列表将拒绝连接，不会静默转全量）。'
                    : '当前未设置绕过应用：除 LinkFlow 自身外其余全部应用进入隧道分流。')
                    .fontSize(11)
                    .fontColor(this.splitMode === SplitTunnelMode.ALLOW_LIST ? this.palette().errorRed : this.palette().textMuted)
                    .width('100%')
                } else {
                  ForEach(this.selectedNativeApps(), (sel: SplitAppItem) => {
                    Row({ space: 8 }) {
                      Image(this.resolveIconResource(sel.iconKey))
                        .width(26)
                        .height(26)
                        .borderRadius(6)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))
                      Text(sel.displayName)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.palette().textPrimary)
                        .layoutWeight(1)
                      Text(this.splitMode === SplitTunnelMode.ALLOW_LIST ? '纳入隧道' : '绕过直连')
                        .fontSize(10)
                        .fontColor(this.palette().glowBlue)
                      Button('撤销')
                        .height(26)
                        .fontSize(10)
                        .fontColor(this.palette().textSecondary)
                        .backgroundColor(this.palette().bgElevated)
                        .borderRadius(6)
                        .onClick(() => {
                          this.onRevokeSelectedApp(sel.bundleName);
                        })
                    }
                    .width('100%')
                    .padding(8)
                    .backgroundColor(this.palette().bgCanvas)
                    .borderRadius(8)
                  }, (sel: SplitAppItem) => `sel_${sel.id}_${this.splitMode}`)
                }
              }

              if (this.enabledServicePreviewList().length > 0) {
                Divider().color(this.palette().borderSubtle).strokeWidth(1)
                Text(`已启用的境外服务规则（${this.enabledServicePreviewList().length} 项）：`)
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
                  .width('100%')
                ForEach(this.enabledServicePreviewList(), (sp: EnabledServicePreviewItem) => {
                  Row({ space: 8 }) {
                    Image(this.resolveIconResource(sp.iconKey))
                      .width(22)
                      .height(22)
                      .borderRadius(5)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))
                    Text(sp.autoDependency ? `${sp.titleZh}（自动联动）` : sp.titleZh)
                      .fontSize(11)
                      .fontColor(this.palette().textSecondary)
                      .layoutWeight(1)
                    if (!sp.autoDependency) {
                      Button('撤销')
                        .height(24)
                        .fontSize(10)
                        .fontColor(this.palette().textSecondary)
                        .backgroundColor(this.palette().bgElevated)
                        .borderRadius(6)
                        .onClick(() => {
                          this.onToggleServiceItem(sp.id, false);
                        })
                    }
                  }
                  .width('100%')
                }, (sp: EnabledServicePreviewItem) => `sp_${sp.id}_${sp.autoDependency}`)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            if (this.splitMode !== SplitTunnelMode.ALL_APPS) {
              // 3. Optional Search + Favorites + Select All / Clear All
              Row({ space: 8 }) {
                TextInput({ placeholder: '搜索应用或服务名称', text: this.searchQuery })
                  .height(38)
                  .fontSize(12)
                  .fontColor(this.palette().textPrimary)
                  .placeholderColor(this.palette().textHint)
                  .backgroundColor(this.palette().bgElevated)
                  .border({ width: 1, color: this.palette().borderSubtle })
                  .borderRadius(10)
                  .layoutWeight(1)
                  .onChange((v: string) => {
                    this.searchQuery = v;
                  })
                Button(this.favoritesOnly ? '★ 已收藏' : '☆ 收藏')
                  .height(38)
                  .fontSize(12)
                  .fontColor(this.favoritesOnly ? this.palette().warnAmber : this.palette().textSecondary)
                  .backgroundColor(this.favoritesOnly ? this.palette().warnBg : this.palette().bgElevated)
                  .border({ width: 1, color: this.favoritesOnly ? this.palette().warnAmber : this.palette().borderSubtle })
                  .borderRadius(10)
                  .onClick(() => {
                    this.favoritesOnly = !this.favoritesOnly;
                  })
              }
              .width('100%')

              Row({ space: 8 }) {
                Button('全选可用应用')
                  .height(32).fontSize(11).fontColor(this.palette().glowBlue)
                  .backgroundColor(this.palette().activeBlueBg)
                  .border({ width: 1, color: this.palette().primaryBlue })
                  .borderRadius(8).layoutWeight(1)
                  .onClick(() => { this.onSelectAllApps(true); })
                Button('取消全选')
                  .height(32).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated)
                  .border({ width: 1, color: this.palette().borderSubtle })
                  .borderRadius(8).layoutWeight(1)
                  .onClick(() => { this.onSelectAllApps(false); })
              }
              .width('100%')

              // 4. Categorized Native Apps & Service-Backed Presets (with real icons & checkboxes)
              ForEach(this.categories, (cat: PresetCategoryMeta) => {
                Column({ space: 8 }) {
                  Row({ space: 10 }) {
                    Image(this.resolveIconResource(this.categoryIconKey(cat.id)))
                      .width(36)
                      .height(36)
                      .borderRadius(9)

                    Column({ space: 2 }) {
                      Text(cat.titleZh)
                        .fontSize(14)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                      Text(cat.subtitleZh)
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    .onClick(() => {
                      this.expandedCategory = this.expandedCategory === cat.id ? '' : cat.id;
                    })

                    Toggle({ type: ToggleType.Switch, isOn: this.isCategorySelected(cat.id) })
                      .selectedColor(this.palette().primaryBlue)
                      .onChange((isOn: boolean) => {
                        if (isOn !== this.isCategorySelected(cat.id)) {
                          this.onToggleCategory(cat.id, isOn);
                        }
                      })
                  }
                  .width('100%')

                  if (this.expandedCategory === cat.id || this.searchQuery.trim().length > 0 || this.favoritesOnly) {
                    ForEach(this.appsInCategory(cat.id), (app: SplitAppItem) => {
                      Column({ space: 4 }) {
                        Row({ space: 8 }) {
                          Image(this.resolveIconResource(app.iconKey))
                            .width(32)
                            .height(32)
                            .borderRadius(8)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))

                          Column({ space: 2 }) {
                            Row({ space: 6 }) {
                              Text(app.displayName)
                                .fontSize(13)
                                .fontWeight(FontWeight.Medium)
                                .fontColor(this.palette().textPrimary)
                              Text(this.availabilityBadgeText(app))
                                .fontSize(9)
                                .fontColor(this.availabilityBadgeColor(app))
                                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                                .backgroundColor(this.availabilityBadgeBg(app))
                                .borderRadius(4)
                            }
                            Text(app.subtitleZh)
                              .fontSize(10)
                              .fontColor(this.palette().textMuted)
                          }
                          .alignItems(HorizontalAlign.Start)
                          .layoutWeight(1)

                          Text(app.isFavorite ? '★' : '☆')
                            .fontSize(15)
                            .fontColor(app.isFavorite ? this.palette().warnAmber : this.palette().textHint)
                            .onClick(() => {
                              this.onToggleFavorite(app.id);
                            })

                          if (this.isItemSelectable(app)) {
                            Checkbox()
                              .select(app.selected)
                              .selectedColor(this.palette().primaryBlue)
                              .onChange((checked: boolean) => {
                                if (checked !== app.selected) {
                                  this.onTogglePresetOrApp(app.id);
                                }
                              })
                          } else {
                            Text('不可枚举')
                              .fontSize(10)
                              .fontColor(this.palette().textHint)
                          }
                        }
                        .width('100%')

                        if (app.unavailableReasonZh.length > 0) {
                          Text(app.unavailableReasonZh)
                            .fontSize(10)
                            .fontColor(this.palette().textHint)
                            .width('100%')
                            .padding({ left: 40 })
                        }
                      }
                      .width('100%')
                      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                      .backgroundColor(this.palette().bgCanvas)
                      .borderRadius(10)
                    }, (app: SplitAppItem) => `${app.id}_${app.selected}_${app.isFavorite}`)
                  }
                }
                .width('100%')
                .padding(14)
                .backgroundColor(this.palette().bgCard)
                .border({ width: 1, color: this.palette().borderSubtle })
                .borderRadius(14)
              }, (cat: PresetCategoryMeta) => `${cat.id}_${this.expandedCategory === cat.id}_${this.isCategorySelected(cat.id)}`)
            }

            // 5. Honest HarmonyOS API 26 Permission Boundary Disclosure
            Column({ space: 6 }) {
              Text('关于 HarmonyOS 7.0（API 26）应用可见性说明')
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')
              Text(this.api26DisclosureText.length > 0
                ? this.api26DisclosureText
                : 'HarmonyOS 7.0 普通第三方应用不具备枚举本机全部已安装应用的系统特权。LinkFlow 严格使用公开能力，不要求您手填任何包名或技术标识；通过“智能分流（国内直连）”与服务规则组即可直接生效，单次应用列表上限 256 个且绝不同时下发黑白名单。无法读取系统应用图标时均显示明确的本地中性分类占位图，绝不假冒第三方官方商标。')
                .fontSize(11)
                .fontColor(this.palette().textHint)
                .width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(12)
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
