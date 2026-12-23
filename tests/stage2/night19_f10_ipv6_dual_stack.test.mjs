// Night19 Batch 3 — Item 10: Optional IPv6 Dual-Stack (default OFF, layer-by-layer across
// AppSettingsStore, ProfileConfigManager, VpnConfigRules, SystemProbeService,
// LinkFlowVpnExtensionAbility, ConnectionController, FailoverBlueprint, and UI).
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProbeModels;
let VpnConfigRulesMod;
let ProfileConfigMod;
let AppSettingsMod;
let StateMachineMod;
let LocaleMod;

function readEts(relPath) {
  return fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
}

function transpileFile(relPath, targetRoot) {
  const raw = readEts(relPath);
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outPath = path.join(targetRoot, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

function extractBalancedMethod(src, signaturePrefix) {
  const start = src.indexOf(signaturePrefix);
  assert.ok(start >= 0, `Could not find ${signaturePrefix}`);
  let i = src.indexOf('{', start);
  let depth = 0;
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  let escaped = false;
  for (; i < src.length; i++) {
    const ch = src[i];
    if (escaped) { escaped = false; continue; }
    if (ch === '\\') { escaped = true; continue; }
    if (inSingle) { if (ch === "'") inSingle = false; continue; }
    if (inDouble) { if (ch === '"') inDouble = false; continue; }
    if (inTemplate) { if (ch === '`') inTemplate = false; continue; }
    if (ch === "'") { inSingle = true; continue; }
    if (ch === '"') { inDouble = true; continue; }
    if (ch === '`') { inTemplate = true; continue; }
    if (ch === '{') depth += 1;
    else if (ch === '}') {
      depth -= 1;
      if (depth === 0) return src.slice(start, i + 1);
    }
  }
  throw new Error(`Unbalanced braces for ${signaturePrefix}`);
}

function compileMethodsToClass(src, className, signatures) {
  const body = signatures.map((s) => extractBalancedMethod(src, s)).join('\n\n');
  return stripTypeScriptTypes(`export class ${className} {\n${body}\n}\n`, { mode: 'transform' });
}

function makeMemStorage(failWrites = false) {
  const m = new Map();
  let shouldFail = failWrites;
  return {
    setFailWrites: (v) => { shouldFail = v; },
    readText: (k) => (m.has(k) ? m.get(k) : null),
    writeTextAtomic: (k, v) => { if (shouldFail) return false; m.set(k, v); return true; },
    deleteKey: (k) => m.delete(k),
    exists: (k) => m.has(k)
  };
}

const sampleProfile = {
  profileId: 'node_v6',
  label: 'SG Test',
  protocol: 'vless',
  server: 'sg.example.com',
  serverPort: 443,
  credential: '11111111-1111-4111-8111-111111111111',
  tlsEnabled: true,
  serverName: 'sg.example.com',
  cipherMethod: '',
  alterId: 0
};

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-f10-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/VpnStateReconciler.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/AppSettingsStore.ets',
    'core/ConnectionStateMachine.ets'
  ];
  for (const rel of files) {
    transpileFile(rel, tmpDir);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  ProbeModels = await load('common/ProbeModels');
  VpnConfigRulesMod = await load('common/VpnConfigRules');
  ProfileConfigMod = await load('core/ProfileConfigManager');
  AppSettingsMod = await load('core/AppSettingsStore');
  StateMachineMod = await load('core/ConnectionStateMachine');
  LocaleMod = await load('core/LocaleManager');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Item 10: Optional IPv6 Dual-Stack (default OFF, full layer parity & honest fallback)', () => {
  it('1. Defaults OFF in AppSettingsStore, rolls back on write failure, and flags reconnect needed when toggled while connected', () => {
    const storage = makeMemStorage();
    const store = new AppSettingsMod.AppSettingsStore(storage);
    assert.equal(store.getSnapshot().ipv6DualStackEnabled, false, 'IPv6 dual-stack MUST default OFF');

    // Toggle ON -> persists
    const rOn = store.setIpv6DualStackEnabledDetailed(true);
    assert.equal(rOn.ok, true);
    assert.equal(rOn.snapshot.ipv6DualStackEnabled, true);

    // Reload from disk preserves ON
    const store2 = new AppSettingsMod.AppSettingsStore(storage);
    assert.equal(store2.getSnapshot().ipv6DualStackEnabled, true);

    // Storage write failure rolls back in-memory value!
    storage.setFailWrites(true);
    const rFail = store2.setIpv6DualStackEnabledDetailed(false);
    assert.equal(rFail.ok, false);
    assert.equal(rFail.snapshot.ipv6DualStackEnabled, true, 'write failure must roll back ipv6DualStackEnabled');

    // Pending reconnect analysis when restored while connected
    const prev = { ...store2.getSnapshot(), ipv6DualStackEnabled: false };
    const next = { ...store2.getSnapshot(), ipv6DualStackEnabled: true };
    const syncRes = AppSettingsMod.AppSettingsStore.analyzeRestoreRuntimeSync(prev, next, true, false, false);
    assert.equal(syncRes.needsReconnectNotice, true);
    assert.ok(syncRes.deferredReconnectFields.includes('ipv6_dual_stack'));
  });

  it('2. Aligns sing-box TUN addresses, DNS strategy (TUN-only AAAA guard vs prefer_ipv4), VpnConfigRules ::/0 route, and parity validation', () => {
    const dns = ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy();
    const smart = {
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_search'],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      enableIpv6Rules: false,
      activeRuleSetDir: '',
      serviceOutboundAssignments: []
    };

    // Default IPv4-only
    const builtV4 = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      sampleProfile,
      dns,
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'], acceptIpv6: false },
      smart
    );
    assert.equal(builtV4.valid, true);
    const docV4 = JSON.parse(builtV4.configJson);
    assert.deepEqual(docV4.inbounds[0].address, ['10.88.0.2/24']);
    assert.equal(docV4.dns.strategy, undefined, 'do not block node bootstrap over IPv6-only networks');
    assert.deepEqual(docV4.dns.rules[0], {
      inbound: [docV4.inbounds[0].tag], query_type: ['AAAA'], action: 'predefined', rcode: 'NOERROR'
    }, 'the AAAA guard must precede all TUN routing decisions');
    assert.equal(ProfileConfigMod.ProfileConfigManager.validateIpv6Alignment(false, builtV4.configJson).valid, true);
    assert.equal(ProfileConfigMod.ProfileConfigManager.validateIpv6Alignment(true, builtV4.configJson).valid, false);

    // Explicit opt-in IPv6 dual-stack
    const builtV6 = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      sampleProfile,
      dns,
      { tunAddressCidr: '10.88.0.2/24', tunIpv6AddressCidr: 'fd88:1088::2/126', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'], acceptIpv6: true },
      { ...smart, enableIpv6Rules: true }
    );
    assert.equal(builtV6.valid, true);
    const docV6 = JSON.parse(builtV6.configJson);
    assert.deepEqual(docV6.inbounds[0].address, ['10.88.0.2/24', 'fd88:1088::2/126']);
    assert.equal(docV6.dns.strategy, 'prefer_ipv4', 'Dual-stack TUN enables A+AAAA resolution via prefer_ipv4');
    assert.equal(ProfileConfigMod.ProfileConfigManager.validateIpv6Alignment(true, builtV6.configJson).valid, true);
    assert.equal(ProfileConfigMod.ProfileConfigManager.validateIpv6Alignment(false, builtV6.configJson).valid, false);

    // VpnConfigRules: IPv4-only vs Dual-stack routes
    const baseReq = {
      requestId: 'r1', generation: 1, createdAtMs: 1000, tunAddress: '10.88.0.2', prefixLength: 24, mtu: 1400,
      dnsAddresses: ['223.5.5.5'], splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'],
      includeSelfInSplit: false, isDefaultRoute: true, acceptIpv4: true, acceptIpv6: false
    };
    const descV4 = VpnConfigRulesMod.VpnConfigRules.buildProbeDescriptor(baseReq, 'com.linkflow.self');
    assert.equal(descV4.valid, true);
    assert.equal(descV4.routes.some((r) => r.destinationAddress === '::'), false);

    const descV6 = VpnConfigRulesMod.VpnConfigRules.buildProbeDescriptor({ ...baseReq, acceptIpv6: true }, 'com.linkflow.self');
    assert.equal(descV6.valid, true);
    assert.equal(descV6.routes.some((r) => r.destinationAddress === '::' && r.family === 2 && r.prefixLength === 0), true);
  });

  it('3. Extension sets enabled_attached on dual-stack success, reports ERR_IPV6_UNSUPPORTED + unsupported_by_device on OS rejection without bypassing rules, and Controller stops retrying cleanly', async () => {
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const extJs = compileMethodsToClass(extSrc, 'RealExtIpv6Harness', [
      'private async initializeProbeTunnel(',
      'private shareNetworkResolvers(',
      'private isConfirmedIpv6UnsupportedError(',
      'private destroyConnectionOnce(',
      'private pruneSettledDestroyClaims('
    ]);
    const pExt = path.join(tmpDir, `f10_ext_${Date.now()}.mjs`);
    fs.writeFileSync(
      pExt,
      `import { ConnectionState, ExtensionLifecycleState, SplitTunnelMode, Stage1ProbePhase, VpnDestroyResult } from './common/ProbeModels.mjs';
const MAX_SETTLED_DESTROY_CLAIMS = 8;
import { SplitScopeFingerprint } from './common/SplitScopeFingerprint.mjs';
import { VpnConfigRules } from './common/VpnConfigRules.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
const LOG_DOMAIN = 0; const LOG_TAG = 't'; const API26_MAX_SPLIT_APPS = 256;
const VPN_EVENT_CODE_DISCONNECTED = 2; const VPN_EVENT_CODE_ERROR = 3; const VPN_EVENT_CODE_RUNNING = 4; const VPN_EVENT_CODE_CORE_READY = 5;
const hilog = { info: () => {}, warn: () => {} };
export const env = { createConnFn: null, startCoreCalls: 0, startCoreFn: () => ({ ok: true, running: true, sessionId: 1, errorCode: '', errorMessage: '' }) };
const PrivacyConsent = { isCurrent: () => true };
const vpnExtension = { createVpnConnection: () => env.createConnFn() };
const NativeCoreAdapter = { startCore: (...a) => { env.startCoreCalls += 1; return env.startCoreFn(...a); }, stopCore: () => ({ ok: true, detail: '', errorCode: '' }) };
${extJs}`,
      'utf8'
    );
    const extMod = await import(pathToFileURL(pExt).href);

    const buildV6Json = () => ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      sampleProfile,
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', tunIpv6AddressCidr: 'fd88:1088::2/126', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'], acceptIpv6: true }
    ).configJson;

    const makeExt = (cfgJson) => {
      const e = new extMod.RealExtIpv6Harness();
      e.context = { filesDir: '/tmp', cacheDir: '/tmp' };
      e.vpnConnection = null; e.currentTunFd = -1; e.currentTunMtu = 1400; e.activeGeneration = 1; e.activeRequestId = 'req_v6';
      e.activeSplitMode = ProbeModels.SplitTunnelMode.ALLOW_LIST; e.protectStatus = 'pending'; e.destroying = false;
      e.rebuildingTunnel = false; e.activeRebuildOpId = 0; e.coreRunning = false; e.coreEnabledForSession = false;
      e.appliedSplitCount = 0; e.appliedAcceptIpv6 = false; e.ipv6CoverageState = 'unknown'; e.metricsSampleSeq = 0;
      e.activeMemLimitMb = 32; e.consumedConfigToken = ''; e.activeSingBoxConfigJson = ''; e.savedSnaps = [];
      e.bridge = {
        loadExtensionSnapshot: () => ({ generation: 1, destroyResult: ProbeModels.VpnDestroyResult.NONE }),
        loadSingBoxConfig: () => cfgJson,
        loadRuntimeSingBoxConfig: () => cfgJson,
        clearRuntimeSingBoxConfig: () => {},
        flushPendingEvents: () => {}
      };
      e.saveExtensionSnapshot = (s) => { e.lastSnap = s; e.savedSnaps.push(s); };
      e.buildBaseSnapshot = (lc, ph, cm, alive) => ({
        ...ProbeModels.createDefaultExtensionSnapshot(),
        generation: 1, requestId: 'req_v6', lifecycleState: lc, phase: ph, connectionStateMirror: cm,
        extensionAlive: alive, appliedAcceptIpv6: e.appliedAcceptIpv6, ipv6CoverageState: e.ipv6CoverageState
      });
      e.publishStateEvent = () => {};
      e.recordEvent = () => {};
      e.explainVpnError = (c) => `vpn_err_${c}`;
      e.syncRuntimePreferencesFromBridge = () => false;
      e.reevaluateExtensionPowerPolicy = () => {};
      e.captureAndPersistCoreMetrics = () => { return e.currentTunFd >= 0 && e.coreRunning; };
      e.ensureRecoveryExecutor = () => {};
      e.netCoalescer = { getStats: () => ({ activePhysicalNetId: 0 }) };
      e.recoveryExecutor = { onSessionActivated: () => {}, startSession: () => {}, markHealthy: () => {} };
      return e;
    };

    const reqV6 = {
      requestId: 'req_v6', generation: 1, tunAddress: '10.88.0.2', prefixLength: 24, mtu: 1400,
      dnsAddresses: ['223.5.5.5'], splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.huawei.hmos.browser'], includeSelfInSplit: false, isDefaultRoute: true,
      acceptIpv4: true, acceptIpv6: true, enableSingBoxCore: true, singBoxConfigPath: '/tmp/cfg.json',
      isDryRunOnly: false, isProbeSession: false
    };

    // Case A: Dual-stack supported by OS -> creates TUN with fd88:1088::2/126 + ::/0 + isIPv6Accepted=true -> enabled_attached!
    let capturedVpnCfg = null;
    extMod.env.startCoreCalls = 0;
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async (cfg) => { capturedVpnCfg = cfg; return 33; },
      destroy: async () => {}
    });
    const eOk = makeExt(buildV6Json());
    await eOk.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqV6, 1, 0);
    assert.equal(capturedVpnCfg.isIPv6Accepted, true);
    assert.equal(capturedVpnCfg.addresses.some((a) => a.address.address === 'fd88:1088::2' && a.address.family === 2), true);
    assert.equal(capturedVpnCfg.routes.some((r) => r.destination.address.address === '::' && r.destination.address.family === 2), true);
    assert.equal(eOk.appliedAcceptIpv6, true);
    assert.equal(eOk.ipv6CoverageState, 'enabled_attached');
    assert.equal(extMod.env.startCoreCalls, 1);

    // Case B: OS rejects dual-stack VpnConnection.create() -> destroys localConn, sets ERR_IPV6_UNSUPPORTED + unsupported_by_device, starts core 0 times!
    let destroyedOnReject = 0;
    extMod.env.startCoreCalls = 0;
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async () => { throw { code: 2200001, message: 'ipv6 unsupported' }; },
      destroy: async () => { destroyedOnReject += 1; }
    });
    const eUnsup = makeExt(buildV6Json());
    await eUnsup.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqV6, 1, 0);
    assert.equal(destroyedOnReject, 1);
    assert.equal(extMod.env.startCoreCalls, 0);
    assert.equal(eUnsup.appliedAcceptIpv6, false);
    assert.equal(eUnsup.ipv6CoverageState, 'unsupported_by_device');
    assert.equal(eUnsup.lastSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
    assert.equal(eUnsup.lastSnap.ipv6CoverageState, 'unsupported_by_device');
    assert.ok(eUnsup.lastSnap.lastErrorMessage.includes('IPv6'));

    // Case C: Misaligned sing-box config (IPv4-only JSON while OS TUN requested IPv6) -> fails closed with ERR_IPV6_MISMATCH!
    let destroyedOnMismatch = 0;
    extMod.env.startCoreCalls = 0;
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async () => 34,
      destroy: async () => { destroyedOnMismatch += 1; }
    });
    const v4OnlyJson = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      sampleProfile,
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'], acceptIpv6: false }
    ).configJson;
    const eMis = makeExt(v4OnlyJson);
    await eMis.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqV6, 1, 0);
    assert.equal(destroyedOnMismatch, 1);
    assert.equal(extMod.env.startCoreCalls, 0);
    assert.equal(eMis.lastSnap.coreErrorCode, 'ERR_IPV6_MISMATCH');

    // Case D: Controller treats ERR_IPV6_UNSUPPORTED as non-recoverable FAILED (0 auto-retries!)
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const ctrlJs = compileMethodsToClass(ctrlSrc, 'RealCtrlIpv6Harness', [
      'private reconcileIntoStateMachine(', 'public getRuntimeIpv6CoverageState('
    ]);
    const pCtrl = path.join(tmpDir, `f10_ctrl_${Date.now()}.mjs`);
    fs.writeFileSync(
      pCtrl,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck, TUNNEL_REBUILD_MARKER_TTL_MS, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnStateReconciler } from './common/VpnStateReconciler.mjs';
${ctrlJs}`,
      'utf8'
    );
    const { RealCtrlIpv6Harness } = await import(pathToFileURL(pCtrl).href);
    const ctrl = new RealCtrlIpv6Harness();
    ctrl.disposed = false; ctrl.activeStage2Mode = true; ctrl.activeExtensionGeneration = 1; ctrl.activeRequestId = 'req_v6';
    ctrl.autoReconnectEnabled = true; ctrl.manuallyStoppedOrRevoked = false; ctrl.reattachVerificationPending = false;
    ctrl.stateMachine = new StateMachineMod.ConnectionStateMachine();
    ctrl.activeCtrlGeneration = ctrl.stateMachine.beginConnecting('req_v6', 'connect', 1000);
    let retriesScheduled = 0;
    ctrl.retryScheduler = { markErrorProcessed: () => true, cancel: () => {}, schedule: () => { retriesScheduled += 1; return true; } };
    ctrl.connectWatchdog = { cancel: () => {} };
    ctrl.reconnectPolicy = {
      isAutoReconnectEnabled: () => true,
      isUserDesiringConnected: () => true,
      onCoreError: (_code, recoverable) => (recoverable
        ? { action: 'SCHEDULE_RETRY', delayMs: 1000, attempt: 1, reason: 'retry' }
        : { action: 'FAIL_EXHAUSTED', delayMs: -1, attempt: 0, reason: 'non_recoverable' })
    };
    ctrl.activeScopeTracker = { clear: () => {} };
    ctrl.telemetry = { recordDisconnect: () => {} };
    ctrl.reconcileIntoStateMachine(
      { phase: ProbeModels.Stage1ProbePhase.ERROR, generation: 1, requestId: 'req_v6', lastErrorCode: 2200001, coreErrorCode: 'ERR_IPV6_UNSUPPORTED', lastErrorMessage: eUnsup.lastSnap.lastErrorMessage, updatedAtMs: 1010, note: '' },
      eUnsup.lastSnap
    );
    assert.equal(retriesScheduled, 0, 'ERR_IPV6_UNSUPPORTED must not spin in auto-retry loop');
    assert.equal(ctrl.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);
    let current = eUnsup.lastSnap;
    ctrl.probeService = { getBridge: () => ({ loadExtensionSnapshot: () => current }) };
    assert.equal(ctrl.getRuntimeIpv6CoverageState(), 'unsupported_by_device');
    current = { ...eUnsup.lastSnap, generation: 0 };
    assert.equal(ctrl.getRuntimeIpv6CoverageState(), 'unknown', 'older errors cannot reject a new session');
    current = { ...eUnsup.lastSnap, lifecycleState: ProbeModels.ExtensionLifecycleState.DESTROYED };
    assert.equal(ctrl.getRuntimeIpv6CoverageState(), 'unknown', 'a stopped extension cannot claim a capability');
    current = { ...eOk.lastSnap, lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE };
    assert.equal(ctrl.getRuntimeIpv6CoverageState(), 'enabled_attached');
    ctrl.reattachVerificationPending = true;
    assert.equal(ctrl.getRuntimeIpv6CoverageState(), 'unknown', 'reattach must confirm coverage first');
  });

  it('4. Wires SystemProbeService, FailoverSessionBlueprint, SettingsTabView, Index, and 3-locale strings without breaking default-OFF safety', () => {
    const probeSrc = readEts('services/SystemProbeService.ets');
    const settingsSrc = readEts('ui/SettingsTabView.ets');
    const indexSrc = readEts('pages/Index.ets');
    assert.ok(probeSrc.includes('request.acceptIpv6 = acceptIpv6Requested === true && isDefaultRoute && !isProbeSession;'));
    assert.ok(settingsSrc.includes('onToggleIpv6DualStack') && settingsSrc.includes('ipv6DualStackRenderKeys'));
    assert.ok(indexSrc.includes('handleToggleIpv6DualStack') && indexSrc.includes('getActiveSessionAcceptIpv6'));
    for (const loc of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(loc);
      assert.ok(b.ipv6DualStackTitle.length > 0 && b.ipv6DualStackDesc.length > 0 && b.ipv6DualStackPendingReconnect.length > 0);
    }
  });
});
