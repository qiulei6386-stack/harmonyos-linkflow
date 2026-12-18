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
  ServiceGroupsDocument,
  ServiceOutboundAssignment,
  ServiceRuleItem,
  ServiceSelectionResolution,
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
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  rule_set?: Array<string>;
  match_response?: boolean;
  action: string;
  server?: string;
}

export interface SingBoxDnsConfig {
  servers: Array<SingBoxDnsServerConfig>;
  rules?: Array<SingBoxDnsRuleConfig>;
  final: string;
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

    if (profile.protocol === 'shadowsocks' && profile.cipherMethod.trim().length === 0) {
      errors.push('Shadowsocks 协议必须指定加密算法。');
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
    extraOutbounds: Array<ExtraOutboundProfileEntry> = []
  ): BuiltSingBoxConfig {
    const pVal: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
    const dtVal: ConfigValidationResult = ProfileConfigManager.validateDnsAndTun(dnsPolicy, tunConfig);
    const combinedErrors: Array<string> = pVal.errors.concat(dtVal.errors);
    const combinedWarnings: Array<string> = pVal.warnings.concat(dtVal.warnings);

    // Deduplicate and validate every additional per-app outbound profile before emitting config
    const validatedExtras: Array<ExtraOutboundProfileEntry> = [];
    const seenExtraProfileIds: Set<string> = new Set<string>();
    const extraByProfileId: Map<string, ExtraOutboundProfileEntry> = new Map<string, ExtraOutboundProfileEntry>();
    for (let i = 0; i < extraOutbounds.length; i++) {
      const ex: ExtraOutboundProfileEntry = extraOutbounds[i];
      if (ex.profileId.length === 0 || ex.profileId === profile.profileId || seenExtraProfileIds.has(ex.profileId)) {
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

    const outboundsList: Array<SingBoxOutboundConfig> = [
      ProfileConfigManager.buildProxyOutbound(profile, 'proxy')
    ];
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

      // Priority 1: User explicit direct domain exceptions -> direct + dns-direct
      if (smartRouting.userDirectDomains.length > 0) {
        routeRules.push({
          domain_suffix: smartRouting.userDirectDomains.slice(),
          outbound: 'direct'
        });
        dnsRules.push({
          domain_suffix: smartRouting.userDirectDomains.slice(),
          action: 'route',
          server: 'dns-direct'
        });
      }

      // Priority 2: User explicit proxy domain exceptions -> proxy + dns-remote
      if (smartRouting.userProxyDomains.length > 0) {
        routeRules.push({
          domain_suffix: smartRouting.userProxyDomains.slice(),
          outbound: 'proxy'
        });
        dnsRules.push({
          domain_suffix: smartRouting.userProxyDomains.slice(),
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

      // Priority 4A: Per-service dedicated node assignments emitted in exact canonical order
      // (identical to SmartRoutingRules.evaluateTarget!) so shared CDN hosts like static.xx.fbcdn.net
      // resolve to the EXACT same node in preview, sing-box routing, and sing-box DNS — including when
      // one service explicitly pins the primary node ('proxy'/'dns-remote') and another pins an extra node.
      const rawAssignments: Array<ServiceOutboundAssignment> = smartRouting.serviceOutboundAssignments !== undefined
        ? smartRouting.serviceOutboundAssignments
        : [];
      const orderedAssignments: Array<ServiceOutboundAssignment> = SmartRoutingRules.orderServiceOutboundAssignments(rawAssignments);
      const customAssignedServiceIds: Set<string> = new Set<string>();
      const orderedBucketOutboundTags: Array<string> = [];
      const orderedBucketDnsTags: Array<string> = [];
      const orderedBucketServiceIds: Array<Array<string>> = [];

      for (let i = 0; i < orderedAssignments.length; i++) {
        const asg: ServiceOutboundAssignment = orderedAssignments[i];
        let effOutboundTag: string = '';
        let effDnsTag: string = '';
        if (asg.profileId === profile.profileId) {
          // Reuse primary 'proxy' outbound & 'dns-remote' server (zero duplicate outbound/DNS creation)
          // while preserving this explicit assignment's exact Priority 4A slot!
          effOutboundTag = 'proxy';
          effDnsTag = 'dns-remote';
        } else {
          const extraEntry: ExtraOutboundProfileEntry | undefined = extraByProfileId.get(asg.profileId);
          if (extraEntry === undefined) {
            continue;
          }
          effOutboundTag = extraEntry.outboundTag;
          effDnsTag = extraEntry.dnsServerTag;
        }
        customAssignedServiceIds.add(asg.serviceId);
        // Group ONLY contiguous entries targeting the same (outboundTag, dnsServerTag) so relative order never shifts!
        const lastIdx: number = orderedBucketOutboundTags.length - 1;
        if (
          lastIdx >= 0 &&
          orderedBucketOutboundTags[lastIdx] === effOutboundTag &&
          orderedBucketDnsTags[lastIdx] === effDnsTag
        ) {
          orderedBucketServiceIds[lastIdx].push(asg.serviceId);
        } else {
          orderedBucketOutboundTags.push(effOutboundTag);
          orderedBucketDnsTags.push(effDnsTag);
          orderedBucketServiceIds.push([asg.serviceId]);
        }
      }

      for (let g = 0; g < orderedBucketServiceIds.length; g++) {
        const outTag: string = orderedBucketOutboundTags[g];
        const dnsTag: string = orderedBucketDnsTags[g];
        const sids: Array<string> = orderedBucketServiceIds[g];
        if (sids.length === 0) {
          continue;
        }
        const nodeDomains: Array<string> = [];
        const nodeSuffixes: Array<string> = [];
        const nodeCidrs: Array<string> = [];
        for (let s = 0; s < sids.length; s++) {
          const item: ServiceRuleItem | null = SmartRoutingRules.findServiceItemById(svcDoc, sids[s]);
          if (item === null) {
            continue;
          }
          for (let d = 0; d < item.domains.length; d++) {
            nodeDomains.push(item.domains[d]);
          }
          for (let f = 0; f < item.domainSuffixes.length; f++) {
            nodeSuffixes.push(item.domainSuffixes[f]);
          }
          for (let c = 0; c < item.ipCidrs.length; c++) {
            nodeCidrs.push(item.ipCidrs[c]);
          }
        }
        const normNodeDomains: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(nodeDomains, true);
        const normNodeSuffixes: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(nodeSuffixes, true);
        const normNodeCidrs: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(nodeCidrs, false);

        if (normNodeDomains.length > 0 || normNodeSuffixes.length > 0) {
          const nodeDomEntry: SingBoxHeadlessRuleEntry = {};
          if (normNodeDomains.length > 0) {
            nodeDomEntry.domain = normNodeDomains;
          }
          if (normNodeSuffixes.length > 0) {
            nodeDomEntry.domain_suffix = normNodeSuffixes;
          }
          const rsTag: string = `lf-svc-node-${g}`;
          ruleSets.push({
            type: 'inline',
            tag: rsTag,
            rules: [nodeDomEntry]
          });
          routeRules.push({
            rule_set: [rsTag],
            outbound: outTag
          });
          dnsRules.push({
            rule_set: [rsTag],
            action: 'route',
            server: dnsTag
          });
        }
        if (normNodeCidrs.length > 0) {
          const rsIpTag: string = `lf-svc-node-${g}-ip`;
          ruleSets.push({
            type: 'inline',
            tag: rsIpTag,
            rules: [{ ip_cidr: normNodeCidrs }]
          });
          routeRules.push({
            rule_set: [rsIpTag],
            outbound: outTag
          });
        }
      }

      // Priority 4B: Remaining enabled overseas services & shared dependencies (e.g. google_account_assets) -> primary proxy + dns-remote
      // Split domain rule-set (`lf-services-proxy`) and IP rule-set (`lf-services-proxy-ip`) strictly
      // so sing-box v1.14.9 DNS rules NEVER reference an ip_cidr rule-set!
      const svcResolvedFull: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(
        svcDoc,
        smartRouting.enabledServiceIds
      );
      const defaultOnlyServiceIds: Array<string> = [];
      for (let i = 0; i < svcResolvedFull.effectiveIds.length; i++) {
        const effId: string = svcResolvedFull.effectiveIds[i];
        if (!customAssignedServiceIds.has(effId)) {
          defaultOnlyServiceIds.push(effId);
        }
      }
      const defDomains: Array<string> = [];
      const defSuffixes: Array<string> = [];
      const defCidrs: Array<string> = [];
      for (let i = 0; i < defaultOnlyServiceIds.length; i++) {
        const item: ServiceRuleItem | null = SmartRoutingRules.findServiceItemById(svcDoc, defaultOnlyServiceIds[i]);
        if (item === null) {
          continue;
        }
        for (let d = 0; d < item.domains.length; d++) {
          defDomains.push(item.domains[d]);
        }
        for (let f = 0; f < item.domainSuffixes.length; f++) {
          defSuffixes.push(item.domainSuffixes[f]);
        }
        for (let c = 0; c < item.ipCidrs.length; c++) {
          defCidrs.push(item.ipCidrs[c]);
        }
      }
      const normDefDomains: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(defDomains, true);
      const normDefSuffixes: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(defSuffixes, true);
      const normDefCidrs: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(defCidrs, false);

      if (normDefDomains.length > 0 || normDefSuffixes.length > 0) {
        const svcDomainEntry: SingBoxHeadlessRuleEntry = {};
        if (normDefDomains.length > 0) {
          svcDomainEntry.domain = normDefDomains;
        }
        if (normDefSuffixes.length > 0) {
          svcDomainEntry.domain_suffix = normDefSuffixes;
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
      if (normDefCidrs.length > 0) {
        ruleSets.push({
          type: 'inline',
          tag: 'lf-services-proxy-ip',
          rules: [{ ip_cidr: normDefCidrs }]
        });
        routeRules.push({
          rule_set: ['lf-services-proxy-ip'],
          outbound: 'proxy'
        });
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

    const dnsBlock: SingBoxDnsConfig = {
      servers: dnsServers,
      final: dnsFinal
    };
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
