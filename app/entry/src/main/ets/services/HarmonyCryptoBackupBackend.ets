import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import type { AesGcmEncryptOutput, BackupCryptoProvider } from '../core/EncryptedBackupService';

/**
 * HarmonyOS platform cryptography adapter backed by @kit.CryptoArchitectureKit.
 * Zero custom or hand-rolled cryptography: uses OS-provided PBKDF2-HMAC-SHA256,
 * AES-256-GCM, SHA-256, and hardware/OS CSPRNG.
 */
export class HarmonyCryptoBackupBackend implements BackupCryptoProvider {
  public isAvailable(): boolean {
    try {
      const rnd: cryptoFramework.Random = cryptoFramework.createRandom();
      const blob: cryptoFramework.DataBlob = rnd.generateRandomSync(4);
      return blob.data.length === 4;
    } catch (_err) {
      return false;
    }
  }

  public randomBytes(length: number): Uint8Array {
    const rnd: cryptoFramework.Random = cryptoFramework.createRandom();
    const blob: cryptoFramework.DataBlob = rnd.generateRandomSync(length);
    return blob.data;
  }

  public sha256Hex(data: Uint8Array): string {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: data });
    const digest: cryptoFramework.DataBlob = md.digestSync();
    let hex: string = '';
    for (let i = 0; i < digest.data.length; i++) {
      const b: number = digest.data[i];
      hex += b < 16 ? `0${b.toString(16)}` : b.toString(16);
    }
    return hex;
  }

  public pbkdf2Sha256(
    passphrase: string,
    salt: Uint8Array,
    iterations: number,
    keyLengthBytes: number
  ): Uint8Array {
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: passphrase,
      salt: salt,
      iterations: iterations,
      keySize: keyLengthBytes
    };
    const derived: cryptoFramework.DataBlob = kdf.generateSecretSync(spec);
    return derived.data;
  }

  public aes256GcmEncrypt(
    key: Uint8Array,
    iv: Uint8Array,
    plaintext: Uint8Array,
    aad: Uint8Array
  ): AesGcmEncryptOutput {
    const symKeyGen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
    const symKey: cryptoFramework.SymKey = symKeyGen.convertKeySync({ data: key });
    const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    const gcmParams: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: iv },
      aad: { data: aad },
      authTag: { data: new Uint8Array(16) }
    };
    cipher.initSync(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, gcmParams);
    const updated: cryptoFramework.DataBlob | null = cipher.updateSync({ data: plaintext });
    const finalTag: cryptoFramework.DataBlob | null = cipher.doFinalSync(null);
    return {
      ciphertext: updated !== null ? updated.data : new Uint8Array(0),
      authTag: finalTag !== null ? finalTag.data : new Uint8Array(0)
    };
  }

  public aes256GcmDecrypt(
    key: Uint8Array,
    iv: Uint8Array,
    ciphertext: Uint8Array,
    authTag: Uint8Array,
    aad: Uint8Array
  ): Uint8Array | null {
    try {
      const symKeyGen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
      const symKey: cryptoFramework.SymKey = symKeyGen.convertKeySync({ data: key });
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      const gcmParams: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: iv },
        aad: { data: aad },
        authTag: { data: authTag }
      };
      cipher.initSync(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, gcmParams);
      const updated: cryptoFramework.DataBlob | null = cipher.updateSync({ data: ciphertext });
      const finalChunk: cryptoFramework.DataBlob | null = cipher.doFinalSync(null);
      const partA: Uint8Array = updated !== null ? updated.data : new Uint8Array(0);
      const partB: Uint8Array = finalChunk !== null ? finalChunk.data : new Uint8Array(0);
      const merged: Uint8Array = new Uint8Array(partA.length + partB.length);
      merged.set(partA, 0);
      merged.set(partB, partA.length);
      return merged;
    } catch (_err) {
      return null;
    }
  }

  public async pbkdf2Sha256Async(
    passphrase: string,
    salt: Uint8Array,
    iterations: number,
    keyLengthBytes: number
  ): Promise<Uint8Array> {
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: passphrase,
      salt: salt,
      iterations: iterations,
      keySize: keyLengthBytes
    };
    const derived: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
    return derived.data;
  }

  public async aes256GcmEncryptAsync(
    key: Uint8Array,
    iv: Uint8Array,
    plaintext: Uint8Array,
    aad: Uint8Array
  ): Promise<AesGcmEncryptOutput> {
    const symKeyGen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
    const symKey: cryptoFramework.SymKey = await symKeyGen.convertKey({ data: key });
    const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    const gcmParams: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: iv },
      aad: { data: aad },
      authTag: { data: new Uint8Array(16) }
    };
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, gcmParams);
    const updated: cryptoFramework.DataBlob | null = await cipher.update({ data: plaintext });
    const finalTag: cryptoFramework.DataBlob | null = await cipher.doFinal(null);
    return {
      ciphertext: updated !== null ? updated.data : new Uint8Array(0),
      authTag: finalTag !== null ? finalTag.data : new Uint8Array(0)
    };
  }

  public async aes256GcmDecryptAsync(
    key: Uint8Array,
    iv: Uint8Array,
    ciphertext: Uint8Array,
    authTag: Uint8Array,
    aad: Uint8Array
  ): Promise<Uint8Array | null> {
    try {
      const symKeyGen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
      const symKey: cryptoFramework.SymKey = await symKeyGen.convertKey({ data: key });
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      const gcmParams: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: iv },
        aad: { data: aad },
        authTag: { data: authTag }
      };
      await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, gcmParams);
      const updated: cryptoFramework.DataBlob | null = await cipher.update({ data: ciphertext });
      const finalChunk: cryptoFramework.DataBlob | null = await cipher.doFinal(null);
      const partA: Uint8Array = updated !== null ? updated.data : new Uint8Array(0);
      const partB: Uint8Array = finalChunk !== null ? finalChunk.data : new Uint8Array(0);
      const merged: Uint8Array = new Uint8Array(partA.length + partB.length);
      merged.set(partA, 0);
      merged.set(partB, partA.length);
      return merged;
    } catch (_err) {
      return null;
    }
  }
}
