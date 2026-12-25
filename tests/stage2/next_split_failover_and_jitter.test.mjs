// Daytime focus (smart split, keepalive, power), independent synthetic regressions:
// A. A backup switch under smart split keeps the running scope and the designated (per-service) nodes:
//    the three explicitly chosen apps, routing policy, services, domain exceptions, DNS, MTU and IPv6 of
//    the running session, never a pending draft and never the whole device. Real Index failover methods
//    (idle path after same-node recovery gave up, and the connected path), real NodeFailoverPolicy.
// B. A flapping network does not stack reconnects or start speed tests: real ConnectionController,
//    ReconnectPolicy and network coalescer, real extension recovery, driven only by network callbacks.
// Synthetic data only; no device, no network, fake clock.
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

let tmpDir = '';
let ProbeModels;
let FailoverMod;
let LocaleMod;
let SwitchHarnessMod;
let PageHarnessMod;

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

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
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

function compileClass(src, className, prefixes) {
  const methods = prefixes.map((p) => extractBalancedMethod(src, p)).join('\n\n');
  return stripTypeScriptTypes(`export class ${className} {\n${methods}\n}`, { mode: 'transform' });
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-next-split-jitter-'));
  const done = new Set();
  for (const rel of [
    'common/ProbeModels.ets',
    'core/ProfileSwitchCoordinator.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/LocaleManager.ets',
    'core/NodeFailoverPolicy.ets'
  ]) {
    transpileClosure(rel, tmpDir, done);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  ProbeModels = await load('common/ProbeModels.mjs');
  FailoverMod = await load('core/NodeFailoverPolicy.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
  const index = readEts('pages/Index.ets');
  const switchJs = compileClass(index, 'SplitFailoverHarness', [
    'private captureFailoverBlueprintIfVerified(',
    'private handleToggleActiveClashGroup(',
    'private async runAutomaticFailover(',
    'private async startFailoverTargetFromIdle(',
    'private verifyFailoverPreservedBlueprint(',
    'private async switchProfileWithRollback(',
    'private async cleanupUnfinishedSwitchAttempt(',
    'private isFailoverSwitchCancelled(',
    'private isConnectionStateBusyForProfileMutation(',
    'private hasActiveClashRoutingGroup(',
    'private getActiveClashRoutingGroupRecord(',
    'private getActiveClashRoutingGroupName('
  ]);
  const switchPath = path.join(tmpDir, 'split_failover_harness.mjs');
  fs.writeFileSync(switchPath, `import { ConnectionState, SplitTunnelMode } from './common/ProbeModels.mjs';
import { ProfileSwitchCoordinator } from './core/ProfileSwitchCoordinator.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
const FAILOVER_MAX_CANDIDATES = 8;
${switchJs}`, 'utf8');
  SwitchHarnessMod = await import(pathToFileURL(switchPath).href);
  const pageJs = compileClass(index, 'JitterPageHarness', [
    'private syncBackgroundQuickSurfaceFromController(',
    'private evaluateNodeFailover(',
    'private evaluateNodeFailoverInBackground(',
    'private decideNodeFailover('
  ]);
  const pagePath = path.join(tmpDir, 'jitter_page_harness.mjs');
  fs.writeFileSync(pagePath, `import { ConnectionState } from './common/ProbeModels.mjs';\n${pageJs}`, 'utf8');
  PageHarnessMod = await import(pathToFileURL(pagePath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

// ---------------------------------------------------------------------------------------------------
// A. Backup switch under smart split
// ---------------------------------------------------------------------------------------------------

// The three apps the user chose explicitly (labels as the user sees them; bundle names are synthetic
// except the browser). The running scope must reach the backup exactly like this.
const THREE_APPS = ['com.huawei.hmos.browser', 'com.example.synthetic.travel', 'com.example.synthetic.bridge'];

function wireFailover({ state = 'FAILED', target = 'node_b', receiptFingerprint = 'fp_active_x', dedicatedAvailable = true } = {}) {
  const S = ProbeModels.ConnectionState;
  const activeX = {
    mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
    allowedApplications: THREE_APPS.slice(),
    blockedApplications: [],
    routingPolicy: 'overseas_proxy',
    enabledServiceIds: ['google_translate'],
    userDirectDomains: ['direct-x.example'],
    userProxyDomains: ['active-x.example'],
    userDirectExactDomains: [],
    userProxyExactDomains: [],
    serviceNodeBindings: [{ serviceId: 'google_translate', profileId: 'node_x', outboundTag: 'out-svc-x', dnsServerTag: 'dns-svc-x' }],
    valid: true,
    requiresScopeConfirmation: false,
    scopeExpansionConfirmed: true,
    candidateScopeFingerprint: 'fp_active_x',
    summaryText: '华为浏览器、出境易、卓易通'
  };
  // A pending, not yet applied draft that would widen the scope and move the service to another node.
  const draftY = {
    ...activeX,
    allowedApplications: THREE_APPS.concat(['com.example.synthetic.extra']),
    userProxyDomains: ['draft-y.example'],
    serviceNodeBindings: [{ serviceId: 'google_translate', profileId: 'node_y', outboundTag: 'out-svc-y', dnsServerTag: 'dns-svc-y' }],
    requiresScopeConfirmation: true,
    candidateScopeFingerprint: 'fp_draft_y',
    summaryText: 'Draft Y'
  };
  const activeDns = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };
  let now = 1_800_000_000_000;
  let liveState = S[state];
  let gen = 40;
  let selectedId = 'node_a';
  const started = [];
  const homeMsgs = [];
  const names = { node_a: 'Node A', node_b: 'Node B', node_x: 'Node X', node_y: 'Node Y' };
  const policy = new FailoverMod.NodeFailoverPolicy(() => true);
  policy.updateSettings({ enabled: true, candidateProfileIds: [target], pinned: false });
  policy.onUserStarted(now - 60_000);

  const idx = new SwitchHarnessMod.SplitFailoverHarness();
  Object.assign(idx, {
    connState: liveState,
    isBusy: false,
    isStoppingBusy: false,
    isSwitchingProfile: false,
    isDeletingBusy: false,
    activeSwitchExec: null,
    switchExecSeq: 0,
    clashGroupsDoc: { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] },
    failoverSettings: { enabled: true, pinned: false, candidateProfileIds: [target] },
    settingsSnap: { mtu: 1320, lowPowerModeEnabled: false, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true, ipv6DualStackEnabled: true },
    serviceGroupsDoc: { packVersion: 'v1', groups: [] },
    rulePackManager: { getStatus: () => ({ activeVersion: 'v1' }) },
    appliedSplitSnapshot: { tag: 'active_x' },
    appliedSplitResolution: activeX,
    activePrimaryProfileId: 'node_a',
    activeRulePackContext: null,
    activeServiceGroupsDoc: null,
    lastFailoverBlueprint: {
      receiptVerified: true,
      appliedScopeFingerprint: 'fp_active_x',
      splitResolution: activeX,
      appliedSplitSnapshot: { tag: 'active_x' },
      dnsPolicy: activeDns,
      mtu: 1400,
      acceptIpv6: false,
      rulePackVersion: 'v1',
      serviceGroupsVersion: 'v1',
      dedicatedProfileIds: ['node_x']
    },
    nodeFailoverPolicy: policy
  });
  idx.probeService = { getSelfBundleName: () => 'com.linkflow.self' };
  idx.splitStore = {
    resolveEffectiveSplitConfig: () => draftY,
    captureEditableSnapshot: () => ({ tag: 'draft_y' })
  };
  idx.profileStore = {
    getSelectedProfileId: () => selectedId,
    selectProfile: (id) => { selectedId = id; return true; },
    getProfileMeta: (id) => (names[id] ? { profileId: id, name: names[id], sourceId: 'src' } : null),
    resolveProfileForConnect: (id) => ({
      ok: true,
      meta: null,
      profile: { profileId: id, label: names[id] ?? id, protocol: 'vless', server: '203.0.113.10', serverPort: 443 },
      errorCode: '',
      errorMessage: ''
    })
  };
  idx.controller = {
    bumpConfigRevision: () => {},
    getStateSnapshot: () => ({ state: liveState, generation: gen, errorCode: liveState === S.FAILED ? 'ERR_RECOVERY_TERMINAL_L4' : '', errorMessage: '' }),
    getActiveScopeReceipt: () => ({
      active: true,
      appliedScopeFingerprint: receiptFingerprint,
      appliedSplitMode: activeX.mode,
      appliedRoutingPolicy: activeX.routingPolicy
    }),
    getActiveSessionDnsPolicy: () => activeDns,
    getActiveSessionMtu: () => 1400,
    stopForControlledSwitch: async () => {
      liveState = S.DISCONNECTED;
      return { state: liveState, generation: gen, errorCode: '', errorMessage: '' };
    },
    awaitSessionSettlement: async () => ({ state: liveState, generation: gen, errorCode: '', errorMessage: '' }),
    startFormalClientSession: async (profile, splitRes, dnsPolicy, mtu, _lowPower, _autoReconnect, _bg, extraEntries, acceptIpv6) => {
      gen += 1;
      liveState = S.CONNECTED;
      started.push({ profileId: profile.profileId, splitRes, dnsPolicy, mtu, extraEntries, acceptIpv6 });
      return { state: liveState, generation: gen, errorCode: '', errorMessage: '' };
    },
    stopSessionIfGenerationMatches: async () => {
      liveState = S.DISCONNECTED;
      return { state: liveState, generation: gen };
    },
    stopSession: async () => {
      liveState = S.DISCONNECTED;
      return { state: liveState, generation: gen };
    }
  };
  // Designated (per-service) nodes for a primary: every binding except the primary itself, the way the
  // blueprint check expects them; fails when the designated node no longer exists.
  idx.resolveExtraOutboundsForSplit = (splitRes, primaryId) => {
    const bindings = splitRes.serviceNodeBindings || [];
    if (!dedicatedAvailable && bindings.some((b) => b.profileId === 'node_x' && primaryId !== 'node_x')) {
      return { ok: false, entries: [], missingProfileIds: ['node_x'], errorCode: 'ERR_DEDICATED_PROFILE_MISSING', errorMessage: 'synthetic: designated node missing' };
    }
    return {
      ok: true,
      entries: bindings
        .filter((b) => b.profileId !== primaryId)
        .map((b) => ({ profileId: b.profileId, outboundTag: b.outboundTag, dnsServerTag: b.dnsServerTag, profile: { profileId: b.profileId } })),
      missingProfileIds: [],
      errorCode: '',
      errorMessage: ''
    };
  };
  idx.buildCurrentRulePackContext = () => ({ packVersion: 'v1', source: 'bundled', verifiedSha256: true });
  idx.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
  idx.profileNameOf = (id) => names[id] ?? '';
  idx.setHomeFeedback = (msg, isErr) => homeMsgs.push({ msg, isErr });
  for (const noop of ['refreshProfilesView', 'refreshNodeFailoverLists', 'refreshNodeFailoverView', 'syncRuntimeAndRefreshUi', 'updateQuickSurfaceStatusText']) {
    idx[noop] = () => {};
  }
  return { idx, started, homeMsgs, policy, activeX, activeDns, getSelectedId: () => selectedId, now: () => now };
}

function assertRunningScope(c, s, label) {
  assert.equal(s.splitRes.mode, ProbeModels.SplitTunnelMode.ALLOW_LIST, `${label}: still an explicit app list, never the whole device`);
  assert.deepEqual(s.splitRes.allowedApplications, THREE_APPS, `${label}: exactly the three chosen apps`);
  assert.equal(s.splitRes.routingPolicy, 'overseas_proxy', label);
  assert.deepEqual(s.splitRes.enabledServiceIds, ['google_translate'], label);
  assert.deepEqual(s.splitRes.userProxyDomains, ['active-x.example'], `${label}: running domain exceptions, not the draft`);
  assert.deepEqual(s.splitRes.userDirectDomains, ['direct-x.example'], label);
  assert.equal(s.splitRes.candidateScopeFingerprint, 'fp_active_x', label);
  assert.deepEqual(s.splitRes.serviceNodeBindings.map((b) => `${b.serviceId}->${b.profileId}`), ['google_translate->node_x'], `${label}: the designated node stays`);
  assert.equal(s.dnsPolicy.remoteDnsServer, c.activeDns.remoteDnsServer, `${label}: running DNS`);
  assert.equal(s.mtu, 1400, `${label}: running MTU, not the 1320 in settings`);
  assert.equal(s.acceptIpv6, false, `${label}: running IPv6 choice, not the pending one`);
}

describe('A. Backup switch under smart split keeps the running scope and the designated nodes', () => {
  test('after same-node recovery gave up (idle path): the backup comes up with scope X, DNS, MTU, IPv6 and designated node X', async () => {
    const c = wireFailover({ state: 'FAILED' });
    await c.idx.runAutomaticFailover('node_b', 'SWITCH_RECOVERY_EXHAUSTED');
    assert.equal(c.started.length, 1);
    const s = c.started[0];
    assert.equal(s.profileId, 'node_b');
    assertRunningScope(c, s, 'idle');
    assert.deepEqual(s.extraEntries.map((e) => e.profileId), ['node_x'], 'the service keeps its designated node beside the new primary');
    assert.equal(c.getSelectedId(), 'node_b');
    assert.equal(c.idx.appliedSplitResolution, c.activeX, 'the applied scope stays the running one; the draft stays pending');
    assert.equal(c.idx.activePrimaryProfileId, 'node_b');
    assert.equal(c.policy.getStatus(c.now()).lastSwitch.ok, true);
  });

  test('connected path (repeated failures): same running scope through the stop-and-reconnect switch', async () => {
    const c = wireFailover({ state: 'CONNECTED' });
    await c.idx.runAutomaticFailover('node_b', 'SWITCH_REPEATED_FAILURES');
    assert.equal(c.started.length, 1);
    assertRunningScope(c, c.started[0], 'connected');
    assert.deepEqual(c.started[0].extraEntries.map((e) => e.profileId), ['node_x']);
    assert.equal(c.getSelectedId(), 'node_b');
  });

  test('when the backup is the designated node itself, it becomes the primary and is not added twice', async () => {
    const c = wireFailover({ state: 'FAILED', target: 'node_x' });
    await c.idx.runAutomaticFailover('node_x', 'SWITCH_RECOVERY_EXHAUSTED');
    assert.equal(c.started.length, 1);
    assert.equal(c.started[0].profileId, 'node_x');
    assertRunningScope(c, c.started[0], 'designated as backup');
    assert.deepEqual(c.started[0].extraEntries, [], 'no second outbound for the same node');
  });

  test('scope changed under the session, or the designated node is gone: no switch, nothing widened, the user is told', async () => {
    for (const [label, opts] of [
      ['running scope no longer matches', { state: 'CONNECTED', receiptFingerprint: 'fp_changed' }],
      ['designated node missing', { state: 'FAILED', dedicatedAvailable: false }]
    ]) {
      const c = wireFailover(opts);
      await c.idx.runAutomaticFailover('node_b', 'SWITCH_RECOVERY_EXHAUSTED');
      assert.equal(c.started.length, 0, `${label}: nothing is started`);
      assert.equal(c.getSelectedId(), 'node_a', `${label}: the selection is unchanged`);
      assert.equal(c.policy.getStatus(c.now()).autoStopped, true, `${label}: automatic switching pauses for review`);
      assert.ok(c.homeMsgs.some((m) => m.isErr === true && m.msg.length > 0), `${label}: a clear message is shown`);
    }
  });
});

// ---------------------------------------------------------------------------------------------------
// B. Network jitter: no stacked reconnects, no speed tests (real controller and extension runtime)
// ---------------------------------------------------------------------------------------------------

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
      createDefaultUiControlState, createDefaultExtensionSnapshot })`, { filename: 'split-jitter-runtime.js' });

const noop = () => {};
const WIFI = 1;
const CELLULAR = 0;

function fixture() {
  let now = 1_700_000_000_000;
  let nextId = 0;
  let session = 1;
  const jobs = new Map();
  const files = new Map();
  const events = [];
  const creates = [];
  const net = { defaultId: 71, bearers: new Map([[71, [WIFI]], [72, [CELLULAR]]]) };
  const netHandlers = {};
  const vpnExtension = {
    stopVpnExtensionAbility: async () => { events.push('UI stop'); },
    startVpnExtensionAbility: async () => { events.push('UI start'); },
    createVpnConnection: () => ({
      protectProcessNet: async () => {},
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
    createNetConnection: () => ({ on: (name, cb) => { netHandlers[name] = cb; }, register: noop, unregister: noop }),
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
      notifyNetworkChange: () => ({ ok: true, errorCode: '', errorMessage: '' }),
      stopCore() { return { ok: true }; },
      startCore() { return { ok: true, running: true, sessionId: ++session, errorCode: '' }; },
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
    rearmExtensionStateSubscription(cb) { pushCb = cb; }
  });
  const bridge = svc.getBridge();
  svc.sessionGeneration = 7;
  const req = { generation: 7, requestId: 'test_7', privacyGrant: grant, enableSingBoxCore: true, isProbeSession: false, isDryRunOnly: false,
    splitMode: 'ALLOW_LIST', splitBundleNames: THREE_APPS.slice(), mtu: 1400, isDefaultRoute: true,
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
    pendingMetricsWaiters: [], inSyncedPushEvent: false, reattachVerificationPending: false, pendingAutoRecovery: null,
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
  ctrl.rearmExtensionCommonEvent();

  const policy = new FailoverMod.NodeFailoverPolicy(() => true);
  policy.updateSettings({ enabled: true, candidateProfileIds: ['node_b'], pinned: false });
  policy.onUserStarted(now);
  const page = new PageHarnessMod.JitterPageHarness();
  const switches = [];
  Object.assign(page, {
    uiVisible: false, withdrawing: false, isSwitchingProfile: false, isBusy: false, isStoppingBusy: false,
    isPhysicalOnline: true, connState: 'CONNECTED', isVerifyingConnection: false, connectedDurationMs: 0,
    appliedSplitSnapshot: { tag: 'running' }, appliedSplitResolution: { tag: 'running' }, activeRulePackContext: null,
    activeServiceGroupsDoc: null, activePrimaryProfileId: 'node_a', activeRunningClashGroupName: '',
    activeRunningClashGroupSummary: '', splitResolution: {}, scopeSyncStatus: {},
    failoverSettings: { enabled: true, candidateProfileIds: ['node_b'], pinned: false },
    settingsSnap: { allowBackgroundRun: true }, nodeFailoverPolicy: policy,
    profileStore: { getSelectedProfileId: () => 'node_a' }, lastFailoverBlueprint: { tag: 'running' },
    controller: ctrl,
    updateQuickSurfaceStatusText: noop, refreshNodeFailoverView: noop,
    cancelAnyInFlightSwitch: () => { policy.cancelPendingSwitch(); },
    runAutomaticFailover: async (targetProfileId, reasonCode) => {
      const token = policy.beginSwitch('node_a', targetProfileId, reasonCode, now);
      switches.push({ targetProfileId, reasonCode, token });
    }
  });
  let hookCalls = 0;
  const attachPage = () => {
    ctrl.onStatePushHook = () => {
      hookCalls += 1;
      page.syncBackgroundQuickSurfaceFromController(false, true);
    };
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
  const extNet = {
    available(netId, bearers) {
      net.defaultId = netId;
      net.bearers.set(netId, bearers);
      netHandlers.netAvailable({ netId });
    },
    unavailable() { netHandlers.netUnavailable(); }
  };
  return { app, ctrl, bridge, ext, recovery, page, policy, creates, switches, published, extNet, advance, attachPage,
    now: () => now, hookCalls: () => hookCalls };
}

// A saved group selection affects the next connection. The extension continues running its
// original plan until then. Exercise both directions with the controller's real plan accessors.
describe('Clash and single-node recovery stay with the running plan', () => {
  function session(group) {
    const {ctrl} = fixture();
    const c = wireFailover({state:'CONNECTED'});
    const idx = c.idx;
    ctrl.lastProfile = {profileId:'node_a'};
    ctrl.lastClashGroupPlan = group ? {leafOutbounds:[{profileId:'node_z'}]} : null;
    ctrl.sessionPlanGeneration = 40;
    idx.controller.getActiveSessionPlanGeneration = () => ctrl.getActiveSessionPlanGeneration();
    idx.controller.isActiveSessionClashGroup = () => ctrl.isActiveSessionClashGroup();
    idx.clashGroupStore = {
      setActiveRoutingGroupDetailed: (activeSourceId,activeGroupId) => ({
        ok:true, snapshot:{activeSourceId,activeGroupId,sources:[]}
      })
    };
    idx.cancelActiveFailoverSwitch = () => {};
    idx.cancelActiveSmartNodeSelection = () => {};
    idx.splitResolution = idx.appliedSplitResolution;
    const edit = enabled => {
      idx.handleToggleActiveClashGroup(enabled ? 'source' : '', enabled ? 'group' : '');
      idx.captureFailoverBlueprintIfVerified();
    };
    edit(group);
    return {...c,ctrl,edit};
  }

  test('saving single-node mode while a group runs cannot stop the tunnel or start a single backup', async () => {
    const {idx,edit,started,getSelectedId} = session(true);
    edit(false);
    assert.equal(idx.clashGroupsDoc.activeGroupId, '');
    let stops = 0;
    const stop = idx.controller.stopForControlledSwitch;
    idx.controller.stopForControlledSwitch = async () => { stops++; return stop(); };
    await idx.runAutomaticFailover('node_b','SWITCH_REPEATED_FAILURES');
    assert.deepEqual([stops,started.length,getSelectedId()],[0,0,'node_a']);
    assert.equal(idx.lastFailoverBlueprint.clashGroupActive,true);
  });

  test('terminal failure retains group ownership after live labels and runtime handles disappear', async () => {
    const {idx,edit,ctrl,started,getSelectedId} = session(true);
    edit(false);
    idx.activeRunningClashGroupName = '';
    ctrl.lastClashGroupPlan = null;
    idx.controller.getStateSnapshot = () => ({state:ProbeModels.ConnectionState.FAILED,errorCode:'ERR_RECOVERY_TERMINAL_L4'});
    assert.equal(idx.verifyFailoverPreservedBlueprint('node_b').errorCode,'ERR_FAILOVER_CLASH_GROUP_ACTIVE');
    await idx.runAutomaticFailover('node_b','SWITCH_RECOVERY_EXHAUSTED');
    assert.deepEqual([started.length,getSelectedId()],[0,'node_a']);
  });

  test('pending group pauses single-node switching without changing the live plan; cancelling re-enables it', async () => {
    const {idx,edit,started} = session(false);
    edit(true);
    assert.equal(idx.lastFailoverBlueprint.clashGroupActive,false);
    assert.equal(idx.verifyFailoverPreservedBlueprint('node_b').errorCode,'ERR_FAILOVER_CLASH_GROUP_ACTIVE');
    edit(false);
    await idx.runAutomaticFailover('node_b','SWITCH_REPEATED_FAILURES');
    assert.equal(started.length,1);
    assert.deepEqual(started[0].extraEntries.map(e=>e.profileId),['node_x']);
  });

  test('a live group overrides an older single-node snapshot, even before the next receipt', () => {
    const {idx,ctrl} = session(false);
    ctrl.lastClashGroupPlan = {leafOutbounds:[{profileId:'node_z'}]};
    assert.equal(idx.verifyFailoverPreservedBlueprint('node_b').errorCode,'ERR_FAILOVER_CLASH_GROUP_ACTIVE');
  });

  test('identical app lists cannot reuse a previous plan after reconnect, reattach or reset', () => {
    const {idx,ctrl} = session(false);
    assert.ok(idx.verifyFailoverPreservedBlueprint('node_b').ok);
    ctrl.sessionPlanGeneration++;
    assert.equal(idx.verifyFailoverPreservedBlueprint('node_b').errorCode,'ERR_FAILOVER_CONTEXT_UNVERIFIED');
    idx.captureFailoverBlueprintIfVerified();
    assert.ok(idx.verifyFailoverPreservedBlueprint('node_b').ok);
    ctrl.reattachVerificationPending = true;
    assert.equal(idx.verifyFailoverPreservedBlueprint('node_b').ok,false);
    ctrl.reattachVerificationPending = false;
    ctrl.clearRetainedSessionContext('synthetic_reset');
    idx.captureFailoverBlueprintIfVerified();
    assert.equal(ctrl.getActiveSessionPlanGeneration(),0);
    assert.equal(idx.lastFailoverBlueprint,null);
  });

  test('same-node rebuild retains the original plan generation, a new request replaces it', async () => {
    const {ctrl} = fixture();
    // Offline stops the real start path before any platform request.
    ctrl.reconnectPolicy.isNetworkAvailable = () => false;
    const start = (rebuild,plan) => ctrl.startStage2SessionInternal(
      {profileId:'node_a',label:'A'}, {}, ctrl.lastTunConfig, true,false,rebuild,true,false,undefined,
      '', '', [], [], false, rebuild, plan);
    const group = {leafOutbounds:[{profileId:'node_z'}]};
    await start(false,group);
    const first = ctrl.getActiveSessionPlanGeneration();
    assert.ok(first > 0);
    await start(true,group);
    assert.ok(ctrl.activeCtrlGeneration > first);
    assert.equal(ctrl.getActiveSessionPlanGeneration(),first);
    assert.equal(ctrl.isActiveSessionClashGroup(),true);
    await start(false,null);
    assert.ok(ctrl.getActiveSessionPlanGeneration() > first);
    assert.equal(ctrl.isActiveSessionClashGroup(),false);
  });

  test('route preview exposes only the running group identity after a draft edit, never on unverified reattach', () => {
    const {ctrl,edit} = session(true);
    ctrl.lastClashGroupPlan = {rootGroupId:'live',rootGroupName:'Travel',leafOutbounds:[{profileId:'member_b'}]};
    const identity = () => [ctrl.getActiveSessionClashGroupId(),ctrl.getActiveSessionClashGroupName()];
    edit(false);
    assert.deepEqual(identity(),['live','Travel']);
    ctrl.reattachVerificationPending = true;
    assert.deepEqual(identity(),['','']);
    ctrl.reattachVerificationPending = false;
    ctrl.clearRetainedSessionContext('synthetic_reset');
    assert.deepEqual(identity(),['','']);
  });

  test('the background stop receipt keeps only a matching rebuild, never a manual stop or another plan', () => {
    for (const [rebuilding,stopped,epoch,keep] of [
      [true,false,40,true], [false,false,40,false], [true,true,40,false], [true,false,42,false]
    ]) {
      const {page,ctrl} = fixture();
      ctrl.controlledRebuildStopActive = rebuilding;
      ctrl.manuallyStoppedOrRevoked = stopped;
      ctrl.sessionPlanGeneration = 40;
      ctrl.lastClashGroupPlan = {leafOutbounds:[{profileId:'node_z'}]};
      page.lastFailoverBlueprint = {planGeneration:epoch,clashGroupActive:true};
      ctrl.syncOrReadStateForUi = () => ({state:'DISCONNECTED',errorCode:''});
      page.syncBackgroundQuickSurfaceFromController(false,true);
      assert.equal(page.lastFailoverBlueprint !== null,keep);
      assert.equal(page.appliedSplitResolution !== null,keep);
      assert.equal(page.connectedDurationMs,0);
    }
  });

  test('a background terminal group failure stays paused after a late wake-up push, then clears on disconnect', () => {
    const {page,ctrl,switches} = fixture();
    page.lastFailoverBlueprint = {planGeneration:40,clashGroupActive:true};
    ctrl.syncOrReadStateForUi = () => ({state:'FAILED',errorCode:'ERR_RECOVERY_TERMINAL_L4'});
    page.syncBackgroundQuickSurfaceFromController(false,true);
    assert.equal(page.lastFailoverBlueprint.clashGroupActive,true);
    page.syncBackgroundQuickSurfaceFromController(true,false);
    assert.equal(switches.length,0);
    ctrl.syncOrReadStateForUi = () => ({state:'DISCONNECTED',errorCode:''});
    page.syncBackgroundQuickSurfaceFromController(false,true);
    assert.equal(page.lastFailoverBlueprint,null);
  });
});

describe('B. A flapping network does not stack reconnects or start speed tests', () => {
  test('extension gone: one UI relaunch per outage; flaps while it is queued or still starting are served by it', async () => {
    const f = fixture();
    // Only the controller's own relaunch requests are counted here (the heavy stop/start is a counter).
    const rebuilds = [];
    let op = Promise.withResolvers();
    f.ctrl.requestConfirmedRebuild = (src, reason) => {
      rebuilds.push({ src, reason });
      return op.promise;
    };
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    const extensionGone = () => {
      f.bridge.saveExtensionSnapshot({ ...f.bridge.loadExtensionSnapshot(), extensionAlive: false, tunFd: -1, coreRunning: false });
    };
    const flap = async (netId, bearer) => {
      f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
      await f.advance(300);
      f.ctrl.handleNetworkEvent('netAvailable', netId, [bearer]);
      await f.advance(300);
    };
    extensionGone();
    await flap(72, 'CELLULAR');
    assert.equal(rebuilds.length, 1, 'the first return relaunches the gone extension once');
    assert.equal(rebuilds[0].src, 'auto_recovery');
    for (let i = 0; i < 3; i++) {
      await flap(i % 2 === 0 ? 71 : 72, i % 2 === 0 ? 'WIFI' : 'CELLULAR');
    }
    assert.equal(rebuilds.length, 1, 'flaps while that relaunch is still queued are served by it');
    // The relaunch ran and started a session that is still coming up.
    op.resolve(f.ctrl.stateMachine.getSnapshot());
    await drain();
    const relaunchGen = f.ctrl.stateMachine.beginConnecting('relaunch_1', 'auto_recovery', f.now());
    for (let i = 0; i < 3; i++) {
      await flap(i % 2 === 0 ? 72 : 71, i % 2 === 0 ? 'CELLULAR' : 'WIFI');
    }
    assert.equal(rebuilds.length, 1, 'a start still coming up is not stopped and restarted on every flap');
    // It came up; the live extension owns recovery from here.
    assert.ok(f.ctrl.stateMachine.confirmConnected(relaunchGen, 12, true, true, 'relaunched', f.now()));
    f.ctrl.reconnectPolicy.onConnectedSucceeded();
    f.bridge.saveExtensionSnapshot({ ...f.bridge.loadExtensionSnapshot(), extensionAlive: true, tunFd: 12, coreRunning: true });
    for (let i = 0; i < 3; i++) {
      await flap(i % 2 === 0 ? 71 : 72, i % 2 === 0 ? 'WIFI' : 'CELLULAR');
    }
    assert.equal(rebuilds.length, 1, 'no UI relaunch while the extension is alive');
    // A new outage after that, with the extension gone again: one new relaunch (not suppressed).
    await f.advance(60_000);
    extensionGone();
    op = Promise.withResolvers();
    await flap(72, 'CELLULAR');
    assert.equal(rebuilds.length, 2, 'a later outage still gets its own relaunch');
  });

  test('healthy session, both sides flapping: no graded recovery, no rebuild, no relaunch, no switch; page updates only on real changes', async () => {
    const f = fixture();
    const rebuilds = [];
    f.ctrl.requestConfirmedRebuild = (_src, reason) => {
      rebuilds.push(reason);
      return Promise.resolve(f.ctrl.stateMachine.getSnapshot());
    };
    f.extNet.available(71, [WIFI]);
    f.ctrl.handleNetworkEvent('netAvailable', 71, ['WIFI']);
    await f.advance(0);
    f.attachPage();
    const hooksBefore = f.hookCalls();
    const pushesBefore = f.published.length;
    let realChanges = 0;
    for (let i = 0; i < 5; i++) {
      const [netId, extBearer, uiBearer] = i % 2 === 0 ? [72, CELLULAR, 'CELLULAR'] : [71, WIFI, 'WIFI'];
      f.extNet.unavailable();
      f.ctrl.handleNetworkEvent('netUnavailable', 0, []);
      await f.advance(400);
      f.extNet.available(netId, [extBearer]);
      f.ctrl.handleNetworkEvent('netAvailable', netId, [uiBearer]);
      // The same callback delivered twice, as often happens on a handoff.
      f.ctrl.handleNetworkEvent('netAvailable', netId, [uiBearer]);
      await f.advance(400);
      realChanges += 2;
    }
    await f.advance(60_000);
    const st = f.recovery.getStats();
    assert.deepEqual(
      [st.outboundResetCalls, st.coreRestartCalls, st.tunRebuildCalls, st.terminalFailureCalls],
      [0, 0, 0, 0],
      'healthy handoffs never spend recovery steps'
    );
    assert.equal(st.hasActiveFault, false);
    assert.equal(f.creates.length, 0, 'no tunnel rebuild');
    assert.equal(rebuilds.length, 0, 'the live extension owns recovery: no UI relaunch');
    assert.equal(f.switches.length, 0, 'no node switch');
    const pushes = f.published.length - pushesBefore;
    assert.ok(
      f.hookCalls() - hooksBefore <= realChanges + pushes,
      `page updates: at most one per real change (${realChanges}) plus the extension's own pushes (${pushes}); duplicates add none`
    );
  });

  test('network-driven and background paths never start a speed test, a port check or a pick', () => {
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const idxSrc = readEts('pages/Index.ets');
    const bodies = [
      ['handleNetworkEvent', extractBalancedMethod(ctrlSrc, 'private handleNetworkEvent(')],
      ['executeAutoRecovery', extractBalancedMethod(ctrlSrc, 'private executeAutoRecovery(')],
      ['syncBackgroundQuickSurfaceFromController', extractBalancedMethod(idxSrc, 'private syncBackgroundQuickSurfaceFromController(')],
      ['evaluateNodeFailover', extractBalancedMethod(idxSrc, 'private evaluateNodeFailover(')],
      ['evaluateNodeFailoverInBackground', extractBalancedMethod(idxSrc, 'private evaluateNodeFailoverInBackground(')],
      ['decideNodeFailover', extractBalancedMethod(idxSrc, 'private decideNodeFailover(')]
    ];
    const hookStart = idxSrc.indexOf('ctrl.setOnStatePushHook(() => {');
    assert.ok(hookStart > 0);
    bodies.push(['state push hook', idxSrc.slice(hookStart, idxSrc.indexOf('});', hookStart))]);
    for (const [name, body] of bodies) {
      for (const needle of [
        'runBatch(', 'runSingle(', 'runSmartSelection(', 'probeTcpEndpoint(',
        'handleStartSmartPick(', 'handleSmartPickFastestNode(', 'handleStartBatchLatencyTest(', 'handleCheckProfileLatency(',
        'setInterval('
      ]) {
        assert.ok(!body.includes(needle), `${name} must not call ${needle}`);
      }
    }
  });
});
