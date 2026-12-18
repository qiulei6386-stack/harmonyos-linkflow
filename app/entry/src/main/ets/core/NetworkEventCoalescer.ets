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
  effectiveAvailable: boolean;
  effectiveBearer: string;
  effectiveNetId: number;
  effectiveInterface: string;
  coreNetPayload: string;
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
  activePhysicalNetId: number;
  activeBearer: string;
  activeInterface: string;
  networkAvailable: boolean;
}

export class NetworkEventCoalescer {
  private activePhysicalNetId: number = 0;
  private activeBearer: string = '';
  private activeInterface: string = '';
  private networkAvailable: boolean = true;
  private lastDnsSignature: string = '';
  private lastRouteSignature: string = '';

  private rawCallbackCount: number = 0;
  private effectiveSwitchCount: number = 0;
  private softDnsRouteResetCount: number = 0;
  private hardInterfaceResetCount: number = 0;
  private ignoredDuplicateCount: number = 0;
  private ignoredStaleLostCount: number = 0;
  private ignoredVpnCount: number = 0;

  public reset(): void {
    this.activePhysicalNetId = 0;
    this.activeBearer = '';
    this.activeInterface = '';
    this.networkAvailable = true;
    this.lastDnsSignature = '';
    this.lastRouteSignature = '';
    this.rawCallbackCount = 0;
    this.effectiveSwitchCount = 0;
    this.softDnsRouteResetCount = 0;
    this.hardInterfaceResetCount = 0;
    this.ignoredDuplicateCount = 0;
    this.ignoredStaleLostCount = 0;
    this.ignoredVpnCount = 0;
  }

  public evaluate(
    eventType: NetworkCallbackType,
    netId: number,
    bearers: Array<string>,
    dnsSignature: string = '',
    interfaceName: string = '',
    routeSignature: string = ''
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
          reason: 'ignored_duplicate_netLost_while_offline'
        };
      }
      this.networkAvailable = false;
      this.activePhysicalNetId = 0;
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
          reason: 'ignored_duplicate_netUnavailable'
        };
      }
      this.networkAvailable = false;
      this.activePhysicalNetId = 0;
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
        reason: 'effective_netUnavailable'
      };
    }

    const primaryBearer: string = bearers.length > 0
      ? bearers[0]
      : (this.activeBearer.length > 0 ? this.activeBearer : 'UNKNOWN');
    const resolvedIface: string = interfaceName.length > 0 ? interfaceName : this.activeInterface;
    const resolvedDns: string = dnsSignature.length > 0 ? dnsSignature : this.lastDnsSignature;
    const resolvedRoute: string = routeSignature.length > 0 ? routeSignature : this.lastRouteSignature;

    const restoredFromOffline: boolean = !this.networkAvailable;
    const physicalChanged: boolean = restoredFromOffline ||
      this.activePhysicalNetId !== netId ||
      this.activeBearer !== primaryBearer ||
      (interfaceName.length > 0 && this.activeInterface.length > 0 && this.activeInterface !== interfaceName);

    const dnsChanged: boolean = !physicalChanged &&
      dnsSignature.length > 0 &&
      this.lastDnsSignature !== dnsSignature;
    const routeChanged: boolean = !physicalChanged &&
      routeSignature.length > 0 &&
      this.lastRouteSignature !== routeSignature;

    if (!physicalChanged && !dnsChanged && !routeChanged) {
      // Absorb initial interface metadata enrichment without resetting core when netId+bearer are identical
      if (interfaceName.length > 0 && this.activeInterface.length === 0) {
        this.activeInterface = interfaceName;
      }
      this.ignoredDuplicateCount += 1;
      return {
        shouldNotifyCore: false,
        changeKind: 'NONE',
        effectiveAvailable: true,
        effectiveBearer: primaryBearer,
        effectiveNetId: netId,
        effectiveInterface: this.activeInterface,
        coreNetPayload: '',
        reason: `ignored_duplicate_${eventType}(netId=${netId}, bearer=${primaryBearer})`
      };
    }

    this.networkAvailable = true;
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
        reason: `${changeTag}_${eventType}(netId=${netId}, bearer=${primaryBearer})`
      };
    }

    this.effectiveSwitchCount += 1;
    this.hardInterfaceResetCount += 1;
    const kind: NetworkChangeKind = restoredFromOffline ? 'RESTORED' : 'HARD_SWITCH';
    const prefix: string = restoredFromOffline ? 'restored' : 'effective';
    return {
      shouldNotifyCore: true,
      changeKind: kind,
      effectiveAvailable: true,
      effectiveBearer: primaryBearer,
      effectiveNetId: netId,
      effectiveInterface: this.activeInterface,
      coreNetPayload: payload,
      reason: `${prefix}_${eventType}(netId=${netId}, bearer=${primaryBearer}, iface=${this.activeInterface})`
    };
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
      activePhysicalNetId: this.activePhysicalNetId,
      activeBearer: this.activeBearer,
      activeInterface: this.activeInterface,
      networkAvailable: this.networkAvailable
    };
  }
}
