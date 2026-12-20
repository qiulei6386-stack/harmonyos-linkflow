import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import type { RulePackSignatureVerifier } from '../core/RulePackUpdate';

/**
 * Checks a rule publisher's signature with the system crypto service.
 * - Ed25519, or ECDSA P-256 with SHA-256 (DER signature), over the exact UTF-8 payload.
 * - The public key comes from the user's trusted list (SPKI DER, Base64), never from the pack.
 * - Any parsing or crypto error is thrown to the caller, which refuses the pack.
 */
export class HarmonyRulePackSignatureVerifier implements RulePackSignatureVerifier {
  public async verify(
    algorithm: string,
    publicKeyBase64: string,
    payloadUtf8: string,
    signatureBase64: string
  ): Promise<boolean> {
    const isEd25519: boolean = algorithm === 'ed25519';
    if (!isEd25519 && algorithm !== 'ecdsa-p256-sha256') {
      return false;
    }
    const b64: util.Base64Helper = new util.Base64Helper();
    const keyBytes: Uint8Array = b64.decodeSync(publicKeyBase64);
    const sigBytes: Uint8Array = b64.decodeSync(signatureBase64);
    const payload: Uint8Array = util.TextEncoder.create('utf-8').encodeInto(payloadUtf8);
    const generator: cryptoFramework.AsyKeyGenerator = cryptoFramework.createAsyKeyGenerator(isEd25519 ? 'Ed25519' : 'ECC256');
    const keyPair: cryptoFramework.KeyPair = await generator.convertKey({ data: keyBytes }, null);
    const verifier: cryptoFramework.Verify = cryptoFramework.createVerify(isEd25519 ? 'Ed25519' : 'ECC256|SHA256');
    await verifier.init(keyPair.pubKey);
    return await verifier.verify({ data: payload }, { data: sigBytes });
  }
}
