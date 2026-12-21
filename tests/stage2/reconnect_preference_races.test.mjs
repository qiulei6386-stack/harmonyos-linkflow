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
  'services/SystemProbeService', 'core/ConnectionController', 'vpn/LinkFlowVpnExtensionAbility'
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
function fixture(warm = true) {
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
      buildSingBoxConfig: () => ({ valid: true, configJson: '{}' }) },
    NativeCoreAdapter: {
      notifyNetworkChange(kind) { coreCalls.push(kind); return { ok: true }; },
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
    activeSingBoxConfigJson: '{"tag":"synthetic"}', vpnConnection: { destroy: async () => { events.push('destroy old'); } },
    recordEvent: noop, publishStateEvent: noop, reevaluateExtensionPowerPolicy: noop,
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
  return { ctrl, bridge, ext, recovery, fd, events, jobs, advance, coreCalls,
    async check(value) {
      const before = probes;
      osCheck = OS[value];
      const result = await svc.refreshSnapshotWithSystemCheck();
      assert.ok(probes > before, 'expected OS check during ' + value);
      return result;
    }
  };
}
// Use the real preference synchronizer and extension. The synthetic watcher delivery
// deliberately lags behind the revision visible to a direct bridge read.
function stagedReconnectPreference(ext) {
  let enabled = true;
  ext.bridge.loadRuntimePreferences = () => ({
    generation: 7, prefsRevision: enabled ? 1 : 2, updatedAtMs: enabled ? 101 : 102,
    userLowPowerMode: true, userBaseMemLimitMb: 32, autoReconnectEnabled: enabled,
    allowBackgroundRun: true, allowFreeOsMemoryOnDrop: false, uiVisible: false
  });
  return () => { enabled = false; };
}

for (const tier of ['LEVEL_1_OUTBOUND_RESET', 'LEVEL_2_CORE_RESTART', 'LEVEL_3_TUN_REBUILD']) {
  test(tier + ' leaves the live tunnel intact if auto reconnect was disabled during backoff', async () => {
    const { ext, recovery, events, coreCalls, advance, jobs } = fixture();
    const disable = stagedReconnectPreference(ext);
    const planned = recovery.reportFault(7, 'one', 'SYNTHETIC', 'synthetic', tier);
    assert.equal(planned.scheduled, true);
    disable();
    await advance(planned.delayMs);
    assert.deepEqual(coreCalls, []);
    assert.equal(recovery.isAutoReconnectEnabled(), false);
    assert.deepEqual(events, []);
    assert.equal(ext.currentTunFd, 9);
    assert.equal(ext.coreRunning, true);
    assert.equal(jobs.size, 0);
  });
}

test('L3 observes a newer disabled preference after asynchronous create, releasing only the new handle', async () => {
  const { ext, recovery, events, coreCalls, advance, jobs, fd, bridge, ctrl, check } = fixture();
  const disable = stagedReconnectPreference(ext);
  const planned = recovery.reportFault(7, 'one', 'SYNTHETIC', 'synthetic', 'LEVEL_3_TUN_REBUILD');
  await advance(planned.delayMs);
  assert.deepEqual(events, ['destroy old', 'create']);
  disable();
  fd.resolve(12);
  await drain();
  assert.equal(recovery.isAutoReconnectEnabled(), false);
  assert.deepEqual(coreCalls, ['stop']);
  assert.deepEqual(events, ['destroy old', 'create', 'destroy new']);
  assert.equal(ext.currentTunFd, -1);
  assert.equal(ext.coreRunning, false);
  assert.equal(ext.rebuildingTunnel, false);
  assert.equal(ext.vpnConnection, null);
  assert.equal(jobs.size, 0);
  const terminal = bridge.loadExtensionSnapshot();
  assert.equal(terminal.rebuildMarker, undefined);
  assert.equal(terminal.coreRunning, false);
  assert.equal(terminal.tunFd, -1);
  assert.equal(terminal.appliedAutoReconnectEnabled, false);
  assert.equal(ctrl.syncStateFromRuntime().state, 'FAILED');
  assert.equal((await check('NO_VPN')).connectionStateMirror, 'DISCONNECTED');
  assert.equal(ctrl.syncStateFromRuntime().state, 'DISCONNECTED');
  assert.equal(jobs.size, 0);
});

test('manual startup still works with auto reconnect off', async () => {
  const { ext, events, coreCalls, fd, bridge } = fixture();
  stagedReconnectPreference(ext)();
  ext.currentTunFd = -1;
  ext.vpnConnection = null;
  ext.coreRunning = false;
  fd.resolve(12);
  await ext.initializeProbeTunnel(ext.activeWant, ext.activeRequest, 7, 0);
  assert.equal(ext.autoReconnectEnabled, false);
  assert.deepEqual(coreCalls, [12]);
  assert.deepEqual(events, ['create']);
  assert.equal(ext.currentTunFd, 12);
  assert.equal(ext.coreRunning, true);
  assert.equal(bridge.loadExtensionSnapshot().lifecycleState, 'ACTIVE');
});

test('L3 cancellation cannot overwrite the next generation or rearm a stale deadline', async () => {
  const { ext, recovery, events, coreCalls, advance, jobs, fd, bridge } = fixture();
  const disable = stagedReconnectPreference(ext);
  const planned = recovery.reportFault(7, 'one', 'SYNTHETIC', 'synthetic', 'LEVEL_3_TUN_REBUILD');
  await advance(planned.delayMs);
  assert.deepEqual(events, ['destroy old', 'create']);
  disable();
  ext.handleRuntimePreferenceUpdate();
  assert.equal(recovery.isAutoReconnectEnabled(), false);
  const next = { ...bridge.loadExtensionSnapshot(), generation: 8, requestId: 'new', rebuildMarker: undefined,
    connectionStateMirror: 'CONNECTED', phase: 'TUN_PROBE_ACTIVE', lifecycleState: 'ACTIVE', tunFd: 19, coreRunning: true };
  assert.equal(bridge.saveExtensionSnapshot(next, true), true);
  const before = bridge.loadExtensionSnapshot();
  fd.resolve(12);
  await drain();
  await advance(60_000);
  assert.deepEqual(bridge.loadExtensionSnapshot(), before);
  assert.deepEqual(coreCalls, ['stop']);
  assert.deepEqual(events, ['destroy old', 'create', 'destroy new']);
  assert.equal(jobs.size, 0);
});

test('L1 rechecks current preference once but still resets when enabled', async () => {
  const { ext, recovery, advance, coreCalls, jobs } = fixture();
  stagedReconnectPreference(ext);
  const planned = recovery.reportFault(7, 'one', 'SYNTHETIC', 'synthetic');
  assert.equal(planned.tier, 'LEVEL_1_OUTBOUND_RESET');
  await advance(planned.delayMs);
  assert.deepEqual(coreCalls, ['RESET']);
  assert.equal(recovery.getStats().episodeStage, 'AWAITING_VERIFICATION');
  assert.equal(jobs.size, 0);
});

test('an actual network change still reaches the running core with auto reconnect disabled', () => {
  const { ext, recovery, coreCalls, jobs } = fixture();
  stagedReconnectPreference(ext)();
  ext.handleRuntimePreferenceUpdate();
  assert.equal(recovery.isAutoReconnectEnabled(), false);
  ext.applyCoalescedNetworkDecision('netAvailable', 2, {
    changeKind: 'HARD_SWITCH', networkEpoch: 2, shouldNotifyCore: true, effectiveAvailable: true,
    effectiveNetId: 2, effectiveBearer: 'WIFI', coreNetPayload: 'WIFI', physicalIdentityChanged: true
  });
  assert.deepEqual(coreCalls, ['WIFI|physical']);
  assert.equal(jobs.size, 0);
});

for (const tier of ['LEVEL_1_OUTBOUND_RESET', 'LEVEL_2_CORE_RESTART', 'LEVEL_3_TUN_REBUILD']) {
  test(tier + ' honors a STOP written before the extension receives onDestroy', async () => {
    const { recovery, bridge, coreCalls, advance, jobs, events } = fixture();
    const plan = recovery.reportFault(7, 'stop', 'SYNTHETIC', 'stop', tier);
    bridge.saveUiControlState({ ...bridge.loadUiControlState(), generation: 8,
      desiredAction: 'STOP', phase: 'STOPPING', connectionStateMirror: 'DISCONNECTING' });
    await advance(plan.delayMs);
    assert.deepEqual(events, []);
    assert.deepEqual(coreCalls, []);
    assert.equal(jobs.size, 0);
    assert.equal(recovery.getStats().userDesiresConnected, false);
  });
}

test('a STOP during create releases only the pending handle and never starts the core', async () => {
  const { recovery, bridge, coreCalls, fd, advance, jobs, events, ext } = fixture();
  const plan = recovery.reportFault(7, 'stop', 'SYNTHETIC', 'stop', 'LEVEL_3_TUN_REBUILD');
  await advance(plan.delayMs);
  assert.deepEqual(events, ['destroy old', 'create']);
  bridge.saveUiControlState({ ...bridge.loadUiControlState(), generation: 8,
    desiredAction: 'STOP', phase: 'STOPPING', connectionStateMirror: 'DISCONNECTING' });
  fd.resolve(12);
  await drain();
  assert.equal(ext.coreRunning, false);
  assert.equal(ext.currentTunFd, -1);
  assert.equal(coreCalls.includes(12), false);
  assert.equal(bridge.loadUiControlState().desiredAction, 'STOP');
  assert.equal(jobs.size, 0);
  assert.equal(recovery.getStats().userDesiresConnected, false);
});

test('STOP during destroy prevents a second create before the old operation exits', async () => {
  const { recovery, bridge, coreCalls, advance, jobs, events, ext } = fixture();
  const finished = Promise.withResolvers();
  ext.vpnConnection = { destroy: () => { events.push('destroy'); return finished.promise; } };
  const plan = recovery.reportFault(7, 'stop', 'SYNTHETIC', 'stop', 'LEVEL_3_TUN_REBUILD');
  await advance(plan.delayMs);
  assert.deepEqual(events, ['destroy']);
  bridge.saveUiControlState({ ...bridge.loadUiControlState(), generation: 8,
    desiredAction: 'STOP', phase: 'STOPPING', connectionStateMirror: 'DISCONNECTING' });
  finished.resolve();
  await drain();
  assert.deepEqual(events, ['destroy']);
  assert.deepEqual(coreCalls, ['stop']);
  assert.equal(jobs.size, 0);
  assert.equal(recovery.getStats().userDesiresConnected, false);
});
