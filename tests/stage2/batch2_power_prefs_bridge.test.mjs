// Batch 2 Regression Suite (Keep-Alive, Power Preference Persistence, Atomic Mergeable IPC Bridge):
// 1. Cold start, new session, L2 hot-restart, and L3 TUN rebuild preserve userLowPowerMode
//    (both explicit request.userLowPowerMode and legacy desiredPowerMode='power_save') on tick 1,
//    keeping transient system thermal throttle completely separate.
// 2. ProbeBridge independent ui_runtime_prefs.json merges sibling preferences without clobbering
//    and survives trailing SYNC_METRICS overwrites of ui_runtime_command.json.
// 3. ConnectionController scopes power dedup by session generation, checks write failure without
//    falsely marking preferences delivered, and retries cleanly on next evaluation.
// 4. Extension deduplicates one-shot commands by (uiInstanceId, generation, seq, action), rejects
//    stale generations, emits appliedPrefsRevision / lastHandledCmdSeq receipts, and honors manual
//    stop / destroying priority.
// 5. Static subpages and screen-off do not run foreground telemetry refresh timers.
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
let EventLogBufferMod;
let PowerPolicyMod;
let PowerSchedulerMod;
let RuntimeCommandQueueMod;
let ExtHarnessClass;
let CtrlPowerHarnessClass;
let BridgeMergeHarnessClass;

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-batch2-'));
  const mModels = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  const mEvents = transpileRelFile('common/VpnEventProtocol.ets', tmpDir);
  const mQueue = transpileRelFile('common/RuntimeCommandQueue.ets', tmpDir);
  const mBuf = transpileRelFile('common/EventLogBuffer.ets', tmpDir);
  const mPower = transpileRelFile('core/PowerPolicyEngine.ets', tmpDir);
  const mSched = transpileRelFile('core/PowerDrivenRefreshScheduler.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(mModels).href);
  const { VPN_EVENT_CODE_POWER_APPLIED } = await import(pathToFileURL(mEvents).href);
  RuntimeCommandQueueMod = await import(pathToFileURL(mQueue).href);
  EventLogBufferMod = await import(pathToFileURL(mBuf).href);
  PowerPolicyMod = await import(pathToFileURL(mPower).href);
  PowerSchedulerMod = await import(pathToFileURL(mSched).href);

  BridgeMergeHarnessClass = extractMethods(
    'common/ProbeBridge.ets',
    ['getUiRuntimePrefsPath', 'loadRuntimePreferences', 'saveRuntimePreferences', 'mergeRuntimePreferences'],
    {
      createDefaultRuntimePreferenceSnapshot: ProbeModels.createDefaultRuntimePreferenceSnapshot,
      LOG_DOMAIN: 0xD001,
      LOG_TAG: 'TestBridge',
      hilog: { warn: () => {}, error: () => {}, info: () => {} }
    }
  );

  ExtHarnessClass = extractMethods(
    'vpn/LinkFlowVpnExtensionAbility.ets',
    [
      'resolveInitialUserPreferences',
      'syncRuntimePreferencesFromBridge',
      'handleRuntimePreferenceUpdate',
      'recordOneShotCommandHandled',
      'recordCommandReceipt',
      'handleCriticalCommandQueue',
      'handleUiRuntimeCommand',
      'processSingleUiRuntimeCommand',
      'reevaluateExtensionPowerPolicy'
    ],
    {
      MAX_HANDLED_ONESHOT_KEYS: 64,
      VPN_EVENT_CODE_POWER_APPLIED,
      RuntimeCommandQueue: RuntimeCommandQueueMod.RuntimeCommandQueue,
      PowerPolicyEngine: PowerPolicyMod.PowerPolicyEngine,
      NativeCoreAdapter: {
        getCoreMetrics: () => ({
          sessionId: 11,
          running: true,
          tunChannelAlive: true,
          tunRxBytes: 0,
          tunTxBytes: 0,
          protectSuccess: 1,
          protectFailure: 0
        }),
        updatePowerMode: (mode) => {
          ExtHarnessClass.__appliedModes.push(mode);
          return { ok: true, running: true, errorCode: '', detail: mode };
        },
        notifyNetworkChange: (netType, netId, avail) => {
          ExtHarnessClass.__netResets.push({ netType, netId, avail });
          return { ok: true, running: true, errorCode: '', detail: 'ok' };
        }
      },
      commonEventManager: { Support: { COMMON_EVENT_SCREEN_OFF: 'SCREEN_OFF', COMMON_EVENT_SCREEN_ON: 'SCREEN_ON' } },
      power: { isActive: () => true, getPowerMode: () => 600 },
      thermal: { getLevel: () => ExtHarnessClass.__thermalLevel }
    }
  );
  ExtHarnessClass.__appliedModes = [];
  ExtHarnessClass.__netResets = [];
  ExtHarnessClass.__thermalLevel = 0;

  CtrlPowerHarnessClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'ensureUiInstanceId',
      'getTargetExtensionGeneration',
      'persistRuntimePreferencePatch',
      'sendRuntimeCommand',
      'setLowPowerMode',
      'setAutoReconnectEnabled',
      'evaluateAndNotifyPowerPolicy',
      'hasPendingRuntimePrefFailure',
      'getLastRuntimePrefWriteError'
    ],
    {
      PowerPolicyEngine: PowerPolicyMod.PowerPolicyEngine
    }
  );
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function createInMemoryBridge(failWrites = false) {
  const b = new BridgeMergeHarnessClass();
  b.baseDir = '/mem/stage1_probe';
  b._files = new Map();
  b._failWrites = failWrites;
  b.readTextSafe = (p) => (b._files.has(p) ? b._files.get(p) : null);
  b.writeAtomicText = (p, content) => {
    if (b._failWrites) return false;
    b._files.set(p, content);
    return true;
  };
  b.saveUiRuntimeCommand = (cmd) => {
    if (b._failWrites) return false;
    b._files.set('/mem/stage1_probe/ui_runtime_command.json', JSON.stringify(cmd));
    return true;
  };
  b.loadUiRuntimeCommand = () => {
    const raw = b._files.get('/mem/stage1_probe/ui_runtime_command.json');
    return raw ? JSON.parse(raw) : null;
  };
  b.loadCriticalCommandQueue = () => ({ schemaVersion: 1, generation: 0, entries: [], updatedAtMs: 0 });
  b.setLogFlushIntervalMs = () => {};
  return b;
}

function createExtInstance(bridge, gen = 1) {
  const ext = new ExtHarnessClass();
  ext.bridge = bridge;
  ext.destroying = false;
  ext.coreRunning = true;
  ext.activeGeneration = gen;
  ext.userLowPowerHint = false;
  ext.activeMemLimitMb = 40;
  ext.autoReconnectEnabled = true;
  ext.allowBackgroundRun = true;
  ext.allowFreeOsMemoryOnDrop = true;
  ext.uiVisibleHint = true;
  ext.isPhysicalNetAvailable = true;
  ext.appliedPrefsRevision = 0;
  ext.lastHandledCmdSeq = 0;
  ext.lastHandledCmdAction = '';
  ext.lastHandledUiInstanceId = '';
  ext.lastHandledCmdUpdatedAtMs = 0;
  ext.handledOneShotCmdKeys = [];
  ext.recentCommandReceipts = [];
  ext.lastPowerScenario = 'FOREGROUND_VISIBLE';
  ext.lastEffectivePowerCommand = 'normal';
  ext.lastThermalLevel = 0;
  ext.prevObservedCoreSessionId = 11;
  ext.prevObservedRxBytes = 0;
  ext.prevObservedTxBytes = 0;
  ext.lastTrafficActiveAtMs = 0;
  ext.screenOffCooldownStep = 0;
  ext.lastScreenOffTimerDeferralMs = 0;
  ext._events = [];
  ext._stateEvents = [];
  ext.publishStateEvent = (code, note) => { ext._stateEvents.push({ code, note }); };
  ext._metricSyncs = [];
  ext._autoReconnectCalls = [];
  ext.recoveryExecutor = {
    setAutoReconnectEnabled: (v) => { ext._autoReconnectCalls.push(v); }
  };
  ext.recordEvent = (_cat, _lvl, _code, msg) => { ext._events.push(msg); };
  ext.cancelScreenOffIdleCooldown = () => {};
  ext.scheduleScreenOffIdleCooldown = () => {};
  ext.captureAndPersistCoreMetrics = (reason) => { ext._metricSyncs.push(reason); return true; };
  return ext;
}

describe('Batch 2: Power & Auto-Reconnect Mergeable Preference Persistence and Extension First-Tick Sync', () => {
  it('updates the Go memory base once even when thermal throttling keeps the same power mode', () => {
    const ext = createExtInstance(createInMemoryBridge(), 10);
    ExtHarnessClass.__appliedModes = [];
    ExtHarnessClass.__thermalLevel = 4;
    try {
      ext.activeMemLimitMb = 32;
      ext.userLowPowerHint = true;
      ext.reevaluateExtensionPowerPolicy('session_started');
      ext.activeMemLimitMb = 40;
      ext.userLowPowerHint = false;
      ext.reevaluateExtensionPowerPolicy('ui_power_hint');
      ext.reevaluateExtensionPowerPolicy('ui_power_hint');
      assert.deepEqual(ExtHarnessClass.__appliedModes, ['power_save', 'power_save:base=40']);
      ExtHarnessClass.__thermalLevel = 0;
      ext.reevaluateExtensionPowerPolicy('thermal_cb:0');
      assert.equal(ExtHarnessClass.__appliedModes.at(-1), 'normal');
    } finally {
      ExtHarnessClass.__thermalLevel = 0;
    }
  });

  it('startup, L2 restart, and L3 rebuild apply userLowPowerMode on tick 1 without folding thermal throttling into user preference', () => {
    ExtHarnessClass.__appliedModes = [];
    ExtHarnessClass.__thermalLevel = 0;
    const bridge = createInMemoryBridge();
    const ext = createExtInstance(bridge, 10);

    // Case A: Legacy desiredPowerMode='power_save' without explicit boolean still enables userLowPowerHint
    ext.resolveInitialUserPreferences({
      generation: 10,
      desiredPowerMode: 'power_save',
      memLimitMb: 32,
      autoReconnectEnabled: false
    }, 10);
    assert.equal(ext.userLowPowerHint, true);
    assert.equal(ext.activeMemLimitMb, 32);
    assert.equal(ext.autoReconnectEnabled, false);

    // Tick 1 on session_started applies power_save immediately
    ext.reevaluateExtensionPowerPolicy('session_started');
    assert.equal(ExtHarnessClass.__appliedModes.at(-1), 'power_save');

    // L3 TUN rebuild and L2 core hot-restart force re-application on first tick even if mode string stayed identical
    const countBeforeRebuild = ExtHarnessClass.__appliedModes.length;
    ext.reevaluateExtensionPowerPolicy('tunnel_rebuilt');
    ext.reevaluateExtensionPowerPolicy('core_restarted');
    assert.equal(ExtHarnessClass.__appliedModes.length, countBeforeRebuild + 2);
    assert.equal(ext._stateEvents.length, 3);

    // Case B: User has low-power OFF, temporary thermal spike throttles to power_save, then recovers to normal
    const extNormal = createExtInstance(createInMemoryBridge(), 11);
    extNormal.resolveInitialUserPreferences({
      generation: 11,
      desiredPowerMode: 'normal',
      userLowPowerMode: false,
      userBaseMemLimitMb: 40
    }, 11);
    assert.equal(extNormal.userLowPowerHint, false);

    ExtHarnessClass.__thermalLevel = 4;
    extNormal.reevaluateExtensionPowerPolicy('thermal_cb:4');
    assert.equal(ExtHarnessClass.__appliedModes.at(-1), 'power_save');
    assert.equal(extNormal.userLowPowerHint, false, 'Transient thermal spike must NOT mutate userLowPowerHint');

    ExtHarnessClass.__thermalLevel = 0;
    extNormal.reevaluateExtensionPowerPolicy('thermal_cb:0');
    assert.equal(ExtHarnessClass.__appliedModes.at(-1), 'normal');
  });

  it('ProbeBridge ui_runtime_prefs.json preserves userLowPowerMode and autoReconnectEnabled even when SYNC_METRICS overwrites ui_runtime_command.json', () => {
    ExtHarnessClass.__appliedModes = [];
    ExtHarnessClass.__thermalLevel = 0;
    const bridge = createInMemoryBridge();

    const r1 = bridge.mergeRuntimePreferences({ generation: 5, userLowPowerMode: true, userBaseMemLimitMb: 32 }, 1000);
    assert.equal(r1.ok, true);
    assert.equal(r1.snapshot.prefsRevision, 1);

    const r2 = bridge.mergeRuntimePreferences({ generation: 5, autoReconnectEnabled: false }, 1010);
    assert.equal(r2.ok, true);
    assert.equal(r2.snapshot.prefsRevision, 2);
    assert.equal(r2.snapshot.userLowPowerMode, true, 'Partial patch must NOT clobber sibling userLowPowerMode');
    assert.equal(r2.snapshot.autoReconnectEnabled, false);

    // Stale generation write MUST be rejected
    const rStale = bridge.mergeRuntimePreferences({ generation: 4, userLowPowerMode: false }, 1020);
    assert.equal(rStale.ok, false);
    assert.match(rStale.errorMessage, /stale_generation_rejected/);

    // Now SYNC_METRICS overwrites the single ui_runtime_command.json before extension reads earlier commands
    bridge.saveUiRuntimeCommand({
      seq: 7,
      uiInstanceId: 'ui_1',
      generation: 5,
      action: 'SYNC_METRICS',
      uiVisible: true,
      updatedAtMs: 1030
    });

    const ext = createExtInstance(bridge, 5);
    ext.handleUiRuntimeCommand();

    assert.equal(ext.appliedPrefsRevision, 2, 'Piggyback preference sync must apply rev 2 despite SYNC_METRICS overwrite');
    assert.equal(ext.userLowPowerHint, true);
    assert.equal(ext.activeMemLimitMb, 32);
    assert.equal(ext.autoReconnectEnabled, false);
    assert.deepEqual(ext._autoReconnectCalls, [false]);
    assert.equal(ext.lastHandledCmdSeq, 7);
    assert.equal(ext.lastHandledCmdAction, 'SYNC_METRICS');
  });

  it('Extension deduplicates one-shot actions, ignores foreign generations, and stops processing once destroying=true', () => {
    ExtHarnessClass.__netResets = [];
    const bridge = createInMemoryBridge();
    const ext = createExtInstance(bridge, 9);

    // Foreign generation command must not execute or advance seq
    bridge.saveUiRuntimeCommand({
      seq: 99,
      uiInstanceId: 'ui_old',
      generation: 8,
      action: 'RESET_NETWORK',
      netType: 'WIFI',
      netId: 100,
      netAvailable: true,
      updatedAtMs: 2000
    });
    ext.handleUiRuntimeCommand();
    assert.equal(ExtHarnessClass.__netResets.length, 0);
    assert.equal(ext.lastHandledCmdSeq, 0);

    // Same-generation one-shot RESET_NETWORK runs exactly ONCE even on duplicate watcher callbacks
    bridge.saveUiRuntimeCommand({
      seq: 3,
      uiInstanceId: 'ui_live',
      generation: 9,
      action: 'RESET_NETWORK',
      netType: 'WIFI',
      netId: 101,
      netAvailable: true,
      updatedAtMs: 2010
    });
    ext.handleUiRuntimeCommand();
    ext.handleUiRuntimeCommand();
    assert.equal(ExtHarnessClass.__netResets.length, 1);

    // Manual stop / destroying blocks all subsequent preference or command updates
    ext.destroying = true;
    bridge.mergeRuntimePreferences({ generation: 9, autoReconnectEnabled: false, userLowPowerMode: true }, 2020);
    ext.handleRuntimePreferenceUpdate();
    assert.equal(ext.appliedPrefsRevision, 0);
  });

  it('ConnectionController scopes power dedup per session generation and retries after write failure', () => {
    const bridge = createInMemoryBridge(true); // Start with failing disk writes
    const ctrl = new CtrlPowerHarnessClass();
    ctrl.probeService = { getBridge: () => bridge };
    ctrl.telemetry = { recordMarker: () => {} };
    ctrl.rateTracker = { getLatest: () => ({ rxRateBps: 0, txRateBps: 0 }) };
    ctrl.reconnectPolicy = { isNetworkAvailable: () => true };
    ctrl.retryScheduler = { cancel: () => {} };
    ctrl.uiVisible = true;
    ctrl.isScreenActive = true;
    ctrl.activeStage2Mode = true;
    ctrl.activeExtensionGeneration = 1;
    ctrl.activeCtrlGeneration = 1;
    ctrl.lowPowerModeEnabled = true;
    ctrl.userBaseMemLimitMb = 32;
    ctrl.allowFreeOsMemoryOnDrop = true;
    ctrl.lastSystemPowerMode = 600;
    ctrl.lastThermalLevel = 0;
    ctrl.lastPowerCommandSent = '';
    ctrl.lastPowerCommandSessionGen = 0;
    ctrl.lastPendingPrefsRevision = 0;
    ctrl.lastRuntimePrefWriteFailed = false;
    ctrl.lastRuntimePrefWriteError = '';
    ctrl.cmdSeq = 0;
    ctrl.uiInstanceId = '';

    // Failing write must surface failure and NOT mark session delivered
    ctrl.evaluateAndNotifyPowerPolicy(600);
    assert.equal(ctrl.hasPendingRuntimePrefFailure(), true);
    assert.equal(ctrl.lastPowerCommandSent, '');

    // Recover writes: retry succeeds and persists gen=1
    bridge._failWrites = false;
    ctrl.evaluateAndNotifyPowerPolicy(600);
    assert.equal(ctrl.hasPendingRuntimePrefFailure(), false);
    assert.equal(ctrl.lastPowerCommandSessionGen, 1);
    const revGen1 = bridge.loadRuntimePreferences().prefsRevision;

    // Same preferences in a NEW session (generation 2) MUST NOT be deduped away!
    ctrl.activeExtensionGeneration = 2;
    ctrl.evaluateAndNotifyPowerPolicy(600);
    assert.equal(ctrl.lastPowerCommandSessionGen, 2);
    const prefsGen2 = bridge.loadRuntimePreferences();
    assert.equal(prefsGen2.generation, 2);
    assert.ok(prefsGen2.prefsRevision > revGen1, 'New session generation must write a fresh preference revision');
  });

  it('EventLogBuffer signature tracks preference/command receipts and static/screen-off scheduler runs 0 ticks', () => {
    const baseSnap = ProbeModels.createDefaultExtensionSnapshot();
    baseSnap.generation = 4;
    baseSnap.appliedPrefsRevision = 1;
    baseSnap.lastHandledCmdSeq = 2;
    const sig1 = EventLogBufferMod.EventLogBuffer.buildExtensionSnapshotSignature(baseSnap);
    baseSnap.appliedPrefsRevision = 2;
    const sig2 = EventLogBufferMod.EventLogBuffer.buildExtensionSnapshotSignature(baseSnap);
    assert.notEqual(sig1, sig2, 'Snapshot signature must change when appliedPrefsRevision advances');

    const staticPlan = PowerSchedulerMod.PowerDrivenRefreshScheduler.computePlan({
      uiVisible: true,
      isScreenActive: true,
      isLiveTelemetryScreen: false,
      connectionState: ProbeModels.ConnectionState.CONNECTED,
      isVerifyingConnection: false,
      isBusy: false,
      isStoppingBusy: false,
      policyUiRefreshIntervalMs: 3000
    });
    assert.equal(staticPlan.shouldRun, false);

    const screenOffPlan = PowerSchedulerMod.PowerDrivenRefreshScheduler.computePlan({
      uiVisible: true,
      isScreenActive: false,
      isLiveTelemetryScreen: true,
      connectionState: ProbeModels.ConnectionState.CONNECTED,
      isVerifyingConnection: false,
      isBusy: false,
      isStoppingBusy: false,
      policyUiRefreshIntervalMs: 3000
    });
    assert.equal(screenOffPlan.shouldRun, false);
  });
});
