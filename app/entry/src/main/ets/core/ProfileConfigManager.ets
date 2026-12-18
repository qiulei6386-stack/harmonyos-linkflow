import { SplitTunnelMode } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import { VpnConfigRules } from '../common/VpnConfigRules';

export type AuthorizedProxyProtocol =
  | 'trojan'
  | 'vless'
  | 'vmess'
  | 'shadowsocks'
  | 'hysteria2'
  | 'tuic';

export type PowerProfileMode = 'normal' | 'power_save' | 'screen_off';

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
}

export interface DnsPolicyConfig {
  bootstrapServerIp: string;
  remoteDnsServer: string;
  remoteDnsType: 'tls' | 'https' | 'udp';
  bypassPrivateCidrs: boolean;
}

export interface TunRuntimeConfig {
  tunAddressCidr: string;
  mtu: number;
  stack: 'gvisor' | 'system' | 'mixed';
  splitMode: SplitTunnelMode;
  splitBundleNames: Array<string>;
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

export interface SingBoxDnsConfig {
  servers: Array<SingBoxDnsServerConfig>;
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
  utls?: SingBoxUTLSConfig;
  reality?: SingBoxRealityConfig;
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
  congestion_control?: string;
  tls?: SingBoxTlsConfig;
}

export interface SingBoxRouteRuleConfig {
  protocol?: string;
  action?: string;
  ip_is_private?: boolean;
  outbound?: string;
}

export interface SingBoxRouteConfig {
  auto_detect_interface: boolean;
  default_domain_resolver: string;
  final: string;
  rules: Array<SingBoxRouteRuleConfig>;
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

  public static validateProfile(profile: AuthorizedOutboundProfile): ConfigValidationResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    const server: string = profile.server.trim();

    if (server.length === 0) {
      errors.push('服务器地址不能为空（严禁在仓库或应用中预置默认节点）。');
    } else if (server.indexOf('://') >= 0 || /\s/.test(server)) {
      errors.push('服务器地址格式非法，仅填写域名或 IP，不要包含协议头或空格。');
    }

    if (!Number.isInteger(profile.serverPort) || profile.serverPort < 1 || profile.serverPort > 65535) {
      errors.push(`服务器端口超出 [1, 65535] 范围: ${profile.serverPort}`);
    }

    if (profile.credential.trim().length === 0) {
      errors.push('节点凭据（密码 / UUID）不能为空。');
    } else if (/vless:\/\//i.test(profile.credential)) {
      errors.push('节点链接请粘贴到专用导入框。');
    }

    const reality: RealityProfile | undefined = profile.reality;
    if (reality !== undefined) {
      if (profile.protocol !== 'vless' || !profile.tlsEnabled) {
        errors.push('REALITY 需要 VLESS 和 TLS。');
      }
      if (!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(profile.credential.trim())) {
        errors.push('VLESS 需要完整的 UUID。');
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
      const fingerprints: Array<string> = [
        'chrome', 'firefox', 'edge', 'safari', '360', 'qq', 'ios', 'android',
        'random', 'randomized', 'chrome_psk', 'chrome_psk_shuffle',
        'chrome_padding_psk_shuffle', 'chrome_pq', 'chrome_pq_psk'
      ];
      if (fingerprints.indexOf(reality.fingerprint) < 0) {
        errors.push('不支持此 uTLS 指纹，请检查节点设置。');
      }
    }

    if (profile.protocol === 'shadowsocks' && profile.cipherMethod.trim().length === 0) {
      errors.push('Shadowsocks 协议必须指定加密算法。');
    }

    if (!profile.tlsEnabled && (profile.protocol === 'trojan' || profile.protocol === 'hysteria2' || profile.protocol === 'tuic')) {
      errors.push(`${profile.protocol} 必须启用 TLS 传输安全保护。`);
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

  // Parse a single user-entered VLESS REALITY URI in memory. Never retain URI, fragment, or unknown fields.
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
        (transport !== 'tcp' && transport !== 'raw') ||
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
        flow: query.get('flow') ?? ''
      };
      profile.reality = reality;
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
    tunConfig: TunRuntimeConfig
  ): BuiltSingBoxConfig {
    const pVal: ConfigValidationResult = ProfileConfigManager.validateProfile(profile);
    const dtVal: ConfigValidationResult = ProfileConfigManager.validateDnsAndTun(dnsPolicy, tunConfig);
    const combinedErrors: Array<string> = pVal.errors.concat(dtVal.errors);
    const combinedWarnings: Array<string> = pVal.warnings.concat(dtVal.warnings);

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

    const proxyOutbound: SingBoxOutboundConfig = ProfileConfigManager.buildProxyOutbound(profile);
    const directOutbound: SingBoxOutboundConfig = {
      type: 'direct',
      tag: 'direct'
    };
    // sing-box 1.14+: protocol sniffing moved from inbound fields to explicit route rule action='sniff'
    // placed before protocol='dns' hijack-dns.
    const routeRules: Array<SingBoxRouteRuleConfig> = [
      { action: 'sniff' },
      { protocol: 'dns', action: 'hijack-dns' }
    ];
    if (dnsPolicy.bypassPrivateCidrs) {
      routeRules.push({ ip_is_private: true, outbound: 'direct' });
    }

    // sing-box 1.14+ deprecates setting detour='direct' on DNS servers when direct has no options.
    // Leaving detour unset routes bootstrap DNS directly through the protected physical interface.
    const bootstrapServer: SingBoxDnsServerConfig = {
      tag: 'dns-bootstrap',
      type: 'udp',
      server: dnsPolicy.bootstrapServerIp.trim()
    };
    const remoteServer: SingBoxDnsServerConfig = {
      tag: 'dns-remote',
      type: dnsPolicy.remoteDnsType,
      server: dnsPolicy.remoteDnsServer.trim(),
      detour: 'proxy',
      domain_resolver: 'dns-bootstrap'
    };
    const tunInbound: SingBoxTunInboundConfig = {
      type: 'tun',
      tag: 'tun-in',
      address: [tunConfig.tunAddressCidr],
      mtu: tunConfig.mtu,
      auto_route: false,
      strict_route: false,
      stack: tunConfig.stack
    };

    const configObj: SingBoxDocumentConfig = {
      log: {
        disabled: true,
        level: 'info',
        timestamp: true
      },
      certificate: {
        store: 'mozilla'
      },
      dns: {
        servers: [bootstrapServer, remoteServer],
        final: 'dns-remote'
      },
      inbounds: [tunInbound],
      outbounds: [proxyOutbound, directOutbound],
      route: {
        // Required in sing-box v1.14.9 so common/dialer/default.go invokes PlatformInterface.AutoDetectInterfaceControl(fd)
        // -> OH_NetConn_BindSocket + offline dial abort gate on every outbound socket.
        auto_detect_interface: true,
        default_domain_resolver: 'dns-bootstrap',
        final: 'proxy',
        rules: routeRules
      }
    };

    const jsonText: string = JSON.stringify(configObj, null, 2);
    const deepCheck: ConfigValidationResult = ProfileConfigManager.validateConfigJson(jsonText);
    return {
      valid: deepCheck.valid,
      isDryRunOnly: false,
      configJson: jsonText,
      sanitizedSummary: ProfileConfigManager.sanitizeProfileSummary(profile),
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

    const dnsCfg: SingBoxDnsConfig | undefined = parsed.dns;
    if (dnsCfg === undefined || !Array.isArray(dnsCfg.servers) || dnsCfg.servers.length === 0) {
      errors.push('dns.servers must contain at least one resolver');
    }

    const outbounds: Array<SingBoxOutboundConfig> | undefined = parsed.outbounds;
    if (!Array.isArray(outbounds) || outbounds.length === 0) {
      errors.push('outbounds must be non-empty');
    }

    const routeCfg: SingBoxRouteConfig | undefined = parsed.route;
    if (routeCfg === undefined) {
      errors.push('route section is required');
    } else {
      const rules: Array<SingBoxRouteRuleConfig> | undefined = routeCfg.rules;
      let hasHijackDns: boolean = false;
      if (Array.isArray(rules)) {
        for (let i = 0; i < rules.length; i++) {
          const r: SingBoxRouteRuleConfig = rules[i];
          if (r.action === 'hijack-dns' || r.protocol === 'dns') {
            hasHijackDns = true;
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
    return `${profile.protocol.toUpperCase()} server=${maskedServer.length > 0 ? maskedServer : '<unset>'}:${profile.serverPort} tls=${profile.tlsEnabled}${realityTag}`;
  }

  private static buildProxyOutbound(profile: AuthorizedOutboundProfile): SingBoxOutboundConfig {
    const server: string = profile.server.trim();
    const cred: string = profile.credential.trim();
    const sni: string = profile.serverName.trim().length > 0 ? profile.serverName.trim() : server;

    const tlsBlock: SingBoxTlsConfig = {
      enabled: profile.tlsEnabled,
      server_name: sni
    };

    if (profile.protocol === 'trojan') {
      return {
        type: 'trojan',
        tag: 'proxy',
        server: server,
        server_port: profile.serverPort,
        password: cred,
        tls: tlsBlock
      };
    }
    if (profile.protocol === 'vless') {
      const vless: SingBoxOutboundConfig = {
        type: 'vless',
        tag: 'proxy',
        server: server,
        server_port: profile.serverPort,
        uuid: cred,
        tls: tlsBlock
      };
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
      }
      return vless;
    }
    if (profile.protocol === 'vmess') {
      const vm: SingBoxOutboundConfig = {
        type: 'vmess',
        tag: 'proxy',
        server: server,
        server_port: profile.serverPort,
        uuid: cred,
        security: 'auto',
        alter_id: profile.alterId
      };
      if (profile.tlsEnabled) {
        vm.tls = tlsBlock;
      }
      return vm;
    }
    if (profile.protocol === 'hysteria2') {
      return {
        type: 'hysteria2',
        tag: 'proxy',
        server: server,
        server_port: profile.serverPort,
        password: cred,
        tls: tlsBlock
      };
    }
    if (profile.protocol === 'tuic') {
      return {
        type: 'tuic',
        tag: 'proxy',
        server: server,
        server_port: profile.serverPort,
        uuid: cred,
        congestion_control: 'bbr',
        tls: tlsBlock
      };
    }

    return {
      type: 'shadowsocks',
      tag: 'proxy',
      server: server,
      server_port: profile.serverPort,
      method: profile.cipherMethod.trim(),
      password: cred
    };
  }
}
