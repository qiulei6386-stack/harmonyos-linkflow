import { vpnExtension, VpnExtensionAbility, connection } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ConnectionState,
  ProbeEvent,
  SplitTunnelMode,
  Stage1ProbePhase,
  VpnProbeRequest,
  VpnProbeSnapshot,
  createIdleVpnSnapshot
} from '../common/ProbeModels';
import { ProbeBridge } from '../common/ProbeBridge';
import { VpnConfigRules, ValidatedVpnDescriptor } from '../common/VpnConfigRules';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowVpnExt';

export default class LinkFlowVpnExtensionAbility extends VpnExtensionAbility {
  private vpnConnection: vpnExtension.VpnConnection | null = null;
  private netConn: connection.NetConnection | null = null;
  private bridge: ProbeBridge | null = null;
  private currentTunFd: number = -1;
  private activeRequestId: string = '';

  onCreate(want: Want): void {
    const now: number = Date.now();
    this.bridge = new ProbeBridge(this.context.filesDir);
    this.recordEvent('vpn', 'info', 0, `VpnExtensionAbility.onCreate invoked (bundle=${want.bundleName ?? 'self'})`);
    this.registerNetworkObserver();
    void this.initializeProbeTunnel(want, now);
  }

  onDestroy(): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'LinkFlowVpnExtensionAbility onDestroy');
    this.unregisterNetworkObserver();
    void this.teardownProbeTunnel();
  }

  private async initializeProbeTunnel(want: Want, startedAtMs: number): Promise<void> {
    const loaded: VpnProbeRequest | null = this.bridge !== null ? this.bridge.loadRequest() : null;
    const request: VpnProbeRequest = loaded !== null ? loaded : this.buildFallbackRequest(startedAtMs);
    this.activeRequestId = request.requestId;

    const selfBundle: string = want.bundleName ?? 'com.linkflow.harmonyos.probe';
    const descriptor: ValidatedVpnDescriptor = VpnConfigRules.buildProbeDescriptor(request, selfBundle);

    const snapshot: VpnProbeSnapshot = createIdleVpnSnapshot();
    snapshot.requestId = request.requestId;
    snapshot.updatedAtMs = Date.now();
    snapshot.authorizationGranted = true;
    snapshot.activeSplitMode = request.splitMode;
    snapshot.extensionAlive = true;

    if (!descriptor.valid) {
      snapshot.phase = Stage1ProbePhase.ERROR;
      snapshot.connectionStateMirror = ConnectionState.FAILED;
      snapshot.lastErrorCode = 401;
      snapshot.lastErrorMessage = descriptor.errors.join('; ');
      snapshot.note = 'Stage 1 config validation failed before calling VpnConnection.create().';
      this.saveSnapshot(snapshot);
      this.recordEvent('vpn', 'error', 401, snapshot.lastErrorMessage);
      return;
    }

    try {
      this.vpnConnection = vpnExtension.createVpnConnection(this.context);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      snapshot.phase = Stage1ProbePhase.ERROR;
      snapshot.connectionStateMirror = ConnectionState.FAILED;
      snapshot.lastErrorCode = error.code ?? -1;
      snapshot.lastErrorMessage = error.message ?? 'createVpnConnection failed';
      snapshot.note = 'Failed to create VpnConnection handle.';
      this.saveSnapshot(snapshot);
      this.recordEvent('vpn', 'error', snapshot.lastErrorCode, snapshot.lastErrorMessage);
      return;
    }

    // Step 1: Attempt process-level physical network protection (API 22+)
    try {
      await this.vpnConnection.protectProcessNet();
      snapshot.protectProcessNetStatus = 'ok (API 22+ protectProcessNet succeeded)';
      this.recordEvent('vpn', 'info', 0, 'VpnConnection.protectProcessNet() succeeded');
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      snapshot.protectProcessNetStatus = `error code=${code}: ${error.message ?? 'unknown'}`;
      this.recordEvent('vpn', 'warn', code, `protectProcessNet() failed: ${snapshot.protectProcessNetStatus}`);
    }

    // Step 2: Construct typed VpnConfig (never setting both trustedApplications and blockedApplications)
    const vpnRoutes: Array<connection.RouteInfo> = [];
    for (let i = 0; i < descriptor.routes.length; i++) {
      const r = descriptor.routes[i];
      const routeEntry: connection.RouteInfo = {
        interface: '',
        destination: {
          address: {
            address: r.destinationAddress,
            family: r.family,
            port: 0
          },
          prefixLength: r.prefixLength
        },
        gateway: {
          address: '',
          family: r.family,
          port: 0
        },
        hasGateway: false,
        isDefaultRoute: r.isDefaultRoute
      };
      vpnRoutes.push(routeEntry);
    }

    const vpnConfig: vpnExtension.VpnConfig = {
      addresses: [
        {
          address: {
            address: descriptor.tunAddress,
            family: 1,
            port: 0
          },
          prefixLength: descriptor.prefixLength
        }
      ],
      routes: vpnRoutes,
      dnsAddresses: descriptor.dnsAddresses,
      mtu: descriptor.mtu,
      isIPv4Accepted: descriptor.acceptIpv4,
      isIPv6Accepted: descriptor.acceptIpv6,
      isInternal: false,
      isBlocking: false
    };

    if (descriptor.trustedApplications.length > 0) {
      vpnConfig.trustedApplications = descriptor.trustedApplications;
      snapshot.appliedSplitCount = descriptor.trustedApplications.length;
    } else if (descriptor.blockedApplications.length > 0) {
      vpnConfig.blockedApplications = descriptor.blockedApplications;
      snapshot.appliedSplitCount = descriptor.blockedApplications.length;
    }

    // Step 3: Call VpnConnection.create(vpnConfig) to obtain real TUN file descriptor
    try {
      const tunFd: number = await this.vpnConnection.create(vpnConfig);
      this.currentTunFd = tunFd;
      snapshot.phase = Stage1ProbePhase.TUN_PROBE_ACTIVE;
      // Intentionally NOT ConnectionState.CONNECTED because Stage 1 has no proxy data plane yet.
      snapshot.connectionStateMirror = ConnectionState.DISCONNECTED;
      snapshot.dataPlaneAttached = false;
      snapshot.tunFd = tunFd;
      snapshot.updatedAtMs = Date.now();
      snapshot.note = `TUN interface created (fd=${tunFd}). Stage 1 probe mode: no proxy core attached.`;
      this.saveSnapshot(snapshot);
      this.recordEvent('vpn', 'info', 0, `VpnConnection.create() succeeded, tunFd=${tunFd}`);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      snapshot.phase = errCode === 2203001 ? Stage1ProbePhase.AUTH_DENIED : Stage1ProbePhase.ERROR;
      snapshot.connectionStateMirror = errCode === 2203001 ? ConnectionState.ACTION_REQUIRED : ConnectionState.FAILED;
      snapshot.tunFd = -1;
      snapshot.lastErrorCode = errCode;
      snapshot.lastErrorMessage = error.message ?? 'VpnConnection.create failed';
      snapshot.updatedAtMs = Date.now();
      snapshot.note = this.explainVpnError(errCode);
      this.saveSnapshot(snapshot);
      this.recordEvent('vpn', 'error', errCode, `VpnConnection.create() failed code=${errCode}: ${snapshot.lastErrorMessage}`);
    }
  }

  private async teardownProbeTunnel(): Promise<void> {
    if (this.vpnConnection !== null) {
      try {
        await this.vpnConnection.destroy();
        this.recordEvent('vpn', 'info', 0, `VpnConnection.destroy() succeeded (previous tunFd=${this.currentTunFd})`);
      } catch (err) {
        const error: BusinessError = err as BusinessError;
        this.recordEvent('vpn', 'warn', error.code ?? -1, `VpnConnection.destroy() failed: ${error.message ?? ''}`);
      }
      this.vpnConnection = null;
    }
    this.currentTunFd = -1;
    const idle: VpnProbeSnapshot = createIdleVpnSnapshot();
    idle.requestId = this.activeRequestId;
    idle.updatedAtMs = Date.now();
    idle.note = 'VpnExtensionAbility destroyed and TUN released cleanly.';
    this.saveSnapshot(idle);
    this.recordEvent('vpn', 'info', 0, 'VpnExtensionAbility.onDestroy completed');
  }

  private registerNetworkObserver(): void {
    try {
      const conn: connection.NetConnection = connection.createNetConnection();
      conn.on('netAvailable', (netHandle: connection.NetHandle) => {
        this.recordEvent('network', 'info', 0, `[ext] netAvailable netId=${netHandle.netId}`);
      });
      conn.on('netCapabilitiesChange', (data: connection.NetCapabilityInfo) => {
        const bearers: Array<string> = this.mapBearers(data.netCap.bearerTypes);
        this.recordEvent(
          'network',
          'info',
          0,
          `[ext] netCapabilitiesChange netId=${data.netHandle.netId} bearers=${bearers.join(',')}`
        );
      });
      conn.on('netLost', (netHandle: connection.NetHandle) => {
        this.recordEvent('network', 'warn', 0, `[ext] netLost netId=${netHandle.netId}`);
      });
      conn.on('netUnavailable', () => {
        this.recordEvent('network', 'warn', 0, '[ext] netUnavailable');
      });
      conn.register((err: BusinessError) => {
        if (err) {
          this.recordEvent('network', 'warn', err.code ?? -1, `[ext] NetConnection.register err=${err.code}`);
        }
      });
      this.netConn = conn;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.recordEvent('network', 'warn', error.code ?? -1, `[ext] registerNetworkObserver exception`);
    }
  }

  private unregisterNetworkObserver(): void {
    if (this.netConn === null) {
      return;
    }
    try {
      this.netConn.unregister((_err: BusinessError) => {
        // best-effort cleanup
      });
    } catch (_err) {
      // ignore unregister exception during teardown
    }
    this.netConn = null;
  }

  private mapBearers(types: Array<connection.NetBearType>): Array<string> {
    const labels: Array<string> = [];
    for (let i = 0; i < types.length; i++) {
      const t: connection.NetBearType = types[i];
      if (t === connection.NetBearType.BEARER_CELLULAR) {
        labels.push('CELLULAR');
      } else if (t === connection.NetBearType.BEARER_WIFI) {
        labels.push('WIFI');
      } else if (t === connection.NetBearType.BEARER_ETHERNET) {
        labels.push('ETHERNET');
      } else {
        labels.push(`OTHER(${t})`);
      }
    }
    return labels;
  }

  private buildFallbackRequest(now: number): VpnProbeRequest {
    const fallback: VpnProbeRequest = {
      requestId: `fallback_${now}`,
      createdAtMs: now,
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALL_APPS,
      splitBundleNames: [],
      includeSelfInSplit: false,
      isDefaultRoute: false,
      acceptIpv4: true,
      acceptIpv6: false
    };
    return fallback;
  }

  private explainVpnError(code: number): string {
    switch (code) {
      case 2200001:
        return '2200001: Invalid parameter value in VpnConfig.';
      case 2200002:
        return '2200002: Cannot connect to VPN system service.';
      case 2200003:
        return '2200003: System internal error (verify ohos.permission.INTERNET).';
      case 2203001:
        return '2203001: VPN creation denied (check device user type / non-GUEST).';
      case 2203002:
        return '2203002: Another VPN already exists; disconnect existing VPN first.';
      default:
        return `VPN error code=${code}`;
    }
  }

  private saveSnapshot(snapshot: VpnProbeSnapshot): void {
    if (this.bridge !== null) {
      this.bridge.saveSnapshot(snapshot);
    }
  }

  private recordEvent(
    category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system',
    level: 'info' | 'warn' | 'error',
    code: number,
    message: string
  ): void {
    const now: number = Date.now();
    hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s] code=%{public}d %{public}s', category, code, message);
    if (this.bridge !== null) {
      const event: ProbeEvent = {
        id: `ext_${now}_${Math.floor(Math.random() * 1000)}`,
        timestampMs: now,
        category: category,
        source: 'extension',
        level: level,
        code: code,
        message: message
      };
      this.bridge.appendEvent(event);
    }
  }
}
