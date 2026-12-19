import { Sanitizer } from '../common/Sanitizer';
import type { AppSettingsDocument } from './AppSettingsStore';
import type { StoredProfileMeta } from './ProfileStore';
import type { SplitEditableSnapshot } from './SplitTunnelStore';

export const BACKUP_ENVELOPE_MAGIC: string = 'LINKFLOW_ENCRYPTED_BACKUP';
export const BACKUP_SCHEMA_VERSION: number = 1;
export const BACKUP_KDF_ALGORITHM: string = 'PBKDF2-HMAC-SHA256';
export const BACKUP_CIPHER_ALGORITHM: string = 'AES-256-GCM';
export const BACKUP_DEFAULT_ITERATIONS: number = 120000;
export const BACKUP_MIN_ITERATIONS: number = 100000;
export const BACKUP_MIN_PASSPHRASE_LENGTH: number = 8;
export const BACKUP_AAD_LABEL: string = 'linkflow-backup-v1';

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
  conflicts: Array<BackupConflictItem>;
  requiresReentryItems: Array<string>;
  profileRefCount: number;
  summaryZh: string;
  errorCode: string;
  errorMessage: string;
}

export interface BackupRestoreApplyResult {
  ok: boolean;
  rolledBack: boolean;
  summaryZh: string;
  errorCode: string;
  errorMessage: string;
}

const DEFAULT_EXCLUDED_SENSITIVE_ITEMS: Array<string> = [
  '节点受保护凭据（密码、UUID、REALITY 公钥、原始服务器地址）',
  '已加密保存的 HTTPS 订阅地址',
  '系统安全密钥库（Asset Store）别名与设备绑定密钥',
  '系统 VPN 授权状态与历史诊断日志'
];

const DEFAULT_REENTRY_GUIDANCE: Array<string> = [
  '节点配置与凭据：默认不包含在备份中，恢复后请在“配置”页重新粘贴、扫码或从订阅导入。',
  '加密订阅地址：如需自动检查更新，请在导入订阅时重新开启加密保存。',
  '系统 VPN 授权与范围确认：更换设备或重新安装后，首次连接需再次通过系统 VPN 授权弹窗。',
  '按应用指定节点：节点尚未重新导入前，涉及旧节点 ID 的绑定需在“分流”页重新指定。'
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
   * Creates an encrypted backup envelope containing ONLY non-sensitive settings, split config,
   * and masked profile directory references. Never includes raw server hosts, credentials, or URLs.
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

    const payload: LinkFlowBackupPayload = {
      schemaVersion: BACKUP_SCHEMA_VERSION,
      exportedAtMs: nowMs,
      settings: settings,
      splitConfig: splitConfig,
      profileDirectoryRefs: sanitizedRefs,
      excludedSensitiveItems: DEFAULT_EXCLUDED_SENSITIVE_ITEMS.slice()
    };

    try {
      const plaintextBytes: Uint8Array = EncryptedBackupService.encodeUtf8(JSON.stringify(payload));
      const salt: Uint8Array = this.crypto.randomBytes(16);
      const iv: Uint8Array = this.crypto.randomBytes(12);
      const aad: Uint8Array = EncryptedBackupService.encodeUtf8(BACKUP_AAD_LABEL);
      const key: Uint8Array = this.crypto.pbkdf2Sha256(passphrase, salt, BACKUP_DEFAULT_ITERATIONS, 32);
      const enc: AesGcmEncryptOutput = this.crypto.aes256GcmEncrypt(key, iv, plaintextBytes, aad);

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
   * Validates envelope format, version, algorithm whitelist, integrity hash, decrypts using the user's
   * passphrase, and returns a conflict & re-entry preview WITHOUT mutating any live state.
   */
  public previewEncryptedRestore(
    rawEnvelopeJson: string,
    passphrase: string,
    currentSettings: AppSettingsDocument,
    currentSplit: SplitEditableSnapshot
  ): BackupRestorePreviewResult {
    if (!this.crypto.isAvailable()) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_CRYPTO_UNAVAILABLE',
        errorMessage: '系统加密组件当前不可用，无法解密备份文件。'
      };
    }
    const trimmed: string = rawEnvelopeJson.trim();
    if (trimmed.length === 0) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_EMPTY',
        errorMessage: '请先粘贴加密备份内容。'
      };
    }
    if (passphrase.length < BACKUP_MIN_PASSPHRASE_LENGTH) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_WEAK_PASSPHRASE',
        errorMessage: `请输入至少 ${BACKUP_MIN_PASSPHRASE_LENGTH} 位备份解密口令。`
      };
    }

    let env: LinkFlowEncryptedBackupEnvelope;
    try {
      env = JSON.parse(trimmed) as LinkFlowEncryptedBackupEnvelope;
    } catch (_err) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_INVALID_FORMAT',
        errorMessage: '备份内容不是有效的 JSON 格式，已取消恢复。'
      };
    }

    if (env.magic !== BACKUP_ENVELOPE_MAGIC) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_INVALID_FORMAT',
        errorMessage: '不是 LinkFlow 加密备份格式（文件头标识不匹配）。'
      };
    }
    if (env.schemaVersion !== BACKUP_SCHEMA_VERSION) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_UNSUPPORTED_VERSION',
        errorMessage: `不支持的备份版本（v${String(env.schemaVersion)}），当前仅支持 v${BACKUP_SCHEMA_VERSION}。`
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
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_UNSUPPORTED_CRYPTO',
        errorMessage: '备份加密算法或迭代参数不符合安全要求，已拒绝恢复。'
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
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_INTEGRITY_FAILED',
        errorMessage: '备份完整性校验未通过（文件已损坏或被篡改），已阻止导入。'
      };
    }

    const salt: Uint8Array | null = EncryptedBackupService.decodeBase64(env.saltB64);
    const iv: Uint8Array | null = EncryptedBackupService.decodeBase64(env.ivB64);
    const ciphertext: Uint8Array | null = EncryptedBackupService.decodeBase64(env.ciphertextB64);
    const authTag: Uint8Array | null = EncryptedBackupService.decodeBase64(env.authTagB64);
    if (salt === null || iv === null || ciphertext === null || authTag === null || salt.length < 16 || iv.length !== 12 || authTag.length !== 16) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_CORRUPTED',
        errorMessage: '备份密文或认证标签字段损坏，无法解密。'
      };
    }

    let plainBytes: Uint8Array | null = null;
    try {
      const aad: Uint8Array = EncryptedBackupService.encodeUtf8(BACKUP_AAD_LABEL);
      const key: Uint8Array = this.crypto.pbkdf2Sha256(passphrase, salt, env.iterations, 32);
      plainBytes = this.crypto.aes256GcmDecrypt(key, iv, ciphertext, authTag, aad);
    } catch (_decErr) {
      plainBytes = null;
    }

    if (plainBytes === null) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_DECRYPT_FAILED',
        errorMessage: '解密失败：口令错误或密文认证标签校验不通过，原配置未受影响。'
      };
    }

    const plainText: string | null = EncryptedBackupService.decodeUtf8(plainBytes);
    if (plainText === null) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_CORRUPTED',
        errorMessage: '备份明文 UTF-8 解码失败，文件可能已损坏。'
      };
    }

    let payload: LinkFlowBackupPayload;
    try {
      payload = JSON.parse(plainText) as LinkFlowBackupPayload;
    } catch (_parseErr) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_CORRUPTED',
        errorMessage: '解密后的备份内容结构损坏，已取消恢复。'
      };
    }

    if (payload.schemaVersion !== BACKUP_SCHEMA_VERSION || payload.settings === undefined || payload.splitConfig === undefined) {
      return {
        ok: false,
        payload: null,
        conflicts: [],
        requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
        profileRefCount: 0,
        summaryZh: '',
        errorCode: 'ERR_BACKUP_CORRUPTED',
        errorMessage: '备份缺少必要配置段落，已拒绝恢复。'
      };
    }

    const conflicts: Array<BackupConflictItem> = EncryptedBackupService.computeRestoreConflicts(
      currentSettings,
      currentSplit,
      payload
    );
    const refCount: number = Array.isArray(payload.profileDirectoryRefs) ? payload.profileDirectoryRefs.length : 0;
    const summaryZh: string = `解密与完整性校验通过：检测到 ${conflicts.length} 项设置/分流差异，附带 ${refCount} 条脱敏节点目录提示（不含凭据，需重新导入节点）。`;

    return {
      ok: true,
      payload: payload,
      conflicts: conflicts,
      requiresReentryItems: DEFAULT_REENTRY_GUIDANCE.slice(),
      profileRefCount: refCount,
      summaryZh: summaryZh,
      errorCode: '',
      errorMessage: ''
    };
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
    if (currentSettings.languagePreference !== incoming.settings.languagePreference) {
      conflicts.push({
        field: 'languagePreference',
        labelZh: '界面语言',
        currentValue: currentSettings.languagePreference,
        incomingValue: incoming.settings.languagePreference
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
    const curDirectKey: string = curDirect.slice().sort().join(',');
    const incDirectKey: string = incDirect.slice().sort().join(',');
    const curProxyKey: string = curProxy.slice().sort().join(',');
    const incProxyKey: string = incProxy.slice().sort().join(',');
    if (curDirectKey !== incDirectKey || curProxyKey !== incProxyKey) {
      conflicts.push({
        field: 'manualDomains',
        labelZh: '手动网站规则',
        currentValue: `直连 ${curDirect.length} / 代理 ${curProxy.length}`,
        incomingValue: `直连 ${incDirect.length} / 代理 ${incProxy.length}`
      });
    }
    return conflicts;
  }

  /**
   * Atomically applies a previewed backup payload to Settings + SplitTunnel stores.
   * If either persistence step fails, automatically rolls back BOTH stores to their prior snapshot.
   */
  public static applyRestoreAtomically(
    payload: LinkFlowBackupPayload,
    priorSettings: AppSettingsDocument,
    priorSplit: SplitEditableSnapshot,
    applySettingsFn: (settings: AppSettingsDocument) => boolean,
    applySplitFn: (split: SplitEditableSnapshot) => boolean
  ): BackupRestoreApplyResult {
    const settingsOk: boolean = applySettingsFn(payload.settings);
    if (!settingsOk) {
      return {
        ok: false,
        rolledBack: true,
        summaryZh: '',
        errorCode: 'ERR_RESTORE_SETTINGS_WRITE',
        errorMessage: '写入基础设置失败，已保留原设置与分流规则。'
      };
    }

    const splitOk: boolean = applySplitFn(payload.splitConfig);
    if (!splitOk) {
      applySettingsFn(priorSettings);
      applySplitFn(priorSplit);
      return {
        ok: false,
        rolledBack: true,
        summaryZh: '',
        errorCode: 'ERR_RESTORE_SPLIT_WRITE',
        errorMessage: '写入分流配置失败，已自动回滚基础设置与原有分流规则。'
      };
    }

    return {
      ok: true,
      rolledBack: false,
      summaryZh: '已安全恢复设置与分流配置；节点凭据与订阅地址未包含在备份中，请按需重新导入并在重连后生效。',
      errorCode: '',
      errorMessage: ''
    };
  }
}
