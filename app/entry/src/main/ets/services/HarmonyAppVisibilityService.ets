import { bundleManager } from '@kit.AbilityKit';
import { HarmonyNativeAppProbeCatalog } from '../core/HarmonyNativeAppProbeCatalog';
import type { HarmonyAppProbeResult, SingleAppProbeResult } from '../core/HarmonyNativeAppProbeCatalog';
import type { DiscoveredNativeApp, VerifiedAppIdentityRecord } from '../core/SplitTunnelStore';

export interface AppDiscoveryReport {
  canEnumerateAllInstalledApps: boolean;
  api26BoundaryDisclosureZh: string;
  /** True only proves some handler exists for https:// on the device; NEVER proves specific browser identity. */
  browserSchemeReachable: boolean;
  mailSchemeReachable: boolean;
  selfBundleName: string;
  discoveredApps: Array<DiscoveredNativeApp>;
  verifiedIdentities: Array<VerifiedAppIdentityRecord>;
  detectedAppNames: Array<string>;
  probedSchemeCount: number;
  probedAtMs: number;
}

/**
 * Lawful HarmonyOS 7.0 (API 26) public-API app visibility helper for normal third-party apps.
 *
 * Strictly obeys API 26 public boundaries:
 * - Does NOT request ohos.permission.GET_BUNDLE_INFO_PRIVILEGED (system_basic / MDM only).
 * - Does NOT call deprecated bundle.getAllBundleInfo / getAllApplicationInfo or system-only
 *   launcherBundleManager APIs.
 * - Does NOT misuse Screen Time Guard opaque appTokens (cannot map to VpnConfig bundleName).
 * - Does NOT treat bundleManager.canOpenLink('https://...') as proof of a specific browser's
 *   package identity (it only reports whether any app handles HTTPS links).
 * - Uses declared module.json5 `querySchemes` + `bundleManager.canOpenLink` ONLY for verified
 *   official HarmonyOS NEXT native apps (QQ, WeChat, etc.) without guessing Android packages.
 * - Does NOT collect or upload any device app inventory.
 */
export class HarmonyAppVisibilityService {
  public static readonly API26_BOUNDARY_DISCLOSURE_ZH: string =
    'HarmonyOS 7.0（API 26）将读取全机已安装应用列表限制为系统应用与企业设备管理能力，普通第三方应用依法无法枚举本机其他应用的真实包名与图标；' +
    'canOpenLink("https://...") 仅能确认系统存在可打开网页的处理器，并不能证明具体浏览器身份。' +
    'LinkFlow 仅通过系统公开的受限链接查询能力识别本机已安装的常用鸿蒙原生应用（如微信、QQ 等），不申请越权权限、不猜测 Android 包名、不虚构已安装或已分流状态、也不采集上传本机应用清单。' +
    '您无需手填包名：开启智能分流即可自动工作，并可在搜索框为已识别应用或海外服务规则添加设置。';

  public static discoverLocalCapability(): AppDiscoveryReport {
    let selfBundle: string = 'com.linkflow.harmonyos.probe';
    try {
      const selfInfo: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
      );
      if (selfInfo.name.length > 0) {
        selfBundle = selfInfo.name;
      }
    } catch (_err) {
      // keep safe default self bundle identifier
    }

    // canOpenLink(HTTPS) ONLY indicates generic system HTTPS handler availability, NOT specific browser identity
    // (HTTPS 可达性不单独代表特定浏览器身份)
    const httpsHandlerAvailable: boolean = HarmonyAppVisibilityService.safeCanOpenLink('https://example.com');
    const mailOk: boolean = HarmonyAppVisibilityService.safeCanOpenLink('mailto://');

    const probeResult: HarmonyAppProbeResult = HarmonyNativeAppProbeCatalog.probeInstalledApps(
      (link: string): boolean => HarmonyAppVisibilityService.safeCanOpenLink(link)
    );

    return {
      canEnumerateAllInstalledApps: false,
      api26BoundaryDisclosureZh: HarmonyAppVisibilityService.API26_BOUNDARY_DISCLOSURE_ZH,
      browserSchemeReachable: httpsHandlerAvailable,
      mailSchemeReachable: mailOk,
      selfBundleName: selfBundle,
      discoveredApps: probeResult.discoveredApps,
      verifiedIdentities: probeResult.verifiedIdentities,
      detectedAppNames: probeResult.detectedAppNames,
      probedSchemeCount: probeResult.probedSchemeCount,
      probedAtMs: Date.now()
    };
  }

  /**
   * On-demand check for a single candidate app using normal third-party canOpenLink permission.
   * Never reports failure as "not installed" and never scans unrelated apps.
   */
  public static probeSingleCandidate(stableId: string): SingleAppProbeResult {
    return HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      stableId,
      (link: string): boolean => bundleManager.canOpenLink(link)
    );
  }

  private static safeCanOpenLink(link: string): boolean {
    try {
      return bundleManager.canOpenLink(link);
    } catch (_err) {
      return false;
    }
  }
}
