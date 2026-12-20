import { Sanitizer } from '../common/Sanitizer';
import { AirportSubscriptionParser } from './AirportSubscriptionParser';
import type {
  ClashCompatibilityPreview,
  ClashGroupModelResult,
  ClashGroupRemapEntry,
  ParsedWsPathResult,
  QrDeepLinkUnwrapResult,
  StructuredNodeEntry,
  StructuredSubscriptionParseResult
} from './AirportSubscriptionParser';
import { ProfileConfigManager } from './ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  ConfigValidationResult,
  Hysteria2Options,
  RealityProfile,
  ShadowsocksPluginOptions,
  TransportProfile,
  TuicOptions
} from './ProfileConfigManager';

export type ImportSourceKind = 'single_uri' | 'offline_body' | 'https_subscription' | 'manual_form';

// Raised for real airport Clash YAML / sing-box JSON / Base64 subscriptions (2 MiB / 256 nodes).
export const MAX_IMPORT_BODY_CHARS: number = 2 * 1024 * 1024;
export const MAX_IMPORT_NODES_PER_BATCH: number = 256;
export const MAX_DISPLAY_NAME_LENGTH: number = 48;
const MAX_FAILURE_REASONS_DISPLAY: number = 12;

export interface ParsedProfileCandidate {
  displayName: string;
  regionTag: string;
  maskedServer: string;
  dedupHash: string;
  profile: AuthorizedOutboundProfile;
  sanitizedSummary: string;
}

export interface ProfileImportPreview {
  valid: boolean;
  sourceKind: ImportSourceKind;
  decodedFromBase64: boolean;
  totalLinesScanned: number;
  candidates: Array<ParsedProfileCandidate>;
  invalidCount: number;
  duplicateCount: number;
  truncatedCount: number;
  errors: Array<string>;
  warnings: Array<string>;
  failureReasons?: Array<string>;
  detectedKind?: UniversalInputKind;
  detectedFormatLabel?: string;
  requiresExplicitFetch?: boolean;
  normalizedHttpsUrl?: string;
  maskedSubscriptionHost?: string;
  suggestedSubName?: string;
  clashCompatibility?: ClashCompatibilityPreview;
  /** Full proxy-group model of a Clash file (names only; no address inside it is kept). */
  clashGroupModel?: ClashGroupModelResult;
}

export interface SubscriptionUrlValidation {
  valid: boolean;
  normalizedUrl: string;
  maskedHost: string;
  errors: Array<string>;
}

interface ParsedHostPort {
  host: string;
  port: number;
}

interface SingleUriParseAttempt {
  candidate: ParsedProfileCandidate | null;
  failureReason: string;
}

interface ParsedUriProfileResult {
  profile: AuthorizedOutboundProfile;
  displayName: string;
}

interface ExpandedImportLine {
  lineNumber: number;
  text: string;
  fromInlineBase64: boolean;
}

interface VmessJsonPayload {
  v?: string | number;
  ps?: string;
  add?: string;
  port?: string | number;
  id?: string;
  aid?: string | number;
  scy?: string;
  net?: string;
  type?: string;
  host?: string;
  path?: string;
  tls?: string;
  sni?: string;
  alpn?: string;
  fp?: string;
  insecure?: string | number | boolean;
  allowInsecure?: string | number | boolean;
}

export type AutoImportDetectedKind = 'empty' | 'https_subscription' | 'single_uri' | 'offline_body';

export type UniversalInputKind =
  | 'empty'
  | 'https_subscription'
  | 'http_rejected'
  | 'single_uri'
  | 'mixed_multiline'
  | 'plaintext_subscription'
  | 'base64_subscription'
  | 'clash_yaml_subscription'
  | 'singbox_json_subscription'
  | 'sip008_json_subscription';

const BASE64_ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export class ProfileImportParser {
  /**
   * High-level 4-way classifier kept backward-compatible for existing callers.
   * Never touches clipboard or network.
   */
  public static detectAutoImportKind(rawInput: string): AutoImportDetectedKind {
    const universal: UniversalInputKind = ProfileImportParser.classifyUniversalInput(rawInput);
    if (universal === 'empty') {
      return 'empty';
    }
    if (universal === 'https_subscription' || universal === 'http_rejected') {
      return 'https_subscription';
    }
    if (universal === 'single_uri') {
      return 'single_uri';
    }
    return 'offline_body';
  }

  /**
   * Fine-grained single-input auto-classifier for the unified Profiles input box & QR scanner:
   * distinguishes empty, HTTPS subscription URL (including unwrapped sub://, clash://, sing-box://,
   * hiddify:// deep links), rejected plaintext HTTP URL, Clash/Mihomo YAML, sing-box JSON, SIP008 JSON,
   * single node URI, Base64 subscription body, plaintext multi-node subscription body, and mixed multi-line paste.
   * Pure offline inspection: NEVER reads clipboard and NEVER performs any network fetch.
   */
  public static classifyUniversalInput(rawInput: string): UniversalInputKind {
    const cleaned: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');
    if (cleaned.length === 0) {
      return 'empty';
    }

    // Check structured airport subscription formats first (JSON / Clash YAML)
    if (AirportSubscriptionParser.isSingBoxJsonSubscription(cleaned)) {
      return 'singbox_json_subscription';
    }
    if (AirportSubscriptionParser.isSip008JsonSubscription(cleaned)) {
      return 'sip008_json_subscription';
    }
    if (AirportSubscriptionParser.isClashYamlSubscription(cleaned)) {
      return 'clash_yaml_subscription';
    }

    const rawLines: Array<string> = cleaned
      .split(/\r?\n/)
      .map((l: string) => l.trim().replace(/[\u200B\uFEFF]/g, ''))
      .filter((l: string) => l.length > 0);

    if (rawLines.length === 1) {
      const single: string = rawLines[0];
      // Unwrap airport QR deep links (sub://, clash://, clashmeta://, mihomo://, sing-box://, hiddify://)
      const unwrapped: QrDeepLinkUnwrapResult = AirportSubscriptionParser.unwrapQrOrDeepLink(
        single,
        ProfileImportParser.decodeBase64ToUtf8
      );
      if (unwrapped.unwrapped) {
        if (unwrapped.rejectedReason.length > 0) {
          if (/HTTP/i.test(unwrapped.rejectedReason) || /^http:\/\//i.test(unwrapped.targetText)) {
            return 'http_rejected';
          }
          return 'single_uri';
        }
        if (/^https:\/\//i.test(unwrapped.targetText)) {
          return 'https_subscription';
        }
      }

      if (/^https:\/\//i.test(single)) {
        return 'https_subscription';
      }
      if (/^http:\/\//i.test(single)) {
        return 'http_rejected';
      }
      if (ProfileImportParser.startsWithSupportedScheme(single)) {
        return 'single_uri';
      }
      const decodedSingle: string | null = ProfileImportParser.tryDecodeBase64Subscription(single);
      if (decodedSingle !== null && ProfileImportParser.looksLikeAnySubscriptionPayload(decodedSingle)) {
        return 'base64_subscription';
      }
      if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(single)) {
        return 'single_uri';
      }
      return 'mixed_multiline';
    }

    if (!ProfileImportParser.looksLikeSupportedUriList(cleaned)) {
      const decodedWhole: string | null = ProfileImportParser.tryDecodeBase64Subscription(cleaned);
      if (decodedWhole !== null && ProfileImportParser.looksLikeAnySubscriptionPayload(decodedWhole)) {
        return 'base64_subscription';
      }
    }

    let uriLineCount: number = 0;
    let nonUriLineCount: number = 0;
    const schemes: Set<string> = new Set<string>();
    for (let i = 0; i < rawLines.length; i++) {
      const line: string = rawLines[i];
      if (line.startsWith('#') || line.startsWith('//')) {
        nonUriLineCount += 1;
        continue;
      }
      if (ProfileImportParser.startsWithSupportedScheme(line)) {
        uriLineCount += 1;
        schemes.add(ProfileImportParser.extractSchemePrefix(line));
      } else {
        nonUriLineCount += 1;
      }
    }
    if (uriLineCount >= 2 && nonUriLineCount === 0 && schemes.size === 1) {
      return 'plaintext_subscription';
    }
    return 'mixed_multiline';
  }

  /**
   * Single-input universal parser: accepts single URI, mixed multi-line input, Clash/Mihomo YAML,
   * sing-box JSON, SIP008 JSON, plaintext/Base64/Base64URL subscription body, HTTPS subscription URL,
   * or airport QR deep link (`sub://`, `clash://`, `sing-box://`, `hiddify://`).
   * NEVER auto-fetches any URL; HTTPS sources always return `requiresExplicitFetch: true`.
   */
  public static parseUniversalInput(
    rawInput: string,
    existingDedupHashes?: Set<string>
  ): ProfileImportPreview {
    const trimmed: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');
    if (trimmed.length === 0) {
      return {
        valid: false,
        sourceKind: 'single_uri',
        detectedKind: 'empty',
        detectedFormatLabel: '',
        requiresExplicitFetch: false,
        decodedFromBase64: false,
        totalLinesScanned: 0,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: ['请先主动粘贴节点链接、机场订阅正文（Base64 / Clash YAML / sing-box JSON）或 HTTPS 订阅地址，也可点击扫码导入。'],
        warnings: [],
        failureReasons: []
      };
    }

    // Check single-line airport QR deep link unwrap first so errors & suggestedName are preserved
    if (!/[\r\n]/.test(trimmed)) {
      const unwrap: QrDeepLinkUnwrapResult = AirportSubscriptionParser.unwrapQrOrDeepLink(
        trimmed,
        ProfileImportParser.decodeBase64ToUtf8
      );
      if (unwrap.unwrapped) {
        if (unwrap.rejectedReason.length > 0) {
          const isHttp: boolean = /HTTP/i.test(unwrap.rejectedReason) || /^http:\/\//i.test(unwrap.targetText);
          return {
            valid: false,
            sourceKind: 'https_subscription',
            detectedKind: isHttp ? 'http_rejected' : 'single_uri',
            detectedFormatLabel: unwrap.schemeLabel,
            requiresExplicitFetch: false,
            decodedFromBase64: false,
            totalLinesScanned: 1,
            candidates: [],
            invalidCount: 1,
            duplicateCount: 0,
            truncatedCount: 0,
            errors: [unwrap.rejectedReason],
            warnings: [],
            failureReasons: [unwrap.rejectedReason],
            suggestedSubName: unwrap.suggestedName
          };
        }
        const urlCheck: SubscriptionUrlValidation = ProfileImportParser.validateSubscriptionUrl(unwrap.targetText);
        if (!urlCheck.valid) {
          return {
            valid: false,
            sourceKind: 'https_subscription',
            detectedKind: 'https_subscription',
            detectedFormatLabel: `${unwrap.schemeLabel} 订阅链接`,
            requiresExplicitFetch: false,
            normalizedHttpsUrl: '',
            maskedSubscriptionHost: urlCheck.maskedHost,
            decodedFromBase64: false,
            totalLinesScanned: 1,
            candidates: [],
            invalidCount: 1,
            duplicateCount: 0,
            truncatedCount: 0,
            errors: urlCheck.errors,
            warnings: [],
            failureReasons: urlCheck.errors,
            suggestedSubName: unwrap.suggestedName
          };
        }
        return {
          valid: false,
          sourceKind: 'https_subscription',
          detectedKind: 'https_subscription',
          detectedFormatLabel: `${unwrap.schemeLabel} 机场订阅`,
          requiresExplicitFetch: true,
          normalizedHttpsUrl: urlCheck.normalizedUrl,
          maskedSubscriptionHost: urlCheck.maskedHost,
          suggestedSubName: unwrap.suggestedName,
          decodedFromBase64: false,
          totalLinesScanned: 1,
          candidates: [],
          invalidCount: 0,
          duplicateCount: 0,
          truncatedCount: 0,
          errors: [],
          warnings: [`已从 ${unwrap.schemeLabel} 解析出加密 HTTPS 订阅来源 (${urlCheck.maskedHost})，仅在您点击“读取订阅并预览”后单次拉取。`],
          failureReasons: []
        };
      }
    }

    const kind: UniversalInputKind = ProfileImportParser.classifyUniversalInput(trimmed);

    if (kind === 'http_rejected') {
      const reason: string = '已拒绝明文 HTTP 链接：订阅更新仅支持 HTTPS 加密地址（禁止明文 HTTP 与自动跳转）。';
      return {
        valid: false,
        sourceKind: 'https_subscription',
        detectedKind: 'http_rejected',
        detectedFormatLabel: '明文 HTTP（已拒绝）',
        requiresExplicitFetch: false,
        decodedFromBase64: false,
        totalLinesScanned: 1,
        candidates: [],
        invalidCount: 1,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: [reason],
        warnings: [],
        failureReasons: [reason]
      };
    }

    if (kind === 'https_subscription') {
      const urlCheck: SubscriptionUrlValidation = ProfileImportParser.validateSubscriptionUrl(trimmed);
      if (!urlCheck.valid) {
        return {
          valid: false,
          sourceKind: 'https_subscription',
          detectedKind: 'https_subscription',
          detectedFormatLabel: 'HTTPS 订阅',
          requiresExplicitFetch: false,
          normalizedHttpsUrl: '',
          maskedSubscriptionHost: urlCheck.maskedHost,
          decodedFromBase64: false,
          totalLinesScanned: 1,
          candidates: [],
          invalidCount: 1,
          duplicateCount: 0,
          truncatedCount: 0,
          errors: urlCheck.errors,
          warnings: [],
          failureReasons: urlCheck.errors
        };
      }
      return {
        valid: false,
        sourceKind: 'https_subscription',
        detectedKind: 'https_subscription',
        detectedFormatLabel: 'HTTPS 机场订阅',
        requiresExplicitFetch: true,
        normalizedHttpsUrl: urlCheck.normalizedUrl,
        maskedSubscriptionHost: urlCheck.maskedHost,
        decodedFromBase64: false,
        totalLinesScanned: 1,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: [],
        warnings: [`已识别加密 HTTPS 订阅来源 (${urlCheck.maskedHost})，仅在您点击“读取订阅并预览”后单次拉取。`],
        failureReasons: []
      };
    }

    const mappedSource: ImportSourceKind = kind === 'single_uri' ? 'single_uri' : 'offline_body';
    const preview: ProfileImportPreview = ProfileImportParser.parseImportContent(
      trimmed,
      mappedSource,
      existingDedupHashes
    );
    if (preview.detectedKind === undefined) {
      preview.detectedKind = preview.decodedFromBase64 && kind !== 'mixed_multiline'
        ? 'base64_subscription'
        : kind;
    }
    preview.requiresExplicitFetch = false;
    return preview;
  }

  /**
   * Dedicated entry point for QR code scan results (camera or gallery).
   * Unwraps airport QR deep links (`sub://`, `clash://`, `sing-box://`, `hiddify://`),
   * supports direct HTTPS subscription URLs (never auto-fetches!), single node QR codes,
   * and offline Base64/YAML/JSON payloads.
   */
  public static parseQrScanInput(
    rawQrText: string,
    existingDedupHashes?: Set<string>
  ): ProfileImportPreview {
    const cleaned: string = rawQrText.trim().replace(/[\u200B\uFEFF]/g, '');
    if (cleaned.length === 0) {
      return {
        valid: false,
        sourceKind: 'single_uri',
        detectedKind: 'empty',
        detectedFormatLabel: '二维码为空',
        requiresExplicitFetch: false,
        decodedFromBase64: false,
        totalLinesScanned: 0,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: ['二维码中未读取到有效文本内容。'],
        warnings: [],
        failureReasons: []
      };
    }
    return ProfileImportParser.parseUniversalInput(cleaned, existingDedupHashes);
  }

  /**
   * Validates a user-entered HTTPS subscription URL strictly.
   * Rejects HTTP, non-HTTPS schemes, embedded userinfo (user:pass@), control characters,
   * and oversized URLs. Never logs or returns secrets inside error messages.
   */
  public static validateSubscriptionUrl(rawInput: string): SubscriptionUrlValidation {
    const errors: Array<string> = [];
    const cleaned: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');
    if (cleaned.length === 0) {
      return { valid: false, normalizedUrl: '', maskedHost: '', errors: ['请输入 HTTPS 订阅地址。'] };
    }
    if (cleaned.length > 2048) {
      errors.push('订阅地址长度超出 2048 字符上限。');
    }
    if (/[\r\n\t\s\x00-\x1f]/.test(cleaned)) {
      errors.push('订阅地址不能包含换行、空格或控制字符。');
    }
    if (!/^https:\/\//i.test(cleaned)) {
      errors.push('仅允许使用 HTTPS 加密订阅地址（拒绝明文 HTTP 或其他协议）。');
    }

    const afterScheme: string = cleaned.length > 8 ? cleaned.substring(8) : '';
    const slashIdx: number = afterScheme.indexOf('/');
    const queryIdx: number = afterScheme.indexOf('?');
    const hashIdx: number = afterScheme.indexOf('#');
    let authEnd: number = afterScheme.length;
    if (slashIdx >= 0 && slashIdx < authEnd) {
      authEnd = slashIdx;
    }
    if (queryIdx >= 0 && queryIdx < authEnd) {
      authEnd = queryIdx;
    }
    if (hashIdx >= 0 && hashIdx < authEnd) {
      authEnd = hashIdx;
    }
    const authority: string = afterScheme.substring(0, authEnd);
    if (authority.length === 0) {
      errors.push('订阅地址缺少有效主机名。');
    }
    if (authority.indexOf('@') >= 0) {
      errors.push('订阅地址中不得包含明文账号密码（user:pass@）。');
    }

    let hostOnly: string = authority;
    if (hostOnly.startsWith('[')) {
      const closeBracket: number = hostOnly.indexOf(']');
      hostOnly = closeBracket > 1 ? hostOnly.substring(1, closeBracket) : '';
    } else {
      const colonIdx: number = hostOnly.lastIndexOf(':');
      if (colonIdx > 0) {
        const portText: string = hostOnly.substring(colonIdx + 1);
        if (!/^[0-9]{1,5}$/.test(portText) || Number(portText) < 1 || Number(portText) > 65535) {
          errors.push('订阅地址端口无效。');
        }
        hostOnly = hostOnly.substring(0, colonIdx);
      }
    }

    if (hostOnly.length === 0 || !/^[a-zA-Z0-9._:-]+$/.test(hostOnly)) {
      errors.push('订阅主机名格式非法。');
    }
    if (hostOnly.toLowerCase() === 'localhost' || hostOnly === '127.0.0.1' || hostOnly === '::1') {
      errors.push('拒绝使用本机回环地址作为远程订阅来源。');
    }

    const maskedHost: string = hostOnly.length > 0 ? Sanitizer.maskIdentifier(hostOnly) : '';
    return {
      valid: errors.length === 0,
      normalizedUrl: errors.length === 0 ? cleaned : '',
      maskedHost: maskedHost,
      errors: errors
    };
  }

  /**
   * Parses a single user-entered node URI (VLESS, VMess, Trojan, Shadowsocks, Hysteria2/hy2, TUIC, AnyTLS),
   * OR a structured airport subscription (Clash/Mihomo YAML, sing-box JSON, SIP008 JSON),
   * OR a mixed multi-line / plaintext / Base64 / Base64URL subscription body into validated,
   * deduplicated candidates with explicit redacted per-item failure reasons.
   */
  public static parseImportContent(
    rawInput: string,
    sourceKind: ImportSourceKind,
    existingDedupHashes?: Set<string>
  ): ProfileImportPreview {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    const failureReasons: Array<string> = [];
    const trimmed: string = rawInput.trim().replace(/^\uFEFF/, '');
    if (trimmed.length === 0) {
      return {
        valid: false,
        sourceKind: sourceKind,
        decodedFromBase64: false,
        totalLinesScanned: 0,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: ['导入内容为空，请粘贴单条节点链接或已下载的机场订阅正文。'],
        warnings: [],
        failureReasons: []
      };
    }

    if (trimmed.length > MAX_IMPORT_BODY_CHARS) {
      const sizeMsg: string = `导入正文超过 ${Math.floor(MAX_IMPORT_BODY_CHARS / 1024)} KiB 上限，请拆分后导入。`;
      return {
        valid: false,
        sourceKind: sourceKind,
        decodedFromBase64: false,
        totalLinesScanned: 0,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: [sizeMsg],
        warnings: [],
        failureReasons: [sizeMsg]
      };
    }

    let workingText: string = trimmed;
    let decodedFromBase64: boolean = false;

    if (sourceKind === 'single_uri') {
      if (/[\r\n]/.test(trimmed)) {
        const mlErr: string = '单条链接模式仅接受单行节点 URI，多行内容请使用统一自动导入。';
        errors.push(mlErr);
        failureReasons.push(mlErr);
        return {
          valid: false,
          sourceKind: sourceKind,
          decodedFromBase64: false,
          totalLinesScanned: 1,
          candidates: [],
          invalidCount: 1,
          duplicateCount: 0,
          truncatedCount: 0,
          errors: errors,
          warnings: [],
          failureReasons: failureReasons
        };
      }
    } else {
      // 1. Direct structured airport formats (Clash YAML, sing-box JSON, SIP008 JSON)
      const directStructured: StructuredSubscriptionParseResult =
        AirportSubscriptionParser.parseStructuredSubscription(trimmed);
      if (directStructured.matchedFormat !== 'none') {
        return ProfileImportParser.finalizeStructuredResult(
          directStructured,
          sourceKind,
          false,
          existingDedupHashes
        );
      }

      // 2. Whole-body Base64 / Base64URL subscription (may decode to URI lines OR Clash YAML / JSON)
      if (!ProfileImportParser.looksLikeSupportedUriList(trimmed)) {
        const decoded: string | null = ProfileImportParser.tryDecodeBase64Subscription(trimmed);
        if (decoded !== null) {
          const decodedStructured: StructuredSubscriptionParseResult =
            AirportSubscriptionParser.parseStructuredSubscription(decoded);
          if (decodedStructured.matchedFormat !== 'none') {
            return ProfileImportParser.finalizeStructuredResult(
              decodedStructured,
              sourceKind,
              true,
              existingDedupHashes
            );
          }
          if (ProfileImportParser.looksLikeSupportedUriList(decoded)) {
            workingText = decoded;
            decodedFromBase64 = true;
          }
        }
      }
    }

    const rawLines: Array<string> = workingText.split(/\r?\n/);
    const expanded: Array<ExpandedImportLine> = [];
    for (let i = 0; i < rawLines.length; i++) {
      const cleanLine: string = rawLines[i].trim().replace(/[\u200B\uFEFF]/g, '');
      if (cleanLine.length === 0 || cleanLine.startsWith('#') || cleanLine.startsWith('//')) {
        continue;
      }
      // Support mixed multi-line pastes where individual lines contain a Base64-encoded block
      if (
        sourceKind !== 'single_uri' &&
        !ProfileImportParser.startsWithSupportedScheme(cleanLine) &&
        !/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(cleanLine)
      ) {
        const inlineDecoded: string | null = ProfileImportParser.tryDecodeBase64Subscription(cleanLine);
        if (inlineDecoded !== null && ProfileImportParser.looksLikeSupportedUriList(inlineDecoded)) {
          decodedFromBase64 = true;
          const subLines: Array<string> = inlineDecoded.split(/\r?\n/);
          for (let s = 0; s < subLines.length; s++) {
            const sub: string = subLines[s].trim().replace(/[\u200B\uFEFF]/g, '');
            if (sub.length === 0 || sub.startsWith('#') || sub.startsWith('//')) {
              continue;
            }
            expanded.push({ lineNumber: i + 1, text: sub, fromInlineBase64: true });
          }
          continue;
        }
      }
      expanded.push({ lineNumber: i + 1, text: cleanLine, fromInlineBase64: false });
    }

    const seenBatchHashes: Set<string> = new Set<string>();
    const candidates: Array<ParsedProfileCandidate> = [];
    let totalLinesScanned: number = 0;
    let invalidCount: number = 0;
    let duplicateCount: number = 0;
    let truncatedCount: number = 0;
    let insecureNodeCount: number = 0;

    for (let i = 0; i < expanded.length; i++) {
      const entry: ExpandedImportLine = expanded[i];
      totalLinesScanned += 1;

      const attempt: SingleUriParseAttempt = ProfileImportParser.parseSingleUriCandidateWithReason(entry.text);
      if (attempt.candidate === null) {
        invalidCount += 1;
        if (failureReasons.length < MAX_FAILURE_REASONS_DISPLAY) {
          const linePrefix: string = expanded.length > 1
            ? `第 ${entry.lineNumber} 行${entry.fromInlineBase64 ? '(Base64)' : ''}：`
            : '';
          failureReasons.push(Sanitizer.redactText(`${linePrefix}${attempt.failureReason}`));
        }
        continue;
      }

      const parsed: ParsedProfileCandidate = attempt.candidate;
      const isDupInBatch: boolean = seenBatchHashes.has(parsed.dedupHash);
      const isDupInStore: boolean = existingDedupHashes !== undefined && existingDedupHashes.has(parsed.dedupHash);
      if (isDupInBatch || isDupInStore) {
        duplicateCount += 1;
        continue;
      }

      if (candidates.length >= MAX_IMPORT_NODES_PER_BATCH) {
        truncatedCount += 1;
        continue;
      }

      seenBatchHashes.add(parsed.dedupHash);
      candidates.push(parsed);
      if (parsed.profile.tlsInsecure === true) {
        insecureNodeCount += 1;
      }
    }

    if (invalidCount > 0) {
      warnings.push(`已跳过 ${invalidCount} 条不支持或校验未通过的条目。`);
    }
    if (duplicateCount > 0) {
      warnings.push(`已自动去重 ${duplicateCount} 条重复节点。`);
    }
    if (truncatedCount > 0) {
      warnings.push(`单次最多导入 ${MAX_IMPORT_NODES_PER_BATCH} 条节点，已截断剩余 ${truncatedCount} 条。`);
    }
    if (insecureNodeCount > 0) {
      warnings.push(`其中 ${insecureNodeCount} 条节点启用了跳过证书校验（insecure），存在中间人风险，请仅在可信场景使用。`);
    }
    if (candidates.length === 0) {
      if (duplicateCount > 0 && invalidCount === 0) {
        errors.push('解析到的节点均已存在，无需重复导入。');
      } else if (failureReasons.length > 0 && expanded.length === 1) {
        errors.push(failureReasons[0]);
      } else {
        errors.push('未解析到有效的节点配置（支持 VLESS、VMess、Trojan、Shadowsocks、Hysteria2、TUIC、AnyTLS 及 Clash YAML / sing-box JSON / Base64 机场订阅）。');
      }
    }

    const formatLabel: string = decodedFromBase64
      ? 'Base64 机场订阅'
      : (sourceKind === 'single_uri' ? '单条节点链接' : '节点列表');

    return {
      valid: candidates.length > 0 && errors.length === 0,
      sourceKind: sourceKind,
      detectedFormatLabel: formatLabel,
      decodedFromBase64: decodedFromBase64,
      totalLinesScanned: totalLinesScanned,
      candidates: candidates,
      invalidCount: invalidCount,
      duplicateCount: duplicateCount,
      truncatedCount: truncatedCount,
      errors: errors,
      warnings: warnings,
      failureReasons: failureReasons
    };
  }

  private static finalizeStructuredResult(
    structured: StructuredSubscriptionParseResult,
    sourceKind: ImportSourceKind,
    decodedFromBase64: boolean,
    existingDedupHashes?: Set<string>
  ): ProfileImportPreview {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    const failureReasons: Array<string> = [];
    const seenBatchHashes: Set<string> = new Set<string>();
    const candidates: Array<ParsedProfileCandidate> = [];

    let invalidCount: number = 0;
    let duplicateCount: number = 0;
    let truncatedCount: number = 0;
    let insecureNodeCount: number = 0;

    for (let i = 0; i < structured.entries.length; i++) {
      const entry: StructuredNodeEntry = structured.entries[i];
      if (entry.profile === null) {
        invalidCount += 1;
        if (failureReasons.length < MAX_FAILURE_REASONS_DISPLAY && entry.failureReason.length > 0) {
          failureReasons.push(Sanitizer.redactText(entry.failureReason));
        }
        continue;
      }

      const attempt: SingleUriParseAttempt = ProfileImportParser.finalizeCandidateWithReason(
        entry.profile,
        entry.displayName,
        entry.profile.protocol.toUpperCase()
      );
      if (attempt.candidate === null) {
        invalidCount += 1;
        if (failureReasons.length < MAX_FAILURE_REASONS_DISPLAY) {
          failureReasons.push(Sanitizer.redactText(`节点「${entry.displayName}」：${attempt.failureReason}`));
        }
        continue;
      }

      const parsed: ParsedProfileCandidate = attempt.candidate;
      const isDupInBatch: boolean = seenBatchHashes.has(parsed.dedupHash);
      const isDupInStore: boolean = existingDedupHashes !== undefined && existingDedupHashes.has(parsed.dedupHash);
      if (isDupInBatch || isDupInStore) {
        duplicateCount += 1;
        continue;
      }

      if (candidates.length >= MAX_IMPORT_NODES_PER_BATCH) {
        truncatedCount += 1;
        continue;
      }

      seenBatchHashes.add(parsed.dedupHash);
      candidates.push(parsed);
      if (parsed.profile.tlsInsecure === true) {
        insecureNodeCount += 1;
      }
    }

    if (invalidCount > 0) {
      warnings.push(`已跳过 ${invalidCount} 条不受支持或无效的条目（如过期提示节点或旧协议）。`);
    }
    if (duplicateCount > 0) {
      warnings.push(`已自动去重 ${duplicateCount} 条重复节点。`);
    }
    if (truncatedCount > 0) {
      warnings.push(`单次最多导入 ${MAX_IMPORT_NODES_PER_BATCH} 条节点，已截断剩余 ${truncatedCount} 条。`);
    }
    if (insecureNodeCount > 0) {
      warnings.push(`其中 ${insecureNodeCount} 条节点启用了跳过证书校验（insecure），存在中间人风险，请仅在可信场景使用。`);
    }
    if (candidates.length === 0) {
      if (duplicateCount > 0 && invalidCount === 0) {
        errors.push('解析到的机场节点均已存在，无需重复导入。');
      } else {
        errors.push('订阅文件中未解析到可用节点，请检查机场订阅是否有效或是否已过期。');
      }
    }

    let detectedKind: UniversalInputKind = 'clash_yaml_subscription';
    let formatLabel: string = 'Clash / Mihomo YAML 订阅';
    if (structured.matchedFormat === 'singbox_json') {
      detectedKind = 'singbox_json_subscription';
      formatLabel = 'sing-box JSON 订阅';
    } else if (structured.matchedFormat === 'sip008_json') {
      detectedKind = 'sip008_json_subscription';
      formatLabel = 'Shadowsocks SIP008 订阅';
    }

    return {
      valid: candidates.length > 0 && errors.length === 0,
      sourceKind: sourceKind,
      detectedKind: decodedFromBase64 ? 'base64_subscription' : detectedKind,
      detectedFormatLabel: decodedFromBase64 ? `Base64 (${formatLabel})` : formatLabel,
      decodedFromBase64: decodedFromBase64,
      totalLinesScanned: structured.entries.length,
      candidates: candidates,
      invalidCount: invalidCount,
      duplicateCount: duplicateCount,
      truncatedCount: truncatedCount,
      errors: errors,
      warnings: warnings,
      failureReasons: failureReasons,
      clashCompatibility: structured.clashCompatibility,
      clashGroupModel: structured.clashGroupModel
    };
  }

  public static reconcileClashCompatibilityWithExisting(
    preview: ClashCompatibilityPreview,
    existingDirectDomains: Array<string>,
    existingProxyDomains: Array<string>,
    existingDirectExactDomains: Array<string> = [],
    existingProxyExactDomains: Array<string> = [],
    groupRemapOverrides: Array<ClashGroupRemapEntry> = []
  ): ClashCompatibilityPreview {
    return AirportSubscriptionParser.reconcileClashCompatibilityWithExisting(
      preview,
      existingDirectDomains,
      existingProxyDomains,
      existingDirectExactDomains,
      existingProxyExactDomains,
      groupRemapOverrides
    );
  }

  public static buildManualCandidate(
    displayName: string,
    profile: AuthorizedOutboundProfile
  ): ParsedProfileCandidate | null {
    const validation: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
    if (!validation.valid) {
      return null;
    }
    const maskedServer: string = Sanitizer.maskIdentifier(profile.server.trim());
    const safeName: string = ProfileImportParser.sanitizeDisplayName(
      displayName,
      `${profile.protocol.toUpperCase()} · ${maskedServer}:${profile.serverPort}`
    );
    const cloned: AuthorizedOutboundProfile = ProfileImportParser.cloneProfile(profile, safeName);
    return {
      displayName: safeName,
      regionTag: ProfileImportParser.inferRegionTag(safeName),
      maskedServer: maskedServer,
      dedupHash: ProfileImportParser.computeDedupHash(cloned),
      profile: cloned,
      sanitizedSummary: ProfileConfigManager.sanitizeProfileSummary(cloned)
    };
  }

  public static computeDedupHash(profile: AuthorizedOutboundProfile): string {
    const parts: Array<string> = [
      profile.protocol.toLowerCase(),
      profile.server.trim().toLowerCase(),
      String(profile.serverPort),
      profile.credential.trim(),
      profile.serverName.trim().toLowerCase(),
      profile.tlsEnabled ? '1' : '0',
      profile.cipherMethod.trim().toLowerCase(),
      String(profile.alterId),
      profile.flow !== undefined ? profile.flow.trim().toLowerCase() : '',
      profile.tlsInsecure === true ? '1' : '0',
      profile.utlsFingerprint !== undefined ? profile.utlsFingerprint.trim().toLowerCase() : '',
      profile.alpn !== undefined ? profile.alpn.join(',').toLowerCase() : '',
      profile.reality !== undefined ? profile.reality.publicKey.trim() : '',
      profile.reality !== undefined ? profile.reality.shortId.trim().toLowerCase() : '',
      profile.reality !== undefined ? profile.reality.flow.trim().toLowerCase() : '',
      profile.transport !== undefined ? profile.transport.type : '',
      profile.transport !== undefined ? profile.transport.path.trim() : '',
      profile.transport !== undefined ? profile.transport.host.trim().toLowerCase() : '',
      profile.transport !== undefined ? profile.transport.serviceName.trim() : '',
      profile.hysteria2 !== undefined ? `${profile.hysteria2.obfsType}:${profile.hysteria2.obfsPassword}` : '',
      profile.tuic !== undefined ? `${profile.tuic.password}:${profile.tuic.congestionControl}:${profile.tuic.udpRelayMode}` : '',
      profile.ssPlugin !== undefined ? `${profile.ssPlugin.plugin}:${profile.ssPlugin.pluginOpts}` : ''
    ];
    const canonical: string = parts.join('|');
    // Double independent 32-bit hashes -> 16-hex-char id that never leaks raw credentials
    let h1: number = 0x811c9dc5;
    let h2: number = 5381;
    for (let i = 0; i < canonical.length; i++) {
      const ch: number = canonical.charCodeAt(i);
      h1 ^= ch;
      h1 = Math.imul(h1, 0x01000193) >>> 0;
      h2 = (((h2 << 5) + h2) ^ ch) >>> 0;
    }
    return `${h1.toString(16).padStart(8, '0')}${h2.toString(16).padStart(8, '0')}`;
  }

  public static sanitizeDisplayName(rawName: string, fallback: string): string {
    const stripped: string = rawName
      .replace(/[\r\n\t\x00-\x1f\u200B\uFEFF]/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    const redacted: string = Sanitizer.redactText(stripped);
    if (redacted.length === 0) {
      return fallback.substring(0, MAX_DISPLAY_NAME_LENGTH);
    }
    return redacted.length > MAX_DISPLAY_NAME_LENGTH
      ? redacted.substring(0, MAX_DISPLAY_NAME_LENGTH)
      : redacted;
  }

  public static inferRegionTag(displayName: string): string {
    const lower: string = displayName.toLowerCase();
    if (lower.indexOf('香港') >= 0 || /\bhk\b/.test(lower) || lower.indexOf('hong kong') >= 0 || lower.indexOf('🇭🇰') >= 0) {
      return '香港';
    }
    if (lower.indexOf('日本') >= 0 || lower.indexOf('东京') >= 0 || lower.indexOf('大阪') >= 0 || /\bjp\b/.test(lower) || lower.indexOf('tokyo') >= 0 || lower.indexOf('🇯🇵') >= 0) {
      return '日本';
    }
    if (lower.indexOf('新加坡') >= 0 || lower.indexOf('狮城') >= 0 || /\bsg\b/.test(lower) || lower.indexOf('singapore') >= 0 || lower.indexOf('🇸🇬') >= 0) {
      return '新加坡';
    }
    if (lower.indexOf('美国') >= 0 || lower.indexOf('美西') >= 0 || lower.indexOf('美东') >= 0 || lower.indexOf('洛杉矶') >= 0 || lower.indexOf('圣何塞') >= 0 || /\bus\b/.test(lower) || lower.indexOf('usa') >= 0 || lower.indexOf('🇺🇸') >= 0) {
      return '美国';
    }
    if (lower.indexOf('台湾') >= 0 || lower.indexOf('台北') >= 0 || /\btw\b/.test(lower) || lower.indexOf('🇹🇼') >= 0) {
      return '台湾';
    }
    if (lower.indexOf('韩国') >= 0 || lower.indexOf('首尔') >= 0 || /\bkr\b/.test(lower) || lower.indexOf('🇰🇷') >= 0) {
      return '韩国';
    }
    if (lower.indexOf('德国') >= 0 || lower.indexOf('法兰克福') >= 0 || /\bde\b/.test(lower) || lower.indexOf('🇩🇪') >= 0) {
      return '德国';
    }
    if (lower.indexOf('英国') >= 0 || lower.indexOf('伦敦') >= 0 || /\buk\b/.test(lower) || lower.indexOf('🇬🇧') >= 0) {
      return '英国';
    }
    return '自定';
  }

  private static startsWithSupportedScheme(line: string): boolean {
    return /^(vless|vmess|trojan|ss|hysteria2|hy2|tuic|anytls):\/\//i.test(line);
  }

  private static extractSchemePrefix(line: string): string {
    const idx: number = line.indexOf('://');
    if (idx <= 0) {
      return '';
    }
    const raw: string = line.substring(0, idx).toLowerCase();
    return raw === 'hy2' ? 'hysteria2' : raw;
  }

  private static looksLikeSupportedUriList(text: string): boolean {
    return /^(vless|vmess|trojan|ss|hysteria2|hy2|tuic|anytls):\/\//im.test(text);
  }

  private static looksLikeAnySubscriptionPayload(text: string): boolean {
    return ProfileImportParser.looksLikeSupportedUriList(text) ||
      AirportSubscriptionParser.isClashYamlSubscription(text) ||
      AirportSubscriptionParser.isSingBoxJsonSubscription(text) ||
      AirportSubscriptionParser.isSip008JsonSubscription(text);
  }

  private static parseSingleUriCandidateWithReason(uri: string): SingleUriParseAttempt {
    if (uri.length === 0 || /[\r\n]/.test(uri)) {
      return { candidate: null, failureReason: '空行或包含非法换行符' };
    }
    if (uri.length > 4096) {
      return { candidate: null, failureReason: '单条链接长度超过 4096 字符上限' };
    }
    const lower: string = uri.toLowerCase();
    const rawFragment: string = ProfileImportParser.extractDecodedFragment(uri);

    if (lower.startsWith('http://')) {
      return { candidate: null, failureReason: '已拒绝明文 HTTP 链接（仅允许 HTTPS 订阅或支持的节点 URI）' };
    }
    if (lower.startsWith('https://')) {
      return { candidate: null, failureReason: 'HTTPS 订阅地址需单独粘贴并点击“读取订阅并预览”，不会在多行文本中自动拉取' };
    }

    if (lower.startsWith('vless://')) {
      const realityProfile: AuthorizedOutboundProfile | null = ProfileConfigManager.parseRealityUri(uri);
      if (realityProfile !== null) {
        return ProfileImportParser.finalizeCandidateWithReason(realityProfile, rawFragment, 'VLESS REALITY');
      }
      const generalVless: AuthorizedOutboundProfile | null = ProfileImportParser.parseVlessUri(uri);
      if (generalVless !== null) {
        const lbl: string = generalVless.tlsEnabled ? 'VLESS TLS' : 'VLESS';
        return ProfileImportParser.finalizeCandidateWithReason(generalVless, rawFragment, lbl);
      }
      return {
        candidate: null,
        failureReason: 'VLESS 链接参数不完整或不受支持（需包含有效 UUID、主机端口及有效的传输与安全参数）'
      };
    }

    if (lower.startsWith('vmess://')) {
      const vmess: ParsedUriProfileResult | null = ProfileImportParser.parseVmessUri(uri, rawFragment);
      if (vmess === null) {
        return {
          candidate: null,
          failureReason: 'vmess:// 链接格式无效（缺少服务器地址、有效端口或 UUID）'
        };
      }
      return ProfileImportParser.finalizeCandidateWithReason(vmess.profile, vmess.displayName, 'VMess');
    }

    if (lower.startsWith('trojan://')) {
      const trojan: AuthorizedOutboundProfile | null = ProfileImportParser.parseTrojanUri(uri);
      if (trojan === null) {
        return { candidate: null, failureReason: 'Trojan 链接格式无效（缺少密码、有效主机名或端口）' };
      }
      return ProfileImportParser.finalizeCandidateWithReason(trojan, rawFragment, 'Trojan');
    }

    if (lower.startsWith('hysteria2://') || lower.startsWith('hy2://')) {
      const hy2: AuthorizedOutboundProfile | null = ProfileImportParser.parseHysteria2Uri(uri);
      if (hy2 === null) {
        return { candidate: null, failureReason: 'Hysteria2 链接格式无效（缺少认证凭据、有效主机名或端口）' };
      }
      return ProfileImportParser.finalizeCandidateWithReason(hy2, rawFragment, 'Hysteria2');
    }

    if (lower.startsWith('ss://')) {
      const ss: AuthorizedOutboundProfile | null = ProfileImportParser.parseShadowsocksUri(uri);
      if (ss === null) {
        return { candidate: null, failureReason: 'Shadowsocks 链接格式无效（加密方式、凭据或主机端口缺失）' };
      }
      return ProfileImportParser.finalizeCandidateWithReason(ss, rawFragment, 'Shadowsocks');
    }

    if (lower.startsWith('tuic://')) {
      const tuic: AuthorizedOutboundProfile | null = ProfileImportParser.parseTuicUri(uri);
      if (tuic === null) {
        return { candidate: null, failureReason: 'TUIC 链接格式无效（缺少 UUID、密码、有效主机名或端口）' };
      }
      return ProfileImportParser.finalizeCandidateWithReason(tuic, rawFragment, 'TUIC');
    }

    if (lower.startsWith('anytls://')) {
      const anytls: AuthorizedOutboundProfile | null = ProfileImportParser.parseAnyTlsUri(uri);
      if (anytls === null) {
        return { candidate: null, failureReason: 'AnyTLS 链接格式无效（缺少密码、有效主机名或端口）' };
      }
      return ProfileImportParser.finalizeCandidateWithReason(anytls, rawFragment, 'AnyTLS');
    }

    if (lower.startsWith('ssr://')) {
      return {
        candidate: null,
        failureReason: '暂不支持已废弃的 ShadowsocksR (ssr://) 协议（sing-box 1.14 核心已移除该协议）'
      };
    }

    const schemeMatch: RegExpMatchArray | null = uri.match(/^([a-zA-Z][a-zA-Z0-9+.-]{0,18}):\/\//);
    if (schemeMatch !== null) {
      return {
        candidate: null,
        failureReason: `暂不支持的协议方案 (${schemeMatch[1].toLowerCase()}://)，当前支持 VLESS/VMess/Trojan/Shadowsocks/Hysteria2/TUIC/AnyTLS`
      };
    }
    return {
      candidate: null,
      failureReason: '非有效节点链接且不是可解码的订阅正文'
    };
  }

  private static finalizeCandidateWithReason(
    profile: AuthorizedOutboundProfile,
    rawFragment: string,
    protoLabel: string
  ): SingleUriParseAttempt {
    const check: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
    if (!check.valid) {
      const safeDetail: string = check.errors.length > 0
        ? Sanitizer.redactText(check.errors[0])
        : '节点参数未通过安全校验';
      return { candidate: null, failureReason: `${protoLabel} 校验失败：${safeDetail}` };
    }
    const maskedServer: string = Sanitizer.maskIdentifier(profile.server.trim());
    const fallbackName: string = `${profile.protocol.toUpperCase()}${profile.reality !== undefined ? ' REALITY' : ''} · ${maskedServer}:${profile.serverPort}`;
    const safeName: string = ProfileImportParser.sanitizeDisplayName(rawFragment, fallbackName);
    const cloned: AuthorizedOutboundProfile = ProfileImportParser.cloneProfile(profile, safeName);
    return {
      candidate: {
        displayName: safeName,
        regionTag: ProfileImportParser.inferRegionTag(safeName),
        maskedServer: maskedServer,
        dedupHash: ProfileImportParser.computeDedupHash(cloned),
        profile: cloned,
        sanitizedSummary: ProfileConfigManager.sanitizeProfileSummary(cloned)
      },
      failureReason: ''
    };
  }

  private static extractDecodedFragment(uri: string): string {
    const hashIdx: number = uri.indexOf('#');
    if (hashIdx < 0 || hashIdx + 1 >= uri.length) {
      return '';
    }
    const raw: string = uri.substring(hashIdx + 1).trim();
    try {
      return decodeURIComponent(raw);
    } catch (_err) {
      return raw;
    }
  }

  private static parseQueryMap(queryString: string): Map<string, string> | null {
    const map: Map<string, string> = new Map<string, string>();
    if (queryString.length === 0) {
      return map;
    }
    const pairs: Array<string> = queryString.split('&');
    for (let i = 0; i < pairs.length; i++) {
      const pair: string = pairs[i];
      if (pair.length === 0) {
        continue;
      }
      const eq: number = pair.indexOf('=');
      if (eq < 1) {
        continue;
      }
      try {
        const key: string = decodeURIComponent(pair.substring(0, eq)).toLowerCase();
        const val: string = decodeURIComponent(pair.substring(eq + 1));
        map.set(key, val);
      } catch (_err) {
        return null;
      }
    }
    return map;
  }

  private static parseBoolFlag(raw: string | undefined): boolean {
    if (raw === undefined) {
      return false;
    }
    const low: string = raw.trim().toLowerCase();
    return low === '1' || low === 'true' || low === 'yes';
  }

  private static parseAlpnParam(raw: string | undefined): Array<string> | undefined {
    if (raw === undefined || raw.trim().length === 0) {
      return undefined;
    }
    const out: Array<string> = [];
    const parts: Array<string> = raw.split(',');
    for (let i = 0; i < parts.length; i++) {
      const p: string = parts[i].trim();
      if (p.length > 0) {
        out.push(p);
      }
    }
    return out.length > 0 ? out : undefined;
  }

  private static buildTransportFromQuery(query: Map<string, string>): TransportProfile | null | undefined {
    const netRaw: string = (query.get('type') ?? query.get('net') ?? 'tcp').trim().toLowerCase();
    if (netRaw === '' || netRaw === 'tcp' || netRaw === 'raw' || netRaw === 'none') {
      const headerType: string = (query.get('headertype') ?? '').trim().toLowerCase();
      if (headerType === 'http') {
        return {
          type: 'http',
          path: (query.get('path') ?? '/').trim() || '/',
          host: (query.get('host') ?? '').trim(),
          serviceName: ''
        };
      }
      return undefined;
    }
    if (netRaw === 'ws' || netRaw === 'websocket') {
      const normWs: ParsedWsPathResult = AirportSubscriptionParser.normalizeWsPath(query.get('path') ?? '/');
      return {
        type: 'ws',
        path: normWs.path,
        host: (query.get('host') ?? '').trim(),
        serviceName: '',
        maxEarlyData: normWs.maxEarlyData > 0 ? normWs.maxEarlyData : undefined,
        earlyDataHeaderName: normWs.maxEarlyData > 0 ? normWs.earlyDataHeaderName : undefined
      };
    }
    if (netRaw === 'httpupgrade') {
      return {
        type: 'httpupgrade',
        path: (query.get('path') ?? '/').trim() || '/',
        host: (query.get('host') ?? '').trim(),
        serviceName: ''
      };
    }
    if (netRaw === 'grpc') {
      return {
        type: 'grpc',
        path: '',
        host: '',
        serviceName: (query.get('servicename') ?? query.get('path') ?? '').trim()
      };
    }
    if (netRaw === 'h2' || netRaw === 'http') {
      return {
        type: 'http',
        path: (query.get('path') ?? '/').trim() || '/',
        host: (query.get('host') ?? '').trim(),
        serviceName: ''
      };
    }
    // Unsupported transports (kcp, quic, xhttp/splithttp, etc.)
    return null;
  }

  private static splitHostPort(hostPortRaw: string): ParsedHostPort | null {
    const trimmed: string = hostPortRaw.replace(/\/$/, '').trim();
    if (trimmed.length === 0) {
      return null;
    }
    let host: string = '';
    let portStr: string = '';
    if (trimmed.startsWith('[')) {
      const closeIdx: number = trimmed.indexOf(']:');
      if (closeIdx < 2) {
        return null;
      }
      host = trimmed.substring(1, closeIdx);
      portStr = trimmed.substring(closeIdx + 2);
    } else {
      const colonIdx: number = trimmed.lastIndexOf(':');
      if (colonIdx <= 0) {
        return null;
      }
      host = trimmed.substring(0, colonIdx);
      portStr = trimmed.substring(colonIdx + 1);
    }
    if (!/^[0-9]{1,5}$/.test(portStr)) {
      return null;
    }
    const port: number = Number(portStr);
    if (!Number.isInteger(port) || port < 1 || port > 65535 || host.length === 0) {
      return null;
    }
    return { host: host, port: port };
  }

  private static parseVlessUri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const body: string = uri.substring(8).split('#')[0];
      const qIdx: number = body.indexOf('?');
      const auth: string = (qIdx >= 0 ? body.substring(0, qIdx) : body).replace(/\/$/, '');
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(body.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }
      const sec: string = (query.get('security') ?? '').trim().toLowerCase();
      // REALITY links must pass ProfileConfigManager.parseRealityUri; do not fall back on broken REALITY links.
      if (sec === 'reality') {
        return null;
      }
      if (sec !== 'tls' && sec !== 'none' && sec !== '') {
        return null;
      }
      const transport = ProfileImportParser.buildTransportFromQuery(query);
      if (transport === null) {
        return null;
      }
      const atIdx: number = auth.indexOf('@');
      if (atIdx <= 0) {
        return null;
      }
      const uuid: string = decodeURIComponent(auth.substring(0, atIdx)).trim();
      const hp = ProfileImportParser.splitHostPort(auth.substring(atIdx + 1));
      if (hp === null) {
        return null;
      }
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'vless';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = uuid;
      prof.tlsEnabled = sec === 'tls';
      const sni: string = (query.get('sni') ?? '').trim();
      const wsHost: string = transport !== undefined ? transport.host : '';
      prof.serverName = prof.tlsEnabled ? (sni.length > 0 ? sni : (wsHost.length > 0 ? wsHost : hp.host)) : '';
      const flow: string = (query.get('flow') ?? '').trim();
      if (flow.length > 0) {
        prof.flow = flow;
      }
      const fp: string = (query.get('fp') ?? '').trim().toLowerCase();
      if (fp.length > 0) {
        prof.utlsFingerprint = fp;
      }
      const alpn = ProfileImportParser.parseAlpnParam(query.get('alpn'));
      if (alpn !== undefined) {
        prof.alpn = alpn;
      }
      if (ProfileImportParser.parseBoolFlag(query.get('allowinsecure') ?? query.get('insecure'))) {
        prof.tlsInsecure = true;
      }
      if (transport !== undefined) {
        prof.transport = transport;
      }
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static parseVmessUri(uri: string, rawFragment: string): ParsedUriProfileResult | null {
    try {
      const restNoFrag: string = uri.substring(8).split('#')[0].trim();
      if (restNoFrag.length === 0) {
        return null;
      }

      // 1. Standard V2RayN Base64 JSON format: vmess://<base64-json>
      if (restNoFrag.indexOf('@') < 0 && restNoFrag.indexOf('?') < 0) {
        const decoded: string | null = ProfileImportParser.decodeBase64ToUtf8(restNoFrag);
        if (decoded === null) {
          return null;
        }
        const trimmedJson: string = decoded.trim();
        if (trimmedJson.startsWith('{')) {
          const obj: VmessJsonPayload = JSON.parse(trimmedJson) as VmessJsonPayload;
          const server: string = typeof obj.add === 'string' ? obj.add.trim() : '';
          const port: number = Number(obj.port ?? 0);
          const uuid: string = typeof obj.id === 'string' ? obj.id.trim() : '';
          if (server.length === 0 || !Number.isInteger(port) || port < 1 || port > 65535 || uuid.length === 0) {
            return null;
          }
          const aidNum: number = Number(obj.aid ?? 0);
          const scy: string = typeof obj.scy === 'string' && obj.scy.trim().length > 0 ? obj.scy.trim() : 'auto';
          const tlsStr: string = typeof obj.tls === 'string' ? obj.tls.trim().toLowerCase() : '';
          const tlsEnabled: boolean = tlsStr === 'tls' || tlsStr === '1' || tlsStr === 'true';
          const netStr: string = typeof obj.net === 'string' ? obj.net.trim().toLowerCase() : 'tcp';
          const headerType: string = typeof obj.type === 'string' ? obj.type.trim().toLowerCase() : '';
          const hostStr: string = typeof obj.host === 'string' ? obj.host.trim() : '';
          const pathStr: string = typeof obj.path === 'string' ? obj.path.trim() : '';
          const sniStr: string = typeof obj.sni === 'string' ? obj.sni.trim() : '';

          let transport: TransportProfile | undefined = undefined;
          if (netStr === 'ws' || netStr === 'websocket') {
            const normWs: ParsedWsPathResult = AirportSubscriptionParser.normalizeWsPath(pathStr.length > 0 ? pathStr : '/');
            transport = {
              type: 'ws',
              path: normWs.path,
              host: hostStr,
              serviceName: '',
              maxEarlyData: normWs.maxEarlyData > 0 ? normWs.maxEarlyData : undefined,
              earlyDataHeaderName: normWs.maxEarlyData > 0 ? normWs.earlyDataHeaderName : undefined
            };
          } else if (netStr === 'httpupgrade') {
            transport = {
              type: 'httpupgrade',
              path: pathStr.length > 0 ? pathStr : '/',
              host: hostStr,
              serviceName: ''
            };
          } else if (netStr === 'grpc') {
            transport = {
              type: 'grpc',
              path: '',
              host: '',
              serviceName: pathStr
            };
          } else if (netStr === 'h2' || netStr === 'http' || (netStr === 'tcp' && headerType === 'http')) {
            transport = {
              type: 'http',
              path: pathStr.length > 0 ? pathStr : '/',
              host: hostStr,
              serviceName: ''
            };
          } else if (netStr !== '' && netStr !== 'tcp' && netStr !== 'raw' && netStr !== 'none') {
            // Unsupported VMess transport (kcp / quic)
            return null;
          }

          const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
          prof.protocol = 'vmess';
          prof.server = server;
          prof.serverPort = port;
          prof.credential = uuid;
          prof.alterId = Number.isInteger(aidNum) && aidNum >= 0 ? aidNum : 0;
          prof.cipherMethod = scy;
          prof.tlsEnabled = tlsEnabled;
          prof.serverName = tlsEnabled
            ? (sniStr.length > 0 ? sniStr : (hostStr.length > 0 ? hostStr : server))
            : '';
          if (typeof obj.fp === 'string' && obj.fp.trim().length > 0) {
            prof.utlsFingerprint = obj.fp.trim().toLowerCase();
          }
          if (typeof obj.alpn === 'string') {
            const alpn = ProfileImportParser.parseAlpnParam(obj.alpn);
            if (alpn !== undefined) {
              prof.alpn = alpn;
            }
          }
          const rawIns: string = obj.insecure !== undefined ? String(obj.insecure) : (obj.allowInsecure !== undefined ? String(obj.allowInsecure) : '');
          if (ProfileImportParser.parseBoolFlag(rawIns)) {
            prof.tlsInsecure = true;
          }
          if (transport !== undefined) {
            prof.transport = transport;
          }
          const psName: string = typeof obj.ps === 'string' && obj.ps.trim().length > 0 ? obj.ps.trim() : rawFragment;
          return { profile: prof, displayName: psName };
        }
      }

      // 2. Shadowrocket / URI fallback: vmess://[base64(method:uuid@host:port) | uuid@host:port]?...
      const qIdx: number = restNoFrag.indexOf('?');
      let authPart: string = (qIdx >= 0 ? restNoFrag.substring(0, qIdx) : restNoFrag).replace(/\/$/, '');
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(restNoFrag.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }
      if (authPart.indexOf('@') < 0) {
        const b64Auth: string | null = ProfileImportParser.decodeBase64ToUtf8(authPart);
        if (b64Auth === null || b64Auth.indexOf('@') < 0) {
          return null;
        }
        authPart = b64Auth.trim();
      }
      const atIdx: number = authPart.lastIndexOf('@');
      if (atIdx <= 0) {
        return null;
      }
      const userPart: string = decodeURIComponent(authPart.substring(0, atIdx)).trim();
      const hp = ProfileImportParser.splitHostPort(authPart.substring(atIdx + 1));
      if (hp === null) {
        return null;
      }
      let cipher: string = (query.get('encryption') ?? query.get('cipher') ?? 'auto').trim();
      let uuid: string = userPart;
      const colonIdx: number = userPart.indexOf(':');
      if (colonIdx > 0) {
        cipher = userPart.substring(0, colonIdx).trim() || 'auto';
        uuid = userPart.substring(colonIdx + 1).trim();
      }

      // Map Shadowrocket `obfs=websocket&obfsParam=...` onto standard transport keys
      const obfsParam: string = (query.get('obfs') ?? '').trim().toLowerCase();
      if (!query.has('type') && obfsParam === 'websocket') {
        query.set('type', 'ws');
        if (!query.has('host') && query.has('obfsparam')) {
          query.set('host', query.get('obfsparam') ?? '');
        }
      } else if (!query.has('type') && obfsParam === 'http') {
        query.set('type', 'http');
        if (!query.has('host') && query.has('obfsparam')) {
          query.set('host', query.get('obfsparam') ?? '');
        }
      }

      const transport = ProfileImportParser.buildTransportFromQuery(query);
      if (transport === null) {
        return null;
      }
      const secFlag: string = (query.get('security') ?? query.get('tls') ?? '').trim().toLowerCase();
      const tlsEnabled: boolean = secFlag === 'tls' || secFlag === '1' || secFlag === 'true';
      const aidNum: number = Number((query.get('alterid') ?? query.get('aid') ?? '0').trim());

      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'vmess';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = uuid;
      prof.cipherMethod = cipher.length > 0 ? cipher : 'auto';
      prof.alterId = Number.isInteger(aidNum) && aidNum >= 0 ? aidNum : 0;
      prof.tlsEnabled = tlsEnabled;
      const sni: string = (query.get('sni') ?? query.get('peer') ?? '').trim();
      const wsHost: string = transport !== undefined ? transport.host : '';
      prof.serverName = tlsEnabled ? (sni.length > 0 ? sni : (wsHost.length > 0 ? wsHost : hp.host)) : '';
      if (ProfileImportParser.parseBoolFlag(query.get('allowinsecure') ?? query.get('insecure'))) {
        prof.tlsInsecure = true;
      }
      const alpn = ProfileImportParser.parseAlpnParam(query.get('alpn'));
      if (alpn !== undefined) {
        prof.alpn = alpn;
      }
      if (transport !== undefined) {
        prof.transport = transport;
      }
      const remarks: string = (query.get('remarks') ?? '').trim();
      return { profile: prof, displayName: rawFragment.length > 0 ? rawFragment : remarks };
    } catch (_err) {
      return null;
    }
  }

  private static parseTrojanUri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const body: string = uri.substring(9).split('#')[0];
      const qIdx: number = body.indexOf('?');
      const auth: string = (qIdx >= 0 ? body.substring(0, qIdx) : body).replace(/\/$/, '');
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(body.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }
      const transport = ProfileImportParser.buildTransportFromQuery(query);
      if (transport === null) {
        return null;
      }
      const atIdx: number = auth.indexOf('@');
      if (atIdx <= 0) {
        return null;
      }
      const password: string = decodeURIComponent(auth.substring(0, atIdx)).trim();
      const hp = ProfileImportParser.splitHostPort(auth.substring(atIdx + 1));
      if (hp === null || password.length === 0) {
        return null;
      }
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'trojan';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = password;
      prof.tlsEnabled = true;
      const wsHost: string = transport !== undefined ? transport.host : '';
      prof.serverName = (query.get('sni') ?? query.get('peer') ?? (wsHost.length > 0 ? wsHost : hp.host)).trim();
      const fp: string = (query.get('fp') ?? '').trim().toLowerCase();
      if (fp.length > 0) {
        prof.utlsFingerprint = fp;
      }
      const alpn = ProfileImportParser.parseAlpnParam(query.get('alpn'));
      if (alpn !== undefined) {
        prof.alpn = alpn;
      }
      if (ProfileImportParser.parseBoolFlag(query.get('allowinsecure') ?? query.get('insecure'))) {
        prof.tlsInsecure = true;
      }
      if (transport !== undefined) {
        prof.transport = transport;
      }
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static parseHysteria2Uri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const prefixLen: number = uri.toLowerCase().startsWith('hysteria2://') ? 12 : 6;
      const body: string = uri.substring(prefixLen).split('#')[0];
      const qIdx: number = body.indexOf('?');
      const auth: string = (qIdx >= 0 ? body.substring(0, qIdx) : body).replace(/\/$/, '');
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(body.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }
      const atIdx: number = auth.lastIndexOf('@');
      if (atIdx <= 0) {
        return null;
      }
      const password: string = decodeURIComponent(auth.substring(0, atIdx)).trim();
      const hp = ProfileImportParser.splitHostPort(auth.substring(atIdx + 1));
      if (hp === null || password.length === 0) {
        return null;
      }
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'hysteria2';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = password;
      prof.tlsEnabled = true;
      prof.serverName = (query.get('sni') ?? hp.host).trim();
      if (ProfileImportParser.parseBoolFlag(query.get('insecure') ?? query.get('allowinsecure'))) {
        prof.tlsInsecure = true;
      }
      const alpn = ProfileImportParser.parseAlpnParam(query.get('alpn'));
      if (alpn !== undefined) {
        prof.alpn = alpn;
      }
      const obfsType: string = (query.get('obfs') ?? '').trim().toLowerCase();
      const obfsPass: string = (query.get('obfs-password') ?? '').trim();
      const upMbps: number | undefined = AirportSubscriptionParser.parseBandwidthMbps(query.get('upmbps') ?? query.get('up'));
      const downMbps: number | undefined = AirportSubscriptionParser.parseBandwidthMbps(query.get('downmbps') ?? query.get('down'));
      if (obfsType.length > 0 || upMbps !== undefined || downMbps !== undefined) {
        prof.hysteria2 = {
          obfsType: obfsType,
          obfsPassword: obfsPass,
          upMbps: upMbps,
          downMbps: downMbps
        };
      }
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static parseShadowsocksUri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const noHash: string = uri.substring(5).split('#')[0].trim();
      const qIdx: number = noHash.indexOf('?');
      const body: string = (qIdx >= 0 ? noHash.substring(0, qIdx) : noHash).trim();
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(noHash.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }

      let method: string = '';
      let password: string = '';
      let hostPortRaw: string = '';

      const atIdx: number = body.lastIndexOf('@');
      if (atIdx > 0) {
        const userInfoRaw: string = body.substring(0, atIdx);
        hostPortRaw = body.substring(atIdx + 1);
        let decodedUserInfo: string = '';
        if (userInfoRaw.indexOf(':') >= 0) {
          decodedUserInfo = decodeURIComponent(userInfoRaw);
        } else {
          const b64: string | null = ProfileImportParser.decodeBase64ToUtf8(userInfoRaw);
          if (b64 === null) {
            return null;
          }
          decodedUserInfo = b64;
        }
        const sep: number = decodedUserInfo.indexOf(':');
        if (sep <= 0) {
          return null;
        }
        method = decodedUserInfo.substring(0, sep).trim();
        password = decodedUserInfo.substring(sep + 1).trim();
      } else {
        const decodedFull: string | null = ProfileImportParser.decodeBase64ToUtf8(body);
        if (decodedFull === null) {
          return null;
        }
        const fullAt: number = decodedFull.lastIndexOf('@');
        if (fullAt <= 0) {
          return null;
        }
        const credPart: string = decodedFull.substring(0, fullAt);
        hostPortRaw = decodedFull.substring(fullAt + 1);
        const sep: number = credPart.indexOf(':');
        if (sep <= 0) {
          return null;
        }
        method = credPart.substring(0, sep).trim();
        password = credPart.substring(sep + 1).trim();
      }

      const hp = ProfileImportParser.splitHostPort(hostPortRaw);
      if (hp === null || method.length === 0 || password.length === 0) {
        return null;
      }
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'shadowsocks';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = password;
      prof.cipherMethod = method;
      prof.tlsEnabled = false;
      prof.serverName = '';

      // SIP002 plugin query (e.g. ?plugin=obfs-local;obfs=http;obfs-host=cdn.example.com)
      const pluginParam: string = (query.get('plugin') ?? '').trim();
      if (pluginParam.length > 0) {
        const semiIdx: number = pluginParam.indexOf(';');
        const rawPluginName: string = (semiIdx >= 0 ? pluginParam.substring(0, semiIdx) : pluginParam).trim();
        const rawPluginOpts: string = semiIdx >= 0 ? pluginParam.substring(semiIdx + 1).trim() : '';
        const normPlugin: string = AirportSubscriptionParser.normalizeSsPluginName(rawPluginName);
        if (normPlugin.length > 0) {
          prof.ssPlugin = {
            plugin: normPlugin,
            pluginOpts: rawPluginOpts
          };
        }
      }
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static parseTuicUri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const body: string = uri.substring(7).split('#')[0];
      const qIdx: number = body.indexOf('?');
      const auth: string = (qIdx >= 0 ? body.substring(0, qIdx) : body).replace(/\/$/, '');
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(body.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }
      const atIdx: number = auth.lastIndexOf('@');
      if (atIdx <= 0) {
        return null;
      }
      const userInfo: string = decodeURIComponent(auth.substring(0, atIdx));
      const colonIdx: number = userInfo.indexOf(':');
      if (colonIdx <= 0) {
        return null;
      }
      const uuid: string = userInfo.substring(0, colonIdx).trim();
      const password: string = userInfo.substring(colonIdx + 1).trim();
      const hp = ProfileImportParser.splitHostPort(auth.substring(atIdx + 1));
      if (hp === null || uuid.length === 0) {
        return null;
      }
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'tuic';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = uuid;
      prof.tlsEnabled = true;
      prof.serverName = (query.get('sni') ?? hp.host).trim();
      if (ProfileImportParser.parseBoolFlag(query.get('allow_insecure') ?? query.get('insecure') ?? query.get('allowinsecure'))) {
        prof.tlsInsecure = true;
      }
      const alpn = ProfileImportParser.parseAlpnParam(query.get('alpn'));
      if (alpn !== undefined) {
        prof.alpn = alpn;
      }
      prof.tuic = {
        password: password,
        congestionControl: (query.get('congestion_control') ?? 'bbr').trim().toLowerCase(),
        udpRelayMode: (query.get('udp_relay_mode') ?? 'native').trim().toLowerCase(),
        zeroRttHandshake: ProfileImportParser.parseBoolFlag(query.get('reduce_rtt') ?? query.get('zero_rtt_handshake'))
      };
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static parseAnyTlsUri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const body: string = uri.substring(9).split('#')[0];
      const qIdx: number = body.indexOf('?');
      const auth: string = (qIdx >= 0 ? body.substring(0, qIdx) : body).replace(/\/$/, '');
      const query: Map<string, string> | null = qIdx >= 0
        ? ProfileImportParser.parseQueryMap(body.substring(qIdx + 1))
        : new Map<string, string>();
      if (query === null) {
        return null;
      }
      const atIdx: number = auth.lastIndexOf('@');
      if (atIdx <= 0) {
        return null;
      }
      const password: string = decodeURIComponent(auth.substring(0, atIdx)).trim();
      const hp = ProfileImportParser.splitHostPort(auth.substring(atIdx + 1));
      if (hp === null || password.length === 0) {
        return null;
      }
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = 'anytls';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = password;
      prof.tlsEnabled = true;
      prof.serverName = (query.get('sni') ?? hp.host).trim();
      const fp: string = (query.get('fp') ?? '').trim().toLowerCase();
      if (fp.length > 0) {
        prof.utlsFingerprint = fp;
      }
      const alpn = ProfileImportParser.parseAlpnParam(query.get('alpn'));
      if (alpn !== undefined) {
        prof.alpn = alpn;
      }
      if (ProfileImportParser.parseBoolFlag(query.get('insecure') ?? query.get('allowinsecure'))) {
        prof.tlsInsecure = true;
      }
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static tryDecodeBase64Subscription(raw: string): string | null {
    const compact: string = raw.replace(/\s+/g, '');
    if (compact.length < 16 || !/^[A-Za-z0-9+/_=-]+$/.test(compact)) {
      return null;
    }
    return ProfileImportParser.decodeBase64ToUtf8(compact);
  }

  /** Pure ArkTS Base64 / Base64URL -> UTF-8 decoder with zero external runtime dependencies. */
  public static decodeBase64ToUtf8(raw: string): string | null {
    const normalized: string = raw.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
    if (normalized.length === 0) {
      return null;
    }
    const padLen: number = (4 - (normalized.length % 4)) % 4;
    const padded: string = normalized + '='.repeat(padLen);
    if (padded.length % 4 !== 0) {
      return null;
    }

    const bytes: Array<number> = [];
    for (let i = 0; i < padded.length; i += 4) {
      const c0: string = padded.charAt(i);
      const c1: string = padded.charAt(i + 1);
      const c2: string = padded.charAt(i + 2);
      const c3: string = padded.charAt(i + 3);
      const v0: number = BASE64_ALPHABET.indexOf(c0);
      const v1: number = BASE64_ALPHABET.indexOf(c1);
      const v2: number = c2 === '=' ? 0 : BASE64_ALPHABET.indexOf(c2);
      const v3: number = c3 === '=' ? 0 : BASE64_ALPHABET.indexOf(c3);
      if (v0 < 0 || v1 < 0 || (c2 !== '=' && v2 < 0) || (c3 !== '=' && v3 < 0)) {
        return null;
      }
      const triple: number = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3;
      bytes.push((triple >> 16) & 0xff);
      if (c2 !== '=') {
        bytes.push((triple >> 8) & 0xff);
      }
      if (c3 !== '=') {
        bytes.push(triple & 0xff);
      }
    }
    return ProfileImportParser.decodeUtf8Bytes(bytes);
  }

  private static decodeUtf8Bytes(bytes: Array<number>): string {
    let out: string = '';
    let i: number = 0;
    while (i < bytes.length) {
      const b0: number = bytes[i];
      if (b0 < 0x80) {
        out += String.fromCharCode(b0);
        i += 1;
      } else if ((b0 & 0xe0) === 0xc0 && i + 1 < bytes.length) {
        const b1: number = bytes[i + 1];
        out += String.fromCharCode(((b0 & 0x1f) << 6) | (b1 & 0x3f));
        i += 2;
      } else if ((b0 & 0xf0) === 0xe0 && i + 2 < bytes.length) {
        const b1: number = bytes[i + 1];
        const b2: number = bytes[i + 2];
        out += String.fromCharCode(((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f));
        i += 3;
      } else if ((b0 & 0xf8) === 0xf0 && i + 3 < bytes.length) {
        const b1: number = bytes[i + 1];
        const b2: number = bytes[i + 2];
        const b3: number = bytes[i + 3];
        const cp: number = (((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f)) - 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
        i += 4;
      } else {
        i += 1;
      }
    }
    return out;
  }

  private static cloneProfile(src: AuthorizedOutboundProfile, label: string): AuthorizedOutboundProfile {
    let realityCopy: RealityProfile | undefined = undefined;
    if (src.reality !== undefined) {
      realityCopy = {
        publicKey: src.reality.publicKey.trim(),
        shortId: src.reality.shortId.trim(),
        fingerprint: src.reality.fingerprint.trim(),
        flow: src.reality.flow.trim()
      };
    }
    let transportCopy: TransportProfile | undefined = undefined;
    if (src.transport !== undefined) {
      transportCopy = {
        type: src.transport.type,
        path: src.transport.path.trim(),
        host: src.transport.host.trim(),
        serviceName: src.transport.serviceName.trim(),
        maxEarlyData: src.transport.maxEarlyData,
        earlyDataHeaderName: src.transport.earlyDataHeaderName
      };
    }
    let hy2Copy: Hysteria2Options | undefined = undefined;
    if (src.hysteria2 !== undefined) {
      hy2Copy = {
        obfsType: src.hysteria2.obfsType.trim(),
        obfsPassword: src.hysteria2.obfsPassword.trim(),
        upMbps: src.hysteria2.upMbps,
        downMbps: src.hysteria2.downMbps
      };
    }
    let tuicCopy: TuicOptions | undefined = undefined;
    if (src.tuic !== undefined) {
      tuicCopy = {
        password: src.tuic.password.trim(),
        congestionControl: src.tuic.congestionControl.trim(),
        udpRelayMode: src.tuic.udpRelayMode.trim(),
        zeroRttHandshake: src.tuic.zeroRttHandshake
      };
    }
    let ssPluginCopy: ShadowsocksPluginOptions | undefined = undefined;
    if (src.ssPlugin !== undefined) {
      ssPluginCopy = {
        plugin: src.ssPlugin.plugin.trim(),
        pluginOpts: src.ssPlugin.pluginOpts.trim()
      };
    }
    return {
      profileId: src.profileId,
      label: label,
      protocol: src.protocol,
      server: src.server.trim(),
      serverPort: src.serverPort,
      credential: src.credential.trim(),
      tlsEnabled: src.tlsEnabled,
      serverName: src.serverName.trim(),
      cipherMethod: src.cipherMethod.trim(),
      alterId: src.alterId,
      flow: src.flow !== undefined ? src.flow.trim() : undefined,
      tlsInsecure: src.tlsInsecure === true ? true : undefined,
      alpn: src.alpn !== undefined && src.alpn.length > 0 ? src.alpn.slice() : undefined,
      utlsFingerprint: src.utlsFingerprint !== undefined && src.utlsFingerprint.trim().length > 0
        ? src.utlsFingerprint.trim().toLowerCase()
        : undefined,
      reality: realityCopy,
      transport: transportCopy,
      hysteria2: hy2Copy,
      tuic: tuicCopy,
      ssPlugin: ssPluginCopy
    };
  }
}
