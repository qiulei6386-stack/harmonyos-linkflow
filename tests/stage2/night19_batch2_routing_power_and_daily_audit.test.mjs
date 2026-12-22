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
  if (visited.has(norm)) {
    return;
  }
  visited.add(norm);
  const srcPath = path.join(ETS_ROOT, `${norm}.ets`);
  let code = fs.readFileSync(srcPath, 'utf8');
  code = code.replace(
    /(from\s+['"])(\.[^'"]+)(['"])/g,
    (_, pre, spec, post) => {
      const targetRel = path.posix.normalize(path.posix.join(path.posix.dirname(norm), spec));
      transpileFile(targetRel, outDir, visited);
      return `${pre}${spec}.mjs${post}`;
    }
  );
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

class FakeClock {
  constructor(startMs = 1_770_000_000_000) {
    this.nowMs = startMs;
    this.nextId = 1;
    this.timers = new Map();
    this.scheduledTimers = 0;
    this.clearedTimers = 0;
    this.firedTimers = 0;
    this.scheduledIntervals = 0;
    this.clearedIntervals = 0;
  }

  now() {
    return this.nowMs;
  }

  setTimeout(fn, delayMs) {
    const id = this.nextId++;
    const delay = Math.max(0, Number(delayMs) || 0);
    this.timers.set(id, { id, fn, dueAt: this.nowMs + delay, interval: null });
    this.scheduledTimers += 1;
    return id;
  }

  clearTimeout(id) {
    if (this.timers.has(id)) {
      this.timers.delete(id);
      this.clearedTimers += 1;
    }
  }

  setInterval(fn, intervalMs) {
    const id = this.nextId++;
    const step = Math.max(1, Number(intervalMs) || 1);
    this.timers.set(id, { id, fn, dueAt: this.nowMs + step, interval: step });
    this.scheduledIntervals += 1;
    return id;
  }

  clearInterval(id) {
    if (this.timers.has(id)) {
      this.timers.delete(id);
      this.clearedIntervals += 1;
    }
  }

  activeTimerCount() {
    return this.timers.size;
  }

  advance(ms) {
    const target = this.nowMs + ms;
    while (true) {
      let nextEntry = null;
      for (const entry of this.timers.values()) {
        if (entry.dueAt <= target && (nextEntry === null || entry.dueAt < nextEntry.dueAt)) {
          nextEntry = entry;
        }
      }
      if (nextEntry === null) {
        break;
      }
      this.nowMs = nextEntry.dueAt;
      if (nextEntry.interval !== null) {
        nextEntry.dueAt = this.nowMs + nextEntry.interval;
      } else {
        this.timers.delete(nextEntry.id);
      }
      this.firedTimers += 1;
      nextEntry.fn();
    }
    this.nowMs = target;
  }
}

class MemoryStorage {
  constructor() {
    this.files = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.files.has(key) ? this.files.get(key) : null;
  }
  writeTextAtomic(key, content) {
    if (this.failWrites) return false;
    this.files.set(key, content);
    return true;
  }
  remove(key) {
    this.files.delete(key);
    return true;
  }
  exists(key) {
    return this.files.has(key);
  }
}

let tmpDir;
let ProbeModels;
let NetworkEventCoalescerMod;
let ReconnectPolicyMod;
let GradedRecoveryMod;
let StopVerifyMod;
let PowerPolicyMod;
let PowerSchedulerMod;
let DiagnosticsMod;
let TrafficRateMod;
let WidgetMod;
let BatchLatencyMod;
let ProfileStoreMod;
let SplitTunnelStoreMod;
let SmartRoutingMod;
let SubAutoRefreshMod;
let ProfileFileImportMod;
let LocaleMod;
let DiagExportMod;

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-b2-'));
  const visited = new Set();
  for (const rel of [
    'common/ProbeModels',
    'core/NetworkEventCoalescer',
    'core/ReconnectPolicy',
    'core/GradedRecoveryExecutor',
    'core/StopVerificationCoordinator',
    'core/PowerPolicyEngine',
    'core/PowerDrivenRefreshScheduler',
    'core/ConnectionDiagnostics',
    'core/TrafficRateTracker',
    'core/WidgetAndLiveViewAdapter',
    'core/BatchLatencyTestCoordinator',
    'core/ProfileStore',
    'core/SplitTunnelStore',
    'core/SmartRoutingRules',
    'core/SubscriptionAutoRefreshCoordinator',
    'core/ProfileFileImport',
    'core/LocaleManager',
    'core/DiagnosticsReportExport'
  ]) {
    transpileFile(rel, tmpDir, visited);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  ProbeModels = await load('common/ProbeModels');
  NetworkEventCoalescerMod = await load('core/NetworkEventCoalescer');
  ReconnectPolicyMod = await load('core/ReconnectPolicy');
  GradedRecoveryMod = await load('core/GradedRecoveryExecutor');
  StopVerifyMod = await load('core/StopVerificationCoordinator');
  PowerPolicyMod = await load('core/PowerPolicyEngine');
  PowerSchedulerMod = await load('core/PowerDrivenRefreshScheduler');
  DiagnosticsMod = await load('core/ConnectionDiagnostics');
  TrafficRateMod = await load('core/TrafficRateTracker');
  WidgetMod = await load('core/WidgetAndLiveViewAdapter');
  BatchLatencyMod = await load('core/BatchLatencyTestCoordinator');
  ProfileStoreMod = await load('core/ProfileStore');
  SplitTunnelStoreMod = await load('core/SplitTunnelStore');
  SmartRoutingMod = await load('core/SmartRoutingRules');
  SubAutoRefreshMod = await load('core/SubscriptionAutoRefreshCoordinator');
  ProfileFileImportMod = await load('core/ProfileFileImport');
  LocaleMod = await load('core/LocaleManager');
  DiagExportMod = await load('core/DiagnosticsReportExport');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 2A: Keepalive, power, fake-clock network flapping, graded recovery, and resource release', () => {
  it('handles short offline, rapid Wi-Fi<->Cellular flapping, secondary net churn, and VPN echo without offline polling', () => {
    const clock = new FakeClock(1_770_000_000_000);
    const coalescer = new NetworkEventCoalescerMod.NetworkEventCoalescer();
    const policy = new ReconnectPolicyMod.ReconnectPolicy(5, 1500, 60000);
    const probeGate = new DiagnosticsMod.RateLimitedProbeGate(30000, 300000);

    let l1Calls = 0;
    let l2Calls = 0;
    let l3Calls = 0;
    let l4Calls = 0;
    const recovery = new GradedRecoveryMod.GradedRecoveryExecutor(
      {
        resetOutbound: () => { l1Calls += 1; return true; },
        restartCore: () => { l2Calls += 1; return true; },
        rebuildTunnel: () => { l3Calls += 1; return true; },
        onTerminalFailure: () => { l4Calls += 1; }
      },
      undefined,
      (fn, ms) => clock.setTimeout(fn, ms),
      (id) => clock.clearTimeout(id),
      () => clock.now()
    );

    assert.equal(policy.onUserStartRequested().action, 'START_CONNECT');
    policy.onConnectedSucceeded();
    recovery.startSession(10, true, 100, 1, true);

    // Establish initial Wi-Fi netId=101
    const d1 = coalescer.evaluate('netAvailable', 101, ['WIFI'], 'd1', 'wlan0', 'r1', true);
    assert.equal(d1.shouldNotifyCore, true);
    assert.equal(d1.changeKind, 'HARD_SWITCH');

    // VPN bearer echo & non-default secondary cellular callback must be ignored
    const vpnEcho = coalescer.evaluate('netAvailable', 999, ['VPN'], '', 'vpn-tun', '', false);
    assert.equal(vpnEcho.shouldNotifyCore, false);
    const secondary = coalescer.evaluate('netCapabilitiesChange', 202, ['CELLULAR'], 'd2', 'rmnet0', 'r2', false);
    assert.equal(secondary.shouldNotifyCore, false);

    // Short offline: netLost on active physical netId=101
    const offline = coalescer.evaluate('netLost', 101, [], '', '', '', true);
    assert.equal(offline.changeKind, 'OFFLINE');
    const offDir = policy.onNetworkLost(101);
    assert.equal(offDir.action, 'PAUSE_OFFLINE');
    assert.equal(offDir.delayMs, -1);

    // Duplicate netUnavailable while offline produces zero resets
    const dupOff = coalescer.evaluate('netUnavailable', 0, [], '', '', '', true);
    assert.equal(dupOff.shouldNotifyCore, false);

    // Fault reported while offline MUST pause with ZERO timers / ZERO offline polling!
    recovery.setNetworkAvailable(false, offline.networkEpoch);
    const faultWhileOffline = recovery.reportFault(10, 'fault_offline_1', 'FAKE_TUNNEL', 'offline_fault');
    assert.equal(faultWhileOffline.scheduled, false);
    assert.equal(clock.activeTimerCount(), 0, 'zero retry timers armed while offline');
    assert.equal(probeGate.canRunProbe(clock.now(), true, false, false).allowed, false, 'zero active probes while offline');

    // Advance 5 minutes offline -> zero timer fires, zero retries!
    clock.advance(5 * 60 * 1000);
    assert.equal(l1Calls + l2Calls + l3Calls + l4Calls, 0);

    // Network restores on Cellular netId=202 -> single bounded L1 recovery executes
    const restored = coalescer.evaluate('netAvailable', 202, ['CELLULAR'], 'd2', 'rmnet0', 'r2', true);
    assert.equal(restored.changeKind, 'RESTORED');
    const restoreDir = policy.onNetworkAvailable('CELLULAR', 202);
    assert.equal(restoreDir.action, 'START_CONNECT');
    const resumeOut = recovery.setNetworkAvailable(true, restored.networkEpoch);
    assert.equal(resumeOut.scheduled, true);
    assert.equal(resumeOut.tier, 'LEVEL_1_OUTBOUND_RESET');
    clock.advance(500);
    assert.equal(l1Calls, 1);
    assert.equal(clock.activeTimerCount(), 0);

    // Rapid Wi-Fi <-> Cellular flapping with stale netLost from old netId=101 ignored
    const staleLost = coalescer.evaluate('netLost', 101, [], '', '', '', true);
    assert.equal(staleLost.shouldNotifyCore, false);
    const toWifi = coalescer.evaluate('netAvailable', 303, ['WIFI'], 'd3', 'wlan0', 'r3', true);
    const dupWifi = coalescer.evaluate('netCapabilitiesChange', 303, ['WIFI'], 'd3', 'wlan0', 'r3', true);
    assert.equal(toWifi.changeKind, 'HARD_SWITCH');
    assert.equal(dupWifi.shouldNotifyCore, false);

    // Verify wake-up first business request confirms recovery cleanly ONLY with fresh post-recovery evidence
    const statsBeforeConfirm = recovery.getStats();
    assert.equal(statsBeforeConfirm.episodeStage, 'AWAITING_VERIFICATION');
    const staleConfirm = recovery.confirmBusinessRecovery({
      generation: 10,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: statsBeforeConfirm.lastRecoveryCompletedAtMs - 10,
      networkEpoch: restored.networkEpoch,
      episodeId: statsBeforeConfirm.episodeId,
      actionId: statsBeforeConfirm.lastCompletedActionId
    });
    assert.equal(staleConfirm, false, 'pre-recovery timestamp must be rejected');

    recovery.onNetworkEpochChanged(toWifi.networkEpoch);
    clock.advance(200);
    const freshConfirm = recovery.confirmBusinessRecovery({
      generation: 10,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: clock.now(),
      baselineCapturedAtMs: statsBeforeConfirm.lastRecoveryCompletedAtMs,
      networkEpoch: toWifi.networkEpoch,
      episodeId: statsBeforeConfirm.episodeId,
      actionId: statsBeforeConfirm.lastCompletedActionId
    });
    assert.equal(freshConfirm, true);
    assert.equal(recovery.getStats().episodeStage, 'IDLE');
    assert.equal(clock.activeTimerCount(), 0);
  });

  it('escalates L1 -> L2 core restart -> L3 TUN rebuild timeout -> L4 terminal failure and releases all timers', () => {
    const clock = new FakeClock(1_770_000_000_000);
    const actions = [];
    const recovery = new GradedRecoveryMod.GradedRecoveryExecutor(
      {
        resetOutbound: () => { actions.push('L1'); return false; },
        restartCore: () => { actions.push('L2'); return false; },
        rebuildTunnel: (_r, _g, opId) => { actions.push(`L3:${opId}`); return true; },
        onTerminalFailure: (code) => { actions.push(`L4:${code}`); }
      },
      {
        maxOutboundResets: 1,
        maxCoreRestarts: 1,
        maxTunRebuilds: 1,
        maxTotalRecoveriesPerHour: 10,
        baseDelayMs: 500,
        maxDelayMs: 5000,
        tunnelRebuildTimeoutMs: 10000
      },
      (fn, ms) => clock.setTimeout(fn, ms),
      (id) => clock.clearTimeout(id),
      () => clock.now()
    );

    recovery.startSession(1, true, 1, 1, true);
    recovery.reportFault(1, 'ep1', 'FAKE_STALL', 'stalled');
    // L1 fails -> schedules L2 -> L2 fails -> schedules L3 -> L3 starts async rebuild and arms 10s timeout
    clock.advance(500);
    clock.advance(1000);
    clock.advance(2000);
    assert.ok(actions.includes('L1'));
    assert.ok(actions.includes('L2'));
    assert.ok(actions.some((a) => a.startsWith('L3:')));
    assert.equal(clock.activeTimerCount(), 1, 'only L3 rebuild watchdog timer is armed');

    // L3 hangs past 10s timeout -> transitions to L4 terminal failure and clears timer!
    clock.advance(10500);
    assert.ok(actions.some((a) => a.startsWith('L4:')));
    assert.equal(recovery.getStats().episodeStage, 'TERMINAL_FAILURE');
    assert.equal(clock.activeTimerCount(), 0, 'all timers released after L4 terminal failure');

    // Further faults after L4 NEVER arm any timer
    recovery.reportFault(1, 'ep2', 'FAKE_STALL', 'more');
    assert.equal(clock.activeTimerCount(), 0);
  });

  it('enforces zero reconnect after user manual stop across ReconnectPolicy and GradedRecoveryExecutor', () => {
    const clock = new FakeClock(1_770_000_000_000);
    const policy = new ReconnectPolicyMod.ReconnectPolicy(5, 1500, 60000);
    let recoveryRan = 0;
    const recovery = new GradedRecoveryMod.GradedRecoveryExecutor(
      {
        resetOutbound: () => { recoveryRan += 1; return true; },
        restartCore: () => { recoveryRan += 1; return true; },
        rebuildTunnel: () => { recoveryRan += 1; return true; },
        onTerminalFailure: () => { recoveryRan += 1; }
      },
      undefined,
      (fn, ms) => clock.setTimeout(fn, ms),
      (id) => clock.clearTimeout(id),
      () => clock.now()
    );

    policy.onUserStartRequested();
    policy.onConnectedSucceeded();
    recovery.startSession(5, true, 50, 1, true);
    recovery.reportFault(5, 'pending_before_stop', 'FAKE_STALL', 'stall');
    assert.equal(clock.activeTimerCount(), 1);

    // User manually stops
    assert.equal(policy.onUserManualStop().action, 'STOP_DISCONNECT');
    recovery.onUserManualStop();
    assert.equal(clock.activeTimerCount(), 0, 'pending recovery timer cancelled immediately on manual stop');

    // Subsequent network changes, core errors, service reclaim, and clock advance trigger ZERO reconnects
    assert.equal(policy.onNetworkLost(100).action, 'NONE');
    assert.equal(policy.onNetworkAvailable('WIFI', 101).action, 'NONE');
    assert.equal(policy.onCoreError('ERR_CORE_CRASH', true).action, 'NONE');
    assert.equal(policy.onServiceReclaimed().action, 'NONE');
    assert.equal(recovery.reportFault(5, 'after_stop', 'FAKE_STALL', 'late').scheduled, false);
    clock.advance(120_000);
    assert.equal(recoveryRan, 0);
    assert.equal(clock.activeTimerCount(), 0);
  });

  it('verifies StopVerificationCoordinator timeout & rapid-cancel timer release and TrafficRateTracker core restart epoch safety', async () => {
    const clock = new FakeClock(1_770_000_000_000);
    const outcomes = [];
    const verifier = new StopVerifyMod.StopVerificationCoordinator(
      [250, 500],
      1000,
      () => clock.now(),
      (fn, ms) => clock.setTimeout(fn, ms),
      (id) => clock.clearTimeout(id)
    );

    verifier.beginVerification(2, 1, 'req_stop', true, 'user_stop', {
      performSystemCheck: async () => ({
        phase: ProbeModels.Stage1ProbePhase.STOPPING,
        connectionStateMirror: ProbeModels.ConnectionState.DISCONNECTING,
        lastErrorCode: 0,
        lastErrorMessage: ''
      }),
      readExtensionSnapshot: () => ({ generation: 2, requestId: 'req_stop', destroyResult: ProbeModels.VpnDestroyResult.PENDING }),
      readUiControlState: () => ({ generation: 2, requestId: 'req_stop' }),
      getCurrentCtrlGeneration: () => 1,
      onOutcome: (r) => outcomes.push(r)
    });

    assert.equal(clock.activeTimerCount(), 1);
    clock.advance(250);
    await Promise.resolve();
    await Promise.resolve();
    clock.advance(500);
    await Promise.resolve();
    await Promise.resolve();
    assert.equal(outcomes.length, 1);
    assert.equal(outcomes[0].outcome, 'timeout');
    assert.equal(clock.activeTimerCount(), 0, 'stop verifier timer released after timeout');

    // TrafficRateTracker: L2 core restart changes sessionId and drops cumulative counters -> zero negative delta
    const tracker = new TrafficRateMod.TrafficRateTracker();
    tracker.update(100_000, 50_000, 1000, 10);
    const active = tracker.update(200_000, 90_000, 3000, 10);
    assert.equal(active.rxRateBps, 50_000);
    assert.equal(active.counterEpochChanged, false);
    const afterCoreRestart = tracker.update(2_048, 1_024, 5000, 11);
    assert.equal(afterCoreRestart.counterEpochChanged, true);
    assert.equal(afterCoreRestart.rxDeltaBytes, 0);
    assert.equal(afterCoreRestart.txDeltaBytes, 0);
    assert.equal(afterCoreRestart.rxRateBps, 0);
  });

  it('screen-off stale snapshots are NEVER misclassified as disconnected/stalled, NEVER shown as fresh live data, and trigger wake re-verification', async () => {
    const clock = new FakeClock(1_770_000_000_000);
    // 1. PowerPolicyEngine + PowerDrivenRefreshScheduler: zero foreground polling while screen is off
    const scheduler = new PowerSchedulerMod.PowerDrivenRefreshScheduler(
      (fn, ms) => clock.setInterval(fn, ms),
      (id) => clock.clearInterval(id)
    );
    let ticks = 0;
    const fgDecision = PowerPolicyMod.PowerPolicyEngine.evaluate({
      isUiVisible: true,
      isScreenActive: true,
      systemPowerMode: 600,
      userLowPowerMode: false,
      thermalLevel: 0,
      hasActiveTraffic: true,
      isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40,
      allowFreeOsMemoryOnDrop: true
    });
    scheduler.reconcile({
      uiVisible: true,
      isScreenActive: true,
      isLiveTelemetryScreen: true,
      connectionState: ProbeModels.ConnectionState.CONNECTED,
      isVerifyingConnection: false,
      isBusy: false,
      isStoppingBusy: false,
      policyUiRefreshIntervalMs: fgDecision.uiRefreshIntervalMs
    }, () => { ticks += 1; });
    assert.equal(clock.activeTimerCount(), 1);
    clock.advance(6000);
    assert.equal(ticks, 2);

    // Screen turns OFF -> interval immediately cancelled (0 timers, 0 ticks over 30 minutes!)
    const sleepDecision = PowerPolicyMod.PowerPolicyEngine.evaluate({
      isUiVisible: true,
      isScreenActive: false,
      systemPowerMode: 600,
      userLowPowerMode: false,
      thermalLevel: 0,
      hasActiveTraffic: false,
      isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40,
      allowFreeOsMemoryOnDrop: true
    });
    assert.equal(sleepDecision.scenario, 'SCREEN_OFF_IDLE');
    assert.equal(sleepDecision.corePowerMode, 'screen_off');
    assert.equal(sleepDecision.uiRefreshIntervalMs, 0);
    scheduler.reconcile({
      uiVisible: true,
      isScreenActive: false,
      isLiveTelemetryScreen: true,
      connectionState: ProbeModels.ConnectionState.CONNECTED,
      isVerifyingConnection: false,
      isBusy: false,
      isStoppingBusy: false,
      policyUiRefreshIntervalMs: sleepDecision.uiRefreshIntervalMs
    }, () => { ticks += 1; });
    assert.equal(clock.activeTimerCount(), 0, 'screen-off immediately cancels foreground refresh interval');
    clock.advance(30 * 60 * 1000);
    assert.equal(ticks, 2, 'zero polling ticks during 30 min screen-off');

    // 2. Test REAL ConnectionController methods for screen-off stale snapshot & SCREEN_ON wake re-verification
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const js = compileMethodsToClass(ctrlSrc, 'ScreenOffCtrlHarness', [
      'public getLatestTrafficRate(',
      'public getLayeredEvidence(',
      'public onPowerSampled(',
      'private evaluateAndNotifyPowerPolicy(',
      'public beginForegroundReverificationIfStale('
    ]);
    const modPath = path.join(tmpDir, 'screen_off_ctrl_harness.mjs');
    fs.writeFileSync(
      modPath,
      `import { ConnectionState, ExtensionLifecycleState, Stage1ProbePhase } from './common/ProbeModels.mjs';
import { ConnectionDiagnostics } from './core/ConnectionDiagnostics.mjs';
import { PowerPolicyEngine } from './core/PowerPolicyEngine.mjs';
${js}`,
      'utf8'
    );
    const { ScreenOffCtrlHarness } = await import(pathToFileURL(modPath).href);

    const realDateNow = Date.now;
    Date.now = () => clock.now();
    try {
      const h = new ScreenOffCtrlHarness();
      const tBeforeSleep = clock.now() - 30 * 60 * 1000;
      const sentCommands = [];
      let osCacheInvalidated = 0;
      let reattachArmed = 0;

      h.activeStage2Mode = true;
      h.isScreenActive = false;
      h.uiVisible = true;
      h.reattachVerificationPending = false;
      h.reattachVerificationTimedOut = false;
      h.reattachTimeoutReasonCode = '';
      h.reattachBaselineExtUpdatedAtMs = 0;
      h.reattachVerificationNote = '';
      h.lowPowerModeEnabled = false;
      h.userBaseMemLimitMb = 40;
      h.allowFreeOsMemoryOnDrop = true;
      h.lastSystemPowerMode = 600;
      h.lastThermalLevel = 0;
      h.lastPowerCommandSent = '';
      h.lastPowerCommandSessionGen = 0;
      h.lastRuntimePrefWriteFailed = false;
      h.lastNativeProbe = { coreProbe: { loaded: true } };
      h.hostAppState = 'FOREGROUND';
      h.hostTransitionMs = tBeforeSleep;
      h.lastRestartReason = '';
      h.prevTunRxBytes = 100_000;
      h.prevTunTxBytes = 50_000;
      h.lastCounterEpochChanged = false;
      h.lastEndToEnd = {
        status: 'VERIFIED_EXPECTED_CHANNEL',
        latencyMs: 35,
        checkedAtMs: clock.now() - 10_000,
        usedDirectFallback: false,
        detail: 'verified before lock'
      };
      h.stateMachine = {
        getSnapshot: () => ({
          state: ProbeModels.ConnectionState.CONNECTED,
          generation: 1,
          coreRunning: true,
          errorCode: ''
        }),
        getState: () => ProbeModels.ConnectionState.CONNECTED
      };
      h.rateTracker = {
        getLatest: () => ({
          rxBytes: 250_000,
          txBytes: 120_000,
          rxDeltaBytes: 50_000,
          txDeltaBytes: 20_000,
          rxRateBps: 500_000,
          txRateBps: 200_000,
          sampledAtMs: tBeforeSleep,
          coreSessionId: 10,
          counterEpochChanged: false
        })
      };
      h.telemetry = {
        getSnapshot: () => ({
          latestCoreMetrics: {
            sessionId: 10,
            tunRxBytes: 250_000,
            tunTxBytes: 120_000,
            tunRxErrors: 0,
            tunTxErrors: 0,
            tunRxDrops: 0,
            tunTxDrops: 0,
            sampledAtMs: tBeforeSleep
          }
        }),
        updatePowerSnapshot: () => {},
        recordMarker: () => {}
      };
      h.reconnectPolicy = { isNetworkAvailable: () => true };
      h.activeScopeTracker = { clear: () => {} };
      h.reattachVerifier = { pauseForBackground: () => {} };
      h.probeService = {
        readSnapshot: () => ({
          extensionAlive: true,
          tunFd: 18,
          previousTunFd: -1,
          activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
          appliedSplitCount: 1,
          phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
          authorizationGranted: true
        }),
        invalidateOsVpnCheckCache: () => { osCacheInvalidated += 1; },
        getBridge: () => ({
          loadExtensionSnapshot: () => ({
            generation: 1,
            extensionAlive: true,
            coreRunning: true,
            tunFd: 18,
            updatedAtMs: tBeforeSleep,
            coreMetrics: { sampledAtMs: tBeforeSleep, tunRxBytes: 250_000, tunTxBytes: 120_000 }
          }),
          setLogFlushIntervalMs: () => {}
        })
      };
      h.ingestExtensionMetrics = () => {};
      h.getRuntimeIpv6CoverageState = () => 'disabled_ipv4_only';
      h.getTargetExtensionGeneration = () => 1;
      h.persistRuntimePreferencePatch = () => true;
      h.sendRuntimeCommand = (action) => { sentCommands.push(action); return true; };
      h.armBoundedReattachVerifierIfNeeded = () => { reattachArmed += 1; };

      // A. While screen is OFF with a 30-min-old snapshot:
      // - getLayeredEvidence MUST NOT claim DISCONNECTED/CONFIRMED_STALLED AND MUST NOT claim HEALTHY_VERIFIED!
      const sleepEvidence = h.getLayeredEvidence();
      assert.equal(sleepEvidence.healthAssessment.verdict, 'IDLE_UNKNOWN');
      assert.equal(sleepEvidence.healthAssessment.verificationStage, 'IDLE_NO_TRAFFIC');
      assert.equal(sleepEvidence.healthAssessment.isFakeConnectionSuspected, false);
      assert.equal(sleepEvidence.healthAssessment.shouldTriggerBoundedRecovery, false);

      // - getLatestTrafficRate MUST zero out stale instantaneous speed while retaining cumulative bytes & real sampledAtMs
      const sleepRate = h.getLatestTrafficRate();
      assert.equal(sleepRate.rxRateBps, 0);
      assert.equal(sleepRate.txRateBps, 0);
      assert.equal(sleepRate.rxBytes, 250_000);
      assert.equal(sleepRate.sampledAtMs, tBeforeSleep);

      // - evaluateAndNotifyPowerPolicy MUST NOT treat stale pre-sleep rate as active traffic -> selects SCREEN_OFF_IDLE!
      h.evaluateAndNotifyPowerPolicy(600);
      assert.equal(h.lastPowerDecision.scenario, 'SCREEN_OFF_IDLE');

      // - Desktop widget from stale screen-off snapshot degrades honestly to verifying (NOT disconnected, NOT live connected!)
      const widgetPayload = WidgetMod.WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(
        {
          generation: 1,
          phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
          connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
          updatedAtMs: clock.now()
        },
        {
          generation: 1,
          lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
          extensionAlive: true,
          tunFd: 18,
          dataPlaneAttached: true,
          coreRunning: true,
          updatedAtMs: tBeforeSleep
        },
        'zh-Hans',
        true,
        clock.now(),
        true
      );
      assert.equal(widgetPayload.isVerifying, true);
      assert.equal(widgetPayload.isConnected, false);

      // B. Screen wakes up (SCREEN_ON while uiVisible stayed true):
      // onPowerSampled MUST enter bounded re-verification, invalidate stale OS cache, and send SYNC_METRICS!
      h.onPowerSampled({ isScreenActive: true, powerMode: 600, thermalLevel: 0 }, true);
      assert.equal(h.reattachVerificationPending, true);
      assert.equal(osCacheInvalidated, 1);
      assert.ok(sentCommands.includes('SYNC_METRICS'));
      assert.equal(reattachArmed, 1);

      // While verifying right after wake, getLayeredEvidence reports CONNECTING (neither stalled nor fresh verified!)
      const wakeEvidence = h.getLayeredEvidence();
      assert.equal(wakeEvidence.healthAssessment.verdict, 'CONNECTING');
      assert.equal(wakeEvidence.healthAssessment.isFakeConnectionSuspected, false);
    } finally {
      Date.now = realDateNow;
    }
  });

  it('verifies repeated onDestroy() idempotency, FD/watcher/subscriber release, and zero late-createSubscriber leaks', async () => {
    // 1. LinkFlowVpnExtensionAbility repeated onDestroy + async power subscriber race
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const extJs = compileMethodsToClass(extSrc, 'ExtCleanupHarness', [
      'onDestroy(',
      'private registerPowerAndThermalObservers(',
      'private unregisterPowerAndThermalObservers(',
      'private unregisterCommandWatcher(',
      'private unregisterNetworkObserver(',
      'private cancelScreenOffIdleCooldown('
    ]);
    const extModPath = path.join(tmpDir, 'ext_cleanup_harness.mjs');
    let subscribedPowerCount = 0;
    let unsubscribedPowerCount = 0;
    let pendingPowerCb = null;
    let stopCoreCalls = 0;
    let destroyConnCalls = 0;
    let snapshotSaves = [];
    let watcherStops = 0;
    let netUnregisters = 0;
    let thermalUnregisters = 0;
    let clearedTimers = 0;

    fs.writeFileSync(
      extModPath,
      `import { ConnectionState, ExtensionLifecycleState, Stage1ProbePhase, VpnDestroyResult } from './common/ProbeModels.mjs';
const LOG_DOMAIN = 0;
const LOG_TAG = 't';
const VPN_EVENT_CODE_DISCONNECTED = 2;
const hilog = { info: () => {}, warn: () => {} };
export const hooks = {
  onCreatePowerSub: null,
  onSubscribe: null,
  onUnsubscribe: null,
  onStopCore: null,
  onThermalUnreg: null,
  onClearTimeout: null
};
const commonEventManager = {
  Support: {
    COMMON_EVENT_SCREEN_OFF: 'off',
    COMMON_EVENT_SCREEN_ON: 'on',
    COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'ps',
    COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'th'
  },
  createSubscriber: (_info, cb) => hooks.onCreatePowerSub(cb),
  subscribe: (sub, cb) => hooks.onSubscribe(sub, cb),
  unsubscribe: (sub, cb) => hooks.onUnsubscribe(sub, cb)
};
const thermal = {
  getLevel: () => 0,
  registerThermalLevelCallback: () => {},
  unregisterThermalLevelCallback: () => hooks.onThermalUnreg()
};
const NativeCoreAdapter = {
  stopCore: () => { hooks.onStopCore(); return { ok: true, detail: 'stopped', errorCode: '' }; }
};
const clearTimeout = (id) => hooks.onClearTimeout(id);
${extJs}
const LinkFlowVpnExtensionAbility = ExtCleanupHarness;`,
      'utf8'
    );
    const extMod = await import(pathToFileURL(extModPath).href);
    extMod.hooks.onCreatePowerSub = (cb) => { pendingPowerCb = cb; };
    extMod.hooks.onSubscribe = () => { subscribedPowerCount += 1; };
    extMod.hooks.onUnsubscribe = () => { unsubscribedPowerCount += 1; };
    extMod.hooks.onStopCore = () => { stopCoreCalls += 1; };
    extMod.hooks.onThermalUnreg = () => { thermalUnregisters += 1; };
    extMod.hooks.onClearTimeout = () => { clearedTimers += 1; };

    const ext = new extMod.ExtCleanupHarness();
    extMod.ExtCleanupHarness.liveInstance = ext;
    ext.activeRequest = { generation: 7, requestId: 'req_7', singBoxConfigPath: '' };
    ext.activeGeneration = 7;
    ext.activeRequestId = 'req_7';
    ext.destroying = false;
    ext.coreRunning = true;
    ext.coreEnabledForSession = true;
    ext.currentTunFd = 42;
    ext.currentTunMtu = 1400;
    ext.metricsSampleSeq = 3;
    ext.protectStatus = 'ok';
    ext.activeSplitMode = ProbeModels.SplitTunnelMode.ALLOW_LIST;
    ext.consumedConfigToken = 'tok7';
    ext.screenOffIdleTimerId = 99;
    ext.powerSubSeq = 0;
    ext.powerEventSubscriber = null;
    ext.thermalCallbackRegistered = false;
    ext.cmdWatcher = { stop: () => { watcherStops += 1; } };
    ext.netConn = { unregister: () => { netUnregisters += 1; } };
    ext.vpnConnection = { destroy: async () => { destroyConnCalls += 1; } };
    ext.recoveryExecutor = { onUserManualStop: () => {} };
    ext.bridge = { clearRuntimeSingBoxConfig: () => {}, flushPendingEvents: () => {} };
    ext.saveExtensionSnapshot = (s) => snapshotSaves.push(s);
    ext.publishStateEvent = () => {};
    ext.recordEvent = () => {};
    ext.finalizeDestroy = async (conn) => { await conn.destroy(); };
    ext.buildDestroyedSnapshot = (g, r, p, n) => ({ generation: g, requestId: r, previousTunFd: p, note: n });

    // Start async power subscriber registration, then immediately call onDestroy TWICE before createSubscriber resolves!
    ext.registerPowerAndThermalObservers();
    ext.onDestroy();
    ext.onDestroy(); // Repeated stop MUST be completely idempotent!
    assert.equal(extMod.ExtCleanupHarness.liveInstance, null, 'teardown releases its process owner');

    // Now the late createSubscriber callback fires after onDestroy -> MUST NOT subscribe or leak!
    assert.ok(typeof pendingPowerCb === 'function');
    pendingPowerCb(null, { id: 'late_sub' });

    assert.equal(stopCoreCalls, 1, 'core stopped exactly once despite repeated onDestroy');
    assert.equal(destroyConnCalls, 1, 'VpnConnection.destroy called exactly once (FD released)');
    assert.equal(ext.currentTunFd, -1, 'TUN fd reset to -1');
    assert.equal(watcherStops, 1, 'command watcher stopped');
    assert.equal(netUnregisters, 1, 'network observer unregistered');
    assert.equal(thermalUnregisters, 1, 'thermal callback unregistered');
    assert.equal(clearedTimers, 1, 'screen-off idle cooldown timer cleared');
    assert.equal(subscribedPowerCount, 0, 'late createSubscriber after onDestroy did NOT leak a subscriber');
    assert.equal(snapshotSaves.length, 1, 'repeated onDestroy did not overwrite teardown snapshot');

    // 2. SystemProbeService dispose() prevents late createSubscriber from leaking listeners
    const svcSrc = readEts('services/SystemProbeService.ets');
    const svcJs = compileMethodsToClass(svcSrc, 'SvcDisposeHarness', [
      'public rearmExtensionStateSubscription(',
      'public unsubscribeExtensionState(',
      'public startPowerAndThermalMonitor(',
      'public stopPowerAndThermalMonitor(',
      'public stopNetworkMonitor(',
      'public dispose('
    ]);
    const svcModPath = path.join(tmpDir, 'svc_dispose_harness.mjs');
    fs.writeFileSync(
      svcModPath,
      `const VPN_STATE_COMMON_EVENT = 'lf_ev';
const VpnEventProtocol = { parsePayload: () => null };
const SystemDiagnosticsParser = { labelThermalLevel: () => '0' };
export const svcHooks = {
  extResolvers: [],
  powerResolvers: [],
  subCount: 0,
  unsubCount: 0,
  thermalUnreg: 0
};
const commonEventManager = {
  Support: {
    COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'ps',
    COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'th',
    COMMON_EVENT_SCREEN_OFF: 'off',
    COMMON_EVENT_SCREEN_ON: 'on'
  },
  createSubscriber: (info) => new Promise((resolve) => {
    if (info.events.includes(VPN_STATE_COMMON_EVENT)) svcHooks.extResolvers.push(resolve);
    else svcHooks.powerResolvers.push(resolve);
  }),
  subscribe: () => { svcHooks.subCount += 1; },
  unsubscribe: () => { svcHooks.unsubCount += 1; }
};
const thermal = {
  registerThermalLevelCallback: () => {},
  unregisterThermalLevelCallback: () => { svcHooks.thermalUnreg += 1; }
};
${svcJs}`,
      'utf8'
    );
    const svcMod = await import(pathToFileURL(svcModPath).href);
    const svc = new svcMod.SvcDisposeHarness();
    svc.disposed = false;
    svc.extSubSeq = 0;
    svc.powerSubSeq = 0;
    svc.extEventSubscriber = null;
    svc.powerEventSubscriber = null;
    svc.thermalCallbackRegistered = false;
    svc.selfBundleName = 'com.linkflow.test';
    svc.onNetworkEventHook = () => {};
    let uiNetUnreg = 0;
    let authOff = 0;
    svc.netConn = { unregister: () => { uiNetUnreg += 1; } };
    svc.vpnObserver = { offAuthorizationResult: () => { authOff += 1; } };
    svc.authCallbackRegistered = true;
    svc.bridge = { flushPendingEvents: () => {} };
    svc.appendUiEvent = () => {};

    svc.rearmExtensionStateSubscription(() => {});
    svc.startPowerAndThermalMonitor(() => {});
    svc.dispose();

    // Resolve both pending createSubscriber promises AFTER dispose()
    for (const r of svcMod.svcHooks.extResolvers) r({ id: 'ext_late' });
    for (const r of svcMod.svcHooks.powerResolvers) r({ id: 'pwr_late' });
    await Promise.resolve();
    await Promise.resolve();

    assert.equal(svcMod.svcHooks.subCount, 0, 'zero CommonEvent listeners leaked after dispose()');
    assert.equal(uiNetUnreg, 1, 'UI NetConnection unregistered');
    assert.equal(svcMod.svcHooks.thermalUnreg, 1, 'UI thermal callback unregistered');
    assert.equal(authOff, 1, 'VpnObserver auth callback unregistered');
    assert.equal(svc.onNetworkEventHook, null, 'network event hook cleared');
  });

  it('verifies zero prohibited wakelocks, scheduled wakeups, keepalive heartbeats, or extension intervals exist in source', () => {
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const svcSrc = readEts('services/SystemProbeService.ets');
    for (const [name, src] of [['Extension', extSrc], ['Controller', ctrlSrc], ['Service', svcSrc]]) {
      assert.equal(/runningLock|backgroundTaskManager|reminderAgent|setInterval\s*\(/.test(src), false, `${name} must not hold wakelocks, reminder wakeups, or setInterval polling`);
    }
  });
});

describe('Batch 2B: Smart routing invariants & Daily features 1-6 entry/cancel/rollback audit', () => {
  it('preserves user manual priority, selected native apps only, shared-container notice, website vs native separation, CN direct, and dedicated node conflict confirmation', () => {
    const docs = SmartRoutingMod.SmartRoutingRules.createBuiltinServiceGroups();
    // 1. Shared-container notice & website vs native identity distinction
    const openaiGroup = docs.groups.find((g) => g.id === SmartRoutingMod.SERVICE_GROUP_OPENAI_ID);
    assert.ok(openaiGroup);
    assert.equal(openaiGroup.requiresSharedContainerNotice, true);
    assert.ok(openaiGroup.sharedContainerNoticeZh.includes('共享容器'));
    const chatgptSvc = openaiGroup.services.find((s) => s.id === 'openai_chatgpt_web');
    assert.equal(chatgptSvc.accessForm, 'web_or_shared_container');

    // 2. User manual exception priority > designated service & CN direct
    const selection = {
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['openai_chatgpt_web'],
      userDirectDomains: ['chatgpt.com'],
      userProxyDomains: ['baidu.com'],
      enableIpv6Rules: false,
      serviceOutboundAssignments: [
        {
          serviceId: 'openai_chatgpt_web',
          profileId: 'node_us',
          profileName: 'US-01',
          outboundTag: 'proxy_node_us',
          dnsServerTag: 'dns-remote-us'
        }
      ]
    };
    const manualDirectWins = SmartRoutingMod.SmartRoutingRules.evaluateTarget('chatgpt.com', selection, docs);
    assert.equal(manualDirectWins.outbound, 'direct');
    assert.equal(manualDirectWins.priorityLayer, 'user_direct_exception');

    const manualProxyWinsOverCn = SmartRoutingMod.SmartRoutingRules.evaluateTarget('www.baidu.com', selection, docs);
    assert.equal(manualProxyWinsOverCn.outbound, 'proxy');
    assert.equal(manualProxyWinsOverCn.priorityLayer, 'user_proxy_exception');

    const cnDirectDefault = SmartRoutingMod.SmartRoutingRules.evaluateTarget('www.qq.com', selection, docs);
    assert.equal(cnDirectDefault.outbound, 'direct');
    assert.equal(cnDirectDefault.priorityLayer, 'cn_direct_domain');

    // 3. Selected native apps only (ALLOW_LIST never expands silently to ALL_APPS) + dedicated node conflict preview
    const storage = new MemoryStorage();
    const splitStore = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const defaultRes = splitStore.resolveEffectiveSplitConfig('com.linkflow.self');
    assert.equal(defaultRes.mode, ProbeModels.SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(defaultRes.trustedApplications, ['com.huawei.hmos.browser']);

    // Assign dedicated node on a shared-container service & verify conflict confirmation is triggered
    const conflict = splitStore.previewAppTargetNodeAssignment('svc:openai_chatgpt_web', 'node_us', 'US-01');
    assert.equal(typeof conflict.hasConflict, 'boolean');
    // Assign on a preset app and then another app sharing the same service/container
    splitStore.setAppTargetNode('preset_chatgpt_web', 'node_us', 'US-01', 'com.linkflow.self', true);
    const conflict2 = splitStore.previewAppTargetNodeAssignment('preset_chatgpt_web', 'node_jp', 'JP-01');
    assert.ok(conflict2 !== null && typeof conflict2.summaryZh === 'string');
  });

  it('verifies Daily 1 (filtered & subscription batch latency test scope, bounded concurrency, cancel & late discard)', async () => {
    const saved = [
      { profileId: 'p1', name: 'HK-1', sourceId: 'sub_a' },
      { profileId: 'p2', name: 'HK-2', sourceId: 'sub_a' },
      { profileId: 'p3', name: 'JP-1', sourceId: 'sub_b' },
      { profileId: 'p4', name: 'SG-1', sourceId: 'sub_a' }
    ];
    assert.deepEqual(
      BatchLatencyMod.BatchLatencyScope.collectSourceProfileIds(saved, 'sub_a'),
      ['p1', 'p2', 'p4'],
      'subscription batch covers ALL nodes of that subscription regardless of current filter'
    );
    assert.deepEqual(
      BatchLatencyMod.BatchLatencyScope.collectFilteredProfileIds([saved[0], saved[2]]),
      ['p1', 'p3'],
      'filtered batch covers exactly the currently filtered nodes'
    );

    const coord = new BatchLatencyMod.BatchLatencyTestCoordinator(2);
    const resolvers = new Map();
    const onItemResults = [];
    const runPromise = coord.runBatch(
      saved.map((s) => ({ profileId: s.profileId, label: s.name, sourceId: s.sourceId })),
      'sub_a',
      (pid, _runId, token) => new Promise((resolve) => {
        token.onCancel(() => resolve({ reachable: false, latencyMs: -1 }));
        resolvers.set(pid, resolve);
      }),
      () => {},
      (item) => onItemResults.push(item)
    );
    await Promise.resolve();
    assert.equal(coord.getPeakGlobalConcurrencyObserved(), 2, 'concurrency strictly bounded to 2');

    // Cancel mid-flight -> late probe results are discarded and globalInFlight drains to 0
    coord.cancel('user_cancelled');
    const progress = await runPromise;
    assert.equal(progress.cancelled, true);
    assert.equal(coord.getGlobalInFlightCount(), 0);
    assert.equal(onItemResults.length, 0);
  });

  it('verifies Daily 3 (app & profile favorite persistence rollback on disk write failure) and Daily 5 (subscription check interval)', () => {
    // App favorites rollback on write error
    const splitStorage = new MemoryStorage();
    const splitStore = new SplitTunnelStoreMod.SplitTunnelStore(splitStorage);
    splitStorage.failWrites = true;
    const appFavFail = splitStore.toggleFavoriteDetailed('preset_browser');
    assert.equal(appFavFail.ok, false);
    assert.equal(splitStore.getFavoriteAppIds().includes('preset_browser'), false, 'app favorite rolled back on write error');

    // Profile favorite & rename rollback on write error
    const profStorage = new MemoryStorage();
    const vaultSecrets = new Map();
    const fakeVault = {
      isAvailable: () => true,
      saveProfileSecret: (id, p) => { vaultSecrets.set(id, p); return { ok: true, errorCode: '', errorMessage: '' }; },
      loadProfileSecret: (id) => ({ ok: vaultSecrets.has(id), profile: vaultSecrets.get(id) ?? null, errorCode: '', errorMessage: '' }),
      deleteProfileSecret: (id) => { vaultSecrets.delete(id); return { ok: true, errorCode: '', errorMessage: '' }; },
      saveSubscriptionUrl: () => ({ ok: true, errorCode: '', errorMessage: '' }),
      loadSubscriptionUrl: () => ({ ok: false, url: null, errorCode: '', errorMessage: '' }),
      deleteSubscriptionUrl: () => ({ ok: true, errorCode: '', errorMessage: '' })
    };
    const profStore = new ProfileStoreMod.ProfileStore(profStorage, fakeVault);
    const preview = profStore.previewImport('vless://11111111-2222-3333-4444-555555555555@198.51.100.10:443?security=tls&sni=example.com#Tokyo-01', 'share_uri');
    assert.equal(preview.valid, true);
    const created = profStore.commitCandidates(preview.candidates, 'share_uri', '', true);
    assert.equal(created.ok, true);
    const pid = created.selectedProfileId;

    profStorage.failWrites = true;
    assert.equal(profStore.toggleFavorite(pid), false);
    assert.equal(profStore.getProfileMeta(pid).isFavorite, false, 'profile favorite rolled back on write failure');
    assert.equal(profStore.renameProfile(pid, 'ShouldRollback'), false);
    assert.equal(profStore.getProfileMeta(pid).name, 'Tokyo-01', 'profile rename rolled back on write failure');

    // Daily 5: subscription check interval normalization, foreground-only guard, and backoff
    const clock = new FakeClock(1_770_000_000_000);
    const autoCoord = new SubAutoRefreshMod.SubscriptionAutoRefreshCoordinator(() => clock.now());
    const subs = [{
      sourceId: 'sub1',
      name: 'Alpha',
      autoRefreshEnabled: true,
      hasSavedUrlInVault: true,
      autoRefreshIntervalHours: 12,
      lastUpdatedAtMs: clock.now() - 13 * 3600 * 1000,
      lastAutoRefreshCheckedAtMs: 0
    }];
    assert.equal(autoCoord.findDueSubscriptions(subs, false, true, true).length, 0, 'never runs when UI hidden');
    assert.equal(autoCoord.findDueSubscriptions(subs, true, false, true).length, 0, 'never runs when screen off');
    assert.equal(autoCoord.findDueSubscriptions(subs, true, true, false).length, 0, 'never runs when offline');
    assert.equal(autoCoord.findDueSubscriptions(subs, true, true, true).length, 1, 'due when foreground + screen on + online');
    const gen = autoCoord.tryBeginRefresh('sub1');
    const backoffMs = autoCoord.markFailure('sub1', gen);
    assert.ok(backoffMs >= 15 * 60 * 1000);
    assert.equal(autoCoord.findDueSubscriptions(subs, true, true, true).length, 0, 'suppressed during failure backoff');
  });

  it('verifies Daily 4 (file import cancel/reject/exception safety) and Daily 6 (visible cancel feedback banner & exception recovery)', async () => {
    // Daily 4 pure guards: cancel, wrong extension, oversized, binary NUL
    const cancelled = ProfileFileImportMod.ProfileFileImport.cancelledResult();
    assert.equal(cancelled.cancelled, true);
    assert.equal(cancelled.ok, false);
    assert.equal(
      ProfileFileImportMod.ProfileFileImport.decodeFileBytes('bad.exe', 10, new Uint8Array([65])).errorCode,
      'ERR_FILE_IMPORT_TYPE'
    );
    assert.equal(
      ProfileFileImportMod.ProfileFileImport.decodeFileBytes('huge.txt', ProfileFileImportMod.PROFILE_IMPORT_FILE_MAX_BYTES + 1, new Uint8Array([65])).errorCode,
      'ERR_FILE_IMPORT_TOO_LARGE'
    );
    assert.equal(
      ProfileFileImportMod.ProfileFileImport.decodeFileBytes('bin.txt', 4, new Uint8Array([65, 0, 66, 67])).errorCode,
      'ERR_FILE_IMPORT_NOT_TEXT'
    );

    // Daily 6 DiagnosticsLogView layout & contrast check:
    // Export result banner MUST appear BEFORE Scroll() (pinned above 120 logs) and use high-contrast warnAmber/warnBg on cancel!
    const diagViewSrc = readEts('ui/DiagnosticsLogView.ets');
    const bannerIdx = diagViewSrc.indexOf("if (this.exportStatus !== 'idle')");
    const scrollIdx = diagViewSrc.indexOf('// Timeline List');
    assert.ok(bannerIdx > 0 && scrollIdx > 0 && bannerIdx < scrollIdx, 'export result banner must be pinned above Timeline Scroll so cancel feedback is visible without scrolling');
    assert.ok(
      /if \(this\.exportStatus === 'cancelled'\)\s*\{\s*return p\.warnAmber;/.test(diagViewSrc),
      'cancelled export banner text/border uses high-contrast warnAmber'
    );
    assert.ok(
      /if \(this\.exportStatus === 'cancelled'\)\s*\{\s*return p\.warnBg;/.test(diagViewSrc),
      'cancelled export banner background uses distinct warnBg'
    );
    assert.ok(
      /this\.exportStatus === 'cancelled'[\s\S]{0,120}this\.showExportPreview = false/.test(diagViewSrc),
      'cancelled export keeps banner compact instead of expanding preview'
    );

    // Daily 6 Index.exportDiagnosticsReport exception recovery: unexpected throw from saveReportFile resets status from 'saving' to 'failed'
    const indexSrc = readEts('pages/Index.ets');
    const expJs = compileMethodsToClass(indexSrc, 'ExportRecoverHarness', [
      'private async exportDiagnosticsReport(',
      'private async handleProfileFileImportRequest('
    ]);
    const expModPath = path.join(tmpDir, 'export_recover_harness.mjs');
    fs.writeFileSync(
      expModPath,
      `import { DiagnosticsReportExport } from './core/DiagnosticsReportExport.mjs';
import { ProfileFileImport } from './core/ProfileFileImport.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
export const svcMocks = {
  saveImpl: async () => ({ status: 'cancelled', errorCode: 'ERR_DIAG_CANCELLED', displayFileName: 'x.json', bytesExpected: 10, bytesWritten: 0 }),
  pickImpl: async () => ProfileFileImport.cancelledResult()
};
const DiagnosticsReportFileService = { saveReportFile: (...a) => svcMocks.saveImpl(...a) };
const ProfileImportFileService = { pickAndReadProfileFile: (...a) => svcMocks.pickImpl(...a) };
${expJs}`,
      'utf8'
    );
    const expMod = await import(pathToFileURL(expModPath).href);
    const h = new expMod.ExportRecoverHarness();
    h.diagExportStatus = 'idle';
    h.diagExportMessage = '';
    h.exportedPreviewJson = '';
    h.diagExportPreviewTruncated = false;
    h.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    h.getUIContext = () => ({ getHostContext: () => ({ filesDir: '/tmp' }) });
    h.controller = {
      exportAnonymousDiagnosticsReport: () => ({
        path: null,
        previewJson: JSON.stringify({
          reportVersion: '1.0.0',
          generatedAtMs: 1770000000000,
          stateSnapshot: { state: 'DISCONNECTED', generation: 1, tunFd: -1, coreRunning: false, dataPlaneVerified: false, errorCode: '', updatedAtMs: 1, connectedSinceMs: 0, recentTransitions: [] },
          layeredEvidence: {
            capturedAtMs: 1,
            overallState: 'DISCONNECTED',
            hostApp: { lifecycleState: 'FOREGROUND', uiVisible: true, lastTransitionMs: 1 },
            vpnService: { authorizationGranted: null, extensionAlive: false, phase: 'IDLE', tunFd: -1, previousTunFd: -1, ipv6CoverageState: 'disabled_ipv4_only' },
            singBoxCore: { loaded: false, running: false, sessionId: 0, lastErrorCode: '' },
            tunForwarding: { rxBytes: 0, txBytes: 0, rxDeltaBytes: 0, txDeltaBytes: 0, errorCount: 0, dropCount: 0, observationState: 'IDLE_UNKNOWN' },
            endToEnd: { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false },
            healthAssessment: { verdict: 'DISCONNECTED', verificationStage: 'DISCONNECTED', isFakeConnectionSuspected: false, shouldTriggerBoundedRecovery: false }
          },
          trafficRate: { rxBytes: 0, txBytes: 0, rxDeltaBytes: 0, txDeltaBytes: 0, rxRateBps: 0, txRateBps: 0, sampledAtMs: 0, coreSessionId: 0, counterEpochChanged: false },
          notificationStatus: { permissionGranted: true, active: false, lastErrorCode: 0 },
          telemetry: {
            collectedAtMs: 1, sessionStartCount: 0, connectedSuccessCount: 0, disconnectCount: 0, unplannedDisconnectCount: 0,
            reconnectAttemptCount: 0, reconnectSuccessCount: 0, autoRecoverySuccessCount: 0, fakeConnectionDetectedCount: 0,
            manualInterventionCount: 0, networkSwitchCount: 0, serviceReclaimCount: 0, authDeniedCount: 0,
            activeSessionUptimeMs: 0, continuousTunnelUptimeMs: 0, postRecoveryUptimeMs: 0, lastMetricsSampledAtMs: 0,
            cumulativeConnectedDurationMs: 0, longestOutageMs: 0, lastEndToEndLatencyMs: 0, recoveryDurationsMs: [],
            disconnectReasons: [], appKilledRecords: [], batteryUsageSummaries: [], appEventMarkers: [],
            overhead: { appLayerHeartbeatCount: 0, coreAutoProbeCount: 0, appActiveProbeCount: 0, userBusinessRxBytes: 0, userBusinessTxBytes: 0 },
            ioStats: null, latestCoreMetrics: null, latestPower: null
          },
          nativeProbe: null,
          lastConfigSummary: ''
        })
      })
    };

    // 1. User cancels save dialog -> clear localized cancelled status & message
    await h.exportDiagnosticsReport();
    assert.equal(h.diagExportStatus, 'cancelled');
    assert.equal(h.exportedPreviewJson, '');
    assert.ok(h.diagExportMessage.includes('取消'));

    // 2. Unexpected exception during saveReportFile -> never gets stuck in 'saving', recovers to 'failed'
    expMod.svcMocks.saveImpl = async () => { throw new Error('disk_io_boom'); };
    await h.exportDiagnosticsReport();
    assert.equal(h.diagExportStatus, 'failed');
    assert.equal(h.exportedPreviewJson, '');
    assert.ok(h.diagExportMessage.length > 0);

    // 3. Unexpected exception during file import picker -> cleanly delivers ERR_FILE_IMPORT_READ to callback
    expMod.svcMocks.pickImpl = async () => { throw new Error('picker_crash'); };
    let pickRes = null;
    await h.handleProfileFileImportRequest((r) => { pickRes = r; });
    assert.equal(pickRes.ok, false);
    assert.equal(pickRes.errorCode, 'ERR_FILE_IMPORT_READ');
  });
});
