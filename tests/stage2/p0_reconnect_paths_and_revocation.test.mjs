// P0 #2 Cross-Module Regression Suite (Reconnect Actual Path, Busy-Guard Release, Controlled Stop vs Revocation,
// Offline Manual Connect with Auto-Reconnect Off, and Cold-Reattach Missing-Context Prompt):
// 1. Real Index busy-guard + ConnectionController.requestExternalConfirmedReconnect:
//    - Idle/cold-start reconnect, immediate-stop reconnect, delayed-stop reconnect, duplicate callback guard,
//      and manual-stop / revocation preemption while waiting.
// 2. Real ConnectionController delayed-stop confirmation + onStatePushHook -> reconcileIntoStateMachine(STOP+NO_VPN):
//    - Recorded controlled rebuild STOP + NO_VPN is preserved (NEVER misclassified as external revocation).
//    - Genuine external revocation (desiredAction=START + NO_VPN) or manual disconnect ALWAYS wins and cancels rebuild.
// 3. Offline manual connect with auto-reconnect disabled enters FAILED (ERR_NETWORK_OFFLINE), NEVER endless RETRYING.
// 4. Cold-reattach missing lastProfile/lastDnsPolicy/lastTunConfig emits ACTION_REQUIRED (ERR_RECONNECT_CONTEXT_MISSING),
//    NEVER silent fake recovery.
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
let StateMachineMod;
let ReconnectPolicyMod;
let RetrySchedulerMod;
let RebuildGateMod;
let StopVerifierMod;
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
    const braceStart = stripped.indexOf('{', match.index + match[0].length);
    let depth = 0;
    let inStr = null;
    let inLineComment = false;
    let inBlockComment = false;
    let endIdx = -1;
    for (let i = braceStart; i < stripped.length; i++) {
      const ch = stripped[i];
      const next = stripped[i + 1];
      if (inLineComment) { if (ch === '\n') inLineComment = false; continue; }
      if (inBlockComment) { if (ch === '*' && next === '/') { inBlockComment = false; i++; } continue; }
      if (inStr) { if (ch === '\\') { i++; continue; } if (ch === inStr) inStr = null; continue; }
      if (ch === '/' && next === '/') { inLineComment = true; i++; continue; }
      if (ch === '/' && next === '*') { inBlockComment = true; i++; continue; }
      if (ch === "'" || ch === '"' || ch === '`') { inStr = ch; continue; }
      if (ch === '{') depth++;
      else if (ch === '}') {
        depth--;
        if (depth === 0) { endIdx = i; break; }
      }
    }
    if (endIdx < 0) throw new Error(`Unclosed method ${name} in ${relPath}`);
    snippets.push(stripped.slice(match.index, endIdx + 1).replace(/^\s*(?:public|private|protected)\s+/, ''));
  }
  const argNames = Object.keys(globals);
  const argVals = Object.values(globals);
  const factory = new Function(...argNames, `return class Extracted {\n${snippets.join('\n')}\n};`);
  return factory(...argVals);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-reconnect-'));
  const rels = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnStateReconciler.ets',
    'core/ConnectionStateMachine.ets',
    'core/ReconnectPolicy.ets',
    'core/RetryScheduler.ets',
    'core/RebuildGateCoordinator.ets',
    'core/StopVerificationCoordinator.ets'
  ];
  for (const r of rels) {
    transpileRelFile(r, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  const { VpnStateReconciler } = await import(pathToFileURL(path.join(tmpDir, 'common/VpnStateReconciler.mjs')).href);
  StateMachineMod = await import(pathToFileURL(path.join(tmpDir, 'core/ConnectionStateMachine.mjs')).href);
  ReconnectPolicyMod = await import(pathToFileURL(path.join(tmpDir, 'core/ReconnectPolicy.mjs')).href);
  RetrySchedulerMod = await import(pathToFileURL(path.join(tmpDir, 'core/RetryScheduler.mjs')).href);
  RebuildGateMod = await import(pathToFileURL(path.join(tmpDir, 'core/RebuildGateCoordinator.mjs')).href);
  StopVerifierMod = await import(pathToFileURL(path.join(tmpDir, 'core/StopVerificationCoordinator.mjs')).href);

  ControllerClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'enqueueOp',
      'isAutoReconnectEnabled',
      'isManuallyStoppedOrRevoked',
      'clearControlledRebuildStop',
      'isMatchingControlledRebuildStop',
      'hasActiveReconnectContext',
      'hasPendingConfirmedRebuild',
      'stopSession',
      'requestExternalConfirmedReconnect',
      'handleNotificationAction',
      'stopSessionInternal',
      'handleStopVerifyOutcome',
      'promptManualReconnectMissingContext',
      'buildRebuildPreStartGuards',
      'requestConfirmedRebuild',
      'launchConfirmedRebuildIfStillValid',
      'launchConfirmedRebuildInternal',
      'reconcileIntoStateMachine',
      'recordVpnLoss',
      'currentRuleSource',
      'resolveSessionRuleSource',
      'startStage2SessionInternal'
    ],
    {
      VpnStateReconciler,
      ConnectionState: ProbeModels.ConnectionState,
      DesiredVpnAction: ProbeModels.DesiredVpnAction,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      SplitTunnelMode: ProbeModels.SplitTunnelMode,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      SystemVpnActiveCheck: ProbeModels.SystemVpnActiveCheck,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      RebuildGateCoordinator: RebuildGateMod.RebuildGateCoordinator,
      CONNECT_WATCHDOG_TIMEOUT_MS: 45000,
      ProfileConfigManager: { isProfileConfigured: () => true }
    }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function createWiredController(opts = {}) {
  const sm = new StateMachineMod.ConnectionStateMachine();
  const rp = new ReconnectPolicyMod.ReconnectPolicy();
  const gate = new RebuildGateMod.RebuildGateCoordinator();
  const markers = [];
  let launchCount = 0;
  let uiCtrl = {
    desiredAction: ProbeModels.DesiredVpnAction.START,
    generation: 10,
    requestId: 'req_10',
    phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
    updatedAtMs: 1000
  };
  let extSnap = ProbeModels.createDefaultExtensionSnapshot();
  extSnap.generation = 10;
  extSnap.requestId = 'req_10';
  extSnap.extensionAlive = true;
  extSnap.lifecycleState = ProbeModels.ExtensionLifecycleState.ACTIVE;

  const ctrl = new ControllerClass();
  ctrl.opChain = Promise.resolve(sm.getSnapshot());
  ctrl.disposed = false;
  ctrl.stateMachine = sm;
  ctrl.reconnectPolicy = rp;
  ctrl.rebuildGate = gate;
  ctrl.stopVerifier = opts.stopVerifier ?? null;
  ctrl.reattachVerifier = null;
  ctrl.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
  ctrl.rateTracker = { reset: () => {} };
  ctrl.trafficHistoryStore = { endActiveSession: () => {} };
  ctrl.notificationService = { cancelCard: async () => {} };
  ctrl.retryScheduler = new RetrySchedulerMod.RetryScheduler();
  ctrl.connectWatchdog = new RetrySchedulerMod.RetryScheduler();
  ctrl.telemetry = {
    recordMarker: (m) => markers.push(m),
    recordDisconnect: () => {},
    recordReconnectAttempt: () => {},
    recordManualIntervention: () => {},
    recordAuthDenied: () => {},
    recordSessionAttempt: () => {},
    resetActiveSessionUptime: () => {}
  };
  ctrl.rulePackManager = null;
  ctrl.sessionRuleSource = null;
  ctrl.activeStage2Mode = true;
  ctrl.activeCtrlGeneration = 0;
  ctrl.activeExtensionGeneration = 10;
  ctrl.activeRequestId = 'req_10';
  ctrl.configRevision = 1;
  ctrl.manuallyStoppedOrRevoked = false;
  ctrl.controlledRebuildStopActive = false;
  ctrl.controlledRebuildStopGen = 0;
  ctrl.controlledRebuildStopReqId = '';
  ctrl.lastStopProbeSnapshot = null;
  ctrl.pendingStopReason = '';
  ctrl.recoveryInProgress = false;
  ctrl.outageStartedMs = 0;
  ctrl.autoReconnectEnabled = true;
  ctrl.lastFormalMode = false;
  ctrl.lastScopeExpansionConfirmed = true;
  ctrl.lastDefaultRoute = true;
  ctrl.lastDryRun = false;
  ctrl.lastSmartRouting = null;
  ctrl.lastConfirmedScopeFingerprint = '';
  ctrl.lastRequestedScopeSummary = '';
  ctrl.lastExtraOutbounds = [];
  ctrl.lastServiceNodeBindings = [];
  ctrl.lastEnforceCatalogPresetBundlesOnly = false;
  ctrl.lastProfile = opts.missingContext ? null : { profileId: 'p1', label: 'SG-01', protocol: 'vless', server: '203.0.113.1', serverPort: 443, credential: 'uuid' };
  ctrl.lastDnsPolicy = opts.missingContext ? null : { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '8.8.8.8', remoteDnsType: 'tls', bypassPrivateCidrs: true };
  ctrl.lastTunConfig = opts.missingContext ? null : { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'] };
  ctrl.onStatePushHook = null;
  ctrl.pushNotificationUpdate = async () => {};
  ctrl.invalidateInFlightVerification = () => {};
  ctrl.clearPendingRecoveryCommand = () => {};
  ctrl.rearmExtensionCommonEvent = () => {};
  ctrl.syncRuntimePreferencesToBridge = () => {};
  ctrl.ensureRuntimePreferencesSynced = () => {};
  ctrl.ingestExtensionMetrics = () => {};
  ctrl.reconcilePendingRecoveryReceipt = () => {};
  ctrl.scheduleBoundedRetry = () => {};
  ctrl.syncObservedExtensionGeneration = () => {};

  if (opts.startConnected) {
    const g = sm.beginConnecting('req_10', 'connect', 1000);
    ctrl.activeCtrlGeneration = g;
    sm.confirmConnected(g, 42, true, true, 'connected', 1010);
    rp.onUserStartRequested();
    rp.onConnectedSucceeded();
  }

  ctrl.probeService = {
    stopVpnProbe: async () => {
      uiCtrl = {
        desiredAction: ProbeModels.DesiredVpnAction.STOP,
        generation: 10,
        requestId: 'req_10',
        phase: opts.stopPhase ?? ProbeModels.Stage1ProbePhase.IDLE,
        updatedAtMs: 2000
      };
      extSnap.extensionAlive = opts.stopPhase === ProbeModels.Stage1ProbePhase.STOPPING;
      extSnap.lifecycleState = opts.stopPhase === ProbeModels.Stage1ProbePhase.STOPPING
        ? ProbeModels.ExtensionLifecycleState.TEARDOWN_STARTED
        : ProbeModels.ExtensionLifecycleState.DESTROYED;
      return {
        generation: 10,
        requestId: 'req_10',
        phase: opts.stopPhase ?? ProbeModels.Stage1ProbePhase.IDLE,
        osVpnCheck: opts.stopPhase === ProbeModels.Stage1ProbePhase.STOPPING
          ? ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE
          : ProbeModels.SystemVpnActiveCheck.NO_VPN,
        extensionAlive: extSnap.extensionAlive,
        tunFd: -1,
        note: 'stop_probe',
        lastErrorCode: 0,
        lastErrorMessage: ''
      };
    },
    recordStopVerifyTimeout: () => {},
    getBridge: () => ({
      loadUiControlState: () => uiCtrl,
      loadExtensionSnapshot: () => extSnap,
      clearRuntimeSingBoxConfig: () => {}
    })
  };

  if (opts.stubStartLaunch) {
    ctrl.startStage2SessionInternal = async () => {
      launchCount += 1;
      ctrl.clearControlledRebuildStop('confirmed_rebuild_started');
      const nextGen = sm.beginConnecting('req_11', 'rebuilt', 3000);
      ctrl.activeCtrlGeneration = nextGen;
      sm.confirmConnected(nextGen, 43, true, true, 'reconnected', 3010);
      return sm.getSnapshot();
    };
  }

  return {
    ctrl,
    sm,
    rp,
    gate,
    markers,
    getLaunchCount: () => launchCount,
    getUiCtrl: () => uiCtrl,
    setUiCtrl: (next) => { uiCtrl = next; },
    getExtSnap: () => extSnap,
    setExtSnap: (next) => { extSnap = next; }
  };
}

describe('P0 #2: Reconnect busy-guard, controlled STOP+NO_VPN vs genuine revocation, offline manual connect, and cold-reattach context', () => {
  it('preserves controlled rebuild across delayed stop when onStatePushHook runs reconcileIntoStateMachine(STOP+NO_VPN), while genuine external revocation (START+NO_VPN) still cancels rebuild', async () => {
    let pendingVerifyCallbacks = null;
    const fakeStopVerifier = {
      pending: false,
      isPending: () => fakeStopVerifier.pending,
      cancel: () => { fakeStopVerifier.pending = false; },
      beginVerification: (stopGen, ctrlGen, reqId, clearDesire, reason, hooks) => {
        fakeStopVerifier.pending = true;
        pendingVerifyCallbacks = { stopGen, ctrlGen, reqId, clearDesire, reason, hooks };
      }
    };

    // Scenario A: Controlled delayed-stop rebuild with REAL onStatePushHook -> reconcileIntoStateMachine!
    const h = createWiredController({
      startConnected: true,
      stopPhase: ProbeModels.Stage1ProbePhase.STOPPING,
      stopVerifier: fakeStopVerifier,
      stubStartLaunch: true
    });

    // Real page hook mirrors Index.syncRuntimeAndRefreshUi() -> controller.reconcileIntoStateMachine(STOP + NO_VPN)
    let hookCalls = 0;
    h.ctrl.onStatePushHook = () => {
      hookCalls += 1;
      const stoppedVpnSnap = {
        generation: 10,
        requestId: 'req_10',
        phase: ProbeModels.Stage1ProbePhase.IDLE,
        osVpnCheck: ProbeModels.SystemVpnActiveCheck.NO_VPN,
        extensionAlive: false,
        tunFd: -1,
        note: 'delayed_stop_confirmed',
        lastErrorCode: 0,
        lastErrorMessage: ''
      };
      const deadExt = h.getExtSnap();
      deadExt.extensionAlive = false;
      deadExt.lifecycleState = ProbeModels.ExtensionLifecycleState.DESTROYED;
      h.ctrl.reconcileIntoStateMachine(stoppedVpnSnap, deadExt);
    };

    await h.ctrl.requestConfirmedRebuild('auto_recovery', 'l3_fail_rebuild');
    assert.equal(h.ctrl.hasPendingConfirmedRebuild(), true, 'delayed stop arms pending rebuild');
    assert.equal(h.getLaunchCount(), 0, 'must NOT launch before OS confirms stop');

    // OS confirms delayed stop -> triggers onStatePushHook() BEFORE launchConfirmedRebuildIfStillValid!
    fakeStopVerifier.pending = false;
    pendingVerifyCallbacks.hooks.onOutcome({
      outcome: 'confirmed_stopped',
      stopGeneration: 10,
      ctrlGeneration: h.ctrl.activeCtrlGeneration,
      requestId: 'req_10',
      snapshot: { note: 'os_confirmed_no_vpn' },
      errorCode: '',
      errorMessage: ''
    });
    await h.ctrl.opChain;

    assert.ok(hookCalls >= 1, 'real onStatePushHook must have executed during delayed stop settlement');
    assert.equal(h.ctrl.isManuallyStoppedOrRevoked(), false, 'controlled STOP+NO_VPN MUST NOT be misclassified as external revocation');
    assert.equal(h.getLaunchCount(), 1, 'controlled rebuild MUST launch exactly once after delayed stop confirms');
    assert.equal(h.sm.getState(), ProbeModels.ConnectionState.CONNECTED);

    // Scenario B: Genuine external revocation (desiredAction=START + NO_VPN) MUST cancel pending rebuild and NEVER relaunch!
    const hRev = createWiredController({
      startConnected: true,
      stopPhase: ProbeModels.Stage1ProbePhase.STOPPING,
      stopVerifier: fakeStopVerifier,
      stubStartLaunch: true
    });
    await hRev.ctrl.requestConfirmedRebuild('auto_recovery', 'rebuild_before_revoke');
    assert.equal(hRev.ctrl.hasPendingConfirmedRebuild(), true);

    // Simulate OS revoking VPN while desiredAction is START (genuine external revocation)
    hRev.setUiCtrl({
      desiredAction: ProbeModels.DesiredVpnAction.START,
      generation: 10,
      requestId: 'req_10',
      phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      updatedAtMs: 2500
    });
    const revExt = hRev.getExtSnap();
    revExt.extensionAlive = false;
    revExt.lifecycleState = ProbeModels.ExtensionLifecycleState.ERROR;
    hRev.ctrl.reconcileIntoStateMachine(
      {
        generation: 10,
        requestId: 'req_10',
        phase: ProbeModels.Stage1ProbePhase.IDLE,
        osVpnCheck: ProbeModels.SystemVpnActiveCheck.NO_VPN,
        extensionAlive: false,
        tunFd: -1,
        note: 'system_revoked',
        lastErrorCode: 0,
        lastErrorMessage: ''
      },
      revExt
    );
    assert.equal(hRev.ctrl.isManuallyStoppedOrRevoked(), true, 'genuine START+NO_VPN revocation MUST set manuallyStoppedOrRevoked');
    assert.equal(hRev.ctrl.hasPendingConfirmedRebuild(), false, 'genuine revocation MUST cancel queued rebuild');
    assert.equal(hRev.getLaunchCount(), 0);
  });

  it('prevents offline manual connect with auto-reconnect OFF from entering endless RETRYING', async () => {
    const h = createWiredController({ startConnected: false, stubStartLaunch: false });
    h.rp.setAutoReconnectEnabled(false);
    h.ctrl.autoReconnectEnabled = false;
    h.rp.onNetworkLost(0);
    assert.equal(h.rp.isNetworkAvailable(), false);

    const snap = await h.ctrl.startStage2SessionInternal(
      h.ctrl.lastProfile,
      h.ctrl.lastDnsPolicy,
      h.ctrl.lastTunConfig,
      true,
      false,
      false,
      true,
      true
    );
    assert.equal(snap.state, ProbeModels.ConnectionState.FAILED, 'offline manual connect with auto-reconnect OFF MUST NOT enter endless RETRYING');
    assert.equal(snap.errorCode, 'ERR_NETWORK_OFFLINE');
    assert.equal(h.ctrl.connectWatchdog.hasPending(), false);
    assert.equal(h.rp.isUserDesiringConnected(), false);
  });

  it('prompts manual reconnect (ACTION_REQUIRED) instead of silent fake recovery when cold-reattached without profile/DNS/TUN context', async () => {
    const h = createWiredController({ startConnected: true, missingContext: true, stubStartLaunch: true });
    const snap = await h.ctrl.handleNotificationAction('reconnect');
    assert.equal(snap.state, ProbeModels.ConnectionState.ACTION_REQUIRED);
    assert.equal(snap.errorCode, 'ERR_RECONNECT_CONTEXT_MISSING');
    assert.equal(h.getLaunchCount(), 0);
    assert.equal(h.ctrl.stateMachine.beginDisconnecting(snap.generation, 'manual_stop', Date.now()), true);
  });

  it('executes idle, immediate-stop, delayed-stop, duplicate-callback, and manual-preemption through real requestExternalConfirmedReconnect with Index busy-guard semantics', async () => {
    const runQuickReconnectWithIndexBusyGuard = async (h, triggerManualStopBeforeDelayedSettle = false, invokeCallbackTwice = false) => {
      let isStoppingBusy = false;
      let isBusy = false;
      let toggleConnectAttempts = 0;

      const handleToggleConnection = async () => {
        if (isBusy || isStoppingBusy) {
          return; // Exact mirror of Index.ets:1741 guard!
        }
        toggleConnectAttempts += 1;
      };

      let inReconnectRequestCall = true;
      let deferredLaunchPending = false;
      let launchedOnce = false;
      const triggerReconnectLaunchOnce = () => {
        if (launchedOnce) return;
        const st = h.sm.getState();
        if (
          isBusy ||
          isStoppingBusy ||
          h.ctrl.isManuallyStoppedOrRevoked() ||
          (st !== ProbeModels.ConnectionState.DISCONNECTED &&
            st !== ProbeModels.ConnectionState.FAILED &&
            st !== ProbeModels.ConnectionState.ACTION_REQUIRED)
        ) {
          return;
        }
        launchedOnce = true;
        void handleToggleConnection();
      };

      isStoppingBusy = true;
      let savedCb = null;
      try {
        const cb = () => {
          if (inReconnectRequestCall) {
            deferredLaunchPending = true;
            return;
          }
          triggerReconnectLaunchOnce();
        };
        savedCb = cb;
        await h.ctrl.requestExternalConfirmedReconnect('widget_reconnect', 'widget_reconnect', cb);
      } finally {
        inReconnectRequestCall = false;
        isStoppingBusy = false;
      }
      if (deferredLaunchPending) {
        triggerReconnectLaunchOnce();
      }
      if (invokeCallbackTwice && savedCb) {
        savedCb();
      }
      if (triggerManualStopBeforeDelayedSettle) {
        await h.ctrl.stopSession();
      }
      return { getAttempts: () => toggleConnectAttempts, savedCb };
    };

    // 1. Cold-start / idle reconnect -> synchronous callback deferred until after isStoppingBusy=false -> launches ONCE!
    const hIdle = createWiredController({ startConnected: false, stubStartLaunch: false });
    const gIdle = hIdle.sm.beginConnecting('req_0', 'init', 900);
    hIdle.sm.completeDisconnected(gIdle, 'idle', 910);
    const rIdle = await runQuickReconnectWithIndexBusyGuard(hIdle, false, true);
    assert.equal(rIdle.getAttempts(), 1, 'idle reconnect must launch exactly once even if callback repeats');

    // 2. Immediate stop reconnect -> launches ONCE after isStoppingBusy releases (never stop-without-start!)
    const hImm = createWiredController({
      startConnected: true,
      stopPhase: ProbeModels.Stage1ProbePhase.IDLE,
      stubStartLaunch: false
    });
    const rImm = await runQuickReconnectWithIndexBusyGuard(hImm, false, true);
    assert.equal(rImm.getAttempts(), 1, 'immediate-stop reconnect must launch once after isStoppingBusy releases');

    // 3. Delayed stop with user manual disconnect while waiting -> NEVER launches after stop settles!
    let delayedHooks = null;
    const fakeStopVerifier = {
      pending: false,
      isPending: () => fakeStopVerifier.pending,
      cancel: () => { fakeStopVerifier.pending = false; },
      beginVerification: (stopGen, ctrlGen, reqId, clearDesire, reason, hooks) => {
        fakeStopVerifier.pending = true;
        delayedHooks = { stopGen, ctrlGen, reqId, hooks };
      }
    };
    const hMan = createWiredController({
      startConnected: true,
      stopPhase: ProbeModels.Stage1ProbePhase.STOPPING,
      stopVerifier: fakeStopVerifier,
      stubStartLaunch: false
    });
    const rMan = await runQuickReconnectWithIndexBusyGuard(hMan, true, false);
    assert.equal(hMan.ctrl.isManuallyStoppedOrRevoked(), true);
    assert.equal(hMan.ctrl.hasPendingConfirmedRebuild(), false);
    if (delayedHooks) {
      delayedHooks.hooks.onOutcome({
        outcome: 'confirmed_stopped',
        stopGeneration: 10,
        ctrlGeneration: hMan.ctrl.activeCtrlGeneration,
        requestId: 'req_10',
        snapshot: { note: 'stopped' },
        errorCode: '',
        errorMessage: ''
      });
    }
    assert.equal(rMan.getAttempts(), 0, 'manual stop while queued MUST block any subsequent reconnect launch');

    // Static verification that Index.ets wires the exact pattern
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const idx = indexSrc.indexOf('let inReconnectRequestCall: boolean = true;');
    assert.ok(idx > 0, 'Index.ets must defer synchronous onReadyToLaunch until after isStoppingBusy is released');
    const slice = indexSrc.slice(idx, idx + 1800);
    assert.ok(slice.includes('if (launchedOnce)'), 'Index.ets must guard duplicate reconnect callbacks with launchedOnce');
    assert.ok(slice.includes('ctrl.isManuallyStoppedOrRevoked()'), 'Index.ets must check manual stop/revocation before launching');
    const finallyPos = slice.indexOf('this.isStoppingBusy = false;');
    const launchPos = slice.indexOf('if (deferredLaunchPending)');
    assert.ok(finallyPos > 0 && launchPos > finallyPos, 'deferredLaunchPending must run strictly AFTER finally releases isStoppingBusy');
  });
});
