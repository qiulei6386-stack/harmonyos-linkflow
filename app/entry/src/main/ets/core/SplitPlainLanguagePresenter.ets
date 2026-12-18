import { SplitTunnelMode } from '../common/ProbeModels';
import { CONSERVATIVE_BROWSER_BUNDLE } from '../common/SplitScopeFingerprint';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { ScopeSyncStatus } from './ActiveScopeReceiptTracker';
import type { AppSearchResultItem } from './AppSearchEngine';
import type { ServiceGroupDefinition, ServiceGroupsDocument, ServiceRuleItem } from './SmartRoutingRules';
import type {
  AppExceptionAuditItem,
  AppExceptionPolicy,
  EffectiveSplitResolution,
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
  | 'bypass_list_direct'
  | 'include_browser_for_web';

export interface PlainSplitSummary {
  headline: string;
  compactTag: string;
  managedAppsLine: string;
  routingBehaviorLine: string;
  explanation: string;
  lifecycleBadge: string;
  isPureConservativeDefault: boolean;
  isUnverifiable: boolean;
}

export interface PendingChangePreview {
  hasPendingChanges: boolean;
  previousStateLine: string;
  nextImpactLine: string;
  diffBullets: Array<string>;
  canReconnectApply: boolean;
  canRevertDraft: boolean;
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
  options: Array<PlainAppOptionChoice>;
  safePlan: PlainConflictSafePlan;
  safePlans: Array<PlainConflictSafePlan>;
}

export interface PlainCustomRuleRow {
  stableId: string;
  name: string;
  policy: AppExceptionPolicy;
  policyLabel: string;
  statusBadge: string;
  isEffective: boolean;
  isWebsiteRuleOnly: boolean;
  detailLine: string;
  feasibleNextStep: string;
  safePlanActionKind: SafePlanActionKind;
  safePlanButtonLabel: string;
  safePlanImpactPreview: string;
}

export interface PlainScopeModeOption {
  mode: SplitTunnelMode;
  presetKey: 'browser_default' | 'allow_list' | 'bypass_list' | 'all_apps';
  title: string;
  subtitle: string;
  selected: boolean;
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

  public static isBrowserManaged(resolution: EffectiveSplitResolution): boolean {
    if (resolution.mode === SplitTunnelMode.ALL_APPS) {
      return true;
    }
    if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
      return resolution.trustedApplications.indexOf(CONSERVATIVE_BROWSER_BUNDLE) >= 0;
    }
    return resolution.blockedApplications.indexOf(CONSERVATIVE_BROWSER_BUNDLE) < 0;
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

  public static resolveServiceTitle(serviceId: string, doc?: ServiceGroupsDocument): string {
    if (doc !== undefined) {
      for (let g = 0; g < doc.groups.length; g++) {
        const grp: ServiceGroupDefinition = doc.groups[g];
        for (let s = 0; s < grp.services.length; s++) {
          const item: ServiceRuleItem = grp.services[s];
          if (item.id === serviceId && item.titleZh.trim().length > 0) {
            return item.titleZh.trim();
          }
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
   * Builds a completely honest, jargon-free plain-language summary answering:
   * - 现在管哪些应用 (Q1)
   * - 它们怎样联网 (Q2)
   *
   * Strictly emits "目前只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。"
   * ONLY when connected with a verified receipt AND pure conservative browser-only auto mode;
   * switches to "连接后…" when offline, and accurately reflects custom rules/services/scopes/unverifiable state.
   */
  public static buildPlainSummary(
    resolution: EffectiveSplitResolution,
    isConnected: boolean,
    hasVerifiedReceipt: boolean,
    allApps: Array<SplitAppItem> = [],
    knownNameMap?: Map<string, string>
  ): PlainSplitSummary {
    if (isConnected && !hasVerifiedReceipt) {
      return {
        headline: '暂无法核实当前范围',
        compactTag: '暂无法核实当前范围',
        managedAppsLine: '已连接，但暂时无法核实当前正在管理哪些应用。',
        routingBehaviorLine: '请稍候刷新，或重新连接后再核对。',
        explanation: '已连接，但暂时无法核实当前生效的分流范围。',
        lifecycleBadge: '暂无法核实',
        isPureConservativeDefault: false,
        isUnverifiable: true
      };
    }

    if (!resolution.valid && !resolution.requiresScopeConfirmation) {
      const isEmptyAllow: boolean = resolution.errorCode === 'ERR_SPLIT_ALLOW_LIST_EMPTY';
      return {
        headline: isEmptyAllow ? '还没选要管理的应用' : '当前设置不可用',
        compactTag: isEmptyAllow ? '未选择应用' : '设置需调整',
        managedAppsLine: isEmptyAllow
          ? '目前没有选择任何应用，不会偷偷把全部应用都走 VPN。'
          : '当前选择存在冲突，已暂停连接以防误改联网方式。',
        routingBehaviorLine: '请先至少选一个应用，或恢复默认只管华为浏览器。',
        explanation: isEmptyAllow
          ? '目前没有选择任何应用，已暂停连接。请先选择一个应用，或恢复默认只管华为浏览器。'
          : '当前分流设置存在冲突，已暂停连接。请调整后再连接，或恢复默认只管华为浏览器。',
        lifecycleBadge: '需要调整',
        isPureConservativeDefault: false,
        isUnverifiable: false
      };
    }

    const timingPrefix: string = isConnected ? '目前' : '连接后';
    const lifecycleBadge: string = resolution.requiresScopeConfirmation
      ? '待确认范围'
      : (isConnected ? '正在生效' : '下次连接生效');

    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);
    const userBlockedApps: Array<string> = SplitPlainLanguagePresenter.filterUserBlockedApps(resolution.blockedApplications);
    const extraServiceCount: number = resolution.enabledServiceIds.length;
    const manualDirectCount: number = resolution.userDirectDomains.length;
    const manualProxyCount: number = resolution.userProxyDomains.length;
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
      return {
        headline: '自动选择（推荐）',
        compactTag: '只管华为浏览器 · 自动选择',
        managedAppsLine: `${timingPrefix}只管华为浏览器，其他 App 照常上网。`,
        routingBehaviorLine: '国内网站直接打开，其他网站用 VPN。',
        explanation: `${timingPrefix}只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。`,
        lifecycleBadge: lifecycleBadge,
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
        compactScope = `只管 ${resolution.trustedApplications.length} 个应用`;
      }
    } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
      if (userBlockedApps.length > 0) {
        const excludedNames: string = SplitPlainLanguagePresenter.formatAppNameList(
          userBlockedApps,
          allApps,
          knownNameMap
        );
        managedPart = `${timingPrefix}管理除 ${excludedNames} 之外的应用`;
        otherAppsPart = `${excludedNames} 照常直接上网。`;
        compactScope = `排除 ${userBlockedApps.length} 个应用`;
      } else {
        managedPart = `${timingPrefix}管理手机上除本应用外的所有应用`;
        otherAppsPart = '';
        compactScope = '全部应用';
      }
    } else {
      managedPart = `${timingPrefix}管理手机上所有第三方应用`;
      otherAppsPart = '';
      compactScope = '全部应用';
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

    let headline: string = '自动选择（推荐）';
    let compactPolicy: string = '自动选择';
    let routingPart: string = '国内网站直接打开，其他网站用 VPN。';

    if (resolution.routingPolicy === 'overseas_proxy') {
      if (extraNotes.length > 0 || pendingUnappliedCount > 0) {
        headline = '自动选择（含自定义规则）';
      } else if (!isBrowserOnly) {
        headline = resolution.mode === SplitTunnelMode.ALL_APPS
          ? '自动选择（全部应用）'
          : (resolution.mode === SplitTunnelMode.BYPASS_LIST
            ? `自动选择（已排除 ${userBlockedApps.length} 个应用）`
            : `自动选择（只管 ${resolution.trustedApplications.length} 个应用）`);
      }
      compactPolicy = '自动选择';
      if (extraNotes.length > 0) {
        routingPart = `国内网站直接打开，已额外设置 ${extraNotes.join('、')}，其他海外网站用 VPN。`;
      } else {
        routingPart = '国内网站直接打开，其他网站用 VPN。';
      }
    } else if (resolution.routingPolicy === 'designated_only') {
      headline = '只让指定网站用 VPN';
      compactPolicy = '只管指定网站';
      const totalDesignated: number = extraServiceCount + manualProxyCount;
      if (totalDesignated > 0) {
        routingPart = `只有已选的 ${totalDesignated} 项指定网站用 VPN，其余网站都直接打开。`;
      } else {
        routingPart = '目前还没勾选指定网站，所有网站都会直接打开。';
      }
    } else {
      headline = '所管应用全部用 VPN';
      compactPolicy = '全部用 VPN';
      if (manualDirectCount > 0) {
        routingPart = `除本地局域网和 ${manualDirectCount} 条手动直连网站外，其余联网全部用 VPN。`;
      } else {
        routingPart = '除本地局域网外，其余联网全部用 VPN。';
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
        out.push('管理范围扩大为「手机上全部应用」：原本直接上网的其他 App 也会交给分流规则处理。');
      } else if (resolution.mode === SplitTunnelMode.BYPASS_LIST) {
        const userBlocked: Array<string> = SplitPlainLanguagePresenter.filterUserBlockedApps(resolution.blockedApplications);
        if (userBlocked.length > 0) {
          const exNames: string = SplitPlainLanguagePresenter.formatAppNameList(
            userBlocked,
            allApps,
            knownNameMap
          );
          out.push(`管理范围扩大为「排除所选应用」：除 ${exNames} 外，手机上其他 App 都会交给分流规则处理。`);
        } else {
          out.push('管理范围扩大为「排除所选应用」（目前未排除任何应用）：手机上其他 App 都会交给分流规则处理。');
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
        out.push('联网方式扩大为「全部用 VPN」：所管应用里原本直接打开的国内网站也会改走 VPN。');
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

    const draftPlain: PlainSplitSummary = SplitPlainLanguagePresenter.buildPlainSummary(
      draftResolution,
      false,
      false,
      allApps,
      knownNameMap
    );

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
      nextImpactLine: draftPlain.explanation,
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
        subtitle: '只管华为浏览器里的网页，微信、银行等其他 App 照常直接上网。',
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
        title: '排除选中的应用（其余都管）',
        subtitle: bypassedCount > 0
          ? `已排除 ${bypassedCount} 个应用直接上网，手机上其余应用按分流规则处理。`
          : '选出不用 VPN 的应用，手机上其余应用都会交给分流规则处理（需确认）。',
        selected: resolution.mode === SplitTunnelMode.BYPASS_LIST
      },
      {
        mode: SplitTunnelMode.ALL_APPS,
        presetKey: 'all_apps',
        title: '手机上全部应用',
        subtitle: '除本应用外，手机上所有第三方 App 都会交给分流规则处理（需确认）。',
        selected: resolution.mode === SplitTunnelMode.ALL_APPS
      }
    ];
  }

  /**
   * Evaluates the EXACT 3 plain-language choices ("自动选择（推荐）", "总是用 VPN", "不用 VPN")
   * and concrete 1-line effect for a single app selected via search or quick picks.
   *
   * Honesty & capability gating rules:
   * - ONLY options that can genuinely take effect under the current identity & scope state have `enabled: true`.
   * - Website-only rules (e.g. WhatsApp, ChatGPT, Google apps) clearly state
   *   "只影响浏览器里的 X 网站，不影响 X 应用" (dynamically adjusted to actual scope).
   * - Unverified native apps with no website rules state "暂时无法识别这个应用，设置还没生效"
   *   and disable un-realizable buttons instead of faking success.
   * - Verified domestic apps (e.g. QQ) under CN-direct mode detect conflict honestly and present
   *   a concrete, user-confirmed safe plan without silently expanding to all apps.
   */
  public static evaluateAppOptionPlan(
    item: AppSearchResultItem,
    currentPolicy: AppExceptionPolicy,
    resolution: EffectiveSplitResolution,
    allApps: Array<SplitAppItem> = []
  ): AppPlainOptionPlan {
    const appName: string = item.candidate.name;
    const isVerified: boolean = item.effectiveIdentityStatus === 'device_verified' &&
      item.effectiveBundleName.length > 0;
    const verifiedBundle: string = isVerified ? item.effectiveBundleName : '';
    const hasWebRules: boolean = item.candidate.linkedServiceIds.length > 0;
    const isBrowserManaged: boolean = SplitPlainLanguagePresenter.isBrowserManaged(resolution);
    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);
    const isHuaweiBrowserEntry: boolean = verifiedBundle === CONSERVATIVE_BROWSER_BUNDLE;

    const noSafePlan: PlainConflictSafePlan = {
      available: false,
      actionKind: 'none',
      title: '',
      impactPreview: '',
      buttonLabel: ''
    };

    // CASE 1: Unverified native app WITHOUT linked website rules (e.g. QQ, 微信 on unverified device)
    if (!isVerified && !hasWebRules) {
      const outsideCurrentScope: boolean = resolution.mode === SplitTunnelMode.ALLOW_LIST;
      const autoEffect: string = outsideCurrentScope
        ? (isBrowserOnly
          ? `不单独限制。目前只管华为浏览器，${appName} 已经照常直接上网。`
          : `不单独限制。目前未将 ${appName} 加入管理列表，它会照常直接上网。`)
        : '跟随当前默认分流规则自动联网。';

      const directEffect: string = outsideCurrentScope
        ? `暂时无法识别这个应用，设置还没生效；不过目前本来就没管 ${appName}，它已经照常直接上网。`
        : `暂时无法识别这个应用，设置还没生效，暂时无法单独让 ${appName} 不用 VPN。`;

      const nextStep: string = outsideCurrentScope
        ? (isBrowserOnly
          ? `目前默认只管华为浏览器，${appName}本来就照常直接上网，无需额外操作；若想让${appName}单独走 VPN，需等应用身份核实后再设置。`
          : `目前${appName}不在所选列表内，已经直接上网；若想单独控制它，需等应用身份核实后再设置。`)
        : `如果希望${appName}一定不用 VPN，可以在上方「选择哪些应用使用 VPN」中改为「只管华为浏览器」或「只管选中的应用」。`;

      return {
        stableId: item.candidate.stableId,
        appName: appName,
        currentPolicy: currentPolicy,
        scopeKindBadge: '暂无法识别',
        statusNotice: '暂时无法识别这个应用，设置还没生效',
        feasibleNextStep: nextStep,
        isWebsiteRuleOnly: false,
        isIdentityVerified: false,
        hasConflict: false,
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
            effectLine: `暂时无法识别这个应用，设置还没生效，不会假装 ${appName} 已走 VPN。`,
            enabled: false,
            selected: currentPolicy === 'force_vpn'
          },
          {
            policy: 'force_direct',
            label: '不用 VPN',
            effectLine: directEffect,
            enabled: false,
            selected: currentPolicy === 'force_direct'
          }
        ],
        safePlan: noSafePlan,
        safePlans: []
      };
    }

    // CASE 2: Unverified native app WITH verified website rules (e.g. WhatsApp, ChatGPT, Google apps)
    if (!isVerified && hasWebRules) {
      let webScopeEffect: string = '';
      if (isBrowserManaged) {
        if (isBrowserOnly) {
          webScopeEffect = `只影响浏览器里的 ${appName} 网站，不影响 ${appName} 应用。`;
        } else if (resolution.mode === SplitTunnelMode.ALLOW_LIST) {
          webScopeEffect = `只影响已选浏览器里的 ${appName} 网站，不影响独立的 ${appName} 应用。`;
        } else {
          webScopeEffect = `会影响浏览器里的 ${appName} 网站，暂无法单独识别独立的 ${appName} 应用。`;
        }
      } else {
        webScopeEffect = `当前范围未包含华为浏览器，所以网站规则暂时不会生效；请先在上方包含华为浏览器。`;
      }

      const includeBrowserPlan: PlainConflictSafePlan = !isBrowserManaged
        ? {
          available: true,
          actionKind: 'include_browser_for_web',
          title: '先将华为浏览器加入管理范围',
          impactPreview: `加入华为浏览器并启用规则后，只影响浏览器里的 ${appName} 网站，不影响独立的 ${appName} 应用（如扩大范围需你确认）。`,
          buttonLabel: `加入华为浏览器并启用 ${appName} 网站规则`
        }
        : noSafePlan;

      return {
        stableId: item.candidate.stableId,
        appName: appName,
        currentPolicy: currentPolicy,
        scopeKindBadge: '仅浏览器网站',
        statusNotice: isBrowserManaged
          ? `暂无法识别独立的 ${appName} 应用；目前仅可设置浏览器里的 ${appName} 网站规则。`
          : `暂无法识别独立的 ${appName} 应用，且当前未管理华为浏览器，网站规则暂无法生效。`,
        feasibleNextStep: isBrowserManaged
          ? `如需在手机浏览器中访问 ${appName} 网站，可选下方「总是用 VPN」（只影响浏览器里的 ${appName} 网站，不影响 ${appName} 应用）。`
          : '先将华为浏览器加入「选择哪些应用使用 VPN」，即可让浏览器里的对应网站走 VPN。',
        isWebsiteRuleOnly: true,
        isIdentityVerified: false,
        hasConflict: !isBrowserManaged,
        options: [
          {
            policy: 'auto',
            label: '自动选择（推荐）',
            effectLine: `跟随默认分流规则，不单独固定浏览器里的 ${appName} 网站。`,
            enabled: true,
            selected: currentPolicy === 'auto'
          },
          {
            policy: 'force_vpn',
            label: '总是用 VPN',
            effectLine: webScopeEffect,
            enabled: isBrowserManaged,
            selected: currentPolicy === 'force_vpn'
          },
          {
            policy: 'force_direct',
            label: '不用 VPN',
            effectLine: `暂时无法识别这个应用，设置还没生效（仅支持设置浏览器里的 ${appName} 网站，不能单独让整款应用不用 VPN）。`,
            enabled: false,
            selected: currentPolicy === 'force_direct'
          }
        ],
        safePlan: includeBrowserPlan,
        safePlans: includeBrowserPlan.available ? [includeBrowserPlan] : []
      };
    }

    // CASE 3: Verified native app (e.g. 华为浏览器, or device-verified QQ / 微信 / etc.)
    const cnOverlapConflict: boolean = item.candidate.hasCnOverlapRisk && resolution.routingPolicy !== 'global_proxy';
    const allAppsDirectConflict: boolean = resolution.mode === SplitTunnelMode.ALL_APPS;
    const isSoleAllowedApp: boolean = resolution.mode === SplitTunnelMode.ALLOW_LIST &&
      resolution.trustedApplications.length === 1 &&
      resolution.trustedApplications[0] === verifiedBundle;

    const safePlans: Array<PlainConflictSafePlan> = [];
    const statusParts: Array<string> = [];
    const nextStepParts: Array<string> = [];

    if (cnOverlapConflict) {
      const otherManagedLabel: string = isBrowserOnly ? '微信等其他国内 App 照常直接上网' : '其他未选中的国内 App 照常直接上网';
      statusParts.push(`${appName}使用国内服务器，当前「国内网站直接打开」规则仍会让它直接上网，直接勾选「总是用 VPN」无法生效。`);
      nextStepParts.push(`若想让${appName}走 VPN，可用下方安全方案（只让指定应用全部用 VPN，不会偷偷扩大到全部应用）。`);
      safePlans.push({
        available: true,
        actionKind: 'allow_list_all_vpn',
        title: `安全方案：只让 ${appName} 等指定应用全部用 VPN`,
        impactPreview: `改为「只管选中的应用 + 全部用 VPN」（仅包含已核实的指定走 VPN 应用），${appName}将真正走 VPN，${otherManagedLabel}。不会偷偷扩大到全部应用，且需你确认后生效。`,
        buttonLabel: `采用安全方案让 ${appName} 用 VPN`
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

    const forceVpnEnabled: boolean = !cnOverlapConflict;
    const forceVpnEffect: string = cnOverlapConflict
      ? `与当前「国内网站直接打开」冲突，无法直接生效；请查看下方安全方案。`
      : (isHuaweiBrowserEntry
        ? '华为浏览器纳入管理范围，按分流规则联网（不会影响其他未选 App）。'
        : `${appName} 的联网会改走 VPN（不会波及同厂商其他 App）。`);

    const forceDirectEnabled: boolean = !allAppsDirectConflict && !isSoleAllowedApp;
    let forceDirectEffect: string = `${appName} 将直接上网，完全不走 VPN。`;
    if (isSoleAllowedApp) {
      forceDirectEffect = `${appName} 是当前唯一在管的应用，设为不用 VPN 后将无应用走 VPN；如需停用请回首页断开。`;
    } else if (allAppsDirectConflict) {
      forceDirectEffect = `当前为「全部应用」模式，无法直接排除 ${appName}；请用下方安全方案改为排除模式。`;
    }

    const autoEffect: string = isHuaweiBrowserEntry
      ? '在华为浏览器里自动选择：国内网站直接打开，其他网站用 VPN。'
      : `取消对 ${appName} 的单独限制，跟随上方「选择哪些应用使用 VPN」的默认范围。`;

    // Suppress unused parameter warning cleanly while keeping signature forward-compatible
    const _appsCount: number = allApps.length;
    if (_appsCount < 0) {
      statusNotice = '';
    }

    return {
      stableId: item.candidate.stableId,
      appName: appName,
      currentPolicy: currentPolicy,
      scopeKindBadge: isHuaweiBrowserEntry ? '已核实浏览器' : '已核实应用',
      statusNotice: statusNotice,
      feasibleNextStep: feasibleNextStep,
      isWebsiteRuleOnly: false,
      isIdentityVerified: true,
      hasConflict: cnOverlapConflict || allAppsDirectConflict,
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
      safePlans: safePlans
    };
  }

  /**
   * Maps TwoLayerRouteAudit items into plain-language, jargon-free rows for the customized app list.
   * Never confuses "saved" ("下次连接生效") with "active" ("正在生效"), and never claims unverified/conflicting rules are active.
   */
  public static buildPlainCustomRuleRows(
    resolution: EffectiveSplitResolution,
    scopeSync: ScopeSyncStatus
  ): Array<PlainCustomRuleRow> {
    const out: Array<PlainCustomRuleRow> = [];
    const items: Array<AppExceptionAuditItem> = resolution.twoLayerAudit.items;
    const isBrowserOnly: boolean = SplitPlainLanguagePresenter.isBrowserOnlyScope(resolution);

    for (let i = 0; i < items.length; i++) {
      const a: AppExceptionAuditItem = items[i];
      const policyLabel: string = a.policy === 'force_vpn'
        ? '总是用 VPN'
        : (a.policy === 'force_direct' ? '不用 VPN' : '自动选择（推荐）');

      const timingTag: string = !scopeSync.isSessionActive
        ? '下次连接生效'
        : (scopeSync.hasPendingChanges ? '重连后生效' : '正在生效');

      if (a.effectiveStatus === 'effective_native_and_core') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: timingTag,
          isEffective: true,
          isWebsiteRuleOnly: false,
          detailLine: a.policy === 'force_vpn'
            ? `整款 ${a.name} 应用的联网都会走 VPN。`
            : `整款 ${a.name} 应用都会直接上网，不走 VPN。`,
          feasibleNextStep: '',
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: ''
        });
      } else if (a.effectiveStatus === 'effective_service_rule_shared_container') {
        const webLine: string = isBrowserOnly
          ? `只影响浏览器里的 ${a.name} 网站，不影响 ${a.name} 应用。`
          : (resolution.mode === SplitTunnelMode.ALLOW_LIST
            ? `只影响已选浏览器里的 ${a.name} 网站，不影响独立的 ${a.name} 应用。`
            : `会影响浏览器里的 ${a.name} 网站，暂无法单独识别独立的 ${a.name} 应用。`);
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: `仅浏览器网站 · ${timingTag}`,
          isEffective: true,
          isWebsiteRuleOnly: true,
          detailLine: webLine,
          feasibleNextStep: '',
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: ''
        });
      } else if (a.effectiveStatus === 'blocked_cn_overlap_conflict') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '规则冲突 · 还没生效',
          isEffective: false,
          isWebsiteRuleOnly: false,
          detailLine: `${a.name} 使用国内服务器，当前「国内网站直接打开」规则仍会让它直接上网，设置还没生效。`,
          feasibleNextStep: `可改用安全方案：只把 ${a.name} 等指定走 VPN 的应用纳入范围并全部走 VPN，微信等国内应用照常直接上网。`,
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
          isWebsiteRuleOnly: false,
          detailLine: `当前是「手机上全部应用」模式，暂时无法单独排除 ${a.name}，设置还没生效。`,
          feasibleNextStep: `可改为「排除所选应用」并将 ${a.name} 加入排除列表。`,
          safePlanActionKind: 'bypass_list_direct',
          safePlanButtonLabel: `改为排除模式并排除 ${a.name}`,
          safePlanImpactPreview: `切换为「排除所选应用」并排除 ${a.name} 后，${a.name} 会直接上网不走 VPN，其余应用照常按规则联网。`
        });
      } else if (a.effectiveStatus === 'blocked_layer1_not_captured') {
        out.push({
          stableId: a.stableId,
          name: a.name,
          policy: a.policy,
          policyLabel: policyLabel,
          statusBadge: '未包含浏览器 · 还没生效',
          isEffective: false,
          isWebsiteRuleOnly: a.linkedServiceIds.length > 0,
          detailLine: a.linkedServiceIds.length > 0
            ? `当前范围没有包含华为浏览器，浏览器里的 ${a.name} 网站规则还没生效。`
            : `当前管理范围未包含 ${a.name}，设置还没生效。`,
          feasibleNextStep: a.linkedServiceIds.length > 0
            ? '将华为浏览器加入「选择哪些应用使用 VPN」后即可对浏览器里的该网站生效。'
            : `请先在上方「选择哪些应用使用 VPN」中包含 ${a.name}。`,
          safePlanActionKind: a.linkedServiceIds.length > 0 ? 'include_browser_for_web' : 'none',
          safePlanButtonLabel: a.linkedServiceIds.length > 0 ? '加入华为浏览器以启用该网站规则' : '',
          safePlanImpactPreview: a.linkedServiceIds.length > 0
            ? `加入华为浏览器后，只影响浏览器里的 ${a.name} 网站，不影响独立的 ${a.name} 应用。`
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
          isWebsiteRuleOnly: false,
          detailLine: '暂时无法识别这个应用，设置还没生效。',
          feasibleNextStep: a.policy === 'force_direct' && resolution.mode === SplitTunnelMode.ALLOW_LIST
            ? `目前本来就没管 ${a.name}，它已经照常直接上网；可以点「改回自动」清理这条记录。`
            : '等后续核实该应用身份后再设置，或点「改回自动」恢复默认。',
          safePlanActionKind: 'none',
          safePlanButtonLabel: '',
          safePlanImpactPreview: ''
        });
      }
    }
    return out;
  }
}
