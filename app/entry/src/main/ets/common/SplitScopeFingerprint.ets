import { SplitTunnelMode } from './ProbeModels';
import { VpnConfigRules } from './VpnConfigRules';

export type RoutingFallbackPolicy = 'designated_only' | 'overseas_proxy' | 'global_proxy';

export const CONSERVATIVE_BROWSER_BUNDLE: string = 'com.huawei.hmos.browser';

export interface CanonicalSplitScope {
  mode: SplitTunnelMode;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  userProxyDomains: Array<string>;
  userDirectDomains: Array<string>;
  /** Exact-host (Clash DOMAIN) manual proxy rules, distinct from DOMAIN-SUFFIX rules. */
  userProxyExactDomains?: Array<string>;
  /** Exact-host (Clash DOMAIN) manual direct rules, distinct from DOMAIN-SUFFIX rules. */
  userDirectExactDomains?: Array<string>;
  /** Optional sorted unique "serviceId=profileId" bindings for per-app/per-service custom exit nodes. */
  serviceNodeBindings?: Array<string>;
}

export interface ScopeExpansionDiff {
  fingerprint: string;
  isConservativeDefault: boolean;
  isExpandedBeyondBaseline: boolean;
  isStrictlyNarrowerOrEqual: boolean;
  modeExpanded: boolean;
  routingExpanded: boolean;
  addedTrustedApps: Array<string>;
  removedBlockedApps: Array<string>;
  addedServiceIds: Array<string>;
  addedProxyDomains: Array<string>;
  removedDirectDomains: Array<string>;
  addedProxyExactDomains?: Array<string>;
  removedDirectExactDomains?: Array<string>;
  impactLines: Array<string>;
}

interface SplitDomainLists {
  suffixes: Array<string>;
  exacts: Array<string>;
}

export class SplitScopeFingerprint {
  public static createConservativeBaseline(): CanonicalSplitScope {
    return {
      mode: SplitTunnelMode.ALLOW_LIST,
      trustedApplications: [CONSERVATIVE_BROWSER_BUNDLE],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userProxyDomains: [],
      userDirectDomains: [],
      userProxyExactDomains: [],
      userDirectExactDomains: [],
      serviceNodeBindings: []
    };
  }

  public static normalizeSortedUnique(items: Array<string>, lowercase: boolean = false): Array<string> {
    const seen: Set<string> = new Set<string>();
    const out: Array<string> = [];
    for (let i = 0; i < items.length; i++) {
      let v: string = items[i].trim();
      if (lowercase) {
        v = v.toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
      }
      if (v.length === 0 || seen.has(v)) {
        continue;
      }
      seen.add(v);
      out.push(v);
    }
    out.sort((a: string, b: string) => (a < b ? -1 : (a > b ? 1 : 0)));
    return out;
  }

  /**
   * Separates typed suffix and exact domains while migrating legacy `exact:<host>` strings
   * that older builds may have persisted inside suffix arrays.
   */
  private static normalizeDomainPair(rawSuffixes: Array<string>, rawExacts: Array<string>): SplitDomainLists {
    const suffixAcc: Array<string> = [];
    const exactAcc: Array<string> = [];
    for (let i = 0; i < rawSuffixes.length; i++) {
      const item: string = rawSuffixes[i].trim();
      if (item.toLowerCase().startsWith('exact:')) {
        exactAcc.push(item.substring(6));
      } else {
        suffixAcc.push(item);
      }
    }
    for (let i = 0; i < rawExacts.length; i++) {
      const item: string = rawExacts[i].trim();
      if (item.toLowerCase().startsWith('exact:')) {
        exactAcc.push(item.substring(6));
      } else {
        exactAcc.push(item);
      }
    }
    return {
      suffixes: SplitScopeFingerprint.normalizeSortedUnique(suffixAcc, true),
      exacts: SplitScopeFingerprint.normalizeSortedUnique(exactAcc, true)
    };
  }

  public static normalizeScope(scope: CanonicalSplitScope): CanonicalSplitScope {
    const proxyPair: SplitDomainLists = SplitScopeFingerprint.normalizeDomainPair(
      Array.isArray(scope.userProxyDomains) ? scope.userProxyDomains : [],
      Array.isArray(scope.userProxyExactDomains) ? scope.userProxyExactDomains : []
    );
    const directPair: SplitDomainLists = SplitScopeFingerprint.normalizeDomainPair(
      Array.isArray(scope.userDirectDomains) ? scope.userDirectDomains : [],
      Array.isArray(scope.userDirectExactDomains) ? scope.userDirectExactDomains : []
    );
    return {
      mode: scope.mode,
      trustedApplications: Array.isArray(scope.trustedApplications)
        ? SplitScopeFingerprint.normalizeSortedUnique(scope.trustedApplications, false)
        : [],
      blockedApplications: Array.isArray(scope.blockedApplications)
        ? SplitScopeFingerprint.normalizeSortedUnique(scope.blockedApplications, false)
        : [],
      routingPolicy: scope.routingPolicy,
      enabledServiceIds: Array.isArray(scope.enabledServiceIds)
        ? SplitScopeFingerprint.normalizeSortedUnique(scope.enabledServiceIds, false)
        : [],
      userProxyDomains: proxyPair.suffixes,
      userDirectDomains: directPair.suffixes,
      userProxyExactDomains: proxyPair.exacts,
      userDirectExactDomains: directPair.exacts,
      serviceNodeBindings: Array.isArray(scope.serviceNodeBindings)
        ? SplitScopeFingerprint.normalizeSortedUnique(scope.serviceNodeBindings, false)
        : []
    };
  }

  public static canonicalize(
    mode: SplitTunnelMode,
    rawTrusted: Array<string>,
    rawBlocked: Array<string>,
    selfBundleName: string,
    routingPolicy: RoutingFallbackPolicy,
    enabledServiceIds: Array<string>,
    userProxyDomains: Array<string>,
    userDirectDomains: Array<string>,
    rawServiceNodeBindings: Array<string> = [],
    userProxyExactDomains: Array<string> = [],
    userDirectExactDomains: Array<string> = []
  ): CanonicalSplitScope {
    const trimmedSelf: string = selfBundleName.trim();
    let trusted: Array<string> = [];
    let blocked: Array<string> = [];

    if (mode === SplitTunnelMode.ALLOW_LIST) {
      trusted = SplitScopeFingerprint.normalizeSortedUnique(VpnConfigRules.normalizeBundleList(rawTrusted), false);
    } else if (mode === SplitTunnelMode.BYPASS_LIST) {
      const filteredBlocked: Array<string> = [];
      const normBlocked: Array<string> = VpnConfigRules.normalizeBundleList(rawBlocked);
      for (let i = 0; i < normBlocked.length; i++) {
        if (trimmedSelf.length > 0 && normBlocked[i] === trimmedSelf) {
          continue;
        }
        filteredBlocked.push(normBlocked[i]);
      }
      blocked = SplitScopeFingerprint.normalizeSortedUnique(filteredBlocked, false);
    }

    const proxyPair: SplitDomainLists = SplitScopeFingerprint.normalizeDomainPair(userProxyDomains, userProxyExactDomains);
    const directPair: SplitDomainLists = SplitScopeFingerprint.normalizeDomainPair(userDirectDomains, userDirectExactDomains);

    return {
      mode: mode,
      trustedApplications: trusted,
      blockedApplications: blocked,
      routingPolicy: routingPolicy,
      enabledServiceIds: SplitScopeFingerprint.normalizeSortedUnique(enabledServiceIds, false),
      userProxyDomains: proxyPair.suffixes,
      userDirectDomains: directPair.suffixes,
      userProxyExactDomains: proxyPair.exacts,
      userDirectExactDomains: directPair.exacts,
      serviceNodeBindings: SplitScopeFingerprint.normalizeSortedUnique(rawServiceNodeBindings, false)
    };
  }

  public static serializeCanonical(scope: CanonicalSplitScope): string {
    const norm: CanonicalSplitScope = SplitScopeFingerprint.normalizeScope(scope);
    const parts: Array<string> = [
      'v2',
      `mode=${norm.mode}`,
      `allow=${norm.trustedApplications.join(',')}`,
      `bypass=${norm.blockedApplications.join(',')}`,
      `policy=${norm.routingPolicy}`,
      `svc=${norm.enabledServiceIds.join(',')}`,
      `px=${norm.userProxyDomains.join(',')}`,
      `dx=${norm.userDirectDomains.join(',')}`
    ];
    const pxe: Array<string> = norm.userProxyExactDomains !== undefined ? norm.userProxyExactDomains : [];
    const dxe: Array<string> = norm.userDirectExactDomains !== undefined ? norm.userDirectExactDomains : [];
    if (pxe.length > 0) {
      parts.push(`pxe=${pxe.join(',')}`);
    }
    if (dxe.length > 0) {
      parts.push(`dxe=${dxe.join(',')}`);
    }
    const bindings: Array<string> = norm.serviceNodeBindings !== undefined ? norm.serviceNodeBindings : [];
    if (bindings.length > 0) {
      parts.push(`nodes=${bindings.join(',')}`);
    }
    return parts.join('|');
  }

  private static hashPayload(payload: string): string {
    let h1: number = 0x811c9dc5;
    let h2: number = 0x9e3779b1;
    for (let i = 0; i < payload.length; i++) {
      const ch: number = payload.charCodeAt(i);
      h1 ^= ch;
      h1 = Math.imul(h1, 0x01000193) >>> 0;
      h2 ^= (ch + ((i + 1) * 31));
      h2 = Math.imul(h2, 0x85ebca6b) >>> 0;
    }
    const p1: string = h1.toString(16).padStart(8, '0');
    const p2: string = h2.toString(16).padStart(8, '0');
    return `lfscope2_${p1}${p2}`;
  }

  /**
   * Deterministic non-cryptographic FNV-1a dual-lane 64-bit digest + version tag
   * used strictly to bind user scope authorization to the exact canonical scope tuple.
   */
  public static computeFingerprint(scope: CanonicalSplitScope): string {
    return SplitScopeFingerprint.hashPayload(SplitScopeFingerprint.serializeCanonical(scope));
  }

  /**
   * Detects legacy snapshots that stored `exact:<host>` inside `userProxyDomains` /
   * `userDirectDomains` prior to typed `userProxyExactDomains` / `userDirectExactDomains`.
   */
  public static hasLegacyExactPrefix(scope: CanonicalSplitScope): boolean {
    const px: Array<string> = Array.isArray(scope.userProxyDomains) ? scope.userProxyDomains : [];
    for (let i = 0; i < px.length; i++) {
      if (px[i].trim().toLowerCase().startsWith('exact:')) {
        return true;
      }
    }
    const dx: Array<string> = Array.isArray(scope.userDirectDomains) ? scope.userDirectDomains : [];
    for (let i = 0; i < dx.length; i++) {
      if (dx[i].trim().toLowerCase().startsWith('exact:')) {
        return true;
      }
    }
    return false;
  }

  /**
   * Computes the exact pre-migration v2 fingerprint for legacy snapshots containing `exact:<host>`
   * entries in suffix arrays, allowing safe one-time upgrade of valid persisted confirmations.
   */
  public static computeLegacyExactPrefixFingerprint(scope: CanonicalSplitScope): string {
    const trusted: Array<string> = Array.isArray(scope.trustedApplications)
      ? SplitScopeFingerprint.normalizeSortedUnique(scope.trustedApplications, false)
      : [];
    const blocked: Array<string> = Array.isArray(scope.blockedApplications)
      ? SplitScopeFingerprint.normalizeSortedUnique(scope.blockedApplications, false)
      : [];
    const svcs: Array<string> = Array.isArray(scope.enabledServiceIds)
      ? SplitScopeFingerprint.normalizeSortedUnique(scope.enabledServiceIds, false)
      : [];
    const px: Array<string> = Array.isArray(scope.userProxyDomains)
      ? SplitScopeFingerprint.normalizeSortedUnique(scope.userProxyDomains, true)
      : [];
    const dx: Array<string> = Array.isArray(scope.userDirectDomains)
      ? SplitScopeFingerprint.normalizeSortedUnique(scope.userDirectDomains, true)
      : [];
    const bindings: Array<string> = Array.isArray(scope.serviceNodeBindings)
      ? SplitScopeFingerprint.normalizeSortedUnique(scope.serviceNodeBindings, false)
      : [];
    const parts: Array<string> = [
      'v2',
      `mode=${scope.mode}`,
      `allow=${trusted.join(',')}`,
      `bypass=${blocked.join(',')}`,
      `policy=${scope.routingPolicy}`,
      `svc=${svcs.join(',')}`,
      `px=${px.join(',')}`,
      `dx=${dx.join(',')}`
    ];
    if (bindings.length > 0) {
      parts.push(`nodes=${bindings.join(',')}`);
    }
    return SplitScopeFingerprint.hashPayload(parts.join('|'));
  }

  public static isConservativeBrowserDefault(scope: CanonicalSplitScope): boolean {
    const norm: CanonicalSplitScope = SplitScopeFingerprint.normalizeScope(scope);
    if (norm.mode !== SplitTunnelMode.ALLOW_LIST) {
      return false;
    }
    if (norm.trustedApplications.length !== 1 || norm.trustedApplications[0] !== CONSERVATIVE_BROWSER_BUNDLE) {
      return false;
    }
    if (norm.blockedApplications.length > 0) {
      return false;
    }
    if (norm.routingPolicy === 'global_proxy') {
      return false;
    }
    if (norm.enabledServiceIds.length > 0) {
      return false;
    }
    if (norm.userProxyDomains.length > 0) {
      return false;
    }
    if ((norm.userProxyExactDomains !== undefined ? norm.userProxyExactDomains.length : 0) > 0) {
      return false;
    }
    return true;
  }

  public static policyBroadnessRank(policy: RoutingFallbackPolicy): number {
    if (policy === 'designated_only') {
      return 1;
    }
    if (policy === 'overseas_proxy') {
      return 2;
    }
    return 3;
  }

  public static modeBroadnessRank(mode: SplitTunnelMode): number {
    if (mode === SplitTunnelMode.ALLOW_LIST) {
      return 1;
    }
    if (mode === SplitTunnelMode.BYPASS_LIST) {
      return 2;
    }
    return 3;
  }

  /**
   * Compares a candidate scope against a previously authorized baseline scope.
   * Any expansion in mode, allowed apps, removed bypass exclusions, routing fallback policy,
   * enabled proxy services, added proxy suffix/exact exceptions, or removed direct suffix/exact
   * exceptions is flagged so confirmation CANNOT be reused across scope expansions!
   */
  public static compareAgainstBaseline(
    rawBaseline: CanonicalSplitScope,
    rawCandidate: CanonicalSplitScope
  ): ScopeExpansionDiff {
    const baseline: CanonicalSplitScope = SplitScopeFingerprint.normalizeScope(rawBaseline);
    const candidate: CanonicalSplitScope = SplitScopeFingerprint.normalizeScope(rawCandidate);
    const candFp: string = SplitScopeFingerprint.computeFingerprint(candidate);
    const isConservative: boolean = SplitScopeFingerprint.isConservativeBrowserDefault(candidate);
    const addedTrusted: Array<string> = [];
    const removedBlocked: Array<string> = [];
    const addedServices: Array<string> = [];
    const addedProxy: Array<string> = [];
    const removedDirect: Array<string> = [];
    const addedProxyExact: Array<string> = [];
    const removedDirectExact: Array<string> = [];
    const impactLines: Array<string> = [];

    let modeExpanded: boolean = false;
    if (candidate.mode !== baseline.mode) {
      if (SplitScopeFingerprint.modeBroadnessRank(candidate.mode) > SplitScopeFingerprint.modeBroadnessRank(baseline.mode)) {
        modeExpanded = true;
      } else if (
        baseline.mode === SplitTunnelMode.BYPASS_LIST &&
        candidate.mode === SplitTunnelMode.ALLOW_LIST
      ) {
        for (let i = 0; i < candidate.trustedApplications.length; i++) {
          if (baseline.blockedApplications.indexOf(candidate.trustedApplications[i]) >= 0) {
            addedTrusted.push(candidate.trustedApplications[i]);
          }
        }
      }
      if (candidate.mode === SplitTunnelMode.ALL_APPS) {
        impactLines.push('管理范围扩大为「手机上全部应用」：原本直接上网的其他 App 也会交给分流规则处理。');
      } else if (candidate.mode === SplitTunnelMode.BYPASS_LIST && baseline.mode === SplitTunnelMode.ALLOW_LIST) {
        impactLines.push(
          candidate.blockedApplications.length > 0
            ? `管理范围扩大为「排除所选应用」：除已排除的 ${candidate.blockedApplications.length} 个应用外，手机上其他 App 都会交给分流规则处理。`
            : '管理范围扩大为「排除所选应用」（当前未排除其他应用）：手机上其他 App 都会交给分流规则处理。'
        );
      }
    } else if (candidate.mode === SplitTunnelMode.ALLOW_LIST) {
      for (let i = 0; i < candidate.trustedApplications.length; i++) {
        const app: string = candidate.trustedApplications[i];
        if (baseline.trustedApplications.indexOf(app) < 0) {
          addedTrusted.push(app);
        }
      }
      if (addedTrusted.length > 0) {
        impactLines.push(`「只管选中的应用」新增 ${addedTrusted.length} 个应用进入 VPN 管理范围。`);
      }
    } else if (candidate.mode === SplitTunnelMode.BYPASS_LIST) {
      for (let i = 0; i < baseline.blockedApplications.length; i++) {
        const prevExcluded: string = baseline.blockedApplications[i];
        if (candidate.blockedApplications.indexOf(prevExcluded) < 0) {
          removedBlocked.push(prevExcluded);
        }
      }
      if (removedBlocked.length > 0) {
        impactLines.push(`「排除所选应用」移除了 ${removedBlocked.length} 个排除项，这些应用将重新交给分流规则处理。`);
      }
    }

    const routingExpanded: boolean = SplitScopeFingerprint.policyBroadnessRank(candidate.routingPolicy) >
      SplitScopeFingerprint.policyBroadnessRank(baseline.routingPolicy);
    if (routingExpanded) {
      if (candidate.routingPolicy === 'global_proxy') {
        impactLines.push('联网方式扩大为「所管应用全部用 VPN」：原本直接打开的国内网站也会改走 VPN。');
      } else if (candidate.routingPolicy === 'overseas_proxy') {
        impactLines.push('联网方式扩大为「自动选择（国内网站直接打开，其他网站用 VPN）」：未命中直连规则的海外网站会改走 VPN。');
      }
    }

    for (let i = 0; i < candidate.enabledServiceIds.length; i++) {
      const sid: string = candidate.enabledServiceIds[i];
      if (baseline.enabledServiceIds.indexOf(sid) < 0) {
        addedServices.push(sid);
      }
    }
    if (addedServices.length > 0) {
      impactLines.push(`新增 ${addedServices.length} 项指定网站用 VPN（仅影响浏览器里访问对应网站）。`);
    }

    for (let i = 0; i < candidate.userProxyDomains.length; i++) {
      const dom: string = candidate.userProxyDomains[i];
      if (baseline.userProxyDomains.indexOf(dom) < 0) {
        addedProxy.push(dom);
      }
    }
    if (addedProxy.length > 0) {
      impactLines.push(`新增 ${addedProxy.length} 个手动指定走 VPN 的网站。`);
    }

    const baseProxyExact: Array<string> = baseline.userProxyExactDomains !== undefined ? baseline.userProxyExactDomains : [];
    const candProxyExact: Array<string> = candidate.userProxyExactDomains !== undefined ? candidate.userProxyExactDomains : [];
    for (let i = 0; i < candProxyExact.length; i++) {
      const dom: string = candProxyExact[i];
      if (baseProxyExact.indexOf(dom) < 0) {
        addedProxyExact.push(dom);
      }
    }
    if (addedProxyExact.length > 0) {
      impactLines.push(`新增 ${addedProxyExact.length} 个手动精确主机名走 VPN。`);
    }

    for (let i = 0; i < baseline.userDirectDomains.length; i++) {
      const prevDirect: string = baseline.userDirectDomains[i];
      if (candidate.userDirectDomains.indexOf(prevDirect) < 0) {
        removedDirect.push(prevDirect);
      }
    }
    if (removedDirect.length > 0) {
      impactLines.push(`移除了 ${removedDirect.length} 个手动直连网站，它们将按默认规则联网。`);
    }

    const baseDirectExact: Array<string> = baseline.userDirectExactDomains !== undefined ? baseline.userDirectExactDomains : [];
    const candDirectExact: Array<string> = candidate.userDirectExactDomains !== undefined ? candidate.userDirectExactDomains : [];
    for (let i = 0; i < baseDirectExact.length; i++) {
      const prevDirect: string = baseDirectExact[i];
      if (candDirectExact.indexOf(prevDirect) < 0) {
        removedDirectExact.push(prevDirect);
      }
    }
    if (removedDirectExact.length > 0) {
      impactLines.push(`移除了 ${removedDirectExact.length} 个手动精确直连主机名，它们将按默认规则联网。`);
    }

    const expanded: boolean = modeExpanded ||
      routingExpanded ||
      addedTrusted.length > 0 ||
      removedBlocked.length > 0 ||
      addedServices.length > 0 ||
      addedProxy.length > 0 ||
      addedProxyExact.length > 0 ||
      removedDirect.length > 0 ||
      removedDirectExact.length > 0;

    return {
      fingerprint: candFp,
      isConservativeDefault: isConservative,
      isExpandedBeyondBaseline: expanded,
      isStrictlyNarrowerOrEqual: !expanded,
      modeExpanded: modeExpanded,
      routingExpanded: routingExpanded,
      addedTrustedApps: addedTrusted,
      removedBlockedApps: removedBlocked,
      addedServiceIds: addedServices,
      addedProxyDomains: addedProxy,
      removedDirectDomains: removedDirect,
      addedProxyExactDomains: addedProxyExact,
      removedDirectExactDomains: removedDirectExact,
      impactLines: impactLines
    };
  }
}
