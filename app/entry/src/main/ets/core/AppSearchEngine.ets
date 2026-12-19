import {
  APP_CATALOG_CATEGORIES,
  APP_CATALOG_VERSION,
  createBuiltinAppCatalogCandidates
} from './AppSearchCatalogData';
import type { AppCatalogCandidate, CatalogIdentityStatus } from './AppSearchCatalogData';
import { SplitTunnelMode } from '../common/ProbeModels';
import { CONSERVATIVE_BROWSER_BUNDLE } from '../common/SplitScopeFingerprint';
import { VpnConfigRules } from '../common/VpnConfigRules';

export interface CapturedWebCarrierSummary {
  hasBrowser: boolean;
  hasDefaultBrowser: boolean;
  hasContainerHost: boolean;
  hasAnyWebCarrier: boolean;
  capturedBrowserBundles: Array<string>;
  capturedBrowserNames: Array<string>;
  capturedContainerBundles: Array<string>;
  capturedContainerNames: Array<string>;
  excludedBrowserBundles: Array<string>;
  excludedBrowserNames?: Array<string>;
  excludedContainerBundles?: Array<string>;
}

export interface VerifiedAppIdentityRecord {
  stableId: string;
  bundleName: string;
  sourceZh: string;
  verifiedDate: string;
  platformVersion: string;
}

export interface LocalUserAliasRecord {
  stableId: string;
  alias: string;
}

export type AppSearchMatchKind =
  | 'exact_name'
  | 'exact_alias'
  | 'exact_compact'
  | 'exact_pinyin'
  | 'prefix_name'
  | 'prefix_alias'
  | 'substring'
  | 'browse';

export interface AppSearchResultItem {
  candidate: AppCatalogCandidate;
  effectiveIdentityStatus: CatalogIdentityStatus;
  effectiveBundleName: string;
  effectiveIdentitySourceZh: string;
  installStateZh: string;
  matchScore: number;
  matchKind: AppSearchMatchKind;
  matchedTerm: string;
}

export interface AnonymousAppSuggestionDraft {
  schemaVersion: number;
  publicAppName: string;
  catalogVersion: string;
  platformNote: string;
  privacyNoticeZh: string;
}

/**
 * Pure offline local search & disambiguation engine over LinkFlow's 120-candidate App Catalog
 * (12 categories, 120 entries, 176 aliases from docs/stage2-app-search-candidates.json).
 *
 * Strict privacy & API 26 invariants:
 * - Runs 100% locally in memory; NEVER transmits search terms or installed app lists.
 * - NEVER guesses Android package names; only binds device-verified HarmonyOS bundleNames.
 * - Strictly distinguishes three states: catalog identity verification, device install state
 *   (unknown without privileged API), and actual rule effectiveness.
 * - Disambiguates QQ vs QQ Music/Browser/Mail/TIM, WeChat vs WeCom/WeRead, and
 *   WhatsApp vs WhatsApp Business / Web / Shared Container.
 */
export class AppSearchEngine {
  private readonly baseCandidates: Array<AppCatalogCandidate>;

  public constructor(candidates?: Array<AppCatalogCandidate>) {
    this.baseCandidates = candidates !== undefined ? candidates : createBuiltinAppCatalogCandidates();
  }

  public getCatalogVersion(): string {
    return APP_CATALOG_VERSION;
  }

  public getCategories(): Array<string> {
    return APP_CATALOG_CATEGORIES.slice();
  }

  public getAllCandidates(): Array<AppCatalogCandidate> {
    return this.baseCandidates.slice();
  }

  public getCandidateById(stableId: string): AppCatalogCandidate | null {
    for (let i = 0; i < this.baseCandidates.length; i++) {
      if (this.baseCandidates[i].stableId === stableId) {
        return this.baseCandidates[i];
      }
    }
    for (let i = 0; i < this.baseCandidates.length; i++) {
      if (this.baseCandidates[i].presetStableId === stableId) {
        return this.baseCandidates[i];
      }
    }
    return null;
  }

  private static cachedKnownBundles: Set<string> | null = null;
  private static cachedBrowserBundles: Array<string> | null = null;
  private static cachedContainerHostBundles: Array<string> | null = null;
  private static cachedBundleDisplayNames: Map<string, string> | null = null;

  private static ensureCarrierCaches(): void {
    if (
      AppSearchEngine.cachedBrowserBundles !== null &&
      AppSearchEngine.cachedContainerHostBundles !== null &&
      AppSearchEngine.cachedBundleDisplayNames !== null
    ) {
      return;
    }
    const browsers: Array<string> = [];
    const containers: Array<string> = [];
    const nameMap: Map<string, string> = new Map<string, string>();
    const all: Array<AppCatalogCandidate> = createBuiltinAppCatalogCandidates();
    for (let i = 0; i < all.length; i++) {
      const c: AppCatalogCandidate = all[i];
      const exactBundle: string = AppSearchEngine.resolveSelectablePresetBundle(c);
      if (exactBundle.length === 0) {
        continue;
      }
      if (!nameMap.has(exactBundle) && c.name.trim().length > 0) {
        nameMap.set(exactBundle, c.name.trim());
      }
      if (c.presetRole === '浏览器' && browsers.indexOf(exactBundle) < 0) {
        browsers.push(exactBundle);
      }
      if (c.presetRole === '兼容平台宿主' && containers.indexOf(exactBundle) < 0) {
        containers.push(exactBundle);
      }
    }
    if (browsers.indexOf(CONSERVATIVE_BROWSER_BUNDLE) < 0) {
      browsers.unshift(CONSERVATIVE_BROWSER_BUNDLE);
    }
    if (!nameMap.has(CONSERVATIVE_BROWSER_BUNDLE)) {
      nameMap.set(CONSERVATIVE_BROWSER_BUNDLE, '华为浏览器');
    }
    AppSearchEngine.cachedBrowserBundles = browsers;
    AppSearchEngine.cachedContainerHostBundles = containers;
    AppSearchEngine.cachedBundleDisplayNames = nameMap;
  }

  public static getCatalogBrowserBundles(): Array<string> {
    AppSearchEngine.ensureCarrierCaches();
    return AppSearchEngine.cachedBrowserBundles !== null ? AppSearchEngine.cachedBrowserBundles.slice() : [];
  }

  public static getCatalogContainerHostBundles(): Array<string> {
    AppSearchEngine.ensureCarrierCaches();
    return AppSearchEngine.cachedContainerHostBundles !== null ? AppSearchEngine.cachedContainerHostBundles.slice() : [];
  }

  public static isCatalogBrowserBundle(exactBundleName: string): boolean {
    const trimmed: string = exactBundleName.trim();
    if (trimmed.length === 0) {
      return false;
    }
    AppSearchEngine.ensureCarrierCaches();
    return AppSearchEngine.cachedBrowserBundles !== null &&
      AppSearchEngine.cachedBrowserBundles.indexOf(trimmed) >= 0;
  }

  public static isCatalogContainerHostBundle(exactBundleName: string): boolean {
    const trimmed: string = exactBundleName.trim();
    if (trimmed.length === 0) {
      return false;
    }
    AppSearchEngine.ensureCarrierCaches();
    return AppSearchEngine.cachedContainerHostBundles !== null &&
      AppSearchEngine.cachedContainerHostBundles.indexOf(trimmed) >= 0;
  }

  public static getCatalogBundleDisplayName(exactBundleName: string): string {
    const trimmed: string = exactBundleName.trim();
    if (trimmed.length === 0) {
      return '';
    }
    AppSearchEngine.ensureCarrierCaches();
    if (AppSearchEngine.cachedBundleDisplayNames !== null) {
      const found: string | undefined = AppSearchEngine.cachedBundleDisplayNames.get(trimmed);
      if (found !== undefined) {
        return found;
      }
    }
    return '';
  }

  /**
   * Single source of truth for resolving which catalog-known browsers and compatibility container hosts
   * are captured under the current split-tunnel scope.
   * - ALLOW_LIST: captures any explicitly selected catalog browser (Huawei/QQ/UC/Quark/Wukong/360)
   *   and/or compatibility container host (DroiTong / EasyAbroad).
   * - BYPASS_LIST: tracks excluded browsers explicitly; if the conservative default browser is excluded,
   *   never pretends another unverified third-party browser or unconfirmed container captures user traffic.
   * - ALL_APPS: all browsers and container hosts are covered.
   */
  public static resolveCapturedWebCarriers(
    mode: SplitTunnelMode,
    trustedApplications: Array<string>,
    blockedApplications: Array<string>
  ): CapturedWebCarrierSummary {
    AppSearchEngine.ensureCarrierCaches();
    const browsers: Array<string> = AppSearchEngine.cachedBrowserBundles !== null
      ? AppSearchEngine.cachedBrowserBundles
      : [CONSERVATIVE_BROWSER_BUNDLE];
    const containers: Array<string> = AppSearchEngine.cachedContainerHostBundles !== null
      ? AppSearchEngine.cachedContainerHostBundles
      : [];

    const capturedBrowserBundles: Array<string> = [];
    const capturedBrowserNames: Array<string> = [];
    const capturedContainerBundles: Array<string> = [];
    const capturedContainerNames: Array<string> = [];
    const excludedBrowserBundles: Array<string> = [];

    if (mode === SplitTunnelMode.ALL_APPS) {
      for (let i = 0; i < browsers.length; i++) {
        capturedBrowserBundles.push(browsers[i]);
        capturedBrowserNames.push(AppSearchEngine.getCatalogBundleDisplayName(browsers[i]) || '浏览器');
      }
      for (let i = 0; i < containers.length; i++) {
        capturedContainerBundles.push(containers[i]);
        capturedContainerNames.push(AppSearchEngine.getCatalogBundleDisplayName(containers[i]) || '兼容容器');
      }
      return {
        hasBrowser: true,
        hasDefaultBrowser: true,
        hasContainerHost: capturedContainerBundles.length > 0,
        hasAnyWebCarrier: true,
        capturedBrowserBundles: capturedBrowserBundles,
        capturedBrowserNames: capturedBrowserNames,
        capturedContainerBundles: capturedContainerBundles,
        capturedContainerNames: capturedContainerNames,
        excludedBrowserBundles: []
      };
    }

    if (mode === SplitTunnelMode.ALLOW_LIST) {
      for (let i = 0; i < browsers.length; i++) {
        if (trustedApplications.indexOf(browsers[i]) >= 0) {
          capturedBrowserBundles.push(browsers[i]);
          capturedBrowserNames.push(AppSearchEngine.getCatalogBundleDisplayName(browsers[i]) || '浏览器');
        }
      }
      for (let i = 0; i < containers.length; i++) {
        if (trustedApplications.indexOf(containers[i]) >= 0) {
          capturedContainerBundles.push(containers[i]);
          capturedContainerNames.push(AppSearchEngine.getCatalogBundleDisplayName(containers[i]) || '兼容容器');
        }
      }
      const hasDefaultBrowser: boolean = capturedBrowserBundles.indexOf(CONSERVATIVE_BROWSER_BUNDLE) >= 0;
      const hasBrowser: boolean = capturedBrowserBundles.length > 0;
      const hasContainerHost: boolean = capturedContainerBundles.length > 0;
      return {
        hasBrowser: hasBrowser,
        hasDefaultBrowser: hasDefaultBrowser,
        hasContainerHost: hasContainerHost,
        hasAnyWebCarrier: hasBrowser || hasContainerHost,
        capturedBrowserBundles: capturedBrowserBundles,
        capturedBrowserNames: capturedBrowserNames,
        capturedContainerBundles: capturedContainerBundles,
        capturedContainerNames: capturedContainerNames,
        excludedBrowserBundles: []
      };
    }

    // BYPASS_LIST:
    // Do NOT judge web carrier availability solely by Huawei Browser!
    // Track excluded browsers & containers explicitly while recognizing remaining unexcluded
    // catalog browsers (Quark / UC / QQ Browser / Edge...) and containers (DroiTong / EasyAbroad).
    const excludedBrowserNames: Array<string> = [];
    const excludedContainerBundles: Array<string> = [];
    for (let i = 0; i < browsers.length; i++) {
      if (blockedApplications.indexOf(browsers[i]) >= 0) {
        excludedBrowserBundles.push(browsers[i]);
        excludedBrowserNames.push(AppSearchEngine.getCatalogBundleDisplayName(browsers[i]) || '浏览器');
      } else {
        capturedBrowserBundles.push(browsers[i]);
        capturedBrowserNames.push(AppSearchEngine.getCatalogBundleDisplayName(browsers[i]) || '浏览器');
      }
    }
    for (let i = 0; i < containers.length; i++) {
      if (blockedApplications.indexOf(containers[i]) >= 0) {
        excludedContainerBundles.push(containers[i]);
      } else {
        capturedContainerBundles.push(containers[i]);
        capturedContainerNames.push(AppSearchEngine.getCatalogBundleDisplayName(containers[i]) || '兼容容器');
      }
    }
    const hasDefaultBrowser: boolean = blockedApplications.indexOf(CONSERVATIVE_BROWSER_BUNDLE) < 0;
    const hasBrowser: boolean = capturedBrowserBundles.length > 0;
    const hasContainerHost: boolean = capturedContainerBundles.length > 0;
    return {
      hasBrowser: hasBrowser,
      hasDefaultBrowser: hasDefaultBrowser,
      hasContainerHost: hasContainerHost,
      hasAnyWebCarrier: hasBrowser || hasContainerHost,
      capturedBrowserBundles: capturedBrowserBundles,
      capturedBrowserNames: capturedBrowserNames,
      capturedContainerBundles: capturedContainerBundles,
      capturedContainerNames: capturedContainerNames,
      excludedBrowserBundles: excludedBrowserBundles,
      excludedBrowserNames: excludedBrowserNames,
      excludedContainerBundles: excludedContainerBundles
    };
  }

  /**
   * Returns the exact-case Set of all HarmonyOS bundleNames present in the bundled 226-app catalog
   * (presetBundleName / verifiedBundleName / referenceBundleName).
   * Explicitly excludes marketAppId values and never normalizes case so HarmonyOS exact case is enforced.
   */
  public static getCatalogKnownBundleSet(): Set<string> {
    if (AppSearchEngine.cachedKnownBundles !== null) {
      return AppSearchEngine.cachedKnownBundles;
    }
    const set: Set<string> = new Set<string>();
    const all: Array<AppCatalogCandidate> = createBuiltinAppCatalogCandidates();
    for (let i = 0; i < all.length; i++) {
      const c: AppCatalogCandidate = all[i];
      const pb: string = (c.presetBundleName ?? '').trim();
      const vb: string = c.verifiedBundleName.trim();
      const rb: string = (c.referenceBundleName ?? '').trim();
      if (pb.length > 0 && VpnConfigRules.isValidBundleName(pb)) {
        set.add(pb);
      }
      if (vb.length > 0 && VpnConfigRules.isValidBundleName(vb)) {
        set.add(vb);
      }
      if (rb.length > 0 && VpnConfigRules.isValidBundleName(rb)) {
        set.add(rb);
      }
    }
    AppSearchEngine.cachedKnownBundles = set;
    return set;
  }

  public static isKnownCatalogBundleName(exactBundleName: string): boolean {
    const trimmed: string = exactBundleName.trim();
    if (trimmed.length === 0 || !VpnConfigRules.isValidBundleName(trimmed)) {
      return false;
    }
    return AppSearchEngine.getCatalogKnownBundleSet().has(trimmed);
  }

  public static resolveSelectablePresetBundle(cand: AppCatalogCandidate): string {
    const pb: string = (cand.presetBundleName ?? '').trim();
    if (pb.length > 0 && VpnConfigRules.isValidBundleName(pb)) {
      return pb;
    }
    const vb: string = cand.verifiedBundleName.trim();
    if (vb.length > 0 && VpnConfigRules.isValidBundleName(vb)) {
      return vb;
    }
    const rb: string = (cand.referenceBundleName ?? '').trim();
    if (rb.length > 0 && VpnConfigRules.isValidBundleName(rb)) {
      return rb;
    }
    return '';
  }

  public getCandidateByPresetBundleName(exactBundleName: string): AppCatalogCandidate | null {
    const trimmed: string = exactBundleName.trim();
    if (trimmed.length === 0) {
      return null;
    }
    for (let i = 0; i < this.baseCandidates.length; i++) {
      const c: AppCatalogCandidate = this.baseCandidates[i];
      if (
        c.presetBundleName === trimmed ||
        c.verifiedBundleName === trimmed ||
        c.referenceBundleName === trimmed
      ) {
        return c;
      }
    }
    return null;
  }

  public getSelectablePresetCandidates(): Array<AppCatalogCandidate> {
    const out: Array<AppCatalogCandidate> = [];
    for (let i = 0; i < this.baseCandidates.length; i++) {
      if (AppSearchEngine.resolveSelectablePresetBundle(this.baseCandidates[i]).length > 0) {
        out.push(this.baseCandidates[i]);
      }
    }
    return out;
  }

  public getCandidateByName(name: string): AppCatalogCandidate | null {
    const norm: string = AppSearchEngine.normalizeQuery(name);
    for (let i = 0; i < this.baseCandidates.length; i++) {
      if (AppSearchEngine.normalizeQuery(this.baseCandidates[i].name) === norm) {
        return this.baseCandidates[i];
      }
    }
    return null;
  }

  private static readonly TRAD_CHARS: string = '臉書網紅領維電報紙飛機郵雲盤圖樂頻譯曆蘋覽軟亞馬遜聲訊騰書記議會團寶東穀雙際國連藍牆貝視體遊戲線廣課資動畫貓魚開發車鐵攜豬縱橫餓麼買賣銀閃點評讀輕頭條愛藝優極';
  private static readonly SIMP_CHARS: string = '脸书网红领维电报纸飞机邮云盘图乐频译历苹览软亚马逊声讯腾书记议会团宝东谷双际国连蓝墙贝视体游戏线广课资动画猫鱼开发车铁携猪纵横饿么买卖银闪点评读轻头条爱艺优极';

  /**
   * Normalizes user search input:
   * - Full-width ASCII (FF01..FF5E) -> half-width ASCII (e.g. Ｘ -> x, ＦＢ -> fb, ＋ -> +)
   * - Full-width space (3000) -> ASCII space
   * - Common Traditional Chinese -> Simplified Chinese (e.g. 臉書 -> 脸书, 推特網 -> 推特网, 維基百科 -> 维基百科)
   * - Trim & collapse consecutive whitespace
   * - Lowercase
   */
  public static normalizeQuery(raw: string): string {
    let out: string = '';
    for (let i = 0; i < raw.length; i++) {
      const code: number = raw.charCodeAt(i);
      if (code === 0x3000) {
        out += ' ';
      } else if (code >= 0xff01 && code <= 0xff5e) {
        out += String.fromCharCode(code - 0xfee0);
      } else {
        const ch: string = raw.charAt(i);
        const tIdx: number = AppSearchEngine.TRAD_CHARS.indexOf(ch);
        if (tIdx >= 0 && tIdx < AppSearchEngine.SIMP_CHARS.length) {
          out += AppSearchEngine.SIMP_CHARS.charAt(tIdx);
        } else {
          out += ch;
        }
      }
    }
    return out.trim().replace(/\s+/g, ' ').toLowerCase();
  }

  public static compactNormalized(norm: string): string {
    return norm.replace(/\s+/g, '');
  }

  public search(
    rawQuery: string,
    categoryFilter: string = 'all',
    verifiedOverrides: Array<VerifiedAppIdentityRecord> = [],
    localAliases: Array<LocalUserAliasRecord> = [],
    batchOneOnly: boolean = false
  ): Array<AppSearchResultItem> {
    const normQuery: string = AppSearchEngine.normalizeQuery(rawQuery);
    const compactQuery: string = AppSearchEngine.compactNormalized(normQuery);
    const results: Array<AppSearchResultItem> = [];

    for (let i = 0; i < this.baseCandidates.length; i++) {
      const cand: AppCatalogCandidate = this.baseCandidates[i];
      if (categoryFilter !== 'all' && categoryFilter.length > 0 && cand.category !== categoryFilter) {
        continue;
      }
      if (batchOneOnly && cand.priorityBatch !== 1) {
        continue;
      }

      const identity = this.resolveIdentity(cand, verifiedOverrides);

      if (normQuery.length === 0) {
        const browseScore: number = cand.priorityBatch === 1 ? 500 : (cand.priorityBatch === 2 ? 300 : 100);
        results.push({
          candidate: cand,
          effectiveIdentityStatus: identity.status,
          effectiveBundleName: identity.bundleName,
          effectiveIdentitySourceZh: identity.sourceZh,
          installStateZh: identity.installStateZh,
          matchScore: browseScore - i,
          matchKind: 'browse',
          matchedTerm: ''
        });
        continue;
      }

      const evalMatch = this.scoreCandidate(cand, normQuery, compactQuery, localAliases);
      if (evalMatch.score > 0) {
        results.push({
          candidate: cand,
          effectiveIdentityStatus: identity.status,
          effectiveBundleName: identity.bundleName,
          effectiveIdentitySourceZh: identity.sourceZh,
          installStateZh: identity.installStateZh,
          matchScore: evalMatch.score,
          matchKind: evalMatch.kind,
          matchedTerm: evalMatch.term
        });
      }
    }

    results.sort((a: AppSearchResultItem, b: AppSearchResultItem) => {
      if (b.matchScore !== a.matchScore) {
        return b.matchScore - a.matchScore;
      }
      if (a.candidate.priorityBatch !== b.candidate.priorityBatch) {
        return a.candidate.priorityBatch - b.candidate.priorityBatch;
      }
      if (a.candidate.name.length !== b.candidate.name.length) {
        return a.candidate.name.length - b.candidate.name.length;
      }
      return a.candidate.stableId < b.candidate.stableId ? -1 : (a.candidate.stableId > b.candidate.stableId ? 1 : 0);
    });

    return results;
  }

  public getBatchOneQuickStrip(
    verifiedOverrides: Array<VerifiedAppIdentityRecord> = []
  ): Array<AppSearchResultItem> {
    const priorityNames: Array<string> = [
      'QQ',
      '微信',
      'WhatsApp',
      'Facebook',
      'X',
      'Instagram',
      'Messenger',
      'Threads',
      'Reddit',
      'ChatGPT',
      'Google 搜索',
      '华为浏览器',
      '企业微信',
      'YouTube',
      'Gemini',
      'QQ音乐'
    ];
    return this.buildResultListByNames(priorityNames, verifiedOverrides);
  }

  /**
   * Compact 6-app shortcut grid for the primary SplitTunnel card (keeps first screen clean
   * while making QQ, WeChat, WhatsApp, Facebook, X, and Instagram reachable in 1 tap).
   */
  public getPrimaryQuickShortcuts(
    verifiedOverrides: Array<VerifiedAppIdentityRecord> = []
  ): Array<AppSearchResultItem> {
    const names: Array<string> = [
      'QQ',
      '微信',
      'WhatsApp',
      'Facebook',
      'X',
      'Instagram'
    ];
    return this.buildResultListByNames(names, verifiedOverrides);
  }

  /**
   * Curated mainstream overseas & common apps opened via「更多应用」on the SplitTunnel screen,
   * using the exact same single-app option card as search results (never a 6-category toggle wall).
   */
  public getMoreCommonApps(
    verifiedOverrides: Array<VerifiedAppIdentityRecord> = []
  ): Array<AppSearchResultItem> {
    const names: Array<string> = [
      'Messenger',
      'Threads',
      'Reddit',
      'YouTube',
      'ChatGPT',
      'Gemini',
      'Claude',
      'Grok',
      'Telegram',
      'Discord',
      'Signal',
      'LINE',
      'Snapchat',
      'LinkedIn',
      'Pinterest',
      'Bluesky',
      'TikTok',
      'Netflix',
      'Twitch',
      'Spotify',
      'Disney+',
      'Prime Video',
      'Apple Music',
      'Microsoft Copilot',
      'Perplexity',
      'Google 搜索',
      'Gmail',
      'Outlook',
      'Microsoft Teams',
      'Slack',
      'Zoom Workplace',
      'Notion',
      'Dropbox',
      'OneDrive',
      'GitHub',
      'GitLab',
      'Steam',
      'Amazon',
      'eBay',
      'Wikipedia',
      'Google Maps',
      'Google Drive',
      'Google Photos',
      'Google 翻译',
      '华为浏览器',
      '企业微信'
    ];
    return this.buildResultListByNames(names, verifiedOverrides);
  }

  /**
   * Result items for an explicit list of catalog ids, in the given order. Ids that are not catalog
   * apps (for example ids of other list kinds) are skipped; nothing is searched or guessed.
   */
  public getAppsByStableIds(
    stableIds: Array<string>,
    verifiedOverrides: Array<VerifiedAppIdentityRecord> = []
  ): Array<AppSearchResultItem> {
    const out: Array<AppSearchResultItem> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < stableIds.length; i++) {
      const id: string = stableIds[i];
      if (seen.has(id)) {
        continue;
      }
      seen.add(id);
      const cand: AppCatalogCandidate | null = this.getCandidateById(id);
      if (cand === null) {
        continue;
      }
      const identity: IdentityResolution = this.resolveIdentity(cand, verifiedOverrides);
      out.push({
        candidate: cand,
        effectiveIdentityStatus: identity.status,
        effectiveBundleName: identity.bundleName,
        effectiveIdentitySourceZh: identity.sourceZh,
        installStateZh: identity.installStateZh,
        matchScore: 1000 - i,
        matchKind: 'browse',
        matchedTerm: ''
      });
    }
    return out;
  }

  private buildResultListByNames(
    names: Array<string>,
    verifiedOverrides: Array<VerifiedAppIdentityRecord>
  ): Array<AppSearchResultItem> {
    const out: Array<AppSearchResultItem> = [];
    for (let i = 0; i < names.length; i++) {
      const cand: AppCatalogCandidate | null = this.getCandidateByName(names[i]);
      if (cand === null) {
        continue;
      }
      const identity = this.resolveIdentity(cand, verifiedOverrides);
      out.push({
        candidate: cand,
        effectiveIdentityStatus: identity.status,
        effectiveBundleName: identity.bundleName,
        effectiveIdentitySourceZh: identity.sourceZh,
        installStateZh: identity.installStateZh,
        matchScore: 1000 - i,
        matchKind: 'browse',
        matchedTerm: ''
      });
    }
    return out;
  }

  /**
   * Builds a strictly privacy-preserving anonymous suggestion draft containing ONLY the public app name
   * entered by the user — ZERO device identifiers, ZERO installed app list, ZERO search history.
   */
  public static buildAnonymousSuggestionDraft(rawPublicAppName: string): AnonymousAppSuggestionDraft | null {
    const cleaned: string = rawPublicAppName.trim().replace(/[\r\n\t]+/g, ' ').substring(0, 48);
    if (cleaned.length === 0) {
      return null;
    }
    return {
      schemaVersion: 1,
      publicAppName: cleaned,
      catalogVersion: APP_CATALOG_VERSION,
      platformNote: 'HarmonyOS 7.0 (API 26)',
      privacyNoticeZh: '仅包含用户主动填写的公开应用名称；不包含设备标识、已安装应用清单、搜索历史或任何网络凭据。'
    };
  }

  private resolveIdentity(
    cand: AppCatalogCandidate,
    overrides: Array<VerifiedAppIdentityRecord>
  ): IdentityResolution {
    for (let i = 0; i < overrides.length; i++) {
      const ov: VerifiedAppIdentityRecord = overrides[i];
      if (ov.stableId === cand.stableId && VpnConfigRules.isValidBundleName(ov.bundleName)) {
        return {
          status: 'device_verified',
          bundleName: ov.bundleName.trim(),
          sourceZh: ov.sourceZh.length > 0 ? ov.sourceZh : '已核验鸿蒙真实应用身份',
          installStateZh: '安装状态未知（API 26 普通权限不扫描全机清单）'
        };
      }
    }
    if (cand.identityStatus === 'device_verified' && VpnConfigRules.isValidBundleName(cand.verifiedBundleName)) {
      return {
        status: 'device_verified',
        bundleName: cand.verifiedBundleName,
        sourceZh: cand.identitySourceZh,
        installStateZh: cand.verifiedBundleName === 'com.huawei.hmos.browser'
          ? '系统浏览器（真机实测已验证）'
          : '安装状态未知（API 26 普通权限不扫描全机清单）'
      };
    }
    return {
      status: 'unverified_candidate',
      bundleName: '',
      sourceZh: cand.identitySourceZh,
      installStateZh: '安装状态未知（绝不等同于未安装）'
    };
  }

  private scoreCandidate(
    cand: AppCatalogCandidate,
    normQuery: string,
    compactQuery: string,
    localAliases: Array<LocalUserAliasRecord>
  ): CandidateMatchScore {
    const normName: string = AppSearchEngine.normalizeQuery(cand.name);
    const compactName: string = AppSearchEngine.compactNormalized(normName);
    const normPyFull: string = AppSearchEngine.normalizeQuery(cand.pinyinFull);
    const normPyInit: string = AppSearchEngine.normalizeQuery(cand.pinyinInitials);
    const batchBonus: number = cand.priorityBatch === 1 ? 15 : (cand.priorityBatch === 2 ? 5 : 0);

    // 1. Exact formal name match (e.g. "QQ", "ｑＱ", "WHATSAPP", "微信", "TIM", "QQ浏览器")
    if (normName === normQuery) {
      return { score: 1000 + batchBonus, kind: 'exact_name', term: cand.name };
    }

    // 2. Exact catalog alias or user local alias match (e.g. "WA", "腾讯QQ", "WeChat", "weixin", "企微", "B站", "谷歌地图", "GPT", "qq mail")
    for (let i = 0; i < cand.aliases.length; i++) {
      const aNorm: string = AppSearchEngine.normalizeQuery(cand.aliases[i]);
      if (aNorm === normQuery) {
        return { score: 960 + batchBonus, kind: 'exact_alias', term: cand.aliases[i] };
      }
    }
    for (let i = 0; i < localAliases.length; i++) {
      if (localAliases[i].stableId === cand.stableId) {
        const laNorm: string = AppSearchEngine.normalizeQuery(localAliases[i].alias);
        if (laNorm === normQuery) {
          return { score: 955 + batchBonus, kind: 'exact_alias', term: localAliases[i].alias };
        }
      }
    }

    // 3. Space-collapsed exact name or alias match (e.g. "QQ 音乐" -> "QQ音乐", "qqmail" -> "QQ Mail")
    if (compactName === compactQuery) {
      return { score: 930 + batchBonus, kind: 'exact_compact', term: cand.name };
    }
    for (let i = 0; i < cand.aliases.length; i++) {
      const aCompact: string = AppSearchEngine.compactNormalized(AppSearchEngine.normalizeQuery(cand.aliases[i]));
      if (aCompact === compactQuery) {
        return { score: 910 + batchBonus, kind: 'exact_compact', term: cand.aliases[i] };
      }
    }

    // Strict single-character ASCII guard (e.g. "X" / "x" / "Ｘ"):
    // Exact name or exact alias matches above win cleanly; NEVER falsely prefix/substring-match
    // unrelated names like Firefox, Netflix, Dropbox, or Xbox.
    if (compactQuery.length === 1 && /^[a-z0-9]$/.test(compactQuery)) {
      return { score: 0, kind: 'browse', term: '' };
    }

    // 4. Exact pinyin full or initials match (e.g. "weixin", "wx", "qywx", "qqyy", "gpt")
    if (normPyFull === compactQuery && compactQuery.length >= 2) {
      return { score: 890 + batchBonus, kind: 'exact_pinyin', term: cand.pinyinFull };
    }
    if (normPyInit === compactQuery && compactQuery.length >= 2) {
      return { score: 870 + batchBonus, kind: 'exact_pinyin', term: cand.pinyinInitials };
    }

    // 5. Prefix match on name / compact name
    if (normName.startsWith(normQuery) || compactName.startsWith(compactQuery)) {
      return { score: 650 + batchBonus, kind: 'prefix_name', term: cand.name };
    }

    // 6. Prefix match on aliases or pinyin (only for queries >= 2 chars to avoid single-letter noise)
    if (compactQuery.length >= 2) {
      for (let i = 0; i < cand.aliases.length; i++) {
        const aNorm: string = AppSearchEngine.normalizeQuery(cand.aliases[i]);
        const aCompact: string = AppSearchEngine.compactNormalized(aNorm);
        if (aNorm.startsWith(normQuery) || aCompact.startsWith(compactQuery)) {
          return { score: 600 + batchBonus, kind: 'prefix_alias', term: cand.aliases[i] };
        }
      }
      if (normPyFull.startsWith(compactQuery)) {
        return { score: 560 + batchBonus, kind: 'prefix_alias', term: cand.pinyinFull };
      }
      if (normPyInit.startsWith(compactQuery)) {
        return { score: 540 + batchBonus, kind: 'prefix_alias', term: cand.pinyinInitials };
      }
    }

    // 7. Substring match on name, aliases, or local aliases (queries >= 2 chars, or CJK >= 1 char)
    const allowShortCjk: boolean = compactQuery.length === 1 && compactQuery.charCodeAt(0) > 0x7f;
    if (compactQuery.length >= 2 || allowShortCjk) {
      if (normName.indexOf(normQuery) >= 0 || compactName.indexOf(compactQuery) >= 0) {
        return { score: 420 + batchBonus, kind: 'substring', term: cand.name };
      }
      for (let i = 0; i < cand.aliases.length; i++) {
        const aNorm: string = AppSearchEngine.normalizeQuery(cand.aliases[i]);
        const aCompact: string = AppSearchEngine.compactNormalized(aNorm);
        if (aNorm.indexOf(normQuery) >= 0 || aCompact.indexOf(compactQuery) >= 0) {
          return { score: 380 + batchBonus, kind: 'substring', term: cand.aliases[i] };
        }
      }
      for (let i = 0; i < localAliases.length; i++) {
        if (localAliases[i].stableId === cand.stableId) {
          const laNorm: string = AppSearchEngine.normalizeQuery(localAliases[i].alias);
          if (laNorm.indexOf(normQuery) >= 0) {
            return { score: 370 + batchBonus, kind: 'substring', term: localAliases[i].alias };
          }
        }
      }
    }

    return { score: 0, kind: 'browse', term: '' };
  }
}

interface IdentityResolution {
  status: CatalogIdentityStatus;
  bundleName: string;
  sourceZh: string;
  installStateZh: string;
}

interface CandidateMatchScore {
  score: number;
  kind: AppSearchMatchKind;
  term: string;
}
