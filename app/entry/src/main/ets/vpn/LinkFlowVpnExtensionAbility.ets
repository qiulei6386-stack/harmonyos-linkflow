import { vpnExtension, VpnExtensionAbility, connection } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ConnectionState,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase,
  VpnDestroyResult
} from '../common/ProbeModels';
import type {
  ExtensionRuntimeSnapshot,
  ProbeEvent,
  VpnProbeRequest
} from '../common/ProbeModels';
import { ProbeBridge } from '../common/ProbeBridge';
import { VpnConfigRules } from '../common/VpnConfigRules';
import type { ValidatedVpnDescriptor } from '../common/VpnConfigRules';
import { NativeCoreAdapter } from '../core/NativeCoreAdapter';
import type { NativeCoreActionResult } from '../core/NativeCoreAdapter';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowVpnExt';

export default class LinkFlowVpnExtensionAbility extends VpnExtensionAbility {
  private vpnConnection: vpnExtension.VpnConnection | null = null;
  private netConn: connection.NetConnection | null = null;
  private bridge: ProbeBridge | null = null;
  private currentTunFd: number = -1;
  private activeRequestId: string = '';
  private activeGeneration: number = 0;
  private activeSplitMode: SplitTunnelMode = SplitTunnelMode.ALL_APPS;
  private protectStatus: string = 'not_tested';
  private destroying: boolean = false;
  private coreRunning: boolean = false;
  private coreEnabledForSession: boolean = false;
  private extEventSeq: number = 0;

  onCreate(want: Want): void {
    const now: number = Date.now();
    this.destroying = false;
    this.coreRunning = false;
    this.bridge = new ProbeBridge(this.context.filesDir, 'ext');

    const loaded: VpnProbeRequest | null = this.bridge.loadRequest();
    const request: VpnProbeRequest = loaded !== null ? loaded : this.buildFallbackRequest(now);
    const paramGen: number = this.readGenerationFromWant(want);
    const myGen: number = paramGen > request.generation ? paramGen : request.generation;

    this.activeGeneration = myGen;
    this.activeRequestId = request.requestId;
    this.activeSplitMode = request.splitMode;
    this.coreEnabledForSession = request.enableSingBoxCore === true;
    this.protectStatus = 'pending';

    const createdSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
      ExtensionLifecycleState.CREATED,
      Stage1ProbePhase.REQUESTING_AUTH,
      ConnectionState.CONNECTING,
      true
    );
    createdSnap.note = this.coreEnabledForSession
      ? 'VpnExtensionAbility.onCreate started (Stage 2 sing-box mode).'
      : 'VpnExtensionAbility.onCreate started (Stage 1 TUN probe mode).';
    this.saveExtensionSnapshot(createdSnap);

    this.recordEvent(
      'vpn',
      'info',
      0,
      `VpnExtensionAbility.onCreate invoked (bundle=${want.bundleName ?? 'self'}, gen=${myGen}, core=${this.coreEnabledForSession})`
    );
    this.registerNetworkObserver();
    void this.initializeProbeTunnel(want, request, myGen);
  }

  onDestroy(): void {
    const now: number = Date.now();
    this.destroying = true;
    hilog.info(LOG_DOMAIN, LOG_TAG, 'LinkFlowVpnExtensionAbility onDestroy (gen=%{public}d, fd=%{public}d, core=%{public}s)',
      this.activeGeneration, this.currentTunFd, String(this.coreRunning));

    this.unregisterNetworkObserver();

    // Stop sing-box engine BEFORE closing or destroying TUN fd so goroutines unwind cleanly.
    if (this.coreRunning || this.coreEnabledForSession) {
      const coreStop: NativeCoreActionResult = NativeCoreAdapter.stopCore();
      this.coreRunning = false;
      this.recordEvent(
        'vpn',
        coreStop.ok ? 'info' : 'warn',
        0,
        `NativeCoreAdapter.stopCore onDestroy ok=${coreStop.ok} detail=${coreStop.detail} err=${coreStop.errorCode}`
      );
    }

    const prevFd: number = this.currentTunFd;
    const conn: vpnExtension.VpnConnection | null = this.vpnConnection;
    const myGen: number = this.activeGeneration;
    const reqId: string = this.activeRequestId;
    this.currentTunFd = -1;
    this.vpnConnection = null;

    // Synchronously persist teardown marker BEFORE any await or process termination.
    const teardownSnap: ExtensionRuntimeSnapshot = {
      generation: myGen,
      requestId: reqId,
      lifecycleState: ExtensionLifecycleState.TEARDOWN_STARTED,
      phase: Stage1ProbePhase.STOPPING,
      connectionStateMirror: ConnectionState.DISCONNECTING,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      previousTunFd: prevFd,
      protectProcessNetStatus: this.protectStatus,
      activeSplitMode: this.activeSplitMode,
      appliedSplitCount: 0,
      extensionAlive: false,
      destroyResult: conn !== null ? VpnDestroyResult.PENDING : VpnDestroyResult.SUCCEEDED,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: now,
      note: `onDestroy entered synchronously (previousTunFd=${prevFd}).`
    };
    this.saveExtensionSnapshot(teardownSnap);
    this.recordEvent('vpn', 'info', 0, `VpnExtensionAbility.onDestroy entered (previousTunFd=${prevFd})`);

    if (conn !== null) {
      void this.finalizeDestroy(conn, prevFd, myGen, reqId);
    } else {
      const doneSnap: ExtensionRuntimeSnapshot = this.buildDestroyedSnapshot(
        myGen,
        reqId,
        prevFd,
        'VpnExtensionAbility destroyed (no active VpnConnection).'
      );
      this.saveExtensionSnapshot(doneSnap);
      this.recordEvent('vpn', 'info', 0, 'VpnExtensionAbility.onDestroy completed (no handle)');
    }
  }

  private async initializeProbeTunnel(
    want: Want,
    request: VpnProbeRequest,
    myGen: number
  ): Promise<void> {
    if (this.destroying || this.activeGeneration !== myGen) {
      return;
    }

    const selfBundle: string = want.bundleName ?? 'com.linkflow.harmonyos.probe';
    const descriptor: ValidatedVpnDescriptor = VpnConfigRules.buildProbeDescriptor(request, selfBundle);

    if (!descriptor.valid) {
      const failSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        Stage1ProbePhase.ERROR,
        ConnectionState.FAILED,
        false
      );
      failSnap.lastErrorCode = 401;
      failSnap.lastErrorMessage = descriptor.errors.join('; ');
      failSnap.note = 'Pre-flight config validation failed before calling VpnConnection.create().';
      this.saveExtensionSnapshot(failSnap);
      this.recordEvent('vpn', 'error', 401, failSnap.lastErrorMessage);
      return;
    }

    let singBoxConfigJson: string = '';
    if (request.enableSingBoxCore === true) {
      const loadedConfig: string | null = this.bridge !== null
        ? this.bridge.loadSingBoxConfig(request.singBoxConfigPath)
        : null;
      if (loadedConfig === null || loadedConfig.trim().length === 0) {
        const cfgErrSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ERROR,
          Stage1ProbePhase.ERROR,
          ConnectionState.FAILED,
          false
        );
        cfgErrSnap.lastErrorCode = -2002;
        cfgErrSnap.coreErrorCode = 'ERR_CONFIG_MISSING';
        cfgErrSnap.lastErrorMessage = 'Missing sing-box config JSON in sandbox for Stage 2 session.';
        cfgErrSnap.note = cfgErrSnap.lastErrorMessage;
        this.saveExtensionSnapshot(cfgErrSnap);
        this.recordEvent('vpn', 'error', -2002, cfgErrSnap.lastErrorMessage);
        return;
      }
      singBoxConfigJson = loadedConfig;
    }

    let localConn: vpnExtension.VpnConnection | null = null;
    try {
      localConn = vpnExtension.createVpnConnection(this.context);
      this.vpnConnection = localConn;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const errSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        Stage1ProbePhase.ERROR,
        ConnectionState.FAILED,
        false
      );
      errSnap.lastErrorCode = error.code ?? -1;
      errSnap.lastErrorMessage = error.message ?? 'createVpnConnection failed';
      errSnap.note = 'Failed to create VpnConnection handle.';
      this.saveExtensionSnapshot(errSnap);
      this.recordEvent('vpn', 'error', errSnap.lastErrorCode, errSnap.lastErrorMessage);
      return;
    }

    if (this.destroying || this.activeGeneration !== myGen) {
      await this.destroyAbandonedConnection(localConn, -1, myGen, 'after createVpnConnection');
      return;
    }

    // Step 1: Process-level physical network protection (API 22+)
    try {
      await localConn.protectProcessNet();
      this.protectStatus = 'ok (API 22+ protectProcessNet succeeded)';
      this.recordEvent('vpn', 'info', 0, 'VpnConnection.protectProcessNet() succeeded');
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      this.protectStatus = `error code=${code}: ${error.message ?? 'unknown'}`;
      this.recordEvent('vpn', 'warn', code, `protectProcessNet() failed: ${this.protectStatus}`);
    }

    if (this.destroying || this.activeGeneration !== myGen) {
      await this.destroyAbandonedConnection(localConn, -1, myGen, 'after protectProcessNet');
      return;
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

    let splitCount: number = 0;
    if (descriptor.trustedApplications.length > 0) {
      vpnConfig.trustedApplications = descriptor.trustedApplications;
      splitCount = descriptor.trustedApplications.length;
    } else if (descriptor.blockedApplications.length > 0) {
      vpnConfig.blockedApplications = descriptor.blockedApplications;
      splitCount = descriptor.blockedApplications.length;
    }

    // Step 3: Call VpnConnection.create(vpnConfig) to obtain real TUN file descriptor
    try {
      const tunFd: number = await localConn.create(vpnConfig);

      // Critical race guard: if onDestroy() ran while create() was awaiting OS IPC, destroy immediately!
      if (this.destroying || this.activeGeneration !== myGen) {
        await this.destroyAbandonedConnection(localConn, tunFd, myGen, 'after VpnConnection.create');
        return;
      }

      this.currentTunFd = tunFd;
      this.recordEvent('vpn', 'info', 0, `VpnConnection.create() succeeded, tunFd=${tunFd}`);

      // Step 4A: Stage 1 TUN-only probe mode (explicitly not CONNECTED)
      if (request.enableSingBoxCore !== true) {
        const activeSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ACTIVE,
          Stage1ProbePhase.TUN_PROBE_ACTIVE,
          ConnectionState.DISCONNECTED,
          true
        );
        activeSnap.tunFd = tunFd;
        activeSnap.appliedSplitCount = splitCount;
        activeSnap.note = `TUN interface created (fd=${tunFd}). Stage 1 probe mode: no proxy core attached.`;
        this.saveExtensionSnapshot(activeSnap);
        return;
      }

      // Step 4B: Stage 2 Mode -> Attach real sing-box core via NAPI + dlopen("libsingbox.so")
      const workDir: string = `${this.context.filesDir}/singbox_work`;
      const cacheDir: string = `${this.context.cacheDir}/singbox_cache`;
      const memLimit: number = request.memLimitMb !== undefined && request.memLimitMb > 0
        ? request.memLimitMb
        : 40;
      const startRes: NativeCoreActionResult = NativeCoreAdapter.startCore(
        tunFd,
        singBoxConfigJson,
        workDir,
        cacheDir,
        memLimit
      );

      if (!startRes.ok || !startRes.running) {
        // Fail-closed: tear down the TUN fd cleanly so no orphan VPN route remains without core data plane!
        const errCodeStr: string = startRes.errorCode.length > 0 ? startRes.errorCode : 'ERR_CORE_START_FAILED';
        const errMsgStr: string = startRes.errorMessage.length > 0
          ? startRes.errorMessage
          : 'libsingbox.so failed to start with real TUN fd';
        this.recordEvent('vpn', 'error', -2001, `sing-box startCore failed [${errCodeStr}]: ${errMsgStr}; releasing TUN fd=${tunFd}`);
        try {
          await localConn.destroy();
        } catch (_destroyErr) {
          // ignore destroy cleanup error after core failure
        }
        this.vpnConnection = null;
        this.currentTunFd = -1;
        this.coreRunning = false;

        const coreFailSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
          ExtensionLifecycleState.ERROR,
          Stage1ProbePhase.ERROR,
          ConnectionState.FAILED,
          false
        );
        coreFailSnap.tunFd = -1;
        coreFailSnap.previousTunFd = tunFd;
        coreFailSnap.appliedSplitCount = splitCount;
        coreFailSnap.coreRunning = false;
        coreFailSnap.dataPlaneAttached = false;
        coreFailSnap.lastErrorCode = -2001;
        coreFailSnap.coreErrorCode = errCodeStr;
        coreFailSnap.lastErrorMessage = `${errCodeStr}: ${errMsgStr}`;
        coreFailSnap.note = `Real TUN fd=${tunFd} was acquired and released cleanly after sing-box core reported ${errCodeStr}.`;
        this.saveExtensionSnapshot(coreFailSnap);
        return;
      }

      if (request.desiredPowerMode !== undefined && request.desiredPowerMode.length > 0) {
        NativeCoreAdapter.updatePowerMode(request.desiredPowerMode);
      }

      this.coreRunning = true;
      const isDryRun: boolean = request.isDryRunOnly === true;
      const stage2Snap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ACTIVE,
        Stage1ProbePhase.TUN_PROBE_ACTIVE,
        isDryRun ? ConnectionState.DISCONNECTED : ConnectionState.CONNECTED,
        true
      );
      stage2Snap.tunFd = tunFd;
      stage2Snap.appliedSplitCount = splitCount;
      stage2Snap.dataPlaneAttached = true;
      stage2Snap.coreRunning = true;
      stage2Snap.note = isDryRun
        ? `Dry-run local TUN + sing-box core active (fd=${tunFd}, no remote proxy configured).`
        : `sing-box core attached and running on real TUN fd=${tunFd}.`;
      this.saveExtensionSnapshot(stage2Snap);
      this.recordEvent('vpn', 'info', 0, `sing-box core started (sessionId=${startRes.sessionId}, tunFd=${tunFd}, dryRun=${isDryRun})`);
    } catch (err) {
      if (this.destroying || this.activeGeneration !== myGen) {
        return;
      }
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      const failSnap: ExtensionRuntimeSnapshot = this.buildBaseSnapshot(
        ExtensionLifecycleState.ERROR,
        errCode === 2203001 ? Stage1ProbePhase.AUTH_DENIED : Stage1ProbePhase.ERROR,
        errCode === 2203001 ? ConnectionState.ACTION_REQUIRED : ConnectionState.FAILED,
        true
      );
      failSnap.tunFd = -1;
      failSnap.appliedSplitCount = splitCount;
      failSnap.lastErrorCode = errCode;
      failSnap.lastErrorMessage = error.message ?? 'VpnConnection.create failed';
      failSnap.note = this.explainVpnError(errCode);
      this.saveExtensionSnapshot(failSnap);
      this.recordEvent('vpn', 'error', errCode, `VpnConnection.create() failed code=${errCode}: ${failSnap.lastErrorMessage}`);
    }
  }

  private async destroyAbandonedConnection(
    conn: vpnExtension.VpnConnection,
    tunFd: number,
    myGen: number,
    stage: string
  ): Promise<void> {
    if (this.coreRunning) {
      NativeCoreAdapter.stopCore();
      this.coreRunning = false;
    }
    try {
      await conn.destroy();
      this.recordEvent('vpn', 'warn', 0, `Aborted stale setup (${stage}, gen=${myGen}, fd=${tunFd}) and destroyed handle`);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.recordEvent('vpn', 'warn', error.code ?? -1, `destroyAbandonedConnection (${stage}) failed: ${error.message ?? ''}`);
    }
    this.vpnConnection = null;
    this.currentTunFd = -1;
    const destroyedSnap: ExtensionRuntimeSnapshot = this.buildDestroyedSnapshot(
      myGen,
      this.activeRequestId,
      tunFd,
      `Stale VPN setup aborted (${stage}) and handle destroyed cleanly.`
    );
    this.saveExtensionSnapshot(destroyedSnap);
  }

  private async finalizeDestroy(
    conn: vpnExtension.VpnConnection,
    prevFd: number,
    myGen: number,
    reqId: string
  ): Promise<void> {
    try {
      await conn.destroy();
      this.recordEvent('vpn', 'info', 0, `VpnConnection.destroy() succeeded (previousTunFd=${prevFd})`);
      const doneSnap: ExtensionRuntimeSnapshot = this.buildDestroyedSnapshot(
        myGen,
        reqId,
        prevFd,
        `VpnExtensionAbility destroyed and VpnConnection.destroy() succeeded (previousTunFd=${prevFd}).`
      );
      this.saveExtensionSnapshot(doneSnap);
      this.recordEvent('vpn', 'info', 0, 'VpnExtensionAbility.onDestroy completed');
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      const errMsg: string = error.message ?? 'VpnConnection.destroy() failed';
      this.recordEvent('vpn', 'error', errCode, `VpnConnection.destroy() failed code=${errCode}: ${errMsg}`);
      const failSnap: ExtensionRuntimeSnapshot = {
        generation: myGen,
        requestId: reqId,
        lifecycleState: ExtensionLifecycleState.ERROR,
        phase: Stage1ProbePhase.ERROR,
        connectionStateMirror: ConnectionState.FAILED,
        dataPlaneAttached: false,
        coreRunning: false,
        tunFd: -1,
        previousTunFd: prevFd,
        protectProcessNetStatus: this.protectStatus,
        activeSplitMode: this.activeSplitMode,
        appliedSplitCount: 0,
        extensionAlive: false,
        destroyResult: VpnDestroyResult.FAILED,
        lastErrorCode: errCode,
        lastErrorMessage: errMsg,
        updatedAtMs: Date.now(),
        note: `VpnConnection.destroy() rejected (code=${errCode}).`
      };
      this.saveExtensionSnapshot(failSnap);
    }
  }

  private buildBaseSnapshot(
    lifecycle: ExtensionLifecycleState,
    phase: Stage1ProbePhase,
    stateMirror: ConnectionState,
    alive: boolean
  ): ExtensionRuntimeSnapshot {
    return {
      generation: this.activeGeneration,
      requestId: this.activeRequestId,
      lifecycleState: lifecycle,
      phase: phase,
      connectionStateMirror: stateMirror,
      dataPlaneAttached: false,
      coreRunning: this.coreRunning,
      tunFd: -1,
      previousTunFd: -1,
      protectProcessNetStatus: this.protectStatus,
      activeSplitMode: this.activeSplitMode,
      appliedSplitCount: 0,
      extensionAlive: alive,
      destroyResult: VpnDestroyResult.NONE,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: ''
    };
  }

  private buildDestroyedSnapshot(
    myGen: number,
    reqId: string,
    prevFd: number,
    note: string
  ): ExtensionRuntimeSnapshot {
    return {
      generation: myGen,
      requestId: reqId,
      lifecycleState: ExtensionLifecycleState.DESTROYED,
      phase: Stage1ProbePhase.IDLE,
      connectionStateMirror: ConnectionState.DISCONNECTED,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      previousTunFd: prevFd,
      protectProcessNetStatus: this.protectStatus,
      activeSplitMode: this.activeSplitMode,
      appliedSplitCount: 0,
      extensionAlive: false,
      destroyResult: VpnDestroyResult.SUCCEEDED,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now(),
      note: note
    };
  }

  private readGenerationFromWant(want: Want): number {
    try {
      if (want.parameters !== undefined && want.parameters !== null) {
        const raw: Object | undefined = want.parameters['probeGeneration'];
        if (typeof raw === 'number' && Number.isFinite(raw)) {
          return raw;
        }
      }
    } catch (_err) {
      // ignore missing parameters
    }
    return 0;
  }

  private registerNetworkObserver(): void {
    try {
      const conn: connection.NetConnection = connection.createNetConnection();
      conn.on('netAvailable', (netHandle: connection.NetHandle) => {
        this.recordEvent('network', 'info', 0, `[ext] netAvailable netId=${netHandle.netId}`);
        if (this.coreRunning) {
          NativeCoreAdapter.notifyNetworkChange('AVAILABLE', netHandle.netId, true);
        }
      });
      conn.on('netCapabilitiesChange', (data: connection.NetCapabilityInfo) => {
        const bearers: Array<string> = this.mapBearers(data.netCap.bearerTypes);
        this.recordEvent(
          'network',
          'info',
          0,
          `[ext] netCapabilitiesChange netId=${data.netHandle.netId} bearers=${bearers.join(',')}`
        );
        if (this.coreRunning && bearers.indexOf('VPN') < 0) {
          const primary: string = bearers.length > 0 ? bearers[0] : 'UNKNOWN';
          NativeCoreAdapter.notifyNetworkChange(primary, data.netHandle.netId, true);
        }
      });
      conn.on('netLost', (netHandle: connection.NetHandle) => {
        this.recordEvent('network', 'warn', 0, `[ext] netLost netId=${netHandle.netId}`);
        if (this.coreRunning) {
          NativeCoreAdapter.notifyNetworkChange('LOST', netHandle.netId, false);
        }
      });
      conn.on('netUnavailable', () => {
        this.recordEvent('network', 'warn', 0, '[ext] netUnavailable');
        if (this.coreRunning) {
          NativeCoreAdapter.notifyNetworkChange('NONE', 0, false);
        }
      });
      conn.register((err: BusinessError) => {
        if (err) {
          this.recordEvent('network', 'warn', err.code ?? -1, `[ext] NetConnection.register err=${err.code}`);
        }
      });
      this.netConn = conn;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.recordEvent('network', 'warn', error.code ?? -1, '[ext] registerNetworkObserver exception');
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
      } else if (t === connection.NetBearType.BEARER_VPN) {
        labels.push('VPN');
      } else {
        labels.push(`OTHER(${t})`);
      }
    }
    return labels;
  }

  private buildFallbackRequest(now: number): VpnProbeRequest {
    const fallback: VpnProbeRequest = {
      requestId: `fallback_${now}`,
      generation: now,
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

  private saveExtensionSnapshot(snapshot: ExtensionRuntimeSnapshot): void {
    if (this.bridge !== null) {
      this.bridge.saveExtensionSnapshot(snapshot);
    }
  }

  private recordEvent(
    category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system',
    level: 'info' | 'warn' | 'error',
    code: number,
    message: string
  ): void {
    const now: number = Date.now();
    this.extEventSeq += 1;
    hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s] code=%{public}d %{public}s', category, code, message);
    if (this.bridge !== null) {
      const event: ProbeEvent = {
        id: `ext_${now}_${this.extEventSeq}`,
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
