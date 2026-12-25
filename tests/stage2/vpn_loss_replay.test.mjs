// What the user sees and what LinkFlow does after the VPN process is gone, replayed end to end on fake time.
// Real code: the extension's teardown, the snapshot files, SystemProbeService, ConnectionController, the system event
// watcher of EntryAbility, the parser, the telemetry and the page methods that show the result. Synthetic: the clock,
// the timers, the system's VPN list, the event deliveries and the Go core. Nothing here reads a phone or a network.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { Script } from 'node:vm';
import { setImmediate as drain } from 'node:timers/promises';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const ETS_ROOT = path.join(ROOT, 'app', 'entry', 'src', 'main', 'ets');
const ets = (name) => readFileSync(path.join(ETS_ROOT, `${name}.ets`), 'utf8');

function method(src, name) {
  const start = src.search(new RegExp(`^  (?:private|public) (?:async )?${name}\\(`, 'm'));
  const end = src.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return src.slice(start, end + 4);
}

const MODULES = [
  'common/PrivacyConsent', 'common/ProbeModels', 'common/VpnStateReconciler', 'common/Sanitizer', 'common/RuntimeConfigHandoff',
  'common/VpnConfigRules', 'common/SplitScopeFingerprint', 'common/VpnEventProtocol', 'common/SystemDiagnosticsParser',
  'common/ProbeBridge', 'common/RuntimeCommandQueue', 'core/NetworkEventCoalescer', 'core/ConnectionStateMachine',
  'core/ReconnectPolicy', 'core/RetryScheduler', 'core/GradedRecoveryExecutor', 'core/RebuildGateCoordinator',
  'core/ReattachVerificationCoordinator', 'core/ActiveScopeReceiptTracker', 'core/TelemetryMetrics', 'core/LocaleManager',
  'core/HomeRuntimePresenter', 'core/VpnLossTracker', 'core/HomeConnectionUiPolicy', 'core/SystemEndReconnectPolicy', 'core/PowerDrivenRefreshScheduler', 'services/VpnProcessLink', 'services/SystemProbeService', 'core/ConnectionController',
  'vpn/LinkFlowVpnExtensionAbility'
].filter((name) => existsSync(path.join(ETS_ROOT, `${name}.ets`)));

const INDEX = ets('pages/Index');
const ENTRY = ets('entryability/EntryAbility');
const PAGE_METHODS = ['clientShow', 'clientHide', 'refreshWithOsCheck', 'syncRuntimeAndRefreshUi', 'setHomeFeedback', 'clearHomeFeedback',
  'ensureForegroundDisplayTimerState', 'startForegroundDisplayTimer', 'stopForegroundDisplayTimer', 'handleToggleConnection', 'handleFeedbackAction',
  'dispatchFeedbackActionKind'];
const OPTIONAL_PAGE_METHODS = ['onSystemEventsReceived', 'lookAfterVpn', 'syncForVisibility', 'startChosenConnection',
  'returnIfSystemEndedVpn', 'canReturnNow', 'returnAfterSystemEnd', 'startAgain'];

const source = MODULES.map((name) => ets(name)
  .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+['"][^'"]+['"];?\s*$/gm, '')
  .replace(/^const (?:LOG_DOMAIN|LOG_TAG):[^;]+;/gm, '')
  .replace(/^export (?:default )?/gm, '')
).join('\n') + `
class Page {
${PAGE_METHODS.map((name) => method(INDEX, name)).join('\n')}
${OPTIONAL_PAGE_METHODS.filter((name) => INDEX.includes(` ${name}(`)).map((name) => method(INDEX, name)).join('\n')}
}
class Entry {
${method(ENTRY, 'registerSystemDiagnosticWatcher')}
}`;

const runtime = new Script(stripTypeScriptTypes(source, { mode: 'transform' }) + `
  ;({ PrivacyConsent, ProbeBridge, SystemProbeService, ConnectionController, ConnectionStateMachine, ReconnectPolicy,
      RetryScheduler, RebuildGateCoordinator, LinkFlowVpnExtensionAbility, SystemVpnActiveCheck, NetworkEventCoalescer,
      ReattachVerificationCoordinator, ActiveScopeReceiptTracker, TelemetryMetrics, LocaleManager, PowerDrivenRefreshScheduler, Page, Entry,
      createDefaultUiControlState, createDefaultExtensionSnapshot,
      VpnLossTracker: typeof VpnLossTracker === 'undefined' ? null : VpnLossTracker,
      SystemEndReconnectPolicy: typeof SystemEndReconnectPolicy === 'undefined' ? null : SystemEndReconnectPolicy })`, { filename: 'loss-replay.js' });

const noop = () => {};
const formatClock = new Script(stripTypeScriptTypes(`(class { ${/public static formatClock[\s\S]*?\n  }\n/.exec(ets('core/NodeFailoverPolicy'))[0]} })`, { mode: 'transform' }))
  .runInThisContext().formatClock;
const at = (time, day = '2026-12-23') => Date.parse(`${day}T${time}+08:00`);
const BUNDLE = 'org.example.fixture';

// The third recorded loss: connected 06:21:59, last snapshot 11:46:35, killed 11:49:14, opened 13:48:48,
// told 13:48:49 (delay 7,175,601 ms in the record; second precision is enough here).
const THIRD = { established: at('06:21:59'), snapshot: at('11:46:35'), killed: at('11:49:14'), opened: at('13:48:48'), told: at('13:48:49') };

// As recorded on the phone (observations.csv), 159 seconds before the end.
const SAMPLE = { sessionId: 1, running: true, tunChannelAlive: true, openFdCount: 53, processRssBytes: 100343808, heapAllocBytes: 3799320,
  activeConnections: 6, sampledAtMs: THIRD.snapshot };

function fixture({ established = THIRD.established, autoReconnect = true, locale = 'zh-Hans' } = {}) {
  let now = established;
  let nextId = 0;
  const jobs = new Map();
  const files = new Map();
  const starts = [];
  const log = [];
  const os = { vpn: 'VPN_STILL_ACTIVE' };
  const uiEvents = [];
  const sysEvents = [];
  const storage = new Map();
  const watchers = new Map();
  let watcher = null;
  let pushCb = null;
  const app = runtime.runInNewContext({
    Date: class extends Date { static now() { return now; } },
    setTimeout(cb, delay) { jobs.set(++nextId, { cb, due: now + (delay ?? 0) }); return nextId; },
    clearTimeout(id) { jobs.delete(id); },
    setInterval(cb, delay) {
      const id = ++nextId;
      const tick = () => { jobs.set(id, { cb: tick, due: now + delay }); cb(); };
      jobs.set(id, { cb: tick, due: now + delay });
      return id;
    },
    clearInterval(id) { jobs.delete(id); },
    LOG_DOMAIN: 0, LOG_TAG: 'test', hilog: { info: noop, warn: noop, error: noop, debug: noop },
    VpnExtensionAbility: class {}, VPN_EXT_ABILITY_NAME: 'test',
    vpnExtension: {
      startVpnExtensionAbility: async () => { starts.push(now); },
      stopVpnExtensionAbility: async () => { log.push('stop'); }
    },
    connection: { NetBearType: { BEARER_VPN: 4 } },
    hiAppEvent: {
      domain: { OS: 'OS' }, event: { APP_KILLED: 'APP_KILLED', APP_CRASH: 'APP_CRASH', APP_FREEZE: 'APP_FREEZE' },
      addWatcher(w) { watcher = w; }
    },
    AppStorage: {
      get: (key) => storage.get(key),
      setOrCreate(key, value) { storage.set(key, value); (watchers.get(key) ?? noop)(); }
    },
    EntryAbility: { setWindowPrivacyMode: noop },
    HarmonyAppVisibilityService: { invalidateAutoRefreshCooldown: noop, cancelPendingRefresh: noop },
    ClientFormatters: { powerModeLabel: () => '' },
    NodeFailoverPolicy: { formatClock },
    util: { TextDecoder: { create: () => ({}) } },
    fileIo: { accessSync: (key) => files.has(key), unlinkSync: (key) => files.delete(key), readTextSync: (key) => files.get(key) ?? '' },
    EventLogBuffer: class {
      static buildExtensionSnapshotSignature() { return ''; }
      static buildUiControlSignature() { return ''; }
      shouldWriteSnapshot() { return true; }
      invalidateSnapshotKey() {}
      setFlushIntervalMs() {}
    },
    ProfileConfigManager: { createDefaultDnsPolicy: () => ({}), validateMtuAlignment: () => ({ valid: true }), isProfileConfigured: () => true,
      buildSingBoxConfig: () => ({ valid: true, configJson: '{}' }) },
    NativeCoreAdapter: { stopCore: () => ({ ok: true }), getCoreMetrics: () => null, setCoreExitListener: () => true }
  });
  Object.assign(app.ProbeBridge.prototype, {
    ensureDir: noop, flushPendingEvents: noop, getIoStats: () => ({}),
    writeAtomicText(key, value) { files.set(key, value); return true; },
    readTextSafe: (key) => files.get(key) ?? null, removeSensitiveFile: (key) => files.delete(key),
    loadRuntimePreferences: () => null, mergeRuntimePreferences: () => ({ ok: true })
  });
  const context = { filesDir: 'memory', cacheDir: 'cache', abilityInfo: { bundleName: BUNDLE } };
  const grant = `${app.PrivacyConsent.VERSION}/00112233-4455-4677-8899-aabbccddeeff`;
  files.set(`${context.filesDir}/stage1_probe/${app.PrivacyConsent.FILE_NAME}`, grant);

  const svc = Object.assign(new app.SystemProbeService(context), {
    appendUiEvent: (_c, _l, _n, message) => { uiEvents.push(message); }, ensureAuthObserver: noop,
    checkSystemVpnActive: async () => os.vpn,
    rearmExtensionStateSubscription(cb) { pushCb = cb; },
    readEvents: () => sysEvents.slice(),
    samplePowerAndDevice: () => ({ isScreenActive: true, powerMode: 600 })
  });
  const bridge = svc.getBridge();
  // sendRuntimeCommand reaches a process that no longer exists; the file is all that is left of it.
  const session = (generation, requestId, since) => {
    svc.sessionGeneration = generation;
    const active = { generation, requestId, phase: 'TUN_PROBE_ACTIVE', connectionStateMirror: 'CONNECTED',
      activeSplitMode: 'ALLOW_LIST', updatedAtMs: since };
    bridge.saveUiControlState({ ...app.createDefaultUiControlState(), ...active, desiredAction: 'START', authorizationGranted: true });
    bridge.saveExtensionSnapshot({ ...app.createDefaultExtensionSnapshot(), ...active, lifecycleState: 'ACTIVE',
      extensionAlive: true, coreRunning: true, dataPlaneAttached: true, tunFd: 9, destroyResult: 'NONE',
      appliedAutoReconnectEnabled: autoReconnect, recoverySummary: { episodeStage: 'IDLE', hasActiveFault: false } });
  };

  // A page process: the controller, the page and the system event watcher. Called again for a cold start.
  const process = {};
  function launch({ connectedSince = 0 } = {}) {
    const stateMachine = new app.ConnectionStateMachine();
    const disk = bridge.loadExtensionSnapshot();
    const notif = { cancelled: 0 };
    const ctrl = Object.assign(Object.create(app.ConnectionController.prototype), {
      probeService: svc, stateMachine, telemetry: new app.TelemetryMetrics(), reconnectPolicy: new app.ReconnectPolicy(5, 1500, 60000),
      retryScheduler: new app.RetryScheduler(), connectWatchdog: new app.RetryScheduler(), rebuildGate: new app.RebuildGateCoordinator(),
      reattachVerifier: new app.ReattachVerificationCoordinator(), stopVerifier: { cancel: noop, isPending: () => false },
      uiNetCoalescer: new app.NetworkEventCoalescer(), activeScopeTracker: new app.ActiveScopeReceiptTracker(),
      rateTracker: { reset: noop }, trafficHistoryStore: null, notificationService: { cancelCard: async () => { notif.cancelled++; } },
      activeStage2Mode: false, activeCtrlGeneration: 0, activeExtensionGeneration: disk.generation, activeRequestId: '',
      opChain: Promise.resolve(), configRevision: 1, disposed: false, uiVisible: true, isScreenActive: true, allowBackgroundRun: true,
      autoReconnectEnabled: autoReconnect, manuallyStoppedOrRevoked: false, sessionEstablishedInCurrentCtrlGen: false,
      reattachVerificationPending: false, reattachVerificationTimedOut: false, reattachTimeoutReasonCode: '', reattachVerificationNote: '',
      reattachBaselineExtUpdatedAtMs: 0, reattachBaselineGeneration: 0, sessionStartedAtMs: 0, lastConsumedMetricsMs: 0,
      seenSysEventIds: new Set(), lastSyncCmdMs: 0, lastPowerDecision: { metricsSyncIntervalMs: 6000 }, onStatePushHook: null,
      controlledRebuildStopActive: false, pendingRecoveryCmd: null, pendingAutoRecovery: null, outageStartedMs: 0,
      recoveryInProgress: false, pendingStopReason: '', lastProfile: null, lastDnsPolicy: null, lastTunConfig: null,
      lastSmartRouting: null, lastExtraOutbounds: [], lastServiceNodeBindings: [], lastDryRun: false, lastFormalMode: true,
      lastEndToEnd: { status: 'NOT_CHECKED' }, uiInstanceId: 'ui', pendingMetricsWaiters: [], inSyncedPushEvent: false,
      pushNotificationUpdate: async () => {}, evaluateAndNotifyPowerPolicy: noop, ingestExtensionMetrics: noop,
      sendRuntimeCommand: () => true, clearPendingRecoveryCommand: noop, invalidateInFlightVerification: noop,
      getLayeredEvidence: () => ({ healthAssessment: { verificationStage: '', summary: '' }, singBoxCore: { running: false } }),
      getLatestTrafficRate: () => ({ rxBytes: 0, txBytes: 0, rxRateBps: 0, txRateBps: 0 }),
      getNotificationStatus: () => ({ active: false, permissionGranted: true }), isPhysicalNetworkAvailable: () => true,
      getActiveScopeReceipt: () => ({ active: false }), getActivePowerPolicyDecision: () => ({ uiRefreshIntervalMs: 3000 }),
      getScopeSyncStatus: () => ({ hasReceipt: false, hasPendingChanges: false, activeFingerprint: '' })
    });
    if (app.VpnLossTracker !== null) {
      ctrl.vpnLoss = new app.VpnLossTracker();
    }
    if (app.SystemEndReconnectPolicy !== null) {
      ctrl.systemEnd = new app.SystemEndReconnectPolicy(); // these sessions name no range, so nothing of them comes back by itself
    }
    ctrl.reconnectPolicy.setAutoReconnectEnabled(autoReconnect);
    if (connectedSince > 0) {
      const gen = stateMachine.beginConnecting(disk.requestId, 'start', connectedSince);
      assert.ok(stateMachine.confirmConnected(gen, 9, true, true, 'test', connectedSince));
      Object.assign(ctrl, { activeStage2Mode: true, activeCtrlGeneration: gen, activeRequestId: disk.requestId,
        sessionStartedAtMs: connectedSince, sessionEstablishedInCurrentCtrlGen: true,
        lastProfile: { label: 'synthetic' }, lastDnsPolicy: {}, lastTunConfig: { tunAddressCidr: '10.88.0.2/24', mtu: 1400 } });
      ctrl.retryScheduler.resetForGeneration(gen);
      ctrl.reconnectPolicy.onUserStartRequested();
      ctrl.reconnectPolicy.onConnectedSucceeded();
      ctrl.telemetry.recordConnected(connectedSince, false);
    }
    // The one place a new tunnel could come from. Recorded, never carried out.
    ctrl.requestConfirmedRebuild = async (kind, reason) => { starts.push(`${kind}:${reason}`); return stateMachine.getSnapshot(); };
    ctrl.rearmExtensionCommonEvent();

    const page = Object.assign(new app.Page(), {
      controller: ctrl, probeService: svc, withdrawing: false, uiVisible: true, showImportModal: false, activeTab: 0, subPage: 'none',
      hasBackgroundedSinceDiscovery: false, osCheckInFlight: false, lastOsCheckCompletedAtMs: 0, runtimeSyncGeneration: 0,
      isScreenActiveUi: true, appliedSplitSnapshot: null, appliedSplitResolution: null, activeRulePackContext: null,
      splitResolution: { candidateScopeFingerprint: '' }, splitStore: null, lastPresetSyncKey: '', lastFailoverBlueprint: null,
      pendingRestoreReconnectNotice: '', homeFeedbackMessage: '', homeFeedbackIsError: false, homeFeedbackActionLabel: '',
      homeFeedbackActionKind: '', homeFeedbackSecondaryActionLabel: '', homeFeedbackSecondaryActionKind: '', shownVpnLossKey: '', shownVpnReturnKey: '',
      isVerifyingConnection: false, isBusy: false, isStoppingBusy: false, connState: 'DISCONNECTED', activeSwitchExec: null,
      settingsSnap: { allowBackgroundRun: true },
      fgRefreshScheduler: new app.PowerDrivenRefreshScheduler(), autoRefreshCoordinator: { cancelAll: noop }, trafficStore: null, lastPowerSnap: null, isRefreshingAppDiscovery: false,
      quickSurfaceService: { invalidateFormCache: noop }, getLocalizedBundle: () => app.LocaleManager.getBundle(locale),
      getResolvedLocale: () => locale
    });
    for (const name of ['refreshDeviceAppDiscovery', 'refreshSplitView', 'refreshQuickSurfaceCapabilities', 'consumePendingNotificationAction',
      'checkDueSubscriptionsInForeground', 'cancelActiveBatchLatencyTest',
      'cancelActiveSmartNodeSelection', 'cancelAnyInFlightSwitch', 'evaluateNodeFailover', 'recordNodeQualityFromEvidence',
      'refreshIpv6TunnelText', 'showBackgroundKeep', 'refreshPlainSplitPresentations', 'refreshManualPresetPickerState', 'updateQuickSurfaceStatusText',
      'captureFailoverBlueprintIfVerified', 'refreshTrafficStatsView',
      'syncBackgroundQuickSurfaceFromController']) {
      if (page[name] === undefined) {
        page[name] = noop;
      }
    }
    ctrl.onStatePushHook = () => { if (page.uiVisible) { page.syncRuntimeAndRefreshUi(true); } };
    watchers.set('linkflowSystemEventRevision', () => { page.onSystemEventsReceived?.(); });

    const entry = Object.assign(new app.Entry(), { context, sysEventSeq: 0, watcherRegistered: false,
      sysBridge: { appendEvent: (ev) => { sysEvents.push(ev); }, flushPendingEvents: noop } });
    entry.registerSystemDiagnosticWatcher();
    Object.assign(process, { ctrl, page, notif, entry });
  }

  async function advanceTo(until) {
    for (let n = 0; ; n++) {
      assert.ok(n < 2000, 'timer loop');
      const next = [...jobs].sort((a, b) => a[1].due - b[1].due)[0];
      if (!next || next[1].due > until) break;
      jobs.delete(next[0]);
      now = Math.max(now, next[1].due);
      next[1].cb();
      for (let i = 0; i < 5; i++) await drain();
    }
    now = Math.max(now, until);
    for (let i = 0; i < 5; i++) await drain();
  }

  session(3, 'client_r3', established);
  launch({ connectedSince: established });
  process.page.syncRuntimeAndRefreshUi();
  assert.equal(process.ctrl.stateMachine.getState(), 'CONNECTED');

  return {
    app, os, starts, log, bridge, svc, jobs, files, sysEvents, uiEvents, process, launch, session, advanceTo,
    now: () => now,
    state: () => process.ctrl.stateMachine.getState(),
    // The card on the home page, as the user reads it.
    card: () => ({ text: process.page.homeFeedbackMessage, action: process.page.homeFeedbackActionKind }),
    telemetry: () => process.ctrl.telemetry.getSnapshot(now),
    snapshotAt(ms, patch = {}) { bridge.saveExtensionSnapshot({ ...bridge.loadExtensionSnapshot(), ...patch, updatedAtMs: ms }); },
    hide() { process.page.clientHide(); process.ctrl.onVisibilityChanged(false, { isScreenActive: false, powerMode: 600 }); },
    async open() { process.page.clientShow(); for (let i = 0; i < 20; i++) await drain(); },
    // The system hands over one or more records, each as [name, params].
    async deliver(...records) {
      watcher.onReceive('OS', [{ appEventInfos: records.map(([name, params]) => ({ name, params })) }]);
      for (let i = 0; i < 5; i++) await drain();
    },
    push: () => pushCb({ epoch: bridge.loadExtensionSnapshot().generation, code: 0, note: '' })
  };
}

const killed = (time, patch = {}) => ['APP_KILLED', { time, reason: 'LowMemoryKill', foreground: false,
  last_exit_detail_info: { process_name: `${BUNDLE}:vpn` }, ...patch }];

// Up to the moment before the app is opened again.
async function third(options) {
  const f = fixture(options);
  f.hide();
  await f.advanceTo(THIRD.snapshot);
  f.snapshotAt(THIRD.snapshot, { coreMetrics: SAMPLE });
  await f.advanceTo(THIRD.killed);
  f.os.vpn = 'NO_VPN';
  await f.advanceTo(THIRD.opened);
  assert.equal(f.starts.length, 0);
  return f;
}

// The fourth recorded loss, the evening of the same day. The phone lit up twice behind the lock screen before the end, the
// last snapshot is 2.7 s older than it, and the system told about it 968.909 s later, after LinkFlow had been opened.
const FOURTH = { established: at('18:30:19'), locked: at('18:33:10'), snapshot: at('19:30:34'), killed: at('19:30:37'), opened: at('19:46:40'), told: at('19:46:46') };

async function fourth(options) {
  const f = fixture({ established: FOURTH.established, ...options });
  await f.advanceTo(FOURTH.locked);
  f.hide();
  await f.advanceTo(FOURTH.snapshot);
  f.snapshotAt(FOURTH.snapshot, { coreMetrics: { ...SAMPLE, openFdCount: 49, processRssBytes: 96173129, sampledAtMs: FOURTH.snapshot,
    memoryWarnings: { count: 1, criticalCount: 0, acceptedCount: 1, lastAtMs: at('19:29:45'), lastCritical: false, lastOutcome: 'accepted', releasesBefore: 2 } } });
  await f.advanceTo(FOURTH.killed);
  f.os.vpn = 'NO_VPN';
  await f.advanceTo(FOURTH.opened);
  assert.equal(f.bridge.loadExtensionSnapshot().connectionStateMirror, 'CONNECTED', 'all that is left says connected');
  assert.deepEqual(f.starts, []);
  return f;
}

// What handleToggleConnection asks for before it starts a session, and a controller that writes the start down.
function connectable(f) {
  const { page, ctrl } = f.process;
  const calls = { started: 0, stopped: 0 };
  Object.assign(page, {
    settingsSnap: { mtu: 1400, lowPowerModeEnabled: true, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true, smartFastestAutoOnManualConnect: false },
    failoverSettings: { pinned: false }, isReattachTimedOut: false, nodeFailoverPolicy: { onUserStarted: noop, onUserStopped: noop },
    profileStore: { resolveSelectedProfileForConnect: () => ({ ok: true, profile: { profileId: 'synthetic' } }) },
    splitStore: { resolveEffectiveSplitConfig: () => ({ valid: true }), captureEditableSnapshot: () => ({}) },
    cancelActiveFailoverSwitch: noop, hasActiveClashRoutingGroup: () => false, resolveActiveClashGroupPlanForConnect: () => null,
    resolveExtraOutboundsForSplit: () => ({ ok: true, entries: [] }), buildCurrentRulePackContext: () => null, refreshProfilesView: noop
  });
  f.svc.getSelfBundleName = () => BUNDLE;
  ctrl.clearAuthorizedProfileDraft = noop;
  ctrl.startFormalClientSession = async () => {
    calls.started++;
    ctrl.stateMachine.beginConnecting(`client_tap_${calls.started}`, 'start', f.now());
    await drain();
    return ctrl.stateMachine.getSnapshot();
  };
  ctrl.stopSession = async () => { calls.stopped++; };
  return calls;
}

const BLAMES_MEMORY = /内存|記憶體|memory/i;

describe('third recorded loss: the page process lives, the VPN process is gone', () => {
  test('hidden for two hours: no timers, no checks; opening shows disconnected, never the old connection', async () => {
    const f = await third();
    assert.equal(f.jobs.size, 0, 'nothing wakes the phone while the page is hidden');
    await f.open();
    assert.equal(f.state(), 'DISCONNECTED');
    assert.equal(f.bridge.loadExtensionSnapshot().extensionAlive, false);
    assert.equal(f.bridge.loadUiControlState().desiredAction, 'NONE');
    await f.advanceTo(THIRD.opened + 600_000);
    assert.equal(f.starts.length, 0, 'nothing is started without the user');
  });

  test('the late notice explains the loss: the real time, the real reason and one tap to reconnect', async () => {
    const f = await third();
    await f.open();
    await f.advanceTo(THIRD.told);
    await f.deliver(killed(THIRD.killed));
    assert.equal(f.state(), 'DISCONNECTED');
    const card = f.card();
    assert.match(card.text, BLAMES_MEMORY);
    assert.ok(card.text.includes('11:49'), card.text);
    assert.equal(card.action, 'retry_connect');
    assert.equal(f.starts.length, 0);
  });

  test('the notice before the system check leads to the same card', async () => {
    const f = await third();
    await f.deliver(killed(THIRD.killed));
    assert.equal(f.card().text, '', 'a notice alone does not end a session');
    await f.open();
    assert.equal(f.state(), 'DISCONNECTED');
    assert.match(f.card().text, BLAMES_MEMORY);
    assert.ok(f.card().text.includes('11:49'));
    assert.equal(f.starts.length, 0);
  });

  test('no notice: the card says that the reason is not known and blames nothing', async () => {
    const f = await third();
    await f.open();
    await f.advanceTo(THIRD.opened + 60_000);
    assert.equal(f.state(), 'DISCONNECTED');
    assert.equal(f.card().action, 'retry_connect');
    assert.ok(f.card().text.length > 0);
    assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
    assert.equal(f.starts.length, 0);
  });

  test('the same notice delivered again is one loss', async () => {
    const f = await third();
    await f.open();
    await f.advanceTo(THIRD.told);
    await f.deliver(killed(THIRD.killed), killed(THIRD.killed));
    const text = f.card().text;
    await f.advanceTo(THIRD.told + 90_000);
    await f.deliver(killed(THIRD.killed));
    assert.equal(f.telemetry().appKilledRecords.length, 1);
    assert.equal(f.card().text, text);
    assert.equal(f.telemetry().appKilledRecords[0].foreground, false, 'what the system said about the process is kept');
  });

  test('the notices of all three losses out of order: only the last one explains this session', async () => {
    const f = await third();
    await f.open();
    await f.advanceTo(THIRD.told);
    await f.deliver(killed(THIRD.killed), killed(at('22:07:09', '2026-12-22')), killed(at('23:12:09', '2026-12-22')));
    assert.ok(f.card().text.includes('11:49'), f.card().text);
    assert.equal(f.telemetry().appKilledRecords.length, 3);
    const g = await third();
    await g.open();
    await g.deliver(killed(at('22:07:09', '2026-12-22')), killed(at('23:12:09', '2026-12-22')));
    assert.doesNotMatch(g.card().text, BLAMES_MEMORY, 'older losses do not explain this one');
  });

  test('a cold start after both processes died reaches the same card from the files', async () => {
    const f = await third();
    f.launch();
    f.process.ctrl.reattachFromRuntimeIfActive();
    assert.notEqual(f.state(), 'CONNECTED');
    await f.open();
    assert.equal(f.state(), 'DISCONNECTED');
    await f.advanceTo(THIRD.told);
    await f.deliver(killed(THIRD.killed));
    assert.match(f.card().text, BLAMES_MEMORY);
    assert.ok(f.card().text.includes('11:49'));
    assert.equal(f.starts.length, 0);
  });
});

describe('fourth recorded loss: lit up twice, killed 2.8 s later, told a quarter of an hour late', () => {
  test('the old CONNECTED snapshot is never shown as a connection, with and without the notice, warm and cold', async () => {
    for (const cold of [false, true]) {
      for (const noticeFirst of [false, true]) {
        const f = await fourth();
        if (noticeFirst) await f.deliver(killed(FOURTH.killed));
        if (cold) {
          f.launch();
          f.process.ctrl.reattachFromRuntimeIfActive();
          assert.notEqual(f.state(), 'CONNECTED');
        }
        await f.open();
        assert.equal(f.state(), 'DISCONNECTED');
        await f.advanceTo(FOURTH.told);
        await f.deliver(killed(FOURTH.killed));
        assert.ok(f.card().text.includes('19:30'), f.card().text);
        assert.match(f.card().text, BLAMES_MEMORY);
        await f.advanceTo(FOURTH.told + 3_600_000);
        assert.deepEqual(f.starts, [], 'nobody but the user starts it again');
        assert.equal(f.telemetry().serviceReclaimCount, 1);
      }
    }
  });

  const keys = { 'the main key': (p) => p.handleToggleConnection(), 'the separate reconnect button': (p) => p.handleFeedbackAction() };
  for (const [name, press] of Object.entries(keys)) {
    test(`${name}: one tap starts one session, a hasty second tap starts no other`, async () => {
      for (const told of [false, true]) {
        const f = await fourth();
        await f.open();
        if (told) await f.deliver(killed(FOURTH.killed));
        assert.equal(f.card().action, 'retry_connect');
        const calls = connectable(f);
        press(f.process.page);
        press(f.process.page);
        for (let i = 0; i < 20; i++) await drain();
        assert.deepEqual(calls, { started: 1, stopped: 0 });
        assert.equal(f.state(), 'CONNECTING');
        assert.equal(f.card().text, '', 'the old loss leaves the screen');
      }
    });

    test(`${name}, and only then the old notice: the new session is left alone`, async () => {
      const f = await fourth();
      await f.open();
      const calls = connectable(f);
      press(f.process.page);
      for (let i = 0; i < 20; i++) await drain();
      await f.advanceTo(FOURTH.told);
      await f.deliver(killed(FOURTH.killed));
      await f.deliver(killed(FOURTH.killed));
      assert.deepEqual(calls, { started: 1, stopped: 0 });
      assert.equal(f.state(), 'CONNECTING');
      assert.deepEqual([f.starts, f.log], [[], []]);
    });
  }
});

describe('several process ends in one observation window', () => {
  const crash = (time) => ['APP_CRASH', { time, crash_type: 'NativeCrash', process_name: `${BUNDLE}:vpn` }];
  for (const [first, later, cause, expectedReclaims] of [
    [killed, killed, 'low_memory', 1],
    [crash, killed, 'crash', 0],
    [killed, crash, 'low_memory', 1]
  ]) {
    test(`first ${first.name} delivered after later ${later.name}: correct the time and the count`, async () => {
      const f = await third();
      await f.open();
      await f.advanceTo(THIRD.told);
      await f.deliver(later(at('12:01:00')));
      assert.ok(f.card().text.includes('12:01'));
      await f.deliver(first(THIRD.killed));
      await f.deliver(first(THIRD.killed), later(at('12:01:00')));
      assert.ok(f.card().text.includes('11:49'), f.card().text);
      assert.equal(f.telemetry().lastVpnLoss.cause, cause);
      assert.equal(f.telemetry().serviceReclaimCount, expectedReclaims);
      assert.equal(f.telemetry().unplannedDisconnectCount, 1);
      assert.deepEqual(f.starts, []);
    });
  }

  test('notice eviction cannot replace the earliest end or hide an earlier correction', async () => {
    const f = await third();
    await f.open();
    await f.advanceTo(THIRD.told);
    await f.deliver(killed(at('12:01:00')));
    for (let i = 1; i <= 20; i++) {
      await f.deliver(crash(at('12:01:00') + i * 60_000));
    }
    assert.equal(f.telemetry().lastVpnLoss.endedAtMs, at('12:01:00'));
    assert.equal(f.telemetry().serviceReclaimCount, 1);
    await f.deliver(crash(THIRD.killed));
    assert.equal(f.telemetry().lastVpnLoss.endedAtMs, THIRD.killed);
    assert.equal(f.telemetry().serviceReclaimCount, 0);
    assert.deepEqual(f.starts, []);
  });
});

describe('after the user has reconnected', () => {
  // The user tapped reconnect at 13:49:30, before the notice came.
  async function reconnected() {
    const f = await third();
    await f.open();
    await f.advanceTo(at('13:49:30'));
    f.os.vpn = 'VPN_STILL_ACTIVE';
    f.session(4, 'client_r4', f.now());
    f.launch({ connectedSince: f.now() });
    f.process.page.syncRuntimeAndRefreshUi();
    assert.equal(f.state(), 'CONNECTED');
    return f;
  }

  test('the old notice arrives late, twice: the new session keeps its state, no card, no start, no stop', async () => {
    const f = await reconnected();
    const before = JSON.stringify([f.bridge.loadExtensionSnapshot(), f.bridge.loadUiControlState()]);
    await f.deliver(killed(THIRD.killed));
    await f.deliver(killed(THIRD.killed));
    f.process.page.syncRuntimeAndRefreshUi();
    assert.equal(f.state(), 'CONNECTED');
    assert.equal(f.card().text, '');
    assert.equal(JSON.stringify([f.bridge.loadExtensionSnapshot(), f.bridge.loadUiControlState()]), before);
    assert.deepEqual([f.starts.length, f.log.length], [0, 0]);
    assert.equal(f.telemetry().appKilledRecords.length, 1);
  });

  test('the new session ends later without a notice: the old notice is not used as its reason', async () => {
    const f = await reconnected();
    await f.deliver(killed(THIRD.killed));
    f.hide();
    await f.advanceTo(at('14:30:00'));
    f.snapshotAt(f.now());
    f.os.vpn = 'NO_VPN';
    await f.advanceTo(at('15:00:00'));
    await f.open();
    await f.deliver(killed(THIRD.killed));
    assert.equal(f.state(), 'DISCONNECTED');
    assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
    assert.ok(!f.card().text.includes('11:49'));
  });

  test('a second loss in the same page is a loss of its own', async (t) => {
    const f = await third();
    await f.open();
    const { ctrl } = f.process;
    if (!ctrl.vpnLoss) return t.skip('no loss record in this version');
    await f.deliver(killed(THIRD.killed));
    assert.equal(ctrl.getVpnLoss().cause, 'low_memory');
    await ctrl.startStage2SessionInternal({}, 'x').catch(() => {}); // how far it gets without a phone does not matter here
    assert.equal(ctrl.getVpnLoss(), null, 'a new start leaves the old loss behind');
    const since = f.now();
    ctrl.vpnLoss.observe({ ...f.bridge.loadExtensionSnapshot(), generation: 4, requestId: 'client_r4', extensionAlive: true, updatedAtMs: since + 1000 });
    assert.equal(ctrl.vpnLoss.recordLoss(since, since + 9000), true);
    assert.equal(ctrl.getVpnLoss().cause, 'unknown', 'the first notice is not its reason');
    assert.equal(ctrl.getVpnLoss().lastAliveAtMs, since + 1000);
  });
});

describe('what is not evidence of a memory kill', () => {
  const others = [
    ['another reason', killed(THIRD.killed, { reason: 'CpuHighLoad' })],
    ['the page process', killed(THIRD.killed, { last_exit_detail_info: { process_name: BUNDLE } })],
    ['another app', killed(THIRD.killed, { last_exit_detail_info: { process_name: 'org.example.other:vpn' } })],
    ['no process named', killed(THIRD.killed, { last_exit_detail_info: undefined })],
    ['no time', killed(undefined)],
    ['before the last sign of life', killed(THIRD.snapshot - 60_000)],
    ['in the future', killed(THIRD.told + 60_000)]
  ];
  for (const [label, record] of others) {
    test(label, async () => {
      const f = await third();
      await f.open();
      await f.advanceTo(THIRD.told);
      await f.deliver(record);
      assert.equal(f.state(), 'DISCONNECTED');
      assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
      assert.equal(f.card().action, 'retry_connect');
      assert.equal(f.starts.length, 0);
    });
  }

  test('a crash of the VPN process is called a crash', async () => {
    const f = await third();
    await f.open();
    await f.deliver(['APP_CRASH', { time: THIRD.killed, crash_type: 'NativeCrash', process_name: `${BUNDLE}:vpn` }]);
    assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
    assert.ok(f.card().text.includes('11:49'), f.card().text);
  });

  test('the user stopped: a kill notice for the leftover process shows nothing and starts nothing', async () => {
    const f = fixture({ established: at('11:39:00') });
    await f.advanceTo(at('11:40:00'));
    const { ctrl } = f.process;
    f.bridge.saveUiControlState({ ...f.bridge.loadUiControlState(), generation: 4, desiredAction: 'STOP', phase: 'IDLE',
      connectionStateMirror: 'DISCONNECTED', stopConfirmedBySystem: true, updatedAtMs: f.now() });
    f.os.vpn = 'NO_VPN';
    ctrl.manuallyStoppedOrRevoked = true;
    ctrl.activeStage2Mode = false;
    ctrl.reconnectPolicy.onUserManualStop();
    ctrl.stateMachine.completeDisconnected(ctrl.activeCtrlGeneration, 'stopped', f.now());
    f.hide();
    await f.advanceTo(THIRD.opened);
    await f.deliver(killed(THIRD.killed));
    await f.open();
    assert.equal(f.state(), 'DISCONNECTED');
    assert.equal(f.card().text, '');
    assert.equal(f.starts.length, 0);
  });

  test('another VPN holds the system slot: never adopted as ours, never pushed out', async () => {
    const f = await third();
    f.os.vpn = 'VPN_STILL_ACTIVE';
    await f.open();
    await f.advanceTo(THIRD.opened + 30_000);
    assert.equal(f.state(), 'ACTION_REQUIRED');
    assert.equal(f.starts.length, 0);
    assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
  });
});

// Switching the VPN off in the system settings, or another VPN app taking over, ends the extension in an orderly way:
// onDestroy runs and says so. Neither is a memory kill (those three left no such record), and neither may be undone.
describe('the extension was ended in an orderly way, and not by this app', () => {
  // A frozen page process gets no push at all.
  const PAGES = ['open', 'hidden', 'frozen'];

  function ownExtension(f, destroy = async () => {}, page = 'open') {
    const { app, bridge } = f;
    const disk = bridge.loadExtensionSnapshot();
    const ext = Object.assign(new app.LinkFlowVpnExtensionAbility(), {
      context: { filesDir: 'memory', cacheDir: 'cache', abilityInfo: { bundleName: BUNDLE } }, activeGeneration: disk.generation,
      activeRequestId: disk.requestId, bridge: new app.ProbeBridge('memory', 'ext'), currentTunFd: 9, coreRunning: true,
      activeRequest: { generation: disk.generation, requestId: disk.requestId,
        privacyGrant: f.files.get(`memory/stage1_probe/${app.PrivacyConsent.FILE_NAME}`) },
      coreEnabledForSession: true, vpnConnection: { destroy }, recordEvent: noop,
      publishStateEvent: () => { if (page !== 'frozen') { Promise.resolve().then(f.push); } }
    });
    return ext;
  }
  const settle = async () => { for (let i = 0; i < 20; i++) await drain(); };

  // Let the real queue, rebuild checks, controller and service run as far as the fake OS API.
  async function offlineSession(enabled) {
    const f = fixture({ autoReconnect: enabled });
    const ctrl = f.process.ctrl;
    delete ctrl.requestConfirmedRebuild;
    ctrl.persistRuntimePreferencePatch = noop;
    ctrl.lastTunConfig.splitMode = 'ALLOW_LIST';
    ctrl.lastTunConfig.splitBundleNames = ['com.huawei.hmos.browser'];
    ctrl.lastDefaultRoute = true;
    ctrl.lastScopeExpansionConfirmed = true;
    ctrl.lowPowerModeEnabled = true;
    ctrl.resolveSessionRuleSource = () => ({ cnDomainsPath: '', cnIpPath: '' });
    f.bridge.saveSingBoxConfig = () => 'memory/staged.json';
    f.hide();
    ctrl.handleNetworkEvent('initial_default_net', 9, ['WIFI']);
    ctrl.handleNetworkEvent('netLost', 9, []);
    await f.advanceTo(f.now() + 5000);
    f.os.vpn = 'NO_VPN';
    return f;
  }

  test('a system extension restart missing its one-shot handoff still gets one recovery', async () => {
    const f = await offlineSession(true);
    f.snapshotAt(f.now(), { lifecycleState: 'ERROR', phase: 'ERROR', connectionStateMirror: 'FAILED',
      extensionAlive: false, tunFd: -1, coreRunning: false, dataPlaneAttached: false, destroyResult: 'NONE',
      lastErrorCode: -2002, coreErrorCode: 'ERR_CONFIG_MISSING' });
    f.process.ctrl.handleNetworkEvent('netAvailable', 17, ['WIFI']);
    f.process.ctrl.handleNetworkEvent('netAvailable', 17, ['WIFI']);
    await settle();
    assert.equal(f.starts.length, 1);
    assert.equal(f.process.ctrl.getVpnLoss(), null);
  });

  // The extension wrote its own teardown. The physical network callback may reach the page before the push.
  for (const enabled of [true, false]) {
    test('network restoration cannot undo an external shutdown (auto initially ' + enabled + ')', async () => {
      const f = await offlineSession(enabled);
      const ctrl = f.process.ctrl;
      ownExtension(f, undefined, enabled ? 'frozen' : 'hidden').onDestroy();
      await settle();
      assert.equal(f.bridge.loadExtensionSnapshot().lifecycleState, 'DESTROYED');
      await f.advanceTo(f.now() + 5000);
      if (!enabled) {
        ctrl.setAutoReconnectEnabled(true);
        ctrl.handleNetworkEvent('netAvailable', 8, ['WIFI']);
        ctrl.handleNetworkEvent('netLost', 8, []);
      }
      ctrl.handleNetworkEvent('netAvailable', 17, ['WIFI']);
      await settle();
      assert.deepEqual(f.starts, [], 'a new extension cannot be started without the user');
      assert.deepEqual(f.log, [], 'do not try to stop a tunnel that was already ended');
      assert.equal(ctrl.reconnectPolicy.isUserDesiringConnected(), false);
      assert.equal(f.bridge.loadUiControlState().desiredAction, 'NONE');
      await f.open();
      assert.equal(f.state(), 'DISCONNECTED');
      assert.equal(f.card().action, 'retry_connect');
    });
  }

  for (const [label, left] of [['switched off in the system settings', 'NO_VPN'], ['replaced by another VPN app', 'VPN_STILL_ACTIVE']]) {
    for (const page of PAGES) {
      const visible = page === 'open';
      test(`${label}, page ${page}: stays off, says so, offers one tap`, async () => {
        const f = fixture({ established: at('10:58:00') });
        await f.advanceTo(at('11:00:00'));
        f.snapshotAt(f.now());
        if (!visible) {
          f.hide();
        }
        f.os.vpn = left;
        ownExtension(f, undefined, page).onDestroy();
        await settle();
        await f.advanceTo(at('11:10:00'));
        if (!visible) {
          await f.open();
          await f.advanceTo(at('11:20:00'));
        }
        assert.deepEqual(f.starts, [], 'LinkFlow must not bring the tunnel back by itself');
        assert.equal(f.state(), 'DISCONNECTED');
        assert.equal(f.process.ctrl.reconnectPolicy.isUserDesiringConnected(), false);
        assert.equal(f.card().action, 'retry_connect');
        assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
      });
    }
  }

  // The tunnel is already gone when our own teardown runs, or the process goes away in the middle of it.
  const endings = [
    ['our destroy() is refused', () => Promise.reject(Object.assign(new Error('gone'), { code: 2200003 }))],
    ['the process ends before destroy() answers', () => new Promise(() => {})]
  ];
  for (const [label, destroy] of endings) {
    for (const [page, left] of PAGES.flatMap((name) => [[name, 'NO_VPN'], [name, 'VPN_STILL_ACTIVE']])) {
      const visible = page === 'open';
      test(`${label}, page ${page}, ${left}: not shown as connected, not started again`, async () => {
        const f = fixture({ established: at('10:58:00') });
        await f.advanceTo(at('11:00:00'));
        f.snapshotAt(f.now());
        if (!visible) {
          f.hide();
        }
        f.os.vpn = left;
        ownExtension(f, destroy, page).onDestroy();
        await settle();
        await f.advanceTo(at('11:01:00'));
        if (!visible) {
          await f.open();
          await f.advanceTo(at('11:05:00'));
        }
        assert.deepEqual(f.starts, []);
        assert.equal(f.state(), 'DISCONNECTED');
        assert.equal(f.card().action, 'retry_connect');
        assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
      });
    }
  }

  test('automatic reconnection switched off: the same words, also after the next look at the system', async () => {
    const f = fixture({ established: at('10:58:00'), autoReconnect: false });
    await f.advanceTo(at('11:00:00'));
    f.snapshotAt(f.now());
    f.os.vpn = 'NO_VPN';
    ownExtension(f).onDestroy();
    await settle();
    await f.advanceTo(at('11:01:00'));
    const text = f.card().text;
    assert.ok(text.includes('LinkFlow') && text.includes('11:00'), text);
    assert.doesNotMatch(text, BLAMES_MEMORY);
    f.hide();
    await f.open();
    assert.equal(f.state(), 'DISCONNECTED');
    assert.equal(f.card().text, text);
    assert.deepEqual(f.starts, []);
    assert.equal(f.telemetry().unplannedDisconnectCount, 1, 'one loss is counted once');
  });

  test('a kill of the leftover process afterwards does not turn it into a memory kill', async () => {
    const f = fixture({ established: at('10:58:00') });
    await f.advanceTo(at('11:00:00'));
    f.os.vpn = 'NO_VPN';
    ownExtension(f).onDestroy();
    await settle();
    await f.advanceTo(at('11:00:30'));
    await f.deliver(killed(at('11:00:05')));
    // The system can mark the process a moment before its own last write.
    await f.deliver(killed(at('11:00:00') - 400));
    assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
    assert.equal(f.telemetry().lastVpnLoss.cause, 'ended_outside');
    assert.equal(f.telemetry().serviceReclaimCount, 0);
  });

  test('ended outside and its leftover process killed for memory, all while the page was frozen', async () => {
    const f = fixture({ established: at('10:58:00') });
    f.hide();
    await f.advanceTo(at('11:00:00'));
    f.os.vpn = 'NO_VPN';
    ownExtension(f, undefined, 'frozen').onDestroy(); // so the page hears of both only when it is opened
    await settle();
    await f.advanceTo(at('11:20:00'));
    await f.deliver(killed(at('11:01:00')));
    await f.open();
    assert.equal(f.state(), 'DISCONNECTED');
    assert.ok(f.card().text.includes('11:00'), f.card().text);
    assert.doesNotMatch(f.card().text, BLAMES_MEMORY);
    assert.equal(f.telemetry().serviceReclaimCount, 0);
  });
});

describe('what is shown and what is kept', () => {
  test('every language names the time, the reason and the way back; only a matching notice names memory', async () => {
    for (const [locale, memory] of [['zh-Hans', '内存'], ['zh-Hant', '記憶體'], ['en', 'memory']]) {
      const f = await third({ locale });
      await f.open();
      const unknown = f.card().text;
      assert.ok(unknown.includes('11:46') && !unknown.includes(memory) && !unknown.includes('{'), unknown);
      await f.deliver(killed(THIRD.killed));
      const known = f.card().text;
      assert.ok(known.includes('11:49') && known.includes(memory) && !known.includes('{'), known);
      const action = f.app.LocaleManager.getBundle(locale).homeRetryConnectAction;
      assert.ok(unknown.includes(action) && known.includes(action), `${known} / ${action}`);
      assert.ok(known.length <= 140 && unknown.length <= 140);
    }
  });

  test('two checks notice the same loss: it is counted once and keeps its first time', async () => {
    const f = await third();
    await f.open();
    const first = f.telemetry().lastVpnLoss.noticedAtMs;
    await f.advanceTo(f.now() + 60_000);
    f.process.ctrl.recordVpnLoss('START', f.now());
    assert.equal(f.telemetry().unplannedDisconnectCount, 1);
    assert.equal(f.telemetry().lastVpnLoss.noticedAtMs, first);
  });

  test('a message shown later is not pushed aside by the same loss again', async () => {
    const f = await third();
    await f.open();
    await f.deliver(killed(THIRD.killed));
    f.process.page.setHomeFeedback('another message', false);
    f.process.page.syncRuntimeAndRefreshUi();
    assert.equal(f.card().text, 'another message');
  });

  test('the record keeps the cause, the times and nothing else', async () => {
    const f = await third();
    await f.open();
    await f.advanceTo(THIRD.told);
    await f.deliver(killed(THIRD.killed));
    const loss = JSON.parse(JSON.stringify(f.telemetry().lastVpnLoss));
    assert.deepEqual(loss, { cause: 'low_memory', systemReason: 'LowMemoryKill', lastAliveAtMs: THIRD.snapshot,
      endedAtMs: THIRD.killed, noticedAtMs: THIRD.opened, noticeReceivedAtMs: THIRD.told, lastSample: SAMPLE });
    assert.equal(loss.endedAtMs - loss.lastAliveAtMs, 159_000, 'the last sample was this much older than the end');
    assert.deepEqual([f.telemetry().unplannedDisconnectCount, f.telemetry().serviceReclaimCount], [1, 1]);
    assert.equal(f.telemetry().lastDisconnectReason, 'vpn_lost');
  });
});

// While the tunnel runs, the report shows what the VPN process wrote last. The page hands it on field by field.
test('what the memory consists of and the warnings reach the report of a running tunnel', () => {
  const { ctrl } = fixture().process;
  const processMemory = { anonBytes: 41e6, fileBytes: 58e6, sharedBytes: 0, swapBytes: 7e6, peakBytes: 130e6 };
  const memoryWarnings = { count: 3, criticalCount: 1, acceptedCount: 2, lastAtMs: 1, lastCritical: true, lastOutcome: 'accepted', releasesBefore: 1 };
  ctrl.lastConsumedMetricsMs = SAMPLE.sampledAtMs; // traffic is not the subject here
  delete ctrl.ingestExtensionMetrics; // the real one
  ctrl.ingestExtensionMetrics({ updatedAtMs: SAMPLE.sampledAtMs, coreMetrics: { ...SAMPLE, processMemory, memoryWarnings } });
  const shown = ctrl.telemetry.getSnapshot(SAMPLE.sampledAtMs).latestCoreMetrics;
  assert.equal(shown.processRssBytes, SAMPLE.processRssBytes);
  assert.deepEqual(shown.processMemory, processMemory);
  assert.deepEqual(shown.memoryWarnings, memoryWarnings);
});
