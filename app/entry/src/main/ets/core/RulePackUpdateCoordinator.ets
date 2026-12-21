import { RulePackManager } from './RulePackManager';
import type {
  RulePackBundleInput,
  RulePackFileEntry,
  RulePackManifest,
  RulePackOpResult,
  Sha256Hasher
} from './RulePackManager';
import type { ServiceGroupsDocument } from './SmartRoutingRules';

export const RULE_PACK_IMPORT_MAX_BYTES: number = 4 * 1024 * 1024;
export const RULE_PACK_IMPORT_SUFFIXES: Array<string> = ['.json', '.lfrules'];
export const RULE_PACK_PACKAGE_FORMAT: string = 'linkflow-rule-pack-v1';
/**
 * Trusted remote update endpoint is intentionally unconfigured until a signed official source exists.
 * LinkFlow NEVER fabricates a URL, runs an unofficial update server, or auto-fetches rules over the network.
 */
export const RULE_PACK_TRUSTED_REMOTE_SOURCE_URL: string = '';

export type RulePackVersionRelation = 'upgrade' | 'same' | 'downgrade';

export interface RulePackRemoteSourceStatus {
  configured: boolean;
  endpointUrl: string;
  reasonCode: string;
}

export interface RulePackFileReadResult {
  ok: boolean;
  cancelled: boolean;
  fileName: string;
  byteLength: number;
  text: string;
  errorCode: string;
  errorMessage: string;
}

export interface RulePackDiffCounts {
  cnDomainSuffixBefore: number;
  cnDomainSuffixAfter: number;
  cnDomainSuffixAdded: number;
  cnDomainSuffixRemoved: number;
  cnDomainFullBefore: number;
  cnDomainFullAfter: number;
  cnDomainFullAdded: number;
  cnDomainFullRemoved: number;
  cnIpv4Before: number;
  cnIpv4After: number;
  cnIpv4Added: number;
  cnIpv4Removed: number;
  cnIpv6Before: number;
  cnIpv6After: number;
  cnIpv6Added: number;
  cnIpv6Removed: number;
  serviceGroupBefore: number;
  serviceGroupAfter: number;
  serviceItemBefore: number;
  serviceItemAfter: number;
  serviceItemAdded: number;
  serviceItemRemoved: number;
}

export interface RulePackDiffPreview {
  fileName: string;
  sourceLabel: string;
  fileSizeBytes: number;
  currentVersion: string;
  candidateVersion: string;
  versionRelation: RulePackVersionRelation;
  builtAtUtc: string;
  verifiedSha256: boolean;
  upstreamNames: Array<string>;
  diff: RulePackDiffCounts;
  removedEnabledServiceIds: Array<string>;
  requiresReconnectToApply: boolean;
  candidateBundle: RulePackBundleInput;
}

export interface RulePackPreviewResult {
  ok: boolean;
  errorCode: string;
  errorMessage: string;
  preview: RulePackDiffPreview | null;
}

interface LocalRulePackEnvelopeRaw {
  format?: string;
  sourceLabel?: string;
  manifestJson?: string;
  cnDomainsJson?: string;
  cnIpJson?: string;
  serviceGroupsJson?: string;
  bundleSha256?: string;
}

interface ParsedPlainRuleEntry {
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  ip_cidr?: Array<string>;
}

interface ParsedPlainRuleDoc {
  version?: number;
  rules?: Array<ParsedPlainRuleEntry>;
}

interface SetDiffSummary {
  added: number;
  removed: number;
}

interface IpSplitBuckets {
  ipv4: Array<string>;
  ipv6: Array<string>;
}

/**
 * Pure, offline local rule-pack import, integrity verification, diff preview, confirmation & atomic
 * apply coordinator built directly on top of RulePackManager.
 *
 * Guarantees:
 * - Zero network access, zero fabricated remote URLs, zero background polling.
 * - Strict source, format, schema, version, size, and SHA-256 verification before preview.
 * - Preview NEVER mutates active rules; replacement happens ONLY after explicit user confirmation.
 * - Any validation or storage failure leaves the active rule pack untouched.
 */
export class RulePackUpdateCoordinator {
  public static getTrustedRemoteSourceStatus(): RulePackRemoteSourceStatus {
    const trimmed: string = RULE_PACK_TRUSTED_REMOTE_SOURCE_URL.trim();
    const isHttps: boolean = trimmed.startsWith('https://') && trimmed.length > 10;
    return {
      configured: isHttps,
      endpointUrl: isHttps ? trimmed : '',
      reasonCode: isHttps ? 'READY' : 'UNCONFIGURED_TRUSTED_SOURCE'
    };
  }

  public static isAllowedFileName(fileName: string): boolean {
    const lower: string = fileName.trim().toLowerCase();
    for (let i = 0; i < RULE_PACK_IMPORT_SUFFIXES.length; i++) {
      if (lower.endsWith(RULE_PACK_IMPORT_SUFFIXES[i])) {
        return true;
      }
    }
    return false;
  }

  public static cancelledReadResult(): RulePackFileReadResult {
    return {
      ok: false,
      cancelled: true,
      fileName: '',
      byteLength: 0,
      text: '',
      errorCode: 'ERR_RULE_FILE_CANCELLED',
      errorMessage: ''
    };
  }

  public static failureReadResult(
    fileName: string,
    byteLength: number,
    errorCode: string,
    errorMessage: string
  ): RulePackFileReadResult {
    return {
      ok: false,
      cancelled: false,
      fileName: fileName,
      byteLength: byteLength,
      text: '',
      errorCode: errorCode,
      errorMessage: errorMessage
    };
  }

  public static decodeFileBytes(
    fileName: string,
    statSize: number,
    bytes: Uint8Array
  ): RulePackFileReadResult {
    const effectiveSize: number = statSize >= 0 ? Math.max(statSize, bytes.byteLength) : bytes.byteLength;
    if (effectiveSize > RULE_PACK_IMPORT_MAX_BYTES || bytes.byteLength > RULE_PACK_IMPORT_MAX_BYTES) {
      return RulePackUpdateCoordinator.failureReadResult(
        fileName,
        effectiveSize,
        'ERR_RULE_FILE_TOO_LARGE',
        '规则包文件过大（超过 4 MB 上限），已拒绝加载。'
      );
    }
    if (bytes.byteLength === 0) {
      return RulePackUpdateCoordinator.failureReadResult(
        fileName,
        0,
        'ERR_RULE_FILE_EMPTY',
        '规则包文件为空，无法校验导入。'
      );
    }
    for (let i = 0; i < bytes.byteLength; i++) {
      if (bytes[i] === 0) {
        return RulePackUpdateCoordinator.failureReadResult(
          fileName,
          bytes.byteLength,
          'ERR_RULE_FILE_BINARY',
          '所选文件包含二进制空字节，不是有效的 UTF-8 规则包 JSON 文件。'
        );
      }
    }
    const decoded: string | null = RulePackUpdateCoordinator.decodeUtf8Strict(bytes);
    if (decoded === null || decoded.trim().length === 0) {
      return RulePackUpdateCoordinator.failureReadResult(
        fileName,
        bytes.byteLength,
        'ERR_RULE_FILE_ENCODING',
        '规则包文件不是有效的 UTF-8 文本，已拒绝导入。'
      );
    }
    return {
      ok: true,
      cancelled: false,
      fileName: fileName,
      byteLength: bytes.byteLength,
      text: decoded,
      errorCode: '',
      errorMessage: ''
    };
  }

  public static computeBundleDigest(bundle: RulePackBundleInput, hasher: Sha256Hasher): string {
    const combined: string =
      `${RULE_PACK_PACKAGE_FORMAT}\n` +
      `${bundle.manifestJson}\n` +
      `${bundle.cnDomainsJson}\n` +
      `${bundle.cnIpJson}\n` +
      `${bundle.serviceGroupsJson}`;
    return hasher.sha256Hex(combined).toLowerCase();
  }

  public static buildPackageJson(
    bundle: RulePackBundleInput,
    sourceLabel: string,
    hasher: Sha256Hasher
  ): string {
    const cleanSource: string = sourceLabel.trim().length > 0 ? sourceLabel.trim() : 'local_file';
    const digest: string = RulePackUpdateCoordinator.computeBundleDigest(bundle, hasher);
    const payload: LocalRulePackEnvelopeRaw = {
      format: RULE_PACK_PACKAGE_FORMAT,
      sourceLabel: cleanSource,
      manifestJson: bundle.manifestJson,
      cnDomainsJson: bundle.cnDomainsJson,
      cnIpJson: bundle.cnIpJson,
      serviceGroupsJson: bundle.serviceGroupsJson,
      bundleSha256: digest
    };
    return JSON.stringify(payload);
  }

  public static inspectAndPreviewLocalPackage(
    rawText: string,
    fileName: string,
    fileSizeBytes: number,
    manager: RulePackManager,
    hasher: Sha256Hasher,
    enabledServiceIds: Array<string>,
    isSessionActive: boolean
  ): RulePackPreviewResult {
    const trimmed: string = rawText.trim();
    if (trimmed.length === 0) {
      return RulePackUpdateCoordinator.failPreview('ERR_RULE_PKG_EMPTY', '规则包内容为空。');
    }
    if (fileSizeBytes > RULE_PACK_IMPORT_MAX_BYTES) {
      return RulePackUpdateCoordinator.failPreview('ERR_RULE_FILE_TOO_LARGE', '规则包超过 4 MB 大小上限。');
    }

    let parsed: LocalRulePackEnvelopeRaw | null = null;
    try {
      parsed = JSON.parse(trimmed) as LocalRulePackEnvelopeRaw;
    } catch (_err) {
      return RulePackUpdateCoordinator.failPreview(
        'ERR_RULE_PKG_JSON',
        '文件不是有效的 JSON 格式（需使用 LinkFlow 规则包 JSON 格式）。'
      );
    }

    if (parsed === null || typeof parsed !== 'object' || parsed.format !== RULE_PACK_PACKAGE_FORMAT) {
      return RulePackUpdateCoordinator.failPreview(
        'ERR_RULE_PKG_FORMAT',
        `规则包格式不匹配：期望 format="${RULE_PACK_PACKAGE_FORMAT}"。`
      );
    }

    const sourceLabel: string = typeof parsed.sourceLabel === 'string' && parsed.sourceLabel.trim().length > 0
      ? parsed.sourceLabel.trim().substring(0, 64)
      : 'local_file';
    if (
      sourceLabel.toLowerCase().startsWith('http://') ||
      sourceLabel.indexOf('\n') >= 0 ||
      sourceLabel.indexOf('\r') >= 0
    ) {
      return RulePackUpdateCoordinator.failPreview(
        'ERR_RULE_SOURCE_INVALID',
        '规则包来源声明不合法（禁止明文 HTTP 或控制字符）。'
      );
    }

    if (
      typeof parsed.manifestJson !== 'string' ||
      typeof parsed.cnDomainsJson !== 'string' ||
      typeof parsed.cnIpJson !== 'string' ||
      typeof parsed.serviceGroupsJson !== 'string'
    ) {
      return RulePackUpdateCoordinator.failPreview(
        'ERR_RULE_PKG_INCOMPLETE',
        '规则包缺少必需组件（manifestJson / cnDomainsJson / cnIpJson / serviceGroupsJson）。'
      );
    }

    const candidateBundle: RulePackBundleInput = {
      manifestJson: parsed.manifestJson,
      cnDomainsJson: parsed.cnDomainsJson,
      cnIpJson: parsed.cnIpJson,
      serviceGroupsJson: parsed.serviceGroupsJson
    };

    if (typeof parsed.bundleSha256 === 'string' && parsed.bundleSha256.trim().length > 0) {
      const expectedBundleHash: string = parsed.bundleSha256.trim().toLowerCase();
      const actualBundleHash: string = RulePackUpdateCoordinator.computeBundleDigest(candidateBundle, hasher);
      if (actualBundleHash !== expectedBundleHash) {
        return RulePackUpdateCoordinator.failPreview(
          'ERR_RULE_BUNDLE_SHA256_MISMATCH',
          '规则包整体 SHA-256 摘要校验失败，文件可能已被篡改或损坏。'
        );
      }
    }

    const baseCheck: RulePackOpResult = manager.validateBundle(candidateBundle, true);
    if (!baseCheck.ok) {
      return RulePackUpdateCoordinator.failPreview(baseCheck.errorCode, baseCheck.message);
    }

    let manifest: RulePackManifest;
    let nextDomDoc: ParsedPlainRuleDoc;
    let nextIpDoc: ParsedPlainRuleDoc;
    let nextSvcDoc: ServiceGroupsDocument;
    try {
      manifest = JSON.parse(candidateBundle.manifestJson) as RulePackManifest;
      nextDomDoc = JSON.parse(candidateBundle.cnDomainsJson) as ParsedPlainRuleDoc;
      nextIpDoc = JSON.parse(candidateBundle.cnIpJson) as ParsedPlainRuleDoc;
      nextSvcDoc = JSON.parse(candidateBundle.serviceGroupsJson) as ServiceGroupsDocument;
    } catch (_err) {
      return RulePackUpdateCoordinator.failPreview('ERR_RULE_JSON_PARSE', '规则文件 JSON 解析失败。');
    }

    // Verify manifest upstream metadata safety (no insecure http:// metadata URLs)
    const upstreamNames: Array<string> = [];
    if (Array.isArray(manifest.upstreams)) {
      for (let i = 0; i < manifest.upstreams.length; i++) {
        const up = manifest.upstreams[i];
        const repo: string = typeof up.repository === 'string' ? up.repository.trim() : '';
        if (repo.length > 0 && !repo.startsWith('https://')) {
          return RulePackUpdateCoordinator.failPreview(
            'ERR_RULE_UPSTREAM_INSECURE',
            `规则来源仓库地址必须使用 HTTPS 或留空：${up.name}`
          );
        }
        if (typeof up.name === 'string' && up.name.trim().length > 0) {
          upstreamNames.push(up.name.trim());
        }
      }
    }

    // Verify declared per-file byte lengths when provided
    const byteMap: Map<string, number> = new Map<string, number>();
    byteMap.set('cn_domains.json', RulePackUpdateCoordinator.utf8ByteLength(candidateBundle.cnDomainsJson));
    byteMap.set('cn_ip.json', RulePackUpdateCoordinator.utf8ByteLength(candidateBundle.cnIpJson));
    byteMap.set('service_groups.json', RulePackUpdateCoordinator.utf8ByteLength(candidateBundle.serviceGroupsJson));
    for (let i = 0; i < manifest.files.length; i++) {
      const entry: RulePackFileEntry = manifest.files[i];
      const actualBytes: number | undefined = byteMap.get(entry.name);
      if (actualBytes !== undefined && typeof entry.sizeBytes === 'number' && entry.sizeBytes > 0 && entry.sizeBytes !== actualBytes) {
        return RulePackUpdateCoordinator.failPreview(
          'ERR_RULE_SIZE_MISMATCH',
          `文件 ${entry.name} 字节大小与清单声明不一致（期望 ${entry.sizeBytes}，实际 ${actualBytes}）。`
        );
      }
    }

    // Extract candidate rule lists and compute exact diff against active RulePackManager
    const curStatus = manager.getStatus();
    const curFull: Array<string> = manager.getCnFullDomains();
    const curSuffixes: Array<string> = manager.getCnDomainSuffixes();
    const curIpBuckets: IpSplitBuckets = RulePackUpdateCoordinator.splitIpBuckets(manager.getCnIpCidrs());
    const curSvcDoc: ServiceGroupsDocument = manager.getServiceGroups();
    const curSvcIds: Array<string> = RulePackUpdateCoordinator.extractServiceIds(curSvcDoc);

    const firstDom: ParsedPlainRuleEntry = nextDomDoc.rules![0];
    const nextFull: Array<string> = Array.isArray(firstDom.domain) ? firstDom.domain : [];
    const nextSuffixes: Array<string> = Array.isArray(firstDom.domain_suffix) ? firstDom.domain_suffix : [];
    const nextCidrs: Array<string> = Array.isArray(nextIpDoc.rules![0].ip_cidr) ? nextIpDoc.rules![0].ip_cidr! : [];
    const nextIpBuckets: IpSplitBuckets = RulePackUpdateCoordinator.splitIpBuckets(nextCidrs);
    const nextSvcIds: Array<string> = RulePackUpdateCoordinator.extractServiceIds(nextSvcDoc);

    const fullDiff: SetDiffSummary = RulePackUpdateCoordinator.diffStringLists(curFull, nextFull);
    const suffixDiff: SetDiffSummary = RulePackUpdateCoordinator.diffStringLists(curSuffixes, nextSuffixes);
    const ipv4Diff: SetDiffSummary = RulePackUpdateCoordinator.diffStringLists(curIpBuckets.ipv4, nextIpBuckets.ipv4);
    const ipv6Diff: SetDiffSummary = RulePackUpdateCoordinator.diffStringLists(curIpBuckets.ipv6, nextIpBuckets.ipv6);
    const svcDiff: SetDiffSummary = RulePackUpdateCoordinator.diffStringLists(curSvcIds, nextSvcIds);

    const nextSvcSet: Set<string> = new Set<string>(nextSvcIds);
    const removedEnabled: Array<string> = [];
    for (let i = 0; i < enabledServiceIds.length; i++) {
      const sid: string = enabledServiceIds[i];
      if (sid.length > 0 && !nextSvcSet.has(sid) && removedEnabled.indexOf(sid) < 0) {
        removedEnabled.push(sid);
      }
    }

    const cmp: number = RulePackManager.comparePackVersions(manifest.packVersion, curStatus.activeVersion);
    const versionRelation: RulePackVersionRelation = cmp > 0 ? 'upgrade' : (cmp < 0 ? 'downgrade' : 'same');

    const diff: RulePackDiffCounts = {
      cnDomainSuffixBefore: curSuffixes.length,
      cnDomainSuffixAfter: nextSuffixes.length,
      cnDomainSuffixAdded: suffixDiff.added,
      cnDomainSuffixRemoved: suffixDiff.removed,
      cnDomainFullBefore: curFull.length,
      cnDomainFullAfter: nextFull.length,
      cnDomainFullAdded: fullDiff.added,
      cnDomainFullRemoved: fullDiff.removed,
      cnIpv4Before: curIpBuckets.ipv4.length,
      cnIpv4After: nextIpBuckets.ipv4.length,
      cnIpv4Added: ipv4Diff.added,
      cnIpv4Removed: ipv4Diff.removed,
      cnIpv6Before: curIpBuckets.ipv6.length,
      cnIpv6After: nextIpBuckets.ipv6.length,
      cnIpv6Added: ipv6Diff.added,
      cnIpv6Removed: ipv6Diff.removed,
      serviceGroupBefore: curSvcDoc.groups.length,
      serviceGroupAfter: nextSvcDoc.groups.length,
      serviceItemBefore: curSvcIds.length,
      serviceItemAfter: nextSvcIds.length,
      serviceItemAdded: svcDiff.added,
      serviceItemRemoved: svcDiff.removed
    };

    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      preview: {
        fileName: fileName.trim().length > 0 ? fileName.trim() : 'rule-pack.json',
        sourceLabel: sourceLabel,
        fileSizeBytes: fileSizeBytes,
        currentVersion: curStatus.activeVersion,
        candidateVersion: manifest.packVersion.trim(),
        versionRelation: versionRelation,
        builtAtUtc: typeof manifest.builtAtUtc === 'string' ? manifest.builtAtUtc : '',
        verifiedSha256: true,
        upstreamNames: upstreamNames,
        diff: diff,
        removedEnabledServiceIds: removedEnabled,
        requiresReconnectToApply: isSessionActive,
        candidateBundle: candidateBundle
      }
    };
  }

  public static applyConfirmedPreview(
    manager: RulePackManager,
    preview: RulePackDiffPreview
  ): RulePackOpResult {
    return manager.applyVerifiedUpdate(preview.candidateBundle);
  }

  private static failPreview(errorCode: string, errorMessage: string): RulePackPreviewResult {
    return {
      ok: false,
      errorCode: errorCode,
      errorMessage: errorMessage,
      preview: null
    };
  }

  private static splitIpBuckets(cidrs: Array<string>): IpSplitBuckets {
    const ipv4: Array<string> = [];
    const ipv6: Array<string> = [];
    for (let i = 0; i < cidrs.length; i++) {
      const c: string = cidrs[i];
      if (c.indexOf(':') >= 0) {
        ipv6.push(c);
      } else if (c.trim().length > 0) {
        ipv4.push(c);
      }
    }
    return { ipv4: ipv4, ipv6: ipv6 };
  }

  private static extractServiceIds(doc: ServiceGroupsDocument): Array<string> {
    const ids: Array<string> = [];
    for (let i = 0; i < doc.groups.length; i++) {
      const g = doc.groups[i];
      for (let j = 0; j < g.services.length; j++) {
        const sid: string = g.services[j].id;
        if (sid.length > 0 && ids.indexOf(sid) < 0) {
          ids.push(sid);
        }
      }
    }
    return ids;
  }

  private static diffStringLists(before: Array<string>, after: Array<string>): SetDiffSummary {
    const beforeSet: Set<string> = new Set<string>(before);
    const afterSet: Set<string> = new Set<string>(after);
    let added: number = 0;
    afterSet.forEach((item: string) => {
      if (!beforeSet.has(item)) {
        added += 1;
      }
    });
    let removed: number = 0;
    beforeSet.forEach((item: string) => {
      if (!afterSet.has(item)) {
        removed += 1;
      }
    });
    return { added: added, removed: removed };
  }

  public static utf8ByteLength(text: string): number {
    let bytes: number = 0;
    for (let i = 0; i < text.length; i++) {
      const code: number = text.charCodeAt(i);
      if (code < 0x80) {
        bytes += 1;
      } else if (code < 0x800) {
        bytes += 2;
      } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
        const next: number = text.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          bytes += 4;
          i += 1;
        } else {
          bytes += 3;
        }
      } else {
        bytes += 3;
      }
    }
    return bytes;
  }

  private static decodeUtf8Strict(bytes: Uint8Array): string | null {
    const chunks: Array<string> = [];
    let current: string = '';
    let i: number = 0;
    // Strip optional UTF-8 BOM
    if (bytes.byteLength >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
      i = 3;
    }
    while (i < bytes.byteLength) {
      const b0: number = bytes[i];
      if (b0 < 0x80) {
        current += String.fromCharCode(b0);
        i += 1;
      } else if ((b0 & 0xe0) === 0xc0) {
        if (i + 1 >= bytes.byteLength) {
          return null;
        }
        const b1: number = bytes[i + 1];
        if ((b1 & 0xc0) !== 0x80) {
          return null;
        }
        const cp: number = ((b0 & 0x1f) << 6) | (b1 & 0x3f);
        if (cp < 0x80) {
          return null;
        }
        current += String.fromCharCode(cp);
        i += 2;
      } else if ((b0 & 0xf0) === 0xe0) {
        if (i + 2 >= bytes.byteLength) {
          return null;
        }
        const b1: number = bytes[i + 1];
        const b2: number = bytes[i + 2];
        if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80) {
          return null;
        }
        const cp: number = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f);
        if (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff)) {
          return null;
        }
        current += String.fromCharCode(cp);
        i += 3;
      } else if ((b0 & 0xf8) === 0xf0) {
        if (i + 3 >= bytes.byteLength) {
          return null;
        }
        const b1: number = bytes[i + 1];
        const b2: number = bytes[i + 2];
        const b3: number = bytes[i + 3];
        if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80 || (b3 & 0xc0) !== 0x80) {
          return null;
        }
        const cp: number = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
        if (cp < 0x10000 || cp > 0x10ffff) {
          return null;
        }
        const adj: number = cp - 0x10000;
        current += String.fromCharCode(0xd800 + (adj >> 10), 0xdc00 + (adj & 0x3ff));
        i += 4;
      } else {
        return null;
      }
      if (current.length >= 4096) {
        chunks.push(current);
        current = '';
      }
    }
    if (current.length > 0) {
      chunks.push(current);
    }
    return chunks.join('');
  }
}
