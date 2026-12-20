import type { Ipv6TunnelCoverageState } from '../common/ProbeModels';
import type { LocalizedStringsBundle } from './LocaleManager';
import { IPV6_TUN_ADDRESS_CIDR as PCM_IPV6_TUN_ADDRESS_CIDR, ProfileConfigManager } from './ProfileConfigManager';
import type { Ipv6SessionPlan } from './ProfileConfigManager';

export const IPV6_TUN_ADDRESS_CIDR: string = PCM_IPV6_TUN_ADDRESS_CIDR;

/**
 * What one connection covers and how the settings card says it. The plan itself lives in
 * `ProfileConfigManager.planIpv6Session` so the controller (loaded by older suites with a fixed module
 * list) and this card use one rule.
 */
export class Ipv6TunnelPolicy {
  public static planSession(optIn: boolean): Ipv6SessionPlan {
    return ProfileConfigManager.planIpv6Session(optIn);
  }

  /**
   * `appliedOptIn`: what the running connection was started with. A change while connected applies on
   * the next connect; a device that refused the IPv6 tunnel is reported, never hidden.
   */
  public static describeCoverage(
    optIn: boolean,
    liveState: Ipv6TunnelCoverageState,
    sessionActive: boolean,
    appliedOptIn: boolean,
    bundle: LocalizedStringsBundle
  ): string {
    if (optIn && liveState === 'unsupported_by_device') {
      return bundle.ipv6StateUnsupported;
    }
    if (sessionActive && appliedOptIn !== optIn) {
      // Show what is actually attached until the next connection applies the new preference.
      if (liveState === 'unknown') {
        return bundle.ipv6StateReconnectNeeded;
      }
      const current: string = liveState === 'enabled_attached' ? bundle.ipv6StateOnAttached : bundle.ipv6StateOffNote;
      return `${current} ${bundle.ipv6StateReconnectNeeded}`;
    }
    if (!optIn) {
      return bundle.ipv6StateOffNote;
    }
    if (sessionActive && liveState === 'enabled_attached') {
      return bundle.ipv6StateOnAttached;
    }
    return bundle.ipv6StateOnPending;
  }
}
