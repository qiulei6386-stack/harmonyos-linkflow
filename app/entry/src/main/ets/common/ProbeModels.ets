export enum ConnectionState {
  DISCONNECTED = 'DISCONNECTED',
  CONNECTING = 'CONNECTING',
  CONNECTED = 'CONNECTED',
  DISCONNECTING = 'DISCONNECTING',
  RETRYING = 'RETRYING',
  FAILED = 'FAILED',
  ACTION_REQUIRED = 'ACTION_REQUIRED'
}

export enum Stage1ProbePhase {
  IDLE = 'IDLE',
  REQUESTING_AUTH = 'REQUESTING_AUTH',
  AUTH_DENIED = 'AUTH_DENIED',
  TUN_PROBE_ACTIVE = 'TUN_PROBE_ACTIVE',
  STOPPING = 'STOPPING',
  ERROR = 'ERROR'
}

export enum SplitTunnelMode {
  ALL_APPS = 'ALL_APPS',
  ALLOW_LIST = 'ALLOW_LIST',
  BYPASS_LIST = 'BYPASS_LIST'
}

export interface VpnProbeRequest {
  requestId: string;
  createdAtMs: number;
  tunAddress: string;
  prefixLength: number;
  mtu: number;
  dnsAddresses: Array<string>;
  splitMode: SplitTunnelMode;
  splitBundleNames: Array<string>;
  includeSelfInSplit: boolean;
  isDefaultRoute: boolean;
  acceptIpv4: boolean;
  acceptIpv6: boolean;
}

export interface VpnProbeSnapshot {
  phase: Stage1ProbePhase;
  connectionStateMirror: ConnectionState;
  dataPlaneAttached: boolean;
  requestId: string;
  updatedAtMs: number;
  tunFd: number;
  protectProcessNetStatus: string;
  authorizationGranted: boolean | null;
  lastErrorCode: number;
  lastErrorMessage: string;
  activeSplitMode: SplitTunnelMode;
  appliedSplitCount: number;
  extensionAlive: boolean;
  note: string;
}

export interface ProbeEvent {
  id: string;
  timestampMs: number;
  category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system';
  source: 'ui' | 'extension' | 'system';
  level: 'info' | 'warn' | 'error';
  code: number;
  message: string;
}

export interface AppVisibilityItem {
  name: string;
  queryTarget: string;
  method: 'getBundleInfoForSelf' | 'canOpenLink' | 'privilegedListCheck';
  supported: boolean;
  statusText: string;
}

export interface NetworkEventRecord {
  timestampMs: number;
  source: 'ui' | 'extension';
  eventType: string;
  bearerTypes: Array<string>;
  netId: number;
  detail: string;
}

export interface PowerSnapshot {
  sampledAtMs: number;
  batterySOC: number;
  batteryTemperatureC: number;
  chargingStatus: number;
  powerMode: number;
  powerModeLabel: string;
  isScreenActive: boolean;
  osFullName: string;
  sdkApiVersion: number;
}

export interface Stage1Report {
  reportVersion: string;
  generatedAtMs: number;
  disclaimer: string;
  selfBundleName: string;
  vpnSnapshot: VpnProbeSnapshot;
  powerSnapshot: PowerSnapshot | null;
  appVisibilityChecks: Array<AppVisibilityItem>;
  networkEvents: Array<NetworkEventRecord>;
  events: Array<ProbeEvent>;
}

export class StateTransitionGuard {
  public static canTransition(fromState: ConnectionState, toState: ConnectionState): boolean {
    if (fromState === toState) {
      return true;
    }
    switch (fromState) {
      case ConnectionState.DISCONNECTED:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.FAILED;
      case ConnectionState.CONNECTING:
        return toState === ConnectionState.CONNECTED ||
          toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.RETRYING ||
          toState === ConnectionState.FAILED ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.CONNECTED:
        return toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.RETRYING ||
          toState === ConnectionState.FAILED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.RETRYING:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.CONNECTED ||
          toState === ConnectionState.DISCONNECTING ||
          toState === ConnectionState.FAILED ||
          toState === ConnectionState.ACTION_REQUIRED ||
          toState === ConnectionState.DISCONNECTED;
      case ConnectionState.DISCONNECTING:
        return toState === ConnectionState.DISCONNECTED ||
          toState === ConnectionState.FAILED;
      case ConnectionState.FAILED:
      case ConnectionState.ACTION_REQUIRED:
        return toState === ConnectionState.CONNECTING ||
          toState === ConnectionState.DISCONNECTED;
      default:
        return false;
    }
  }
}

export function createIdleVpnSnapshot(): VpnProbeSnapshot {
  const snapshot: VpnProbeSnapshot = {
    phase: Stage1ProbePhase.IDLE,
    connectionStateMirror: ConnectionState.DISCONNECTED,
    dataPlaneAttached: false,
    requestId: '',
    updatedAtMs: 0,
    tunFd: -1,
    protectProcessNetStatus: 'not_tested',
    authorizationGranted: null,
    lastErrorCode: 0,
    lastErrorMessage: '',
    activeSplitMode: SplitTunnelMode.ALL_APPS,
    appliedSplitCount: 0,
    extensionAlive: false,
    note: 'Stage 1 probe idle. No proxy core attached.'
  };
  return snapshot;
}
