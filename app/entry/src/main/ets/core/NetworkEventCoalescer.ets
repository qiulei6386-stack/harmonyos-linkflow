export type NetworkCallbackType =
  | 'netAvailable'
  | 'netCapabilitiesChange'
  | 'netConnectionPropertiesChange'
  | 'netLost'
  | 'netUnavailable';

export type NetworkChangeKind =
  | 'NONE'
  | 'SOFT_DNS_ROUTE'
  | 'HARD_SWITCH'
  | 'OFFLINE'
  | 'RESTORED';

export interface CoalescedNetworkDecision {
  shouldNotifyCore: boolean;
  changeKind: NetworkChangeKind;
  /** Same live netId, but two known bearer or interface values differ. The core may have missed the initial enrichment. */
  physicalIdentityChanged?: boolean;
  effectiveAvailable: boolean;
  effectiveBearer: string;
  effectiveNetId: number;
  effectiveInterface: string;
  coreNetPayload: string;
  networkEpoch: number;
  reason: string;
}

export interface NetworkCoalescerStats {
  rawCallbackCount: number;
  effectiveSwitchCount: number;
  softDnsRouteResetCount: number;
  hardInterfaceResetCount: number;
  ignoredDuplicateCount: number;
  ignoredStaleLostCount: number;
  ignoredVpnCount: number;
  ignoredSecondaryNetCount: number;
  activePhysicalNetId: number;
  activeBearer: string;
  activeInterface: string;
  networkAvailable: boolean;
  networkEpoch: number;
}

// One subscription can see A lost, B lost and then delayed metadata for A.
// Remember both, including losses that did not change the active physical net.
// Once full, require a live availability or a matching default for any new ID.
// No timers, no eviction that could turn old metadata into a positive signal.
export class NetworkLossHistory {
  private readonly lost: Set<number> = new Set<number>();
  private saturated: boolean = false;
  private confirmedId: number = 0;

  public record(id: number): void {
    if (id <= 0) {
      return;
    }
    if (id === this.confirmedId) {
      this.confirmedId = 0;
    }
    if (this.lost.size < 32) {
      this.lost.add(id);
    } else if (!this.lost.has(id)) {
      this.saturated = true;
    }
  }

  public confirm(id: number): void {
    this.lost.delete(id);
    this.confirmedId = id;
  }

  public needsProof(id: number): boolean {
    return this.lost.has(id) || (this.saturated && this.confirmedId !== id);
  }
}

export class NetworkEventCoalescer {
  private activePhysicalNetId: number = 0;
  private activeBearer: string = '';
  private activeInterface: string = '';
  private networkAvailable: boolean = true;
  private networkEpoch: number = 1;
  private lastDnsSignature: string = '';
  private lastRouteSignature: string = '';

  private rawCallbackCount: number = 0;
  private effectiveSwitchCount: number = 0;
  private softDnsRouteResetCount: number = 0;
  private hardInterfaceResetCount: number = 0;
  private ignoredDuplicateCount: number = 0;
  private ignoredStaleLostCount: number = 0;
  private ignoredVpnCount: number = 0;
  private ignoredSecondaryNetCount: number = 0;

  public reset(): void {
    this.activePhysicalNetId = 0;
    this.activeBearer = '';
    this.activeInterface = '';
    this.networkAvailable = true;
    this.networkEpoch = 1;
    this.lastDnsSignature = '';
    this.lastRouteSignature = '';
    this.rawCallbackCount = 0;
    this.effectiveSwitchCount = 0;
    this.softDnsRouteResetCount = 0;
    this.hardInterfaceResetCount = 0;
    this.ignoredDuplicateCount = 0;
    this.ignoredStaleLostCount = 0;
    this.ignoredVpnCount = 0;
    this.ignoredSecondaryNetCount = 0;
  }

  public getNetworkEpoch(): number {
    return this.networkEpoch;
  }

  public evaluate(
    eventType: NetworkCallbackType,
    netId: number,
    bearers: Array<string>,
    dnsSignature: string = '',
    interfaceName: string = '',
    routeSignature: string = '',
    isDefaultPhysical: boolean = true
  ): CoalescedNetworkDecision {
    this.rawCallbackCount += 1;

    const lowerIface: string = interfaceName.toLowerCase();
    if (
      bearers.indexOf('VPN') >= 0 ||
      lowerIface.indexOf('vpn') >= 0 ||
      lowerIface.indexOf('tun') >= 0
    ) {
      this.ignoredVpnCount += 1;
      return {
        shouldNotifyCore: false,
        changeKind: 'NONE',
        effectiveAvailable: this.networkAvailable,
        effectiveBearer: this.activeBearer,
        effectiveNetId: this.activePhysicalNetId,
        effectiveInterface: this.activeInterface,
        coreNetPayload: '',
        networkEpoch: this.networkEpoch,
        reason: 'ignored_vpn_bearer'
      };
    }

    if (eventType === 'netLost') {
      if (this.activePhysicalNetId > 0 && netId > 0 && netId !== this.activePhysicalNetId) {
        this.ignoredStaleLostCount += 1;
        return {
          shouldNotifyCore: false,
          changeKind: 'NONE',
          effectiveAvailable: this.networkAvailable,
          effectiveBearer: this.activeBearer,
          effectiveNetId: this.activePhysicalNetId,
          effectiveInterface: this.activeInterface,
          coreNetPayload: '',
          networkEpoch: this.networkEpoch,
          reason: `ignored_stale_netLost(lost=${netId}, active=${this.activePhysicalNetId})`
        };
      }
      if (!this.networkAvailable) {
        this.ignoredDuplicateCount += 1;
        return {
          shouldNotifyCore: false,
          changeKind: 'NONE',
          effectiveAvailable: false,
          effectiveBearer: 'LOST',
          effectiveNetId: 0,
          effectiveInterface: '',
          coreNetPayload: '',
          networkEpoch: this.networkEpoch,
          reason: 'ignored_duplicate_netLost_while_offline'
        };
      }
      this.networkAvailable = false;
      this.networkEpoch += 1;
      this.activePhysicalNetId = 0;
      this.activeBearer = '';
      this.activeInterface = '';
      this.lastDnsSignature = '';
      this.lastRouteSignature = '';
      this.effectiveSwitchCount += 1;
      this.hardInterfaceResetCount += 1;
      return {
        shouldNotifyCore: true,
        changeKind: 'OFFLINE',
        effectiveAvailable: false,
        effectiveBearer: 'LOST',
        effectiveNetId: netId,
        effectiveInterface: '',
        coreNetPayload: 'LOST',
        networkEpoch: this.networkEpoch,
        reason: `effective_netLost(netId=${netId})`
      };
    }

    if (eventType === 'netUnavailable') {
      if (!this.networkAvailable) {
        this.ignoredDuplicateCount += 1;
        return {
          shouldNotifyCore: false,
          changeKind: 'NONE',
          effectiveAvailable: false,
          effectiveBearer: 'NONE',
          effectiveNetId: 0,
          effectiveInterface: '',
          coreNetPayload: '',
          networkEpoch: this.networkEpoch,
          reason: 'ignored_duplicate_netUnavailable'
        };
      }
      this.networkAvailable = false;
      this.networkEpoch += 1;
      this.activePhysicalNetId = 0;
      this.activeBearer = '';
      this.activeInterface = '';
      this.lastDnsSignature = '';
      this.lastRouteSignature = '';
      this.effectiveSwitchCount += 1;
      this.hardInterfaceResetCount += 1;
      return {
        shouldNotifyCore: true,
        changeKind: 'OFFLINE',
        effectiveAvailable: false,
        effectiveBearer: 'NONE',
        effectiveNetId: 0,
        effectiveInterface: '',
        coreNetPayload: 'NONE',
        networkEpoch: this.networkEpoch,
        reason: 'effective_netUnavailable'
      };
    }

    // Ignore connection-property churn belonging to a non-active secondary physical network.
    if (
      eventType === 'netConnectionPropertiesChange' &&
      this.networkAvailable &&
      this.activePhysicalNetId > 0 &&
      netId > 0 &&
      netId !== this.activePhysicalNetId
    ) {
      this.ignoredSecondaryNetCount += 1;
      return {
        shouldNotifyCore: false,
        changeKind: 'NONE',
        effectiveAvailable: this.networkAvailable,
        effectiveBearer: this.activeBearer,
        effectiveNetId: this.activePhysicalNetId,
        effectiveInterface: this.activeInterface,
        coreNetPayload: '',
        networkEpoch: this.networkEpoch,
        reason: `ignored_secondary_net_props(netId=${netId}, active=${this.activePhysicalNetId})`
      };
    }

    // A delayed callback for a known non-default network must not end an offline
    // wait, even while the active ID is empty. Loss callbacks were handled above.
    if (!isDefaultPhysical) {
      this.ignoredSecondaryNetCount += 1;
      return {
        shouldNotifyCore: false,
        changeKind: 'NONE',
        effectiveAvailable: this.networkAvailable,
        effectiveBearer: this.activeBearer,
        effectiveNetId: this.activePhysicalNetId,
        effectiveInterface: this.activeInterface,
        coreNetPayload: '',
        networkEpoch: this.networkEpoch,
        reason: `ignored_non_default_physical_net(netId=${netId}, active=${this.activePhysicalNetId})`
      };
    }

    // A new network's properties can arrive after netAvailable. Reusing the old
    // interface here would turn that first enrichment into a second hard reset.
    const restoredFromOffline: boolean = !this.networkAvailable;
    const sameNetwork: boolean = !restoredFromOffline && this.activePhysicalNetId === netId &&
      this.activeBearer.length > 0;
    const primaryBearer: string = bearers.length > 0 && bearers[0].length > 0 && bearers[0] !== 'UNKNOWN'
      ? bearers[0]
      : (sameNetwork ? this.activeBearer : 'UNKNOWN');
    const bearerChanged: boolean = sameNetwork && this.activeBearer !== 'UNKNOWN' &&
      this.activeBearer !== primaryBearer;
    const interfaceChanged: boolean = sameNetwork && interfaceName.length > 0 &&
      this.activeInterface.length > 0 && this.activeInterface !== interfaceName;
    const physicalChanged: boolean = !sameNetwork || bearerChanged || interfaceChanged;
    const resolvedIface: string = physicalChanged || interfaceName.length > 0 ? interfaceName : this.activeInterface;
    const resolvedDns: string = dnsSignature.length > 0 ? dnsSignature : this.lastDnsSignature;
    const resolvedRoute: string = routeSignature.length > 0 ? routeSignature : this.lastRouteSignature;

    // Only treat DNS / default-route signature changes as real shifts when a prior signature
    // was already established; initial empty -> populated metadata enrichment on the same netId
    // right after netAvailable is absorbed without firing a redundant second reset.
    const dnsChanged: boolean = !physicalChanged &&
      dnsSignature.length > 0 &&
      this.lastDnsSignature.length > 0 &&
      this.lastDnsSignature !== dnsSignature;
    const routeChanged: boolean = !physicalChanged &&
      routeSignature.length > 0 &&
      this.lastRouteSignature.length > 0 &&
      this.lastRouteSignature !== routeSignature;

    if (!physicalChanged && !dnsChanged && !routeChanged) {
      // Remember the first known values, so a later genuine change is detectable.
      this.activeBearer = primaryBearer;
      this.activeInterface = resolvedIface;
      this.lastDnsSignature = resolvedDns;
      this.lastRouteSignature = resolvedRoute;
      this.ignoredDuplicateCount += 1;
      return {
        shouldNotifyCore: false,
        changeKind: 'NONE',
        effectiveAvailable: true,
        effectiveBearer: primaryBearer,
        effectiveNetId: netId,
        effectiveInterface: this.activeInterface,
        coreNetPayload: '',
        networkEpoch: this.networkEpoch,
        reason: `ignored_duplicate_${eventType}(netId=${netId}, bearer=${primaryBearer})`
      };
    }

    this.networkAvailable = true;
    this.networkEpoch += 1;
    this.activePhysicalNetId = netId;
    this.activeBearer = primaryBearer;
    this.activeInterface = resolvedIface;
    if (physicalChanged) {
      this.lastDnsSignature = dnsSignature;
      this.lastRouteSignature = routeSignature;
    } else {
      this.lastDnsSignature = resolvedDns;
      this.lastRouteSignature = resolvedRoute;
    }

    const combinedSig: string = `${this.lastRouteSignature}#${this.lastDnsSignature}`;
    const payload: string = `${primaryBearer}|${this.activeInterface}|${combinedSig}`;

    if (!physicalChanged && (dnsChanged || routeChanged)) {
      this.softDnsRouteResetCount += 1;
      const changeTag: string = dnsChanged && routeChanged
        ? 'dns_route_changed'
        : (dnsChanged ? 'dns_changed' : 'route_changed');
      return {
        shouldNotifyCore: true,
        changeKind: 'SOFT_DNS_ROUTE',
        effectiveAvailable: true,
        effectiveBearer: primaryBearer,
        effectiveNetId: netId,
        effectiveInterface: this.activeInterface,
        coreNetPayload: payload,
        networkEpoch: this.networkEpoch,
        reason: `${changeTag}_${eventType}(netId=${netId}, bearer=${primaryBearer})`
      };
    }

    this.effectiveSwitchCount += 1;
    this.hardInterfaceResetCount += 1;
    const kind: NetworkChangeKind = restoredFromOffline ? 'RESTORED' : 'HARD_SWITCH';
    const prefix: string = restoredFromOffline ? 'restored' : 'effective';
    const decision: CoalescedNetworkDecision = {
      shouldNotifyCore: true,
      changeKind: kind,
      effectiveAvailable: true,
      effectiveBearer: primaryBearer,
      effectiveNetId: netId,
      effectiveInterface: this.activeInterface,
      coreNetPayload: payload,
      networkEpoch: this.networkEpoch,
      reason: `${prefix}_${eventType}(netId=${netId}, bearer=${primaryBearer}, iface=${this.activeInterface})`
    };
    if (netId > 0 && (bearerChanged || interfaceChanged)) {
      decision.physicalIdentityChanged = true;
    }
    return decision;
  }

  public getStats(): NetworkCoalescerStats {
    return {
      rawCallbackCount: this.rawCallbackCount,
      effectiveSwitchCount: this.effectiveSwitchCount,
      softDnsRouteResetCount: this.softDnsRouteResetCount,
      hardInterfaceResetCount: this.hardInterfaceResetCount,
      ignoredDuplicateCount: this.ignoredDuplicateCount,
      ignoredStaleLostCount: this.ignoredStaleLostCount,
      ignoredVpnCount: this.ignoredVpnCount,
      ignoredSecondaryNetCount: this.ignoredSecondaryNetCount,
      activePhysicalNetId: this.activePhysicalNetId,
      activeBearer: this.activeBearer,
      activeInterface: this.activeInterface,
      networkAvailable: this.networkAvailable,
      networkEpoch: this.networkEpoch
    };
  }
}
