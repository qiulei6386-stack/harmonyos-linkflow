import { SplitTunnelMode } from '../common/ProbeModels';
import type { Ipv6TunnelCoverageState } from '../common/ProbeModels';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { AppSearchEngine } from './AppSearchEngine';
import type { CapturedWebCarrierSummary } from './AppSearchEngine';
import type { AppCatalogCandidate } from './AppSearchCatalogData';
import type { ResolvedAppLocale } from './LocaleManager';
import type { StoredProfileMeta } from './ProfileStore';
import { SmartRoutingRules } from './SmartRoutingRules';
import type {
  RoutingEvaluationResult,
  ServiceGroupsDocument,
  ServiceOutboundAssignment,
  SmartRoutingSelection
} from './SmartRoutingRules';
import { SplitTunnelStore } from './SplitTunnelStore';
import type {
  AppServiceNodeBinding,
  EffectiveSplitResolution,
  SplitEditableSnapshot
} from './SplitTunnelStore';

export type LocalRouteCategory =
  | 'outside_app_scope'
  | 'predicted_direct'
  | 'predicted_primary_vpn'
  | 'predicted_group'
  | 'predicted_dedicated_node'
  | 'depends_on_dns_resolution'
  | 'ipv6_not_captured'
  | 'active_snapshot_unavailable'
  | 'blocked_invalid_node'
  | 'blocked_unconfirmed_scope'
  | 'blocked_invalid_scope';

export type ActiveScopeAvailability = 'disconnected' | 'available' | 'unavailable_unknown';

export interface LocalRouteRulePackContext {
  packVersion: string;
  source: 'active_sandbox' | 'bundled_offline' | 'builtin_fallback';
  verifiedSha256: boolean;
  cnFullDomains: Array<string>;
  cnDomainSuffixes: Array<string>;
  cnIpCidrs: Array<string>;
}

export interface RoutePredictionAppInput {
  label: string;
  bundleName: string;
  isContainerHost?: boolean;
  websiteOnly?: boolean;
  stableId?: string;
}

export interface RoutePredictionScopeInput {
  valid: boolean;
  clashGroupId?: string;
  clashGroupName?: string;
  mode: SplitTunnelMode;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  userDirectExactDomains: Array<string>;
  userProxyExactDomains: Array<string>;
  serviceNodeBindings: Array<AppServiceNodeBinding>;
  requiresScopeConfirmation: boolean;
  errorMessage: string;
  ipv6CoverageState?: Ipv6TunnelCoverageState;
}

export interface LocalRoutePredictionResult {
  category: LocalRouteCategory;
  assignedGroupId?: string;
  normalizedTarget: string;
  outboundLabel: string;
  outboundTag: string;
  dnsServerTag: string;
  rulePackVersion: string;
  usingFullRulePack: boolean;
  reasonSummary: string;
  dnsSummary: string;
  caveatSummary: string;
  assignedProfileId: string;
  assignedProfileName: string;
  priorityLayer: string;
}

export interface LocalRouteComparisonResult {
  normalizedTarget: string;
  appLabel: string;
  activeAvailability: ActiveScopeAvailability;
  activeResult: LocalRoutePredictionResult | null;
  draftResult: LocalRoutePredictionResult;
  differsFromActive: boolean;
  disclosureText: string;
}

/**
 * Pure local-only route predictor ("会走哪条线路").
 *
 * Security & privacy guarantees:
 * - Zero network requests, zero DNS lookups, zero disk writes, zero logging of user-entered domains.
 * - Uses the SAME full offline CN domain/IP rule pack version as active sing-box config (never pretending
 *   SmartRoutingRules's minimal fallback table is the active rule pack).
 * - Aligns primary/dedicated outbound & DNS tags strictly with ProfileConfigManager.
 * - Blocks with clear "暂不能连接" when primary or dedicated node is deleted/unavailable.
 * - Marks unmatched smart-routing domains as "取决于解析结果" without sending any DNS query.
 * - Reports IPv6 tunnel runtime truth honestly (rule-pack IPv6 entries do not mean IPv6 is captured).
 * - Never substitutes draft configuration when active session snapshot is unavailable (displays "未知").
 */
export class LocalRoutePredictor {
  public static getCatalogBrowserBundles(): Array<string> {
    return AppSearchEngine.getCatalogBrowserBundles();
  }

  public static getCatalogContainerHostBundles(): Array<string> {
    return AppSearchEngine.getCatalogContainerHostBundles();
  }

  /**
   * Builds selectable RoutePredictionAppInput entries dynamically from the bundled AppSearchCatalogData
   * single source of truth + currently selected/excluded bundles, NEVER hardcoding mismatched browser IDs.
   * Pure in-memory query (zero persistence, zero network, zero logging).
   */
  public static buildCatalogAppInputs(
    prioritizedBundles: Array<string> = [],
    rawQuery: string = '',
    maxCount: number = 24
  ): Array<RoutePredictionAppInput> {
    const engine: AppSearchEngine = SplitTunnelStore.getSharedSearchEngine();
    const out: Array<RoutePredictionAppInput> = [];
    const seenKeys: Set<string> = new Set<string>();
    const trimmedQuery: string = rawQuery.trim();

    const pushCandidate = (cand: AppCatalogCandidate): void => {
      const exactBundle: string = AppSearchEngine.resolveSelectablePresetBundle(cand);
      const isHost: boolean = AppSearchEngine.isCatalogContainerHostBundle(exactBundle);
      const isWebsiteOnly: boolean = exactBundle.length === 0;
      const key: string = exactBundle.length > 0 ? `b:${exactBundle}` : `s:${cand.stableId}`;
      if (seenKeys.has(key)) {
        return;
      }
      seenKeys.add(key);
      out.push({
        label: isWebsiteOnly ? `${cand.name}（网站）` : cand.name,
        bundleName: exactBundle,
        isContainerHost: isHost,
        websiteOnly: isWebsiteOnly,
        stableId: cand.stableId
      });
    };

    if (trimmedQuery.length > 0) {
      const hits = engine.search(trimmedQuery, 'all', [], [], false);
      for (let i = 0; i < hits.length && out.length < maxCount; i++) {
        pushCandidate(hits[i].candidate);
      }
      return out;
    }

    // 1. Prioritize currently selected/excluded bundles from user scope
    for (let i = 0; i < prioritizedBundles.length && out.length < maxCount; i++) {
      const b: string = prioritizedBundles[i].trim();
      if (b.length === 0) {
        continue;
      }
      const cand: AppCatalogCandidate | null = engine.getCandidateByPresetBundleName(b);
      if (cand !== null) {
        pushCandidate(cand);
      } else {
        const key: string = `b:${b}`;
        if (!seenKeys.has(key)) {
          seenKeys.add(key);
          out.push({
            label: AppSearchEngine.getCatalogBundleDisplayName(b) || b,
            bundleName: b,
            isContainerHost: AppSearchEngine.isCatalogContainerHostBundle(b),
            websiteOnly: false
          });
        }
      }
    }

    // 2. Pin catalog browsers and compatibility containers so users always pick the real carrier opening a site
    const browsers: Array<string> = AppSearchEngine.getCatalogBrowserBundles();
    for (let i = 0; i < browsers.length && out.length < maxCount; i++) {
      const cand: AppCatalogCandidate | null = engine.getCandidateByPresetBundleName(browsers[i]);
      if (cand !== null) {
        pushCandidate(cand);
      }
    }
    const containers: Array<string> = AppSearchEngine.getCatalogContainerHostBundles();
    for (let i = 0; i < containers.length && out.length < maxCount; i++) {
      const cand: AppCatalogCandidate | null = engine.getCandidateByPresetBundleName(containers[i]);
      if (cand !== null) {
        pushCandidate(cand);
      }
    }

    // 3. Pin frequently queried native apps (QQ / WeChat) then fill remaining catalog presets up to maxCount
    const quickIds: Array<string> = ['cand_001_qq', 'cand_002_weixin'];
    for (let i = 0; i < quickIds.length && out.length < maxCount; i++) {
      const cand: AppCatalogCandidate | null = engine.getCandidateById(quickIds[i]);
      if (cand !== null) {
        pushCandidate(cand);
      }
    }
    const presets: Array<AppCatalogCandidate> = engine.getSelectablePresetCandidates();
    for (let i = 0; i < presets.length && out.length < maxCount; i++) {
      pushCandidate(presets[i]);
    }
    return out;
  }

  public static normalizeTargetInput(raw: string): string {
    let text: string = raw.trim().toLowerCase();
    if (text.length === 0) {
      return '';
    }
    // Only the leading scheme belongs to the target. A nested URL in a path,
    // query or fragment is never the first host contacted by the browser.
    text = text.replace(/^(?:[a-z][a-z0-9+.-]*:)?\/\//, '');
    const end: number = text.search(/[\/?#\\]/);
    if (end >= 0) {
      text = text.substring(0, end);
    }
    // Drop user info before parsing a port. Never copy it to the preview.
    text = text.substring(text.lastIndexOf('@') + 1);
    // Strip IPv4/domain port while keeping bracketed IPv6 intact
    if (text.startsWith('[')) {
      const closeBracket: number = text.indexOf(']');
      if (closeBracket <= 1 || !/^(?::\d{1,5})?$/.test(text.substring(closeBracket + 1))) {
        return '';
      }
      text = text.substring(1, closeBracket);
    } else {
      const firstColon: number = text.indexOf(':');
      const lastColon: number = text.lastIndexOf(':');
      if (firstColon > 0 && firstColon === lastColon) {
        text = text.substring(0, firstColon);
      }
    }
    return SmartRoutingRules.unmapIpv4Target(text.replace(/^\.+/, '').replace(/\.+$/, '').trim());
  }

  public static fromEffectiveResolution(
    res: EffectiveSplitResolution,
    ipv6CoverageState: Ipv6TunnelCoverageState = 'disabled_ipv4_only',
    clashGroupId: string = '',
    clashGroupName: string = ''
  ): RoutePredictionScopeInput {
    return {
      valid: res.valid,
      clashGroupId: clashGroupId,
      clashGroupName: clashGroupName,
      mode: res.mode,
      trustedApplications: res.trustedApplications.slice(),
      blockedApplications: res.blockedApplications.slice(),
      routingPolicy: res.routingPolicy,
      enabledServiceIds: res.effectiveServiceIds.slice(),
      userDirectDomains: res.userDirectDomains.slice(),
      userProxyDomains: res.userProxyDomains.slice(),
      userDirectExactDomains: res.userDirectExactDomains !== undefined ? res.userDirectExactDomains.slice() : [],
      userProxyExactDomains: res.userProxyExactDomains !== undefined ? res.userProxyExactDomains.slice() : [],
      serviceNodeBindings: res.serviceNodeBindings !== undefined ? res.serviceNodeBindings.slice() : [],
      requiresScopeConfirmation: res.requiresScopeConfirmation,
      errorMessage: res.errorMessage,
      ipv6CoverageState: ipv6CoverageState
    };
  }

  public static fromEditableSnapshot(
    snap: SplitEditableSnapshot,
    selfBundleName: string,
    ipv6CoverageState: Ipv6TunnelCoverageState = 'disabled_ipv4_only',
    clashGroupId: string = '',
    clashGroupName: string = ''
  ): RoutePredictionScopeInput {
    const trusted: Array<string> = [];
    const blocked: Array<string> = [];
    const rawBundles: Array<string> = Array.isArray(snap.selectedBundles) ? snap.selectedBundles : [];
    for (let i = 0; i < rawBundles.length; i++) {
      const b: string = rawBundles[i].trim();
      if (b.length === 0 || b === selfBundleName) {
        continue;
      }
      if (snap.mode === SplitTunnelMode.ALLOW_LIST) {
        if (trusted.indexOf(b) < 0) {
          trusted.push(b);
        }
      } else if (snap.mode === SplitTunnelMode.BYPASS_LIST) {
        if (blocked.indexOf(b) < 0) {
          blocked.push(b);
        }
      }
    }
    if (snap.mode === SplitTunnelMode.BYPASS_LIST && selfBundleName.length > 0 && blocked.indexOf(selfBundleName) < 0) {
      blocked.push(selfBundleName);
    }

    const bindings: Array<AppServiceNodeBinding> = SplitTunnelStore.buildServiceNodeBindingsFromSnapshot(snap);

    const mergedServices: Array<string> = SplitTunnelStore.explicitServicesFromSnapshot(snap);
    for (let i = 0; i < bindings.length; i++) {
      const sid: string = bindings[i].serviceId;
      if (sid.length > 0 && mergedServices.indexOf(sid) < 0) {
        mergedServices.push(sid);
      }
    }

    const valid: boolean = snap.mode !== SplitTunnelMode.ALLOW_LIST || trusted.length > 0;
    return {
      valid: valid,
      clashGroupId: clashGroupId,
      clashGroupName: clashGroupName,
      mode: snap.mode,
      trustedApplications: trusted,
      blockedApplications: blocked,
      routingPolicy: snap.routingPolicy,
      enabledServiceIds: mergedServices,
      userDirectDomains: Array.isArray(snap.userDirectDomains) ? snap.userDirectDomains.slice() : [],
      userProxyDomains: Array.isArray(snap.userProxyDomains) ? snap.userProxyDomains.slice() : [],
      userDirectExactDomains: Array.isArray(snap.userDirectExactDomains) ? snap.userDirectExactDomains.slice() : [],
      userProxyExactDomains: Array.isArray(snap.userProxyExactDomains) ? snap.userProxyExactDomains.slice() : [],
      serviceNodeBindings: bindings,
      requiresScopeConfirmation: false,
      errorMessage: valid ? '' : '当前应用名单为空，无法建立连接。',
      ipv6CoverageState: ipv6CoverageState
    };
  }

  public static getDisclosureText(locale: ResolvedAppLocale): string {
    if (locale === 'en') {
      return 'Local rule prediction only — no network request or DNS query is sent, your input is never saved or logged. Observed total tunnel traffic alone does not prove a specific app used a specific egress node; real egress requires independent verification.';
    }
    if (locale === 'zh-Hant') {
      return '僅依本機分流規則推算，未發起任何網路或 DNS 請求，不會儲存或記錄輸入的網址；隧道已觀測到的總流量也不代表特定應用實際經由指定節點出站，真實出口需另行核驗。';
    }
    return '仅根据本地分流规则推算，未发起任何网络或 DNS 请求，不会保存或记录输入的网址；隧道已观测到的总流量也不能证明某款应用实际走了指定节点，真实出口需另行核验。';
  }

  public static buildUnavailableActiveResult(
    normalizedTarget: string,
    locale: ResolvedAppLocale = 'zh-Hans',
    rulePackVersion: string = ''
  ): LocalRoutePredictionResult {
    return {
      category: 'active_snapshot_unavailable',
      normalizedTarget: normalizedTarget,
      outboundLabel: locale === 'en'
        ? 'Active configuration unknown'
        : (locale === 'zh-Hant' ? '目前生效配置未知' : '当前生效配置未知'),
      outboundTag: '',
      dnsServerTag: '',
      rulePackVersion: rulePackVersion,
      usingFullRulePack: false,
      reasonSummary: locale === 'en'
        ? 'The live session configuration snapshot is currently unavailable; draft edits are never shown as active.'
        : (locale === 'zh-Hant'
          ? '暫未取得目前會話的實際生效配置，不會用未生效草稿替代顯示，請先重新核對或重新連線。'
          : '暂未取得当前会话的实际生效配置，不会用未生效草稿替代显示；请先核对连接或重新连接。'),
      dnsSummary: '',
      caveatSummary: '',
      assignedProfileId: '',
      assignedProfileName: '',
      priorityLayer: 'active_snapshot_unavailable'
    };
  }

  private static incompleteGroup(scope: RoutePredictionScopeInput): boolean {
    return ((scope.clashGroupId ?? '').trim().length > 0) !== ((scope.clashGroupName ?? '').trim().length > 0);
  }

  public static predictSingle(
    rawTarget: string,
    appInput: RoutePredictionAppInput,
    scope: RoutePredictionScopeInput,
    availableNodes: Array<StoredProfileMeta>,
    primaryProfileId: string,
    serviceDoc: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups(),
    locale: ResolvedAppLocale = 'zh-Hans',
    rulePack: LocalRouteRulePackContext | null = null
  ): LocalRoutePredictionResult {
    const target: string = LocalRoutePredictor.normalizeTargetInput(rawTarget);
    const nodeNameMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < availableNodes.length; i++) {
      nodeNameMap.set(availableNodes[i].profileId, availableNodes[i].name);
    }
    const trimmedPrimaryId: string = primaryProfileId.trim();
    const hasValidPrimary: boolean = trimmedPrimaryId.length > 0 && nodeNameMap.has(trimmedPrimaryId);
    const nodeName: string = hasValidPrimary
      ? (nodeNameMap.get(trimmedPrimaryId) as string)
      : (locale === 'en' ? 'Primary Node' : (locale === 'zh-Hant' ? '目前主節點' : '当前主节点'));
    // A group owns 'proxy'. The saved single node can still be a separate dedicated outbound.
    const groupId: string = (scope.clashGroupId ?? '').trim();
    const groupName: string = (scope.clashGroupName ?? '').trim();
    const grouped: boolean = groupId.length > 0;
    const aliasProfileId: string = grouped ? '' : trimmedPrimaryId;
    const primaryName: string = grouped
      ? (locale === 'en' ? `Group “${groupName}”` : (locale === 'zh-Hant' ? `策略組「${groupName}」` : `策略组「${groupName}」`))
      : nodeName;

    const hasFullPackData: boolean = rulePack !== null &&
      (rulePack.cnFullDomains.length > 0 || rulePack.cnDomainSuffixes.length > 0 || rulePack.cnIpCidrs.length > 0);
    const usingFullRulePack: boolean = hasFullPackData && rulePack !== null && rulePack.source !== 'builtin_fallback';
    const rulePackVersion: string = rulePack !== null && rulePack.packVersion.trim().length > 0
      ? rulePack.packVersion.trim()
      : 'builtin-fallback';
    const ipv6State: Ipv6TunnelCoverageState = scope.ipv6CoverageState !== undefined
      ? scope.ipv6CoverageState
      : 'disabled_ipv4_only';

    if (LocalRoutePredictor.incompleteGroup(scope)) {
      return {
        category: 'blocked_invalid_scope',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Group unverified' : (locale === 'zh-Hant' ? '策略組未核實' : '策略组未核实'),
        outboundTag: '', dnsServerTag: '', rulePackVersion: rulePackVersion, usingFullRulePack: usingFullRulePack,
        reasonSummary: locale === 'en' ? 'Select an available group to check this route.'
          : (locale === 'zh-Hant' ? '請重新選擇可用的策略組後再查看。' : '请重新选择可用的策略组后再查看。'),
        dnsSummary: '', caveatSummary: '', assignedProfileId: '', assignedProfileName: '',
        priorityLayer: 'unverified_group'
      };
    }
    if (!scope.valid) {
      return {
        category: 'blocked_invalid_scope',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Blocked (invalid app scope)' : (locale === 'zh-Hant' ? '暫不能連線（應用範圍無效）' : '暂不能连接（应用范围无效）'),
        outboundTag: '',
        dnsServerTag: '',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: scope.errorMessage.length > 0
          ? scope.errorMessage
          : (locale === 'en' ? 'Selected app list is empty.' : '当前未选择任何应用，连接会被阻止。'),
        dnsSummary: '',
        caveatSummary: '',
        assignedProfileId: '',
        assignedProfileName: '',
        priorityLayer: 'invalid_scope'
      };
    }

    if (!hasValidPrimary) {
      return {
        category: 'blocked_invalid_node',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? 'Cannot connect · Primary node missing or unavailable'
          : (locale === 'zh-Hant' ? '暫不能連線 · 主節點已刪除或不可用' : '暂不能连接 · 主节点已删除或不可用'),
        outboundTag: '',
        dnsServerTag: '',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: locale === 'en'
          ? 'The selected primary node no longer exists or is unavailable; connection is blocked instead of silently falling back to direct.'
          : (locale === 'zh-Hant'
            ? '目前主節點已刪除或尚未選擇有效節點，暫不能建立連線，也不會靜默直連。'
            : '当前主节点已删除或尚未选择有效节点，暂不能建立连接，也不会悄悄直连。'),
        dnsSummary: '',
        caveatSummary: '',
        assignedProfileId: trimmedPrimaryId,
        assignedProfileName: '',
        priorityLayer: 'invalid_primary_node'
      };
    }

    // 1. OS App-Scope Layer Check
    const appCaptured: boolean = LocalRoutePredictor.isAppInScope(appInput, scope);
    if (!appCaptured) {
      const genericWebWithoutCarrier: boolean = (appInput.websiteOnly === true || appInput.bundleName.trim().length === 0) &&
        appInput.bundleName.trim().length === 0;
      const bypassExcludedBrowsers: boolean = genericWebWithoutCarrier &&
        scope.mode === SplitTunnelMode.BYPASS_LIST &&
        AppSearchEngine.resolveCapturedWebCarriers(scope.mode, scope.trustedApplications, scope.blockedApplications)
          .excludedBrowserBundles.length > 0;
      let reason: string = '';
      if (bypassExcludedBrowsers) {
        reason = locale === 'en'
          ? 'At least one browser is excluded in Bypass mode; pick the exact browser or container app you use to open this website instead of assuming another unexcluded browser.'
          : (locale === 'zh-Hant'
            ? '目前排除名單已排除部分瀏覽器，請在上方改選您實際開啟此網站的具體瀏覽器或相容容器再查詢，避免誤判。'
            : '当前排除名单已排除部分浏览器，请在上方改选您实际打开该网站的具体浏览器或兼容容器再查询，避免误判。');
      } else if (genericWebWithoutCarrier) {
        reason = locale === 'en'
          ? 'No catalog browser or container host is in the current VPN app scope, so websites opened outside selected apps will go direct.'
          : (locale === 'zh-Hant'
            ? '目前 VPN 名單未包含目錄中的瀏覽器或相容容器，透過未納入的瀏覽器存取此網站不會經過 VPN。'
            : '当前 VPN 名单未包含目录中的浏览器或兼容容器，通过未纳入的浏览器访问该网站不会经过 VPN。');
      } else {
        reason = locale === 'en'
          ? `${appInput.label} is outside the current VPN app scope, so all its traffic stays direct.`
          : (locale === 'zh-Hant'
            ? `「${appInput.label}」不在目前 VPN 應用範圍內，將由系統直接上網。`
            : `「${appInput.label}」不在当前 VPN 应用范围内，将由系统直接上网。`);
      }
      return {
        category: 'outside_app_scope',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Direct (outside VPN app scope)' : (locale === 'zh-Hant' ? '直接上網（未納入 VPN 名單）' : '直接上网（未纳入 VPN 名单）'),
        outboundTag: 'system_direct',
        dnsServerTag: 'system_dns',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: reason,
        dnsSummary: locale === 'en' ? 'System DNS' : (locale === 'zh-Hant' ? '系統 DNS' : '系统 DNS'),
        caveatSummary: '',
        assignedProfileId: '',
        assignedProfileName: '',
        priorityLayer: 'outside_app_scope'
      };
    }

    // 2. Literal IPv6 runtime coverage guard (rule pack containing IPv6 CIDRs does NOT mean TUN captures IPv6!)
    const isIpv4: boolean = SmartRoutingRules.parseIpv4ToUint32(target) !== null;
    const isIpv6: boolean = !isIpv4 && SmartRoutingRules.expandIpv6ToWords(target) !== null;
    const isIp: boolean = isIpv4 || isIpv6;
    if (isIpv6 && ipv6State !== 'enabled_attached') {
      const label: string = ipv6State === 'unsupported_by_device'
        ? (locale === 'en'
          ? 'IPv6 not handled by VPN (device unsupported)'
          : (locale === 'zh-Hant' ? 'IPv6 未經 VPN（裝置不支援）' : 'IPv6 未经 VPN（设备或系统不支持）'))
        : (ipv6State === 'unknown'
          ? (locale === 'en'
            ? 'IPv6 route unknown (tunnel IPv6 state unconfirmed)'
            : (locale === 'zh-Hant' ? 'IPv6 出口未知（目前隧道 IPv6 狀態未確認）' : 'IPv6 出口未知（当前隧道 IPv6 状态未确认）'))
          : (locale === 'en'
            ? 'IPv6 not handled by VPN (tunnel is IPv4-only)'
            : (locale === 'zh-Hant' ? 'IPv6 未經 VPN（目前隧道僅處理 IPv4）' : 'IPv6 未经 VPN（当前隧道仅处理 IPv4）')));
      const reason: string = ipv6State === 'unknown'
        ? (locale === 'en'
          ? 'Current tunnel IPv6 state is unknown; IPv6 entries in the rule pack alone cannot determine this target route.'
          : (locale === 'zh-Hant'
            ? '目前尚未確認隧道是否啟用 IPv6，不能僅憑規則包中的 IPv6 條目判斷此位址出口。'
            : '当前尚未确认隧道是否启用 IPv6，不能仅凭规则包中的 IPv6 条目判断此地址出口。'))
        : (locale === 'en'
          ? 'The VPN tunnel does not enable IPv6 capture (rule-pack IPv6 entries do not expand capture); this IPv6 target will not enter the tunnel.'
          : (locale === 'zh-Hant'
            ? '目前隧道未啟用 IPv6（規則包包含 IPv6 條目不代表本次已處理 IPv6 流量），此 IPv6 位址不會進入隧道，也不會自動擴大範圍。'
            : '当前隧道未启用 IPv6（规则包包含 IPv6 条目不代表本次已处理 IPv6 流量），此 IPv6 地址不会进入隧道，也不会自动扩大范围。'));
      return {
        category: 'ipv6_not_captured',
        normalizedTarget: target,
        outboundLabel: label,
        outboundTag: ipv6State === 'unknown' ? '' : 'system_direct',
        dnsServerTag: ipv6State === 'unknown' ? '' : 'system_dns',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: reason,
        dnsSummary: ipv6State === 'unknown'
          ? (locale === 'en' ? 'Unknown' : '未知')
          : (locale === 'en' ? 'System DNS' : (locale === 'zh-Hant' ? '系統 DNS' : '系统 DNS')),
        caveatSummary: locale === 'en'
          ? 'Rule-pack IPv6 entries are only applied if the active tunnel enables IPv6.'
          : (locale === 'zh-Hant'
            ? '規則包中的 IPv6 規則僅在實際啟用 IPv6 隧道時才會生效。'
            : '规则包中的 IPv6 规则仅在实际启用 IPv6 隧道时才会生效。'),
        assignedProfileId: '',
        assignedProfileName: '',
        priorityLayer: 'ipv6_not_captured'
      };
    }

    // 3. Domain / IP Routing Layer Check using exact SmartRoutingRules precedence & ProfileConfigManager tags
    const assignments: Array<ServiceOutboundAssignment> = [];
    let firstMissingDedicatedId: string = '';
    let firstMissingDedicatedName: string = '';
    for (let i = 0; i < scope.serviceNodeBindings.length; i++) {
      const b: AppServiceNodeBinding = scope.serviceNodeBindings[i];
      const pid: string = b.profileId.trim();
      if (pid.length === 0) {
        continue;
      }
      const isPrimaryBinding: boolean = pid === aliasProfileId;
      if (!isPrimaryBinding && !nodeNameMap.has(pid) && firstMissingDedicatedId.length === 0) {
        firstMissingDedicatedId = pid;
        firstMissingDedicatedName = b.profileName.trim().length > 0 ? b.profileName.trim() : pid;
      }
      assignments.push({
        serviceId: b.serviceId,
        profileId: pid,
        profileName: isPrimaryBinding
          ? primaryName
          : (nodeNameMap.has(pid) ? (nodeNameMap.get(pid) as string) : b.profileName),
        outboundTag: isPrimaryBinding ? 'proxy' : SmartRoutingRules.buildOutboundTagForProfile(pid),
        dnsServerTag: isPrimaryBinding ? 'dns-remote' : SmartRoutingRules.buildDnsTagForProfile(pid)
      });
    }
    const selection: SmartRoutingSelection = {
      routingPolicy: scope.routingPolicy,
      enabledServiceIds: scope.enabledServiceIds.slice(),
      userDirectDomains: scope.userDirectDomains.slice(),
      userProxyDomains: scope.userProxyDomains.slice(),
      userDirectExactDomains: scope.userDirectExactDomains.slice(),
      userProxyExactDomains: scope.userProxyExactDomains.slice(),
      enableIpv6Rules: ipv6State === 'enabled_attached',
      serviceOutboundAssignments: assignments
    };

    const simpleSmartScope: boolean = !scope.requiresScopeConfirmation &&
      SplitTunnelStore.isSimpleSmartScope(scope.mode, scope.routingPolicy, scope.trustedApplications);
    const evalRes: RoutingEvaluationResult = hasFullPackData && rulePack !== null
      ? SmartRoutingRules.evaluateTarget(
        target,
        selection,
        serviceDoc,
        rulePack.cnFullDomains,
        rulePack.cnDomainSuffixes,
        rulePack.cnIpCidrs,
        simpleSmartScope
      )
      : SmartRoutingRules.evaluateTarget(target, selection, serviceDoc, [], undefined, undefined, simpleSmartScope);

    const caveats: Array<string> = [];
    if (appInput.isContainerHost === true) {
      caveats.push(locale === 'en'
        ? 'Some isolated processes or child apps inside a container may bypass this container rule.'
        : (locale === 'zh-Hant'
          ? '容器內部分獨立行程或子應用可能不經由此容器規則。'
          : '容器内部分独立进程或子应用可能不经过此容器规则。'));
    }
    if (appInput.websiteOnly === true) {
      caveats.push(locale === 'en'
        ? 'Applies only when visiting this website inside a selected browser or container, not a standalone native app.'
        : (locale === 'zh-Hant'
          ? '僅影響在已選瀏覽器或容器內開啟此網站，不代表獨立 App 本身。'
          : '只影响在已选浏览器或容器内打开该网站，不代表独立 App 本身。'));
    }
    if (!isIp && ipv6State !== 'enabled_attached') {
      caveats.push(ipv6State === 'unknown'
        ? (locale === 'en'
          ? 'Tunnel IPv6 coverage is currently unknown; if this domain resolves and connects over IPv6, routing cannot be confirmed locally.'
          : (locale === 'zh-Hant'
            ? '目前隧道 IPv6 狀態未知，若此網域經由 IPv6 連線，無法僅憑規則確定出口。'
            : '当前隧道 IPv6 状态未知，若此域名通过 IPv6 连接，无法仅凭规则确定出口。'))
        : (locale === 'en'
          ? 'Current tunnel handles IPv4 only; IPv6 connections for this domain will not enter the VPN tunnel.'
          : (locale === 'zh-Hant'
            ? '目前隧道僅處理 IPv4，若此網域改走 IPv6 連線則不會進入隧道。'
            : '当前隧道仅处理 IPv4，若此域名改走 IPv6 连接则不会进入隧道。')));
    }
    if (!usingFullRulePack && scope.routingPolicy !== 'global_proxy') {
      caveats.push(locale === 'en'
        ? 'Full offline China rule pack is not loaded; only the minimal built-in list was checked.'
        : (locale === 'zh-Hant'
          ? '目前未載入完整本機國內規則包，僅依內建精簡清單推算。'
          : '当前未加载完整本地国内规则包，仅按内置精简清单推算。'));
    }

    const assignedId: string = evalRes.assignedProfileId !== undefined ? evalRes.assignedProfileId.trim() : '';
    if (assignedId.length > 0 && assignedId !== aliasProfileId && !nodeNameMap.has(assignedId)) {
      const missingName: string = evalRes.assignedProfileName !== undefined && evalRes.assignedProfileName.length > 0
        ? evalRes.assignedProfileName
        : assignedId;
      return {
        category: 'blocked_invalid_node',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Cannot connect · Assigned node missing (${missingName})`
          : (locale === 'zh-Hant'
            ? `暫不能連線 · 指定節點「${missingName}」不可用`
            : `暂不能连接 · 指定节点「${missingName}」不可用`),
        outboundTag: '',
        dnsServerTag: '',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: locale === 'en'
          ? 'The dedicated node assigned to this rule no longer exists; LinkFlow blocks connection instead of silently falling back to direct.'
          : (locale === 'zh-Hant'
            ? '此規則指定的專用節點已失效或刪除，LinkFlow 會阻止連線，不會靜默直連。'
            : '此规则指定的专用节点已失效或删除，LinkFlow 会阻止连接，不会悄悄直连。'),
        dnsSummary: '',
        caveatSummary: caveats.join(' '),
        assignedProfileId: assignedId,
        assignedProfileName: missingName,
        priorityLayer: evalRes.priorityLayer
      };
    }

    if (firstMissingDedicatedId.length > 0) {
      return {
        category: 'blocked_invalid_node',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Cannot connect · Dedicated node missing (${firstMissingDedicatedName})`
          : (locale === 'zh-Hant'
            ? `暫不能連線 · 另有指定節點「${firstMissingDedicatedName}」已刪除`
            : `暂不能连接 · 配置中指定节点「${firstMissingDedicatedName}」已删除`),
        outboundTag: '',
        dnsServerTag: '',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: locale === 'en'
          ? 'Another enabled service rule still references a deleted dedicated node, so sing-box config build is blocked until you rebind or clear it.'
          : (locale === 'zh-Hant'
            ? '分流配置中仍有規則綁定已刪除的專用節點，啟動時會被阻止，請先更換節點或改回自動。'
            : '分流配置中仍有规则绑定已删除的专用节点，启动时会被阻止，请先更换节点或改回自动。'),
        dnsSummary: '',
        caveatSummary: caveats.join(' '),
        assignedProfileId: firstMissingDedicatedId,
        assignedProfileName: firstMissingDedicatedName,
        priorityLayer: 'invalid_dedicated_node'
      };
    }

    const isDedicatedMatch: boolean = assignedId.length > 0 &&
      assignedId !== aliasProfileId &&
      nodeNameMap.has(assignedId);
    const alignedOutboundTag: string = evalRes.outbound === 'direct'
      ? 'direct'
      : (isDedicatedMatch ? SmartRoutingRules.buildOutboundTagForProfile(assignedId) : 'proxy');
    const alignedDnsTag: string = evalRes.outbound === 'direct'
      ? 'dns-direct'
      : (isDedicatedMatch ? SmartRoutingRules.buildDnsTagForProfile(assignedId) : 'dns-remote');

    const isDnsDependentSmartDomain: boolean = scope.routingPolicy === 'overseas_proxy' &&
      evalRes.priorityLayer === 'fallback_proxy' &&
      !isIp &&
      target.length > 0;

    const groupRoute: boolean = grouped && alignedOutboundTag === 'proxy';
    if (groupRoute) {
      caveats.push(locale === 'en' ? 'The actual member and exit are unverified.'
        : (locale === 'zh-Hant' ? '組內實際使用的成員和出口尚未核實。' : '组内实际使用的成员和出口尚未核实。'));
    }
    let reasonText: string = isDnsDependentSmartDomain
      ? (locale === 'en'
        ? 'Not matched in the local domain table; at runtime sing-box checks the resolved IP against the China IP list (China IP goes direct, overseas IP uses primary node). No network or DNS query was sent.'
        : (locale === 'zh-Hant'
          ? '未命中本機固定網域名單；實際連線時會依解析出的 IP 判斷（國內 IP 直連，境外 IP 走主節點），目前僅本機推算，未發起任何網路或 DNS 請求。'
          : '未命中本地固定域名表；实际连接时会按解析出的 IP 判断（国内 IP 直连，境外 IP 走主节点），当前仅本地推算，未发起任何网络或 DNS 请求。'))
      : LocalRoutePredictor.formatLayerReason(evalRes, locale);
    if (groupRoute && evalRes.priorityLayer === 'fallback_proxy') {
      reasonText = isDnsDependentSmartDomain
        ? (locale === 'en' ? 'China IPs go direct. Other addresses use the group.'
          : (locale === 'zh-Hant' ? '解析為國內 IP 時直連，其餘由策略組處理。' : '解析为国内 IP 时直连，其余由策略组处理。'))
        : (locale === 'en' ? 'The group handles unmatched destinations.'
          : (locale === 'zh-Hant' ? '未命中的目標由策略組處理。' : '未命中的目标由策略组处理。'));
    }

    const dnsText: string = isDnsDependentSmartDomain
      ? (locale === 'en'
        ? 'Depends on DNS resolution (dns-remote -> dns-direct if China IP)'
        : (locale === 'zh-Hant'
          ? '取決於解析結果（先經 dns-remote，命中國內 IP 改用 dns-direct）'
          : '取决于解析结果（先用 dns-remote，命中国内 IP 改用 dns-direct）'))
      : (alignedDnsTag === 'dns-direct'
        ? (locale === 'en' ? 'Local direct DNS (dns-direct)' : (locale === 'zh-Hant' ? '本機直連 DNS（dns-direct）' : '本地直连 DNS（dns-direct）'))
        : (isDedicatedMatch
          ? (locale === 'en'
            ? `Dedicated remote DNS (${alignedDnsTag})`
            : (locale === 'zh-Hant' ? `指定節點遠端 DNS（${alignedDnsTag}）` : `指定节点远端 DNS（${alignedDnsTag}）`))
          : (locale === 'en' ? 'Remote proxy DNS (dns-remote)' : (locale === 'zh-Hant' ? '遠端代理 DNS（dns-remote）' : '远端代理 DNS（dns-remote）'))));

    if (scope.requiresScopeConfirmation) {
      const previewDest: string = isDnsDependentSmartDomain
        ? (locale === 'en' ? 'Depends on DNS resolution' : (locale === 'zh-Hant' ? '取決於解析結果' : '取决于解析结果'))
        : (evalRes.outbound === 'direct'
          ? (locale === 'en' ? 'Direct' : (locale === 'zh-Hant' ? '直連' : '直连'))
          : (isDedicatedMatch
            ? (nodeNameMap.get(assignedId) as string)
            : primaryName));
      return {
        category: 'blocked_unconfirmed_scope',
        assignedGroupId: groupRoute ? groupId : '',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Needs confirmation · Would use ${previewDest}`
          : (locale === 'zh-Hant'
            ? `需確認範圍 · 確認後預計：${previewDest}`
            : `需先确认范围 · 确认后预计：${previewDest}`),
        outboundTag: alignedOutboundTag,
        dnsServerTag: alignedDnsTag,
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: isDedicatedMatch ? assignedId : '',
        assignedProfileName: isDedicatedMatch ? (nodeNameMap.get(assignedId) as string) : '',
        priorityLayer: evalRes.priorityLayer
      };
    }

    if (isDnsDependentSmartDomain) {
      return {
        category: 'depends_on_dns_resolution',
        assignedGroupId: groupId,
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Depends on DNS resolution (Direct for CN IP / ${primaryName} otherwise)`
          : (locale === 'zh-Hant'
            ? `取決於解析結果（國內 IP 直連 / 其餘走 ${primaryName}）`
            : `取决于解析结果（国内 IP 直连 / 其余走 ${primaryName}）`),
        outboundTag: 'proxy',
        dnsServerTag: 'dns-remote',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: aliasProfileId,
        assignedProfileName: grouped ? '' : primaryName,
        priorityLayer: 'depends_on_dns_resolution'
      };
    }

    if (evalRes.outbound === 'direct') {
      return {
        category: 'predicted_direct',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Direct (no VPN)' : (locale === 'zh-Hant' ? '直接連線（不走 VPN）' : '直接连接（不走 VPN）'),
        outboundTag: 'direct',
        dnsServerTag: 'dns-direct',
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: '',
        assignedProfileName: '',
        priorityLayer: evalRes.priorityLayer
      };
    }

    if (isDedicatedMatch) {
      const dedName: string = nodeNameMap.get(assignedId) as string;
      return {
        category: 'predicted_dedicated_node',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Dedicated Node · ${dedName}`
          : (locale === 'zh-Hant' ? `指定節點 · ${dedName}` : `指定节点 · ${dedName}`),
        outboundTag: alignedOutboundTag,
        dnsServerTag: alignedDnsTag,
        rulePackVersion: rulePackVersion,
        usingFullRulePack: usingFullRulePack,
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: assignedId,
        assignedProfileName: dedName,
        priorityLayer: evalRes.priorityLayer
      };
    }

    return {
      category: grouped ? 'predicted_group' : 'predicted_primary_vpn',
      assignedGroupId: groupId,
      normalizedTarget: target,
      outboundLabel: grouped ? primaryName : locale === 'en'
        ? `Primary VPN · ${primaryName}`
        : (locale === 'zh-Hant' ? `主節點 VPN · ${primaryName}` : `主节点 VPN · ${primaryName}`),
      outboundTag: 'proxy',
      dnsServerTag: 'dns-remote',
      rulePackVersion: rulePackVersion,
      usingFullRulePack: usingFullRulePack,
      reasonSummary: reasonText,
      dnsSummary: dnsText,
      caveatSummary: caveats.join(' '),
      assignedProfileId: aliasProfileId,
      assignedProfileName: grouped ? '' : primaryName,
      priorityLayer: evalRes.priorityLayer
    };
  }

  public static compareActiveAndDraft(
    rawTarget: string,
    appInput: RoutePredictionAppInput,
    activeScope: RoutePredictionScopeInput | null,
    draftScope: RoutePredictionScopeInput,
    availableNodes: Array<StoredProfileMeta>,
    primaryProfileId: string,
    serviceDoc: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups(),
    locale: ResolvedAppLocale = 'zh-Hans',
    rulePack: LocalRouteRulePackContext | null = null,
    activeAvailability?: ActiveScopeAvailability,
    activePrimaryProfileId?: string,
    activeRulePack?: LocalRouteRulePackContext | null,
    activeServiceDoc?: ServiceGroupsDocument | null
  ): LocalRouteComparisonResult {
    const resolvedAvailability: ActiveScopeAvailability = activeAvailability !== undefined
      ? activeAvailability
      : (activeScope !== null ? 'available' : 'disconnected');
    const draftResult: LocalRoutePredictionResult = LocalRoutePredictor.predictSingle(
      rawTarget,
      appInput,
      draftScope,
      availableNodes,
      primaryProfileId,
      serviceDoc,
      locale,
      rulePack
    );
    let effectiveAvailability: ActiveScopeAvailability = resolvedAvailability;
    let activeResult: LocalRoutePredictionResult | null = null;
    if (resolvedAvailability === 'unavailable_unknown' ||
      (resolvedAvailability === 'available' && (activeScope === null || LocalRoutePredictor.incompleteGroup(activeScope)))) {
      effectiveAvailability = 'unavailable_unknown';
      const activeVer: string = activeRulePack !== undefined && activeRulePack !== null
        ? activeRulePack.packVersion
        : '';
      activeResult = LocalRoutePredictor.buildUnavailableActiveResult(
        draftResult.normalizedTarget,
        locale,
        activeVer
      );
    } else if (resolvedAvailability === 'available' && activeScope !== null) {
      const explicitAvailability: boolean = activeAvailability === 'available';
      const missingActivePrimary: boolean = explicitAvailability
        ? (activePrimaryProfileId === undefined || activePrimaryProfileId.trim().length === 0)
        : (activePrimaryProfileId !== undefined && activePrimaryProfileId.trim().length === 0);
      const missingActiveServiceDoc: boolean = explicitAvailability
        ? (activeServiceDoc === undefined || activeServiceDoc === null)
        : (activeServiceDoc !== undefined && activeServiceDoc === null);
      const missingActiveRulePack: boolean = rulePack !== null && (
        explicitAvailability
          ? (activeRulePack === undefined || activeRulePack === null)
          : (activeRulePack !== undefined && activeRulePack === null)
      );

      if (missingActivePrimary || missingActiveServiceDoc || missingActiveRulePack) {
        // NEVER silently substitute draft primary node, draft service doc, or draft rule pack
        // when the live session's active snapshot metadata cannot be verified (e.g. cold reattach).
        effectiveAvailability = 'unavailable_unknown';
        activeResult = LocalRoutePredictor.buildUnavailableActiveResult(
          draftResult.normalizedTarget,
          locale,
          activeRulePack !== undefined && activeRulePack !== null ? activeRulePack.packVersion : ''
        );
      } else {
        const effectiveActivePrimary: string = activePrimaryProfileId !== undefined && activePrimaryProfileId.trim().length > 0
          ? activePrimaryProfileId
          : primaryProfileId;
        const effectiveActivePack: LocalRouteRulePackContext | null = activeRulePack !== undefined
          ? activeRulePack
          : rulePack;
        const effectiveActiveServiceDoc: ServiceGroupsDocument = activeServiceDoc !== undefined && activeServiceDoc !== null
          ? activeServiceDoc
          : serviceDoc;
        activeResult = LocalRoutePredictor.predictSingle(
          rawTarget,
          appInput,
          activeScope,
          availableNodes,
          effectiveActivePrimary,
          effectiveActiveServiceDoc,
          locale,
          effectiveActivePack
        );
      }
    }

    const differsFromActive: boolean = activeResult !== null && (
      activeResult.category === 'active_snapshot_unavailable' ||
      activeResult.category !== draftResult.category ||
      (activeResult.assignedGroupId ?? '') !== (draftResult.assignedGroupId ?? '') ||
      activeResult.assignedProfileId !== draftResult.assignedProfileId ||
      activeResult.outboundTag !== draftResult.outboundTag ||
      activeResult.dnsServerTag !== draftResult.dnsServerTag ||
      activeResult.priorityLayer !== draftResult.priorityLayer
    );
    return {
      normalizedTarget: draftResult.normalizedTarget,
      appLabel: appInput.label,
      activeAvailability: effectiveAvailability,
      activeResult: activeResult,
      draftResult: draftResult,
      differsFromActive: differsFromActive,
      disclosureText: LocalRoutePredictor.getDisclosureText(locale)
    };
  }

  private static isAppInScope(appInput: RoutePredictionAppInput, scope: RoutePredictionScopeInput): boolean {
    if (scope.mode === SplitTunnelMode.ALL_APPS) {
      return true;
    }
    const bundle: string = appInput.bundleName.trim();
    // Explicit app/browser/container bundle chosen: evaluate that EXACT bundle!
    if (bundle.length > 0) {
      if (scope.mode === SplitTunnelMode.ALLOW_LIST) {
        return scope.trustedApplications.indexOf(bundle) >= 0;
      }
      if (scope.mode === SplitTunnelMode.BYPASS_LIST) {
        return scope.blockedApplications.indexOf(bundle) < 0;
      }
      return false;
    }
    // Generic website-only query without an explicit carrier bundle:
    // Use AppSearchEngine catalog single source of truth; in BYPASS_LIST NEVER claim captured
    // if ANY catalog browser was excluded (user might have excluded the actual browser they use!).
    const carriers: CapturedWebCarrierSummary = AppSearchEngine.resolveCapturedWebCarriers(
      scope.mode,
      scope.trustedApplications,
      scope.blockedApplications
    );
    if (scope.mode === SplitTunnelMode.ALLOW_LIST) {
      return carriers.hasAnyWebCarrier;
    }
    if (scope.mode === SplitTunnelMode.BYPASS_LIST) {
      return carriers.excludedBrowserBundles.length === 0;
    }
    return false;
  }

  private static formatLayerReason(evalRes: RoutingEvaluationResult, locale: ResolvedAppLocale): string {
    if (locale === 'en') {
      switch (evalRes.priorityLayer) {
        case 'user_direct_exception':
          return 'Matched your manual direct website rule';
        case 'user_proxy_exception':
          return 'Matched your manual VPN website rule';
        case 'lan_private':
          return 'Local / private network address (always direct)';
        case 'designated_service':
          return 'Matched configured service routing rule';
        case 'simple_smart_domain':
          return 'Smart routing recognizes this website and uses the VPN';
        case 'cn_direct_domain':
        case 'cn_direct_ip':
          return 'Matched local China direct rule pack';
        case 'fallback_direct':
          return 'Unmatched target goes direct under selected-sites-only mode';
        default:
          return 'Unmatched target uses primary VPN under current mode';
      }
    }
    if (locale === 'zh-Hant') {
      switch (evalRes.priorityLayer) {
        case 'user_direct_exception':
          return '命中您手動新增的直連網站規則';
        case 'user_proxy_exception':
          return '命中您手動新增的 VPN 網站規則';
        case 'lan_private':
          return '區域網路或私有位址，預設直連';
        case 'designated_service':
          return '命中已開啟的常用服務分流規則';
        case 'simple_smart_domain':
          return '智慧分流已識別此網站，優先依網域使用 VPN';
        case 'cn_direct_domain':
        case 'cn_direct_ip':
          return '命中本機國內直連規則包';
        case 'fallback_direct':
          return '未命中已指定網站，依設定直接連線';
        default:
          return '未命中直連規則，依目前模式走主節點 VPN';
      }
    }
    switch (evalRes.priorityLayer) {
      case 'user_direct_exception':
        return '命中您手动添加的直连网站规则';
      case 'user_proxy_exception':
        return '命中您手动添加的 VPN 网站规则';
      case 'lan_private':
        return '局域网或本地地址，默认直连';
      case 'designated_service':
        return '命中已开启的常用服务分流规则';
      case 'simple_smart_domain':
        return '智能分流已识别该网站，优先按域名走 VPN';
      case 'cn_direct_domain':
      case 'cn_direct_ip':
        return '命中本地国内直连规则包';
      case 'fallback_direct':
        return '未命中已指定网站，按当前模式直接连接';
      default:
        return '未命中直连规则，按当前模式走主节点 VPN';
    }
  }
}
