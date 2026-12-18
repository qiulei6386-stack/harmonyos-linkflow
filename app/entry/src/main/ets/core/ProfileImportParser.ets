import { Sanitizer } from '../common/Sanitizer';
import { ProfileConfigManager } from './ProfileConfigManager';
import type { AuthorizedOutboundProfile, ConfigValidationResult, RealityProfile } from './ProfileConfigManager';

export type ImportSourceKind = 'single_uri' | 'offline_body' | 'https_subscription' | 'manual_form';

export const MAX_IMPORT_BODY_CHARS: number = 262144;
export const MAX_IMPORT_NODES_PER_BATCH: number = 64;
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
  requiresExplicitFetch?: boolean;
  normalizedHttpsUrl?: string;
  maskedSubscriptionHost?: string;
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

interface ExpandedImportLine {
  lineNumber: number;
  text: string;
  fromInlineBase64: boolean;
}

export type AutoImportDetectedKind = 'empty' | 'https_subscription' | 'single_uri' | 'offline_body';

export type UniversalInputKind =
  | 'empty'
  | 'https_subscription'
  | 'http_rejected'
  | 'single_uri'
  | 'mixed_multiline'
  | 'plaintext_subscription'
  | 'base64_subscription';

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
   * Fine-grained single-input auto-classifier for the unified Profiles input box:
   * distinguishes empty, HTTPS subscription URL, rejected plaintext HTTP URL, single node URI,
   * Base64 subscription body, plaintext multi-node subscription body, and mixed multi-line paste.
   * Pure offline inspection: NEVER reads clipboard and NEVER performs any network fetch.
   */
  public static classifyUniversalInput(rawInput: string): UniversalInputKind {
    const cleaned: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');
    if (cleaned.length === 0) {
      return 'empty';
    }
    const rawLines: Array<string> = cleaned
      .split(/\r?\n/)
      .map((l: string) => l.trim().replace(/[\u200B\uFEFF]/g, ''))
      .filter((l: string) => l.length > 0);

    if (rawLines.length === 1) {
      const single: string = rawLines[0];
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
      if (decodedSingle !== null && ProfileImportParser.looksLikeSupportedUriList(decodedSingle)) {
        return 'base64_subscription';
      }
      if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(single)) {
        return 'single_uri';
      }
      return 'mixed_multiline';
    }

    if (!ProfileImportParser.looksLikeSupportedUriList(cleaned)) {
      const decodedWhole: string | null = ProfileImportParser.tryDecodeBase64Subscription(cleaned);
      if (decodedWhole !== null && ProfileImportParser.looksLikeSupportedUriList(decodedWhole)) {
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
   * Single-input universal parser: accepts single URI, mixed multi-line input (mixed protocols,
   * comments, invalid lines, embedded Base64 lines), plaintext subscription body, Base64/Base64URL
   * subscription body, or HTTPS subscription URL (never auto-fetches; returns requiresExplicitFetch=true).
   */
  public static parseUniversalInput(
    rawInput: string,
    existingDedupHashes?: Set<string>
  ): ProfileImportPreview {
    const kind: UniversalInputKind = ProfileImportParser.classifyUniversalInput(rawInput);
    const trimmed: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');

    if (kind === 'empty') {
      return {
        valid: false,
        sourceKind: 'single_uri',
        detectedKind: 'empty',
        requiresExplicitFetch: false,
        decodedFromBase64: false,
        totalLinesScanned: 0,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: ['请先主动粘贴节点链接、混合多行文本、订阅正文或 HTTPS 订阅地址。'],
        warnings: [],
        failureReasons: []
      };
    }

    if (kind === 'http_rejected') {
      const reason: string = '已拒绝明文 HTTP 链接：订阅更新仅支持 HTTPS 加密地址（禁止明文 HTTP 与自动跳转）。';
      return {
        valid: false,
        sourceKind: 'https_subscription',
        detectedKind: 'http_rejected',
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
    preview.detectedKind = preview.decodedFromBase64 && kind !== 'mixed_multiline'
      ? 'base64_subscription'
      : kind;
    preview.requiresExplicitFetch = false;
    return preview;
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
   * Parses a single user-entered node URI (VLESS REALITY, VLESS TLS, Trojan, Shadowsocks, Hysteria2/hy2)
   * OR a mixed multi-line / plaintext / Base64 / Base64URL subscription body into validated,
   * deduplicated candidates with explicit redacted per-line failure reasons.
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
        errors: ['导入内容为空，请粘贴单条节点链接或已下载的订阅正文。'],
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
    } else if (!ProfileImportParser.looksLikeSupportedUriList(trimmed)) {
      const decoded: string | null = ProfileImportParser.tryDecodeBase64Subscription(trimmed);
      if (decoded !== null && ProfileImportParser.looksLikeSupportedUriList(decoded)) {
        workingText = decoded;
        decodedFromBase64 = true;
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
    if (candidates.length === 0) {
      if (duplicateCount > 0 && invalidCount === 0) {
        errors.push('解析到的节点均已存在，无需重复导入。');
      } else if (failureReasons.length > 0 && expanded.length === 1) {
        errors.push(failureReasons[0]);
      } else {
        errors.push('未解析到有效的节点配置（当前支持 VLESS REALITY、VLESS TLS、Trojan、Shadowsocks 与 Hysteria2 链接）。');
      }
    }

    return {
      valid: candidates.length > 0 && errors.length === 0,
      sourceKind: sourceKind,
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
      profile.reality !== undefined ? profile.reality.publicKey.trim() : '',
      profile.reality !== undefined ? profile.reality.shortId.trim().toLowerCase() : '',
      profile.reality !== undefined ? profile.reality.flow.trim().toLowerCase() : ''
    ];
    const canonical: string = parts.join('|');
    // Double independent 32-bit hashes -> 16-hex-char fingerprint that never leaks raw credentials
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
    if (lower.indexOf('香港') >= 0 || lower.indexOf('hk') >= 0 || lower.indexOf('hong kong') >= 0) {
      return '香港';
    }
    if (lower.indexOf('日本') >= 0 || lower.indexOf('东京') >= 0 || lower.indexOf('大阪') >= 0 || lower.indexOf('jp') >= 0 || lower.indexOf('tokyo') >= 0) {
      return '日本';
    }
    if (lower.indexOf('新加坡') >= 0 || lower.indexOf('狮城') >= 0 || lower.indexOf('sg') >= 0 || lower.indexOf('singapore') >= 0) {
      return '新加坡';
    }
    if (lower.indexOf('美国') >= 0 || lower.indexOf('美西') >= 0 || lower.indexOf('洛杉矶') >= 0 || lower.indexOf('us') >= 0 || lower.indexOf('usa') >= 0) {
      return '美国';
    }
    if (lower.indexOf('台湾') >= 0 || lower.indexOf('台北') >= 0 || lower.indexOf('tw') >= 0) {
      return '台湾';
    }
    if (lower.indexOf('韩国') >= 0 || lower.indexOf('首尔') >= 0 || lower.indexOf('kr') >= 0) {
      return '韩国';
    }
    if (lower.indexOf('德国') >= 0 || lower.indexOf('法兰克福') >= 0 || lower.indexOf('de') >= 0) {
      return '德国';
    }
    if (lower.indexOf('英国') >= 0 || lower.indexOf('伦敦') >= 0 || lower.indexOf('uk') >= 0) {
      return '英国';
    }
    return '自定';
  }

  private static startsWithSupportedScheme(line: string): boolean {
    return /^(vless|trojan|ss|hysteria2|hy2):\/\//i.test(line);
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
    return /^(vless|trojan|ss|hysteria2|hy2):\/\//im.test(text);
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
      const tlsVless: AuthorizedOutboundProfile | null = ProfileImportParser.parsePlainVlessTlsUri(uri);
      if (tlsVless !== null) {
        return ProfileImportParser.finalizeCandidateWithReason(tlsVless, rawFragment, 'VLESS TLS');
      }
      return {
        candidate: null,
        failureReason: 'VLESS 链接参数不完整或不受支持（需包含有效 UUID、主机端口及 security=reality+pbk+sni 或 security=tls）'
      };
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

    const schemeMatch: RegExpMatchArray | null = uri.match(/^([a-zA-Z][a-zA-Z0-9+.-]{0,18}):\/\//);
    if (schemeMatch !== null) {
      return {
        candidate: null,
        failureReason: `暂不支持的协议方案 (${schemeMatch[1].toLowerCase()}://)，当前支持 VLESS/Trojan/Shadowsocks/Hysteria2`
      };
    }
    return {
      candidate: null,
      failureReason: '非有效节点链接且不是可解码的 Base64 订阅正文'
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

  private static parsePlainVlessTlsUri(uri: string): AuthorizedOutboundProfile | null {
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
      const sec: string = (query.get('security') ?? '').toLowerCase();
      if (sec !== 'tls') {
        return null;
      }
      const transport: string = (query.get('type') ?? 'tcp').toLowerCase();
      if (transport !== 'tcp' && transport !== 'raw') {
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
      prof.tlsEnabled = true;
      prof.serverName = (query.get('sni') ?? hp.host).trim();
      return prof;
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
      prof.serverName = (query.get('sni') ?? query.get('peer') ?? hp.host).trim();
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
      prof.protocol = 'hysteria2';
      prof.server = hp.host;
      prof.serverPort = hp.port;
      prof.credential = password;
      prof.tlsEnabled = true;
      prof.serverName = (query.get('sni') ?? hp.host).trim();
      return prof;
    } catch (_err) {
      return null;
    }
  }

  private static parseShadowsocksUri(uri: string): AuthorizedOutboundProfile | null {
    try {
      const body: string = uri.substring(5).split('#')[0].split('?')[0].trim();
      let method: string = '';
      let password: string = '';
      let hostPortRaw: string = '';

      const atIdx: number = body.indexOf('@');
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
      reality: realityCopy
    };
  }
}
