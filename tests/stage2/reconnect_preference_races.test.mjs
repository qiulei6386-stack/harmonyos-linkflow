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
  'core/PowerPolicyEngine', 'core/RetryScheduler', 'core/GradedRecoveryExecutor', 'core/RebuildGateCoordinator',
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
function fixture(warm = true, withPower = false) {
  let now = 1_700_000_000_000, nextId = 0, osCheck, session = 1, probes = 0;
  const jobs = new Map(), files = new Map(), events = [];
  const fd = Promise.withResolvers();
  const coreCalls = [];
  const telemetry = {reads:0, map:raw=>raw, publications:[]};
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
    power:{isActive:()=>true,getPowerMode:()=>600},thermal:{getLevel:()=>0},commonEventManager:{Support:{}},
    NativeCoreAdapter: {
      updatePowerMode:()=>({ok:true}),
      notifyNetworkChange(kind) { coreCalls.push(kind); return { ok: true }; },
      stopCore() { coreCalls.push('stop'); return { ok: true }; },
      startCore(fd) {
        coreCalls.push(fd);
        session++;
        return { ok: true, running: true, sessionId: telemetry.startId ? telemetry.startId(session) : session };
      },
      getCoreMetrics: () => telemetry.map({ running: true, tunChannelAlive: true, sessionId: session,
        protectSuccess: 1, protectFailure: 0 },++telemetry.reads)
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
    recordEvent: noop, publishStateEvent: noop, reevaluateExtensionPowerPolicy: noop,
    unregisterNetworkObserver: noop, unregisterCommandWatcher: noop, unregisterPowerAndThermalObservers: noop
  });
  if (withPower) {
    delete ext.reevaluateExtensionPowerPolicy;
    ext.publishStateEvent=(code,note)=>telemetry.publications.push({code,note});
  }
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
  return { ctrl, bridge, ext, recovery, fd, events, jobs, advance, coreCalls, telemetry, nowForTest: now,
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

for (const change of ['STOP','DENIED','NEXT','REPLACED']) {
  test('manual start releases only its pending handle after ' + change, async () => {
    const f=fixture(true,true);
    const {ext,bridge,fd,events,coreCalls,telemetry}=f;
    Object.assign(ext,{currentTunFd:-1,vpnConnection:null,coreRunning:false});
    const pending=ext.initializeProbeTunnel(ext.activeWant,ext.activeRequest,7);
    await drain();
    assert.deepEqual(events,['create']);
    const ui=bridge.loadUiControlState();
    if (change==='STOP') Object.assign(ui,{generation:8,desiredAction:'STOP',phase:'STOPPING'});
    else if (change==='DENIED') ui.authorizationGranted=false;
    else ui.requestId='other';
    bridge.saveUiControlState(ui);
    if (change==='NEXT'||change==='REPLACED') {
      bridge.saveExtensionSnapshot({...bridge.loadExtensionSnapshot(),requestId:'other',tunFd:88},true);
    }
    if (change==='REPLACED') {
      Object.assign(ext,{activeRequestId:'other',activeRequest:{...ext.activeRequest,requestId:'other'},
        currentTunFd:88,coreRunning:true,vpnConnection:{destroy:async()=>events.push('destroy replacement')}});
    }
    const saved=bridge.loadExtensionSnapshot();
    fd.resolve(17);
    await pending;
    await drain();
    assert.deepEqual(coreCalls,[]);
    assert.deepEqual(events,['create','destroy new']);
    assert.equal(ext.currentTunFd,change==='REPLACED'?88:-1);
    assert.equal(ext.coreRunning,change==='REPLACED');
    assert.deepEqual(telemetry.publications,[]);
    if (change==='NEXT'||change==='REPLACED') assert.deepEqual(bridge.loadExtensionSnapshot(),saved);
  });
}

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

// Simulate real start, hot restart and tunnel rebuild owners; the native bridge only
// supplies measurements. A successful startCore() alone does not attest to its TUN.
async function checkStart(tier, map, auto = true, startId = undefined) {
  const f = fixture(true,true);
  f.telemetry.map=map;
  f.telemetry.startId=startId;
  f.fd.resolve(17);
  if(tier === 0) {
    if(!auto) stagedReconnectPreference(f.ext)();
    f.ext.currentTunFd=-1;
    f.ext.vpnConnection=null;
    f.ext.coreRunning=false;
    await f.ext.initializeProbeTunnel(f.ext.activeWant,f.ext.activeRequest,7);
  } else {
    f.recovery.reportFault(7,'test initial outage','ERR_TUN_IO_EXITED','synthetic',
      tier===2?'LEVEL_2_CORE_RESTART':'LEVEL_3_TUN_REBUILD');
    const first=[...f.jobs.values()][0];
    assert.ok(first);
    await f.advance(first.due-f.nowForTest);
  }
  await drain();
  return f;
}
for(const tier of [0,2,3]) {
  test('start tier '+tier+' rejects an unidentifiable native start even when metrics look healthy', async()=>{
    // The native adapter normalizes a missing session ID to 0. A later valid
    // sample could belong to any session and cannot establish ownership.
    for (const invalid of [0, -1, 1.5, '2', Number.MAX_SAFE_INTEGER+1]) {
      const f=await checkStart(tier,raw=>raw,true,()=>invalid);
      const d=f.bridge.loadExtensionSnapshot();
      assert.equal(d.connectionStateMirror,'FAILED');
      assert.equal(d.coreErrorCode,'ERR_CORE_STATUS_UNAVAILABLE');
      assert.equal(f.recovery.getStats().lastCompletedActionId,0);
      assert.equal(f.ext.vpnConnection,null);
      assert.equal(f.events.filter(v=>v===(tier===2?'destroy old':'destroy new')).length,1);
      assert.equal(f.telemetry.publications.filter(e=>e.code===5).length,1);
      assert.equal(f.jobs.size,0);
    }
  });
  for(const [kind,read] of [
    ['no metrics',()=>null],
    ['previous session',raw=>({...raw,sessionId:raw.sessionId-1})],
    ['missing channel state',raw=>({...raw,tunChannelAlive:undefined})]
  ]) test('start tier '+tier+' rejects '+kind+' once and releases only its own tunnel',async()=>{
    const f=await checkStart(tier,read);
    const d=f.bridge.loadExtensionSnapshot(), stats=f.recovery.getStats();
    assert.equal(d.coreErrorCode,'ERR_CORE_STATUS_UNAVAILABLE');
    assert.equal(d.connectionStateMirror,'FAILED');
    assert.equal(d.coreRunning,false);
    assert.equal(f.ext.currentTunFd,-1);
    assert.equal(f.ext.vpnConnection,null);
    assert.equal(f.events.filter(v=>v===(tier===2?'destroy old':'destroy new')).length,1);
    assert.equal(stats.episodeStage,'TERMINAL_FAILURE');
    assert.equal(stats.lastCompletedActionId,0);
    assert.equal(stats.episodesRecoveredCount,0);
    assert.equal(f.jobs.size,0);
    assert.ok(f.telemetry.reads<=3);
    assert.equal(f.telemetry.publications.filter(e=>e.code===5).length,1);
    assert.ok(!f.telemetry.publications.some(e=>e.code===3 || e.code===7 || e.note.includes('restart ok')));
    assert.equal(f.ctrl.syncStateFromRuntime().state,'FAILED');
    assert.equal(f.jobs.size,0);
  });
  test('start tier '+tier+' accepts a fresh receipt after a transient empty sample',async()=>{
    const f=await checkStart(tier,(raw,n)=>n===2?null:raw);
    assert.equal(f.ext.coreRunning,true);
    assert.equal(f.bridge.loadExtensionSnapshot().connectionStateMirror,'CONNECTED');
    assert.equal(f.recovery.getStats().episodesRecoveredCount,0);
    assert.equal(f.recovery.getStats().episodeStage,tier===0?'IDLE':'AWAITING_VERIFICATION');
    assert.equal(f.jobs.size,0);
  });
}
test('manual connect with auto retry disabled still unwinds unavailable telemetry',async()=>{
  const f=await checkStart(0,()=>null,false);
  assert.equal(f.bridge.loadExtensionSnapshot().connectionStateMirror,'FAILED');
  assert.equal(f.ext.vpnConnection,null);
  assert.equal(f.jobs.size,0);
  assert.equal(f.telemetry.publications.filter(e=>e.code===5).length,1);
});

// A recovery operation, shutdown and the native completion may all own a
// reference to one connection. All must observe the same destroy outcome.
async function pendingCleanup(tier, reentrant=false) {
  const f=fixture(true,true);
  const pending=Promise.withResolvers();
  let destroys=0;
  f.ext.vpnConnection.destroy=()=>{
    if(++destroys===1 && reentrant) f.ext.onDestroy();
    return pending.promise;
  };
  if(tier===2) f.telemetry.map=()=>null;
  f.fd.resolve(33);
  const plan=f.recovery.reportFault(7,'fault','ERR_TUN_IO_EXITED','synthetic',
    tier===2?'LEVEL_2_CORE_RESTART':'LEVEL_3_TUN_REBUILD');
  await f.advance(plan.delayMs);
  return {...f,pending,destroys:()=>destroys,snap:()=>f.bridge.loadExtensionSnapshot()};
}

for(const tier of [2,3]) {
  for(const reentrant of [false,true]) test('L'+tier+' stop joins a pending destroy, reentrant='+reentrant,async()=>{
    const f=await pendingCleanup(tier,reentrant);
    if (!reentrant) f.ext.onDestroy();
    const stopped=f.snap();
    f.pending.reject({code:888,message:'synthetic'});
    await drain();
    assert.equal(stopped.lifecycleState,'TEARDOWN_STARTED');
    assert.equal(stopped.destroyResult,'PENDING');
    assert.equal(f.destroys(),1);
    assert.equal(f.snap().destroyResult,'FAILED');
    assert.equal(f.snap().lastErrorCode,888);
    assert.equal(f.telemetry.publications.at(-1).code,4);
    assert.equal(f.events.includes('create'),false);
    assert.equal(f.jobs.size,0);
  });
  test('L'+tier+' failed cleanup cannot open another tunnel or report a clean stop',async()=>{
    const f=await pendingCleanup(tier);
    f.pending.reject({code:888,message:'synthetic'});
    await drain();
    await f.advance(60000);
    assert.equal(f.events.includes('create'),false);
    assert.equal(f.coreCalls.includes(33),false);
    assert.equal(f.snap().connectionStateMirror,'FAILED');
    assert.equal(f.snap().destroyResult,'FAILED');
    assert.equal(f.snap().coreErrorCode,tier===3?'ERR_VPN_DESTROY_FAILED':'ERR_CORE_STATUS_UNAVAILABLE');
    assert.equal(f.snap().rebuildMarker,undefined);
    assert.equal(f.telemetry.publications.filter(e=>e.code===5).length,1);
    assert.equal(f.ctrl.syncStateFromRuntime().state,'FAILED');
    assert.equal(f.jobs.size,0);
    f.ext.onDestroy();
    await drain();
    assert.equal(f.snap().destroyResult,'FAILED');
    assert.equal(f.destroys(),1);
  });
}

test('an invalid startup keeps the failed state when cleanup succeeds, without waking the UI again',async()=>{
  const f=await pendingCleanup(2);
  const initial=f.snap();
  f.pending.resolve();
  await drain();
  assert.equal(initial.destroyResult,'PENDING');
  assert.equal(f.snap().destroyResult,'SUCCEEDED');
  assert.equal(f.snap().connectionStateMirror,'FAILED');
  assert.equal(f.snap().updatedAtMs,initial.updatedAtMs);
  assert.equal(f.ext.vpnConnection,null);
  assert.equal(f.telemetry.publications.length,1);
});

test('L3 stop during replacement create waits for the new handle and keeps its failed cleanup',async()=>{
  const f=fixture(true,true);
  const plan=f.recovery.reportFault(7,'fault','ERR_TUN_IO_EXITED','synthetic','LEVEL_3_TUN_REBUILD');
  await f.advance(plan.delayMs);
  assert.deepEqual(f.events,['destroy old','create']);
  const gate=Promise.withResolvers();
  let destroys=0;
  assert.ok(f.ext.vpnConnection);
  f.ext.vpnConnection.destroy=()=>{destroys++;return gate.promise;};
  f.ext.onDestroy();
  assert.equal(f.bridge.loadExtensionSnapshot().destroyResult,'PENDING');
  f.fd.resolve(33);
  await drain();
  gate.reject({code:888,message:'synthetic'});
  await drain();
  assert.equal(destroys,1);
  assert.equal(f.bridge.loadExtensionSnapshot().destroyResult,'FAILED');
  assert.equal(f.coreCalls.includes(33),false);
  assert.equal(f.jobs.size,0);
});

for (const reject of [false,true]) test('late shutdown cannot clobber another request in the same generation, reject='+reject,async()=>{
  const f=fixture(true,true);
  const gate=Promise.withResolvers();
  f.ext.vpnConnection.destroy=()=>gate.promise;
  f.ext.onDestroy();
  const next={...f.bridge.loadExtensionSnapshot(),requestId:'new_owner',lifecycleState:'ACTIVE',
    phase:'TUN_PROBE_ACTIVE',extensionAlive:true,dataPlaneAttached:true,tunFd:99,
    connectionStateMirror:'CONNECTED',coreRunning:true,destroyResult:'NONE'};
  assert.ok(f.bridge.saveExtensionSnapshot(next,true));
  const before=f.bridge.loadExtensionSnapshot();
  if (reject) gate.reject({code:888,message:'synthetic'}); else gate.resolve();
  await drain();
  assert.deepEqual(f.bridge.loadExtensionSnapshot(),before);
});

for(const part of ['release','create']) for(const fails of [false,true]) {
  test('L3 deadline while awaiting '+part+' records cleanup without reviving the session, failed='+fails,async()=>{
    const f=fixture(true,true);
    const gate=Promise.withResolvers();
    let destroys=0;
    const delayedDestroy=()=>{destroys++;return gate.promise;};
    if (part==='release') f.ext.vpnConnection.destroy=delayedDestroy;
    const plan=f.recovery.reportFault(7,'timeout','ERR_TUN_IO_EXITED','synthetic','LEVEL_3_TUN_REBUILD');
    await f.advance(plan.delayMs);
    if (part==='create') f.ext.vpnConnection.destroy=delayedDestroy;
    await f.advance(46_000);
    const terminal=f.bridge.loadExtensionSnapshot();
    const pushes=f.telemetry.publications.length;
    f.fd.resolve(33);
    await drain();
    if(fails)gate.reject({code:888,message:'synthetic'});else gate.resolve();
    await drain();
    const after=f.bridge.loadExtensionSnapshot();
    assert.equal(terminal.destroyResult,'PENDING');
    assert.equal(terminal.rebuildMarker,undefined);
    assert.equal(after.destroyResult,fails?'FAILED':'SUCCEEDED');
    assert.equal(after.connectionStateMirror,'FAILED');
    assert.equal(after.updatedAtMs,terminal.updatedAtMs);
    assert.equal(after.coreErrorCode,terminal.coreErrorCode);
    assert.equal(f.telemetry.publications.length,pushes);
    assert.equal(destroys,1);
    assert.ok(!f.coreCalls.includes(33));
    assert.equal(f.jobs.size,0);
  });
}

test('malformed destroy rejections resolve the shared outcome and still bound the memory cache',async()=>{
  const f=fixture(true,true);
  for (let i=0;i<20;i++) {
    const conn={destroy(){if(i%2) throw null; return Promise.reject(undefined);}};
    const a=f.ext.destroyConnectionOnce(conn);
    assert.equal(a,f.ext.destroyConnectionOnce(conn));
    const out=await a;
    assert.equal(out.ok,false);
    assert.equal(out.errorCode,-1);
  }
  assert.ok(f.ext.destroyClaims.size<=8);
});
for (const tier of [2,3]) {
  test('nested terminal failure during tier '+tier+' cannot be overwritten with a second retry',async()=>{
    const f=await checkStart(tier,raw=>({...raw,tunChannelAlive:false,lastErrorCode:'AUTH_DENIED'}));
    await f.advance(60000);
    assert.equal(f.recovery.getStats().episodeStage,'TERMINAL_FAILURE');
    assert.equal(f.recovery.getStats().terminalFailureCalls,1);
    assert.equal(f.recovery.getStats().lastCompletedActionId,0);
    assert.equal(f.bridge.loadExtensionSnapshot().coreErrorCode,'AUTH_DENIED');
    assert.equal(f.jobs.size,0);
    assert.equal(f.telemetry.publications.filter(e=>e.code===5).length,1);
  });
}

for(const mode of ['cold','warm','pending']) {
  test('controller isolates old metrics, FD and terminal errors during a different START in '+mode,()=>{
    for(const lifecycleState of ['ACTIVE','ERROR','CREATED']) {
      const {bridge,ctrl,nowForTest,jobs}=fixture(true,true);
      const ui={...bridge.loadUiControlState(),requestId:'next',phase:'REQUESTING_AUTH',
        connectionStateMirror:'CONNECTING',authorizationGranted:null};
      bridge.saveUiControlState(ui);
      if(lifecycleState!=='ACTIVE') {
        const failed=lifecycleState==='ERROR';
        bridge.saveExtensionSnapshot({...bridge.loadExtensionSnapshot(),lifecycleState,
          dataPlaneAttached:false,coreRunning:false,tunFd:-1,lastErrorCode:failed?-2005:0,
          coreErrorCode:failed?'ERR_TUN_IO_EXITED':'',connectionStateMirror:failed?'FAILED':'CONNECTING'},true);
      }
      if(mode==='pending') {
        ctrl.activeRequestId=ui.requestId;
        ctrl.activeCtrlGeneration=ctrl.stateMachine.beginConnecting(ui.requestId,'test',nowForTest);
        ctrl.retryScheduler.resetForGeneration(ctrl.activeCtrlGeneration);
      } else if(mode==='cold') {
        ctrl.activeStage2Mode=false;
        ctrl.stateMachine.completeDisconnected(ctrl.activeCtrlGeneration,'test',nowForTest);
      }
      let reads=0;
      ctrl.ingestExtensionMetrics=ctrl.maybeRequestMetricsSync=()=>reads++;
      const state=mode==='cold'?ctrl.reattachFromRuntimeIfActive():ctrl.syncStateFromRuntime();
      assert.equal(state.state,mode==='pending'?'CONNECTING':mode==='warm'?'ACTION_REQUIRED':'DISCONNECTED');
      assert.equal(state.tunFd,-1);
      assert.equal(ctrl.syncStateFromRuntime().state,state.state);
      assert.equal(reads,0);
      assert.equal(jobs.size,0);
      assert.equal(bridge.loadUiControlState().desiredAction,'START');
      if(mode==='pending') {
        const fresh={...bridge.loadExtensionSnapshot(),requestId:ui.requestId,lifecycleState:'ACTIVE',
          connectionStateMirror:'CONNECTED',phase:'TUN_PROBE_ACTIVE',dataPlaneAttached:true,coreRunning:true,
          tunFd:21,lastErrorCode:0,coreErrorCode:''};
        bridge.saveExtensionSnapshot(fresh,true);
        const after=ctrl.syncStateFromRuntime();
        assert.equal(after.state,'CONNECTED');
        assert.equal(after.tunFd,21);
      }
    }
  });
}

test('a different named request in this generation cannot confirm or cancel START', async () => {
  for (const os of ['UNAVAILABLE', 'VPN_STILL_ACTIVE', 'NO_VPN']) {
    const f = fixture();
    const pending = { ...f.bridge.loadUiControlState(), requestId: 'next', phase: 'REQUESTING_AUTH',
      connectionStateMirror: 'CONNECTING', authorizationGranted: null };
    f.bridge.saveUiControlState(pending);
    const snap = await f.check(os);
    assert.equal(snap.requestId, 'next');
    assert.equal(snap.tunFd, -1);
    assert.equal(snap.connectionStateMirror, 'CONNECTING');
    assert.equal(f.ctrl.probeService.syncControlStateConnected(7, 'next', 'ALLOW_LIST'), false);
    assert.equal(f.bridge.loadUiControlState().desiredAction, 'START');
    assert.equal(f.bridge.loadExtensionSnapshot().lifecycleState, 'ACTIVE');
  }
});

test('a same-generation STOP cannot inherit the other request’s destroy result or FD', async () => {
  for (const destroyResult of ['NONE', 'SUCCEEDED', 'FAILED']) {
    const f = fixture();
    f.bridge.saveUiControlState({ ...f.bridge.loadUiControlState(), requestId: 'next', desiredAction: 'STOP',
      phase: 'STOPPING', connectionStateMirror: 'DISCONNECTING', stopConfirmedBySystem: true });
    f.bridge.saveExtensionSnapshot({ ...f.bridge.loadExtensionSnapshot(), destroyResult }, true);
    const pending = await f.check('UNAVAILABLE');
    assert.equal(pending.connectionStateMirror, 'DISCONNECTING');
    assert.equal(pending.tunFd, -1);
    assert.equal((await f.check('NO_VPN')).connectionStateMirror, 'DISCONNECTED');
    assert.equal(f.bridge.loadExtensionSnapshot().requestId, 'test_7');
    assert.equal(f.bridge.loadExtensionSnapshot().lifecycleState, 'ACTIVE');
  }
});

test('only a new named START can take over a retired generation, with late writes blocked', () => {
  const f=fixture();
  const writer=f.ext.bridge;
  const first=writer.loadExtensionSnapshot();
  const retired={...first,lifecycleState:'DESTROYED',extensionAlive:false,coreRunning:false,
    dataPlaneAttached:false,tunFd:-1,destroyResult:'SUCCEEDED',connectionStateMirror:'DISCONNECTED'};
  assert.equal(writer.saveExtensionSnapshot(retired,true),true);
  const next={...first,requestId:'next',lifecycleState:'CREATED',coreRunning:false,
    dataPlaneAttached:false,tunFd:-1,connectionStateMirror:'CONNECTING'};
  assert.equal(writer.saveExtensionSnapshot(next,true),false);
  f.bridge.saveUiControlState({...f.bridge.loadUiControlState(),requestId:'next',authorizationGranted:null});
  assert.equal(writer.saveExtensionSnapshot(first,true),false);
  assert.equal(writer.saveExtensionSnapshot(next,true),true);
  for (const stale of [first,retired,{...retired,destroyResult:'FAILED'}]) {
    assert.equal(writer.saveExtensionSnapshot(stale,true),false);
    assert.equal(writer.loadExtensionSnapshot().requestId,'next');
  }
  assert.equal(writer.saveExtensionSnapshot({...first,requestId:'next'},true),true);
});

for (const change of ['stop_timeout','stop_disable','disable','disable_release_error','off_on','offline_cancel']) {
  test('L3 relinquishes its own retry after '+change,async()=>{
    const f=fixture(true,true);
    const gate=Promise.withResolvers();
    f.ext.vpnConnection.destroy=()=>{ f.events.push('release');return gate.promise; };
    const disable=stagedReconnectPreference(f.ext);
    const action=f.recovery.reportFault(7,'test','ERR_TUN_IO_EXITED','synthetic','LEVEL_3_TUN_REBUILD');
    await f.advance(action.delayMs);
    assert.deepEqual(f.events,['release']);
    if(change.startsWith('stop')) {
      f.bridge.saveUiControlState({...f.bridge.loadUiControlState(),generation:8,desiredAction:'STOP',phase:'STOPPING'});
    }
    if(change==='offline_cancel'){
      f.ext.applyCoalescedNetworkDecision('netUnavailable',0,{changeKind:'OFFLINE',networkEpoch:2,
        shouldNotifyCore:true,effectiveAvailable:false,effectiveNetId:0,effectiveBearer:'NONE',physicalIdentityChanged:true});
      await f.advance(46000);
      gate.resolve();
      await drain();
      assert.ok(f.bridge.loadExtensionSnapshot().recoverySummary.pausedRebuildOperationId>0);
    }
    if(change==='stop_timeout') await f.advance(46000);
    else {
      disable();
      if(!change.startsWith('disable')) f.ext.handleRuntimePreferenceUpdate();
      if(change==='off_on') {
        const before=f.ext.bridge.loadRuntimePreferences();
        f.ext.bridge.loadRuntimePreferences=()=>({...before,autoReconnectEnabled:true,prefsRevision:3,updatedAtMs:103});
        f.ext.handleRuntimePreferenceUpdate();
      }
    }
    if (change==='disable_release_error') gate.reject({code:88,message:'synthetic'});
    else gate.resolve();
    await drain();
    await f.advance(61000);
    assert.deepEqual(f.events,['release']);
    assert.deepEqual(f.coreCalls,['stop']);
    assert.equal(f.jobs.size,0);
    const snap=f.bridge.loadExtensionSnapshot();
    if(change.startsWith('stop')) {
      assert.equal(f.telemetry.publications.some(e=>e.code===5),false);
    } else {
      assert.equal(snap.connectionStateMirror,'FAILED');
      assert.equal(snap.rebuildMarker,undefined);
      assert.equal(snap.recoverySummary?.pausedRebuildOperationId,undefined);
      assert.equal(snap.appliedAutoReconnectEnabled,change==='off_on');
      if(change==='disable_release_error') {
        assert.equal(snap.destroyResult,'FAILED');
        assert.equal(snap.coreErrorCode,'ERR_VPN_DESTROY_FAILED');
      }
    }
  });
}

test('a delayed NO_VPN must not be shared after the extension owner changes', async () => {
  const f = fixture();
  const svc = f.ctrl.probeService;
  const first = Promise.withResolvers();
  let checks = 0;
  svc.checkSystemVpnActive = async () => ++checks === 1 ? first.promise : 'VPN_STILL_ACTIVE';
  f.bridge.saveUiControlState({ ...f.bridge.loadUiControlState(), requestId: 'next', phase: 'REQUESTING_AUTH',
    connectionStateMirror: 'CONNECTING', authorizationGranted: null });
  const stale = svc.refreshSnapshotWithSystemCheck();
  f.bridge.saveExtensionSnapshot({ ...f.bridge.loadExtensionSnapshot(), requestId: 'next' }, true);
  const fresh = svc.refreshSnapshotWithSystemCheck();
  first.resolve('NO_VPN');
  await Promise.all([stale, fresh]);
  assert.equal(checks, 2);
  assert.equal(svc.readSnapshot().connectionStateMirror, 'CONNECTED');
  assert.equal(f.bridge.loadUiControlState().desiredAction, 'START');
});
