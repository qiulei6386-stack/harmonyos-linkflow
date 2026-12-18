import { bundleManager } from '@kit.AbilityKit';
import { DEFAULT_CONSERVATIVE_BUNDLE } from '../core/SplitTunnelStore';
import type { DiscoveredNativeApp } from '../core/SplitTunnelStore';

export interface AppDiscoveryReport {
  canEnumerateAllInstalledApps: boolean;
  api26BoundaryDisclosureZh: string;
  /** True only proves some handler exists for https:// on the device; NEVER proves specific browser identity. */
  browserSchemeReachable: boolean;
  mailSchemeReachable: boolean;
  selfBundleName: string;
  discoveredApps: Array<DiscoveredNativeApp>;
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
 * - Does NOT guess Android package names or fabricate installed status.
 * - Does NOT collect or upload any device app inventory.
 */
export class HarmonyAppVisibilityService {
  public static readonly API26_BOUNDARY_DISCLOSURE_ZH: string =
    'HarmonyOS 7.0（API 26）将读取全机已安装应用列表限制为系统应用与企业设备管理能力，普通第三方应用依法无法枚举本机其他应用的真实包名与图标；' +
    'canOpenLink("https://...") 仅能确认系统存在可打开网页的处理器，并不能证明具体浏览器身份。' +
    'LinkFlow 不申请越权权限、不猜测 Android 包名、不虚构已安装或已分流状态、也不采集上传本机应用清单。' +
    '您无需手填包名：默认开启智能分流（国内直连）即可自动工作，并可在搜索框为已核验应用或独立服务规则添加例外。';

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
    const httpsHandlerAvailable: boolean = HarmonyAppVisibilityService.safeCanOpenLink('https://example.com');
    const mailOk: boolean = HarmonyAppVisibilityService.safeCanOpenLink('mailto://');

    const discovered: Array<DiscoveredNativeApp> = [
      {
        id: 'verified_hmos_browser',
        displayName: '华为浏览器',
        subtitleZh: '真机已核验保守默认基线 · 共享网页容器（HTTPS 可达性不单独代表特定浏览器身份）',
        category: 'browser',
        bundleName: DEFAULT_CONSERVATIVE_BUNDLE,
        iconKey: 'app_hmos_browser',
        verificationStatus: 'device_verified',
        availability: 'verified_selectable',
        unavailableReasonZh: '',
        linkedServiceIds: [],
        isSharedContainer: true
      }
    ];

    return {
      canEnumerateAllInstalledApps: false,
      api26BoundaryDisclosureZh: HarmonyAppVisibilityService.API26_BOUNDARY_DISCLOSURE_ZH,
      browserSchemeReachable: httpsHandlerAvailable,
      mailSchemeReachable: mailOk,
      selfBundleName: selfBundle,
      discoveredApps: discovered,
      probedAtMs: Date.now()
    };
  }

  private static safeCanOpenLink(link: string): boolean {
    try {
      return bundleManager.canOpenLink(link);
    } catch (_err) {
      return false;
    }
  }
}
