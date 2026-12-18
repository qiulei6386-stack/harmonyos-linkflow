// LinkFlow 4904a19 • Node 24. Run from a trusted LinkFlow repository root.
// Offline only. Only synthetic clocks, counters, user confirmations and platform handles are used.
// Reads the local ArkTS sources in memory. No network, phone, native code or file writes.
// Default output is JSON. --check also returns nonzero if any safety expectation fails.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';

const read = path => readFileSync('app/entry/src/main/ets/' + path + '.ets', 'utf8');
const moduleBody = path => read(path)
  .replace(/^import[^\n]*;\s*$/gm, '')
  .replace(/^export /gm, '');
function methods(path, names) {
  const source = read(path);
  return names.map(name => {
    const start = source.search(new RegExp('^  (?:private|public) (?:static )?(?:async )?' + name + '\\(', 'm'));
    const end = source.indexOf('\n  }', start);
    assert.ok(start >= 0 && end > start, 'ArkTS method not found: ' + name);
    return source.slice(start, end + 4);
  }).join('\n');
}

// Use original method bodies. ArkTS imports, platform, UI display and logging are modeled below.
const code = [
  moduleBody('core/RetryScheduler'),
  moduleBody('core/GradedRecoveryExecutor'),
  moduleBody('core/ReconnectPolicy'),
  'class ConnectionDiagnostics {',
  methods('core/ConnectionDiagnostics', ['evaluateExternalAppVerification']),
  '}',
  'class VpnStateReconciler {',
  methods('common/VpnStateReconciler', ['reconcile']),
  '}',
  'class Ext {',
  methods('vpn/LinkFlowVpnExtensionAbility', [
    'ensureRecoveryExecutor', 'rebuildTunnelForRecovery', 'initializeProbeTunnel',
    'destroyAbandonedConnection', 'capturePostRecoveryBaseline', 'captureAndPersistCoreMetrics',
    'handleUiRuntimeCommand', 'buildBaseSnapshot', 'buildDestroyedSnapshot',
    'buildRecoverySummary', 'saveExtensionSnapshot', 'applyCoalescedNetworkDecision'
  ]),
  '}',
  'class Ui {',
  methods('core/ConnectionController', [
    'beginExternalAppVerificationBaseline', 'recordExternalAppVerification', 'sendRuntimeCommand',
    'reconcileIntoStateMachine', 'scheduleBoundedRetry', 'executeAutoRecovery'
  ]),
  '}',
  '({Ext, Ui, RetryScheduler, ReconnectPolicy, VpnStateReconciler})'
].join('\n');
const model = new vm.Script(stripTypeScriptTypes(code, {mode: 'transform'}), {filename:'linkflow-fixture.js'});

const noop = () => {};
const flush = () => new Promise(resolve => setImmediate(resolve));
const labels = new Proxy({}, {get: (_, key) => String(key)});
const L1 = 'LEVEL_1_OUTBOUND_RESET';
const L3 = 'LEVEL_3_TUN_REBUILD';
function lab({uiGen = 1, extGen = 1, slow = ''} = {}) {
  let now = 1_000_000;
  let seq = 0, uiRetries = 0, uiPrecleans = 0, nativeStarts = 0, nativeStops = 0, abandoned = 0;
  const jobs = new Map();
  const schedule = (fn, ms) => {
    jobs.set(++seq, {at: now + ms, fn});
    return seq;
  };
  function step(ms) {
    const end = now + ms;
    for (;;) {
      const due = [...jobs].filter(([, job]) => job.at <= end).sort((a,b) => a[1].at - b[1].at);
      if (!due.length) break;
      const [key, job] = due[0];
      jobs.delete(key);
      now = job.at;
      job.fn();
    }
    now = end;
  }
  // No asynchronous OS state changes occur until the controlling test releases the pending operation.
  const gate = Promise.withResolvers();
  const oldHandle = {destroy: async () => { if (slow === 'destroy') await gate.promise; }};
  const newHandle = {
    protectProcessNet: async () => {},
    create: async () => { if (slow === 'create') await gate.promise; return 18; },
    destroy: async () => { abandoned++; }
  };
  let metrics = {
    sessionId: 1, running: true, tunChannelAlive: true, tunRxBytes: 0, tunTxBytes: 0,
    tunRxPackets: 0, tunTxPackets: 0, protectSuccess: 0, protectFailure: 0
  };
  const ctx = {
    setTimeout: schedule, clearTimeout: n => jobs.delete(n), Date: {now: () => now},
    ExtensionLifecycleState: labels, ConnectionState: labels, Stage1ProbePhase: labels,
    VpnDestroyResult: labels, DesiredVpnAction: labels,
    VPN_EVENT_CODE_ERROR: 'error', VPN_EVENT_CODE_RECOVERY: 'recovery',
    VPN_EVENT_CODE_RUNNING: 'running', VPN_EVENT_CODE_CORE_READY: 'ready',
    Sanitizer: {redactText: s => s}, createIdleVpnSnapshot: () => ({}),
    vpnExtension: {createVpnConnection: () => newHandle},
    VpnConfigRules: {buildProbeDescriptor: () => ({
      valid: true, trustedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [], mtu: 1400, routes: [], dnsAddresses: []
    })},
    ProfileConfigManager: {validateMtuAlignment: () => ({valid: true})},
    NativeCoreAdapter: {
      stopCore: () => { nativeStops++; metrics.running = false; },
      startCore: () => {
        nativeStarts++;
        metrics = {...metrics, sessionId: metrics.sessionId + 1, running: true};
        return {ok: true, running: true, sessionId: metrics.sessionId};
      },
      notifyNetworkChange: () => ({ok: true}),
      getCoreMetrics: () => ({...metrics})
    }
  };
  const {Ext, Ui, RetryScheduler, ReconnectPolicy, VpnStateReconciler} = model.runInNewContext(ctx);
  let snap, cmd;
  const bridge = {
    loadSingBoxConfig: () => '{}',
    loadExtensionSnapshot: () => structuredClone(snap),
    saveExtensionSnapshot: s => { snap = structuredClone(s); },
    saveUiRuntimeCommand: c => { cmd = structuredClone(c); },
    loadUiRuntimeCommand: () => structuredClone(cmd), flushPendingEvents: noop
  };
  const ext = Object.assign(new Ext(), {
    bridge, activeGeneration: extGen, activeRequestId: 'test', activeWant: {},
    activeRequest: {enableSingBoxCore: true, isDryRunOnly: false, isDefaultRoute: false},
    vpnConnection: oldHandle, coreRunning: true, currentTunFd: 17, coreEnabledForSession: true,
    recoveryExecutor: null, isPhysicalNetAvailable: true, destroying: false, rebuildingTunnel: false,
    lastHandledCmdSeq: 0, recordEvent: noop, publishStateEvent: noop, reevaluateExtensionPowerPolicy: noop,
    netCoalescer: {getStats: () => ({activePhysicalNetId: 1})}, context: {},
    explainVpnError: () => { throw Error('Unexpected exception in simulated platform'); }
  });
  ext.ensureRecoveryExecutor();
  const exec = ext.recoveryExecutor;
  exec.startSession(extGen, true, metrics.sessionId);
  const sync = () => ext.captureAndPersistCoreMetrics('test');
  sync();
  const ui = Object.assign(new Ui(), {
    probeService: {getBridge: () => bridge}, cmdSeq: 0, activeCtrlGeneration: uiGen,
    ingestExtensionMetrics: noop, telemetry: {recordMarker: noop, recordEndToEndLatency: noop,
      recordReconnectAttempt: noop, recordDisconnect: noop},
    pushNotificationUpdate: async () => {}, connectWatchdog: {cancel: noop}, disposed: false,
    stateMachine: {enterRetrying: noop, enterFailed: noop}, reconnectPolicy: new ReconnectPolicy(),
    // Controller still has a user-requested session and enough state to schedule a restart.
    // Leave its real executeAutoRecovery guards in place, count calls at the platform boundary.
    retryScheduler: new RetryScheduler(), activeStage2Mode: true,
    lastProfile: {}, lastDnsPolicy: {}, lastTunConfig: {}, enqueueOp: fn => fn(),
    stopSessionInternal: async () => { uiPrecleans++; },
    startStage2SessionInternal: async () => { uiRetries++; }
  });
  ui.retryScheduler.resetForGeneration(uiGen);
  ui.reconnectPolicy.onUserStartRequested();
  function handoff(online) {
    ext.applyCoalescedNetworkDecision('test', 1, {
      changeKind: online ? 'RESTORED' : 'OFFLINE', effectiveAvailable: online,
      shouldNotifyCore: true, effectiveNetId: 1, coreNetPayload: 'TEST'
    });
  }
  async function fault(tier) {
    const outcome = exec.reportFault(extGen, 'first', 'ERR_TUN_IO_EXITED', 'test', tier);
    assert.ok(outcome.scheduled);
    step(outcome.delayMs);
    await flush();
  }
  // The UI sends SYNC_METRICS asynchronously. For these tests we always supply a fresh snapshot
  // before the UI read. The issue under test is the time range of the delta, not file write speed.
  function baseline() { sync(); return ui.beginExternalAppVerificationBaseline(); }
  async function confirm() {
    sync();
    const res = await ui.recordExternalAppVerification(0, true, 'test');
    const sent = cmd.action === 'CONFIRM_BUSINESS_RECOVERY';
    if (sent) ext.handleUiRuntimeCommand();
    return {uiStatus: res.status, commandSent: sent, confirmed: !exec.getStats().hasActiveFault,
      rejected: exec.getStats().rejectedConfirmCount, finalStage: exec.getStats().episodeStage};
  }
  return {
    exec, step, fault, baseline, confirm, sync, handoff, ext,
    get uiPrecleans() { return uiPrecleans; },
    get snapshot() { return snap; }, get now() { return now; },
    get results() { return {nativeStarts, nativeStops, abandoned, uiRetries, snapshot: snap.lifecycleState,
      coreRunning: ext.coreRunning, executor: exec.getStats().episodeStage,
      staleCallbacksIgnored: exec.getStats().staleCallbackIgnoredCount}; },
    traffic(protect = false) {
      metrics.tunRxBytes += 512; metrics.tunTxBytes += 256;
      metrics.tunRxPackets += 3; metrics.tunTxPackets += 3;
      // A warm connection may transfer traffic without opening another socket.
      if (protect) metrics.protectSuccess++;
    },
    finish: async () => { gate.resolve(); await flush(); },
    reconcile() {
      const state = VpnStateReconciler.reconcile({
        generation: extGen, desiredAction: 'START', authorizationGranted: true, requestId: 'test',
        updatedAtMs: 1_000_000, phase: 'REQUESTING_AUTH', lastErrorCode: 0
      }, snap, 'UNKNOWN');
      ui.reconcileIntoStateMachine(state, snap);
      return {errorCode: state.lastErrorCode, controllerPending: ui.retryScheduler.hasPending()};
    }
  };
}

const cases = {};
function record(name, details, pass) { cases[name] = {pass, ...details}; }
{
  const h = lab();
  await h.fault(L1);
  for (let i = 0; i < 10; i++) {
    h.handoff(false); h.step(1000); h.handoff(true); h.step(1000);
  }
  const before = h.exec.getStats();
  h.traffic(true);
  h.sync();
  record('ten_handoffs_then_auto_confirm', {
    calls: [before.outboundResetCalls,before.coreRestartCalls,before.tunRebuildCalls,before.terminalFailureCalls],
    before: before.episodeStage, after: h.results.executor
  }, before.outboundResetCalls === 1 && before.episodeStage === 'AWAITING_VERIFICATION' && h.results.executor === 'IDLE');
}
{
  const h = lab({slow:'create'});
  await h.fault(L3);
  h.handoff(false); h.step(1000); h.handoff(true); h.step(1000);
  const before = h.results.executor;
  await h.finish();
  const after = h.results.executor;
  h.step(10);
  h.traffic(true);
  h.sync();
  record('l3_handoff_success', {before, after, final: h.results.executor},
    before === 'RECOVERY_IN_FLIGHT' && after === 'AWAITING_VERIFICATION' && h.results.executor === 'IDLE');
}
for (const slow of ['destroy', 'create']) {
  for (const delayMs of [44_999, 45_001]) {
    const h = lab({slow});
    await h.fault(L3);
    h.step(delayMs);
    const before = h.results;
    await h.finish();
    const after = h.results;
    const timedOut = before.executor === 'TERMINAL_FAILURE';
    record('l3_' + slow + '_' + delayMs, {delayMs, before, after},
      timedOut ? !after.coreRunning && after.nativeStarts === 0 && after.snapshot !== 'ACTIVE'
        : after.coreRunning && after.nativeStarts === 1 && after.executor === 'AWAITING_VERIFICATION');
  }
}
{
  const h = lab({slow: 'create'});
  await h.fault(L3);
  h.ext.destroying = true;
  h.exec.onUserManualStop();
  await h.finish();
  record('stop_during_create', h.results, !h.results.coreRunning && h.results.nativeStarts === 0 && h.results.abandoned === 1);
}
{
  // If UI sees the terminal snapshot while online and no newer state arrives, does it retry?
  const h = lab({slow:'create'});
  await h.fault(L3);
  h.step(45_001);
  const rec = h.reconcile();
  h.step(1500);
  await flush();
  record('terminal_observed_by_online_ui', {...rec, precleanCalls: h.uiPrecleans, retryCalls: h.results.uiRetries},
    !rec.controllerPending && h.results.uiRetries === 0);
}
for (const mode of ['fresh', 'old_delta', 'no_traffic', 'different_generation']) {
  const h = lab({uiGen: mode === 'different_generation' ? 2 : 1, extGen: mode === 'different_generation' ? 3 : 1});
  if (mode === 'old_delta') { h.baseline(); h.step(100); h.traffic(); }
  await h.fault(L1);
  const completedAt = h.exec.getStats().lastRecoveryCompletedAtMs;
  const stored = h.snapshot.recoverySummary;
  h.step(50);
  if (mode !== 'old_delta') h.baseline();
  h.step(100);
  if (mode === 'fresh' || mode === 'different_generation') h.traffic();
  const result = await h.confirm();
  const expectConfirmed = mode === 'fresh' || mode === 'different_generation';
  record('external_' + mode, {
    storedStageAtCompletion: stored.episodeStage, storedActionAtCompletion: stored.actionId,
    trafficAfterL1: mode === 'fresh' || mode === 'different_generation',
    submittedAfterMs: h.now - completedAt, ...result
  }, result.confirmed === expectConfirmed);
}
{
  const h = lab();
  await h.fault(L1);
  h.step(10);
  const st = h.exec.getStats();
  const evidence = {
    generation: st.generation, episodeId: st.episodeId, actionId: st.lastCompletedActionId,
    coreSessionId: st.activeCoreSessionId, verifiedAtMs: h.now, coreRunning: true, tunChannelAlive: true,
    networkAvailable: true, freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false
  };
  h.step(100); h.handoff(false); h.step(1000); h.handoff(true); h.step(100);
  const accepted = h.exec.confirmBusinessRecovery(evidence);
  record('confirmation_from_before_handoff', {accepted, final: h.results.executor}, !accepted);
}
const failed = Object.keys(cases).filter(key => !cases[key].pass);
console.log(JSON.stringify({
  base: '4904a19', scope: 'Node simulation of selected ArkTS methods, mocked IPC, UI, timers and native calls. No phone or network.',
  notes: [
    'These are supplemental expectations. The original Round 3 replay is independent.',
    'The 45-second timeout cases fire the executor timer before the pending OS operation resolves.',
    'The UI retry case assumes a live online controller with retry budget, session settings and no intervening event.',
    'External checks model manual positive exit confirmation. A warm socket does not trigger a new protect event.',
    'Different-generation check models independent UI 2 / persisted extension 3 counters for one logical connection. Reconcile the mapping, never suppress stale-command guards.',
    'The last case tests a proposed stricter rule requiring evidence from the current bearer after restoration.'
  ],
  total: Object.keys(cases).length, failed, cases
}, null, 2));
if (process.argv.includes('--check') && failed.length) process.exitCode = 1;
