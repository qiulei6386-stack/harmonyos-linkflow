import { vpnExtension, connection } from '@kit.NetworkKit';
import { Want, bundleManager, common } from '@kit.AbilityKit';
import { BusinessError, batteryInfo, deviceInfo, power } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppVisibilityItem,
  ConnectionState,
  NetworkEventRecord,
  PowerSnapshot,
  ProbeEvent,
  SplitTunnelMode,
  Stage1ProbePhase,
  Stage1Report,
  VpnProbeRequest,
  VpnProbeSnapshot,
  createIdleVpnSnapshot
} from '../common/ProbeModels';
import { ProbeBridge } from '../common/ProbeBridge';
import { VpnConfigRules } from '../common/VpnConfigRules';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowProbeSvc';
const VPN_EXT_ABILITY_NAME: string = 'LinkFlowVpnExtensionAbility';

export class SystemProbeService {
  private readonly context: common.UIAbilityContext;
  private readonly bridge: ProbeBridge;
  private vpnObserver: vpnExtension.VpnObserver | null = null;
  private authCallbackRegistered: boolean = false;
  private netConn: connection.NetConnection | null = null;
  private selfBundleName: string = 'com.linkflow.harmonyos.probe';
  private networkEvents: Array<NetworkEventRecord> = [];
  private appVisibilityChecks: Array<AppVisibilityItem> = [];
  private lastPowerSnapshot: PowerSnapshot | null = null;

  public constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.bridge = new ProbeBridge(context.filesDir);
    this.selfBundleName = context.abilityInfo.bundleName;
  }

  public getSelfBundleName(): string {
    return this.selfBundleName;
  }

  public readSnapshot(): VpnProbeSnapshot {
    return this.bridge.loadSnapshot();
  }

  public readEvents(): Array<ProbeEvent> {
    return this.bridge.loadEvents();
  }

  public getNetworkEvents(): Array<NetworkEventRecord> {
    return this.networkEvents;
  }

  public getAppVisibilityChecks(): Array<AppVisibilityItem> {
    return this.appVisibilityChecks;
  }

  public getLastPowerSnapshot(): PowerSnapshot | null {
    return this.lastPowerSnapshot;
  }

  public async startVpnProbe(
    splitMode: SplitTunnelMode,
    rawBundles: Array<string>,
    isDefaultRoute: boolean
  ): Promise<VpnProbeSnapshot> {
    const now: number = Date.now();
    const request: VpnProbeRequest = {
      requestId: `probe_${now}`,
      createdAtMs: now,
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: splitMode,
      splitBundleNames: rawBundles,
      includeSelfInSplit: false,
      isDefaultRoute: isDefaultRoute,
      acceptIpv4: true,
      acceptIpv6: false
    };

    const validation = VpnConfigRules.buildProbeDescriptor(request, this.selfBundleName);
    if (!validation.valid) {
      const invalidSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
      invalidSnap.phase = Stage1ProbePhase.ERROR;
      invalidSnap.connectionStateMirror = ConnectionState.FAILED;
      invalidSnap.lastErrorCode = 401;
      invalidSnap.lastErrorMessage = validation.errors.join('; ');
      invalidSnap.updatedAtMs = now;
      invalidSnap.note = 'Local pre-flight validation rejected invalid VpnConfig parameters.';
      this.bridge.saveSnapshot(invalidSnap);
      this.appendUiEvent('vpn', 'error', 401, invalidSnap.lastErrorMessage);
      return invalidSnap;
    }

    this.bridge.saveRequest(request);
    this.ensureAuthObserver();

    const pendingSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
    pendingSnap.phase = Stage1ProbePhase.REQUESTING_AUTH;
    pendingSnap.connectionStateMirror = ConnectionState.CONNECTING;
    pendingSnap.requestId = request.requestId;
    pendingSnap.updatedAtMs = now;
    pendingSnap.activeSplitMode = splitMode;
    pendingSnap.note = 'Requesting system VPN authorization / starting VpnExtensionAbility...';
    this.bridge.saveSnapshot(pendingSnap);
    this.appendUiEvent('vpn', 'info', 0, `startVpnExtensionAbility requested (splitMode=${splitMode})`);

    const want: Want = {
      bundleName: this.selfBundleName,
      abilityName: VPN_EXT_ABILITY_NAME,
      parameters: {
        probeRequestId: request.requestId
      }
    };

    try {
      await vpnExtension.startVpnExtensionAbility(want);
      this.appendUiEvent('vpn', 'info', 0, 'startVpnExtensionAbility Promise resolved');
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const errCode: number = error.code ?? -1;
      const failSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
      failSnap.phase = Stage1ProbePhase.ERROR;
      failSnap.connectionStateMirror = ConnectionState.FAILED;
      failSnap.requestId = request.requestId;
      failSnap.updatedAtMs = Date.now();
      failSnap.lastErrorCode = errCode;
      failSnap.lastErrorMessage = error.message ?? 'startVpnExtensionAbility failed';
      failSnap.note = 'startVpnExtensionAbility rejected by system.';
      this.bridge.saveSnapshot(failSnap);
      this.appendUiEvent('vpn', 'error', errCode, `startVpnExtensionAbility failed code=${errCode}: ${failSnap.lastErrorMessage}`);
      return failSnap;
    }

    return this.bridge.loadSnapshot();
  }

  public async stopVpnProbe(): Promise<VpnProbeSnapshot> {
    const want: Want = {
      bundleName: this.selfBundleName,
      abilityName: VPN_EXT_ABILITY_NAME
    };
    const stoppingSnap: VpnProbeSnapshot = this.bridge.loadSnapshot();
    stoppingSnap.phase = Stage1ProbePhase.STOPPING;
    stoppingSnap.connectionStateMirror = ConnectionState.DISCONNECTING;
    stoppingSnap.updatedAtMs = Date.now();
    this.bridge.saveSnapshot(stoppingSnap);

    try {
      await vpnExtension.stopVpnExtensionAbility(want);
      this.appendUiEvent('vpn', 'info', 0, 'stopVpnExtensionAbility succeeded');
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      this.appendUiEvent('vpn', 'warn', code, `stopVpnExtensionAbility returned code=${code}: ${error.message ?? ''}`);
    }
    return this.bridge.loadSnapshot();
  }

  public async runAppVisibilityProbe(): Promise<Array<AppVisibilityItem>> {
    const items: Array<AppVisibilityItem> = [];

    // 1. Self bundle info (allowed for all apps without extra permission)
    try {
      const flags: number = bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION;
      const info: bundleManager.BundleInfo = await bundleManager.getBundleInfoForSelf(flags);
      items.push({
        name: '自身应用信息 (getBundleInfoForSelf)',
        queryTarget: info.name,
        method: 'getBundleInfoForSelf',
        supported: true,
        statusText: `可用 · version=${info.versionName} (${info.versionCode})`
      });
      this.appendUiEvent('app_visibility', 'info', 0, `getBundleInfoForSelf ok: ${info.name}`);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      items.push({
        name: '自身应用信息 (getBundleInfoForSelf)',
        queryTarget: this.selfBundleName,
        method: 'getBundleInfoForSelf',
        supported: false,
        statusText: `失败 code=${error.code ?? -1}`
      });
    }

    // 2. Declared querySchemes probes (only works for schemes declared in module.json5)
    const schemeTargets: Array<string> = ['https://example.com', 'mailto:test@example.com'];
    for (let i = 0; i < schemeTargets.length; i++) {
      const target: string = schemeTargets[i];
      try {
        const canOpen: boolean = bundleManager.canOpenLink(target);
        items.push({
          name: `canOpenLink (${target})`,
          queryTarget: target,
          method: 'canOpenLink',
          supported: true,
          statusText: `可打开=${canOpen}（受 module.json5 querySchemes 声明约束）`
        });
        this.appendUiEvent('app_visibility', 'info', 0, `canOpenLink(${target}) => ${canOpen}`);
      } catch (err) {
        const error: BusinessError = err as BusinessError;
        items.push({
          name: `canOpenLink (${target})`,
          queryTarget: target,
          method: 'canOpenLink',
          supported: false,
          statusText: `受限/失败 code=${error.code ?? -1}`
        });
        this.appendUiEvent('app_visibility', 'warn', error.code ?? -1, `canOpenLink(${target}) err=${error.code}`);
      }
    }

    // 3. Full installed app enumeration boundary (no privileged permission held)
    items.push({
      name: '全机已安装应用列表 (GET_BUNDLE_INFO_PRIVILEGED)',
      queryTarget: 'ohos.permission.GET_BUNDLE_INFO_PRIVILEGED',
      method: 'privilegedListCheck',
      supported: false,
      statusText: '官方限制：仅系统/特权应用开放，普通三方应用改用分类预设库 + 手动输入 bundleName'
    });
    this.appendUiEvent(
      'app_visibility',
      'info',
      0,
      'Full installed bundle enumeration intentionally not claimed (system/privileged only)'
    );

    this.appVisibilityChecks = items;
    return items;
  }

  public startNetworkMonitor(): void {
    if (this.netConn !== null) {
      return;
    }
    try {
      const conn: connection.NetConnection = connection.createNetConnection();
      conn.on('netAvailable', (netHandle: connection.NetHandle) => {
        this.recordUiNetworkEvent('netAvailable', netHandle.netId, [], 'Default physical/active net available');
      });
      conn.on('netCapabilitiesChange', (info: connection.NetCapabilityInfo) => {
        const bearers: Array<string> = this.mapBearers(info.netCap.bearerTypes);
        this.recordUiNetworkEvent('netCapabilitiesChange', info.netHandle.netId, bearers, `bearers=${bearers.join(',')}`);
      });
      conn.on('netLost', (netHandle: connection.NetHandle) => {
        this.recordUiNetworkEvent('netLost', netHandle.netId, [], 'Network lost');
      });
      conn.on('netUnavailable', () => {
        this.recordUiNetworkEvent('netUnavailable', 0, [], 'Network unavailable');
      });
      conn.register((err: BusinessError) => {
        if (err) {
          this.appendUiEvent('network', 'warn', err.code ?? -1, `UI NetConnection.register failed code=${err.code}`);
        } else {
          this.appendUiEvent('network', 'info', 0, 'UI NetConnection registered');
        }
      });
      this.netConn = conn;
      this.sampleCurrentDefaultNet();
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('network', 'error', error.code ?? -1, `startNetworkMonitor error: ${error.message ?? ''}`);
    }
  }

  public stopNetworkMonitor(): void {
    if (this.netConn === null) {
      return;
    }
    try {
      this.netConn.unregister((_err: BusinessError) => {
        // clean unregister
      });
    } catch (_err) {
      // ignore
    }
    this.netConn = null;
  }

  public samplePowerAndDevice(): PowerSnapshot {
    let soc: number = -1;
    let tempC: number = -1;
    let charging: number = -1;
    let pMode: number = -1;
    let active: boolean = true;

    try {
      soc = batteryInfo.batterySOC;
      tempC = Math.round((batteryInfo.batteryTemperature / 10) * 10) / 10;
      charging = batteryInfo.chargingStatus;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('power', 'warn', error.code ?? -1, 'batteryInfo read failed');
    }

    try {
      pMode = power.getPowerMode();
      active = power.isActive();
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('power', 'warn', error.code ?? -1, 'power.getPowerMode/isActive failed');
    }

    const snap: PowerSnapshot = {
      sampledAtMs: Date.now(),
      batterySOC: soc,
      batteryTemperatureC: tempC,
      chargingStatus: charging,
      powerMode: pMode,
      powerModeLabel: this.labelPowerMode(pMode),
      isScreenActive: active,
      osFullName: deviceInfo.osFullName,
      sdkApiVersion: deviceInfo.sdkApiVersion
    };
    this.lastPowerSnapshot = snap;
    this.appendUiEvent(
      'power',
      'info',
      0,
      `Power sample SOC=${soc}% temp=${tempC}C mode=${snap.powerModeLabel} api=${snap.sdkApiVersion}`
    );
    return snap;
  }

  public exportSanitizedReport(): string | null {
    const powerSnap: PowerSnapshot = this.lastPowerSnapshot !== null
      ? this.lastPowerSnapshot
      : this.samplePowerAndDevice();
    const report: Stage1Report = {
      reportVersion: '1.0.0-stage1',
      generatedAtMs: Date.now(),
      disclaimer: 'Stage 1 HarmonyOS 7.0 API & capability probe report. TUN creation is not end-to-end proxy connectivity.',
      selfBundleName: this.selfBundleName,
      vpnSnapshot: this.bridge.loadSnapshot(),
      powerSnapshot: powerSnap,
      appVisibilityChecks: this.appVisibilityChecks,
      networkEvents: this.networkEvents,
      events: this.bridge.loadEvents()
    };
    const path: string | null = this.bridge.writeSanitizedReport(report);
    if (path !== null) {
      this.appendUiEvent('system', 'info', 0, `Sanitized Stage 1 report exported to ${path}`);
    }
    return path;
  }

  public dispose(): void {
    this.stopNetworkMonitor();
    if (this.vpnObserver !== null && this.authCallbackRegistered) {
      try {
        this.vpnObserver.offAuthorizationResult();
      } catch (_err) {
        // ignore
      }
      this.authCallbackRegistered = false;
    }
  }

  private ensureAuthObserver(): void {
    try {
      if (this.vpnObserver === null) {
        this.vpnObserver = vpnExtension.createVpnObserver();
      }
      if (!this.authCallbackRegistered) {
        this.vpnObserver.onAuthorizationResult((granted: boolean) => {
          const snap: VpnProbeSnapshot = this.bridge.loadSnapshot();
          snap.authorizationGranted = granted;
          snap.updatedAtMs = Date.now();
          if (!granted) {
            snap.phase = Stage1ProbePhase.AUTH_DENIED;
            snap.connectionStateMirror = ConnectionState.ACTION_REQUIRED;
            snap.note = 'User declined system VPN authorization dialog. Manual action required.';
            this.bridge.saveSnapshot(snap);
            this.appendUiEvent('auth', 'warn', 0, 'VPN authorization declined by user -> ACTION_REQUIRED');
          } else {
            this.bridge.saveSnapshot(snap);
            this.appendUiEvent('auth', 'info', 0, 'VPN authorization granted by user');
          }
        });
        this.authCallbackRegistered = true;
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('auth', 'warn', error.code ?? -1, `VpnObserver registration failed code=${error.code ?? -1}`);
    }
  }

  private sampleCurrentDefaultNet(): void {
    try {
      const handle: connection.NetHandle = connection.getDefaultNetSync();
      if (handle.netId === 0) {
        this.recordUiNetworkEvent('initial_default_net', 0, [], 'No active default network');
        return;
      }
      connection.getNetCapabilities(handle).then((caps: connection.NetCapabilities) => {
        const bearers: Array<string> = this.mapBearers(caps.bearerTypes);
        this.recordUiNetworkEvent('initial_default_net', handle.netId, bearers, `Initial default bearers=${bearers.join(',')}`);
      }).catch((err: BusinessError) => {
        this.appendUiEvent('network', 'warn', err.code ?? -1, `getNetCapabilities err=${err.code ?? -1}`);
      });
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.appendUiEvent('network', 'warn', error.code ?? -1, `getDefaultNetSync err=${error.code ?? -1}`);
    }
  }

  private recordUiNetworkEvent(
    eventType: string,
    netId: number,
    bearers: Array<string>,
    detail: string
  ): void {
    const rec: NetworkEventRecord = {
      timestampMs: Date.now(),
      source: 'ui',
      eventType: eventType,
      bearerTypes: bearers,
      netId: netId,
      detail: detail
    };
    this.networkEvents.push(rec);
    if (this.networkEvents.length > 100) {
      this.networkEvents.shift();
    }
    this.appendUiEvent('network', 'info', 0, `[ui] ${eventType} netId=${netId} ${detail}`);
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

  private labelPowerMode(mode: number): string {
    if (mode === power.DevicePowerMode.MODE_POWER_SAVE) {
      return '省电模式 (MODE_POWER_SAVE)';
    }
    if (mode === power.DevicePowerMode.MODE_EXTREME_POWER_SAVE) {
      return '超级省电 (MODE_EXTREME_POWER_SAVE)';
    }
    if (mode === power.DevicePowerMode.MODE_PERFORMANCE) {
      return '性能模式 (MODE_PERFORMANCE)';
    }
    if (mode === power.DevicePowerMode.MODE_NORMAL) {
      return '标准模式 (MODE_NORMAL)';
    }
    return `未知 (${mode})`;
  }

  private appendUiEvent(
    category: 'vpn' | 'auth' | 'network' | 'power' | 'app_visibility' | 'system',
    level: 'info' | 'warn' | 'error',
    code: number,
    message: string
  ): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s] code=%{public}d %{public}s', category, code, message);
    const event: ProbeEvent = {
      id: `ui_${Date.now()}_${Math.floor(Math.random() * 1000)}`,
      timestampMs: Date.now(),
      category: category,
      source: 'ui',
      level: level,
      code: code,
      message: message
    };
    this.bridge.appendEvent(event);
  }
}
