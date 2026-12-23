import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function transpileFile(relPath, outDir, visited) {
  const norm = relPath.replace(/\\/g, '/').replace(/\.ets$/, '');
  if (visited.has(norm)) return;
  visited.add(norm);
  const srcPath = path.join(ETS_ROOT, `${norm}.ets`);
  let code = fs.readFileSync(srcPath, 'utf8');
  code = code.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_, pre, spec, post) => {
    const targetRel = path.posix.normalize(path.posix.join(path.posix.dirname(norm), spec));
    transpileFile(targetRel, outDir, visited);
    return `${pre}${spec}.mjs${post}`;
  });
  const js = stripTypeScriptTypes(code, { mode: 'transform' });
  const dstPath = path.join(outDir, `${norm}.mjs`);
  fs.mkdirSync(path.dirname(dstPath), { recursive: true });
  fs.writeFileSync(dstPath, js, 'utf8');
}

function extractBalancedMethod(src, signaturePrefix) {
  const start = src.indexOf(signaturePrefix);
  assert.ok(start >= 0, `Could not find ${signaturePrefix}`);
  let i = start;
  while (i < src.length && src[i] !== '(') i++;
  let paren = 0;
  for (; i < src.length; i++) {
    if (src[i] === '(') paren++;
    else if (src[i] === ')') {
      paren--;
      if (paren === 0) {
        i++;
        break;
      }
    }
  }
  while (i < src.length && src[i] !== '{') i++;
  let brace = 0;
  for (; i < src.length; i++) {
    if (src[i] === '{') brace++;
    else if (src[i] === '}') {
      brace--;
      if (brace === 0) {
        return src.slice(start, i + 1);
      }
    }
  }
  throw new Error(`Unbalanced braces for ${signaturePrefix}`);
}

function compileMethodsToClass(src, className, prefixes, extraBody = '') {
  const methods = prefixes.map((p) => extractBalancedMethod(src, p)).join('\n\n');
  const wrapped = `export class ${className} {\n${extraBody}\n${methods}\n}`;
  return stripTypeScriptTypes(wrapped, { mode: 'transform' });
}

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

class FakeClock {
  constructor(startMs = 1_770_000_000_000) {
    this.nowMs = startMs;
    this.nextId = 1;
    this.timers = new Map();
  }
  now() { return this.nowMs; }
  setTimeout(fn, delayMs) {
    const id = this.nextId++;
    this.timers.set(id, { id, fn, dueAt: this.nowMs + Math.max(0, Number(delayMs) || 0) });
    return id;
  }
  clearTimeout(id) { this.timers.delete(id); }
  activeTimerCount() { return this.timers.size; }
  async advance(ms) {
    const target = this.nowMs + ms;
    while (true) {
      let nextEntry = null;
      for (const entry of this.timers.values()) {
        if (entry.dueAt <= target && (nextEntry === null || entry.dueAt < nextEntry.dueAt)) {
          nextEntry = entry;
        }
      }
      if (nextEntry === null) break;
      this.nowMs = nextEntry.dueAt;
      this.timers.delete(nextEntry.id);
      nextEntry.fn();
      await Promise.resolve();
      await Promise.resolve();
    }
    this.nowMs = target;
  }
}

class MemoryStorage {
  constructor() {
    this.files = new Map();
    this.failWrites = false;
  }
  readText(key) { return this.files.has(key) ? this.files.get(key) : null; }
  writeTextAtomic(key, content) {
    if (this.failWrites) return false;
    this.files.set(key, content);
    return true;
  }
  remove(key) { this.files.delete(key); return true; }
  exists(key) { return this.files.has(key); }
}

let tmpDir;
let ProbeModels;
let ReconcilerMod;
let SwitchMod;
let ReattachMod;
let StopVerifyMod;
let FailoverMod;
let LocaleMod;
let QueueMod;
let RecoveryMod;
let StateMachineMod;
let RetryMod;
let DiagMod;

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-r1-'));
  const visited = new Set();
  for (const rel of [
    'common/ProbeModels',
    'common/VpnStateReconciler',
    'common/RuntimeCommandQueue',
    'common/VpnConfigRules',
    'core/ProfileSwitchCoordinator',
    'core/ReattachVerificationCoordinator',
    'core/StopVerificationCoordinator',
    'core/NodeFailoverPolicy',
    'core/LocaleManager',
    'core/GradedRecoveryExecutor',
    'core/ConnectionStateMachine',
    'core/RetryScheduler',
    'core/ConnectionDiagnostics',
    'core/ReconnectPolicy',
    'core/ProfileConfigManager',
    'core/PowerPolicyEngine'
  ]) {
    transpileFile(rel, tmpDir, visited);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  ProbeModels = await load('common/ProbeModels');
  ReconcilerMod = await load('common/VpnStateReconciler');
  QueueMod = await load('common/RuntimeCommandQueue');
  SwitchMod = await load('core/ProfileSwitchCoordinator');
  ReattachMod = await load('core/ReattachVerificationCoordinator');
  StopVerifyMod = await load('core/StopVerificationCoordinator');
  FailoverMod = await load('core/NodeFailoverPolicy');
  LocaleMod = await load('core/LocaleManager');
  RecoveryMod = await load('core/GradedRecoveryExecutor');
  StateMachineMod = await load('core/ConnectionStateMachine');
  RetryMod = await load('core/RetryScheduler');
  DiagMod = await load('core/ConnectionDiagnostics');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('R1-1 (P0): Controlled switch slow-stop self-cancellation vs real disconnect / rollback / manual C', () => {
  async function loadR1SwitchHarness() {
    const indexSrc = readEts('pages/Index.ets');
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const hasStopControlled = ctrlSrc.includes('public stopForControlledSwitch(');
    const ctrlMethods = [
      'public stopSession(',
      ...(hasStopControlled ? ['public stopForControlledSwitch('] : []),
      'public stopSessionIfGenerationMatches(',
      'private async stopSessionInternal(',
      'private handleStopVerifyOutcome(',
      'public isManuallyStoppedOrRevoked(',
      'private clearControlledRebuildStop(',
      'private enqueueOp<T>('
    ];
    const ctrlJs = compileMethodsToClass(ctrlSrc, 'RealCtrlSwitchHarness', ctrlMethods);
    const idxJs = compileMethodsToClass(indexSrc, 'RealIdxSwitchHarness', [
      'private async switchProfileWithRollback(',
      'private async cleanupUnfinishedSwitchAttempt(',
      'private cancelActiveFailoverSwitch(',
      'private cancelAnyInFlightSwitch(',
      'private isFailoverSwitchCancelled(',
      'private hasActiveClashRoutingGroup(',
      'private getActiveClashRoutingGroupRecord(',
      'private getActiveClashRoutingGroupName(',
      'private async handleSelectProfile('
    ]);
    const p = path.join(tmpDir, `r1_1_harness_${Date.now()}.mjs`);
    fs.writeFileSync(
      p,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck } from './common/ProbeModels.mjs';
import { ProfileSwitchCoordinator } from './core/ProfileSwitchCoordinator.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
${ctrlJs}
${idxJs}`,
      'utf8'
    );
    return await import(pathToFileURL(p).href);
  }

  function buildWiredPair(mod, { targetConnectBehavior = 'succeed', slowStop = true } = {}) {
    const ctrl = new mod.RealCtrlSwitchHarness();
    ctrl.opChain = Promise.resolve();
    ctrl.disposed = false;
    ctrl.stateMachine = new StateMachineMod.ConnectionStateMachine();
    const g1 = ctrl.stateMachine.beginConnecting('req_a', 'init', 1000);
    ctrl.stateMachine.confirmConnected(g1, 11, true, true, 'connected A', 1001);
    ctrl.activeCtrlGeneration = g1;
    ctrl.activeExtensionGeneration = 1;
    ctrl.activeRequestId = 'req_a';
    ctrl.activeStage2Mode = true;
    ctrl.manuallyStoppedOrRevoked = false;
    ctrl.controlledRebuildStopActive = false;
    ctrl.controlledRebuildStopGen = 0;
    ctrl.controlledRebuildStopReqId = '';
    ctrl.retryScheduler = { cancel: () => {} };
    ctrl.connectWatchdog = { cancel: () => {} };
    ctrl.reattachVerifier = { cancel: () => {} };
    ctrl.rebuildGate = { cancelPendingRebuild: () => {}, getPendingRebuild: () => null };
    ctrl.reconnectPolicy = { onUserManualStop: () => {}, isUserDesiringConnected: () => false };
    ctrl.activeScopeTracker = { clear: () => {} };
    ctrl.rateTracker = { reset: () => {} };
    ctrl.telemetry = { recordDisconnect: () => {}, recordMarker: () => {}, resetActiveSessionUptime: () => {} };
    ctrl.notificationService = { cancelCard: async () => {}, updateCard: async () => {} };
    ctrl.trafficHistoryStore = null;
    ctrl.pushNotificationUpdate = async () => {};
    ctrl.clearRetainedSessionContext = () => {};
    ctrl.invalidateInFlightVerification = () => {};
    ctrl.clearPendingRecoveryCommand = () => {};
    ctrl.bumpConfigRevision = () => {};
    ctrl.getStateSnapshot = () => ctrl.stateMachine.getSnapshot();

    let stopVerifyHandlers = null;
    let pendingStopDeferred = null;
    ctrl.stopVerifier = {
      pending: false,
      isPending() { return this.pending; },
      cancel() { this.pending = false; stopVerifyHandlers = null; },
      beginVerification(stopGen, ctrlGen, reqId, clearDesire, reason, handlers) {
        this.pending = true;
        stopVerifyHandlers = { stopGen, ctrlGen, reqId, clearDesire, reason, handlers };
      }
    };

    const startedProfiles = [];
    let nextGen = 2;
    let connectCount = 0;
    ctrl.probeService = {
      getSelfBundleName: () => 'com.linkflow.self',
      getBridge: () => ({
        clearRuntimeSingBoxConfig: () => {},
        loadExtensionSnapshot: () => ({ generation: 1, requestId: 'req_a', destroyResult: ProbeModels.VpnDestroyResult.NONE }),
        loadUiControlState: () => ({ generation: 1, requestId: 'req_a' })
      }),
      stopVpnProbe: async () => {
        if (slowStop) {
          return {
            generation: nextGen++,
            requestId: 'req_stop',
            phase: ProbeModels.Stage1ProbePhase.STOPPING,
            connectionStateMirror: ProbeModels.ConnectionState.DISCONNECTING,
            note: 'slow stopping'
          };
        }
        return {
          generation: nextGen++,
          requestId: 'req_stop',
          phase: ProbeModels.Stage1ProbePhase.IDLE,
          connectionStateMirror: ProbeModels.ConnectionState.DISCONNECTED,
          note: 'fast stopped'
        };
      },
      reconcilePendingStopWithSystemCheck: async () => ({ phase: ProbeModels.Stage1ProbePhase.IDLE, note: 'settled' }),
      recordStopVerifyTimeout: () => {}
    };

    let settleWaiters = [];
    const resolveAllWaiters = (snap) => {
      const list = settleWaiters.slice();
      settleWaiters = [];
      for (const w of list) {
        w.resolve(snap);
      }
    };
    ctrl.awaitSessionSettlement = async () => {
      const cur = ctrl.stateMachine.getSnapshot();
      if (cur.state === ProbeModels.ConnectionState.DISCONNECTED || cur.state === ProbeModels.ConnectionState.CONNECTED || cur.state === ProbeModels.ConnectionState.FAILED) {
        return cur;
      }
      const d = deferred();
      settleWaiters.push(d);
      return await d.promise;
    };

    ctrl.startFormalClientSession = async (profile) => {
      connectCount += 1;
      startedProfiles.push(profile.profileId);
      const now = 2000 + connectCount * 100;
      const g = ctrl.stateMachine.beginConnecting(`req_${profile.profileId}`, 'connect', now);
      ctrl.activeCtrlGeneration = g;
      ctrl.manuallyStoppedOrRevoked = false;
      const mode = typeof targetConnectBehavior === 'function'
        ? targetConnectBehavior(profile.profileId, connectCount)
        : targetConnectBehavior;
      if (mode === 'succeed') {
        ctrl.stateMachine.confirmConnected(g, 20 + connectCount, true, true, 'connected', now + 1);
      } else if (mode === 'connecting_then_fail') {
        // Stays CONNECTING so awaitConnectSettlement times out / fails and triggers cleanupAttempt -> rollback!
      } else if (mode === 'fail') {
        ctrl.stateMachine.enterFailed(g, 'ERR_CONNECT_FAIL', 'failed', now + 1);
      }
      return ctrl.stateMachine.getSnapshot();
    };

    const idx = new mod.RealIdxSwitchHarness();
    let selectedId = 'node_a';
    idx.profileStore = {
      getSelectedProfileId: () => selectedId,
      selectProfile: (id) => { selectedId = id; return true; },
      resolveProfileForConnect: (id) => ({ ok: true, profile: { profileId: id, label: id }, errorCode: '', errorMessage: '' }),
      getSelectedProfileMeta: () => ({ profileId: selectedId, name: selectedId })
    };
    idx.splitStore = {
      resolveEffectiveSplitConfig: () => ({ valid: true, mode: ProbeModels.SplitTunnelMode.ALLOW_LIST, trustedApplications: ['com.huawei.hmos.browser'], blockedApplications: [], routingPolicy: 'overseas_proxy', enabledServiceIds: [], userDirectDomains: [], userProxyDomains: [] })
    };
    idx.controller = ctrl;
    idx.probeService = ctrl.probeService;
    idx.settingsSnap = { mtu: 1400, lowPowerModeEnabled: true, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true };
    idx.activeSwitchExec = null;
    idx.switchExecSeq = 0;
    idx.isSwitchingProfile = false;
    idx.profileBannerText = '';
    idx.profileBannerIsError = false;
    idx.pendingRefreshPayload = null;
    idx.nodeFailoverPolicy = {
      cancelPendingSwitch: () => {},
      onManualSelect: () => {}
    };
    idx.resolveExtraOutboundsForSplit = () => ({ ok: true, entries: [], errorCode: '', errorMessage: '' });
    idx.cancelActiveSmartNodeSelection = () => {};
    idx.clashGroupsDoc = { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] };
    idx.failoverSettings = { enabled: false, pinned: false, candidateProfileIds: [] };
    idx.refreshProfilesView = () => {};
    idx.refreshNodeFailoverLists = () => {};
    idx.refreshNodeFailoverView = () => {};
    // Mirror the REAL Index.syncRuntimeAndRefreshUi cancellation check when onStatePushHook fires!
    idx.syncRuntimeAndRefreshUi = () => {
      if (ctrl.isManuallyStoppedOrRevoked()) {
        idx.cancelAnyInFlightSwitch('manual_stop_or_revoked');
      }
    };
    ctrl.onStatePushHook = () => {
      idx.syncRuntimeAndRefreshUi();
    };

    const completeSlowStop = () => {
      assert.ok(stopVerifyHandlers, 'slow stop verifier should be armed');
      const h = stopVerifyHandlers;
      ctrl.stopVerifier.cancel();
      h.handlers.onOutcome({
        outcome: 'confirmed_stopped',
        stopGeneration: h.stopGen,
        ctrlGeneration: h.ctrlGen,
        requestId: h.reqId,
        attempt: 1,
        errorCode: '',
        errorMessage: '',
        snapshot: { note: 'os confirmed no vpn' }
      });
      resolveAllWaiters(ctrl.stateMachine.getSnapshot());
    };

    return {
      ctrl,
      idx,
      startedProfiles,
      getSelectedId: () => selectedId,
      completeSlowStop,
      settleCurrentWaiter: (snap) => {
        resolveAllWaiters(snap ?? ctrl.stateMachine.getSnapshot());
      }
    };
  }

  it('slow stop during manual switch A->B does NOT self-cancel via manuallyStoppedOrRevoked, while real manual disconnect DOES cancel', async () => {
    const mod = await loadR1SwitchHarness();

    // Case 1: Normal manual switch A->B with SLOW stop (STOPPING -> push hook -> DISCONNECTED) -> MUST SUCCEED and start B!
    const w1 = buildWiredPair(mod, { targetConnectBehavior: 'succeed', slowStop: true });
    const p1 = w1.idx.handleSelectProfile('node_b');
    await Promise.resolve();
    await Promise.resolve();
    await Promise.resolve();
    w1.completeSlowStop();
    await p1;
    assert.deepEqual(w1.startedProfiles, ['node_b'], 'controlled slow stop must NOT cancel its own switch before starting B');
    assert.equal(w1.getSelectedId(), 'node_b');
    assert.equal(w1.ctrl.getStateSnapshot().state, ProbeModels.ConnectionState.CONNECTED);

    // Case 2: Target B hangs CONNECTING -> cleanupAttempt slow stop -> MUST NOT self-cancel rollback to A!
    const w2 = buildWiredPair(mod, {
      targetConnectBehavior: (id) => (id === 'node_b' ? 'connecting_then_fail' : 'succeed'),
      slowStop: true
    });
    const p2 = w2.idx.handleSelectProfile('node_b');
    for (let i = 0; i < 12; i++) await Promise.resolve();
    w2.completeSlowStop(); // A stops cleanly
    for (let i = 0; i < 12; i++) await Promise.resolve();
    // B timed out in CONNECTING
    w2.settleCurrentWaiter(w2.ctrl.getStateSnapshot());
    for (let i = 0; i < 12; i++) await Promise.resolve();
    // Cleanup of half-open B finishes slowly -> pushes state hook -> MUST NOT cancel rollback to A!
    w2.completeSlowStop();
    await p2;
    assert.deepEqual(w2.startedProfiles, ['node_b', 'node_a'], 'failed target slow cleanup must roll back cleanly to A');
    assert.equal(w2.getSelectedId(), 'node_a');

    // Case 3: REAL user manual disconnect while A->B slow stop is waiting -> MUST cancel switch so B starts 0 times!
    const w3 = buildWiredPair(mod, { targetConnectBehavior: 'succeed', slowStop: true });
    const p3 = w3.idx.handleSelectProfile('node_b');
    await Promise.resolve();
    await Promise.resolve();
    await Promise.resolve();
    // Real user clicks Disconnect (stopSession sets manuallyStoppedOrRevoked = true)
    w3.ctrl.manuallyStoppedOrRevoked = true;
    w3.idx.cancelAnyInFlightSwitch('user_disconnected');
    w3.completeSlowStop();
    await p3;
    assert.deepEqual(w3.startedProfiles, [], 'real manual disconnect must prevent B from starting');
    assert.equal(w3.getSelectedId(), 'node_a');
  });

  it('handles auto-failover slow stop, smart-pick slow stop, and manual pick C preempting A->B during DISCONNECTING or B CONNECTING without poisoning manuallyStoppedOrRevoked', async () => {
    const mod = await loadR1SwitchHarness();

    // Case 4: Auto-failover slow stop A->B -> succeeds without self-cancellation!
    const w4 = buildWiredPair(mod, { targetConnectBehavior: 'succeed', slowStop: true });
    w4.idx.switchExecSeq = 1;
    w4.idx.activeSwitchExec = {
      opId: 1,
      kind: 'failover',
      targetProfileId: 'node_b',
      cancelled: false,
      cancelReason: '',
      attemptCtrlGen: 0,
      blueprint: {
        splitResolution: w4.idx.splitStore.resolveEffectiveSplitConfig('com.linkflow.self'),
        appliedSplitSnapshot: null,
        dnsPolicy: { remoteDns: '1.1.1.1', directDns: '223.5.5.5', fakeIpEnabled: false },
        mtu: 1400
      },
      extraEntries: []
    };
    w4.idx.isSwitchingProfile = true;
    const p4 = w4.idx.switchProfileWithRollback('node_b');
    for (let i = 0; i < 12; i++) await Promise.resolve();
    w4.completeSlowStop();
    const out4 = await p4;
    assert.equal(out4.ok, true, 'auto-failover slow stop must succeed');
    assert.deepEqual(w4.startedProfiles, ['node_b']);
    assert.equal(w4.ctrl.isManuallyStoppedOrRevoked(), false);

    // Case 5: Manual pick C preempts in-flight failover A->B while A is DISCONNECTING (slow stop) -> B starts 0 times, C waits for stop & connects!
    const w5 = buildWiredPair(mod, { targetConnectBehavior: 'succeed', slowStop: true });
    w5.idx.switchExecSeq = 1;
    w5.idx.activeSwitchExec = {
      opId: 1,
      kind: 'failover',
      targetProfileId: 'node_b',
      cancelled: false,
      cancelReason: '',
      attemptCtrlGen: 0,
      blueprint: null,
      extraEntries: []
    };
    w5.idx.isSwitchingProfile = true;
    const pFailover = w5.idx.switchProfileWithRollback('node_b');
    for (let i = 0; i < 12; i++) await Promise.resolve();
    assert.equal(w5.ctrl.getStateSnapshot().state, ProbeModels.ConnectionState.DISCONNECTING);
    // User clicks C while A is still slowly stopping!
    const pManualC = w5.idx.handleSelectProfile('node_c');
    for (let i = 0; i < 12; i++) await Promise.resolve();
    // Now A's slow stop completes -> failover sees cancelled (never starts B), C connects!
    w5.completeSlowStop();
    const [outFailover] = await Promise.all([pFailover, pManualC]);
    assert.equal(outFailover.cancelled, true);
    assert.deepEqual(w5.startedProfiles, ['node_c'], 'B must start 0 times and C must connect cleanly');
    assert.equal(w5.getSelectedId(), 'node_c');
    assert.equal(w5.ctrl.getStateSnapshot().state, ProbeModels.ConnectionState.CONNECTED);
    assert.equal(w5.ctrl.isManuallyStoppedOrRevoked(), false);

    // Case 6: Manual pick C preempts manual A->B while B is CONNECTING -> B's cancelled cleanupAttempt stops ONLY B without poisoning manuallyStoppedOrRevoked so C connects!
    const w6 = buildWiredPair(mod, {
      targetConnectBehavior: (id) => (id === 'node_b' ? 'connecting_then_fail' : 'succeed'),
      slowStop: false
    });
    const pSwitchB = w6.idx.handleSelectProfile('node_b');
    for (let i = 0; i < 12; i++) await Promise.resolve();
    assert.deepEqual(w6.startedProfiles, ['node_b']);
    assert.equal(w6.ctrl.getStateSnapshot().state, ProbeModels.ConnectionState.CONNECTING);
    // User changes mind and taps C while B is still CONNECTING!
    const pSwitchC = w6.idx.handleSelectProfile('node_c');
    w6.settleCurrentWaiter(w6.ctrl.getStateSnapshot());
    await Promise.all([pSwitchB, pSwitchC]);
    assert.equal(w6.getSelectedId(), 'node_c', 'C must win selection over cancelled B');
    assert.equal(w6.ctrl.getStateSnapshot().state, ProbeModels.ConnectionState.CONNECTED, 'C must finish CONNECTED');
    assert.equal(w6.ctrl.isManuallyStoppedOrRevoked(), false, 'cancelled attempt cleanup must NOT poison manuallyStoppedOrRevoked');
  });
});

describe('R1-2 (P0): Reattach verification across lock/unlock, onPageShow ordering, hanging performRecheck, and L3 rebuild handoff', () => {
  it('hanging performRecheck Promise hits independent deadline timeout and rejects late resolution', async () => {
    const clock = new FakeClock(1_770_000_000_000);
    const stuck = deferred();
    const timeouts = [];
    const settled = [];
    const rv = new ReattachMod.ReattachVerificationCoordinator(
      [1500, 3000, 5000],
      12000,
      () => clock.now(),
      (fn, ms) => clock.setTimeout(fn, ms),
      (id) => clock.clearTimeout(id)
    );

    rv.beginVerification(1, 1, 'req_1', {
      performRecheck: () => stuck.promise,
      getCurrentCtrlGeneration: () => 1,
      isUiVisible: () => true,
      onSettled: (r) => settled.push(r),
      onTimeout: (t) => timeouts.push(t)
    });

    await clock.advance(1500); // fires tick 1, hangs inside performRecheck!
    assert.equal(timeouts.length, 0);
    await clock.advance(11000); // passes independent 12000ms overall deadline!
    assert.equal(timeouts.length, 1, 'independent deadline must fire even when performRecheck Promise never returns');
    assert.equal(clock.activeTimerCount(), 0, 'all timers cleared on timeout');

    // Late resolution of the hanging Promise MUST be rejected!
    stuck.resolve({
      outcome: 'verified_connected',
      osVpnCheck: ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE,
      hasExtensionResponse: true,
      note: 'late'
    });
    await Promise.resolve();
    await Promise.resolve();
    assert.equal(settled.length, 0, 'late resolution after timeout must be rejected');
  });

  it('re-arms bounded foreground verification after lock->unlock in BOTH onPageShow and SCREEN_ON orderings, stops in background, avoids 1.5s SYNC_METRICS spam, and hands off to same-gen valid L3 rebuild (18s)', async () => {
    const clock = new FakeClock(1_770_000_000_000);
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const ctrlJs = compileMethodsToClass(ctrlSrc, 'RealCtrlReattachHarness', [
      'public beginForegroundReverificationIfStale(',
      'public onVisibilityChanged(',
      'public onPowerSampled(',
      'private armBoundedReattachVerifierIfNeeded(',
      'private async performBoundedReattachRecheck(',
      'private handleReattachVerifyTimeout(',
      'private maybeRequestMetricsSync(',
      'private reconcileIntoStateMachine(',
      'private recordVpnLoss(',
      'private evaluateAndNotifyPowerPolicy('
    ]);
    const p = path.join(tmpDir, `r1_2_reattach_${Date.now()}.mjs`);
    fs.writeFileSync(
      p,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck, TUNNEL_REBUILD_MARKER_TTL_MS, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnStateReconciler } from './common/VpnStateReconciler.mjs';
import { PowerPolicyEngine } from './core/PowerPolicyEngine.mjs';
${ctrlJs}`,
      'utf8'
    );
    const { RealCtrlReattachHarness } = await import(pathToFileURL(p).href);

    const realDateNow = Date.now;
    Date.now = () => clock.now();
    try {
      const makeCtrl = () => {
        const h = new RealCtrlReattachHarness();
        h.disposed = false;
        h.activeStage2Mode = true;
        h.activeCtrlGeneration = 1;
        h.activeExtensionGeneration = 1;
        h.activeRequestId = 'req_live';
        h.uiVisible = true;
        h.isScreenActive = true;
        h.reattachVerificationPending = false;
        h.reattachVerificationTimedOut = false;
        h.reattachTimeoutReasonCode = '';
        h.reattachBaselineExtUpdatedAtMs = 0;
        h.reattachVerificationNote = '';
        h.lastSyncCmdMs = 0;
        h.manuallyStoppedOrRevoked = false;
        h.lowPowerModeEnabled = true;
        h.userBaseMemLimitMb = 32;
        h.allowFreeOsMemoryOnDrop = true;
        h.allowBackgroundRun = true;
        h.autoReconnectEnabled = true;
        h.lastFormalMode = true;
        h.lastDryRun = false;
        h.lastSystemPowerMode = 600;
        h.lastThermalLevel = 0;
        h.lastPowerCommandSent = '';
        h.lastPowerCommandSessionGen = 0;
        h.lastRuntimePrefWriteFailed = false;
        h.lastPowerDecision = { metricsSyncIntervalMs: 6000, uiRefreshIntervalMs: 5000, logFlushIntervalMs: 30000 };
        h.stateMachine = new StateMachineMod.ConnectionStateMachine();
        const g = h.stateMachine.beginConnecting('req_live', 'init', clock.now() - 60_000);
        h.stateMachine.confirmConnected(g, 15, true, true, 'ok', clock.now() - 59_000);
        h.activeCtrlGeneration = g;
        h.reattachVerifier = new ReattachMod.ReattachVerificationCoordinator(
          [1500, 3000, 5000],
          12000,
          () => clock.now(),
          (fn, ms) => clock.setTimeout(fn, ms),
          (id) => clock.clearTimeout(id)
        );
        h.stopVerifier = { isPending: () => false, cancel: () => {} };
        h.retryScheduler = new RetryMod.RetryScheduler((fn, ms) => clock.setTimeout(fn, ms), (id) => clock.clearTimeout(id));
        h.connectWatchdog = new RetryMod.RetryScheduler((fn, ms) => clock.setTimeout(fn, ms), (id) => clock.clearTimeout(id));
        h.reconnectPolicy = { isNetworkAvailable: () => true, onUserManualStop: () => {}, onConnectedSucceeded: () => {}, isAutoReconnectEnabled: () => true, isUserDesiringConnected: () => true, getAttemptCount: () => 0 };
        h.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
        h.rateTracker = { getLatest: () => ({ rxRateBps: 0, txRateBps: 0, sampledAtMs: 0 }), reset: () => {} };
        h.telemetry = { updatePowerSnapshot: () => {}, recordMarker: () => {}, resetActiveSessionUptime: () => {}, recordConnected: () => {}, recordRecoveryCompleted: () => {}, recordDisconnect: () => {} };
        h.notificationService = { cancelCard: async () => {} };
        h.onStatePushHook = null;
        h.getTargetExtensionGeneration = () => h.activeExtensionGeneration;
        h.rearmExtensionCommonEvent = () => {};
        h.persistRuntimePreferencePatch = () => true;
        h.ingestExtensionMetrics = () => {};
        h.clearRetainedSessionContext = () => { h.retainedCleared = true; };
        h.retainedCleared = false;
        h.syncCmds = [];
        h.sendRuntimeCommand = (action) => { if (action === 'SYNC_METRICS') h.syncCmds.push(clock.now()); return true; };
        h.extSnap = {
          generation: 1,
          requestId: 'req_live',
          lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
          phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
          connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
          extensionAlive: true,
          coreRunning: true,
          dataPlaneAttached: true,
          tunFd: 15,
          updatedAtMs: clock.now() - 30_000
        };
        h.uiCtrl = { generation: 1, requestId: 'req_live', desiredAction: ProbeModels.DesiredVpnAction.START };
        h.osCheck = ProbeModels.SystemVpnActiveCheck.UNAVAILABLE;
        h.probeService = {
          invalidateOsVpnCheckCache: () => {},
          syncControlStateConnected: () => {},
          readSnapshot: () => ReconcilerMod.VpnStateReconciler.reconcile(h.uiCtrl, h.extSnap, h.osCheck, clock.now()),
          refreshSnapshotWithSystemCheck: async () => ReconcilerMod.VpnStateReconciler.reconcile(h.uiCtrl, h.extSnap, h.osCheck, clock.now()),
          getBridge: () => ({
            loadExtensionSnapshot: () => h.extSnap,
            loadUiControlState: () => h.uiCtrl,
            setLogFlushIntervalMs: () => {},
            clearRuntimeSingBoxConfig: () => {}
          })
        };
        h.syncStateFromRuntime = () => {
          const vpnSnap = h.probeService.readSnapshot();
          h.reconcileIntoStateMachine(vpnSnap, h.extSnap);
          return h.stateMachine.getSnapshot();
        };
        return h;
      };

      // Scenario A: Pending verification -> lock screen (pauseForBackground) -> onPageShow with latestPower.isScreenActive=true
      // (MUST update isScreenActive BEFORE arming verifier!) -> reaches bounded timeout cleanly instead of hanging forever!
      const h1 = makeCtrl();
      assert.equal(h1.beginForegroundReverificationIfStale(), true);
      assert.equal(h1.reattachVerifier.isPending(), true);
      // Lock screen while pending: zero background timers!
      h1.onPowerSampled({ isScreenActive: false, powerMode: 600 }, true);
      h1.onVisibilityChanged(false, { isScreenActive: false, powerMode: 600 });
      assert.equal(h1.reattachVerifier.isPending(), false, 'zero background polling while locked/hidden');
      assert.equal(clock.activeTimerCount(), 0);
      await clock.advance(60_000);
      assert.equal(h1.syncCmds.length, 1, 'zero SYNC_METRICS while locked');

      // Unlock via onPageShow (passing latestPower.isScreenActive = true while h1.isScreenActive was false!)
      h1.onVisibilityChanged(true, { isScreenActive: true, powerMode: 600 });
      h1.beginForegroundReverificationIfStale();
      assert.equal(h1.reattachVerifier.isPending(), true, 'onPageShow MUST restore bounded foreground verifier even when pending was already true');

      // Also verify maybeRequestMetricsSync does NOT spam SYNC_METRICS every 1.5s while verifier is active
      const syncBefore = h1.syncCmds.length;
      h1.maybeRequestMetricsSync(clock.now() + 2000);
      h1.maybeRequestMetricsSync(clock.now() + 4000);
      assert.equal(h1.syncCmds.length, syncBefore, 'maybeRequestMetricsSync must not spam every 1.5s while bounded verifier owns schedule');

      // Let UNAVAILABLE exhaust bounded attempts -> times out cleanly into ACTION_REQUIRED
      await clock.advance(15_000);
      assert.equal(h1.reattachVerificationPending, false);
      assert.equal(h1.reattachVerificationTimedOut, true);
      assert.equal(h1.stateMachine.getState(), ProbeModels.ConnectionState.ACTION_REQUIRED);
      assert.equal(clock.activeTimerCount(), 0);

      // Scenario B: Wake via SCREEN_ON (onPowerSampled only, without onPageShow) when pending was paused!
      const h2 = makeCtrl();
      assert.equal(h2.beginForegroundReverificationIfStale(), true);
      h2.onPowerSampled({ isScreenActive: false, powerMode: 600 }, true);
      assert.equal(h2.reattachVerifier.isPending(), false);
      h2.onPowerSampled({ isScreenActive: true, powerMode: 600 }, true);
      assert.equal(h2.reattachVerifier.isPending(), true, 'SCREEN_ON while uiVisible=true MUST restore bounded foreground verifier');
      await clock.advance(15_000);
      assert.equal(h2.reattachVerificationTimedOut, true);

      // Scenario C (Special R1 cross-check): Wake pending while SAME-GEN valid L3 rebuild marker is in flight (takes 18s!)
      // ~9.5s reattach timeout MUST NOT wipe the 45s recovering session; hand off to RETRYING and converge to CONNECTED at 18s!
      const h3 = makeCtrl();
      assert.equal(h3.beginForegroundReverificationIfStale(), true);
      const l3Start = clock.now();
      h3.extSnap = {
        generation: 1,
        requestId: 'req_live',
        lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR,
        phase: ProbeModels.Stage1ProbePhase.ERROR,
        connectionStateMirror: ProbeModels.ConnectionState.RETRYING,
        extensionAlive: true,
        coreRunning: false,
        dataPlaneAttached: false,
        tunFd: -1,
        lastErrorCode: 0,
        rebuildMarker: {
          generation: 1,
          operationId: 9,
          startedAtMs: l3Start,
          deadlineAtMs: l3Start + 45_000
        },
        updatedAtMs: l3Start
      };
      h3.osCheck = ProbeModels.SystemVpnActiveCheck.NO_VPN;
      await clock.advance(10_500); // past 9.5s reattach window, still well within 45s L3 rebuild!
      assert.equal(h3.retainedCleared, false, 'same-gen valid L3 rebuild must NOT be wiped at 9.5s');
      assert.equal(h3.activeStage2Mode, true, 'session stays active during valid same-gen L3 rebuild');
      assert.equal(h3.stateMachine.getState(), ProbeModels.ConnectionState.RETRYING, 'handed off to RETRYING');

      // At 18s, L3 rebuild completes with ACTIVE + VPN_STILL_ACTIVE -> converges cleanly to CONNECTED!
      await clock.advance(7_500);
      h3.osCheck = ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE;
      h3.extSnap = {
        ...ProbeModels.createDefaultExtensionSnapshot(),
        generation: 1,
        requestId: 'req_live',
        lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
        phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
        connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
        extensionAlive: true,
        coreRunning: true,
        dataPlaneAttached: true,
        tunFd: 29,
        lastErrorCode: 0,
        note: 'L3 rebuilt',
        updatedAtMs: clock.now()
      };
      h3.syncStateFromRuntime();
      assert.equal(h3.stateMachine.getState(), ProbeModels.ConnectionState.CONNECTED, 'L3 rebuild completing at 18s settles to CONNECTED');

      // Scenario D: Expired (>45s) rebuildMarker, wrong-gen rebuildMarker, and real revocation MUST end cleanly!
      const hExpired = makeCtrl();
      hExpired.beginForegroundReverificationIfStale();
      const oldL3Start = clock.now() - 50_000;
      hExpired.extSnap = {
        ...ProbeModels.createDefaultExtensionSnapshot(),
        generation: 1,
        requestId: 'req_live',
        lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR,
        phase: ProbeModels.Stage1ProbePhase.ERROR,
        connectionStateMirror: ProbeModels.ConnectionState.RETRYING,
        extensionAlive: true,
        coreRunning: false,
        dataPlaneAttached: false,
        tunFd: -1,
        rebuildMarker: { generation: 1, operationId: 10, startedAtMs: oldL3Start, deadlineAtMs: oldL3Start + 45_000 },
        updatedAtMs: oldL3Start
      };
      hExpired.osCheck = ProbeModels.SystemVpnActiveCheck.NO_VPN;
      await clock.advance(10_500);
      assert.equal(hExpired.stateMachine.getState(), ProbeModels.ConnectionState.DISCONNECTED, 'expired L3 rebuild marker must end cleanly');
      assert.equal(hExpired.retainedCleared, true);

      const hWrongGen = makeCtrl();
      hWrongGen.beginForegroundReverificationIfStale();
      const curNow = clock.now();
      hWrongGen.extSnap = {
        ...ProbeModels.createDefaultExtensionSnapshot(),
        generation: 1,
        requestId: 'req_live',
        lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR,
        phase: ProbeModels.Stage1ProbePhase.ERROR,
        connectionStateMirror: ProbeModels.ConnectionState.RETRYING,
        extensionAlive: true,
        coreRunning: false,
        dataPlaneAttached: false,
        tunFd: -1,
        rebuildMarker: { generation: 99, operationId: 11, startedAtMs: curNow, deadlineAtMs: curNow + 45_000 },
        updatedAtMs: curNow
      };
      hWrongGen.osCheck = ProbeModels.SystemVpnActiveCheck.NO_VPN;
      await clock.advance(10_500);
      assert.equal(hWrongGen.stateMachine.getState(), ProbeModels.ConnectionState.DISCONNECTED, 'mismatched-gen rebuild marker must NOT keep session alive');

      const hRevoked = makeCtrl();
      hRevoked.beginForegroundReverificationIfStale();
      hRevoked.uiCtrl = {
        ...ProbeModels.createDefaultUiControlState(),
        generation: 1,
        requestId: 'req_live',
        desiredAction: ProbeModels.DesiredVpnAction.STOP,
        stopConfirmedBySystem: true
      };
      hRevoked.osCheck = ProbeModels.SystemVpnActiveCheck.NO_VPN;
      await clock.advance(10_500);
      assert.equal(hRevoked.stateMachine.getState(), ProbeModels.ConnectionState.DISCONNECTED, 'real STOP/revocation must end cleanly');
    } finally {
      Date.now = realDateNow;
    }
  });
});

describe('R1-3 (P0): Same-gen established session ERR_CONFIG_MISSING vs OS NO_VPN race', () => {
  it('SystemProbeService.refreshSnapshotWithSystemCheck preserves ERR_CONFIG_MISSING (-2002) for established session without relaxing ordinary NO_VPN cleanup', async () => {
    const svcSrc = readEts('services/SystemProbeService.ets');
    const svcJs = compileMethodsToClass(svcSrc, 'RealSvcReclaimHarness', [
      'public readSnapshot(',
      'public async refreshSnapshotWithSystemCheck('
    ]);
    const p = path.join(tmpDir, `r1_3_svc_${Date.now()}.mjs`);
    fs.writeFileSync(
      p,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnStateReconciler } from './common/VpnStateReconciler.mjs';
${svcJs}`,
      'utf8'
    );
    const { RealSvcReclaimHarness } = await import(pathToFileURL(p).href);

    const runCase = async (extInit) => {
      const svc = new RealSvcReclaimHarness();
      let ext = { ...extInit };
      let ui = {
        generation: 5,
        requestId: 'client_5',
        desiredAction: ProbeModels.DesiredVpnAction.START,
        phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
        connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
        authorizationGranted: true,
        activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
        stopConfirmedBySystem: false,
        lastErrorCode: 0,
        lastErrorMessage: '',
        updatedAtMs: 1000,
        note: ''
      };
      svc.lastOsVpnCheck = ProbeModels.SystemVpnActiveCheck.UNAVAILABLE;
      svc.lastOsVpnCheckGen = 0;
      svc.inFlightOsCheckKey = '';
      svc.inFlightOsCheckPromise = null;
      svc.checkSystemVpnActive = async () => ProbeModels.SystemVpnActiveCheck.NO_VPN;
      svc.appendUiEvent = () => {};
      svc.bridge = {
        loadUiControlState: () => ({ ...ui }),
        saveUiControlState: (u) => { ui = { ...u }; return true; },
        loadExtensionSnapshot: () => ({ ...ext }),
        saveExtensionSnapshot: (e) => { ext = { ...e }; return true; },
        clearRuntimeSingBoxConfig: () => {},
        loadReconciledSnapshot: (osCheck) => ReconcilerMod.VpnStateReconciler.reconcile(ui, ext, osCheck, Date.now())
      };
      const snap = await svc.refreshSnapshotWithSystemCheck();
      return { snap, ui, ext };
    };

    // Case 1: Extension reclaimed & restarted on same gen=5 -> writes ERR_CONFIG_MISSING (-2002) while OS returns NO_VPN
    const reclaimed = await runCase({
      generation: 5,
      requestId: 'client_5',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR,
      phase: ProbeModels.Stage1ProbePhase.ERROR,
      connectionStateMirror: ProbeModels.ConnectionState.FAILED,
      extensionAlive: false,
      coreRunning: false,
      dataPlaneAttached: false,
      tunFd: -1,
      lastErrorCode: -2002,
      coreErrorCode: 'ERR_CONFIG_MISSING',
      lastErrorMessage: 'Missing sing-box config JSON in sandbox for Stage 2 session.',
      updatedAtMs: Date.now(),
      note: 'config missing after restart'
    });
    assert.equal(reclaimed.snap.phase, ProbeModels.Stage1ProbePhase.ERROR, 'refreshSnapshotWithSystemCheck MUST NOT swallow ERR_CONFIG_MISSING into IDLE');
    assert.equal(reclaimed.snap.coreErrorCode, 'ERR_CONFIG_MISSING');
    assert.equal(reclaimed.ext.coreErrorCode, 'ERR_CONFIG_MISSING');
    assert.equal(reclaimed.ui.desiredAction, ProbeModels.DesiredVpnAction.START);

    // Case 2: Ordinary stale ACTIVE snapshot with NO_VPN (genuine revocation / crash without ERR_CONFIG_MISSING) -> MUST STILL CLEAR!
    const ordinaryRevoked = await runCase({
      generation: 5,
      requestId: 'client_5',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
      phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      extensionAlive: true,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 19,
      lastErrorCode: 0,
      coreErrorCode: '',
      lastErrorMessage: '',
      updatedAtMs: Date.now() - 20_000,
      note: 'stale active'
    });
    assert.equal(ordinaryRevoked.snap.phase, ProbeModels.Stage1ProbePhase.IDLE, 'ordinary NO_VPN cleanup must remain strict');
    assert.equal(ordinaryRevoked.ui.desiredAction, ProbeModels.DesiredVpnAction.NONE);

    // Case 3: Full SystemProbeService -> ConnectionController.reconcileIntoStateMachine chain:
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const ctrlJs = compileMethodsToClass(ctrlSrc, 'RealCtrlReclaimHarness', [
      'private reconcileIntoStateMachine(',
      'private recordVpnLoss(',
      'private scheduleBoundedRetry(',
      'public hasActiveReconnectContext('
    ]);
    const pCtrl = path.join(tmpDir, `r1_3_ctrl_${Date.now()}.mjs`);
    fs.writeFileSync(
      pCtrl,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck, TUNNEL_REBUILD_MARKER_TTL_MS, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnStateReconciler } from './common/VpnStateReconciler.mjs';
${ctrlJs}`,
      'utf8'
    );
    const { RealCtrlReclaimHarness } = await import(pathToFileURL(pCtrl).href);

    const runControllerChain = (opts) => {
      const c = new RealCtrlReclaimHarness();
      c.disposed = false;
      c.activeStage2Mode = true;
      c.activeExtensionGeneration = 5;
      c.activeRequestId = 'client_5';
      c.lastFormalMode = true;
      c.lastDryRun = false;
      c.autoReconnectEnabled = opts.autoReconnect;
      c.manuallyStoppedOrRevoked = opts.manuallyStopped;
      c.sessionEstablishedInCurrentCtrlGen = opts.established;
      c.lastProfile = opts.hasContext ? { profileId: 'node_a' } : null;
      c.lastDnsPolicy = opts.hasContext ? { remoteDns: '1.1.1.1' } : null;
      c.lastTunConfig = opts.hasContext ? { mtu: 1400 } : null;
      c.reattachVerificationPending = false;
      c.outageStartedMs = 0;
      c.recoveryInProgress = false;
      c.stateMachine = new StateMachineMod.ConnectionStateMachine();
      const g = c.stateMachine.beginConnecting('client_5', 'start', 1000);
      if (opts.established) {
        c.stateMachine.confirmConnected(g, 18, true, true, 'ok', 1001);
      }
      c.activeCtrlGeneration = g;
      c.retryScheduledCount = 0;
      c.retryScheduler = {
        hasProcessedError: () => false,
        markErrorProcessed: () => true,
        schedule: () => { c.retryScheduledCount += 1; return true; },
        cancel: () => {},
        clearProcessedErrors: () => {}
      };
      c.connectWatchdog = { cancel: () => {} };
      c.reattachVerifier = { isPending: () => false, cancel: () => {} };
      c.stopVerifier = { isPending: () => false, cancel: () => {} };
      c.reconnectPolicy = {
        isAutoReconnectEnabled: () => c.autoReconnectEnabled,
        isUserDesiringConnected: () => !c.manuallyStoppedOrRevoked,
        isNetworkAvailable: () => true,
        getAttemptCount: () => 0,
        onUserManualStop: () => {},
        onCoreError: (_code, recoverable) => (recoverable && c.autoReconnectEnabled && !c.manuallyStoppedOrRevoked
          ? { action: 'SCHEDULE_RETRY', delayMs: 1000, attempt: 1, reason: 'ext_reclaim_recovery' }
          : { action: 'FAIL_EXHAUSTED', delayMs: -1, attempt: 0, reason: 'non_recoverable_or_disabled' })
      };
      c.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
      c.telemetry = { recordDisconnect: () => {}, recordMarker: () => {}, recordConnected: () => {}, recordRecoveryCompleted: () => {} };
      c.notificationService = { cancelCard: async () => {} };
      c.clearRetainedSessionContext = () => { c.lastProfile = null; c.lastDnsPolicy = null; c.lastTunConfig = null; };
      c.pushNotificationUpdate = async () => {};
      c.onStatePushHook = null;
      c.probeService = { getBridge: () => ({ loadUiControlState: () => opts.ui, loadExtensionSnapshot: () => opts.ext }) };
      c.reconcileIntoStateMachine(opts.snap, opts.ext);
      return c;
    };

    const cEstablished = runControllerChain({
      established: true, hasContext: true, autoReconnect: true, manuallyStopped: false,
      snap: reclaimed.snap, ui: reclaimed.ui, ext: reclaimed.ext
    });
    assert.equal(cEstablished.retryScheduledCount, 1, 'established same-gen reclaim MUST schedule bounded recovery');
    assert.equal(cEstablished.stateMachine.getState(), ProbeModels.ConnectionState.RETRYING);

    const cFirstStart = runControllerChain({
      established: false, hasContext: true, autoReconnect: true, manuallyStopped: false,
      snap: reclaimed.snap, ui: reclaimed.ui, ext: reclaimed.ext
    });
    assert.equal(cFirstStart.retryScheduledCount, 0, 'first-start ERR_CONFIG_MISSING must NOT auto-retry');
    assert.equal(cFirstStart.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);

    const cNoAuto = runControllerChain({
      established: true, hasContext: true, autoReconnect: false, manuallyStopped: false,
      snap: reclaimed.snap, ui: reclaimed.ui, ext: reclaimed.ext
    });
    assert.equal(cNoAuto.retryScheduledCount, 0, 'autoReconnect=false must NOT auto-retry on reclaim');

    const cUserStopped = runControllerChain({
      established: true, hasContext: true, autoReconnect: true, manuallyStopped: true,
      snap: reclaimed.snap, ui: reclaimed.ui, ext: reclaimed.ext
    });
    assert.equal(cUserStopped.retryScheduledCount, 0, 'user-stopped session must NOT auto-retry on reclaim');

    const cNoContext = runControllerChain({
      established: true, hasContext: false, autoReconnect: true, manuallyStopped: false,
      snap: reclaimed.snap, ui: reclaimed.ui, ext: reclaimed.ext
    });
    assert.equal(cNoContext.retryScheduledCount, 0, 'missing retained context must NOT auto-retry on reclaim');

    const cOrdinaryRevoked = runControllerChain({
      established: true, hasContext: true, autoReconnect: true, manuallyStopped: false,
      snap: ordinaryRevoked.snap, ui: ordinaryRevoked.ui, ext: ordinaryRevoked.ext
    });
    assert.equal(cOrdinaryRevoked.retryScheduledCount, 0, 'ordinary NO_VPN revocation must NOT auto-retry');
    assert.equal(cOrdinaryRevoked.stateMachine.getState(), ProbeModels.ConnectionState.DISCONNECTED);
    assert.equal(cOrdinaryRevoked.manuallyStoppedOrRevoked, true);
  });
});

describe('R1-4 (P0/P1): Failover mid-switch candidate removal, PAUSED_NEED_REVIEW preservation, describeLastSwitch, UNTESTED status, and 31+ candidates', () => {
  it('cancels in-flight switch when active target B is removed while C remains, preserves PAUSED_NEED_REVIEW across evaluate(), fixes describeLastSwitch & UNTESTED status, and exposes 31+ addable nodes', () => {
    const p = new FailoverMod.NodeFailoverPolicy(() => true);
    p.updateSettings({ enabled: true, candidateProfileIds: ['node_b', 'node_c'], pinned: false });
    p.onUserStarted(1000);
    const token = p.beginSwitch('node_a', 'node_b', 'SWITCH_RECOVERY_EXHAUSTED', 1000);
    assert.ok(token > 0);

    // User removes B while C remains -> enabled stays true, but pending switch to B MUST be invalidated!
    p.updateSettings({ enabled: true, candidateProfileIds: ['node_c'], pinned: false });
    assert.equal(
      p.completeSwitch(token, true, 'node_b', '', 2000),
      false,
      'late completeSwitch for removed candidate B must be rejected'
    );

    // pauseForManualIntervention('PAUSED_NEED_REVIEW') MUST NOT be overwritten by EXHAUSTED on subsequent evaluate()!
    p.pauseForManualIntervention('PAUSED_NEED_REVIEW');
    const dec = p.evaluate({
      activeProfileId: 'node_a',
      connectionState: 'CONNECTED',
      errorCode: '',
      physicalOnline: true,
      endToEndStatus: 'UNTESTED',
      endToEndCheckedAtMs: 0
    }, 3000);
    assert.equal(dec.reasonCode, 'PAUSED_NEED_REVIEW', 'evaluate() must preserve PAUSED_NEED_REVIEW instead of overwriting with EXHAUSTED');
    const bZh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const statusText = FailoverMod.NodeFailoverPolicy.describeStatus(p.getStatus(3000), bZh, 3000);
    assert.equal(statusText, bZh.failoverStatePausedNeedReview);
    assert.equal(statusText.includes('3 次'), false);

    // CONNECTED + UNTESTED MUST NOT say "当前节点工作正常"!
    const p2 = new FailoverMod.NodeFailoverPolicy(() => true);
    p2.updateSettings({ enabled: true, candidateProfileIds: ['node_b'], pinned: false });
    p2.onUserStarted(1000);
    p2.evaluate({
      activeProfileId: 'node_a',
      connectionState: 'CONNECTED',
      errorCode: '',
      physicalOnline: true,
      endToEndStatus: 'UNTESTED',
      endToEndCheckedAtMs: 0
    }, 1100);
    const untestedText = FailoverMod.NodeFailoverPolicy.describeStatus(p2.getStatus(1100), bZh, 1100);
    assert.notEqual(untestedText, bZh.failoverStateHealthy, 'CONNECTED + UNTESTED must NOT claim current node is healthy');

    // describeLastSwitch on ERR_ROLLBACK_SELECT_PERSIST_FAILED MUST NOT contain contradictory "原来的选择已保留"!
    const rollbackFailMsg = FailoverMod.NodeFailoverPolicy.describeLastSwitch(
      {
        atMs: 5000,
        fromProfileId: 'node_a',
        toProfileId: 'node_b',
        reasonCode: 'SWITCH_REPEATED_FAILURES',
        ok: false,
        errorCode: 'ERR_ROLLBACK_SELECT_PERSIST_FAILED',
        actualSelectedProfileId: 'node_b'
      },
      (id) => (id === 'node_a' ? 'Alpha' : 'Bravo'),
      bZh,
      5000
    );
    assert.equal(rollbackFailMsg.includes('原来的选择已保留'), false, 'must not contradict rollback persist failure');
    assert.ok(rollbackFailMsg.includes('Bravo'));
    const bHant = LocaleMod.LocaleManager.getBundle('zh-Hant');
    const bEn = LocaleMod.LocaleManager.getBundle('en');
    assert.notEqual(FailoverMod.NodeFailoverPolicy.describeStatus(p2.getStatus(1100), bHant, 1100), bHant.failoverStateHealthy);
    assert.notEqual(FailoverMod.NodeFailoverPolicy.describeStatus(p2.getStatus(1100), bEn, 1100), bEn.failoverStateHealthy);
    const hantRb = FailoverMod.NodeFailoverPolicy.describeLastSwitch(
      { atMs: 5000, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_REPEATED_FAILURES', ok: false, errorCode: 'ERR_ROLLBACK_SELECT_PERSIST_FAILED', actualSelectedProfileId: 'node_b' },
      (id) => (id === 'node_a' ? 'Alpha' : 'Bravo'),
      bHant,
      5000
    );
    assert.equal(hantRb.includes('原來的選擇已保留'), false, 'zh-Hant must not contradict rollback persist failure');
    const enRb = FailoverMod.NodeFailoverPolicy.describeLastSwitch(
      { atMs: 5000, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_REPEATED_FAILURES', ok: false, errorCode: 'ERR_ROLLBACK_SELECT_PERSIST_FAILED', actualSelectedProfileId: 'node_b' },
      (id) => (id === 'node_a' ? 'Alpha' : 'Bravo'),
      bEn,
      5000
    );
    assert.equal(enRb.includes('previous choice was kept'), false, 'en must not contradict rollback persist failure');

    // Index.refreshNodeFailoverLists MUST NOT slice(0, 30) and SettingsTabView must expose searchable/paginated add list for 31+ nodes!
    const indexSrc = readEts('pages/Index.ets');
    const refreshListFn = extractBalancedMethod(indexSrc, 'private refreshNodeFailoverLists(');
    assert.equal(refreshListFn.includes('.slice(0, 30)'), false, 'must not truncate addable backup candidates at 30');
    const settingsSrc = readEts('ui/SettingsTabView.ets');
    assert.ok(settingsSrc.includes('failoverAddSearchQuery') || settingsSrc.includes('failoverAddVisibleLimit'), 'SettingsTabView must provide search or pagination for 31+ candidates');
  });
});

describe('R1-5 (P0): LinkFlowVpnExtensionAbility single-destroy ownership, deferred create/protect race, and L3 reject cleanup', () => {
  it('destroys every VpnConnection at most once across onDestroy during protect/create, late resolve/reject, destroy reject, L3 create reject, and next-gen start', async () => {
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const extJs = compileMethodsToClass(extSrc, 'RealExtConnHarness', [
      'onDestroy(',
      'private async initializeProbeTunnel(',
      'private isConfirmedIpv6UnsupportedError(',
      'private destroyConnectionOnce(',
      'private pruneSettledDestroyClaims(',
      'private async destroyAbandonedConnection(',
      'private async finalizeDestroy('
    ]);
    const p = path.join(tmpDir, `r1_5_ext_${Date.now()}.mjs`);
    fs.writeFileSync(
      p,
      `import { ConnectionState, ExtensionLifecycleState, SplitTunnelMode, Stage1ProbePhase, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnConfigRules } from './common/VpnConfigRules.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
const LOG_DOMAIN = 0;
const LOG_TAG = 't';
const MAX_SETTLED_DESTROY_CLAIMS = 8;
const API26_MAX_SPLIT_APPS = 256;
const VPN_EVENT_CODE_DISCONNECTED = 2;
const VPN_EVENT_CODE_ERROR = 3;
const VPN_EVENT_CODE_RUNNING = 4;
const VPN_EVENT_CODE_CORE_READY = 5;
const hilog = { info: () => {}, warn: () => {} };
export const env = {
  createConnFn: null,
  startCoreFn: () => ({ ok: true, running: true, sessionId: 1, errorCode: '', errorMessage: '' }),
  stopCoreFn: () => ({ ok: true, detail: 'ok', errorCode: '' })
};
const PrivacyConsent = { isCurrent: () => true };
const vpnExtension = { createVpnConnection: () => env.createConnFn() };
const NativeCoreAdapter = {
  startCore: (...a) => env.startCoreFn(...a),
  stopCore: () => env.stopCoreFn()
};
${extJs}
const LinkFlowVpnExtensionAbility = RealExtConnHarness;`,
      'utf8'
    );
    const mod = await import(pathToFileURL(p).href);

    const makeExt = () => {
      const e = new mod.RealExtConnHarness();
      e.context = { filesDir: '/tmp', cacheDir: '/tmp' };
      e.vpnConnection = null;
      e.currentTunFd = -1;
      e.currentTunMtu = 1400;
      e.activeGeneration = 1;
      e.activeRequestId = 'req_1';
      e.activeRequest = { generation: 1, requestId: 'req_1', singBoxConfigPath: '' };
      e.activeSplitMode = ProbeModels.SplitTunnelMode.ALLOW_LIST;
      e.protectStatus = 'pending';
      e.destroying = false;
      e.rebuildingTunnel = false;
      e.activeRebuildOpId = 0;
      e.coreRunning = false;
      e.coreEnabledForSession = false;
      e.appliedSplitCount = 0;
      e.appliedAcceptIpv6 = false;
      e.ipv6CoverageState = 'unknown';
      e.metricsSampleSeq = 0;
      e.consumedConfigToken = '';
      e.activeSingBoxConfigJson = '';
      e.diskSnap = { generation: 1, destroyResult: ProbeModels.VpnDestroyResult.NONE };
      e.savedSnaps = [];
      e.bridge = {
        loadExtensionSnapshot: () => e.diskSnap,
        clearRuntimeSingBoxConfig: () => {},
        flushPendingEvents: () => {}
      };
      e.saveExtensionSnapshot = (s) => { e.diskSnap = s; e.savedSnaps.push(s); };
      e.buildBaseSnapshot = (lc, ph, cm, alive) => ({
        generation: e.activeGeneration, requestId: e.activeRequestId, lifecycleState: lc, phase: ph,
        connectionStateMirror: cm, extensionAlive: alive, tunFd: -1, previousTunFd: -1, tunMtu: 1400,
        lastErrorCode: 0, lastErrorMessage: '', destroyResult: ProbeModels.VpnDestroyResult.NONE, note: ''
      });
      e.buildDestroyedSnapshot = (g, r, pf, note) => ({
        generation: g, requestId: r, lifecycleState: ProbeModels.ExtensionLifecycleState.DESTROYED,
        phase: ProbeModels.Stage1ProbePhase.IDLE, connectionStateMirror: ProbeModels.ConnectionState.DISCONNECTED,
        extensionAlive: false, tunFd: -1, previousTunFd: pf, destroyResult: ProbeModels.VpnDestroyResult.SUCCEEDED,
        lastErrorCode: 0, lastErrorMessage: '', note
      });
      e.publishStateEvent = () => {};
      e.explainVpnError = (c, m) => `err_${c}:${m}`;
      e.recordEvent = () => {};
      e.cancelScreenOffIdleCooldown = () => {};
      e.unregisterPowerAndThermalObservers = () => {};
      e.unregisterCommandWatcher = () => {};
      e.unregisterNetworkObserver = () => {};
      e.recoveryExecutor = { onUserManualStop: () => {}, isTunnelRebuildOperationActive: () => true, markHealthy: () => {} };
      return e;
    };

    const reqProbe = {
      requestId: 'req_1',
      generation: 1,
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.huawei.hmos.browser'],
      includeSelfInSplit: false,
      isDefaultRoute: false,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: false,
      isDryRunOnly: false,
      isProbeSession: true
    };

    // Case A: onDestroy fires while localConn.create() is awaiting; finalizeDestroy's conn.destroy() REJECTS;
    // then localConn.create() resolves late -> MUST NOT call destroy() a 2nd time AND MUST NOT overwrite FAILED snapshot with SUCCEEDED!
    const createDef = deferred();
    const destroyDef = deferred();
    let conn1DestroyCalls = 0;
    const conn1 = {
      protectProcessNet: async () => {},
      create: () => createDef.promise,
      destroy: () => { conn1DestroyCalls += 1; return destroyDef.promise; }
    };
    mod.env.createConnFn = () => conn1;

    const e1 = makeExt();
    const initP1 = e1.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqProbe, 1, 0);
    await Promise.resolve();
    await Promise.resolve();
    // Trigger onDestroy mid-create
    e1.onDestroy();
    destroyDef.reject({ code: 99, message: 'kernel busy' });
    await Promise.resolve();
    await Promise.resolve();
    assert.equal(e1.diskSnap.destroyResult, ProbeModels.VpnDestroyResult.FAILED);

    // Late create() resolves after onDestroy + failed finalizeDestroy
    createDef.resolve(77);
    await initP1;
    assert.equal(conn1DestroyCalls, 1, 'conn1.destroy() must be called ONCE (never double-destroyed)');
    assert.equal(e1.diskSnap.destroyResult, ProbeModels.VpnDestroyResult.FAILED, 'destroy failure snapshot must NOT be overwritten with SUCCEEDED');

    // Case B: L3 rebuild localConn.create() rejects normally while stillValid() is true -> localConn MUST be destroyed once (no leak)!
    let l3DestroyCalls = 0;
    const connL3 = {
      protectProcessNet: async () => {},
      create: async () => { throw { code: 2200001, message: 'bad param' }; },
      destroy: async () => { l3DestroyCalls += 1; }
    };
    mod.env.createConnFn = () => connL3;
    const e2 = makeExt();
    e2.activeRebuildOpId = 42;
    await e2.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqProbe, 1, 42);
    assert.equal(l3DestroyCalls, 1, 'L3 rejected create() must destroy its local VpnConnection cleanly');

    // Case C: onDestroy during protectProcessNet(), then late protect resolves -> destroyed ONCE, never enters create()!
    const protDef = deferred();
    let protDestroyCalls = 0;
    let protCreateCalls = 0;
    const connProt = {
      protectProcessNet: () => protDef.promise,
      create: async () => { protCreateCalls += 1; return 88; },
      destroy: async () => { protDestroyCalls += 1; }
    };
    mod.env.createConnFn = () => connProt;
    const e3 = makeExt();
    const initP3 = e3.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqProbe, 1, 0);
    await Promise.resolve();
    e3.onDestroy();
    await Promise.resolve();
    protDef.resolve();
    await initP3;
    assert.equal(protDestroyCalls, 1, 'onDestroy during protectProcessNet must destroy connection ONCE');
    assert.equal(protCreateCalls, 0, 'aborted protectProcessNet must never call create()');

    // Case D: onDestroy during create(), then create() REJECTS late -> still destroyed ONCE and no error overwrite!
    const createRejDef = deferred();
    let rejDestroyCalls = 0;
    const connRej = {
      protectProcessNet: async () => {},
      create: () => createRejDef.promise,
      destroy: async () => { rejDestroyCalls += 1; }
    };
    mod.env.createConnFn = () => connRej;
    const e4 = makeExt();
    const initP4 = e4.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, reqProbe, 1, 0);
    await Promise.resolve();
    await Promise.resolve();
    e4.onDestroy();
    await Promise.resolve();
    createRejDef.reject({ code: 2200099, message: 'late fail' });
    await initP4;
    assert.equal(rejDestroyCalls, 1, 'late create() reject after onDestroy must destroy ONCE');

    // Case E: Next generation (gen=2) starts while old gen=1 destroy() is still pending -> gen=1 settle MUST NOT touch gen=2 snapshot or conn!
    const oldDestroyDef = deferred();
    let gen1DestroyCalls = 0;
    const connOld = {
      protectProcessNet: async () => {},
      create: async () => 55,
      destroy: () => { gen1DestroyCalls += 1; return oldDestroyDef.promise; }
    };
    const e5 = makeExt();
    e5.activeGeneration = 1;
    e5.vpnConnection = connOld;
    const pOldDestroy = e5.finalizeDestroy(connOld, 55, 1, 'req_1');
    // Gen=2 takes over before gen=1 destroy settles!
    e5.activeGeneration = 2;
    e5.activeRequestId = 'req_2';
    e5.diskSnap = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 2,
      requestId: 'req_2',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
      destroyResult: ProbeModels.VpnDestroyResult.NONE
    };
    oldDestroyDef.resolve();
    await pOldDestroy;
    assert.equal(gen1DestroyCalls, 1);
    assert.equal(e5.diskSnap.generation, 2, 'slow gen=1 finalizeDestroy must NEVER overwrite gen=2 snapshot');
    assert.equal(e5.diskSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.ACTIVE);
  });
});

describe('R1-6 (P0): GradedRecoveryExecutor scheduled=false deferral/coalesce vs reject, no premature recordRecoveryCompleted, real enum names, and L4 snapshot protection', () => {
  it('real extension enum uses RECOVERY_SCHEDULED/RECOVERY_IN_FLIGHT/OFFLINE_PAUSED, deferred/offline scheduled=false is accepted (not FAILED), L4 terminal error is never overwritten by SYNC_METRICS ACTIVE, and recovery does not complete before L1 runs', async () => {
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const persistFn = extractBalancedMethod(extSrc, 'private persistReceiptsSnapshotWhenNotRunning(');
    assert.equal(persistFn.includes("'SCHEDULED'"), false, 'must use real RECOVERY_SCHEDULED enum');
    assert.equal(persistFn.includes("'EXECUTING'"), false, 'must use real RECOVERY_IN_FLIGHT enum');
    assert.ok(persistFn.includes("'RECOVERY_SCHEDULED'"));
    assert.ok(persistFn.includes("'RECOVERY_IN_FLIGHT'"));
    assert.ok(persistFn.includes("'OFFLINE_PAUSED'"));

    // Wire REAL GradedRecoveryExecutor + REAL LinkFlowVpnExtensionAbility command/metrics methods + REAL ConnectionController reconciliation!
    const clock = new FakeClock(1_770_000_000_000);
    const extJs = compileMethodsToClass(extSrc, 'RealExtRecHarness', [
      'private processSingleUiRuntimeCommand(',
      'private handleCriticalCommandQueue(',
      'private persistReceiptsSnapshotWhenNotRunning(',
      'private captureAndPersistCoreMetrics(',
      'private buildRecoverySummary(',
      'private recordCommandReceipt(',
      'private recordOneShotCommandHandled(',
      'private buildReceiptFingerprint('
    ]);
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const ctrlJs = compileMethodsToClass(ctrlSrc, 'RealCtrlRecHarness', [
      'private reconcilePendingRecoveryReceipt(',
      'private reconcileIntoStateMachine(',
      'private recordVpnLoss(',
      'private findReceiptInSnapshot(',
      'private clearPendingRecoveryCommand('
    ]);
    const p = path.join(tmpDir, `r1_6_recovery_${Date.now()}.mjs`);
    fs.writeFileSync(
      p,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck, VpnDestroyResult } from './common/ProbeModels.mjs';
import { RuntimeCommandQueue } from './common/RuntimeCommandQueue.mjs';
import { VpnStateReconciler } from './common/VpnStateReconciler.mjs';
const MAX_HANDLED_ONESHOT_KEYS = 64;
const RECOVERY_RECEIPT_TIMEOUT_MS = 8000;
const VPN_EVENT_CODE_ERROR = 3;
const VPN_EVENT_CODE_RECOVERY = 6;
const VPN_EVENT_CODE_RUNNING = 4;
export const coreHooks = { metrics: null };
const NativeCoreAdapter = {
  getCoreMetrics: () => coreHooks.metrics,
  notifyNetworkChange: () => ({ ok: true, detail: 'ok', errorCode: '' })
};
${extJs}
${ctrlJs}`,
      'utf8'
    );
    const mod = await import(pathToFileURL(p).href);

    const realDateNow = Date.now;
    Date.now = () => clock.now();
    try {
      let l1Runs = 0;
      const recovery = new RecoveryMod.GradedRecoveryExecutor(
        {
          resetOutbound: () => { l1Runs += 1; return true; },
          restartCore: () => false,
          rebuildTunnel: () => false,
          onTerminalFailure: () => {}
        },
        { maxOutboundResets: 1, maxCoreRestarts: 0, maxTunRebuilds: 0, maxTotalRecoveriesPerHour: 10, baseDelayMs: 1500, maxDelayMs: 5000 },
        (fn, ms) => clock.setTimeout(fn, ms),
        (id) => clock.clearTimeout(id),
        () => clock.now()
      );
      recovery.startSession(10, true, 100, 1, true);

      let diskExtSnap = {
        generation: 10,
        requestId: 'req_10',
        lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
        phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
        connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
        extensionAlive: true,
        coreRunning: true,
        dataPlaneAttached: true,
        tunFd: 20,
        lastErrorCode: 0,
        lastErrorMessage: '',
        updatedAtMs: clock.now()
      };
      const uiCtrl = { generation: 10, requestId: 'req_10', desiredAction: ProbeModels.DesiredVpnAction.START };
      let queueDoc = { generation: 10, entries: [] };

      const ext = new mod.RealExtRecHarness();
      ext.activeGeneration = 10;
      ext.activeRequestId = 'req_10';
      ext.destroying = false;
      ext.coreRunning = true;
      ext.currentTunFd = 20;
      ext.currentDryRun = false;
      ext.autoReconnectEnabled = true;
      ext.isPhysicalNetAvailable = true;
      ext.lastHandledCmdSeq = 0;
      ext.lastCriticalCmdSeq = 0;
      ext.lastMetricsVisibilitySeq = 0;
      ext.lastHandledCmdAction = '';
      ext.lastHandledUiInstanceId = '';
      ext.lastHandledCmdUpdatedAtMs = 0;
      ext.handledOneShotCmdKeys = [];
      ext.recentCommandReceipts = [];
      ext.appliedPrefsRevision = 1;
      ext.appliedPrefsUpdatedAtMs = 0;
      ext.userLowPowerHint = false;
      ext.activeMemLimitMb = 40;
      ext.lastPowerScenario = 'FOREGROUND_VISIBLE';
      ext.lastEffectivePowerCommand = 'normal';
      ext.lastThermalLevel = 0;
      ext.prevObservedCoreSessionId = 100;
      ext.prevObservedRxBytes = 1000;
      ext.prevObservedTxBytes = 1000;
      ext.metricsSampleSeq = 1;
      ext.recoveryExecutor = recovery;
      ext.netCoalescer = { getStats: () => ({ networkEpoch: 1 }) };
      ext.bridge = {
        loadExtensionSnapshot: () => diskExtSnap,
        loadCriticalCommandQueue: () => queueDoc,
        saveExtensionSnapshot: (s) => { diskExtSnap = s; return true; }
      };
      ext.saveExtensionSnapshot = (s) => { diskExtSnap = s; };
      ext.syncRuntimePreferencesFromBridge = () => false;
      ext.publishStateEvent = () => {};
      ext.recordEvent = () => {};
      ext.buildBaseSnapshot = (lc, ph, cm, alive) => ({
        generation: 10, requestId: 'req_10', lifecycleState: lc, phase: ph, connectionStateMirror: cm,
        extensionAlive: alive, coreRunning: ext.coreRunning, dataPlaneAttached: ext.coreRunning,
        tunFd: ext.currentTunFd, previousTunFd: -1, tunMtu: 1400, lastErrorCode: 0, lastErrorMessage: '',
        lastCommandReceipts: ext.recentCommandReceipts.slice(), recoverySummary: ext.buildRecoverySummary(),
        updatedAtMs: clock.now(), note: ''
      });
      mod.coreHooks.metrics = {
        sessionId: 100, running: true, tunChannelAlive: true, uptimeMs: 5000,
        tunRxBytes: 1000, tunTxBytes: 1000, tunRxPackets: 5, tunTxPackets: 5,
        protectSuccess: 2, protectFailure: 0, lastErrorCode: ''
      };

      const ctrl = new mod.RealCtrlRecHarness();
      ctrl.disposed = false;
      ctrl.activeCtrlGeneration = 1;
      ctrl.activeExtensionGeneration = 10;
      ctrl.activeRequestId = 'req_10';
      ctrl.manuallyStoppedOrRevoked = false;
      ctrl.autoReconnectEnabled = true;
      ctrl.lastDryRun = false;
      ctrl.outageStartedMs = clock.now();
      ctrl.recoveryInProgress = false;
      ctrl.reattachVerificationPending = false;
      ctrl.pendingRecoveryTimeoutId = -1;
      ctrl.stateMachine = new StateMachineMod.ConnectionStateMachine();
      const cg = ctrl.stateMachine.beginConnecting('req_10', 'init', clock.now() - 5000);
      ctrl.stateMachine.confirmConnected(cg, 20, true, true, 'ok', clock.now() - 4000);
      ctrl.activeCtrlGeneration = cg;
      ctrl.retryScheduler = new RetryMod.RetryScheduler((fn, ms) => clock.setTimeout(fn, ms), (id) => clock.clearTimeout(id));
      ctrl.connectWatchdog = new RetryMod.RetryScheduler((fn, ms) => clock.setTimeout(fn, ms), (id) => clock.clearTimeout(id));
      ctrl.reconnectPolicy = {
        isAutoReconnectEnabled: () => ctrl.autoReconnectEnabled,
        isUserDesiringConnected: () => true,
        getAttemptCount: () => 0,
        onConnectedSucceeded: () => {},
        onCoreError: () => ({ action: 'FAIL_EXHAUSTED', delayMs: -1, reason: 'l4' })
      };
      let recoveryCompletedCount = 0;
      let disconnectCount = 0;
      ctrl.telemetry = {
        recordMarker: () => {},
        recordConnected: () => {},
        recordRecoveryCompleted: () => { recoveryCompletedCount += 1; },
        recordDisconnect: () => { disconnectCount += 1; }
      };
      ctrl.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
      ctrl.probeService = {
        getBridge: () => ({ loadUiControlState: () => uiCtrl, loadExtensionSnapshot: () => diskExtSnap }),
        syncControlStateConnected: () => {}
      };
      ctrl.pushNotificationUpdate = async () => {};
      ctrl.onStatePushHook = null;

      // 1. UI sends TRIGGER_GRADED_RECOVERY (seq=1) -> scheduled=true (L1 armed for +1500ms, NOT executed yet!).
      // Extension writes ACTIVE snapshot with accepted receipt while core is still running!
      const cmd1 = { seq: 1, uiInstanceId: 'ui_1', generation: 10, action: 'TRIGGER_GRADED_RECOVERY', recoveryErrorCode: 'FAKE_STALL', recoveryReason: 'stall1', updatedAtMs: clock.now() };
      queueDoc = { generation: 10, entries: [cmd1] };
      ctrl.pendingRecoveryCmd = { generation: 10, ctrlGeneration: cg, uiInstanceId: 'ui_1', seq: 1, action: 'TRIGGER_GRADED_RECOVERY', errStatus: 'STALL', summary: 'stall', sentAtMs: clock.now() };
      ext.handleCriticalCommandQueue();

      assert.equal(l1Runs, 0, 'L1 has NOT executed yet');
      assert.equal(recovery.getStats().episodeStage, 'RECOVERY_SCHEDULED');
      // UI reconciles that ACTIVE snapshot carrying accepted receipt -> MUST stay RETRYING and MUST NOT call recordRecoveryCompleted prematurely!
      const vpnSnap1 = ReconcilerMod.VpnStateReconciler.reconcile(uiCtrl, diskExtSnap, ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE, clock.now());
      ctrl.reconcileIntoStateMachine(vpnSnap1, diskExtSnap);
      assert.equal(ctrl.stateMachine.getState(), ProbeModels.ConnectionState.RETRYING, 'must stay RETRYING before L1 executes');
      assert.equal(recoveryCompletedCount, 0, 'must NOT call recordRecoveryCompleted before L1 has even executed!');

      // 2. While L1 is ALREADY RECOVERY_SCHEDULED, a second TRIGGER_GRADED_RECOVERY arrives (seq=2) -> reportFault returns scheduled=false (coalesced)!
      // Extension MUST emit accepted (deferred/coalesced), NOT rejected, so Controller does NOT enter FAILED!
      const cmd2 = { seq: 2, uiInstanceId: 'ui_1', generation: 10, action: 'TRIGGER_GRADED_RECOVERY', recoveryErrorCode: 'FAKE_STALL', recoveryReason: 'stall2', updatedAtMs: clock.now() };
      queueDoc = { generation: 10, entries: [cmd2] };
      ctrl.pendingRecoveryCmd = { generation: 10, ctrlGeneration: cg, uiInstanceId: 'ui_1', seq: 2, action: 'TRIGGER_GRADED_RECOVERY', errStatus: 'STALL', summary: 'stall2', sentAtMs: clock.now() };
      ext.handleCriticalCommandQueue();
      const vpnSnap2 = ReconcilerMod.VpnStateReconciler.reconcile(uiCtrl, diskExtSnap, ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE, clock.now());
      ctrl.reconcileIntoStateMachine(vpnSnap2, diskExtSnap);
      assert.notEqual(ctrl.stateMachine.getState(), ProbeModels.ConnectionState.FAILED, 'coalesced scheduled=false must NOT put controller into FAILED');

      // 3. Advance clock +1500ms -> L1 executes -> AWAITING_VERIFICATION -> valid post-recovery E2E confirmation closes episode -> recoveryCompletedCount === 1!
      await clock.advance(1500);
      assert.equal(l1Runs, 1);
      assert.equal(recovery.getStats().episodeStage, 'AWAITING_VERIFICATION');
      await clock.advance(200);
      const stAfterL1 = recovery.getStats();
      assert.equal(recovery.confirmBusinessRecovery({
        generation: 10, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
        freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
        verifiedAtMs: clock.now(), baselineCapturedAtMs: stAfterL1.lastRecoveryCompletedAtMs,
        networkEpoch: 1, episodeId: stAfterL1.episodeId, actionId: stAfterL1.lastCompletedActionId, coreSessionId: 100
      }), true);
      ext.captureAndPersistCoreMetrics('confirmed', undefined, true);
      const vpnSnapOk = ReconcilerMod.VpnStateReconciler.reconcile(uiCtrl, diskExtSnap, ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE, clock.now());
      ctrl.reconcileIntoStateMachine(vpnSnapOk, diskExtSnap);
      assert.equal(ctrl.stateMachine.getState(), ProbeModels.ConnectionState.CONNECTED);
      assert.equal(recoveryCompletedCount, 1, 'recovery settles ONCE after real confirmation');

      // 4. L4 terminal failure (maxOutboundResets=1, maxCoreRestarts=0 -> next fault hits L4 while coreRunning still true!):
      // Late SYNC_METRICS MUST NOT overwrite L4 ERROR/-2005 with ACTIVE or bump terminal timestamp to double-count disconnect!
      const l4Time = clock.now() + 1000;
      await clock.advance(1000);
      const cmd3 = { seq: 3, uiInstanceId: 'ui_1', generation: 10, action: 'TRIGGER_GRADED_RECOVERY', recoveryErrorCode: 'ERR_CONFIG_INVALID', recoveryReason: 'fatal', updatedAtMs: l4Time };
      queueDoc = { generation: 10, entries: [cmd3] };
      ext.handleCriticalCommandQueue();
      assert.equal(recovery.getStats().episodeStage, 'TERMINAL_FAILURE');
      // Persist L4 failure snapshot as onTerminalFailure does
      diskExtSnap = {
        ...ext.buildBaseSnapshot(ProbeModels.ExtensionLifecycleState.ERROR, ProbeModels.Stage1ProbePhase.ERROR, ProbeModels.ConnectionState.FAILED, true),
        lastErrorCode: -2005,
        coreErrorCode: 'ERR_CONFIG_INVALID',
        lastErrorMessage: 'fatal',
        updatedAtMs: l4Time
      };
      const vpnL4a = ReconcilerMod.VpnStateReconciler.reconcile(uiCtrl, diskExtSnap, ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE, l4Time);
      ctrl.reconcileIntoStateMachine(vpnL4a, diskExtSnap);
      assert.equal(ctrl.stateMachine.getState(), ProbeModels.ConnectionState.FAILED);
      const discAfterL4 = disconnectCount;

      // Now SYNC_METRICS arrives 5 seconds later while coreRunning is still true!
      await clock.advance(5000);
      ext.processSingleUiRuntimeCommand({ seq: 4, uiInstanceId: 'ui_1', generation: 10, action: 'SYNC_METRICS', updatedAtMs: clock.now() }, false);
      assert.equal(diskExtSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.ERROR, 'SYNC_METRICS must NOT overwrite L4 TERMINAL_FAILURE with ACTIVE');
      assert.equal(diskExtSnap.lastErrorCode, -2005);
      assert.equal(diskExtSnap.updatedAtMs, l4Time, 'L4 failure timestamp must stay preserved so disconnect is not double-counted');

      const vpnL4b = ReconcilerMod.VpnStateReconciler.reconcile(uiCtrl, diskExtSnap, ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE, clock.now());
      ctrl.reconcileIntoStateMachine(vpnL4b, diskExtSnap);
      assert.equal(disconnectCount, discAfterL4, 'L4 disconnect must not be counted twice');

      // 5. OFFLINE_PAUSED scheduled=false -> receipt MUST be accepted (NOT rejected -> FAILED),
      //    while user-disabled autoReconnect=false -> receipt MUST be rejected!
      const recOff = new RecoveryMod.GradedRecoveryExecutor(
        { resetOutbound: () => true, restartCore: () => true, rebuildTunnel: () => true, onTerminalFailure: () => {} },
        { maxOutboundResets: 2, maxCoreRestarts: 1, maxTunRebuilds: 1, l1BaseDelayMs: 1500 },
        () => clock.now(),
        (fn, ms) => clock.setTimeout(fn, ms),
        (id) => clock.clearTimeout(id)
      );
      recOff.startSession(11, true, 1);
      recOff.setNetworkAvailable(false, 2); // offline!
      const extOff = new mod.RealExtRecHarness();
      extOff.destroying = false;
      extOff.activeGeneration = 11;
      extOff.activeRequestId = 'req_11';
      extOff.coreRunning = true;
      extOff.currentTunFd = 21;
      extOff.currentTunMtu = 1400;
      extOff.currentDryRun = false;
      extOff.rebuildingTunnel = false;
      extOff.autoReconnectEnabled = true;
      extOff.isPhysicalNetAvailable = false;
      extOff.handledOneShotCmdKeys = [];
      extOff.recentCommandReceipts = [];
      extOff.lastHandledCmdSeq = 0;
      extOff.lastCriticalCmdSeq = 0;
      extOff.lastHandledCmdAction = '';
      extOff.lastHandledUiInstanceId = '';
      extOff.lastHandledCmdUpdatedAtMs = 0;
      extOff.recoveryExecutor = recOff;
      extOff.recoveryBaselineCaptured = false;
      extOff.recordEvent = () => {};
      extOff.publishStateEvent = () => {};
      extOff.syncRuntimePreferencesFromBridge = () => false;
      extOff.capturePostRecoveryBaseline = () => {};
      extOff.buildRecoverySummary = () => {
        const s = recOff.getStats();
        return { episodeId: s.episodeId, actionId: s.lastCompletedActionId, episodeStage: s.episodeStage, hasActiveFault: s.hasActiveFault, lastFailureReason: s.lastFailureReason };
      };
      extOff.buildBaseSnapshot = (lc, ph, cm, alive) => ({
        ...ProbeModels.createDefaultExtensionSnapshot(),
        generation: 11, requestId: 'req_11', lifecycleState: lc, phase: ph, connectionStateMirror: cm,
        extensionAlive: alive, coreRunning: true, dataPlaneAttached: true, tunFd: 21,
        recoverySummary: extOff.buildRecoverySummary(), lastCommandReceipts: extOff.recentCommandReceipts.slice(), updatedAtMs: clock.now()
      });
      extOff.saveExtensionSnapshot = () => {};
      extOff.bridge = { loadExtensionSnapshot: () => extOff.buildBaseSnapshot(ProbeModels.ExtensionLifecycleState.ACTIVE, ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE, ProbeModels.ConnectionState.CONNECTED, true) };
      extOff.processSingleUiRuntimeCommand({ seq: 1, uiInstanceId: 'ui_1', generation: 11, action: 'TRIGGER_GRADED_RECOVERY', recoveryErrorCode: 'OFFLINE_ERR', recoveryReason: 'offline', updatedAtMs: clock.now() }, true);
      assert.equal(recOff.getStats().episodeStage, 'OFFLINE_PAUSED');
      const rOff = extOff.recentCommandReceipts.find((r) => r.seq === 1);
      assert.equal(rOff?.outcome, 'accepted', 'OFFLINE_PAUSED scheduled=false MUST emit accepted, not rejected');

      // Now user disables autoReconnect -> TRIGGER_GRADED_RECOVERY MUST emit rejected!
      recOff.setAutoReconnectEnabled(false);
      extOff.autoReconnectEnabled = false;
      extOff.processSingleUiRuntimeCommand({ seq: 2, uiInstanceId: 'ui_1', generation: 11, action: 'TRIGGER_GRADED_RECOVERY', recoveryErrorCode: 'ERR_DIS', recoveryReason: 'disabled', updatedAtMs: clock.now() + 10 }, true);
      const rDis = extOff.recentCommandReceipts.find((r) => r.seq === 2);
      assert.equal(rDis?.outcome, 'rejected', 'autoReconnect=false MUST emit rejected');
    } finally {
      Date.now = realDateNow;
    }
  });
});
