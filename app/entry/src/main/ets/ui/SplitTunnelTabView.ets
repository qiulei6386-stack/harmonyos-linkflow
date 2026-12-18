import { SplitTunnelMode } from '../common/ProbeModels';
import { CONSERVATIVE_BROWSER_BUNDLE } from '../common/SplitScopeFingerprint';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { ScopeSyncStatus } from '../core/ActiveScopeReceiptTracker';
import type { AppSearchResultItem } from '../core/AppSearchEngine';
import type { AppThemeMode } from '../core/AppSettingsStore';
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
  @Prop showAdvancedPage: boolean = false;
  @Prop splitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @Prop routingPolicy: RoutingFallbackPolicy = 'overseas_proxy';
  @Prop allApps: Array<SplitAppItem> = [];
  @Prop priorityApps: Array<AppSearchResultItem> = [];
  @Prop catalogSearchResults: Array<AppSearchResultItem> = [];
  @Prop appExceptions: Array<AppExceptionRecord> = [];
  @Prop pendingAppNotes: Array<PendingAppNoteRecord> = [];
  @Prop suggestionDraftPreview: string = '';
  @Prop serviceGroups: ServiceGroupsDocument = {
    schemaVersion: 1,
    packVersion: '2026.12.18-r1',
    groups: []
  };
  @Prop scopeSyncStatus: ScopeSyncStatus = {
    isSessionActive: false,
    hasReceipt: false,
    hasPendingChanges: false,
    activeSummaryText: '未连接（连接后按下方配置生效）',
    draftSummaryText: '仅华为浏览器 · 国内直连',
    activeFingerprint: '',
    draftFingerprint: '',
    canReconnectApply: false,
    canRevertDraft: false,
    pendingStatusBadgeZh: '未连接'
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
  @Prop isReconnectingApply: boolean = false;

  onToggleAdvancedPage: (open: boolean) => void = () => {};
  onReconnectApplyChanges: () => void = () => {};
  onRevertPendingDraft: () => void = () => {};
  onApplyOneTapSmartCnDirect: () => void = () => {};
  onSelectRoutingPolicy: (policy: RoutingFallbackPolicy) => void = () => {};
  onToggleServiceGroup: (groupId: string, enable: boolean) => void = () => {};
  onToggleServiceItem: (serviceId: string, enable: boolean) => void = () => {};
  onSelectMode: (mode: SplitTunnelMode) => void = () => {};
  onConfirmScopeExpansion: () => void = () => {};
  onCancelScopeExpansion: () => void = () => {};
  onResetConservativeDefault: () => void = () => {};
  onRevokeSelectedApp: (bundleName: string) => void = () => {};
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

  // Background-indexed single-row search query (never dumps 120 items or 12 categories on primary screen!)
  @State private catalogSearchQuery: string = '';
  @State private expandedAppPickerId: string = '';
  @State private expandedGroupId: string = '';
  @State private showPriorityGuide: boolean = false;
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
      return '走 VPN';
    }
    if (policy === 'force_direct') {
      return '直连';
    }
    return '跟随智能';
  }

  private identityBadgeText(item: AppSearchResultItem): string {
    return item.effectiveIdentityStatus === 'device_verified' ? '已核验' : '待核验';
  }

  private auditStatusLabel(item: AppExceptionAuditItem): string {
    if (item.effectiveStatus === 'effective_native_and_core') {
      return '两层已生效';
    }
    if (item.effectiveStatus === 'effective_service_rule_shared_container') {
      return '服务规则已生效';
    }
    if (item.effectiveStatus === 'blocked_cn_overlap_conflict') {
      return '国内规则冲突 · 未生效';
    }
    if (item.effectiveStatus === 'blocked_layer1_all_apps_direct_conflict') {
      return '全量接管冲突 · 未生效';
    }
    if (item.effectiveStatus === 'blocked_layer1_not_captured') {
      return '应用层未接管 · 未生效';
    }
    return '待核验 · 未生效';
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
      return '仅指定服务：仅您勾选的境外服务与自定义代理例外经代理转发，其余流量一律直连。';
    }
    if (this.routingPolicy === 'overseas_proxy') {
      return '智能分流（国内直连）：局域网、国内域名、国内 IPv4/IPv6 与直连例外直连，指定境外服务及未命中直连规则的境外流量经代理与远端加密 DNS 转发。';
    }
    return '全部代理：除局域网与您设置的直连例外外，其余全部流量经代理转发（扩大范围需重新确认）。';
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

  @Builder
  private buildScopeConfirmationOrErrorBanner() {
    // Prominent Bound Scope Expansion Confirmation Card (always visible at top when expanded!)
    if (this.resolution.requiresScopeConfirmation) {
      Column({ space: 8 }) {
        Text('需重新确认扩大后的分流范围')
          .fontSize(13)
          .fontWeight(600)
          .fontColor(this.palette().warnAmber)
          .width('100%')
        Text(`编辑后的范围（${this.resolution.summaryText}）已超出上次授权基线，确认将严格绑定本次模式、应用与规则，后续继续扩大时仍需再次确认：`)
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
            .constraintSize({ minHeight: 44 })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().textOnAccent)
            .backgroundColor(this.palette().buttonBlue)
            .borderRadius(10)
            .layoutWeight(1)
            .accessibilityText('确认授权扩大后的分流范围')
            .onClick(() => {
              this.onConfirmScopeExpansion();
            })
          Button('取消并保留原配置')
            .constraintSize({ minHeight: 44 })
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .backgroundColor(this.palette().bgElevated)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(10)
            .layoutWeight(1)
            .accessibilityText('取消扩大并保留原配置')
            .onClick(() => {
              this.onCancelScopeExpansion();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().warnBg)
      .border({ width: 1, color: this.palette().warnBorder })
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
          .constraintSize({ minHeight: 44 })
          .fontSize(12)
          .fontColor(this.palette().textOnAccent)
          .backgroundColor(this.palette().buttonBlue)
          .borderRadius(10)
          .onClick(() => {
            this.onResetConservativeDefault();
          })
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().errorBg)
      .border({ width: 1, color: this.palette().errorBorder })
      .borderRadius(14)
    }
  }

  @Builder
  private buildAppPolicyRow(item: AppSearchResultItem) {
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
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.identityBadgeText(item))
              .fontSize(10)
              .fontColor(item.effectiveIdentityStatus === 'device_verified' ? this.palette().successGreen : this.palette().warnAmber)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .backgroundColor(item.effectiveIdentityStatus === 'device_verified' ? this.palette().successBg : this.palette().warnBg)
              .borderRadius(6)
          }
          Text(
            item.effectiveIdentityStatus === 'device_verified'
              ? `${item.candidate.category} · ${item.installStateZh}`
              : '待核验：未获得真实鸿蒙身份，不会伪装已安装或已分流'
          )
            .fontSize(10)
            .fontColor(this.palette().textMuted)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 6 }) {
        Text('跟随智能')
          .fontSize(11)
          .textAlign(TextAlign.Center)
          .fontColor(this.getExceptionPolicy(item.candidate.stableId) === 'auto' ? this.palette().textPrimary : this.palette().textMuted)
          .constraintSize({ minHeight: 40 })
          .padding({ top: 8, bottom: 8, left: 4, right: 4 })
          .backgroundColor(this.getExceptionPolicy(item.candidate.stableId) === 'auto' ? this.palette().bgElevated : this.palette().bgCard)
          .border({ width: 1, color: this.getExceptionPolicy(item.candidate.stableId) === 'auto' ? this.palette().primaryBlue : this.palette().borderSubtle })
          .borderRadius(8)
          .layoutWeight(1)
          .accessibilityText(`${item.candidate.name} 跟随智能分流`)
          .onClick(() => {
            this.onSetAppException(item.candidate.stableId, 'auto');
          })
        Text('走 VPN')
          .fontSize(11)
          .textAlign(TextAlign.Center)
          .fontColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_vpn' ? this.palette().textOnAccent : this.palette().textMuted)
          .constraintSize({ minHeight: 40 })
          .padding({ top: 8, bottom: 8, left: 4, right: 4 })
          .backgroundColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_vpn' ? this.palette().buttonBlue : this.palette().bgCard)
          .border({ width: 1, color: this.getExceptionPolicy(item.candidate.stableId) === 'force_vpn' ? this.palette().primaryBlue : this.palette().borderSubtle })
          .borderRadius(8)
          .layoutWeight(1)
          .accessibilityText(`${item.candidate.name} 指定走 VPN`)
          .onClick(() => {
            this.onSetAppException(item.candidate.stableId, 'force_vpn');
          })
        Text('直连')
          .fontSize(11)
          .textAlign(TextAlign.Center)
          .fontColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_direct' ? this.palette().textPrimary : this.palette().textMuted)
          .constraintSize({ minHeight: 40 })
          .padding({ top: 8, bottom: 8, left: 4, right: 4 })
          .backgroundColor(this.getExceptionPolicy(item.candidate.stableId) === 'force_direct' ? this.palette().successBg : this.palette().bgCard)
          .border({ width: 1, color: this.getExceptionPolicy(item.candidate.stableId) === 'force_direct' ? this.palette().successGreen : this.palette().borderSubtle })
          .borderRadius(8)
          .layoutWeight(1)
          .accessibilityText(`${item.candidate.name} 指定直连`)
          .onClick(() => {
            this.onSetAppException(item.candidate.stableId, 'force_direct');
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor(this.palette().bgElevated)
    .border({ width: 1, color: this.palette().borderSubtle })
    .borderRadius(10)
  }

  @Builder
  private buildModeSelectorPill(label: string, target: SplitTunnelMode) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.splitMode === target ? 600 : FontWeight.Normal)
      .fontColor(this.splitMode === target ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: 44 })
      .padding({ top: 10, bottom: 10, left: 6, right: 6 })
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
      .constraintSize({ minHeight: 44 })
      .padding({ top: 10, bottom: 10, left: 6, right: 6 })
      .backgroundColor(this.routingPolicy === target ? this.palette().activeBlueBg : this.palette().bgElevated)
      .border({ width: 1, color: this.routingPolicy === target ? this.palette().primaryBlue : this.palette().borderSubtle })
      .borderRadius(10)
      .layoutWeight(1)
      .onClick(() => {
        if (this.routingPolicy !== target) {
          this.onSelectRoutingPolicy(target);
        }
      })
  }

  @Builder
  private buildAdvancedSubpage() {
    Column() {
      // Secondary Subpage Header
      Row({ space: 10 }) {
        Row() {
          Image($r('app.media.ic_arrow_back'))
            .width(18)
            .height(18)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textPrimary)
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgElevated)
        .borderRadius(22)
        .accessibilityText('返回智能分流首页')
        .onClick(() => {
          this.onToggleAdvancedPage(false);
        })

        Column({ space: 2 }) {
          Text('高级分流与规则诊断')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
          Text('服务规则、域名例外、应用接管模式与离线规则包')
            .fontSize(11)
            .fontColor(this.palette().textMuted)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          this.buildScopeConfirmationOrErrorBanner()

          if (this.feedbackMessage.length > 0) {
            Text(this.feedbackMessage)
              .fontSize(12)
              .fontColor(this.feedbackIsError ? this.palette().warnAmber : this.palette().successGreen)
              .width('100%')
              .padding(10)
              .backgroundColor(this.feedbackIsError ? this.palette().warnBg : this.palette().successBg)
              .borderRadius(10)
          }

          // 1. Routing Fallback Policy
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
                .padding({ top: 6, bottom: 6, left: 6 })
                .onClick(() => {
                  this.showPriorityGuide = !this.showPriorityGuide;
                })
            }
            .width('100%')

            Row({ space: 8 }) {
              this.buildPolicyPill('仅指定服务', 'designated_only')
              this.buildPolicyPill('国内直连', 'overseas_proxy')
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
                Text('1. 用户直连例外（直连 + 本地 DNS）\n2. 用户代理例外（代理 + 远端加密 DNS）\n3. 局域网与私网地址 / 本地域名（直连 + 本地 DNS）\n4. 已勾选境外服务规则组（代理 + 远端加密 DNS）\n5. 国内域名与国内 BGP IPv4/IPv6 地址段（直连 + 本地 DNS）\n6. 其余与未识别流量：按兜底策略转发')
                  .fontSize(11)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')
                Text('边界说明：规则基于开源域名与 BGP IPv4/IPv6 数据，无法用域名精确证明应用国别；独立 DoH+ECH 或第三方共享 CDN 域名可能退化为按目标 IP 判断。')
                  .fontSize(10)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.palette().bgElevated)
              .borderRadius(10)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 2. App Capture Mode & Existing Selected Verified Apps Preview (ZERO old 6-category cards!)
          Column({ space: 10 }) {
            Row() {
              Text('系统层应用接管范围')
                .fontSize(14)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
              Text(`${ClientFormatters.splitModeLabel(this.splitMode)} · 上限 256`)
                .fontSize(11)
                .fontColor(this.palette().glowBlue)
            }
            .width('100%')

            Row({ space: 8 }) {
              this.buildModeSelectorPill('仅所选', SplitTunnelMode.ALLOW_LIST)
              this.buildModeSelectorPill('绕过所选', SplitTunnelMode.BYPASS_LIST)
              this.buildModeSelectorPill('全量模式', SplitTunnelMode.ALL_APPS)
            }
            .width('100%')

            if (this.splitMode === SplitTunnelMode.ALL_APPS) {
              Text('全量模式：第三方应用流量进入隧道由智能规则分流（LinkFlow 自身出站由系统逐套接字保护防回环）。')
                .fontSize(11)
                .fontColor(this.palette().textSecondary)
                .width('100%')
            } else if (this.selectedNativeApps().length === 0) {
              Text(this.splitMode === SplitTunnelMode.ALLOW_LIST
                ? '当前未选择任何已核验应用（仅所选模式下空列表将拒绝连接，绝不静默转全量）。'
                : '当前未设置绕过应用：除 LinkFlow 自身外其余应用进入隧道分流。')
                .fontSize(11)
                .fontColor(this.splitMode === SplitTunnelMode.ALLOW_LIST ? this.palette().errorRed : this.palette().textMuted)
                .width('100%')
            } else {
              ForEach(this.selectedNativeApps(), (sel: SplitAppItem) => {
                Row({ space: 8 }) {
                  Image(this.resolveIconResource(sel.iconKey))
                    .width(28)
                    .height(28)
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
                    .constraintSize({ minWidth: 52, minHeight: 36 })
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .backgroundColor(this.palette().bgElevated)
                    .borderRadius(8)
                    .onClick(() => {
                      this.onRevokeSelectedApp(sel.bundleName);
                    })
                }
                .width('100%')
                .padding(8)
                .backgroundColor(this.palette().bgElevated)
                .borderRadius(8)
              }, (sel: SplitAppItem) => `adv_sel_${sel.id}_${this.splitMode}`)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // 3. Expandable Overseas Service Groups (ChatGPT/OpenAI, Google 全家桶, etc.)
          ForEach(this.serviceGroups.groups, (group: ServiceGroupDefinition) => {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Image(this.resolveIconResource(group.iconKey))
                  .width(36)
                  .height(36)
                  .borderRadius(9)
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

              Row() {
                Text(group.requiresSharedContainerNotice ? '共享容器/网页服务规则 · 点击展开子项' : '点击展开子服务')
                  .fontSize(11)
                  .fontColor(this.palette().textHint)
                  .layoutWeight(1)
                Text(this.expandedGroupId === group.id ? '收起 ▴' : '展开 ▾')
                  .fontSize(11)
                  .fontColor(this.palette().glowBlue)
              }
              .width('100%')
              .constraintSize({ minHeight: 32 })
              .alignItems(VerticalAlign.Center)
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
                        .width(28)
                        .height(28)
                        .borderRadius(7)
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
                        .padding({ left: 38 })
                    }
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor(this.palette().bgElevated)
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

          // 4. Custom Website Domain Exceptions
          Column({ space: 8 }) {
            Text(`自定义网站域名例外（直连 ${this.resolution.userDirectDomains.length} / 代理 ${this.resolution.userProxyDomains.length}）`)
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .width('100%')

            Row({ space: 8 }) {
              Button('直连例外')
                .constraintSize({ minHeight: 40 }).fontSize(12)
                .fontColor(this.domainExceptionTarget === 'direct' ? this.palette().textOnAccent : this.palette().textMuted)
                .backgroundColor(this.domainExceptionTarget === 'direct' ? this.palette().buttonBlue : this.palette().bgElevated)
                .borderRadius(8).layoutWeight(1)
                .onClick(() => { this.domainExceptionTarget = 'direct'; })
              Button('代理例外')
                .constraintSize({ minHeight: 40 }).fontSize(12)
                .fontColor(this.domainExceptionTarget === 'proxy' ? this.palette().textOnAccent : this.palette().textMuted)
                .backgroundColor(this.domainExceptionTarget === 'proxy' ? this.palette().buttonBlue : this.palette().bgElevated)
                .borderRadius(8).layoutWeight(1)
                .onClick(() => { this.domainExceptionTarget = 'proxy'; })
            }
            .width('100%')

            Row({ space: 8 }) {
              TextInput({ placeholder: '输入网站域名，例如 example.com', text: this.domainInputDraft })
                .height(44).fontSize(12).fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textHint).backgroundColor(this.palette().bgInput)
                .border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8).layoutWeight(1)
                .onChange((v: string) => { this.domainInputDraft = v; })
              Button('添加')
                .constraintSize({ minWidth: 64, minHeight: 44 }).fontSize(12).fontColor(this.palette().textOnAccent)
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
                  .constraintSize({ minWidth: 52, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(6)
                  .onClick(() => { this.onRemoveDomainException(dom, 'direct'); })
              }
              .width('100%').padding(8).backgroundColor(this.palette().bgElevated).borderRadius(8)
            }, (dom: string) => `dx_${dom}`)

            ForEach(this.resolution.userProxyDomains, (dom: string) => {
              Row() {
                Text(`代理 · ${dom}`).fontSize(12).fontColor(this.palette().glowBlue).layoutWeight(1)
                Button('撤销')
                  .constraintSize({ minWidth: 52, minHeight: 36 }).fontSize(11).fontColor(this.palette().textSecondary)
                  .backgroundColor(this.palette().bgElevated).borderRadius(6)
                  .onClick(() => { this.onRemoveDomainException(dom, 'proxy'); })
              }
              .width('100%').padding(8).backgroundColor(this.palette().bgElevated).borderRadius(8)
            }, (dom: string) => `px_${dom}`)

            if (this.enabledServicePreviewList().length > 0) {
              Divider().color(this.palette().borderSubtle).strokeWidth(1)
              Text(`已启用境外服务规则（${this.enabledServicePreviewList().length} 项）`)
                .fontSize(11).fontColor(this.palette().textMuted).width('100%')
              ForEach(this.enabledServicePreviewList(), (sp: EnabledServicePreviewItem) => {
                Row({ space: 8 }) {
                  Text(sp.autoDependency ? `${sp.titleZh}（自动联动）` : sp.titleZh)
                    .fontSize(11).fontColor(this.palette().textSecondary).layoutWeight(1)
                  if (!sp.autoDependency) {
                    Button('撤销')
                      .constraintSize({ minWidth: 52, minHeight: 32 }).fontSize(10)
                      .fontColor(this.palette().textSecondary).backgroundColor(this.palette().bgElevated).borderRadius(6)
                      .onClick(() => { this.onToggleServiceItem(sp.id, false); })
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

          // 5. Offline Rule Pack Version, SHA-256 & Rollback
          Column({ space: 8 }) {
            Row() {
              Text('本地离线规则包与版本')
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

            Text('来源：MIT 许可开源规则（v2fly/domain-list-community 与 china-operator-ip），离线内置可用、无后台高频探测。')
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
                  .constraintSize({ minHeight: 40 }).fontSize(11).fontColor(this.palette().warnAmber)
                  .backgroundColor(this.palette().warnBg).borderRadius(8).layoutWeight(1)
                  .onClick(() => { this.onRollbackRulePack(); })
              }
              Button('校验并恢复内置离线基线')
                .constraintSize({ minHeight: 40 }).fontSize(11).fontColor(this.palette().textSecondary)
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

          // 6. Honest HarmonyOS API 26 Permission Boundary Disclosure
          Column({ space: 6 }) {
            Text('HarmonyOS 7.0（API 26）应用可见性边界')
              .fontSize(12)
              .fontWeight(600)
              .fontColor(this.palette().textPrimary)
              .width('100%')
            Text(this.api26DisclosureText.length > 0
              ? this.api26DisclosureText
              : 'HarmonyOS 7.0 普通第三方应用无法枚举全机应用。LinkFlow 不要求手填包名，不猜测 Android 包名，无法读取系统图标时显示明确的中性分类占位图，绝不假冒第三方官方商标。')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
              .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(12)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }

  build() {
    if (this.showAdvancedPage) {
      this.buildAdvancedSubpage()
    } else {
      Column() {
        // Streamlined Primary Header
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text('智能分流')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('默认自动国内直连、境外按规则代理，无需手动配置分类')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.policyDisplayTitle(this.routingPolicy))
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor(this.palette().activeBlueBg)
            .borderRadius(10)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 8 })

        Scroll() {
          Column({ space: 12 }) {
            // Prominent Scope Confirmation or Validation Error Banner (always visible at top!)
            this.buildScopeConfirmationOrErrorBanner()

            if (this.feedbackMessage.length > 0) {
              Text(this.feedbackMessage)
                .fontSize(12)
                .fontColor(this.feedbackIsError ? this.palette().warnAmber : this.palette().successGreen)
                .width('100%')
                .padding(10)
                .backgroundColor(this.feedbackIsError ? this.palette().warnBg : this.palette().successBg)
                .borderRadius(10)
            }

            // 1. Smart Routing & Running Active Scope vs Pending Draft Scope Card
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Image(this.resolveIconResource('svc_smart'))
                  .width(38)
                  .height(38)
                  .borderRadius(10)
                  .objectFit(ImageFit.Contain)
                  .alt($r('app.media.ic_app_generic'))

                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text('智能分流（国内直连）')
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.palette().textPrimary)
                    Text(this.scopeSyncStatus.pendingStatusBadgeZh)
                      .fontSize(10)
                      .fontColor(this.scopeSyncStatus.hasPendingChanges
                        ? this.palette().warnAmber
                        : (this.scopeSyncStatus.isSessionActive ? this.palette().successGreen : this.palette().textMuted))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor(this.scopeSyncStatus.hasPendingChanges
                        ? this.palette().warnBg
                        : (this.scopeSyncStatus.isSessionActive ? this.palette().successBg : this.palette().bgElevated))
                      .borderRadius(6)
                  }
                  Text(
                    this.scopeSyncStatus.isSessionActive
                      ? `正在生效：${this.scopeSyncStatus.activeSummaryText}`
                      : `当前作用范围：${this.resolution.summaryText}`
                  )
                    .fontSize(12)
                    .fontColor(this.palette().textSecondary)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')

              // Active-vs-Draft pending changes banner (ONLY shown when live session differs from edited draft!)
              if (this.scopeSyncStatus.hasPendingChanges) {
                Column({ space: 8 }) {
                  Text(`待重连应用的新设置：${this.scopeSyncStatus.draftSummaryText}`)
                    .fontSize(11)
                    .fontWeight(600)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                  Row({ space: 8 }) {
                    Button(this.isReconnectingApply ? '正在重连应用…' : '重连应用更改')
                      .constraintSize({ minHeight: 44 })
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue)
                      .borderRadius(10)
                      .layoutWeight(1)
                      .enabled(this.scopeSyncStatus.canReconnectApply && !this.isReconnectingApply)
                      .accessibilityText('重新连接以应用修改后的分流设置')
                      .onClick(() => {
                        this.onReconnectApplyChanges();
                      })
                    if (this.scopeSyncStatus.canRevertDraft) {
                      Button('撤销更改')
                        .constraintSize({ minHeight: 44 })
                        .fontSize(12)
                        .fontColor(this.palette().textSecondary)
                        .backgroundColor(this.palette().bgElevated)
                        .border({ width: 1, color: this.palette().borderSubtle })
                        .borderRadius(10)
                        .layoutWeight(1)
                        .enabled(!this.isReconnectingApply)
                        .accessibilityText('撤销待应用的分流更改并恢复与当前会话一致')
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

              Button('一键启用智能分流（默认自动）')
                .width('100%')
                .constraintSize({ minHeight: 44 })
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().textOnAccent)
                .backgroundColor(this.palette().buttonBlue)
                .borderRadius(10)
                .accessibilityText('一键启用智能分流国内直连')
                .onClick(() => {
                  this.onApplyOneTapSmartCnDirect();
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().primaryBlue })
            .borderRadius(14)

            // 2. Single-Row Search / Add App Bar (120-app catalog runs purely as background index; zero 120-item wall!)
            Column({ space: 10 }) {
              Text('搜索或添加应用例外')
                .fontSize(14)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')

              Row({ space: 8 }) {
                TextInput({
                  placeholder: '搜索应用名 / 拼音 / 简称（QQ、微信、WhatsApp / WA）',
                  text: this.catalogSearchQuery
                })
                  .height(44)
                  .fontSize(12)
                  .fontColor(this.palette().textPrimary)
                  .placeholderColor(this.palette().textHint)
                  .backgroundColor(this.palette().bgInput)
                  .border({ width: 1, color: this.palette().borderSubtle })
                  .borderRadius(10)
                  .layoutWeight(1)
                  .accessibilityText('本地搜索应用添加分流例外')
                  .onChange((val: string) => {
                    this.catalogSearchQuery = val;
                    this.onCatalogQueryChanged(val, 'all');
                  })

                if (this.catalogSearchQuery.trim().length > 0) {
                  Button('清空')
                    .constraintSize({ minWidth: 56, minHeight: 44 })
                    .fontSize(12)
                    .fontColor(this.palette().textMuted)
                    .backgroundColor(this.palette().bgElevated)
                    .borderRadius(10)
                    .onClick(() => {
                      this.catalogSearchQuery = '';
                      this.onCatalogQueryChanged('', 'all');
                    })
                }
              }
              .width('100%')

              // When search is empty: ONLY show compact 3 priority verification apps (QQ / 微信 / WhatsApp)
              if (this.catalogSearchQuery.trim().length === 0) {
                Row({ space: 8 }) {
                  ForEach(this.priorityApps, (entry: AppSearchResultItem) => {
                    Column({ space: 4 }) {
                      Image(this.resolveIconResource(entry.candidate.iconKey))
                        .width(30)
                        .height(30)
                        .borderRadius(8)
                        .objectFit(ImageFit.Contain)
                        .alt($r('app.media.ic_app_generic'))
                      Text(entry.candidate.name)
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(
                        this.getExceptionPolicy(entry.candidate.stableId) !== 'auto'
                          ? this.exceptionPolicyLabel(this.getExceptionPolicy(entry.candidate.stableId))
                          : this.identityBadgeText(entry)
                      )
                        .fontSize(10)
                        .fontColor(
                          this.getExceptionPolicy(entry.candidate.stableId) === 'force_vpn'
                            ? this.palette().glowBlue
                            : (this.getExceptionPolicy(entry.candidate.stableId) === 'force_direct'
                              ? this.palette().successGreen
                              : this.palette().textMuted)
                        )
                    }
                    .layoutWeight(1)
                    .constraintSize({ minHeight: 74 })
                    .padding({ top: 8, bottom: 8, left: 4, right: 4 })
                    .justifyContent(FlexAlign.Center)
                    .alignItems(HorizontalAlign.Center)
                    .backgroundColor(
                      this.expandedAppPickerId === entry.candidate.stableId
                        ? this.palette().activeBlueBg
                        : this.palette().bgElevated
                    )
                    .border({
                      width: 1,
                      color: this.expandedAppPickerId === entry.candidate.stableId
                        ? this.palette().primaryBlue
                        : this.palette().borderSubtle
                    })
                    .borderRadius(10)
                    .accessibilityText(`${entry.candidate.name}，当前${this.exceptionPolicyLabel(this.getExceptionPolicy(entry.candidate.stableId))}，点击选择分流策略`)
                    .onClick(() => {
                      this.expandedAppPickerId = this.expandedAppPickerId === entry.candidate.stableId
                        ? ''
                        : entry.candidate.stableId;
                    })
                  }, (entry: AppSearchResultItem) => `${entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}_${this.expandedAppPickerId === entry.candidate.stableId}`)
                }
                .width('100%')

                // Explicit 3-way selector when user taps one of the priority chips
                ForEach(this.priorityApps, (entry: AppSearchResultItem) => {
                  if (this.expandedAppPickerId === entry.candidate.stableId) {
                    this.buildAppPolicyRow(entry)
                  }
                }, (entry: AppSearchResultItem) => `pick_${entry.candidate.stableId}_${this.expandedAppPickerId === entry.candidate.stableId}_${this.getExceptionPolicy(entry.candidate.stableId)}`)
              } else if (this.catalogSearchResults.length === 0) {
                // Zero-hit privacy-safe local handling (no manual bundleName, no upload)
                Column({ space: 8 }) {
                  Text(`本地索引暂未收录“${this.catalogSearchQuery.trim()}”`)
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().warnAmber)
                    .width('100%')
                  Text('不要求手填包名，不猜测 Android 包名，也不上传搜索词或本机清单。')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                  Row({ space: 8 }) {
                    Button('保存本地待核验备注')
                      .constraintSize({ minHeight: 40 })
                      .fontSize(11)
                      .fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue)
                      .borderRadius(8)
                      .layoutWeight(1)
                      .onClick(() => {
                        this.onSavePendingAppNote(this.catalogSearchQuery.trim());
                      })
                    Button('生成建议收录草稿')
                      .constraintSize({ minHeight: 40 })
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
                .backgroundColor(this.palette().bgElevated)
                .border({ width: 1, color: this.palette().warnBorder })
                .borderRadius(10)
              } else {
                // Compact top search matches from background 120-app index (max 8 visible at once)
                ForEach(this.catalogSearchResults.slice(0, 8), (item: AppSearchResultItem) => {
                  this.buildAppPolicyRow(item)
                }, (item: AppSearchResultItem) => `sr_${item.candidate.stableId}_${this.getExceptionPolicy(item.candidate.stableId)}_${item.effectiveIdentityStatus}`)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            // 3. Configured Exceptions List (已设例外列表)
            Column({ space: 8 }) {
              Row() {
                Text(`已设应用例外（${this.resolution.twoLayerAudit.items.length}）`)
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                Text('显式选择优先 · 恢复智能即撤销')
                  .fontSize(10)
                  .fontColor(this.palette().textHint)
              }
              .width('100%')

              if (this.resolution.twoLayerAudit.items.length === 0) {
                Text('当前未设置单独应用例外，全部流量由智能分流自动处理。')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
                  .width('100%')
                  .padding({ top: 6, bottom: 6 })
              } else {
                ForEach(this.resolution.twoLayerAudit.items, (auditItem: AppExceptionAuditItem) => {
                  Column({ space: 6 }) {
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
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.palette().errorRed)
                        .padding({ left: 8, right: 4, top: 6, bottom: 6 })
                        .accessibilityText(`撤销${auditItem.name}例外并恢复智能分流`)
                        .onClick(() => {
                          this.onSetAppException(auditItem.stableId, 'auto');
                        })
                    }
                    .width('100%')

                    Text(auditItem.reasonZh)
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                      .width('100%')
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor(this.palette().bgElevated)
                  .border({
                    width: 1,
                    color: auditItem.effective ? this.palette().borderSubtle : this.palette().warnBorder
                  })
                  .borderRadius(10)
                }, (auditItem: AppExceptionAuditItem) => `${auditItem.stableId}_${auditItem.policy}_${auditItem.effectiveStatus}`)

                if (this.resolution.twoLayerAudit.canOfferFeasibleAllowListMode) {
                  Button('改用经确认的“仅所选 + 核心全部代理”可行模式')
                    .width('100%')
                    .constraintSize({ minHeight: 44 })
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().buttonBlue)
                    .borderRadius(10)
                    .onClick(() => {
                      this.onApplyFeasibleAllowListMode();
                    })
                }
                if (this.resolution.twoLayerAudit.canOfferFeasibleBypassListMode) {
                  Button('改用经确认的“绕过所选”模式以确保直连生效')
                    .width('100%')
                    .constraintSize({ minHeight: 44 })
                    .fontSize(12)
                    .fontWeight(600)
                    .fontColor(this.palette().textOnAccent)
                    .backgroundColor(this.palette().buttonBlue)
                    .borderRadius(10)
                    .onClick(() => {
                      this.onApplyFeasibleBypassListMode();
                    })
                }
              }

              if (this.pendingAppNotes.length > 0) {
                Divider().color(this.palette().borderSubtle).strokeWidth(1)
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
                      .fontSize(11)
                      .fontColor(this.palette().errorRed)
                      .padding({ left: 8, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.onRemovePendingAppNote(note.id);
                      })
                  }
                  .width('100%')
                }, (note: PendingAppNoteRecord) => note.id)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)

            // 4. Secondary Page Entry (Advanced Services, Domains, Rule Pack & Diagnostics)
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('高级服务规则、域名与规则版本')
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text(`ChatGPT / Google 服务组 · 域名例外 · 规则 v${this.rulePackStatus.activeVersion}`)
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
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
            .constraintSize({ minHeight: 56 })
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .accessibilityText('打开高级服务规则、域名例外与规则诊断二级页')
            .onClick(() => {
              this.onToggleAdvancedPage(true);
            })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 20 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.palette().bgCanvas)
    }
  }
}
