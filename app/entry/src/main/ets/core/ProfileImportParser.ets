import { Sanitizer } from '../common/Sanitizer';
import { ProfileConfigManager } from './ProfileConfigManager';
import type { AuthorizedOutboundProfile, ConfigValidationResult, RealityProfile } from './ProfileConfigManager';

export type ImportSourceKind = 'single_uri' | 'offline_body' | 'https_subscription' | 'manual_form';

export const MAX_IMPORT_BODY_CHARS: number = 262144;
export const MAX_IMPORT_NODES_PER_BATCH: number = 64;
export const MAX_DISPLAY_NAME_LENGTH: number = 48;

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

export type AutoImportDetectedKind = 'empty' | 'https_subscription' | 'single_uri' | 'offline_body';

const BASE64_ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export class ProfileImportParser {
  /**
   * Automatically classifies user-entered text into HTTPS subscription URL, single proxy URI,
   * or offline subscription body (multi-line or Base64) WITHOUT touching clipboard or network.
   */
  public static detectAutoImportKind(rawInput: string): AutoImportDetectedKind {
    const cleaned: string = rawInput.trim().replace(/[\u200B\uFEFF]/g, '');
    if (cleaned.length === 0) {
      return 'empty';
    }
    const lines: Array<string> = cleaned
      .split(/\r?\n/)
      .map((l: string) => l.trim())
      .filter((l: string) => l.length > 0);
    if (lines.length === 1) {
      const single: string = lines[0];
      if (/^https?:\/\//i.test(single)) {
        return 'https_subscription';
      }
      if (/^(vless|trojan|ss|hysteria2|hy2):\/\//i.test(single)) {
        return 'single_uri';
      }
    }
    return 'offline_body';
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
   * Parses a single user-entered node URI (VLESS REALITY, VLESS TLS, Trojan, Shadowsocks, Hysteria2)
   * OR a multi-line / Base64 / Base64URL subscription body into validated, deduplicated candidates.
   */
  public static parseImportContent(
    rawInput: string,
    sourceKind: ImportSourceKind,
    existingDedupHashes?: Set<string>
  ): ProfileImportPreview {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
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
        warnings: []
      };
    }

    if (trimmed.length > MAX_IMPORT_BODY_CHARS) {
      return {
        valid: false,
        sourceKind: sourceKind,
        decodedFromBase64: false,
        totalLinesScanned: 0,
        candidates: [],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: [`导入正文超过 ${Math.floor(MAX_IMPORT_BODY_CHARS / 1024)} KiB 上限，请拆分后导入。`],
        warnings: []
      };
    }

    let workingText: string = trimmed;
    let decodedFromBase64: boolean = false;

    if (sourceKind === 'single_uri') {
      if (/[\r\n]/.test(trimmed)) {
        errors.push('单条链接导入框仅接受单行节点 URI，多条内容请切换至“离线文本/订阅正文”模式。');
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
          warnings: []
        };
      }
    } else if (!ProfileImportParser.looksLikeSupportedUriList(trimmed)) {
      const decoded: string | null = ProfileImportParser.tryDecodeBase64Subscription(trimmed);
      if (decoded !== null && ProfileImportParser.looksLikeSupportedUriList(decoded)) {
        workingText = decoded;
        decodedFromBase64 = true;
      }
    }

    const lines: Array<string> = workingText.split(/\r?\n/);
    const seenBatchHashes: Set<string> = new Set<string>();
    const candidates: Array<ParsedProfileCandidate> = [];
    let totalLinesScanned: number = 0;
    let invalidCount: number = 0;
    let duplicateCount: number = 0;
    let truncatedCount: number = 0;

    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim().replace(/[\u200B\uFEFF]/g, '');
      if (line.length === 0 || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      totalLinesScanned += 1;

      const parsed: ParsedProfileCandidate | null = ProfileImportParser.parseSingleUriCandidate(line);
      if (parsed === null) {
        invalidCount += 1;
        continue;
      }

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
      warnings: warnings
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

  private static looksLikeSupportedUriList(text: string): boolean {
    return /^(vless|trojan|ss|hysteria2|hy2):\/\//im.test(text);
  }

  private static parseSingleUriCandidate(uri: string): ParsedProfileCandidate | null {
    if (uri.length === 0 || uri.length > 4096 || /[\r\n]/.test(uri)) {
      return null;
    }
    const lower: string = uri.toLowerCase();
    const rawFragment: string = ProfileImportParser.extractDecodedFragment(uri);

    if (lower.startsWith('vless://')) {
      const realityProfile: AuthorizedOutboundProfile | null = ProfileConfigManager.parseRealityUri(uri);
      if (realityProfile !== null) {
        return ProfileImportParser.finalizeCandidate(realityProfile, rawFragment);
      }
      const tlsVless: AuthorizedOutboundProfile | null = ProfileImportParser.parsePlainVlessTlsUri(uri);
      if (tlsVless !== null) {
        return ProfileImportParser.finalizeCandidate(tlsVless, rawFragment);
      }
      return null;
    }

    if (lower.startsWith('trojan://')) {
      const trojan: AuthorizedOutboundProfile | null = ProfileImportParser.parseTrojanUri(uri);
      return trojan !== null ? ProfileImportParser.finalizeCandidate(trojan, rawFragment) : null;
    }

    if (lower.startsWith('hysteria2://') || lower.startsWith('hy2://')) {
      const hy2: AuthorizedOutboundProfile | null = ProfileImportParser.parseHysteria2Uri(uri);
      return hy2 !== null ? ProfileImportParser.finalizeCandidate(hy2, rawFragment) : null;
    }

    if (lower.startsWith('ss://')) {
      const ss: AuthorizedOutboundProfile | null = ProfileImportParser.parseShadowsocksUri(uri);
      return ss !== null ? ProfileImportParser.finalizeCandidate(ss, rawFragment) : null;
    }

    return null;
  }

  private static finalizeCandidate(
    profile: AuthorizedOutboundProfile,
    rawFragment: string
  ): ParsedProfileCandidate | null {
    const check: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
    if (!check.valid) {
      return null;
    }
    const maskedServer: string = Sanitizer.maskIdentifier(profile.server.trim());
    const fallbackName: string = `${profile.protocol.toUpperCase()}${profile.reality !== undefined ? ' REALITY' : ''} · ${maskedServer}:${profile.serverPort}`;
    const safeName: string = ProfileImportParser.sanitizeDisplayName(rawFragment, fallbackName);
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
