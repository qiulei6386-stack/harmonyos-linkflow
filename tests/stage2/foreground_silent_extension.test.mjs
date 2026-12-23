// A killed VPN extension cannot post a terminal event. Exercise the live dashboard
// without a page transition. Time, the platform's VPN result and disk are synthetic.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const root = new URL('../../app/entry/src/main/ets/', import.meta.url);
const read = file => readFileSync(new URL(file + '.ets', root), 'utf8');
const compile = src => stripTypeScriptTypes(src, { mode: 'transform' });
const moduleUrl = source => 'data:text/javascript;base64,' + Buffer.from(source).toString('base64');
const models = moduleUrl(compile(read('common/ProbeModels')));
const sanitize = moduleUrl(compile(read('common/Sanitizer')));
const load = file => import(moduleUrl(compile(read(file))
  .replace(/from ['"](?:\.\.\/common|\.)\/ProbeModels['"]/g, 'from "' + models + '"')
  .replace(/from ['"]\.\.?\/(?:common\/)?Sanitizer['"]/g, 'from "' + sanitize + '"')));
const M = await import(models);
const { VpnStateReconciler } = await load('common/VpnStateReconciler');
const { SystemDiagnosticsParser } = await load('common/SystemDiagnosticsParser');
const { ReattachVerificationCoordinator } = await load('core/ReattachVerificationCoordinator');
const { ConnectionStateMachine } = await load('core/ConnectionStateMachine');
const { ReconnectPolicy } = await load('core/ReconnectPolicy');
const { ActiveScopeReceiptTracker } = await load('core/ActiveScopeReceiptTracker');

function controllerClass() {
  const src = read('core/ConnectionController').split('\n');
  const methods = [
    'syncStateFromRuntime', 'maybeRequestMetricsSync', 'beginForegroundReverificationIfStale',
    'armBoundedReattachVerifierIfNeeded', 'performBoundedReattachRecheck', 'handleReattachVerifyTimeout',
    'reconcileIntoStateMachine', 'recordVpnLoss', 'onVisibilityChanged', 'absorbSystemMarkers'
  ].map(name => {
    const i = src.findIndex(line => /^  (private|public) /.test(line) && line.includes(' ' + name + '('));
    const end = src.indexOf('  }', i);
    assert.ok(i >= 0 && end > i, name);
    return src.slice(i, end + 1).join('\n');
  }).join('\n');
  const deps = { ...M, VpnStateReconciler, SystemDiagnosticsParser };
  return Function(...Object.keys(deps), compile('class Controller {\n' + methods + '\n}') + '\nreturn Controller;')(...Object.values(deps));
}
const Controller = controllerClass();

function fixture(t, os = 'NO_VPN') {
  t.mock.timers.enable({ apis: ['Date'], now: 50000000 });
  const now = Date.now();
  const stats = { calls: 0, sends: 0, ends: 0, cleared: 0, kills: 0 };
  const key = { generation: 12, requestId: 'client_fixture' };
  const active = { ...key, updatedAtMs: now, phase: 'TUN_PROBE_ACTIVE', connectionStateMirror: 'CONNECTED' };
  const ui = { ...M.createDefaultUiControlState(), ...active, authorizationGranted: true, desiredAction: 'START' };
  const ext = { ...M.createDefaultExtensionSnapshot(), ...active, lifecycleState: 'ACTIVE', coreRunning: true,
    extensionAlive: true, tunFd: 41, dataPlaneAttached: true, appliedTrustedApplications: ['fixture.demo'],
    appliedSplitCount: 1, appliedScopeSummary: 'fixture', appliedScopeFingerprint: 'fixture' };
  let check = 'VPN_STILL_ACTIVE';
  let command = null;
  const events = [];
  const bridge = {
    loadUiControlState: () => ui, loadExtensionSnapshot: () => ({ ...ext }),
    loadUiRuntimeCommand: () => command, getIoStats: () => null,
    clearRuntimeSingBoxConfig() { stats.cleared++; }
  };
  const service = {
    getBridge: () => bridge, readEvents: () => events,
    readSnapshot: () => VpnStateReconciler.reconcile(ui, ext, check),
    invalidateOsVpnCheckCache() { check = 'UNAVAILABLE'; },
    async refreshSnapshotWithSystemCheck() {
      stats.calls++;
      check = os;
      return this.readSnapshot();
    }
  };
  const sm = new ConnectionStateMachine();
  const gen = sm.beginConnecting(key.requestId, 'start', now);
  assert.ok(sm.confirmConnected(gen, 41, true, true, 'test', now));
  const policy = new ReconnectPolicy(5, 1500, 60000);
  policy.onUserStartRequested();
  policy.onConnectedSucceeded();
  const noop = () => {};
  const c = Object.assign(new Controller(), {
    probeService: service, stateMachine: sm, activeCtrlGeneration: gen,
    activeExtensionGeneration: key.generation, activeRequestId: key.requestId, sessionStartedAtMs: now,
    activeStage2Mode: true, sessionEstablishedInCurrentCtrlGen: true, manuallyStoppedOrRevoked: false,
    uiVisible: true, isScreenActive: true, allowBackgroundRun: true, lastSyncCmdMs: now,
    reattachVerificationPending: false, lastPowerDecision: { metricsSyncIntervalMs: 6000 },
    reattachVerifier: new ReattachVerificationCoordinator(), onStatePushHook: null, reconnectPolicy: policy,
    activeScopeTracker: new ActiveScopeReceiptTracker(), seenSysEventIds: new Set(),
    telemetry: { updateIoStats: noop, recordMarker: noop, recordAppKilled() { stats.kills++; } },
    trafficHistoryStore: { endActiveSession() { stats.ends++; } },
    retryScheduler: { cancel: noop }, connectWatchdog: { cancel: noop }, uiInstanceId: 'ui1',
    ingestExtensionMetrics: noop, evaluateAndNotifyPowerPolicy: noop, rearmExtensionCommonEvent: noop,
    pushNotificationUpdate: noop,
    sendRuntimeCommand(action) {
      assert.equal(action, 'SYNC_METRICS');
      command = { action, generation: 12, seq: ++stats.sends, updatedAtMs: Date.now(), uiInstanceId: 'ui1' };
      return true;
    }
  });
  t.after(() => c.reattachVerifier.dispose());
  const tick = ms => { t.mock.timers.tick(ms); return c.syncStateFromRuntime(); };
  assert.equal(tick(0).state, 'CONNECTED');
  assert.ok(c.activeScopeTracker.getReceipt().active);
  return { c, tick, ui, ext, stats, events };
}

// Replay the two observed lifetimes and *delivery* delays. The real failures
// happened with the screen off. Also model a dashboard left open throughout.
const traces = [[1232, 3751243], [146, 25788946]];
for (const [run, delay] of traces) {
  test('sleep for delayed VPN reclaim after ' + run + 's: no polling or blind relaunch', async t => {
    const { c, tick, ext, stats, events } = fixture(t);
    c.onVisibilityChanged(false, null);
    t.mock.timers.tick(run * 1000);
    ext.updatedAtMs = Date.now();
    t.mock.timers.tick(delay);
    assert.equal(stats.calls, 0);
    assert.equal(stats.sends, 0);
    assert.equal(c.reattachVerifier.hasArmedTimer(), false);
    events.push({ id: 'wake', source: 'system', occurredAtMs: ext.updatedAtMs,
      receivedAtMs: Date.now(), message: 'APP_KILLED processRole=vpn reason=LowMemoryKill' });
    c.onVisibilityChanged(true, null);
    c.beginForegroundReverificationIfStale();
    tick(0);
    assert.equal(stats.kills, 1);
    assert.equal(stats.ends, 0, 'the delayed event alone does not determine liveness');
    await c.reattachVerifier.triggerImmediateRecheck();
    assert.equal(c.stateMachine.getState(), 'DISCONNECTED');
    assert.equal(stats.ends, 1);
    assert.equal(stats.calls, 1);
    assert.equal(c.reattachVerifier.hasArmedTimer(), false);
    assert.equal(c.reconnectPolicy.isUserDesiringConnected(), false);
  });

  test('foreground cannot trust orphaned ACTIVE after ' + run + 's, event delayed ' + delay + 'ms', async t => {
    const { c, tick, ext, stats, events } = fixture(t);
    t.mock.timers.tick(run * 1000);
    ext.updatedAtMs = Date.now();
    for (let i = 0; i < 5; i++) tick(6000);
    assert.equal(c.reattachVerifier.isPending(), true);
    assert.equal(c.activeScopeTracker.getReceipt().active, false);
    for (let i = 0; i < 4; i++) tick(100);
    assert.equal(stats.sends, 5);
    await c.reattachVerifier.triggerImmediateRecheck();
    assert.equal(c.stateMachine.getState(), 'DISCONNECTED');
    assert.equal(c.reconnectPolicy.isUserDesiringConnected(), false);
    assert.equal(stats.calls, 1);
    assert.equal(stats.ends, 1);
    events.push({ id: 'delayed', source: 'system', occurredAtMs: ext.updatedAtMs,
      receivedAtMs: ext.updatedAtMs + delay, message: 'APP_KILLED processRole=vpn reason=LowMemoryKill' });
    assert.equal(tick(delay - (Date.now() - ext.updatedAtMs)).state, 'DISCONNECTED');
    assert.equal(stats.kills, 1);
    assert.equal(stats.sends, 6);
    assert.equal(stats.ends, 1);
  });
}

test('a fresh same-owner response and OS confirmation restore the receipt without a rebuild', async t => {
  const { c, tick, ext, stats } = fixture(t, 'VPN_STILL_ACTIVE');
  tick(6000);
  tick(24000);
  assert.equal(c.reattachVerifier.isPending(), true);
  ext.updatedAtMs = Date.now();
  await c.reattachVerifier.triggerImmediateRecheck();
  assert.equal(c.reattachVerificationPending, false);
  assert.equal(c.activeScopeTracker.getReceipt().active, true);
  assert.equal(stats.cleared, 0);
  assert.equal(stats.ends, 0);
});

test('empty traffic and timely receipts never ask the system for extra checks', t => {
  const { c, tick, ext, stats } = fixture(t);
  for (let i = 0; i < 100; i++) {
    tick(6000);
    ext.updatedAtMs = Date.now();
  }
  assert.equal(c.reattachVerifier.isPending(), false);
  assert.equal(stats.calls, 0);
  assert.equal(stats.sends, 100);
});

test('no checks on static time alone, paused sync policy, background or screen off', t => {
  const { c, tick, stats } = fixture(t);
  tick(60000);
  assert.equal(c.reattachVerifier.isPending(), false);
  c.lastPowerDecision.metricsSyncIntervalMs = 0;
  tick(60000);
  c.lastPowerDecision.metricsSyncIntervalMs = 6000;
  c.isScreenActive = false;
  tick(60000);
  c.uiVisible = false;
  c.isScreenActive = true;
  tick(60000);
  assert.equal(c.reattachVerifier.isPending(), false);
  assert.equal(stats.sends, 1);
  assert.equal(stats.calls, 0);
});


test('a fresh command from a different UI is not evidence of a missing response', t => {
  const { c, tick, stats } = fixture(t);
  tick(6000);
  c.uiInstanceId = 'next_ui';
  tick(24000);
  assert.equal(c.reattachVerifier.isPending(), false);
  assert.equal(stats.calls, 0);
});

test('no extra ownership check during a TUN rebuild, manual stop or authority loss', t => {
  const { c, tick, ext, stats } = fixture(t);
  tick(6000);
  ext.rebuildMarker = { operationId: 1, generation: ext.generation, startedAtMs: Date.now(),
    deadlineAtMs: Date.now() + 45000 };
  tick(24000);
  assert.equal(c.reattachVerifier.isPending(), false);
  delete ext.rebuildMarker;
  c.manuallyStoppedOrRevoked = true;
  tick(6000);
  assert.equal(c.reattachVerifier.isPending(), false);
  assert.equal(stats.calls, 0);
});

test('late notification from the previous generation cannot invalidate a live connection', t => {
  const { c, tick, events, stats } = fixture(t);
  events.push({ id: 'late', source: 'system', occurredAtMs: Date.now() - traces[1][1],
    receivedAtMs: Date.now(), message: 'APP_KILLED processRole=vpn reason=LowMemoryKill' });
  assert.equal(tick(10).state, 'CONNECTED');
  assert.equal(c.activeScopeTracker.getReceipt().active, true);
  assert.equal(stats.kills, 1);
  assert.equal(stats.sends, 0);
  assert.equal(stats.calls, 0);
});

test('a snapshot refreshed between the dashboard read and the challenge wins', t => {
  const { c, tick, ext, stats } = fixture(t);
  tick(6000);
  t.mock.timers.tick(24000);
  const stale = { ...ext };
  ext.updatedAtMs = Date.now();
  c.maybeRequestMetricsSync(Date.now(), stale);
  assert.equal(c.reattachVerifier.isPending(), false);
  assert.equal(stats.calls, 0);
});
