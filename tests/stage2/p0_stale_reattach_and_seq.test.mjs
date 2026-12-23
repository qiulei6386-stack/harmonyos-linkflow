// Regression test suite for Round 7 P0:
// 1. Cold start / overwrite upgrade / UI rebuild / foreground return stale-reattach verification
//    (NO_VPN clears stale state & receipt; UNAVAILABLE or uncorroborated other VPN never claims CONNECTED;
//     live fresh or SYNC_METRICS-responsive session cleanly attaches; no flash of CONNECTED before OS check).
// 2. Concurrent start/stop race: delayed stale NO_VPN check must never clobber a newly started generation.
// 3. System VPN revocation while live clears active connection, receipt, timer, and notification.
// 4. Stale receipt replay rejection across generations, requestIds, and verifying state.
// 5. UI restart SYNC_METRICS command sequence (with & without persisted command file), duplicate deduplication,
//    wrong-generation command rejection without advancing sequence, and late old-UI-instance rejection.
import { describe, it, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

const moduleCache = new Map();
function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel + '.ets'), 'utf8');
}
function asDataModule(absBase) {
  if (moduleCache.has(absBase)) return moduleCache.get(absBase);
  const src = fs.readFileSync(absBase + '.ets', 'utf8');
  const js = stripTypeScriptTypes(src, { mode: 'transform' })
    .replace(/from\s+['"](\.[^'"]+)['"]/g, (_, rel) => {
      const target = path.resolve(path.dirname(absBase), rel);
      return 'from "' + asDataModule(target) + '"';
    });
  const url = 'data:text/javascript;base64,' + Buffer.from(js).toString('base64');
  moduleCache.set(absBase, url);
  return url;
}
function loadEts(rel) {
  return import(asDataModule(path.resolve(ETS_ROOT, rel)));
}
function extractMethods(rel, names, models) {
  const lines = readEts(rel).split('\n');
  const body = names.map((name) => {
    const start = lines.findIndex((s) => /^  (public|private) (async )?/.test(s) && s.includes(' ' + name + '('));
    const end = lines.indexOf('  }', start + 1);
    assert.ok(start >= 0 && end > start, `Method not found: ${rel}/${name}`);
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
  const js = stripTypeScriptTypes('class Extracted {\n' + body + '\n}', { mode: 'transform' });
  return Function(...Object.keys(models), '"use strict";' + js + '\nreturn Extracted;')(...Object.values(models));
}

let models;
let VpnStateReconciler;
let ActiveScopeReceiptTracker;
let ConnectionStateMachine;
let ReconnectPolicy;
let HomeConnectionUiPolicy;
let ClientFormatters;
let ServiceClass;
let ControllerClass;
let SenderClass;
let ReceiverClass;
let RuntimeCommandQueue;

before(async () => {
  models = await loadEts('common/ProbeModels');
  ({ RuntimeCommandQueue } = await loadEts('common/RuntimeCommandQueue'));
  ({ VpnStateReconciler } = await loadEts('common/VpnStateReconciler'));
  ({ ActiveScopeReceiptTracker } = await loadEts('core/ActiveScopeReceiptTracker'));
  ({ ConnectionStateMachine } = await loadEts('core/ConnectionStateMachine'));
  ({ ReconnectPolicy } = await loadEts('core/ReconnectPolicy'));
  ({ HomeConnectionUiPolicy } = await loadEts('core/HomeConnectionUiPolicy'));
  ({ ClientFormatters } = await loadEts('ui/ThemeTokens'));

  ServiceClass = extractMethods('services/SystemProbeService', [
    'getBridge', 'getLastOsVpnCheck', 'invalidateOsVpnCheckCache', 'readSnapshot', 'refreshSnapshotWithSystemCheck'
  ], { ...models, VpnStateReconciler });
  ControllerClass = extractMethods('core/ConnectionController', [
    'isReattachVerificationPending', 'getReattachVerificationNote', 'beginForegroundReverificationIfStale',
    'getScopeSyncStatus', 'syncObservedExtensionGeneration', 'reattachFromRuntimeIfActive',
    'reconcileIntoStateMachine', 'recordVpnLoss', 'reverifyPendingStopNow', 'syncStateFromRuntime', 'ensureUiInstanceId', 'sendRuntimeCommand'
  ], { ...models, VpnStateReconciler });
  SenderClass = extractMethods('core/ConnectionController', ['ensureUiInstanceId', 'sendRuntimeCommand'], models);
  ReceiverClass = extractMethods('vpn/LinkFlowVpnExtensionAbility', [
    'handleUiRuntimeCommand',
    'handleCriticalCommandQueue',
    'processSingleUiRuntimeCommand',
    'recordOneShotCommandHandled',
    'recordCommandReceipt'
  ], { ...models, RuntimeCommandQueue, MAX_HANDLED_ONESHOT_KEYS: 64 });
});

const noop = () => {};

function createHarness({
  ageMs = 900000,
  generation = 5,
  requestId = 'client_r7_session',
  ended = false,
  desiredAction = 'START',
  osCheckFn = async () => 'NO_VPN',
  inL3Rebuild = false
} = {}) {
  const baseTs = Date.now() - ageMs;
  let ui = {
    ...models.createDefaultUiControlState(),
    generation,
    requestId,
    updatedAtMs: baseTs,
    activeSplitMode: 'ALLOW_LIST',
    desiredAction,
    phase: desiredAction === 'START' ? 'REQUESTING_AUTH' : 'IDLE',
    connectionStateMirror: desiredAction === 'START' ? 'CONNECTING' : 'DISCONNECTED',
    authorizationGranted: true
  };
  let ext = {
    ...models.createDefaultExtensionSnapshot(),
    generation,
    requestId,
    updatedAtMs: baseTs,
    activeSplitMode: 'ALLOW_LIST',
    lifecycleState: ended ? 'DESTROYED' : 'ACTIVE',
    phase: ended ? 'IDLE' : 'TUN_PROBE_ACTIVE',
    connectionStateMirror: ended ? 'DISCONNECTED' : 'CONNECTED',
    extensionAlive: !ended,
    coreRunning: !ended,
    dataPlaneAttached: !ended,
    tunFd: ended ? -1 : 29,
    appliedSplitCount: ended ? 0 : 1,
    appliedRoutingPolicy: 'overseas_proxy',
    appliedScopeFingerprint: ended ? '' : 'fp_browser_only',
    appliedScopeSummary: ended ? '' : '只管华为浏览器 · 自动选择',
    recoverySummary: inL3Rebuild ? {
      episodeId: 1,
      pendingRebuildOpId: 7,
      episodeStage: 'RECOVERY_IN_FLIGHT',
      hasActiveFault: true,
      l1Calls: 2, l2Calls: 2, l3Calls: 1, l4Calls: 0,
      episodesRecovered: 0, rateLimitedCount: 0,
      lastTriggerReason: 'test', lastFailureReason: ''
    } : undefined
  };
  let savedCmd = null;
  let configCleared = 0;
  let notifCancelled = 0;
  let rateReset = 0;
  let syncCmdCount = 0;
  const events = [];

  const bridge = {
    loadUiControlState: () => ui,
    saveUiControlState: (next) => { ui = { ...next }; return true; },
    loadExtensionSnapshot: () => ext,
    saveExtensionSnapshot: (next) => { ext = { ...next }; return true; },
    clearRuntimeSingBoxConfig: () => { configCleared++; },
    loadUiRuntimeCommand: () => savedCmd,
    saveUiRuntimeCommand: (c) => { savedCmd = { ...c }; syncCmdCount++; return true; },
    getIoStats: noop,
    loadReconciledSnapshot: (osCheck) => VpnStateReconciler.reconcile(ui, ext, osCheck)
  };

  let osCalls = 0;
  const service = Object.assign(new ServiceClass(), {
    bridge,
    lastOsVpnCheck: 'UNAVAILABLE',
    lastOsVpnCheckGen: 0,
    appendUiEvent: (_cat, _lvl, _code, msg) => { events.push(msg); },
    checkSystemVpnActive: async () => {
      osCalls++;
      return osCheckFn(osCalls);
    }
  });

  const controller = Object.assign(new ControllerClass(), {
    probeService: service,
    stateMachine: new ConnectionStateMachine(),
    activeScopeTracker: new ActiveScopeReceiptTracker(),
    reconnectPolicy: new ReconnectPolicy(5, 1500, 60000),
    activeExtensionGeneration: 0,
    activeStage2Mode: false,
    lastDryRun: false,
    disposed: false,
    activeCtrlGeneration: 0,
    recoveryInProgress: false,
    outageStartedMs: 0,
    activeRequestId: '',
    cmdSeq: 0,
    uiInstanceId: '',
    reattachVerificationPending: false,
    reattachBaselineExtUpdatedAtMs: 0,
    reattachVerificationNote: '',
    lastSyncCmdMs: 0,
    uiVisible: true,
    isScreenActive: true,
    connectWatchdog: { cancel: noop },
    retryScheduler: { clearProcessedErrors: noop, cancel: noop, markErrorProcessed: () => true },
    rateTracker: { reset: () => { rateReset++; } },
    notificationService: { cancelCard: async () => { notifCancelled++; } },
    ingestExtensionMetrics: noop,
    telemetry: { recordConnected: noop, updateIoStats: noop, recordDisconnect: noop, recordServiceReclaim: noop },
    pushNotificationUpdate: noop,
    absorbSystemMarkers: noop,
    maybeRequestMetricsSync() {
      this.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    }
  });

  return {
    service,
    controller,
    getUi: () => ui,
    getExt: () => ext,
    setUi: (next) => { ui = next; },
    setExt: (next) => { ext = next; },
    getOsCalls: () => osCalls,
    getConfigCleared: () => configCleared,
    getNotifCancelled: () => notifCancelled,
    getRateReset: () => rateReset,
    getSyncCmdCount: () => syncCmdCount,
    getSavedCmd: () => savedCmd,
    events
  };
}

describe('Round 7 P0: Stale Reattach, Cold Start, Foreground Re-check, Concurrency & Command Sequence', () => {
  it('Cold start / upgrade with NO_VPN never flashes CONNECTED, clears stale disk state without fabricating destroy(), and clears receipt/notification', async () => {
    const h = createHarness({ ageMs: 900000, osCheckFn: async () => 'NO_VPN' });
    const draft = { candidateScopeFingerprint: 'fp_browser_only', mode: 'ALLOW_LIST', routingPolicy: 'overseas_proxy', valid: true, requiresScopeConfirmation: false, summaryText: '只管华为浏览器 · 自动选择' };

    const initSnap = h.controller.reattachFromRuntimeIfActive();
    assert.equal(initSnap.state, 'CONNECTING', 'Must NOT flash CONNECTED before OS check completes');
    assert.equal(h.controller.isReattachVerificationPending(), true);
    assert.equal(ClientFormatters.stateDisplayTitle(initSnap.state, h.controller.isReattachVerificationPending()), '正在核对连接');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).pendingStatusBadgeZh, '正在核对连接');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);
    assert.equal(h.getSyncCmdCount(), 1, 'Cold reattach must send SYNC_METRICS immediately to probe live extension');

    // Syncing again before OS check returns must still stay verifying, never CONNECTED
    assert.equal(h.controller.syncStateFromRuntime().state, 'CONNECTING');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);

    // OS check returns NO_VPN
    const refreshed = await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(refreshed.connectionStateMirror, 'DISCONNECTED');
    assert.equal(refreshed.tunFd, -1);
    assert.equal(h.getExt().destroyResult, 'NONE', 'Must NOT fabricate VpnDestroyResult.SUCCEEDED');
    assert.equal(h.getExt().extensionAlive, false);
    assert.equal(h.getExt().appliedScopeFingerprint, '');
    assert.equal(h.getUi().desiredAction, 'NONE');
    assert.equal(h.getConfigCleared(), 1);

    const finalSnap = h.controller.syncStateFromRuntime();
    assert.equal(finalSnap.state, 'DISCONNECTED');
    assert.equal(h.controller.isReattachVerificationPending(), false);
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);
    assert.equal(h.controller.getScopeSyncStatus(draft, false).pendingStatusBadgeZh, '已选择，连接后生效');
    assert.equal(h.getNotifCancelled(), 1);
    assert.equal(h.getRateReset(), 1);
    assert.equal(h.controller.reconnectPolicy.isUserDesiringConnected(), false, 'Must NOT auto-reconnect a dead past session');
  });

  it('UNAVAILABLE or other-VPN (VPN_STILL_ACTIVE + stale uncorroborated snapshot) never reports CONNECTED or active receipt', async () => {
    const draft = { candidateScopeFingerprint: 'fp_browser_only', mode: 'ALLOW_LIST', routingPolicy: 'overseas_proxy', valid: true, requiresScopeConfirmation: false, summaryText: '只管华为浏览器 · 自动选择' };

    for (const osResult of ['UNAVAILABLE', 'VPN_STILL_ACTIVE']) {
      const h = createHarness({ ageMs: 900000, osCheckFn: async () => osResult });
      h.controller.reattachFromRuntimeIfActive();
      await h.service.refreshSnapshotWithSystemCheck();
      const snap = h.controller.syncStateFromRuntime();
      assert.notEqual(snap.state, 'CONNECTED', `${osResult} with 15m stale snapshot must NOT report CONNECTED`);
      assert.equal(h.controller.isReattachVerificationPending(), true);
      assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);
      assert.equal(h.controller.getScopeSyncStatus(draft, false).pendingStatusBadgeZh, '正在核对连接');
      assert.equal(h.getExt().extensionAlive, true, `${osResult} must NOT destructively erase a possibly live extension`);
      if (osResult === 'VPN_STILL_ACTIVE') {
        assert.match(h.controller.getReattachVerificationNote(), /其他 VPN/);
      }
      const btn = HomeConnectionUiPolicy.resolvePrimaryButton(snap.state, 2, true, false, false, true);
      assert.equal(btn.canTap, true);
      assert.equal(btn.action, 'disconnect');
    }
  });

  it('Live session after long screen-off sleep reattaches to CONNECTED once OS confirms VPN AND extension replies to SYNC_METRICS', async () => {
    const draft = { candidateScopeFingerprint: 'fp_browser_only', mode: 'ALLOW_LIST', routingPolicy: 'overseas_proxy', valid: true, requiresScopeConfirmation: false, summaryText: '只管华为浏览器 · 自动选择' };
    const h = createHarness({ ageMs: 600000, osCheckFn: async () => 'VPN_STILL_ACTIVE' });

    // 1. Cold reattach starts in verifying mode (10 min old snapshot from deep sleep)
    assert.equal(h.controller.reattachFromRuntimeIfActive().state, 'CONNECTING');
    await h.service.refreshSnapshotWithSystemCheck();
    // Before live extension responds, still verifying (could be another VPN!)
    assert.equal(h.controller.syncStateFromRuntime().state, 'CONNECTING');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);

    // 2. Live extension wakes up on SYNC_METRICS file watcher and writes fresh snapshot
    const liveExt = { ...h.getExt(), updatedAtMs: Date.now() };
    h.setExt(liveExt);

    const verifiedSnap = h.controller.syncStateFromRuntime();
    assert.equal(verifiedSnap.state, 'CONNECTED', 'Live responsive extension + OS VPN_STILL_ACTIVE must promote to CONNECTED');
    assert.equal(h.controller.isReattachVerificationPending(), false);
    const scope = h.controller.getScopeSyncStatus(draft, false);
    assert.equal(scope.hasReceipt, true);
    assert.equal(scope.pendingStatusBadgeZh, '已开启分流');
  });

  it('Foreground return after background sleep enters non-destructive verification and clears immediately if system revoked VPN', async () => {
    const draft = { candidateScopeFingerprint: 'fp_browser_only', mode: 'ALLOW_LIST', routingPolicy: 'overseas_proxy', valid: true, requiresScopeConfirmation: false, summaryText: '只管华为浏览器 · 自动选择' };
    let nextOs = 'VPN_STILL_ACTIVE';
    const h = createHarness({ ageMs: 50, osCheckFn: async () => nextOs });

    // Establish verified live connection
    h.controller.reattachFromRuntimeIfActive();
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() }); // live extension answers after the baseline
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.controller.syncStateFromRuntime().state, 'CONNECTED');
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, true);

    // Simulate 10 minutes passing while UI was backgrounded & system revoked VPN silently
    h.setExt({ ...h.getExt(), updatedAtMs: Date.now() - 600000 });
    nextOs = 'NO_VPN';

    // UI returns to foreground -> immediately pauses green CONNECTED / receipt before async OS check finishes
    const enteredVerify = h.controller.beginForegroundReverificationIfStale();
    assert.equal(enteredVerify, true);
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);
    assert.equal(h.controller.getScopeSyncStatus(draft, false).pendingStatusBadgeZh, '正在核对连接');

    // Async OS check confirms NO_VPN -> converges cleanly to DISCONNECTED
    await h.service.refreshSnapshotWithSystemCheck();
    const afterWake = h.controller.syncStateFromRuntime();
    assert.equal(afterWake.state, 'DISCONNECTED');
    assert.equal(h.controller.isReattachVerificationPending(), false);
    assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, false);
    assert.equal(h.getNotifCancelled(), 1);
  });

  it('Concurrent start/stop race: delayed async NO_VPN result from gen 5 must NEVER stop or poison newly started gen 6', async () => {
    let resolveSlowOsCheck;
    const h = createHarness({
      generation: 5,
      requestId: 'client_old_gen5',
      ageMs: 900000,
      osCheckFn: () => new Promise((resolve) => { resolveSlowOsCheck = resolve; })
    });

    // Launch slow OS check while gen 5 stale snapshot is on disk
    const pendingCheck = h.service.refreshSnapshotWithSystemCheck();

    // Before the slow OS check finishes, user starts brand-new session gen 6!
    const now = Date.now();
    h.setUi({
      ...models.createDefaultUiControlState(),
      generation: 6,
      requestId: 'client_new_gen6',
      desiredAction: 'START',
      phase: 'REQUESTING_AUTH',
      connectionStateMirror: 'CONNECTING',
      authorizationGranted: true,
      updatedAtMs: now
    });
    h.setExt({
      ...models.createDefaultExtensionSnapshot(),
      generation: 6,
      requestId: 'client_new_gen6',
      lifecycleState: 'ACTIVE',
      phase: 'TUN_PROBE_ACTIVE',
      connectionStateMirror: 'CONNECTED',
      extensionAlive: true,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 41,
      appliedSplitCount: 1,
      appliedScopeFingerprint: 'fp_gen6',
      updatedAtMs: now
    });

    // Now the old gen 5 OS check finally resolves with NO_VPN!
    resolveSlowOsCheck('NO_VPN');
    const res = await pendingCheck;

    assert.equal(res.generation, 6);
    assert.equal(res.connectionStateMirror, 'CONNECTED', 'Stale NO_VPN must NOT overwrite gen 6');
    assert.equal(res.tunFd, 41);
    assert.equal(h.getExt().generation, 6);
    assert.equal(h.getExt().extensionAlive, true);
    assert.equal(h.getUi().generation, 6);
    assert.equal(h.service.getLastOsVpnCheck(), 'UNAVAILABLE', 'Stale NO_VPN must NOT overwrite lastOsVpnCheck');
  });

  it('Prior generation NO_VPN cache in SystemProbeService cannot poison a subsequent generation readSnapshot()', async () => {
    const h = createHarness({ generation: 5, ageMs: 900000, osCheckFn: async () => 'NO_VPN' });
    await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(h.service.getLastOsVpnCheck(), 'NO_VPN');

    // Now simulate generation 6 starting and becoming ACTIVE
    const now = Date.now();
    h.setUi({
      ...models.createDefaultUiControlState(),
      generation: 6,
      requestId: 'client_gen6',
      desiredAction: 'START',
      phase: 'REQUESTING_AUTH',
      connectionStateMirror: 'CONNECTING',
      authorizationGranted: true,
      updatedAtMs: now
    });
    h.setExt({
      ...models.createDefaultExtensionSnapshot(),
      generation: 6,
      requestId: 'client_gen6',
      lifecycleState: 'ACTIVE',
      phase: 'TUN_PROBE_ACTIVE',
      connectionStateMirror: 'CONNECTED',
      extensionAlive: true,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 33,
      updatedAtMs: now
    });

    const snap = h.service.readSnapshot();
    assert.equal(snap.generation, 6);
    assert.equal(snap.connectionStateMirror, 'CONNECTED');
    assert.equal(snap.osVpnCheck, 'UNAVAILABLE', 'Gen 5 NO_VPN cache must expire for Gen 6');
  });

  it('Active L3 TUN rebuild is NOT falsely cleared by transient NO_VPN during teardown/create window', async (t) => {
    t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_000 });
    const h = createHarness({ ageMs: 1000, inL3Rebuild: true, osCheckFn: async () => 'NO_VPN' });
    const snap = await h.service.refreshSnapshotWithSystemCheck();
    assert.equal(snap.tunFd, 29);
    assert.equal(h.getExt().extensionAlive, true, 'L3 rebuild in flight must not be treated as dead stale session');
    // A legacy summary without a persisted marker protects only the bounded rebuild window.
    t.mock.timers.tick(models.TUNNEL_REBUILD_MARKER_TTL_MS - 1000 - 1);
    assert.equal((await h.service.refreshSnapshotWithSystemCheck()).tunFd, 29);
    t.mock.timers.tick(1);
    assert.equal((await h.service.refreshSnapshotWithSystemCheck()).tunFd, -1);
    assert.equal(h.getExt().extensionAlive, false);
  });

  it('ActiveScopeReceiptTracker rejects stale generation, wrong requestId, and verifying replay', () => {
    const tracker = new ActiveScopeReceiptTracker();
    const baseExt = {
      ...models.createDefaultExtensionSnapshot(),
      generation: 7,
      requestId: 'req_7',
      lifecycleState: 'ACTIVE',
      phase: 'TUN_PROBE_ACTIVE',
      connectionStateMirror: 'CONNECTED',
      extensionAlive: true,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 25,
      appliedSplitCount: 1,
      appliedScopeFingerprint: 'fp_live',
      appliedScopeSummary: '只管华为浏览器 · 自动选择',
      updatedAtMs: Date.now()
    };
    const baseVpn = {
      ...models.createIdleVpnSnapshot(),
      phase: 'TUN_PROBE_ACTIVE',
      connectionStateMirror: 'CONNECTED',
      dataPlaneAttached: true,
      generation: 7,
      requestId: 'req_7',
      tunFd: 25,
      extensionAlive: true
    };
    // Wrong requestId rejected
    assert.equal(tracker.reconcileFromRuntime('CONNECTED', 7, 'req_8', baseExt, baseVpn).active, false);
    // Stale generation rejected
    assert.equal(tracker.reconcileFromRuntime('CONNECTED', 8, 'req_7', baseExt, baseVpn).active, false);
    // Matching generation & requestId accepted
    assert.equal(tracker.reconcileFromRuntime('CONNECTED', 7, 'req_7', baseExt, baseVpn).active, true);
    // While verifying flag is true, compareWithDraft hides active receipt and reports 正在核对连接
    const verifyingStatus = tracker.compareWithDraft(
      'CONNECTED',
      { candidateScopeFingerprint: 'fp_live', mode: 'ALLOW_LIST', routingPolicy: 'overseas_proxy', valid: true, requiresScopeConfirmation: false, summaryText: '只管华为浏览器 · 自动选择' },
      false,
      true
    );
    assert.equal(verifyingStatus.hasReceipt, false);
    assert.equal(verifyingStatus.isSessionActive, false);
    assert.equal(verifyingStatus.pendingStatusBadgeZh, '正在核对连接');
  });

  it('SYNC_METRICS command protocol survives UI restart (with and without persisted file), deduplicates replays, and rejects wrong generation without poisoning seq', () => {
    let saved = null;
    let handled = 0;
    const bridge = {
      saveUiRuntimeCommand(c) { saved = { ...c }; return true; },
      loadUiRuntimeCommand() { return saved; },
      loadCriticalCommandQueue() { return { schemaVersion: 1, generation: 5, entries: [], updatedAtMs: 0 }; }
    };
    const ext = Object.assign(new ReceiverClass(), {
      bridge,
      coreRunning: true,
      destroying: false,
      activeGeneration: 5,
      lastHandledCmdSeq: 0,
      lastHandledCmdAction: '',
      lastHandledUiInstanceId: '',
      lastHandledCmdUpdatedAtMs: 0,
      handledOneShotCmdKeys: [],
      recentCommandReceipts: [],
      syncRuntimePreferencesFromBridge() { return false; },
      captureAndPersistCoreMetrics() { handled++; }
    });
    const makeUi = (gen = 5) => Object.assign(new SenderClass(), {
      cmdSeq: 0,
      uiInstanceId: '',
      activeExtensionGeneration: gen,
      activeCtrlGeneration: gen,
      probeService: { getBridge: () => bridge }
    });

    const ui1 = makeUi(5);
    for (let i = 0; i < 3; i++) {
      ui1.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
      ext.handleUiRuntimeCommand();
    }
    assert.equal(handled, 3);

    // Duplicate file watcher notification for exact same command MUST be ignored
    ext.handleUiRuntimeCommand();
    assert.equal(handled, 3, 'Duplicate watcher notification must be deduplicated');

    // Wrong generation command with high seq MUST be rejected WITHOUT advancing lastHandledCmdSeq
    saved = { seq: 999, uiInstanceId: 'ui_wrong_gen', generation: 4, action: 'SYNC_METRICS', updatedAtMs: Date.now() + 1000 };
    ext.handleUiRuntimeCommand();
    assert.equal(handled, 3, 'Wrong generation command must be ignored');
    assert.equal(ext.lastHandledCmdSeq, 3, 'Wrong generation must NOT poison lastHandledCmdSeq');

    // Case A: UI restarts with persisted command file still present -> first SYNC_METRICS executes immediately!
    saved = { seq: 3, uiInstanceId: ui1.uiInstanceId, generation: 5, action: 'SYNC_METRICS', updatedAtMs: Date.now() };
    const ui2 = makeUi(5);
    ui2.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    ext.handleUiRuntimeCommand();
    assert.equal(handled, 4, 'First SYNC_METRICS after UI restart (file present) must execute');

    // Case B: UI restarts AFTER command file was wiped/deleted (prevCmd === null, seq resets to 1) -> uiInstanceId handoff accepts immediately!
    saved = null;
    const ui3 = makeUi(5);
    ui3.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true);
    assert.equal(saved.seq, 1);
    ext.handleUiRuntimeCommand();
    assert.equal(handled, 5, 'First SYNC_METRICS after UI restart (command file wiped) must STILL execute via uiInstanceId');

    // Duplicate fire of ui3's seq=1 must be rejected
    ext.handleUiRuntimeCommand();
    assert.equal(handled, 5, 'Duplicate fire after uiInstanceId handoff must be deduplicated');

    // Late message from older ui1 with strictly earlier timestamp MUST be rejected even with higher seq
    saved = { seq: 50, uiInstanceId: ui1.uiInstanceId, generation: 5, action: 'SYNC_METRICS', updatedAtMs: ext.lastHandledCmdUpdatedAtMs - 5000 };
    ext.handleUiRuntimeCommand();
    assert.equal(handled, 5, 'Late command from older UI instance must be rejected');
  });

  it('P0 #1 same-session reattach race (600000 ms stale snapshot): forward & reverse order of OS VPN_STILL_ACTIVE vs extension heartbeat both converge to CONNECTED without losing OS cache', async () => {
    const draft = {
      candidateScopeFingerprint: 'fp_droitong_only',
      mode: 'ALLOW_LIST',
      routingPolicy: 'global_proxy',
      valid: true,
      requiresScopeConfirmation: false,
      summaryText: '只管卓易通 · 全部用 VPN'
    };

    // Order A (forward): OS returns VPN_STILL_ACTIVE first, then same-session extension updates updatedAtMs
    {
      let resolveOs;
      const h = createHarness({
        ageMs: 600000,
        generation: 12,
        requestId: 'client_droitong_same_session',
        osCheckFn: () => new Promise((resolve) => { resolveOs = resolve; })
      });
      h.setExt({
        ...h.getExt(),
        appliedScopeFingerprint: 'fp_droitong_only',
        appliedScopeSummary: '只管卓易通 · 全部用 VPN',
        appliedRoutingPolicy: 'global_proxy',
        appliedTrustedApplications: ['com.droi.tong']
      });
      assert.equal(h.controller.reattachFromRuntimeIfActive().state, 'CONNECTING');
      const pending = h.service.refreshSnapshotWithSystemCheck();
      resolveOs('VPN_STILL_ACTIVE');
      await pending;
      assert.equal(h.service.getLastOsVpnCheck(), 'VPN_STILL_ACTIVE');

      // Same session heartbeat updates updatedAtMs
      h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
      const snap = h.controller.syncStateFromRuntime();
      assert.equal(snap.state, 'CONNECTED', 'Forward order must converge to CONNECTED');
      assert.equal(h.controller.isReattachVerificationPending(), false);
      assert.equal(h.controller.getScopeSyncStatus(draft, false).hasReceipt, true);
    }

    // Order B (reverse — real-device race): while refreshSnapshotWithSystemCheck() is awaiting OS,
    // the live same-session extension responds to SYNC_METRICS and advances updatedAtMs BEFORE OS returns VPN_STILL_ACTIVE!
    {
      let resolveOs;
      const h = createHarness({
        ageMs: 600000,
        generation: 12,
        requestId: 'client_droitong_same_session',
        osCheckFn: () => new Promise((resolve) => { resolveOs = resolve; })
      });
      h.setExt({
        ...h.getExt(),
        appliedScopeFingerprint: 'fp_droitong_only',
        appliedScopeSummary: '只管卓易通 · 全部用 VPN',
        appliedRoutingPolicy: 'global_proxy',
        appliedTrustedApplications: ['com.droi.tong']
      });
      assert.equal(h.controller.reattachFromRuntimeIfActive().state, 'CONNECTING');
      const pending = h.service.refreshSnapshotWithSystemCheck();

      // Extension replies to SYNC_METRICS first (same generation=12, same requestId, only updatedAtMs advances)
      h.setExt({ ...h.getExt(), updatedAtMs: Date.now() });
      // Then OS returns VPN_STILL_ACTIVE
      resolveOs('VPN_STILL_ACTIVE');
      await pending;

      assert.equal(
        h.service.getLastOsVpnCheck(),
        'VPN_STILL_ACTIVE',
        'Same-session live heartbeat must NOT cause extSuperseded to discard VPN_STILL_ACTIVE into UNAVAILABLE'
      );
      let snap = h.controller.syncStateFromRuntime();
      for (let i = 0; i < 9 && snap.state !== 'CONNECTED'; i++) {
        snap = h.controller.syncStateFromRuntime();
      }
      assert.equal(snap.state, 'CONNECTED', 'Reverse order must converge to CONNECTED without staying stuck in CONNECTING across 10 syncs');
      assert.equal(h.controller.isReattachVerificationPending(), false);
      const scope = h.controller.getScopeSyncStatus(draft, false);
      assert.equal(scope.hasReceipt, true, 'SplitTunnel receipt must be restored immediately after reverse-order confirmation');
      assert.deepEqual(h.controller.activeScopeTracker.getReceipt().appliedTrustedApplications, ['com.droi.tong']);
    }
  });
});
