// Node 24. Exercise the real extension, snapshot bridge, recovery policy and UI retry scheduler.
// Recreate the module scope per test so fake timers and in-memory app files cannot leak.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { Script } from 'node:vm';
import { setImmediate as drain } from 'node:timers/promises';

const source = [
  'common/PrivacyConsent', 'common/ProbeModels', 'common/VpnStateReconciler', 'common/Sanitizer', 'common/RuntimeConfigHandoff',
  'common/VpnConfigRules', 'common/SplitScopeFingerprint', 'common/VpnEventProtocol',
  'common/ProbeBridge', 'common/RuntimeCommandQueue', 'core/NetworkEventCoalescer', 'core/ConnectionStateMachine', 'core/ReconnectPolicy',
  'core/RetryScheduler', 'core/GradedRecoveryExecutor', 'core/RebuildGateCoordinator',
  'services/VpnProcessLink', 'services/SystemProbeService', 'core/ConnectionController', 'vpn/LinkFlowVpnExtensionAbility'
].map(name => readFileSync(new URL(`../../app/entry/src/main/ets/${name}.ets`, import.meta.url), 'utf8')
  .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+['"][^'"]+['"];?\s*$/gm, '')
  .replace(/^const (?:LOG_DOMAIN|LOG_TAG):[^;]+;/gm, '')
  .replace(/^export (?:default )?/gm, '')
).join('\n');
const runtime = new Script(stripTypeScriptTypes(source, { mode: 'transform' }) + `
  ;({ PrivacyConsent, ProbeBridge, SystemProbeService, ConnectionController, ConnectionStateMachine, ReconnectPolicy,
      RetryScheduler, RebuildGateCoordinator, LinkFlowVpnExtensionAbility, SystemVpnActiveCheck, NetworkEventCoalescer,
      createDefaultUiControlState, createDefaultExtensionSnapshot })`, { filename: 'l3-runtime.js' });

const noop = () => {};
function fixture(warm) {
  let now = 1_700_000_000_000, nextId = 0, osCheck, session = 1, probes = 0;
  const jobs = new Map(), files = new Map(), events = [];
  const fd = Promise.withResolvers();
  const coreCalls = [];
  const vpnExtension = {
    stopVpnExtensionAbility: async () => { events.push('UI stop'); ext.onDestroy(); osCheck = OS.NO_VPN; },
    startVpnExtensionAbility: async () => { events.push('UI start'); },
    createVpnConnection: () => ({
      protectProcessNet: async () => {},
      create: async () => { events.push('create'); return fd.promise; },
      destroy: async () => { events.push('destroy new'); }
    })
  };
  const app = runtime.runInNewContext({
    Date: class extends Date { static now() { return now; } },
    setTimeout(cb, delay) { jobs.set(++nextId, { cb, due: now + delay }); return nextId; },
    clearTimeout(id) { jobs.delete(id); },
    LOG_DOMAIN: 0, LOG_TAG: 'test', hilog: { info: noop, warn: noop, error: noop, debug: noop },
    VpnExtensionAbility: class {}, VPN_EXT_ABILITY_NAME: 'test', vpnExtension, util: { TextDecoder: { create: () => ({}) } },
    fileIo: { accessSync: key => files.has(key), unlinkSync: key => files.delete(key),
      readTextSync: key => files.get(key) ?? '' },
    EventLogBuffer: class {
      static buildExtensionSnapshotSignature() { return ''; }
      static buildUiControlSignature() { return ''; }
      shouldWriteSnapshot() { return true; }
      invalidateSnapshotKey() {}
      setFlushIntervalMs() {}
    },
    ProfileConfigManager: { validateMtuAlignment: () => ({ valid: true }), isProfileConfigured: () => true,
      buildSingBoxConfig: () => ({ valid: true, configJson: '{"inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}' }) },
    NativeCoreAdapter: {
      notifyNetworkChange: () => ({ ok: true }),
      stopCore() { coreCalls.push('stop'); return { ok: true }; },
      startCore(fd) { coreCalls.push(fd); return { ok: true, running: true, sessionId: ++session }; },
      getCoreMetrics: () => ({ running: true, tunChannelAlive: true, sessionId: session, protectSuccess: 1, protectFailure: 0 })
    },
  });
  const OS = app.SystemVpnActiveCheck;
  Object.assign(app.ProbeBridge.prototype, {
    ensureDir: noop, flushPendingEvents: noop, getIoStats: () => ({}),
    writeAtomicText(key, value) { files.set(key, value); return true; },
    readTextSafe: key => files.get(key) ?? null, removeSensitiveFile: key => files.delete(key),
    loadRuntimePreferences: () => null, mergeRuntimePreferences: () => ({ ok: true })
  });
  const context = { filesDir: 'memory', cacheDir: 'cache', abilityInfo: { bundleName: 'test' } };
  const marker = context.filesDir + '/stage1_probe/' + app.PrivacyConsent.FILE_NAME;
  const initialGrant = app.PrivacyConsent.VERSION + '/00112233-4455-4677-8899-aabbccddeeff';
  files.set(marker, initialGrant);
  const svc = Object.assign(new app.SystemProbeService(context), {
    appendUiEvent: noop, ensureAuthObserver: noop,
    async checkSystemVpnActive() { probes++; return osCheck ?? OS.UNAVAILABLE; }
  });
  const bridge = svc.getBridge();
  const identity = { generation: 7, requestId: 'test_7' };
  // This fixture seeds storage after constructing the service, so align its startup counter as well.
  svc.sessionGeneration = identity.generation;
  const req = { ...identity, privacyGrant: initialGrant, enableSingBoxCore: true, isProbeSession: false, isDryRunOnly: false,
    splitMode: 'ALLOW_LIST', splitBundleNames: ['com.huawei.hmos.browser'], mtu: 1400, isDefaultRoute: true,
    tunAddress: '10.88.0.2', prefixLength: 24, dnsAddresses: [], acceptIpv4: true, acceptIpv6: false,
    singBoxConfigPath: bridge.getSingBoxConfigPath() };
  const active = { ...identity, phase: 'TUN_PROBE_ACTIVE', connectionStateMirror: 'CONNECTED',
    activeSplitMode: req.splitMode, updatedAtMs: now };
  bridge.saveRequest(req);
  bridge.saveUiControlState({ ...app.createDefaultUiControlState(), ...active, desiredAction: 'START', authorizationGranted: true });
  bridge.saveExtensionSnapshot({ ...app.createDefaultExtensionSnapshot(), ...active, lifecycleState: 'ACTIVE',
    extensionAlive: true, coreRunning: true, dataPlaneAttached: true, tunFd: 9, destroyResult: 'NONE' });
  const ext = Object.assign(new app.LinkFlowVpnExtensionAbility(), {
    context, activeGeneration: 7, activeRequestId: req.requestId, activeRequest: req, activeWant: { bundleName: 'test' },
    bridge: new app.ProbeBridge('memory', 'ext'), currentTunFd: 9, coreRunning: true, coreEnabledForSession: true,
    activeSingBoxConfigJson: '{"tag":"synthetic","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}', vpnConnection: { destroy: async () => { events.push('destroy old'); } },
    recordEvent: noop, publishStateEvent: noop, reevaluateExtensionPowerPolicy: noop, syncRuntimePreferencesFromBridge: noop,
    unregisterNetworkObserver: noop, unregisterCommandWatcher: noop, unregisterPowerAndThermalObservers: noop
  });
  ext.ensureRecoveryExecutor();
  const recovery = ext.recoveryExecutor;
  recovery.startSession(7);
  const stateMachine = new app.ConnectionStateMachine();
  const gen = stateMachine.beginConnecting(req.requestId, 'initial', now);
  assert.ok(stateMachine.confirmConnected(gen, 9, true, true, 'initial', now));
  const ctrl = Object.assign(Object.create(app.ConnectionController.prototype), {
    stateMachine, probeService: svc, uiNetCoalescer: new app.NetworkEventCoalescer(),
    activeStage2Mode: true, activeCtrlGeneration: gen, activeExtensionGeneration: 7,
    activeRequestId: req.requestId, reconnectPolicy: new app.ReconnectPolicy(), retryScheduler: new app.RetryScheduler(),
    rebuildGate: new app.RebuildGateCoordinator(), configRevision: 1, autoReconnectEnabled: true, opChain: Promise.resolve(),
    lastProfile: warm ? { label: 'synthetic' } : null, lastDnsPolicy: warm ? {} : null,
    lastTunConfig: warm ? { ...req, tunAddressCidr: '10.88.0.2/24' } : null,
    lastDryRun: false, lastFormalMode: true, lastScopeExpansionConfirmed: false, lastDefaultRoute: true,
    lastSmartRouting: null, lastExtraOutbounds: [], lastServiceNodeBindings: [],
    pendingRecoveryCmd: null, manuallyStoppedOrRevoked: false, activeScopeTracker: null, onStatePushHook: null,
    rulePackManager: null, trafficHistoryStore: null, outageStartedMs: 0, disposed: false,
    telemetry: { recordNetworkSwitch: noop, recordReconnectAttempt: () => events.push('UI retry'), recordMarker: noop, updateIoStats: noop,
      recordSessionAttempt: noop, recordConnected: noop, recordDisconnect: noop, recordRecoveryCompleted: noop },
    connectWatchdog: { cancel: noop, resetForGeneration: noop, schedule: noop },
    stopVerifier: { cancel: noop, isPending: () => false },
    rateTracker: { reset: noop }, ingestExtensionMetrics: noop, maybeRequestMetricsSync: noop, absorbSystemMarkers: noop,
    rearmExtensionCommonEvent: noop, pushNotificationUpdate: noop,
    invalidateInFlightVerification: noop, clearPendingRecoveryCommand: noop
  });
  ctrl.retryScheduler.resetForGeneration(gen);
  ctrl.reconnectPolicy.onUserStartRequested();
  ctrl.reconnectPolicy.onConnectedSucceeded();
  async function advance(ms) {
    const until = now + ms;
    for (let n = 0; ; n++) {
      assert.ok(n < 100, 'timer loop');
      const next = [...jobs].sort((a, b) => a[1].due - b[1].due)[0];
      if (!next || next[1].due > until) break;
      const [id, job] = next;
      jobs.delete(id);
      now = job.due;
      job.cb();
      await drain();
      await ctrl.opChain;
    }
    now = until;
  }
  return { ctrl, svc, bridge, ext, recovery, fd, events, jobs, advance, vpnExtension, coreCalls,
    revoke() { assert.equal(app.PrivacyConsent.setAccepted(context, false), true); },
    grantAgain() { files.set(marker, app.PrivacyConsent.VERSION + '/aabbccdd-4455-4677-8899-00112233eeff'); },
    freshExtension() {
      return Object.assign(new app.LinkFlowVpnExtensionAbility(), {
        context, recordEvent: noop, publishStateEvent: noop, reevaluateExtensionPowerPolicy: noop,
        registerNetworkObserver: noop, registerCommandWatcher: noop, registerPowerAndThermalObservers: noop,
        unregisterNetworkObserver: noop, unregisterCommandWatcher: noop, unregisterPowerAndThermalObservers: noop
      });
    },
    async check(value) {
      const before = probes;
      osCheck = OS[value];
      const result = await svc.refreshSnapshotWithSystemCheck();
      assert.ok(probes > before, 'expected OS check during ' + value);
      return result;
    }
  };
}

test('a delayed onDestroy cannot remove the next configuration staged in the same millisecond', async () => {
  const { bridge, ext } = fixture(true);
  const oldPath = bridge.saveSingBoxConfig('{"tag":"old","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  assert.ok(oldPath);
  ext.activeRequest.singBoxConfigPath = oldPath;
  const nextPath = bridge.saveSingBoxConfig('{"tag":"new","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  assert.ok(nextPath);
  assert.notEqual(oldPath, nextPath);
  ext.onDestroy();
  await drain();
  assert.equal(bridge.loadSingBoxConfig(oldPath), null);
  assert.equal(bridge.loadSingBoxConfig(nextPath), '{"tag":"new","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  assert.equal(bridge.getSingBoxConfigPath(), nextPath);
  bridge.clearRuntimeSingBoxConfig(nextPath);
  assert.equal(bridge.loadSingBoxConfig(nextPath), null);
});

test('failed token persistence aborts the handoff before writing any config data', () => {
  const { bridge } = fixture(false);
  const writes = [];
  bridge.writeAtomicText = key => { writes.push(key); return false; };
  assert.equal(bridge.saveSingBoxConfig('{"tag":"new","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}'), null);
  assert.deepEqual(writes, [bridge.getSingBoxConfigTokenPath()]);
});

test('an unrelated app file cannot be read or removed as a handoff', () => {
  const { bridge } = fixture(false);
  const path = 'memory/stage1_probe/other.json';
  bridge.writeAtomicText(path, 'untouched');
  assert.equal(bridge.loadSingBoxConfig(path), null);
  bridge.clearRuntimeSingBoxConfig(path);
  assert.equal(bridge.readTextSafe(path), 'untouched');
});

test('a failed request write discards the staged config without launching the extension', async () => {
  const { bridge, svc, events } = fixture(false);
  const path = bridge.saveSingBoxConfig('{"tag":"new","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  assert.ok(path);
  bridge.saveRequest = () => false;
  await svc.startVpnInternal('ALLOW_LIST', ['test.app'], true, true, path, 40, false, 'normal',
    1400, '10.88.0.2', 24, false, true, true);
  assert.equal(bridge.loadUiControlState().lastErrorCode, -2002);
  assert.equal(events.includes('UI start'), false);
  assert.equal(bridge.loadSingBoxConfig(path), null);
});

test('a failed UI intent write blocks launch and returns an error even when disk stays stale', async () => {
  const { bridge, svc, events } = fixture(false);
  const path = bridge.saveSingBoxConfig('{"tag":"new","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  assert.ok(path);
  bridge.saveUiControlState = () => false;
  const result = await svc.startVpnInternal('ALLOW_LIST', ['test.app'], true, true, path, 40, false, 'normal',
    1400, '10.88.0.2', 24, false, true, true);
  assert.equal(result.connectionStateMirror, 'FAILED');
  assert.equal(result.lastErrorCode, -2002);
  assert.equal(events.includes('UI start'), false);
  assert.equal(bridge.loadSingBoxConfig(path), null);
});

test('an initial offline sample reaches the reconnect policy before any network callback', () => {
  const { ctrl } = fixture(false);
  ctrl.reconnectPolicy.onUserManualStop();
  ctrl.handleNetworkEvent('initial_default_net', 0, []);
  assert.equal(ctrl.reconnectPolicy.isNetworkAvailable(), false);
  assert.equal(ctrl.reconnectPolicy.onUserStartRequested().action, 'PAUSE_OFFLINE');
});

test('global network loss and capabilities-first recovery trigger exactly one reconnect', () => {
  const { ctrl, bridge, events } = fixture(true);
  ctrl.executeAutoRecovery = () => events.push('recover');
  ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
  ctrl.handleNetworkEvent('netUnavailable', 0, []);
  assert.equal(ctrl.reconnectPolicy.isWaitingForNetwork(), true);
  bridge.saveExtensionSnapshot({ ...bridge.loadExtensionSnapshot(), extensionAlive: false, tunFd: -1, coreRunning: false });
  ctrl.handleNetworkEvent('netCapabilitiesChange', 72, ['CELLULAR']);
  ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
  assert.equal(ctrl.reconnectPolicy.isWaitingForNetwork(), false);
  assert.deepEqual(events, ['recover']);
  ctrl.handleNetworkEvent('netLost', 71, []);
  assert.equal(ctrl.reconnectPolicy.isNetworkAvailable(), true);
});

for (const method of ['stopVpnProbe', 'safeResetLocalSessionState']) {
  test(method + ' completion must not erase a configuration staged while awaiting the OS', async () => {
    const { bridge, svc, vpnExtension } = fixture(false);
    const previous = bridge.saveSingBoxConfig('{"tag":"old","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
    const stop = Promise.withResolvers();
    vpnExtension.stopVpnExtensionAbility = () => stop.promise;
    const pending = svc[method]('test');
    const next = bridge.saveSingBoxConfig('{"tag":"next","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
    svc.sessionGeneration++;
    stop.resolve();
    await pending;
    assert.equal(bridge.loadSingBoxConfig(previous), null);
    assert.equal(bridge.loadSingBoxConfig(next), '{"tag":"next","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
    assert.equal(bridge.getSingBoxConfigPath(), next);
  });
}

for (const [wait, sampleGap, verifyFirst, warm] of [
  [100, true, false, true], [100, true, true, true], [100, false, false, true],
  [2000, false, false, true], [2000, true, false, true], [2000, false, false, false]
]) {
  test(`L3 ${wait}ms, gap check=${sampleGap}, verify first=${verifyFirst}, saved profile=${warm}`, async () => {
    const { ctrl, svc, bridge, ext, recovery, fd, events, jobs, advance, check } = fixture(warm);
    // Reach L3 via the normal escalation path, then hold create() across the UI's 1500ms retry delay.
    const tiers = ['LEVEL_1_OUTBOUND_RESET', 'LEVEL_1_OUTBOUND_RESET', 'LEVEL_2_CORE_RESTART',
      'LEVEL_2_CORE_RESTART', 'LEVEL_3_TUN_REBUILD'];
    for (const [i, tier] of tiers.entries()) {
      const result = recovery.reportFault(7, 'fault_' + i, 'SYNTHETIC', 'synthetic');
      assert.equal(result.scheduled, true, tier + ' ' + result.reason);
      assert.equal(result.tier, tier);
      assert.equal(jobs.size, 1);
      await advance(result.delayMs);
    }
    assert.deepEqual(events, ['destroy old', 'create']);
    const inFlight = recovery.getStats();
    assert.equal(inFlight.episodeStage, 'RECOVERY_IN_FLIGHT');
    assert.ok(inFlight.pendingRebuildOpId > 0);
    assert.equal(bridge.loadExtensionSnapshot().recoverySummary.pendingRebuildOpId, inFlight.pendingRebuildOpId);
    if (sampleGap) await check('NO_VPN');
    assert.notEqual(bridge.loadExtensionSnapshot().lifecycleState, 'DESTROYED');
    const during = ctrl.syncStateFromRuntime();
    const queued = ctrl.retryScheduler.hasPending();
    await advance(wait);
    fd.resolve(12);
    await drain();

    assert.deepEqual(events, ['destroy old', 'create'], 'no UI retry, stop, start or disposal of the new FD');
    assert.equal(recovery.getStats().episodeStage, 'AWAITING_VERIFICATION', recovery.getStats().lastFailureReason);
    assert.equal(ext.coreRunning, true);
    assert.equal(ext.currentTunFd, 12);
    const disk = bridge.loadExtensionSnapshot();
    assert.equal(disk.lifecycleState, 'ACTIVE');
    assert.equal(disk.tunFd, 12);
    assert.equal(disk.generation, 7);
    assert.equal(disk.requestId, 'test_7');
    assert.equal(disk.recoverySummary?.pendingRebuildOpId ?? 0, 0);
    assert.equal(bridge.loadUiControlState().desiredAction, 'START');
    const immediate = svc.readSnapshot();
    assert.equal(immediate.connectionStateMirror, 'CONNECTED', 'first cached read after create()');
    assert.equal(immediate.tunFd, 12);
    if (!verifyFirst) assert.equal(ctrl.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(ctrl.activeStage2Mode, true);
    assert.equal((await check('VPN_STILL_ACTIVE')).connectionStateMirror, 'CONNECTED');
    const fresh = ctrl.syncStateFromRuntime();
    assert.equal(fresh.state, 'CONNECTED');
    assert.equal(fresh.tunFd, 12);
    assert.equal(ctrl.activeStage2Mode, true);
    assert.equal(queued, false, 'UI retry must stay idle during an active L3 rebuild');
    assert.equal(during.state, 'RETRYING');
  });
}

// Capture a genuine generation-8 Want and stage its request through the UI service.
async function stagedStart() {
  const h = fixture(false);
  const path = h.bridge.saveSingBoxConfig('{"tag":"staged","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  assert.ok(path);
  let want;
  h.vpnExtension.startVpnExtensionAbility = async value => { want = value; };
  await h.svc.startVpnInternal('ALLOW_LIST', ['com.huawei.hmos.browser'], true, true, path, 40, false,
    'normal', 1400, '10.88.0.2', 24, false, false, true);
  await drain();
  assert.equal(want.parameters.probeGeneration, 8);
  assert.equal(want.parameters.probeRequestId, h.bridge.loadRequest().requestId);
  h.events.length = h.coreCalls.length = 0;
  h.fd.resolve(12);
  return { ...h, path, want };
}

for (const [name, changes] of [
  ['older generation', { probeGeneration: 7 }],
  ['newer generation', { probeGeneration: 9 }],
  ['same generation but different request', { probeRequestId: 'test_7' }],
  ['only an ID', { probeGeneration: undefined }],
  ['only a generation', { probeRequestId: undefined }]
]) {
  test('onCreate ignores a Want with ' + name + ' and its delayed onDestroy is inert', async () => {
    const { bridge, freshExtension, events, coreCalls, path, want } = await stagedStart();
    const before = bridge.loadExtensionSnapshot();
    const stale = freshExtension();
    stale.onCreate({ ...want, parameters: { ...want.parameters, ...changes } });
    await drain();
    assert.deepEqual(events, []);
    assert.deepEqual(coreCalls, []);
    assert.deepEqual(bridge.loadExtensionSnapshot(), before);
    assert.equal(bridge.loadSingBoxConfig(path), '{"tag":"staged","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');

    const current = freshExtension();
    current.onCreate(want);
    await drain();
    const live = bridge.loadExtensionSnapshot();
    assert.equal(live.lifecycleState, 'ACTIVE');
    assert.equal(live.requestId, want.parameters.probeRequestId);
    assert.equal(live.generation, 8);
    assert.equal(live.tunFd, 12);
    assert.equal(bridge.loadSingBoxConfig(path), null);
    stale.onDestroy();
    await drain();
    assert.deepEqual(events, ['create']);
    assert.deepEqual(coreCalls, [12]);
    assert.deepEqual(bridge.loadExtensionSnapshot(), live);
  });
}

for (const noParams of [false, true]) {
  for (const [reason, action, generation, id] of [
    ['missing request'],
    ['same-generation STOP', 'STOP', 8],
    ['newer STOP', 'STOP', 9],
    ['superseding START', 'START', 9, 'test_9'],
    ['different UI request', 'START', 8, 'other_8']
  ]) {
    test(`onCreate rejects ${reason}, parameterless=${noParams}`, async () => {
      const { bridge, freshExtension, events, coreCalls, path, want } = await stagedStart();
      if (reason === 'missing request') {
        bridge.removeSensitiveFile(bridge.getRequestPath());
        assert.equal(bridge.loadRequest(), null);
      } else {
        const ui = bridge.loadUiControlState();
        assert.ok(bridge.saveUiControlState({ ...ui, generation, desiredAction: action, requestId: id ?? ui.requestId }));
      }
      const before = bridge.loadExtensionSnapshot();
      const rejected = freshExtension();
      rejected.onCreate(noParams ? {} : want);
      await drain();
      rejected.onDestroy();
      await drain();
      assert.deepEqual(events, []);
      assert.deepEqual(coreCalls, []);
      assert.deepEqual(bridge.loadExtensionSnapshot(), before);
      assert.equal(bridge.loadSingBoxConfig(path), '{"tag":"staged","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
    });
  }
}

test('a parameterless restart adopts the saved START identity and consumes its own config', async () => {
  const { bridge, freshExtension, events, coreCalls, path, want } = await stagedStart();
  freshExtension().onCreate({});
  await drain();
  const live = bridge.loadExtensionSnapshot();
  assert.equal(live.generation, 8);
  assert.equal(live.requestId, want.parameters.probeRequestId);
  assert.equal(live.lifecycleState, 'ACTIVE');
  assert.equal(live.tunFd, 12);
  assert.equal(bridge.loadSingBoxConfig(path), null);
  assert.deepEqual(events, ['create']);
  assert.deepEqual(coreCalls, [12]);
});

test('privacy withdrawal blocks an outstanding Want, including after consent is given again', async () => {
  const h = await stagedStart();
  const original = h.bridge.loadRequest();
  assert.ok(original.privacyGrant);
  h.revoke();
  assert.equal(h.bridge.loadRequest(), null, 'withdrawal must also clear the handoff copy');
  h.bridge.saveRequest(original); // Simulate a delayed write from an old UI.
  h.freshExtension().onCreate(h.want);
  h.grantAgain();
  h.freshExtension().onCreate(h.want);
  await drain();
  assert.deepEqual(h.events, []);
  assert.deepEqual(h.coreCalls, []);
  const next = h.bridge.saveSingBoxConfig('{"tag":"unclaimed","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}');
  await h.svc.startVpnInternal('ALLOW_LIST', ['com.huawei.hmos.browser'], true, true, next, 40, false,
    'normal', 1400, '10.88.0.2', 24, false, false, true);
  assert.equal(h.bridge.loadSingBoxConfig(next), null, 'old service must discard its own staged file');
  assert.deepEqual(h.bridge.loadRequest(), original, 'old service cannot initiate another start');
});

test('consent withdrawn during TUN creation releases the late descriptor without starting the core', async () => {
  const h = await stagedStart();
  const pending = Promise.withResolvers();
  let destroyed = 0;
  h.vpnExtension.createVpnConnection = () => ({
    protectProcessNet: async () => {},
    create: async () => { h.events.push('create'); return pending.promise; },
    destroy: async () => { destroyed++; }
  });
  const ext = h.freshExtension();
  ext.onCreate(h.want);
  await drain();
  assert.deepEqual(h.events, ['create']);
  h.revoke();
  pending.resolve(19);
  await drain();
  assert.equal(destroyed, 1);
  assert.deepEqual(h.coreCalls, []);
  assert.notEqual(h.bridge.loadExtensionSnapshot().lifecycleState, 'ACTIVE');
});

test('privacy marker removal stops the live tunnel once and suppresses recovery', async () => {
  const h = fixture(true);
  h.revoke();
  assert.equal(h.ext.stopOnRevocation(), true);
  h.ext.onDestroy();
  await h.advance(120000);
  assert.deepEqual(h.coreCalls, ['stop']);
  assert.deepEqual(h.events, ['destroy old']);
  assert.equal(h.ext.coreRunning, false);
  assert.equal(h.ext.currentTunFd, -1);
  assert.equal(h.ext.activeSingBoxConfigJson, '');
});
