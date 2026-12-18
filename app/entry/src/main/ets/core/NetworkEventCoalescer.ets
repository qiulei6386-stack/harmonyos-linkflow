export type NetworkCallbackType =
  | 'netAvailable'
  | 'netCapabilitiesChange'
  | 'netLost'
  | 'netUnavailable';

export interface CoalescedNetworkDecision {
  shouldNotifyCore: boolean;
  effectiveAvailable: boolean;
  effectiveBearer: string;
  effectiveNetId: number;
  reason: string;
}

export interface NetworkCoalescerStats {
  rawCallbackCount: number;
  effectiveSwitchCount: number;
  ignoredDuplicateCount: number;
  ignoredStaleLostCount: number;
  activePhysicalNetId: number;
  activeBearer: string;
  networkAvailable: boolean;
}

export class NetworkEventCoalescer {
  private activePhysicalNetId: number = 0;
  private activeBearer: string = '';
  private networkAvailable: boolean = true;
  private lastDnsSignature: string = '';

  private rawCallbackCount: number = 0;
  private effectiveSwitchCount: number = 0;
  private ignoredDuplicateCount: number = 0;
  private ignoredStaleLostCount: number = 0;

  public reset(): void {
    this.activePhysicalNetId = 0;
    this.activeBearer = '';
    this.networkAvailable = true;
    this.lastDnsSignature = '';
    this.rawCallbackCount = 0;
    this.effectiveSwitchCount = 0;
    this.ignoredDuplicateCount = 0;
    this.ignoredStaleLostCount = 0;
  }

  public evaluate(
    eventType: NetworkCallbackType,
    netId: number,
    bearers: Array<string>,
    dnsSignature: string = ''
  ): CoalescedNetworkDecision {
    this.rawCallbackCount += 1;

    if (bearers.indexOf('VPN') >= 0) {
      return {
        shouldNotifyCore: false,
        effectiveAvailable: this.networkAvailable,
        effectiveBearer: this.activeBearer,
        effectiveNetId: this.activePhysicalNetId,
        reason: 'ignored_vpn_bearer'
      };
    }

    if (eventType === 'netLost') {
      if (this.activePhysicalNetId > 0 && netId > 0 && netId !== this.activePhysicalNetId) {
        this.ignoredStaleLostCount += 1;
        return {
          shouldNotifyCore: false,
          effectiveAvailable: this.networkAvailable,
          effectiveBearer: this.activeBearer,
          effectiveNetId: this.activePhysicalNetId,
          reason: `ignored_stale_netLost(lost=${netId}, active=${this.activePhysicalNetId})`
        };
      }
      if (!this.networkAvailable) {
        this.ignoredDuplicateCount += 1;
        return {
          shouldNotifyCore: false,
          effectiveAvailable: false,
          effectiveBearer: 'LOST',
          effectiveNetId: 0,
          reason: 'ignored_duplicate_netLost_while_offline'
        };
      }
      this.networkAvailable = false;
      this.activePhysicalNetId = 0;
      this.effectiveSwitchCount += 1;
      return {
        shouldNotifyCore: true,
        effectiveAvailable: false,
        effectiveBearer: 'LOST',
        effectiveNetId: netId,
        reason: `effective_netLost(netId=${netId})`
      };
    }

    if (eventType === 'netUnavailable') {
      if (!this.networkAvailable) {
        this.ignoredDuplicateCount += 1;
        return {
          shouldNotifyCore: false,
          effectiveAvailable: false,
          effectiveBearer: 'NONE',
          effectiveNetId: 0,
          reason: 'ignored_duplicate_netUnavailable'
        };
      }
      this.networkAvailable = false;
      this.activePhysicalNetId = 0;
      this.effectiveSwitchCount += 1;
      return {
        shouldNotifyCore: true,
        effectiveAvailable: false,
        effectiveBearer: 'NONE',
        effectiveNetId: 0,
        reason: 'effective_netUnavailable'
      };
    }

    const primaryBearer: string = bearers.length > 0
      ? bearers[0]
      : (this.activeBearer.length > 0 ? this.activeBearer : 'UNKNOWN');

    const sameTuple: boolean = this.networkAvailable &&
      this.activePhysicalNetId === netId &&
      this.activeBearer === primaryBearer &&
      this.lastDnsSignature === dnsSignature;

    if (sameTuple) {
      this.ignoredDuplicateCount += 1;
      return {
        shouldNotifyCore: false,
        effectiveAvailable: true,
        effectiveBearer: primaryBearer,
        effectiveNetId: netId,
        reason: `ignored_duplicate_${eventType}(netId=${netId}, bearer=${primaryBearer})`
      };
    }

    const restoredFromOffline: boolean = !this.networkAvailable;
    const dnsChanged: boolean = this.activePhysicalNetId === netId && this.lastDnsSignature !== dnsSignature;
    this.networkAvailable = true;
    this.activePhysicalNetId = netId;
    this.activeBearer = primaryBearer;
    this.lastDnsSignature = dnsSignature;
    this.effectiveSwitchCount += 1;

    let reasonLabel: string = `effective_${eventType}(netId=${netId}, bearer=${primaryBearer})`;
    if (restoredFromOffline) {
      reasonLabel = `restored_${eventType}(netId=${netId}, bearer=${primaryBearer})`;
    } else if (dnsChanged) {
      reasonLabel = `dns_changed_${eventType}(netId=${netId}, bearer=${primaryBearer})`;
    }
    return {
      shouldNotifyCore: true,
      effectiveAvailable: true,
      effectiveBearer: primaryBearer,
      effectiveNetId: netId,
      reason: reasonLabel
    };
  }

  public getStats(): NetworkCoalescerStats {
    return {
      rawCallbackCount: this.rawCallbackCount,
      effectiveSwitchCount: this.effectiveSwitchCount,
      ignoredDuplicateCount: this.ignoredDuplicateCount,
      ignoredStaleLostCount: this.ignoredStaleLostCount,
      activePhysicalNetId: this.activePhysicalNetId,
      activeBearer: this.activeBearer,
      networkAvailable: this.networkAvailable
    };
  }
}
