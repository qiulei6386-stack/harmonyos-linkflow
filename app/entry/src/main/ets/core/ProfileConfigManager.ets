import { SplitTunnelMode } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import { SplitScopeFingerprint } from '../common/SplitScopeFingerprint';
import { VpnConfigRules } from '../common/VpnConfigRules';
import type { TunParityResult } from '../common/VpnConfigRules';
import { MiniBoxRoutingCompiler } from './MiniBoxRoutingCompiler';
import type { MiniRoutingCompileResult, MiniRoutingExit, MiniRoutingPlan, MiniRoutingRefusal } from './MiniBoxRoutingCompiler';
import type { StoredProfileMeta } from './ProfileStore';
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
 * The most other exits (nodes services are assigned to, besides the primary node) one mini-box document may
 * carry. Must match Go maxMiniExits (core/linkflow-singbox/pkg/engine/mini_select.go).
 */
export const MINI_MAX_EXITS: number = 8;

/** This core's own outbound type: the node in use, and those that may take its place (Go nodeFailover). */
export const FAILOVER_OUTBOUND_TYPE: string = 'failover';
/** Go maxFailoverNodes, less the node itself. */
export const MAX_SESSION_BACKUPS: number = 8;

/**
 * IPv4/IPv6 coverage of one connection, fixed when it starts (auto-recovery keeps it).
 * - IPv4 only: the tunnel DNS filters AAAA responses for app queries, and both cores take the IPv6
 *   addresses out of HTTPS/SVCB records (core/linkflow-singbox resolver_singbox.go). Literal addresses and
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

interface MiniInbound {
  type: string;
  mtu: number;
  address: Array<string>;
}

/** One node of a mini-box document (Go miniNodeRequest). Each protocol sets its own fields and no others. */
interface MiniNodeFields {
  protocol: string;
  server: string;
  server_port: number;
  server_name?: string;
  password?: string;
  uuid?: string;
  flow?: string;
  reality_public_key?: string;
  reality_short_id?: string;
  utls_fingerprint?: string;
  method?: string;
  security?: string;
  tls?: boolean;
  obfs_password?: string;
  up_mbps?: number;
  down_mbps?: number;
  alpn?: string;
  congestion_control?: string;
  udp_relay_mode?: string;
  ws_path?: string;
  ws_host?: string;
  ws_early_data?: number;
  ws_early_data_header?: string;
  grpc?: boolean;
  grpc_service_name?: string;
}

interface MiniRequest extends MiniNodeFields {
  linkflow_core: string;
  policy: string;
  dns_ip: string;
  local_dns_ip: string;
  bypass_private: boolean;
  inbounds: Array<MiniInbound>;
  routing?: MiniRoutingPlan;
  outbounds?: Array<MiniExitRequest>;
  /** The node's own name, and the nodes that may take its place, in the user's order (Go parseMiniBackups). */
  tag?: string;
  backups?: Array<MiniExitRequest>;
}

/** Another node of a smart-routing document, under the exit tag its plan's rules use (Go miniExitRequest). */
interface MiniExitRequest extends MiniNodeFields {
  tag: string;
}

/**
 * What one mini-box session runs on: the inputs buildSingBoxConfig gets for the same connection. The node,
 * DNS, TUN, the smart-routing selection with its node assignments, the rule pack's service table and its
 * fixed-version rule files, and whether other nodes or Clash groups would be needed.
 */
export interface MiniBoxRunInput {
  profile: AuthorizedOutboundProfile;
  dns: DnsPolicyConfig;
  tun: TunRuntimeConfig;
  selection: SmartRoutingSelection;
  serviceGroups: ServiceGroupsDocument | undefined;
  cnDomainsPath: string;
  cnIpPath: string;
  /** Other nodes the session needs (extra outbounds for app or service bindings). */
  hasExtraNodes: boolean;
  usesClashGroups: boolean;
  /**
   * Those other nodes with their parameters, as the connect path gives them to sing-box. With them, a smart
   * policy may send a service through its assigned node (several exits); without them, as before, any other
   * node refuses the plan.
   */
  extraNodes?: Array<ExtraOutboundProfileEntry>;
  /** The user's backups for the node (sessionBackups). One mini-box cannot use is left out and never refuses the plan. */
  backups?: Array<ExtraOutboundProfileEntry>;
}

/**
 * Why mini-box cannot run a session. Never a reason to switch core, drop a rule or go direct.
 * exit_limit: one other exit more than MINI_MAX_EXITS with this candidate as the primary, while an assigned node
 * as the primary would need one fewer (the candidate's alone). too_many_exits: more than MINI_MAX_EXITS for any
 * primary node. assigned_missing: a node a service is assigned to cannot be read any more (deleted, or the
 * assignment is incomplete); the page names neither the node nor the reason the store gave.
 */
export type MiniBoxRefusal = 'node' | 'dns' | 'mtu' | 'custom_rules' | 'service_groups' | 'binding_mismatch' |
  'missing_service' | 'exit_node' | 'exit_private' | 'exit_limit' | 'too_many_exits' | 'assigned_missing' | MiniRoutingRefusal;

export interface MiniBoxRunPlan {
  /** The document Go parseMini reads; '' whenever refusals is not empty. */
  configJson: string;
  /** The backups the document carries. */
  backups?: Array<ExtraOutboundProfileEntry>;
  refusals: Array<MiniBoxRefusal>;
  /** Names or address ranges mini-box cannot express, for the prompt. */
  rejectedPatterns: Array<string>;
  /**
   * Set with exit_limit: the assigned nodes (profile IDs) this plan's rules use as other exits, as the compiler
   * resolved them (valid, distinct, really used). Only one of them as the primary node needs one exit fewer;
   * any other candidate is refused the same way, so a node selection need not check it.
   */
  exitLimitNodes?: Array<string>;
}

/**
 * What a node selection can know about every candidate before reading or port-testing any of them: the nodes
 * the services' assignments really need (miniBoxNeededNodes), and what that means for the exit limit. Built
 * from the same selection and rule pack the per-candidate check plans with, so it never excludes a candidate
 * that check would accept. Not known (nothing excluded) when the selection or the rule pack cannot tell.
 */
export interface MiniBoxCandidateScope {
  known: boolean;
  /** The needed nodes, each once, in the order their winning rules name them. */
  needed: Array<string>;
  /** Only these candidates can keep within MINI_MAX_EXITS other exits; null when any candidate can. */
  onlyAmong: Array<string> | null;
  /** No candidate can: more than MINI_MAX_EXITS + 1 different nodes are needed. */
  refusedForEvery: boolean;
}

/** Why a node selection found nothing mini-box can run, for a plain prompt (describeMiniBoxNoRunnable). */
export type MiniBoxNoRunnableKind = 'node' | 'exit_limit' | 'too_many_exits' | 'assigned_missing';

export interface BuiltSingBoxConfig {
  valid: boolean;
  isDryRunOnly: boolean;
  configJson: string;
  /** The backups the document carries. */
  backups?: Array<ExtraOutboundProfileEntry>;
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
  reverse_mapping?: boolean;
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

  public static miniBoxCompatible(profile: AuthorizedOutboundProfile, policy: string, mtu: number,
    hasCustomRules: boolean): boolean {
    return ProfileConfigManager.miniBoxNodeCompatible(profile) &&
      policy === 'global_proxy' && mtu >= 1280 && mtu <= 1500 && !hasCustomRules;
  }

  /** The Shadowsocks ciphers mini-box runs: authenticated ones only (Go miniShadowsocksMethods). */
  private static readonly MINI_SHADOWSOCKS_METHODS: ReadonlyArray<string> = [
    'aes-128-gcm', 'aes-192-gcm', 'aes-256-gcm', 'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305',
    '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305'
  ];

  /** A server mini-box can reach: an IPv4 address, or a host name it resolves for each network (Go parseMiniServer). */
  private static miniServerFits(server: string): boolean {
    if (VpnConfigRules.isValidIpv4Address(server)) {
      return true;
    }
    // Two labels at least, and a last one that is no number: nothing that merely looks like an address.
    return ProfileConfigManager.isDomain(server) && /\.[a-z0-9-]*[a-z-][a-z0-9-]*$/i.test(server);
  }

  /** The TLS server name, as buildProxyOutbound picks it: the node's own, or its server when that is a name. */
  private static miniServerName(profile: AuthorizedOutboundProfile): string {
    const own: string = profile.serverName.trim();
    const server: string = profile.server.trim();
    return own.length > 0 || VpnConfigRules.isValidIpv4Address(server) ? own : server;
  }

  /** The VMess cipher a document names; an empty one means auto, as in the sing-box documents. */
  private static miniVmessSecurity(cipherMethod: string): string {
    const method: string = cipherMethod.trim();
    return method.length > 0 ? method : 'auto';
  }

  /** none and zero leave the traffic readable unless TLS carries it; the legacy cipher is not run at all. */
  private static miniVmessSecurityFits(security: string, tlsEnabled: boolean): boolean {
    return security === 'auto' || security === 'aes-128-gcm' || security === 'chacha20-poly1305' ||
      (tlsEnabled && (security === 'none' || security === 'zero'));
  }

  /** A stated bandwidth: none, or whole Mbit/s up to Go's miniMaxMbps. */
  private static miniMbpsFits(value: number | undefined): boolean {
    return value === undefined || value <= 0 || (Number.isInteger(value) && value <= 100000);
  }

  /** Hysteria2 with Salamander or no obfuscation. It always speaks h3, so an ALPN list only has to allow that. */
  private static miniHysteria2Fits(obfsType: string | undefined, upMbps: number | undefined, downMbps: number | undefined,
    alpn: Array<string> | undefined): boolean {
    const obfs: string = (obfsType ?? '').trim();
    return (obfs.length === 0 || obfs === 'salamander') &&
      ProfileConfigManager.miniMbpsFits(upMbps) && ProfileConfigManager.miniMbpsFits(downMbps) &&
      (alpn === undefined || alpn.length === 0 || alpn.indexOf('h3') >= 0);
  }

  /** TUIC's options with the defaults buildProxyOutbound gives them. */
  private static miniTuicCongestion(value: string | undefined): string {
    const own: string = (value ?? '').trim();
    return own.length > 0 ? own : 'bbr';
  }

  private static miniTuicRelay(value: string | undefined): string {
    const own: string = (value ?? '').trim();
    return own.length > 0 ? own : 'native';
  }

  private static miniTuicAlpn(alpn: Array<string> | undefined): Array<string> {
    return alpn !== undefined && alpn.length > 0 ? alpn : ['h3'];
  }

  private static miniTuicFits(congestion: string | undefined, relay: string | undefined, alpn: Array<string> | undefined): boolean {
    const control: string = ProfileConfigManager.miniTuicCongestion(congestion);
    const mode: string = ProfileConfigManager.miniTuicRelay(relay);
    const names: Array<string> = ProfileConfigManager.miniTuicAlpn(alpn);
    return (control === 'bbr' || control === 'cubic' || control === 'new_reno') && (mode === 'native' || mode === 'quic') &&
      ProfileConfigManager.miniAlpnFits(names);
  }

  /** Protocol names for TLS: at most four, in the letters Go's miniALPN takes. */
  private static miniAlpnFits(names: Array<string>): boolean {
    return names.length <= 4 && names.every((name: string): boolean => /^[A-Za-z0-9._\/-]{1,32}$/.test(name));
  }

  /**
   * What AnyTLS, Trojan, VMess and VLESS may ask of TLS: a browser's client hello and an ALPN list, as subscriptions
   * usually write them. A WebSocket needs http/1.1 and gRPC h2, which Go then offers alone: inside either (carried) the
   * list is neither checked nor written.
   */
  private static miniTlsFits(fingerprint: string | undefined, alpn: Array<string> | undefined, carried: boolean): boolean {
    const browser: string = (fingerprint ?? '').trim().toLowerCase();
    return (browser.length === 0 || ProfileConfigManager.VALID_UTLS_FINGERPRINTS.indexOf(browser) >= 0) &&
      (carried || ProfileConfigManager.miniAlpnFits(alpn ?? []));
  }

  /** The WebSocket path buildSingBoxTransport names, with the slash sing-box puts in front of one without it. */
  private static miniWsPath(path: string): string {
    const own: string = path.trim();
    return own.startsWith('/') ? own : `/${own}`;
  }

  private static miniWsEarlyHeader(name: string | undefined): string {
    const own: string = (name ?? '').trim();
    return own.length > 0 ? own : 'Sec-WebSocket-Protocol';
  }

  /** Early data: none, or whole bytes in a header HTTP can carry. */
  private static miniWsEarlyFits(bytes: number | undefined, header: string | undefined): boolean {
    return bytes === undefined || bytes <= 0 || (Number.isInteger(bytes) && bytes <= 65535 &&
      /^[A-Za-z0-9-]{1,64}$/.test(ProfileConfigManager.miniWsEarlyHeader(header)));
  }

  /** The transports each protocol has in mini-box besides plain TCP: a WebSocket, and for VLESS also gRPC. */
  private static miniTransportOf(protocol: string, type: string): boolean {
    return (type === 'ws' && (protocol === 'trojan' || protocol === 'vmess' || protocol === 'vless')) ||
      (type === 'grpc' && protocol === 'vless');
  }

  /** The transports mini-box runs, with what they may carry (Go miniWebsocket and miniGRPC). */
  private static miniTransportFits(protocol: string, tp: TransportProfile | undefined): boolean {
    if (tp === undefined || tp.type === 'tcp') {
      return true;
    }
    if (!ProfileConfigManager.miniTransportOf(protocol, tp.type)) {
      return false;
    }
    if (tp.type === 'grpc') {
      // Servers disagree on how other letters are written in the path. An empty name is one sing-box takes too.
      return /^[A-Za-z0-9._-]{0,255}$/.test(tp.serviceName.trim());
    }
    const path: string = ProfileConfigManager.miniWsPath(tp.path);
    const host: string = tp.host.trim();
    return path.length <= 1024 && /^\/(?:[!-$&-~]|%[0-9A-Fa-f]{2})*$/.test(path) &&
      (host.length === 0 || /^[A-Za-z0-9._:-]{1,255}$/.test(host)) &&
      ProfileConfigManager.miniWsEarlyFits(tp.maxEarlyData, tp.earlyDataHeaderName);
  }

  /** What Hysteria2 and TUIC need beyond verified TLS (Go miniHysteria2Options / miniTUICOptions). */
  private static miniQuicNodeFits(profile: AuthorizedOutboundProfile): boolean {
    if (profile.protocol === 'tuic') {
      const tuic: TuicOptions | undefined = profile.tuic;
      return ProfileConfigManager.isMiniUuid(profile.credential) &&
        ProfileConfigManager.miniTuicFits(tuic?.congestionControl, tuic?.udpRelayMode, profile.alpn);
    }
    const hy2: Hysteria2Options | undefined = profile.hysteria2;
    return ProfileConfigManager.miniHysteria2Fits(hy2?.obfsType, hy2?.upMbps, hy2?.downMbps, profile.alpn) &&
      (hy2 === undefined || hy2.obfsType.trim().length === 0 || hy2.obfsPassword.trim().length > 0);
  }

  /**
   * The nodes mini-box's adapters run, by IPv4 address or host name, with full verification: Trojan
   * over TLS (TCP, and UDP as Trojan's own UDP frames), VLESS over REALITY (TCP/RAW, optionally
   * xtls-rprx-vision; UDP as XUDP, one session per flow), Shadowsocks with an AEAD or 2022 cipher and no plugin
   * (UDP as its own datagrams), VMess over plain or TLS TCP with alterId 0, over QUIC Hysteria2 (Salamander or no
   * obfuscation) and TUIC (always without 0-RTT), and AnyTLS with its ALPN list and TLS fingerprint (UDP over
   * TCP); Trojan, VMess and VLESS over plain TLS also with an ALPN list, a TLS fingerprint or inside a WebSocket, VLESS
   * over either also inside gRPC; with the same checks validateProfile applies. Other transports, other flows, Vision
   * inside a transport, VLESS without TLS (it encrypts nothing itself), REALITY inside a WebSocket, uTLS and ALPN
   * overrides elsewhere, and skipped certificate checks stay with sing-box. Must match Go parseMini / miniNode.
   */
  public static miniBoxNodeCompatible(profile: AuthorizedOutboundProfile): boolean {
    if (!ProfileConfigManager.miniServerFits(profile.server.trim()) ||
      !Number.isInteger(profile.serverPort) || profile.serverPort < 1 || profile.serverPort > 65535 ||
      profile.credential.trim().length === 0 ||
      !ProfileConfigManager.miniTransportFits(profile.protocol, profile.transport)) {
      return false;
    }
    if (profile.protocol === 'shadowsocks') {
      const method: string = profile.cipherMethod.trim();
      const credential: string = profile.credential.trim();
      return ProfileConfigManager.MINI_SHADOWSOCKS_METHODS.indexOf(method) >= 0 &&
        (profile.ssPlugin === undefined || profile.ssPlugin.plugin.trim().length === 0) &&
        (!method.startsWith('2022-') || (credential.split(':').length <= 8 &&
          ProfileConfigManager.isValidSs2022Credential(method, credential)));
    }
    if (profile.tlsInsecure === true) {
      return false;
    }
    const reality: RealityProfile | undefined = profile.reality;
    const sni: string = ProfileConfigManager.miniServerName(profile);
    const ownTls: boolean = reality === undefined && (profile.flow ?? '').length === 0;
    const plainTls: boolean = ownTls && (profile.utlsFingerprint ?? '').length === 0;
    const webSocket: boolean = profile.transport !== undefined && profile.transport.type === 'ws';
    if (profile.protocol === 'hysteria2' || profile.protocol === 'tuic') {
      return plainTls && profile.tlsEnabled && ProfileConfigManager.isDomain(sni) && !/^[0-9.]+$/.test(sni) &&
        ProfileConfigManager.miniQuicNodeFits(profile);
    }
    if (profile.protocol === 'anytls') {
      return ownTls && profile.tlsEnabled && ProfileConfigManager.isDomain(sni) && !/^[0-9.]+$/.test(sni) &&
        ProfileConfigManager.miniTlsFits(profile.utlsFingerprint, profile.alpn, false);
    }
    if (profile.protocol === 'vmess') {
      // With TLS off its fingerprint and ALPN list mean nothing, here as in sing-box.
      return ownTls && profile.alterId === 0 && ProfileConfigManager.isMiniUuid(profile.credential) &&
        ProfileConfigManager.miniVmessSecurityFits(ProfileConfigManager.miniVmessSecurity(profile.cipherMethod), profile.tlsEnabled) &&
        (!profile.tlsEnabled || (ProfileConfigManager.isDomain(sni) && !/^[0-9.]+$/.test(sni) &&
          ProfileConfigManager.miniTlsFits(profile.utlsFingerprint, profile.alpn, webSocket)));
    }
    if (!profile.tlsEnabled || !ProfileConfigManager.isDomain(sni)) {
      return false;
    }
    if (profile.protocol === 'trojan') {
      // An address as the TLS name runs only without these options, as before.
      const plain: boolean = !webSocket && (profile.utlsFingerprint ?? '').trim().length === 0 && (profile.alpn ?? []).length === 0;
      return ownTls && (plain || (!/^[0-9.]+$/.test(sni) &&
        ProfileConfigManager.miniTlsFits(profile.utlsFingerprint, profile.alpn, webSocket)));
    }
    if (profile.protocol !== 'vless') {
      return false;
    }
    const grpc: boolean = profile.transport !== undefined && profile.transport.type === 'grpc';
    const carried: boolean = webSocket || grpc;
    if (reality === undefined) {
      const flow: string = (profile.flow ?? '').trim();
      return ProfileConfigManager.isMiniUuid(profile.credential) && !/^[0-9.]+$/.test(sni) &&
        (flow.length === 0 || (flow === 'xtls-rprx-vision' && !carried)) &&
        ProfileConfigManager.miniTlsFits(profile.utlsFingerprint, profile.alpn, carried);
    }
    // REALITY shows the browser's own ALPN list, in sing-box too. Inside gRPC, which needs its h2, a list changes nothing.
    if (webSocket || ((profile.alpn ?? []).length > 0 && !grpc)) {
      return false;
    }
    const topLevelFingerprint: string = (profile.utlsFingerprint ?? '').trim().toLowerCase();
    const topLevelFlow: string = (profile.flow ?? '').trim();
    // REALITY needs the node's own server name, as validateProfile requires: the server's name never stands in.
    return ProfileConfigManager.isMiniUuid(profile.credential) && profile.serverName.trim().length > 0 && !/^[0-9.]+$/.test(sni) &&
      /^[A-Za-z0-9_-]{43}$/.test(reality.publicKey) && /^([0-9a-f]{2}){0,8}$/i.test(reality.shortId) &&
      (reality.flow === '' || (reality.flow === 'xtls-rprx-vision' && !carried)) &&
      (topLevelFlow.length === 0 || topLevelFlow === reality.flow) &&
      ProfileConfigManager.VALID_UTLS_FINGERPRINTS.indexOf(reality.fingerprint) >= 0 &&
      (topLevelFingerprint.length === 0 || topLevelFingerprint === reality.fingerprint);
  }

  /** A full UUID other than the nil one (Go miniVLESSUUID). */
  private static isMiniUuid(credential: string): boolean {
    return ProfileConfigManager.isUuid(credential) && !/^0{8}-0{4}-0{4}-0{4}-0{12}$/.test(credential.trim());
  }

  /**
   * What a saved node record (non-sensitive metadata only, nothing read from the vault) already rules out
   * for mini-box: another protocol, a transport the protocol does not have there (miniTransportOf), and for each
   * protocol what miniBoxNodeCompatible refuses and the record carries: TLS off, unusable ALPN lists or skipped certificate
   * checks, Trojan or VMess with REALITY, an unknown fingerprint or a flow, VLESS with a flow or fingerprint
   * mini-box does not run or REALITY inside a WebSocket, a Shadowsocks cipher or plugin, a VMess cipher or alterId, Hysteria2's obfuscation,
   * TUIC's options, AnyTLS's fingerprint. A field the record does not carry rules out nothing, and a record that passes still gets the full miniBoxNodeCompatible check
   * (address, server name, keys) when its turn comes. Selections use it to skip clear misfits before any
   * parameter is read or any port is tested.
   */
  public static miniBoxMetaCompatible(meta: StoredProfileMeta): boolean {
    const port: number = meta.serverPort;
    const transport: string = meta.transportType ?? 'tcp';
    const webSocket: boolean = transport === 'ws';
    const carried: boolean = transport !== 'tcp';
    if (!Number.isInteger(port) || port < 1 || port > 65535 ||
      (carried && !ProfileConfigManager.miniTransportOf(meta.protocol, transport)) ||
      (webSocket && !ProfileConfigManager.miniWsEarlyFits(meta.wsMaxEarlyData, meta.wsEarlyDataHeaderName))) {
      return false;
    }
    const cipher: string = typeof meta.cipherMethod === 'string' ? meta.cipherMethod.trim() : '';
    if (meta.protocol === 'shadowsocks') {
      return (cipher.length === 0 || ProfileConfigManager.MINI_SHADOWSOCKS_METHODS.indexOf(cipher) >= 0) &&
        (meta.ssPluginName === undefined || meta.ssPluginName.trim().length === 0);
    }
    if (meta.tlsInsecure === true) {
      return false;
    }
    // ProfileStore.resolveProfileForConnect rebuilds the node from these same fields: REALITY takes its flow
    // and fingerprint (empty: chrome) from them, the others carry them as their own. Compared exactly as
    // miniBoxNodeCompatible compares the rebuilt node, so no runnable node is ever ruled out here.
    const flow: string = typeof meta.flow === 'string' ? meta.flow : '';
    const fingerprint: string = typeof meta.utlsFingerprint === 'string' ? meta.utlsFingerprint : '';
    const ownTls: boolean = meta.hasReality !== true && flow.length === 0;
    const plainTls: boolean = ownTls && fingerprint.length === 0;
    if (meta.protocol === 'hysteria2') {
      return plainTls && meta.tlsEnabled === true &&
        ProfileConfigManager.miniHysteria2Fits(meta.hy2ObfsType, meta.hy2UpMbps, meta.hy2DownMbps, meta.alpn);
    }
    if (meta.protocol === 'tuic') {
      return plainTls && meta.tlsEnabled === true &&
        ProfileConfigManager.miniTuicFits(meta.tuicCongestionControl, meta.tuicUdpRelayMode, meta.alpn);
    }
    if (meta.protocol === 'anytls') {
      return ownTls && meta.tlsEnabled === true && ProfileConfigManager.miniTlsFits(fingerprint, meta.alpn, false);
    }
    if (meta.protocol === 'vmess') {
      return ownTls && (meta.alterId === undefined || meta.alterId === 0) &&
        (meta.tlsEnabled !== true || ProfileConfigManager.miniTlsFits(fingerprint, meta.alpn, webSocket)) &&
        ProfileConfigManager.miniVmessSecurityFits(ProfileConfigManager.miniVmessSecurity(cipher), meta.tlsEnabled === true);
    }
    if (meta.tlsEnabled !== true) {
      return false;
    }
    if (meta.protocol === 'trojan') {
      return ownTls && ProfileConfigManager.miniTlsFits(fingerprint, meta.alpn, webSocket);
    }
    if (meta.protocol !== 'vless') {
      return false;
    }
    if (meta.hasReality !== true) {
      return (flow.trim().length === 0 || (flow.trim() === 'xtls-rprx-vision' && !carried)) &&
        ProfileConfigManager.miniTlsFits(fingerprint, meta.alpn, carried);
    }
    return !webSocket && (carried || meta.alpn === undefined || meta.alpn.length === 0) &&
      (flow.length === 0 || (flow === 'xtls-rprx-vision' && !carried)) &&
      (fingerprint.length === 0 || ProfileConfigManager.VALID_UTLS_FINGERPRINTS.indexOf(fingerprint) >= 0);
  }

  /**
   * The global-proxy document only (no service table or rule files given): smart routing is refused here.
   * Connections and pre-checks use planMiniBoxRun, which also compiles smart routing.
   */
  public static buildMiniBoxConfig(profile: AuthorizedOutboundProfile, dns: DnsPolicyConfig, tun: TunRuntimeConfig,
    selection: SmartRoutingSelection | undefined, hasExtraNodes: boolean): string {
    if (selection === undefined) {
      return '';
    }
    return ProfileConfigManager.planMiniBoxRun({
      profile: profile, dns: dns, tun: tun, selection: selection, serviceGroups: undefined, cnDomainsPath: '',
      cnIpPath: '', hasExtraNodes: hasExtraNodes, usesClashGroups: false
    }).configJson;
  }

  /**
   * The one mini-box planner: the controller's connect, recovery and rebuild paths and Index's pre-checks
   * (core choice, switch, failover, smart pick) all build the document here, so they agree.
   * - Global proxy runs without a plan, as before: other nodes, Clash groups and custom rules are refused.
   * - The two smart policies compile the selection with MiniBoxRoutingCompiler against the rule pack's
   *   service table and fixed-version rule files; services may be assigned to the primary node only.
   * Anything mini-box cannot run is refused with its reasons; nothing is approximated.
   */
  public static planMiniBoxRun(input: MiniBoxRunInput): MiniBoxRunPlan {
    const usable: Array<ExtraOutboundProfileEntry> = input.usesClashGroups ? [] :
      ProfileConfigManager.sessionBackups(input.profile.profileId, input.backups).filter(
        (b: ExtraOutboundProfileEntry): boolean => ProfileConfigManager.miniBoxNodeCompatible(b.profile) &&
          !SmartRoutingRules.isPrivateIp(b.profile.server) && b.profile.server.trim() !== '255.255.255.255');
    if (usable.length > 0) {
      const plan: MiniBoxRunPlan = ProfileConfigManager.planMiniBoxNodes(input, usable);
      if (plan.refusals.length === 0) {
        plan.backups = usable;
        return plan;
      }
    }
    // Backups are never a reason to refuse, and what is refused without them has the same reasons as ever.
    return ProfileConfigManager.planMiniBoxNodes(input, []);
  }

  /** The user's backups for a node: each once, in the user's order, never the node itself, at most MAX_SESSION_BACKUPS. */
  public static sessionBackups(primaryProfileId: string, backups: Array<ExtraOutboundProfileEntry> | undefined): Array<ExtraOutboundProfileEntry> {
    const kept: Array<ExtraOutboundProfileEntry> = [];
    const seen: Set<string> = new Set<string>([SmartRoutingRules.buildOutboundTagForProfile(primaryProfileId)]);
    const given: Array<ExtraOutboundProfileEntry> = backups ?? [];
    for (let i = 0; i < given.length && kept.length < MAX_SESSION_BACKUPS; i++) {
      if (given[i].profileId.length > 0 && !seen.has(given[i].outboundTag)) {
        seen.add(given[i].outboundTag);
        kept.push(given[i]);
      }
    }
    return kept;
  }

  /** One document: with backups, a service assigned to the node itself keeps to it whoever takes its place for the rest. */
  private static planMiniBoxNodes(input: MiniBoxRunInput, backups: Array<ExtraOutboundProfileEntry>): MiniBoxRunPlan {
    const refusals: Array<MiniBoxRefusal> = [];
    let rejected: Array<string> = [];
    const refuse = (code: MiniBoxRefusal): void => {
      if (refusals.indexOf(code) < 0) {
        refusals.push(code);
      }
    };
    const profile: AuthorizedOutboundProfile = input.profile;
    const selection: SmartRoutingSelection = input.selection;
    if (!ProfileConfigManager.miniBoxNodeCompatible(profile)) {
      refuse('node');
    }
    if (input.dns.remoteDnsType !== 'tls' || !VpnConfigRules.isValidIpv4Address(input.dns.remoteDnsServer.trim())) {
      refuse('dns');
    }
    if (input.tun.mtu < 1280 || input.tun.mtu > 1500) {
      refuse('mtu');
    }
    let routing: MiniRoutingPlan | null = null;
    const exits: Array<MiniExitRequest> = [];
    let exitLimitNodes: Array<string> | undefined = undefined;
    if (selection.routingPolicy === 'global_proxy') {
      if (input.hasExtraNodes) {
        refuse('extra_nodes');
      }
      if (input.usesClashGroups) {
        refuse('clash_groups');
      }
      if ((selection.serviceOutboundAssignments ?? []).length > 0 || selection.userDirectDomains.length > 0 ||
        selection.userProxyDomains.length > 0 || (selection.userDirectExactDomains ?? []).length > 0 ||
        (selection.userProxyExactDomains ?? []).length > 0) {
        refuse('custom_rules');
      }
    } else if (input.serviceGroups === undefined) {
      refuse('service_groups');
    } else if (!SmartRoutingRules.coversRequestedServices(input.serviceGroups, selection)) {
      refuse('missing_service');
    } else {
      // Other nodes: each one mini-box runs (the same check as the primary node) may carry the services
      // assigned to it; one it cannot run refuses the session, never moving its services elsewhere.
      const extras: Array<ExtraOutboundProfileEntry> | undefined = input.extraNodes ??
        (backups.length > 0 && !input.hasExtraNodes ? [] : undefined);
      let exitIds: Array<string> | undefined = undefined;
      if (extras !== undefined) {
        exitIds = backups.length > 0 ? [profile.profileId] : [];
        for (let i = 0; i < extras.length; i++) {
          if (extras[i].profileId === profile.profileId) {
            continue;
          }
          if (!ProfileConfigManager.miniBoxNodeCompatible(extras[i].profile)) {
            refuse('exit_node');
            continue;
          }
          exitIds.push(extras[i].profileId);
        }
      }
      const compiled: MiniRoutingCompileResult = MiniBoxRoutingCompiler.compile({
        selection: selection, serviceGroups: input.serviceGroups, primaryProfileId: backups.length > 0 ? '' : profile.profileId,
        simpleSmartScope: SmartRoutingRules.isSimpleSmartScope(input.tun.splitMode, selection.routingPolicy,
          input.tun.splitBundleNames),
        bypassPrivateCidrs: input.dns.bypassPrivateCidrs, cnDomainsPath: input.cnDomainsPath, cnIpPath: input.cnIpPath,
        hasExtraNodes: input.hasExtraNodes, usesClashGroups: input.usesClashGroups, exitProfileIds: exitIds
      });
      for (let i = 0; i < compiled.refusals.length; i++) {
        refuse(compiled.refusals[i]);
      }
      rejected = compiled.rejectedPatterns.slice();
      routing = compiled.plan;
      const used: Array<MiniRoutingExit> = compiled.exits ?? [];
      for (let i = 0; i < used.length; i++) {
        const usedId: string = used[i].profileId;
        const node: AuthorizedOutboundProfile | undefined = usedId === profile.profileId ? profile : (extras !== undefined
          ? extras.find((e: ExtraOutboundProfileEntry): boolean => e.profileId === usedId)?.profile : undefined);
        if (node === undefined) {
          refuse('designated_node');
        } else if (SmartRoutingRules.isPrivateIp(node.server) || node.server.trim() === '255.255.255.255') {
          // Go parseMiniExits rejects a private address as a secondary exit.
          // Check only emitted assignments. This node may still be a valid primary.
          refuse('exit_private');
        } else {
          exits.push(ProfileConfigManager.miniExitJson(used[i].tag, node));
        }
      }
      if (used.length > MINI_MAX_EXITS) {
        // Go parseMini takes at most MINI_MAX_EXITS other nodes, and a node the services are assigned to needs
        // no exit when it is the primary itself. One too many while this candidate carries none of the assigned
        // services: one of the assigned nodes, as the primary, needs one fewer and may pass (the candidate's
        // refusal alone). More, or one too many while this candidate is already one of them: every primary.
        // Whether the candidate carries one is read from the rules that won (miniBoxNeededNodes, the winners the
        // compiler emits), never from the raw assignment list: a node whose services are all shadowed by
        // higher-priority rules needs no exit and saves none as the primary.
        const primaryId: string = profile.profileId.trim();
        const carries: boolean = ProfileConfigManager.miniBoxNeededNodes(selection, input.serviceGroups).indexOf(primaryId) >= 0;
        if (used.length === MINI_MAX_EXITS + 1 && !carries) {
          refuse('exit_limit');
          // Exactly these nodes can be the primary within the limit: a selection checks no other candidate.
          exitLimitNodes = used.map((u: MiniRoutingExit): string => u.profileId);
        } else {
          refuse('too_many_exits');
        }
      }
    }
    if (refusals.length > 0) {
      const refusedPlan: MiniBoxRunPlan = { configJson: '', refusals: refusals, rejectedPatterns: rejected };
      if (exitLimitNodes !== undefined) {
        refusedPlan.exitLimitNodes = exitLimitNodes;
      }
      return refusedPlan;
    }
    return {
      configJson: ProfileConfigManager.miniRequestJson(profile, input.dns, input.tun, selection, routing, exits, backups),
      refusals: [],
      rejectedPatterns: []
    };
  }

  /**
   * The nodes a smart-routing selection's service assignments really need: each node whose assigned service
   * wins at least one name or address rule under the rule pack's priority (the winners MiniBoxRoutingCompiler
   * emits), each once. A node serving several services counts once; a node whose services are all shadowed by
   * higher-priority rules, a later duplicate assignment of a service, an assignment without a node and a
   * service the pack lacks count for nothing. The same for every candidate primary node. Pure: reads no node.
   */
  public static miniBoxNeededNodes(selection: SmartRoutingSelection, serviceGroups: ServiceGroupsDocument): Array<string> {
    return SmartRoutingRules.winningAssignedProfileIds(SmartRoutingRules.compileServiceRulePlan(serviceGroups,
      selection.enabledServiceIds, selection.serviceOutboundAssignments ?? []));
  }

  /**
   * What every candidate of a node selection shares under this selection and rule pack (the inputs planMiniBoxRun
   * gets), known before any candidate is read or port-tested:
   * - with up to MINI_MAX_EXITS needed nodes every candidate keeps within the exit limit (onlyAmong null);
   * - with MINI_MAX_EXITS + 1, only a needed node as the primary does (onlyAmong lists them);
   * - with more, no candidate does (refusedForEvery).
   * Not known (no candidate excluded) for global proxy, without a service table, or when a requested service or
   * an assignment cannot be read: those are refused for every candidate by the check itself, with its reason.
   */
  public static miniBoxCandidateScope(selection: SmartRoutingSelection | undefined,
    serviceGroups: ServiceGroupsDocument | undefined): MiniBoxCandidateScope {
    if (selection === undefined || serviceGroups === undefined || selection.routingPolicy === 'global_proxy' ||
      !SmartRoutingRules.coversRequestedServices(serviceGroups, selection)) {
      return { known: false, needed: [], onlyAmong: null, refusedForEvery: false };
    }
    const needed: Array<string> = ProfileConfigManager.miniBoxNeededNodes(selection, serviceGroups);
    if (needed.length > MINI_MAX_EXITS + 1) {
      return { known: true, needed: needed, onlyAmong: [], refusedForEvery: true };
    }
    return {
      known: true,
      needed: needed,
      onlyAmong: needed.length === MINI_MAX_EXITS + 1 ? needed.slice() : null,
      refusedForEvery: false
    };
  }

  /** Whether a candidate can keep within the exit limit under scope (always when the scope is not known). */
  public static miniBoxScopeAdmits(scope: MiniBoxCandidateScope, profileId: string): boolean {
    if (!scope.known) {
      return true;
    }
    if (scope.refusedForEvery) {
      return false;
    }
    const only: Array<string> | null = scope.onlyAmong;
    return only === null || only.indexOf(profileId.trim()) >= 0;
  }

  /** The reason no candidate can run under scope ('' when some can or the scope is not known), for the page. */
  public static describeMiniBoxScope(scope: MiniBoxCandidateScope, locale: 'zh-Hans' | 'zh-Hant' | 'en'): string {
    if (!scope.known || !scope.refusedForEvery) {
      return '';
    }
    return ProfileConfigManager.describeMiniBoxRun({ configJson: '', refusals: ['too_many_exits'], rejectedPatterns: [] }, locale);
  }

  /** The TLS options of an AnyTLS, Trojan, VMess or VLESS node. Inside a WebSocket Go offers http/1.1 alone, inside gRPC h2. */
  private static addMiniTls(node: MiniNodeFields, p: AuthorizedOutboundProfile): void {
    const browser: string = (p.utlsFingerprint ?? '').trim().toLowerCase();
    const names: Array<string> = p.alpn ?? [];
    if (browser.length > 0) {
      node.utls_fingerprint = browser;
    }
    if (names.length > 0 && (p.transport === undefined || p.transport.type === 'tcp')) {
      node.alpn = names.join(',');
    }
  }

  /** The WebSocket or gRPC of a node, as buildSingBoxTransport describes it to sing-box. */
  private static addMiniTransport(node: MiniNodeFields, tp: TransportProfile | undefined): void {
    if (tp !== undefined && tp.type === 'grpc') {
      node.grpc = true;
      node.grpc_service_name = tp.serviceName.trim();
      return;
    }
    if (tp === undefined || tp.type !== 'ws') {
      return;
    }
    const host: string = tp.host.trim();
    node.ws_path = ProfileConfigManager.miniWsPath(tp.path);
    if (host.length > 0) {
      node.ws_host = host;
    }
    if (tp.maxEarlyData !== undefined && tp.maxEarlyData > 0) {
      node.ws_early_data = tp.maxEarlyData;
      node.ws_early_data_header = ProfileConfigManager.miniWsEarlyHeader(tp.earlyDataHeaderName);
    }
  }

  /** One node's own fields, the primary or another exit, for a profile miniBoxNodeCompatible accepts. */
  private static miniNodeFields(p: AuthorizedOutboundProfile): MiniNodeFields {
    const node: MiniNodeFields = { protocol: p.protocol, server: p.server.trim(), server_port: p.serverPort };
    if (p.protocol === 'shadowsocks') {
      node.method = p.cipherMethod.trim();
      node.password = p.credential.trim();
      return node;
    }
    if (p.protocol === 'vmess') {
      node.uuid = p.credential.trim();
      node.security = ProfileConfigManager.miniVmessSecurity(p.cipherMethod);
      if (p.tlsEnabled) {
        node.tls = true;
        node.server_name = ProfileConfigManager.miniServerName(p);
        ProfileConfigManager.addMiniTls(node, p);
      }
      ProfileConfigManager.addMiniTransport(node, p.transport);
      return node;
    }
    node.server_name = ProfileConfigManager.miniServerName(p);
    if (p.protocol === 'hysteria2') {
      const hy2: Hysteria2Options | undefined = p.hysteria2;
      node.password = p.credential.trim();
      if (hy2 !== undefined) {
        if (hy2.obfsType.trim().length > 0) {
          node.obfs_password = hy2.obfsPassword.trim();
        }
        if (hy2.upMbps !== undefined && hy2.upMbps > 0) {
          node.up_mbps = hy2.upMbps;
        }
        if (hy2.downMbps !== undefined && hy2.downMbps > 0) {
          node.down_mbps = hy2.downMbps;
        }
      }
      return node;
    }
    if (p.protocol === 'tuic') {
      const tuic: TuicOptions | undefined = p.tuic;
      const password: string = tuic !== undefined ? tuic.password.trim() : '';
      node.uuid = p.credential.trim();
      if (password.length > 0) {
        node.password = password;
      }
      node.alpn = ProfileConfigManager.miniTuicAlpn(p.alpn).join(',');
      node.congestion_control = ProfileConfigManager.miniTuicCongestion(tuic?.congestionControl);
      node.udp_relay_mode = ProfileConfigManager.miniTuicRelay(tuic?.udpRelayMode);
      return node;
    }
    if (p.protocol === 'anytls') {
      node.password = p.credential.trim();
      ProfileConfigManager.addMiniTls(node, p);
      return node;
    }
    const reality: RealityProfile | undefined = p.reality;
    if (p.protocol === 'vless') {
      node.uuid = p.credential.trim();
      if (reality !== undefined) {
        node.flow = reality.flow;
        node.reality_public_key = reality.publicKey;
        node.reality_short_id = reality.shortId;
        node.utls_fingerprint = reality.fingerprint;
      } else {
        // Plain TLS is said, never concluded from a missing key.
        node.tls = true;
        node.flow = (p.flow ?? '').trim();
        ProfileConfigManager.addMiniTls(node, p);
      }
      ProfileConfigManager.addMiniTransport(node, p.transport);
      return node;
    }
    node.password = p.credential.trim();
    if (p.protocol === 'trojan') {
      ProfileConfigManager.addMiniTls(node, p);
      ProfileConfigManager.addMiniTransport(node, p.transport);
    }
    return node;
  }

  /** One other node of a smart-routing document, with the same fields Go reads for the primary node. */
  private static miniExitJson(tag: string, p: AuthorizedOutboundProfile): MiniExitRequest {
    const node: MiniNodeFields = ProfileConfigManager.miniNodeFields(p);
    return {
      tag: tag, protocol: node.protocol, server: node.server, server_port: node.server_port, server_name: node.server_name,
      password: node.password, uuid: node.uuid, flow: node.flow, reality_public_key: node.reality_public_key,
      reality_short_id: node.reality_short_id, utls_fingerprint: node.utls_fingerprint, method: node.method,
      security: node.security, tls: node.tls, obfs_password: node.obfs_password, up_mbps: node.up_mbps, down_mbps: node.down_mbps,
      alpn: node.alpn, congestion_control: node.congestion_control, udp_relay_mode: node.udp_relay_mode,
      ws_path: node.ws_path, ws_host: node.ws_host, ws_early_data: node.ws_early_data, ws_early_data_header: node.ws_early_data_header,
      grpc: node.grpc, grpc_service_name: node.grpc_service_name
    };
  }

  /** The reasons of a refused plan, for the page and the connection error. Names no credential or address. */
  public static describeMiniBoxRun(plan: MiniBoxRunPlan, locale: 'zh-Hans' | 'zh-Hant' | 'en'): string {
    if (plan.refusals.indexOf('assigned_missing') >= 0) {
      // Neither the node, its name nor the store's own message: what to do is the same whatever it was.
      if (locale === 'en') {
        return 'mini-box: A node assigned to a service is no longer available. Choose another node for that service on the Split page.';
      }
      return locale === 'zh-Hant' ? 'mini-box：有服務指定的節點已無法使用。請在分流頁為該服務重新選擇節點。' :
        'mini-box：有服务指定的节点已不可用。请在分流页为该服务重新选择节点。';
    }
    if (plan.refusals.indexOf('missing_service') >= 0 || plan.refusals.indexOf('binding_mismatch') >= 0) {
      if (locale === 'en') {
        return 'mini-box: Review the assigned nodes or restore rules for the selected services before connecting.';
      }
      return locale === 'zh-Hant' ? 'mini-box：請先確認指定節點，或還原所選服務的規則。' :
        'mini-box：请先核对指定节点，或恢复所选服务的规则。';
    }
    const parts: Array<string> = [];
    for (let i = 0; i < plan.refusals.length; i++) {
      parts.push(ProfileConfigManager.miniBoxRefusalText(plan.refusals[i], locale));
    }
    let patterns: string = '';
    if (plan.rejectedPatterns.length > 0) {
      const shown: Array<string> = plan.rejectedPatterns.slice(0, 3);
      patterns = `${locale === 'en' ? ': ' : '：'}${shown.join(', ')}${plan.rejectedPatterns.length > 3 ? ' …' : ''}`;
    }
    if (locale === 'en') {
      return `mini-box cannot run this connection (${parts.join('; ')})${patterns}. Switch to sing-box in Settings to use it.`;
    }
    if (locale === 'zh-Hant') {
      return `mini-box 暫不支援目前連線（${parts.join('；')}）${patterns}。如需使用，請在設定中切換至 sing-box。`;
    }
    return `mini-box 暂不支持当前连接（${parts.join('；')}）${patterns}。如需使用，请在设置中切换到 sing-box。`;
  }

  /**
   * True when the plan was refused for this candidate alone: another node may pass. That is the node itself,
   * a private node that must be the primary, or one exit over mini-box's limit that an assigned node as the primary would not need (exit_limit). Any
   * other reason (DNS, MTU, routing, rule pack, other exits' nodes, too many exits for any primary, Clash
   * groups) holds for every node, so a selection stops there instead of reading one candidate after another.
   */
  public static miniBoxRefusesOnlyTheNode(plan: MiniBoxRunPlan): boolean {
    return plan.refusals.length > 0 &&
      plan.refusals.every((code: MiniBoxRefusal): boolean => code === 'node' || code === 'exit_limit' || code === 'exit_private');
  }

  /**
   * A selection that found nothing mini-box can run, as one plain prompt by kind, with the next step. Names no
   * node, address, rule or ID, and repeats no underlying error.
   * - node: no candidate is a node mini-box runs (protocol, transport or address); the counts stay as before.
   * - exit_limit: the candidates cannot work together with all the nodes assigned to services, while one of
   *   those assigned nodes could (use one of them).
   * - too_many_exits: no node can, too many different nodes are assigned to services (assign fewer).
   * - assigned_missing: a node assigned to a service cannot be read any more (choose another for it).
   */
  public static describeMiniBoxNoRunnable(ruledOut: number, checked: number, locale: 'zh-Hans' | 'zh-Hant' | 'en',
    kind: MiniBoxNoRunnableKind = 'node'): string {
    const pick = (zh: string, hant: string, en: string): string => locale === 'en' ? en : (locale === 'zh-Hant' ? hant : zh);
    if (kind === 'exit_limit') {
      return pick('这些节点都无法与服务指定的全部节点同时使用。请改用已指定给服务的节点，或在设置中切换到 sing-box。',
        '這些節點都無法與服務指定的全部節點同時使用。請改用已指定給服務的節點，或在設定中切換至 sing-box。',
        'None of these nodes can work together with all the nodes assigned to services. ' +
          'Use a node already assigned to a service, or switch to sing-box in Settings.');
    }
    if (kind === 'too_many_exits') {
      return pick('为不同服务指定的节点太多，任何节点都无法与它们同时使用。请减少为不同服务指定的节点，或在设置中切换到 sing-box。',
        '為不同服務指定的節點太多，任何節點都無法與它們同時使用。請減少為不同服務指定的節點，或在設定中切換至 sing-box。',
        'Too many different nodes are assigned to services for one node to work with them all. ' +
          'Assign fewer different nodes to services, or switch to sing-box in Settings.');
    }
    if (kind === 'assigned_missing') {
      return pick('有服务指定的节点已不可用。请在分流页为该服务重新选择节点。',
        '有服務指定的節點已無法使用。請在分流頁為該服務重新選擇節點。',
        'A node assigned to a service is no longer available. Choose another node for that service on the Split page.');
    }
    if (locale === 'en') {
      return `No candidate can run on mini-box (${ruledOut} ruled out by protocol or transport, ${checked} checked one by one). ` +
        'Choose a Trojan, VLESS, Shadowsocks, VMess, Hysteria2, TUIC or AnyTLS node that mini-box supports yourself, or switch to sing-box in Settings.';
    }
    if (locale === 'zh-Hant') {
      return `沒有可由 mini-box 執行的候選節點（依協定或傳輸方式排除 ${ruledOut} 個，逐一檢查 ${checked} 個）。` +
        '請自行選擇 mini-box 支援的 Trojan、VLESS、Shadowsocks、VMess、Hysteria2、TUIC 或 AnyTLS 節點，或在設定中切換至 sing-box。';
    }
    return `没有可由 mini-box 运行的候选节点（按协议或传输方式排除 ${ruledOut} 个，逐个检查 ${checked} 个）。` +
      '请自行选择 mini-box 支持的 Trojan、VLESS、Shadowsocks、VMess、Hysteria2、TUIC 或 AnyTLS 节点，或在设置中切换到 sing-box。';
  }

  private static miniBoxRefusalText(code: MiniBoxRefusal, locale: 'zh-Hans' | 'zh-Hant' | 'en'): string {
    const pick = (zh: string, hant: string, en: string): string => locale === 'en' ? en : (locale === 'zh-Hant' ? hant : zh);
    switch (code) {
      case 'node':
        return pick('节点需为 Trojan、VLESS、Shadowsocks（AEAD 或 2022，无插件）、VMess（alterId 为 0）、Hysteria2、TUIC 或 AnyTLS，VLESS 需开启 TLS 或 REALITY，WebSocket 传输仅限使用 TLS 的 Trojan、VMess 和 VLESS，gRPC 传输仅限 VLESS，不支持其他传输方式，不跳过证书校验，服务器为 IPv4 地址或域名',
          '節點需為 Trojan、VLESS、Shadowsocks（AEAD 或 2022，無外掛）、VMess（alterId 為 0）、Hysteria2、TUIC 或 AnyTLS，VLESS 需開啟 TLS 或 REALITY，WebSocket 傳輸僅限使用 TLS 的 Trojan、VMess 和 VLESS，gRPC 傳輸僅限 VLESS，不支援其他傳輸方式，不略過憑證驗證，伺服器為 IPv4 位址或網域名稱',
          'the node must be Trojan, VLESS, Shadowsocks (AEAD or 2022, no plugin), VMess (alterId 0), Hysteria2, TUIC or AnyTLS, VLESS with TLS or REALITY, WebSocket only for Trojan, VMess and VLESS over TLS, gRPC only for VLESS, no other transport, with certificate checks on, and with an IPv4 address or host name');
      case 'dns':
        return pick('远端 DNS 需为 IPv4 的加密 DNS', '遠端 DNS 需為 IPv4 的加密 DNS', 'remote DNS must be encrypted DNS on an IPv4 address');
      case 'mtu':
        return pick('MTU 需在 1280–1500', 'MTU 需在 1280–1500', 'MTU must be 1280–1500');
      case 'custom_rules':
        return pick('全局代理下不能带自定义网站规则或服务指定节点', '全域代理下不能帶自訂網站規則或服務指定節點',
          'global proxy cannot carry custom site rules or service node assignments');
      case 'missing_service':
        return pick('规则包缺少已选服务或依赖', '規則包缺少已選服務或相依項目', 'a selected service or dependency is missing');
      case 'binding_mismatch':
        return pick('请重新确认服务的指定节点', '請重新確認服務的指定節點', 'review the assigned nodes');
      case 'service_groups':
        return pick('规则包服务表未就绪', '規則包服務表未就緒', 'the rule pack service table is not ready');
      case 'clash_groups':
        return pick('Clash 策略组', 'Clash 策略群組', 'Clash proxy groups');
      case 'extra_nodes':
        return pick('全局代理下不能另指定节点，多出口需开启智能分流', '全域代理下不能另指定節點，多出口需開啟智慧分流',
          'global proxy cannot use other nodes; several exits need smart routing');
      case 'designated_node':
        return pick('有服务指定的节点不在本次连接中，请重新确认指定节点', '有服務指定的節點不在本次連線中，請重新確認指定節點',
          'a service is assigned to a node this connection does not have; review the assignment');
      case 'exit_private':
        return pick('请为该服务选择有公网地址的节点',
          '請為該服務選擇有公網位址的節點',
          'choose a node with a public address for this service');
      case 'exit_node':
        return pick('服务指定的其他节点需为 Trojan、VLESS、Shadowsocks（AEAD 或 2022，无插件）、VMess（alterId 为 0）、Hysteria2、TUIC 或 AnyTLS，VLESS 需开启 TLS 或 REALITY，WebSocket 传输仅限使用 TLS 的 Trojan、VMess 和 VLESS，gRPC 传输仅限 VLESS，不支持其他传输方式，不跳过证书校验，服务器为 IPv4 地址或域名',
          '服務指定的其他節點需為 Trojan、VLESS、Shadowsocks（AEAD 或 2022，無外掛）、VMess（alterId 為 0）、Hysteria2、TUIC 或 AnyTLS，VLESS 需開啟 TLS 或 REALITY，WebSocket 傳輸僅限使用 TLS 的 Trojan、VMess 和 VLESS，gRPC 傳輸僅限 VLESS，不支援其他傳輸方式，不略過憑證驗證，伺服器為 IPv4 位址或網域名稱',
          'a node assigned to a service must be Trojan, VLESS, Shadowsocks (AEAD or 2022, no plugin), VMess (alterId 0), Hysteria2, TUIC or AnyTLS, VLESS with TLS or REALITY, WebSocket only for Trojan, VMess and VLESS over TLS, gRPC only for VLESS, no other transport, with certificate checks on, and with an IPv4 address or host name');
      case 'exit_limit':
        return pick('该节点无法与服务指定的全部节点同时使用，请改用已指定给服务的节点',
          '該節點無法與服務指定的全部節點同時使用，請改用已指定給服務的節點',
          'this node cannot work together with all the nodes assigned to services; use a node already assigned to a service');
      case 'too_many_exits':
        return pick('为不同服务指定的节点太多，请减少为不同服务指定的节点',
          '為不同服務指定的節點太多，請減少為不同服務指定的節點',
          'too many different nodes are assigned to services; assign fewer different nodes to services');
      case 'assigned_missing':
        return pick('有服务指定的节点已不可用，请在分流页为该服务重新选择节点',
          '有服務指定的節點已無法使用，請在分流頁為該服務重新選擇節點',
          'a node assigned to a service is no longer available; choose another node for that service on the Split page');
      case 'invalid_domain':
        return pick('有 mini-box 无法表达的网站规则', '有 mini-box 無法表達的網站規則', 'some site rules cannot be expressed by mini-box');
      case 'invalid_cidr':
        return pick('有 mini-box 无法表达的地址段', '有 mini-box 無法表達的位址段', 'some address ranges cannot be expressed by mini-box');
      default:
        return code;
    }
  }

  private static miniRequestJson(profile: AuthorizedOutboundProfile, dns: DnsPolicyConfig, tun: TunRuntimeConfig,
    selection: SmartRoutingSelection, routing: MiniRoutingPlan | null, exits: Array<MiniExitRequest> = [],
    backups: Array<ExtraOutboundProfileEntry> = []): string {
    const addresses: Array<string> = [tun.tunAddressCidr];
    if (tun.acceptIpv6 === true) {
      addresses.push(tun.tunIpv6AddressCidr ?? IPV6_TUN_ADDRESS_CIDR);
    }
    const inbound: MiniInbound = { type: 'tun', mtu: tun.mtu, address: addresses };
    const node: MiniNodeFields = ProfileConfigManager.miniNodeFields(profile);
    // JSON.stringify leaves out what the protocol does not set.
    const config: MiniRequest = {
      linkflow_core: 'mini-box', protocol: node.protocol, policy: selection.routingPolicy, server: node.server,
      server_port: node.server_port, server_name: node.server_name, password: node.password, uuid: node.uuid,
      flow: node.flow, reality_public_key: node.reality_public_key, reality_short_id: node.reality_short_id,
      utls_fingerprint: node.utls_fingerprint, method: node.method, security: node.security, tls: node.tls,
      obfs_password: node.obfs_password, up_mbps: node.up_mbps, down_mbps: node.down_mbps,
      alpn: node.alpn, congestion_control: node.congestion_control, udp_relay_mode: node.udp_relay_mode,
      ws_path: node.ws_path, ws_host: node.ws_host, ws_early_data: node.ws_early_data, ws_early_data_header: node.ws_early_data_header,
      grpc: node.grpc, grpc_service_name: node.grpc_service_name,
      dns_ip: dns.remoteDnsServer.trim(), local_dns_ip: dns.directDnsServerIp || dns.bootstrapServerIp,
      bypass_private: dns.bypassPrivateCidrs, inbounds: [inbound]
    };
    if (routing !== null) {
      config.routing = routing;
    }
    if (exits.length > 0) {
      config.outbounds = exits;
    }
    if (backups.length > 0) {
      config.tag = SmartRoutingRules.buildOutboundTagForProfile(profile.profileId);
      config.backups = backups.map((b: ExtraOutboundProfileEntry): MiniExitRequest =>
        ProfileConfigManager.miniExitJson(b.outboundTag, b.profile));
    }
    return JSON.stringify(config);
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
    clashGroupPlan?: ClashCompiledGroupPlan,
    backups: Array<ExtraOutboundProfileEntry> = []
  ): BuiltSingBoxConfig {
    const useClashGroups: boolean = clashGroupPlan !== undefined && clashGroupPlan !== null;
    const clashSkippedProfileVal: ConfigValidationResult = { valid: true, errors: [], warnings: [] };
    const pVal: ConfigValidationResult = useClashGroups
      ? clashSkippedProfileVal
      : ProfileConfigManager.validateProfile(profile);
    const dtVal: ConfigValidationResult = ProfileConfigManager.validateDnsAndTun(dnsPolicy, tunConfig);
    const combinedErrors: Array<string> = pVal.errors.concat(dtVal.errors);
    const combinedWarnings: Array<string> = pVal.warnings.concat(dtVal.warnings);

    const resolvedServiceDoc: ServiceGroupsDocument | undefined = smartRouting !== undefined
      ? (serviceGroups ?? SmartRoutingRules.createBuiltinServiceGroups()) : undefined;
    if (smartRouting !== undefined && resolvedServiceDoc !== undefined &&
      !SmartRoutingRules.coversRequestedServices(resolvedServiceDoc, smartRouting)) {
      combinedErrors.push('ERR_SERVICE_RULES_MISSING: 规则包缺少已选服务或依赖，请恢复规则或重新选择服务。');
    }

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

    // The nodes that may take the primary one's place inside the core, which finds out through the encrypted resolver
    // behind it whether a node works. One that cannot be used is left out: a backup is never a reason to refuse.
    const takeovers: Array<ExtraOutboundProfileEntry> = [];
    if (!useClashGroups && dnsPolicy.remoteDnsType !== 'udp') {
      const named: Array<ExtraOutboundProfileEntry> = ProfileConfigManager.sessionBackups(profile.profileId, backups);
      for (let i = 0; i < named.length; i++) {
        // A node some service has to itself is in the document already.
        const dedicated: ExtraOutboundProfileEntry | undefined = extraByProfileId.get(named[i].profileId);
        if (dedicated !== undefined || ProfileConfigManager.validateProfile(named[i].profile).valid) {
          takeovers.push(dedicated ?? named[i]);
        }
      }
    }
    // A service assigned to the primary node keeps to it, whoever takes its place for the rest.
    const own: ResolvedOutboundTags = {
      outboundTag: SmartRoutingRules.buildOutboundTagForProfile(profile.profileId),
      dnsServerTag: SmartRoutingRules.buildDnsTagForProfile(profile.profileId)
    };
    const primaryHasServices: boolean = takeovers.length > 0 && smartRouting !== undefined &&
      (smartRouting.serviceOutboundAssignments ?? []).some((a: ServiceOutboundAssignment): boolean => a.profileId === profile.profileId);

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
    } else if (takeovers.length > 0) {
      const inOrder: Array<string> = [own.outboundTag];
      outboundsList.push({ type: FAILOVER_OUTBOUND_TYPE, tag: 'proxy', outbounds: inOrder });
      outboundsList.push(ProfileConfigManager.buildProxyOutbound(profile, own.outboundTag));
      for (let i = 0; i < takeovers.length; i++) {
        inOrder.push(takeovers[i].outboundTag);
        if (!extraByProfileId.has(takeovers[i].profileId)) {
          outboundsList.push(ProfileConfigManager.buildProxyOutbound(takeovers[i].profile, takeovers[i].outboundTag));
        }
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

    if (primaryHasServices) {
      dnsServers.push({
        tag: own.dnsServerTag,
        type: dnsPolicy.remoteDnsType,
        server: dnsPolicy.remoteDnsServer.trim(),
        detour: own.outboundTag,
        domain_resolver: 'dns-bootstrap'
      });
    }

    if (smartRouting === undefined || resolvedServiceDoc === undefined) {
      // Legacy Stage 2 / probe direct-pass behavior (preserved for backward compatibility)
      if (dnsPolicy.bypassPrivateCidrs) {
        routeRules.push({ ip_is_private: true, outbound: 'direct' });
      }
    } else {
      dnsServers.splice(1, 0, directDnsServer);
      const svcDoc: ServiceGroupsDocument = resolvedServiceDoc;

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
      const effectivePrimaryIdForRules: string = useClashGroups || primaryHasServices ? '' : profile.profileId;
      const rulePlan: CompiledServiceRulePlan = SmartRoutingRules.compileServiceRulePlan(
        svcDoc,
        smartRouting.enabledServiceIds,
        rawAssignments,
        effectivePrimaryIdForRules,
        (pid: string): ResolvedOutboundTags | null => {
          if (primaryHasServices && pid === profile.profileId) {
            return own;
          }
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
        dnsRules.push({
          rule_set: ['lf-cn-domains'],
          action: 'route',
          server: 'dns-direct'
        });
        // Known service names stay on the node even if remote DNS returns
        // a domestic CDN address. Never promote the address itself.
        if (SmartRoutingRules.isSimpleSmartScope(tunConfig.splitMode, smartRouting.routingPolicy, tunConfig.splitBundleNames)) {
          const suffixes: Array<string> = SmartRoutingRules.simpleSmartDomainSuffixes();
          routeRules.push({ domain_suffix: suffixes, outbound: 'proxy' });
          dnsRules.push({ domain_suffix: suffixes, action: 'route', server: 'dns-remote' });
        }
        routeRules.push({
          rule_set: ['lf-cn-ip'],
          outbound: 'direct'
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
    // A connection may name no site (no SNI) or only a front (Encrypted ClientHello). Its address alone would send a
    // chosen service directly, or through the wrong node. Judge it by the name just resolved to that address.
    if (smartRouting !== undefined) {
      dnsBlock.reverse_mapping = true;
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
      ? ` routing=${smartRouting.routingPolicy} svc=${smartRouting.enabledServiceIds.length}${validatedExtras.length > 0 ? ` extraOutbounds=${validatedExtras.length}` : ''}${takeovers.length > 0 ? ` backups=${takeovers.length}` : ''}`
      : '';
    return {
      valid: deepCheck.valid,
      isDryRunOnly: false,
      configJson: jsonText,
      backups: takeovers,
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
        if (ob.type === 'selector' || ob.type === 'urltest' || ob.type === FAILOVER_OUTBOUND_TYPE) {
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

  // The checks themselves live in VpnConfigRules, so the VPN extension process can run them without loading this module.
  public static validateIpv6Alignment(acceptIpv6: boolean, singBoxConfigJson: string): ConfigValidationResult {
    const parity: TunParityResult = VpnConfigRules.validateIpv6Alignment(acceptIpv6, singBoxConfigJson);
    return { valid: parity.valid, errors: parity.errors, warnings: parity.warnings };
  }

  public static validateMtuAlignment(vpnConfigMtu: number, singBoxConfigJson: string): ConfigValidationResult {
    const parity: TunParityResult = VpnConfigRules.validateMtuAlignment(vpnConfigMtu, singBoxConfigJson);
    return { valid: parity.valid, errors: parity.errors, warnings: parity.warnings };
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
