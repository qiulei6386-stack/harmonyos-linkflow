import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { ASSET_STORE_MAX_SECRET_BYTES, SecureCredentialVault } from '../core/SecureCredentialVault';
import type { CredentialVaultBackend, VaultOpResult, VaultReadResult } from '../core/SecureCredentialVault';

const ASSET_ERR_NOT_FOUND: number = 24000002;

/**
 * HarmonyOS 7.0 (API 26) platform secure storage backed by @kit.AssetStoreKit (HUKS-protected).
 * - Requires zero privileged permissions (omits IS_PERSISTENT).
 * - Uses DEVICE_FIRST_UNLOCKED so saved nodes remain usable across screen-off / background recovery
 *   after the user has unlocked the device once since boot.
 * - Strict fail-closed: on ANY AssetStoreKit error, returns ok=false without logging secrets
 *   and NEVER falls back to plaintext files.
 */
export class HarmonyAssetVaultBackend implements CredentialVaultBackend {
  private readonly encoder: util.TextEncoder = new util.TextEncoder();
  private readonly decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

  public isAvailable(): boolean {
    try {
      // Verify AssetStoreKit API presence without leaking or writing probe secrets
      return typeof asset.addSync === 'function' &&
        typeof asset.querySync === 'function' &&
        typeof asset.removeSync === 'function';
    } catch (_err) {
      return false;
    }
  }

  public putSecret(alias: string, secretUtf8: string): VaultOpResult {
    if (!this.isAvailable()) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统关键资产服务不可用，拒绝退回明文保存凭据。'
      };
    }
    if (SecureCredentialVault.utf8ByteLength(secretUtf8) > ASSET_STORE_MAX_SECRET_BYTES) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_SECRET_TOO_LARGE',
        errorMessage: '节点凭据超过系统安全存储 1024 字节上限，拒绝退回明文保存。'
      };
    }
    try {
      const attr: asset.AssetMap = new Map();
      attr.set(asset.Tag.ALIAS, this.encodeUtf8(alias));
      attr.set(asset.Tag.SECRET, this.encodeUtf8(secretUtf8));
      attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      attr.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      asset.addSync(attr);
      return { ok: true, errorCode: '', errorMessage: '' };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      return {
        ok: false,
        errorCode: `ASSET_${code}`,
        errorMessage: `平台安全存储写入失败 (code=${code})，已中止保存（禁止退回明文存储）。`
      };
    }
  }

  public getSecret(alias: string): VaultReadResult {
    if (!this.isAvailable()) {
      return {
        ok: false,
        found: false,
        secretUtf8: '',
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统关键资产服务不可用，无法读取受保护凭据。'
      };
    }
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, this.encodeUtf8(alias));
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const res: Array<asset.AssetMap> = asset.querySync(query);
      if (res.length === 0) {
        return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
      }
      const rawVal: asset.Value | undefined = res[0].get(asset.Tag.SECRET);
      if (!(rawVal instanceof Uint8Array)) {
        return {
          ok: false,
          found: false,
          secretUtf8: '',
          errorCode: 'ERR_VAULT_BAD_TYPE',
          errorMessage: '安全存储返回的数据类型异常。'
        };
      }
      const decoded: string = this.decodeUtf8(rawVal);
      return {
        ok: true,
        found: true,
        secretUtf8: decoded,
        errorCode: '',
        errorMessage: ''
      };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      if (code === ASSET_ERR_NOT_FOUND) {
        return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
      }
      return {
        ok: false,
        found: false,
        secretUtf8: '',
        errorCode: `ASSET_${code}`,
        errorMessage: `读取平台安全存储失败 (code=${code})。`
      };
    }
  }

  public removeSecret(alias: string): VaultOpResult {
    if (!this.isAvailable()) {
      return {
        ok: false,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统关键资产服务不可用。'
      };
    }
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, this.encodeUtf8(alias));
      asset.removeSync(query);
      return { ok: true, errorCode: '', errorMessage: '' };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      if (code === ASSET_ERR_NOT_FOUND) {
        return { ok: true, errorCode: '', errorMessage: '' };
      }
      return {
        ok: false,
        errorCode: `ASSET_${code}`,
        errorMessage: `清理平台安全存储条目失败 (code=${code})。`
      };
    }
  }

  private encodeUtf8(text: string): Uint8Array {
    return this.encoder.encodeInto(text);
  }

  private decodeUtf8(bytes: Uint8Array): string {
    return this.decoder.decodeToString(bytes);
  }
}
