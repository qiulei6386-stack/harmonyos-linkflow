// Stage 7 (keepalive), real call chain. The real VPN extension with its graded recovery, the shared
// snapshot bridge and the real ConnectionController run together on fake timers (same runtime as
// l3_handoff_race), wired to the real Index failover methods (background and foreground) and the real
// NodeFailoverPolicy. Network changes arrive only through the real callbacks: the handlers the
// extension registers on its NetConnection, and ConnectionController.handleNetworkEvent on the UI side.
// No polling, no extra sync standing in for a network return. Synthetic data only.
import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs, { readFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { Script } from 'node:vm';
import { setImmediate as drain } from 'node:timers/promises';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ETS_ROOT = path.join(path.resolve(__dirname, '..', '..'), 'app', 'entry', 'src', 'main', 'ets');

const source = [
  'common/PrivacyConsent', 'common/ProbeModels', 'common/VpnStateReconciler', 'common/Sanitizer', 'common/RuntimeConfigHandoff',
  'common/VpnConfigRules', 'common/SplitScopeFingerprint', 'common/VpnEventProtocol',
  'common/ProbeBridge', 'common/RuntimeCommandQueue', 'core/NetworkEventCoalescer', 'core/ConnectionStateMachine', 'core/ReconnectPolicy',
  'core/RetryScheduler', 'core/GradedRecoveryExecutor', 'core/RebuildGateCoordinator',
  'services/VpnProcessLink', 'services/SystemProbeService', 'core/ConnectionController', 'vpn/LinkFlowVpnExtensionAbility'
].map((name) => readFileSync(path.join(ETS_ROOT, `${name}.ets`), 'utf8')
  .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+['"][^'"]+['"];?\s*$/gm, '')
  .replace(/^const (?:LOG_DOMAIN|LOG_TAG):[^;]+;/gm, '')
  .replace(/^export (?:default )?/gm, '')
).join('\n');
const runtime = new Script(stripTypeScriptTypes(source, { mode: 'transform' }) + `
  ;({ PrivacyConsent, ProbeBridge, SystemProbeService, ConnectionController, ConnectionStateMachine, ReconnectPolicy,
      RetryScheduler, RebuildGateCoordinator, LinkFlowVpnExtensionAbility, SystemVpnActiveCheck, NetworkEventCoalescer,
      createDefaultUiControlState, createDefaultExtensionSnapshot })`, { filename: 'keepalive-runtime.js' });

let tmpDir = '';
let FailoverMod;
let HarnessMod;

function transpileClosure(entryRel, outRoot, done) {
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (done.has(rel)) {
      continue;
    }
    done.add(rel);
    const raw = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
    const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
    const rewritten = stripped.replace(/from\s+(['"])(\.[^'"]+)\1/g, (_m, q, spec) => {
      queue.push(`${path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec))}.ets`);
      return `from ${q}${spec}.mjs${q}`;
    });
    const outPath = path.join(outRoot, rel.replace(/\.ets$/, '.mjs'));
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, rewritten, 'utf8');
  }
}

function extractBalancedMethod(src, signaturePrefix) {
  const idx = src.indexOf(signaturePrefix);
  assert.ok(idx >= 0, `Method signature not found: ${signaturePrefix}`);
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  let inLineComment = false;
  let inBlockComment = false;
  let parenDepth = 0;
  let seenParen = false;
  let bodyStart = -1;
  let depth = 0;
  for (let i = idx; i < src.length; i++) {
    const ch = src[i];
    const next = i + 1 < src.length ? src[i + 1] : '';
    if (inLineComment) { if (ch === '\n') inLineComment = false; continue; }
    if (inBlockComment) { if (ch === '*' && next === '/') { inBlockComment = false; i += 1; } continue; }
    if (inSingle) { if (ch === '\\') i += 1; else if (ch === "'") inSingle = false; continue; }
    if (inDouble) { if (ch === '\\') i += 1; else if (ch === '"') inDouble = false; continue; }
    if (inTemplate) { if (ch === '\\') i += 1; else if (ch === '`') inTemplate = false; continue; }
    if (ch === '/' && next === '/') { inLineComment = true; i += 1; continue; }
    if (ch === '/' && next === '*') { inBlockComment = true; i += 1; continue; }
    if (ch === "'") { inSingle = true; continue; }
    if (ch === '"') { inDouble = true; continue; }
    if (ch === '`') { inTemplate = true; continue; }
    if (bodyStart < 0) {
      if (ch === '(') { parenDepth += 1; seenParen = true; } else if (ch === ')') { parenDepth -= 1; } else if (ch === '{' && seenParen && parenDepth === 0) { bodyStart = i; depth = 1; }
    } else if (ch === '{') {
      depth += 1;
    } else if (ch === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(idx, i + 1);
      }
    }
  }
  throw new Error(`Unclosed method for ${signaturePrefix}`);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-next-keepalive-chain-'));
  const done = new Set();
  transpileClosure('common/ProbeModels.ets', tmpDir, done);
  transpileClosure('core/NodeFailoverPolicy.ets', tmpDir, done);
  FailoverMod = await import(pathToFileURL(path.join(tmpDir, 'core/NodeFailoverPolicy.mjs')).href);
  const src = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
  const methods = [
    'private syncBackgroundQuickSurfaceFromController(',
    'private evaluateNodeFailover(',
    'private evaluateNodeFailoverInBackground(',
    'private decideNodeFailover('
  ].map((n) => extractBalancedMethod(src, n)).join('\n\n');
  const js = stripTypeScriptTypes(`export class PageHarness {\n${methods}\n}`, { mode: 'transform' });
  const modPath = path.join(tmpDir, 'page_harness.mjs');
  fs.writeFileSync(modPath, `import { ConnectionState } from './common/ProbeModels.mjs';\n${js}`, 'utf8');
  HarnessMod = await import(pathToFileURL(modPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

const noop = () => {};
const WIFI = 1;
const CELLULAR = 0;

function fixture({ failoverEnabled = true, pinned = false } = {}) {
  let now = 1_700_000_000_000;
  let nextId = 0;
  let session = 1;
  const jobs = new Map();
  const files = new Map();
  const events = [];
  const creates = [];
  const core = { resetOk: true, startOk: true };
  const net = { defaultId: 71, bearers: new Map([[71, [WIFI]], [72, [CELLULAR]]]) };
  const netHandlers = {};
  const vpnExtension = {
    stopVpnExtensionAbility: async () => { events.push('UI stop'); },
    startVpnExtensionAbility: async () => { events.push('UI start'); },
    createVpnConnection: () => ({
      protectProcessNet: async () => {},
      // Each rebuild gets its own tunnel: the test decides when (and whether) it comes up.
      create: async () => {
        events.push('create');
        const d = Promise.withResolvers();
        creates.push(d);
        return d.promise;
      },
      destroy: async () => { events.push('destroy new'); }
    })
  };
  const connection = {
    NetBearType: { BEARER_CELLULAR: CELLULAR, BEARER_WIFI: WIFI, BEARER_ETHERNET: 3, BEARER_VPN: 4 },
    createNetConnection: () => ({
      on: (name, cb) => { netHandlers[name] = cb; },
      register: noop,
      unregister: noop
    }),
    getDefaultNetSync: () => ({ netId: net.defaultId }),
    getNetCapabilitiesSync: (h) => ({ bearerTypes: net.bearers.get(h.netId) ?? [] }),
    getConnectionPropertiesSync: (h) => ({ interfaceName: `if${h.netId}`, dnses: [], routes: [], linkAddresses: [] })
  };
  const app = runtime.runInNewContext({
    Date: class extends Date { static now() { return now; } },
    setTimeout(cb, delay) { jobs.set(++nextId, { cb, due: now + delay }); return nextId; },
    clearTimeout(id) { jobs.delete(id); },
    LOG_DOMAIN: 0, LOG_TAG: 'test', hilog: { info: noop, warn: noop, error: noop, debug: noop },
    VpnExtensionAbility: class {}, VPN_EXT_ABILITY_NAME: 'test', vpnExtension, connection,
    util: { TextDecoder: { create: () => ({}) } },
    fileIo: { accessSync: (key) => files.has(key), unlinkSync: (key) => files.delete(key), readTextSync: (key) => files.get(key) ?? '' },
    EventLogBuffer: class {
      static buildExtensionSnapshotSignature() { return ''; }
      static buildUiControlSignature() { return ''; }
      shouldWriteSnapshot() { return true; }
      invalidateSnapshotKey() {}
      setFlushIntervalMs() {}
    },
    ProfileConfigManager: { validateMtuAlignment: () => ({ valid: true }), isProfileConfigured: () => true,
      buildSingBoxConfig: () => ({ valid: true, configJson: '{"inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}' }) },
    NativeCoreAdapter: {
      notifyNetworkChange: () => (core.resetOk ? { ok: true, errorCode: '', errorMessage: '' } : { ok: false, errorCode: 'ERR_SYNTHETIC_RESET', errorMessage: 'synthetic' }),
      stopCore() { return { ok: true }; },
      startCore() {
        return core.startOk
          ? { ok: true, running: true, sessionId: ++session, errorCode: '' }
          : { ok: false, running: false, sessionId: 0, errorCode: 'ERR_SYNTHETIC_START' };
      },
      getCoreMetrics: () => ({ running: true, tunChannelAlive: true, sessionId: session, protectSuccess: 1, protectFailure: 0 })
    }
  });
  Object.assign(app.ProbeBridge.prototype, {
    ensureDir: noop, flushPendingEvents: noop, getIoStats: () => ({}),
    writeAtomicText(key, value) { files.set(key, value); return true; },
    readTextSafe: (key) => files.get(key) ?? null, removeSensitiveFile: (key) => files.delete(key),
    loadRuntimePreferences: () => null, mergeRuntimePreferences: () => ({ ok: true })
  });
  const context = { filesDir: 'memory', cacheDir: 'cache', abilityInfo: { bundleName: 'test' } };
  const marker = `${context.filesDir}/stage1_probe/${app.PrivacyConsent.FILE_NAME}`;
  const grant = `${app.PrivacyConsent.VERSION}/00112233-4455-4677-8899-aabbccddeeff`;
  files.set(marker, grant);
  let pushCb = null;
  const svc = Object.assign(new app.SystemProbeService(context), {
    appendUiEvent: noop, ensureAuthObserver: noop,
    async checkSystemVpnActive() { return app.SystemVpnActiveCheck.UNAVAILABLE; },
    // The cross-process event subscription: the controller registers its real handler here.
    rearmExtensionStateSubscription(cb) { pushCb = cb; }
  });
  const bridge = svc.getBridge();
  svc.sessionGeneration = 7;
  const req = { generation: 7, requestId: 'test_7', privacyGrant: grant, enableSingBoxCore: true, isProbeSession: false, isDryRunOnly: false,
    splitMode: 'ALLOW_LIST', splitBundleNames: ['com.huawei.hmos.browser'], mtu: 1400, isDefaultRoute: true,
    tunAddress: '10.88.0.2', prefixLength: 24, dnsAddresses: [], acceptIpv4: true, acceptIpv6: false,
    singBoxConfigPath: bridge.getSingBoxConfigPath() };
  const active = { generation: 7, requestId: 'test_7', phase: 'TUN_PROBE_ACTIVE', connectionStateMirror: 'CONNECTED',
    activeSplitMode: req.splitMode, updatedAtMs: now };
  bridge.saveRequest(req);
  bridge.saveUiControlState({ ...app.createDefaultUiControlState(), ...active, desiredAction: 'START', authorizationGranted: true });
  bridge.saveExtensionSnapshot({ ...app.createDefaultExtensionSnapshot(), ...active, lifecycleState: 'ACTIVE',
    extensionAlive: true, coreRunning: true, dataPlaneAttached: true, tunFd: 9, destroyResult: 'NONE' });
  const published = [];
  const ext = Object.assign(new app.LinkFlowVpnExtensionAbility(), {
    context, activeGeneration: 7, activeRequestId: req.requestId, activeRequest: req, activeWant: { bundleName: 'test' },
    bridge: new app.ProbeBridge('memory', 'ext'), currentTunFd: 9, coreRunning: true, coreEnabledForSession: true,
    activeSingBoxConfigJson: '{"tag":"synthetic","inbounds":[{"type":"tun","address":["10.88.0.2/24"],"mtu":1400}]}', vpnConnection: { destroy: async () => { events.push('destroy old'); } },
    recordEvent: noop, reevaluateExtensionPowerPolicy: noop, syncRuntimePreferencesFromBridge: noop,
    unregisterNetworkObserver: noop, unregisterCommandWatcher: noop, unregisterPowerAndThermalObservers: noop,
    // The common event to the UI process: delivered asynchronously, like the real one.
    publishStateEvent(code, note) {
      published.push(code);
      Promise.resolve().then(() => { if (pushCb !== null) pushCb({ epoch: 7, code, note }); });
    }
  });
  ext.ensureRecoveryExecutor();
  const recovery = ext.recoveryExecutor;
  recovery.startSession(7);
  ext.registerNetworkObserver();

  const stateMachine = new app.ConnectionStateMachine();
  const gen = stateMachine.beginConnecting(req.requestId, 'initial', now);
  assert.ok(stateMachine.confirmConnected(gen, 9, true, true, 'initial', now));
  const ctrl = Object.assign(Object.create(app.ConnectionController.prototype), {
    stateMachine, probeService: svc, uiNetCoalescer: new app.NetworkEventCoalescer(),
    activeStage2Mode: true, activeCtrlGeneration: gen, activeExtensionGeneration: 7,
    activeRequestId: req.requestId, reconnectPolicy: new app.ReconnectPolicy(), retryScheduler: new app.RetryScheduler(),
    rebuildGate: new app.RebuildGateCoordinator(), configRevision: 1, autoReconnectEnabled: true, opChain: Promise.resolve(),
    lastProfile: { label: 'synthetic' }, lastDnsPolicy: {}, lastTunConfig: { ...req, tunAddressCidr: '10.88.0.2/24' },
    lastDryRun: false, lastFormalMode: true, lastScopeExpansionConfirmed: false, lastDefaultRoute: true,
    lastSmartRouting: null, lastExtraOutbounds: [], lastServiceNodeBindings: [],
    pendingRecoveryCmd: null, manuallyStoppedOrRevoked: false, activeScopeTracker: null, onStatePushHook: null,
    rulePackManager: null, trafficHistoryStore: null, outageStartedMs: 0, disposed: false,
    pendingMetricsWaiters: [], inSyncedPushEvent: false, reattachVerificationPending: false,
    lastEndToEnd: { status: 'VERIFIED_EXPECTED_CHANNEL', latencyMs: 120, checkedAtMs: now - 60_000, usedDirectFallback: false, detail: '' },
    telemetry: { recordNetworkSwitch: noop, recordReconnectAttempt: noop, recordMarker: noop, updateIoStats: noop,
      recordSessionAttempt: noop, recordConnected: noop, recordDisconnect: noop, recordRecoveryCompleted: noop,
      recordAuthDenied: noop, recordManualIntervention: noop, getSnapshot: () => ({ continuousTunnelUptimeMs: 0 }) },
    connectWatchdog: { cancel: noop, resetForGeneration: noop, schedule: noop },
    stopVerifier: { cancel: noop, isPending: () => false },
    rateTracker: { reset: noop }, ingestExtensionMetrics: noop, maybeRequestMetricsSync: noop, absorbSystemMarkers: noop,
    pushNotificationUpdate: noop, invalidateInFlightVerification: noop, clearPendingRecoveryCommand: noop,
    getScopeSyncStatus: () => ({ hasReceipt: false, hasPendingChanges: false, activeFingerprint: '' })
  });
  ctrl.retryScheduler.resetForGeneration(gen);
  ctrl.reconnectPolicy.onUserStartRequested();
  ctrl.reconnectPolicy.onConnectedSucceeded();
  // The real cross-process handler: syncStateFromRuntime, then the page's state hook.
  ctrl.rearmExtensionCommonEvent();

  // The page (Index) with the real failover methods; only the actual node switch is a stub.
  const policy = new FailoverMod.NodeFailoverPolicy(() => true);
  policy.updateSettings({ enabled: failoverEnabled, candidateProfileIds: ['node_b'], pinned });
  policy.onUserStarted(now);
  const page = new HarnessMod.PageHarness();
  const switches = [];
  const cancels = [];
  Object.assign(page, {
    uiVisible: false, withdrawing: false, isSwitchingProfile: false, isBusy: false, isStoppingBusy: false,
    isPhysicalOnline: true, connState: 'CONNECTED', isVerifyingConnection: false, connectedDurationMs: 0,
    appliedSplitSnapshot: { tag: 'running' }, appliedSplitResolution: { tag: 'running' }, activeRulePackContext: null,
    activeServiceGroupsDoc: null, activePrimaryProfileId: 'node_a', activeRunningClashGroupName: '',
    activeRunningClashGroupSummary: '', splitResolution: {}, scopeSyncStatus: {},
    failoverSettings: { enabled: failoverEnabled, candidateProfileIds: ['node_b'], pinned },
    settingsSnap: { allowBackgroundRun: true }, nodeFailoverPolicy: policy,
    profileStore: { getSelectedProfileId: () => 'node_a' }, lastFailoverBlueprint: { tag: 'running' },
    controller: ctrl,
    updateQuickSurfaceStatusText: noop, refreshNodeFailoverView: noop,
    cancelAnyInFlightSwitch: (reason) => { cancels.push(reason); policy.cancelPendingSwitch(); },
    // What the real runAutomaticFailover does before its first await: claim the switch.
    runAutomaticFailover: async (targetProfileId, reasonCode) => {
      const token = policy.beginSwitch('node_a', targetProfileId, reasonCode, now);
      switches.push({ targetProfileId, reasonCode, token });
    }
  });
  let hookCalls = 0;
  // Index's own hook: foreground sync when visible, background sync otherwise.
  ctrl.onStatePushHook = () => {
    hookCalls += 1;
    if (page.uiVisible) {
      page.evaluateNodeFailover(ctrl.syncOrReadStateForUi(true), { endToEnd: ctrl.getLastEndToEndEvidence() });
    } else {
      page.syncBackgroundQuickSurfaceFromController(false, true);
    }
  };

  async function advance(ms) {
    const until = now + ms;
    for (let n = 0; ; n++) {
      assert.ok(n < 200, 'timer loop');
      const next = [...jobs].sort((a, b) => a[1].due - b[1].due)[0];
      if (!next || next[1].due > until) break;
      const [id, job] = next;
      jobs.delete(id);
      now = job.due;
      job.cb();
      await drain();
      await ctrl.opChain;
    }
    now = until;
    await drain();
  }
  // The wake-up: the page becomes visible and runs its foreground sync once.
  function wake() {
    page.uiVisible = true;
    page.evaluateNodeFailover(ctrl.syncOrReadStateForUi(false), { endToEnd: ctrl.getLastEndToEndEvidence() });
  }
  const extNet = {
    available(netId, bearers) {
      net.defaultId = netId;
      net.bearers.set(netId, bearers);
      netHandlers.netAvailable({ netId });
    },
    unavailable() { netHandlers.netUnavailable(); }
  };
  return {
    app, ctrl, svc, bridge, ext, recovery, page, policy, events, creates, core, jobs, switches, cancels, published,
    extNet, advance, wake, now: () => now, hookCalls: () => hookCalls, push: () => pushCb({ epoch: 7, code: 0, note: 'duplicate' })
  };
}

// Escalates one fault through the real executor with every same-node step failing:
// L1 x2 and L2 x2 return false, the L3 tunnel never comes up and times out.
async function exhaustSameNode(f, code = 'FAKE_CONNECTION') {
  f.core.resetOk = false;
  f.core.startOk = false;
  const first = f.recovery.reportFault(7, 'fault_1', code, 'synthetic_end_to_end_failure');
  assert.equal(first.scheduled, true, first.reason);
  for (let i = 0; i < 6 && f.recovery.getStats().episodeStage !== 'TERMINAL_FAILURE'; i++) {
    await f.advance(60_000);
  }
}

describe('Stage 7 real chain: same-node recovery exhausted while the page is hidden', () => {
  test('extension L4 -> snapshot -> controller -> background hook: one backup switch, no repeat on pushes or wake-up', async () => {
    const f = fixture();
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    await exhaustSameNode(f);
    const st = f.recovery.getStats();
    assert.equal(st.episodeStage, 'TERMINAL_FAILURE');
    // Recovery counts for the report: L1 2, L2 2, L3 1, then L4 once.
    assert.deepEqual([st.outboundResetCalls, st.coreRestartCalls, st.tunRebuildCalls, st.terminalFailureCalls], [2, 2, 1, 1]);
    // What the extension really writes: -2005 with the fault that started the episode.
    const disk = f.bridge.loadExtensionSnapshot();
    assert.equal(disk.lastErrorCode, -2005);
    assert.equal(disk.coreErrorCode, 'FAKE_CONNECTION');
    // The controller reports it as "same-node recovery exhausted", the code the failover acts on.
    const sm = f.ctrl.stateMachine.getSnapshot();
    assert.equal(sm.state, 'FAILED');
    assert.equal(sm.errorCode, 'ERR_RECOVERY_TERMINAL_L4');
    assert.ok(f.hookCalls() >= 1, 'the extension push reached the page hook');
    assert.equal(f.switches.length, 1, 'the hidden page switched to the backup once');
    assert.equal(f.switches[0].targetProfileId, 'node_b');
    assert.equal(f.switches[0].reasonCode, 'SWITCH_RECOVERY_EXHAUSTED');
    // A duplicate cross-process event and the wake-up do not switch again.
    f.push();
    await f.advance(0);
    f.wake();
    assert.equal(f.switches.length, 1);
  });

  test('a terminal failure another node cannot fix (configuration) keeps its code and never switches', async () => {
    const f = fixture();
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    f.recovery.reportFault(7, 'cfg_1', 'ERR_CONFIG_INVALID', 'synthetic_bad_config');
    await f.advance(0);
    assert.equal(f.recovery.getStats().episodeStage, 'TERMINAL_FAILURE');
    const sm = f.ctrl.stateMachine.getSnapshot();
    assert.equal(sm.state, 'FAILED');
    assert.equal(sm.errorCode, 'ERR_CONFIG_INVALID');
    f.wake();
    assert.equal(f.switches.length, 0);
  });

  test('offline when L4 lands: waits; the real network return notifies the hook itself and switches once; old offline evidence does not block', async () => {
    const f = fixture();
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    // The UI side sees the network go while the extension is still spending its budget.
    f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
    // An end-to-end check taken during the outage.
    f.ctrl.lastEndToEnd = { status: 'OFFLINE_PHYSICAL', latencyMs: -1, checkedAtMs: f.now(), usedDirectFallback: false, detail: '' };
    await exhaustSameNode(f);
    assert.equal(f.ctrl.stateMachine.getSnapshot().errorCode, 'ERR_RECOVERY_TERMINAL_L4');
    assert.equal(f.switches.length, 0, 'offline: nothing is switched');
    const hooksBefore = f.hookCalls();
    // The network comes back: only the UI's real callback, no push from the extension, no wake-up.
    f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
    await f.advance(0);
    assert.equal(f.hookCalls(), hooksBefore + 1, 'the network return notified the page hook once');
    assert.equal(f.switches.length, 1, 'one switch on the return, despite the old OFFLINE_PHYSICAL evidence');
    // Repeated callbacks for the same network are coalesced: no more hooks, no more switches.
    f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
    f.ctrl.handleNetworkEvent('netCapabilitiesChange', 72, ['CELLULAR']);
    await f.advance(0);
    f.wake();
    assert.equal(f.switches.length, 1);
  });
});

describe('Stage 7 real chain: stop, revoke, privacy, pin and off outrank late failures', () => {
  test('manually stopped while the page policy is still armed: the late FAILED/L4 never reaches the switch', async () => {
    const f = fixture();
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    // What ConnectionController.stopSession() does first, before its queued stop runs (stop from the
    // notification card: the page's policy was not told and is still armed).
    f.ctrl.manuallyStoppedOrRevoked = true;
    await exhaustSameNode(f);
    assert.equal(f.ctrl.stateMachine.getSnapshot().state, 'FAILED');
    f.wake();
    assert.equal(f.switches.length, 0, 'no switch is even started');
    assert.notEqual(f.policy.getStatus(f.now()).stateCode, 'SWITCH_IN_FLIGHT');
    assert.ok(f.cancels.includes('manual_stop_or_revoked'));
  });

  test('a switch still waiting when the user stops cannot report back or restart anything', async () => {
    const f = fixture();
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    await exhaustSameNode(f);
    assert.equal(f.switches.length, 1);
    f.ctrl.manuallyStoppedOrRevoked = true;
    f.push();
    await f.advance(0);
    assert.ok(f.cancels.includes('manual_stop_or_revoked'), 'the waiting switch is cancelled');
    assert.equal(f.policy.completeSwitch(f.switches[0].token, true, 'node_b', '', f.now()), false, 'its late answer is ignored');
    f.wake();
    assert.equal(f.switches.length, 1);
  });

  test('privacy withdrawn, pinned or failover off: zero switches through the same real chain', async () => {
    for (const [label, opts, prep] of [
      ['privacy withdrawn', {}, (f) => { f.page.withdrawing = true; }],
      ['pinned', { pinned: true }, () => {}],
      ['failover off', { failoverEnabled: false }, () => {}]
    ]) {
      const f = fixture(opts);
      prep(f);
      f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
      await exhaustSameNode(f);
      f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
      f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
      await f.advance(0);
      f.wake();
      assert.equal(f.switches.length, 0, label);
    }
  });
});

describe('Stage 7 real chain: the last L3 failing or timing out during an outage', () => {
  test('timeout offline: bounded pause, no false L4; back online the old rebuild leaves first, then exactly one new rebuild', async () => {
    const f = fixture();
    f.extNet.available(71, [WIFI]);
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    const r = f.recovery.reportFault(7, 'tun_1', 'ERR_TUN_IO_EXITED', 'synthetic_tun_exit', 'LEVEL_3_TUN_REBUILD');
    assert.equal(r.tier, 'LEVEL_3_TUN_REBUILD');
    await f.advance(r.delayMs);
    assert.equal(f.creates.length, 1, 'rebuild 1 is waiting for its tunnel');
    f.extNet.unavailable();
    await f.advance(45_000);
    let st = f.recovery.getStats();
    assert.notEqual(st.episodeStage, 'TERMINAL_FAILURE', 'a rebuild that could not finish offline says nothing about the node');
    assert.equal(st.terminalFailureCalls, 0);
    assert.equal(st.episodeStage, 'OFFLINE_PAUSED');
    assert.notEqual(f.bridge.loadExtensionSnapshot().lastErrorCode, -2005);
    // Hours offline: nothing runs.
    await f.advance(2 * 60 * 60 * 1000);
    assert.equal(f.creates.length, 1);
    // Back online while rebuild 1 has not left the extension yet: no second rebuild beside it.
    f.extNet.available(72, [CELLULAR]);
    await f.advance(0);
    assert.equal(f.creates.length, 1, 'no overlapping rebuild');
    assert.equal(f.ext.rebuildingTunnel, true);
    st = f.recovery.getStats();
    assert.notEqual(st.episodeStage, 'TERMINAL_FAILURE');
    // Rebuild 1's tunnel shows up late: it is expired, cleans up after itself and leaves.
    f.creates[0].resolve(13);
    await drain(); // let the old cleanup schedule the zero-delay retry before advancing the fake clock
    await f.advance(0);
    assert.equal(f.ext.rebuildingTunnel, true, 'the one new rebuild started once the old one had left');
    assert.equal(f.creates.length, 2);
    f.creates[1].resolve(14);
    await f.advance(0);
    st = f.recovery.getStats();
    assert.equal(st.episodeStage, 'AWAITING_VERIFICATION', st.lastFailureReason);
    assert.equal(st.tunRebuildCalls, 2, 'exactly one recovery after the network came back');
    assert.equal(st.terminalFailureCalls, 0);
    assert.equal(f.ext.currentTunFd, 14, 'the old rebuild never touched the new tunnel');
    assert.equal(f.ext.coreRunning, true);
  });

  test('failure offline: paused without L4; the return runs one rebuild; failing again during a second outage ends honestly, bounded', async () => {
    const f = fixture();
    f.extNet.available(71, [WIFI]);
    const r = f.recovery.reportFault(7, 'tun_2', 'ERR_TUN_IO_EXITED', 'synthetic_tun_exit', 'LEVEL_3_TUN_REBUILD');
    await f.advance(r.delayMs);
    f.extNet.unavailable();
    f.creates[0].reject(new Error('synthetic: no network for the new tunnel'));
    await f.advance(0);
    let st = f.recovery.getStats();
    assert.equal(st.episodeStage, 'OFFLINE_PAUSED');
    assert.equal(st.terminalFailureCalls, 0);
    f.extNet.available(72, [CELLULAR]);
    await f.advance(0);
    assert.equal(f.creates.length, 2, 'one rebuild on the return');
    // The network goes again and this rebuild fails too: no third attempt, no dial while offline.
    f.extNet.unavailable();
    f.creates[1].reject(new Error('synthetic: offline again'));
    await f.advance(0);
    st = f.recovery.getStats();
    assert.notEqual(st.episodeStage, 'TERMINAL_FAILURE', 'still not declared while offline');
    await f.advance(60 * 60 * 1000);
    assert.equal(f.creates.length, 2);
    f.extNet.available(71, [WIFI]);
    await f.advance(0);
    st = f.recovery.getStats();
    assert.equal(st.episodeStage, 'TERMINAL_FAILURE', 'the one retry was used: user action required, said once the network is back');
    assert.equal(st.tunRebuildCalls, 2);
    assert.equal(f.creates.length, 2);
  });
});

test('source facts the chain above relies on', () => {
  const ext = readFileSync(path.join(ETS_ROOT, 'vpn/LinkFlowVpnExtensionAbility.ets'), 'utf8');
  const term = ext.slice(ext.indexOf('onTerminalFailure: (errorCode: string'), ext.indexOf('private async rebuildTunnelForRecovery('));
  assert.ok(term.includes('failSnap.lastErrorCode = -2005;'));
  assert.ok(term.includes('failSnap.coreErrorCode = errorCode;'), 'the extension writes the triggering fault code');
  const ctrl = readFileSync(path.join(ETS_ROOT, 'core/ConnectionController.ets'), 'utf8');
  const stop = ctrl.slice(ctrl.indexOf('public stopSession(): Promise<ConnectionStateSnapshot> {'));
  assert.ok(/^public stopSession\(\): Promise<ConnectionStateSnapshot> \{\s*this\.manuallyStoppedOrRevoked = true;/.test(stop),
    'stopSession marks the stop before anything else');
});

// Foreground NO_VPN during a prolonged offline L3 pause. Only the OS callback,
// UI file-watcher dispatch and physical network are simulated.
describe('Stage 7: foreground check after the offline L3 receipt expires', () => {
  function monitor(f) {
    f.svc.checkSystemVpnActive = async () => f.app.SystemVpnActiveCheck.NO_VPN;
    const sent = [];
    const write = f.bridge.saveUiRuntimeCommandDetailed.bind(f.bridge);
    f.bridge.saveUiRuntimeCommandDetailed = cmd => {
      const result = write(cmd);
      if (result.ok) sent.push(cmd);
      return result;
    };
    return sent;
  }

  function expired() {
    const f = fixture();
    const before = f.bridge.loadExtensionSnapshot();
    f.bridge.saveExtensionSnapshot({ ...before, lifecycleState: 'ERROR', phase: 'ERROR',
      connectionStateMirror: 'RETRYING', appliedAutoReconnectEnabled: true,
      coreRunning: false, dataPlaneAttached: false, tunFd: -1, lastHandledCmdSeq: 11,
      recoverySummary: { episodeStage: 'OFFLINE_PAUSED', hasActiveFault: true, pausedRebuildOperationId: 5 },
      updatedAtMs: f.now() - 60000 }, true);
    return f;
  }

  for (const mode of ['rejected','timeout']) {
    test(mode + ': after a long outage, two foreground checks share one receipt and the extension retries once', async () => {
      const f = fixture();
      f.extNet.available(71, [WIFI]);
      f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
      const r = f.recovery.reportFault(7, 'tun_1', 'ERR_TUN_IO_EXITED', 'test', 'LEVEL_3_TUN_REBUILD');
      await f.advance(r.delayMs);
      f.extNet.unavailable();
      f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
      if (mode === 'rejected') f.creates[0].reject(new Error('synthetic outage'));
      await f.advance(0);
      await f.advance(120000);
      assert.equal(f.recovery.getStats().episodeStage, 'OFFLINE_PAUSED');
      const disk = f.bridge.loadExtensionSnapshot();
      assert.equal(disk.recoverySummary?.episodeStage, 'OFFLINE_PAUSED');
      assert.ok(disk.recoverySummary?.pausedRebuildOperationId > 0);
      const sent = monitor(f);
      const checks = Promise.all([f.svc.refreshSnapshotWithSystemCheck(), f.svc.refreshSnapshotWithSystemCheck()]);
      await f.advance(0);
      assert.equal(sent.length, 1);
      assert.equal(sent[0].action, 'SYNC_METRICS');
      f.ext.handleUiRuntimeCommand();
      await f.advance(1000);
      for (const snap of await checks) {
        assert.equal(snap.connectionStateMirror, 'RETRYING');
        assert.equal(snap.tunFd, -1);
      }
      assert.equal(f.bridge.loadExtensionSnapshot().lastHandledCmdSeq, sent[0].seq);
      assert.equal(f.bridge.loadUiControlState().desiredAction, 'START');
      f.wake();
      assert.equal(f.ctrl.stateMachine.getState(), 'RETRYING');
      assert.equal(f.ctrl.retryScheduler.hasPending(), false);
      assert.equal(f.switches.length, 0);
      f.extNet.available(72, [CELLULAR]);
      f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
      await f.advance(0);
      if (mode === 'timeout') {
        assert.equal(f.creates.length, 1);
        f.creates[0].resolve(13);
        await drain(); // drain old create/destroy before ticking the release timer
        await f.advance(0);
      }
      assert.equal(f.creates.length, 2);
      f.creates[1].resolve(14);
      await f.advance(2500);
      f.svc.checkSystemVpnActive = async () => f.app.SystemVpnActiveCheck.VPN_STILL_ACTIVE;
      await f.svc.refreshSnapshotWithSystemCheck();
      f.wake();
      assert.equal(f.ctrl.stateMachine.getState(), 'CONNECTED');
      assert.equal(f.ext.currentTunFd, 14);
      assert.equal(f.recovery.getStats().terminalFailureCalls, 0);
      assert.equal(f.recovery.getStats().tunRebuildCalls, 2);
      assert.ok(!f.events.includes('UI stop') && !f.events.includes('UI start'));
    });
  }

  for (const reply of ['missing','unrelated','matching']) {
    test('expired receipt: ' + reply + ', metrics cannot replace a queued one-shot', async () => {
      const f = expired();
      f.bridge.saveUiRuntimeCommandDetailed({ action: 'SYNC_METRICS', generation: 7, seq: 14,
        updatedAtMs: f.now() - 60000, uiVisible: false });
      const queued = { action: 'RESET_NETWORK', generation: 7, seq: 15, uiInstanceId: 'test', updatedAtMs: f.now() };
      assert.equal(f.bridge.saveUiRuntimeCommandDetailed(queued).ok, true);
      const sent = monitor(f);
      const checks = Promise.all([f.svc.refreshSnapshotWithSystemCheck(), f.svc.refreshSnapshotWithSystemCheck()]);
      await f.advance(0);
      assert.equal(sent.length, 1);
      assert.equal(sent[0].seq, 16);
      assert.equal(sent[0].uiVisible, false);
      assert.equal(f.bridge.loadCriticalCommandQueue().entries[0].seq, queued.seq);
      if (reply !== 'missing') {
        f.bridge.saveExtensionSnapshot({ ...f.bridge.loadExtensionSnapshot(), updatedAtMs: f.now(),
          lastHandledCmdAction: 'SYNC_METRICS', lastHandledCmdSeq: reply === 'matching' ? 16 : 14 }, true);
      }
      await f.advance(1000);
      const [view] = await checks;
      const alive = reply === 'matching';
      assert.equal(view.connectionStateMirror, alive ? 'RETRYING' : 'DISCONNECTED');
      assert.equal(view.tunFd, -1);
      assert.equal(f.bridge.loadUiControlState().desiredAction, alive ? 'START' : 'NONE');
      assert.equal(f.bridge.loadExtensionSnapshot().lifecycleState, alive ? 'ERROR' : 'DESTROYED');
      await f.advance(120000);
      assert.equal(sent.length, 1, 'no background polling');
    });
  }

  for (const change of ['stop','new generation','new request','next pause','resumed','revoked','disabled','disposed']) {
    test('pending NO_VPN must not overwrite ' + change, async () => {
      const f = expired();
      const sent = monitor(f);
      const pending = f.svc.refreshSnapshotWithSystemCheck();
      await f.advance(0);
      assert.equal(sent.length, 1);
      const ui = f.bridge.loadUiControlState();
      const ext = f.bridge.loadExtensionSnapshot();
      if (change === 'stop') {
        f.bridge.saveUiControlState({ ...ui, desiredAction: 'STOP', phase: 'STOPPING' });
      } else if (change === 'disposed') {
        f.svc.disposed = true;
      } else if (change === 'disabled') {
        f.bridge.loadRuntimePreferences = () => ({ generation: 7, autoReconnectEnabled: false });
      } else if (change === 'next pause') {
        f.bridge.saveExtensionSnapshot({ ...ext, recoverySummary: { ...ext.recoverySummary,
          pausedRebuildOperationId: 6 } }, true);
      } else if (change === 'revoked') {
        f.bridge.saveUiControlState({ ...ui, authorizationGranted: false, phase: 'AUTH_DENIED' });
      } else if (change === 'resumed') {
        f.bridge.saveExtensionSnapshot({ ...ext, phase: 'TUN_PROBE_ACTIVE', lifecycleState: 'ACTIVE',
          connectionStateMirror: 'CONNECTED', coreRunning: true, tunFd: 14, updatedAtMs: f.now() }, true);
      } else {
        const identity = { generation: change === 'new generation' ? 8 : 7, requestId: 'replacement' };
        f.bridge.saveUiControlState({ ...ui, ...identity });
        f.bridge.saveExtensionSnapshot({ ...ext, ...identity }, true);
      }
      const latestUi = f.bridge.loadUiControlState();
      const latestExt = f.bridge.loadExtensionSnapshot();
      await f.advance(1000);
      await pending;
      assert.deepEqual(f.bridge.loadExtensionSnapshot(), latestExt);
      assert.deepEqual(f.bridge.loadUiControlState(), latestUi);
      assert.equal(f.svc.getLastOsVpnCheck(), 'UNAVAILABLE');
    });
  }

  test('a more recent queued power change keeps its own UI visibility and cannot be overwritten by the probe', async () => {
    const f = expired();
    f.bridge.saveUiRuntimeCommandDetailed({ action: 'SYNC_METRICS', generation: 7, seq: 12,
      updatedAtMs: f.now() - 60000, uiVisible: true });
    f.bridge.saveUiRuntimeCommandDetailed({ action: 'UPDATE_POWER_MODE', generation: 7, seq: 13,
      uiVisible: false, uiInstanceId: 'test', updatedAtMs: f.now() });
    const sent = monitor(f);
    const pending = f.svc.refreshSnapshotWithSystemCheck();
    await f.advance(0);
    assert.equal(sent.length, 1);
    assert.equal(sent[0].uiVisible, undefined);
    assert.equal(f.bridge.loadCriticalCommandQueue().entries[0].uiVisible, false);
    await f.advance(1000);
    await pending;
  });

  test('current pause stays RETRYING with no probing until expiry, revoked authorization never sends a challenge', async () => {
    const f = expired();
    const sent = monitor(f);
    f.bridge.saveExtensionSnapshot({ ...f.bridge.loadExtensionSnapshot(), updatedAtMs: f.now() - 49999 }, true);
    const view = await f.svc.refreshSnapshotWithSystemCheck();
    assert.equal(view.connectionStateMirror, 'RETRYING');
    assert.equal(sent.length, 0);
    await f.advance(1000);
    f.bridge.saveUiControlState({ ...f.bridge.loadUiControlState(), authorizationGranted: false });
    await f.svc.refreshSnapshotWithSystemCheck();
    assert.equal(sent.length, 0);
    assert.equal(f.bridge.loadExtensionSnapshot().lifecycleState, 'DESTROYED');
  });
});

for (const interrupted of [false, true]) {
  test('foreground during a draining L3, interrupted again=' + interrupted, async () => {
    const f = fixture();
    f.extNet.available(71, [WIFI]);
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    const r = f.recovery.reportFault(7, 'tun_1', 'ERR_TUN_IO_EXITED', 'test', 'LEVEL_3_TUN_REBUILD');
    await f.advance(r.delayMs);
    f.extNet.unavailable();
    f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
    await f.advance(120000);
    assert.equal(f.recovery.getStats().episodeStage, 'OFFLINE_PAUSED');
    f.svc.checkSystemVpnActive = async () => f.app.SystemVpnActiveCheck.NO_VPN;
    async function verifyPause() {
      const pending = f.svc.refreshSnapshotWithSystemCheck();
      await f.advance(0);
      f.ext.handleUiRuntimeCommand();
      await f.advance(1000);
      assert.equal((await pending).connectionStateMirror, 'RETRYING');
      assert.equal(f.bridge.loadUiControlState().desiredAction, 'START');
    }
    f.extNet.available(72, [CELLULAR]);
    f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
    await f.advance(0);
    assert.equal(f.creates.length, 1);
    assert.equal(f.recovery.getStats().episodeStage, 'RECOVERY_SCHEDULED');
    await verifyPause();
    if (interrupted) {
      f.extNet.unavailable();
      f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
      await f.advance(61000);
      assert.equal(f.recovery.getStats().episodeStage, 'OFFLINE_PAUSED');
      await verifyPause();
      f.extNet.available(72, [CELLULAR]);
      f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
      await f.advance(0);
    }
    f.creates[0].resolve(13);
    await drain();
    await f.advance(0);
    assert.equal(f.creates.length, 2);
    f.creates[1].resolve(14);
    await f.advance(0);
    assert.equal(f.ext.currentTunFd, 14);
    assert.equal(f.recovery.getStats().terminalFailureCalls, 0);
  });
}

test('callback order within one clock tick invalidates only the earlier offline result', async () => {
  const f = fixture();
  f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
  f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
  await exhaustSameNode(f);
  assert.equal(f.switches.length, 0);
  const offline = { status: 'OFFLINE_PHYSICAL', latencyMs: -1, checkedAtMs: f.now(), usedDirectFallback: false, detail: '' };
  f.ctrl.lastEndToEnd = offline;
  f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
  assert.equal(f.ctrl.lastEndToEnd.status, 'UNTESTED');
  await f.advance(0);
  assert.equal(f.switches.length, 1);
  f.ctrl.lastEndToEnd = offline;
  f.ctrl.handleNetworkEvent('netAvailable', 72, ['CELLULAR']);
  assert.equal(f.ctrl.lastEndToEnd.status, 'OFFLINE_PHYSICAL');
  assert.equal(f.switches.length, 1);
});
