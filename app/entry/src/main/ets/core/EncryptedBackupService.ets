import { SplitTunnelMode } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { AppSettingsDocument } from './AppSettingsStore';
import type { AppCatalogCandidate } from './AppSearchCatalogData';
import { AppSearchEngine } from './AppSearchEngine';
import type { StoredProfileMeta } from './ProfileStore';
import { SmartRoutingRules } from './SmartRoutingRules';
import type { ServiceGroupDefinition, ServiceGroupsDocument, ServiceRuleItem } from './SmartRoutingRules';
import { SplitTunnelStore } from './SplitTunnelStore';
import type {
  AppExceptionRecord,
  LegacyCompatibleServiceNodeOverrideInput,
  ManualPresetSelectionRecord,
  ServiceNodeOverrideRecord,
  SplitEditableSnapshot
} from './SplitTunnelStore';

export const BACKUP_ENVELOPE_MAGIC: string = 'LINKFLOW_ENCRYPTED_BACKUP';
export const BACKUP_SCHEMA_VERSION: number = 1;
export const BACKUP_KDF_ALGORITHM: string = 'PBKDF2-HMAC-SHA256';
export const BACKUP_CIPHER_ALGORITHM: string = 'AES-256-GCM';
export const BACKUP_DEFAULT_ITERATIONS: number = 120000;
export const BACKUP_MIN_ITERATIONS: number = 100000;
export const BACKUP_MIN_PASSPHRASE_LENGTH: number = 8;
export const BACKUP_AAD_LABEL: string = 'linkflow-backup-v1';
export const BACKUP_MAX_FILE_BYTES: number = 2 * 1024 * 1024;
const BACKUP_IO_CHUNK_BYTES: number = 16384;
const BACKUP_MAX_IO_ITERATIONS: number = 2048;
const CONSERVATIVE_DEFAULT_BROWSER: string = 'com.huawei.hmos.browser';

export interface BackupBoundedIoResult {
  ok: boolean;
  totalBytes: number;
  errorCode: string;
  errorMessage: string;
}

export interface BackupBoundedReadResult {
  ok: boolean;
  bytes: Uint8Array | null;
  totalBytes: number;
  errorCode: string;
  errorMessage: string;
}

/**
 * Pure bounded short-read / short-write loop helper shared by HarmonyBackupFileService (@kit.CoreFileKit)
 * and offline automated tests. Guarantees size limits and detects partial/stalled I/O cleanly.
 */
export class BackupBoundedStreamIo {
  public static writeAllBytesBounded(
    data: Uint8Array,
    writeChunkFn: (chunk: ArrayBuffer) => number,
    maxBytes: number = BACKUP_MAX_FILE_BYTES
  ): BackupBoundedIoResult {
    if (data.byteLength > maxBytes) {
      return {
        ok: false,
        totalBytes: 0,
        errorCode: 'ERR_BACKUP_TOO_LARGE',
        errorMessage: '备份数据大小超过安全上限，已中止写入。'
      };
    }
    let offset: number = 0;
    let iterations: number = 0;
    while (offset < data.byteLength) {
      iterations += 1;
      if (iterations > BACKUP_MAX_IO_ITERATIONS) {
        return {
          ok: false,
          totalBytes: offset,
          errorCode: 'ERR_BACKUP_SHORT_WRITE_LIMIT',
          errorMessage: '写入备份文件次数异常超出上限，已中止写入。'
        };
      }
      const end: number = Math.min(data.byteLength, offset + BACKUP_IO_CHUNK_BYTES);
      const chunk: ArrayBuffer = new ArrayBuffer(end - offset);
      new Uint8Array(chunk).set(data.subarray(offset, end));
      const written: number = writeChunkFn(chunk);
      if (!Number.isFinite(written) || written <= 0) {
        return {
          ok: false,
          totalBytes: offset,
          errorCode: 'ERR_BACKUP_SHORT_WRITE',
          errorMessage: '写入备份文件发生中断或零字节写入，未能保存完整备份。'
        };
      }
      offset += Math.min(written, end - offset);
    }
    return {
      ok: true,
      totalBytes: offset,
      errorCode: '',
      errorMessage: ''
    };
  }

  public static readAllBytesBounded(
    readChunkFn: (buf: ArrayBuffer) => number,
    maxBytes: number = BACKUP_MAX_FILE_BYTES
  ): BackupBoundedReadResult {
    const chunks: Array<Uint8Array> = [];
    let totalRead: number = 0;
    let iterations: number = 0;
    while (iterations < BACKUP_MAX_IO_ITERATIONS) {
      iterations += 1;
      const chunkBuf: ArrayBuffer = new ArrayBuffer(BACKUP_IO_CHUNK_BYTES);
      const n: number = readChunkFn(chunkBuf);
      if (!Number.isFinite(n) || n < 0) {
        return {
          ok: false,
          bytes: null,
          totalBytes: totalRead,
          errorCode: 'ERR_BACKUP_READ_FAILED',
          errorMessage: '读取备份文件失败。'
        };
      }
      if (n === 0) {
        break;
      }
      const actualLen: number = Math.min(n, BACKUP_IO_CHUNK_BYTES);
      if (totalRead + actualLen > maxBytes) {
        return {
          ok: false,
          bytes: null,
          totalBytes: totalRead,
          errorCode: 'ERR_BACKUP_TOO_LARGE',
          errorMessage: `所选备份文件超出 ${Math.floor(maxBytes / 1024)} KB 安全上限，已停止读取。`
        };
      }
      chunks.push(new Uint8Array(chunkBuf, 0, actualLen).slice());
      totalRead += actualLen;
    }
    if (iterations >= BACKUP_MAX_IO_ITERATIONS && totalRead >= maxBytes) {
      return {
        ok: false,
        bytes: null,
        totalBytes: totalRead,
        errorCode: 'ERR_BACKUP_TOO_LARGE',
        errorMessage: '读取备份文件超出允许分段上限，已停止读取。'
      };
    }
    const merged: Uint8Array = new Uint8Array(totalRead);
    let pos: number = 0;
    for (let i = 0; i < chunks.length; i++) {
      merged.set(chunks[i], pos);
      pos += chunks[i].byteLength;
    }
    return {
      ok: true,
      bytes: merged,
      totalBytes: totalRead,
      errorCode: '',
      errorMessage: ''
    };
  }
}

export interface AesGcmEncryptOutput {
  ciphertext: Uint8Array;
  authTag: Uint8Array;
}

/**
 * Platform cryptography abstraction for encrypted backup & restore.
 * Production uses HarmonyOS @kit.CryptoArchitectureKit (HarmonyCryptoBackupBackend);
 * automated tests inject Node.js built-in crypto (zero custom/hand-rolled cryptography).
 */
export interface BackupCryptoProvider {
  isAvailable(): boolean;
  randomBytes(length: number): Uint8Array;
  sha256Hex(data: Uint8Array): string;
  pbkdf2Sha256(passphrase: string, salt: Uint8Array, iterations: number, keyLengthBytes: number): Uint8Array;
  aes256GcmEncrypt(key: Uint8Array, iv: Uint8Array, plaintext: Uint8Array, aad: Uint8Array): AesGcmEncryptOutput;
  aes256GcmDecrypt(key: Uint8Array, iv: Uint8Array, ciphertext: Uint8Array, authTag: Uint8Array, aad: Uint8Array): Uint8Array | null;
  pbkdf2Sha256Async?: (passphrase: string, salt: Uint8Array, iterations: number, keyLengthBytes: number) => Promise<Uint8Array>;
  aes256GcmEncryptAsync?: (key: Uint8Array, iv: Uint8Array, plaintext: Uint8Array, aad: Uint8Array) => Promise<AesGcmEncryptOutput>;
  aes256GcmDecryptAsync?: (key: Uint8Array, iv: Uint8Array, ciphertext: Uint8Array, authTag: Uint8Array, aad: Uint8Array) => Promise<Uint8Array | null>;
}

/**
 * Strictly non-sensitive summary of saved profiles so restored devices know which nodes
 * existed before backup without EVER exporting server hosts, credentials, keys, or URLs.
 */
export interface SanitizedProfileBackupRef {
  name: string;
  protocol: string;
  regionTag: string;
  maskedServer: string;
  serverPort: number;
  isFavorite: boolean;
}

export type BackupMissingNodeResolutionAction = 'rebind' | 'disable_exception' | 'follow_primary';

export interface BackupMissingNodeResolutionChoice {
  stableId: string;
  serviceId?: string;
  action: BackupMissingNodeResolutionAction;
  targetProfileId?: string;
  targetProfileName?: string;
}

export interface BackupMissingNodeBinding {
  bindingKind?: 'app' | 'service';
  stableId: string;
  serviceId?: string;
  appDisplayName: string;
  missingProfileId: string;
  missingProfileName: string;
}

export interface LinkFlowBackupPayload {
  schemaVersion: number;
  exportedAtMs: number;
  settings: AppSettingsDocument;
  splitConfig: SplitEditableSnapshot;
  profileDirectoryRefs: Array<SanitizedProfileBackupRef>;
  excludedSensitiveItems: Array<string>;
}

export interface LinkFlowEncryptedBackupEnvelope {
  magic: string;
  schemaVersion: number;
  createdAtMs: number;
  kdf: string;
  iterations: number;
  cipher: string;
  saltB64: string;
  ivB64: string;
  ciphertextB64: string;
  authTagB64: string;
  envelopeSha256: string;
  excludedSensitiveItems: Array<string>;
}

export interface BackupExportResult {
  ok: boolean;
  envelopeJson: string;
  envelopeSha256: string;
  excludedSensitiveItems: Array<string>;
  errorCode: string;
  errorMessage: string;
}

export interface BackupConflictItem {
  field: string;
  labelZh: string;
  currentValue: string;
  incomingValue: string;
}

export interface BackupRestorePreviewResult {
  ok: boolean;
  payload: LinkFlowBackupPayload | null;
  /**
   * Device-confirmation-stripped canonical copy of the original decrypted backup payload
   * BEFORE missing-node stripping, enabling deterministic recomputation of missingNodeBindings
   * when local profiles change between preview and confirm. Contains zero credentials/URLs/keys.
   */
  canonicalSourcePayload?: LinkFlowBackupPayload | null;
  conflicts: Array<BackupConflictItem>;
  missingNodeBindings: Array<BackupMissingNodeBinding>;
  requiresLocalScopeReconfirmation: boolean;
  requiresReentryItems: Array<string>;
  profileRefCount: number;
  /** Deterministic snapshot hash of live settings+split+localProfiles captured at preview time for pre-confirm drift checks. */
  liveBaselineHash?: string;
  summaryZh: string;
  errorCode: string;
  errorMessage: string;
}

export interface BackupRestoreApplyResult {
  ok: boolean;
  rolledBack: boolean;
  rollbackPartialFailure?: boolean;
  summaryZh: string;
  errorCode: string;
  errorMessage: string;
}

interface ParsedBackupEnvelopeCheck {
  ok: boolean;
  errorCode: string;
  errorMessage: string;
  env: LinkFlowEncryptedBackupEnvelope | null;
  salt: Uint8Array | null;
  iv: Uint8Array | null;
  ciphertext: Uint8Array | null;
  authTag: Uint8Array | null;
}

const DEFAULT_EXCLUDED_SENSITIVE_ITEMS: Array<string> = [
  '节点受保护凭据（密码、UUID、REALITY 公钥、原始服务器地址）',
  '已加密保存的 HTTPS 订阅地址',
  '系统安全密钥库（Asset Store）别名与设备绑定密钥',
  '旧设备的 VPN 授权状态、范围确认记录、实时运行状态与历史诊断日志'
];

const DEFAULT_REENTRY_GUIDANCE: Array<string> = [
  '节点配置与凭据：默认不包含在备份中，恢复后请在“配置”页重新粘贴、扫码或从订阅导入。',
  '加密订阅地址：如需自动检查更新，请在导入订阅时重新开启加密保存。',
  '本机范围重新确认：恢复不包含旧设备的范围确认记录，涉及扩大范围或全应用时，需在本机重新确认后方可连接。',
  '按应用指定节点：本机缺少对应节点时，原绑定已自动清空为跟随主节点，防止误连或失效。'
];

const B64_CHARS: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

/**
 * User-initiated encrypted backup & restore service (P2).
 *
 * Security & Honesty Guarantees:
 * - Zero hand-rolled crypto: delegates PBKDF2-HMAC-SHA256, AES-256-GCM, SHA-256, and CSPRNG
 *   exclusively to BackupCryptoProvider (@kit.CryptoArchitectureKit on HarmonyOS).
 * - Default-excludes ALL node credentials, raw hosts, subscription URLs, and platform vault keys.
 * - Verifies envelope format, schemaVersion, algorithm allow-list, and SHA-256 integrity BEFORE decrypting.
 * - Preview-first restore surfaces all setting/routing conflicts; cancel leaves state untouched;
 *   write failures roll back atomically to prior settings & split configuration.
 */
export class EncryptedBackupService {
  private readonly crypto: BackupCryptoProvider;

  public constructor(cryptoProvider: BackupCryptoProvider) {
    this.crypto = cryptoProvider;
  }

  public static getDefaultExcludedSensitiveItems(): Array<string> {
    return DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice();
  }

  public static getReentryGuidanceItems(): Array<string> {
    return DEFAULT_REENTRY_GUIDANCE.slice();
  }

  public static encodeBase64(bytes: Uint8Array): string {
    let out: string = '';
    const len: number = bytes.length;
    for (let i = 0; i < len; i += 3) {
      const b0: number = bytes[i];
      const b1: number = i + 1 < len ? bytes[i + 1] : 0;
      const b2: number = i + 2 < len ? bytes[i + 2] : 0;
      const triple: number = (b0 << 16) | (b1 << 8) | b2;
      out += B64_CHARS.charAt((triple >> 18) & 63);
      out += B64_CHARS.charAt((triple >> 12) & 63);
      out += i + 1 < len ? B64_CHARS.charAt((triple >> 6) & 63) : '=';
      out += i + 2 < len ? B64_CHARS.charAt(triple & 63) : '=';
    }
    return out;
  }

  public static decodeBase64(raw: string): Uint8Array | null {
    const cleaned: string = raw.replace(/\s+/g, '');
    if (cleaned.length === 0 || cleaned.length % 4 !== 0) {
      return null;
    }
    const bytes: Array<number> = [];
    for (let i = 0; i < cleaned.length; i += 4) {
      const c0: number = B64_CHARS.indexOf(cleaned.charAt(i));
      const c1: number = B64_CHARS.indexOf(cleaned.charAt(i + 1));
      const ch2: string = cleaned.charAt(i + 2);
      const ch3: string = cleaned.charAt(i + 3);
      const c2: number = ch2 === '=' ? 0 : B64_CHARS.indexOf(ch2);
      const c3: number = ch3 === '=' ? 0 : B64_CHARS.indexOf(ch3);
      if (c0 < 0 || c1 < 0 || (ch2 !== '=' && c2 < 0) || (ch3 !== '=' && c3 < 0)) {
        return null;
      }
      const triple: number = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3;
      bytes.push((triple >> 16) & 0xff);
      if (ch2 !== '=') {
        bytes.push((triple >> 8) & 0xff);
      }
      if (ch3 !== '=') {
        bytes.push(triple & 0xff);
      }
    }
    return new Uint8Array(bytes);
  }

  public static encodeUtf8(text: string): Uint8Array {
    const out: Array<number> = [];
    for (let i = 0; i < text.length; i++) {
      let cp: number = text.charCodeAt(i);
      if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < text.length) {
        const low: number = text.charCodeAt(i + 1);
        if (low >= 0xdc00 && low <= 0xdfff) {
          cp = ((cp - 0xd800) << 10) + (low - 0xdc00) + 0x10000;
          i += 1;
        }
      }
      if (cp < 0x80) {
        out.push(cp);
      } else if (cp < 0x800) {
        out.push(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f));
      } else if (cp < 0x10000) {
        out.push(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
      } else {
        out.push(
          0xf0 | (cp >> 18),
          0x80 | ((cp >> 12) & 0x3f),
          0x80 | ((cp >> 6) & 0x3f),
          0x80 | (cp & 0x3f)
        );
      }
    }
    return new Uint8Array(out);
  }

  public static decodeUtf8(bytes: Uint8Array): string | null {
    let out: string = '';
    let i: number = 0;
    while (i < bytes.length) {
      const b0: number = bytes[i];
      if (b0 < 0x80) {
        out += String.fromCharCode(b0);
        i += 1;
      } else if ((b0 & 0xe0) === 0xc0 && i + 1 < bytes.length) {
        const b1: number = bytes[i + 1];
        if ((b1 & 0xc0) !== 0x80) {
          return null;
        }
        out += String.fromCharCode(((b0 & 0x1f) << 6) | (b1 & 0x3f));
        i += 2;
      } else if ((b0 & 0xf0) === 0xe0 && i + 2 < bytes.length) {
        const b1: number = bytes[i + 1];
        const b2: number = bytes[i + 2];
        if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80) {
          return null;
        }
        out += String.fromCharCode(((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f));
        i += 3;
      } else if ((b0 & 0xf8) === 0xf0 && i + 3 < bytes.length) {
        const b1: number = bytes[i + 1];
        const b2: number = bytes[i + 2];
        const b3: number = bytes[i + 3];
        if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80 || (b3 & 0xc0) !== 0x80) {
          return null;
        }
        const cp: number = (((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f)) - 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
        i += 4;
      } else {
        return null;
      }
    }
    return out;
  }

  private computeEnvelopeIntegritySha256(
    magic: string,
    schemaVersion: number,
    createdAtMs: number,
    kdf: string,
    iterations: number,
    cipher: string,
    saltB64: string,
    ivB64: string,
    ciphertextB64: string,
    authTagB64: string
  ): string {
    const canonical: string = `${magic}|${schemaVersion}|${createdAtMs}|${kdf}|${iterations}|${cipher}|${saltB64}|${ivB64}|${ciphertextB64}|${authTagB64}`;
    return this.crypto.sha256Hex(EncryptedBackupService.encodeUtf8(canonical));
  }

  /**
   * Strips ALL device-bound confirmation fingerprints, confirmed scope snapshots, and runtime
   * receipts from a SplitEditableSnapshot so backups contain ONLY editable user preferences.
   * Invoked on BOTH export AND restore (including legacy v1 backups!) so any expanded scope or
   * ALL_APPS configuration ALWAYS requires fresh explicit confirmation on the target device.
   */
  public static stripDeviceConfirmationsAndReceipts(split: SplitEditableSnapshot): SplitEditableSnapshot {
    const cleanExceptions: Array<AppExceptionRecord> = [];
    if (Array.isArray(split.appExceptions)) {
      for (let i = 0; i < split.appExceptions.length; i++) {
        const rec: AppExceptionRecord = split.appExceptions[i];
        cleanExceptions.push({
          stableId: rec.stableId,
          policy: rec.policy,
          updatedAtMs: rec.updatedAtMs,
          addedToAllowListByException: rec.addedToAllowListByException,
          addedToBypassListByException: rec.addedToBypassListByException,
          targetProfileId: rec.targetProfileId,
          targetProfileNameHint: rec.targetProfileNameHint
        });
      }
    }
    const splitDirectSuffix: Array<string> = [];
    const splitDirectExact: Array<string> = Array.isArray(split.userDirectExactDomains) ? split.userDirectExactDomains.slice() : [];
    const rawDirect: Array<string> = Array.isArray(split.userDirectDomains) ? split.userDirectDomains : [];
    for (let i = 0; i < rawDirect.length; i++) {
      const d: string = rawDirect[i].trim();
      if (d.toLowerCase().startsWith('exact:')) {
        splitDirectExact.push(d.substring(6));
      } else if (d.length > 0) {
        splitDirectSuffix.push(d);
      }
    }
    const splitProxySuffix: Array<string> = [];
    const splitProxyExact: Array<string> = Array.isArray(split.userProxyExactDomains) ? split.userProxyExactDomains.slice() : [];
    const rawProxy: Array<string> = Array.isArray(split.userProxyDomains) ? split.userProxyDomains : [];
    for (let i = 0; i < rawProxy.length; i++) {
      const d: string = rawProxy[i].trim();
      if (d.toLowerCase().startsWith('exact:')) {
        splitProxyExact.push(d.substring(6));
      } else if (d.length > 0) {
        splitProxySuffix.push(d);
      }
    }
    return {
      mode: split.mode,
      selectedBundles: Array.isArray(split.selectedBundles) ? split.selectedBundles.slice() : [],
      routingPolicy: split.routingPolicy,
      enabledServiceIds: Array.isArray(split.enabledServiceIds) ? split.enabledServiceIds.slice() : [],
      containerDerivedServiceIds: Array.isArray(split.containerDerivedServiceIds) ? split.containerDerivedServiceIds.slice() : [],
      userDirectDomains: splitDirectSuffix,
      userProxyDomains: splitProxySuffix,
      userDirectExactDomains: splitDirectExact,
      userProxyExactDomains: splitProxyExact,
      appExceptions: cleanExceptions,
      serviceNodeOverrides: SplitTunnelStore.normalizeServiceNodeOverrides(split.serviceNodeOverrides),
      confirmedScopeFingerprint: '',
      confirmedScopeSnapshot: null,
      confirmedManualEnabledServiceIds: [],
      confirmedContainerDerivedServiceIds: [],
      confirmedAppExceptionsSnapshot: [],
      confirmedServiceNodeOverridesSnapshot: [],
      preSafePlanScopeSnapshot: null,
      confirmedPreSafePlanScopeSnapshot: null,
      preferredContainerHosts: Array.isArray(split.preferredContainerHosts) ? split.preferredContainerHosts.slice() : [],
      preferredContainerServiceIds: Array.isArray(split.preferredContainerServiceIds) ? split.preferredContainerServiceIds.slice() : [],
      manualPresetSelections: Array.isArray(split.manualPresetSelections) ? split.manualPresetSelections.slice() : []
    };
  }

  public static requiresLocalScopeReconfirmation(split: SplitEditableSnapshot): boolean {
    if (split.mode === SplitTunnelMode.ALL_APPS || split.mode === SplitTunnelMode.BYPASS_LIST) {
      return true;
    }
    if (split.routingPolicy === 'global_proxy') {
      return true;
    }
    const bundles: Array<string> = Array.isArray(split.selectedBundles) ? split.selectedBundles : [];
    if (bundles.length > 1) {
      return true;
    }
    if (bundles.length === 1 && bundles[0] !== CONSERVATIVE_DEFAULT_BROWSER) {
      return true;
    }
    // The editable snapshot stores only manual choices in enabledServiceIds.
    // Container suggestions and app exceptions can add services on reload.
    if (SplitTunnelStore.explicitServicesFromSnapshot(split).length > 0) {
      return true;
    }
    if (Array.isArray(split.userProxyDomains) && split.userProxyDomains.length > 0) {
      return true;
    }
    if (Array.isArray(split.userProxyExactDomains) && split.userProxyExactDomains.length > 0) {
      return true;
    }
    return false;
  }

  private buildPortablePayload(
    settings: AppSettingsDocument,
    splitConfig: SplitEditableSnapshot,
    profiles: Array<StoredProfileMeta>,
    nowMs: number
  ): LinkFlowBackupPayload {
    const sanitizedRefs: Array<SanitizedProfileBackupRef> = [];
    for (let i = 0; i < profiles.length; i++) {
      const p: StoredProfileMeta = profiles[i];
      sanitizedRefs.push({
        name: Sanitizer.redactText(p.name).substring(0, 48),
        protocol: p.protocol,
        regionTag: p.regionTag,
        maskedServer: p.maskedServer,
        serverPort: p.serverPort,
        isFavorite: p.isFavorite === true
      });
    }
    return {
      schemaVersion: BACKUP_SCHEMA_VERSION,
      exportedAtMs: nowMs,
      settings: settings,
      splitConfig: EncryptedBackupService.stripDeviceConfirmationsAndReceipts(splitConfig),
      profileDirectoryRefs: sanitizedRefs,
      excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice()
    };
  }

  private buildEncryptedEnvelopeResult(
    nowMs: number,
    salt: Uint8Array,
    iv: Uint8Array,
    enc: AesGcmEncryptOutput
  ): BackupExportResult {
    const saltB64: string = EncryptedBackupService.encodeBase64(salt);
    const ivB64: string = EncryptedBackupService.encodeBase64(iv);
    const ciphertextB64: string = EncryptedBackupService.encodeBase64(enc.ciphertext);
    const authTagB64: string = EncryptedBackupService.encodeBase64(enc.authTag);
    const envelopeSha256: string = this.computeEnvelopeIntegritySha256(
      BACKUP_ENVELOPE_MAGIC,
      BACKUP_SCHEMA_VERSION,
      nowMs,
      BACKUP_KDF_ALGORITHM,
      BACKUP_DEFAULT_ITERATIONS,
      BACKUP_CIPHER_ALGORITHM,
      saltB64,
      ivB64,
      ciphertextB64,
      authTagB64
    );
    const envelope: LinkFlowEncryptedBackupEnvelope = {
      magic: BACKUP_ENVELOPE_MAGIC,
      schemaVersion: BACKUP_SCHEMA_VERSION,
      createdAtMs: nowMs,
      kdf: BACKUP_KDF_ALGORITHM,
      iterations: BACKUP_DEFAULT_ITERATIONS,
      cipher: BACKUP_CIPHER_ALGORITHM,
      saltB64: saltB64,
      ivB64: ivB64,
      ciphertextB64: ciphertextB64,
      authTagB64: authTagB64,
      envelopeSha256: envelopeSha256,
      excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice()
    };
    return {
      ok: true,
      envelopeJson: JSON.stringify(envelope, null, 2),
      envelopeSha256: envelopeSha256,
      excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
      errorCode: '',
      errorMessage: ''
    };
  }

  /**
   * Creates an encrypted backup envelope containing ONLY editable non-sensitive settings,
   * confirmation-stripped split preferences, and masked profile directory references.
   * Never includes raw server hosts, credentials, keys, subscription URLs, or device info.
   */
  public exportEncryptedBackup(
    passphrase: string,
    settings: AppSettingsDocument,
    splitConfig: SplitEditableSnapshot,
    profiles: Array<StoredProfileMeta>,
    nowMs: number = Date.now()
  ): BackupExportResult {
    if (!this.crypto.isAvailable()) {
      return {
        ok: false,
        envelopeJson: '',
        envelopeSha256: '',
        excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
        errorCode: 'ERR_CRYPTO_UNAVAILABLE',
        errorMessage: '系统加密组件当前不可用，已拒绝明文导出备份。'
      };
    }
    if (passphrase.length < BACKUP_MIN_PASSPHRASE_LENGTH) {
      return {
        ok: false,
        envelopeJson: '',
        envelopeSha256: '',
        excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
        errorCode: 'ERR_BACKUP_WEAK_PASSPHRASE',
        errorMessage: `备份加密口令长度至少需要 ${BACKUP_MIN_PASSPHRASE_LENGTH} 个字符。`
      };
    }

    const payload: LinkFlowBackupPayload = this.buildPortablePayload(settings, splitConfig, profiles, nowMs);
    try {
      const plaintextBytes: Uint8Array = EncryptedBackupService.encodeUtf8(JSON.stringify(payload));
      const salt: Uint8Array = this.crypto.randomBytes(16);
      const iv: Uint8Array = this.crypto.randomBytes(12);
      const aad: Uint8Array = EncryptedBackupService.encodeUtf8(BACKUP_AAD_LABEL);
      const key: Uint8Array = this.crypto.pbkdf2Sha256(passphrase, salt, BACKUP_DEFAULT_ITERATIONS, 32);
      const enc: AesGcmEncryptOutput = this.crypto.aes256GcmEncrypt(key, iv, plaintextBytes, aad);
      return this.buildEncryptedEnvelopeResult(nowMs, salt, iv, enc);
    } catch (_err) {
      return {
        ok: false,
        envelopeJson: '',
        envelopeSha256: '',
        excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
        errorCode: 'ERR_BACKUP_ENCRYPT_FAILED',
        errorMessage: '生成加密备份失败，未输出明文内容。'
      };
    }
  }

  /**
   * Non-blocking async encrypted export for ArkUI so 120,000 PBKDF2 iterations never block the UI thread.
   */
  public async exportEncryptedBackupAsync(
    passphrase: string,
    settings: AppSettingsDocument,
    splitConfig: SplitEditableSnapshot,
    profiles: Array<StoredProfileMeta>,
    nowMs: number = Date.now()
  ): Promise<BackupExportResult> {
    if (!this.crypto.isAvailable()) {
      return {
        ok: false,
        envelopeJson: '',
        envelopeSha256: '',
        excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
        errorCode: 'ERR_CRYPTO_UNAVAILABLE',
        errorMessage: '系统加密组件当前不可用，已拒绝明文导出备份。'
      };
    }
    if (passphrase.length < BACKUP_MIN_PASSPHRASE_LENGTH) {
      return {
        ok: false,
        envelopeJson: '',
        envelopeSha256: '',
        excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
        errorCode: 'ERR_BACKUP_WEAK_PASSPHRASE',
        errorMessage: `备份加密口令长度至少需要 ${BACKUP_MIN_PASSPHRASE_LENGTH} 个字符。`
      };
    }

    const payload: LinkFlowBackupPayload = this.buildPortablePayload(settings, splitConfig, profiles, nowMs);
    try {
      const plaintextBytes: Uint8Array = EncryptedBackupService.encodeUtf8(JSON.stringify(payload));
      const salt: Uint8Array = this.crypto.randomBytes(16);
      const iv: Uint8Array = this.crypto.randomBytes(12);
      const aad: Uint8Array = EncryptedBackupService.encodeUtf8(BACKUP_AAD_LABEL);
      const key: Uint8Array = this.crypto.pbkdf2Sha256Async !== undefined
        ? await this.crypto.pbkdf2Sha256Async(passphrase, salt, BACKUP_DEFAULT_ITERATIONS, 32)
        : this.crypto.pbkdf2Sha256(passphrase, salt, BACKUP_DEFAULT_ITERATIONS, 32);
      const enc: AesGcmEncryptOutput = this.crypto.aes256GcmEncryptAsync !== undefined
        ? await this.crypto.aes256GcmEncryptAsync(key, iv, plaintextBytes, aad)
        : this.crypto.aes256GcmEncrypt(key, iv, plaintextBytes, aad);
      return this.buildEncryptedEnvelopeResult(nowMs, salt, iv, enc);
    } catch (_err) {
      return {
        ok: false,
        envelopeJson: '',
        envelopeSha256: '',
        excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice(),
        errorCode: 'ERR_BACKUP_ENCRYPT_FAILED',
        errorMessage: '生成加密备份失败，未输出明文内容。'
      };
    }
  }

  private buildFailedPreview(errorCode: string, errorMessage: string): BackupRestorePreviewResult {
    return {
      ok: false,
      payload: null,
      conflicts: [],
      missingNodeBindings: [],
      requiresLocalScopeReconfirmation: false,
      requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
      profileRefCount: 0,
      summaryZh: '',
      errorCode: errorCode,
      errorMessage: errorMessage
    };
  }

  private parseAndValidateEnvelope(
    rawEnvelopeJson: string,
    passphrase: string
  ): ParsedBackupEnvelopeCheck {
    if (!this.crypto.isAvailable()) {
      return {
        ok: false,
        errorCode: 'ERR_CRYPTO_UNAVAILABLE',
        errorMessage: '系统加密组件当前不可用，无法解密备份文件。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }
    const trimmed: string = rawEnvelopeJson.trim();
    if (trimmed.length === 0) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_EMPTY',
        errorMessage: '请先选择或粘贴加密备份文件。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }
    if (trimmed.length > BACKUP_MAX_FILE_BYTES) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_TOO_LARGE',
        errorMessage: '备份内容超过安全大小上限，已拒绝解析。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }
    if (passphrase.length < BACKUP_MIN_PASSPHRASE_LENGTH) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_WEAK_PASSPHRASE',
        errorMessage: `请输入至少 ${BACKUP_MIN_PASSPHRASE_LENGTH} 位备份解密口令。`,
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }

    let env: LinkFlowEncryptedBackupEnvelope;
    try {
      env = JSON.parse(trimmed) as LinkFlowEncryptedBackupEnvelope;
    } catch (_err) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_INVALID_FORMAT',
        errorMessage: '备份内容不是有效的 JSON 格式，已取消恢复。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }

    if (env.magic !== BACKUP_ENVELOPE_MAGIC) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_INVALID_FORMAT',
        errorMessage: '不是 LinkFlow 加密备份格式（文件头标识不匹配）。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }
    if (env.schemaVersion !== BACKUP_SCHEMA_VERSION) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_UNSUPPORTED_VERSION',
        errorMessage: `不支持的备份版本（v${String(env.schemaVersion)}），当前仅支持 v${BACKUP_SCHEMA_VERSION}。`,
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }
    if (
      env.kdf !== BACKUP_KDF_ALGORITHM ||
      env.cipher !== BACKUP_CIPHER_ALGORITHM ||
      typeof env.iterations !== 'number' ||
      env.iterations < BACKUP_MIN_ITERATIONS
    ) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_UNSUPPORTED_CRYPTO',
        errorMessage: '备份加密算法或迭代参数不符合安全要求，已拒绝恢复。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }

    const expectedSha: string = this.computeEnvelopeIntegritySha256(
      env.magic,
      env.schemaVersion,
      env.createdAtMs,
      env.kdf,
      env.iterations,
      env.cipher,
      env.saltB64,
      env.ivB64,
      env.ciphertextB64,
      env.authTagB64
    );
    if (typeof env.envelopeSha256 !== 'string' || env.envelopeSha256.toLowerCase() !== expectedSha.toLowerCase()) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_INTEGRITY_FAILED',
        errorMessage: '备份完整性校验未通过（文件已损坏或被篡改），已阻止导入。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }

    const salt: Uint8Array | null = EncryptedBackupService.decodeBase64(env.saltB64);
    const iv: Uint8Array | null = EncryptedBackupService.decodeBase64(env.ivB64);
    const ciphertext: Uint8Array | null = EncryptedBackupService.decodeBase64(env.ciphertextB64);
    const authTag: Uint8Array | null = EncryptedBackupService.decodeBase64(env.authTagB64);
    if (salt === null || iv === null || ciphertext === null || authTag === null || salt.length < 16 || iv.length !== 12 || authTag.length !== 16) {
      return {
        ok: false,
        errorCode: 'ERR_BACKUP_CORRUPTED',
        errorMessage: '备份密文或认证标签字段损坏，无法解密。',
        env: null,
        salt: null,
        iv: null,
        ciphertext: null,
        authTag: null
      };
    }

    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      env: env,
      salt: salt,
      iv: iv,
      ciphertext: ciphertext,
      authTag: authTag
    };
  }

  private finalizeRestoredPreview(
    plainBytes: Uint8Array | null,
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot,
    existingProfileIds: Array<string>
  ): BackupRestorePreviewResult {
    if (plainBytes === null) {
      return this.buildFailedPreview(
        'ERR_BACKUP_DECRYPT_FAILED',
        '解密失败：口令错误或密文认证标签校验不通过，原配置未受影响。'
      );
    }

    const plainText: string | null = EncryptedBackupService.decodeUtf8(plainBytes);
    if (plainText === null) {
      return this.buildFailedPreview('ERR_BACKUP_CORRUPTED', '备份明文 UTF-8 解码失败，文件可能已损坏。');
    }

    let payload: LinkFlowBackupPayload;
    try {
      payload = JSON.parse(plainText) as LinkFlowBackupPayload;
    } catch (_parseErr) {
      return this.buildFailedPreview('ERR_BACKUP_CORRUPTED', '解密后的备份内容结构损坏，已取消恢复。');
    }

    if (payload.schemaVersion !== BACKUP_SCHEMA_VERSION || payload.settings === undefined || payload.splitConfig === undefined) {
      return this.buildFailedPreview('ERR_BACKUP_CORRUPTED', '备份缺少必要配置段落，已拒绝恢复。');
    }

    const canonicalPayload: LinkFlowBackupPayload = {
      schemaVersion: payload.schemaVersion,
      exportedAtMs: payload.exportedAtMs,
      settings: payload.settings,
      splitConfig: EncryptedBackupService.stripDeviceConfirmationsAndReceipts(payload.splitConfig),
      profileDirectoryRefs: Array.isArray(payload.profileDirectoryRefs) ? payload.profileDirectoryRefs.slice() : [],
      excludedSensitiveItems: Array.isArray(payload.excludedSensitiveItems)
        ? payload.excludedSensitiveItems.slice()
        : DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice()
    };

    return EncryptedBackupService.buildPreviewFromCanonicalPayload(
      canonicalPayload,
      currentSettings,
      currentSplit,
      existingProfileIds,
      false
    );
  }

  private static buildPreviewFromCanonicalPayload(
    canonicalPayload: LinkFlowBackupPayload,
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot,
    existingProfileIds: Array<string>,
    isRefresh: boolean
  ): BackupRestorePreviewResult {
    // ALWAYS work on a fresh stripped clone so canonicalSourcePayload stays immutable across refreshes!
    const cleanedSplit: SplitEditableSnapshot = EncryptedBackupService.stripDeviceConfirmationsAndReceipts(
      canonicalPayload.splitConfig
    );

    // Inspect per-service (authoritative) and per-app dedicated node bindings against target device's
    // existing profiles. Always normalize via SplitTunnelStore so both canonical (`profileId`) and legacy
    // (`targetProfileId`) backup records are handled strictly without `any`, casts, or fabricated app IDs.
    const existingSet: Set<string> = new Set<string>(existingProfileIds);
    const missingNodeBindings: Array<BackupMissingNodeBinding> = [];
    const seenMissingKey: Set<string> = new Set<string>();
    const rawOverrides: Array<ServiceNodeOverrideRecord> = SplitTunnelStore.normalizeServiceNodeOverrides(
      cleanedSplit.serviceNodeOverrides
    );
    const coveredServiceIds: Set<string> = new Set<string>();
    const sanitizedOverrides: Array<ServiceNodeOverrideRecord> = [];
    for (let i = 0; i < rawOverrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = rawOverrides[i];
      coveredServiceIds.add(ov.serviceId);
      const pid: string = ov.profileId.trim();
      if (pid.length > 0 && !existingSet.has(pid)) {
        const missingName: string = ov.profileNameHint.trim().length > 0
          ? ov.profileNameHint.trim()
          : '原指定节点';
        const key: string = `svc:${ov.serviceId}`;
        if (!seenMissingKey.has(key)) {
          seenMissingKey.add(key);
          missingNodeBindings.push({
            bindingKind: 'service',
            stableId: '',
            serviceId: ov.serviceId,
            appDisplayName: EncryptedBackupService.resolveServiceDisplayName(ov.serviceId),
            missingProfileId: pid,
            missingProfileName: missingName
          });
        }
      } else {
        sanitizedOverrides.push(ov);
      }
    }
    cleanedSplit.serviceNodeOverrides = sanitizedOverrides;

    const sanitizedExceptions: Array<AppExceptionRecord> = [];
    for (let i = 0; i < cleanedSplit.appExceptions.length; i++) {
      const rec: AppExceptionRecord = cleanedSplit.appExceptions[i];
      const pid: string = typeof rec.targetProfileId === 'string' ? rec.targetProfileId.trim() : '';
      const cand: AppCatalogCandidate | null = SplitTunnelStore.getSharedSearchEngine().getCandidateById(rec.stableId);
      let allLinkedCoveredByServiceOverrides: boolean = false;
      if (cand !== null && cand.linkedServiceIds.length > 0) {
        allLinkedCoveredByServiceOverrides = true;
        for (let j = 0; j < cand.linkedServiceIds.length; j++) {
          if (!coveredServiceIds.has(cand.linkedServiceIds[j])) {
            allLinkedCoveredByServiceOverrides = false;
            break;
          }
        }
      }
      if (pid.length > 0 && !existingSet.has(pid)) {
        const missingName: string = typeof rec.targetProfileNameHint === 'string' && rec.targetProfileNameHint.trim().length > 0
          ? rec.targetProfileNameHint.trim()
          : '原指定节点';
        const key: string = `app:${rec.stableId}`;
        if (!allLinkedCoveredByServiceOverrides && !seenMissingKey.has(key)) {
          seenMissingKey.add(key);
          missingNodeBindings.push({
            bindingKind: 'app',
            stableId: rec.stableId,
            appDisplayName: cand !== null ? cand.name : rec.stableId,
            missingProfileId: pid,
            missingProfileName: missingName
          });
        }
        sanitizedExceptions.push({
          stableId: rec.stableId,
          policy: rec.policy,
          updatedAtMs: rec.updatedAtMs,
          addedToAllowListByException: rec.addedToAllowListByException,
          addedToBypassListByException: rec.addedToBypassListByException,
          targetProfileId: '',
          targetProfileNameHint: ''
        });
      } else {
        sanitizedExceptions.push(rec);
      }
    }
    cleanedSplit.appExceptions = sanitizedExceptions;
    SplitTunnelStore.syncExceptionSummariesInRecords(cleanedSplit.appExceptions, cleanedSplit.serviceNodeOverrides);

    const cleanPayload: LinkFlowBackupPayload = {
      schemaVersion: canonicalPayload.schemaVersion,
      exportedAtMs: canonicalPayload.exportedAtMs,
      settings: canonicalPayload.settings,
      splitConfig: cleanedSplit,
      profileDirectoryRefs: canonicalPayload.profileDirectoryRefs.slice(),
      excludedSensitiveItems: canonicalPayload.excludedSensitiveItems.slice()
    };

    const conflicts: Array<BackupConflictItem> = EncryptedBackupService.computeRestoreConflicts(
      currentSettings,
      currentSplit,
      cleanPayload
    );
    const liveBaselineHash: string = EncryptedBackupService.computeLiveBaselineHash(
      currentSettings,
      currentSplit,
      existingProfileIds
    );
    const refCount: number = cleanPayload.profileDirectoryRefs.length;
    const needsLocalConfirm: boolean = EncryptedBackupService.requiresLocalScopeReconfirmation(cleanedSplit);
    const reentry: Array<string> = DEFAULT_REENTRY_GUIDANCE.slice();
    if (needsLocalConfirm) {
      reentry.unshift('本备份包含扩大后的应用范围或全应用模式：恢复后不会沿用旧设备授权，连接前必须在本机重新确认范围。');
    }
    if (missingNodeBindings.length > 0) {
      const names: Array<string> = [];
      for (let i = 0; i < missingNodeBindings.length; i++) {
        names.push(`${missingNodeBindings[i].appDisplayName}（原节点：${missingNodeBindings[i].missingProfileName}）`);
      }
      reentry.unshift(`本机缺少 ${missingNodeBindings.length} 项应用专用节点绑定，请在下方选择改绑本机节点、停用该规则或改为跟随主节点：${names.join('、')}`);
    }

    const parts: Array<string> = isRefresh
      ? [`已按最新本机配置重新核对：检测到 ${conflicts.length} 项设置/分流差异`]
      : [
        `解密与完整性校验通过：检测到 ${conflicts.length} 项设置/分流差异`,
        `附带 ${refCount} 条脱敏节点目录提示（不含凭据，需重新导入节点）`
      ];
    if (missingNodeBindings.length > 0) {
      parts.push(`${missingNodeBindings.length} 项缺失节点绑定待选择处理方式`);
    }
    if (needsLocalConfirm) {
      parts.push('扩大范围需在本机重新确认');
    }

    return {
      ok: true,
      payload: cleanPayload,
      canonicalSourcePayload: canonicalPayload,
      conflicts: conflicts,
      missingNodeBindings: missingNodeBindings,
      requiresLocalScopeReconfirmation: needsLocalConfirm,
      requiresReentryItems: reentry,
      profileRefCount: refCount,
      liveBaselineHash: liveBaselineHash,
      summaryZh: `${parts.join(' · ')}。`,
      errorCode: '',
      errorMessage: ''
    };
  }

  /**
   * Validates envelope format, version, algorithm whitelist, integrity hash, decrypts using the user's
   * passphrase, strips old-device confirmations, inspects missing node bindings, and returns a preview
   * WITHOUT mutating any live state.
   */
  public previewEncryptedRestore(
    rawEnvelopeJson: string,
    passphrase: string,
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot,
    existingProfileIds: Array<string> = []
  ): BackupRestorePreviewResult {
    const parsed = this.parseAndValidateEnvelope(rawEnvelopeJson, passphrase);
    if (!parsed.ok || parsed.env === null || parsed.salt === null || parsed.iv === null || parsed.ciphertext === null || parsed.authTag === null) {
      return this.buildFailedPreview(parsed.errorCode, parsed.errorMessage);
    }

    let plainBytes: Uint8Array | null = null;
    try {
      const aad: Uint8Array = EncryptedBackupService.encodeUtf8(BACKUP_AAD_LABEL);
      const key: Uint8Array = this.crypto.pbkdf2Sha256(passphrase, parsed.salt, parsed.env.iterations, 32);
      plainBytes = this.crypto.aes256GcmDecrypt(key, parsed.iv, parsed.ciphertext, parsed.authTag, aad);
    } catch (_decErr) {
      plainBytes = null;
    }

    return this.finalizeRestoredPreview(plainBytes, currentSettings, currentSplit, existingProfileIds);
  }

  /**
   * Non-blocking async encrypted restore preview for ArkUI.
   */
  public async previewEncryptedRestoreAsync(
    rawEnvelopeJson: string,
    passphrase: string,
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot,
    existingProfileIds: Array<string> = []
  ): Promise<BackupRestorePreviewResult> {
    const parsed = this.parseAndValidateEnvelope(rawEnvelopeJson, passphrase);
    if (!parsed.ok || parsed.env === null || parsed.salt === null || parsed.iv === null || parsed.ciphertext === null || parsed.authTag === null) {
      return this.buildFailedPreview(parsed.errorCode, parsed.errorMessage);
    }

    let plainBytes: Uint8Array | null = null;
    try {
      const aad: Uint8Array = EncryptedBackupService.encodeUtf8(BACKUP_AAD_LABEL);
      const key: Uint8Array = this.crypto.pbkdf2Sha256Async !== undefined
        ? await this.crypto.pbkdf2Sha256Async(passphrase, parsed.salt, parsed.env.iterations, 32)
        : this.crypto.pbkdf2Sha256(passphrase, parsed.salt, parsed.env.iterations, 32);
      plainBytes = this.crypto.aes256GcmDecryptAsync !== undefined
        ? await this.crypto.aes256GcmDecryptAsync(key, parsed.iv, parsed.ciphertext, parsed.authTag, aad)
        : this.crypto.aes256GcmDecrypt(key, parsed.iv, parsed.ciphertext, parsed.authTag, aad);
    } catch (_decErr) {
      plainBytes = null;
    }

    return this.finalizeRestoredPreview(plainBytes, currentSettings, currentSplit, existingProfileIds);
  }

  public static computeRestoreConflicts(
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot,
    incoming: LinkFlowBackupPayload
  ): Array<BackupConflictItem> {
    const conflicts: Array<BackupConflictItem> = [];
    if (currentSettings.themePreference !== incoming.settings.themePreference) {
      conflicts.push({
        field: 'themePreference',
        labelZh: '界面主题',
        currentValue: currentSettings.themePreference,
        incomingValue: incoming.settings.themePreference
      });
    }
    const currentLanguage: string = currentSettings.languagePreference ?? 'system';
    const incomingLanguage: string = incoming.settings.languagePreference ?? 'system';
    if (currentLanguage !== incomingLanguage) {
      conflicts.push({
        field: 'languagePreference',
        labelZh: '界面语言',
        currentValue: currentLanguage,
        incomingValue: incomingLanguage
      });
    }
    if (currentSettings.lowPowerModeEnabled !== incoming.settings.lowPowerModeEnabled) {
      conflicts.push({
        field: 'lowPowerModeEnabled',
        labelZh: '低功耗模式',
        currentValue: currentSettings.lowPowerModeEnabled ? '开启' : '关闭',
        incomingValue: incoming.settings.lowPowerModeEnabled ? '开启' : '关闭'
      });
    }
    if (currentSettings.autoReconnectOnNetworkSwitch !== incoming.settings.autoReconnectOnNetworkSwitch) {
      conflicts.push({
        field: 'autoReconnectOnNetworkSwitch',
        labelZh: '切网自动重连',
        currentValue: currentSettings.autoReconnectOnNetworkSwitch ? '开启' : '关闭',
        incomingValue: incoming.settings.autoReconnectOnNetworkSwitch ? '开启' : '关闭'
      });
    }
    if (currentSplit.mode !== incoming.splitConfig.mode) {
      conflicts.push({
        field: 'splitMode',
        labelZh: '应用范围模式',
        currentValue: String(currentSplit.mode),
        incomingValue: String(incoming.splitConfig.mode)
      });
    }
    if (currentSplit.routingPolicy !== incoming.splitConfig.routingPolicy) {
      conflicts.push({
        field: 'routingPolicy',
        labelZh: '网站分流方式',
        currentValue: currentSplit.routingPolicy,
        incomingValue: incoming.splitConfig.routingPolicy
      });
    }
    const curAllow: Array<string> = Array.isArray(currentSplit.selectedBundles) ? currentSplit.selectedBundles : [];
    const incAllow: Array<string> = Array.isArray(incoming.splitConfig.selectedBundles) ? incoming.splitConfig.selectedBundles : [];
    const curAllowKey: string = curAllow.slice().sort().join(',');
    const incAllowKey: string = incAllow.slice().sort().join(',');
    if (curAllowKey !== incAllowKey) {
      conflicts.push({
        field: 'selectedBundles',
        labelZh: '已选应用名单',
        currentValue: `${curAllow.length} 个应用`,
        incomingValue: `${incAllow.length} 个应用`
      });
    }
    const curDirect: Array<string> = Array.isArray(currentSplit.userDirectDomains) ? currentSplit.userDirectDomains : [];
    const incDirect: Array<string> = Array.isArray(incoming.splitConfig.userDirectDomains) ? incoming.splitConfig.userDirectDomains : [];
    const curProxy: Array<string> = Array.isArray(currentSplit.userProxyDomains) ? currentSplit.userProxyDomains : [];
    const incProxy: Array<string> = Array.isArray(incoming.splitConfig.userProxyDomains) ? incoming.splitConfig.userProxyDomains : [];
    const curDirectExact: Array<string> = Array.isArray(currentSplit.userDirectExactDomains) ? currentSplit.userDirectExactDomains : [];
    const incDirectExact: Array<string> = Array.isArray(incoming.splitConfig.userDirectExactDomains) ? incoming.splitConfig.userDirectExactDomains : [];
    const curProxyExact: Array<string> = Array.isArray(currentSplit.userProxyExactDomains) ? currentSplit.userProxyExactDomains : [];
    const incProxyExact: Array<string> = Array.isArray(incoming.splitConfig.userProxyExactDomains) ? incoming.splitConfig.userProxyExactDomains : [];
    const curDirectKey: string = `${curDirect.slice().sort().join(',')}|${curDirectExact.slice().sort().join(',')}`;
    const incDirectKey: string = `${incDirect.slice().sort().join(',')}|${incDirectExact.slice().sort().join(',')}`;
    const curProxyKey: string = `${curProxy.slice().sort().join(',')}|${curProxyExact.slice().sort().join(',')}`;
    const incProxyKey: string = `${incProxy.slice().sort().join(',')}|${incProxyExact.slice().sort().join(',')}`;
    if (curDirectKey !== incDirectKey || curProxyKey !== incProxyKey) {
      conflicts.push({
        field: 'manualDomains',
        labelZh: '手动网站规则',
        currentValue: `直连 ${curDirect.length + curDirectExact.length}（精确 ${curDirectExact.length}） / 代理 ${curProxy.length + curProxyExact.length}（精确 ${curProxyExact.length}）`,
        incomingValue: `直连 ${incDirect.length + incDirectExact.length}（精确 ${incDirectExact.length}） / 代理 ${incProxy.length + incProxyExact.length}（精确 ${incProxyExact.length}）`
      });
    }
    const curHosts: Array<string> = Array.isArray(currentSplit.preferredContainerHosts) ? currentSplit.preferredContainerHosts : [];
    const incHosts: Array<string> = Array.isArray(incoming.splitConfig.preferredContainerHosts) ? incoming.splitConfig.preferredContainerHosts : [];
    const curHostSvcs: Array<string> = Array.isArray(currentSplit.preferredContainerServiceIds) ? currentSplit.preferredContainerServiceIds : [];
    const incHostSvcs: Array<string> = Array.isArray(incoming.splitConfig.preferredContainerServiceIds) ? incoming.splitConfig.preferredContainerServiceIds : [];
    const curHostDerived: Array<string> = Array.isArray(currentSplit.containerDerivedServiceIds) ? currentSplit.containerDerivedServiceIds : [];
    const incHostDerived: Array<string> = Array.isArray(incoming.splitConfig.containerDerivedServiceIds) ? incoming.splitConfig.containerDerivedServiceIds : [];
    const curContainerKey: string = `${curHosts.slice().sort().join(',')}|${curHostSvcs.slice().sort().join(',')}|${curHostDerived.slice().sort().join(',')}`;
    const incContainerKey: string = `${incHosts.slice().sort().join(',')}|${incHostSvcs.slice().sort().join(',')}|${incHostDerived.slice().sort().join(',')}`;
    if (curContainerKey !== incContainerKey) {
      conflicts.push({
        field: 'containerPreferences',
        labelZh: '兼容容器与常用服务',
        currentValue: `容器 ${curHosts.length} · 常用服务 ${curHostSvcs.length}`,
        incomingValue: `容器 ${incHosts.length} · 常用服务 ${incHostSvcs.length}`
      });
    }
    const curManual: Array<ManualPresetSelectionRecord> = Array.isArray(currentSplit.manualPresetSelections)
      ? currentSplit.manualPresetSelections
      : [];
    const incManual: Array<ManualPresetSelectionRecord> = Array.isArray(incoming.splitConfig.manualPresetSelections)
      ? incoming.splitConfig.manualPresetSelections
      : [];
    const curManualKey: string = curManual
      .map((m: ManualPresetSelectionRecord) => `${m.stableId}:${m.bundleName}`)
      .sort()
      .join(',');
    const incManualKey: string = incManual
      .map((m: ManualPresetSelectionRecord) => `${m.stableId}:${m.bundleName}`)
      .sort()
      .join(',');
    if (curManualKey !== incManualKey) {
      conflicts.push({
        field: 'manualPresetSelections',
        labelZh: '手动勾选预设应用',
        currentValue: `${curManual.length} 款`,
        incomingValue: `${incManual.length} 款`
      });
    }
    return conflicts;
  }

  public static resolveServiceDisplayName(serviceId: string): string {
    const trimmed: string = serviceId.trim();
    if (trimmed.length === 0) {
      return '';
    }
    const doc: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups();
    for (let i = 0; i < doc.groups.length; i++) {
      const grp: ServiceGroupDefinition = doc.groups[i];
      for (let j = 0; j < grp.services.length; j++) {
        const svc: ServiceRuleItem = grp.services[j];
        if (svc.id === trimmed && svc.titleZh.trim().length > 0) {
          return svc.titleZh.trim();
        }
      }
      if (grp.id === trimmed && grp.titleZh.trim().length > 0) {
        return grp.titleZh.trim();
      }
    }
    return trimmed;
  }

  /**
   * Computes a deterministic non-cryptographic snapshot hash of the user's current live
   * settings, editable split configuration (including container prefs & manual preset selections),
   * and local profile IDs so confirmation rejects stale previews on ANY drift after preview.
   */
  public static computeLiveBaselineHash(
    settings: AppSettingsDocument,
    split: SplitEditableSnapshot,
    existingProfileIds: Array<string> = []
  ): string {
    const cleanSplit: SplitEditableSnapshot = EncryptedBackupService.stripDeviceConfirmationsAndReceipts(split);
    const directExact: Array<string> = cleanSplit.userDirectExactDomains !== undefined
      ? cleanSplit.userDirectExactDomains.slice().sort()
      : [];
    const proxyExact: Array<string> = cleanSplit.userProxyExactDomains !== undefined
      ? cleanSplit.userProxyExactDomains.slice().sort()
      : [];
    const appExList: Array<string> = [];
    for (let i = 0; i < cleanSplit.appExceptions.length; i++) {
      const e: AppExceptionRecord = cleanSplit.appExceptions[i];
      const pid: string = e.targetProfileId !== undefined ? e.targetProfileId : '';
      appExList.push(`${e.stableId}:${e.policy}:${pid}`);
    }
    appExList.sort();
    const svcOvList: Array<string> = [];
    const overrides: Array<ServiceNodeOverrideRecord> = SplitTunnelStore.normalizeServiceNodeOverrides(
      cleanSplit.serviceNodeOverrides
    );
    for (let i = 0; i < overrides.length; i++) {
      const o: ServiceNodeOverrideRecord = overrides[i];
      svcOvList.push(`${o.serviceId}:${o.profileId}`);
    }
    svcOvList.sort();
    const prefHosts: Array<string> = Array.isArray(cleanSplit.preferredContainerHosts)
      ? cleanSplit.preferredContainerHosts.slice().sort()
      : [];
    const prefHostSvcs: Array<string> = Array.isArray(cleanSplit.preferredContainerServiceIds)
      ? cleanSplit.preferredContainerServiceIds.slice().sort()
      : [];
    const derivedHostSvcs: Array<string> = Array.isArray(cleanSplit.containerDerivedServiceIds)
      ? cleanSplit.containerDerivedServiceIds.slice().sort()
      : [];
    const manualPresetKeys: Array<string> = [];
    if (Array.isArray(cleanSplit.manualPresetSelections)) {
      for (let i = 0; i < cleanSplit.manualPresetSelections.length; i++) {
        const m: ManualPresetSelectionRecord = cleanSplit.manualPresetSelections[i];
        manualPresetKeys.push(`${m.stableId}:${m.bundleName}`);
      }
      manualPresetKeys.sort();
    }
    const localProfileSet: Set<string> = new Set<string>();
    const localProfileList: Array<string> = [];
    for (let i = 0; i < existingProfileIds.length; i++) {
      const pid: string = existingProfileIds[i].trim();
      if (pid.length > 0 && !localProfileSet.has(pid)) {
        localProfileSet.add(pid);
        localProfileList.push(pid);
      }
    }
    localProfileList.sort();
    const parts: Array<string> = [
      `theme=${settings.themePreference}`,
      `lang=${settings.languagePreference}`,
      `lp=${settings.lowPowerModeEnabled ? '1' : '0'}`,
      `ar=${settings.autoReconnectOnNetworkSwitch ? '1' : '0'}`,
      `bg=${settings.allowBackgroundRun ? '1' : '0'}`,
      `mtu=${settings.mtu}`,
      `mode=${cleanSplit.mode}`,
      `pol=${cleanSplit.routingPolicy}`,
      `b=${cleanSplit.selectedBundles.slice().sort().join(',')}`,
      `s=${cleanSplit.enabledServiceIds.slice().sort().join(',')}`,
      `dd=${cleanSplit.userDirectDomains.slice().sort().join(',')}`,
      `pd=${cleanSplit.userProxyDomains.slice().sort().join(',')}`,
      `dde=${directExact.join(',')}`,
      `pde=${proxyExact.join(',')}`,
      `ex=${appExList.join(',')}`,
      `ov=${svcOvList.join(',')}`,
      `ch=${prefHosts.join(',')}`,
      `cs=${prefHostSvcs.join(',')}`,
      `cd=${derivedHostSvcs.join(',')}`,
      `mp=${manualPresetKeys.join(',')}`,
      `lpids=${localProfileList.join(',')}`
    ];
    const canonical: string = parts.join('|');
    let h1: number = 0x811c9dc5;
    let h2: number = 0x01000193;
    for (let i = 0; i < canonical.length; i++) {
      const c: number = canonical.charCodeAt(i);
      h1 = Math.imul(h1 ^ c, 0x01000193) >>> 0;
      h2 = Math.imul(h2 ^ ((c + i) & 0xff), 0x01000193) >>> 0;
    }
    return `live_${h1.toString(16).padStart(8, '0')}_${h2.toString(16).padStart(8, '0')}`;
  }

  /**
   * Recomputes cleanPayload, missingNodeBindings, conflicts, and liveBaselineHash for an already-decrypted
   * preview against fresh live config and current local profile IDs. If `canonicalSourcePayload` is missing
   * (cannot safely recompute missing bindings), rejects with `ERR_BACKUP_REPREVIEW_REQUIRED`.
   */
  public static refreshPreviewAgainstLiveConfig(
    prev: BackupRestorePreviewResult,
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot,
    existingProfileIds: Array<string> = []
  ): BackupRestorePreviewResult {
    if (!prev.ok || prev.payload === null) {
      return prev;
    }
    if (prev.canonicalSourcePayload === undefined || prev.canonicalSourcePayload === null) {
      return {
        ok: false,
        payload: null,
        canonicalSourcePayload: null,
        conflicts: [],
        missingNodeBindings: [],
        requiresLocalScopeReconfirmation: false,
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_REPREVIEW_REQUIRED',
        errorMessage: '原备份快照缺少可重算源数据，请重新解密并预览备份文件后再确认恢复。'
      };
    }
    return EncryptedBackupService.buildPreviewFromCanonicalPayload(
      prev.canonicalSourcePayload,
      currentSettings,
      currentSplit,
      existingProfileIds,
      true
    );
  }

  /**
   * Applies explicit per-binding missing-node choices (`rebind` / `disable_exception` / `follow_primary`),
   * verifies live config has NOT drifted since preview (`ERR_BACKUP_PREVIEW_STALE`), strips all
   * device-bound scope confirmations, and writes Settings + SplitTunnel atomically with dual rollback.
   */
  public static applyRestoreWithResolutions(
    payload: LinkFlowBackupPayload,
    choices: Array<BackupMissingNodeResolutionChoice>,
    priorSettings: AppSettingsDocument,
    priorSplit: SplitEditableSnapshot,
    expectedBaselineHash: string,
    validLocalProfileIds: Array<string>,
    applySettingsFn: (settings: AppSettingsDocument) => boolean,
    applySplitFn: (split: SplitEditableSnapshot) => boolean
  ): BackupRestoreApplyResult {
    if (expectedBaselineHash.trim().length > 0) {
      const currentHash: string = EncryptedBackupService.computeLiveBaselineHash(
        priorSettings,
        priorSplit,
        validLocalProfileIds
      );
      if (currentHash !== expectedBaselineHash.trim()) {
        return {
          ok: false,
          rolledBack: false,
          rollbackPartialFailure: false,
          summaryZh: '',
          errorCode: 'ERR_BACKUP_PREVIEW_STALE',
          errorMessage: '本机设置、分流配置或节点列表在预览后已发生变化，已中止覆盖并为您刷新最新差异，请重新确认。'
        };
      }
    }

    const validProfileSet: Set<string> = new Set<string>(validLocalProfileIds);
    const appChoiceMap: Map<string, BackupMissingNodeResolutionChoice> = new Map<string, BackupMissingNodeResolutionChoice>();
    const svcChoiceMap: Map<string, BackupMissingNodeResolutionChoice> = new Map<string, BackupMissingNodeResolutionChoice>();
    for (let i = 0; i < choices.length; i++) {
      const ch: BackupMissingNodeResolutionChoice = choices[i];
      if (ch.action === 'rebind') {
        const tid: string = ch.targetProfileId !== undefined ? ch.targetProfileId.trim() : '';
        if (tid.length === 0 || !validProfileSet.has(tid)) {
          return {
            ok: false,
            rolledBack: false,
            rollbackPartialFailure: false,
            summaryZh: '',
            errorCode: 'ERR_BACKUP_REBIND_TARGET_INVALID',
            errorMessage: '改绑的目标节点已不存在，请重新选择有效的本机节点或改为跟随主节点。'
          };
        }
      }
      if (ch.serviceId !== undefined && ch.serviceId.trim().length > 0) {
        svcChoiceMap.set(ch.serviceId.trim(), ch);
      } else if (ch.stableId.trim().length > 0) {
        appChoiceMap.set(ch.stableId.trim(), ch);
      }
    }

    const nowMs: number = Date.now();
    const safeSplit: SplitEditableSnapshot = EncryptedBackupService.stripDeviceConfirmationsAndReceipts(payload.splitConfig);
    const existingOverrides: Array<ServiceNodeOverrideRecord> = SplitTunnelStore.normalizeServiceNodeOverrides(
      safeSplit.serviceNodeOverrides,
      nowMs
    );
    const upsertOverride = (serviceId: string, profileId: string, profileNameHint: string): void => {
      for (let idx = existingOverrides.length - 1; idx >= 0; idx--) {
        if (existingOverrides[idx].serviceId === serviceId) {
          existingOverrides.splice(idx, 1);
        }
      }
      if (profileId.length > 0) {
        existingOverrides.push({
          serviceId: serviceId,
          profileId: profileId,
          profileNameHint: profileNameHint.length > 0 ? profileNameHint : profileId,
          updatedAtMs: nowMs
        });
      }
    };

    const disabledServiceIds: Set<string> = new Set<string>();
    const disabledExceptionRecords: Array<AppExceptionRecord> = [];
    const nextEnabledServices: Array<string> = Array.isArray(safeSplit.enabledServiceIds)
      ? safeSplit.enabledServiceIds.slice()
      : [];
    const nextContainerDerivedServices: Array<string> = Array.isArray(safeSplit.containerDerivedServiceIds)
      ? safeSplit.containerDerivedServiceIds.slice()
      : [];
    const nextSelectedBundles: Array<string> = Array.isArray(safeSplit.selectedBundles)
      ? safeSplit.selectedBundles.slice()
      : [];
    const manualPresetBundleSet: Set<string> = new Set<string>();
    if (Array.isArray(safeSplit.manualPresetSelections)) {
      for (let i = 0; i < safeSplit.manualPresetSelections.length; i++) {
        const b: string = safeSplit.manualPresetSelections[i].bundleName.trim();
        if (b.length > 0) {
          manualPresetBundleSet.add(b);
        }
      }
    }

    const resolvedExceptions: Array<AppExceptionRecord> = [];
    for (let i = 0; i < safeSplit.appExceptions.length; i++) {
      const rec: AppExceptionRecord = safeSplit.appExceptions[i];
      const choice: BackupMissingNodeResolutionChoice | undefined = appChoiceMap.get(rec.stableId);
      const cand: AppCatalogCandidate | null = SplitTunnelStore.getSharedSearchEngine().getCandidateById(rec.stableId);
      if (choice === undefined) {
        resolvedExceptions.push(rec);
        continue;
      }
      if (choice.action === 'disable_exception') {
        disabledExceptionRecords.push(rec);
        if (cand !== null) {
          for (let j = 0; j < cand.linkedServiceIds.length; j++) {
            const sid: string = cand.linkedServiceIds[j];
            if (!svcChoiceMap.has(sid)) {
              upsertOverride(sid, '', '');
            }
          }
        }
        continue;
      }
      if (choice.action === 'rebind') {
        const tid: string = choice.targetProfileId !== undefined ? choice.targetProfileId.trim() : '';
        const tName: string = choice.targetProfileName !== undefined && choice.targetProfileName.trim().length > 0
          ? choice.targetProfileName.trim()
          : tid;
        resolvedExceptions.push({
          stableId: rec.stableId,
          policy: rec.policy,
          updatedAtMs: rec.updatedAtMs,
          addedToAllowListByException: rec.addedToAllowListByException,
          addedToBypassListByException: rec.addedToBypassListByException,
          targetProfileId: tid,
          targetProfileNameHint: tName
        });
        if (cand !== null && tid.length > 0) {
          for (let j = 0; j < cand.linkedServiceIds.length; j++) {
            const sid: string = cand.linkedServiceIds[j];
            if (!svcChoiceMap.has(sid)) {
              upsertOverride(sid, tid, tName);
            }
          }
        }
      } else {
        resolvedExceptions.push({
          stableId: rec.stableId,
          policy: rec.policy,
          updatedAtMs: rec.updatedAtMs,
          addedToAllowListByException: rec.addedToAllowListByException,
          addedToBypassListByException: rec.addedToBypassListByException,
          targetProfileId: '',
          targetProfileNameHint: ''
        });
        if (cand !== null) {
          for (let j = 0; j < cand.linkedServiceIds.length; j++) {
            const sid: string = cand.linkedServiceIds[j];
            if (!svcChoiceMap.has(sid)) {
              upsertOverride(sid, '', '');
            }
          }
        }
      }
    }

    svcChoiceMap.forEach((choice: BackupMissingNodeResolutionChoice, serviceId: string) => {
      upsertOverride(serviceId, '', '');
      if (choice.action === 'disable_exception') {
        disabledServiceIds.add(serviceId);
      } else if (choice.action === 'rebind' && choice.targetProfileId !== undefined && choice.targetProfileId.trim().length > 0) {
        const tid: string = choice.targetProfileId.trim();
        const tName: string = choice.targetProfileName !== undefined && choice.targetProfileName.trim().length > 0
          ? choice.targetProfileName.trim()
          : tid;
        upsertOverride(serviceId, tid, tName);
      }
    });

    const finalExceptions: Array<AppExceptionRecord> = [];
    for (let i = 0; i < resolvedExceptions.length; i++) {
      const rec: AppExceptionRecord = resolvedExceptions[i];
      if (disabledServiceIds.size > 0 && rec.policy === 'force_vpn') {
        const cand: AppCatalogCandidate | null = SplitTunnelStore.getSharedSearchEngine().getCandidateById(rec.stableId);
        if (cand !== null && cand.linkedServiceIds.length > 0) {
          let allDisabled: boolean = true;
          for (let j = 0; j < cand.linkedServiceIds.length; j++) {
            if (!disabledServiceIds.has(cand.linkedServiceIds[j])) {
              allDisabled = false;
              break;
            }
          }
          if (allDisabled) {
            disabledExceptionRecords.push(rec);
            continue;
          }
        }
      }
      finalExceptions.push(rec);
    }

    // Surgical cleanup for `disable_exception`:
    // 1. Collect bundles & services still needed by remaining active exceptions or user manual preset selections.
    const keptExceptionBundles: Set<string> = new Set<string>();
    const keptExceptionServices: Set<string> = new Set<string>();
    for (let i = 0; i < finalExceptions.length; i++) {
      const cand: AppCatalogCandidate | null = SplitTunnelStore.getSharedSearchEngine().getCandidateById(finalExceptions[i].stableId);
      if (cand !== null) {
        const b: string = AppSearchEngine.resolveSelectablePresetBundle(cand);
        if (b.length > 0) {
          keptExceptionBundles.add(b);
        }
        if (finalExceptions[i].policy === 'force_vpn') {
          for (let j = 0; j < cand.linkedServiceIds.length; j++) {
            keptExceptionServices.add(cand.linkedServiceIds[j]);
          }
        }
      }
    }

    // 2. Remove ONLY scope bundles that were auto-added strictly by a disabled exception
    //    (NEVER touch manualPresetSelections, conservative default browser unless explicitly auto-added,
    //    or bundles still used by another remaining exception!).
    for (let i = 0; i < disabledExceptionRecords.length; i++) {
      const rec: AppExceptionRecord = disabledExceptionRecords[i];
      const autoAddedToCurrentMode: boolean =
        (safeSplit.mode === SplitTunnelMode.ALLOW_LIST && rec.addedToAllowListByException === true) ||
        (safeSplit.mode === SplitTunnelMode.BYPASS_LIST && rec.addedToBypassListByException === true);
      if (!autoAddedToCurrentMode) {
        continue;
      }
      const cand: AppCatalogCandidate | null = SplitTunnelStore.getSharedSearchEngine().getCandidateById(rec.stableId);
      const bundleToRemove: string = cand !== null ? AppSearchEngine.resolveSelectablePresetBundle(cand) : '';
      if (
        bundleToRemove.length > 0 &&
        !manualPresetBundleSet.has(bundleToRemove) &&
        !keptExceptionBundles.has(bundleToRemove)
      ) {
        const bIdx: number = nextSelectedBundles.indexOf(bundleToRemove);
        if (bIdx >= 0) {
          nextSelectedBundles.splice(bIdx, 1);
        }
      }
    }

    // 3. Remove disabled service IDs from enabled/containerDerived ONLY when no remaining active exception needs them.
    disabledServiceIds.forEach((serviceId: string) => {
      if (keptExceptionServices.has(serviceId)) {
        return;
      }
      const sIdx: number = nextEnabledServices.indexOf(serviceId);
      if (sIdx >= 0) {
        nextEnabledServices.splice(sIdx, 1);
      }
      const cIdx: number = nextContainerDerivedServices.indexOf(serviceId);
      if (cIdx >= 0) {
        nextContainerDerivedServices.splice(cIdx, 1);
      }
    });

    SplitTunnelStore.syncExceptionSummariesInRecords(finalExceptions, existingOverrides);

    // Final safety gate BEFORE writing anything to Settings or SplitTunnelStore:
    // verify that NO remaining service override or app exception still points to a missing/deleted local profile.
    const unresolvedProfileIds: Array<string> = [];
    for (let i = 0; i < existingOverrides.length; i++) {
      const pid: string = existingOverrides[i].profileId.trim();
      if (pid.length > 0 && !validProfileSet.has(pid) && unresolvedProfileIds.indexOf(pid) < 0) {
        unresolvedProfileIds.push(pid);
      }
    }
    for (let i = 0; i < finalExceptions.length; i++) {
      const targetId: string | undefined = finalExceptions[i].targetProfileId;
      const pid: string = typeof targetId === 'string' ? targetId.trim() : '';
      if (pid.length > 0 && !validProfileSet.has(pid) && unresolvedProfileIds.indexOf(pid) < 0) {
        unresolvedProfileIds.push(pid);
      }
    }
    if (unresolvedProfileIds.length > 0) {
      return {
        ok: false,
        rolledBack: false,
        rollbackPartialFailure: false,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_UNRESOLVED_MISSING_NODE',
        errorMessage: `本机缺少备份中指定的 ${unresolvedProfileIds.length} 个节点，已中止覆盖。请在预览中处理相关绑定后再确认。`
      };
    }

    safeSplit.selectedBundles = nextSelectedBundles;
    safeSplit.appExceptions = finalExceptions;
    safeSplit.enabledServiceIds = nextEnabledServices;
    safeSplit.containerDerivedServiceIds = nextContainerDerivedServices;
    safeSplit.serviceNodeOverrides = existingOverrides;

    const resolvedPayload: LinkFlowBackupPayload = {
      schemaVersion: payload.schemaVersion,
      exportedAtMs: payload.exportedAtMs,
      settings: payload.settings,
      splitConfig: safeSplit,
      profileDirectoryRefs: payload.profileDirectoryRefs.slice(),
      excludedSensitiveItems: payload.excludedSensitiveItems.slice()
    };

    return EncryptedBackupService.applyRestoreAtomically(
      resolvedPayload,
      priorSettings,
      priorSplit,
      applySettingsFn,
      applySplitFn
    );
  }

  /**
   * Atomically applies a previewed backup payload to Settings + SplitTunnel stores.
   * Always strips device-bound confirmations defensively. Verifies BOTH rollback writes on failure
   * and reports rollbackPartialFailure honestly if rollback itself encounters an I/O error.
   */
  public static applyRestoreAtomically(
    payload: LinkFlowBackupPayload,
    priorSettings: AppSettingsDocument,
    priorSplit: SplitEditableSnapshot,
    applySettingsFn: (settings: AppSettingsDocument) => boolean,
    applySplitFn: (split: SplitEditableSnapshot) => boolean
  ): BackupRestoreApplyResult {
    const safeSplit: SplitEditableSnapshot = EncryptedBackupService.stripDeviceConfirmationsAndReceipts(payload.splitConfig);
    const settingsOk: boolean = applySettingsFn(payload.settings);
    if (!settingsOk) {
      return {
        ok: false,
        rolledBack: true,
        rollbackPartialFailure: false,
        summaryZh: '',
        errorCode: 'ERR_RESTORE_SETTINGS_WRITE',
        errorMessage: '写入基础设置失败，已保留原设置与分流规则。'
      };
    }

    const splitOk: boolean = applySplitFn(safeSplit);
    if (!splitOk) {
      const rbSettingsOk: boolean = applySettingsFn(priorSettings);
      const rbSplitOk: boolean = applySplitFn(priorSplit);
      const bothRolledBack: boolean = rbSettingsOk && rbSplitOk;
      if (!bothRolledBack) {
        return {
          ok: false,
          rolledBack: false,
          rollbackPartialFailure: true,
          summaryZh: '',
          errorCode: 'ERR_RESTORE_ROLLBACK_PARTIAL_FAILURE',
          errorMessage: `写入分流配置失败，且自动回滚未能完整恢复（设置回滚：${rbSettingsOk ? '成功' : '失败'}，分流回滚：${rbSplitOk ? '成功' : '失败'}），请检查存储空间并核对设置与分流页面。`
        };
      }
      return {
        ok: false,
        rolledBack: true,
        rollbackPartialFailure: false,
        summaryZh: '',
        errorCode: 'ERR_RESTORE_SPLIT_WRITE',
        errorMessage: '写入分流配置失败，已自动回滚基础设置与原有分流规则。'
      };
    }

    const reconfirmHint: string = EncryptedBackupService.requiresLocalScopeReconfirmation(safeSplit)
      ? '；扩大范围或全应用配置需在本机重新确认后方可连接'
      : '';
    return {
      ok: true,
      rolledBack: false,
      rollbackPartialFailure: false,
      summaryZh: `已安全恢复设置与分流配置${reconfirmHint}；节点凭据与订阅地址未包含在备份中，请按需重新导入并在重连后生效。`,
      errorCode: '',
      errorMessage: ''
    };
  }
}
