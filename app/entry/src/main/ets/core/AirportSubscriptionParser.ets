import { Sanitizer } from '../common/Sanitizer';
import { ProfileConfigManager } from './ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  ProxyTransportType,
  RealityProfile,
  TransportProfile
} from './ProfileConfigManager';

export interface StructuredNodeEntry {
  displayName: string;
  profile: AuthorizedOutboundProfile | null;
  failureReason: string;
}

export type ClashRuleMappedAction = 'direct' | 'proxy' | 'reject' | 'unsupported';

export type ClashGroupRemapChoice = 'skip' | 'follow_primary' | 'direct';

export interface ClashGroupRemapEntry {
  groupName: string;
  remap: ClashGroupRemapChoice;
}

export interface ClashRuleCommitPayload {
  directDomains: Array<string>;
  proxyDomains: Array<string>;
  directExactDomains: Array<string>;
  proxyExactDomains: Array<string>;
}

export interface ClashGroupPreviewItem {
  name: string;
  groupType: string;
  memberCount: number;
  /** True only when rules targeting this group can be migrated equivalently without user remapping. */
  importable: boolean;
  /** True when user can explicitly remap rules targeting this group to follow_primary or direct (default: skip). */
  requiresGroupRemap?: boolean;
  defaultRemap?: ClashGroupRemapChoice;
  appliedRemap?: ClashGroupRemapChoice;
  reason: string;
}

export interface ClashRulePreviewItem {
  rawLine: string;
  ruleType: string;
  pattern: string;
  target: string;
  mappedAction: ClashRuleMappedAction;
  importable: boolean;
  reason: string;
  conflictsWithExisting: boolean;
  conflictDetail: string;
}

export interface ClashStructuredRuleEntry {
  ruleType: string;
  pattern: string;
  target: string;
  /** Redacted & display-capped text strictly for UI preview; never re-parsed during reconciliation. */
  displayRawLine: string;
}

export interface ClashCompatibilityPreview {
  hasProxyGroups: boolean;
  hasRules: boolean;
  groups: Array<ClashGroupPreviewItem>;
  rules: Array<ClashRulePreviewItem>;
  /** Bounded structured parsed rules kept separate from display-truncated `rules` for lossless remap & conflict re-evaluation. */
  structuredRules?: Array<ClashStructuredRuleEntry>;
  /** Sanitized raw rule lines preserved for backward-compatible diagnostics/callers. */
  rawRuleLines?: Array<string>;
  /** Total rule lines encountered in the source document before preview/structured caps. */
  totalRuleCount?: number;
  /** Number of rules omitted because source exceeded MAX_STRUCTURED_RULES cap (0 when none truncated). */
  truncatedStructuredRuleCount?: number;
  /** Number of importable domain rules omitted because MAX_IMPORTABLE_DOMAINS cap was reached. */
  cappedImportableDomainCount?: number;
  /** DOMAIN-SUFFIX direct rules (matches domain and subdomains). */
  importableDirectDomains: Array<string>;
  /** DOMAIN-SUFFIX proxy rules (matches domain and subdomains). */
  importableProxyDomains: Array<string>;
  /** Exact DOMAIN direct rules (matches exact host only, never subdomains). */
  importableDirectExactDomains: Array<string>;
  /** Exact DOMAIN proxy rules (matches exact host only, never subdomains). */
  importableProxyExactDomains: Array<string>;
  skippedRuleCount: number;
  conflictCount: number;
  summaryZh: string;
  warnings: Array<string>;
}

export type ClashGroupKind = 'select' | 'url-test' | 'fallback' | 'load-balance' | 'relay' | 'unknown';

/**
 * How a Clash group maps onto this app (one primary node plus per-app/per-service nodes):
 * - manual_select: the user picks a member, which becomes the primary node;
 * - on_demand_pick: the on-demand smart pick inside the group (no background tests);
 * - failover_list: the members, in order, as the failover backup list;
 * - user_decides: no equivalent (load-balance); the user chooses "treat as select" or "skip";
 * - unsupported: cannot be used (relay, cycles, no nodes, ambiguous names).
 */
export type ClashGroupMapping = 'manual_select' | 'on_demand_pick' | 'failover_list' | 'user_decides' | 'unsupported';

export type ClashGroupEquivalence = 'equivalent' | 'partial' | 'not_equivalent';

export type ClashGroupIssueCode =
  | 'DUPLICATE_NAME'
  | 'NAME_COLLIDES_NODE'
  | 'NAME_COLLIDES_BUILTIN'
  | 'CYCLE'
  | 'INVALID_REF'
  | 'EMPTY'
  | 'RELAY'
  | 'PROVIDER_NOT_LOADED'
  | 'BAD_FILTER'
  | 'NESTED_FLATTENED'
  | 'HAS_DIRECT_OR_REJECT'
  | 'AUTO_PROBE_IGNORED'
  | 'TOO_MANY_MEMBERS'
  | 'UNKNOWN_TYPE';

export interface ClashGroupModelGroup {
  /** Display name (sanitized). */
  name: string;
  kind: ClashGroupKind;
  rawType: string;
  /** Members as listed (raw names, used only to resolve nodes during import). */
  memberRefs: Array<string>;
  providerRefs: Array<string>;
  /** Nodes the group can use, nested groups expanded in order, each once (raw names). */
  leafNodeNames: Array<string>;
  nestedGroupNames: Array<string>;
  includesDirect: boolean;
  includesReject: boolean;
  mapping: ClashGroupMapping;
  equivalence: ClashGroupEquivalence;
  issues: Array<ClashGroupIssueCode>;
  /** Only whether a probe address was given; the address itself is never kept or requested. */
  hasHealthCheckUrl: boolean;
  strategy: string;
  ruleTargetCount: number;
}

export type ClashRuleRefIssueCode = 'UNKNOWN_TARGET' | 'UNREACHABLE_AFTER_MATCH' | 'TARGET_UNSUPPORTED';

export interface ClashRuleRefIssue {
  index: number;
  target: string;
  code: ClashRuleRefIssueCode;
}

export interface ClashGroupModelResult {
  groups: Array<ClashGroupModelGroup>;
  nodeNames: Array<string>;
  providerNames: Array<string>;
  /** Providers that name a download address (never requested). */
  providersWithUrlCount: number;
  duplicateGroupNames: Array<string>;
  ruleCount: number;
  unreachableRuleCount: number;
  ruleIssues: Array<ClashRuleRefIssue>;
  truncated: boolean;
}

export const CLASH_GROUP_MAX_GROUPS: number = 64;
export const CLASH_GROUP_MAX_LEAVES: number = 500;
export const CLASH_GROUP_MAX_RULES: number = 5000;
const CLASH_BUILTIN_TARGETS: Array<string> = ['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE'];
const CLASH_ISSUE_ORDER: Array<ClashGroupIssueCode> = [
  'DUPLICATE_NAME', 'NAME_COLLIDES_NODE', 'NAME_COLLIDES_BUILTIN', 'CYCLE', 'INVALID_REF', 'EMPTY', 'RELAY',
  'PROVIDER_NOT_LOADED', 'BAD_FILTER', 'NESTED_FLATTENED', 'HAS_DIRECT_OR_REJECT', 'AUTO_PROBE_IGNORED',
  'TOO_MANY_MEMBERS', 'UNKNOWN_TYPE'
];

interface ClashYamlItem {
  scalars: Map<string, string>;
  lists: Map<string, Array<string>>;
}

interface ClashFilterCompileResult {
  ok: boolean;
  re: RegExp | null;
}

interface ClashExpandState {
  leaves: Array<string>;
  seen: Set<string>;
  includesDirect: boolean;
  includesReject: boolean;
}

export interface StructuredSubscriptionParseResult {
  matchedFormat: 'none' | 'clash_yaml' | 'singbox_json' | 'sip008_json';
  entries: Array<StructuredNodeEntry>;
  clashCompatibility?: ClashCompatibilityPreview;
  clashGroupModel?: ClashGroupModelResult;
}

export interface QrDeepLinkUnwrapResult {
  unwrapped: boolean;
  schemeLabel: string;
  targetText: string;
  suggestedName: string;
  rejectedReason: string;
}

export interface ParsedSubscriptionQuota {
  uploadBytes: number;
  downloadBytes: number;
  totalBytes: number;
  expireAtSec: number;
}

export interface ParsedWsPathResult {
  path: string;
  maxEarlyData: number;
  earlyDataHeaderName: string;
}

interface RawYamlProxyMap {
  scalars: Map<string, string>;
  arrays: Map<string, Array<string>>;
  nested: Map<string, Map<string, string>>;
  nestedHeaders: Map<string, string>;
}

interface SingBoxRawTls {
  enabled?: boolean;
  server_name?: string;
  insecure?: boolean;
  alpn?: Array<string> | string;
  utls?: SingBoxRawUtls;
  reality?: SingBoxRawReality;
}

interface SingBoxRawUtls {
  enabled?: boolean;
  fingerprint?: string;
}

interface SingBoxRawReality {
  enabled?: boolean;
  public_key?: string;
  short_id?: string;
}

interface SingBoxRawWsHeaders {
  Host?: string;
  host?: string;
}

interface SingBoxRawTransport {
  type?: string;
  path?: string;
  host?: string | Array<string>;
  headers?: SingBoxRawWsHeaders;
  service_name?: string;
  max_early_data?: number;
  early_data_header_name?: string;
}

interface SingBoxRawObfs {
  type?: string;
  password?: string;
}

interface SingBoxRawOutbound {
  type?: string;
  tag?: string;
  server?: string;
  server_port?: number | string;
  password?: string;
  uuid?: string;
  flow?: string;
  security?: string;
  alter_id?: number | string;
  method?: string;
  plugin?: string;
  plugin_opts?: string;
  congestion_control?: string;
  udp_relay_mode?: string;
  zero_rtt_handshake?: boolean;
  up_mbps?: number | string;
  down_mbps?: number | string;
  obfs?: SingBoxRawObfs;
  transport?: SingBoxRawTransport;
  tls?: SingBoxRawTls;
}

interface SingBoxRawRoot {
  outbounds?: Array<SingBoxRawOutbound>;
}

interface Sip008RawServer {
  remarks?: string;
  server?: string;
  server_port?: number | string;
  password?: string;
  method?: string;
  plugin?: string;
  plugin_opts?: string;
}

interface Sip008RawRoot {
  version?: number;
  servers?: Array<Sip008RawServer>;
}

/**
 * Pure-ArkTS, zero-dependency parser for mainstream airport subscription formats & QR deep links:
 * - Clash / Mihomo YAML (`proxies:` — both block YAML and inline flow-map `- { ... }` syntax)
 * - sing-box JSON (`{ "outbounds": [...] }`)
 * - Shadowsocks SIP008 JSON (`{ "version": 1, "servers": [...] }`)
 * - Airport subscription QR deep links (`sub://`, `clash://install-config?url=...`,
 *   `sing-box://import-remote-profile?url=...`, `hiddify://import/...`)
 * - Airport response headers (`Subscription-Userinfo`, `Profile-Title`, `Content-Disposition`)
 *
 * Security guarantees:
 * - Zero network requests, zero clipboard access, zero logging of raw credentials/URLs.
 * - Rejects plaintext `http://` even when wrapped inside `sub://` / `clash://` / `sing-box://`.
 */
export class AirportSubscriptionParser {
  /**
   * Unwraps airport subscription QR deep links into their underlying HTTPS subscription URL
   * while rejecting plaintext HTTP and never auto-fetching.
   */
  public static unwrapQrOrDeepLink(
    rawInput: string,
    decodeBase64Fn: (raw: string) => string | null
  ): QrDeepLinkUnwrapResult {
    const cleaned: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');
    const lower: string = cleaned.toLowerCase();

    // 1. Shadowrocket / V2Board QR: sub://<base64-or-base64url-https-url>[#name]
    if (lower.startsWith('sub://')) {
      const rest: string = cleaned.substring(6);
      const hashIdx: number = rest.indexOf('#');
      const b64Part: string = (hashIdx >= 0 ? rest.substring(0, hashIdx) : rest).trim();
      const fragName: string = hashIdx >= 0 ? AirportSubscriptionParser.safeDecodeUri(rest.substring(hashIdx + 1)) : '';
      const decoded: string | null = decodeBase64Fn(b64Part);
      if (decoded === null || decoded.trim().length === 0) {
        return {
          unwrapped: true,
          schemeLabel: 'sub://',
          targetText: '',
          suggestedName: fragName,
          rejectedReason: 'sub:// 订阅二维码内容 Base64 解码失败。'
        };
      }
      const targetUrl: string = decoded.trim();
      if (/^http:\/\//i.test(targetUrl)) {
        return {
          unwrapped: true,
          schemeLabel: 'sub://',
          targetText: targetUrl,
          suggestedName: fragName,
          rejectedReason: '已拒绝 sub:// 内嵌的明文 HTTP 订阅地址，仅支持加密 HTTPS 订阅。'
        };
      }
      if (!/^https:\/\//i.test(targetUrl)) {
        return {
          unwrapped: true,
          schemeLabel: 'sub://',
          targetText: '',
          suggestedName: fragName,
          rejectedReason: 'sub:// 二维码解码后不是有效的 HTTPS 订阅地址。'
        };
      }
      return {
        unwrapped: true,
        schemeLabel: 'sub://',
        targetText: targetUrl,
        suggestedName: fragName,
        rejectedReason: ''
      };
    }

    // 2. Clash / ClashBox / Mihomo / sing-box one-click & QR subscribe:
    //    clash://install-config?url=https%3A%2F%2F...&name=...
    //    clashmeta://install-config?url=...
    //    mihomo://install-config?url=...
    //    sing-box://import-remote-profile?url=https%3A%2F%2F...#name
    if (
      lower.startsWith('clash://') ||
      lower.startsWith('clashmeta://') ||
      lower.startsWith('mihomo://') ||
      lower.startsWith('sing-box://')
    ) {
      const schemePrefix: string = cleaned.substring(0, cleaned.indexOf('://') + 3).toLowerCase();
      const hashIdx: number = cleaned.indexOf('#');
      const noHash: string = hashIdx >= 0 ? cleaned.substring(0, hashIdx) : cleaned;
      const fragName: string = hashIdx >= 0 ? AirportSubscriptionParser.safeDecodeUri(cleaned.substring(hashIdx + 1)) : '';
      const qIdx: number = noHash.indexOf('?');
      if (qIdx < 0) {
        return {
          unwrapped: true,
          schemeLabel: schemePrefix,
          targetText: '',
          suggestedName: fragName,
          rejectedReason: `${schemePrefix} 订阅链接缺少 url 参数。`
        };
      }
      const params: Map<string, string> = AirportSubscriptionParser.parseSimpleQuery(noHash.substring(qIdx + 1));
      const extractedUrl: string = (params.get('url') ?? '').trim();
      const paramName: string = (params.get('name') ?? '').trim();
      const finalName: string = paramName.length > 0 ? paramName : fragName;
      if (extractedUrl.length === 0) {
        return {
          unwrapped: true,
          schemeLabel: schemePrefix,
          targetText: '',
          suggestedName: finalName,
          rejectedReason: `${schemePrefix} 订阅链接未包含有效的订阅地址。`
        };
      }
      if (/^http:\/\//i.test(extractedUrl)) {
        return {
          unwrapped: true,
          schemeLabel: schemePrefix,
          targetText: extractedUrl,
          suggestedName: finalName,
          rejectedReason: `已拒绝 ${schemePrefix} 内嵌的明文 HTTP 订阅地址，仅支持加密 HTTPS 订阅。`
        };
      }
      if (!/^https:\/\//i.test(extractedUrl)) {
        return {
          unwrapped: true,
          schemeLabel: schemePrefix,
          targetText: '',
          suggestedName: finalName,
          rejectedReason: `${schemePrefix} 内嵌地址不是加密 HTTPS 订阅地址。`
        };
      }
      return {
        unwrapped: true,
        schemeLabel: schemePrefix,
        targetText: extractedUrl,
        suggestedName: finalName,
        rejectedReason: ''
      };
    }

    // 3. Hiddify QR: hiddify://import/https://...#name
    if (lower.startsWith('hiddify://import/')) {
      const rest: string = cleaned.substring('hiddify://import/'.length);
      const hashIdx: number = rest.indexOf('#');
      const urlCandidate: string = (hashIdx >= 0 ? rest.substring(0, hashIdx) : rest).trim();
      const fragName: string = hashIdx >= 0 ? AirportSubscriptionParser.safeDecodeUri(rest.substring(hashIdx + 1)) : '';
      if (/^http:\/\//i.test(urlCandidate)) {
        return {
          unwrapped: true,
          schemeLabel: 'hiddify://',
          targetText: urlCandidate,
          suggestedName: fragName,
          rejectedReason: '已拒绝 hiddify:// 内嵌的明文 HTTP 订阅地址，仅支持加密 HTTPS 订阅。'
        };
      }
      if (/^https:\/\//i.test(urlCandidate)) {
        return {
          unwrapped: true,
          schemeLabel: 'hiddify://',
          targetText: urlCandidate,
          suggestedName: fragName,
          rejectedReason: ''
        };
      }
      return {
        unwrapped: true,
        schemeLabel: 'hiddify://',
        targetText: '',
        suggestedName: fragName,
        rejectedReason: 'hiddify:// 链接中未包含有效的 HTTPS 订阅地址。'
      };
    }

    return {
      unwrapped: false,
      schemeLabel: '',
      targetText: cleaned,
      suggestedName: '',
      rejectedReason: ''
    };
  }

  public static isClashYamlSubscription(text: string): boolean {
    const trimmed: string = text.trim().replace(/^\uFEFF/, '');
    if (trimmed.length < 16 || trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return false;
    }
    return /(^|\r?\n)proxies\s*:\s*(#[^\r\n]*)?(\r?\n|$)/i.test(trimmed);
  }

  public static isSingBoxJsonSubscription(text: string): boolean {
    const trimmed: string = text.trim().replace(/^\uFEFF/, '');
    if (!trimmed.startsWith('{') || trimmed.indexOf('"outbounds"') < 0) {
      return false;
    }
    try {
      const obj: SingBoxRawRoot = JSON.parse(trimmed) as SingBoxRawRoot;
      return Array.isArray(obj.outbounds) && obj.outbounds.length > 0;
    } catch (_err) {
      return false;
    }
  }

  public static isSip008JsonSubscription(text: string): boolean {
    const trimmed: string = text.trim().replace(/^\uFEFF/, '');
    if (!trimmed.startsWith('{') || trimmed.indexOf('"servers"') < 0) {
      return false;
    }
    try {
      const obj: Sip008RawRoot = JSON.parse(trimmed) as Sip008RawRoot;
      return Array.isArray(obj.servers) && obj.servers.length > 0;
    } catch (_err) {
      return false;
    }
  }

  public static parseStructuredSubscription(text: string): StructuredSubscriptionParseResult {
    if (AirportSubscriptionParser.isSingBoxJsonSubscription(text)) {
      return {
        matchedFormat: 'singbox_json',
        entries: AirportSubscriptionParser.parseSingBoxJsonOutbounds(text)
      };
    }
    if (AirportSubscriptionParser.isSip008JsonSubscription(text)) {
      return {
        matchedFormat: 'sip008_json',
        entries: AirportSubscriptionParser.parseSip008JsonServers(text)
      };
    }
    if (AirportSubscriptionParser.isClashYamlSubscription(text)) {
      return {
        matchedFormat: 'clash_yaml',
        entries: AirportSubscriptionParser.parseClashYamlProxies(text),
        clashCompatibility: AirportSubscriptionParser.parseClashCompatibilityPreview(text),
        clashGroupModel: AirportSubscriptionParser.parseClashGroupModel(text)
      };
    }
    return {
      matchedFormat: 'none',
      entries: []
    };
  }

  /**
   * Parses Clash / Mihomo `proxy-groups:` and `rules:` sections into an honest, preview-first
   * compatibility summary.
   *
   * Safety guarantees:
   * - Only semantically safe `DOMAIN` / `DOMAIN-SUFFIX` rules targeting `DIRECT` or proxy groups
   *   are marked importable; `MATCH`/`FINAL`/`RULE-SET`/`GEOIP`/`IP-CIDR`/`PROCESS-NAME`/`REJECT`
   *   are explicitly skipped with clear reasons so nothing silently widens routing scope or switches egress.
   * - Detects conflicts against existing manual direct/proxy domains and internal rule contradictions.
   */
  public static parseClashCompatibilityPreview(
    yamlText: string,
    existingDirectDomains: Array<string> = [],
    existingProxyDomains: Array<string> = [],
    existingDirectExactDomains: Array<string> = [],
    existingProxyExactDomains: Array<string> = [],
    groupRemapOverrides: Array<ClashGroupRemapEntry> = []
  ): ClashCompatibilityPreview {
    const lines: Array<string> = yamlText.replace(/^\uFEFF/, '').split(/\r?\n/);
    const groups: Array<ClashGroupPreviewItem> = AirportSubscriptionParser.parseClashProxyGroups(lines);
    const rawRules: Array<string> = AirportSubscriptionParser.extractClashRuleLines(lines);
    return AirportSubscriptionParser.evaluateClashCompatibility(
      groups,
      rawRules,
      existingDirectDomains,
      existingProxyDomains,
      existingDirectExactDomains,
      existingProxyExactDomains,
      groupRemapOverrides
    );
  }

  /**
   * Re-evaluates group remapping and conflict markers of a parsed ClashCompatibilityPreview
   * against the user's live manual direct/proxy domains (both suffix and exact) and explicit
   * per-group remap choices without re-parsing the full YAML document or truncated preview text.
   */
  public static reconcileClashCompatibilityWithExisting(
    preview: ClashCompatibilityPreview,
    existingDirectDomains: Array<string>,
    existingProxyDomains: Array<string>,
    existingDirectExactDomains: Array<string> = [],
    existingProxyExactDomains: Array<string> = [],
    groupRemapOverrides: Array<ClashGroupRemapEntry> = []
  ): ClashCompatibilityPreview {
    if (preview.structuredRules !== undefined && preview.structuredRules.length > 0) {
      const totalCount: number = preview.totalRuleCount !== undefined && preview.totalRuleCount >= preview.structuredRules.length
        ? preview.totalRuleCount
        : preview.structuredRules.length;
      return AirportSubscriptionParser.evaluateClashCompatibilityStructured(
        preview.groups,
        preview.structuredRules,
        totalCount,
        existingDirectDomains,
        existingProxyDomains,
        existingDirectExactDomains,
        existingProxyExactDomains,
        groupRemapOverrides
      );
    }
    const rawLines: Array<string> = [];
    if (preview.rawRuleLines !== undefined && preview.rawRuleLines.length > 0) {
      for (let i = 0; i < preview.rawRuleLines.length; i++) {
        rawLines.push(preview.rawRuleLines[i]);
      }
    } else {
      for (let i = 0; i < preview.rules.length; i++) {
        const r: ClashRulePreviewItem = preview.rules[i];
        if (r.rawLine.length > 0) {
          rawLines.push(r.rawLine);
        }
      }
    }
    return AirportSubscriptionParser.evaluateClashCompatibility(
      preview.groups,
      rawLines,
      existingDirectDomains,
      existingProxyDomains,
      existingDirectExactDomains,
      existingProxyExactDomains,
      groupRemapOverrides
    );
  }

  private static parseRawClashRuleToStructured(raw: string): ClashStructuredRuleEntry {
    const parts: Array<string> = raw.split(',').map((seg: string) => seg.trim());
    const ruleType: string = parts.length > 0 ? parts[0].toUpperCase() : '';
    const patternRaw: string = parts.length >= 2 ? parts[1] : '';
    const targetRaw: string = parts.length >= 3 ? parts[2] : (parts.length === 2 ? parts[1] : '');
    const cleanPattern: string = (ruleType === 'DOMAIN' || ruleType === 'DOMAIN-SUFFIX')
      ? patternRaw.trim().toLowerCase().replace(/^\.+/, '').substring(0, 255)
      : Sanitizer.redactText(patternRaw).substring(0, 128);
    const cleanTarget: string = Sanitizer.redactText(targetRaw).substring(0, 128);
    return {
      ruleType: ruleType,
      pattern: cleanPattern,
      target: cleanTarget,
      displayRawLine: Sanitizer.redactText(raw).substring(0, 120)
    };
  }

  private static evaluateClashCompatibility(
    baseGroups: Array<ClashGroupPreviewItem>,
    rawRules: Array<string>,
    existingDirectDomains: Array<string>,
    existingProxyDomains: Array<string>,
    existingDirectExactDomains: Array<string>,
    existingProxyExactDomains: Array<string>,
    groupRemapOverrides: Array<ClashGroupRemapEntry>
  ): ClashCompatibilityPreview {
    const MAX_STRUCTURED_RULES: number = 2000;
    const structured: Array<ClashStructuredRuleEntry> = [];
    const cap: number = rawRules.length < MAX_STRUCTURED_RULES ? rawRules.length : MAX_STRUCTURED_RULES;
    for (let i = 0; i < cap; i++) {
      structured.push(AirportSubscriptionParser.parseRawClashRuleToStructured(rawRules[i]));
    }
    return AirportSubscriptionParser.evaluateClashCompatibilityStructured(
      baseGroups,
      structured,
      rawRules.length,
      existingDirectDomains,
      existingProxyDomains,
      existingDirectExactDomains,
      existingProxyExactDomains,
      groupRemapOverrides
    );
  }

  private static evaluateClashCompatibilityStructured(
    baseGroups: Array<ClashGroupPreviewItem>,
    structuredRulesInput: Array<ClashStructuredRuleEntry>,
    sourceTotalRuleCount: number,
    existingDirectDomains: Array<string>,
    existingProxyDomains: Array<string>,
    existingDirectExactDomains: Array<string>,
    existingProxyExactDomains: Array<string>,
    groupRemapOverrides: Array<ClashGroupRemapEntry>
  ): ClashCompatibilityPreview {
    const requestedRemapMap: Map<string, ClashGroupRemapChoice> = new Map<string, ClashGroupRemapChoice>();
    for (let i = 0; i < groupRemapOverrides.length; i++) {
      const entry: ClashGroupRemapEntry = groupRemapOverrides[i];
      const upperKey: string = entry.groupName.trim().toUpperCase();
      if (
        upperKey.length > 0 &&
        (entry.remap === 'skip' || entry.remap === 'follow_primary' || entry.remap === 'direct')
      ) {
        requestedRemapMap.set(upperKey, entry.remap);
      }
    }

    const groups: Array<ClashGroupPreviewItem> = [];
    const remappableGroupMap: Map<string, ClashGroupRemapChoice> = new Map<string, ClashGroupRemapChoice>();
    const unsupportedGroupNamesUpper: Set<string> = new Set<string>();
    const collidingBuiltinGroupNamesUpper: Set<string> = new Set<string>();
    const RESERVED_BUILTINS: Array<string> = ['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS'];
    let skippedRemappableGroupCount: number = 0;

    for (let i = 0; i < baseGroups.length; i++) {
      const g: ClashGroupPreviewItem = baseGroups[i];
      const upperName: string = g.name.trim().toUpperCase();
      const collidesBuiltin: boolean = RESERVED_BUILTINS.indexOf(upperName) >= 0;
      const canRemap: boolean = g.requiresGroupRemap === true && !collidesBuiltin;
      let applied: ClashGroupRemapChoice = 'skip';
      let reason: string = g.reason;
      if (collidesBuiltin && upperName.length > 0) {
        collidingBuiltinGroupNamesUpper.add(upperName);
        unsupportedGroupNamesUpper.add(upperName);
        reason = `策略组名「${g.name}」与 Clash 内置关键字 ${upperName} 重名，存在歧义，已跳过且不会自动映射`;
      } else if (canRemap && upperName.length > 0) {
        const reqChoice: ClashGroupRemapChoice | undefined = requestedRemapMap.get(upperName);
        applied = reqChoice !== undefined ? reqChoice : (g.defaultRemap !== undefined ? g.defaultRemap : 'skip');
        remappableGroupMap.set(upperName, applied);
        if (applied === 'skip') {
          skippedRemappableGroupCount += 1;
        }
      } else if (upperName.length > 0) {
        unsupportedGroupNamesUpper.add(upperName);
      }
      groups.push({
        name: g.name,
        groupType: g.groupType,
        memberCount: g.memberCount,
        importable: collidesBuiltin ? false : g.importable,
        requiresGroupRemap: canRemap,
        defaultRemap: collidesBuiltin ? 'skip' : (g.defaultRemap !== undefined ? g.defaultRemap : 'skip'),
        appliedRemap: applied,
        reason: reason
      });
    }

    const hasProxyGroups: boolean = groups.length > 0;
    const totalRuleCount: number = sourceTotalRuleCount >= structuredRulesInput.length
      ? sourceTotalRuleCount
      : structuredRulesInput.length;
    const truncatedStructuredRuleCount: number = totalRuleCount > structuredRulesInput.length
      ? totalRuleCount - structuredRulesInput.length
      : 0;
    const hasRules: boolean = totalRuleCount > 0;

    const existingDirectSet: Set<string> = new Set<string>();
    for (let i = 0; i < existingDirectDomains.length; i++) {
      const norm: string = existingDirectDomains[i].trim().toLowerCase().replace(/^\.+/, '');
      if (norm.length > 0) {
        existingDirectSet.add(norm);
      }
    }
    const existingDirectExactSet: Set<string> = new Set<string>();
    for (let i = 0; i < existingDirectExactDomains.length; i++) {
      const norm: string = existingDirectExactDomains[i].trim().toLowerCase().replace(/^\.+/, '');
      if (norm.length > 0) {
        existingDirectExactSet.add(norm);
      }
    }
    const existingProxySet: Set<string> = new Set<string>();
    for (let i = 0; i < existingProxyDomains.length; i++) {
      const norm: string = existingProxyDomains[i].trim().toLowerCase().replace(/^\.+/, '');
      if (norm.length > 0) {
        existingProxySet.add(norm);
      }
    }
    const existingProxyExactSet: Set<string> = new Set<string>();
    for (let i = 0; i < existingProxyExactDomains.length; i++) {
      const norm: string = existingProxyExactDomains[i].trim().toLowerCase().replace(/^\.+/, '');
      if (norm.length > 0) {
        existingProxyExactSet.add(norm);
      }
    }

    const rules: Array<ClashRulePreviewItem> = [];
    const preservedStructuredRules: Array<ClashStructuredRuleEntry> = [];
    const preservedRawLines: Array<string> = [];
    const importableDirectDomains: Array<string> = [];
    const importableProxyDomains: Array<string> = [];
    const importableDirectExactDomains: Array<string> = [];
    const importableProxyExactDomains: Array<string> = [];
    const seenDirectSuffix: Set<string> = new Set<string>();
    const seenProxySuffix: Set<string> = new Set<string>();
    const seenDirectExact: Set<string> = new Set<string>();
    const seenProxyExact: Set<string> = new Set<string>();
    const warnings: Array<string> = [];
    if (collidingBuiltinGroupNamesUpper.size > 0) {
      const collidedList: Array<string> = [];
      collidingBuiltinGroupNamesUpper.forEach((n: string) => {
        collidedList.push(n);
      });
      warnings.push(`检测到与内置策略关键字重名的自定义 proxy-groups（${collidedList.join('、')}），相关规则已保守跳过。`);
    }
    let skippedRuleCount: number = truncatedStructuredRuleCount;
    let conflictCount: number = 0;
    let cappedImportableDomainCount: number = 0;
    const MAX_PREVIEW_RULES: number = 200;
    const MAX_PRESERVED_RAW_RULES: number = 1200;
    const MAX_IMPORTABLE_DOMAINS: number = 200;

    for (let i = 0; i < structuredRulesInput.length; i++) {
      const entry: ClashStructuredRuleEntry = structuredRulesInput[i];
      preservedStructuredRules.push({
        ruleType: entry.ruleType,
        pattern: entry.pattern,
        target: entry.target,
        displayRawLine: entry.displayRawLine
      });
      if (preservedRawLines.length < MAX_PRESERVED_RAW_RULES) {
        preservedRawLines.push(entry.displayRawLine);
      }
      const ruleType: string = entry.ruleType.toUpperCase();
      const patternRaw: string = entry.pattern;
      const targetRaw: string = entry.target;
      const targetUpper: string = targetRaw.toUpperCase();

      let mappedAction: ClashRuleMappedAction = 'unsupported';
      let importable: boolean = false;
      let reason: string = '';
      let conflictsWithExisting: boolean = false;
      let conflictDetail: string = '';
      let cleanDomain: string = '';

      if (ruleType === 'DOMAIN' || ruleType === 'DOMAIN-SUFFIX') {
        const isExact: boolean = ruleType === 'DOMAIN';
        cleanDomain = patternRaw.trim().toLowerCase().replace(/^\.+/, '');
        const validDomain: boolean = cleanDomain.length >= 3 &&
          cleanDomain.length <= 253 &&
          /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/.test(cleanDomain);
        if (!validDomain) {
          mappedAction = 'unsupported';
          importable = false;
          reason = '域名格式不规范或包含通配符，已跳过';
        } else {
          // Strict precedence:
          // 1. Custom proxy-groups colliding with built-in DIRECT/REJECT/PASS -> fail closed (ambiguous).
          // 2. Any defined proxy-group (including a custom group literally named PROXY / Proxy / proxy)
          //    takes precedence over the generic PROXY keyword!
          //    - Unsupported group (e.g. relay) -> ALWAYS rejected, NEVER treated as built-in PROXY.
          //    - Remappable group -> strictly obeys remapChoice ('direct' / 'follow_primary' / 'skip').
          // 3. Built-in keywords (case-insensitive): DIRECT, REJECT/REJECT-DROP/PASS, and generic PROXY
          //    (only when NOT shadowed by a defined proxy-group).
          const hasCollidingBuiltinGroup: boolean = collidingBuiltinGroupNamesUpper.has(targetUpper);
          const hasUnsupportedDefinedGroup: boolean = unsupportedGroupNamesUpper.has(targetUpper);
          const remapChoice: ClashGroupRemapChoice | undefined = remappableGroupMap.get(targetUpper);
          const hasRemappableDefinedGroup: boolean = remapChoice !== undefined;

          if (hasCollidingBuiltinGroup) {
            mappedAction = 'unsupported';
            importable = false;
            reason = `目标策略「${targetRaw}」同时存在同名自定义策略组与内置关键字，为避免歧义已保守跳过`;
          } else if (hasUnsupportedDefinedGroup) {
            mappedAction = 'unsupported';
            importable = false;
            reason = `目标策略组「${targetRaw}」属于暂不支持的组类型（如 relay），已拒绝映射`;
          } else if (
            (hasRemappableDefinedGroup && remapChoice === 'direct') ||
            (!hasRemappableDefinedGroup && targetUpper === 'DIRECT')
          ) {
            mappedAction = 'direct';
            importable = true;
            const matchKindText: string = isExact ? '精确主机名，不含子域名' : '含子域名后缀';
            reason = !hasRemappableDefinedGroup && targetUpper === 'DIRECT'
              ? `可导入到“手动直连网站（${matchKindText}）”`
              : `已按显式重映射（策略组「${targetRaw}」→ 直连）导入到“手动直连网站（${matchKindText}）”`;
            const existingProxyHit: boolean = isExact
              ? (existingProxyExactSet.has(cleanDomain) || existingProxySet.has(cleanDomain))
              : (existingProxySet.has(cleanDomain) || existingProxyExactSet.has(cleanDomain));
            const sameFileProxyHit: boolean = isExact
              ? seenProxyExact.has(cleanDomain)
              : seenProxySuffix.has(cleanDomain);
            if (existingProxyHit) {
              conflictsWithExisting = true;
              conflictDetail = '与现有手动代理域名冲突';
            } else if (sameFileProxyHit) {
              conflictsWithExisting = true;
              conflictDetail = '与同文件前面已出现的代理规则冲突（按先命中优先保留前者）';
              importable = false;
            }
            const targetBucket: Array<string> = isExact ? importableDirectExactDomains : importableDirectDomains;
            const seenSet: Set<string> = isExact ? seenDirectExact : seenDirectSuffix;
            const totalDirectCount: number = importableDirectDomains.length + importableDirectExactDomains.length;
            if (importable && !seenSet.has(cleanDomain)) {
              if (totalDirectCount < MAX_IMPORTABLE_DOMAINS) {
                seenSet.add(cleanDomain);
                targetBucket.push(cleanDomain);
              } else {
                importable = false;
                cappedImportableDomainCount += 1;
                reason = `直连域名超出单次导入上限 (${MAX_IMPORTABLE_DOMAINS})，已截断`;
              }
            }
          } else if (!hasRemappableDefinedGroup && (targetUpper === 'REJECT' || targetUpper === 'REJECT-DROP' || targetUpper === 'PASS')) {
            mappedAction = 'reject';
            importable = false;
            reason = '暂不自动导入 REJECT/PASS 拦截规则，避免误阻断正常业务';
          } else if (
            (hasRemappableDefinedGroup && remapChoice === 'follow_primary') ||
            (!hasRemappableDefinedGroup && targetUpper === 'PROXY')
          ) {
            mappedAction = 'proxy';
            importable = true;
            const matchKindText: string = isExact ? '精确主机名，不含子域名' : '含子域名后缀';
            reason = !hasRemappableDefinedGroup && targetUpper === 'PROXY'
              ? `可导入到“手动代理网站（${matchKindText}）”（标准 PROXY 策略将沿用当前所选节点，不静默切换出口）`
              : `已按显式重映射（策略组「${targetRaw}」→ 跟随主节点）导入到“手动代理网站（${matchKindText}）”（不静默切换出口）`;
            const existingDirectHit: boolean = isExact
              ? (existingDirectExactSet.has(cleanDomain) || existingDirectSet.has(cleanDomain))
              : (existingDirectSet.has(cleanDomain) || existingDirectExactSet.has(cleanDomain));
            const sameFileDirectHit: boolean = isExact
              ? seenDirectExact.has(cleanDomain)
              : seenDirectSuffix.has(cleanDomain);
            if (existingDirectHit) {
              conflictsWithExisting = true;
              conflictDetail = '与现有手动直连域名冲突';
            } else if (sameFileDirectHit) {
              conflictsWithExisting = true;
              conflictDetail = '与同文件前面已出现的直连规则冲突（按先命中优先保留前者）';
              importable = false;
            }
            const targetBucket: Array<string> = isExact ? importableProxyExactDomains : importableProxyDomains;
            const seenSet: Set<string> = isExact ? seenProxyExact : seenProxySuffix;
            const totalProxyCount: number = importableProxyDomains.length + importableProxyExactDomains.length;
            if (importable && !seenSet.has(cleanDomain)) {
              if (totalProxyCount < MAX_IMPORTABLE_DOMAINS) {
                seenSet.add(cleanDomain);
                targetBucket.push(cleanDomain);
              } else {
                importable = false;
                cappedImportableDomainCount += 1;
                reason = `代理域名超出单次导入上限 (${MAX_IMPORTABLE_DOMAINS})，已截断`;
              }
            }
          } else if (hasRemappableDefinedGroup && remapChoice === 'skip') {
            mappedAction = 'unsupported';
            importable = false;
            reason = `策略组「${targetRaw}」默认已跳过（如需导入请在预览中手动重映射为“跟随主节点”或“直连”）`;
          } else if (targetRaw.length > 0) {
            mappedAction = 'unsupported';
            importable = false;
            reason = `未识别的目标策略「${targetRaw}」（既非内置 DIRECT/PROXY，也未在策略组中显式重映射），已跳过`;
          } else {
            mappedAction = 'unsupported';
            importable = false;
            reason = '规则缺少目标策略，已跳过';
          }
        }
      } else if (ruleType === 'MATCH' || ruleType === 'FINAL') {
        mappedAction = 'unsupported';
        importable = false;
        reason = '暂不自动导入 MATCH/FINAL 默认规则，防止静默改变默认出站策略';
      } else if (ruleType === 'RULE-SET' || ruleType === 'SUB-RULE') {
        mappedAction = 'unsupported';
        importable = false;
        reason = '暂不自动导入远程/外部 RULE-SET，避免未经确认引入未知规则';
      } else if (ruleType === 'GEOIP' || ruleType === 'GEOSITE') {
        mappedAction = 'unsupported';
        importable = false;
        reason = 'LinkFlow 已内置可校验本地国内直连路由表，忽略外部 GEOIP/GEOSITE 规则';
      } else if (ruleType === 'IP-CIDR' || ruleType === 'IP-CIDR6' || ruleType === 'SRC-IP-CIDR' || ruleType === 'IP-ASN') {
        mappedAction = 'unsupported';
        importable = false;
        reason = '暂不支持从 Clash 导入 IP/ASN 规则，保留现有局域网与国内 IP 边界';
      } else if (ruleType === 'PROCESS-NAME' || ruleType === 'PROCESS-PATH' || ruleType === 'PROCESS-NAME-REGEX') {
        mappedAction = 'unsupported';
        importable = false;
        reason = '桌面进程名规则不适用于 HarmonyOS 应用分流，已跳过';
      } else if (ruleType === 'DOMAIN-KEYWORD' || ruleType === 'DOMAIN-REGEX') {
        mappedAction = 'unsupported';
        importable = false;
        reason = '宽泛关键词/正则规则易误命中无关站点，暂不自动导入';
      } else {
        mappedAction = 'unsupported';
        importable = false;
        reason = `暂不支持 ${ruleType.length > 0 ? ruleType : '未知类型'} 规则，已跳过`;
      }

      if (!importable) {
        skippedRuleCount += 1;
      }
      if (conflictsWithExisting) {
        conflictCount += 1;
      }
      if (rules.length < MAX_PREVIEW_RULES) {
        rules.push({
          rawLine: entry.displayRawLine,
          ruleType: ruleType,
          pattern: cleanDomain.length > 0 ? cleanDomain : patternRaw.substring(0, 64),
          target: targetRaw.substring(0, 48),
          mappedAction: mappedAction,
          importable: importable,
          reason: reason,
          conflictsWithExisting: conflictsWithExisting,
          conflictDetail: conflictDetail
        });
      }
    }

    let hasAutoProbeGroup: boolean = false;
    for (let i = 0; i < groups.length; i++) {
      const gt: string = groups[i].groupType.toLowerCase();
      if (gt === 'url-test' || gt === 'fallback' || gt === 'load-balance') {
        hasAutoProbeGroup = true;
        break;
      }
    }
    if (skippedRemappableGroupCount > 0) {
      warnings.push(
        `有 ${skippedRemappableGroupCount} 个 Clash 策略组因无法等效运行而默认跳过相关规则；可在下方按组显式选择“跟随主节点”或“直连”。`
      );
    }
    if (hasAutoProbeGroup) {
      warnings.push('检测到 Clash 自动测速/故障转移策略组：为保护续航，LinkFlow 不会自动启用后台定时测速或自动切换出口节点。');
    }
    if (conflictCount > 0) {
      warnings.push(`有 ${conflictCount} 条 Clash 域名规则与现有手动规则或同文件规则存在冲突，导入规则默认关闭，确认前请核对。`);
    }
    if (truncatedStructuredRuleCount > 0) {
      warnings.push(
        `原配置共 ${totalRuleCount} 条规则，超出结构化解析上限 (${structuredRulesInput.length})，尾部 ${truncatedStructuredRuleCount} 条规则已截断且未参与重映射。`
      );
    } else if (totalRuleCount > MAX_PREVIEW_RULES) {
      warnings.push(`规则总数 ${totalRuleCount} 条，全部已结构化保留用于重映射与冲突检测，下方预览列表仅展示前 ${MAX_PREVIEW_RULES} 条。`);
    }
    if (cappedImportableDomainCount > 0) {
      warnings.push(
        `有 ${cappedImportableDomainCount} 条可导入域名因超出单次导入上限 (${MAX_IMPORTABLE_DOMAINS}) 而被截断，未纳入导入清单。`
      );
    }

    const totalDirectCount: number = importableDirectDomains.length + importableDirectExactDomains.length;
    const totalProxyCount: number = importableProxyDomains.length + importableProxyExactDomains.length;
    const totalImportableDomains: number = totalDirectCount + totalProxyCount;
    const summaryParts: Array<string> = [];
    if (hasProxyGroups) {
      summaryParts.push(`识别 ${groups.length} 个策略组`);
    }
    if (hasRules) {
      summaryParts.push(
        `可安全导入 ${totalImportableDomains} 条域名规则（直连 ${totalDirectCount} / 代理 ${totalProxyCount}，保留 DOMAIN 精确与 DOMAIN-SUFFIX 后缀语义），已跳过 ${skippedRuleCount} 条`
      );
    }
    if (conflictCount > 0) {
      summaryParts.push(`${conflictCount} 条存在冲突`);
    }
    if (truncatedStructuredRuleCount > 0 || cappedImportableDomainCount > 0) {
      summaryParts.push(`截断 ${truncatedStructuredRuleCount + cappedImportableDomainCount} 条`);
    }

    return {
      hasProxyGroups: hasProxyGroups,
      hasRules: hasRules,
      groups: groups,
      rules: rules,
      structuredRules: preservedStructuredRules,
      rawRuleLines: preservedRawLines,
      totalRuleCount: totalRuleCount,
      truncatedStructuredRuleCount: truncatedStructuredRuleCount,
      cappedImportableDomainCount: cappedImportableDomainCount,
      importableDirectDomains: importableDirectDomains,
      importableProxyDomains: importableProxyDomains,
      importableDirectExactDomains: importableDirectExactDomains,
      importableProxyExactDomains: importableProxyExactDomains,
      skippedRuleCount: skippedRuleCount,
      conflictCount: conflictCount,
      summaryZh: summaryParts.length > 0 ? summaryParts.join(' · ') : '未检测到 Clash 策略组或分流规则',
      warnings: warnings
    };
  }

  /**
   * Full model of `proxy-groups`: members, nested groups, providers, filters, and how each group maps
   * onto this app. Pure text processing: provider and probe addresses are never kept or requested.
   */
  public static parseClashGroupModel(yamlText: string): ClashGroupModelResult {
    const lines: Array<string> = yamlText.replace(/^﻿/, '').split(/\r?\n/);
    const nodeItems: Array<ClashYamlItem> = AirportSubscriptionParser.collectClashSectionItems(lines, 'proxies');
    const nodeNames: Array<string> = [];
    const nodeSet: Set<string> = new Set<string>();
    for (let i = 0; i < nodeItems.length; i++) {
      const n: string = (nodeItems[i].scalars.get('name') ?? '').trim();
      if (n.length > 0 && !nodeSet.has(n)) {
        nodeSet.add(n);
        nodeNames.push(n);
      }
    }
    const providerNames: Array<string> = [];
    let providersWithUrl: number = 0;
    const provSection: Array<number> = AirportSubscriptionParser.findClashTopSection(lines, 'proxy-providers');
    if (provSection[0] >= 0) {
      let childIndent: number = -1;
      let currentHasUrl: boolean = false;
      let currentName: string = '';
      const flushProvider = (): void => {
        if (currentName.length > 0 && providerNames.indexOf(currentName) < 0) {
          providerNames.push(currentName);
          if (currentHasUrl) {
            providersWithUrl += 1;
          }
        }
        currentName = '';
        currentHasUrl = false;
      };
      for (let i = provSection[0]; i < lines.length; i++) {
        const t: string = AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
        if (t.length === 0) {
          continue;
        }
        const indent: number = AirportSubscriptionParser.leadingSpaces(lines[i]);
        if (indent <= provSection[1]) {
          break;
        }
        if (childIndent < 0) {
          childIndent = indent;
        }
        if (indent === childIndent) {
          flushProvider();
          const m: RegExpMatchArray | null = t.match(/^(.+?)\s*:\s*$/);
          currentName = m !== null ? AirportSubscriptionParser.unquoteYamlScalar(m[1]) : '';
        } else if (/^url\s*:/i.test(t)) {
          currentHasUrl = true;
        }
      }
      flushProvider();
    }

    const rawGroups: Array<ClashYamlItem> = AirportSubscriptionParser.collectClashSectionItems(lines, 'proxy-groups');
    const defs: Map<string, ClashYamlItem> = new Map<string, ClashYamlItem>();
    const order: Array<string> = [];
    const duplicates: Array<string> = [];
    let truncated: boolean = false;
    for (let i = 0; i < rawGroups.length; i++) {
      const name: string = (rawGroups[i].scalars.get('name') ?? '').trim();
      if (name.length === 0) {
        continue;
      }
      if (defs.has(name)) {
        if (duplicates.indexOf(name) < 0) {
          duplicates.push(name);
        }
        continue;
      }
      if (order.length >= CLASH_GROUP_MAX_GROUPS) {
        truncated = true;
        continue;
      }
      defs.set(name, rawGroups[i]);
      order.push(name);
    }

    const issueSets: Map<string, Set<ClashGroupIssueCode>> = new Map<string, Set<ClashGroupIssueCode>>();
    for (let i = 0; i < order.length; i++) {
      issueSets.set(order[i], new Set<ClashGroupIssueCode>());
    }
    const addIssue = (group: string, code: ClashGroupIssueCode): void => {
      const set: Set<ClashGroupIssueCode> | undefined = issueSets.get(group);
      if (set !== undefined) {
        set.add(code);
      }
    };
    const providerSet: Set<string> = new Set<string>(providerNames);

    const expand = (groupName: string, stack: Array<string>, state: ClashExpandState): void => {
      const def: ClashYamlItem | undefined = defs.get(groupName);
      if (def === undefined) {
        return;
      }
      const refs: Array<string> = def.lists.get('proxies') ?? [];
      for (let r = 0; r < refs.length; r++) {
        const ref: string = refs[r];
        if (nodeSet.has(ref)) {
          if (!state.seen.has(ref)) {
            state.seen.add(ref);
            state.leaves.push(ref);
          }
        } else if (defs.has(ref)) {
          const at: number = stack.indexOf(ref);
          if (at >= 0) {
            for (let s = at; s < stack.length; s++) {
              addIssue(stack[s], 'CYCLE');
            }
            continue;
          }
          const next: Array<string> = stack.slice();
          next.push(ref);
          expand(ref, next, state);
        } else {
          const upper: string = ref.toUpperCase();
          if (upper === 'DIRECT') {
            state.includesDirect = true;
          } else if (upper === 'REJECT' || upper === 'REJECT-DROP') {
            state.includesReject = true;
          } else if (CLASH_BUILTIN_TARGETS.indexOf(upper) < 0) {
            addIssue(groupName, 'INVALID_REF');
          }
        }
      }
      const uses: Array<string> = def.lists.get('use') ?? [];
      for (let u = 0; u < uses.length; u++) {
        addIssue(groupName, providerSet.has(uses[u]) ? 'PROVIDER_NOT_LOADED' : 'INVALID_REF');
      }
      const includeAll: boolean = AirportSubscriptionParser.parseYamlBool(def.scalars.get('include-all'));
      const includeProxies: boolean = includeAll ||
        AirportSubscriptionParser.parseYamlBool(def.scalars.get('include-all-proxies'));
      const includeProviders: boolean = includeAll ||
        AirportSubscriptionParser.parseYamlBool(def.scalars.get('include-all-providers'));
      if (includeProviders && providerNames.length > 0) {
        addIssue(groupName, 'PROVIDER_NOT_LOADED');
      }
      if (includeProxies) {
        const keep: ClashFilterCompileResult = AirportSubscriptionParser.compileClashFilter(def.scalars.get('filter') ?? '');
        const drop: ClashFilterCompileResult = AirportSubscriptionParser.compileClashFilter(def.scalars.get('exclude-filter') ?? '');
        if (!keep.ok || !drop.ok) {
          // A broken filter never widens the group to every node.
          addIssue(groupName, 'BAD_FILTER');
        } else {
          for (let n = 0; n < nodeNames.length; n++) {
            const nm: string = nodeNames[n];
            if (keep.re !== null && !keep.re.test(nm)) {
              continue;
            }
            if (drop.re !== null && drop.re.test(nm)) {
              continue;
            }
            if (!state.seen.has(nm)) {
              state.seen.add(nm);
              state.leaves.push(nm);
            }
          }
        }
      }
    };

    const leavesByGroup: Map<string, ClashExpandState> = new Map<string, ClashExpandState>();
    const nestedByGroup: Map<string, Array<string>> = new Map<string, Array<string>>();
    for (let i = 0; i < order.length; i++) {
      const state: ClashExpandState = { leaves: [], seen: new Set<string>(), includesDirect: false, includesReject: false };
      expand(order[i], [order[i]], state);
      leavesByGroup.set(order[i], state);
      const nested: Array<string> = [];
      const refs: Array<string> = (defs.get(order[i]) as ClashYamlItem).lists.get('proxies') ?? [];
      for (let r = 0; r < refs.length; r++) {
        if (!nodeSet.has(refs[r]) && defs.has(refs[r]) && nested.indexOf(refs[r]) < 0) {
          nested.push(refs[r]);
        }
      }
      nestedByGroup.set(order[i], nested);
    }

    const ruleTargets: Map<string, number> = new Map<string, number>();
    const groups: Array<ClashGroupModelGroup> = [];
    for (let i = 0; i < order.length; i++) {
      const name: string = order[i];
      const def: ClashYamlItem = defs.get(name) as ClashYamlItem;
      const state: ClashExpandState = leavesByGroup.get(name) as ClashExpandState;
      const rawType: string = (def.scalars.get('type') ?? '').trim().toLowerCase();
      let kind: ClashGroupKind = 'unknown';
      if (rawType === 'select' || rawType === 'url-test' || rawType === 'fallback' || rawType === 'load-balance' ||
        rawType === 'relay') {
        kind = rawType as ClashGroupKind;
      } else {
        addIssue(name, 'UNKNOWN_TYPE');
      }
      if (duplicates.indexOf(name) >= 0) {
        addIssue(name, 'DUPLICATE_NAME');
      }
      if (nodeSet.has(name)) {
        addIssue(name, 'NAME_COLLIDES_NODE');
      }
      if (CLASH_BUILTIN_TARGETS.indexOf(name.toUpperCase()) >= 0) {
        addIssue(name, 'NAME_COLLIDES_BUILTIN');
      }
      const nested: Array<string> = nestedByGroup.get(name) ?? [];
      if (nested.length > 0) {
        addIssue(name, 'NESTED_FLATTENED');
      }
      if (state.includesDirect || state.includesReject) {
        addIssue(name, 'HAS_DIRECT_OR_REJECT');
      }
      const hasUrl: boolean = (def.scalars.get('url') ?? '').trim().length > 0;
      if (hasUrl && (kind === 'url-test' || kind === 'fallback' || kind === 'load-balance')) {
        addIssue(name, 'AUTO_PROBE_IGNORED');
      }
      let leaves: Array<string> = state.leaves;
      if (leaves.length > CLASH_GROUP_MAX_LEAVES) {
        leaves = leaves.slice(0, CLASH_GROUP_MAX_LEAVES);
        addIssue(name, 'TOO_MANY_MEMBERS');
      }
      if (leaves.length === 0) {
        addIssue(name, 'EMPTY');
      }
      if (kind === 'relay') {
        addIssue(name, 'RELAY');
      }
      const set: Set<ClashGroupIssueCode> = issueSets.get(name) as Set<ClashGroupIssueCode>;
      let mapping: ClashGroupMapping = 'unsupported';
      if (kind === 'select') {
        mapping = 'manual_select';
      } else if (kind === 'url-test') {
        mapping = 'on_demand_pick';
      } else if (kind === 'fallback') {
        mapping = 'failover_list';
      } else if (kind === 'load-balance') {
        mapping = 'user_decides';
      }
      if (set.has('CYCLE') || set.has('EMPTY') || set.has('NAME_COLLIDES_NODE') || set.has('NAME_COLLIDES_BUILTIN')) {
        mapping = 'unsupported';
      }
      let equivalence: ClashGroupEquivalence = 'not_equivalent';
      if (mapping === 'manual_select') {
        equivalence = set.size === 0 ? 'equivalent' : 'partial';
      } else if (mapping === 'on_demand_pick' || mapping === 'failover_list') {
        equivalence = 'partial';
      }
      const issues: Array<ClashGroupIssueCode> = [];
      for (let k = 0; k < CLASH_ISSUE_ORDER.length; k++) {
        if (set.has(CLASH_ISSUE_ORDER[k])) {
          issues.push(CLASH_ISSUE_ORDER[k]);
        }
      }
      groups.push({
        name: Sanitizer.redactText(name).substring(0, 48),
        kind: kind,
        rawType: Sanitizer.redactText(rawType).substring(0, 24),
        memberRefs: (def.lists.get('proxies') ?? []).slice(0, CLASH_GROUP_MAX_LEAVES),
        providerRefs: (def.lists.get('use') ?? []).slice(0, 32),
        leafNodeNames: leaves,
        nestedGroupNames: nested,
        includesDirect: state.includesDirect,
        includesReject: state.includesReject,
        mapping: mapping,
        equivalence: equivalence,
        issues: issues,
        hasHealthCheckUrl: hasUrl,
        strategy: Sanitizer.redactText((def.scalars.get('strategy') ?? '').trim()).substring(0, 32),
        ruleTargetCount: 0
      });
    }

    // Rules: first match wins, so anything after MATCH/FINAL never applies.
    const ruleLines: Array<string> = AirportSubscriptionParser.extractClashRuleLines(lines);
    const ruleIssues: Array<ClashRuleRefIssue> = [];
    let unreachable: number = 0;
    let seenMatch: boolean = false;
    const ruleCap: number = ruleLines.length < CLASH_GROUP_MAX_RULES ? ruleLines.length : CLASH_GROUP_MAX_RULES;
    if (ruleLines.length > CLASH_GROUP_MAX_RULES) {
      truncated = true;
    }
    const pushRuleIssue = (index: number, target: string, code: ClashRuleRefIssueCode): void => {
      if (ruleIssues.length < 200) {
        ruleIssues.push({ index: index, target: Sanitizer.redactText(target).substring(0, 48), code: code });
      }
    };
    for (let i = 0; i < ruleCap; i++) {
      const parts: Array<string> = ruleLines[i].split(',').map((p: string): string => p.trim());
      const type: string = parts.length > 0 ? parts[0].toUpperCase() : '';
      if (seenMatch) {
        unreachable += 1;
        pushRuleIssue(i, parts.length > 1 ? parts[parts.length - 1] : '', 'UNREACHABLE_AFTER_MATCH');
        continue;
      }
      let target: string = '';
      if (type === 'MATCH' || type === 'FINAL') {
        target = parts.length > 1 ? parts[1] : '';
        seenMatch = true;
      } else {
        let idx: number = parts.length - 1;
        while (idx > 1 && (parts[idx].toLowerCase() === 'no-resolve' || parts[idx].toLowerCase() === 'src')) {
          idx -= 1;
        }
        target = idx >= 2 ? parts[idx] : '';
      }
      if (target.length === 0 || CLASH_BUILTIN_TARGETS.indexOf(target.toUpperCase()) >= 0 || nodeSet.has(target)) {
        continue;
      }
      if (defs.has(target)) {
        ruleTargets.set(target, (ruleTargets.get(target) ?? 0) + 1);
        const pos: number = order.indexOf(target);
        if (pos >= 0 && groups[pos].mapping === 'unsupported') {
          pushRuleIssue(i, target, 'TARGET_UNSUPPORTED');
        }
        continue;
      }
      pushRuleIssue(i, target, 'UNKNOWN_TARGET');
    }
    for (let i = 0; i < order.length; i++) {
      groups[i].ruleTargetCount = ruleTargets.get(order[i]) ?? 0;
    }

    return {
      groups: groups,
      nodeNames: nodeNames,
      providerNames: providerNames,
      providersWithUrlCount: providersWithUrl,
      duplicateGroupNames: duplicates.map((d: string): string => Sanitizer.redactText(d).substring(0, 48)),
      ruleCount: ruleLines.length,
      unreachableRuleCount: unreachable,
      ruleIssues: ruleIssues,
      truncated: truncated
    };
  }

  /** `[firstLine, indent]` of a top-level section, or `[-1, 0]`. */
  private static findClashTopSection(lines: Array<string>, key: string): Array<number> {
    for (let i = 0; i < lines.length; i++) {
      if (AirportSubscriptionParser.leadingSpaces(lines[i]) !== 0) {
        continue;
      }
      const t: string = AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
      if (t.toLowerCase() === `${key}:` || new RegExp(`^${key}\\s*:\\s*$`, 'i').test(t)) {
        return [i + 1, 0];
      }
    }
    return [-1, 0];
  }

  /** The list items of a top-level section, block (`- key: v`) or flow (`- {key: v}`) style. */
  private static collectClashSectionItems(lines: Array<string>, key: string): Array<ClashYamlItem> {
    const section: Array<number> = AirportSubscriptionParser.findClashTopSection(lines, key);
    const items: Array<ClashYamlItem> = [];
    if (section[0] < 0) {
      return items;
    }
    let end: number = lines.length;
    for (let i = section[0]; i < lines.length; i++) {
      const t: string = AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
      if (t.length > 0 && AirportSubscriptionParser.leadingSpaces(lines[i]) <= section[1] && !t.startsWith('-')) {
        end = i;
        break;
      }
    }
    let itemIndent: number = -1;
    let start: number = -1;
    for (let i = section[0]; i <= end; i++) {
      const atEnd: boolean = i === end;
      const t: string = atEnd ? '' : AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
      const indent: number = atEnd ? -1 : AirportSubscriptionParser.leadingSpaces(lines[i]);
      const startsItem: boolean = !atEnd && t.startsWith('-') && (itemIndent < 0 || indent === itemIndent);
      if ((startsItem || atEnd) && start >= 0) {
        items.push(AirportSubscriptionParser.parseClashYamlItem(lines, start, i));
        start = -1;
      }
      if (startsItem) {
        itemIndent = indent;
        start = i;
      }
      if (items.length >= 4096) {
        break;
      }
    }
    return items;
  }

  private static parseClashYamlItem(lines: Array<string>, startIdx: number, endIdx: number): ClashYamlItem {
    const item: ClashYamlItem = { scalars: new Map<string, string>(), lists: new Map<string, Array<string>>() };
    const firstRaw: string = lines[startIdx];
    const first: string = AirportSubscriptionParser.stripInlineYamlComment(firstRaw);
    const rest: string = first.substring(1).trim();
    const dashAt: number = firstRaw.indexOf('-');
    let keyIndent: number = -1;
    if (rest.startsWith('{')) {
      const inner: string = rest.endsWith('}') ? rest.substring(1, rest.length - 1) : rest.substring(1);
      const pairs: Array<string> = AirportSubscriptionParser.splitClashFlow(inner);
      for (let i = 0; i < pairs.length; i++) {
        AirportSubscriptionParser.putClashPair(item, pairs[i]);
      }
      return item;
    }
    let listKey: string = '';
    if (rest.length > 0) {
      let k: number = dashAt + 1;
      while (k < firstRaw.length && (firstRaw.charAt(k) === ' ' || firstRaw.charAt(k) === '\t')) {
        k += 1;
      }
      keyIndent = k;
      listKey = AirportSubscriptionParser.putClashPair(item, rest);
    }
    for (let i = startIdx + 1; i < endIdx; i++) {
      const t: string = AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
      if (t.length === 0) {
        continue;
      }
      const indent: number = AirportSubscriptionParser.leadingSpaces(lines[i]);
      if (keyIndent < 0) {
        keyIndent = indent;
      }
      if (t.startsWith('-') && listKey.length > 0 && indent >= keyIndent) {
        const list: Array<string> = item.lists.get(listKey) ?? [];
        const v: string = AirportSubscriptionParser.unquoteYamlScalar(t.substring(1).trim());
        if (v.length > 0 && list.length < CLASH_GROUP_MAX_LEAVES) {
          list.push(v);
        }
        item.lists.set(listKey, list);
        continue;
      }
      if (indent === keyIndent) {
        listKey = AirportSubscriptionParser.putClashPair(item, t);
      }
    }
    return item;
  }

  /** Stores `key: value`; returns the key when the value is empty (a block list may follow). */
  private static putClashPair(item: ClashYamlItem, pair: string): string {
    const colon: number = pair.indexOf(':');
    if (colon <= 0) {
      return '';
    }
    const key: string = AirportSubscriptionParser.unquoteYamlScalar(pair.substring(0, colon)).toLowerCase();
    const value: string = pair.substring(colon + 1).trim();
    if (value.length === 0) {
      return key;
    }
    if (value.startsWith('[')) {
      const inner: string = value.endsWith(']') ? value.substring(1, value.length - 1) : value.substring(1);
      const parts: Array<string> = AirportSubscriptionParser.splitClashFlow(inner);
      const list: Array<string> = [];
      for (let i = 0; i < parts.length && list.length < CLASH_GROUP_MAX_LEAVES; i++) {
        const v: string = AirportSubscriptionParser.unquoteYamlScalar(parts[i]);
        if (v.length > 0) {
          list.push(v);
        }
      }
      item.lists.set(key, list);
      return '';
    }
    item.scalars.set(key, AirportSubscriptionParser.unquoteYamlScalar(value));
    return '';
  }

  /** Splits a flow sequence/mapping body on top-level commas (outside quotes and brackets). */
  private static splitClashFlow(body: string): Array<string> {
    const out: Array<string> = [];
    let depth: number = 0;
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    let cur: string = '';
    for (let i = 0; i < body.length; i++) {
      const ch: string = body.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle && (i === 0 || body.charAt(i - 1) !== '\\')) {
        inDouble = !inDouble;
      } else if (!inSingle && !inDouble) {
        if (ch === '[' || ch === '{') {
          depth += 1;
        } else if (ch === ']' || ch === '}') {
          depth -= 1;
        } else if (ch === ',' && depth === 0) {
          if (cur.trim().length > 0) {
            out.push(cur.trim());
          }
          cur = '';
          continue;
        }
      }
      cur += ch;
    }
    if (cur.trim().length > 0) {
      out.push(cur.trim());
    }
    return out;
  }

  /** Mihomo filters are Go regular expressions; `(?i)` becomes the `i` flag. Bounded length. */
  private static compileClashFilter(pattern: string): ClashFilterCompileResult {
    const p: string = pattern.trim();
    if (p.length === 0) {
      return { ok: true, re: null };
    }
    if (p.length > 256) {
      return { ok: false, re: null };
    }
    let body: string = p;
    let flags: string = '';
    if (body.startsWith('(?i)')) {
      body = body.substring(4);
      flags = 'i';
    }
    try {
      return { ok: true, re: new RegExp(body, flags) };
    } catch (_reErr) {
      return { ok: false, re: null };
    }
  }

  private static parseClashProxyGroups(lines: Array<string>): Array<ClashGroupPreviewItem> {
    let startIdx: number = -1;
    let baseIndent: number = 0;
    for (let i = 0; i < lines.length; i++) {
      const stripped: string = AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
      if (/^proxy-groups\s*:\s*$/i.test(stripped)) {
        startIdx = i + 1;
        baseIndent = AirportSubscriptionParser.leadingSpaces(lines[i]);
        break;
      }
    }
    if (startIdx < 0) {
      return [];
    }

    const groups: Array<ClashGroupPreviewItem> = [];
    let currentName: string = '';
    let currentType: string = '';
    let currentMembers: number = 0;
    let inProxiesList: boolean = false;
    let proxiesListIndent: number = -1;

    const flushCurrent = (): void => {
      if (currentName.length === 0) {
        return;
      }
      const lowerType: string = currentType.toLowerCase();
      const importable: boolean = false;
      let requiresGroupRemap: boolean = false;
      let reason: string = '';
      if (lowerType === 'select') {
        requiresGroupRemap = true;
        reason = '策略组不会等效迁移（仅导入其中节点，默认跳过指向此组的规则）；如需导入请显式重映射';
      } else if (lowerType === 'url-test' || lowerType === 'fallback' || lowerType === 'load-balance') {
        requiresGroupRemap = true;
        reason = `${lowerType} 策略组不会等效迁移（不开启后台自动测速/切换，默认跳过规则）；如需导入请显式重映射`;
      } else if (lowerType === 'relay') {
        requiresGroupRemap = false;
        reason = '暂不支持链式转发策略组 (relay)，不可重映射并已跳过';
      } else {
        requiresGroupRemap = false;
        reason = `暂不支持 ${currentType.length > 0 ? currentType : '未知'} 策略组类型，已跳过`;
      }
      groups.push({
        name: Sanitizer.redactText(currentName).substring(0, 48),
        groupType: currentType.length > 0 ? currentType : 'unknown',
        memberCount: currentMembers,
        importable: importable,
        requiresGroupRemap: requiresGroupRemap,
        defaultRemap: 'skip',
        appliedRemap: 'skip',
        reason: reason
      });
      currentName = '';
      currentType = '';
      currentMembers = 0;
      inProxiesList = false;
      proxiesListIndent = -1;
    };

    for (let i = startIdx; i < lines.length; i++) {
      const rawLine: string = lines[i];
      const noComment: string = AirportSubscriptionParser.stripInlineYamlComment(rawLine);
      if (noComment.length === 0) {
        continue;
      }
      const indent: number = AirportSubscriptionParser.leadingSpaces(rawLine);
      if (indent <= baseIndent && !noComment.startsWith('-')) {
        break;
      }

      if (noComment.startsWith('- ')) {
        const afterDash: string = noComment.substring(2).trim();
        if (inProxiesList && indent > proxiesListIndent && !afterDash.startsWith('name:') && !afterDash.startsWith('{')) {
          currentMembers += 1;
          continue;
        }
        flushCurrent();
        if (afterDash.startsWith('{')) {
          const inner: string = AirportSubscriptionParser.extractBalancedBraces(afterDash);
          const pairs: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(inner);
          for (let p = 0; p < pairs.length; p++) {
            const colon: number = AirportSubscriptionParser.findTopLevelColon(pairs[p]);
            if (colon < 1) {
              continue;
            }
            const k: string = pairs[p].substring(0, colon).trim().toLowerCase();
            const v: string = pairs[p].substring(colon + 1).trim();
            if (k === 'name') {
              currentName = AirportSubscriptionParser.unquoteYamlScalar(v);
            } else if (k === 'type') {
              currentType = AirportSubscriptionParser.unquoteYamlScalar(v);
            } else if (k === 'proxies' && v.startsWith('[') && v.endsWith(']')) {
              const items: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(v.substring(1, v.length - 1));
              currentMembers = items.filter((it: string) => it.trim().length > 0).length;
            }
          }
          flushCurrent();
          continue;
        }
        const colon: number = AirportSubscriptionParser.findTopLevelColon(afterDash);
        if (colon > 0) {
          const k: string = afterDash.substring(0, colon).trim().toLowerCase();
          const v: string = AirportSubscriptionParser.unquoteYamlScalar(afterDash.substring(colon + 1));
          if (k === 'name') {
            currentName = v;
          } else if (k === 'type') {
            currentType = v;
          }
        }
        continue;
      }

      const colon: number = AirportSubscriptionParser.findTopLevelColon(noComment);
      if (colon > 0) {
        const k: string = noComment.substring(0, colon).trim().toLowerCase();
        const rawVal: string = noComment.substring(colon + 1).trim();
        if (k === 'name') {
          inProxiesList = false;
          currentName = AirportSubscriptionParser.unquoteYamlScalar(rawVal);
        } else if (k === 'type') {
          inProxiesList = false;
          currentType = AirportSubscriptionParser.unquoteYamlScalar(rawVal);
        } else if (k === 'proxies') {
          if (rawVal.startsWith('[') && rawVal.endsWith(']')) {
            const items: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(rawVal.substring(1, rawVal.length - 1));
            currentMembers = items.filter((it: string) => it.trim().length > 0).length;
            inProxiesList = false;
          } else {
            inProxiesList = true;
            proxiesListIndent = indent;
          }
        } else {
          inProxiesList = false;
        }
      }
    }
    flushCurrent();
    return groups;
  }

  private static extractClashRuleLines(lines: Array<string>): Array<string> {
    let startIdx: number = -1;
    let baseIndent: number = 0;
    for (let i = 0; i < lines.length; i++) {
      const stripped: string = AirportSubscriptionParser.stripInlineYamlComment(lines[i]);
      if (/^rules\s*:\s*$/i.test(stripped)) {
        startIdx = i + 1;
        baseIndent = AirportSubscriptionParser.leadingSpaces(lines[i]);
        break;
      }
    }
    if (startIdx < 0) {
      return [];
    }

    const out: Array<string> = [];
    for (let i = startIdx; i < lines.length; i++) {
      const rawLine: string = lines[i];
      const noComment: string = AirportSubscriptionParser.stripInlineYamlComment(rawLine);
      if (noComment.length === 0) {
        continue;
      }
      const indent: number = AirportSubscriptionParser.leadingSpaces(rawLine);
      if (indent <= baseIndent && !noComment.startsWith('-')) {
        break;
      }
      if (noComment.startsWith('- ')) {
        const entry: string = AirportSubscriptionParser.unquoteYamlScalar(noComment.substring(2));
        if (entry.length > 0) {
          out.push(entry);
        }
      }
    }
    return out;
  }

  /**
   * Parses standard airport `Subscription-Userinfo` header:
   * `upload=123456; download=789012; total=107374182400; expire=1798761600`
   *
   * Honesty rule: omitted `upload`, `download`, or `total` fields stay `-1` (unknown)
   * rather than defaulting to `0`, so downstream quota UI never infers 100% remaining allowance.
   */
  public static parseSubscriptionUserinfo(headerValue: string): ParsedSubscriptionQuota | null {
    const cleaned: string = headerValue.trim();
    if (cleaned.length === 0) {
      return null;
    }
    let upload: number = -1;
    let download: number = -1;
    let total: number = -1;
    let expire: number = 0;
    let foundAny: boolean = false;
    const parts: Array<string> = cleaned.split(';');
    for (let i = 0; i < parts.length; i++) {
      const seg: string = parts[i].trim();
      const eq: number = seg.indexOf('=');
      if (eq < 1) {
        continue;
      }
      const key: string = seg.substring(0, eq).trim().toLowerCase();
      const valNum: number = Number(seg.substring(eq + 1).trim());
      if (!Number.isFinite(valNum) || valNum < 0) {
        continue;
      }
      if (key === 'upload') {
        upload = Math.floor(valNum);
        foundAny = true;
      } else if (key === 'download') {
        download = Math.floor(valNum);
        foundAny = true;
      } else if (key === 'total') {
        total = Math.floor(valNum);
        foundAny = true;
      } else if (key === 'expire') {
        expire = Math.floor(valNum);
        foundAny = true;
      }
    }
    if (!foundAny) {
      return null;
    }
    return {
      uploadBytes: upload,
      downloadBytes: download,
      totalBytes: total,
      expireAtSec: expire
    };
  }

  /**
   * Extracts a clean display title from standard airport `Profile-Title` or `Content-Disposition` headers.
   */
  public static parseSubscriptionTitleFromHeaders(
    profileTitleHeader: string,
    contentDispositionHeader: string,
    decodeBase64Fn: (raw: string) => string | null
  ): string {
    const rawTitle: string = profileTitleHeader.trim();
    if (rawTitle.length > 0) {
      if (rawTitle.toLowerCase().startsWith('base64:')) {
        const decoded: string | null = decodeBase64Fn(rawTitle.substring(7).trim());
        if (decoded !== null && decoded.trim().length > 0) {
          return AirportSubscriptionParser.cleanSubscriptionTitle(decoded);
        }
      } else {
        return AirportSubscriptionParser.cleanSubscriptionTitle(rawTitle);
      }
    }

    const disp: string = contentDispositionHeader.trim();
    if (disp.length > 0) {
      const utf8Match: RegExpMatchArray | null = disp.match(/filename\*\s*=\s*(?:UTF-8|utf-8)''([^;]+)/);
      if (utf8Match !== null && utf8Match[1].trim().length > 0) {
        return AirportSubscriptionParser.cleanSubscriptionTitle(
          AirportSubscriptionParser.safeDecodeUri(utf8Match[1].trim())
        );
      }
      const plainMatch: RegExpMatchArray | null = disp.match(/filename\s*=\s*"?([^";]+)"?/i);
      if (plainMatch !== null && plainMatch[1].trim().length > 0) {
        return AirportSubscriptionParser.cleanSubscriptionTitle(
          AirportSubscriptionParser.safeDecodeUri(plainMatch[1].trim())
        );
      }
    }
    return '';
  }

  /**
   * Strict-ArkTS case-insensitive header value extractor from `JSON.stringify(resp.header)`.
   * Avoids `any`, `unknown`, `for..in`, and dynamic index signatures while supporting both
   * string values (`"subscription-userinfo":"..."`) and single-element arrays (`["..."]`).
   */
  public static extractHeaderValueFromJson(headerJson: string, targetHeaderLower: string): string {
    const trimmed: string = headerJson.trim();
    if (trimmed.length < 4 || !trimmed.startsWith('{')) {
      return '';
    }
    const want: string = targetHeaderLower.trim().toLowerCase();
    const n: number = trimmed.length;
    let i: number = 1;

    while (i < n) {
      // Skip whitespace and commas
      while (i < n && (trimmed.charAt(i) === ' ' || trimmed.charAt(i) === '\t' || trimmed.charAt(i) === '\r' || trimmed.charAt(i) === '\n' || trimmed.charAt(i) === ',')) {
        i += 1;
      }
      if (i >= n || trimmed.charAt(i) !== '"') {
        break;
      }
      const keyEnd: number = AirportSubscriptionParser.findJsonStringEnd(trimmed, i);
      if (keyEnd < 0) {
        break;
      }
      const rawKeySlice: string = trimmed.substring(i, keyEnd + 1);
      i = keyEnd + 1;
      while (i < n && (trimmed.charAt(i) === ' ' || trimmed.charAt(i) === '\t' || trimmed.charAt(i) === '\r' || trimmed.charAt(i) === '\n')) {
        i += 1;
      }
      if (i >= n || trimmed.charAt(i) !== ':') {
        break;
      }
      i += 1;
      while (i < n && (trimmed.charAt(i) === ' ' || trimmed.charAt(i) === '\t' || trimmed.charAt(i) === '\r' || trimmed.charAt(i) === '\n')) {
        i += 1;
      }
      if (i >= n) {
        break;
      }

      let keyDecoded: string = '';
      try {
        keyDecoded = (JSON.parse(rawKeySlice) as string).toLowerCase();
      } catch (_err) {
        keyDecoded = '';
      }

      const valStart: number = i;
      const valEnd: number = AirportSubscriptionParser.findJsonValueEnd(trimmed, valStart);
      if (valEnd < valStart) {
        break;
      }
      const rawValSlice: string = trimmed.substring(valStart, valEnd + 1);
      i = valEnd + 1;

      if (keyDecoded === want) {
        try {
          if (rawValSlice.startsWith('"')) {
            return (JSON.parse(rawValSlice) as string).trim();
          }
          if (rawValSlice.startsWith('[')) {
            const arr: Array<string> = JSON.parse(rawValSlice) as Array<string>;
            if (Array.isArray(arr) && arr.length > 0 && typeof arr[0] === 'string') {
              return arr[0].trim();
            }
          }
        } catch (_err) {
          return '';
        }
        return '';
      }
    }
    return '';
  }

  private static findJsonStringEnd(src: string, openQuoteIdx: number): number {
    let i: number = openQuoteIdx + 1;
    while (i < src.length) {
      const ch: string = src.charAt(i);
      if (ch === '\\') {
        i += 2;
        continue;
      }
      if (ch === '"') {
        return i;
      }
      i += 1;
    }
    return -1;
  }

  private static findJsonValueEnd(src: string, startIdx: number): number {
    const first: string = src.charAt(startIdx);
    if (first === '"') {
      return AirportSubscriptionParser.findJsonStringEnd(src, startIdx);
    }
    if (first === '[' || first === '{') {
      const closeChar: string = first === '[' ? ']' : '}';
      let depth: number = 0;
      let i: number = startIdx;
      while (i < src.length) {
        const ch: string = src.charAt(i);
        if (ch === '"') {
          const endStr: number = AirportSubscriptionParser.findJsonStringEnd(src, i);
          if (endStr < 0) {
            return -1;
          }
          i = endStr + 1;
          continue;
        }
        if (ch === first) {
          depth += 1;
        } else if (ch === closeChar) {
          depth -= 1;
          if (depth === 0) {
            return i;
          }
        }
        i += 1;
      }
      return -1;
    }
    let i: number = startIdx;
    while (i < src.length && src.charAt(i) !== ',' && src.charAt(i) !== '}' && src.charAt(i) !== ']') {
      i += 1;
    }
    return i - 1;
  }

  /**
   * Normalizes WebSocket path including Clash/v2rayN `?ed=2048` early-data parameter.
   */
  public static normalizeWsPath(rawPath: string, explicitEd?: number, explicitEdHeader?: string): ParsedWsPathResult {
    let path: string = rawPath.trim();
    let maxEd: number = explicitEd !== undefined && explicitEd > 0 ? Math.floor(explicitEd) : 0;
    let edHeader: string = explicitEdHeader !== undefined ? explicitEdHeader.trim() : '';

    if (path.length === 0) {
      path = '/';
    }
    const edMatch: RegExpMatchArray | null = path.match(/([?&])ed=(\d+)/i);
    if (edMatch !== null) {
      const parsedEd: number = Number(edMatch[2]);
      if (Number.isInteger(parsedEd) && parsedEd > 0 && maxEd === 0) {
        maxEd = parsedEd;
      }
      path = path.replace(/[?&]ed=\d+/i, '');
      if (path.length === 0) {
        path = '/';
      }
    }
    if (maxEd > 0 && edHeader.length === 0) {
      edHeader = 'Sec-WebSocket-Protocol';
    }
    return {
      path: path,
      maxEarlyData: maxEd,
      earlyDataHeaderName: edHeader
    };
  }

  public static normalizeSsPluginName(rawPlugin: string): string {
    const low: string = rawPlugin.trim().toLowerCase();
    if (low === 'obfs' || low === 'simple-obfs' || low === 'obfs-local') {
      return 'obfs-local';
    }
    if (low === 'v2ray-plugin') {
      return 'v2ray-plugin';
    }
    return '';
  }

  public static parseBandwidthMbps(raw: string | number | undefined): number | undefined {
    if (raw === undefined) {
      return undefined;
    }
    if (typeof raw === 'number') {
      return Number.isFinite(raw) && raw > 0 ? Math.floor(raw) : undefined;
    }
    const m: RegExpMatchArray | null = raw.trim().match(/^(\d+(?:\.\d+)?)\s*(mbps|kbps|gbps)?/i);
    if (m === null) {
      return undefined;
    }
    const val: number = Number(m[1]);
    if (!Number.isFinite(val) || val <= 0) {
      return undefined;
    }
    const unit: string = m[2] !== undefined ? m[2].toLowerCase() : 'mbps';
    if (unit === 'gbps') {
      return Math.max(1, Math.floor(val * 1000));
    }
    if (unit === 'kbps') {
      return Math.max(1, Math.floor(val / 1000));
    }
    return Math.max(1, Math.floor(val));
  }

  // ==================== Clash / Mihomo YAML Parser ====================

  private static parseClashYamlProxies(yamlText: string): Array<StructuredNodeEntry> {
    const lines: Array<string> = yamlText.replace(/^\uFEFF/, '').split(/\r?\n/);
    let proxiesIdx: number = -1;
    let proxiesIndent: number = 0;

    for (let i = 0; i < lines.length; i++) {
      const m: RegExpMatchArray | null = lines[i].match(/^(\s*)proxies\s*:\s*(#.*)?$/i);
      if (m !== null) {
        proxiesIdx = i;
        proxiesIndent = m[1].length;
        break;
      }
    }
    if (proxiesIdx < 0) {
      return [];
    }

    const rawMaps: Array<RawYamlProxyMap> = [];
    let current: RawYamlProxyMap | null = null;
    let itemIndent: number = -1;
    let activeNestedKey: string = '';
    let activeNestedIndent: number = -1;
    let inHeadersBlock: boolean = false;
    let headersIndent: number = -1;
    let activeArrayKey: string = '';
    let activeArrayIndent: number = -1;

    for (let i = proxiesIdx + 1; i < lines.length; i++) {
      const rawLine: string = lines[i];
      const trimmed: string = rawLine.trim();
      if (trimmed.length === 0 || trimmed.startsWith('#')) {
        continue;
      }
      const indent: number = AirportSubscriptionParser.leadingSpaces(rawLine);

      // Next top-level section (e.g. proxy-groups:, rules:) terminates proxies block
      if (indent <= proxiesIndent && !trimmed.startsWith('-')) {
        break;
      }

      // New proxy list entry: `- { ... }` (inline flow map) OR `- name: ...` (block map)
      const isListDash: boolean = trimmed === '-' || trimmed.startsWith('- ');
      if (isListDash && (itemIndent < 0 || indent <= itemIndent)) {
        if (current !== null) {
          rawMaps.push(current);
          current = null;
        }
        itemIndent = indent;
        activeNestedKey = '';
        activeNestedIndent = -1;
        inHeadersBlock = false;
        headersIndent = -1;
        activeArrayKey = '';
        activeArrayIndent = -1;

        const afterDash: string = trimmed.length > 1 ? trimmed.substring(1).trim() : '';
        if (afterDash.startsWith('{')) {
          const flowMap: RawYamlProxyMap = AirportSubscriptionParser.parseFlowMapObject(afterDash);
          rawMaps.push(flowMap);
          continue;
        }
        current = AirportSubscriptionParser.createEmptyYamlMap();
        if (afterDash.length > 0) {
          AirportSubscriptionParser.assignYamlKeyValue(current, afterDash, '', false);
        }
        continue;
      }

      if (current === null) {
        continue;
      }

      // List item inside an array property (e.g., `alpn:\n  - h2\n  - http/1.1`)
      if (activeArrayKey.length > 0 && indent > activeArrayIndent && trimmed.startsWith('- ')) {
        const arrVal: string = AirportSubscriptionParser.unquoteYamlScalar(trimmed.substring(2).trim());
        const arr: Array<string> | undefined = current.arrays.get(activeArrayKey);
        if (arr !== undefined && arrVal.length > 0) {
          arr.push(arrVal);
        }
        continue;
      } else if (activeArrayKey.length > 0 && indent <= activeArrayIndent) {
        activeArrayKey = '';
        activeArrayIndent = -1;
      }

      if (inHeadersBlock && indent <= headersIndent) {
        inHeadersBlock = false;
        headersIndent = -1;
      }
      if (activeNestedKey.length > 0 && indent <= activeNestedIndent) {
        activeNestedKey = '';
        activeNestedIndent = -1;
      }

      const stripped: string = AirportSubscriptionParser.stripInlineYamlComment(trimmed);
      const colonIdx: number = stripped.indexOf(':');
      if (colonIdx < 1) {
        continue;
      }
      const key: string = AirportSubscriptionParser.unquoteYamlScalar(stripped.substring(0, colonIdx)).toLowerCase();
      const valRaw: string = stripped.substring(colonIdx + 1).trim();

      if (valRaw.length === 0) {
        if (key === 'alpn') {
          activeArrayKey = 'alpn';
          activeArrayIndent = indent;
          if (!current.arrays.has('alpn')) {
            current.arrays.set('alpn', []);
          }
        } else if (key === 'headers' && activeNestedKey.length > 0) {
          inHeadersBlock = true;
          headersIndent = indent;
        } else {
          activeNestedKey = key;
          activeNestedIndent = indent;
          if (!current.nested.has(key)) {
            current.nested.set(key, new Map<string, string>());
          }
        }
        continue;
      }

      if (valRaw.startsWith('{')) {
        const targetMap: RawYamlProxyMap = current;
        const subMap: Map<string, string> = AirportSubscriptionParser.parseFlatFlowMap(valRaw);
        if (key === 'headers') {
          subMap.forEach((v: string, k: string) => {
            targetMap.nestedHeaders.set(k.toLowerCase(), v);
          });
        } else {
          const subInner: string = AirportSubscriptionParser.extractBalancedBraces(valRaw);
          const subPairs: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(subInner);
          for (let s = 0; s < subPairs.length; s++) {
            const sp: string = subPairs[s].trim();
            const sc: number = AirportSubscriptionParser.findTopLevelColon(sp);
            if (sc > 0) {
              const sk: string = AirportSubscriptionParser.unquoteYamlScalar(sp.substring(0, sc)).toLowerCase();
              const sv: string = sp.substring(sc + 1).trim();
              if (sk === 'headers' && sv.startsWith('{')) {
                const hdrMap: Map<string, string> = AirportSubscriptionParser.parseFlatFlowMap(sv);
                hdrMap.forEach((hv: string, hk: string) => {
                  targetMap.nestedHeaders.set(hk.toLowerCase(), hv);
                });
              } else if (sv.startsWith('[') && sv.endsWith(']')) {
                const arr: Array<string> = AirportSubscriptionParser.parseFlowArray(sv);
                if (arr.length > 0) {
                  subMap.set(sk, arr[0]);
                }
              }
            }
          }
          targetMap.nested.set(key, subMap);
        }
        continue;
      }

      if (valRaw.startsWith('[') && valRaw.endsWith(']')) {
        const listVals: Array<string> = AirportSubscriptionParser.parseFlowArray(valRaw);
        current.arrays.set(key, listVals);
        if (activeNestedKey.length > 0 && listVals.length > 0) {
          const nMap: Map<string, string> | undefined = current.nested.get(activeNestedKey);
          if (nMap !== undefined) {
            nMap.set(key, listVals[0]);
          }
        }
        continue;
      }

      AirportSubscriptionParser.assignYamlKeyValue(current, stripped, activeNestedKey, inHeadersBlock);
    }

    if (current !== null) {
      rawMaps.push(current);
    }

    const entries: Array<StructuredNodeEntry> = [];
    for (let i = 0; i < rawMaps.length; i++) {
      entries.push(AirportSubscriptionParser.convertClashMapToEntry(rawMaps[i], i + 1));
    }
    return entries;
  }

  private static createEmptyYamlMap(): RawYamlProxyMap {
    return {
      scalars: new Map<string, string>(),
      arrays: new Map<string, Array<string>>(),
      nested: new Map<string, Map<string, string>>(),
      nestedHeaders: new Map<string, string>()
    };
  }

  private static assignYamlKeyValue(
    target: RawYamlProxyMap,
    line: string,
    nestedKey: string,
    inHeaders: boolean
  ): void {
    const stripped: string = AirportSubscriptionParser.stripInlineYamlComment(line);
    const colonIdx: number = stripped.indexOf(':');
    if (colonIdx < 1) {
      return;
    }
    const key: string = AirportSubscriptionParser.unquoteYamlScalar(stripped.substring(0, colonIdx)).toLowerCase();
    const valRaw: string = stripped.substring(colonIdx + 1).trim();
    const scalar: string = AirportSubscriptionParser.unquoteYamlScalar(valRaw);

    if (inHeaders) {
      target.nestedHeaders.set(key, scalar);
      return;
    }
    if (nestedKey.length > 0) {
      let sub: Map<string, string> | undefined = target.nested.get(nestedKey);
      if (sub === undefined) {
        sub = new Map<string, string>();
        target.nested.set(nestedKey, sub);
      }
      sub.set(key, scalar);
      return;
    }
    target.scalars.set(key, scalar);
  }

  /**
   * Parses inline Clash YAML flow-map objects like:
   * `{ name: "HK 01", type: vmess, server: a.example, port: 443, ws-opts: { path: "/ws", headers: { Host: "cdn.a" } }, alpn: [h2, http/1.1] }`
   */
  private static parseFlowMapObject(rawBrace: string): RawYamlProxyMap {
    const out: RawYamlProxyMap = AirportSubscriptionParser.createEmptyYamlMap();
    const inner: string = AirportSubscriptionParser.extractBalancedBraces(rawBrace);
    if (inner.length === 0) {
      return out;
    }
    const pairs: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(inner);
    for (let i = 0; i < pairs.length; i++) {
      const seg: string = pairs[i].trim();
      const colonIdx: number = AirportSubscriptionParser.findTopLevelColon(seg);
      if (colonIdx < 1) {
        continue;
      }
      const key: string = AirportSubscriptionParser.unquoteYamlScalar(seg.substring(0, colonIdx)).toLowerCase();
      const valRaw: string = seg.substring(colonIdx + 1).trim();
      if (valRaw.startsWith('{')) {
        const sub: Map<string, string> = AirportSubscriptionParser.parseFlatFlowMap(valRaw);
        // Extract nested headers inside ws-opts / http-opts / h2-opts
        const subInner: string = AirportSubscriptionParser.extractBalancedBraces(valRaw);
        const subPairs: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(subInner);
        for (let s = 0; s < subPairs.length; s++) {
          const sp: string = subPairs[s].trim();
          const sc: number = AirportSubscriptionParser.findTopLevelColon(sp);
          if (sc > 0) {
            const sk: string = AirportSubscriptionParser.unquoteYamlScalar(sp.substring(0, sc)).toLowerCase();
            const sv: string = sp.substring(sc + 1).trim();
            if (sk === 'headers' && sv.startsWith('{')) {
              const hdrMap: Map<string, string> = AirportSubscriptionParser.parseFlatFlowMap(sv);
              hdrMap.forEach((hv: string, hk: string) => {
                out.nestedHeaders.set(hk.toLowerCase(), hv);
              });
            } else if (sv.startsWith('[') && sv.endsWith(']')) {
              const arr: Array<string> = AirportSubscriptionParser.parseFlowArray(sv);
              if (arr.length > 0) {
                sub.set(sk, arr[0]);
              }
            }
          }
        }
        out.nested.set(key, sub);
      } else if (valRaw.startsWith('[') && valRaw.endsWith(']')) {
        out.arrays.set(key, AirportSubscriptionParser.parseFlowArray(valRaw));
      } else {
        out.scalars.set(key, AirportSubscriptionParser.unquoteYamlScalar(valRaw));
      }
    }
    return out;
  }

  private static parseFlatFlowMap(rawBrace: string): Map<string, string> {
    const map: Map<string, string> = new Map<string, string>();
    const inner: string = AirportSubscriptionParser.extractBalancedBraces(rawBrace);
    const pairs: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(inner);
    for (let i = 0; i < pairs.length; i++) {
      const seg: string = pairs[i].trim();
      const colonIdx: number = AirportSubscriptionParser.findTopLevelColon(seg);
      if (colonIdx < 1) {
        continue;
      }
      const k: string = AirportSubscriptionParser.unquoteYamlScalar(seg.substring(0, colonIdx)).toLowerCase();
      const v: string = seg.substring(colonIdx + 1).trim();
      if (!v.startsWith('{') && !v.startsWith('[')) {
        map.set(k, AirportSubscriptionParser.unquoteYamlScalar(v));
      }
    }
    return map;
  }

  private static parseFlowArray(rawBracket: string): Array<string> {
    const trimmed: string = rawBracket.trim();
    if (!trimmed.startsWith('[') || !trimmed.endsWith(']')) {
      return [];
    }
    const inner: string = trimmed.substring(1, trimmed.length - 1).trim();
    if (inner.length === 0) {
      return [];
    }
    const items: Array<string> = AirportSubscriptionParser.splitTopLevelCommas(inner);
    const out: Array<string> = [];
    for (let i = 0; i < items.length; i++) {
      const cleaned: string = AirportSubscriptionParser.unquoteYamlScalar(items[i]);
      if (cleaned.length > 0) {
        out.push(cleaned);
      }
    }
    return out;
  }

  private static convertClashMapToEntry(m: RawYamlProxyMap, indexNum: number): StructuredNodeEntry {
    const rawName: string = (m.scalars.get('name') ?? `节点 ${indexNum}`).trim();
    const rawType: string = (m.scalars.get('type') ?? '').trim().toLowerCase();
    const server: string = (m.scalars.get('server') ?? '').trim();
    const port: number = Number((m.scalars.get('port') ?? '').trim());

    if (rawType.length === 0) {
      return { displayName: rawName, profile: null, failureReason: `Clash 节点 #${indexNum} 缺少 type 字段` };
    }
    if (rawType === 'ssr') {
      return {
        displayName: rawName,
        profile: null,
        failureReason: `Clash 节点「${Sanitizer.redactText(rawName)}」使用已废弃的 SSR 协议（sing-box 1.14 核心不支持）`
      };
    }

    const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
    prof.label = rawName;
    prof.server = server;
    prof.serverPort = Number.isInteger(port) ? port : 0;

    const sni: string = (m.scalars.get('servername') ?? m.scalars.get('sni') ?? '').trim();
    const fp: string = (m.scalars.get('client-fingerprint') ?? m.scalars.get('fingerprint') ?? '').trim().toLowerCase();
    const insecure: boolean = AirportSubscriptionParser.parseYamlBool(m.scalars.get('skip-cert-verify'));
    const alpn: Array<string> = m.arrays.get('alpn') ?? [];
    if (alpn.length > 0) {
      prof.alpn = alpn.slice();
    }
    if (insecure) {
      prof.tlsInsecure = true;
    }
    if (fp.length > 0) {
      prof.utlsFingerprint = fp;
    }

    const network: string = (m.scalars.get('network') ?? 'tcp').trim().toLowerCase();
    const wsOpts: Map<string, string> | undefined = m.nested.get('ws-opts');
    const grpcOpts: Map<string, string> | undefined = m.nested.get('grpc-opts');
    const h2Opts: Map<string, string> | undefined = m.nested.get('h2-opts');
    const httpOpts: Map<string, string> | undefined = m.nested.get('http-opts');
    const transport: TransportProfile | undefined = AirportSubscriptionParser.buildTransportFromClash(
      network,
      wsOpts,
      grpcOpts,
      h2Opts,
      httpOpts,
      m.nestedHeaders
    );

    if (rawType === 'ss' || rawType === 'shadowsocks') {
      prof.protocol = 'shadowsocks';
      prof.cipherMethod = (m.scalars.get('cipher') ?? m.scalars.get('method') ?? '').trim();
      prof.credential = (m.scalars.get('password') ?? '').trim();
      prof.tlsEnabled = false;
      prof.serverName = '';
      const rawPlugin: string = (m.scalars.get('plugin') ?? '').trim();
      const normPlugin: string = AirportSubscriptionParser.normalizeSsPluginName(rawPlugin);
      if (normPlugin.length > 0) {
        const pOpts: Map<string, string> | undefined = m.nested.get('plugin-opts');
        const builtOpts: string = AirportSubscriptionParser.serializeClashSsPluginOpts(normPlugin, pOpts);
        prof.ssPlugin = { plugin: normPlugin, pluginOpts: builtOpts };
      }
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    if (rawType === 'vmess') {
      prof.protocol = 'vmess';
      prof.credential = (m.scalars.get('uuid') ?? '').trim();
      const aidNum: number = Number((m.scalars.get('alterid') ?? '0').trim());
      prof.alterId = Number.isInteger(aidNum) && aidNum >= 0 ? aidNum : 0;
      const cipher: string = (m.scalars.get('cipher') ?? 'auto').trim();
      prof.cipherMethod = cipher.length > 0 ? cipher : 'auto';
      prof.tlsEnabled = AirportSubscriptionParser.parseYamlBool(m.scalars.get('tls'));
      prof.serverName = sni.length > 0 ? sni : (transport !== undefined && transport.host.length > 0 ? transport.host : server);
      if (transport !== undefined) {
        prof.transport = transport;
      }
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    if (rawType === 'vless') {
      prof.protocol = 'vless';
      prof.credential = (m.scalars.get('uuid') ?? '').trim();
      prof.tlsEnabled = AirportSubscriptionParser.parseYamlBool(m.scalars.get('tls'));
      prof.serverName = sni.length > 0 ? sni : server;
      const flow: string = (m.scalars.get('flow') ?? '').trim();
      if (flow.length > 0) {
        prof.flow = flow;
      }
      const realityOpts: Map<string, string> | undefined = m.nested.get('reality-opts');
      if (realityOpts !== undefined && (realityOpts.get('public-key') ?? '').trim().length > 0) {
        prof.tlsEnabled = true;
        const reality: RealityProfile = {
          publicKey: (realityOpts.get('public-key') ?? '').trim().replace(/=$/, ''),
          shortId: (realityOpts.get('short-id') ?? '').trim(),
          fingerprint: fp.length > 0 ? fp : 'chrome',
          flow: flow
        };
        prof.reality = reality;
      }
      if (transport !== undefined) {
        prof.transport = transport;
      }
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    if (rawType === 'trojan') {
      prof.protocol = 'trojan';
      prof.credential = (m.scalars.get('password') ?? '').trim();
      prof.tlsEnabled = true;
      prof.serverName = sni.length > 0 ? sni : server;
      if (transport !== undefined) {
        prof.transport = transport;
      }
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    if (rawType === 'hysteria2' || rawType === 'hy2') {
      prof.protocol = 'hysteria2';
      prof.credential = (m.scalars.get('password') ?? m.scalars.get('auth') ?? '').trim();
      prof.tlsEnabled = true;
      prof.serverName = sni.length > 0 ? sni : server;
      const obfsType: string = (m.scalars.get('obfs') ?? '').trim().toLowerCase();
      const obfsPass: string = (m.scalars.get('obfs-password') ?? '').trim();
      const upMbps: number | undefined = AirportSubscriptionParser.parseBandwidthMbps(m.scalars.get('up'));
      const downMbps: number | undefined = AirportSubscriptionParser.parseBandwidthMbps(m.scalars.get('down'));
      if (obfsType.length > 0 || upMbps !== undefined || downMbps !== undefined) {
        prof.hysteria2 = {
          obfsType: obfsType,
          obfsPassword: obfsPass,
          upMbps: upMbps,
          downMbps: downMbps
        };
      }
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    if (rawType === 'tuic') {
      prof.protocol = 'tuic';
      prof.credential = (m.scalars.get('uuid') ?? '').trim();
      prof.tlsEnabled = true;
      prof.serverName = sni.length > 0 ? sni : server;
      prof.tuic = {
        password: (m.scalars.get('password') ?? '').trim(),
        congestionControl: (m.scalars.get('congestion-controller') ?? m.scalars.get('congestion-control') ?? 'bbr').trim().toLowerCase(),
        udpRelayMode: (m.scalars.get('udp-relay-mode') ?? 'native').trim().toLowerCase(),
        zeroRttHandshake: AirportSubscriptionParser.parseYamlBool(m.scalars.get('reduce-rtt'))
      };
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    if (rawType === 'anytls') {
      prof.protocol = 'anytls';
      prof.credential = (m.scalars.get('password') ?? '').trim();
      prof.tlsEnabled = true;
      prof.serverName = sni.length > 0 ? sni : server;
      return { displayName: rawName, profile: prof, failureReason: '' };
    }

    return {
      displayName: rawName,
      profile: null,
      failureReason: `Clash 节点「${Sanitizer.redactText(rawName)}」使用暂不支持的协议 (${rawType})`
    };
  }

  private static buildTransportFromClash(
    network: string,
    wsOpts: Map<string, string> | undefined,
    grpcOpts: Map<string, string> | undefined,
    h2Opts: Map<string, string> | undefined,
    httpOpts: Map<string, string> | undefined,
    nestedHeaders: Map<string, string>
  ): TransportProfile | undefined {
    if (network === 'ws') {
      const rawPath: string = wsOpts !== undefined ? (wsOpts.get('path') ?? '/') : '/';
      const rawEd: number = wsOpts !== undefined ? Number(wsOpts.get('max-early-data') ?? '0') : 0;
      const edHeader: string = wsOpts !== undefined ? (wsOpts.get('early-data-header-name') ?? '') : '';
      const normWs: ParsedWsPathResult = AirportSubscriptionParser.normalizeWsPath(rawPath, rawEd, edHeader);
      const isHttpUpgrade: boolean = wsOpts !== undefined && AirportSubscriptionParser.parseYamlBool(wsOpts.get('v2ray-http-upgrade'));
      const host: string = (nestedHeaders.get('host') ?? (wsOpts !== undefined ? (wsOpts.get('host') ?? '') : '')).trim();
      return {
        type: isHttpUpgrade ? 'httpupgrade' : 'ws',
        path: normWs.path,
        host: host,
        serviceName: '',
        maxEarlyData: !isHttpUpgrade && normWs.maxEarlyData > 0 ? normWs.maxEarlyData : undefined,
        earlyDataHeaderName: !isHttpUpgrade && normWs.maxEarlyData > 0 ? normWs.earlyDataHeaderName : undefined
      };
    }
    if (network === 'httpupgrade') {
      const path: string = wsOpts !== undefined ? (wsOpts.get('path') ?? '/') : '/';
      const host: string = (nestedHeaders.get('host') ?? (wsOpts !== undefined ? (wsOpts.get('host') ?? '') : '')).trim();
      return {
        type: 'httpupgrade',
        path: path.length > 0 ? path : '/',
        host: host,
        serviceName: ''
      };
    }
    if (network === 'grpc') {
      const svcName: string = grpcOpts !== undefined ? (grpcOpts.get('grpc-service-name') ?? grpcOpts.get('service-name') ?? '') : '';
      return {
        type: 'grpc',
        path: '',
        host: '',
        serviceName: svcName.trim()
      };
    }
    if (network === 'h2' || network === 'http') {
      const opts: Map<string, string> | undefined = h2Opts !== undefined ? h2Opts : httpOpts;
      const path: string = opts !== undefined ? (opts.get('path') ?? '/') : '/';
      const host: string = (nestedHeaders.get('host') ?? (opts !== undefined ? (opts.get('host') ?? '') : '')).trim();
      return {
        type: 'http',
        path: path.length > 0 ? path : '/',
        host: host,
        serviceName: ''
      };
    }
    return undefined;
  }

  private static serializeClashSsPluginOpts(pluginName: string, opts: Map<string, string> | undefined): string {
    if (opts === undefined || opts.size === 0) {
      return '';
    }
    const parts: Array<string> = [];
    if (pluginName === 'obfs-local') {
      const mode: string = (opts.get('mode') ?? opts.get('obfs') ?? '').trim();
      const host: string = (opts.get('host') ?? opts.get('obfs-host') ?? '').trim();
      if (mode.length > 0) {
        parts.push(`obfs=${mode}`);
      }
      if (host.length > 0) {
        parts.push(`obfs-host=${host}`);
      }
      return parts.join(';');
    }
    // v2ray-plugin
    const mode: string = (opts.get('mode') ?? 'websocket').trim();
    const host: string = (opts.get('host') ?? '').trim();
    const path: string = (opts.get('path') ?? '').trim();
    const tls: boolean = AirportSubscriptionParser.parseYamlBool(opts.get('tls'));
    parts.push(`mode=${mode}`);
    if (tls) {
      parts.push('tls');
    }
    if (host.length > 0) {
      parts.push(`host=${host}`);
    }
    if (path.length > 0) {
      parts.push(`path=${path}`);
    }
    return parts.join(';');
  }

  // ==================== sing-box JSON Subscription Parser ====================

  private static parseSingBoxJsonOutbounds(jsonText: string): Array<StructuredNodeEntry> {
    let root: SingBoxRawRoot;
    try {
      root = JSON.parse(jsonText.trim().replace(/^\uFEFF/, '')) as SingBoxRawRoot;
    } catch (_err) {
      return [];
    }
    if (!Array.isArray(root.outbounds)) {
      return [];
    }
    const entries: Array<StructuredNodeEntry> = [];
    const ignoredMetaTypes: Array<string> = ['selector', 'urltest', 'direct', 'block', 'dns'];

    for (let i = 0; i < root.outbounds.length; i++) {
      const ob: SingBoxRawOutbound = root.outbounds[i];
      const rawType: string = typeof ob.type === 'string' ? ob.type.trim().toLowerCase() : '';
      if (rawType.length === 0 || ignoredMetaTypes.indexOf(rawType) >= 0) {
        continue;
      }
      const tag: string = typeof ob.tag === 'string' && ob.tag.trim().length > 0 ? ob.tag.trim() : `节点 ${i + 1}`;
      const server: string = typeof ob.server === 'string' ? ob.server.trim() : '';
      const port: number = Number(ob.server_port ?? 0);

      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.label = tag;
      prof.server = server;
      prof.serverPort = Number.isInteger(port) ? port : 0;

      // TLS / uTLS / REALITY
      if (ob.tls !== undefined) {
        prof.tlsEnabled = ob.tls.enabled === true;
        if (typeof ob.tls.server_name === 'string' && ob.tls.server_name.trim().length > 0) {
          prof.serverName = ob.tls.server_name.trim();
        }
        if (ob.tls.insecure === true) {
          prof.tlsInsecure = true;
        }
        if (Array.isArray(ob.tls.alpn)) {
          const cleanAlpn: Array<string> = [];
          for (let a = 0; a < ob.tls.alpn.length; a++) {
            if (typeof ob.tls.alpn[a] === 'string' && ob.tls.alpn[a].trim().length > 0) {
              cleanAlpn.push(ob.tls.alpn[a].trim());
            }
          }
          if (cleanAlpn.length > 0) {
            prof.alpn = cleanAlpn;
          }
        } else if (typeof ob.tls.alpn === 'string' && ob.tls.alpn.trim().length > 0) {
          prof.alpn = [ob.tls.alpn.trim()];
        }
        if (ob.tls.utls !== undefined && ob.tls.utls.enabled === true && typeof ob.tls.utls.fingerprint === 'string') {
          prof.utlsFingerprint = ob.tls.utls.fingerprint.trim().toLowerCase();
        }
        if (ob.tls.reality !== undefined && ob.tls.reality.enabled === true) {
          prof.tlsEnabled = true;
          prof.reality = {
            publicKey: typeof ob.tls.reality.public_key === 'string' ? ob.tls.reality.public_key.trim().replace(/=$/, '') : '',
            shortId: typeof ob.tls.reality.short_id === 'string' ? ob.tls.reality.short_id.trim() : '',
            fingerprint: prof.utlsFingerprint !== undefined && prof.utlsFingerprint.length > 0 ? prof.utlsFingerprint : 'chrome',
            flow: typeof ob.flow === 'string' ? ob.flow.trim() : ''
          };
        }
      } else {
        prof.tlsEnabled = rawType === 'trojan' || rawType === 'hysteria2' || rawType === 'tuic' || rawType === 'anytls';
      }

      // Transport
      if (ob.transport !== undefined && typeof ob.transport.type === 'string') {
        const tpTypeRaw: string = ob.transport.type.trim().toLowerCase();
        if (tpTypeRaw === 'ws' || tpTypeRaw === 'grpc' || tpTypeRaw === 'httpupgrade' || tpTypeRaw === 'http') {
          let tpHost: string = '';
          if (typeof ob.transport.host === 'string') {
            tpHost = ob.transport.host.trim();
          } else if (Array.isArray(ob.transport.host) && ob.transport.host.length > 0) {
            tpHost = String(ob.transport.host[0]).trim();
          } else if (ob.transport.headers !== undefined) {
            tpHost = (ob.transport.headers.Host ?? ob.transport.headers.host ?? '').trim();
          }
          const rawPath: string = typeof ob.transport.path === 'string' ? ob.transport.path : '/';
          const normWs: ParsedWsPathResult = tpTypeRaw === 'ws'
            ? AirportSubscriptionParser.normalizeWsPath(
              rawPath,
              typeof ob.transport.max_early_data === 'number' ? ob.transport.max_early_data : 0,
              typeof ob.transport.early_data_header_name === 'string' ? ob.transport.early_data_header_name : ''
            )
            : { path: rawPath, maxEarlyData: 0, earlyDataHeaderName: '' };
          const tpType: ProxyTransportType = tpTypeRaw as ProxyTransportType;
          prof.transport = {
            type: tpType,
            path: tpType === 'grpc' ? '' : normWs.path,
            host: tpHost,
            serviceName: typeof ob.transport.service_name === 'string' ? ob.transport.service_name.trim() : '',
            maxEarlyData: tpType === 'ws' && normWs.maxEarlyData > 0 ? normWs.maxEarlyData : undefined,
            earlyDataHeaderName: tpType === 'ws' && normWs.maxEarlyData > 0 ? normWs.earlyDataHeaderName : undefined
          };
        }
      }

      if (rawType === 'vless') {
        prof.protocol = 'vless';
        prof.credential = typeof ob.uuid === 'string' ? ob.uuid.trim() : '';
        if (typeof ob.flow === 'string' && ob.flow.trim().length > 0) {
          prof.flow = ob.flow.trim();
        }
      } else if (rawType === 'vmess') {
        prof.protocol = 'vmess';
        prof.credential = typeof ob.uuid === 'string' ? ob.uuid.trim() : '';
        prof.cipherMethod = typeof ob.security === 'string' && ob.security.trim().length > 0 ? ob.security.trim() : 'auto';
        const aid: number = Number(ob.alter_id ?? 0);
        prof.alterId = Number.isInteger(aid) && aid >= 0 ? aid : 0;
      } else if (rawType === 'trojan') {
        prof.protocol = 'trojan';
        prof.credential = typeof ob.password === 'string' ? ob.password.trim() : '';
        prof.tlsEnabled = true;
      } else if (rawType === 'shadowsocks') {
        prof.protocol = 'shadowsocks';
        prof.cipherMethod = typeof ob.method === 'string' ? ob.method.trim() : '';
        prof.credential = typeof ob.password === 'string' ? ob.password.trim() : '';
        prof.tlsEnabled = false;
        if (typeof ob.plugin === 'string' && ob.plugin.trim().length > 0) {
          const normPlugin: string = AirportSubscriptionParser.normalizeSsPluginName(ob.plugin);
          if (normPlugin.length > 0) {
            prof.ssPlugin = {
              plugin: normPlugin,
              pluginOpts: typeof ob.plugin_opts === 'string' ? ob.plugin_opts.trim() : ''
            };
          }
        }
      } else if (rawType === 'hysteria2') {
        prof.protocol = 'hysteria2';
        prof.credential = typeof ob.password === 'string' ? ob.password.trim() : '';
        prof.tlsEnabled = true;
        const obfsType: string = ob.obfs !== undefined && typeof ob.obfs.type === 'string' ? ob.obfs.type.trim().toLowerCase() : '';
        const obfsPass: string = ob.obfs !== undefined && typeof ob.obfs.password === 'string' ? ob.obfs.password.trim() : '';
        const up: number | undefined = AirportSubscriptionParser.parseBandwidthMbps(ob.up_mbps);
        const down: number | undefined = AirportSubscriptionParser.parseBandwidthMbps(ob.down_mbps);
        if (obfsType.length > 0 || up !== undefined || down !== undefined) {
          prof.hysteria2 = { obfsType: obfsType, obfsPassword: obfsPass, upMbps: up, downMbps: down };
        }
      } else if (rawType === 'tuic') {
        prof.protocol = 'tuic';
        prof.credential = typeof ob.uuid === 'string' ? ob.uuid.trim() : '';
        prof.tlsEnabled = true;
        prof.tuic = {
          password: typeof ob.password === 'string' ? ob.password.trim() : '',
          congestionControl: typeof ob.congestion_control === 'string' && ob.congestion_control.trim().length > 0
            ? ob.congestion_control.trim().toLowerCase()
            : 'bbr',
          udpRelayMode: typeof ob.udp_relay_mode === 'string' && ob.udp_relay_mode.trim().length > 0
            ? ob.udp_relay_mode.trim().toLowerCase()
            : 'native',
          zeroRttHandshake: ob.zero_rtt_handshake === true
        };
      } else if (rawType === 'anytls') {
        prof.protocol = 'anytls';
        prof.credential = typeof ob.password === 'string' ? ob.password.trim() : '';
        prof.tlsEnabled = true;
      } else {
        entries.push({
          displayName: tag,
          profile: null,
          failureReason: `sing-box 节点「${Sanitizer.redactText(tag)}」使用暂不支持的出站类型 (${rawType})`
        });
        continue;
      }

      if (prof.tlsEnabled && prof.serverName.trim().length === 0) {
        prof.serverName = server;
      }
      entries.push({ displayName: tag, profile: prof, failureReason: '' });
    }
    return entries;
  }

  // ==================== SIP008 Shadowsocks JSON Parser ====================

  private static parseSip008JsonServers(jsonText: string): Array<StructuredNodeEntry> {
    let root: Sip008RawRoot;
    try {
      root = JSON.parse(jsonText.trim().replace(/^\uFEFF/, '')) as Sip008RawRoot;
    } catch (_err) {
      return [];
    }
    if (!Array.isArray(root.servers)) {
      return [];
    }
    const entries: Array<StructuredNodeEntry> = [];
    for (let i = 0; i < root.servers.length; i++) {
      const srv: Sip008RawServer = root.servers[i];
      const name: string = typeof srv.remarks === 'string' && srv.remarks.trim().length > 0
        ? srv.remarks.trim()
        : `SS 节点 ${i + 1}`;
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'shadowsocks';
      prof.label = name;
      prof.server = typeof srv.server === 'string' ? srv.server.trim() : '';
      const port: number = Number(srv.server_port ?? 0);
      prof.serverPort = Number.isInteger(port) ? port : 0;
      prof.cipherMethod = typeof srv.method === 'string' ? srv.method.trim() : '';
      prof.credential = typeof srv.password === 'string' ? srv.password.trim() : '';
      prof.tlsEnabled = false;
      prof.serverName = '';
      if (typeof srv.plugin === 'string' && srv.plugin.trim().length > 0) {
        const normPlugin: string = AirportSubscriptionParser.normalizeSsPluginName(srv.plugin);
        if (normPlugin.length > 0) {
          prof.ssPlugin = {
            plugin: normPlugin,
            pluginOpts: typeof srv.plugin_opts === 'string' ? srv.plugin_opts.trim() : ''
          };
        }
      }
      entries.push({ displayName: name, profile: prof, failureReason: '' });
    }
    return entries;
  }

  // ==================== Low-level Pure ArkTS Helpers ====================

  private static leadingSpaces(line: string): number {
    let count: number = 0;
    while (count < line.length && (line.charAt(count) === ' ' || line.charAt(count) === '\t')) {
      count += 1;
    }
    return count;
  }

  private static parseYamlBool(val: string | undefined): boolean {
    if (val === undefined) {
      return false;
    }
    const low: string = val.trim().toLowerCase();
    return low === 'true' || low === '1' || low === 'yes' || low === 'on';
  }

  private static unquoteYamlScalar(raw: string): string {
    const trimmed: string = raw.trim();
    if (trimmed.length >= 2) {
      const first: string = trimmed.charAt(0);
      const last: string = trimmed.charAt(trimmed.length - 1);
      if (first === '"' && last === '"') {
        return trimmed.substring(1, trimmed.length - 1).replace(/\\"/g, '"').replace(/\\\\/g, '\\');
      }
      if (first === "'" && last === "'") {
        return trimmed.substring(1, trimmed.length - 1).replace(/''/g, "'");
      }
    }
    return trimmed;
  }

  private static stripInlineYamlComment(line: string): string {
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = 0; i < line.length; i++) {
      const ch: string = line.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle && (i === 0 || line.charAt(i - 1) !== '\\')) {
        inDouble = !inDouble;
      } else if (ch === '#' && !inSingle && !inDouble && (i === 0 || line.charAt(i - 1) === ' ' || line.charAt(i - 1) === '\t')) {
        return line.substring(0, i).trim();
      }
    }
    return line.trim();
  }

  private static extractBalancedBraces(raw: string): string {
    const start: number = raw.indexOf('{');
    if (start < 0) {
      return '';
    }
    let depth: number = 0;
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = start; i < raw.length; i++) {
      const ch: string = raw.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle && (i === 0 || raw.charAt(i - 1) !== '\\')) {
        inDouble = !inDouble;
      } else if (!inSingle && !inDouble) {
        if (ch === '{') {
          depth += 1;
        } else if (ch === '}') {
          depth -= 1;
          if (depth === 0) {
            return raw.substring(start + 1, i).trim();
          }
        }
      }
    }
    return raw.substring(start + 1).replace(/\}\s*$/, '').trim();
  }

  private static splitTopLevelCommas(text: string): Array<string> {
    const out: Array<string> = [];
    let start: number = 0;
    let braceDepth: number = 0;
    let bracketDepth: number = 0;
    let inSingle: boolean = false;
    let inDouble: boolean = false;

    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle && (i === 0 || text.charAt(i - 1) !== '\\')) {
        inDouble = !inDouble;
      } else if (!inSingle && !inDouble) {
        if (ch === '{') {
          braceDepth += 1;
        } else if (ch === '}') {
          braceDepth = Math.max(0, braceDepth - 1);
        } else if (ch === '[') {
          bracketDepth += 1;
        } else if (ch === ']') {
          bracketDepth = Math.max(0, bracketDepth - 1);
        } else if (ch === ',' && braceDepth === 0 && bracketDepth === 0) {
          out.push(text.substring(start, i));
          start = i + 1;
        }
      }
    }
    if (start < text.length) {
      out.push(text.substring(start));
    }
    return out;
  }

  private static findTopLevelColon(text: string): number {
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle && (i === 0 || text.charAt(i - 1) !== '\\')) {
        inDouble = !inDouble;
      } else if (ch === ':' && !inSingle && !inDouble) {
        return i;
      }
    }
    return -1;
  }

  private static parseSimpleQuery(qs: string): Map<string, string> {
    const map: Map<string, string> = new Map<string, string>();
    const pairs: Array<string> = qs.split('&');
    for (let i = 0; i < pairs.length; i++) {
      const eq: number = pairs[i].indexOf('=');
      if (eq < 1) {
        continue;
      }
      const k: string = AirportSubscriptionParser.safeDecodeUri(pairs[i].substring(0, eq)).toLowerCase();
      const v: string = AirportSubscriptionParser.safeDecodeUri(pairs[i].substring(eq + 1));
      map.set(k, v);
    }
    return map;
  }

  private static safeDecodeUri(raw: string): string {
    try {
      return decodeURIComponent(raw);
    } catch (_err) {
      return raw;
    }
  }

  private static cleanSubscriptionTitle(raw: string): string {
    return Sanitizer.redactText(
      raw.replace(/[\r\n\t\x00-\x1f\u200B\uFEFF]/g, ' ').replace(/\.(ya?ml|json|txt)$/i, '').replace(/\s+/g, ' ').trim()
    ).substring(0, 48);
  }
}
