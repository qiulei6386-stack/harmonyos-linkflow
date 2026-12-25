// Offline, no build. A system that already holds a VPN (2203002) or reports an internal error (2200003): what the
// user is told in three languages, what the extension does (only its own handle, never a fake connection), and the
// boundaries around third-party VPNs, owner UIDs and IPv6 that must not move.
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { createContext, runInContext } from 'node:vm';
import assert from 'node:assert/strict';

const root = fileURLToPath(new URL('../../', import.meta.url));
const etsRoot = join(root, 'app/entry/src/main/ets');
const ets = (file) => readFileSync(join(etsRoot, file + '.ets'), 'utf8');
// Only remove type annotations, import declarations and export modifiers.
const strip = (raw) => stripTypeScriptTypes(raw, { mode: 'strip' })
  .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
const wrap = (code, ret) => '(()=>{ "use strict";\n' + code + '\nreturn ' + ret + '; })()';

const enums = {
  ConnectionState: {
    DISCONNECTED: 'DISCONNECTED', CONNECTING: 'CONNECTING', CONNECTED: 'CONNECTED', DISCONNECTING: 'DISCONNECTING',
    RETRYING: 'RETRYING', FAILED: 'FAILED', ACTION_REQUIRED: 'ACTION_REQUIRED'
  },
  Stage1ProbePhase: {
    IDLE: 'IDLE', REQUESTING_AUTH: 'REQUESTING_AUTH', AUTH_DENIED: 'AUTH_DENIED', TUN_PROBE_ACTIVE: 'TUN_PROBE_ACTIVE',
    STOPPING: 'STOPPING', ERROR: 'ERROR'
  },
  SplitTunnelMode: { ALL_APPS: 'ALL_APPS', ALLOW_LIST: 'ALLOW_LIST', BYPASS_LIST: 'BYPASS_LIST' },
  ExtensionLifecycleState: {
    IDLE: 'IDLE', CREATED: 'CREATED', ACTIVE: 'ACTIVE', TEARDOWN_STARTED: 'TEARDOWN_STARTED', DESTROYED: 'DESTROYED',
    ERROR: 'ERROR'
  },
  VpnDestroyResult: { NONE: 'NONE', PENDING: 'PENDING', SUCCEEDED: 'SUCCEEDED', FAILED: 'FAILED' },
  DesiredVpnAction: { NONE: 'NONE', START: 'START', STOP: 'STOP' }
};
const LOCALES = ['zh-Hans', 'zh-Hant', 'en'];

function loadPresenter() {
  const scope = createContext({ ...enums });
  const LocaleManager = runInContext(wrap(strip(ets('core/LocaleManager')), 'LocaleManager'), scope,
    { filename: 'LocaleManager.ets' });
  const HomeRuntimePresenter = runInContext(wrap(strip(ets('core/HomeRuntimePresenter')), 'HomeRuntimePresenter'),
    scope, { filename: 'HomeRuntimePresenter.ets' });
  return { LocaleManager, HomeRuntimePresenter };
}

function feedbackInput(state, errorCode, errorMessage) {
  return {
    state, errorCode, errorMessage, reattachTimedOut: false, shownIsError: false, shownActionKind: '',
    shownSecondaryActionKind: ''
  };
}

function loadExtension(extraGlobals) {
  const scope = createContext({
    ...enums,
    hilog: { info() {}, warn() {}, error() {} },
    VpnExtensionAbility: class {},
    connection: { NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_ETHERNET: 3, BEARER_VPN: 4 } },
    commonEventManager: { Support: { COMMON_EVENT_SCREEN_ON: 'ON', COMMON_EVENT_SCREEN_OFF: 'OFF' } },
    VPN_EVENT_CODE_ERROR: 9,
    ...extraGlobals
  });
  const coalescer = runInContext(wrap(strip(ets('core/NetworkEventCoalescer')),
    '{ NetworkEventCoalescer, NetworkLossHistory }'), scope, { filename: 'NetworkEventCoalescer.ets' });
  scope.NetworkEventCoalescer = coalescer.NetworkEventCoalescer;
  scope.NetworkLossHistory = coalescer.NetworkLossHistory;
  return runInContext(wrap(strip(ets('vpn/LinkFlowVpnExtensionAbility')), 'LinkFlowVpnExtensionAbility'), scope,
    { filename: 'LinkFlowVpnExtensionAbility.ets' });
}

// The real initializeProbeTunnel up to a rejected VpnConnection.create(): a browser-only probe request, so no
// config file, no core and no scope confirmation are involved.
function createConflict({ code = 2203002, message = 'VPN exist already, please execute destroy first',
  acceptIpv6 = false, priorRejected = false } = {}) {
  const calls = { create: 0, destroy: 0, protect: 0 };
  const conn = {
    protectProcessNet: async () => { calls.protect += 1; },
    create: async () => { calls.create += 1; throw { code, message }; },
    destroy: async () => { calls.destroy += 1; }
  };
  const Ext = loadExtension({
    PrivacyConsent: { isCurrent: () => true },
    VpnConfigRules: {
      buildProbeDescriptor: () => ({
        valid: true, errors: [], trustedApplications: ['com.huawei.hmos.browser'], blockedApplications: [], routes: [],
        tunAddress: '10.88.0.2', prefixLength: 24, dnsAddresses: ['223.5.5.5'], mtu: 1400, acceptIpv4: true,
        acceptIpv6
      })
    },
    // The only VPN API the extension is given: no listing and no handle to any other connection exists here.
    vpnExtension: { createVpnConnection: () => conn }
  });
  const ext = new Ext();
  const saved = [];
  const published = [];
  const events = [];
  Object.assign(ext, {
    context: {}, activeGeneration: 7, activeRequestId: 'client_7', destroying: false,
    bridge: {
      loadUiControlState: () => ({ generation: 7, requestId: 'client_7', desiredAction: 'START', authorizationGranted: true }),
      saveExtensionSnapshot: (snapshot) => { saved.push(snapshot); return true; },
      flushPendingEvents() {}
    }
  });
  ext.recordEvent = (category, level, errCode, text) => events.push({ category, level, code: errCode, message: text });
  ext.publishStateEvent = (eventCode, note) => published.push({ code: eventCode, note });
  if (priorRejected) {
    ext.destroyClaims.set({ earlierHandle: true }, {
      promise: Promise.resolve(), settled: true, outcome: { ok: false, errorCode: 2200003, errorMessage: 'rejected' }
    });
  }
  const request = {
    generation: 7, requestId: 'client_7', splitMode: 'ALLOW_LIST', isDefaultRoute: false, enableSingBoxCore: false,
    isDryRunOnly: true, isProbeSession: true, privacyGrant: 'grant', mtu: 1400
  };
  return {
    ext, calls, saved, published, events,
    run: () => ext.initializeProbeTunnel({ bundleName: 'com.qiulei.linkflow' }, request, 7)
  };
}

function walkEts(dir, out = []) {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) {
      walkEts(full, out);
    } else if (name.endsWith('.ets')) {
      out.push(full);
    }
  }
  return out;
}

// ---------------------------------------------------------------- what the user reads

test('three languages: 2203002 names both possible owners, says nothing was closed and never blames the user', () => {
  const { LocaleManager } = loadPresenter();
  const expected = {
    'zh-Hans': { parts: ['上次', '其他 VPN'], closed: '没有关闭', blame: /您另开|你另开|您打开了其他|你打开了其他/, max: 100 },
    'zh-Hant': { parts: ['上次', '其他 VPN'], closed: '沒有關閉', blame: /您另開|你另開|您打開了其他|你打開了其他/, max: 100 },
    en: { parts: ['earlier LinkFlow', 'another VPN app'], closed: 'did not close', blame: /you (?:opened|started|turned on) another/i, max: 240 }
  };
  for (const locale of LOCALES) {
    const bundle = LocaleManager.getBundle(locale);
    const want = expected[locale];
    const text = bundle.homeVpnAlreadyActive;
    for (const part of want.parts) {
      assert(text.includes(part), `${locale}: "${part}" missing in ${text}`);
    }
    assert(text.includes(want.closed), `${locale}: ${text}`);
    assert.doesNotMatch(text, want.blame);
    assert(text.length <= want.max, `${locale}: no wall of text on the home page (${text.length})`);
  }
});

test('three languages: 2200003 is an internal system error, not proof of a leftover session or of IPv6 trouble', () => {
  const { LocaleManager } = loadPresenter();
  for (const locale of LOCALES) {
    const text = LocaleManager.getBundle(locale).homeVpnSystemError;
    assert(text.includes('2200003'), `${locale}: ${text}`);
    assert.doesNotMatch(text, /IPv6|残留|殘留|leftover|residue|another VPN|其他 VPN/i, `${locale}: ${text}`);
    assert(text.length <= (locale === 'en' ? 240 : 100));
  }
});

test('home feedback: 2203002 and 2200003 get their plain text and one retry action in every language', () => {
  const { LocaleManager, HomeRuntimePresenter } = loadPresenter();
  for (const locale of LOCALES) {
    const bundle = LocaleManager.getBundle(locale);
    for (const [code, key] of [['VPN_2203002', 'homeVpnAlreadyActive'], ['2203002', 'homeVpnAlreadyActive'],
      ['VPN_2200003', 'homeVpnSystemError']]) {
      const directive = HomeRuntimePresenter.feedback(
        feedbackInput('FAILED', code, 'VPN exist already, please execute destroy first'), () => bundle);
      assert.equal(directive.kind, 'set');
      assert.equal(directive.message, bundle[key], `${locale} ${code}`);
      assert.equal(directive.isError, true);
      assert.equal(directive.actionKind, 'retry_connect');
      assert.equal(directive.actionLabel, bundle.homeRetryConnectAction);
      assert.equal(directive.secondaryActionKind, '', 'no second action, nothing on the page beyond the message');
    }
  }
});

test('home feedback: other codes and states keep their earlier behaviour', () => {
  const { LocaleManager, HomeRuntimePresenter } = loadPresenter();
  const bundle = () => LocaleManager.getBundle('zh-Hans');
  let directive = HomeRuntimePresenter.feedback(feedbackInput('FAILED', 'VPN_2200002', 'Cannot connect'), bundle);
  assert.equal(directive.message, 'Cannot connect');
  assert.equal(directive.actionLabel, '重新连接');
  directive = HomeRuntimePresenter.feedback(feedbackInput('FAILED', 'ERR_RECOVERY_TERMINAL_L4', 'x'), bundle);
  assert.equal(directive.message, bundle().homeRecoveryExhausted);
  directive = HomeRuntimePresenter.feedback(feedbackInput('ACTION_REQUIRED', 'VPN_2203002', 'needs action'), bundle);
  assert.equal(directive.message, 'needs action');
  directive = HomeRuntimePresenter.feedback(feedbackInput('CONNECTED', 'VPN_2203002', ''), bundle);
  assert.equal(directive.kind, 'keep');
  for (const code of ['VPN_22030021', 'X2203002', 'VPN_2203002_EXTRA', 'ERR_2203002', '', 'VPN_2200001']) {
    assert.equal(HomeRuntimePresenter.systemVpnErrorCode(code), 0, code);
  }
  assert.equal(HomeRuntimePresenter.systemVpnErrorCode(' VPN_2203002 '), 2203002);
});

// ---------------------------------------------------------------- what the extension records and does

test('extension: the 2203002 note names both possibilities; only its own rejected destroy() counts as evidence', () => {
  const Ext = loadExtension({});
  const ext = new Ext();
  const plain = ext.explainVpnError(2203002);
  assert.match(plain, /^2203002: /);
  for (const part of ['earlier LinkFlow session not yet released', 'another VPN app', 'No existing VPN was closed']) {
    assert(plain.includes(part), plain);
  }
  assert.doesNotMatch(plain, /Another VPN already exists|disconnect existing VPN first/);
  const evidence = ext.explainVpnError(2203002, false, true);
  assert(evidence.includes('not confirmed by the system') && evidence.includes('another VPN app'), evidence);
  const internal = ext.explainVpnError(2200003);
  assert.match(internal, /^2200003: /);
  assert.doesNotMatch(internal, /INTERNET|permission|IPv6|leftover/i);
  assert(internal.includes('does not show the cause'), internal);

  const earlier = {};
  const healthy = {};
  const pending = {};
  ext.destroyClaims = new Map([
    [earlier, { settled: true, outcome: { ok: false } }],
    [healthy, { settled: true, outcome: { ok: true } }],
    [pending, { settled: false, outcome: null }]
  ]);
  assert.equal(ext.hadUnconfirmedOwnRelease(healthy), true);
  assert.equal(ext.hadUnconfirmedOwnRelease(earlier), false, 'the handle being cleaned up is not its own evidence');
  ext.destroyClaims = undefined;
  assert.equal(ext.hadUnconfirmedOwnRelease(earlier), false);
});

test('extension: IPv6 is judged unsupported only on explicit IPv6 evidence, never from 2200003 or 2203002', () => {
  const ext = new (loadExtension({}))();
  assert.equal(ext.isConfirmedIpv6UnsupportedError(2200003, 'IPv6 not supported', true), false);
  assert.equal(ext.isConfirmedIpv6UnsupportedError(2203002, 'IPv6 not supported', true), false);
  assert.equal(ext.isConfirmedIpv6UnsupportedError(2200001, 'IPv6 not supported', false), false);
  assert.equal(ext.isConfirmedIpv6UnsupportedError(2200001, 'IPv6 is not supported by this device', true), true);
});

test('extension: a create() conflict destroys only its own new handle, reports FAILED and never a connection', async () => {
  const h = createConflict();
  await h.run();
  assert.deepEqual(h.calls, { create: 1, destroy: 1, protect: 1 });
  const snap = h.saved.at(-1);
  assert.equal(snap.lifecycleState, 'ERROR');
  assert.equal(snap.connectionStateMirror, 'FAILED');
  assert.equal(snap.tunFd, -1);
  assert.equal(snap.coreRunning, false);
  assert.equal(snap.dataPlaneAttached, false);
  assert.equal(snap.destroyResult, 'SUCCEEDED');
  assert.equal(snap.lastErrorCode, 2203002);
  assert.equal(snap.note, h.ext.explainVpnError(2203002));
  assert.equal(h.published.at(-1).code, 9);
  assert.equal(h.published.at(-1).note, snap.note);
  assert.equal(h.ext.currentTunFd, -1);
  assert.equal(h.ext.vpnConnection, null);
  assert.equal(h.ext.coreRunning, false);
  assert(h.saved.every((s) => s.connectionStateMirror !== 'CONNECTED' && s.lifecycleState !== 'ACTIVE'));
  assert(!JSON.stringify([h.saved, h.published, h.events]).includes('Another VPN already exists'));
});

test('extension: after an earlier rejected destroy() in this process, the 2203002 note says so, still closing nothing else', async () => {
  const h = createConflict({ priorRejected: true });
  await h.run();
  assert.equal(h.calls.destroy, 1);
  const snap = h.saved.at(-1);
  assert.equal(snap.connectionStateMirror, 'FAILED');
  assert(snap.note.includes('not confirmed by the system'), snap.note);
});

test('extension: 2200003 with dual stack requested stays a plain failure: no IPv6 verdict, no silent retry', async () => {
  const h = createConflict({ code: 2200003, message: 'IPv6 address family not supported', acceptIpv6: true });
  await h.run();
  assert.deepEqual(h.calls, { create: 1, destroy: 1, protect: 1 });
  const snap = h.saved.at(-1);
  assert.equal(snap.connectionStateMirror, 'FAILED');
  assert.equal(snap.coreErrorCode, undefined);
  assert.equal(snap.ipv6CoverageState, 'unknown');
  assert.doesNotMatch(snap.note, /IPv6/);
});

test('extension: explicit IPv6 refusal fails the connection; it is never retried as IPv4 or widened', async () => {
  const h = createConflict({ code: 2200001, message: 'IPv6 is not supported by this device', acceptIpv6: true });
  await h.run();
  assert.equal(h.calls.create, 1);
  const snap = h.saved.at(-1);
  assert.equal(snap.connectionStateMirror, 'FAILED');
  assert.equal(snap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
  assert.equal(snap.ipv6CoverageState, 'unsupported_by_device');
});

test('extension: the TUN descriptor is never stat-ed, read or written to probe liveness', () => {
  const src = ets('vpn/LinkFlowVpnExtensionAbility');
  assert.doesNotMatch(src, /\b(?:read|write|fstat|stat|lstat)(?:Sync)?\(\s*(?:this\.)?(?:currentTunFd|tunFd)\b/);
});

// ---------------------------------------------------------------- boundaries that must not move

test('IPv4-only mode says IPv6 is not covered; an unsupported dual stack means no connection, in every language', () => {
  const { LocaleManager } = loadPresenter();
  const expected = {
    'zh-Hans': { only: '只接管 IPv4', bypass: '绕过', none: '连接没有建立' },
    'zh-Hant': { only: '只接管 IPv4', bypass: '繞過', none: '連線沒有建立' },
    en: { only: 'Only IPv4', bypass: 'bypass', none: 'no connection was made' }
  };
  for (const locale of LOCALES) {
    const bundle = LocaleManager.getBundle(locale);
    const want = expected[locale];
    assert(bundle.ipv6StateOffNote.includes(want.only) && bundle.ipv6StateOffNote.includes(want.bypass), locale);
    assert(bundle.ipv6StateUnsupported.includes(want.none), locale);
  }
});

test('owner-UID guard stays off by default, never binds and its notes match API 23 and shared UIDs', () => {
  const scope = createContext({});
  const Guard = runInContext(wrap(strip(ets('core/OwnerUidDiagnosticGuard')), 'OwnerUidDiagnosticGuard'), scope,
    { filename: 'OwnerUidDiagnosticGuard.ets' });
  const guard = new Guard();
  assert.equal(guard.isEnabled(), false);
  assert.equal(guard.canQueryNow('tcp', 1).reason, 'disabled');
  assert.equal(guard.recordOutcome({ protocol: 'tcp', uid: 10001, timedOut: false, hasError: false }), 'skipped');
  const on = new Guard({ enabled: true });
  assert.equal(on.canQueryNow('udp', 1).reason, 'udp_weak');
  assert.equal(on.recordOutcome({ protocol: 'tcp', uid: 10001, timedOut: false, hasError: false }), 'unknown',
    'no known host UID: never a match');
  const snap = guard.getAnonymousSnapshot();
  assert.equal(snap.autoBindAllowed, false);
  assert.equal(snap.uidIsNotBundleName, true);
  assert.equal(snap.requiresPermission, 'ohos.permission.GET_NETWORK_INFO');
  const header = ets('core/OwnerUidDiagnosticGuard').split('export interface')[0];
  for (const part of ['API 23', 'UDP', 'container', 'shared', 'installed-app list', 'No new permission']) {
    assert(header.includes(part), part);
  }
  assert(!header.includes('pending\n * local DevEco Studio 26 SDK confirmation'));
});

test('no owner-UID lookup, and no permission but those of the network and of 「后台保活」', () => {
  for (const file of walkEts(etsRoot)) {
    assert.doesNotMatch(readFileSync(file, 'utf8'), /getConnectOwnerUid\s*\(/, file);
  }
  const moduleJson = readFileSync(join(root, 'app/entry/src/main/module.json5'), 'utf8');
  const permissions = [...moduleJson.matchAll(/"name":\s*"(ohos\.permission\.[^"]+)"/g)].map((m) => m[1]).sort();
  // The user has decided for the long-running task on 2026-12-24 (background_keep.test.mjs).
  assert.deepEqual(permissions, ['ohos.permission.GET_NETWORK_INFO', 'ohos.permission.INTERNET',
    'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.KEEP_BACKGROUND_RUNNING_SYSTEM']);
  assert.doesNotMatch(moduleJson, /audioPlayback|audioRecording|location|bluetoothInteraction|voip|multiDeviceConnection/, 'only what is true');
});
