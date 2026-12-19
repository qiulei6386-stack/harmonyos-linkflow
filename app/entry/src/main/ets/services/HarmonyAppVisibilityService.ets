import { bundleManager } from '@kit.AbilityKit';
import { AppVisibilityRefreshCoordinator } from '../core/AppVisibilityRefreshCoordinator';
import type { VisibilityRefreshOutcome } from '../core/AppVisibilityRefreshCoordinator';
import { UnavailableVendorManifestAdapter } from '../core/ContainerHostPreset';
import type { VendorAuthorizedManifestAdapter } from '../core/ContainerHostPreset';
import { HarmonyNativeAppProbeCatalog } from '../core/HarmonyNativeAppProbeCatalog';
import type { HarmonyAppProbeResult, ProbedAppPresenceItem, SingleAppProbeResult } from '../core/HarmonyNativeAppProbeCatalog';
import type { VerifiedAppIdentityRecord } from '../core/AppSearchEngine';
import type { DiscoveredNativeApp } from '../core/SplitTunnelStore';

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
  detectedStableIds: Array<string>;
  probedPresenceItems: Array<ProbedAppPresenceItem>;
  probedSchemeCount: number;
  probedAtMs: number;
  fromCache?: boolean;
  vendorManifestAvailable?: boolean;
  vendorManifestNoteZh?: string;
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
 * - Uses declared module.json5 `querySchemes` (active conservative cap 50; API 21+ doc ceiling 200
 *   pending DevEco 26 SDK check) + `bundleManager.canOpenLink` ONLY for verified official HarmonyOS NEXT
 *   native apps and presence-only overseas app checks without guessing Android packages or container schemes.
 * - Distinguishes `entry_reachable`, `not_found`, `query_failed`, and `no_probe` cleanly.
 * - Async batched refresh via AppVisibilityRefreshCoordinator (cache-first, deduplicated, stale-cancelled).
 * - ZERO background polling, ZERO launching of other apps, ZERO inventory upload.
 */
export class HarmonyAppVisibilityService {
  private static readonly coordinator: AppVisibilityRefreshCoordinator = new AppVisibilityRefreshCoordinator(8);
  private static readonly vendorManifestAdapter: VendorAuthorizedManifestAdapter = new UnavailableVendorManifestAdapter();
  private static cachedReport: AppDiscoveryReport | null = null;

  public static readonly API26_BOUNDARY_DISCLOSURE_ZH: string =
    'HarmonyOS 7.0（API 26）将读取全机已安装应用列表限制为系统应用与企业设备管理能力，普通第三方应用依法无法枚举本机其他应用的真实应用标识与图标；' +
    'canOpenLink("https://...") 仅能确认系统存在可打开网页的处理器，并不能证明具体浏览器身份。' +
    'LinkFlow 仅通过系统公开的受限链接查询能力（当前保守上限 50 项；更高上限待开发工具核实）识别公开入口，区分入口可达、未发现、查询失败与暂不可自动检测，' +
    '不申请越权权限、不猜测其他平台包名、不虚构已安装状态、也不采集上传本机应用清单。' +
    '开启「让手机上全部 App 用 VPN」后，手机上所有已安装 App（含未开放公开查询及兼容容器内的海外 App）均会进入 VPN 并按智能分流规则路由。';

  public static getVendorManifestAdapter(): VendorAuthorizedManifestAdapter {
    return HarmonyAppVisibilityService.vendorManifestAdapter;
  }

  public static getCachedReport(): AppDiscoveryReport | null {
    return HarmonyAppVisibilityService.cachedReport;
  }

  public static invalidateAutoRefreshCooldown(): void {
    HarmonyAppVisibilityService.coordinator.invalidateAutoRefreshCooldown();
  }

  public static cancelPendingRefresh(): void {
    HarmonyAppVisibilityService.coordinator.cancelPending();
  }

  private static resolveSelfBundle(): string {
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
    return selfBundle;
  }

  private static buildReport(
    probeResult: HarmonyAppProbeResult,
    selfBundle: string,
    httpsOk: boolean,
    mailOk: boolean,
    fromCache: boolean
  ): AppDiscoveryReport {
    const manifestStatus = HarmonyAppVisibilityService.vendorManifestAdapter.queryAuthorizedManifest('easyabroad');
    return {
      canEnumerateAllInstalledApps: false,
      api26BoundaryDisclosureZh: HarmonyAppVisibilityService.API26_BOUNDARY_DISCLOSURE_ZH,
      browserSchemeReachable: httpsOk,
      mailSchemeReachable: mailOk,
      selfBundleName: selfBundle,
      discoveredApps: probeResult.discoveredApps,
      verifiedIdentities: probeResult.verifiedIdentities,
      detectedAppNames: probeResult.detectedAppNames,
      detectedStableIds: probeResult.detectedStableIds,
      probedPresenceItems: probeResult.probedPresenceItems,
      probedSchemeCount: probeResult.probedSchemeCount,
      probedAtMs: Date.now(),
      fromCache: fromCache,
      vendorManifestAvailable: manifestStatus.available,
      vendorManifestNoteZh: manifestStatus.reasonZh
    };
  }

  public static discoverLocalCapability(): AppDiscoveryReport {
    const selfBundle: string = HarmonyAppVisibilityService.resolveSelfBundle();
    // canOpenLink(HTTPS) ONLY indicates generic system HTTPS handler availability, NOT specific browser identity
    // (HTTPS 可达性不单独代表特定浏览器身份)
    const httpsHandlerAvailable: boolean = HarmonyAppVisibilityService.safeCanOpenLink('https://example.com');
    const mailOk: boolean = HarmonyAppVisibilityService.safeCanOpenLink('mailto://');

    const probeResult: HarmonyAppProbeResult = HarmonyNativeAppProbeCatalog.probeInstalledApps(
      (link: string): boolean => bundleManager.canOpenLink(link)
    );
    HarmonyAppVisibilityService.coordinator.setCachedResult(probeResult);
    const report: AppDiscoveryReport = HarmonyAppVisibilityService.buildReport(
      probeResult,
      selfBundle,
      httpsHandlerAvailable,
      mailOk,
      false
    );
    HarmonyAppVisibilityService.cachedReport = report;
    return report;
  }

  /**
   * Async batched visibility refresh: deduplicates overlapping calls, coalesces rapid automatic scans
   * via freshness cooldown, cancels stale runs, preserves query_failed separately from not_found,
   * and never polls in background.
   */
  public static async discoverLocalCapabilityAsync(forceManual: boolean = false): Promise<AppDiscoveryReport | null> {
    if (
      !forceManual &&
      HarmonyAppVisibilityService.cachedReport !== null &&
      HarmonyAppVisibilityService.coordinator.canReuseFreshAutoResult(false)
    ) {
      return HarmonyAppVisibilityService.cachedReport;
    }

    const selfBundle: string = HarmonyAppVisibilityService.resolveSelfBundle();
    const httpsHandlerAvailable: boolean = HarmonyAppVisibilityService.safeCanOpenLink('https://example.com');
    const mailOk: boolean = HarmonyAppVisibilityService.safeCanOpenLink('mailto://');

    const outcome: VisibilityRefreshOutcome = await HarmonyAppVisibilityService.coordinator.refreshAsync(
      (link: string): boolean => bundleManager.canOpenLink(link),
      {
        batchSize: 8,
        forceManual: forceManual,
        yieldBetweenBatches: (): Promise<void> => new Promise<void>((resolve) => {
          setTimeout(resolve, 0);
        })
      }
    );
    if (outcome.cancelled || !outcome.completed) {
      return null;
    }
    if (outcome.deduplicated && HarmonyAppVisibilityService.cachedReport !== null) {
      return HarmonyAppVisibilityService.cachedReport;
    }
    const report: AppDiscoveryReport = HarmonyAppVisibilityService.buildReport(
      outcome.result,
      selfBundle,
      httpsHandlerAvailable,
      mailOk,
      false
    );
    HarmonyAppVisibilityService.cachedReport = report;
    return report;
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
