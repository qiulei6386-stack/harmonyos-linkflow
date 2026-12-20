import { SplitTunnelMode } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import { SplitScopeFingerprint } from '../common/SplitScopeFingerprint';
import { VpnConfigRules } from '../common/VpnConfigRules';
import {
  BUILTIN_LAN_DOMAIN_SUFFIXES,
  FALLBACK_CORE_CN_CIDRS,
  FALLBACK_CORE_CN_SUFFIXES,
  SmartRoutingRules
} from './SmartRoutingRules';
import type {
  CompiledServiceRuleBucket,
  CompiledServiceRulePlan,
  ResolvedOutboundTags,
  ServiceGroupsDocument,
  ServiceOutboundAssignment,
  SmartRoutingSelection
} from './SmartRoutingRules';

export type AuthorizedProxyProtocol =
  | 'trojan'
  | 'vless'
  | 'vmess'
  | 'shadowsocks'
  | 'hysteria2'
  | 'tuic'
  | 'anytls';

export type PowerProfileMode = 'normal' | 'power_save' | 'screen_off';

/** Same IPv6 address the VPN extension gives the system VpnConfig when IPv6 is accepted. */
export const IPV6_TUN_ADDRESS_CIDR: string = 'fd88:1088::2/126';

/**
 * IPv4/IPv6 coverage of one connection, fixed when it starts (auto-recovery keeps it).
 * - IPv4 only: the tunnel DNS filters AAAA responses for app queries. Literal addresses and
 *   app-specific encrypted DNS remain outside this guard.
 * - Dual stack: IPv6 TUN address and ::/0 route, A and AAAA answered, IPv6 rule entries used.
 */
export interface Ipv6SessionPlan {
  acceptIpv6: boolean;
  enableIpv6Rules: boolean;
  dropTunnelAaaa: boolean;
  tunIpv6AddressCidr: string;
}

export type ProxyTransportType = 'tcp' | 'ws' | 'grpc' | 'httpupgrade' | 'http';

export interface TransportProfile {
  type: ProxyTransportType;
  path: string;
  host: string;
  serviceName: string;
  maxEarlyData?: number;
  earlyDataHeaderName?: string;
}

export interface Hysteria2Options {
  obfsType: string;
  obfsPassword: string;
  upMbps?: number;
  downMbps?: number;
}

export interface TuicOptions {
  password: string;
  congestionControl: string;
  udpRelayMode: string;
  zeroRttHandshake?: boolean;
}

export interface ShadowsocksPluginOptions {
  plugin: string;
  pluginOpts: string;
}

export interface RealityProfile {
  publicKey: string;
  shortId: string;
  fingerprint: string;
  flow: string;
}

export interface AuthorizedOutboundProfile {
  profileId: string;
  label: string;
  protocol: AuthorizedProxyProtocol;
  server: string;
  serverPort: number;
  credential: string;
  tlsEnabled: boolean;
  serverName: string;
  cipherMethod: string;
  alterId: number;
  reality?: RealityProfile;
  transport?: TransportProfile;
  alpn?: Array<string>;
  utlsFingerprint?: string;
  tlsInsecure?: boolean;
  flow?: string;
  hysteria2?: Hysteria2Options;
  tuic?: TuicOptions;
  ssPlugin?: ShadowsocksPluginOptions;
}

export interface DnsPolicyConfig {
  bootstrapServerIp: string;
  remoteDnsServer: string;
  remoteDnsType: 'tls' | 'https' | 'udp';
  bypassPrivateCidrs: boolean;
  /** Optional domestic direct DNS server IP for CN/LAN split DNS (defaults to bootstrapServerIp). */
  directDnsServerIp?: string;
}

export interface TunRuntimeConfig {
  tunAddressCidr: string;
  mtu: number;
  stack: 'gvisor' | 'system' | 'mixed';
  splitMode: SplitTunnelMode;
  splitBundleNames: Array<string>;
  acceptIpv6?: boolean;
  tunIpv6AddressCidr?: string;
}

export interface ConfigValidationResult {
  valid: boolean;
  errors: Array<string>;
  warnings: Array<string>;
}

export interface BuiltSingBoxConfig {
  valid: boolean;
  isDryRunOnly: boolean;
  configJson: string;
  sanitizedSummary: string;
  validation: ConfigValidationResult;
}

export interface ExtraOutboundProfileEntry {
  profileId: string;
  outboundTag: string;
  dnsServerTag: string;
  profile: AuthorizedOutboundProfile;
}

export interface ClashCompiledLeafOutbound {
  profileId: string;
  outboundTag: string;
  profile: AuthorizedOutboundProfile;
}

export interface ClashCompiledGroupOutbound {
  tag: string;
  type: 'selector' | 'urltest';
  outbounds: Array<string>;
  defaultTag?: string;
  url?: string;
  interval?: string;
  tolerance?: number;
}

export interface ClashCompiledGroupPlan {
  rootGroupId: string;
  rootGroupName: string;
  rootGroupType: 'select' | 'url-test';
  leafOutbounds: Array<ClashCompiledLeafOutbound>;
  groupOutbounds: Array<ClashCompiledGroupOutbound>;
}

export interface SingBoxLogConfig {
  disabled?: boolean;
  level: string;
  timestamp: boolean;
}

export interface SingBoxCertificateConfig {
  store: string;
}

export interface SingBoxDnsServerConfig {
  tag: string;
  type: string;
  server: string;
  detour?: string;
  domain_resolver?: string;
}

export interface SingBoxDnsRuleConfig {
  inbound?: Array<string>;
  query_type?: Array<string>;
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  rule_set?: Array<string>;
  match_response?: boolean;
  action: string;
  server?: string;
  rcode?: string;
}

export interface SingBoxDnsConfig {
  servers: Array<SingBoxDnsServerConfig>;
  rules?: Array<SingBoxDnsRuleConfig>;
  final: string;
  strategy?: 'ipv4_only' | 'prefer_ipv4' | 'prefer_ipv6' | 'ipv6_only';
}

export interface SingBoxTunInboundConfig {
  type: string;
  tag: string;
  address: Array<string>;
  mtu: number;
  auto_route: boolean;
  strict_route?: boolean;
  stack: string;
}

export interface SingBoxUTLSConfig {
  enabled: boolean;
  fingerprint: string;
}

export interface SingBoxRealityConfig {
  enabled: boolean;
  public_key: string;
  short_id: string;
}

export interface SingBoxTlsConfig {
  enabled: boolean;
  server_name: string;
  insecure?: boolean;
  alpn?: Array<string>;
  utls?: SingBoxUTLSConfig;
  reality?: SingBoxRealityConfig;
}

export interface SingBoxWsHeaders {
  Host?: string;
}

export interface SingBoxTransportConfig {
  type: string;
  path?: string;
  host?: string | Array<string>;
  headers?: SingBoxWsHeaders;
  service_name?: string;
  max_early_data?: number;
  early_data_header_name?: string;
}

export interface SingBoxHysteria2ObfsConfig {
  type: string;
  password: string;
}

export interface SingBoxOutboundConfig {
  type: string;
  tag: string;
  server?: string;
  server_port?: number;
  password?: string;
  uuid?: string;
  flow?: string;
  security?: string;
  alter_id?: number;
  method?: string;
  plugin?: string;
  plugin_opts?: string;
  congestion_control?: string;
  udp_relay_mode?: string;
  zero_rtt_handshake?: boolean;
  up_mbps?: number;
  down_mbps?: number;
  obfs?: SingBoxHysteria2ObfsConfig;
  transport?: SingBoxTransportConfig;
  tls?: SingBoxTlsConfig;
  outbounds?: Array<string>;
  default?: string;
  url?: string;
  interval?: string;
  tolerance?: number;
  interrupt_exist_connections?: boolean;
}

export interface SingBoxHeadlessRuleEntry {
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  ip_cidr?: Array<string>;
}

export interface SingBoxRuleSetConfig {
  type: 'inline' | 'local';
  tag: string;
  format?: 'source' | 'binary';
  path?: string;
  rules?: Array<SingBoxHeadlessRuleEntry>;
}

export interface SingBoxRouteRuleConfig {
  protocol?: string;
  action?: string;
  ip_is_private?: boolean;
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  ip_cidr?: Array<string>;
  rule_set?: Array<string>;
  outbound?: string;
}

export interface SingBoxRouteConfig {
  auto_detect_interface: boolean;
  default_domain_resolver: string;
  final: string;
  rules: Array<SingBoxRouteRuleConfig>;
  rule_set?: Array<SingBoxRuleSetConfig>;
}

export interface SingBoxClashApiConfig {
  external_controller?: string;
}

export interface SingBoxExperimentalConfig {
  clash_api?: SingBoxClashApiConfig;
}

export interface SingBoxDocumentConfig {
  log?: SingBoxLogConfig;
  certificate?: SingBoxCertificateConfig;
  dns?: SingBoxDnsConfig;
  inbounds?: Array<SingBoxTunInboundConfig>;
  outbounds?: Array<SingBoxOutboundConfig>;
  route?: SingBoxRouteConfig;
  experimental?: SingBoxExperimentalConfig;
}

export class ProfileConfigManager {
  /** IPv4 only unless the user explicitly turned the IPv6 tunnel on. */
  public static planIpv6Session(optIn: boolean): Ipv6SessionPlan {
    if (optIn === true) {
      return { acceptIpv6: true, enableIpv6Rules: true, dropTunnelAaaa: false, tunIpv6AddressCidr: IPV6_TUN_ADDRESS_CIDR };
    }
    return { acceptIpv6: false, enableIpv6Rules: false, dropTunnelAaaa: true, tunIpv6AddressCidr: '' };
  }

  public static createEmptyTemplateProfile(): AuthorizedOutboundProfile {
    return {
      profileId: 'user_profile_default',
      label: '未配置用户授权节点',
      protocol: 'trojan',
      server: '',
      serverPort: 443,
      credential: '',
      tlsEnabled: true,
      serverName: '',
      cipherMethod: 'aes-128-gcm',
      alterId: 0
    };
  }

  public static createDefaultDnsPolicy(): DnsPolicyConfig {
    return {
      bootstrapServerIp: '223.5.5.5',
      remoteDnsServer: '8.8.8.8',
      remoteDnsType: 'tls',
      bypassPrivateCidrs: true
    };
  }

  public static createDefaultTunRuntimeConfig(): TunRuntimeConfig {
    return {
      tunAddressCidr: '10.88.0.2/24',
      mtu: 1400,
      stack: 'gvisor',
      splitMode: SplitTunnelMode.ALL_APPS,
      splitBundleNames: []
    };
  }

  public static isProfileConfigured(profile: AuthorizedOutboundProfile): boolean {
    return profile.server.trim().length > 0 &&
      profile.credential.trim().length > 0 &&
      Number.isInteger(profile.serverPort) &&
      profile.serverPort >= 1 &&
      profile.serverPort <= 65535;
  }

  public static readonly VALID_UTLS_FINGERPRINTS: ReadonlyArray<string> = [
    'chrome', 'firefox', 'edge', 'safari', '360', 'qq', 'ios', 'android',
    'random', 'randomized', 'chrome_psk', 'chrome_psk_shuffle',
    'chrome_padding_psk_shuffle', 'chrome_pq', 'chrome_pq_psk'
  ];

  private static isUuid(val: string): boolean {
    return /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(val.trim());
  }

  private static isLoopbackHost(host: string): boolean {
    const lower: string = host.trim().toLowerCase();
    return lower === 'localhost' || lower === '127.0.0.1' || lower === '0.0.0.0' || lower === '::1';
  }

  // Mirror sing-shadowsocks2's input format without storing or logging decoded credentials.
  private static isValidSs2022Credential(method: string, credential: string): boolean {
    const shortForm: boolean = method === '2022-blake3-aes-128-gcm';
    const singleOnly: boolean = method === '2022-blake3-chacha20-poly1305';
    if (!shortForm && !singleOnly && method !== '2022-blake3-aes-256-gcm') {
      return false;
    }
    const parts: Array<string> = credential.split(':');
    if (singleOnly && parts.length !== 1) {
      return false;
    }
    for (let i = 0; i < parts.length; i++) {
      // Standard padded Base64 for 16 or 32 bytes. No UTF-8 conversion for binary input.
      const part: string = parts[i].replace(/[\r\n]/g, '');
      if (shortForm ? !/^[A-Za-z0-9+/]{22}==$/.test(part) : !/^[A-Za-z0-9+/]{43}=$/.test(part)) {
        return false;
      }
    }
    return true;
  }

  public static validateProfile(profile: AuthorizedOutboundProfile): ConfigValidationResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    const server: string = profile.server.trim();

    if (server.length === 0) {
      errors.push('服务器地址不能为空（严禁在仓库或应用中预置默认节点）。');
    } else if (server.indexOf('://') >= 0 || /\s/.test(server)) {
      errors.push('服务器地址格式非法，仅填写域名或 IP，不要包含协议头或空格。');
    } else if (ProfileConfigManager.isLoopbackHost(server)) {
      errors.push('已跳过本机回环或占位提示节点（如 127.0.0.1 / 0.0.0.0）。');
    }

    if (!Number.isInteger(profile.serverPort) || profile.serverPort < 1 || profile.serverPort > 65535) {
      errors.push(`服务器端口超出 [1, 65535] 范围: ${profile.serverPort}`);
    }

    if (profile.credential.trim().length === 0) {
      errors.push('节点凭据（密码 / UUID）不能为空。');
    } else if (/^(vless|vmess|trojan|ss|hysteria2|hy2|tuic|anytls):\/\//i.test(profile.credential)) {
      errors.push('节点链接请粘贴到专用导入框。');
    }

    if (profile.protocol === 'vless' || profile.protocol === 'vmess' || profile.protocol === 'tuic') {
      if (profile.credential.trim().length > 0 && !ProfileConfigManager.isUuid(profile.credential)) {
        errors.push(`${profile.protocol.toUpperCase()} 需要完整的 UUID。`);
      }
    }

    const reality: RealityProfile | undefined = profile.reality;
    if (reality !== undefined) {
      if (profile.protocol !== 'vless' || !profile.tlsEnabled) {
        errors.push('REALITY 需要 VLESS 和 TLS。');
      }
      if (!ProfileConfigManager.isDomain(profile.serverName.trim()) || /^[0-9.]+$/.test(profile.serverName.trim())) {
        errors.push('请填写节点要求的 SNI 域名。');
      }
      if (!ProfileConfigManager.isDomain(server) && !/^[0-9a-f]*:[0-9a-f:]+$/i.test(server)) {
        errors.push('请检查 REALITY 服务器地址。');
      }
      if (!/^[A-Za-z0-9_-]{43}$/.test(reality.publicKey)) {
        errors.push('REALITY 公钥应为 43 位无填充 Base64URL。');
      }
      if (!/^([0-9a-f]{2}){0,8}$/i.test(reality.shortId)) {
        errors.push('Short ID 应为 0 至 16 位十六进制字符，长度须为偶数。');
      }
      if (reality.flow !== '' && reality.flow !== 'xtls-rprx-vision') {
        errors.push('仅支持 Vision 或空 Flow。');
      }
      if (ProfileConfigManager.VALID_UTLS_FINGERPRINTS.indexOf(reality.fingerprint) < 0) {
        errors.push('不支持此 uTLS 指纹，请检查节点设置。');
      }
    }

    if (profile.utlsFingerprint !== undefined && profile.utlsFingerprint.trim().length > 0) {
      const fpNorm: string = profile.utlsFingerprint.trim().toLowerCase();
      if (ProfileConfigManager.VALID_UTLS_FINGERPRINTS.indexOf(fpNorm) < 0) {
        warnings.push(`未识别的 uTLS 指纹（${fpNorm}），连接时将回退默认 TLS 握手。`);
      }
    }

    if (profile.transport !== undefined && profile.transport.type !== 'tcp') {
      const tType: ProxyTransportType = profile.transport.type;
      if (
        tType !== 'ws' &&
        tType !== 'grpc' &&
        tType !== 'httpupgrade' &&
        tType !== 'http'
      ) {
        errors.push(`不支持的传输层类型: ${tType}`);
      }
      if (profile.protocol !== 'vless' && profile.protocol !== 'vmess' && profile.protocol !== 'trojan') {
        errors.push(`${profile.protocol.toUpperCase()} 不支持 ${tType} 传输层。`);
      }
    }

    if (profile.protocol === 'shadowsocks') {
      const method: string = profile.cipherMethod.trim();
      if (method.length === 0) {
        errors.push('Shadowsocks 协议必须指定加密算法。');
      } else if (method.toLowerCase().startsWith('2022-') && profile.credential.trim().length > 0 &&
        !ProfileConfigManager.isValidSs2022Credential(method, profile.credential.trim())) {
        errors.push('Shadowsocks 2022 的算法与凭据格式或长度不匹配，请核对原始配置。');
      }
    }

    if (
      !profile.tlsEnabled &&
      (profile.protocol === 'trojan' || profile.protocol === 'hysteria2' || profile.protocol === 'tuic' || profile.protocol === 'anytls')
    ) {
      errors.push(`${profile.protocol} 必须启用 TLS 传输安全保护。`);
    }

    if (profile.tlsInsecure === true) {
      warnings.push('该节点已标记跳过 TLS 证书校验（allowInsecure / skip-cert-verify），请仅在确认可信时使用。');
    }

    return {
      valid: errors.length === 0,
      errors: errors,
      warnings: warnings
    };
  }

  private static isDomain(name: string): boolean {
    return name.length <= 253 &&
      /^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$/i.test(name);
  }

  // Parse a single user-entered VLESS REALITY URI in memory (TCP/raw & gRPC). Never retain URI, fragment, or unknown fields.
  public static parseRealityUri(input: string): AuthorizedOutboundProfile | null {
    const uri: string = input.trim().replace(/[\u200B\uFEFF]/g, '');
    if (
      !/^vless:\/\//i.test(uri) ||
      uri.length > 4096 ||
      /[\r\n]/.test(uri) ||
      /vless:\/\//i.test(uri.substring(8))
    ) {
      return null;
    }
    try {
      const body: string = uri.substring(8).split('#')[0];
      const sep: number = body.indexOf('?');
      if (sep < 0) {
        return null;
      }
      const authority: string = body.substring(0, sep).replace(/\/$/, '');
      const at: number = authority.indexOf('@');
      const colon: number = authority.lastIndexOf(':');
      const port: string = authority.substring(colon + 1);
      if (at <= 0 || colon <= at + 1 || !/^[0-9]{1,5}$/.test(port)) {
        return null;
      }
      const query: Map<string, string> = new Map<string, string>();
      const pairs: Array<string> = body.substring(sep + 1).split('&');
      for (let i: number = 0; i < pairs.length; i++) {
        const eq: number = pairs[i].indexOf('=');
        if (eq < 1) {
          continue;
        }
        const key: string = decodeURIComponent(pairs[i].substring(0, eq)).toLowerCase();
        if (query.has(key)) {
          return null;
        }
        query.set(key, decodeURIComponent(pairs[i].substring(eq + 1)));
      }
      const transport: string = (query.get('type') ?? 'tcp').toLowerCase();
      if (
        (query.get('security') ?? '').toLowerCase() !== 'reality' ||
        (transport !== 'tcp' && transport !== 'raw' && transport !== 'grpc') ||
        (query.get('encryption') ?? 'none') !== 'none' ||
        (query.get('headertype') ?? 'none') !== 'none' ||
        (query.get('pqv') ?? '') !== ''
      ) {
        return null;
      }
      const profile: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      profile.protocol = 'vless';
      profile.credential = decodeURIComponent(authority.substring(0, at));
      let server: string = authority.substring(at + 1, colon);
      if (server.startsWith('[') && server.endsWith(']')) {
        server = server.substring(1, server.length - 1);
      }
      profile.server = server;
      profile.serverPort = Number(port);
      profile.serverName = query.get('sni') ?? '';
      const reality: RealityProfile = {
        publicKey: (query.get('pbk') ?? '').replace(/=$/, ''),
        shortId: query.get('sid') ?? '',
        fingerprint: (query.get('fp') ?? 'chrome').toLowerCase(),
        flow: transport === 'grpc' ? '' : (query.get('flow') ?? '')
      };
      profile.reality = reality;
      if (transport === 'grpc') {
        profile.transport = {
          type: 'grpc',
          path: '',
          host: '',
          serviceName: (query.get('servicename') ?? query.get('path') ?? '').trim()
        };
      }
      return ProfileConfigManager.validateProfile(profile).valid ? profile : null;
    } catch (_err) {
      return null;
    }
  }

  public static validateDnsAndTun(
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig
  ): ConfigValidationResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];

    if (!VpnConfigRules.isValidIpv4Address(dnsPolicy.bootstrapServerIp)) {
      errors.push(`bootstrapServerIp 必须是纯 IPv4 地址以避免 DNS 依赖回环: ${dnsPolicy.bootstrapServerIp}`);
    }
    if (dnsPolicy.remoteDnsServer.trim().length === 0) {
      errors.push('remoteDnsServer 不能为空。');
    }
    if (!Number.isInteger(tunConfig.mtu) || tunConfig.mtu < 576 || tunConfig.mtu > 1500) {
      errors.push(`TUN MTU 必须在 [576, 1500] 范围内，当前: ${tunConfig.mtu}`);
    }
    if (tunConfig.tunAddressCidr.indexOf('/') < 0) {
      errors.push('tunAddressCidr 必须包含前缀长度，例如 10.88.0.2/24');
    }
    return {
      valid: errors.length === 0,
      errors: errors,
      warnings: warnings
    };
  }

  public static buildSingBoxConfig(
    profile: AuthorizedOutboundProfile,
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig,
    smartRouting?: SmartRoutingSelection,
    serviceGroups?: ServiceGroupsDocument,
    cnDomainsPath: string = '',
    cnIpPath: string = '',
    extraOutbounds: Array<ExtraOutboundProfileEntry> = [],
    clashGroupPlan?: ClashCompiledGroupPlan
  ): BuiltSingBoxConfig {
    const useClashGroups: boolean = clashGroupPlan !== undefined && clashGroupPlan !== null;
    const clashSkippedProfileVal: ConfigValidationResult = { valid: true, errors: [], warnings: [] };
    const pVal: ConfigValidationResult = useClashGroups
      ? clashSkippedProfileVal
      : ProfileConfigManager.validateProfile(profile);
    const dtVal: ConfigValidationResult = ProfileConfigManager.validateDnsAndTun(dnsPolicy, tunConfig);
    const combinedErrors: Array<string> = pVal.errors.concat(dtVal.errors);
    const combinedWarnings: Array<string> = pVal.warnings.concat(dtVal.warnings);

    // Validate compiled Clash group outbounds when active
    const validatedClashLeaves: Array<ClashCompiledLeafOutbound> = [];
    const seenClashTags: Set<string> = new Set<string>();
    if (useClashGroups && clashGroupPlan !== undefined) {
      if (!Array.isArray(clashGroupPlan.groupOutbounds) || clashGroupPlan.groupOutbounds.length === 0) {
        combinedErrors.push('ERR_CLASH_GROUP_EMPTY: Clash 策略组缺少可执行出站定义');
      }
      if (!Array.isArray(clashGroupPlan.leafOutbounds) || clashGroupPlan.leafOutbounds.length === 0) {
        combinedErrors.push('ERR_CLASH_GROUP_NO_LEAVES: Clash 策略组没有可用代理节点成员（已禁止自动回退直连）');
      }
      for (let i = 0; i < clashGroupPlan.leafOutbounds.length; i++) {
        const leaf: ClashCompiledLeafOutbound = clashGroupPlan.leafOutbounds[i];
        if (leaf.outboundTag.length === 0 || seenClashTags.has(leaf.outboundTag)) {
          continue;
        }
        seenClashTags.add(leaf.outboundTag);
        const lv: ConfigValidationResult = ProfileConfigManager.validateProfile(leaf.profile);
        if (!lv.valid) {
          for (let e = 0; e < lv.errors.length; e++) {
            combinedErrors.push(`Clash 策略组成员(${leaf.profile.label || leaf.profileId}): ${lv.errors[e]}`);
          }
        } else {
          validatedClashLeaves.push(leaf);
        }
      }
    }

    // Deduplicate and validate every additional per-app outbound profile before emitting config
    const validatedExtras: Array<ExtraOutboundProfileEntry> = [];
    const seenExtraProfileIds: Set<string> = new Set<string>();
    const extraByProfileId: Map<string, ExtraOutboundProfileEntry> = new Map<string, ExtraOutboundProfileEntry>();
    for (let i = 0; i < extraOutbounds.length; i++) {
      const ex: ExtraOutboundProfileEntry = extraOutbounds[i];
      if (ex.profileId.length === 0 || (!useClashGroups && ex.profileId === profile.profileId) || seenExtraProfileIds.has(ex.profileId)) {
        continue;
      }
      seenExtraProfileIds.add(ex.profileId);
      const exVal: ConfigValidationResult = ProfileConfigManager.validateProfile(ex.profile);
      if (!exVal.valid) {
        for (let e = 0; e < exVal.errors.length; e++) {
          combinedErrors.push(`附加节点(${ex.profile.label || ex.profileId}): ${exVal.errors[e]}`);
        }
      } else {
        validatedExtras.push(ex);
        extraByProfileId.set(ex.profileId, ex);
        for (let w = 0; w < exVal.warnings.length; w++) {
          combinedWarnings.push(exVal.warnings[w]);
        }
      }
    }

    if (combinedErrors.length > 0) {
      return {
        valid: false,
        isDryRunOnly: false,
        configJson: '',
        sanitizedSummary: ProfileConfigManager.sanitizeProfileSummary(profile),
        validation: {
          valid: false,
          errors: combinedErrors,
          warnings: combinedWarnings
        }
      };
    }

    const outboundsList: Array<SingBoxOutboundConfig> = [];
    if (useClashGroups && clashGroupPlan !== undefined) {
      for (let i = 0; i < clashGroupPlan.groupOutbounds.length; i++) {
        const grp: ClashCompiledGroupOutbound = clashGroupPlan.groupOutbounds[i];
        const grpOb: SingBoxOutboundConfig = {
          type: grp.type,
          tag: grp.tag,
          outbounds: grp.outbounds.slice()
        };
        if (grp.type === 'selector' && grp.defaultTag !== undefined && grp.defaultTag.length > 0) {
          grpOb.default = grp.defaultTag;
        }
        if (grp.type === 'urltest') {
          if (grp.url !== undefined && grp.url.length > 0) {
            grpOb.url = grp.url;
          }
          if (grp.interval !== undefined && grp.interval.length > 0) {
            grpOb.interval = grp.interval;
          }
          if (grp.tolerance !== undefined && grp.tolerance > 0) {
            grpOb.tolerance = grp.tolerance;
          }
        }
        outboundsList.push(grpOb);
      }
      for (let i = 0; i < validatedClashLeaves.length; i++) {
        outboundsList.push(
          ProfileConfigManager.buildProxyOutbound(validatedClashLeaves[i].profile, validatedClashLeaves[i].outboundTag)
        );
      }
    } else {
      outboundsList.push(ProfileConfigManager.buildProxyOutbound(profile, 'proxy'));
    }
    for (let i = 0; i < validatedExtras.length; i++) {
      outboundsList.push(
        ProfileConfigManager.buildProxyOutbound(validatedExtras[i].profile, validatedExtras[i].outboundTag)
      );
    }
    const directOutbound: SingBoxOutboundConfig = {
      type: 'direct',
      tag: 'direct'
    };
    outboundsList.push(directOutbound);

    const bootstrapIp: string = dnsPolicy.bootstrapServerIp.trim();
    const directDnsIp: string = dnsPolicy.directDnsServerIp !== undefined &&
      VpnConfigRules.isValidIpv4Address(dnsPolicy.directDnsServerIp)
      ? dnsPolicy.directDnsServerIp.trim()
      : bootstrapIp;

    // sing-box 1.14+ deprecates setting detour='direct' on DNS servers when direct has no options.
    // Leaving detour unset routes bootstrap & direct DNS through the protected physical interface.
    const bootstrapServer: SingBoxDnsServerConfig = {
      tag: 'dns-bootstrap',
      type: 'udp',
      server: bootstrapIp
    };
    const directDnsServer: SingBoxDnsServerConfig = {
      tag: 'dns-direct',
      type: 'udp',
      server: directDnsIp
    };
    const remoteServer: SingBoxDnsServerConfig = {
      tag: 'dns-remote',
      type: dnsPolicy.remoteDnsType,
      server: dnsPolicy.remoteDnsServer.trim(),
      detour: 'proxy',
      domain_resolver: 'dns-bootstrap'
    };

    const tunAddresses: Array<string> = [tunConfig.tunAddressCidr];
    if (tunConfig.acceptIpv6 === true) {
      const v6Cidr: string = tunConfig.tunIpv6AddressCidr !== undefined && tunConfig.tunIpv6AddressCidr.indexOf('/') > 0
        ? tunConfig.tunIpv6AddressCidr.trim()
        : 'fd88:1088::2/126';
      tunAddresses.push(v6Cidr);
    }
    const tunInbound: SingBoxTunInboundConfig = {
      type: 'tun',
      tag: 'tun-in',
      address: tunAddresses,
      mtu: tunConfig.mtu,
      auto_route: false,
      strict_route: false,
      stack: tunConfig.stack
    };

    // sing-box 1.14+: protocol sniffing moved from inbound fields to explicit route rule action='sniff'
    // placed before protocol='dns' hijack-dns.
    const routeRules: Array<SingBoxRouteRuleConfig> = [
      { action: 'sniff' },
      { protocol: 'dns', action: 'hijack-dns' }
    ];
    const dnsRules: Array<SingBoxDnsRuleConfig> = [];
    const ruleSets: Array<SingBoxRuleSetConfig> = [];
    let routeFinal: string = 'proxy';
    let dnsFinal: string = 'dns-remote';
    const dnsServers: Array<SingBoxDnsServerConfig> = [bootstrapServer, remoteServer];

    // Add per-outbound remote DNS resolvers so GeoDNS matches each dedicated node's exit region (e.g. US / SG)
    for (let i = 0; i < validatedExtras.length; i++) {
      dnsServers.push({
        tag: validatedExtras[i].dnsServerTag,
        type: dnsPolicy.remoteDnsType,
        server: dnsPolicy.remoteDnsServer.trim(),
        detour: validatedExtras[i].outboundTag,
        domain_resolver: 'dns-bootstrap'
      });
    }

    if (smartRouting === undefined) {
      // Legacy Stage 2 / probe direct-pass behavior (preserved for backward compatibility)
      if (dnsPolicy.bypassPrivateCidrs) {
        routeRules.push({ ip_is_private: true, outbound: 'direct' });
      }
    } else {
      dnsServers.splice(1, 0, directDnsServer);
      const svcDoc: ServiceGroupsDocument = serviceGroups !== undefined
        ? serviceGroups
        : SmartRoutingRules.createBuiltinServiceGroups();

      // Priority 1: User explicit direct domain exceptions (exact DOMAIN first, then longest-label DOMAIN-SUFFIX) -> direct + dns-direct
      const sortedUserDirectExact: Array<string> = smartRouting.userDirectExactDomains !== undefined
        ? SmartRoutingRules.sortDomainsBySpecificity(smartRouting.userDirectExactDomains)
        : [];
      if (sortedUserDirectExact.length > 0) {
        routeRules.push({
          domain: sortedUserDirectExact,
          outbound: 'direct'
        });
        dnsRules.push({
          domain: sortedUserDirectExact,
          action: 'route',
          server: 'dns-direct'
        });
      }
      const sortedUserDirect: Array<string> = SmartRoutingRules.sortDomainsBySpecificity(smartRouting.userDirectDomains);
      if (sortedUserDirect.length > 0) {
        routeRules.push({
          domain_suffix: sortedUserDirect,
          outbound: 'direct'
        });
        dnsRules.push({
          domain_suffix: sortedUserDirect,
          action: 'route',
          server: 'dns-direct'
        });
      }

      // Priority 2: User explicit proxy domain exceptions (exact DOMAIN first, then longest-label DOMAIN-SUFFIX) -> proxy + dns-remote
      const sortedUserProxyExact: Array<string> = smartRouting.userProxyExactDomains !== undefined
        ? SmartRoutingRules.sortDomainsBySpecificity(smartRouting.userProxyExactDomains)
        : [];
      if (sortedUserProxyExact.length > 0) {
        routeRules.push({
          domain: sortedUserProxyExact,
          outbound: 'proxy'
        });
        dnsRules.push({
          domain: sortedUserProxyExact,
          action: 'route',
          server: 'dns-remote'
        });
      }
      const sortedUserProxy: Array<string> = SmartRoutingRules.sortDomainsBySpecificity(smartRouting.userProxyDomains);
      if (sortedUserProxy.length > 0) {
        routeRules.push({
          domain_suffix: sortedUserProxy,
          outbound: 'proxy'
        });
        dnsRules.push({
          domain_suffix: sortedUserProxy,
          action: 'route',
          server: 'dns-remote'
        });
      }

      // Priority 3: LAN / Private IPv4+IPv6 & local domains -> direct + dns-direct
      if (dnsPolicy.bypassPrivateCidrs) {
        routeRules.push({ ip_is_private: true, outbound: 'direct' });
      }
      routeRules.push({
        domain_suffix: BUILTIN_LAN_DOMAIN_SUFFIXES.slice(),
        outbound: 'direct'
      });
      dnsRules.push({
        domain_suffix: BUILTIN_LAN_DOMAIN_SUFFIXES.slice(),
        action: 'route',
        server: 'dns-direct'
      });

      // Priority 4: Unified specificity-ordered service rules (exact domain first, longest-label suffix first,
      // then length DESC, pinned before unpinned, canonical serviceId ASC) — IDENTICAL to
      // SmartRoutingRules.evaluateTarget! Merging only contiguous same-(kind, outbound, dns) entries
      // guarantees google.com can NEVER preempt translate.google.com, photos.google.com, or translate.googleapis.com.
      const rawAssignments: Array<ServiceOutboundAssignment> = smartRouting.serviceOutboundAssignments !== undefined
        ? smartRouting.serviceOutboundAssignments
        : [];
      for (let i = 0; i < rawAssignments.length; i++) {
        const a: ServiceOutboundAssignment = rawAssignments[i];
        const boundPid: string = typeof a.profileId === 'string' ? a.profileId.trim() : '';
        if (boundPid.length > 0 && (useClashGroups || boundPid !== profile.profileId) && !extraByProfileId.has(boundPid)) {
          const boundLabel: string = typeof a.profileName === 'string' && a.profileName.trim().length > 0
            ? a.profileName.trim()
            : boundPid;
          return {
            valid: false,
            isDryRunOnly: false,
            configJson: '',
            sanitizedSummary: 'invalid-dedicated-node',
            validation: {
              valid: false,
              errors: [`ERR_DEDICATED_NODE_INVALID: 指定分流节点「${boundLabel}」不可用或已删除，请重新选择有效节点或改为跟随主节点（已阻止静默直连）`],
              warnings: []
            }
          };
        }
      }
      // When an active Clash proxy group owns 'proxy', NEVER alias a dedicated node matching
      // `profile.profileId` to 'proxy'/'dns-remote': keep its own dedicated outbound & DNS!
      const effectivePrimaryIdForRules: string = useClashGroups ? '' : profile.profileId;
      const rulePlan: CompiledServiceRulePlan = SmartRoutingRules.compileServiceRulePlan(
        svcDoc,
        smartRouting.enabledServiceIds,
        rawAssignments,
        effectivePrimaryIdForRules,
        (pid: string): ResolvedOutboundTags | null => {
          const extraEntry: ExtraOutboundProfileEntry | undefined = extraByProfileId.get(pid);
          if (extraEntry === undefined) {
            return null;
          }
          return {
            outboundTag: extraEntry.outboundTag,
            dnsServerTag: extraEntry.dnsServerTag
          };
        }
      );

      if (!rulePlan.hasNonPrimaryOutbound) {
        // Fast path when all services share primary 'proxy' / 'dns-remote': emit stable
        // `lf-services-proxy` (domains/suffixes) and `lf-services-proxy-ip` (CIDRs only; never referenced by DNS).
        const defDomains: Array<string> = [];
        const defSuffixes: Array<string> = [];
        for (let i = 0; i < rulePlan.domainRules.length; i++) {
          if (rulePlan.domainRules[i].kind === 'domain') {
            defDomains.push(rulePlan.domainRules[i].pattern);
          } else {
            defSuffixes.push(rulePlan.domainRules[i].pattern);
          }
        }
        const defCidrs: Array<string> = [];
        for (let i = 0; i < rulePlan.ipRules.length; i++) {
          defCidrs.push(rulePlan.ipRules[i].pattern);
        }
        if (defDomains.length > 0 || defSuffixes.length > 0) {
          const svcDomainEntry: SingBoxHeadlessRuleEntry = {};
          if (defDomains.length > 0) {
            svcDomainEntry.domain = defDomains;
          }
          if (defSuffixes.length > 0) {
            svcDomainEntry.domain_suffix = defSuffixes;
          }
          ruleSets.push({
            type: 'inline',
            tag: 'lf-services-proxy',
            rules: [svcDomainEntry]
          });
          routeRules.push({
            rule_set: ['lf-services-proxy'],
            outbound: 'proxy'
          });
          dnsRules.push({
            rule_set: ['lf-services-proxy'],
            action: 'route',
            server: 'dns-remote'
          });
        }
        if (defCidrs.length > 0) {
          ruleSets.push({
            type: 'inline',
            tag: 'lf-services-proxy-ip',
            rules: [{ ip_cidr: defCidrs }]
          });
          routeRules.push({
            rule_set: ['lf-services-proxy-ip'],
            outbound: 'proxy'
          });
        }
      } else {
        for (let g = 0; g < rulePlan.domainBuckets.length; g++) {
          const bucket: CompiledServiceRuleBucket = rulePlan.domainBuckets[g];
          const entry: SingBoxHeadlessRuleEntry = bucket.kind === 'domain'
            ? { domain: bucket.patterns.slice() }
            : { domain_suffix: bucket.patterns.slice() };
          const rsTag: string = `lf-svc-dom-${g}`;
          ruleSets.push({
            type: 'inline',
            tag: rsTag,
            rules: [entry]
          });
          routeRules.push({
            rule_set: [rsTag],
            outbound: bucket.outboundTag
          });
          dnsRules.push({
            rule_set: [rsTag],
            action: 'route',
            server: bucket.dnsServerTag
          });
        }
        for (let g = 0; g < rulePlan.ipBuckets.length; g++) {
          const ipBucket: CompiledServiceRuleBucket = rulePlan.ipBuckets[g];
          const rsIpTag: string = `lf-svc-ip-${g}`;
          ruleSets.push({
            type: 'inline',
            tag: rsIpTag,
            rules: [{ ip_cidr: ipBucket.patterns.slice() }]
          });
          routeRules.push({
            rule_set: [rsIpTag],
            outbound: ipBucket.outboundTag
          });
        }
      }

      // Priority 5: Domestic CN domains & CN IPv4+IPv6 -> direct + dns-direct
      // Active in both `overseas_proxy` ("智能分流 · 国内直连") and `designated_only` ("仅指定服务").
      if (smartRouting.routingPolicy !== 'global_proxy') {
        if (cnDomainsPath.trim().length > 0) {
          ruleSets.push({
            type: 'local',
            tag: 'lf-cn-domains',
            format: 'source',
            path: cnDomainsPath.trim()
          });
        } else {
          ruleSets.push({
            type: 'inline',
            tag: 'lf-cn-domains',
            rules: [{ domain_suffix: FALLBACK_CORE_CN_SUFFIXES.slice() }]
          });
        }

        if (cnIpPath.trim().length > 0) {
          ruleSets.push({
            type: 'local',
            tag: 'lf-cn-ip',
            format: 'source',
            path: cnIpPath.trim()
          });
        } else {
          ruleSets.push({
            type: 'inline',
            tag: 'lf-cn-ip',
            rules: [{ ip_cidr: FALLBACK_CORE_CN_CIDRS.slice() }]
          });
        }

        routeRules.push({
          rule_set: ['lf-cn-domains'],
          outbound: 'direct'
        });
        routeRules.push({
          rule_set: ['lf-cn-ip'],
          outbound: 'direct'
        });
        dnsRules.push({
          rule_set: ['lf-cn-domains'],
          action: 'route',
          server: 'dns-direct'
        });

        // For unlisted long-tail domestic websites in `overseas_proxy` mode:
        // Use sing-box v1.14.9 official response-matching (`evaluate` -> `match_response` -> `respond`):
        //   1. Evaluate via `dns-remote` (zero DNS pollution, zero leak to domestic DNS for overseas sites).
        //   2. If the returned IP falls inside `lf-cn-ip` (China mainland BGP CIDRs), re-route DNS via
        //      `dns-direct` for optimal domestic ISP/CDN edge IP so `route.rules` (`lf-cn-ip`) sends it direct.
        //   3. Otherwise `respond` returns the already-evaluated `dns-remote` answer with zero duplicate query.
        if (smartRouting.routingPolicy === 'overseas_proxy') {
          dnsRules.push({
            action: 'evaluate',
            server: 'dns-remote'
          });
          dnsRules.push({
            match_response: true,
            rule_set: ['lf-cn-ip'],
            action: 'route',
            server: 'dns-direct'
          });
          dnsRules.push({
            action: 'respond'
          });
        }
      }

      // Priority 6: Unmatched fallback policy (explicitly distinguished)
      if (smartRouting.routingPolicy === 'designated_only') {
        routeFinal = 'direct';
        dnsFinal = 'dns-direct';
      } else {
        routeFinal = 'proxy';
        dnsFinal = 'dns-remote';
      }
    }

    // IPv4-only tunnel: answer intercepted AAAA queries with an empty response. The inbound
    // restriction keeps this rule away from the node's bootstrap address lookup.
    if (tunConfig.acceptIpv6 !== true) {
      dnsRules.unshift({
        inbound: ['tun-in'],
        query_type: ['AAAA'],
        action: 'predefined',
        rcode: 'NOERROR'
      });
    }

    const dnsBlock: SingBoxDnsConfig = {
      servers: dnsServers,
      final: dnsFinal
    };
    // A global ipv4_only strategy would also limit bootstrap lookups on IPv6-only networks.
    if (tunConfig.acceptIpv6 === true) {
      dnsBlock.strategy = 'prefer_ipv4';
    }
    if (dnsRules.length > 0) {
      dnsBlock.rules = dnsRules;
    }

    const routeBlock: SingBoxRouteConfig = {
      // Required in sing-box v1.14.9 so common/dialer/default.go invokes PlatformInterface.AutoDetectInterfaceControl(fd)
      // -> OH_NetConn_BindSocket + offline dial abort gate on every outbound socket.
      auto_detect_interface: true,
      default_domain_resolver: 'dns-bootstrap',
      final: routeFinal,
      rules: routeRules
    };
    if (ruleSets.length > 0) {
      routeBlock.rule_set = ruleSets;
    }

    const configObj: SingBoxDocumentConfig = {
      log: {
        disabled: true,
        level: 'info',
        timestamp: true
      },
      certificate: {
        store: 'mozilla'
      },
      dns: dnsBlock,
      inbounds: [tunInbound],
      outbounds: outboundsList,
      route: routeBlock
    };

    const jsonText: string = JSON.stringify(configObj, null, 2);
    const deepCheck: ConfigValidationResult = ProfileConfigManager.validateConfigJson(jsonText);
    const routingNote: string = smartRouting !== undefined
      ? ` routing=${smartRouting.routingPolicy} svc=${smartRouting.enabledServiceIds.length}${validatedExtras.length > 0 ? ` extraOutbounds=${validatedExtras.length}` : ''}`
      : '';
    return {
      valid: deepCheck.valid,
      isDryRunOnly: false,
      configJson: jsonText,
      sanitizedSummary: `${ProfileConfigManager.sanitizeProfileSummary(profile)}${routingNote}`,
      validation: deepCheck
    };
  }

  /**
   * Builds a local TUN + DNS loop-free dry-run config containing ZERO proxy servers/credentials.
   * Explicitly flagged isDryRunOnly=true so higher layers NEVER misrepresent it as encrypted proxy CONNECTED.
   */
  public static buildDryRunTunDiagnosticConfig(
    dnsPolicy: DnsPolicyConfig,
    tunConfig: TunRuntimeConfig
  ): BuiltSingBoxConfig {
    const dtVal: ConfigValidationResult = ProfileConfigManager.validateDnsAndTun(dnsPolicy, tunConfig);
    if (!dtVal.valid) {
      return {
        valid: false,
        isDryRunOnly: true,
        configJson: '',
        sanitizedSummary: 'dry-run-direct (invalid params)',
        validation: dtVal
      };
    }

    const bootstrapServer: SingBoxDnsServerConfig = {
      tag: 'dns-bootstrap',
      type: 'udp',
      server: dnsPolicy.bootstrapServerIp.trim()
    };
    const tunInbound: SingBoxTunInboundConfig = {
      type: 'tun',
      tag: 'tun-in',
      address: [tunConfig.tunAddressCidr],
      mtu: tunConfig.mtu,
      auto_route: false,
      stack: tunConfig.stack
    };
    const directOutbound: SingBoxOutboundConfig = {
      type: 'direct',
      tag: 'direct'
    };
    const configObj: SingBoxDocumentConfig = {
      log: { disabled: true, level: 'info', timestamp: true },
      certificate: { store: 'mozilla' },
      dns: {
        servers: [bootstrapServer],
        final: 'dns-bootstrap'
      },
      inbounds: [tunInbound],
      outbounds: [directOutbound],
      route: {
        auto_detect_interface: true,
        default_domain_resolver: 'dns-bootstrap',
        final: 'direct',
        rules: [
          { action: 'sniff' },
          { protocol: 'dns', action: 'hijack-dns' }
        ]
      }
    };
    const jsonText: string = JSON.stringify(configObj, null, 2);
    return {
      valid: true,
      isDryRunOnly: true,
      configJson: jsonText,
      sanitizedSummary: `dry-run-direct (mtu=${tunConfig.mtu}, bootstrap=${dnsPolicy.bootstrapServerIp})`,
      validation: {
        valid: true,
        errors: [],
        warnings: ['Dry-run config validates local sing-box/TUN integration without external proxy credentials.']
      }
    };
  }

  public static validateConfigJson(configJson: string): ConfigValidationResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    if (configJson.trim().length === 0) {
      return { valid: false, errors: ['Config JSON is empty'], warnings: [] };
    }

    let parsed: SingBoxDocumentConfig | null = null;
    try {
      parsed = JSON.parse(configJson) as SingBoxDocumentConfig;
    } catch (_err) {
      return { valid: false, errors: ['Invalid JSON syntax in sing-box config'], warnings: [] };
    }

    const inbounds: Array<SingBoxTunInboundConfig> | undefined = parsed.inbounds;
    if (!Array.isArray(inbounds) || inbounds.length === 0) {
      errors.push('inbounds must be a non-empty array containing a tun inbound');
    } else {
      let hasTun: boolean = false;
      for (let i = 0; i < inbounds.length; i++) {
        const entry: SingBoxTunInboundConfig = inbounds[i];
        if (entry.type === 'tun') {
          hasTun = true;
          if (entry.auto_route === true) {
            errors.push('tun inbound auto_route must be false on HarmonyOS');
          }
          if (typeof entry.mtu === 'number' && (entry.mtu < 576 || entry.mtu > 1500)) {
            errors.push(`tun mtu=${entry.mtu} out of [576, 1500]`);
          }
        }
      }
      if (!hasTun) {
        errors.push('inbounds must include a tun inbound');
      }
    }

    const dnsServerTags: Set<string> = new Set<string>();
    const dnsCfg: SingBoxDnsConfig | undefined = parsed.dns;
    if (dnsCfg === undefined || !Array.isArray(dnsCfg.servers) || dnsCfg.servers.length === 0) {
      errors.push('dns.servers must contain at least one resolver');
    } else {
      for (let i = 0; i < dnsCfg.servers.length; i++) {
        dnsServerTags.add(dnsCfg.servers[i].tag);
      }
      if (typeof dnsCfg.final === 'string' && dnsCfg.final.length > 0 && !dnsServerTags.has(dnsCfg.final)) {
        errors.push(`dns.final '${dnsCfg.final}' does not match any declared dns.servers tag`);
      }
    }

    const outboundTags: Set<string> = new Set<string>();
    const outbounds: Array<SingBoxOutboundConfig> | undefined = parsed.outbounds;
    if (!Array.isArray(outbounds) || outbounds.length === 0) {
      errors.push('outbounds must be non-empty');
    } else {
      for (let i = 0; i < outbounds.length; i++) {
        if (typeof outbounds[i].tag === 'string') {
          outboundTags.add(outbounds[i].tag);
        }
      }
      // Validate selector / urltest group outbounds: non-empty members, declared references, and acyclic graph.
      const groupMembersByTag: Map<string, Array<string>> = new Map<string, Array<string>>();
      for (let i = 0; i < outbounds.length; i++) {
        const ob: SingBoxOutboundConfig = outbounds[i];
        if (ob.type === 'selector' || ob.type === 'urltest') {
          if (!Array.isArray(ob.outbounds) || ob.outbounds.length === 0) {
            errors.push(`group outbound '${ob.tag}' must have at least one member`);
            continue;
          }
          groupMembersByTag.set(ob.tag, ob.outbounds);
          for (let m = 0; m < ob.outbounds.length; m++) {
            const memberTag: string = ob.outbounds[m];
            if (!outboundTags.has(memberTag)) {
              errors.push(`group outbound '${ob.tag}' references undeclared member '${memberTag}'`);
            }
          }
          if (ob.type === 'selector' && ob.default !== undefined && ob.default.length > 0 && ob.outbounds.indexOf(ob.default) < 0) {
            errors.push(`selector outbound '${ob.tag}' default '${ob.default}' is not in outbounds`);
          }
        }
      }
      const visitColor: Map<string, number> = new Map<string, number>();
      const checkGroupCycle = (tag: string): boolean => {
        const c: number = visitColor.get(tag) ?? 0;
        if (c === 1) {
          return true;
        }
        if (c === 2) {
          return false;
        }
        visitColor.set(tag, 1);
        const members: Array<string> | undefined = groupMembersByTag.get(tag);
        if (members !== undefined) {
          for (let m = 0; m < members.length; m++) {
            if (groupMembersByTag.has(members[m]) && checkGroupCycle(members[m])) {
              return true;
            }
          }
        }
        visitColor.set(tag, 2);
        return false;
      };
      groupMembersByTag.forEach((_members: Array<string>, tag: string) => {
        if (checkGroupCycle(tag)) {
          errors.push(`group outbound '${tag}' contains a cycle`);
        }
      });
    }

    const routeCfg: SingBoxRouteConfig | undefined = parsed.route;
    const ruleSetTags: Set<string> = new Set<string>();
    const ipOnlyRuleSetTags: Set<string> = new Set<string>();
    if (routeCfg === undefined) {
      errors.push('route section is required');
    } else {
      if (typeof routeCfg.final === 'string' && routeCfg.final.length > 0 && !outboundTags.has(routeCfg.final)) {
        errors.push(`route.final '${routeCfg.final}' does not match any declared outbound tag`);
      }
      if (Array.isArray(routeCfg.rule_set)) {
        for (let i = 0; i < routeCfg.rule_set.length; i++) {
          const rs: SingBoxRuleSetConfig = routeCfg.rule_set[i];
          if (typeof rs.tag !== 'string' || rs.tag.length === 0) {
            errors.push('route.rule_set entry missing tag');
          } else {
            ruleSetTags.add(rs.tag);
            if (rs.tag.indexOf('-ip') >= 0) {
              ipOnlyRuleSetTags.add(rs.tag);
            }
          }
          if (rs.type === 'local' && (rs.path === undefined || rs.path.trim().length === 0)) {
            errors.push(`local rule_set '${rs.tag}' missing path`);
          }
        }
      }
      const rules: Array<SingBoxRouteRuleConfig> | undefined = routeCfg.rules;
      let hasHijackDns: boolean = false;
      if (Array.isArray(rules)) {
        for (let i = 0; i < rules.length; i++) {
          const r: SingBoxRouteRuleConfig = rules[i];
          if (r.action === 'hijack-dns' || r.protocol === 'dns') {
            hasHijackDns = true;
          }
          if (typeof r.outbound === 'string' && r.outbound.length > 0 && !outboundTags.has(r.outbound)) {
            errors.push(`route.rules references undeclared outbound '${r.outbound}'`);
          }
          if (Array.isArray(r.rule_set)) {
            for (let k = 0; k < r.rule_set.length; k++) {
              if (!ruleSetTags.has(r.rule_set[k])) {
                errors.push(`route.rules references undeclared rule_set '${r.rule_set[k]}'`);
              }
            }
          }
        }
      }
      if (!hasHijackDns) {
        errors.push('route.rules must contain hijack-dns rule to prevent DNS loop');
      }
      if (routeCfg.auto_detect_interface === false) {
        warnings.push('auto_detect_interface=false disables per-socket AutoDetectInterfaceControl / OH_NetConn_BindSocket protection');
      }
    }

    // Verify every DNS server detour references a declared outbound tag
    if (dnsCfg !== undefined && Array.isArray(dnsCfg.servers)) {
      for (let i = 0; i < dnsCfg.servers.length; i++) {
        const srv: SingBoxDnsServerConfig = dnsCfg.servers[i];
        if (srv.detour !== undefined && srv.detour.length > 0 && !outboundTags.has(srv.detour)) {
          errors.push(`dns.servers['${srv.tag}'].detour '${srv.detour}' does not match any declared outbound tag`);
        }
      }
    }

    // Verify sing-box v1.14.9 DNS rules: declared servers, evaluate before match_response/respond,
    // and IP-only rule_sets allowed ONLY when match_response === true.
    if (dnsCfg !== undefined && Array.isArray(dnsCfg.rules)) {
      let seenEvaluate: boolean = false;
      for (let i = 0; i < dnsCfg.rules.length; i++) {
        const dr: SingBoxDnsRuleConfig = dnsCfg.rules[i];
        if (dr.server !== undefined && dr.server.length > 0 && !dnsServerTags.has(dr.server)) {
          errors.push(`dns.rules references undeclared server '${dr.server}'`);
        }
        const matchRespEnabled: boolean = dr.match_response === true;
        if (matchRespEnabled && !seenEvaluate) {
          errors.push('dns.rules match_response requires a preceding action="evaluate" rule in sing-box 1.14+');
        }
        if (dr.action === 'respond' && !seenEvaluate) {
          errors.push('dns.rules action="respond" requires a preceding action="evaluate" rule in sing-box 1.14+');
        }
        if (dr.action === 'evaluate') {
          if (dr.server === undefined || dr.server.trim().length === 0) {
            errors.push('dns.rules action="evaluate" requires a target server');
          }
          seenEvaluate = true;
        }
        if (Array.isArray(dr.rule_set)) {
          for (let k = 0; k < dr.rule_set.length; k++) {
            const rsTag: string = dr.rule_set[k];
            if (!ruleSetTags.has(rsTag)) {
              errors.push(`dns.rules references undeclared rule_set '${rsTag}'`);
            }
            if (ipOnlyRuleSetTags.has(rsTag) && !matchRespEnabled) {
              errors.push(`dns.rules must not reference IP-only rule_set '${rsTag}' without match_response in sing-box 1.14+`);
            }
          }
        }
      }
    }

    if (parsed.experimental !== undefined && parsed.experimental.clash_api !== undefined) {
      const listen: string = parsed.experimental.clash_api.external_controller ?? '';
      if (listen.indexOf('0.0.0.0:') === 0) {
        errors.push('experimental.clash_api.external_controller must not bind 0.0.0.0 on mobile');
      }
    }

    return {
      valid: errors.length === 0,
      errors: errors,
      warnings: warnings
    };
  }

  public static validateIpv6Alignment(acceptIpv6: boolean, singBoxConfigJson: string): ConfigValidationResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    let parsed: SingBoxDocumentConfig | null = null;
    try {
      parsed = JSON.parse(singBoxConfigJson) as SingBoxDocumentConfig;
    } catch (_err) {
      return { valid: false, errors: ['ERR_IPV6_MISMATCH: invalid sing-box JSON'], warnings: [] };
    }
    const inbounds: Array<SingBoxTunInboundConfig> = parsed !== null && Array.isArray(parsed.inbounds)
      ? parsed.inbounds
      : [];
    let hasIpv6Address: boolean = false;
    for (let i = 0; i < inbounds.length; i++) {
      if (inbounds[i].type === 'tun' && Array.isArray(inbounds[i].address)) {
        for (let j = 0; j < inbounds[i].address.length; j++) {
          if (inbounds[i].address[j].indexOf(':') >= 0) {
            hasIpv6Address = true;
          }
        }
      }
    }
    if (acceptIpv6 && !hasIpv6Address) {
      errors.push('ERR_IPV6_MISMATCH: OS VPN requested IPv6 dual-stack but sing-box tun-in has no IPv6 address.');
    }
    if (!acceptIpv6 && hasIpv6Address) {
      errors.push('ERR_IPV6_MISMATCH: OS VPN is IPv4-only but sing-box tun-in unexpectedly includes an IPv6 address.');
    }
    return { valid: errors.length === 0, errors: errors, warnings: warnings };
  }

  public static validateMtuAlignment(vpnConfigMtu: number, singBoxConfigJson: string): ConfigValidationResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    if (!Number.isInteger(vpnConfigMtu) || vpnConfigMtu < 576 || vpnConfigMtu > 1500) {
      errors.push(`VpnConfig MTU=${vpnConfigMtu} out of [576, 1500]`);
      return { valid: false, errors: errors, warnings: warnings };
    }
    let parsed: SingBoxDocumentConfig | null = null;
    try {
      parsed = JSON.parse(singBoxConfigJson) as SingBoxDocumentConfig;
    } catch (_err) {
      return { valid: false, errors: ['Invalid JSON syntax during MTU parity check'], warnings: [] };
    }
    const inbounds: Array<SingBoxTunInboundConfig> | undefined = parsed.inbounds;
    if (!Array.isArray(inbounds) || inbounds.length === 0) {
      return { valid: false, errors: ['Missing tun inbound during MTU parity check'], warnings: [] };
    }
    let foundTun: boolean = false;
    for (let i = 0; i < inbounds.length; i++) {
      const entry: SingBoxTunInboundConfig = inbounds[i];
      if (entry.type === 'tun') {
        foundTun = true;
        if (entry.mtu !== vpnConfigMtu) {
          errors.push(`MTU mismatch: VpnConfig mtu=${vpnConfigMtu} != sing-box tun mtu=${entry.mtu}`);
        }
      }
    }
    if (!foundTun) {
      errors.push('No tun inbound found in sing-box config during MTU parity check');
    }
    return {
      valid: errors.length === 0,
      errors: errors,
      warnings: warnings
    };
  }

  public static sanitizeProfileSummary(profile: AuthorizedOutboundProfile): string {
    const maskedServer: string = Sanitizer.maskIdentifier(profile.server);
    const realityTag: string = profile.reality !== undefined ? ' reality=true' : '';
    const transportTag: string = profile.transport !== undefined && profile.transport.type !== 'tcp'
      ? ` transport=${profile.transport.type}`
      : '';
    return `${profile.protocol.toUpperCase()} server=${maskedServer.length > 0 ? maskedServer : '<unset>'}:${profile.serverPort} tls=${profile.tlsEnabled}${realityTag}${transportTag}`;
  }

  private static buildSingBoxTransport(tp?: TransportProfile): SingBoxTransportConfig | undefined {
    if (tp === undefined || tp.type === 'tcp') {
      return undefined;
    }
    if (tp.type === 'ws') {
      const wsCfg: SingBoxTransportConfig = {
        type: 'ws',
        path: tp.path.trim().length > 0 ? tp.path.trim() : '/'
      };
      if (tp.host.trim().length > 0) {
        wsCfg.headers = { Host: tp.host.trim() };
      }
      if (tp.maxEarlyData !== undefined && tp.maxEarlyData > 0) {
        wsCfg.max_early_data = tp.maxEarlyData;
        wsCfg.early_data_header_name = tp.earlyDataHeaderName !== undefined && tp.earlyDataHeaderName.trim().length > 0
          ? tp.earlyDataHeaderName.trim()
          : 'Sec-WebSocket-Protocol';
      }
      return wsCfg;
    }
    if (tp.type === 'grpc') {
      return {
        type: 'grpc',
        service_name: tp.serviceName.trim()
      };
    }
    if (tp.type === 'httpupgrade') {
      const huCfg: SingBoxTransportConfig = {
        type: 'httpupgrade',
        path: tp.path.trim().length > 0 ? tp.path.trim() : '/'
      };
      if (tp.host.trim().length > 0) {
        huCfg.host = tp.host.trim();
      }
      return huCfg;
    }
    const httpCfg: SingBoxTransportConfig = {
      type: 'http',
      path: tp.path.trim().length > 0 ? tp.path.trim() : '/'
    };
    if (tp.host.trim().length > 0) {
      httpCfg.host = [tp.host.trim()];
    }
    return httpCfg;
  }

  private static buildProxyOutbound(
    profile: AuthorizedOutboundProfile,
    outboundTag: string = 'proxy'
  ): SingBoxOutboundConfig {
    const server: string = profile.server.trim();
    const cred: string = profile.credential.trim();
    const sni: string = profile.serverName.trim().length > 0 ? profile.serverName.trim() : server;

    const tlsBlock: SingBoxTlsConfig = {
      enabled: profile.tlsEnabled,
      server_name: sni
    };
    if (profile.tlsInsecure === true) {
      tlsBlock.insecure = true;
    }
    if (profile.alpn !== undefined && profile.alpn.length > 0) {
      tlsBlock.alpn = profile.alpn.slice();
    }
    if (
      profile.utlsFingerprint !== undefined &&
      profile.utlsFingerprint.trim().length > 0 &&
      ProfileConfigManager.VALID_UTLS_FINGERPRINTS.indexOf(profile.utlsFingerprint.trim().toLowerCase()) >= 0
    ) {
      tlsBlock.utls = {
        enabled: true,
        fingerprint: profile.utlsFingerprint.trim().toLowerCase()
      };
    }

    const transportCfg: SingBoxTransportConfig | undefined = ProfileConfigManager.buildSingBoxTransport(profile.transport);

    if (profile.protocol === 'trojan') {
      const trojan: SingBoxOutboundConfig = {
        type: 'trojan',
        tag: outboundTag,
        server: server,
        server_port: profile.serverPort,
        password: cred,
        tls: tlsBlock
      };
      if (transportCfg !== undefined) {
        trojan.transport = transportCfg;
      }
      return trojan;
    }

    if (profile.protocol === 'vless') {
      const vless: SingBoxOutboundConfig = {
        type: 'vless',
        tag: outboundTag,
        server: server,
        server_port: profile.serverPort,
        uuid: cred
      };
      if (profile.tlsEnabled) {
        vless.tls = tlsBlock;
      }
      const reality: RealityProfile | undefined = profile.reality;
      if (reality !== undefined) {
        const utls: SingBoxUTLSConfig = {
          enabled: true,
          fingerprint: reality.fingerprint
        };
        const tlsReality: SingBoxRealityConfig = {
          enabled: true,
          public_key: reality.publicKey,
          short_id: reality.shortId
        };
        tlsBlock.utls = utls;
        tlsBlock.reality = tlsReality;
        if (reality.flow !== '') {
          vless.flow = reality.flow;
        }
      } else if (profile.flow !== undefined && profile.flow.trim().length > 0) {
        vless.flow = profile.flow.trim();
      }
      if (transportCfg !== undefined) {
        vless.transport = transportCfg;
      }
      return vless;
    }

    if (profile.protocol === 'vmess') {
      const vm: SingBoxOutboundConfig = {
        type: 'vmess',
        tag: outboundTag,
        server: server,
        server_port: profile.serverPort,
        uuid: cred,
        security: profile.cipherMethod.trim().length > 0 ? profile.cipherMethod.trim() : 'auto',
        alter_id: profile.alterId
      };
      if (profile.tlsEnabled) {
        vm.tls = tlsBlock;
      }
      if (transportCfg !== undefined) {
        vm.transport = transportCfg;
      }
      return vm;
    }

    if (profile.protocol === 'hysteria2') {
      const hy2: SingBoxOutboundConfig = {
        type: 'hysteria2',
        tag: outboundTag,
        server: server,
        server_port: profile.serverPort,
        password: cred,
        tls: tlsBlock
      };
      const hyOpts: Hysteria2Options | undefined = profile.hysteria2;
      if (hyOpts !== undefined) {
        if (hyOpts.obfsType.trim().length > 0 && hyOpts.obfsPassword.trim().length > 0) {
          hy2.obfs = {
            type: hyOpts.obfsType.trim(),
            password: hyOpts.obfsPassword.trim()
          };
        }
        if (hyOpts.upMbps !== undefined && hyOpts.upMbps > 0) {
          hy2.up_mbps = hyOpts.upMbps;
        }
        if (hyOpts.downMbps !== undefined && hyOpts.downMbps > 0) {
          hy2.down_mbps = hyOpts.downMbps;
        }
      }
      return hy2;
    }

    if (profile.protocol === 'tuic') {
      if (tlsBlock.alpn === undefined || tlsBlock.alpn.length === 0) {
        tlsBlock.alpn = ['h3'];
      }
      const tuicOpts: TuicOptions | undefined = profile.tuic;
      const tuic: SingBoxOutboundConfig = {
        type: 'tuic',
        tag: outboundTag,
        server: server,
        server_port: profile.serverPort,
        uuid: cred,
        congestion_control: tuicOpts !== undefined && tuicOpts.congestionControl.trim().length > 0
          ? tuicOpts.congestionControl.trim()
          : 'bbr',
        udp_relay_mode: tuicOpts !== undefined && tuicOpts.udpRelayMode.trim().length > 0
          ? tuicOpts.udpRelayMode.trim()
          : 'native',
        tls: tlsBlock
      };
      if (tuicOpts !== undefined && tuicOpts.password.trim().length > 0) {
        tuic.password = tuicOpts.password.trim();
      }
      if (tuicOpts !== undefined && tuicOpts.zeroRttHandshake === true) {
        tuic.zero_rtt_handshake = true;
      }
      return tuic;
    }

    if (profile.protocol === 'anytls') {
      return {
        type: 'anytls',
        tag: outboundTag,
        server: server,
        server_port: profile.serverPort,
        password: cred,
        tls: tlsBlock
      };
    }

    const ssOut: SingBoxOutboundConfig = {
      type: 'shadowsocks',
      tag: outboundTag,
      server: server,
      server_port: profile.serverPort,
      method: profile.cipherMethod.trim(),
      password: cred
    };
    if (profile.ssPlugin !== undefined && profile.ssPlugin.plugin.trim().length > 0) {
      ssOut.plugin = profile.ssPlugin.plugin.trim();
      if (profile.ssPlugin.pluginOpts.trim().length > 0) {
        ssOut.plugin_opts = profile.ssPlugin.pluginOpts.trim();
      }
    }
    return ssOut;
  }
}
