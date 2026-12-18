import { after, before, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../..');
const ETS_ROOT = path.join(REPO_ROOT, 'app/entry/src/main/ets');

let tmpDir = '';
let ProbeModels;
let VpnStateReconcilerMod;
let ConnectionStateMachineMod;
let StopVerificationCoordinatorMod;
let ExtractedService;
let ExtractedController;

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

function extractMethods(relPath, methodNames) {
  const lines = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8').split('\n');
  return methodNames.map((name) => {
    const start = lines.findIndex((s) => new RegExp('^  (?:public|private) (?:async )?' + name + '\\(').test(s));
    const end = lines.indexOf('  }', start + 1);
    assert.ok(start >= 0 && end > start, `Method ${name} not found in ${relPath}`);
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
}

function createFakeClock() {
  let now = 1_000_000;
  let seq = 0;
  const timers = new Map();
  return {
    now: () => now,
    schedule: (fn, delayMs) => {
      const id = ++seq;
      timers.set(id, { at: now + delayMs, fn });
      return id;
    },
    clear: (id) => {
      timers.delete(id);
    },
    activeCount: () => timers.size,
    async advanceBy(ms) {
      const target = now + ms;
      for (;;) {
        const due = [...timers.entries()]
          .filter(([, job]) => job.at <= target)
          .sort((a, b) => a[1].at - b[1].at);
        if (due.length === 0) {
          break;
        }
        const [id, job] = due[0];
        timers.delete(id);
        now = job.at;
        job.fn();
        await new Promise((resolve) => setImmediate(resolve));
        await new Promise((resolve) => setImmediate(resolve));
      }
      now = target;
    }
  };
}

/**
 * Builds an integrated in-memory harness wired to the REAL ArkTS methods extracted from
 * SystemProbeService.ets, ConnectionController.ets, VpnStateReconciler.ets,
 * ConnectionStateMachine.ets, and StopVerificationCoordinator.ets.
 */
function buildStopHarness({
  firstOsCheck,
  destroyResult = 'PENDING',
  destroyErrorCode = 0,
  destroyErrorMessage = '',
  backoffMs = [250, 500, 1000, 1500],
  maxDurationMs = 5000
}) {
  const {
    ConnectionState,
    DesiredVpnAction,
    ExtensionLifecycleState,
    SplitTunnelMode,
    Stage1ProbePhase,
    VpnDestroyResult
  } = ProbeModels;
  const { VpnStateReconciler } = VpnStateReconcilerMod;
  const { ConnectionStateMachine } = ConnectionStateMachineMod;
  const { StopVerificationCoordinator } = StopVerificationCoordinatorMod;

  const clock = createFakeClock();
  const noop = () => {};
  let uiControl = {
    generation: 44,
    requestId: 'client_round5_req',
    desiredAction: DesiredVpnAction.START,
    phase: Stage1ProbePhase.TUN_PROBE_ACTIVE,
    connectionStateMirror: ConnectionState.CONNECTED,
    authorizationGranted: true,
    activeSplitMode: SplitTunnelMode.ALLOW_LIST,
    stopConfirmedBySystem: false,
    lastErrorCode: 0,
    lastErrorMessage: '',
    updatedAtMs: clock.now(),
    note: 'active'
  };
  let extSnap = {
    generation: 44,
    requestId: 'client_round5_req',
    lifecycleState: ExtensionLifecycleState.TEARDOWN_STARTED,
    phase: Stage1ProbePhase.STOPPING,
    connectionStateMirror: ConnectionState.DISCONNECTING,
    dataPlaneAttached: false,
    coreRunning: false,
    tunFd: -1,
    previousTunFd: 29,
    protectProcessNetStatus: 'ok',
    activeSplitMode: SplitTunnelMode.ALLOW_LIST,
    appliedSplitCount: 1,
    extensionAlive: false,
    destroyResult: destroyResult === 'FAILED' ? VpnDestroyResult.FAILED : (destroyResult === 'SUCCEEDED' ? VpnDestroyResult.SUCCEEDED : VpnDestroyResult.PENDING),
    lastErrorCode: destroyErrorCode,
    lastErrorMessage: destroyErrorMessage,
    updatedAtMs: clock.now(),
    note: 'onDestroy entered synchronously'
  };

  const bridge = {
    loadExtensionSnapshot: () => extSnap,
    saveExtensionSnapshot: (s) => { extSnap = s; },
    loadUiControlState: () => uiControl,
    saveUiControlState: (s) => { uiControl = s; },
    clearRuntimeSingBoxConfig: noop,
    getIoStats: () => null,
    loadReconciledSnapshot: (osCheck) => VpnStateReconciler.reconcile(uiControl, extSnap, osCheck)
  };

  let reportedOs = firstOsCheck;
  let osChecks = 0;
  let cardCancellations = 0;
  let pushHookCalls = 0;
  let disconnectRecords = [];
  let rateResets = 0;
  let historyEnds = 0;
  let pendingOsGate = null;

  const service = Object.assign(new ExtractedService(), {
    bridge,
    sessionGeneration: 44,
    lastOsVpnCheck: ProbeModels.SystemVpnActiveCheck.UNAVAILABLE,
    selfBundleName: 'com.linkflow.harmonyos.probe',
    getBridge: () => bridge,
    appendUiEvent: noop,
    checkSystemVpnActive: async () => {
      osChecks += 1;
      if (pendingOsGate !== null) {
        const g = pendingOsGate;
        pendingOsGate = null;
        await g.promise;
      }
      return reportedOs;
    }
  });

  const sm = new ConnectionStateMachine();
  const initialGen = sm.beginConnecting('client_round5_req', 'initial', clock.now());
  sm.confirmConnected(initialGen, 29, true, true, 'connected', clock.now());

  const verifier = new StopVerificationCoordinator(
    backoffMs,
    maxDurationMs,
    clock.now,
    clock.schedule,
    clock.clear
  );

  const controller = Object.assign(new ExtractedController(), {
    probeService: service,
    stateMachine: sm,
    stopVerifier: verifier,
    activeStage2Mode: true,
    activeCtrlGeneration: initialGen,
    disposed: false,
    pendingStopReason: '',
    uiVisible: true,
    allowBackgroundRun: true,
    lastFormalMode: true,
    lowPowerModeEnabled: true,
    lastPowerSnap: null,
    isScreenActive: true,
    lastThermalLevel: 0,
    retryScheduler: { cancel: noop, dispose: noop },
    connectWatchdog: { cancel: noop, dispose: noop },
    reconnectPolicy: { onUserManualStop: noop, onUserStartRequested: () => ({ action: 'START_CONNECT', delayMs: 0, attempt: 0, reason: 'user' }) },
    pushNotificationUpdate: async () => {},
    rearmExtensionCommonEvent: noop,
    evaluateAndNotifyPowerPolicy: () => ({}),
    trafficHistoryStore: { endActiveSession: () => { historyEnds += 1; } },
    rateTracker: { reset: () => { rateResets += 1; } },
    notificationService: { cancelCard: async () => { cardCancellations += 1; } },
    telemetry: {
      recordDisconnect: (reason) => { disconnectRecords.push(reason); },
      updateIoStats: noop,
      updatePowerSnapshot: noop,
      recordMarker: noop
    },
    absorbSystemMarkers: noop,
    ingestExtensionMetrics: noop,
    onStatePushHook: () => { pushHookCalls += 1; }
  });

  return {
    clock,
    service,
    controller,
    sm,
    verifier,
    setOsStatus: (s) => { reportedOs = s; },
    holdNextOsCheck: () => {
      let resolveGate;
      const promise = new Promise((r) => { resolveGate = r; });
      pendingOsGate = { promise };
      return resolveGate;
    },
    simulateRapidReconnectStart: () => {
      // Simulate user immediately tapping reconnect: bumps both controller gen and service gen
      verifier.cancel();
      service.sessionGeneration += 1;
      const newGen = sm.beginConnecting('client_new_fast_reconnect', 'rapid_reconnect', clock.now());
      controller.activeCtrlGeneration = newGen;
      controller.activeStage2Mode = true;
      uiControl = {
        ...uiControl,
        generation: service.sessionGeneration,
        requestId: 'client_new_fast_reconnect',
        desiredAction: DesiredVpnAction.START,
        phase: Stage1ProbePhase.REQUESTING_AUTH,
        connectionStateMirror: ConnectionState.CONNECTING,
        stopConfirmedBySystem: false,
        updatedAtMs: clock.now()
      };
      extSnap = {
        ...extSnap,
        generation: service.sessionGeneration,
        requestId: 'client_new_fast_reconnect',
        lifecycleState: ExtensionLifecycleState.ACTIVE,
        phase: Stage1ProbePhase.TUN_PROBE_ACTIVE,
        connectionStateMirror: ConnectionState.CONNECTED,
        dataPlaneAttached: true,
        coreRunning: true,
        tunFd: 41,
        extensionAlive: true,
        destroyResult: VpnDestroyResult.NONE,
        updatedAtMs: clock.now()
      };
      sm.confirmConnected(newGen, 41, true, true, 'reconnected', clock.now());
      return newGen;
    },
    snapshot: () => ({
      osChecks,
      state: sm.getSnapshot().state,
      errorCode: sm.getSnapshot().errorCode,
      errorMessage: sm.getSnapshot().errorMessage,
      reconciledPhase: service.readSnapshot().phase,
      uiPhase: uiControl.phase,
      uiMirror: uiControl.connectionStateMirror,
      extLifecycle: extSnap.lifecycleState,
      extDestroyResult: extSnap.destroyResult,
      cardCancellations,
      rateResets,
      historyEnds,
      pushHookCalls,
      activeTimers: clock.activeCount(),
      verifierPending: verifier.isPending(),
      disconnectRecords: disconnectRecords.slice()
    })
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-stop-test-'));
  const modelsPath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  const recPath = transpileRelFile('common/VpnStateReconciler.ets', tmpDir);
  const smPath = transpileRelFile('core/ConnectionStateMachine.ets', tmpDir);
  const svPath = transpileRelFile('core/StopVerificationCoordinator.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  VpnStateReconcilerMod = await import(pathToFileURL(recPath).href);
  ConnectionStateMachineMod = await import(pathToFileURL(smPath).href);
  StopVerificationCoordinatorMod = await import(pathToFileURL(svPath).href);

  // Extract real methods from SystemProbeService & ConnectionController
  const combined = [
    fs.readFileSync(path.join(ETS_ROOT, 'common/ProbeModels.ets'), 'utf8'),
    fs.readFileSync(path.join(ETS_ROOT, 'common/VpnStateReconciler.ets'), 'utf8')
      .replace(/import (?:type )?\{[^}]*\} from '.\/ProbeModels';/g, ''),
    "const VPN_EXT_ABILITY_NAME = 'LinkFlowVpnExtensionAbility';",
    'const vpnExtension = { stopVpnExtensionAbility: async () => {} };',
    'export class ExtractedService {',
    extractMethods('services/SystemProbeService.ets', [
      'readSnapshot',
      'refreshSnapshotWithSystemCheck',
      'reconcilePendingStopWithSystemCheck',
      'recordStopVerifyTimeout',
      'finalizeExtensionSnapshotAfterOsStop',
      'stopVpnProbe'
    ]),
    '}',
    'export class ExtractedController {',
    extractMethods('core/ConnectionController.ets', [
      'syncStateFromRuntime',
      'reverifyPendingStopNow',
      'onVisibilityChanged',
      'stopSessionInternal',
      'handleStopVerifyOutcome'
    ]),
    '}'
  ].join('\n');
  const js = stripTypeScriptTypes(combined, { mode: 'transform' });
  const extractedPath = path.join(tmpDir, 'extracted_stop.mjs');
  fs.writeFileSync(extractedPath, js, 'utf8');
  const extractedMod = await import(pathToFileURL(extractedPath).href);
  ExtractedService = extractedMod.ExtractedService;
  ExtractedController = extractedMod.ExtractedController;
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 Stuck Disconnecting Fix (Round 5 186s Repro & Full Edge Matrix)', () => {
  it('1. Immediate OS revoke: converges directly to IDLE/DISCONNECTED/DESTROYED, cancels notification, arms 0 timers', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({ firstOsCheck: OS.NO_VPN });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    const snap = h.snapshot();
    assert.equal(snap.state, 'DISCONNECTED');
    assert.equal(snap.reconciledPhase, 'IDLE');
    assert.equal(snap.uiPhase, 'IDLE');
    assert.equal(snap.uiMirror, 'DISCONNECTED');
    assert.equal(snap.extLifecycle, 'DESTROYED');
    assert.equal(snap.extDestroyResult, 'SUCCEEDED');
    assert.equal(snap.cardCancellations, 1);
    assert.equal(snap.activeTimers, 0);
    assert.equal(snap.verifierPending, false);
  });

  it('2. Delayed OS revoke (Round 5 exact bug!): converges uiControl, extSnap, controller, notification, clears timers, and allows immediate reconnect without app restart', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({ firstOsCheck: OS.VPN_STILL_ACTIVE });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    const atStop = h.snapshot();
    assert.equal(atStop.state, 'DISCONNECTING');
    assert.equal(atStop.uiPhase, 'STOPPING');
    assert.equal(atStop.extLifecycle, 'TEARDOWN_STARTED');
    assert.equal(atStop.verifierPending, true);
    assert.equal(atStop.activeTimers, 1);

    // First bounded re-check at 250ms: OS STILL has route -> stays DISCONNECTING honestly
    await h.clock.advanceBy(250);
    assert.equal(h.snapshot().state, 'DISCONNECTING');
    assert.equal(h.snapshot().osChecks, 2);
    assert.equal(h.snapshot().activeTimers, 1);

    // Kernel finishes removing VPN route before 2nd re-check (+500ms)
    h.setOsStatus(OS.NO_VPN);
    await h.clock.advanceBy(500);

    const settled = h.snapshot();
    assert.equal(settled.osChecks, 3);
    assert.equal(settled.state, 'DISCONNECTED');
    assert.equal(settled.reconciledPhase, 'IDLE');
    assert.equal(settled.uiPhase, 'IDLE');
    assert.equal(settled.uiMirror, 'DISCONNECTED');
    assert.equal(settled.extLifecycle, 'DESTROYED');
    assert.equal(settled.extDestroyResult, 'SUCCEEDED');
    assert.equal(settled.cardCancellations, 1);
    assert.equal(settled.rateResets, 1);
    assert.equal(settled.pushHookCalls, 1);
    assert.equal(settled.verifierPending, false);
    assert.equal(settled.activeTimers, 0, 'All verification timers MUST be cleaned up once stopped!');

    // Advancing clock further produces ZERO background polling!
    await h.clock.advanceBy(60_000);
    assert.equal(h.snapshot().osChecks, 3);

    // Verify user can immediately reconnect WITHOUT restarting the app!
    const nextGen = h.sm.beginConnecting('client_reconnect_no_restart', 'user_connect', h.clock.now());
    assert.equal(h.sm.getSnapshot().state, 'CONNECTING');
    assert.ok(nextGen > 1);
  });

  it('3. Explicit refreshSnapshotWithSystemCheck + syncStateFromRuntime (fixed Round 5 stop-check.mjs expectation)', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({ firstOsCheck: OS.VPN_STILL_ACTIVE, backoffMs: [10_000] });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    assert.equal(h.snapshot().state, 'DISCONNECTING');

    h.setOsStatus(OS.NO_VPN);
    await h.service.refreshSnapshotWithSystemCheck();
    const afterSync = h.controller.syncStateFromRuntime();

    const snap = h.snapshot();
    assert.equal(afterSync.state, 'DISCONNECTED');
    assert.equal(snap.reconciledPhase, 'IDLE');
    assert.equal(snap.uiPhase, 'IDLE');
    assert.equal(snap.extLifecycle, 'DESTROYED');
    assert.equal(snap.cardCancellations, 1);
    assert.equal(snap.activeTimers, 0);
  });

  it('4. Timeout while OS keeps reporting VPN_STILL_ACTIVE: surfaces actionable ERR_STOP_VERIFY_TIMEOUT, stops timer, allows retry', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({
      firstOsCheck: OS.VPN_STILL_ACTIVE,
      backoffMs: [200, 300, 500],
      maxDurationMs: 2000
    });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    await h.clock.advanceBy(2000);

    const snap = h.snapshot();
    assert.equal(snap.state, 'FAILED');
    assert.equal(snap.errorCode, 'ERR_STOP_VERIFY_TIMEOUT');
    assert.match(snap.errorMessage, /断开复核超时/);
    assert.equal(snap.uiPhase, 'ERROR');
    assert.equal(snap.activeTimers, 0);
    assert.equal(snap.verifierPending, false);
    // Bounded checks: 1 initial + 3 follow-ups = 4 total, ZERO ongoing polling afterward
    assert.equal(snap.osChecks, 4);
    await h.clock.advanceBy(30_000);
    assert.equal(h.snapshot().osChecks, 4);
  });

  it('5. Explicit VpnConnection.destroy() failure: NEVER overwritten by NO_VPN, preserves real failure', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({
      firstOsCheck: OS.VPN_STILL_ACTIVE,
      destroyResult: 'FAILED',
      destroyErrorCode: 2203005,
      destroyErrorMessage: 'VpnConnection.destroy() kernel EBUSY'
    });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    const snap1 = h.snapshot();
    assert.equal(snap1.state, 'FAILED');
    assert.equal(snap1.reconciledPhase, 'ERROR');
    assert.equal(snap1.activeTimers, 0);

    // Even if OS later reports NO_VPN and explicit refresh runs, destroyResult FAILED MUST NOT be overwritten!
    h.setOsStatus(OS.NO_VPN);
    await h.service.refreshSnapshotWithSystemCheck();
    const snap2 = h.snapshot();
    assert.equal(snap2.extDestroyResult, 'FAILED');
    assert.equal(snap2.reconciledPhase, 'ERROR');
    assert.equal(snap2.state, 'FAILED');
  });

  it('6. Background -> Foreground transition during delayed teardown immediately settles without waiting for long backoff', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({
      firstOsCheck: OS.VPN_STILL_ACTIVE,
      backoffMs: [30_000]
    });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    assert.equal(h.snapshot().state, 'DISCONNECTING');

    // User switches away to background while teardown completes
    h.controller.onVisibilityChanged(false, null);
    h.setOsStatus(OS.NO_VPN);

    // User returns to foreground -> immediate on-demand check settles to DISCONNECTED!
    h.controller.onVisibilityChanged(true, null);
    await new Promise((resolve) => setImmediate(resolve));
    await new Promise((resolve) => setImmediate(resolve));

    const snap = h.snapshot();
    assert.equal(snap.state, 'DISCONNECTED');
    assert.equal(snap.uiPhase, 'IDLE');
    assert.equal(snap.extLifecycle, 'DESTROYED');
    assert.equal(snap.activeTimers, 0);
  });

  it('7. Rapid reconnect while old stop OS check is in-flight: stale stop callback MUST NOT clear or corrupt the new session', async () => {
    const { SystemVpnActiveCheck: OS } = ProbeModels;
    const h = buildStopHarness({
      firstOsCheck: OS.VPN_STILL_ACTIVE,
      backoffMs: [200, 500]
    });

    await h.controller.stopSessionInternal('user_manual_stop', true);
    assert.equal(h.snapshot().state, 'DISCONNECTING');

    // Pause the next in-flight OS check so it resolves AFTER rapid reconnect!
    const releaseOldOsCheck = h.holdNextOsCheck();
    h.setOsStatus(OS.NO_VPN);
    await h.clock.advanceBy(200); // fires in-flight check #2, now awaiting releaseOldOsCheck

    // User rapidly starts a brand-new connection BEFORE the old OS check resolves
    h.simulateRapidReconnectStart();
    assert.equal(h.snapshot().state, 'CONNECTED');
    assert.equal(h.snapshot().activeTimers, 0);

    // Now the stale in-flight OS check resolves with NO_VPN!
    releaseOldOsCheck();
    await new Promise((resolve) => setImmediate(resolve));
    await new Promise((resolve) => setImmediate(resolve));

    // New session MUST remain completely untouched (CONNECTED, ACTIVE, ZERO card cancellations)!
    const snap = h.snapshot();
    assert.equal(snap.state, 'CONNECTED');
    assert.equal(snap.extLifecycle, 'ACTIVE');
    assert.equal(snap.cardCancellations, 0);
    assert.equal(snap.activeTimers, 0);
  });
});
