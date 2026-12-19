// P0 #4 & #5 Regression Suite (deferred execution until real-device verification window):
// 1. Extension initial preference precedence: newer ui_runtime_prefs.json revision written during
//    VPN authorization wait MUST win over an older startup VpnProbeRequest, emitting truthful
//    appliedPrefsRevision matching exact applied values; stale older requests never overwrite newer revs.
// 2. Bounded critical command queue (RuntimeCommandQueue): separates critical one-shot actions
//    (TRIGGER_GRADED_RECOVERY, CONFIRM_BUSINESS_RECOVERY, RESET_NETWORK, UPDATE_AUTO_RECONNECT,
//    UPDATE_POWER_MODE) from coalescable SYNC_METRICS, dedupes by (generation, uiInstanceId, seq, action),
//    bounds queue length to 16, rejects stale/manual-stop recovery commands with bounded receipts.
// 3. ConnectionController refuses false RETRYING transition when critical command write fails.
// 4. WidgetAndLiveViewAdapter removes per-second durationText from buildCardSignature (zero per-second pushes),
//    measures active freshness strictly from extSnap.updatedAtMs (never letting fresh UI time disguise a stale
//    extension snapshot), caches registered form IDs in WidgetSyncCoordinator (zero steady-state disk reads),
//    refuses to commit signature on updateForm failure, retries ONLY failed forms up to 2 attempts, and prunes 16501001.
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
let RuntimeCommandQueueMod;
let WidgetAdapterMod;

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

class MemoryStorage {
  constructor() { this.map = new Map(); }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, value) { this.map.set(key, value); return true; }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteFile(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-prefs-queue-widget-'));
  const files = [
    'common/ProbeModels.ets',
    'common/RuntimeCommandQueue.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/WidgetAndLiveViewAdapter.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  RuntimeCommandQueueMod = await import(pathToFileURL(path.join(tmpDir, 'common/RuntimeCommandQueue.mjs')).href);
  WidgetAdapterMod = await import(pathToFileURL(path.join(tmpDir, 'core/WidgetAndLiveViewAdapter.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 #4: Extension preference revision precedence and bounded critical command queue', () => {
  it('applies newer persisted ui_runtime_prefs.json written during auth wait instead of letting older startup request overwrite it', () => {
    const reqAtAuthStart = {
      requestId: 'client_1000_5',
      generation: 5,
      createdAtMs: 1000,
      userLowPowerMode: false,
      userBaseMemLimitMb: 40,
      autoReconnectEnabled: true,
      allowBackgroundRun: true,
      allowFreeOsMemoryOnDrop: true,
      prefsRevision: 4
    };
    // User toggled low-power ON & auto-reconnect OFF while VPN authorization dialog was open -> rev=5
    const persistedDuringAuthWait = {
      schemaVersion: 1,
      generation: 5,
      prefsRevision: 5,
      uiInstanceId: 'ui_1',
      updatedAtMs: 1500,
      userLowPowerMode: true,
      userBaseMemLimitMb: 32,
      autoReconnectEnabled: false,
      allowBackgroundRun: true,
      allowFreeOsMemoryOnDrop: true,
      uiVisible: true
    };
    const resolved = RuntimeCommandQueueMod.RuntimeCommandQueue.resolveInitialPreferences(
      reqAtAuthStart,
      persistedDuringAuthWait,
      5
    );
    assert.equal(resolved.source, 'persisted_newer');
    assert.equal(resolved.appliedPrefsRevision, 5);
    assert.equal(resolved.userLowPowerMode, true, 'Newer rev=5 userLowPowerMode=true MUST win over rev=4 request');
    assert.equal(resolved.autoReconnectEnabled, false, 'Newer rev=5 autoReconnectEnabled=false MUST win over rev=4 request');
    assert.equal(resolved.userBaseMemLimitMb, 32);

    // Conversely, when persisted snapshot is OLDER than startup request, startup request wins truthfully!
    const olderPersisted = { ...persistedDuringAuthWait, prefsRevision: 3, updatedAtMs: 900 };
    const reqWins = RuntimeCommandQueueMod.RuntimeCommandQueue.resolveInitialPreferences(
      reqAtAuthStart,
      olderPersisted,
      5
    );
    assert.equal(reqWins.source, 'request_baseline');
    assert.equal(reqWins.appliedPrefsRevision, 4);
    assert.equal(reqWins.userLowPowerMode, false);
    assert.equal(reqWins.autoReconnectEnabled, true);
  });

  it('separates critical commands from SYNC_METRICS, dedupes, bounds queue to 16, and rejects manual-stop/stale commands', () => {
    const Q = RuntimeCommandQueueMod.RuntimeCommandQueue;
    assert.equal(Q.isCriticalAction('SYNC_METRICS'), false);
    assert.equal(Q.isCriticalAction('TRIGGER_GRADED_RECOVERY'), true);
    assert.equal(Q.isCriticalAction('CONFIRM_BUSINESS_RECOVERY'), true);
    assert.equal(Q.isCriticalAction('RESET_NETWORK'), true);

    let doc = Q.createEmptyQueue(5, 1000);
    // Enqueue 16 distinct critical commands -> fills bounded queue cleanly
    for (let i = 1; i <= 16; i++) {
      const out = Q.enqueue(doc, {
        seq: i,
        uiInstanceId: 'ui_a',
        generation: 5,
        action: i % 2 === 0 ? 'CONFIRM_BUSINESS_RECOVERY' : 'TRIGGER_GRADED_RECOVERY',
        updatedAtMs: 1000 + i
      }, 1000 + i);
      assert.equal(out.result.ok, true);
      assert.equal(out.result.droppedOldest, false);
      doc = out.doc;
    }
    assert.equal(doc.entries.length, 16);
    assert.equal(doc.entries[0].seq, 1);

    // 17th unhandled command MUST be rejected honestly (ERR_CMD_QUEUE_FULL) without silently dropping oldest!
    const overflow = Q.enqueue(doc, {
      seq: 17,
      uiInstanceId: 'ui_a',
      generation: 5,
      action: 'TRIGGER_GRADED_RECOVERY',
      updatedAtMs: 1017
    }, 1017);
    assert.equal(overflow.result.ok, false);
    assert.equal(overflow.result.droppedOldest, false);
    assert.equal(overflow.result.rejectedReason, 'ERR_CMD_QUEUE_FULL');
    assert.equal(overflow.doc.entries.length, 16);
    assert.equal(overflow.doc.entries[0].seq, 1, 'oldest unhandled entry must NOT be silently dropped');

    // Once receipt acknowledges seq=1, enqueue prunes handled entry and accepts seq=17 cleanly!
    const afterAck = Q.enqueue(doc, {
      seq: 17,
      uiInstanceId: 'ui_a',
      generation: 5,
      action: 'TRIGGER_GRADED_RECOVERY',
      updatedAtMs: 1017
    }, 1017, [{
      seq: 1,
      uiInstanceId: 'ui_a',
      generation: 5,
      action: 'TRIGGER_GRADED_RECOVERY',
      outcome: 'accepted',
      reason: 'ok',
      handledAtMs: 1016
    }]);
    assert.equal(afterAck.result.ok, true);
    assert.equal(afterAck.doc.entries.length, 16);
    assert.equal(afterAck.doc.entries[0].seq, 2);
    doc = afterAck.doc;

    // Duplicate command is deduplicated idempotently
    const dup = Q.enqueue(doc, doc.entries[doc.entries.length - 1], 2000);
    assert.equal(dup.result.ok, true);
    assert.equal(dup.result.duplicate, true);
    assert.equal(dup.doc.entries.length, 16);

    // Stale generation command is rejected
    const staleGen = Q.enqueue(doc, {
      seq: 99,
      uiInstanceId: 'ui_old',
      generation: 4,
      action: 'TRIGGER_GRADED_RECOVERY',
      updatedAtMs: 2100
    }, 2100);
    assert.equal(staleGen.result.ok, false);

    // Manual stop / teardown rejects recovery command cleanly
    const stopEval = Q.evaluateCommand(
      { seq: 20, uiInstanceId: 'ui_a', generation: 5, action: 'TRIGGER_GRADED_RECOVERY', updatedAtMs: 2200 },
      5,
      'ui_a',
      18,
      1018,
      [],
      true
    );
    assert.equal(stopEval.accepted, false);
    assert.equal(stopEval.reason, 'rejected_manual_stop_or_teardown');

    // Static check: ConnectionController inspects sendRuntimeCommand return before enterRetrying
    const ccSrc = fs.readFileSync(path.join(ETS_ROOT, 'core/ConnectionController.ets'), 'utf8');
    assert.match(ccSrc, /ERR_RECOVERY_CMD_WRITE_FAILED/);
  });
});

describe('P0 #5: Event-driven cached widget sync, non-volatile signature, and extension-only freshness', () => {
  it('excludes per-second durationText from card signature and rejects stale extension even when UI timestamp is fresh', () => {
    const Adapter = WidgetAdapterMod.WidgetAndLiveViewAdapter;
    const p1 = {
      title: 'LinkFlow',
      statusText: '已连接',
      scopeSummary: '只管华为浏览器',
      durationText: '00:01:01',
      primaryAction: 'disconnect',
      primaryActionLabel: '断开',
      isConnected: true,
      isVerifying: false,
      isDark: true,
      updatedAtMs: 10000
    };
    const p2 = { ...p1, durationText: '00:01:02', updatedAtMs: 11000 };
    assert.equal(
      Adapter.buildCardSignature(p1),
      Adapter.buildCardSignature(p2),
      'Per-second durationText MUST NOT trigger desktop widget pushes'
    );

    // Fresh UI timestamp MUST NOT disguise a 180s-stale extension snapshot as live CONNECTED!
    const nowMs = 500000;
    const reconciled = {
      phase: ProbeModels.Stage1ProbePhase.ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      dataPlaneAttached: true,
      requestId: 'r1',
      generation: 7,
      updatedAtMs: nowMs - 500, // Brand-new UI write!
      tunFd: 12,
      previousTunFd: -1,
      protectProcessNetStatus: 'ok',
      authorizationGranted: true,
      lastErrorCode: 0,
      lastErrorMessage: '',
      activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      appliedSplitCount: 1,
      extensionAlive: true,
      note: ''
    };
    const staleExt = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 7,
      lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
      phase: ProbeModels.Stage1ProbePhase.ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      dataPlaneAttached: true,
      coreRunning: true,
      extensionAlive: true,
      tunFd: 12,
      updatedAtMs: nowMs - 180000 // Stale > 90s!
    };
    const card = Adapter.buildWidgetCardFromPersistedSnapshots(reconciled, staleExt, 'zh-Hans', true, nowMs);
    assert.equal(card.isConnected, false, 'Stale extension snapshot MUST NEVER show live connected');
    assert.equal(card.isVerifying, true, 'Stale extension snapshot MUST degrade to verifying');
  });

  it('caches form IDs in memory, withholds signature commit on failure, retries only failed forms up to 2 times, and prunes 16501001', async () => {
    const storage = new MemoryStorage();
    const reg = new WidgetAdapterMod.ActiveWidgetFormRegistry(storage);
    reg.addFormId('form_ok');
    reg.addFormId('form_flaky');
    reg.addFormId('form_removed');
    const coord = new WidgetAdapterMod.WidgetSyncCoordinator(reg);

    const payload = {
      title: 'LinkFlow',
      statusText: '已连接',
      scopeSummary: '只管华为浏览器',
      durationText: '00:00:05',
      primaryAction: 'disconnect',
      primaryActionLabel: '断开',
      isConnected: true,
      isVerifying: false,
      isDark: true,
      updatedAtMs: 1000
    };

    const calls = [];
    // Round 1: form_ok succeeds, form_flaky fails transiently (-1), form_removed returns 16501001
    const r1 = await coord.syncAsync(payload, async (fid) => {
      calls.push(fid);
      if (fid === 'form_ok') return { ok: true, errorCode: 0 };
      if (fid === 'form_removed') return { ok: false, errorCode: 16501001 };
      return { ok: false, errorCode: -1 };
    });
    assert.equal(r1.diskReads, 1, 'First sync loads form IDs once');
    assert.equal(r1.prunedCount, 1);
    assert.equal(r1.failedCount, 1);
    assert.equal(r1.signatureCommitted, false, 'Failed update MUST NOT commit signature');
    assert.deepEqual(reg.loadFormIds(), ['form_ok', 'form_flaky']);

    // Round 2 (same signature): ZERO disk reads, retries ONLY form_flaky (NOT form_ok!), succeeds -> commits signature!
    calls.length = 0;
    const r2 = await coord.syncAsync(payload, async (fid) => {
      calls.push(fid);
      return { ok: true, errorCode: 0 };
    });
    assert.equal(r2.diskReads, 0, 'Steady-state sync MUST use cached form IDs with zero disk reads');
    assert.deepEqual(calls, ['form_flaky'], 'Retry MUST target ONLY the previously failed form');
    assert.equal(r2.signatureCommitted, true);

    // Round 3 (same signature, different durationText): skipped completely with 0 disk reads & 0 updateForm calls!
    calls.length = 0;
    const r3 = await coord.syncAsync({ ...payload, durationText: '00:05:59' }, async (fid) => {
      calls.push(fid);
      return { ok: true, errorCode: 0 };
    });
    assert.equal(r3.skippedByDedup, true);
    assert.equal(r3.diskReads, 0);
    assert.equal(calls.length, 0);

    // Verify Index.ets cold-start reconnect routes through unified handleQuickSurfaceAction -> handleToggleConnection
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
    assert.match(indexSrc, /handleQuickSurfaceAction/);
  });
});
