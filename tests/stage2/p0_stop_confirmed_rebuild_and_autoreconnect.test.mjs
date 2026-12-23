// P0 Addendum Regression Suite (written for tonight's run; NOT executed in static-review turn):
// 1. Stop-Confirmed Rebuild Gate (auto_recovery, notification_reconnect, widget_reconnect):
//    - Stop error -> NEVER launches new session.
//    - Delayed OS release (STOPPING -> StopVerificationCoordinator -> confirmed_stopped) -> launches ONCE
//      for matching (stopGen, ctrlGen, requestId); retry count incremented ONLY ONCE (no double count).
//    - Stop verify timeout -> aborts pending rebuild, enters FAILED, NEVER launches.
//    - User manual stop while waiting -> preempts immediately with ZERO serial-queue deadlock!
//    - Late / stale stop receipt (wrong stopGen / ctrlGen / requestId) -> ignored, NEVER starts new session.
//    - Pre-start guard re-check: offline / configRevision changed / autoReconnect flipped OFF / scope unconfirmed -> aborts cleanly.
// 2. Auto-Reconnect OFF clean handling:
//    - ERROR and SERVICE_RECLAIMED with autoReconnectEnabled=false NEVER enter RETRYING or accumulate fake attempts;
//      clearly prompt manual reconnect.
//    - Turning autoReconnectEnabled OFF while CONNECTED keeps healthy tunnel alive; while RETRYING immediately exits RETRYING.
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
let ReconnectPolicyMod;
let StateMachineMod;
let RetrySchedulerMod;
let StopVerifierMod;
let RebuildGateMod;
let ControllerClass;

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
    // Controller methods may declare a generic return type parameter, e.g. enqueueOp<T>.
    const declaration = new RegExp('^  (?:public|private) (?:async )?' + name + '(?:<[^>]+>)?\\(');
    const start = lines.findIndex((s) => declaration.test(s));
    const end = lines.indexOf('  }', start + 1);
    assert.ok(start >= 0 && end > start, `Method not found: ${relPath}/${name}`);
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
  const js = stripTypeScriptTypes('class Extracted {\n' + body + '\n}', { mode: 'transform' });
  return Function(...Object.keys(scopeBindings), '"use strict";\n' + js + '\nreturn Extracted;')(...Object.values(scopeBindings));
}

function createFakeClock(startMs = 1_000_000) {
  let now = startMs;
  let nextId = 1;
  const timers = new Map();
  return {
    now: () => now,
    setTimeout: (fn, delayMs) => {
      const id = nextId++;
      timers.set(id, { fn, fireAt: now + Math.max(0, delayMs) });
      return id;
    },
    clearTimeout: (id) => { timers.delete(id); },
    async advanceBy(ms) {
      const target = now + ms;
      while (true) {
        let earliest = null;
        for (const [id, entry] of timers.entries()) {
          if (entry.fireAt <= target && (earliest === null || entry.fireAt < earliest.fireAt)) {
            earliest = { id, ...entry };
          }
        }
        if (earliest === null) break;
        timers.delete(earliest.id);
        now = earliest.fireAt;
        earliest.fn();
        await Promise.resolve();
        await Promise.resolve();
      }
      now = target;
    },
    pendingCount: () => timers.size
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-rebuild-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnStateReconciler.ets',
    'core/ReconnectPolicy.ets',
    'core/ConnectionStateMachine.ets',
    'core/RetryScheduler.ets',
    'core/StopVerificationCoordinator.ets',
    'core/RebuildGateCoordinator.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  const { VpnStateReconciler } = await import(pathToFileURL(path.join(tmpDir, 'common/VpnStateReconciler.mjs')).href);
  ReconnectPolicyMod = await import(pathToFileURL(path.join(tmpDir, 'core/ReconnectPolicy.mjs')).href);
  StateMachineMod = await import(pathToFileURL(path.join(tmpDir, 'core/ConnectionStateMachine.mjs')).href);
  RetrySchedulerMod = await import(pathToFileURL(path.join(tmpDir, 'core/RetryScheduler.mjs')).href);
  StopVerifierMod = await import(pathToFileURL(path.join(tmpDir, 'core/StopVerificationCoordinator.mjs')).href);
  RebuildGateMod = await import(pathToFileURL(path.join(tmpDir, 'core/RebuildGateCoordinator.mjs')).href);

  ControllerClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'enqueueOp',
      'invalidateInFlightVerification',
      'notifyMetricsWaiters',
      'bumpConfigRevision',
      'hasPendingConfirmedRebuild',
      'getLastRebuildAbortReason',
      'cancelPendingConfirmedRebuild',
      'setAutoReconnectEnabled',
      'stopSession',
      'hasActiveReconnectContext',
      'requestExternalConfirmedReconnect',
      'handleNotificationAction',
      'stopSessionInternal',
      'handleStopVerifyOutcome',
      'clearControlledRebuildStop',
      'isMatchingControlledRebuildStop',
      'promptManualReconnectMissingContext',
      'buildRebuildPreStartGuards',
      'requestConfirmedRebuild',
      'launchConfirmedRebuildIfStillValid',
      'launchConfirmedRebuildInternal',
      'executeAutoRecovery',
      'executeAutoRecoveryOnce',
      'scheduleBoundedRetry',
      'reconcileIntoStateMachine',
      'recordVpnLoss'
    ],
    {
      ...ProbeModels,
      VpnStateReconciler,
      RebuildGateCoordinator: RebuildGateMod.RebuildGateCoordinator
    }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function createControllerHarness({
  stopPhase = 'STOPPING',
  stopGen = 10,
  stopReqId = 'req_10',
  osStopCheckFn = null,
  autoReconnectEnabled = true
} = {}) {
  const clock = createFakeClock(2_000_000);
  const stateMachine = new StateMachineMod.ConnectionStateMachine();
  const ctrlGen = stateMachine.beginConnecting(stopReqId, 'initial_start', clock.now());
  stateMachine.confirmConnected(ctrlGen, 21, true, true, 'connected', clock.now());

  const reconnectPolicy = new ReconnectPolicyMod.ReconnectPolicy(5, 1500, 60000);
  reconnectPolicy.setAutoReconnectEnabled(autoReconnectEnabled);
  reconnectPolicy.onUserStartRequested();
  reconnectPolicy.onConnectedSucceeded();

  const stopVerifier = new StopVerifierMod.StopVerificationCoordinator(
    [250, 500, 1000],
    1500,
    clock.now,
    clock.setTimeout,
    clock.clearTimeout
  );

  const metrics = {
    startCalls: 0,
    stopCalls: 0,
    reconnectAttempts: 0,
    markers: [],
    timeoutRecorded: 0
  };

  let uiCtrl = {
    ...ProbeModels.createDefaultUiControlState(),
    generation: stopGen,
    requestId: stopReqId,
    desiredAction: ProbeModels.DesiredVpnAction.STOP
  };
  let extSnap = {
    ...ProbeModels.createDefaultExtensionSnapshot(),
    generation: stopGen,
    requestId: stopReqId,
    lifecycleState: ProbeModels.ExtensionLifecycleState.TEARDOWN_STARTED
  };

  const ctrl = new ControllerClass();
  ctrl.opChain = Promise.resolve();
  ctrl.disposed = false;
  ctrl.stateMachine = stateMachine;
  ctrl.reconnectPolicy = reconnectPolicy;
  ctrl.retryScheduler = new RetrySchedulerMod.RetryScheduler(clock.setTimeout, clock.clearTimeout);
  ctrl.connectWatchdog = new RetrySchedulerMod.RetryScheduler(clock.setTimeout, clock.clearTimeout);
  ctrl.stopVerifier = stopVerifier;
  ctrl.reattachVerifier = { cancel: () => {} };
  ctrl.rebuildGate = new RebuildGateMod.RebuildGateCoordinator();
  ctrl.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
  ctrl.rateTracker = { reset: () => {} };
  ctrl.trafficHistoryStore = null;
  ctrl.notificationService = { cancelCard: async () => {}, updateCard: async () => {} };
  ctrl.onStatePushHook = null;
  ctrl.telemetry = {
    recordManualIntervention: () => {},
    recordDisconnect: () => {},
    resetActiveSessionUptime: () => {},
    recordReconnectAttempt: () => { metrics.reconnectAttempts++; },
    recordMarker: (m) => { metrics.markers.push(m); },
    recordAuthDenied: () => {},
    recordServiceReclaim: () => {},
    recordConnected: () => {},
    recordRecoveryCompleted: () => {}
  };
  ctrl.activeCtrlGeneration = ctrlGen;
  ctrl.activeExtensionGeneration = stopGen;
  ctrl.activeRequestId = stopReqId;
  ctrl.activeStage2Mode = true;
  ctrl.configRevision = 1;
  ctrl.manuallyStoppedOrRevoked = false;
  ctrl.lastStopProbeSnapshot = null;
  ctrl.autoReconnectEnabled = autoReconnectEnabled;
  ctrl.lastProfile = { profileId: 'p1', label: 'Node-1', protocol: 'vless', server: 'example.com', serverPort: 443 };
  ctrl.lastDnsPolicy = { remoteDns: 'https://1.1.1.1/dns-query' };
  ctrl.lastTunConfig = {
    tunAddressCidr: '10.88.0.2/24',
    mtu: 1400,
    stack: 'gvisor',
    splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
    splitBundleNames: ['com.huawei.hmos.browser']
  };
  ctrl.lastDefaultRoute = true;
  ctrl.lastDryRun = false;
  ctrl.lastFormalMode = true;
  ctrl.lastScopeExpansionConfirmed = true;
  ctrl.lastConfirmedScopeFingerprint = 'fp_1';
  ctrl.lastRequestedScopeSummary = 'browser';
  ctrl.lastSmartRouting = null;
  ctrl.lastExtraOutbounds = [];
  ctrl.lastServiceNodeBindings = [];
  ctrl.lastEnforceCatalogPresetBundlesOnly = false;
  ctrl.pendingStopReason = '';
  ctrl.outageStartedMs = 0;
  ctrl.recoveryInProgress = false;
  ctrl.reattachVerificationPending = false;
  ctrl.externalVerifyBaseline = null;

  ctrl.probeService = {
    stopVpnProbe: async () => {
      metrics.stopCalls++;
      return {
        ...ProbeModels.createIdleVpnSnapshot(),
        generation: stopGen,
        requestId: stopReqId,
        phase: stopPhase,
        lastErrorCode: stopPhase === 'ERROR' ? -2010 : 0,
        lastErrorMessage: stopPhase === 'ERROR' ? 'destroy failed' : ''
      };
    },
    reconcilePendingStopWithSystemCheck: async (expGen, expReqId) => {
      if (osStopCheckFn) {
        return await osStopCheckFn(expGen, expReqId);
      }
      return {
        ...ProbeModels.createIdleVpnSnapshot(),
        generation: expGen,
        requestId: expReqId,
        phase: ProbeModels.Stage1ProbePhase.STOPPING
      };
    },
    recordStopVerifyTimeout: () => { metrics.timeoutRecorded++; },
    getBridge: () => ({
      loadExtensionSnapshot: () => extSnap,
      loadUiControlState: () => uiCtrl,
      clearRuntimeSingBoxConfig: () => {}
    })
  };
  ctrl.pushNotificationUpdate = async () => {};
  ctrl.persistRuntimePreferencePatch = () => true;
  ctrl.sendRuntimeCommand = () => true;
  ctrl.startStage2SessionInternal = async () => {
    metrics.startCalls++;
    const nextGen = stateMachine.beginConnecting('req_rebuilt', 'confirmed_rebuild', clock.now());
    ctrl.activeCtrlGeneration = nextGen;
    return stateMachine.getSnapshot();
  };

  return {
    ctrl,
    clock,
    metrics,
    stateMachine,
    reconnectPolicy,
    setUiCtrl: (next) => { uiCtrl = next; },
    setExtSnap: (next) => { extSnap = next; }
  };
}

describe('P0 Addendum: Unified Stop-Confirmed Rebuild Gate', () => {
  it('1. stop error aborts rebuild immediately and NEVER starts a new session', async () => {
    const h = createControllerHarness({ stopPhase: ProbeModels.Stage1ProbePhase.ERROR });
    await h.ctrl.executeAutoRecovery('core_error:TEST');
    assert.equal(h.metrics.stopCalls, 1);
    assert.equal(h.metrics.startCalls, 0);
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), false);
    assert.equal(h.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);
  });

  it('2. delayed OS release waits until confirmed_stopped for same (stopGen, ctrlGen, reqId) then launches ONCE with single retry count', async () => {
    let checkAttempt = 0;
    const h = createControllerHarness({
      stopPhase: ProbeModels.Stage1ProbePhase.STOPPING,
      osStopCheckFn: async (expGen, expReqId) => {
        checkAttempt++;
        return {
          ...ProbeModels.createIdleVpnSnapshot(),
          generation: expGen,
          requestId: expReqId,
          phase: checkAttempt >= 2 ? ProbeModels.Stage1ProbePhase.IDLE : ProbeModels.Stage1ProbePhase.STOPPING
        };
      }
    });

    await h.ctrl.executeAutoRecovery('net_restore');
    assert.equal(h.metrics.stopCalls, 1);
    assert.equal(h.metrics.startCalls, 0, 'Must NOT start before OS confirms stop');
    assert.equal(h.metrics.reconnectAttempts, 1, 'Retry attempt counted ONCE');
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), true);

    // First recheck @ 250ms still STOPPING -> still 0 starts
    await h.clock.advanceBy(260);
    assert.equal(h.metrics.startCalls, 0);

    // Second recheck @ +500ms returns IDLE -> confirmed_stopped -> launches ONCE!
    await h.clock.advanceBy(510);
    assert.equal(h.metrics.startCalls, 1);
    assert.equal(h.metrics.reconnectAttempts, 1, 'No duplicate reconnect attempt count');
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), false);
  });

  it('3. stop verification timeout aborts rebuild and NEVER starts a new session', async () => {
    const h = createControllerHarness({
      stopPhase: ProbeModels.Stage1ProbePhase.STOPPING,
      osStopCheckFn: async (expGen, expReqId) => ({
        ...ProbeModels.createIdleVpnSnapshot(),
        generation: expGen,
        requestId: expReqId,
        phase: ProbeModels.Stage1ProbePhase.STOPPING
      })
    });

    await h.ctrl.handleNotificationAction('reconnect');
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), true);
    assert.equal(h.metrics.startCalls, 0);

    await h.clock.advanceBy(2000);
    assert.equal(h.metrics.timeoutRecorded, 1);
    assert.equal(h.metrics.startCalls, 0, 'Timeout must abort rebuild completely');
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), false);
    assert.equal(h.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);
  });

  it('4. manual disconnect while waiting preempts without serial-queue deadlock and blocks subsequent launch', async () => {
    let widgetLaunched = 0;
    const h = createControllerHarness({
      stopPhase: ProbeModels.Stage1ProbePhase.STOPPING,
      osStopCheckFn: async (expGen, expReqId) => ({
        ...ProbeModels.createIdleVpnSnapshot(),
        generation: expGen,
        requestId: expReqId,
        phase: ProbeModels.Stage1ProbePhase.IDLE
      })
    });

    await h.ctrl.requestExternalConfirmedReconnect('widget_reconnect', 'widget_reconnect', () => {
      widgetLaunched++;
    });
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), true);
    assert.equal(widgetLaunched, 0);

    // User taps manual Disconnect while StopVerifier is waiting -> MUST NOT deadlock!
    await h.ctrl.stopSession();
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), false);
    assert.equal(h.ctrl.getLastRebuildAbortReason(), 'user_manual_stop');

    await h.clock.advanceBy(1000);
    assert.equal(widgetLaunched, 0, 'Manual disconnect must prevent widget reconnect from launching');
  });

  it('5. late / stale stop receipt with mismatched stopGen or requestId is ignored and NEVER triggers rebuild', () => {
    const gate = new RebuildGateMod.RebuildGateCoordinator();
    gate.armPendingRebuild('auto_recovery', 'err', 10, 2, 'req_10', 3, 1000);

    const guards = {
      disposed: false,
      networkAvailable: true,
      userDesiresConnected: true,
      autoReconnectEnabled: true,
      scopeValid: true,
      scopeConfirmed: true,
      currentConfigRevision: 3,
      manuallyStoppedOrRevoked: false
    };

    const wrongGen = gate.onStopVerificationSettled('confirmed_stopped', 9, 2, 'req_10', guards);
    assert.equal(wrongGen.kind, 'ignore_stale');
    assert.equal(gate.hasPendingRebuild(), true);

    const wrongReq = gate.onStopVerificationSettled('confirmed_stopped', 10, 2, 'req_old', guards);
    assert.equal(wrongReq.kind, 'ignore_stale');
    assert.equal(gate.hasPendingRebuild(), true);

    // Config revision drift before valid confirmation aborts cleanly
    const drifted = gate.onStopVerificationSettled('confirmed_stopped', 10, 2, 'req_10', {
      ...guards,
      currentConfigRevision: 4
    });
    assert.equal(drifted.kind, 'abort');
    assert.equal(drifted.reason, 'config_revision_changed');
    assert.equal(gate.hasPendingRebuild(), false);
  });
});

describe('P0 Addendum: Auto-Reconnect OFF Clean Paths (No RETRYING Stuck, No Fake Retry Count)', () => {
  it('ERROR and SERVICE_RECLAIMED when autoReconnectEnabled=false enter FAILED directly with 0 retry attempts and manual prompt', () => {
    const h = createControllerHarness({ autoReconnectEnabled: false });
    const errVpn = {
      ...ProbeModels.createIdleVpnSnapshot(),
      generation: 10,
      phase: ProbeModels.Stage1ProbePhase.ERROR,
      coreErrorCode: 'ERR_UPSTREAM_TIMEOUT',
      lastErrorMessage: '上游超时',
      updatedAtMs: h.clock.now() + 100
    };
    const errExt = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 10,
      updatedAtMs: h.clock.now() + 100
    };
    h.ctrl.reconcileIntoStateMachine(errVpn, errExt);
    assert.equal(h.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(h.metrics.reconnectAttempts, 0);
    assert.equal(h.reconnectPolicy.getAttemptCount(), 0);
    assert.ok(h.stateMachine.getSnapshot().errorMessage.includes('手动重新连接'));

    // SERVICE_RECLAIMED with autoReconnectEnabled=false
    const h2 = createControllerHarness({ autoReconnectEnabled: false });
    h2.setUiCtrl({
      ...ProbeModels.createDefaultUiControlState(),
      generation: 10,
      requestId: 'req_10',
      desiredAction: ProbeModels.DesiredVpnAction.START
    });
    const idleVpn = {
      ...ProbeModels.createIdleVpnSnapshot(),
      generation: 10,
      phase: ProbeModels.Stage1ProbePhase.IDLE,
      extensionAlive: false,
      osVpnCheck: ProbeModels.SystemVpnActiveCheck.UNAVAILABLE,
      updatedAtMs: h2.clock.now() + 200
    };
    const deadExt = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 10,
      lifecycleState: ProbeModels.ExtensionLifecycleState.DESTROYED,
      updatedAtMs: h2.clock.now() + 200
    };
    h2.ctrl.reconcileIntoStateMachine(idleVpn, deadExt);
    assert.equal(h2.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(h2.metrics.reconnectAttempts, 0);
    assert.equal(h2.reconnectPolicy.getAttemptCount(), 0);
    assert.ok(h2.stateMachine.getSnapshot().errorMessage.includes('手动重新连接'));
  });

  it('toggling autoReconnectEnabled OFF keeps CONNECTED tunnel alive, but exits RETRYING immediately', () => {
    const hConn = createControllerHarness({ autoReconnectEnabled: true });
    assert.equal(hConn.stateMachine.getState(), ProbeModels.ConnectionState.CONNECTED);
    hConn.ctrl.setAutoReconnectEnabled(false);
    assert.equal(hConn.stateMachine.getState(), ProbeModels.ConnectionState.CONNECTED, 'Healthy CONNECTED tunnel stays intact');

    const hRetry = createControllerHarness({ autoReconnectEnabled: true });
    hRetry.stateMachine.enterRetrying(hRetry.ctrl.activeCtrlGeneration, 'retrying', 'ERR_NET', 'retrying', hRetry.clock.now());
    assert.equal(hRetry.stateMachine.getState(), ProbeModels.ConnectionState.RETRYING);
    hRetry.ctrl.setAutoReconnectEnabled(false);
    assert.equal(hRetry.stateMachine.getState(), ProbeModels.ConnectionState.FAILED, 'Must exit RETRYING immediately when auto-reconnect turned OFF');
    assert.ok(hRetry.stateMachine.getSnapshot().errorMessage.includes('手动重新连接'));
  });
});
