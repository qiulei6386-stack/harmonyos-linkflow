import type { AuthorizedOutboundProfile, RealityProfile } from './ProfileConfigManager';

/** HarmonyOS @kit.AssetStoreKit SECRET tag limit (1024 bytes). */
export const ASSET_STORE_MAX_SECRET_BYTES: number = 1024;

export interface VaultOpResult {
  ok: boolean;
  errorCode: string;
  errorMessage: string;
}

export interface VaultReadResult {
  ok: boolean;
  found: boolean;
  secretUtf8: string;
  errorCode: string;
  errorMessage: string;
}

/**
 * Platform secure credential vault contract.
 * On HarmonyOS 7.0 this is backed by @kit.AssetStoreKit (HarmonyAssetVaultBackend).
 * On failure, callers MUST fail closed and NEVER fall back to plaintext files.
 */
export interface CredentialVaultBackend {
  isAvailable(): boolean;
  putSecret(alias: string, secretUtf8: string): VaultOpResult;
  getSecret(alias: string): VaultReadResult;
  removeSecret(alias: string): VaultOpResult;
}

export interface ProfileSecretPayload {
  /** Server domain or IP. */
  s: string;
  /** Credential (UUID / password). */
  c: string;
  /** TLS / REALITY server name (SNI). */
  n: string;
  /** REALITY public key (optional). */
  k?: string;
  /** REALITY short ID (optional). */
  i?: string;
  /** TUIC v5 password (optional, kept separate from UUID in `c`). */
  tp?: string;
  /** Hysteria2 obfs password (optional). */
  op?: string;
  /** Transport Host header (optional). */
  th?: string;
  /** Transport path or gRPC service_name (optional). */
  p?: string;
  /** Shadowsocks plugin options (optional). */
  po?: string;
}

export interface ProfileSecretLoadResult {
  ok: boolean;
  found: boolean;
  payload: ProfileSecretPayload | null;
  errorCode: string;
  errorMessage: string;
}

export interface SubscriptionUrlLoadResult {
  ok: boolean;
  found: boolean;
  url: string;
  errorCode: string;
  errorMessage: string;
}

export class InMemoryCredentialVaultBackend implements CredentialVaultBackend {
  private readonly secrets: Map<string, string> = new Map<string, string>();
  public available: boolean = true;
  public failPut: boolean = false;
  public failGet: boolean = false;

  public isAvailable(): boolean {
    return this.available;
  }

  public putSecret(alias: string, secretUtf8: string): VaultOpResult {
    if (!this.available || this.failPut) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '平台安全存储不可用（拒绝退回明文保存）'
      };
    }
    if (SecureCredentialVault.utf8ByteLength(secretUtf8) > ASSET_STORE_MAX_SECRET_BYTES) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_SECRET_TOO_LARGE',
        errorMessage: '凭据超出系统安全存储 1024 字节上限'
      };
    }
    this.secrets.set(alias, secretUtf8);
    return { ok: true, errorCode: '', errorMessage: '' };
  }

  public getSecret(alias: string): VaultReadResult {
    if (!this.available || this.failGet) {
      return {
        ok: false,
        found: false,
        secretUtf8: '',
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '无法访问平台安全存储'
      };
    }
    const foundVal: string | undefined = this.secrets.get(alias);
    if (foundVal === undefined) {
      return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    }
    return { ok: true, found: true, secretUtf8: foundVal, errorCode: '', errorMessage: '' };
  }

  public removeSecret(alias: string): VaultOpResult {
    if (!this.available) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '平台安全存储不可用'
      };
    }
    this.secrets.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }

  public size(): number {
    return this.secrets.size;
  }
}

export class SecureCredentialVault {
  private static readonly ALIAS_PATTERN: RegExp = /^[a-zA-Z0-9_-]{4,64}$/;
  private readonly backend: CredentialVaultBackend;

  public constructor(backend: CredentialVaultBackend) {
    this.backend = backend;
  }

  public isAvailable(): boolean {
    return this.backend.isAvailable();
  }

  public static profileAlias(profileId: string): string {
    return `lf_prof_${profileId.trim()}`;
  }

  public static subscriptionAlias(sourceId: string): string {
    return `lf_sub_${sourceId.trim()}`;
  }

  public static utf8ByteLength(str: string): number {
    let bytes: number = 0;
    for (let i = 0; i < str.length; i++) {
      const code: number = str.charCodeAt(i);
      if (code < 0x80) {
        bytes += 1;
      } else if (code < 0x800) {
        bytes += 2;
      } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
        bytes += 4;
        i += 1;
      } else {
        bytes += 3;
      }
    }
    return bytes;
  }

  public saveProfileSecret(profileId: string, profile: AuthorizedOutboundProfile): VaultOpResult {
    const alias: string = SecureCredentialVault.profileAlias(profileId);
    if (!SecureCredentialVault.ALIAS_PATTERN.test(alias)) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_BAD_ALIAS',
        errorMessage: '配置安全存储标识无效'
      };
    }
    if (!this.backend.isAvailable()) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统关键资产安全存储不可用，已中止保存（禁止退回明文存储）'
      };
    }
    const payload: ProfileSecretPayload = {
      s: profile.server.trim(),
      c: profile.credential.trim(),
      n: profile.serverName.trim()
    };
    const reality: RealityProfile | undefined = profile.reality;
    if (reality !== undefined) {
      payload.k = reality.publicKey.trim();
      payload.i = reality.shortId.trim();
    }
    if (profile.tuic !== undefined && profile.tuic.password.trim().length > 0) {
      payload.tp = profile.tuic.password.trim();
    }
    if (profile.hysteria2 !== undefined && profile.hysteria2.obfsPassword.trim().length > 0) {
      payload.op = profile.hysteria2.obfsPassword.trim();
    }
    if (profile.transport !== undefined && profile.transport.type !== 'tcp') {
      if (profile.transport.host.trim().length > 0) {
        payload.th = profile.transport.host.trim();
      }
      const pathOrSvc: string = profile.transport.type === 'grpc'
        ? profile.transport.serviceName.trim()
        : profile.transport.path.trim();
      if (pathOrSvc.length > 0) {
        payload.p = pathOrSvc;
      }
    }
    if (profile.ssPlugin !== undefined && profile.ssPlugin.pluginOpts.trim().length > 0) {
      payload.po = profile.ssPlugin.pluginOpts.trim();
    }
    const serialized: string = JSON.stringify(payload);
    if (SecureCredentialVault.utf8ByteLength(serialized) > ASSET_STORE_MAX_SECRET_BYTES) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_SECRET_TOO_LARGE',
        errorMessage: '节点凭据长度超出平台安全存储限制，拒绝退回明文保存'
      };
    }
    return this.backend.putSecret(alias, serialized);
  }

  public loadProfileSecret(profileId: string): ProfileSecretLoadResult {
    const alias: string = SecureCredentialVault.profileAlias(profileId);
    if (!SecureCredentialVault.ALIAS_PATTERN.test(alias)) {
      return {
        ok: false,
        found: false,
        payload: null,
        errorCode: 'ERR_VAULT_BAD_ALIAS',
        errorMessage: '配置安全存储标识无效'
      };
    }
    const res: VaultReadResult = this.backend.getSecret(alias);
    if (!res.ok) {
      return {
        ok: false,
        found: false,
        payload: null,
        errorCode: res.errorCode,
        errorMessage: res.errorMessage
      };
    }
    if (!res.found || res.secretUtf8.length === 0) {
      return {
        ok: true,
        found: false,
        payload: null,
        errorCode: '',
        errorMessage: ''
      };
    }
    try {
      const parsed: ProfileSecretPayload = JSON.parse(res.secretUtf8) as ProfileSecretPayload;
      if (typeof parsed.s !== 'string' || typeof parsed.c !== 'string') {
        return {
          ok: false,
          found: false,
          payload: null,
          errorCode: 'ERR_VAULT_CORRUPT',
          errorMessage: '平台安全存储中的凭据格式损坏，请重新导入配置'
        };
      }
      return {
        ok: true,
        found: true,
        payload: parsed,
        errorCode: '',
        errorMessage: ''
      };
    } catch (_err) {
      return {
        ok: false,
        found: false,
        payload: null,
        errorCode: 'ERR_VAULT_CORRUPT',
        errorMessage: '平台安全存储中的凭据解析失败，请重新导入配置'
      };
    }
  }

  public deleteProfileSecret(profileId: string): VaultOpResult {
    const alias: string = SecureCredentialVault.profileAlias(profileId);
    if (!SecureCredentialVault.ALIAS_PATTERN.test(alias)) {
      return { ok: false, errorCode: 'ERR_VAULT_BAD_ALIAS', errorMessage: '配置安全存储标识无效' };
    }
    return this.backend.removeSecret(alias);
  }

  public saveSubscriptionUrl(sourceId: string, httpsUrl: string): VaultOpResult {
    const alias: string = SecureCredentialVault.subscriptionAlias(sourceId);
    if (!SecureCredentialVault.ALIAS_PATTERN.test(alias)) {
      return { ok: false, errorCode: 'ERR_VAULT_BAD_ALIAS', errorMessage: '订阅安全存储标识无效' };
    }
    if (!this.backend.isAvailable()) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统安全存储不可用，无法保存订阅地址（禁止明文落盘）'
      };
    }
    const trimmed: string = httpsUrl.trim();
    if (SecureCredentialVault.utf8ByteLength(trimmed) > ASSET_STORE_MAX_SECRET_BYTES) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_SECRET_TOO_LARGE',
        errorMessage: '订阅地址超出平台安全存储 1024 字节上限，请改用离线文本导入'
      };
    }
    return this.backend.putSecret(alias, trimmed);
  }

  public loadSubscriptionUrl(sourceId: string): SubscriptionUrlLoadResult {
    const alias: string = SecureCredentialVault.subscriptionAlias(sourceId);
    if (!SecureCredentialVault.ALIAS_PATTERN.test(alias)) {
      return { ok: false, found: false, url: '', errorCode: 'ERR_VAULT_BAD_ALIAS', errorMessage: '订阅标识无效' };
    }
    const res: VaultReadResult = this.backend.getSecret(alias);
    if (!res.ok) {
      return { ok: false, found: false, url: '', errorCode: res.errorCode, errorMessage: res.errorMessage };
    }
    return {
      ok: true,
      found: res.found,
      url: res.found ? res.secretUtf8 : '',
      errorCode: '',
      errorMessage: ''
    };
  }

  public deleteSubscriptionUrl(sourceId: string): VaultOpResult {
    const alias: string = SecureCredentialVault.subscriptionAlias(sourceId);
    if (!SecureCredentialVault.ALIAS_PATTERN.test(alias)) {
      return { ok: false, errorCode: 'ERR_VAULT_BAD_ALIAS', errorMessage: '订阅标识无效' };
    }
    return this.backend.removeSecret(alias);
  }
}
