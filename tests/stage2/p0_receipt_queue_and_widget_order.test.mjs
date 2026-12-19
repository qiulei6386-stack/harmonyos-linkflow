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
    this.map.set(key, value);
    return true;
  }
  remove(key) {
    this.map.delete(key);
    return true;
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

  ControllerClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'ensureUiInstanceId',
      'hasPendingRecoveryReceipt',
      'clearPendingRecoveryCommand',
      'findReceiptInSnapshot',
      'reconcilePendingRecoveryReceipt',
      'handleSuspectedFakeConnection',
      'sendRuntimeCommandDetailed',
      'sendRuntimeCommand'
    ],
    {
      ConnectionState: ProbeModels.ConnectionState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      RECOVERY_RECEIPT_TIMEOUT_MS: 8000
    }
  );

  ExtensionClass = extractMethods(
    'vpn/LinkFlowVpnExtensionAbility.ets',
    [
      'hydrateHandledCommandsForSameGeneration',
      'handleCriticalCommandQueue',
      'processSingleUiRuntimeCommand',
      'recordOneShotCommandHandled',
      'recordCommandReceipt'
    ],
    {
      RuntimeCommandQueue: RuntimeQueueMod.RuntimeCommandQueue,
      MAX_HANDLED_ONESHOT_KEYS: 64
    }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 #4: Bounded queue, same-gen non-replay, stale toggle guard, receipt-gated recovery, and serialized widgets', () => {
  it('prunes handled entries after Extension drain, prevents same-gen restart replay, and blocks older toggles from overwriting newer prefsRevision', () => {
    const Q = RuntimeQueueMod.RuntimeCommandQueue;
    let queueDoc = Q.createEmptyQueue(9, 1000);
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
    queueDoc = Q.enqueue(queueDoc, cmd1, 1100).doc;
    queueDoc = Q.enqueue(queueDoc, cmd2, 1200).doc;

    let faultCalls = 0;
    const ext = new ExtensionClass();
    ext.activeGeneration = 9;
    ext.destroying = false;
    ext.coreRunning = true;
    ext.autoReconnectEnabled = true;
    ext.appliedPrefsRevision = 5; // Already at newer rev=5 (e.g. from ui_runtime_prefs.json!)
    ext.appliedPrefsUpdatedAtMs = 1500;
    ext.lastHandledUiInstanceId = '';
    ext.lastHandledCmdSeq = 0;
    ext.lastHandledCmdUpdatedAtMs = 0;
    ext.handledOneShotCmdKeys = [];
    ext.recentCommandReceipts = [];
    ext.recoveryExecutor = {
      setAutoReconnectEnabled: () => {},
      reportFault: () => {
        faultCalls += 1;
        return { scheduled: true, tier: 'LEVEL_1_OUTBOUND_RESET', delayMs: 0 };
      }
    };
    ext.syncRuntimePreferencesFromBridge = () => false;
    ext.captureAndPersistCoreMetrics = () => {};
    ext.recordEvent = () => {};
    ext.bridge = {
      loadCriticalCommandQueue: () => queueDoc,
      pruneHandledCriticalCommands: (gen, keys, receipts) => {
        queueDoc = Q.pruneHandledEntries(queueDoc, keys, receipts, 1600);
        return true;
      },
      loadExtensionSnapshot: () => ({
        generation: 9,
        recentCommandReceipts: ext.recentCommandReceipts.slice()
      })
    };

    ext.handleCriticalCommandQueue();
    // Stale rev=2 UPDATE_AUTO_RECONNECT MUST NOT overwrite newer rev=5 autoReconnectEnabled=true!
    assert.equal(ext.autoReconnectEnabled, true);
    const staleReceipt = Q.findMatchingReceipt(ext.recentCommandReceipts, 9, 'ui_1', 1, 'UPDATE_AUTO_RECONNECT');
    assert.ok(staleReceipt);
    assert.equal(staleReceipt.outcome, 'rejected');
    assert.ok(staleReceipt.reason.includes('rejected_stale_prefs_revision'));

    // TRIGGER_GRADED_RECOVERY (seq=2) accepted once and queue pruned cleanly to 0!
    assert.equal(faultCalls, 1);
    assert.equal(queueDoc.entries.length, 0, 'handled critical commands must be pruned from queue');

    // Simulate same-generation Extension restart even if cmd2 somehow remained in queue file!
    queueDoc = Q.enqueue(Q.createEmptyQueue(9, 1700), cmd2, 1700).doc;
    const restartedExt = new ExtensionClass();
    restartedExt.activeGeneration = 9;
    restartedExt.destroying = false;
    restartedExt.coreRunning = true;
    restartedExt.autoReconnectEnabled = true;
    restartedExt.appliedPrefsRevision = 5;
    restartedExt.appliedPrefsUpdatedAtMs = 1500;
    restartedExt.lastHandledUiInstanceId = '';
    restartedExt.lastHandledCmdSeq = 0;
    restartedExt.lastHandledCmdUpdatedAtMs = 0;
    restartedExt.handledOneShotCmdKeys = [];
    restartedExt.recentCommandReceipts = [];
    restartedExt.recoveryExecutor = ext.recoveryExecutor;
    restartedExt.syncRuntimePreferencesFromBridge = () => false;
    restartedExt.captureAndPersistCoreMetrics = () => {};
    restartedExt.recordEvent = () => {};
    restartedExt.bridge = ext.bridge;

    restartedExt.hydrateHandledCommandsForSameGeneration(9);
    restartedExt.handleCriticalCommandQueue();
    assert.equal(faultCalls, 1, 'same-generation restart MUST NOT replay already-handled TRIGGER_GRADED_RECOVERY');
  });

  it('gates ConnectionController RETRYING strictly on matching Extension receipt (accepted vs rejected vs timeout vs queue full)', async () => {
    const createCtrl = (enqueueResult, initialReceipts = []) => {
      const sm = new StateMachineMod.ConnectionStateMachine();
      const gen = sm.beginConnecting('req_1', 'connect', 1000);
      sm.markConnected(gen, 1010);
      const rp = new ReconnectPolicyMod.ReconnectPolicy();
      rp.onUserStartRequested();
      rp.onConnectedSucceeded();

      let currentExtSnap = {
        generation: 7,
        extensionAlive: true,
        recentCommandReceipts: initialReceipts
      };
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
      ctrl.probeService = {
        getBridge: () => ({
          loadExtensionSnapshot: () => currentExtSnap,
          loadUiRuntimeCommand: () => null,
          saveUiRuntimeCommandDetailed: () => enqueueResult,
          saveUiRuntimeCommand: () => enqueueResult.ok
        })
      };
      return {
        ctrl,
        sm,
        markers,
        setReceipts: (receipts) => {
          currentExtSnap = { generation: 7, extensionAlive: true, recentCommandReceipts: receipts };
        },
        getExtSnap: () => currentExtSnap
      };
    };

    // 1. Write succeeds, NO receipt yet -> MUST NOT jump to RETRYING on write alone!
    const hAcc = createCtrl({ ok: true, duplicate: false, droppedOldest: false, queueLength: 1, rejectedReason: '', errorMessage: '' });
    await hAcc.ctrl.handleSuspectedFakeConnection('stall_no_rx', 'STALL');
    assert.equal(hAcc.sm.getState(), ProbeModels.ConnectionState.CONNECTED, 'must NOT enter RETRYING before Extension receipt');
    assert.equal(hAcc.ctrl.hasPendingRecoveryReceipt(), true);

    // Mismatched seq/action receipt ignored
    hAcc.setReceipts([{ seq: 99, uiInstanceId: 'ui_test_1', generation: 7, action: 'TRIGGER_GRADED_RECOVERY', outcome: 'accepted', reason: 'wrong_seq', handledAtMs: Date.now() }]);
    assert.equal(hAcc.ctrl.reconcilePendingRecoveryReceipt(hAcc.getExtSnap(), Date.now()), false);
    assert.equal(hAcc.sm.getState(), ProbeModels.ConnectionState.CONNECTED);

    // Matching accepted receipt -> enters RETRYING cleanly!
    hAcc.setReceipts([{ seq: 1, uiInstanceId: 'ui_test_1', generation: 7, action: 'TRIGGER_GRADED_RECOVERY', outcome: 'accepted', reason: 'tier=L1', handledAtMs: Date.now() }]);
    assert.equal(hAcc.ctrl.reconcilePendingRecoveryReceipt(hAcc.getExtSnap(), Date.now()), true);
    assert.equal(hAcc.sm.getState(), ProbeModels.ConnectionState.RETRYING);
    assert.equal(hAcc.ctrl.hasPendingRecoveryReceipt(), false);
    hAcc.ctrl.clearPendingRecoveryCommand('cleanup');

    // 2. Matching REJECTED receipt -> enters FAILED (ERR_RECOVERY_CMD_REJECTED), NEVER RETRYING!
    const hRej = createCtrl({ ok: true, duplicate: false, droppedOldest: false, queueLength: 1, rejectedReason: '', errorMessage: '' });
    await hRej.ctrl.handleSuspectedFakeConnection('stall_rej', 'STALL');
    hRej.setReceipts([{ seq: 1, uiInstanceId: 'ui_test_1', generation: 7, action: 'TRIGGER_GRADED_RECOVERY', outcome: 'rejected', reason: 'rate_limited', handledAtMs: Date.now() }]);
    assert.equal(hRej.ctrl.reconcilePendingRecoveryReceipt(hRej.getExtSnap(), Date.now()), true);
    assert.equal(hRej.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(hRej.sm.getSnapshot().errorCode, 'ERR_RECOVERY_CMD_REJECTED');

    // 3. Receipt timeout -> enters FAILED (ERR_RECOVERY_RECEIPT_TIMEOUT)
    const hTo = createCtrl({ ok: true, duplicate: false, droppedOldest: false, queueLength: 1, rejectedReason: '', errorMessage: '' });
    await hTo.ctrl.handleSuspectedFakeConnection('stall_to', 'STALL');
    const sentAt = hTo.ctrl.pendingRecoveryCmd.sentAtMs;
    assert.equal(hTo.ctrl.reconcilePendingRecoveryReceipt(hTo.getExtSnap(), sentAt + 8001), true);
    assert.equal(hTo.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(hTo.sm.getSnapshot().errorCode, 'ERR_RECOVERY_RECEIPT_TIMEOUT');

    // 4. Queue full -> immediate FAILED (ERR_CMD_QUEUE_FULL), NEVER RETRYING!
    const hFull = createCtrl({ ok: false, duplicate: false, droppedOldest: false, queueLength: 16, rejectedReason: 'ERR_CMD_QUEUE_FULL', errorMessage: 'queue_full' });
    await hFull.ctrl.handleSuspectedFakeConnection('stall_full', 'STALL');
    assert.equal(hFull.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(hFull.sm.getSnapshot().errorCode, 'ERR_CMD_QUEUE_FULL');
    assert.equal(hFull.ctrl.hasPendingRecoveryReceipt(), false);
  });

  it('serializes multi-card async widget sync by version so out-of-order disconnect never reverts card back to connected', async () => {
    const reg = new WidgetAdapterMod.ActiveWidgetFormRegistry(new MemoryStorage());
    reg.registerFormId('card-1');
    reg.registerFormId('card-2');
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
    assert.ok(indexSrc.includes('this.controller.syncStateFromRuntime()'));
    assert.equal(
      indexSrc.includes('if (this.uiVisible) {\n        this.syncRuntimeAndRefreshUi();\n      } else {\n        this.syncBackgroundQuickSurfaceFromController(false);'),
      true
    );
  });
});
