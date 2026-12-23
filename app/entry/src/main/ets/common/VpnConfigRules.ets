import { SplitTunnelMode } from './ProbeModels';
import type { VpnProbeRequest } from './ProbeModels';

export const API26_MAX_SPLIT_APPS: number = 256;
export const API26_MAX_ROUTES: number = 10000;
export const API26_MAX_ADDRESSES: number = 2000;
export const API26_MAX_DNS: number = 64;
export const MIN_MTU: number = 576;
export const MAX_MTU: number = 1500;

export interface SplitTunnelValidationResult {
  valid: boolean;
  mode: SplitTunnelMode;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  errors: Array<string>;
}

export interface ValidatedVpnRouteDescriptor {
  destinationAddress: string;
  family: number;
  prefixLength: number;
  isDefaultRoute: boolean;
}

export interface ValidatedVpnDescriptor {
  valid: boolean;
  tunAddress: string;
  prefixLength: number;
  mtu: number;
  dnsAddresses: Array<string>;
  routes: Array<ValidatedVpnRouteDescriptor>;
  trustedApplications: Array<string>;
  blockedApplications: Array<string>;
  acceptIpv4: boolean;
  acceptIpv6: boolean;
  errors: Array<string>;
}

export interface TunParityResult {
  valid: boolean;
  errors: Array<string>;
  warnings: Array<string>;
}

// The only parts of the core configuration the parity checks read.
interface TunConfigInbound {
  type: string;
  address: Array<string>;
  mtu: number;
}

interface TunConfigDocument {
  inbounds?: Array<TunConfigInbound>;
}

export class VpnConfigRules {
  private static readonly BUNDLE_PATTERN: RegExp = /^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$/;
  private static readonly IPV4_PATTERN: RegExp = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;

  public static isValidBundleName(raw: string): boolean {
    const trimmed: string = raw.trim();
    if (trimmed.length < 3 || trimmed.length > 128) {
      return false;
    }
    if (trimmed.indexOf('..') >= 0) {
      return false;
    }
    return VpnConfigRules.BUNDLE_PATTERN.test(trimmed);
  }

  public static isValidIpv4Address(raw: string): boolean {
    const trimmed: string = raw.trim();
    const match: RegExpExecArray | null = VpnConfigRules.IPV4_PATTERN.exec(trimmed);
    if (match === null) {
      return false;
    }
    for (let i = 1; i <= 4; i++) {
      const octet: number = Number(match[i]);
      if (!Number.isInteger(octet) || octet < 0 || octet > 255) {
        return false;
      }
    }
    return true;
  }

  public static normalizeBundleList(rawList: Array<string>): Array<string> {
    const seen: Set<string> = new Set<string>();
    const result: Array<string> = [];
    for (let i = 0; i < rawList.length; i++) {
      const candidate: string = rawList[i].trim();
      if (candidate.length === 0) {
        continue;
      }
      if (!seen.has(candidate)) {
        seen.add(candidate);
        result.push(candidate);
      }
    }
    return result;
  }

  public static validateSplitTunnelSelection(
    mode: SplitTunnelMode,
    rawBundles: Array<string>,
    selfBundleName: string,
    includeSelf: boolean
  ): SplitTunnelValidationResult {
    const errors: Array<string> = [];
    const normalized: Array<string> = VpnConfigRules.normalizeBundleList(rawBundles);
    const validBundles: Array<string> = [];

    for (let i = 0; i < normalized.length; i++) {
      const name: string = normalized[i];
      if (!VpnConfigRules.isValidBundleName(name)) {
        errors.push(`Invalid HarmonyOS bundleName format: ${name}`);
      } else {
        validBundles.push(name);
      }
    }

    if (mode === SplitTunnelMode.ALLOW_LIST) {
      if (validBundles.length === 0) {
        errors.push('ALLOW_LIST mode requires at least one valid bundleName.');
      }
      if (validBundles.length > API26_MAX_SPLIT_APPS) {
        errors.push(`trustedApplications exceeds API 26 limit of ${API26_MAX_SPLIT_APPS}.`);
      }
      return {
        valid: errors.length === 0,
        mode: mode,
        trustedApplications: validBundles,
        blockedApplications: [],
        errors: errors
      };
    }

    if (mode === SplitTunnelMode.BYPASS_LIST) {
      const bypassList: Array<string> = [];
      for (let i = 0; i < validBundles.length; i++) {
        bypassList.push(validBundles[i]);
      }
      const trimmedSelf: string = selfBundleName.trim();
      if (!includeSelf && trimmedSelf.length > 0 && VpnConfigRules.isValidBundleName(trimmedSelf)) {
        if (bypassList.indexOf(trimmedSelf) < 0) {
          bypassList.push(trimmedSelf);
        }
      }
      if (bypassList.length > API26_MAX_SPLIT_APPS) {
        errors.push(`blockedApplications exceeds API 26 limit of ${API26_MAX_SPLIT_APPS}.`);
      }
      return {
        valid: errors.length === 0,
        mode: mode,
        trustedApplications: [],
        blockedApplications: bypassList,
        errors: errors
      };
    }

    // JSON handoffs can come from another build. Only an explicit ALL_APPS
    // instruction may produce a valid descriptor with neither application list.
    if (mode !== SplitTunnelMode.ALL_APPS) {
      errors.push('无法识别应用范围，请重新选择分流模式。');
    }
    return {
      valid: errors.length === 0,
      mode: SplitTunnelMode.ALL_APPS,
      trustedApplications: [],
      blockedApplications: [],
      errors: errors
    };
  }

  public static buildProbeDescriptor(
    request: VpnProbeRequest,
    selfBundleName: string
  ): ValidatedVpnDescriptor {
    const errors: Array<string> = [];

    if (!VpnConfigRules.isValidIpv4Address(request.tunAddress)) {
      errors.push(`Invalid IPv4 TUN address: ${request.tunAddress}`);
    }
    if (!Number.isInteger(request.prefixLength) || request.prefixLength < 1 || request.prefixLength > 32) {
      errors.push(`Invalid IPv4 prefixLength: ${request.prefixLength}`);
    }
    if (!Number.isInteger(request.mtu) || request.mtu < MIN_MTU || request.mtu > MAX_MTU) {
      errors.push(`MTU must be within [${MIN_MTU}, ${MAX_MTU}], got ${request.mtu}`);
    }
    if (request.dnsAddresses.length > API26_MAX_DNS) {
      errors.push(`dnsAddresses exceeds limit of ${API26_MAX_DNS}`);
    }
    for (let i = 0; i < request.dnsAddresses.length; i++) {
      if (!VpnConfigRules.isValidIpv4Address(request.dnsAddresses[i])) {
        errors.push(`Invalid DNS address: ${request.dnsAddresses[i]}`);
      }
    }

    const splitResult: SplitTunnelValidationResult = VpnConfigRules.validateSplitTunnelSelection(
      request.splitMode,
      request.splitBundleNames,
      selfBundleName,
      request.includeSelfInSplit
    );
    for (let i = 0; i < splitResult.errors.length; i++) {
      errors.push(splitResult.errors[i]);
    }

    // Mutually exclusive invariant check
    if (splitResult.trustedApplications.length > 0 && splitResult.blockedApplications.length > 0) {
      errors.push('trustedApplications and blockedApplications cannot both be non-empty.');
    }

    const routes: Array<ValidatedVpnRouteDescriptor> = [];
    if (request.isDefaultRoute) {
      routes.push({
        destinationAddress: '0.0.0.0',
        family: 1,
        prefixLength: 0,
        isDefaultRoute: true
      });
      if (request.acceptIpv6) {
        routes.push({
          destinationAddress: '::',
          family: 2,
          prefixLength: 0,
          isDefaultRoute: true
        });
      }
    } else {
      // Safe non-hijacking probe subnet when testing TUN creation without taking default route
      routes.push({
        destinationAddress: '10.88.0.0',
        family: 1,
        prefixLength: 24,
        isDefaultRoute: false
      });
    }

    return {
      valid: errors.length === 0,
      tunAddress: request.tunAddress.trim(),
      prefixLength: request.prefixLength,
      mtu: request.mtu,
      dnsAddresses: request.dnsAddresses,
      routes: routes,
      trustedApplications: splitResult.trustedApplications,
      blockedApplications: splitResult.blockedApplications,
      acceptIpv4: request.acceptIpv4,
      acceptIpv6: request.acceptIpv6,
      errors: errors
    };
  }

  public static validateIpv6Alignment(acceptIpv6: boolean, singBoxConfigJson: string): TunParityResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    let parsed: TunConfigDocument | null = null;
    try {
      parsed = JSON.parse(singBoxConfigJson) as TunConfigDocument;
    } catch (_err) {
      return { valid: false, errors: ['ERR_IPV6_MISMATCH: invalid sing-box JSON'], warnings: [] };
    }
    const inbounds: Array<TunConfigInbound> = parsed !== null && Array.isArray(parsed.inbounds)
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

  public static validateMtuAlignment(vpnConfigMtu: number, singBoxConfigJson: string): TunParityResult {
    const errors: Array<string> = [];
    const warnings: Array<string> = [];
    if (!Number.isInteger(vpnConfigMtu) || vpnConfigMtu < 576 || vpnConfigMtu > 1500) {
      errors.push(`VpnConfig MTU=${vpnConfigMtu} out of [576, 1500]`);
      return { valid: false, errors: errors, warnings: warnings };
    }
    let parsed: TunConfigDocument | null = null;
    try {
      parsed = JSON.parse(singBoxConfigJson) as TunConfigDocument;
    } catch (_err) {
      return { valid: false, errors: ['Invalid JSON syntax during MTU parity check'], warnings: [] };
    }
    const inbounds: Array<TunConfigInbound> | undefined = parsed.inbounds;
    if (!Array.isArray(inbounds) || inbounds.length === 0) {
      return { valid: false, errors: ['Missing tun inbound during MTU parity check'], warnings: [] };
    }
    let foundTun: boolean = false;
    for (let i = 0; i < inbounds.length; i++) {
      const entry: TunConfigInbound = inbounds[i];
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
}
