// P0 #4 regression suite:
// - RuntimeCommandQueue rejects queue overflow (ERR_CMD_QUEUE_FULL) instead of silently dropping
//   oldest unhandled commands while reporting ok=true; prunes acked entries to reclaim capacity.
// - Extension same-generation restart hydrates persisted receipts and NEVER replays handled commands;
//   older UPDATE_AUTO_RECONNECT / UPDATE_POWER_MODE commands NEVER overwrite newer prefsRevision.
// - ConnectionController.handleSuspectedFakeConnection does NOT enter RETRYING on write alone:
//   waits for matching (generation, uiInstanceId, seq, action) receipt -> accepted enters RETRYING,
//   rejected enters FAILED (ERR_RECOVERY_CMD_REJECTED), missing receipt times out cleanly
//   (ERR_RECOVERY_RECEIPT_TIMEOUT), manual stop / revocation preempts cleanly, zero high-frequency polling.
// - Index background state push reads fresh controller snapshot (not stale @State) for widgets.
// - WidgetSyncCoordinator serializes concurrent multi-card updates by monotonic version so out-of-order
//   async card completions after disconnect NEVER revert a disconnected card back to connected.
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
let RuntimeQueueMod;
let StateMachineMod;
let ReconnectPolicyMod;
let WidgetAdapterMod;
let ControllerClass;
let ExtensionClass;

class MemoryStorage {
  constructor() {
    this.map = new Map();
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeText(key, value) {
    return this.writeTextAtomic(key, value);
  }
  writeTextAtomic(key, value) {
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
  remove(key) {
    return this.deleteKey(key);
  }
}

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

function extractMethods(relPath, methodNames, globals = {}) {
  const src = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
  const stripped = stripTypeScriptTypes(src, { mode: 'transform' });
  const snippets = [];
  for (const name of methodNames) {
    const re = new RegExp(`(?:^|\\n)\\s*(?:public|private|protected)?\\s*(?:async\\s+)?${name}\\s*\\(`);
    const match = re.exec(stripped);
    if (!match) {
      throw new Error(`Method ${name} not found in ${relPath}`);
    }
    const startIdx = match.index;
    const braceStart = stripped.indexOf('{', match.index + match[0].length);
    let depth = 0;
    let inStr = null;
    let inLineComment = false;
    let inBlockComment = false;
    let endIdx = -1;
    for (let i = braceStart; i < stripped.length; i++) {
      const ch = stripped[i];
      const next = stripped[i + 1];
      if (inLineComment) {
        if (ch === '\n') inLineComment = false;
        continue;
      }
      if (inBlockComment) {
        if (ch === '*' && next === '/') { inBlockComment = false; i++; }
        continue;
      }
      if (inStr) {
        if (ch === '\\') { i++; continue; }
        if (ch === inStr) inStr = null;
        continue;
      }
      if (ch === '/' && next === '/') { inLineComment = true; i++; continue; }
      if (ch === '/' && next === '*') { inBlockComment = true; i++; continue; }
      if (ch === '"' || ch === "'" || ch === '`') { inStr = ch; continue; }
      if (ch === '{') depth++;
      else if (ch === '}') {
        depth--;
        if (depth === 0) { endIdx = i + 1; break; }
      }
    }
    if (endIdx < 0) throw new Error(`Unbalanced braces for ${name}`);
    const body = stripped.slice(startIdx, endIdx).replace(/^\s*(?:public|private|protected)\s+/, '');
    snippets.push(body);
  }
  const argNames = Object.keys(globals);
  const argVals = Object.values(globals);
  const fn = new Function(...argNames, `return class Harness {\n${snippets.join('\n\n')}\n};`);
  return fn(...argVals);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-receipt-widget-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/RuntimeCommandQueue.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/ConnectionStateMachine.ets',
    'core/ReconnectPolicy.ets',
    'core/WidgetAndLiveViewAdapter.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  RuntimeQueueMod = await import(pathToFileURL(path.join(tmpDir, 'common/RuntimeCommandQueue.mjs')).href);
  StateMachineMod = await import(pathToFileURL(path.join(tmpDir, 'core/ConnectionStateMachine.mjs')).href);
  ReconnectPolicyMod = await import(pathToFileURL(path.join(tmpDir, 'core/ReconnectPolicy.mjs')).href);
  WidgetAdapterMod = await import(pathToFileURL(path.join(tmpDir, 'core/WidgetAndLiveViewAdapter.mjs')).href);

  let BridgeClass;
  BridgeClass = extractMethods(
    'common/ProbeBridge.ets',
    [
      'loadCriticalCommandQueue',
      'enqueueCriticalCommand',
      'reclaimAckedCriticalCommandsFromUi',
      'saveUiRuntimeCommandDetailed',
      'saveUiRuntimeCommand',
      'loadUiRuntimeCommand',
      'loadExtensionSnapshot'
    ],
    {
      RuntimeCommandQueue: RuntimeQueueMod.RuntimeCommandQueue,
      createDefaultExtensionSnapshot: ProbeModels.createDefaultExtensionSnapshot
    }
  );

  ControllerClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'ensureUiInstanceId',
      'hasPendingRecoveryReceipt',
      'clearPendingRecoveryCommand',
      'findReceiptInSnapshot',
      'reclaimAckedCommandsFromSnapshot',
      'reconcilePendingRecoveryReceipt',
      'handleSuspectedFakeConnection',
      'sendRuntimeCommandDetailed',
      'sendRuntimeCommand'
    ],
    {
      ConnectionState: ProbeModels.ConnectionState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      RuntimeCommandQueue: RuntimeQueueMod.RuntimeCommandQueue,
      RECOVERY_RECEIPT_TIMEOUT_MS: 8000
    }
  );

  ExtensionClass = extractMethods(
    'vpn/LinkFlowVpnExtensionAbility.ets',
    [
      'buildBaseSnapshot',
      'buildReceiptFingerprint',
      'persistReceiptsSnapshotWhenNotRunning',
      'hydrateHandledCommandsForSameGeneration',
      'handleCriticalCommandQueue',
      'handleUiRuntimeCommand',
      'processSingleUiRuntimeCommand',
      'recordOneShotCommandHandled',
      'recordCommandReceipt'
    ],
    {
      ConnectionState: ProbeModels.ConnectionState,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      VPN_EVENT_CODE_RECOVERY: 3006,
      RuntimeCommandQueue: RuntimeQueueMod.RuntimeCommandQueue,
      NativeCoreAdapter: { notifyNetworkChange: () => ({ ok: true }) },
      MAX_HANDLED_ONESHOT_KEYS: 64
    }
  );

  function createRealDiskBridge() {
    const files = new Map();
    const writesByPath = new Map();
    const b = new BridgeClass();
    b.getCriticalCommandQueuePath = () => '/virtual/ui_runtime_cmd_queue.json';
    b.getExtensionSnapshotPath = () => '/virtual/extension_snapshot.json';
    b.getUiCommandPath = () => '/virtual/ui_runtime_command.json';
    b.readTextSafe = (p) => (files.has(p) ? files.get(p) : null);
    b.writeAtomicText = (p, text) => {
      files.set(p, text);
      writesByPath.set(p, (writesByPath.get(p) || 0) + 1);
      return true;
    };
    b.saveExtensionSnapshot = (snap) => b.writeAtomicText(b.getExtensionSnapshotPath(), JSON.stringify(snap));
    b._files = files;
    b._writesByPath = writesByPath;
    return b;
  }

  globalThis.__linkflowCreateRealDiskBridge = createRealDiskBridge;
});

after(() => {
  delete globalThis.__linkflowCreateRealDiskBridge;
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function createRealExtensionInstance(bridge, gen, overrides = {}) {
  const ext = new ExtensionClass();
  ext.activeGeneration = gen;
  ext.activeRequestId = `req_gen_${gen}`;
  ext.destroying = false;
  ext.coreRunning = true;
  ext.currentTunFd = 42;
  ext.currentTunMtu = 1400;
  ext.appliedAcceptIpv6 = false;
  ext.ipv6CoverageState = 'disabled_ipv4_only';
  ext.metricsSampleSeq = 1;
  ext.protectStatus = 'ok';
  ext.activeSplitMode = ProbeModels.SplitTunnelMode.ALLOW_LIST;
  ext.appliedSplitCount = 1;
  ext.appliedTrustedApplications = ['com.huawei.hmos.browser'];
  ext.appliedScopeFingerprint = 'fp_test';
  ext.appliedRoutingPolicy = 'overseas_proxy';
  ext.appliedScopeSummary = '华为浏览器';
  ext.appliedPrefsRevision = 0;
  ext.appliedPrefsUpdatedAtMs = 0;
  ext.userLowPowerHint = false;
  ext.autoReconnectEnabled = true;
  ext.lastHandledUiInstanceId = '';
  ext.lastHandledCmdSeq = 0;
  ext.lastHandledCmdUpdatedAtMs = 0;
  ext.lastHandledCmdAction = '';
  ext.handledOneShotCmdKeys = [];
  ext.recentCommandReceipts = [];
  ext.lastCoreMetrics = null;
  ext.recoveryExecutor = null;
  ext.netCoalescer = { getStats: () => ({ networkEpoch: 1 }) };
  ext.buildRecoverySummary = () => ({
    episodeStage: 'IDLE',
    activeEpisodeId: 0,
    activeActionId: 0,
    activeNetworkEpoch: 1,
    totalFaults: 0,
    totalRecoveries: 0,
    rateLimitedCount: 0,
    lastTriggerReason: '',
    lastFailureReason: ''
  });
  ext.syncRuntimePreferencesFromBridge = () => false;
  ext.reevaluateExtensionPowerPolicy = () => {};
  ext.recordEvent = () => {};
  ext.publishStateEvent = () => {};
  ext.saveExtensionSnapshot = (snap) => {
    bridge.saveExtensionSnapshot(snap);
  };
  ext.captureAndPersistCoreMetrics = (reason) => {
    // Uses REAL Extension.buildBaseSnapshot() -> JSON.stringify -> extension_snapshot.json!
    const snap = ext.buildBaseSnapshot(
      ProbeModels.ExtensionLifecycleState.ACTIVE,
      ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      ProbeModels.ConnectionState.CONNECTED,
      true
    );
    snap.tunFd = ext.currentTunFd;
    snap.dataPlaneAttached = true;
    snap.note = reason;
    bridge.saveExtensionSnapshot(snap);
  };
  ext.bridge = bridge;
  Object.assign(ext, overrides);
  return ext;
}

describe('P0 #1 & #4: Real Extension lastCommandReceipts serialization, UI single-writer queue, same-gen non-replay, and serialized widgets', () => {
  it('uses canonical lastCommandReceipts end-to-end, never lets Extension write ui_runtime_cmd_queue.json, handles interleaved enqueue without drops, and blocks same-gen restart replay', () => {
    const Q = RuntimeQueueMod.RuntimeCommandQueue;
    const bridge = globalThis.__linkflowCreateRealDiskBridge();
    const queuePath = bridge.getCriticalCommandQueuePath();

    // UI enqueues cmd1 (stale prefsRevision=2) and cmd2 (TRIGGER_GRADED_RECOVERY)
    const cmd1 = {
      seq: 1,
      uiInstanceId: 'ui_1',
      generation: 9,
      action: 'UPDATE_AUTO_RECONNECT',
      autoReconnectEnabled: false,
      prefsRevision: 2,
      updatedAtMs: 1100
    };
    const cmd2 = {
      seq: 2,
      uiInstanceId: 'ui_1',
      generation: 9,
      action: 'TRIGGER_GRADED_RECOVERY',
      recoveryErrorCode: 'FAKE_STALL',
      recoveryReason: 'stall',
      updatedAtMs: 1200
    };
    assert.equal(bridge.saveUiRuntimeCommandDetailed(cmd1).ok, true);
    assert.equal(bridge.saveUiRuntimeCommandDetailed(cmd2).ok, true);
    const uiWritesBeforeExt = bridge._writesByPath.get(queuePath) || 0;
    assert.equal(uiWritesBeforeExt, 2);

    let faultCalls = 0;
    const recoveryExecutor = {
      setAutoReconnectEnabled: () => {},
      getStats: () => ({ activeNetworkEpoch: 1 }),
      reportFault: () => {
        faultCalls += 1;
        return { scheduled: true, tier: 'LEVEL_1_OUTBOUND_RESET', delayMs: 0 };
      }
    };

    const ext = createRealExtensionInstance(bridge, 9, {
      appliedPrefsRevision: 5,
      appliedPrefsUpdatedAtMs: 1500,
      recoveryExecutor
    });

    // Interleave: while Extension is in the middle of draining cmd1..cmd2, UI enqueues cmd3!
    const cmd3 = {
      seq: 3,
      uiInstanceId: 'ui_1',
      generation: 9,
      action: 'UPDATE_AUTO_RECONNECT',
      autoReconnectEnabled: true,
      prefsRevision: 6,
      updatedAtMs: 1600
    };
    const origProcess = ext.processSingleUiRuntimeCommand.bind(ext);
    let interleaved = false;
    ext.processSingleUiRuntimeCommand = (cmd, isCrit) => {
      const res = origProcess(cmd, isCrit);
      if (!interleaved && cmd.seq === 1) {
        interleaved = true;
        // Concurrent UI write while Extension is processing queue!
        assert.equal(bridge.saveUiRuntimeCommandDetailed(cmd3).ok, true);
      }
      return res;
    };

    ext.handleCriticalCommandQueue();

    // CRITICAL SINGLE-WRITER INVARIANT: Extension NEVER wrote ui_runtime_cmd_queue.json!
    // Only UI wrote (2 initial + 1 interleaved = 3 total writes).
    assert.equal(bridge._writesByPath.get(queuePath), 3, 'Extension MUST NOT write ui_runtime_cmd_queue.json');
    // cmd3 MUST NOT be lost by any Extension rewrite!
    const queueAfterExt = bridge.loadCriticalCommandQueue();
    assert.equal(queueAfterExt.entries.some((e) => e.seq === 3), true, 'interleaved UI cmd3 must survive intact');

    // Verify REAL serialized extension_snapshot.json uses canonical `lastCommandReceipts` (not `recentCommandReceipts`)
    const rawSnapJson = bridge._files.get(bridge.getExtensionSnapshotPath());
    assert.ok(rawSnapJson, 'Extension must have persisted real extension_snapshot.json');
    const rawSnapObj = JSON.parse(rawSnapJson);
    assert.equal(Array.isArray(rawSnapObj.lastCommandReceipts), true, 'persisted snapshot MUST write canonical lastCommandReceipts');
    assert.equal('recentCommandReceipts' in rawSnapObj, false, 'persisted snapshot MUST NOT write legacy recentCommandReceipts');

    // Stale rev=2 toggle was rejected and rev=5 preserved
    assert.equal(ext.autoReconnectEnabled, true);
    const staleReceipt = Q.findMatchingReceipt(rawSnapObj.lastCommandReceipts, 9, 'ui_1', 1, 'UPDATE_AUTO_RECONNECT');
    assert.ok(staleReceipt);
    assert.equal(staleReceipt.outcome, 'rejected');
    assert.ok(staleReceipt.reason.includes('rejected_stale_prefs_revision'));
    assert.equal(faultCalls, 1);

    // When UI enqueues cmd4, UI (sole writer) automatically reclaims receipted cmd1 & cmd2 while KEEPING unhandled cmd3!
    const cmd4 = {
      seq: 4,
      uiInstanceId: 'ui_1',
      generation: 9,
      action: 'RESET_NETWORK',
      updatedAtMs: 1700
    };
    assert.equal(bridge.saveUiRuntimeCommandDetailed(cmd4).ok, true);
    const queueAfterUiReclaim = bridge.loadCriticalCommandQueue();
    assert.deepEqual(
      queueAfterUiReclaim.entries.map((e) => e.seq),
      [3, 4],
      'UI single-writer enqueue must reclaim receipted seq 1 & 2 while keeping unhandled seq 3 and new seq 4'
    );

    // Simulate same-generation Extension restart reading REAL serialized extension_snapshot.json:
    // even if cmd2 is placed back in the queue, restarted Extension hydrates `lastCommandReceipts` and NEVER replays cmd2!
    const restartedExt = createRealExtensionInstance(bridge, 9, {
      appliedPrefsRevision: 5,
      appliedPrefsUpdatedAtMs: 1500,
      recoveryExecutor
    });
    restartedExt.hydrateHandledCommandsForSameGeneration(9);
    // Manually place cmd2 back into queue file to verify dedup guard
    bridge._files.set(queuePath, JSON.stringify(Q.enqueue(Q.createEmptyQueue(9, 1800), cmd2, 1800).doc));
    restartedExt.handleCriticalCommandQueue();
    assert.equal(faultCalls, 1, 'same-generation restart MUST NOT replay already-handled TRIGGER_GRADED_RECOVERY');

    // Legacy compatibility: older extension_snapshot.json with `recentCommandReceipts` is normalized to `lastCommandReceipts` on load
    const legacySnap = Object.assign({}, rawSnapObj);
    legacySnap.recentCommandReceipts = rawSnapObj.lastCommandReceipts;
    delete legacySnap.lastCommandReceipts;
    bridge._files.set(bridge.getExtensionSnapshotPath(), JSON.stringify(legacySnap));
    const loadedLegacy = bridge.loadExtensionSnapshot();
    assert.equal(Array.isArray(loadedLegacy.lastCommandReceipts), true);
    assert.equal(loadedLegacy.lastCommandReceipts.length, rawSnapObj.lastCommandReceipts.length);
  });

  it('handles a recovery and power change arriving while reading the metrics file', () => {
    const bridge = globalThis.__linkflowCreateRealDiskBridge();
    let calls = 0;
    const ext = createRealExtensionInstance(bridge, 7, {
      recoveryExecutor: {
        getStats: () => ({ activeNetworkEpoch: 1 }),
        reportFault: () => {
          calls++;
          return { scheduled: true, tier: 'LEVEL_1_OUTBOUND_RESET', delayMs: 0 };
        }
      }
    });
    const common = { generation: 7, uiInstanceId: 'ui' };
    const original = bridge.loadUiRuntimeCommand.bind(bridge);
    bridge.loadUiRuntimeCommand = () => {
      bridge.loadUiRuntimeCommand = original;
      const send = cmd => assert.ok(bridge.saveUiRuntimeCommandDetailed({ ...common, ...cmd }).ok);
      send({ seq: 9, updatedAtMs: 900, action: 'UPDATE_POWER_MODE', uiVisible: false, userLowPowerMode: true });
      send({ seq: 10, updatedAtMs: 1000, action: 'TRIGGER_GRADED_RECOVERY' });
      send({ seq: 11, updatedAtMs: 1100, action: 'SYNC_METRICS', uiVisible: true });
      return original();
    };
    ext.handleUiRuntimeCommand();
    assert.equal(ext.lastHandledCmdSeq, 11);
    assert.equal(ext.uiVisibleHint, true);
    ext.handleCriticalCommandQueue();
    ext.handleUiRuntimeCommand();
    assert.equal(calls, 1);
    assert.equal(ext.uiVisibleHint, true);
    assert.equal(ext.userLowPowerHint, true);
    assert.equal(ext.lastHandledCmdSeq, 11);
    const first = bridge.loadExtensionSnapshot().lastCommandReceipts;
    assert.deepEqual(first.map(r => [r.seq, r.outcome]), [[9, 'accepted'], [10, 'accepted']]);
    assert.ok(bridge.reclaimAckedCriticalCommandsFromUi(7, first));
    assert.equal(bridge.loadCriticalCommandQueue().entries.length, 0);
  });

  it('accepts delayed critical entries after a transient empty queue but keeps newer visibility and rejects truly stale entries', () => {
    const bridge = globalThis.__linkflowCreateRealDiskBridge();
    const ext = createRealExtensionInstance(bridge, 7);
    const send = (seq, action, values) => assert.ok(bridge.saveUiRuntimeCommandDetailed({
      generation: 7, uiInstanceId: 'ui', seq, action, updatedAtMs: 1000 + seq, ...values
    }).ok);
    send(10, 'UPDATE_POWER_MODE', { userLowPowerMode: true, uiVisible: false });
    send(11, 'SYNC_METRICS', { uiVisible: true });
    const readQueue = bridge.loadCriticalCommandQueue.bind(bridge);
    bridge.loadCriticalCommandQueue = () => RuntimeQueueMod.RuntimeCommandQueue.createEmptyQueue(7);
    ext.handleUiRuntimeCommand();
    bridge.loadCriticalCommandQueue = readQueue;
    assert.equal(ext.lastHandledCmdSeq, 11);
    assert.equal(ext.userLowPowerHint, false);
    ext.handleCriticalCommandQueue();
    assert.equal(ext.userLowPowerHint, true);
    assert.equal(ext.uiVisibleHint, true);
    assert.equal(ext.lastHandledCmdSeq, 11);
    send(9, 'UPDATE_AUTO_RECONNECT', { autoReconnectEnabled: false });
    ext.handleCriticalCommandQueue();
    assert.equal(ext.autoReconnectEnabled, true);
    const receipts = bridge.loadExtensionSnapshot().lastCommandReceipts;
    assert.deepEqual(receipts.map(r => [r.seq, r.outcome]), [[10, 'accepted'], [9, 'rejected']]);
    assert.match(receipts[1].reason, /^rejected_stale_seq:/);
  });

  it('returns terminal receipts for missing recovery executor and missing toggle value', () => {
    const bridge = globalThis.__linkflowCreateRealDiskBridge();
    const ext = createRealExtensionInstance(bridge, 7);
    const actions = ['TRIGGER_GRADED_RECOVERY', 'CONFIRM_BUSINESS_RECOVERY', 'UPDATE_AUTO_RECONNECT'];
    actions.forEach((action, i) => assert.ok(bridge.saveUiRuntimeCommandDetailed({
      generation: 7, uiInstanceId: 'ui', seq: i + 1, updatedAtMs: 1000 + i, action
    }).ok));
    ext.handleCriticalCommandQueue();
    ext.handleCriticalCommandQueue();
    const first = bridge.loadExtensionSnapshot().lastCommandReceipts;
    assert.deepEqual(first.map(r => [r.action, r.outcome]), actions.map(a => [a, 'rejected']));
    assert.ok(bridge.reclaimAckedCriticalCommandsFromUi(7, first));
    assert.equal(bridge.loadCriticalCommandQueue().entries.length, 0);
  });

  it('returns one negative receipt for a critical command overtaken by a higher sequence', () => {
    const bridge = globalThis.__linkflowCreateRealDiskBridge();
    const ext = createRealExtensionInstance(bridge, 7, { lastHandledUiInstanceId: 'ui', lastHandledCmdSeq: 11 });
    const stale = { seq: 10, generation: 7, uiInstanceId: 'ui', action: 'RESET_NETWORK', updatedAtMs: 1000 };
    assert.ok(bridge.saveUiRuntimeCommandDetailed(stale).ok);
    ext.handleCriticalCommandQueue();
    const first = bridge.loadExtensionSnapshot().lastCommandReceipts;
    assert.equal(first.length, 1);
    assert.equal(first[0].outcome, 'rejected');
    assert.match(first[0].reason, /^rejected_stale_seq:/);
    const writes = bridge._writesByPath.get(bridge.getExtensionSnapshotPath());
    ext.handleCriticalCommandQueue();
    assert.equal(bridge._writesByPath.get(bridge.getExtensionSnapshotPath()), writes);
    assert.ok(bridge.reclaimAckedCriticalCommandsFromUi(7, first));
    assert.equal(bridge.loadCriticalCommandQueue().entries.length, 0);
  });

  it('gates ConnectionController RETRYING on REAL Extension buildBaseSnapshot -> ProbeBridge -> Controller receipts (accepted, rejected, timeout, queue full)', async () => {
    const createWiredPair = (extOverrides = {}) => {
      const bridge = globalThis.__linkflowCreateRealDiskBridge();
      const sm = new StateMachineMod.ConnectionStateMachine();
      const gen = sm.beginConnecting('req_1', 'connect', 1000);
      sm.confirmConnected(gen, 42, true, true, 'connected', 1010);
      const rp = new ReconnectPolicyMod.ReconnectPolicy();
      rp.onUserStartRequested();
      rp.onConnectedSucceeded();

      const markers = [];
      const ctrl = new ControllerClass();
      ctrl.stateMachine = sm;
      ctrl.reconnectPolicy = rp;
      ctrl.activeCtrlGeneration = gen;
      ctrl.activeExtensionGeneration = 7;
      ctrl.uiInstanceId = 'ui_test_1';
      ctrl.cmdSeq = 0;
      ctrl.disposed = false;
      ctrl.manuallyStoppedOrRevoked = false;
      ctrl.autoReconnectEnabled = true;
      ctrl.outageStartedMs = 0;
      ctrl.pendingRecoveryCmd = null;
      ctrl.pendingRecoveryTimeoutId = -1;
      ctrl.onStatePushHook = null;
      ctrl.telemetry = {
        recordFakeConnectionDetected: () => {},
        recordMarker: (m) => markers.push(m)
      };
      ctrl.pushNotificationUpdate = async () => {};
      ctrl.scheduleBoundedRetry = () => {};
      ctrl.stopSessionInternal = async () => {};
      ctrl.probeService = { getBridge: () => bridge };

      const ext = createRealExtensionInstance(bridge, 7, extOverrides);
      // The controller delegates recovery only after the first live extension snapshot is visible.
      ext.captureAndPersistCoreMetrics('session_started');
      assert.equal(bridge.loadExtensionSnapshot().extensionAlive, true);
      return { bridge, ctrl, ext, sm, markers };
    };

    // 1. Accepted path via REAL Extension -> JSON -> ProbeBridge.loadExtensionSnapshot -> Controller
    const hAcc = createWiredPair({
      recoveryExecutor: {
        setAutoReconnectEnabled: () => {},
        getStats: () => ({ activeNetworkEpoch: 1 }),
        reportFault: () => ({ scheduled: true, tier: 'LEVEL_1_OUTBOUND_RESET', delayMs: 0 })
      }
    });
    await hAcc.ctrl.handleSuspectedFakeConnection('stall_no_rx', 'STALL');
    assert.equal(hAcc.sm.getState(), ProbeModels.ConnectionState.CONNECTED, 'must NOT enter RETRYING before Extension receipt');
    assert.equal(hAcc.ctrl.hasPendingRecoveryReceipt(), true);

    // Extension drains queue and persists REAL snapshot with canonical `lastCommandReceipts`
    hAcc.ext.handleCriticalCommandQueue();
    const loadedAccSnap = hAcc.bridge.loadExtensionSnapshot();
    assert.equal(hAcc.ctrl.reconcilePendingRecoveryReceipt(loadedAccSnap, Date.now()), true);
    assert.equal(hAcc.sm.getState(), ProbeModels.ConnectionState.RETRYING);
    assert.equal(hAcc.ctrl.hasPendingRecoveryReceipt(), false);
    // UI single-writer reclamation cleared the acked entry from ui_runtime_cmd_queue.json!
    assert.equal(hAcc.bridge.loadCriticalCommandQueue().entries.length, 0);

    // 2. Rejected path (Extension has autoReconnectEnabled=false -> persists REAL rejected receipt!)
    const hRej = createWiredPair({
      autoReconnectEnabled: false,
      recoveryExecutor: {
        setAutoReconnectEnabled: () => {},
        getStats: () => ({ activeNetworkEpoch: 1 }),
        reportFault: () => ({ scheduled: false, tier: 'NONE', delayMs: 0 })
      }
    });
    await hRej.ctrl.handleSuspectedFakeConnection('stall_rej', 'STALL');
    hRej.ext.handleCriticalCommandQueue();
    const loadedRejSnap = hRej.bridge.loadExtensionSnapshot();
    assert.equal(hRej.ctrl.reconcilePendingRecoveryReceipt(loadedRejSnap, Date.now()), true);
    assert.equal(hRej.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(hRej.sm.getSnapshot().errorCode, 'ERR_RECOVERY_CMD_REJECTED');

    // 3. Timeout path (Extension never drains -> no matching receipt after 8000ms)
    const hTo = createWiredPair();
    await hTo.ctrl.handleSuspectedFakeConnection('stall_to', 'STALL');
    const sentAt = hTo.ctrl.pendingRecoveryCmd.sentAtMs;
    assert.equal(hTo.ctrl.reconcilePendingRecoveryReceipt(hTo.bridge.loadExtensionSnapshot(), sentAt + 8001), true);
    assert.equal(hTo.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(hTo.sm.getSnapshot().errorCode, 'ERR_RECOVERY_RECEIPT_TIMEOUT');

    // 4. Queue full (16 unhandled entries in REAL queue file) -> immediate FAILED (ERR_CMD_QUEUE_FULL), NEVER drops oldest!
    const hFull = createWiredPair();
    for (let i = 1; i <= 16; i++) {
      assert.equal(
        hFull.bridge.saveUiRuntimeCommandDetailed({
          seq: 100 + i,
          uiInstanceId: 'ui_other',
          generation: 7,
          action: 'RESET_NETWORK',
          updatedAtMs: 2000 + i
        }).ok,
        true
      );
    }
    await hFull.ctrl.handleSuspectedFakeConnection('stall_full', 'STALL');
    assert.equal(hFull.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(hFull.sm.getSnapshot().errorCode, 'ERR_CMD_QUEUE_FULL');
    assert.equal(hFull.ctrl.hasPendingRecoveryReceipt(), false);
    assert.equal(hFull.bridge.loadCriticalCommandQueue().entries.length, 16, 'oldest unhandled entries must never be dropped');
  });

  it('serializes multi-card async widget sync by version so out-of-order disconnect never reverts card back to connected', async () => {
    const reg = new WidgetAdapterMod.ActiveWidgetFormRegistry(new MemoryStorage());
    reg.addFormId('card-1');
    reg.addFormId('card-2');
    const coord = new WidgetAdapterMod.WidgetSyncCoordinator(reg);

    const makePayload = (isConnected, statusText) => ({
      title: 'LinkFlow',
      statusText,
      scopeSummary: '华为浏览器',
      durationText: isConnected ? '00:02:00' : '00:00:00',
      primaryAction: isConnected ? 'disconnect' : 'connect',
      primaryActionLabel: isConnected ? '断开' : '连接',
      isConnected,
      isVerifying: false,
      isDark: true,
      updatedAtMs: Date.now()
    });

    const cardLastState = new Map();
    const callLog = [];
    let releaseFirstCard = null;
    const firstCardStarted = new Promise((resolve) => {
      // resolved when card-1 of CONNECTED begins
      releaseFirstCard = { notifyStarted: resolve, release: null };
    });
    const firstCardGate = new Promise((resolve) => {
      releaseFirstCard.release = resolve;
    });

    const slowConnectedUpdate = async (formId, payload) => {
      callLog.push(`${formId}:${payload.isConnected ? 'CONN' : 'DISC'}`);
      if (formId === 'card-1' && payload.isConnected) {
        releaseFirstCard.notifyStarted();
        await firstCardGate;
      }
      cardLastState.set(formId, payload.isConnected);
      return { ok: true, errorCode: 0 };
    };

    const fastDisconnectedUpdate = async (formId, payload) => {
      callLog.push(`${formId}:${payload.isConnected ? 'CONN' : 'DISC'}`);
      cardLastState.set(formId, payload.isConnected);
      return { ok: true, errorCode: 0 };
    };

    const pConn = coord.syncAsync(makePayload(true, '已连接'), slowConnectedUpdate, false);
    await firstCardStarted;

    // While CONNECTED is mid-flight on card-1 (before card-2!), user disconnects!
    const pDisc = coord.syncAsync(makePayload(false, '未连接'), fastDisconnectedUpdate, true);
    releaseFirstCard.release();

    await Promise.all([pConn, pDisc]);

    // BOTH cards MUST end in DISCONNECTED (false), and card-2 MUST NEVER have received stale CONNECTED!
    assert.equal(cardLastState.get('card-1'), false);
    assert.equal(cardLastState.get('card-2'), false);
    assert.equal(callLog.includes('card-2:CONN'), false, 'superseded CONNECTED pass must abort before touching card-2');
    assert.ok(callLog.includes('card-1:DISC'));
    assert.ok(callLog.includes('card-2:DISC'));
  });

  it('static wiring confirms Index background push reads fresh controller snapshot instead of stale page @State', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('syncBackgroundQuickSurfaceFromController('));
    assert.ok(indexSrc.includes('this.controller.syncOrReadStateForUi(fromPushHook)'));
    assert.equal(
      indexSrc.includes('if (this.uiVisible) {\n        this.syncRuntimeAndRefreshUi(true);\n      } else {\n        this.syncBackgroundQuickSurfaceFromController(false, true);'),
      true
    );
  });
});
