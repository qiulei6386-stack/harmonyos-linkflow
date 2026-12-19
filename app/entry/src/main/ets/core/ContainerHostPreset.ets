import { SplitTunnelMode } from '../common/ProbeModels';
import { VpnConfigRules } from '../common/VpnConfigRules';
import type { CanonicalSplitScope, RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { ProfileConfigManager } from './ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  BuiltSingBoxConfig,
  DnsPolicyConfig,
  ExtraOutboundProfileEntry,
  TunRuntimeConfig
} from './ProfileConfigManager';
import type {
  ServiceGroupsDocument,
  ServiceOutboundAssignment,
  SmartRoutingSelection
} from './SmartRoutingRules';

export type ContainerHostId = 'easyabroad' | 'droitong';

export type ContainerHostRoutingMode = 'host_all_to_node' | 'smart_by_service';

export type ContainerHostEvidenceKind = 'vendor_official' | 'authorized_device_verified';

export interface ContainerHostPresetDef {
  id: ContainerHostId;
  stableId: string;
  displayName: string;
  aliases: Array<string>;
  /**
   * Third-party public clue ONLY. NEVER treated as verified, installed, or written to
   * VpnConfig.trustedApplications without a valid ContainerHostAttestation!
   */
  thirdPartyClueBundleName: string;
  clueSourceZh: string;
  /** Always empty until officially verified or attested on an authorized HarmonyOS 7.0 device. */
  verifiedBundleName: string;
  /** Intentionally empty: zero guessed URL schemes. */
  probeSchemes: Array<string>;
  compatibilityNoteZh: string;
  separateAdapterNoteZh: string;
}

export interface ContainerHostAttestation {
  hostId: ContainerHostId;
  evidenceKind: ContainerHostEvidenceKind;
  bundleName: string;
  verifiedDate: string;
  platformVersion: string;
  compatibilityNoteZh: string;
  expiresAtMs: number;
}

export interface VendorManifestEntry {
  hostId: ContainerHostId;
  displayName: string;
  bundleName: string;
  evidenceSourceZh: string;
}

export interface VendorManifestQueryResult {
  available: boolean;
  items: Array<VendorManifestEntry>;
  reasonZh: string;
}

/**
 * Reserved adapter for future vendor-authorized container manifest queries.
 * No public HarmonyOS interface currently exposes internal compatibility-container app lists,
 * so the default implementation explicitly reports unavailable without fabricating entries.
 */
export interface VendorAuthorizedManifestAdapter {
  queryAuthorizedManifest(hostId: ContainerHostId): VendorManifestQueryResult;
}

export class UnavailableVendorManifestAdapter implements VendorAuthorizedManifestAdapter {
  public queryAuthorizedManifest(hostId: ContainerHostId): VendorManifestQueryResult {
    const label: string = hostId === 'easyabroad' ? '出境易' : '卓易通';
    return {
      available: false,
      items: [],
      reasonZh: `当前没有厂商公开授权的「${label}」内部应用清单查询方式，LinkFlow 不读取也不猜测内部已安装清单。`
    };
  }
}

export interface ContainerHostSessionReceipt {
  sessionActive: boolean;
  mode: SplitTunnelMode;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  routingPolicy: RoutingFallbackPolicy;
  sessionGeneration: number;
}

export interface ContainerHostPlanRequest {
  hostId: ContainerHostId;
  routingMode: ContainerHostRoutingMode;
  priorScope: CanonicalSplitScope;
  /** Current candidate apps when caller attempts to configure host-only mode (used to reject mixed lists). */
  requestedTrustedBundles: Array<string>;
  userConfirmedHostScope: boolean;
  attestation: ContainerHostAttestation | null;
  nowMs: number;
  profile: AuthorizedOutboundProfile | null;
  dnsPolicy: DnsPolicyConfig;
  tunConfig: TunRuntimeConfig;
  smartRoutingEnabledServiceIds: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  serviceOutboundAssignments: Array<ServiceOutboundAssignment>;
  serviceGroups?: ServiceGroupsDocument;
  extraOutbounds?: Array<ExtraOutboundProfileEntry>;
}

export interface ContainerHostGapDisclosure {
  dnsHandledByTunnel: boolean;
  tcpHandledByTunnel: boolean;
  udpHandledByTunnel: boolean;
  ipv6HandledByTunnel: boolean;
  ipv6GapWarningZh: string;
  lanBypassPreserved: boolean;
  noDirectFallbackOnNodeFailure: boolean;
  subAppIdentityCaveatZh: string;
}

export interface ContainerHostPlanResult {
  ok: boolean;
  errorCode: string;
  errorMessageZh: string;
  requiresConfirmation: boolean;
  canWriteVpnConfig: boolean;
  targetScope: CanonicalSplitScope;
  confirmationTitleZh: string;
  confirmationWarningLines: Array<string>;
  gapDisclosure: ContainerHostGapDisclosure;
  compiledConfig: BuiltSingBoxConfig | null;
  unavailableReasonZh: string;
}

export interface ContainerTransitionCheckResult {
  rollbackRequired: boolean;
  errorCode: string;
  reasonZh: string;
  activeScope: CanonicalSplitScope;
}

export type ContainerStageState =
  | 'configured'
  | 'entry_reachable'
  | 'not_found'
  | 'query_failed'
  | 'no_probe'
  | 'confirmed'
  | 'not_confirmed'
  | 'manageable'
  | 'not_manageable'
  | 'dispatched'
  | 'not_dispatched'
  | 'service_hit'
  | 'service_not_observed'
  | 'response_ok'
  | 'response_not_observed';

export interface ContainerStageChip {
  key: string;
  labelZh: string;
  valueZh: string;
  state: ContainerStageState;
}

export interface ContainerSixStageStatus {
  connected: boolean;
  /** When disconnected, contains ONLY a single「已配置」chip so stale/offline state never implies active routing. */
  summaryBadgeZh: string;
  chips: Array<ContainerStageChip>;
}

export interface ContainerRecommendedServiceItem {
  serviceId: string;
  labelZh: string;
  aliasesZh: string;
  linkedStableId: string;
}

export const CONTAINER_HOST_PRESETS: Array<ContainerHostPresetDef> = [
  {
    id: 'easyabroad',
    stableId: 'cand_132_chujingyi',
    displayName: '出境易',
    aliases: ['出镜易', '出境易鸿蒙版', 'EasyAbroad', 'Easy Abroad', 'chujingyi', 'cjy'],
    thirdPartyClueBundleName: 'com.easy.hmos.abroad',
    clueSourceZh: '已收录，暂不能自动确认。com.easy.hmos.abroad 仅来自第三方候选资料；排除同名元服务、安卓包与桌面快捷方式，不会直接写入生效名单。',
    verifiedBundleName: '',
    probeSchemes: [],
    compatibilityNoteZh: '兼容平台宿主独立方案。获得可信核实并经主动确认后，可仅将出境易纳入 VPN；即使识别宿主，也不能推定全部子应用均走代理。',
    separateAdapterNoteZh: '搜索「出境易」或「出镜易」均指向同一入口；与「卓易通」独立适配，不混用标识。'
  },
  {
    id: 'droitong',
    stableId: 'cand_133_zhuoyitong',
    displayName: '卓易通',
    aliases: ['卓易通鸿蒙版', '卓易通应用市场', 'DroiTong', 'droitong', 'zhuoyitong', 'zyt', 'zhuoyi'],
    thirdPartyClueBundleName: 'com.droi.tong',
    clueSourceZh: '已收录，暂不能自动确认。华为公开系统图标文档已收录 com.droi.tong，但暂无可靠授权打开入口；排除同名元服务、安卓包与桌面快捷方式，未核实前不直接写入生效名单。',
    verifiedBundleName: '',
    probeSchemes: [],
    compatibilityNoteZh: '兼容平台宿主独立方案（与「出境易」共用同一“仅宿主”保护逻辑）。获得可信核实并经主动确认后，可仅将卓易通纳入 VPN；即使识别宿主，也不能推定全部子应用均走代理。',
    separateAdapterNoteZh: '「卓易通」与「出境易」独立适配，不混用标识。'
  }
];

export const CONTAINER_RECOMMENDED_SERVICES: Array<ContainerRecommendedServiceItem> = [
  { serviceId: 'google_translate', labelZh: 'Google 翻译', aliasesZh: '谷歌翻译 / Translate', linkedStableId: 'cand_080_googletranslate' },
  { serviceId: 'google_photos', labelZh: 'Google 相册', aliasesZh: '谷歌相册 / Photos', linkedStableId: 'cand_079_googlephotos' },
  { serviceId: 'google_search', labelZh: 'Google 搜索', aliasesZh: '谷歌搜索 / Search', linkedStableId: 'cand_076_google' },
  { serviceId: 'google_maps', labelZh: 'Google 地图', aliasesZh: '谷歌地图 / Maps', linkedStableId: 'cand_085_googleditu' },
  { serviceId: 'google_youtube', labelZh: 'YouTube', aliasesZh: '油管 / 视频', linkedStableId: 'cand_027_youtube' },
  { serviceId: 'whatsapp_core', labelZh: 'WhatsApp', aliasesZh: 'WA / 瓦萨普', linkedStableId: 'cand_007_whatsapp' },
  { serviceId: 'facebook_core', labelZh: 'Facebook', aliasesZh: 'FB / 脸书 / 臉書', linkedStableId: 'cand_016_facebook' },
  { serviceId: 'x_core', labelZh: 'X（原 Twitter）', aliasesZh: '推特 / Twitter', linkedStableId: 'cand_017_x' }
];

export const ERR_CONTAINER_IDENTITY_UNVERIFIED: string = 'ERR_CONTAINER_IDENTITY_UNVERIFIED';
export const ERR_CONTAINER_IDENTITY_EXPIRED: string = 'ERR_CONTAINER_IDENTITY_EXPIRED';
export const ERR_HOST_ONLY_MIXED_LIST_FORBIDDEN: string = 'ERR_HOST_ONLY_MIXED_LIST_FORBIDDEN';
export const ERR_CONTAINER_EMPTY_SCOPE: string = 'ERR_CONTAINER_EMPTY_SCOPE';
export const ERR_CONTAINER_CONFIRMATION_REQUIRED: string = 'ERR_CONTAINER_CONFIRMATION_REQUIRED';
export const ERR_CONTAINER_RECEIPT_MISMATCH: string = 'ERR_CONTAINER_RECEIPT_MISMATCH';
export const ERR_CONTAINER_CANCELLED: string = 'ERR_CONTAINER_CANCELLED';
export const ERR_CONTAINER_APPLY_FAILED: string = 'ERR_CONTAINER_APPLY_FAILED';

export interface AttestationCheckResult {
  usable: boolean;
  errorCode: string;
  reasonZh: string;
}

export interface ContainerTransitionOutcome {
  cancelled: boolean;
  applyFailed: boolean;
  identityExpired: boolean;
  receipt: ContainerHostSessionReceipt | null;
}

export interface ContainerSixStageInput {
  connected: boolean;
  entryStatus: 'entry_reachable' | 'not_found' | 'query_failed' | 'no_probe';
  userConfirmed: boolean;
  independentlyManageable: boolean;
  policyDispatched: boolean;
  serviceHitObserved: boolean;
  responseOkObserved: boolean;
}

export class ContainerHostPreset {
  public static getAllPresets(): Array<ContainerHostPresetDef> {
    const out: Array<ContainerHostPresetDef> = [];
    for (let i = 0; i < CONTAINER_HOST_PRESETS.length; i++) {
      const p: ContainerHostPresetDef = CONTAINER_HOST_PRESETS[i];
      out.push({
        id: p.id,
        stableId: p.stableId,
        displayName: p.displayName,
        aliases: p.aliases.slice(),
        thirdPartyClueBundleName: p.thirdPartyClueBundleName,
        clueSourceZh: p.clueSourceZh,
        verifiedBundleName: p.verifiedBundleName,
        probeSchemes: p.probeSchemes.slice(),
        compatibilityNoteZh: p.compatibilityNoteZh,
        separateAdapterNoteZh: p.separateAdapterNoteZh
      });
    }
    return out;
  }

  public static getPreset(hostId: ContainerHostId): ContainerHostPresetDef {
    for (let i = 0; i < CONTAINER_HOST_PRESETS.length; i++) {
      if (CONTAINER_HOST_PRESETS[i].id === hostId) {
        return CONTAINER_HOST_PRESETS[i];
      }
    }
    return CONTAINER_HOST_PRESETS[0];
  }

  public static findByStableId(stableId: string): ContainerHostPresetDef | null {
    for (let i = 0; i < CONTAINER_HOST_PRESETS.length; i++) {
      if (CONTAINER_HOST_PRESETS[i].stableId === stableId) {
        return CONTAINER_HOST_PRESETS[i];
      }
    }
    return null;
  }

  public static getRecommendedServices(): Array<ContainerRecommendedServiceItem> {
    return CONTAINER_RECOMMENDED_SERVICES.slice();
  }

  public static isAttestationUsable(
    hostId: ContainerHostId,
    attestation: ContainerHostAttestation | null,
    nowMs: number
  ): AttestationCheckResult {
    const preset: ContainerHostPresetDef = ContainerHostPreset.getPreset(hostId);
    if (attestation === null) {
      return {
        usable: false,
        errorCode: ERR_CONTAINER_IDENTITY_UNVERIFIED,
        reasonZh: `「${preset.displayName}」的身份目前仅有第三方资料线索，尚未获官方资料或授权真机核实，暂时不能写入生效名单。`
      };
    }
    if (attestation.hostId !== hostId) {
      return {
        usable: false,
        errorCode: ERR_CONTAINER_IDENTITY_UNVERIFIED,
        reasonZh: `核实记录不属于「${preset.displayName}」，已拒绝混用。`
      };
    }
    if (attestation.evidenceKind !== 'vendor_official' && attestation.evidenceKind !== 'authorized_device_verified') {
      return {
        usable: false,
        errorCode: ERR_CONTAINER_IDENTITY_UNVERIFIED,
        reasonZh: `「${preset.displayName}」缺少可信的官方或授权真机核实依据。`
      };
    }
    const cleanBundle: string = attestation.bundleName.trim();
    if (!VpnConfigRules.isValidBundleName(cleanBundle)) {
      return {
        usable: false,
        errorCode: ERR_CONTAINER_IDENTITY_UNVERIFIED,
        reasonZh: `「${preset.displayName}」的应用标识格式无效，已拒绝启用。`
      };
    }
    if (attestation.verifiedDate.trim().length === 0 || attestation.compatibilityNoteZh.trim().length === 0) {
      return {
        usable: false,
        errorCode: ERR_CONTAINER_IDENTITY_UNVERIFIED,
        reasonZh: `「${preset.displayName}」缺少核实日期或兼容性说明，暂不能独立管理。`
      };
    }
    if (attestation.expiresAtMs > 0 && nowMs > attestation.expiresAtMs) {
      return {
        usable: false,
        errorCode: ERR_CONTAINER_IDENTITY_EXPIRED,
        reasonZh: `「${preset.displayName}」的身份核实记录已过期，已保留原设置并拒绝写入生效名单。`
      };
    }
    return {
      usable: true,
      errorCode: '',
      reasonZh: ''
    };
  }

  public static buildGapDisclosure(
    hostDisplayName: string,
    routingMode: ContainerHostRoutingMode,
    tunConfig: TunRuntimeConfig
  ): ContainerHostGapDisclosure {
    const ipv6Enabled: boolean = tunConfig.acceptIpv6 === true;
    return {
      dnsHandledByTunnel: true,
      tcpHandledByTunnel: true,
      udpHandledByTunnel: true,
      ipv6HandledByTunnel: ipv6Enabled,
      ipv6GapWarningZh: ipv6Enabled
        ? '已开启 IPv6 隧道地址；仍需真机核验应用是否绕过隧道直接走系统 IPv6。'
        : '当前隧道配置未开启 IPv6，若内部应用优先走 IPv6，可能出现未进入节点的缺口，需后续授权真机复核。',
      lanBypassPreserved: true,
      noDirectFallbackOnNodeFailure: routingMode === 'host_all_to_node',
      subAppIdentityCaveatZh: `若「${hostDisplayName}」内的子应用使用其他独立应用身份运行，仅选容器宿主无法保证全部覆盖。`
    };
  }

  private static cloneScope(scope: CanonicalSplitScope): CanonicalSplitScope {
    return {
      mode: scope.mode,
      trustedApplications: scope.trustedApplications.slice(),
      blockedApplications: scope.blockedApplications.slice(),
      routingPolicy: scope.routingPolicy,
      enabledServiceIds: scope.enabledServiceIds.slice(),
      userProxyDomains: scope.userProxyDomains.slice(),
      userDirectDomains: scope.userDirectDomains.slice(),
      serviceNodeBindings: Array.isArray(scope.serviceNodeBindings) ? scope.serviceNodeBindings.slice() : []
    };
  }

  private static describePriorScopeZh(prior: CanonicalSplitScope): string {
    if (prior.mode === SplitTunnelMode.ALL_APPS) {
      return '原范围：手机上全部应用';
    }
    if (prior.mode === SplitTunnelMode.BYPASS_LIST) {
      return `原范围：除 ${prior.blockedApplications.length} 款排除项外的其他应用`;
    }
    return `原范围：仅所选 ${prior.trustedApplications.length} 款应用`;
  }

  /**
   * Evaluates and (when a profile is provided) compiles a "仅出境易/卓易通走代理" plan.
   *
   * Safety invariants:
   * - Unverified clue-only hosts NEVER write to VpnConfig (`canWriteVpnConfig = false`),
   *   yet still return complete mode/confirmation/gap preview and (optionally) simulated compiled config
   *   for offline validation without unlocking production activation.
   * - `host_all_to_node` STRICTLY rejects mixed lists (e.g. [host, browser]) so browser traffic is never
   *   silently forced to global proxy without reliable per-app attribution.
   * - Node failure in `host_all_to_node` sets `route.final = 'proxy'` and `dns.final = 'dns-remote'`
   *   with zero CN/direct fallback.
   * - Always preserves `priorScope` on rejection or missing confirmation (NEVER degrades to ALL_APPS).
   */
  public static evaluateContainerHostPlan(req: ContainerHostPlanRequest): ContainerHostPlanResult {
    const preset: ContainerHostPresetDef = ContainerHostPreset.getPreset(req.hostId);
    const priorClone: CanonicalSplitScope = ContainerHostPreset.cloneScope(req.priorScope);
    const gap: ContainerHostGapDisclosure = ContainerHostPreset.buildGapDisclosure(
      preset.displayName,
      req.routingMode,
      req.tunConfig
    );

    const routingPolicy: RoutingFallbackPolicy = req.routingMode === 'host_all_to_node'
      ? 'global_proxy'
      : 'overseas_proxy';

    const warningLines: Array<string> = [
      ContainerHostPreset.describePriorScopeZh(priorClone),
      `改后目标范围：仅「${preset.displayName}」（其他普通应用保持不受影响）`,
      `影响提示：「${preset.displayName}」自身及同身份内部应用都可能受影响。`,
      gap.subAppIdentityCaveatZh,
      gap.ipv6GapWarningZh,
      req.routingMode === 'host_all_to_node'
        ? '节点模式：全部走所选节点（含未知公网目标；仅保留必要局域网直连；节点故障时不自动改为直连）。'
        : '节点模式：按服务智能分流（国内优先直连，可为翻译、相册、搜索等分别指定不同节点）。'
    ];

    const normalizedRequested: Array<string> = VpnConfigRules.normalizeBundleList(req.requestedTrustedBundles);
    const attCheck = ContainerHostPreset.isAttestationUsable(req.hostId, req.attestation, req.nowMs);

    // Reject empty or mixed lists explicitly when caller supplied an explicit trusted list for host_all_to_node
    if (req.routingMode === 'host_all_to_node' && normalizedRequested.length > 0) {
      const expectedBundle: string = attCheck.usable && req.attestation !== null
        ? req.attestation.bundleName.trim()
        : '';
      if (normalizedRequested.length > 1 || (expectedBundle.length > 0 && normalizedRequested[0] !== expectedBundle)) {
        return {
          ok: false,
          errorCode: ERR_HOST_ONLY_MIXED_LIST_FORBIDDEN,
          errorMessageZh: '「全部走所选节点」只允许在单一已核实容器范围内生效，禁止同时混入浏览器或其他应用。已保留原设置。',
          requiresConfirmation: false,
          canWriteVpnConfig: false,
          targetScope: priorClone,
          confirmationTitleZh: `无法启用仅「${preset.displayName}」全部代理`,
          confirmationWarningLines: warningLines,
          gapDisclosure: gap,
          compiledConfig: null,
          unavailableReasonZh: '当前存在混合应用列表，无法安全区分流量来源。'
        };
      }
    }

    // Build compiled config preview so even while unverified, config compilation is offline-verifiable
    let compiled: BuiltSingBoxConfig | null = null;
    if (req.profile !== null) {
      const smartSel: SmartRoutingSelection = {
        routingPolicy: routingPolicy,
        enabledServiceIds: req.routingMode === 'host_all_to_node' ? [] : req.smartRoutingEnabledServiceIds.slice(),
        userDirectDomains: req.userDirectDomains.slice(),
        userProxyDomains: req.routingMode === 'host_all_to_node' ? [] : req.userProxyDomains.slice(),
        enableIpv6Rules: req.tunConfig.acceptIpv6 === true,
        activeRuleSetDir: '',
        serviceOutboundAssignments: req.routingMode === 'host_all_to_node'
          ? []
          : req.serviceOutboundAssignments.slice()
      };
      const tunCopy: TunRuntimeConfig = {
        tunAddressCidr: req.tunConfig.tunAddressCidr,
        mtu: req.tunConfig.mtu,
        stack: req.tunConfig.stack,
        splitMode: SplitTunnelMode.ALLOW_LIST,
        splitBundleNames: attCheck.usable && req.attestation !== null ? [req.attestation.bundleName.trim()] : [],
        acceptIpv6: req.tunConfig.acceptIpv6,
        tunIpv6AddressCidr: req.tunConfig.tunIpv6AddressCidr
      };
      compiled = ProfileConfigManager.buildSingBoxConfig(
        req.profile,
        req.dnsPolicy,
        tunCopy,
        smartSel,
        req.serviceGroups,
        '',
        '',
        req.extraOutbounds ?? []
      );
    }

    // Identity verification gate: third-party clue NEVER unlocks VpnConfig write!
    if (!attCheck.usable || req.attestation === null) {
      return {
        ok: false,
        errorCode: attCheck.errorCode,
        errorMessageZh: attCheck.reasonZh,
        requiresConfirmation: false,
        canWriteVpnConfig: false,
        targetScope: priorClone,
        confirmationTitleZh: `「${preset.displayName}」暂未获可信身份核实`,
        confirmationWarningLines: warningLines,
        gapDisclosure: gap,
        compiledConfig: compiled,
        unavailableReasonZh: `${preset.clueSourceZh} 当前已保留原范围与原节点，不会退回全设备。`
      };
    }

    const verifiedBundle: string = req.attestation.bundleName.trim();
    if (verifiedBundle.length === 0) {
      return {
        ok: false,
        errorCode: ERR_CONTAINER_EMPTY_SCOPE,
        errorMessageZh: `「${preset.displayName}」目标名单为空，已保留原设置。`,
        requiresConfirmation: false,
        canWriteVpnConfig: false,
        targetScope: priorClone,
        confirmationTitleZh: `目标范围为空`,
        confirmationWarningLines: warningLines,
        gapDisclosure: gap,
        compiledConfig: compiled,
        unavailableReasonZh: '目标应用名单为空，拒绝启用。'
      };
    }

    const nextScope: CanonicalSplitScope = {
      mode: SplitTunnelMode.ALLOW_LIST,
      trustedApplications: [verifiedBundle],
      blockedApplications: [],
      routingPolicy: routingPolicy,
      enabledServiceIds: req.routingMode === 'host_all_to_node' ? [] : req.smartRoutingEnabledServiceIds.slice(),
      userProxyDomains: req.routingMode === 'host_all_to_node' ? [] : req.userProxyDomains.slice(),
      userDirectDomains: req.userDirectDomains.slice(),
      serviceNodeBindings: req.routingMode === 'host_all_to_node'
        ? []
        : priorClone.serviceNodeBindings !== undefined
          ? priorClone.serviceNodeBindings.slice()
          : []
    };

    if (!req.userConfirmedHostScope) {
      return {
        ok: false,
        errorCode: ERR_CONTAINER_CONFIRMATION_REQUIRED,
        errorMessageZh: `切换到仅「${preset.displayName}」前，请先阅读影响范围并主动确认。`,
        requiresConfirmation: true,
        canWriteVpnConfig: false,
        targetScope: priorClone,
        confirmationTitleZh: `确认切换到仅「${preset.displayName}」走代理`,
        confirmationWarningLines: warningLines,
        gapDisclosure: gap,
        compiledConfig: compiled,
        unavailableReasonZh: ''
      };
    }

    if (compiled !== null && !compiled.valid) {
      return {
        ok: false,
        errorCode: ERR_CONTAINER_APPLY_FAILED,
        errorMessageZh: `配置校验未通过：${compiled.validation.errors.join('；')}。已保留原设置。`,
        requiresConfirmation: false,
        canWriteVpnConfig: false,
        targetScope: priorClone,
        confirmationTitleZh: '配置校验失败',
        confirmationWarningLines: warningLines,
        gapDisclosure: gap,
        compiledConfig: compiled,
        unavailableReasonZh: '配置无效，拒绝下发。'
      };
    }

    return {
      ok: true,
      errorCode: '',
      errorMessageZh: '',
      requiresConfirmation: false,
      canWriteVpnConfig: true,
      targetScope: nextScope,
      confirmationTitleZh: `已准备仅「${preset.displayName}」方案`,
      confirmationWarningLines: warningLines,
      gapDisclosure: gap,
      compiledConfig: compiled,
      unavailableReasonZh: ''
    };
  }

  /**
   * Verifies applied session outcome or rolls back to the EXACT prior scope, node bindings,
   * and exceptions. NEVER falls back to ALL_APPS.
   */
  public static evaluateTransitionOrRollback(
    priorScope: CanonicalSplitScope,
    expectedScope: CanonicalSplitScope,
    outcome: ContainerTransitionOutcome
  ): ContainerTransitionCheckResult {
    const safePrior: CanonicalSplitScope = ContainerHostPreset.cloneScope(priorScope);
    if (outcome.cancelled) {
      return {
        rollbackRequired: true,
        errorCode: ERR_CONTAINER_CANCELLED,
        reasonZh: '已取消切换，保留原范围、节点与单独设置。',
        activeScope: safePrior
      };
    }
    if (outcome.identityExpired) {
      return {
        rollbackRequired: true,
        errorCode: ERR_CONTAINER_IDENTITY_EXPIRED,
        reasonZh: '宿主身份核实记录已过期，已恢复原范围、节点与单独设置。',
        activeScope: safePrior
      };
    }
    if (outcome.applyFailed) {
      return {
        rollbackRequired: true,
        errorCode: ERR_CONTAINER_APPLY_FAILED,
        reasonZh: '切换失败，已恢复原范围、节点与单独设置，不会转为全设备。',
        activeScope: safePrior
      };
    }
    if (expectedScope.mode === SplitTunnelMode.ALLOW_LIST && expectedScope.trustedApplications.length === 0) {
      return {
        rollbackRequired: true,
        errorCode: ERR_CONTAINER_EMPTY_SCOPE,
        reasonZh: '目标名单为空，已恢复原范围、节点与单独设置。',
        activeScope: safePrior
      };
    }
    if (outcome.receipt === null || !outcome.receipt.sessionActive) {
      return {
        rollbackRequired: true,
        errorCode: ERR_CONTAINER_RECEIPT_MISMATCH,
        reasonZh: '未收到当前连接会话的生效确认，已保留原设置。',
        activeScope: safePrior
      };
    }
    const recTrusted: Array<string> = VpnConfigRules.normalizeBundleList(outcome.receipt.trustedApplications);
    const expTrusted: Array<string> = VpnConfigRules.normalizeBundleList(expectedScope.trustedApplications);
    const recBlocked: Array<string> = VpnConfigRules.normalizeBundleList(outcome.receipt.blockedApplications);
    const expBlocked: Array<string> = VpnConfigRules.normalizeBundleList(expectedScope.blockedApplications);
    const sameLists: boolean = recTrusted.join(',') === expTrusted.join(',') && recBlocked.join(',') === expBlocked.join(',');
    if (
      outcome.receipt.mode !== expectedScope.mode ||
      outcome.receipt.routingPolicy !== expectedScope.routingPolicy ||
      !sameLists
    ) {
      return {
        rollbackRequired: true,
        errorCode: ERR_CONTAINER_RECEIPT_MISMATCH,
        reasonZh: '实际生效记录与目标设置不一致，已恢复原范围、节点与单独设置。',
        activeScope: safePrior
      };
    }
    return {
      rollbackRequired: false,
      errorCode: '',
      reasonZh: '',
      activeScope: ContainerHostPreset.cloneScope(expectedScope)
    };
  }

  /**
   * Builds the 6 strictly separated statuses for a compatibility container preset:
   * 入口 / 用户确认 / 可独立管理 / 策略下发 / 实际服务命中 / 响应.
   * When disconnected, returns ONLY「已配置」so offline state is never confused with live routing.
   */
  public static buildContainerSixStageStatus(input: ContainerSixStageInput): ContainerSixStageStatus {
    if (!input.connected) {
      return {
        connected: false,
        summaryBadgeZh: '已配置',
        chips: [
          {
            key: 'configured',
            labelZh: '状态',
            valueZh: '已配置',
            state: 'configured'
          }
        ]
      };
    }

    let entryValueZh: string = '暂不可自动检测';
    if (input.entryStatus === 'entry_reachable') {
      entryValueZh = '入口可达';
    } else if (input.entryStatus === 'not_found') {
      entryValueZh = '未发现';
    } else if (input.entryStatus === 'query_failed') {
      entryValueZh = '查询失败';
    }

    const chips: Array<ContainerStageChip> = [
      { key: 'entry', labelZh: '入口', valueZh: entryValueZh, state: input.entryStatus },
      {
        key: 'confirmed',
        labelZh: '用户确认',
        valueZh: input.userConfirmed ? '已确认' : '未确认',
        state: input.userConfirmed ? 'confirmed' : 'not_confirmed'
      },
      {
        key: 'manageable',
        labelZh: '可独立管理',
        valueZh: input.independentlyManageable ? '可独立管理' : '暂不可用',
        state: input.independentlyManageable ? 'manageable' : 'not_manageable'
      },
      {
        key: 'dispatched',
        labelZh: '策略下发',
        valueZh: input.policyDispatched ? '已下发' : '未下发',
        state: input.policyDispatched ? 'dispatched' : 'not_dispatched'
      },
      {
        key: 'service_hit',
        labelZh: '服务命中',
        valueZh: input.serviceHitObserved ? '已观测命中' : '待观测',
        state: input.serviceHitObserved ? 'service_hit' : 'service_not_observed'
      },
      {
        key: 'response',
        labelZh: '实际响应',
        valueZh: input.responseOkObserved ? '响应正常' : '待核验',
        state: input.responseOkObserved ? 'response_ok' : 'response_not_observed'
      }
    ];

    let summary: string = '已配置';
    if (input.responseOkObserved && input.policyDispatched && input.independentlyManageable) {
      summary = '响应正常（请勿仅凭域名推断具体应用）';
    } else if (input.policyDispatched && input.independentlyManageable) {
      summary = '策略已下发 · 服务待观测';
    } else if (!input.independentlyManageable) {
      summary = '身份待核实 · 未独立下发';
    } else {
      summary = '待确认或下发';
    }

    return {
      connected: true,
      summaryBadgeZh: summary,
      chips: chips
    };
  }
}
