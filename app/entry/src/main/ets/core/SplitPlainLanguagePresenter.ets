import { ConnectionState, SplitTunnelMode } from '../common/ProbeModels';
import { PresetCardStatusFormatter } from './PresetCardStatusFormatter';
import { CONSERVATIVE_BROWSER_BUNDLE } from '../common/SplitScopeFingerprint';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { ScopeSyncStatus } from './ActiveScopeReceiptTracker';
import { AppSearchEngine } from './AppSearchEngine';
import type { AppSearchResultItem, CapturedWebCarrierSummary } from './AppSearchEngine';
import { SmartRoutingRules } from './SmartRoutingRules';
import type {
  ServiceDirectOverrideAnalysis,
  ServiceGroupDefinition,
  ServiceGroupsDocument,
  ServiceRuleItem
} from './SmartRoutingRules';
import type {
  AppExceptionAuditItem,
  AppExceptionPolicy,
  AppServiceNodeBinding,
  EffectiveSplitResolution,
  PreSafePlanScopeSnapshot,
  SplitAppItem
} from './SplitTunnelStore';

/**
 * Technical jargon strictly forbidden on normal user-facing pages (Home & SplitTunnel primary screens).
 * Detailed technical explanations and diagnostics live exclusively in the Advanced subpage / Diagnostics.
 */
export const NORMAL_PAGE_FORBIDDEN_JARGON: ReadonlyArray<string> = [
  '接管',
  '例外',
  '两层',
  '指纹',
  '回执',
  '兜底',
  '协议栈',
  'API',
  'bundleName'
];

export type SafePlanActionKind =
  | 'none'
  | 'allow_list_all_vpn'
  | 'add_app_follow_smart'
  | 'bypass_list_direct'
  | 'include_browser_for_web'
  | 'expand_to_all_apps_smart'
  | 'remove_conflicting_direct_domains'
  | 'switch_to_auto_select';

export interface PlainSplitSummary {
  headline: string;
  compactTag: string;
  managedAppsLine: string;
  routingBehaviorLine: string;
  explanation: string;
  lifecycleBadge: string;
  nextActionLine: string;
  accessibilitySummary: string;
  isPureConservativeDefault: boolean;
  isUnverifiable: boolean;
}

export type PlainPresetStatusTone = 'active' | 'pending' | 'warn' | 'muted';

export interface PlainPresetCardInput {
  displayName: string;
  selected: boolean;
  appliedInActiveSession: boolean;
  isConnected: boolean;
  hasVerifiedReceipt: boolean;
  hasPendingChanges: boolean;
  requiresScopeConfirmation: boolean;
  isVerifyingConnection: boolean;
  isReattachTimedOut: boolean;
  entryStatus: 'entry_reachable' | 'not_found' | 'query_failed' | 'no_probe';
  isContainerHost: boolean;
  connectionState: ConnectionState;
  scopeMode?: SplitTunnelMode;
  excludedInBypass?: boolean;
}

export interface PlainPresetCardStatus {
  primaryStatusText: string;
  tone: PlainPresetStatusTone;
  detailNote: string;
  nextStepText: string;
  accessibilityLabel: string;
}

export interface PendingChangePreview {
  hasPendingChanges: boolean;
  previousStateLine: string;
  nextImpactLine: string;
  diffBullets: Array<string>;
  canReconnectApply: boolean;
  canRevertDraft: boolean;
}

export interface PreSafePlanRestorePreview {
  available: boolean;
  reasonAppStableId: string;
  reasonAppName: string;
  currentModeLine: string;
  previousModeLine: string;
  differenceSummary: string;
  impactNote: string;
  requiresScopeConfirmationHint: boolean;
}

export interface PlainAppOptionChoice {
  policy: AppExceptionPolicy;
  label: string;
  effectLine: string;
  enabled: boolean;
  selected: boolean;
}

export interface PlainConflictSafePlan {
  available: boolean;
  actionKind: SafePlanActionKind;
  title: string;
  impactPreview: string;
  buttonLabel: string;
}

export interface AppPlainOptionPlan {
  stableId: string;
  appName: string;
  currentPolicy: AppExceptionPolicy;
  scopeKindBadge: string;
  statusNotice: string;
  feasibleNextStep: string;
  isWebsiteRuleOnly: boolean;
  isIdentityVerified: boolean;
  hasConflict: boolean;
  conflictingDomainsText: string;
  remainingProxyDomainsText: string;
  options: Array<PlainAppOptionChoice>;
  safePlan: PlainConflictSafePlan;
  safePlans: Array<PlainConflictSafePlan>;
  canSelectTargetNode?: boolean;
  targetProfileId?: string;
  targetProfileName?: string;
  nodeAssignmentNote?: string;
}

export interface PlainCustomRuleRow {
  stableId: string;
  name: string;
  policy: AppExceptionPolicy;
  policyLabel: string;
  statusBadge: string;
  isEffective: boolean;
  isReadyForNextConnect: boolean;
  isPartialEffective: boolean;
  isWebsiteRuleOnly: boolean;
  canSelectTargetNode?: boolean;
  detailLine: string;
  feasibleNextStep: string;
  conflictingDomainsText: string;
  overriddenDomainsText: string;
  remainingProxyDomainsText: string;
  needsSafePlanConfirmation: boolean;
  safePlanActionKind: SafePlanActionKind;
  safePlanButtonLabel: string;
  safePlanImpactPreview: string;
  targetProfileName?: string;
}

export interface PlainScopeModeOption {
  mode: SplitTunnelMode;
  presetKey: 'browser_default' | 'allow_list' | 'bypass_list' | 'all_apps';
  title: string;
  subtitle: string;
  selected: boolean;
}

export interface DeviceAppPresenceInput {
  stableId: string;
  displayName: string;
  bundleName: string;
  iconKey: string;
  installedOnDevice: boolean;
  hasVerifiedBundle: boolean;
  isSharedContainer: boolean;
  sourceNoteZh: string;
}

export interface ProxiedInstalledAppRow {
  stableId: string;
  displayName: string;
  bundleName: string;
  iconKey: string;
  hasVerifiedBundle: boolean;
  isSharedContainer: boolean;
  proxyBadge: string;
  detailLine: string;
  targetProfileName: string;
  canQuickExclude: boolean;
  canSelectNode: boolean;
}

/**
 * Pure, ArkUI-free presentation planner for "first-time understandable" split-tunnel & Home copy.
 *
 * Truthfulness & UX guarantees:
 * 1. Never misleads a browser-only user into thinking "all phone traffic is routed automatically".
 * 2. Strictly separates saved ("下次连接生效"), active ("正在生效"), and verified internet reachability.
 * 3. Only enables app-level actions that can genuinely take effect under the current scope & identity state.
 * 4. Clearly separates browser website rules ("只影响浏览器里的 X 网站，不影响 X 应用") from whole-app control.
 * 5. Never lies that an unverified or CN-conflicting app rule took effect; always gives honest safe next steps.
 * 6. Zero technical jargon (接管/例外/两层/指纹/回执/兜底/协议栈/API/bundleName) in normal-page output.
 */
export class SplitPlainLanguagePresenter {
  public static findForbiddenJargon(text: string): string {
    for (let i = 0; i < NORMAL_PAGE_FORBIDDEN_JARGON.length; i++) {
      const token: string = NORMAL_PAGE_FORBIDDEN_JARGON[i];
      if (text.indexOf(token) >= 0) {
        return token;
      }
    }
    return '';
  }

  public static resolveCapturedWebCarriers(resolution: EffectiveSplitResolution): CapturedWebCarrierSummary {
    return AppSearchEngine.resolveCapturedWebCarriers(
      resolution.mode,
      resolution.trustedApplications,
      resolution.blockedApplications
    );
  }

  public static isBrowserManaged(resolution: EffectiveSplitResolution): boolean {
    return SplitPlainLanguagePresenter.resolveCapturedWebCarriers(resolution).hasBrowser;
  }

  public static isDefaultBrowserManaged(resolution: EffectiveSplitResolution): boolean {
    return SplitPlainLanguagePresenter.resolveCapturedWebCarriers(resolution).hasDefaultBrowser;
  }

  /**
   * Plain-language explanation of the real ProfileConfigManager / SmartRoutingRules precedence order
   * (zero forbidden jargon on normal pages), explicitly surfacing that manual proxy domains route
   * via the primary node and take precedence over per-app / per-service dedicated nodes.
   */
  public static buildRoutingPrecedenceNote(
    hasManualProxyDomains: boolean = false,
    hasDedicatedNode: boolean = false
  ): string {
    const base: string = '规则生效顺序：手动直连网站（最优先，直接打开） > 手动代理网站（走当前主节点，优先于应用专用节点） > 局域网与本地地址（直接打开） > 应用/服务专用节点与海外服务规则（精确域名优先） > 国内网站（直接打开）。';
    if (hasManualProxyDomains && hasDedicatedNode) {
      return `${base}提示：如果你已把同一域名加入「手动代理网站」，它会走当前主节点而不是此处指定的专用节点。`;
    }
    return base;
  }

  public static isBrowserOnlyScope(resolution: EffectiveSplitResolution): boolean {
    return resolution.mode === SplitTunnelMode.ALLOW_LIST &&
      resolution.trustedApplications.length === 1 &&
      resolution.trustedApplications[0] === CONSERVATIVE_BROWSER_BUNDLE;
  }

  public static resolveBundleDisplayName(
    bundleName: string,
    allApps: Array<SplitAppItem>,
    knownNameMap?: Map<string, string>
  ): string {
    const trimmed: string = bundleName.trim();
    if (trimmed === CONSERVATIVE_BROWSER_BUNDLE) {
      return '华为浏览器';
    }
    if (knownNameMap !== undefined) {
      const mapped: string | undefined = knownNameMap.get(trimmed);
      if (mapped !== undefined && mapped.length > 0) {
        return mapped;
      }
    }
    for (let i = 0; i < allApps.length; i++) {
      if (allApps[i].bundleName === trimmed && allApps[i].displayName.trim().length > 0) {
        return allApps[i].displayName.trim();
      }
    }
    const catalogName: string = AppSearchEngine.getCatalogBundleDisplayName(trimmed);
    if (catalogName.length > 0) {
      return catalogName;
    }
    return '已核实应用';
  }

  public static formatAppNameList(
    bundles: Array<string>,
    allApps: Array<SplitAppItem>,
    knownNameMap?: Map<string, string>
  ): string {
    if (bundles.length === 0) {
      return '未选择应用';
    }
    if (bundles.length === 1 && bundles[0] === CONSERVATIVE_BROWSER_BUNDLE) {
      return '华为浏览器';
    }
    const names: Array<string> = [];
    for (let i = 0; i < bundles.length; i++) {
      const display: string = SplitPlainLanguagePresenter.resolveBundleDisplayName(
        bundles[i],
        allApps,
        knownNameMap
      );
      if (names.indexOf(display) < 0) {
        names.push(display);
      }
    }
    if (names.length <= 3) {
      return names.join('、');
    }
    return `${names[0]}、${names[1]} 等 ${bundles.length} 个应用`;
  }

  public static filterUserBlockedApps(
    blockedApplications: Array<string>,
    selfBundleName: string = 'com.linkflow.harmonyos.probe'
  ): Array<string> {
    const trimmedSelf: string = selfBundleName.trim();
    const out: Array<string> = [];
    for (let i = 0; i < blockedApplications.length; i++) {
      const b: string = blockedApplications[i].trim();
      if (b.length === 0 || (trimmedSelf.length > 0 && b === trimmedSelf)) {
        continue;
      }
      out.push(b);
    }
    return out;
  }

  private static sanitizePlainServiceTitle(rawTitle: string): string {
    return rawTitle.trim().replace(/API/g, '接口');
  }

  public static resolveServiceTitle(serviceId: string, doc?: ServiceGroupsDocument): string {
    const activeDoc: ServiceGroupsDocument = doc !== undefined
      ? doc
      : SmartRoutingRules.createBuiltinServiceGroups();
    for (let g = 0; g < activeDoc.groups.length; g++) {
      const grp: ServiceGroupDefinition = activeDoc.groups[g];
      for (let s = 0; s < grp.services.length; s++) {
        const item: ServiceRuleItem = grp.services[s];
        if (item.id === serviceId && item.titleZh.trim().length > 0) {
          return SplitPlainLanguagePresenter.sanitizePlainServiceTitle(item.titleZh);
        }
      }
    }
    if (serviceId.indexOf('whatsapp') >= 0) {
      return 'WhatsApp 网站';
    }
    if (serviceId.indexOf('openai') >= 0 || serviceId.indexOf('chatgpt') >= 0) {
      return 'ChatGPT / OpenAI 网站';
    }
    if (serviceId.indexOf('google') >= 0 || serviceId.indexOf('gemini') >= 0) {
      return 'Google 服务网站';
    }
    return '指定网站';
  }

  /**
   * Produces ONE clear, honest primary status for a selectable preset / container-host card
   * based strictly on real config + current verified session receipt, plus separate honest detail copy.
   *
   * Guarantees:
   * - Never stacks multiple badges side-by-side ("重连后已应用 / 未核实安装 / 流量覆盖未验证").
   * - Immediately clears active status labels when disconnected.
   * - Keeps selection, applied rule, installation visibility, and verified traffic strictly separate in details.
   * - Zero forbidden normal-page jargon.
   */
  public static buildPresetAppCardStatus(input: PlainPresetCardInput): PlainPresetCardStatus {
    return PresetCardStatusFormatter.format(input);
  }

  /**
   * Builds a completely honest, jargon-free plain-language summary answering:
   * - 哪些应用走 VPN (Q1)
   * - 它们怎样联网 (Q2)
   * - 何时生效 + 下一步点哪里 (Q3)
   *
   * Strictly shows ONE primary status (`已选择，连接后生效` / `已为X开启分流` / `已修改，重连后生效` /
   * `未能确认，请重新检查` / `待确认范围`), clears active badges immediately on disconnect,
   * and clearly distinguishes auto mode ("按网站自动选择直连或 VPN"), selected-apps all-proxy
   * ("所选应用都走 VPN"), all-device ("全机应用"), and bypass list ("绕过名单").
   */
  public static buildPlainSummary(
    resolution: EffectiveSplitResolution,
    isConnected: boolean,
    hasVerifiedReceipt: boolean,
    allApps: Array<SplitAppItem> = [],
    knownNameMap?: Map<string, string>,
    connectionState?: ConnectionState,
    hasPendingChanges: boolean = false
  ): PlainSplitSummary {
    const effectiveConnState: ConnectionState = connectionState !== undefined
      ? connectionState
      : (isConnected ? ConnectionState.CONNECTED : ConnectionState.DISCONNECTED);
    const isSessionFailed: boolean =
      effectiveConnState === ConnectionState.FAILED || effectiveConnState === ConnectionState.ACTION_REQUIRED;
    const isSessionInTransition: boolean =
      effectiveConnState === ConnectionState.CONNECTING ||
      effectiveConnState === ConnectionState.RETRYING ||
      effectiveConnState === ConnectionState.DISCONNECTING;
    const liveConnected: boolean = isConnected && effectiveConnState === ConnectionState.CONNECTED;

    if (liveConnected && !hasVerifiedReceipt) {
      const unverifiableExplanation: string = '已连接，但暂时无法核实当前生效的分流范围。';
      const unverifiableNext: string = '下一步：点击「重新检查」核对当前连接，或安全断开后重新连接。';
      return {
        headline: '未能确认当前范围',
        compactTag: '未能确认，请重新检查',
        managedAppsLine: '已连接，但暂时无法核实当前正在管理哪些应用。',
        routingBehaviorLine: '请重新检查连接状态，或重新连接后再核对。',
        explanation: unverifiableExplanation,
        lifecycleBadge: '未能确认，请重新检查',
        nextActionLine: unverifiableNext,
        accessibilitySummary: `未能确认，请重新检查。${unverifiableExplanation}${unverifiableNext}`,
        isPureConservativeDefault: false,
        isUnverifiable: true
      };
    }

    if (!resolution.valid && !resolution.requiresScopeConfirmation) {
      const isEmptyAllow: boolean = resolution.errorCode === 'ERR_SPLIT_ALLOW_LIST_EMPTY';
      const invalidExp: string = isEmptyAllow
        ? '目前没有选择任何应用，已暂停连接。请先选择一个应用，或恢复默认只管华为浏览器。'
        : '当前分流设置存在冲突，已暂停连接。请调整后再连接，或恢复默认只管华为浏览器。';
      const invalidNext: string = '下一步：至少勾选 1 款应用，或点击「恢复默认（只管华为浏览器）」。';
      return {
        headline: isEmptyAllow ? '还没选要管理的应用' : '当前设置不可用',
        compactTag: isEmptyAllow ? '未选择应用' : '设置需调整',
        managedAppsLine: isEmptyAllow
          ? '目前没有选择任何应用，不会偷偷把全部应用都走 VPN。'
          : '当前选择存在冲突，已暂停连接以防误改联网方式。',
        routingBehaviorLine: '请先至少选一个应用，或恢复默认只管华为浏览器。',
        explanation: invalidExp,
        lifecycleBadge: '需要调整',
        nextActionLine: invalidNext,
        accessibilitySummary: `需要调整。${invalidExp}${invalidNext}`,
        isPureConservativeDefault: false,
        isUnverifiable: false
      };
    }

    const timingPrefix: string = liveConnected && !resolution.requiresScopeConfirmation ? '目前' : '连接后';
    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);
    const userBlockedApps: Array<string> = SplitPlainLanguagePresenter.filterUserBlockedApps(resolution.blockedApplications);

    let activePrimaryBadge: string = '已开启分流';
    if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
      if (resolution.trustedApplications.length === 1) {
        const singleName: string = SplitPlainLanguagePresenter.resolveBundleDisplayName(
          resolution.trustedApplications[0],
          allApps,
          knownNameMap
        );
        activePrimaryBadge = `已为${singleName}开启分流`;
      } else if (resolution.trustedApplications.length > 1) {
        activePrimaryBadge = `已为 ${resolution.trustedApplications.length} 个应用开启分流`;
      }
    } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
      activePrimaryBadge = '已按绕过名单开启分流';
    } else {
      activePrimaryBadge = '已为全机应用开启分流';
    }

    let lifecycleBadge: string = '已选择，连接后生效';
    let nextActionLine: string = '下一步：前往首页点击连接按钮即可生效；如需调整范围，可点下方「选择应用」。';
    if (resolution.requiresScopeConfirmation) {
      lifecycleBadge = '待确认范围';
      nextActionLine = '下一步：核对上方影响说明后，点击「确认应用范围」。';
    } else if (isSessionFailed) {
      lifecycleBadge = effectiveConnState === ConnectionState.ACTION_REQUIRED
        ? '未能确认，请重新检查'
        : '连接未成功，请重试';
      nextActionLine = effectiveConnState === ConnectionState.ACTION_REQUIRED
        ? '下一步：请完成授权或点击「重新检查」，也可安全断开后重试。'
        : '下一步：前往首页检查节点配置并重新连接。';
    } else if (isSessionInTransition) {
      lifecycleBadge = effectiveConnState === ConnectionState.DISCONNECTING ? '正在断开' : '连接中，稍后生效';
      nextActionLine = effectiveConnState === ConnectionState.DISCONNECTING
        ? '下一步：正在结束当前连接，请稍候。'
        : '下一步：连接建立完成后会自动生效，也可回首页取消。';
    } else if (liveConnected && hasPendingChanges) {
      lifecycleBadge = '已修改，重连后生效';
      nextActionLine = '下一步：点击上方「重新连接并生效」，或点「撤销修改」保持原状。';
    } else if (liveConnected) {
      lifecycleBadge = activePrimaryBadge;
      nextActionLine = '下一步：当前分流已开启；如需更改应用或切换方式，可点下方对应入口。';
    }

    const extraServiceCount: number = resolution.enabledServiceIds.length;
    const manualDirectCount: number = resolution.userDirectDomains.length +
      (resolution.userDirectExactDomains !== undefined ? resolution.userDirectExactDomains.length : 0);
    const manualProxyCount: number = resolution.userProxyDomains.length +
      (resolution.userProxyExactDomains !== undefined ? resolution.userProxyExactDomains.length : 0);
    const manualTotalCount: number = manualDirectCount + manualProxyCount;
    const customAppCount: number = resolution.twoLayerAudit.items.length;
    const effectiveCustomCount: number = resolution.twoLayerAudit.effectiveCount;

    const isPureDefault: boolean =
      isBrowserOnly &&
      resolution.routingPolicy === 'overseas_proxy' &&
      extraServiceCount === 0 &&
      manualTotalCount === 0 &&
      customAppCount === 0;

    if (isPureDefault) {
      const pureExp: string = `${timingPrefix}只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。`;
      return {
        headline: '自动选择（推荐）',
        compactTag: '只管华为浏览器 · 按网站自动选择',
        managedAppsLine: `${timingPrefix}只管华为浏览器，其他 App 照常上网。`,
        routingBehaviorLine: '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。',
        explanation: pureExp,
        lifecycleBadge: lifecycleBadge,
        nextActionLine: nextActionLine,
        accessibilitySummary: `${lifecycleBadge}。${pureExp}${nextActionLine}`,
        isPureConservativeDefault: true,
        isUnverifiable: false
      };
    }

    let managedPart: string = '';
    let otherAppsPart: string = '';
    let compactScope: string = '';

    if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
      if (isBrowserOnly) {
        managedPart = `${timingPrefix}只管华为浏览器`;
        otherAppsPart = '其他 App 照常上网。';
        compactScope = '只管华为浏览器';
      } else {
        const names: string = SplitPlainLanguagePresenter.formatAppNameList(
          resolution.trustedApplications,
          allApps,
          knownNameMap
        );
        managedPart = `${timingPrefix}只管 ${names}`;
        otherAppsPart = '其余 App 照常上网。';
        compactScope = resolution.trustedApplications.length === 1
          ? `只管 ${names}`
          : `只管 ${resolution.trustedApplications.length} 个应用`;
      }
    } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
      if (userBlockedApps.length > 0) {
        const excludedNames: string = SplitPlainLanguagePresenter.formatAppNameList(
          userBlockedApps,
          allApps,
          knownNameMap
        );
        managedPart = `${timingPrefix}使用绕过名单，管理除 ${excludedNames} 之外的应用`;
        otherAppsPart = `${excludedNames} 照常直接上网。`;
        compactScope = `绕过名单（排除 ${userBlockedApps.length} 个应用）`;
      } else {
        managedPart = `${timingPrefix}使用绕过名单（暂未排除应用），管理手机上除本应用外的所有应用`;
        otherAppsPart = '';
        compactScope = '绕过名单（未排除）';
      }
    } else {
      managedPart = `${timingPrefix}管理手机上全部第三方应用（全机）`;
      otherAppsPart = '';
      compactScope = '全机应用';
    }

    const extraNotes: Array<string> = [];
    if (extraServiceCount > 0) {
      extraNotes.push(`${extraServiceCount} 项指定网站用 VPN`);
    }
    if (manualTotalCount > 0) {
      extraNotes.push(`${manualTotalCount} 条手动网站规则`);
    }
    if (effectiveCustomCount > 0 && extraServiceCount === 0) {
      extraNotes.push(`${effectiveCustomCount} 项单独应用设置`);
    }
    const pendingUnappliedCount: number = resolution.twoLayerAudit.unverifiedCount + resolution.twoLayerAudit.conflictCount;

    let headline: string = '按网站自动选择直连或 VPN';
    let compactPolicy: string = '按网站自动选择';
    let routingPart: string = '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。';

    if (resolution.routingPolicy === 'overseas_proxy') {
      if (extraNotes.length > 0 || pendingUnappliedCount > 0) {
        headline = '按网站自动选择（含自定义规则）';
      } else if (!isBrowserOnly) {
        headline = resolution.mode === SplitTunnelMode.ALL_APPS
          ? '全机应用 · 按网站自动选择'
          : (resolution.mode === SplitTunnelMode.BYPASS_LIST
            ? `绕过名单（排除 ${userBlockedApps.length} 个）· 自动选择`
            : `${compactScope} · 按网站自动选择`);
      }
      compactPolicy = '按网站自动选择';
      if (extraNotes.length > 0) {
        routingPart = `按网站自动选择直连或 VPN：国内网站直接打开，已额外设置 ${extraNotes.join('、')}，其他海外网站用 VPN。`;
      } else {
        routingPart = '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。';
      }
    } else if (resolution.routingPolicy === 'designated_only') {
      headline = '只让指定网站用 VPN';
      compactPolicy = '仅指定网站';
      const totalDesignated: number = extraServiceCount + manualProxyCount;
      if (totalDesignated > 0) {
        routingPart = `只有已选的 ${totalDesignated} 项指定网站用 VPN，其余网站都直接打开。`;
      } else {
        routingPart = '目前还没勾选指定网站，所有网站都会直接打开。';
      }
    } else {
      if (resolution.mode === SplitTunnelMode.ALL_APPS) {
        headline = '全机应用都走 VPN';
        compactPolicy = '全机都走 VPN';
        routingPart = manualDirectCount > 0
          ? `手机上全部应用都走 VPN（仅本地局域网和 ${manualDirectCount} 条手动直连网站保持直连）。`
          : '手机上全部应用都走 VPN（仅本地局域网保持直连）。';
      } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
        headline = '除绕过名单外都走 VPN';
        compactPolicy = '绕过名单外都走 VPN';
        routingPart = manualDirectCount > 0
          ? `除绕过名单外其余应用都走 VPN（本地局域网和 ${manualDirectCount} 条手动直连网站保持直连）。`
          : '除绕过名单外其余应用都走 VPN（仅本地局域网保持直连）。';
      } else {
        headline = '所选应用都走 VPN';
        compactPolicy = '所选应用都走 VPN';
        routingPart = manualDirectCount > 0
          ? `所选应用都走 VPN（仅本地局域网和 ${manualDirectCount} 条手动直连网站保持直连）。`
          : '所选应用都走 VPN（仅本地局域网保持直连）。';
      }
    }

    const managedAppsLine: string = otherAppsPart.length > 0
      ? `${managedPart}，${otherAppsPart}`
      : `${managedPart}。`;
    const explanation: string = otherAppsPart.length > 0
      ? `${managedPart}。${routingPart}${otherAppsPart}`
      : `${managedPart}。${routingPart}`;

    return {
      headline: headline,
      compactTag: `${compactScope} · ${compactPolicy}`,
      managedAppsLine: managedAppsLine,
      routingBehaviorLine: routingPart,
      explanation: explanation,
      lifecycleBadge: lifecycleBadge,
      nextActionLine: nextActionLine,
      accessibilitySummary: `${lifecycleBadge}。${explanation}${nextActionLine}`,
      isPureConservativeDefault: false,
      isUnverifiable: false
    };
  }

  /**
   * Builds human-readable, jargon-free expansion impact lines clearly listing
   * WHICH apps are added and WHAT changes.
   */
  public static buildPlainExpansionImpactLines(
    resolution: EffectiveSplitResolution,
    allApps: Array<SplitAppItem> = [],
    serviceGroupsDoc?: ServiceGroupsDocument,
    knownNameMap?: Map<string, string>
  ): Array<string> {
    const out: Array<string> = [];
    const diff = resolution.expansionDiff;

    if (diff.modeExpanded) {
      if (resolution.mode === SplitTunnelMode.ALL_APPS) {
        out.push('管理范围扩大为「全机应用（手机上全部应用）」：原本直接上网的其他 App 也会交给分流规则处理。');
      } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
        const userBlocked: Array<string> = SplitPlainLanguagePresenter.filterUserBlockedApps(resolution.blockedApplications);
        if (userBlocked.length > 0) {
          const exNames: string = SplitPlainLanguagePresenter.formatAppNameList(
            userBlocked,
            allApps,
            knownNameMap
          );
          out.push(`管理范围扩大为「绕过名单（排除 ${exNames}）」：除 ${exNames} 外，手机上其他 App 都会交给分流规则处理。`);
        } else {
          out.push('管理范围扩大为「绕过名单（暂未排除应用）」：手机上其他 App 都会交给分流规则处理。');
        }
      }
    }

    if (diff.addedTrustedApps.length > 0) {
      const addedNames: string = SplitPlainLanguagePresenter.formatAppNameList(
        diff.addedTrustedApps,
        allApps,
        knownNameMap
      );
      out.push(`新增使用 VPN 的应用：${addedNames}（这些应用联网将按分流规则处理）。`);
    }

    if (diff.removedBlockedApps.length > 0) {
      const removedNames: string = SplitPlainLanguagePresenter.formatAppNameList(
        diff.removedBlockedApps,
        allApps,
        knownNameMap
      );
      out.push(`不再排除以下应用：${removedNames}（它们将重新交给分流规则处理）。`);
    }

    if (diff.routingExpanded) {
      if (resolution.routingPolicy === 'global_proxy') {
        out.push(
          resolution.mode === SplitTunnelMode.ALLOW_LIST
            ? '联网方式扩大为「所选应用都走 VPN」：所选应用里原本直接打开的国内网站也会改走 VPN。'
            : '联网方式扩大为「全部走 VPN」：所管应用里原本直接打开的国内网站也会改走 VPN。'
        );
      } else if (resolution.routingPolicy === 'overseas_proxy') {
        out.push('联网方式扩大为「自动选择」：未命中直连规则的海外网站会改走 VPN。');
      }
    }

    if (diff.addedServiceIds.length > 0) {
      const svcTitles: Array<string> = [];
      for (let i = 0; i < diff.addedServiceIds.length && svcTitles.length < 3; i++) {
        const title: string = SplitPlainLanguagePresenter.resolveServiceTitle(diff.addedServiceIds[i], serviceGroupsDoc);
        if (svcTitles.indexOf(title) < 0) {
          svcTitles.push(title);
        }
      }
      const svcLabel: string = diff.addedServiceIds.length <= 3
        ? svcTitles.join('、')
        : `${svcTitles.join('、')} 等 ${diff.addedServiceIds.length} 项网站`;
      out.push(`新增指定网站用 VPN：${svcLabel}（仅影响浏览器里访问这些网站，不影响独立 App）。`);
    }

    if (diff.addedProxyDomains.length > 0) {
      out.push(`新增 ${diff.addedProxyDomains.length} 个手动指定用 VPN 的网站。`);
    }

    if (diff.removedDirectDomains.length > 0) {
      out.push(`移除了 ${diff.removedDirectDomains.length} 个手动直连网站，它们将改按默认规则联网。`);
    }

    if (out.length === 0 && resolution.requiresScopeConfirmation) {
      const plain: PlainSplitSummary = SplitPlainLanguagePresenter.buildPlainSummary(
        resolution,
        false,
        false,
        allApps,
        knownNameMap
      );
      out.push(`范围已调整为：${plain.explanation}`);
    }
    return out;
  }

  private static formatNodeAssignmentsSummary(resolution: EffectiveSplitResolution | null): string {
    if (resolution === null || resolution.serviceNodeBindings === undefined || resolution.serviceNodeBindings.length === 0) {
      return '';
    }
    const seenApps: Set<string> = new Set<string>();
    const pairs: Array<string> = [];
    const list: Array<AppServiceNodeBinding> = resolution.serviceNodeBindings;
    for (let i = 0; i < list.length; i++) {
      const b: AppServiceNodeBinding = list[i];
      if (seenApps.has(b.stableId)) {
        continue;
      }
      seenApps.add(b.stableId);
      pairs.push(`${b.appName} → ${b.profileName}`);
    }
    if (pairs.length === 0) {
      return '';
    }
    if (pairs.length <= 3) {
      return `专用节点：${pairs.join('、')}。`;
    }
    return `专用节点：${pairs[0]}、${pairs[1]} 等 ${pairs.length} 项。`;
  }

  /**
   * Builds the plain-language "原状态 vs 改后影响" comparison when editing split rules while connected.
   */
  public static buildPendingChangePreview(
    scopeSync: ScopeSyncStatus,
    draftResolution: EffectiveSplitResolution,
    appliedResolution: EffectiveSplitResolution | null,
    allApps: Array<SplitAppItem> = [],
    serviceGroupsDoc?: ServiceGroupsDocument,
    knownNameMap?: Map<string, string>
  ): PendingChangePreview {
    if (!scopeSync.isSessionActive || !scopeSync.hasPendingChanges) {
      return {
        hasPendingChanges: false,
        previousStateLine: '',
        nextImpactLine: '',
        diffBullets: [],
        canReconnectApply: false,
        canRevertDraft: false
      };
    }

    let previousLine: string = '';
    if (appliedResolution !== null) {
      previousLine = SplitPlainLanguagePresenter.buildPlainSummary(
        appliedResolution,
        true,
        true,
        allApps,
        knownNameMap
      ).explanation;
    } else {
      previousLine = SplitPlainLanguagePresenter.sanitizeLegacySummary(scopeSync.activeSummaryText);
    }
    const prevNodeNote: string = SplitPlainLanguagePresenter.formatNodeAssignmentsSummary(appliedResolution);
    if (prevNodeNote.length > 0) {
      previousLine = `${previousLine} ${prevNodeNote}`;
    }

    const draftPlain: PlainSplitSummary = SplitPlainLanguagePresenter.buildPlainSummary(
      draftResolution,
      false,
      false,
      allApps,
      knownNameMap
    );
    const nextNodeNote: string = SplitPlainLanguagePresenter.formatNodeAssignmentsSummary(draftResolution);
    const nextImpactLine: string = nextNodeNote.length > 0
      ? `${draftPlain.explanation} ${nextNodeNote}`
      : draftPlain.explanation;

    const diffBullets: Array<string> = draftResolution.requiresScopeConfirmation
      ? SplitPlainLanguagePresenter.buildPlainExpansionImpactLines(
        draftResolution,
        allApps,
        serviceGroupsDoc,
        knownNameMap
      )
      : [];

    return {
      hasPendingChanges: true,
      previousStateLine: previousLine,
      nextImpactLine: nextImpactLine,
      diffBullets: diffBullets,
      canReconnectApply: scopeSync.canReconnectApply,
      canRevertDraft: scopeSync.canRevertDraft
    };
  }

  /**
   * Cleans any persisted legacy active summary strings if an older session snapshot lacked plain wording.
   */
  public static sanitizeLegacySummary(raw: string): string {
    const trimmed: string = raw.trim();
    if (trimmed.length === 0) {
      return '正在按当前已连接的设置运行。';
    }
    let cleaned: string = trimmed
      .replace(/全量接管/g, '手机上全部应用')
      .replace(/接管/g, '管理')
      .replace(/例外/g, '单独设置')
      .replace(/两层/g, '')
      .replace(/兜底/g, '默认')
      .replace(/指纹/g, '标识')
      .replace(/回执/g, '确认')
      .replace(/协议栈/g, '网络核心')
      .replace(/bundleName/g, '应用标识')
      .replace(/API/g, '系统');
    return cleaned;
  }

  /**
   * Produces the 4 plain-language scope choices for the "选择哪些应用使用 VPN" selector.
   */
  public static buildScopeModeOptions(resolution: EffectiveSplitResolution): Array<PlainScopeModeOption> {
    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);
    const selectedCount: number = resolution.trustedApplications.length;
    const bypassedCount: number = SplitPlainLanguagePresenter.filterUserBlockedApps(resolution.blockedApplications).length;

    return [
      {
        mode: SplitTunnelMode.ALLOW_LIST,
        presetKey: 'browser_default',
        title: '只管华为浏览器（默认，推荐）',
        subtitle: '只管华为浏览器里的网页，按网站自动选择直连或 VPN；微信、银行等其他 App 照常直接上网。',
        selected: isBrowserOnly
      },
      {
        mode: SplitTunnelMode.ALLOW_LIST,
        presetKey: 'allow_list',
        title: '只管选中的应用',
        subtitle: selectedCount > 0
          ? `目前选中 ${selectedCount} 个应用，未选中的其他 App 照常直接上网。`
          : '只让你勾选的应用走分流规则，其余 App 照常直接上网。',
        selected: resolution.mode === SplitTunnelMode.ALLOW_LIST && !isBrowserOnly
      },
      {
        mode: SplitTunnelMode.BYPASS_LIST,
        presetKey: 'bypass_list',
        title: '绕过名单（除排除应用外都走分流）',
        subtitle: bypassedCount > 0
          ? `已排除 ${bypassedCount} 个应用直接上网，手机上其余应用按分流规则处理。`
          : '先选出不用 VPN 的应用，手机上其余应用都会交给分流规则处理（需确认）。',
        selected: resolution.mode === SplitTunnelMode.BYPASS_LIST
      },
      {
        mode: SplitTunnelMode.ALL_APPS,
        presetKey: 'all_apps',
        title: '全机应用（手机上全部应用）',
        subtitle: '除本应用外，手机上所有第三方 App 都会交给分流规则处理（需确认）。',
        selected: resolution.mode === SplitTunnelMode.ALL_APPS
      }
    ];
  }

  private static describeScopeAndPolicyPlain(
    mode: SplitTunnelMode,
    bundles: Array<string>,
    routingPolicy: RoutingFallbackPolicy,
    allApps: Array<SplitAppItem>,
    knownNameMap?: Map<string, string>
  ): string {
    const userBundles: Array<string> = mode === SplitTunnelMode.BYPASS_LIST
      ? SplitPlainLanguagePresenter.filterUserBlockedApps(bundles)
      : bundles;
    let scopePart: string = '全机应用（手机上全部应用）';
    if (mode === SplitTunnelMode.ALLOW_LIST) {
      scopePart = `只管 ${SplitPlainLanguagePresenter.formatAppNameList(userBundles, allApps, knownNameMap)}`;
    } else if (mode === SplitTunnelMode.BYPASS_LIST) {
      scopePart = userBundles.length > 0
        ? `绕过名单（排除 ${SplitPlainLanguagePresenter.formatAppNameList(userBundles, allApps, knownNameMap)}）`
        : '绕过名单（暂未排除应用）';
    }
    const policyPart: string = routingPolicy === 'global_proxy'
      ? (mode === SplitTunnelMode.ALLOW_LIST ? '所选应用都走 VPN' : '全部走 VPN')
      : (routingPolicy === 'designated_only'
        ? '只让指定网站用 VPN'
        : '按网站自动选择直连或 VPN');
    return `${scopePart} · ${policyPart}`;
  }

  private static sameNormalizedBundleList(a: Array<string>, b: Array<string>): boolean {
    const cleanA: Array<string> = SplitPlainLanguagePresenter.filterUserBlockedApps(a).slice().sort();
    const cleanB: Array<string> = SplitPlainLanguagePresenter.filterUserBlockedApps(b).slice().sort();
    if (cleanA.length !== cleanB.length) {
      return false;
    }
    for (let i = 0; i < cleanA.length; i++) {
      if (cleanA[i] !== cleanB[i]) {
        return false;
      }
    }
    return true;
  }

  /**
   * Bug 3 fix: Clearly separates "仅移除该应用的单独设置" from "恢复之前的整体上网方式",
   * showing a plain-language preview of current vs prior mode and requiring explicit user confirmation.
   */
  public static buildPreSafePlanRestorePreview(
    preSafePlan: PreSafePlanScopeSnapshot | null,
    currentResolution: EffectiveSplitResolution,
    allApps: Array<SplitAppItem> = [],
    knownNameMap?: Map<string, string>
  ): PreSafePlanRestorePreview {
    if (preSafePlan === null) {
      return {
        available: false,
        reasonAppStableId: '',
        reasonAppName: '',
        currentModeLine: '',
        previousModeLine: '',
        differenceSummary: '',
        impactNote: '',
        requiresScopeConfirmationHint: false
      };
    }

    const currentBundles: Array<string> = currentResolution.mode === SplitTunnelMode.ALLOW_LIST
      ? currentResolution.trustedApplications
      : (currentResolution.mode === SplitTunnelMode.BYPASS_LIST
        ? SplitPlainLanguagePresenter.filterUserBlockedApps(currentResolution.blockedApplications)
        : []);
    const sameMode: boolean = preSafePlan.mode === currentResolution.mode &&
      preSafePlan.routingPolicy === currentResolution.routingPolicy &&
      SplitPlainLanguagePresenter.sameNormalizedBundleList(preSafePlan.selectedBundles, currentBundles);
    if (sameMode) {
      return {
        available: false,
        reasonAppStableId: preSafePlan.reasonAppStableId,
        reasonAppName: preSafePlan.reasonAppName,
        currentModeLine: '',
        previousModeLine: '',
        differenceSummary: '',
        impactNote: '',
        requiresScopeConfirmationHint: false
      };
    }

    const reasonName: string = preSafePlan.reasonAppName.trim().length > 0 ? preSafePlan.reasonAppName.trim() : '指定应用';
    const currentDesc: string = SplitPlainLanguagePresenter.describeScopeAndPolicyPlain(
      currentResolution.mode,
      currentBundles,
      currentResolution.routingPolicy,
      allApps,
      knownNameMap
    );
    const prevDesc: string = SplitPlainLanguagePresenter.describeScopeAndPolicyPlain(
      preSafePlan.mode,
      preSafePlan.selectedBundles,
      preSafePlan.routingPolicy,
      allApps,
      knownNameMap
    );
    const prevIsBrowserDefault: boolean = preSafePlan.mode === SplitTunnelMode.ALLOW_LIST &&
      preSafePlan.selectedBundles.length === 1 &&
      preSafePlan.selectedBundles[0] === CONSERVATIVE_BROWSER_BUNDLE &&
      preSafePlan.routingPolicy === 'overseas_proxy';

    return {
      available: true,
      reasonAppStableId: preSafePlan.reasonAppStableId,
      reasonAppName: reasonName,
      currentModeLine: `当前整体上网方式：${currentDesc}`,
      previousModeLine: `之前的整体上网方式：${prevDesc}`,
      differenceSummary: `「移除单独设置」只会清除对 ${reasonName} 的单项记录，不会静默改动当前的整体上网方式；如果想把整体范围和联网方式也一起恢复，请先核对下方变化再确认。`,
      impactNote: prevIsBrowserDefault
        ? '恢复后将回到「只管华为浏览器 · 自动选择（国内网站直接打开，其他网站用 VPN）」，其余 App 照常直接上网。'
        : `恢复后将切回「${prevDesc}」，牵涉管理范围变化时仍需你确认，也可以随时取消保持现状。`,
      requiresScopeConfirmationHint: !prevIsBrowserDefault
    };
  }

  /**
   * Evaluates the EXACT 3 plain-language choices ("自动选择（推荐）", "总是用 VPN", "不用 VPN")
   * and concrete 1-line effect for a single app selected via search or quick picks.
   *
   * Honesty & capability gating rules (including Bugs 1-5 fixes):
   * - ONLY options that can genuinely take effect under the current identity, scope & routing policy have `enabled: true`.
   * - Website-only rules check BOTH browser inclusion (including BYPASS_LIST exclusion, Bug 1) AND
   *   higher-priority manual direct domains (`userDirectDomains`, Bug 2).
   * - Under `designated_only` with zero selected sites, verified apps (e.g. 华为浏览器) NEVER claim `总是用 VPN` is effective (Bug 5).
   * - Verified domestic apps (e.g. QQ) under CN-direct mode detect conflict honestly and present a concrete,
   *   user-confirmed safe plan without silently expanding to all apps; when returning to auto after a safe plan,
   *   explicitly distinguish removing the single-app rule vs restoring prior overall mode (Bug 3).
   */
  public static evaluateAppOptionPlan(
    item: AppSearchResultItem,
    currentPolicy: AppExceptionPolicy,
    resolution: EffectiveSplitResolution,
    allApps: Array<SplitAppItem> = [],
    serviceGroupsDoc?: ServiceGroupsDocument,
    preSafePlan?: PreSafePlanScopeSnapshot | null,
    assignedProfileId: string = '',
    assignedProfileName: string = ''
  ): AppPlainOptionPlan {
    const appName: string = item.candidate.name;
    const isVerified: boolean = item.effectiveIdentityStatus === 'device_verified' &&
      item.effectiveBundleName.length > 0;
    const verifiedBundle: string = isVerified ? item.effectiveBundleName : '';
    const hasWebRules: boolean = item.candidate.linkedServiceIds.length > 0;
    const carriers: CapturedWebCarrierSummary = SplitPlainLanguagePresenter.resolveCapturedWebCarriers(resolution);
    const hasWebCarrier: boolean = carriers.hasAnyWebCarrier;
    const isBrowserManaged: boolean = carriers.hasBrowser;
    const isContainerOnlyWebScope: boolean = resolution.mode === SplitTunnelMode.ALLOW_LIST &&
      !carriers.hasBrowser &&
      carriers.hasContainerHost;
    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);
    const isHuaweiBrowserEntry: boolean = verifiedBundle === CONSERVATIVE_BROWSER_BUNDLE;
    const activeServiceDoc: ServiceGroupsDocument = serviceGroupsDoc !== undefined
      ? serviceGroupsDoc
      : SmartRoutingRules.createBuiltinServiceGroups();
    const cleanAssignedPid: string = currentPolicy === 'force_vpn' ? assignedProfileId.trim() : '';
    const cleanAssignedName: string = currentPolicy === 'force_vpn'
      ? (assignedProfileName.trim().length > 0 ? assignedProfileName.trim() : cleanAssignedPid)
      : '';

    const noSafePlan: PlainConflictSafePlan = {
      available: false,
      actionKind: 'none',
      title: '',
      impactPreview: '',
      buttonLabel: ''
    };

    const hasReference: boolean = item.candidate.referenceBundleName !== undefined;
    const isSharedContainerEntry: boolean = item.candidate.variantType === 'shared_container';
    // CASE 1: Unverified native app or shared container WITHOUT linked website rules
    if (!isVerified && !hasWebRules) {
      const outsideCurrentScope: boolean = resolution.mode === SplitTunnelMode.ALLOW_LIST;
      const autoEffect: string = isSharedContainerEntry
        ? '保留原范围，不会默认把整个兼容容器纳入 VPN。'
        : (outsideCurrentScope
          ? (isBrowserOnly
            ? `不单独限制。目前只管华为浏览器，${appName} 已经照常直接上网。`
            : `不单独限制。目前未将 ${appName} 加入管理列表，它会照常直接上网。`)
          : '跟随当前默认分流规则自动联网。');

      const directEffect: string = outsideCurrentScope
        ? `暂时无法识别这个应用，设置还没生效；不过目前本来就没管 ${appName}，它已经照常直接上网。`
        : `暂时无法识别这个应用，设置还没生效，暂时无法单独让 ${appName} 不用 VPN。`;

      const nextStep: string = isSharedContainerEntry
        ? '兼容或共享容器内包含多个应用，默认未纳入整个容器；如需访问特定海外网站，可优先使用对应网站规则。'
        : (outsideCurrentScope
          ? (isBrowserOnly
            ? `目前默认只管华为浏览器，${appName}本来就照常直接上网，无需额外操作；若想让${appName}单独走 VPN，需等应用身份核实后再设置。`
            : `目前${appName}不在所选列表内，已经直接上网；若想单独控制它，需等应用身份核实后再设置。`)
          : `如果希望${appName}一定不用 VPN，可以在上方「选择哪些应用使用 VPN」中改为「只管华为浏览器」或「只管选中的应用」。`);

      return {
        stableId: item.candidate.stableId,
        appName: appName,
        currentPolicy: currentPolicy,
        scopeKindBadge: isSharedContainerEntry
          ? '共享容器（影响多个应用）'
          : (hasReference ? '标识已核对' : '暂无法识别'),
        statusNotice: isSharedContainerEntry
          ? '这是共享或兼容容器，纳入或排除会同时影响容器内多个应用；暂时无法识别这个应用，设置还没生效'
          : (hasReference
            ? '已收录核对过的应用标识，系统暂未查到本机安装状态。启用标识不会更改分流范围。'
            : '暂时无法识别这个应用，设置还没生效'),
        feasibleNextStep: hasReference
          ? (currentPolicy === 'auto' ? '可先检测本机是否安装，或先使用已核对的标识，再选择联网方式。' : '请先改回自动，避免激活旧规则。')
          : nextStep,
        isWebsiteRuleOnly: false,
        isIdentityVerified: false,
        hasConflict: false,
        conflictingDomainsText: '',
        remainingProxyDomainsText: '',
        options: [
          {
            policy: 'auto',
            label: '自动选择（推荐）',
            effectLine: hasReference ? '不设置单独规则，保留原有范围。' : autoEffect,
            enabled: true,
            selected: currentPolicy === 'auto'
          },
          {
            policy: 'force_vpn',
            label: '总是用 VPN',
            effectLine: hasReference ? '请先使用已核对的标识。' : `暂时无法识别这个应用，设置还没生效，不会假装 ${appName} 已走 VPN。`,
            enabled: false,
            selected: currentPolicy === 'force_vpn'
          },
          {
            policy: 'force_direct',
            label: '不用 VPN',
            effectLine: hasReference ? '请先使用已核对的标识。' : directEffect,
            enabled: false,
            selected: currentPolicy === 'force_direct'
          }
        ],
        safePlan: noSafePlan,
        safePlans: [],
        canSelectTargetNode: false,
        targetProfileId: '',
        targetProfileName: '',
        nodeAssignmentNote: ''
      };
    }

    // CASE 2: Unverified native app WITH verified website rules (e.g. WhatsApp, LinkedIn, Google Photos, ChatGPT, Facebook, X)
    if (!isVerified && hasWebRules) {
      const overrideAnalysis: ServiceDirectOverrideAnalysis = SmartRoutingRules.analyzeServiceDirectOverrides(
        activeServiceDoc,
        item.candidate.linkedServiceIds,
        resolution.userDirectDomains,
        resolution.userDirectExactDomains ?? []
      );
      const conflictText: string = overrideAnalysis.conflictingDirectDomains.join('、');
      const remainingText: string = overrideAnalysis.remainingProxyDomains.slice(0, 3).join('、');
      const hasDirectOverride: boolean = hasWebCarrier && overrideAnalysis.overrideSeverity !== 'none';
      const isFullOverride: boolean = hasWebCarrier && overrideAnalysis.overrideSeverity === 'full';
      const isPartialOverride: boolean = hasWebCarrier && overrideAnalysis.overrideSeverity === 'partial';
      const isAllAppsMode: boolean = resolution.mode === SplitTunnelMode.ALL_APPS;
      const isBypassMode: boolean = resolution.mode === SplitTunnelMode.BYPASS_LIST;
      const hasExcludedBrowsersInBypass: boolean = isBypassMode && carriers.excludedBrowserBundles.length > 0;
      const excludedBrowserNamesText: string = carriers.excludedBrowserNames !== undefined &&
        carriers.excludedBrowserNames.length > 0
        ? carriers.excludedBrowserNames.join('、')
        : '华为浏览器';
      const nodePhrase: string = cleanAssignedName.length > 0
        ? `，将通过「${cleanAssignedName}」联网`
        : '';
      const containerNamesText: string = carriers.capturedContainerNames.join('、');
      const browserNamesText: string = carriers.capturedBrowserNames.join('、');
      const mixedCarrierNamesText: string = carriers.capturedBrowserNames.concat(carriers.capturedContainerNames).join('、');
      const remainingCarriersShort: string = carriers.capturedBrowserNames
        .concat(carriers.capturedContainerNames)
        .slice(0, 4)
        .join('、');
      const hasManualProxyRules: boolean = resolution.userProxyDomains.length > 0 ||
        (resolution.userProxyExactDomains !== undefined && resolution.userProxyExactDomains.length > 0);

      let webScopeEffect: string = '';
      if (!hasWebCarrier) {
        webScopeEffect = isBypassMode
          ? `当前排除名单已把所有已收录浏览器和兼容容器排除在外，${appName} 网站规则暂无法生效；请先移出需要使用的浏览器或兼容容器。`
          : `当前范围未包含浏览器或兼容容器，所以网站规则暂时不会生效；请先在上方选择浏览器或兼容容器。`;
      } else if (isFullOverride) {
        webScopeEffect = isContainerOnlyWebScope
          ? `这条设置被已有规则覆盖：手动直连的 ${conflictText} 优先级更高，「${containerNamesText}」里的 ${appName} 相关网站仍会直接打开。`
          : `这条设置被已有规则覆盖：手动直连的 ${conflictText} 优先级更高，浏览器里的 ${appName} 网站仍会直接打开。`;
      } else if (isPartialOverride) {
        webScopeEffect = isContainerOnlyWebScope
          ? `只有部分网站使用 VPN：手动直连的 ${conflictText} 仍会直接打开，其余（如 ${remainingText}）才在「${containerNamesText}」里走 VPN${nodePhrase}，不影响其他普通应用。`
          : `只有部分网站使用 VPN：手动直连的 ${conflictText} 仍会直接打开，其余（如 ${remainingText}）才在未排除的浏览器里走 VPN${nodePhrase}，不影响 ${appName} 应用。`;
      } else if (isContainerOnlyWebScope) {
        webScopeEffect = `只影响已选容器「${containerNamesText}」里的 ${appName} 网站与相关连接${nodePhrase}，不影响其他普通应用（容器内部分独立进程可能不覆盖）。`;
      } else if (isBrowserOnly) {
        webScopeEffect = `只影响浏览器里的 ${appName} 网站${nodePhrase}，不影响 ${appName} 应用。`;
      } else if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
        webScopeEffect = carriers.hasContainerHost
          ? `只影响已选应用（${mixedCarrierNamesText}）里的 ${appName} 网站与相关连接${nodePhrase}，不影响未选中的其他应用。`
          : `只影响已选浏览器（${browserNamesText}）里的 ${appName} 网站${nodePhrase}，不影响独立的 ${appName} 应用。`;
      } else if (isBypassMode) {
        webScopeEffect = hasExcludedBrowsersInBypass
          ? `除已排除应用（含${excludedBrowserNamesText}）外的其余应用走 VPN：在未排除的浏览器或容器（如 ${remainingCarriersShort}）里打开 ${appName} 网站会按规则走 VPN${nodePhrase}；已排除应用不会走 VPN。`
          : `除已排除应用外的其余应用按规则走 VPN：未排除的浏览器、容器及相关连接访问 ${appName} 对应域名时会按规则走 VPN${nodePhrase}；已排除应用仍直接上网。`;
      } else {
        webScopeEffect = `手机已开启全部 App 用 VPN：${appName} App 与网页里的对应连接都会按规则走 VPN${nodePhrase}（由全 App 隧道统一按规则分流）。`;
      }

      const webSafePlans: Array<PlainConflictSafePlan> = [];
      if (!hasWebCarrier || (hasExcludedBrowsersInBypass && !carriers.hasDefaultBrowser)) {
        webSafePlans.push({
          available: true,
          actionKind: 'include_browser_for_web',
          title: isBypassMode ? '将华为浏览器移出排除名单' : '先将华为浏览器加入管理范围',
          impactPreview: isBypassMode
            ? `将华为浏览器移出排除名单并启用规则后，华为浏览器与其他未排除浏览器/容器里的 ${appName} 网站都会按规则走 VPN（移出排除会扩大范围，需你确认）。`
            : `加入华为浏览器并启用规则后，只影响浏览器里的 ${appName} 网站，不影响独立的 ${appName} 应用（如扩大范围需你确认）。`,
          buttonLabel: isBypassMode
            ? `移出华为浏览器排除并启用 ${appName} 网站规则`
            : `加入华为浏览器并启用 ${appName} 网站规则`
        });
      }
      if (hasDirectOverride) {
        webSafePlans.push({
          available: true,
          actionKind: 'remove_conflicting_direct_domains',
          title: isFullOverride ? '移除覆盖该设置的手动直连网站' : '移除冲突的手动直连网站',
          impactPreview: `将移除手动直连网站：${conflictText}。移除后对应范围内的全部 ${appName} 网站都会改走 VPN（此变更会扩大范围并需你确认；也可保留原手动直连不改动）。`,
          buttonLabel: `确认移除冲突直连（${conflictText}）`
        });
      }
      if (resolution.mode === SplitTunnelMode.ALLOW_LIST && hasWebCarrier && !isContainerOnlyWebScope && !isFullOverride) {
        webSafePlans.push({
          available: true,
          actionKind: 'expand_to_all_apps_smart',
          title: `开启全部 App 用 VPN（让 ${appName} App 也走 VPN）`,
          impactPreview: `切换为「手机上全部 App + 智能分流（国内直连、海外 App 走 VPN）」并启用 ${appName} 规则。手机上已安装的 App（含兼容容器里的海外 App）都会进入 VPN 并按智能规则分流；局域网与手动直连保持直连，取消可还原原范围。`,
          buttonLabel: '开启全部 App 用 VPN（需确认）'
        });
      }

      let statusNotice: string = '';
      let feasibleNextStep: string = '';
      if (!hasWebCarrier) {
        statusNotice = isBypassMode
          ? `暂无法单独核实 ${appName} 的鸿蒙标识，且当前排除名单已把所有已收录浏览器和兼容容器排除在外，对应规则暂无法生效。`
          : `暂无法单独核实 ${appName} 的鸿蒙标识，且当前未管理浏览器或兼容容器，对应规则暂无法生效。`;
        feasibleNextStep = isBypassMode
          ? '请先在上方将常用的浏览器（如华为浏览器、夸克、QQ浏览器）或兼容容器移出排除名单，再启用网站规则。'
          : '请先在上方「选择应用」中勾选一个浏览器（如华为浏览器、夸克、QQ浏览器）或兼容容器（出境易、卓易通），无需切换到全部应用。';
      } else if (isFullOverride) {
        statusNotice = isContainerOnlyWebScope
          ? `这条设置被已有规则覆盖：你手动设为直接打开的 ${conflictText} 优先级更高，「${containerNamesText}」里的 ${appName} 网站仍会直接打开。`
          : `这条设置被已有规则覆盖：你手动设为直接打开的 ${conflictText} 优先级更高，浏览器里的 ${appName} 网站仍会直接打开。`;
        feasibleNextStep = '可保留现有手动直连规则，或点下方查看并确认移除冲突的手动直连网站。';
      } else if (isPartialOverride) {
        statusNotice = `只有部分网站使用 VPN：你手动设为直接打开的 ${conflictText} 优先级更高，对应网站仍会直接打开，其余（如 ${remainingText}）才走 VPN。`;
        feasibleNextStep = '可保留现有手动直连规则，或点下方确认移除冲突的手动直连网站让全部对应网站走 VPN。';
      } else if (isContainerOnlyWebScope) {
        statusNotice = `当前只管理「${containerNamesText}」：可在该容器范围内直接为 ${appName} 启用规则或指定专用节点，不影响其他普通应用。`;
        feasibleNextStep = `可直接选「总是用 VPN」或为 ${appName} 指定专用节点；容器内部分独立进程可能不覆盖。`;
      } else if (isBypassMode) {
        statusNotice = hasExcludedBrowsersInBypass
          ? `当前为「排除所选应用」模式，已排除${excludedBrowserNamesText}（其中的 ${appName} 网站不会走 VPN），但其余未排除的浏览器与兼容容器（如 ${remainingCarriersShort}）仍纳入规则。`
          : `当前为「排除所选应用」模式：除已排除应用外的其余应用进入隧道后，访问 ${appName} 相关域名将按规则与专用节点设置走 VPN，已排除应用直接上网。`;
        feasibleNextStep = hasExcludedBrowsersInBypass && !carriers.hasDefaultBrowser
          ? `若使用未排除的浏览器或容器，可直接选「总是用 VPN」或指定专用节点；若使用华为浏览器，可点下方将其移出排除名单。`
          : `可直接选择「总是用 VPN」或为 ${appName} 指定专用节点（如美国、新加坡节点）。`;
      } else if (isAllAppsMode) {
        statusNotice = `已开启全部 App 用 VPN：手机上的 ${appName} App 与浏览器流量进入隧道后，将按智能规则与专用节点设置走 VPN。`;
        feasibleNextStep = `可直接选择「总是用 VPN」或为 ${appName} 指定专用节点（如美国、新加坡节点）。`;
      } else {
        const currentCarrierDesc: string = carriers.hasContainerHost
          ? mixedCarrierNamesText
          : browserNamesText;
        statusNotice = `当前只管理「${currentCarrierDesc}」，尚未管理手机上的独立 ${appName} App；点下方「开启全部 App 用 VPN」即可让所有 App 走 VPN。`;
        feasibleNextStep = `如需让手机上的 ${appName} App 走 VPN，请点下方「开启全部 App 用 VPN（需确认）」；若只想在已选范围内访问，可直接选「总是用 VPN」。`;
      }

      const scopeKindBadge: string = isFullOverride
        ? '被已有规则覆盖'
        : (isPartialOverride
          ? '仅部分网站走 VPN'
          : (isContainerOnlyWebScope
            ? `容器内规则（${containerNamesText}）`
            : (isBypassMode
              ? (hasExcludedBrowsersInBypass ? '部分载体生效（排除模式）' : '规则（除已排除应用外）')
              : (isAllAppsMode ? 'App 规则（全 App 走 VPN）' : '仅浏览器网站'))));

      const baseNodeNote: string = hasWebCarrier && !isFullOverride
        ? (isContainerOnlyWebScope
          ? `可在已选容器「${containerNamesText}」范围内为 ${appName} 对应域名单独指定节点；未指定时默认跟随当前主节点。`
          : (hasExcludedBrowsersInBypass
            ? `可在未排除的浏览器或容器（如 ${remainingCarriersShort}）中为 ${appName} 指定专用节点（已排除的${excludedBrowserNamesText}不会走 VPN）；未指定时跟随主节点。`
            : `可为 ${appName} 对应网站与域名单独指定节点（例如领英选美国节点、Google 相册选新加坡节点）；未指定时默认跟随当前主节点。`))
        : '';
      const precedenceSuffix: string = baseNodeNote.length > 0 && hasManualProxyRules
        ? '注意：手动直连与手动代理网站优先于此处专用节点（手动代理网站会走当前主节点）。'
        : '';

      return {
        stableId: item.candidate.stableId,
        appName: appName,
        currentPolicy: currentPolicy,
        scopeKindBadge: scopeKindBadge,
        statusNotice: statusNotice,
        feasibleNextStep: feasibleNextStep,
        isWebsiteRuleOnly: true,
        isIdentityVerified: false,
        hasConflict: !hasWebCarrier || hasDirectOverride || hasExcludedBrowsersInBypass,
        conflictingDomainsText: conflictText,
        remainingProxyDomainsText: remainingText,
        options: [
          {
            policy: 'auto',
            label: '自动选择（推荐）',
            effectLine: isContainerOnlyWebScope
              ? `跟随默认分流规则，不单独固定「${containerNamesText}」里的 ${appName} 规则。`
              : `跟随默认分流规则，不单独固定浏览器里的 ${appName} 网站。`,
            enabled: true,
            selected: currentPolicy === 'auto'
          },
          {
            policy: 'force_vpn',
            label: '总是用 VPN',
            effectLine: webScopeEffect,
            enabled: hasWebCarrier && !isFullOverride,
            selected: currentPolicy === 'force_vpn'
          },
          {
            policy: 'force_direct',
            label: '不用 VPN',
            effectLine: `暂时无法识别这个应用，设置还没生效（仅支持设置 ${appName} 网站规则，不能单独让整款应用不用 VPN）。`,
            enabled: false,
            selected: currentPolicy === 'force_direct'
          }
        ],
        safePlan: webSafePlans.length > 0 ? webSafePlans[0] : noSafePlan,
        safePlans: webSafePlans,
        canSelectTargetNode: hasWebCarrier && !isFullOverride,
        targetProfileId: cleanAssignedPid,
        targetProfileName: cleanAssignedName,
        nodeAssignmentNote: precedenceSuffix.length > 0 ? `${baseNodeNote}${precedenceSuffix}` : baseNodeNote
      };
    }

    // CASE 3: Verified native app (e.g. 华为浏览器, canOpenLink-detected native apps, or opted-in reference QQ / 微信)
    const isDeviceDetected: boolean = item.effectiveIdentitySourceZh.indexOf('检测到') >= 0;
    const isAlreadyInAllowList: boolean = resolution.mode === SplitTunnelMode.ALLOW_LIST &&
      resolution.trustedApplications.indexOf(verifiedBundle) >= 0;
    const cnOverlapConflict: boolean = item.candidate.hasCnOverlapRisk && resolution.routingPolicy !== 'global_proxy';
    const allAppsDirectConflict: boolean = resolution.mode === SplitTunnelMode.ALL_APPS;
    const isSoleAllowedApp: boolean = resolution.mode === SplitTunnelMode.ALLOW_LIST &&
      resolution.trustedApplications.length === 1 &&
      resolution.trustedApplications[0] === verifiedBundle;
    const totalDesignatedTargets: number = resolution.effectiveServiceIds.length +
      resolution.userProxyDomains.length +
      (resolution.userProxyExactDomains !== undefined ? resolution.userProxyExactDomains.length : 0);
    const designatedZeroConflict: boolean = !cnOverlapConflict &&
      resolution.routingPolicy === 'designated_only' &&
      totalDesignatedTargets === 0;
    const designatedPartialConflict: boolean = !cnOverlapConflict &&
      resolution.routingPolicy === 'designated_only' &&
      totalDesignatedTargets > 0;

    const safePlans: Array<PlainConflictSafePlan> = [];
    const statusParts: Array<string> = [];
    const nextStepParts: Array<string> = [];

    if (isDeviceDetected) {
      statusParts.push('已在本机检测到该应用，但实际流量是否经过 VPN 仍未核实。');
    } else if (hasReference) {
      statusParts.push('已选标识。本机是否已安装、实际流量是否经过 VPN 仍未核实。');
    }
    if (cnOverlapConflict) {
      statusParts.push(`${appName}可能访问国内服务器，当前「国内网站直接打开」规则无法保证全部流量走 VPN；单隧道内同一名单共用同一套智能规则，无法同时让一款应用全走 VPN 而另一款智能分流。`);
      nextStepParts.push(`若想保留华为浏览器并让 ${appName} 共同跟随智能分流，可选下方保留浏览器的方案；若需让 ${appName} 全部走 VPN，可选下方单独代理方案。`);
      safePlans.push({
        available: true,
        actionKind: 'allow_list_all_vpn',
        title: `安全方案：只让 ${appName} 等指定应用全部用 VPN`,
        impactPreview: `改为「只管选中的应用 + 全部用 VPN」（仅包含已核实的指定走 VPN 应用），${appName}将纳入规则。此方案会替换原有范围，未选应用（含浏览器）将直接联网。不会偷偷扩大到全部应用，且需你确认后生效。`,
        buttonLabel: `采用安全方案让 ${appName} 用 VPN`
      });
    }
    if (
      resolution.mode === SplitTunnelMode.ALLOW_LIST &&
      !isAlreadyInAllowList &&
      !isHuaweiBrowserEntry
    ) {
      safePlans.push({
        available: true,
        actionKind: 'add_app_follow_smart',
        title: `让 ${appName} 跟随智能分流（保留已有浏览器）`,
        impactPreview: `保留当前已选名单（如华为浏览器），新增 ${appName} 共同跟随智能分流（国内网站直接打开，其他境外网站用 VPN）。单隧道内同一名单共用同一套规则，无法保障其中一款全走 VPN 而另一款智能分流；需你确认后生效，取消可还原原范围。`,
        buttonLabel: `让 ${appName} 跟随智能分流（保留浏览器，需确认）`
      });
    }
    if (designatedZeroConflict) {
      statusParts.push(`当前是「只让指定网站用 VPN」模式且还没勾选任何网站，即使选了${appName}，所有网页仍会直接打开，设置还没生效。`);
      nextStepParts.push('可改为「自动选择（推荐）」（国内网站直接打开，其他网站用 VPN），或去高级设置勾选需要走 VPN 的网站。');
      safePlans.push({
        available: true,
        actionKind: 'switch_to_auto_select',
        title: '改为「自动选择（推荐）」',
        impactPreview: `保持当前管理应用不变，将联网方式改为「自动选择（国内网站直接打开，其他网站用 VPN）」，${appName} 里的海外网站才会真正走 VPN（如扩大范围需你确认）。`,
        buttonLabel: '切换为自动选择（推荐）'
      });
    } else if (designatedPartialConflict) {
      statusParts.push(`当前是「只让指定网站用 VPN」模式，只有已选的 ${totalDesignatedTargets} 项网站会走 VPN，${appName} 里其余网站仍会直接打开。`);
      nextStepParts.push('如果希望除国内网站外其余网站自动走 VPN，可改为「自动选择（推荐）」。');
      safePlans.push({
        available: true,
        actionKind: 'switch_to_auto_select',
        title: '改为「自动选择（推荐）」',
        impactPreview: `改为「自动选择」后，${appName} 里的国内网站直接打开，其余海外网站都会走 VPN（需你确认后生效）。`,
        buttonLabel: '切换为自动选择（推荐）'
      });
    }
    if (allAppsDirectConflict) {
      statusParts.push(`当前为「手机上全部应用」模式，需改为「排除所选应用」才能单独让${appName}不用 VPN。`);
      nextStepParts.push(`若想让${appName}不用 VPN，可点下方安全方案切换为「排除所选应用」并排除${appName}。`);
      safePlans.push({
        available: true,
        actionKind: 'bypass_list_direct',
        title: `安全方案：改为「排除所选应用」并排除 ${appName}`,
        impactPreview: `改为排除模式并排除 ${appName} 后，${appName}会直接上网不走 VPN，其余应用仍按原分流规则联网。`,
        buttonLabel: `切换为排除模式并让 ${appName} 不用 VPN`
      });
    }

    const safePlan: PlainConflictSafePlan = safePlans.length > 0 ? safePlans[0] : noSafePlan;
    let statusNotice: string = statusParts.join(' ');
    const feasibleNextStep: string = nextStepParts.join(' ');

    const forceVpnEnabled: boolean = !cnOverlapConflict && !designatedZeroConflict;
    let forceVpnEffect: string = '';
    if (cnOverlapConflict) {
      forceVpnEffect = '与当前「国内网站直接打开」冲突，无法直接生效；请查看下方安全方案。';
    } else if (designatedZeroConflict) {
      forceVpnEffect = `当前是「只让指定网站用 VPN」且未选任何网站，即使勾选 ${appName} 所有访问仍会直接打开，请先改用下方方案。`;
    } else if (designatedPartialConflict) {
      forceVpnEffect = `当前是「只让指定网站用 VPN」模式：${appName} 里只有已选的 ${totalDesignatedTargets} 项网站走 VPN，其余网站仍直接打开。`;
    } else if (isHuaweiBrowserEntry) {
      forceVpnEffect = resolution.routingPolicy === 'global_proxy'
        ? '华为浏览器纳入管理范围，其全部网页均用 VPN（不会影响其他未选 App）。'
        : '华为浏览器纳入管理范围，按「国内网站直接打开，其他网站用 VPN」联网（不会影响其他未选 App）。';
    } else {
      forceVpnEffect = resolution.routingPolicy === 'global_proxy'
        ? `${appName} 的全部联网都会改走 VPN（不会波及同厂商其他 App）。`
        : `${appName} 纳入管理范围，按当前分流规则联网（不会波及同厂商其他 App）。`;
    }

    const forceDirectEnabled: boolean = !allAppsDirectConflict && !isSoleAllowedApp;
    let forceDirectEffect: string = `${appName} 将直接上网，完全不走 VPN。`;
    if (isSoleAllowedApp) {
      forceDirectEffect = `${appName} 是当前唯一在管的应用，设为不用 VPN 后将无应用走 VPN；如需停用请回首页断开。`;
    } else if (allAppsDirectConflict) {
      forceDirectEffect = `当前为「全部应用」模式，无法直接排除 ${appName}；请用下方安全方案改为排除模式。`;
    }

    const hasDifferentPreSafePlan: boolean = preSafePlan !== undefined && preSafePlan !== null &&
      SplitPlainLanguagePresenter.buildPreSafePlanRestorePreview(preSafePlan, resolution, allApps).available;
    let autoEffect: string = isHuaweiBrowserEntry
      ? '在华为浏览器里按当前整体规则联网（不保留单独规则）。'
      : `移除对 ${appName} 的单独设置，跟随上方「选择哪些应用使用 VPN」的当前整体范围。`;
    if (hasDifferentPreSafePlan && currentPolicy !== 'auto') {
      autoEffect = `只移除对 ${appName} 的单独设置，不会静默改动当前的整体上网方式（如需恢复之前的方式，可在恢复卡片中预览并确认）。`;
    }

    // Suppress unused parameter warning cleanly while keeping signature forward-compatible
    const _appsCount: number = allApps.length;
    if (_appsCount < 0) {
      statusNotice = '';
    }

    return {
      stableId: item.candidate.stableId,
      appName: appName,
      currentPolicy: currentPolicy,
      scopeKindBadge: isHuaweiBrowserEntry
        ? '已核实浏览器'
        : (isDeviceDetected ? '本机已识别' : (hasReference ? '已选标识' : '已核实应用')),
      statusNotice: statusNotice,
      feasibleNextStep: feasibleNextStep,
      isWebsiteRuleOnly: false,
      isIdentityVerified: true,
      hasConflict: cnOverlapConflict || allAppsDirectConflict || designatedZeroConflict || designatedPartialConflict,
      conflictingDomainsText: '',
      remainingProxyDomainsText: '',
      options: [
        {
          policy: 'auto',
          label: '自动选择（推荐）',
          effectLine: autoEffect,
          enabled: true,
          selected: currentPolicy === 'auto'
        },
        {
          policy: 'force_vpn',
          label: '总是用 VPN',
          effectLine: forceVpnEffect,
          enabled: forceVpnEnabled,
          selected: currentPolicy === 'force_vpn'
        },
        {
          policy: 'force_direct',
          label: '不用 VPN',
          effectLine: forceDirectEffect,
          enabled: forceDirectEnabled,
          selected: currentPolicy === 'force_direct'
        }
      ],
      safePlan: safePlan,
      safePlans: safePlans,
      canSelectTargetNode: false,
      targetProfileId: '',
      targetProfileName: '',
      nodeAssignmentNote: isHuaweiBrowserEntry
        ? '浏览器本身默认使用当前主节点；如果想让里面的某个网站走专用节点，请直接搜索并设置该网站（如领英、Google 相册）。'
        : ''
    };
  }

  /**
   * Maps TwoLayerRouteAudit items into plain-language, jargon-free rows for the customized app list.
   *
   * Strict honesty invariants (Bugs 1, 2, 5):
   * - Never confuses saved ("下次连接生效"), pending confirmation ("待确认范围 · 还没生效"),
   *   pending reconnect ("重连后生效"), failed/recovering ("连接未成功 · 还没生效"),
   *   or unverifiable sessions with actively running ("正在生效").
   * - `isEffective` is TRUE **ONLY** when rule audit passed AND confirmed AND currently CONNECTED
   *   with verified receipt AND no pending reconnect!
   * - Never claims success when overridden by higher-priority manual direct rules (Bug 2)
   *   or when `designated_only` has zero/partial proxy coverage (Bug 5)
   *   or when BYPASS_LIST excludes Huawei Browser (Bug 1).
   */
  public static buildPlainCustomRuleRows(
    resolution: EffectiveSplitResolution,
    scopeSync: ScopeSyncStatus,
    connectionState?: ConnectionState
  ): Array<PlainCustomRuleRow> {
    const out: Array<PlainCustomRuleRow> = [];
    const items: Array<AppExceptionAuditItem> = resolution.twoLayerAudit.items;
    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);
    const effectiveConnState: ConnectionState = connectionState !== undefined
      ? connectionState
      : (scopeSync.isSessionActive ? ConnectionState.CONNECTED : ConnectionState.DISCONNECTED);
    const isFailedSession: boolean =
      effectiveConnState === ConnectionState.FAILED || effectiveConnState === ConnectionState.ACTION_REQUIRED;
    const isTransitionSession: boolean =
      effectiveConnState === ConnectionState.CONNECTING ||
      effectiveConnState === ConnectionState.RETRYING ||
      effectiveConnState === ConnectionState.DISCONNECTING;
    const isConnectedUnverified: boolean =
      effectiveConnState === ConnectionState.CONNECTED && !scopeSync.hasReceipt;

    let timingTag: string = '已选择，连接后生效';
    let liveActiveNow: boolean = false;
    let readyNextConnect: boolean = false;

    if (resolution.requiresScopeConfirmation) {
      timingTag = '待确认范围';
    } else if (isFailedSession) {
      timingTag = effectiveConnState === ConnectionState.ACTION_REQUIRED
        ? '未能确认，请重新检查'
        : '连接未成功，请重试';
    } else if (isTransitionSession) {
      timingTag = effectiveConnState === ConnectionState.DISCONNECTING ? '正在断开' : '连接中，稍后生效';
    } else if (isConnectedUnverified) {
      timingTag = '未能确认，请重新检查';
    } else if (scopeSync.isSessionActive && scopeSync.hasPendingChanges) {
      timingTag = '已修改，重连后生效';
    } else if (scopeSync.isSessionActive && scopeSync.hasReceipt && !scopeSync.hasPendingChanges) {
      timingTag = '已开启分流';
      liveActiveNow = true;
    } else {
      timingTag = '已选择，连接后生效';
      readyNextConnect = true;
    }

    for (let i = 0; i < items.length; i++) {
      const a: AppExceptionAuditItem = items[i];
      const policyLabel: string = a.policy === 'force_vpn'
        ? '总是用 VPN'
        : (a.policy === 'force_direct' ? '不用 VPN' : '自动选择（推荐）');
      const rowNodeName: string = typeof a.targetProfileName === 'string' ? a.targetProfileName.trim() : '';
      const conflictText: string = a.conflictingDirectDomains.join('、');
      const overriddenText: string = a.overriddenRuleDomains.join('、');
      const remainingText: string = a.remainingProxyDomains.join('、');
      const remainingShort: string = a.remainingProxyDomains.slice(0, 2).join('、');

      if (a.effectiveStatus === 'effective_native_and_core') {
        const isBrowserEntry: boolean = a.verifiedBundleName === CONSERVATIVE_BROWSER_BUNDLE;
        let nativeDetail: string = '';
        if (!isBrowserEntry) {
          nativeDetail = '规则目标为「' + policyLabel + '」。本机安装及实际流量尚未核实。';
        } else if (a.policy !== 'force_vpn') {
          nativeDetail = `整款 ${a.name} 应用都会直接上网，不走 VPN。`;
        } else if (resolution.routingPolicy === 'global_proxy') {
          nativeDetail = `整款 ${a.name} 应用的联网都会走 VPN。`;
        } else {
          nativeDetail = `${a.name} 已纳入管理：国内网站直接打开，其他网站用 VPN。`;
        }
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: !isBrowserEntry && liveActiveNow ? '规则已下发' : timingTag,
          isEffective: liveActiveNow,
          isReadyForNextConnect: readyNextConnect,
          isPartialEffective: false,
          isWebsiteRuleOnly: false,
          canSelectTargetNode: false,
          detailLine: nativeDetail,
          feasibleNextStep: resolution.requiresScopeConfirmation
            ? '请先确认上方范围变化，设置才会生效。'
            : (isFailedSession ? '当前连接未成功，请先排查节点或重新连接。' : ''),
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: '',
          targetProfileName: ''
        });
      } else if (a.effectiveStatus === 'effective_service_rule_shared_container') {
        const isAllAppsRow: boolean = resolution.mode === SplitTunnelMode.ALL_APPS;
        const isBypassRow: boolean = resolution.mode === SplitTunnelMode.BYPASS_LIST;
        const rowCarriers: CapturedWebCarrierSummary = SplitPlainLanguagePresenter.resolveCapturedWebCarriers(resolution);
        const nodeDetailPart: string = rowNodeName.length > 0 ? `（使用节点：${rowNodeName}）` : '';
        let webLine: string = '';
        if (isBrowserOnly) {
          webLine = `只影响浏览器里的 ${a.name} 网站${nodeDetailPart}，不影响 ${a.name} 应用。`;
        } else if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
          const allowNames: string = rowCarriers.capturedBrowserNames.concat(rowCarriers.capturedContainerNames).join('、');
          webLine = !rowCarriers.hasBrowser && rowCarriers.hasContainerHost
            ? `只影响已选容器（${rowCarriers.capturedContainerNames.join('、')}）里的 ${a.name} 对应连接${nodeDetailPart}，不影响其他普通应用。`
            : `只影响已选范围（${allowNames.length > 0 ? allowNames : '已选浏览器'}）里的 ${a.name} 网站${nodeDetailPart}，不影响独立的 ${a.name} 应用。`;
        } else if (isBypassRow) {
          webLine = `除已排除应用外的其余应用按域名规则生效${nodeDetailPart}；已排除应用直接上网，且未单独核实 ${a.name} 原生应用身份。`;
        } else {
          webLine = `按域名规则对已纳入范围的流量生效${nodeDetailPart}；未单独核实 ${a.name} 原生应用身份，不能据此认定整款原生 App 所有连接均已走 VPN。`;
        }
        const scopeBadgePrefix: string = isAllAppsRow
          ? '网站规则（全应用范围）'
          : (isBypassRow
            ? '网站规则（除已排除应用外）'
            : (!rowCarriers.hasBrowser && rowCarriers.hasContainerHost ? '容器内网站规则' : '仅浏览器网站'));
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: `${scopeBadgePrefix} · ${timingTag}`,
          isEffective: liveActiveNow,
          isReadyForNextConnect: readyNextConnect,
          isPartialEffective: false,
          isWebsiteRuleOnly: true,
          canSelectTargetNode: true,
          detailLine: webLine,
          feasibleNextStep: resolution.requiresScopeConfirmation
            ? '请先确认上方范围变化，网站规则才会生效。'
            : (isFailedSession ? '当前连接未成功，网站规则暂未生效。' : ''),
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: '',
          targetProfileName: rowNodeName
        });
      } else if (a.effectiveStatus === 'partial_web_carriers_excluded_in_bypass') {
        const rowCarriers: CapturedWebCarrierSummary = SplitPlainLanguagePresenter.resolveCapturedWebCarriers(resolution);
        const excludedNames: string = rowCarriers.excludedBrowserNames !== undefined &&
          rowCarriers.excludedBrowserNames.length > 0
          ? rowCarriers.excludedBrowserNames.join('、')
          : '华为浏览器';
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: `部分载体生效（已排除${excludedNames}）`,
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: true,
          isWebsiteRuleOnly: true,
          canSelectTargetNode: true,
          detailLine: a.reasonZh,
          feasibleNextStep: !rowCarriers.hasDefaultBrowser
            ? '若你使用华为浏览器访问该网站，可点击下方将华为浏览器移出排除列表（需确认范围变化）；若使用未排除的浏览器或容器则可直接生效。'
            : '若你使用已排除的浏览器访问该网站，可将其移出排除列表。',
          conflictingDomainsText: conflictText,
          overriddenDomainsText: overriddenText,
          remainingProxyDomainsText: remainingText,
          needsSafePlanConfirmation: false,
          safePlanActionKind: !rowCarriers.hasDefaultBrowser ? 'include_browser_for_web' : 'none',
          safePlanButtonLabel: !rowCarriers.hasDefaultBrowser ? '移出华为浏览器排除并启用该网站规则' : '',
          safePlanImpactPreview: !rowCarriers.hasDefaultBrowser
            ? `将华为浏览器移出排除列表后，华为浏览器与其他未排除浏览器/容器里的 ${a.name} 网站都会走 VPN（需你确认范围变化）。`
            : '',
          targetProfileName: rowNodeName
        });
      } else if (a.effectiveStatus === 'partial_overridden_by_user_direct') {
        const partialNodePart: string = rowNodeName.length > 0 ? `（使用节点：${rowNodeName}）` : '';
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: liveActiveNow ? '只有部分网站使用 VPN' : `只有部分网站使用 VPN · ${timingTag}`,
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: true,
          isWebsiteRuleOnly: a.verifiedBundleName.length === 0,
          detailLine: `只有部分网站使用 VPN：你手动设为直接打开的 ${conflictText} 优先级更高，对应网站仍会直接打开，其余（如 ${remainingShort}）才走 VPN${partialNodePart}。`,
          feasibleNextStep: '可点击「查看冲突」核对受影响域名，选择保留手动直连，或在确认后移除冲突的手动直连网站。',
          conflictingDomainsText: conflictText,
          overriddenDomainsText: overriddenText,
          remainingProxyDomainsText: remainingText,
          needsSafePlanConfirmation: true,
          safePlanActionKind: 'remove_conflicting_direct_domains',
          safePlanButtonLabel: '移除冲突的手动直连网站',
          safePlanImpactPreview: `确认后将移除手动直连网站：${conflictText}。移除后浏览器里的全部 ${a.name} 对应网站都会走 VPN（会扩大范围并需你确认；不移除则继续保留手动直连）。`,
          targetProfileName: rowNodeName
        });
      } else if (a.effectiveStatus === 'blocked_overridden_by_user_direct') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '被已有规则覆盖 · 还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: false,
          isWebsiteRuleOnly: a.verifiedBundleName.length === 0,
          detailLine: `这条设置被已有规则覆盖：你手动设为直接打开的 ${conflictText} 优先级更高，浏览器里的 ${a.name} 网站仍会直接打开，设置还没生效。`,
          feasibleNextStep: '可点击「查看冲突」保留现有手动直连，或在确认后移除冲突的手动直连网站。',
          conflictingDomainsText: conflictText,
          overriddenDomainsText: overriddenText,
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: true,
          safePlanActionKind: 'remove_conflicting_direct_domains',
          safePlanButtonLabel: '移除冲突的手动直连网站',
          safePlanImpactPreview: `确认后将移除手动直连网站：${conflictText}。移除后浏览器里的 ${a.name} 网站将改走 VPN（会扩大范围并需你确认；也可保留原手动直连）。`
        });
      } else if (
        a.effectiveStatus === 'partial_node_overridden_by_user_proxy' ||
        a.effectiveStatus === 'blocked_node_overridden_by_user_proxy'
      ) {
        // The site still uses VPN (primary node); what is NOT in effect is the dedicated node.
        const nodeIsPartial: boolean = a.effectiveStatus === 'partial_node_overridden_by_user_proxy';
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: nodeIsPartial ? '专用节点只对部分网站生效' : '专用节点被已有规则覆盖 · 还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: nodeIsPartial,
          isWebsiteRuleOnly: a.verifiedBundleName.length === 0,
          canSelectTargetNode: true,
          detailLine: a.reasonZh,
          feasibleNextStep: a.feasibleActionZh,
          conflictingDomainsText: conflictText,
          overriddenDomainsText: overriddenText,
          remainingProxyDomainsText: nodeIsPartial ? remainingText : '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: '',
          targetProfileName: rowNodeName
        });
      } else if (a.effectiveStatus === 'blocked_designated_only_no_proxy_rules') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '未选指定网站 · 还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: false,
          isWebsiteRuleOnly: false,
          detailLine: `当前处于「只让指定网站用 VPN」模式且未选任何网站，即使选了 ${a.name}，Google、百度、WhatsApp 网页等所有访问仍会直接打开，设置还没生效。`,
          feasibleNextStep: '建议切换为「自动选择（推荐）」（国内网站直接打开，其他网站用 VPN），或在高级设置勾选指定网站。',
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'switch_to_auto_select',
          safePlanButtonLabel: '切换为自动选择（推荐）',
          safePlanImpactPreview: `切换为「自动选择」后，${a.name} 里的国内网站直接打开，其他网站走 VPN（如扩大范围需你确认）。`
        });
      } else if (a.effectiveStatus === 'partial_designated_only_scope') {
        const totalTargets: number = resolution.effectiveServiceIds.length +
          resolution.userProxyDomains.length +
          (resolution.userProxyExactDomains !== undefined ? resolution.userProxyExactDomains.length : 0);
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: liveActiveNow ? '只有部分网站使用 VPN' : `只有部分网站使用 VPN · ${timingTag}`,
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: true,
          isWebsiteRuleOnly: false,
          detailLine: `当前处于「只让指定网站用 VPN」模式：${a.name} 里只有已选的 ${totalTargets} 项指定网站走 VPN，其余网站仍会直接打开。`,
          feasibleNextStep: '如希望自动区分国内外网站，可切换为「自动选择（推荐）」。',
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'switch_to_auto_select',
          safePlanButtonLabel: '切换为自动选择（推荐）',
          safePlanImpactPreview: `切换为「自动选择」后，${a.name} 里的国内网站直接打开，其余海外网站走 VPN（如扩大范围需你确认）。`
        });
      } else if (a.effectiveStatus === 'blocked_cn_overlap_conflict') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '规则冲突 · 还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: false,
          isWebsiteRuleOnly: false,
          detailLine: `${a.name} 使用国内服务器，当前「国内网站直接打开」规则仍会让它直接上网，设置还没生效。`,
          feasibleNextStep: `可改用安全方案：只把 ${a.name} 等指定走 VPN 的应用纳入范围并全部走 VPN，微信等国内应用照常直接上网。`,
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'allow_list_all_vpn',
          safePlanButtonLabel: '采用安全方案：只让指定应用全部用 VPN',
          safePlanImpactPreview: `只让已核实的指定走 VPN 应用全部走 VPN，其余国内应用照常直接上网，不会偷偷扩大到全部应用（需确认后生效）。`
        });
      } else if (a.effectiveStatus === 'blocked_layer1_all_apps_direct_conflict') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '模式冲突 · 还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: false,
          isWebsiteRuleOnly: false,
          detailLine: `当前是「手机上全部应用」模式，暂时无法单独排除 ${a.name}，设置还没生效。`,
          feasibleNextStep: `可改为「排除所选应用」并将 ${a.name} 加入排除列表。`,
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'bypass_list_direct',
          safePlanButtonLabel: `改为排除模式并排除 ${a.name}`,
          safePlanImpactPreview: `切换为「排除所选应用」并排除 ${a.name} 后，${a.name} 会直接上网不走 VPN，其余应用照常按规则联网。`
        });
      } else if (a.effectiveStatus === 'blocked_layer1_not_captured') {
        const excludedByBypass: boolean = resolution.mode === SplitTunnelMode.BYPASS_LIST &&
          resolution.blockedApplications.indexOf(CONSERVATIVE_BROWSER_BUNDLE) >= 0;
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: excludedByBypass ? '已排除浏览器 · 还没生效' : '未包含浏览器 · 还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: false,
          isWebsiteRuleOnly: a.linkedServiceIds.length > 0,
          detailLine: a.linkedServiceIds.length > 0
            ? (excludedByBypass
              ? `当前已把华为浏览器排除在外，浏览器里的 ${a.name} 网站不会走 VPN，设置还没生效。`
              : `当前范围没有包含华为浏览器，浏览器里的 ${a.name} 网站规则还没生效。`)
            : `当前管理范围未包含 ${a.name}，设置还没生效。`,
          feasibleNextStep: a.linkedServiceIds.length > 0
            ? (excludedByBypass
              ? '将华为浏览器移出排除列表，即可让浏览器里的该网站走 VPN（需确认范围变化）。'
              : '将华为浏览器加入「选择哪些应用使用 VPN」后即可对浏览器里的该网站生效。')
            : `请先在上方「选择哪些应用使用 VPN」中包含 ${a.name}。`,
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: a.linkedServiceIds.length > 0 ? 'include_browser_for_web' : 'none',
          safePlanButtonLabel: a.linkedServiceIds.length > 0
            ? (excludedByBypass ? '移出浏览器排除并启用该网站规则' : '加入华为浏览器以启用该网站规则')
            : '',
          safePlanImpactPreview: a.linkedServiceIds.length > 0
            ? `包含华为浏览器后，只影响浏览器里的 ${a.name} 网站，不影响独立的 ${a.name} 应用（如扩大范围需你确认）。`
            : ''
        });
      } else {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '还没生效',
          isEffective: false,
          isReadyForNextConnect: false,
          isPartialEffective: false,
          isWebsiteRuleOnly: false,
          detailLine: '暂时无法识别这个应用，设置还没生效。',
          feasibleNextStep: a.policy === 'force_direct' && resolution.mode === SplitTunnelMode.ALLOW_LIST
            ? `目前本来就没管 ${a.name}，它已经照常直接上网；可以点「改回自动」清理这条记录。`
            : '等后续核实该应用身份后再设置，或点「改回自动」恢复默认。',
          conflictingDomainsText: '',
          overriddenDomainsText: '',
          remainingProxyDomainsText: '',
          needsSafePlanConfirmation: false,
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: ''
        });
      }
    }
    return out;
  }

  /**
   * Builds the strict "当前走代理的 App" list:
   * - ONLY includes apps actually detected as installed on THIS phone (`installedOnDevice === true`).
   *   Uninstalled / undetected apps are NEVER shown here.
   * - ONLY includes apps that are currently routed through the VPN under `resolution`:
   *   - ALLOW_LIST: verified bundle present in `trustedApplications`.
   *   - BYPASS_LIST: installed app NOT excluded in `blockedApplications` and NOT set to `force_direct`.
   *   - ALL_APPS: installed app NOT set to `force_direct`.
   */
  public static buildProxiedInstalledApps(
    probedItems: Array<DeviceAppPresenceInput>,
    resolution: EffectiveSplitResolution,
    serviceLinkedStableIds: Array<string> = []
  ): Array<ProxiedInstalledAppRow> {
    const out: Array<ProxiedInstalledAppRow> = [];
    const seenIds: Set<string> = new Set<string>();
    const bindingByStableId: Map<string, AppServiceNodeBinding> = new Map<string, AppServiceNodeBinding>();
    const policyByStableId: Map<string, AppExceptionPolicy> = new Map<string, AppExceptionPolicy>();

    const auditItems: Array<AppExceptionAuditItem> = resolution.twoLayerAudit.items;
    for (let i = 0; i < auditItems.length; i++) {
      policyByStableId.set(auditItems[i].stableId, auditItems[i].policy);
    }
    const bindings: Array<AppServiceNodeBinding> = resolution.serviceNodeBindings !== undefined
      ? resolution.serviceNodeBindings
      : [];
    for (let i = 0; i < bindings.length; i++) {
      if (!bindingByStableId.has(bindings[i].stableId)) {
        bindingByStableId.set(bindings[i].stableId, bindings[i]);
      }
    }

    const isBroadScope: boolean = resolution.mode === SplitTunnelMode.ALL_APPS ||
      resolution.mode === SplitTunnelMode.BYPASS_LIST;

    for (let i = 0; i < probedItems.length; i++) {
      const item: DeviceAppPresenceInput = probedItems[i];
      // Strict rule: ONLY apps detected on this phone are shown; uninstalled apps are NEVER shown.
      if (!item.installedOnDevice) {
        continue;
      }
      if (seenIds.has(item.stableId)) {
        continue;
      }

      const policy: AppExceptionPolicy = policyByStableId.get(item.stableId) ?? 'auto';
      const cleanBundle: string = item.bundleName.trim();
      const hasBundle: boolean = item.hasVerifiedBundle && cleanBundle.length > 0;

      if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
        if (!hasBundle || resolution.trustedApplications.indexOf(cleanBundle) < 0) {
          continue;
        }
      } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
        if (hasBundle && resolution.blockedApplications.indexOf(cleanBundle) >= 0) {
          continue;
        }
        if (policy === 'force_direct') {
          continue;
        }
      } else {
        if (policy === 'force_direct') {
          continue;
        }
      }

      seenIds.add(item.stableId);
      const nodeBinding: AppServiceNodeBinding | undefined = bindingByStableId.get(item.stableId);
      const targetProfileName: string = nodeBinding !== undefined && nodeBinding.profileName.trim().length > 0
        ? nodeBinding.profileName.trim()
        : '';
      const hasLinkedService: boolean = serviceLinkedStableIds.indexOf(item.stableId) >= 0;

      let proxyBadge: string = '走代理 · 智能分流';
      let detailLine: string = '';
      if (targetProfileName.length > 0) {
        proxyBadge = `专用节点：${targetProfileName}`;
        detailLine = `本机已安装 · 流量通过「${targetProfileName}」联网`;
      } else if (resolution.routingPolicy === 'global_proxy') {
        proxyBadge = '走代理 · 全部用 VPN';
        detailLine = hasBundle
          ? '本机已安装 · 全部连接均通过 VPN 联网'
          : '本机已安装 · 在全部 App 模式下通过 VPN 联网';
      } else if (resolution.routingPolicy === 'designated_only') {
        proxyBadge = policy === 'force_vpn' ? '走代理 · 已指定' : '已纳入 · 按指定规则';
        detailLine = '本机已安装 · 仅已选海外规则走 VPN，其余直接联网';
      } else if (!hasBundle && isBroadScope) {
        proxyBadge = '本机已安装 · 走代理';
        detailLine = '本机已安装 · 全部 App 模式下自动按智能规则走 VPN';
      } else if (item.isSharedContainer) {
        proxyBadge = '走代理 · 智能分流';
        detailLine = '本机已安装 · 国内网站直接打开，其他海外网站用 VPN';
      } else {
        proxyBadge = '走代理 · 智能分流';
        detailLine = '本机已安装 · 国内内容直接联网，海外内容自动走 VPN';
      }

      out.push({
        stableId: item.stableId,
        displayName: item.displayName,
        bundleName: cleanBundle,
        iconKey: item.iconKey,
        hasVerifiedBundle: hasBundle,
        isSharedContainer: item.isSharedContainer,
        proxyBadge: proxyBadge,
        detailLine: detailLine,
        targetProfileName: targetProfileName,
        canQuickExclude: hasBundle,
        canSelectNode: hasLinkedService
      });
    }

    // Put dedicated-node / overseas apps first, then Huawei Browser, then other installed apps.
    out.sort((a: ProxiedInstalledAppRow, b: ProxiedInstalledAppRow): number => {
      const rank = (r: ProxiedInstalledAppRow): number => {
        if (r.targetProfileName.length > 0) {
          return 0;
        }
        if (r.canSelectNode) {
          return 1;
        }
        if (r.bundleName === CONSERVATIVE_BROWSER_BUNDLE) {
          return 2;
        }
        return 3;
      };
      const diff: number = rank(a) - rank(b);
      if (diff !== 0) {
        return diff;
      }
      return a.displayName < b.displayName ? -1 : (a.displayName > b.displayName ? 1 : 0);
    });

    return out;
  }
}
