// Refactor lock, step 4 (Index home presentation): the diagnostics summary and the home feedback that
// the runtime sync derives from the connection state. The page's real sync method runs in a VM with a
// synthetic controller, before and after the mapping moves into a pure presenter; for every state the
// texts, flags, actions and the clear/keep decision must stay the same, and the localized bundle is
// still read only for the one message that needs it.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ETS_ROOT = path.join(path.resolve(__dirname, '..', '..'), 'app', 'entry', 'src', 'main', 'ets');
const PRESENTER_REL = 'core/HomeRuntimePresenter.ets';

let tmpDir = '';
let ProbeModels;
let LocaleMod;
let PresenterMod = null;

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-lock-home-'));
  const done = new Set();
  transpileClosure('common/ProbeModels.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
  if (fs.existsSync(path.join(ETS_ROOT, PRESENTER_REL))) {
    transpileClosure(PRESENTER_REL, tmpDir, done);
    PresenterMod = await import(pathToFileURL(path.join(tmpDir, PRESENTER_REL.replace(/\.ets$/, '.mjs'))).href);
  }
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function pageMethods(names) {
  const src = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
  const body = names.map((name) => {
    const start = src.search(new RegExp('^  private (?:async )?' + name + '\\(', 'm'));
    const end = src.indexOf('\n  }', start);
    assert.ok(start >= 0 && end > start, name);
    return src.slice(start, end + 4);
  }).join('\n');
  const globals = { ConnectionState: ProbeModels.ConnectionState, Stage1ProbePhase: ProbeModels.Stage1ProbePhase };
  if (PresenterMod !== null) {
    globals.HomeRuntimePresenter = PresenterMod.HomeRuntimePresenter;
  }
  return vm.runInNewContext(stripTypeScriptTypes(`class Harness {\n${body}\n}\nnew Harness()`, { mode: 'transform' }), globals);
}

const noop = () => {};

// One sync with a synthetic runtime. `feedback` is the home feedback before the sync.
function sync(rt, feedback = {}) {
  const S = ProbeModels.ConnectionState;
  const page = pageMethods(['syncRuntimeAndRefreshUi', 'setHomeFeedback', 'clearHomeFeedback']);
  const calls = { set: 0, clear: 0, bundle: 0 };
  const setReal = page.setHomeFeedback.bind(page);
  const clearReal = page.clearHomeFeedback.bind(page);
  Object.assign(page, {
    withdrawing: false,
    runtimeSyncGeneration: 0,
    splitResolution: { candidateScopeFingerprint: '' },
    appliedSplitResolution: null,
    appliedSplitSnapshot: null,
    splitStore: null,
    serviceGroupsDoc: null,
    activeTab: 0,
    lastPresetSyncKey: '',
    subPage: '',
    lastSyncedConnStateForWidget: '',
    lastFailoverBlueprint: null,
    pendingRestoreReconnectNotice: '',
    homeFeedbackMessage: feedback.message ?? '',
    homeFeedbackIsError: feedback.isError ?? false,
    homeFeedbackActionLabel: feedback.actionLabel ?? '',
    homeFeedbackActionKind: feedback.actionKind ?? '',
    homeFeedbackSecondaryActionLabel: feedback.secondaryActionLabel ?? '',
    homeFeedbackSecondaryActionKind: feedback.secondaryActionKind ?? '',
    cancelAnyInFlightSwitch: noop,
    evaluateNodeFailover: noop,
    recordNodeQualityFromEvidence: noop,
    refreshIpv6TunnelText: noop,
    showBackgroundKeep: noop,
    captureFailoverBlueprintIfVerified: noop,
    buildCurrentRulePackContext: () => null,
    refreshPlainSplitPresentations: noop,
    refreshManualPresetPickerState: noop,
    refreshTrafficStatsView: noop,
    updateQuickSurfaceStatusText: noop,
    ensureForegroundDisplayTimerState: noop,
    getLocalizedBundle: () => {
      calls.bundle += 1;
      return LocaleMod.LocaleManager.getBundle('zh-Hans');
    },
    setHomeFeedback: (...args) => {
      calls.set += 1;
      setReal(...args);
    },
    clearHomeFeedback: () => {
      calls.clear += 1;
      clearReal();
    }
  });
  page.controller = {
    syncOrReadStateForUi: () => ({ state: S[rt.state], errorCode: rt.errorCode ?? '', errorMessage: rt.errorMessage ?? '' }),
    getLayeredEvidence: () => ({ healthAssessment: { verificationStage: 'X', summary: '' }, singBoxCore: { running: rt.coreRunning === true } }),
    getLatestTrafficRate: () => ({ rxBytes: 0, txBytes: 0, rxRateBps: 0, txRateBps: 0 }),
    getTelemetrySnapshot: () => ({ continuousTunnelUptimeMs: 0, latestCoreMetrics: null }),
    getNotificationStatus: () => ({ active: rt.notifActive === true, permissionGranted: rt.notifPermission !== false }),
    isReattachVerificationPending: () => rt.verifying === true,
    isReattachVerificationTimedOut: () => rt.timedOut === true,
    getReattachVerificationNote: () => '',
    getVpnLoss: () => null,
    isPhysicalNetworkAvailable: () => true,
    isManuallyStoppedOrRevoked: () => false,
    getActiveScopeReceipt: () => ({ active: false, appliedScopeFingerprint: '' }),
    getActiveSessionProfileId: () => '',
    getScopeSyncStatus: () => ({ hasReceipt: false, hasPendingChanges: false, activeFingerprint: '' })
  };
  page.probeService = {
    readSnapshot: () => ({ phase: ProbeModels.Stage1ProbePhase[rt.phase ?? 'IDLE'], authorizationGranted: rt.authGranted === true }),
    readEvents: () => []
  };
  page.syncRuntimeAndRefreshUi();
  return {
    service: [page.serviceStatusText, page.serviceStatusHealthy],
    auth: [page.authStatusText, page.authStatusGranted],
    notification: page.notificationStatusText,
    feedback: [
      page.homeFeedbackMessage, page.homeFeedbackIsError, page.homeFeedbackActionLabel, page.homeFeedbackActionKind,
      page.homeFeedbackSecondaryActionLabel, page.homeFeedbackSecondaryActionKind
    ],
    calls
  };
}

describe('Refactor lock: home diagnostics and feedback from the runtime state', () => {
  it('service status for every state', () => {
    assert.deepEqual(sync({ state: 'CONNECTED', verifying: true }).service, ['正在核对连接', true]);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', timedOut: true }).service, ['核对超时未确认', false]);
    assert.deepEqual(sync({ state: 'CONNECTED', coreRunning: true }).service, ['运行中', true]);
    assert.deepEqual(sync({ state: 'CONNECTED', coreRunning: false }).service, ['状态同步中', false]);
    assert.deepEqual(sync({ state: 'CONNECTING' }).service, ['建立/恢复中', true]);
    assert.deepEqual(sync({ state: 'RETRYING' }).service, ['建立/恢复中', true]);
    assert.deepEqual(sync({ state: 'FAILED' }).service, ['异常需检查', false]);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED' }).service, ['异常需检查', false]);
    assert.deepEqual(sync({ state: 'DISCONNECTED' }).service, ['空闲待命', true]);
    assert.deepEqual(sync({ state: 'DISCONNECTING' }).service, ['空闲待命', true]);
  });

  it('authorization and notification status', () => {
    assert.deepEqual(sync({ state: 'DISCONNECTED', phase: 'AUTH_DENIED' }).auth, ['已拒绝授权', false]);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', errorCode: 'AUTH_DENIED' }).auth, ['已拒绝授权', false]);
    assert.deepEqual(sync({ state: 'DISCONNECTED', authGranted: true }).auth, ['已授权', true]);
    assert.deepEqual(sync({ state: 'CONNECTED' }).auth, ['已授权', true]);
    assert.deepEqual(sync({ state: 'DISCONNECTED' }).auth, ['待首次授权', false]);
    assert.equal(sync({ state: 'CONNECTED', notifActive: true }).notification, '已发布（支持断开/重连）');
    assert.equal(sync({ state: 'CONNECTED', notifPermission: false }).notification, '未授通知权限（已降级）');
    assert.equal(sync({ state: 'CONNECTED' }).notification, '空闲未发布');
  });

  it('home feedback: what is set for each failure, with its actions', () => {
    const timeoutDefault = sync({ state: 'ACTION_REQUIRED', timedOut: true });
    assert.deepEqual(timeoutDefault.feedback, [
      '多次核对仍无法确认系统 VPN 状态，暂未标记为已连接。可点击重新核对或安全断开重置。', true,
      '重新核对', 'reverify_connection', '安全断开', 'safe_disconnect'
    ]);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', timedOut: true, errorMessage: 'M1' }).feedback,
      ['M1', true, '重新核对', 'reverify_connection', '安全断开', 'safe_disconnect']);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', errorCode: 'ERR_RECONNECT_CONTEXT_MISSING', errorMessage: 'M2' }).feedback,
      ['M2', true, '安全断开', 'safe_disconnect', '', '']);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', errorCode: 'ERR_RECONNECT_CONTEXT_MISSING' }).feedback,
      ['', true, '安全断开', 'safe_disconnect', '', ''], 'set even without a message (unchanged)');
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', errorCode: 'ERR_SCOPE_CONFIRMATION_REQUIRED', errorMessage: 'M3' }).feedback,
      ['M3', true, '前往应用分流确认', 'open_split', '', '']);
    assert.deepEqual(sync({ state: 'ACTION_REQUIRED', errorCode: 'AUTH_DENIED', errorMessage: 'M4' }).feedback,
      ['M4', true, '重新连接', 'retry_connect', '', '']);
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const l4 = sync({ state: 'FAILED', errorCode: 'ERR_RECOVERY_TERMINAL_L4', errorMessage: 'technical' });
    assert.deepEqual(l4.feedback, [zh.homeRecoveryExhausted, true, zh.homeRetryConnectAction, 'retry_connect', '', '']);
    assert.equal(l4.calls.bundle, 1, 'the bundle is read for this message');
    assert.deepEqual(sync({ state: 'FAILED', errorCode: 'ERR_X', errorMessage: 'M5' }).feedback,
      ['M5', true, '重新连接', 'retry_connect', '', '']);
  });

  it('home feedback: what is cleared or kept, and the bundle is not read otherwise', () => {
    const stale = { message: 'old', isError: true, actionLabel: 'L', actionKind: 'retry_connect' };
    const connected = sync({ state: 'CONNECTED' }, stale);
    assert.deepEqual(connected.feedback, ['', false, '', '', '', ''], 'connected: an old error goes away');
    assert.equal(connected.calls.clear, 1);
    const info = { message: 'note', isError: false, actionLabel: 'L', actionKind: 'retry_connect' };
    const keptInfo = sync({ state: 'CONNECTED' }, info);
    assert.deepEqual(keptInfo.feedback, ['note', false, 'L', 'retry_connect', '', ''], 'connected: a non-error note stays');
    assert.equal(keptInfo.calls.set + keptInfo.calls.clear, 0);
    for (const fb of [
      { message: 'm', isError: true, actionKind: 'reverify_connection' },
      { message: 'm', isError: true, actionKind: 'safe_disconnect' },
      { message: 'm', isError: true, actionKind: 'x', secondaryActionKind: 'safe_disconnect' }
    ]) {
      assert.deepEqual(sync({ state: 'DISCONNECTED' }, fb).feedback, ['', false, '', '', '', ''], JSON.stringify(fb));
    }
    const keptDisconnected = sync({ state: 'DISCONNECTED' }, { message: 'm', isError: true, actionKind: 'retry_connect' });
    assert.deepEqual(keptDisconnected.feedback, ['m', true, '', 'retry_connect', '', ''], 'disconnected: other feedback stays');
    const keptFailedNoMessage = sync({ state: 'FAILED', errorCode: 'ERR_X' }, { message: 'm', isError: true, actionKind: 'retry_connect' });
    assert.equal(keptFailedNoMessage.calls.set + keptFailedNoMessage.calls.clear, 0, 'failed without a message: nothing changes');
    for (const rt of [{ state: 'CONNECTED' }, { state: 'DISCONNECTED' }, { state: 'FAILED', errorMessage: 'm' }, { state: 'ACTION_REQUIRED', timedOut: true }]) {
      assert.equal(sync(rt).calls.bundle, 0, `no bundle read for ${JSON.stringify(rt)}`);
    }
  });
});
