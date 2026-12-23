// Comprehensive regression suite for 2026-12-19 P0 State Fixes, P1 Smart Split-Tunnel, & P2 Power Guards:
// - P0 #1: Forward/reverse OS vs same-session heartbeat race, foreground cache invalidation, concurrent OS dedup,
//          incomplete OS/permission query (UNAVAILABLE, never fake NO_VPN or CONNECTED), idle SYNC_METRICS forceWrite,
//          bounded ReattachVerificationCoordinator backoff & timeout with safe disconnect + re-verify, other-VPN safety.
// - P0 #2: Separate coverage for normal stop (immediate & delayed), system revocation (no false SERVICE_RECLAIMED),
//          force-stop + cold start, same-signature overwrite install, stale TEARDOWN_STARTED/CREATED self-heal,
//          rapid disconnect/reconnect, late stale/same-gen write-back rejection, L3 rebuild protection, idempotent cleanup,
//          and user profile/split-tunnel preservation.
// - P1:    157 presets + auto-discovery coexistence, 出境易/卓易通 single & multi-select, Huawei Browser, QQ, WeChat,
//          per-app dedicated nodes, smart vs global_proxy switch, 1-click revert, cold restart, LAN/DNS/IPv6/process
//          boundaries, separate install/applied/traffic badges, and zero forbidden normal-page jargon.
// - P2:    Background & screen-off immediate timer stop (zero background UI polling).
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProbeModels;
let EventLogBufferMod;
let VpnStateReconcilerMod;
let ActiveScopeReceiptTrackerMod;
let ConnectionStateMachineMod;
let ReconnectPolicyMod;
let TelemetryMetricsMod;
let TrafficRateTrackerMod;
let ReattachVerificationCoordinatorMod;
let StopVerificationCoordinatorMod;
let HomeConnectionUiPolicyMod;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let ProfileConfigManagerMod;

function transpileRelFile(relPath, targetRoot) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const raw = fs.readFileSync(srcPath, 'utf8');
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outRel = relPath.replace(/\.ets$/, '.mjs');
  const outPath = path.join(targetRoot, outRel);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

function extractMethods(relPath, names, scopeBindings) {
  const lines = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8').split('\n');
  const body = names.map((name) => {
    const start = lines.findIndex((s) => /^  (public|private) (async )?/.test(s) && s.includes(' ' + name + '('));
    const end = lines.indexOf('  }', start + 1);
    assert.ok(start >= 0 && end > start, `Method not found: ${relPath}/${name}`);
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
  const js = stripTypeScriptTypes('class Extracted {\n' + body + '\n}', { mode: 'transform' });
  return Function(...Object.keys(scopeBindings), '"use strict";\n' + js + '\nreturn Extracted;')(...Object.values(scopeBindings));
}

function createFakeClock(startMs = 5_000_000) {
  let now = startMs;
  let seq = 0;
  const timers = new Map();
  return {
    now: () => now,
    setNow: (t) => { now = t; },
    schedule: (fn, delayMs) => {
      const id = ++seq;
      timers.set(id, { at: now + delayMs, fn });
      return id;
    },
    clear: (id) => { timers.delete(id); },
    activeCount: () => timers.size,
    async advanceBy(ms) {
      const target = now + ms;
      for (;;) {
        const due = [...timers.entries()]
          .filter(([, job]) => job.at <= target)
          .sort((a, b) => a[1].at - b[1].at);
        if (due.length === 0) break;
        const [id, job] = due[0];
        timers.delete(id);
        now = job.at;
        job.fn();
        await new Promise((r) => setImmediate(r));
        await new Promise((r) => setImmediate(r));
      }
      now = target;
    }
  };
}

class MemoryStorage {
  constructor() { this.map = new Map(); }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeTextAtomic(key, content) { this.map.set(key, content); return true; }
  deleteKey(key) { this.map.delete(key); }
}

let ServiceClass;
let ControllerClass;
let ProbeBridgeSaveClass;
let CheckSystemClass;

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-state-fix-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  const elPath = transpileRelFile('common/EventLogBuffer.ets', tmpDir);
  const recPath = transpileRelFile('common/VpnStateReconciler.ets', tmpDir);
  const actPath = transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  const smPath = transpileRelFile('core/ConnectionStateMachine.ets', tmpDir);
  const rpPath = transpileRelFile('core/ReconnectPolicy.ets', tmpDir);
  const tmPath = transpileRelFile('core/TelemetryMetrics.ets', tmpDir);
  const trPath = transpileRelFile('core/TrafficRateTracker.ets', tmpDir);
  const rvPath = transpileRelFile('core/ReattachVerificationCoordinator.ets', tmpDir);
  const svPath = transpileRelFile('core/StopVerificationCoordinator.ets', tmpDir);
  const hpPath = transpileRelFile('core/HomeConnectionUiPolicy.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const stPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const plPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const pcPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(probePath).href);
  EventLogBufferMod = await import(pathToFileURL(elPath).href);
  VpnStateReconcilerMod = await import(pathToFileURL(recPath).href);
  ActiveScopeReceiptTrackerMod = await import(pathToFileURL(actPath).href);
  ConnectionStateMachineMod = await import(pathToFileURL(smPath).href);
  ReconnectPolicyMod = await import(pathToFileURL(rpPath).href);
  TelemetryMetricsMod = await import(pathToFileURL(tmPath).href);
  TrafficRateTrackerMod = await import(pathToFileURL(trPath).href);
  ReattachVerificationCoordinatorMod = await import(pathToFileURL(rvPath).href);
  StopVerificationCoordinatorMod = await import(pathToFileURL(svPath).href);
  HomeConnectionUiPolicyMod = await import(pathToFileURL(hpPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(stPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(plPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(pcPath).href);

  const vpnExtStub = {
    stopVpnExtensionAbilityCalls: [],
    stopVpnExtensionAbility: async (want) => {
      vpnExtStub.stopVpnExtensionAbilityCalls.push(want);
    }
  };
  const serviceBindings = {
    ...ProbeModels,
    VpnStateReconciler: VpnStateReconcilerMod.VpnStateReconciler,
    vpnExtension: vpnExtStub,
    VPN_EXT_ABILITY_NAME: 'LinkFlowVpnExtensionAbility'
  };
  ServiceClass = extractMethods('services/SystemProbeService.ets', [
    'getBridge', 'getLastOsVpnCheck', 'invalidateOsVpnCheckCache', 'retireTimedOutStartCheck', 'readSnapshot',
    'refreshSnapshotWithSystemCheck', 'finalizeExtensionSnapshotAfterOsStop',
    'reconcilePendingStopWithSystemCheck', 'stopVpnProbe', 'safeResetLocalSessionState'
  ], serviceBindings);
  ServiceClass.__vpnExtStub = vpnExtStub;

  ControllerClass = extractMethods('core/ConnectionController.ets', [
    'isReattachVerificationPending', 'isReattachVerificationTimedOut', 'getReattachTimeoutReasonCode',
    'getReattachVerificationNote', 'beginForegroundReverificationIfStale', 'getScopeSyncStatus',
    'syncObservedExtensionGeneration', 'reattachFromRuntimeIfActive', 'triggerManualReverifyNow',
    'invalidateInFlightVerification', 'notifyMetricsWaiters',
    'safeResetUnverifiedSession', 'clearControlledRebuildStop', 'reconcileIntoStateMachine', 'recordVpnLoss', 'reverifyPendingStopNow',
    'syncStateFromRuntime', 'ensureUiInstanceId', 'sendRuntimeCommand', 'onVisibilityChanged', 'onPowerSampled',
    'stopSessionInternal', 'handleStopVerifyOutcome',
    'armBoundedReattachVerifierIfNeeded', 'performBoundedReattachRecheck', 'handleReattachVerifyTimeout',
    'ingestExtensionMetrics'
  ], { ...ProbeModels, VpnStateReconciler: VpnStateReconcilerMod.VpnStateReconciler });

  ProbeBridgeSaveClass = extractMethods('common/ProbeBridge.ets', [
    'saveExtensionSnapshot'
  ], {
    ...ProbeModels,
    EventLogBuffer: EventLogBufferMod.EventLogBuffer,
    hilog: { warn: () => {}, info: () => {} },
    LOG_DOMAIN: 0xD001,
    LOG_TAG: 'TestBridge'
  });
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function createIntegratedHarness({
  ageMs = 600000,
  generation = 12,
  requestId = 'client_droitong_live',
  desiredAction = 'START',
  uiPhase = 'REQUESTING_AUTH',
  stopConfirmedBySystem = false,
  extLifecycle = 'ACTIVE',
  extPhase = 'TUN_PROBE_ACTIVE',
  extMirror = 'CONNECTED',
  extAlive = true,
  coreRunning = true,
  dataPlaneAttached = true,
  tunFd = 31,
  destroyResult = 'NONE',
  appliedBundles = ['com.droi.tong'],
  appliedFingerprint = 'fp_droitong_only',
  appliedSummary = '只管卓易通 · 全部用 VPN',
  appliedPolicy = 'global_proxy',
  osCheckFn = async () => 'VPN_STILL_ACTIVE',
  inL3Rebuild = false,
  reattachBackoffMs = [1500, 3000, 5000],
  reattachTimeoutMs = 12000
} = {}) {
  const clock = createFakeClock();
  const baseTs = Date.now() - ageMs;
  const noop = () => {};

  let ui = {
    ...ProbeModels.createDefaultUiControlState(),
    generation,
    requestId,
    updatedAtMs: baseTs,
    activeSplitMode: 'ALLOW_LIST',
    desiredAction,
    phase: uiPhase,
    connectionStateMirror: desiredAction === 'STOP' ? 'DISCONNECTING' : (desiredAction === 'START' ? 'CONNECTING' : 'DISCONNECTED'),
    authorizationGranted: true,
    stopConfirmedBySystem
  };

  let ext = {
    ...ProbeModels.createDefaultExtensionSnapshot(),
    generation,
    requestId,
    updatedAtMs: baseTs,
    activeSplitMode: 'ALLOW_LIST',
    lifecycleState: extLifecycle,
    phase: extPhase,
    connectionStateMirror: extMirror,
    extensionAlive: extAlive,
    coreRunning,
    dataPlaneAttached,
    tunFd,
    previousTunFd: -1,
    appliedSplitCount: appliedBundles.length,
    appliedTrustedApplications: appliedBundles.slice(),
    appliedRoutingPolicy: appliedPolicy,
    appliedScopeFingerprint: appliedFingerprint,
    appliedScopeSummary: appliedSummary,
    destroyResult,
    coreMetrics: coreRunning ? {
      sessionId: 77,
      running: true,
      tunChannelAlive: true,
      uptimeMs: 185000,
      tunInterface: 'linkflow-fd',
      tunRxBytes: 500000,
      tunTxBytes: 120000,
      tunRxPackets: 300,
      tunTxPackets: 200,
      tunRxErrors: 0,
      tunTxErrors: 0,
      tunRxDrops: 0,
      tunTxDrops: 0,
      activeConnections: 2,
      startCount: 1,
      startFailureCount: 0,
      stopCount: 0,
      protectSuccess: 40,
      protectFailure: 0,
      heapAllocBytes: 8000000,
      heapSysBytes: 16000000,
      numGoroutine: 16,
      numGc: 4,
      memLimitMb: 32,
      openFdCount: 44,
      sampledAtMs: baseTs
    } : undefined,
    recoverySummary: inL3Rebuild ? {
      episodeId: 1,
      pendingRebuildOpId: 9,
      episodeStage: 'RECOVERY_IN_FLIGHT',
      hasActiveFault: true,
      l1Calls: 2, l2Calls: 2, l3Calls: 1, l4Calls: 0,
      episodesRecovered: 0, rateLimitedCount: 0,
      lastTriggerReason: 'test_l3', lastFailureReason: ''
    } : undefined
  };

  let savedCmd = null;
  let configCleared = 0;
  let notifCancelled = 0;
  let notifUpdates = 0;
  let historyEnds = 0;
  let pushHooks = 0;
  let osCalls = 0;
  const events = [];

  const bridge = {
    loadUiControlState: () => ui,
    saveUiControlState: (next) => { ui = { ...next }; return true; },
    loadExtensionSnapshot: () => ext,
    saveExtensionSnapshot: (next) => { ext = { ...next }; return true; },
    clearRuntimeSingBoxConfig: () => { configCleared++; },
    loadUiRuntimeCommand: () => savedCmd,
    saveUiRuntimeCommand: (c) => { savedCmd = { ...c }; return true; },
    getIoStats: () => null,
    loadReconciledSnapshot: (osCheck) => VpnStateReconcilerMod.VpnStateReconciler.reconcile(ui, ext, osCheck)
  };

  const service = Object.assign(new ServiceClass(), {
    bridge,
    selfBundleName: 'com.linkflow.harmonyos.probe',
    sessionGeneration: generation,
    lastOsVpnCheck: 'UNAVAILABLE',
    lastOsVpnCheckGen: 0,
    inFlightOsCheckKey: '',
    inFlightOsCheckPromise: null,
    appendUiEvent: (_cat, _lvl, _code, msg) => { events.push(msg); },
    checkSystemVpnActive: async () => {
      osCalls++;
      return osCheckFn(osCalls);
    }
  });

  const telemetry = new TelemetryMetricsMod.TelemetryMetrics();
  const rateTracker = new TrafficRateTrackerMod.TrafficRateTracker();
  const reattachVerifier = new ReattachVerificationCoordinatorMod.ReattachVerificationCoordinator(
    reattachBackoffMs,
    reattachTimeoutMs,
    clock.now,
    clock.schedule,
    clock.clear
  );
  const stopVerifier = new StopVerificationCoordinatorMod.StopVerificationCoordinator(
    [250, 500, 1000],
    4000,
    clock.now,
    clock.schedule,
    clock.clear
  );

  const controller = Object.assign(new ControllerClass(), {
    probeService: service,
    stateMachine: new ConnectionStateMachineMod.ConnectionStateMachine(),
    activeScopeTracker: new ActiveScopeReceiptTrackerMod.ActiveScopeReceiptTracker(),
    reconnectPolicy: new ReconnectPolicyMod.ReconnectPolicy(5, 1500, 60000),
    telemetry,
    rateTracker,
    reattachVerifier,
    stopVerifier,
    trafficHistoryStore: {
      endActiveSession: () => { historyEnds++; },
      recordRealTrafficDelta: noop
    },
    activeExtensionGeneration: 0,
    activeStage2Mode: false,
    lastFormalMode: true,
    lastDryRun: false,
    allowBackgroundRun: true,
    lowPowerModeEnabled: true,
    disposed: false,
    activeCtrlGeneration: 0,
    recoveryInProgress: false,
    outageStartedMs: 0,
    activeRequestId: '',
    pendingStopReason: '',
    cmdSeq: 0,
    uiInstanceId: '',
    reattachVerificationPending: false,
    reattachVerificationTimedOut: false,
    reattachTimeoutReasonCode: '',
    reattachBaselineExtUpdatedAtMs: 0,
    reattachVerificationNote: '',
    lastSyncCmdMs: 0,
    lastConsumedMetricsMs: 0,
    lastConsumedCoreSessionId: 0,
    lastCounterEpochChanged: false,
    hasConsumedCoreMetrics: false,
    prevTunRxBytes: 0,
    prevTunTxBytes: 0,
    externalVerifyBaseline: null,
    uiVisible: true,
    isScreenActive: true,
    lastThermalLevel: 0,
    hostAppState: 'FOREGROUND',
    hostTransitionMs: Date.now(),
    connectWatchdog: { cancel: noop, dispose: noop },
    retryScheduler: { clearProcessedErrors: noop, cancel: noop, dispose: noop, markErrorProcessed: () => true },
    notificationService: {
      cancelCard: async () => { notifCancelled++; },
      updateCard: async () => { notifUpdates++; }
    },
    pushNotificationUpdate: async () => { notifUpdates++; },
    rearmExtensionCommonEvent: noop,
    evaluateAndNotifyPowerPolicy: () => ({}),
    absorbSystemMarkers: noop,
    onStatePushHook: () => { pushHooks++; },
    enqueueOp: (fn) => fn(),
    maybeRequestMetricsSync() {
      this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true, undefined, undefined, this.uiVisible);
    }
  });

  return {
    clock,
    service,
    controller,
    telemetry,
    rateTracker,
    reattachVerifier,
    stopVerifier,
    getUi: () => ui,
    getExt: () => ext,
    setUi: (n) => { ui = n; },
    setExt: (n) => { ext = n; },
    getOsCalls: () => osCalls,
    getConfigCleared: () => configCleared,
    getNotifCancelled: () => notifCancelled,
    getHistoryEnds: () => historyEnds,
    getPushHooks: () => pushHooks,
    getSavedCmd: () => savedCmd,
    events
  };
}

describe('P0 #1: Reattach Race, Foreground Re-check, Incomplete OS Query, Idle Heartbeat & Bounded Timeout', () => {
  it('manual recheck bounds the first OS query and coalesces repeated taps without extending the deadline', async () => {
    const gate = Promise.withResolvers();
    const h = createIntegratedHarness({ osCheckFn: () => gate.promise });
    let settled = false;
    const first = h.controller.triggerManualReverifyNow().then(() => { settled = true; });
    await h.clock.advanceBy(11000);
    for (let i = 0; i < 10; ++i) void h.controller.triggerManualReverifyNow();
    await h.clock.advanceBy(1100);
    assert.equal(h.controller.isReattachVerificationPending(), false);
    assert.equal(h.controller.isReattachVerificationTimedOut(), true);
    assert.equal(h.controller.stateMachine.getState(), 'ACTION_REQUIRED');
    assert.equal(h.getOsCalls(), 1);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(settled, true);
    gate.resolve('VPN_STILL_ACTIVE');
    await first;
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(h.controller.stateMachine.getState(), 'ACTION_REQUIRED');
  });

  it('manual retry after deadline uses a fresh OS query even for the same extension, old negative cannot undo it', async () => {
    const gate = Promise.withResolvers();
    const h = createIntegratedHarness({ osCheckFn: call => call === 1 ? gate.promise : 'VPN_STILL_ACTIVE' });
    void h.controller.triggerManualReverifyNow();
    await h.clock.advanceBy(12001);
    const retry = h.controller.triggerManualReverifyNow();
    assert.equal(h.getOsCalls(), 2);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    await retry;
    assert.equal(h.controller.stateMachine.getState(), 'CONNECTED');
    gate.resolve('NO_VPN');
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(h.service.getLastOsVpnCheck(), 'VPN_STILL_ACTIVE');
    assert.equal(h.controller.stateMachine.getState(), 'CONNECTED');
    assert.equal(h.getConfigCleared(), 0);
    assert.equal(h.clock.activeCount(), 0);
  });

  it('manual verification switches to the new session and drops the old deadline and result', async () => {
    const gates = [Promise.withResolvers(), Promise.withResolvers()];
    const h = createIntegratedHarness({ osCheckFn: call => gates[call - 1].promise });
    void h.controller.triggerManualReverifyNow();
    await h.clock.advanceBy(10000);
    const next = { generation: 13, requestId: 'replacement' };
    h.setUi({ ...h.getUi(), ...next });
    h.setExt({ ...h.getExt(), ...next });
    const action = h.controller.triggerManualReverifyNow();
    assert.equal(h.controller.activeExtensionGeneration, 13);
    await h.clock.advanceBy(2200);
    assert.equal(h.controller.isReattachVerificationPending(), true);
    assert.equal(h.controller.isReattachVerificationTimedOut(), false);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    gates[1].resolve('VPN_STILL_ACTIVE');
    await action;
    gates[0].resolve('NO_VPN');
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(h.controller.stateMachine.getState(), 'CONNECTED');
    assert.equal(h.getConfigCleared(), 0);
    assert.equal(h.clock.activeCount(), 0);
  });

  it('a paused manual check releases the waiting UI without background retries or fresh requests', async () => {
    const gate = Promise.withResolvers();
    const h = createIntegratedHarness({ osCheckFn: () => gate.promise });
    let released = false;
    void h.controller.triggerManualReverifyNow().then(() => { released = true; });
    h.controller.uiVisible = false;
    h.reattachVerifier.pauseForBackground();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(released, true);
    await h.controller.triggerManualReverifyNow();
    await h.clock.advanceBy(60000);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(h.getOsCalls(), 1);
    assert.equal(h.controller.isReattachVerificationTimedOut(), false);
    gate.resolve('UNAVAILABLE');
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(h.clock.activeCount(), 0);
  });

  it('an older persisted snapshot cannot steal a newer pending check, even with an identical request id', async () => {
    const gate = Promise.withResolvers();
    const h = createIntegratedHarness({ osCheckFn: () => gate.promise });
    void h.controller.triggerManualReverifyNow();
    const ctrlGen = h.controller.activeCtrlGeneration;
    h.setUi({ ...h.getUi(), generation: 11 });
    h.setExt({ ...h.getExt(), generation: 11 });
    void h.controller.triggerManualReverifyNow();
    assert.equal(h.getOsCalls(), 1);
    assert.equal(h.controller.activeCtrlGeneration, ctrlGen);
    assert.equal(h.controller.activeExtensionGeneration, 12);
    h.reattachVerifier.cancel();
    gate.resolve('UNAVAILABLE');
  });

  it('manual retry retires only the timed-out START check when one side lacks a legacy request id', async () => {
    for (const missing of ['ui', 'ext']) {
      const gate = Promise.withResolvers();
      const h = createIntegratedHarness({ osCheckFn: call => call === 1 ? gate.promise : 'UNAVAILABLE' });
      if (missing === 'ui') h.setUi({ ...h.getUi(), requestId: '' });
      else h.setExt({ ...h.getExt(), requestId: '' });
      void h.controller.triggerManualReverifyNow();
      await h.clock.advanceBy(12001);
      void h.controller.triggerManualReverifyNow();
      assert.equal(h.getOsCalls(), 2, missing);
      h.reattachVerifier.cancel();
      gate.resolve('NO_VPN');
      await new Promise(resolve => setImmediate(resolve));
      assert.equal(h.getConfigCleared(), 0);
    }
  });

  it('1. Foreground return from DroiTong: invalidates stale OS cache, handles reverse-order heartbeat + VPN_STILL_ACTIVE, restores CONNECTED & appliedTrustedApplications', async () => {
    const draft = {
      candidateScopeFingerprint: 'fp_droitong_only',
      mode: 'ALLOW_LIST',
      routingPolicy: 'global_proxy',
      valid: true,
      requiresScopeConfirmation: false,
      summaryText: '只管卓易通 · 全部用 VPN'
    };
    let resolveOs;
    let calls = 0;
    const h = createIntegratedHarness({
      ageMs: 50,
      osCheckFn: () => {
        calls++;
        if (calls === 1) return Promise.resolve('VPN_STILL_ACTIVE');
        return new Promise((resolve) => { resolveOs = resolve; });
      }
    });

    // Establish initial live DroiTong session
    h.controller.reattachFromRuntimeIfActive();
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() }); // live extension answers after the baseline
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.controller.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, true);

    // User spends 10 minutes inside DroiTong -> both snapshot & metrics timestamps age out (>15s)
    const staleTs = Date.now() - 600000;
    h.setExt({
      ...h.getExt(),
      updatedAtMs: staleTs,
      coreMetrics: { ...h.getExt().coreMetrics, sampledAtMs: staleTs }
    });

    // Return to foreground: beginForegroundReverificationIfStale MUST invalidate stale cached VPN_STILL_ACTIVE
    assert.equal(h.controller.beginForegroundReverificationIfStale(), true);
    assert.equal(h.service.getLastOsVpnCheck(), 'UNAVAILABLE', 'Stale OS cache must be invalidated on foreground reverification');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);

    // Launch async OS check; live extension answers SYNC_METRICS BEFORE OS IPC returns!
    const pendingOs = h.service.refreshSnapshotWithSystemCheck();
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    resolveOs('VPN_STILL_ACTIVE');
    await pendingOs;

    assert.equal(h.service.getLastOsVpnCheck(), 'VPN_STILL_ACTIVE', 'Same-session heartbeat must corroborate, not discard VPN_STILL_ACTIVE');
    const afterSync = h.controller.syncStateFromRuntime();
    assert.equal(afterSync.state, 'CONNECTED');
    assert.equal(h.controller.isReattachVerificationPending(), false);
    assert.equal(h.reattachVerifier.isPending(), false, 'Bounded recheck timer must stop once CONNECTED');
    assert.equal(h.clock.activeCount(), 0);
    const scope = h.controller.getScopeSyncStatus(draft, false);
    assert.equal(scope.hasReceipt, true);
    assert.equal(scope.pendingStatusBadgeZh, '已开启分流');
    assert.deepEqual(h.controller.activeScopeTracker.getReceipt().appliedTrustedApplications, ['com.droi.tong']);
  });

  it('2. Raced NO_VPN with same-session heartbeat does NOT wipe live extension; session replacement (different requestId or lifecycle change) ALWAYS discards stale OS result', async () => {
    // Part A: Same-session heartbeat races with NO_VPN -> do NOT wipe disk or poison cache with NO_VPN
    {
      let resolveOs;
      const h = createIntegratedHarness({
        ageMs: 600000,
        osCheckFn: () => new Promise((resolve) => { resolveOs = resolve; })
      });
      const pending = h.service.refreshSnapshotWithSystemCheck();
      h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
      resolveOs('NO_VPN');
      await pending;
      assert.equal(h.getExt().extensionAlive, true, 'Raced NO_VPN against live same-session heartbeat must not wipe extension');
      assert.equal(h.service.getLastOsVpnCheck(), 'UNAVAILABLE', 'Must not cache ambiguous raced NO_VPN');
    }

    // Part B: Different requestId (same gen) -> MUST discard stale VPN_STILL_ACTIVE
    {
      let resolveOs;
      const h = createIntegratedHarness({
        ageMs: 600000,
        requestId: 'req_old',
        osCheckFn: () => new Promise((resolve) => { resolveOs = resolve; })
      });
      const pending = h.service.refreshSnapshotWithSystemCheck();
      h.setExt({ ...h.getExt(), requestId: 'req_new', updatedAtMs: Date.now() });
      resolveOs('VPN_STILL_ACTIVE');
      await pending;
      assert.equal(h.service.getLastOsVpnCheck(), 'UNAVAILABLE', 'Changed requestId is session replacement -> must discard stale OS check');
    }

    // Part C: Lifecycle changed ACTIVE -> DESTROYED mid-check -> MUST discard stale VPN_STILL_ACTIVE
    {
      let resolveOs;
      const h = createIntegratedHarness({
        ageMs: 600000,
        osCheckFn: () => new Promise((resolve) => { resolveOs = resolve; })
      });
      const pending = h.service.refreshSnapshotWithSystemCheck();
      h.setExt({
        ...h.getExt(),
        lifecycleState: 'DESTROYED',
        extensionAlive: false,
        coreRunning: false,
        tunFd: -1,
        updatedAtMs: Date.now()
      });
      resolveOs('VPN_STILL_ACTIVE');
      await pending;
      assert.equal(h.service.getLastOsVpnCheck(), 'UNAVAILABLE', 'Lifecycle change to DESTROYED must discard stale VPN_STILL_ACTIVE');
    }
  });

  it('3. Concurrent refreshSnapshotWithSystemCheck deduplicates same-session OS IPC calls without blocking a newer generation', async () => {
    const resolvers = [];
    const h = createIntegratedHarness({
      generation: 12,
      osCheckFn: () => new Promise((resolve) => { resolvers.push(resolve); })
    });

    // Two overlapping calls for same session (e.g. aboutToAppear + immediate onPageShow) share ONE OS IPC
    const p1 = h.service.refreshSnapshotWithSystemCheck();
    const p2 = h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.getOsCalls(), 1, 'Overlapping same-session OS checks must coalesce to 1 IPC call');

    // Now session bumps to generation 13 -> new OS check runs immediately without waiting for stale gen 12
    h.setUi({ ...h.getUi(), generation: 13, requestId: 'client_gen13' });
    h.setExt({ ...h.getExt(), generation: 13, requestId: 'client_gen13', updatedAtMs: Date.now() });
    const p3 = h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.getOsCalls(), 2, 'Newer generation must run its own fresh OS check');

    // Resolve gen 13 first, then late gen 12 resolves NO_VPN
    resolvers[1]('VPN_STILL_ACTIVE');
    await p3;
    assert.equal(h.service.getLastOsVpnCheck(), 'VPN_STILL_ACTIVE');

    resolvers[0]('NO_VPN');
    await Promise.all([p1, p2]);
    assert.equal(h.service.getLastOsVpnCheck(), 'VPN_STILL_ACTIVE', 'Late gen 12 NO_VPN must never overwrite gen 13 VPN_STILL_ACTIVE');
    assert.equal(h.getExt().generation, 13);
    assert.equal(h.getExt().extensionAlive, true);
  });

  it('4. Incomplete OS capability query (getNetCapabilities throws) returns UNAVAILABLE, never falsely NO_VPN', async () => {
    const src = fs.readFileSync(path.join(ETS_ROOT, 'services', 'SystemProbeService.ets'), 'utf8');
    const start = src.indexOf('  public async checkSystemVpnActive(');
    const end = src.indexOf('\n  }', start);
    const methodCode = src.slice(start, end + 4);
    const js = stripTypeScriptTypes(`class Svc {\n${methodCode}\n}`, { mode: 'transform' });

    const runCheck = async (nets, capFn) => {
      const connMock = {
        NetBearType: { BEARER_VPN: 4, BEARER_WIFI: 1 },
        getAllNets: async () => nets,
        getNetCapabilities: capFn
      };
      const Cls = Function('connection', 'SystemVpnActiveCheck', `"use strict";\n${js}\nreturn Svc;`)(
        connMock,
        ProbeModels.SystemVpnActiveCheck
      );
      const inst = new Cls();
      inst.appendUiEvent = () => {};
      return await inst.checkSystemVpnActive();
    };

    // Permission/IPC failure on net capability lookup -> UNAVAILABLE (NOT NO_VPN!)
    const partialErr = await runCheck([{ netId: 100 }, { netId: 101 }], async (h) => {
      if (h.netId === 100) return { bearerTypes: [1] };
      throw new Error('201 permission denied');
    });
    assert.equal(partialErr, 'UNAVAILABLE');

    // If another handle IS BEARER_VPN, still returns VPN_STILL_ACTIVE immediately
    const vpnFound = await runCheck([{ netId: 100 }, { netId: 101 }], async (h) => {
      if (h.netId === 100) throw new Error('transient');
      return { bearerTypes: [4] };
    });
    assert.equal(vpnFound, 'VPN_STILL_ACTIVE');

    // Clean non-VPN handles -> NO_VPN
    const cleanNoVpn = await runCheck([{ netId: 100 }], async () => ({ bearerTypes: [1] }));
    assert.equal(cleanNoVpn, 'NO_VPN');
  });

  it('5. Idle SYNC_METRICS forceWrite flushes fresh updatedAtMs even when metrics signature is unchanged; non-forced writes still deduplicate', () => {
    const logBuffer = new EventLogBufferMod.EventLogBuffer();
    let persisted = null;
    let diskWrites = 0;

    const bridge = Object.assign(new ProbeBridgeSaveClass(), {
      logBuffer,
      loadExtensionSnapshot: () => persisted || ProbeModels.createDefaultExtensionSnapshot(),
      getExtensionSnapshotPath: () => '/sandbox/ext.json',
      writeAtomicText: (_p, text) => {
        diskWrites++;
        persisted = JSON.parse(text);
        return true;
      }
    });

    const t1 = Date.now() - 120000;
    const idleSnap1 = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 9,
      requestId: 'req_idle',
      lifecycleState: 'ACTIVE',
      phase: 'TUN_PROBE_ACTIVE',
      connectionStateMirror: 'CONNECTED',
      extensionAlive: true,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 28,
      note: 'ui_sync_metrics',
      updatedAtMs: t1
    };
    assert.equal(bridge.saveExtensionSnapshot(idleSnap1, false), true);
    assert.equal(diskWrites, 1);

    // Identical non-forced background snapshot -> skipped to save disk I/O
    const idleSnap2 = { ...idleSnap1, updatedAtMs: t1 + 30000 };
    assert.equal(bridge.saveExtensionSnapshot(idleSnap2, false), true);
    assert.equal(diskWrites, 1, 'Routine identical write should remain deduplicated for low power');

    // Explicit SYNC_METRICS heartbeat (forceWrite = true) -> MUST flush fresh updatedAtMs!
    const t3 = Date.now();
    const idleSnap3 = { ...idleSnap1, updatedAtMs: t3 };
    assert.equal(bridge.saveExtensionSnapshot(idleSnap3, true), true);
    assert.equal(diskWrites, 2, 'Explicit SYNC_METRICS forceWrite must flush updatedAtMs even on zero-byte idle tunnel');
    assert.equal(persisted.updatedAtMs, t3);
  });

  it('6. Bounded reattach recheck recovers on transient UNAVAILABLE, times out cleanly on persistent other-VPN/UNAVAILABLE without infinite spin, and safeReset leaves other VPN & user settings intact', async () => {
    // Part A: Transient UNAVAILABLE -> recovers on 2nd bounded recheck tick -> stops timer immediately
    {
      let tick = 0;
      const h = createIntegratedHarness({
        ageMs: 600000,
        osCheckFn: async () => {
          tick++;
          return tick >= 2 ? 'VPN_STILL_ACTIVE' : 'UNAVAILABLE';
        }
      });
      assert.equal(h.controller.reattachFromRuntimeIfActive().state, 'CONNECTING');
      assert.equal(h.reattachVerifier.isPending(), true);
      assert.equal(h.clock.activeCount(), 1);

      // Tick 1 (1500ms): OS still UNAVAILABLE
      await h.clock.advanceBy(1500);
      assert.equal(h.controller.isReattachVerificationPending(), true);
      assert.equal(h.controller.stateMachine.getState(), 'CONNECTING');

      // Live extension responds before tick 2 (3000ms) -> tick 2 gets VPN_STILL_ACTIVE -> CONNECTED!
      h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
      await h.clock.advanceBy(3000);
      assert.equal(h.controller.stateMachine.getState(), 'CONNECTED');
      assert.equal(h.controller.isReattachVerificationPending(), false);
      assert.equal(h.controller.isReattachVerificationTimedOut(), false);
      assert.equal(h.clock.activeCount(), 0, 'All bounded recheck timers must stop immediately on CONNECTED');
    }

    // Part B: Another VPN app is active (OS returns VPN_STILL_ACTIVE, LinkFlow extension NEVER replies)
    // -> bounded timeout stops spinning -> ACTION_REQUIRED (NEVER CONNECTED!) -> safeReset cleans ONLY LinkFlow!
    {
      ServiceClass.__vpnExtStub.stopVpnExtensionAbilityCalls.length = 0;
      const h = createIntegratedHarness({
        ageMs: 600000,
        osCheckFn: async () => 'VPN_STILL_ACTIVE',
        reattachBackoffMs: [1500, 3000, 5000],
        reattachTimeoutMs: 12000
      });
      assert.equal(h.controller.reattachFromRuntimeIfActive().state, 'CONNECTING');

      // Exhaust all 3 bounded backoff ticks (1500 + 3000 + 5000 = 9500ms)
      await h.clock.advanceBy(10000);
      assert.equal(h.clock.activeCount(), 0, 'Must NOT spin infinitely after bounded recheck timeout');
      assert.equal(h.controller.isReattachVerificationPending(), false);
      assert.equal(h.controller.isReattachVerificationTimedOut(), true);
      assert.equal(h.controller.getReattachTimeoutReasonCode(), 'ERR_REATTACH_OTHER_VPN_OR_NO_REPLY');
      assert.equal(h.controller.stateMachine.getState(), 'ACTION_REQUIRED', 'Timeout must never claim CONNECTED');
      assert.equal(h.controller.activeScopeTracker.getReceipt().active, false);
      assert.equal(h.getNotifCancelled(), 1);

      // Home primary button preserves safe disconnect action on timeout
      const btn = HomeConnectionUiPolicyMod.HomeConnectionUiPolicy.resolvePrimaryButton(
        'ACTION_REQUIRED', 2, true, false, false, false, true
      );
      assert.equal(btn.canTap, true);
      assert.equal(btn.action, 'disconnect');
      assert.match(btn.subtitleText, /安全断开/);

      // User clicks Safe Disconnect: stops ONLY LinkFlow's own bundleName, cleans LinkFlow local state, converges to DISCONNECTED!
      const afterReset = await h.controller.safeResetUnverifiedSession('user_safe_reset_timeout');
      assert.equal(afterReset.state, 'DISCONNECTED');
      assert.equal(h.controller.isReattachVerificationTimedOut(), false);
      assert.equal(h.getExt().lifecycleState, 'DESTROYED');
      assert.equal(h.getExt().extensionAlive, false);
      assert.equal(h.getExt().appliedScopeFingerprint, '');
      assert.deepEqual(h.getExt().appliedTrustedApplications, []);
      assert.equal(h.getUi().desiredAction, 'NONE');
      assert.equal(h.getConfigCleared(), 1);
      assert.equal(h.telemetry.getSnapshot(Date.now()).continuousTunnelUptimeMs, 0);
      assert.equal(ServiceClass.__vpnExtStub.stopVpnExtensionAbilityCalls.length, 1);
      assert.equal(ServiceClass.__vpnExtStub.stopVpnExtensionAbilityCalls[0].bundleName, 'com.linkflow.harmonyos.probe');
    }
  });

  it('7. P2 power guard: background hide and screen-off immediately cancel bounded reattach timers (ZERO background polling)', async () => {
    const h = createIntegratedHarness({
      ageMs: 600000,
      osCheckFn: async () => 'UNAVAILABLE'
    });
    h.controller.reattachFromRuntimeIfActive();
    assert.equal(h.clock.activeCount(), 1, 'Foreground recheck timer armed while visible');

    // UI hides -> timer MUST cancel immediately
    h.controller.onVisibilityChanged(false, null);
    assert.equal(h.clock.activeCount(), 0, 'Background hide must cancel reattach timer immediately');

    // Advance 60 seconds in background -> ZERO OS queries!
    const callsBeforeBg = h.getOsCalls();
    await h.clock.advanceBy(60000);
    assert.equal(h.getOsCalls(), callsBeforeBg, 'Must perform ZERO background OS polling while hidden');

    // Return to foreground -> re-arms cleanly, then screen-off cancels immediately!
    h.controller.onVisibilityChanged(true, { isScreenActive: true, powerMode: 600 });
    assert.equal(h.clock.activeCount(), 1);
    h.controller.onPowerSampled({ isScreenActive: false, powerMode: 600 }, true);
    assert.equal(h.clock.activeCount(), 0, 'Screen-off must cancel reattach timer immediately');
  });
});

describe('P0 #2: Complete Idempotent Stop & Stale State Residue Cleanup Across All Teardown Paths', () => {
  it('8. Normal UI stop (immediate & delayed OS teardown) clears persisted scope/config, receipt, uptime, rate, notification & timers, and allows immediate reconnect', async () => {
    let osStatus = 'VPN_STILL_ACTIVE';
    const h = createIntegratedHarness({
      ageMs: 50,
      osCheckFn: async () => osStatus
    });

    // Establish active verified session
    h.controller.reattachFromRuntimeIfActive();
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() }); // live extension answers after the baseline
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.controller.syncStateFromRuntime().state, 'CONNECTED');
    assert.ok(h.telemetry.getSnapshot(Date.now()).continuousTunnelUptimeMs > 0);
    assert.equal(h.controller.activeScopeTracker.getReceipt().active, true);

    // Trigger normal UI stop while OS teardown is briefly delayed (returns VPN_STILL_ACTIVE first)
    const stoppingSnap = await h.controller.stopSessionInternal('user_manual_stop', true);
    assert.equal(stoppingSnap.state, 'DISCONNECTING');
    assert.equal(h.stopVerifier.isPending(), true);
    assert.equal(h.controller.activeScopeTracker.getReceipt().active, false);

    // Delayed OS teardown completes -> NO_VPN -> bounded verifier settles everything cleanly!
    osStatus = 'NO_VPN';
    await h.clock.advanceBy(300);

    assert.equal(h.controller.stateMachine.getState(), 'DISCONNECTED');
    assert.equal(h.stopVerifier.isPending(), false);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(h.getExt().lifecycleState, 'DESTROYED');
    assert.equal(h.getExt().extensionAlive, false);
    assert.equal(h.getExt().coreRunning, false);
    assert.equal(h.getExt().tunFd, -1);
    assert.equal(h.getExt().appliedScopeFingerprint, '');
    assert.equal(h.getExt().appliedScopeSummary, '');
    assert.deepEqual(h.getExt().appliedTrustedApplications, []);
    assert.equal(h.getUi().phase, 'IDLE');
    assert.equal(h.getUi().connectionStateMirror, 'DISCONNECTED');
    assert.ok(h.getConfigCleared() >= 1);
    assert.ok(h.getNotifCancelled() >= 1);
    assert.equal(h.telemetry.getSnapshot(Date.now()).continuousTunnelUptimeMs, 0, 'Continuous tunnel uptime must reset to 0 after stop');
    assert.equal(h.controller.activeScopeTracker.getReceipt().active, false);
  });

  it('9. System VPN revocation while live clears state cleanly and NEVER misclassifies as SERVICE_RECLAIMED / auto-resurrects', async () => {
    let osStatus = 'VPN_STILL_ACTIVE';
    const h = createIntegratedHarness({
      ageMs: 50,
      osCheckFn: async () => osStatus
    });

    // Establish live session
    h.controller.reattachFromRuntimeIfActive();
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() }); // live extension answers after the baseline
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.controller.syncStateFromRuntime().state, 'CONNECTED');

    // System revokes VPN silently while UI stays open (extension did NOT run normal onDestroy)
    osStatus = 'NO_VPN';
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.getUi().desiredAction, 'NONE');
    assert.equal(h.getExt().lifecycleState, 'DESTROYED');
    assert.equal(h.getExt().destroyResult, 'NONE');

    // syncStateFromRuntime must converge to DISCONNECTED — NOT RETRYING / SERVICE_RECLAIMED!
    const afterRevoke = h.controller.syncStateFromRuntime();
    assert.equal(afterRevoke.state, 'DISCONNECTED', 'System revocation must settle to DISCONNECTED, never auto-resurrect');
    assert.equal(h.controller.reconnectPolicy.isUserDesiringConnected(), false);
    assert.equal(h.telemetry.getSnapshot(Date.now()).continuousTunnelUptimeMs, 0);
    assert.equal(h.controller.activeScopeTracker.getReceipt().active, false);
    assert.equal(h.getNotifCancelled(), 1);
    assert.equal(h.getHistoryEnds(), 1);
  });

  it('10. Force-stop + cold start AND same-signature overwrite install self-heal stale ACTIVE, TEARDOWN_STARTED, and abandoned CREATED snapshots idempotently without fabricating destroy()', async () => {
    // Case A: Same-signature overwrite install with stale ACTIVE/CONNECTED snapshot on disk (10 min old)
    {
      const h = createIntegratedHarness({
        ageMs: 600000,
        desiredAction: 'START',
        extLifecycle: 'ACTIVE',
        extPhase: 'TUN_PROBE_ACTIVE',
        extMirror: 'CONNECTED',
        extAlive: true,
        coreRunning: true,
        tunFd: 37,
        osCheckFn: async () => 'NO_VPN'
      });

      const first = h.controller.reattachFromRuntimeIfActive();
      assert.equal(first.state, 'CONNECTING', 'Cold start must NEVER flash CONNECTED');
      assert.equal(h.telemetry.getSnapshot(Date.now()).continuousTunnelUptimeMs, 0, 'Must NOT ingest dead core uptime before OS verification');

      await h.service.refreshSnapshotWithSystemCheck();
      const settled = h.controller.syncStateFromRuntime();
      assert.equal(settled.state, 'DISCONNECTED');
      assert.equal(h.getExt().lifecycleState, 'DESTROYED');
      assert.equal(h.getExt().destroyResult, 'NONE', 'Must NOT fabricate VpnDestroyResult.SUCCEEDED on external kill/reinstall');
      assert.equal(h.getExt().tunFd, -1);
      assert.equal(h.getExt().appliedScopeFingerprint, '');
      assert.deepEqual(h.getExt().appliedTrustedApplications, []);
      assert.equal(h.getUi().desiredAction, 'NONE');
      assert.equal(h.getUi().phase, 'IDLE');
      assert.ok(h.getConfigCleared() >= 1);
      assert.equal(h.telemetry.getSnapshot(Date.now()).continuousTunnelUptimeMs, 0);

      // Idempotent second check causes zero side effects or resurrection
      await h.service.refreshSnapshotWithSystemCheck();
      assert.equal(h.controller.syncStateFromRuntime().state, 'DISCONNECTED');
    }

    // Case B: Force-stop mid-teardown (stale TEARDOWN_STARTED + STOP desiredAction with stopConfirmedBySystem=false)
    {
      const h = createIntegratedHarness({
        ageMs: 60000,
        desiredAction: 'STOP',
        uiPhase: 'STOPPING',
        stopConfirmedBySystem: false,
        extLifecycle: 'TEARDOWN_STARTED',
        extPhase: 'STOPPING',
        extMirror: 'DISCONNECTING',
        extAlive: false,
        coreRunning: false,
        dataPlaneAttached: false,
        tunFd: -1,
        destroyResult: 'PENDING',
        osCheckFn: async () => 'NO_VPN'
      });
      const res = await h.service.refreshSnapshotWithSystemCheck();
      assert.equal(res.phase, 'IDLE');
      assert.equal(res.connectionStateMirror, 'DISCONNECTED');
      assert.equal(h.getExt().lifecycleState, 'DESTROYED');
      assert.equal(h.getExt().destroyResult, 'NONE');
      assert.equal(h.getUi().phase, 'IDLE');
      assert.equal(h.getConfigCleared(), 1);
    }

    // Case C: Force-stop mid-startup (stale CREATED > 30s old) -> self-heals on NO_VPN
    {
      const h = createIntegratedHarness({
        ageMs: 120000,
        desiredAction: 'START',
        uiPhase: 'REQUESTING_AUTH',
        extLifecycle: 'CREATED',
        extPhase: 'REQUESTING_AUTH',
        extMirror: 'CONNECTING',
        extAlive: true,
        coreRunning: false,
        dataPlaneAttached: false,
        tunFd: -1,
        osCheckFn: async () => 'NO_VPN'
      });
      const res = await h.service.refreshSnapshotWithSystemCheck();
      assert.equal(res.phase, 'IDLE');
      assert.equal(h.getExt().lifecycleState, 'DESTROYED');
      assert.equal(h.getExt().extensionAlive, false);
      assert.equal(h.getUi().desiredAction, 'NONE');
    }
  });

  it('11. Late stale-generation AND late same-generation non-terminal write-backs are rejected by ProbeBridge.saveExtensionSnapshot', () => {
    const logBuffer = new EventLogBufferMod.EventLogBuffer();
    let persisted = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 15,
      requestId: 'req_15',
      lifecycleState: 'DESTROYED',
      phase: 'IDLE',
      connectionStateMirror: 'DISCONNECTED',
      extensionAlive: false,
      coreRunning: false,
      tunFd: -1,
      destroyResult: 'SUCCEEDED'
    };

    const bridge = Object.assign(new ProbeBridgeSaveClass(), {
      logBuffer,
      loadExtensionSnapshot: () => persisted,
      getExtensionSnapshotPath: () => '/sandbox/ext.json',
      writeAtomicText: (_p, text) => { persisted = JSON.parse(text); return true; }
    });

    // Older generation ACTIVE write-back rejected
    const staleOldGen = { ...persisted, generation: 14, lifecycleState: 'ACTIVE', extensionAlive: true, tunFd: 25 };
    assert.equal(bridge.saveExtensionSnapshot(staleOldGen, true), false);
    assert.equal(persisted.generation, 15);
    assert.equal(persisted.lifecycleState, 'DESTROYED');

    // Late same-generation ACTIVE write-back over DESTROYED rejected
    const lateSameGenActive = { ...persisted, generation: 15, lifecycleState: 'ACTIVE', extensionAlive: true, tunFd: 25, destroyResult: 'NONE' };
    assert.equal(bridge.saveExtensionSnapshot(lateSameGenActive, true), false);
    assert.equal(persisted.lifecycleState, 'DESTROYED');
    assert.equal(persisted.extensionAlive, false);

    // Explicit destroy failure is STILL preserved if written
    const explicitFail = { ...persisted, generation: 15, lifecycleState: 'ERROR', destroyResult: 'FAILED', lastErrorCode: -1 };
    assert.equal(bridge.saveExtensionSnapshot(explicitFail, true), true);
    assert.equal(persisted.destroyResult, 'FAILED');
  });

  it('12. Active L3 TUN rebuild is protected from transient NO_VPN, while rapid disconnect + reconnect never lets old stop check clear new session', async (t) => {
    // Part A: L3 rebuild protection
    {
      t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_000 });
      const h = createIntegratedHarness({
        ageMs: 1000,
        inL3Rebuild: true,
        osCheckFn: async () => 'NO_VPN'
      });
      const ext = h.getExt();
      const deadlineAtMs = ext.updatedAtMs + ProbeModels.TUNNEL_REBUILD_MARKER_TTL_MS;
      h.setExt({ ...ext, rebuildMarker: {
        generation: ext.generation,
        operationId: ext.recoverySummary.pendingRebuildOpId,
        startedAtMs: ext.updatedAtMs,
        deadlineAtMs
      } });
      const res = await h.service.refreshSnapshotWithSystemCheck();
      assert.equal(res.tunFd, 31);
      assert.equal(h.getExt().extensionAlive, true, 'Transient NO_VPN during L3 rebuild must NOT clear live session');
      // A fresh summary cannot extend the persisted operation's deadline.
      t.mock.timers.tick(deadlineAtMs - Date.now() - 1);
      h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
      assert.equal((await h.service.refreshSnapshotWithSystemCheck()).tunFd, 31);
      t.mock.timers.tick(1);
      assert.equal((await h.service.refreshSnapshotWithSystemCheck()).tunFd, -1);
      assert.equal(h.getExt().extensionAlive, false);
      t.mock.timers.reset();
    }

    // Part B: Rapid disconnect + reconnect race
    {
      let resolveOldStopOs;
      const h = createIntegratedHarness({
        generation: 20,
        requestId: 'req_20',
        desiredAction: 'STOP',
        uiPhase: 'STOPPING',
        stopConfirmedBySystem: true,
        extLifecycle: 'TEARDOWN_STARTED',
        extPhase: 'STOPPING',
        extMirror: 'DISCONNECTING',
        extAlive: false,
        coreRunning: false,
        tunFd: -1,
        osCheckFn: () => new Promise((resolve) => { resolveOldStopOs = resolve; })
      });
      const pendingOldStop = h.service.reconcilePendingStopWithSystemCheck(20, 'req_20');

      // Before old stop OS check resolves, user rapidly reconnects as gen 21!
      h.setUi({
        ...h.getUi(),
        generation: 21,
        requestId: 'req_21',
        desiredAction: 'START',
        phase: 'TUN_PROBE_ACTIVE',
        connectionStateMirror: 'CONNECTED',
        stopConfirmedBySystem: false
      });
      h.setExt({
        ...h.getExt(),
        generation: 21,
        requestId: 'req_21',
        lifecycleState: 'ACTIVE',
        phase: 'TUN_PROBE_ACTIVE',
        connectionStateMirror: 'CONNECTED',
        extensionAlive: true,
        coreRunning: true,
        dataPlaneAttached: true,
        tunFd: 44
      });

      // Late gen 20 NO_VPN resolves
      resolveOldStopOs('NO_VPN');
      const afterLate = await pendingOldStop;
      assert.equal(afterLate.generation, 21);
      assert.equal(afterLate.connectionStateMirror, 'CONNECTED');
      assert.equal(h.getExt().generation, 21);
      assert.equal(h.getExt().extensionAlive, true);
      assert.equal(h.getExt().tunFd, 44);
    }
  });
});

describe('P1: Smart Split-Tunnel Full Matrix (157 Presets, Hosts, Browser/QQ/WeChat, Dedicated Nodes, Modes, Revert, Restart & Plain Copy)', () => {
  it('13. 出境易/卓易通 single & multi-select, Huawei Browser/QQ/WeChat, per-app nodes, smart vs global_proxy switch, auto-refresh preservation, 1-click revert, and cold restart', () => {
    const storage = new MemoryStorage();
    const SELF = 'com.linkflow.harmonyos.probe';
    const BROWSER = 'com.huawei.hmos.browser';
    const EASY = 'com.easy.hmos.abroad';
    const DROI = 'com.droi.tong';

    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    // Verify 157 selectable presets exist even with query_failed / no_probe
    const failedEntryMap = new Map([
      ['cand_132_chujingyi', 'query_failed'],
      ['cand_133_zhuoyitong', 'no_probe']
    ]);
    const all157 = store.getSelectablePresetApps('', failedEntryMap, [], false, false);
    assert.equal(all157.length, 157, 'All 157 HarmonyOS preset apps must remain manually selectable even on probe failure');

    // Start from conservative default (Huawei Browser + smart overseas_proxy) + per-app dedicated node (LinkedIn -> US, Google Photos -> SG)
    assert.equal(store.setAppException('cand_123_linkedin', 'force_vpn', SELF).ok, true);
    assert.equal(store.setAppTargetNode('cand_123_linkedin', 'p_us', '美国节点', SELF).ok, true);
    assert.equal(store.setAppException('cand_079_googlephotos', 'force_vpn', SELF).ok, true);
    assert.equal(store.setAppTargetNode('cand_079_googlephotos', 'p_sg', '新加坡节点', SELF).ok, true);
    assert.equal(store.setAppException('cand_002_weixin', 'force_direct', SELF).ok, true);
    assert.equal(store.setAppException('cand_001_qq', 'force_vpn', SELF).ok, true);

    // Single-select DroiTong + global_proxy (replacing default browser cleanly)
    const rDroi = store.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF);
    assert.equal(rDroi.ok, true);
    let res = store.resolveEffectiveSplitConfig(SELF);
    assert.deepEqual(res.trustedApplications, [DROI]);
    assert.equal(res.routingPolicy, 'global_proxy');
    assert.equal(res.requiresScopeConfirmation, true, 'Must require explicit confirmation before applying host scope');
    store.setScopeExpansionConfirmed(true, SELF);
    assert.equal(store.resolveEffectiveSplitConfig(SELF).valid, true);

    // Multi-select: add EasyAbroad alongside DroiTong -> requires fresh confirmation, switches smoothly between global_proxy and overseas_proxy
    assert.equal(store.selectContainerHostPreset('easyabroad', true, null, false, SELF).ok, true);
    res = store.resolveEffectiveSplitConfig(SELF);
    assert.deepEqual(res.trustedApplications.slice().sort(), [DROI, EASY].sort());
    assert.equal(res.requiresScopeConfirmation, true, 'Adding 2nd host must invalidate prior confirmation');

    // Switch to smart mode (overseas_proxy) and back to global_proxy
    assert.equal(store.setManualSelectedRoutingPolicy('overseas_proxy', SELF).ok, true);
    assert.equal(store.getRoutingPolicy(), 'overseas_proxy');
    assert.equal(store.setManualSelectedRoutingPolicy('global_proxy', SELF).ok, true);
    assert.equal(store.getRoutingPolicy(), 'global_proxy');

    // Auto-discovery refresh MUST NOT overwrite manual selection or expand scope!
    store.mergeDetectedNativeIdentities([], SELF);
    assert.deepEqual(store.resolveEffectiveSplitConfig(SELF).trustedApplications.slice().sort(), [DROI, EASY].sort());

    // Cold restart from persisted storage preserves manual selection, routing policy, and per-app dedicated nodes!
    const reloaded = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    assert.deepEqual(reloaded.resolveEffectiveSplitConfig(SELF).trustedApplications.slice().sort(), [DROI, EASY].sort());
    assert.equal(reloaded.getRoutingPolicy(), 'global_proxy');
    const bindings = reloaded.getServiceNodeBindings();
    assert.ok(bindings.some((b) => b.serviceId === 'linkedin_core' && b.profileId === 'p_us'));
    assert.ok(bindings.some((b) => b.serviceId === 'google_photos' && b.profileId === 'p_sg'));

    // 1-click lossless revert restores original Huawei Browser + overseas_proxy + QQ/WeChat/per-app node rules!
    assert.equal(reloaded.revertManualPresetChanges(SELF).ok, true);
    const revertedRes = reloaded.resolveEffectiveSplitConfig(SELF);
    assert.equal(revertedRes.mode, 'ALLOW_LIST');
    assert.deepEqual(revertedRes.trustedApplications, [BROWSER]);
    assert.equal(revertedRes.routingPolicy, 'overseas_proxy');
    assert.ok(reloaded.getServiceNodeBindings().some((b) => b.serviceId === 'linkedin_core' && b.profileId === 'p_us'));
    assert.ok(reloaded.getServiceNodeBindings().some((b) => b.serviceId === 'google_photos' && b.profileId === 'p_sg'));
  });

  it('14. Global-proxy host config enforces LAN private bypass, DNS alignment, no silent ALL_APPS fallback, separated install/applied/traffic badges, and zero forbidden jargon', () => {
    const sampleProfile = {
      profileId: 'p_main',
      label: '主节点',
      protocol: 'vless',
      server: 'edge.example.invalid',
      serverPort: 443,
      credential: '11111111-2222-4333-8444-555555555555',
      tlsEnabled: true,
      serverName: 'www.example.com',
      cipherMethod: 'aes-128-gcm',
      alterId: 0,
      reality: {
        publicKey: 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789_',
        shortId: 'a1b2c3d4',
        fingerprint: 'chrome',
        flow: 'xtls-rprx-vision'
      }
    };
    const built = ProfileConfigManagerMod.ProfileConfigManager.buildSingBoxConfig(
      sampleProfile,
      ProfileConfigManagerMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: 'ALLOW_LIST', splitBundleNames: ['com.droi.tong'] },
      {
        routingPolicy: 'global_proxy',
        enabledServiceIds: [],
        userDirectDomains: [],
        userProxyDomains: [],
        enableIpv6Rules: true,
        activeRuleSetDir: ''
      }
    );
    assert.equal(built.valid, true);
    const cfg = JSON.parse(built.configJson);
    assert.equal(cfg.route.final, 'proxy', 'global_proxy must default unknown targets to proxy (never silent direct fallback)');
    assert.ok(cfg.route.rules.some((r) => r.ip_is_private === true && r.outbound === 'direct'), 'LAN private IP exception must stay direct');
    assert.equal(cfg.dns.final, 'dns-remote', 'global_proxy DNS must use remote DNS');

    // Verify SplitTunnelTabView shows ONE primary status (no 3-badge stacking) while separating install/applied/traffic/container facts in details
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    const presenterSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'SplitPlainLanguagePresenter.ets'), 'utf8');
    const formatterSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'PresetCardStatusFormatter.ets'), 'utf8');
    assert.ok(splitSrc.includes('containerHostCardStatus('), 'SplitTunnelTabView must render single primary status via containerHostCardStatus');
    assert.ok(splitSrc.includes('SplitPlainLanguagePresenter.buildPresetAppCardStatus('));
    assert.equal(splitSrc.includes('重连后已应用'), false, 'SplitTunnelTabView must NOT stack legacy 重连后已应用 badge');
    assert.equal(splitSrc.includes('流量覆盖未验证'), false, 'SplitTunnelTabView must NOT stack legacy 流量覆盖未验证 badge');
    assert.ok(formatterSrc.includes('分流规则已应用，实际流量覆盖尚未单独验证；容器内部分应用或独立进程可能不走当前分流。'));
    assert.ok(presenterSrc.includes('不会偷偷把全部应用都走 VPN'));

    // Verify ZERO forbidden jargon in user-facing status & detail strings across HomeTabView, SplitPlainLanguagePresenter & Index
    const forbidden = SplitPlainLanguagePresenterMod.NORMAL_PAGE_FORBIDDEN_JARGON;
    const userStrings = [
      '正在核对系统连接 · 点击安全断开',
      '核对超时 · 点击安全断开',
      '暂未确认系统连接状态，请重新核对或点击安全断开',
      '多次核对仍无法确认系统 VPN 状态，暂未标记为已连接。可点击重新核对或安全断开重置。',
      '系统存在 VPN，但多次核对未收到 LinkFlow 回应（可能为其他 VPN）。暂未标记为已连接，可点击重新核对或安全断开重置。',
      '已选择，连接后生效',
      '已为卓易通开启分流',
      '已修改，重连后生效',
      '未能确认，请重新检查',
      '分流规则已应用，实际流量覆盖尚未单独验证；容器内部分应用或独立进程可能不走当前分流。'
    ];
    for (const s of userStrings) {
      for (const bad of forbidden) {
        assert.equal(s.includes(bad), false, `User-facing string must not contain forbidden jargon "${bad}": ${s}`);
      }
    }
  });
});

describe('Foreground VPN ownership after abrupt extension exit without STOP', () => {
  const awake = { isScreenActive: true, powerMode: 600, thermalLevel: 0 };
  const off = { ...awake, isScreenActive: false };

  async function connectedBeforeSleep(wakeOs, ageMs = 5000) {
    const h = createIntegratedHarness({ ageMs: ageMs + 500,
      osCheckFn: n => n === 1 ? 'VPN_STILL_ACTIVE' : wakeOs });
    const c = h.controller;
    // Use real SYNC_METRICS throttling when asserting command counts.
    c.maybeRequestMetricsSync = extractMethods('core/ConnectionController.ets',
      ['maybeRequestMetricsSync'], {}).prototype.maybeRequestMetricsSync;
    c.reattachFromRuntimeIfActive();
    const stamp = Date.now() - ageMs;
    h.setExt({ ...h.getExt(), updatedAtMs: stamp,
      coreMetrics: { ...h.getExt().coreMetrics, sampledAtMs: stamp } });
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(c.activeScopeTracker.getReceipt().active, true);
    c.onPowerSampled(off, true);
    c.onVisibilityChanged(false, off);
    const seq = c.cmdSeq;
    await h.clock.advanceBy(ageMs);
    c.onPowerSampled(awake, false);
    assert.equal(c.cmdSeq, seq);
    assert.equal(h.getOsCalls(), 1);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(h.getUi().desiredAction, 'START');
    assert.equal(h.getExt().lifecycleState, 'ACTIVE');
    assert.equal(h.getExt().connectionStateMirror, 'CONNECTED');
    c.onVisibilityChanged(true, awake);
    assert.equal(c.beginForegroundReverificationIfStale(), true);
    c.reattachFromRuntimeIfActive();
    c.syncStateFromRuntime();
    assert.equal(c.cmdSeq, seq + 1);
    assert.equal(c.isReattachVerificationPending(), true);
    assert.equal(c.activeScopeTracker.getReceipt().active, false);
    return h;
  }

  for (const status of ['VPN_STILL_ACTIVE', 'UNAVAILABLE']) {
    it('5s-old record, silent extension, ' + status + ' never restores the receipt', async () => {
      const h = await connectedBeforeSleep(status);
      const c = h.controller;
      await h.service.refreshSnapshotWithSystemCheck();
      const seq = c.cmdSeq;
      for (let i = 0; i < 8; i++) {
        c.beginForegroundReverificationIfStale();
        c.syncStateFromRuntime();
      }
      assert.equal(c.cmdSeq, seq);
      assert.equal(c.isReattachVerificationPending(), true);
      assert.equal(c.activeScopeTracker.getReceipt().active, false);
      await h.clock.advanceBy(14000);
      assert.equal(c.stateMachine.getState(), 'ACTION_REQUIRED');
      assert.equal(c.getReattachTimeoutReasonCode(), status === 'VPN_STILL_ACTIVE'
        ? 'ERR_REATTACH_OTHER_VPN_OR_NO_REPLY' : 'ERR_REATTACH_OS_UNAVAILABLE');
      assert.equal(h.clock.activeCount(), 0);
      assert.equal(h.getConfigCleared(), 0);
      assert.equal(h.getUi().desiredAction, 'START');
      assert.equal(h.getExt().lifecycleState, 'ACTIVE');
      assert.equal(c.reconnectPolicy.isUserDesiringConnected(), false);
    });
  }

  it('125s asleep, no STOP, NO_VPN settles once and never relaunches', async () => {
    const h = await connectedBeforeSleep('NO_VPN', 125000);
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.controller.syncStateFromRuntime().state, 'DISCONNECTED');
    assert.equal(h.getUi().desiredAction, 'NONE');
    assert.equal(h.getExt().tunFd, -1);
    assert.equal(h.getExt().lifecycleState, 'DESTROYED');
    assert.equal(h.getHistoryEnds(), 1);
    assert.equal(h.controller.reconnectPolicy.isUserDesiringConnected(), false);
    assert.equal(h.clock.activeCount(), 0);
  });

  it('same-session post-wake response settles once without a second metrics request', async () => {
    const h = await connectedBeforeSleep('VPN_STILL_ACTIVE');
    const c = h.controller;
    const seq = c.cmdSeq;
    await h.service.refreshSnapshotWithSystemCheck();
    c.syncStateFromRuntime();
    assert.equal(c.isReattachVerificationPending(), true);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(c.isReattachVerificationPending(), false);
    assert.equal(c.activeScopeTracker.getReceipt().active, true);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(c.cmdSeq, seq);
    assert.equal(h.getConfigCleared(), 0);
  });

  it('a reply before the second wake cannot satisfy its new check', async () => {
    const h = await connectedBeforeSleep('VPN_STILL_ACTIVE');
    const c = h.controller;
    c.onPowerSampled(off, true);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() - 250 });
    assert.equal(h.clock.activeCount(), 0);
    c.onPowerSampled(awake, true);
    await h.service.refreshSnapshotWithSystemCheck();
    c.syncStateFromRuntime();
    assert.equal(c.isReattachVerificationPending(), true);
    assert.equal(c.activeScopeTracker.getReceipt().active, false);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(c.isReattachVerificationPending(), false);
    assert.equal(h.clock.activeCount(), 0);
  });

  it('a network loss during sleep cannot promote a silent ACTIVE snapshot from RETRYING', async () => {
    const h = await connectedBeforeSleep('VPN_STILL_ACTIVE');
    const c = h.controller;
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() - 1000 });
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    c.onVisibilityChanged(false, off);
    assert.equal(c.stateMachine.enterRetrying(c.activeCtrlGeneration, 'offline', 'NETWORK_LOST', 'offline', Date.now()), true);
    h.service.checkSystemVpnActive = async () => 'UNAVAILABLE';
    c.onVisibilityChanged(true, awake);
    c.beginForegroundReverificationIfStale();
    c.reattachFromRuntimeIfActive();
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(c.syncStateFromRuntime().state, 'RETRYING');
    assert.equal(c.isReattachVerificationPending(), true);
    assert.equal(c.activeScopeTracker.getReceipt().active, false);
    h.service.checkSystemVpnActive = async () => 'VPN_STILL_ACTIVE';
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(c.syncStateFromRuntime().state, 'RETRYING');
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(c.activeScopeTracker.getReceipt().active, true);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(h.getConfigCleared(), 0);
  });

  it('second wake never reuses the previous pending NO_VPN against a newer extension baseline', async () => {
    const gate = Promise.withResolvers();
    const h = await connectedBeforeSleep('VPN_STILL_ACTIVE');
    const c = h.controller;
    let checks = 0;
    h.service.checkSystemVpnActive = async () => ++checks === 1 ? gate.promise : 'VPN_STILL_ACTIVE';
    const oldCheck = h.service.refreshSnapshotWithSystemCheck();
    c.onVisibilityChanged(false, off);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() - 250 });
    c.onVisibilityChanged(true, awake);
    c.beginForegroundReverificationIfStale();
    c.reattachFromRuntimeIfActive();
    await h.clock.advanceBy(1500); // first foreground tick while the earlier UI query is pending
    gate.resolve('NO_VPN');
    await oldCheck;
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(h.getExt().lifecycleState, 'ACTIVE');
    assert.equal(h.getUi().desiredAction, 'START');
    assert.equal(h.getConfigCleared(), 0);
    assert.equal(checks, 2);
    assert.equal(c.isReattachVerificationPending(), true);
    assert.equal(c.activeScopeTracker.getReceipt().active, false);
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(c.isReattachVerificationPending(), false);
    assert.equal(h.clock.activeCount(), 0);
  });

  it('a foreground cache reset preserves an outstanding STOP check', async () => {
    const gate = Promise.withResolvers();
    const h = createIntegratedHarness({ desiredAction: 'STOP', uiPhase: 'STOPPING',
      osCheckFn: () => gate.promise });
    const first = h.service.refreshSnapshotWithSystemCheck();
    h.service.invalidateOsVpnCheckCache(h.getExt());
    const second = h.service.refreshSnapshotWithSystemCheck();
    gate.resolve('NO_VPN');
    await Promise.all([first, second]);
    assert.equal(h.getOsCalls(), 1);
    assert.equal(h.getUi().phase, 'IDLE');
    assert.equal(h.getExt().lifecycleState, 'DESTROYED');
  });

  it('retrying during a live L3 rebuild or a controlled STOP does not open another ownership check', async () => {
    const h = await connectedBeforeSleep('VPN_STILL_ACTIVE');
    const c = h.controller;
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(c.syncStateFromRuntime().state, 'CONNECTED');
    c.onVisibilityChanged(false, off);
    c.stateMachine.enterRetrying(c.activeCtrlGeneration, 'rebuilding', '', '', Date.now());
    const seq = c.cmdSeq;
    const ext = h.getExt();
    h.setExt({ ...ext, rebuildMarker: { generation: ext.generation, operationId: 1,
      startedAtMs: Date.now() - 1000, deadlineAtMs: Date.now() + 30000 } });
    c.onVisibilityChanged(true, awake);
    assert.equal(c.beginForegroundReverificationIfStale(), false);
    h.setExt(ext);
    h.setUi({ ...h.getUi(), desiredAction: 'STOP', phase: 'STOPPING' });
    assert.equal(c.beginForegroundReverificationIfStale(), false);
    assert.equal(c.cmdSeq, seq);
    assert.equal(h.clock.activeCount(), 0);
    assert.equal(h.getConfigCleared(), 0);
  });

  for (const mode of ['manual', 'cold']) {
    it(mode + ' verification rejects a recent orphaned record even with another VPN', async () => {
      const h = createIntegratedHarness({ ageMs: 5000 });
      if (mode === 'manual') {
        await h.controller.triggerManualReverifyNow();
      } else {
        h.controller.reattachFromRuntimeIfActive();
        await h.service.refreshSnapshotWithSystemCheck();
        h.controller.syncStateFromRuntime();
      }
      assert.equal(h.controller.isReattachVerificationPending(), true);
      assert.equal(h.controller.activeScopeTracker.getReceipt().active, false);
      await h.clock.advanceBy(14000);
      assert.equal(h.controller.stateMachine.getState(), 'ACTION_REQUIRED');
      assert.equal(h.clock.activeCount(), 0);
    });
  }
});
