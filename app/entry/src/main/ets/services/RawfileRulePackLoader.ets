import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import type { RulePackBundleInput, Sha256Hasher } from '../core/RulePackManager';

/**
 * HarmonyOS API 26 synchronous SHA-256 hasher backed by @kit.CryptoArchitectureKit.
 * Used to verify offline rawfile and imported routing rule-packs before activation.
 */
export class HarmonySha256Hasher implements Sha256Hasher {
  private readonly encoder: util.TextEncoder = util.TextEncoder.create('utf-8');

  public sha256Hex(contentUtf8: string): string {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const bytes: Uint8Array = this.encoder.encodeInto(contentUtf8);
    const inputBlob: cryptoFramework.DataBlob = { data: bytes };
    md.updateSync(inputBlob);
    const digest: cryptoFramework.DataBlob = md.digestSync();
    return this.toLowerHex(digest.data);
  }

  private toLowerHex(bytes: Uint8Array): string {
    const chars: Array<string> = [];
    for (let i = 0; i < bytes.length; i++) {
      const hex: string = bytes[i].toString(16);
      chars.push(hex.length === 1 ? `0${hex}` : hex);
    }
    return chars.join('');
  }
}

/**
 * Loads the bundled offline versioned routing rule pack from HAP rawfile/rules/.
 * Fails cleanly to null if rawfile assets are missing so RulePackManager falls back safely.
 */
export class RawfileRulePackLoader {
  public static loadBundledBaseline(context: common.UIAbilityContext): RulePackBundleInput | null {
    try {
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      const rm = context.resourceManager;
      const manifestBytes: Uint8Array = rm.getRawFileContentSync('rules/manifest.json');
      const cnDomainsBytes: Uint8Array = rm.getRawFileContentSync('rules/cn_domains.json');
      const cnIpBytes: Uint8Array = rm.getRawFileContentSync('rules/cn_ip.json');
      const serviceGroupsBytes: Uint8Array = rm.getRawFileContentSync('rules/service_groups.json');
      return {
        manifestJson: decoder.decodeToString(manifestBytes),
        cnDomainsJson: decoder.decodeToString(cnDomainsBytes),
        cnIpJson: decoder.decodeToString(cnIpBytes),
        serviceGroupsJson: decoder.decodeToString(serviceGroupsBytes)
      };
    } catch (_err) {
      return null;
    }
  }
}
