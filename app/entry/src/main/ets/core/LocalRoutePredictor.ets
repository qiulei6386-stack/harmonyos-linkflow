import { SplitTunnelMode } from '../common/ProbeModels';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { ResolvedAppLocale } from './LocaleManager';
import type { StoredProfileMeta } from './ProfileStore';
import { SmartRoutingRules } from './SmartRoutingRules';
import type {
  RoutingEvaluationResult,
  ServiceGroupsDocument,
  ServiceOutboundAssignment,
  SmartRoutingSelection
} from './SmartRoutingRules';
import type {
  AppServiceNodeBinding,
  EffectiveSplitResolution,
  ServiceNodeOverrideRecord,
  SplitEditableSnapshot
} from './SplitTunnelStore';

export type LocalRouteCategory =
  | 'outside_app_scope'
  | 'predicted_direct'
  | 'predicted_primary_vpn'
  | 'predicted_dedicated_node'
  | 'blocked_invalid_node'
  | 'blocked_unconfirmed_scope'
  | 'blocked_invalid_scope';

export interface RoutePredictionAppInput {
  label: string;
  bundleName: string;
  isContainerHost?: boolean;
  websiteOnly?: boolean;
}

export interface RoutePredictionScopeInput {
  valid: boolean;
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
}

export interface LocalRoutePredictionResult {
  category: LocalRouteCategory;
  normalizedTarget: string;
  outboundLabel: string;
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
  activeResult: LocalRoutePredictionResult | null;
  draftResult: LocalRoutePredictionResult;
  differsFromActive: boolean;
  disclosureText: string;
}

const KNOWN_BROWSER_BUNDLES: Array<string> = [
  'com.huawei.hmos.browser',
  'com.tencent.mtt',
  'com.quark.browser',
  'com.uc.browser',
  'com.microsoft.emmx',
  'com.kiwibrowser.browser'
];

const KNOWN_CONTAINER_BUNDLES: Array<string> = [
  'com.droi.tong',
  'com.easy.hmos.abroad'
];

/**
 * Pure local-only route predictor ("会走哪条线路").
 *
 * Security & privacy guarantees:
 * - Zero network requests, zero DNS lookups, zero disk writes, zero logging of user-entered domains.
 * - Reuses SmartRoutingRules.evaluateTarget so predicted priority matches sing-box route & DNS order.
 * - Strictly separates OS app-scope capture from domain routing, and marks all outputs as local
 *   rule predictions rather than verified real-world egress.
 */
export class LocalRoutePredictor {
  public static normalizeTargetInput(raw: string): string {
    let text: string = raw.trim().toLowerCase();
    if (text.length === 0) {
      return '';
    }
    const schemeIdx: number = text.indexOf('://');
    if (schemeIdx >= 0) {
      text = text.substring(schemeIdx + 3);
    }
    const slashIdx: number = text.indexOf('/');
    if (slashIdx >= 0) {
      text = text.substring(0, slashIdx);
    }
    const qIdx: number = text.indexOf('?');
    if (qIdx >= 0) {
      text = text.substring(0, qIdx);
    }
    const hashIdx: number = text.indexOf('#');
    if (hashIdx >= 0) {
      text = text.substring(0, hashIdx);
    }
    // Strip IPv4/domain port while keeping bracketed IPv6 intact
    if (text.startsWith('[')) {
      const closeBracket: number = text.indexOf(']');
      if (closeBracket > 1) {
        text = text.substring(1, closeBracket);
      }
    } else {
      const firstColon: number = text.indexOf(':');
      const lastColon: number = text.lastIndexOf(':');
      if (firstColon > 0 && firstColon === lastColon) {
        text = text.substring(0, firstColon);
      }
    }
    return text.replace(/^\.+/, '').replace(/\.+$/, '').trim();
  }

  public static fromEffectiveResolution(res: EffectiveSplitResolution): RoutePredictionScopeInput {
    return {
      valid: res.valid,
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
      errorMessage: res.errorMessage
    };
  }

  public static fromEditableSnapshot(
    snap: SplitEditableSnapshot,
    selfBundleName: string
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

    const bindings: Array<AppServiceNodeBinding> = [];
    const overrides: Array<ServiceNodeOverrideRecord> = Array.isArray(snap.serviceNodeOverrides)
      ? snap.serviceNodeOverrides
      : [];
    for (let i = 0; i < overrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = overrides[i];
      if (ov.serviceId.trim().length > 0 && ov.targetProfileId.trim().length > 0) {
        bindings.push({
          serviceId: ov.serviceId.trim(),
          profileId: ov.targetProfileId.trim(),
          profileName: ov.targetProfileNameHint.trim(),
          outboundTag: SmartRoutingRules.buildOutboundTagForProfile(ov.targetProfileId.trim()),
          dnsServerTag: SmartRoutingRules.buildDnsTagForProfile(ov.targetProfileId.trim())
        });
      }
    }

    const mergedServices: Array<string> = [];
    const addService = (sid: string): void => {
      if (sid.length > 0 && mergedServices.indexOf(sid) < 0) {
        mergedServices.push(sid);
      }
    };
    const manualSvcs: Array<string> = Array.isArray(snap.enabledServiceIds) ? snap.enabledServiceIds : [];
    for (let i = 0; i < manualSvcs.length; i++) {
      addService(manualSvcs[i]);
    }
    const derivedSvcs: Array<string> = Array.isArray(snap.containerDerivedServiceIds)
      ? snap.containerDerivedServiceIds
      : [];
    for (let i = 0; i < derivedSvcs.length; i++) {
      addService(derivedSvcs[i]);
    }
    for (let i = 0; i < bindings.length; i++) {
      addService(bindings[i].serviceId);
    }

    const valid: boolean = snap.mode !== SplitTunnelMode.ALLOW_LIST || trusted.length > 0;
    return {
      valid: valid,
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
      errorMessage: valid ? '' : '当前应用名单为空，无法建立连接。'
    };
  }

  public static getDisclosureText(locale: ResolvedAppLocale): string {
    if (locale === 'en') {
      return 'Local rule prediction only — no network request is sent, your input is never saved or logged, and real egress still requires a live test.';
    }
    if (locale === 'zh-Hant') {
      return '僅依本機分流規則推算，未發起任何網路請求，不會儲存或記錄輸入的網址，亦不等同於實測真實出口。';
    }
    return '仅根据本地分流规则推算，未发起任何网络请求，不会保存或记录输入的网址，也不等同于实测真实出口。';
  }

  public static predictSingle(
    rawTarget: string,
    appInput: RoutePredictionAppInput,
    scope: RoutePredictionScopeInput,
    availableNodes: Array<StoredProfileMeta>,
    primaryProfileId: string,
    serviceDoc: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups(),
    locale: ResolvedAppLocale = 'zh-Hans'
  ): LocalRoutePredictionResult {
    const target: string = LocalRoutePredictor.normalizeTargetInput(rawTarget);
    const nodeNameMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < availableNodes.length; i++) {
      nodeNameMap.set(availableNodes[i].profileId, availableNodes[i].name);
    }
    const primaryName: string = primaryProfileId.length > 0 && nodeNameMap.has(primaryProfileId)
      ? (nodeNameMap.get(primaryProfileId) as string)
      : (locale === 'en' ? 'Primary Node' : (locale === 'zh-Hant' ? '目前主節點' : '当前主节点'));

    if (!scope.valid) {
      return {
        category: 'blocked_invalid_scope',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Blocked (invalid app scope)' : (locale === 'zh-Hant' ? '無法連線（應用範圍無效）' : '无法连接（应用范围无效）'),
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

    // 1. OS App-Scope Layer Check
    const appCaptured: boolean = LocalRoutePredictor.isAppInScope(appInput, scope);
    if (!appCaptured) {
      const reason: string = appInput.websiteOnly === true
        ? (locale === 'en'
          ? 'No supported browser or container host is in the current VPN app scope, so websites opened outside selected apps will go direct.'
          : (locale === 'zh-Hant'
            ? '目前 VPN 名單未包含常用瀏覽器或相容容器，透過瀏覽器存取此網站不會經過 VPN。'
            : '当前 VPN 名单未包含常用浏览器或兼容容器，通过浏览器访问该网站不会经过 VPN。'))
        : (locale === 'en'
          ? `${appInput.label} is outside the current VPN app scope, so all its traffic stays direct.`
          : (locale === 'zh-Hant'
            ? `「${appInput.label}」不在目前 VPN 應用範圍內，將由系統直接上網。`
            : `「${appInput.label}」不在当前 VPN 应用范围内，将由系统直接上网。`));
      return {
        category: 'outside_app_scope',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Direct (outside VPN app scope)' : (locale === 'zh-Hant' ? '直接上網（未納入 VPN 名單）' : '直接上网（未纳入 VPN 名单）'),
        reasonSummary: reason,
        dnsSummary: locale === 'en' ? 'System DNS' : (locale === 'zh-Hant' ? '系統 DNS' : '系统 DNS'),
        caveatSummary: '',
        assignedProfileId: '',
        assignedProfileName: '',
        priorityLayer: 'outside_app_scope'
      };
    }

    // 2. Domain / IP Routing Layer Check using exact SmartRoutingRules precedence
    const assignments: Array<ServiceOutboundAssignment> = [];
    for (let i = 0; i < scope.serviceNodeBindings.length; i++) {
      const b: AppServiceNodeBinding = scope.serviceNodeBindings[i];
      assignments.push({
        serviceId: b.serviceId,
        profileId: b.profileId,
        profileName: b.profileName,
        outboundTag: b.outboundTag,
        dnsServerTag: b.dnsServerTag
      });
    }
    const selection: SmartRoutingSelection = {
      routingPolicy: scope.routingPolicy,
      enabledServiceIds: scope.enabledServiceIds.slice(),
      userDirectDomains: scope.userDirectDomains.slice(),
      userProxyDomains: scope.userProxyDomains.slice(),
      userDirectExactDomains: scope.userDirectExactDomains.slice(),
      userProxyExactDomains: scope.userProxyExactDomains.slice(),
      enableIpv6Rules: true,
      serviceOutboundAssignments: assignments
    };

    const evalRes: RoutingEvaluationResult = SmartRoutingRules.evaluateTarget(target, selection, serviceDoc);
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

    const assignedId: string = evalRes.assignedProfileId !== undefined ? evalRes.assignedProfileId.trim() : '';
    if (assignedId.length > 0 && assignedId !== primaryProfileId && !nodeNameMap.has(assignedId)) {
      const missingName: string = evalRes.assignedProfileName !== undefined && evalRes.assignedProfileName.length > 0
        ? evalRes.assignedProfileName
        : assignedId;
      return {
        category: 'blocked_invalid_node',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Blocked · Assigned node missing (${missingName})`
          : (locale === 'zh-Hant'
            ? `已阻止連線 · 指定節點「${missingName}」不可用`
            : `已阻止连接 · 指定节点「${missingName}」不可用`),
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

    const reasonText: string = LocalRoutePredictor.formatLayerReason(evalRes, locale);
    const dnsText: string = evalRes.dnsServer === 'dns-direct'
      ? (locale === 'en' ? 'Local direct DNS' : (locale === 'zh-Hant' ? '本機直連 DNS' : '本地直连 DNS'))
      : (locale === 'en' ? 'Remote proxy DNS' : (locale === 'zh-Hant' ? '遠端代理 DNS' : '远端代理 DNS'));

    if (scope.requiresScopeConfirmation) {
      const previewDest: string = evalRes.outbound === 'direct'
        ? (locale === 'en' ? 'Direct' : (locale === 'zh-Hant' ? '直連' : '直连'))
        : (assignedId.length > 0 && nodeNameMap.has(assignedId)
          ? (nodeNameMap.get(assignedId) as string)
          : primaryName);
      return {
        category: 'blocked_unconfirmed_scope',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Needs confirmation · Would use ${previewDest}`
          : (locale === 'zh-Hant'
            ? `需確認範圍 · 確認後預計走 ${previewDest}`
            : `需先确认范围 · 确认后预计走 ${previewDest}`),
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: assignedId,
        assignedProfileName: assignedId.length > 0 && nodeNameMap.has(assignedId) ? (nodeNameMap.get(assignedId) as string) : '',
        priorityLayer: evalRes.priorityLayer
      };
    }

    if (evalRes.outbound === 'direct') {
      return {
        category: 'predicted_direct',
        normalizedTarget: target,
        outboundLabel: locale === 'en' ? 'Direct (no VPN)' : (locale === 'zh-Hant' ? '直接連線（不走 VPN）' : '直接连接（不走 VPN）'),
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: '',
        assignedProfileName: '',
        priorityLayer: evalRes.priorityLayer
      };
    }

    if (assignedId.length > 0 && assignedId !== primaryProfileId && nodeNameMap.has(assignedId)) {
      const dedName: string = nodeNameMap.get(assignedId) as string;
      return {
        category: 'predicted_dedicated_node',
        normalizedTarget: target,
        outboundLabel: locale === 'en'
          ? `Dedicated Node · ${dedName}`
          : (locale === 'zh-Hant' ? `指定節點 · ${dedName}` : `指定节点 · ${dedName}`),
        reasonSummary: reasonText,
        dnsSummary: dnsText,
        caveatSummary: caveats.join(' '),
        assignedProfileId: assignedId,
        assignedProfileName: dedName,
        priorityLayer: evalRes.priorityLayer
      };
    }

    return {
      category: 'predicted_primary_vpn',
      normalizedTarget: target,
      outboundLabel: locale === 'en'
        ? `Primary VPN · ${primaryName}`
        : (locale === 'zh-Hant' ? `主節點 VPN · ${primaryName}` : `主节点 VPN · ${primaryName}`),
      reasonSummary: reasonText,
      dnsSummary: dnsText,
      caveatSummary: caveats.join(' '),
      assignedProfileId: primaryProfileId,
      assignedProfileName: primaryName,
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
    locale: ResolvedAppLocale = 'zh-Hans'
  ): LocalRouteComparisonResult {
    const draftResult: LocalRoutePredictionResult = LocalRoutePredictor.predictSingle(
      rawTarget,
      appInput,
      draftScope,
      availableNodes,
      primaryProfileId,
      serviceDoc,
      locale
    );
    const activeResult: LocalRoutePredictionResult | null = activeScope !== null
      ? LocalRoutePredictor.predictSingle(
        rawTarget,
        appInput,
        activeScope,
        availableNodes,
        primaryProfileId,
        serviceDoc,
        locale
      )
      : null;
    const differsFromActive: boolean = activeResult !== null && (
      activeResult.category !== draftResult.category ||
      activeResult.assignedProfileId !== draftResult.assignedProfileId ||
      activeResult.priorityLayer !== draftResult.priorityLayer
    );
    return {
      normalizedTarget: draftResult.normalizedTarget,
      appLabel: appInput.label,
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
    if (appInput.websiteOnly === true || bundle.length === 0) {
      if (scope.mode === SplitTunnelMode.ALLOW_LIST) {
        for (let i = 0; i < KNOWN_BROWSER_BUNDLES.length; i++) {
          if (scope.trustedApplications.indexOf(KNOWN_BROWSER_BUNDLES[i]) >= 0) {
            return true;
          }
        }
        for (let i = 0; i < KNOWN_CONTAINER_BUNDLES.length; i++) {
          if (scope.trustedApplications.indexOf(KNOWN_CONTAINER_BUNDLES[i]) >= 0) {
            return true;
          }
        }
        return false;
      }
      if (scope.mode === SplitTunnelMode.BYPASS_LIST) {
        for (let i = 0; i < KNOWN_BROWSER_BUNDLES.length; i++) {
          if (scope.blockedApplications.indexOf(KNOWN_BROWSER_BUNDLES[i]) < 0) {
            return true;
          }
        }
        return false;
      }
      return false;
    }
    if (scope.mode === SplitTunnelMode.ALLOW_LIST) {
      return scope.trustedApplications.indexOf(bundle) >= 0;
    }
    if (scope.mode === SplitTunnelMode.BYPASS_LIST) {
      return scope.blockedApplications.indexOf(bundle) < 0;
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
        case 'cn_direct_domain':
        case 'cn_direct_ip':
          return 'Matched local China direct rule list';
        case 'fallback_direct':
          return 'Unmatched target goes direct under selected-sites-only mode';
        default:
          return 'Unmatched overseas target uses VPN under smart routing';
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
        case 'cn_direct_domain':
        case 'cn_direct_ip':
          return '命中本機國內直連規則庫';
        case 'fallback_direct':
          return '未命中已指定網站，依設定直接連線';
        default:
          return '未命中國內直連，依智慧分流使用 VPN';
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
      case 'cn_direct_domain':
      case 'cn_direct_ip':
        return '命中本地国内直连规则库';
      case 'fallback_direct':
        return '未命中已指定网站，按当前模式直接连接';
      default:
        return '未命中国内直连，按智能分流走 VPN';
    }
  }
}
