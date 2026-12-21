import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { assertLabel } from './localized_ui_assert.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const APP_ROOT = path.join(REPO_ROOT, 'app');
const ENTRY_MAIN = path.join(APP_ROOT, 'entry', 'src', 'main');
const ETS_ROOT = path.join(ENTRY_MAIN, 'ets');

let tmpDir = '';
let ProbeModelsMod;
let SplitScopeFingerprintMod;
let ActiveScopeReceiptTrackerMod;
let SplitTunnelStoreMod;
let FileStorageBackendMod;
let SecureCredentialVaultMod;
let ProfileImportParserMod;
let ProfileStoreMod;
let ProfileSwitchCoordinatorMod;
let ImportPreviewGuardMod;
let ConnectionDiagnosticsMod;
let HomeConnectionUiPolicyMod;
let TrafficHistoryStoreMod;
let ThemeTokensMod;

const SAMPLE_VLESS_1 =
  'vless://11111111-1111-4111-8111-111111111111@node1.example.invalid:443?encryption=none&security=reality&sni=www.example.com&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=01020304&flow=xtls-rprx-vision#SG-Node-1';
const SAMPLE_VLESS_2 =
  'vless://22222222-2222-4222-8222-222222222222@node2.example.invalid:443?encryption=none&security=reality&sni=www.example.org&fp=chrome&pbk=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB&sid=05060708&flow=xtls-rprx-vision#JP-Node-2';
const SAMPLE_VLESS_3 =
  'vless://33333333-3333-4333-8333-333333333333@node3.example.invalid:443?encryption=none&security=reality&sni=www.example.net&fp=chrome&pbk=CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC&sid=090a0b0c&flow=xtls-rprx-vision#US-Node-3';
const SAMPLE_VLESS_1_UPDATED =
  'vless://11111111-1111-4111-8111-111111111111@node1.example.invalid:443?encryption=none&security=reality&sni=www.example.com&fp=firefox&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=01020304&flow=xtls-rprx-vision#SG-Node-1-Renamed';

function transpileRelFile(relPath, outRoot) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const raw = fs.readFileSync(srcPath, 'utf8');
  let jsCode = stripTypeScriptTypes(raw, { mode: 'transform' });
  jsCode = jsCode.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_m, p1, spec, p3) => {
    if (spec.endsWith('.mjs') || spec.endsWith('.js')) {
      return `${p1}${spec}${p3}`;
    }
    return `${p1}${spec}.mjs${p3}`;
  });
  const outPath = path.join(outRoot, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, jsCode, 'utf8');
  return outPath;
}

class FailToggleStorage {
  constructor() {
    this.map = new Map();
    this.failWrite = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, content) {
    if (this.failWrite) {
      return false;
    }
    this.map.set(key, content);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
  }
}

class SelectiveFailVaultBackend {
  constructor() {
    this.store = new Map();
    this.failPutOnCall = -1;
    this.putCalls = 0;
  }
  isAvailable() {
    return true;
  }
  putSecret(alias, secretUtf8) {
    this.putCalls += 1;
    if (this.failPutOnCall > 0 && this.putCalls === this.failPutOnCall) {
      return { ok: false, errorCode: 'ERR_VAULT_INJECTED_FAIL', errorMessage: 'injected vault failure' };
    }
    this.store.set(alias, secretUtf8);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    if (!this.store.has(alias)) {
      return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    }
    return { ok: true, found: true, secretUtf8: this.store.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.store.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-review-fixes-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  const fpPath = transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const vaultPath = transpileRelFile('core/SecureCredentialVault.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const receiptPath = transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/AirportSubscriptionParser.ets', tmpDir);
  const parserPath = transpileRelFile('core/ProfileImportParser.ets', tmpDir);
  const profileStorePath = transpileRelFile('core/ProfileStore.ets', tmpDir);
  const switchPath = transpileRelFile('core/ProfileSwitchCoordinator.ets', tmpDir);
  const guardPath = transpileRelFile('core/ImportPreviewGuard.ets', tmpDir);
  const diagPath = transpileRelFile('core/ConnectionDiagnostics.ets', tmpDir);
  const homePolicyPath = transpileRelFile('core/HomeConnectionUiPolicy.ets', tmpDir);
  const trafficPath = transpileRelFile('core/TrafficHistoryStore.ets', tmpDir);
  const themePath = transpileRelFile('ui/ThemeTokens.ets', tmpDir);

  ProbeModelsMod = await import(pathToFileURL(probePath).href);
  SplitScopeFingerprintMod = await import(pathToFileURL(fpPath).href);
  ActiveScopeReceiptTrackerMod = await import(pathToFileURL(receiptPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  FileStorageBackendMod = await import(pathToFileURL(storagePath).href);
  SecureCredentialVaultMod = await import(pathToFileURL(vaultPath).href);
  ProfileImportParserMod = await import(pathToFileURL(parserPath).href);
  ProfileStoreMod = await import(pathToFileURL(profileStorePath).href);
  ProfileSwitchCoordinatorMod = await import(pathToFileURL(switchPath).href);
  ImportPreviewGuardMod = await import(pathToFileURL(guardPath).href);
  ConnectionDiagnosticsMod = await import(pathToFileURL(diagPath).href);
  HomeConnectionUiPolicyMod = await import(pathToFileURL(homePolicyPath).href);
  TrafficHistoryStoreMod = await import(pathToFileURL(trafficPath).href);
  ThemeTokensMod = await import(pathToFileURL(themePath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. SplitTunnel 6-Category Removal, Legacy Rule Preservation & canOpenLink(HTTPS) Honesty', () => {
  test('SplitTunnelTabView completely removes 6-category cards and whole-category toggles from primary & secondary pages', () => {
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');

    assert.equal(splitSrc.includes('ForEach(this.categories'), false, 'Must NOT render ForEach(this.categories)');
    assert.equal(splitSrc.includes('onToggleCategory'), false, 'Must NOT expose category Toggle callback');
    assert.equal(splitSrc.includes('catalogCategories'), false, 'Must NOT dump 12 category pills on primary screen');
    assert.equal(splitSrc.includes('batchOneApps'), false, 'Must NOT dump old multi-app wall on primary screen');
    assert.equal(indexSrc.includes('onToggleCategory'), false, 'Index.ets must NOT wire category toggle');
    assert.ok(splitSrc.includes('showAdvancedPage'), 'Advanced services/domains/rules must live in secondary subpage');
    assert.ok(splitSrc.includes('待核验'), 'Unverified app identities must honestly display 待核验');
  });

  test('Removing category UI preserves legacy stored bundles, services, domain exceptions, and confirmed scope boundaries', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore, SPLIT_TUNNEL_STORAGE_KEY } = SplitTunnelStoreMod;
    const { SplitScopeFingerprint } = SplitScopeFingerprintMod;

    const storage = new FailToggleStorage();
    const legacyBundles = ['com.huawei.hmos.browser', 'com.tencent.mm'];
    const legacyServices = ['openai_chatgpt', 'google_gemini'];
    const legacyProxyDomains = ['api.example-legacy.test'];
    const legacyDirectDomains = ['corp.cn-legacy.test'];
    const legacyScope = SplitScopeFingerprint.canonicalize(
      SplitTunnelMode.ALLOW_LIST,
      legacyBundles,
      [],
      'com.linkflow.harmonyos.probe',
      'overseas_proxy',
      legacyServices,
      legacyProxyDomains,
      legacyDirectDomains
    );
    const legacyFp = SplitScopeFingerprint.computeFingerprint(legacyScope);

    storage.writeTextAtomic(
      SPLIT_TUNNEL_STORAGE_KEY,
      JSON.stringify({
        schemaVersion: 3,
        mode: SplitTunnelMode.ALLOW_LIST,
        routingPolicy: 'overseas_proxy',
        selectedBundles: legacyBundles,
        enabledServiceIds: legacyServices,
        userDirectDomains: legacyDirectDomains,
        userProxyDomains: legacyProxyDomains,
        favoriteIds: [],
        presetBundleOverrides: [],
        manualApps: [],
        appExceptions: [],
        pendingAppNotes: [],
        scopeExpansionConfirmed: true,
        confirmedScopeFingerprint: legacyFp,
        confirmedScopeSnapshot: legacyScope,
        updatedAtMs: 1700000000000
      })
    );

    const store = new SplitTunnelStore(storage);
    const resolved = store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    assert.equal(resolved.valid, true, 'Legacy confirmed scope must remain valid without silent path change');
    assert.equal(resolved.requiresScopeConfirmation, false);
    assert.deepEqual(resolved.trustedApplications.slice().sort(), legacyBundles.slice().sort());
    assert.ok(resolved.enabledServiceIds.includes('openai_chatgpt'));
    assert.ok(resolved.enabledServiceIds.includes('google_gemini'));
    assert.deepEqual(resolved.userProxyDomains, legacyProxyDomains);
    assert.deepEqual(resolved.userDirectDomains, legacyDirectDomains);

    // Priority verification list focuses strictly on QQ / 微信 / WhatsApp (not 120-item dump)
    const priority = store.getPriorityVerificationApps();
    assert.equal(priority.length, 3);
    const ids = priority.map((x) => x.candidate.stableId);
    assert.deepEqual(ids, ['cand_001_qq', 'cand_002_weixin', 'cand_007_whatsapp']);
    assert.deepEqual(priority.map((x) => x.candidate.name), ['QQ', '微信', 'WhatsApp']);
  });

  test('HarmonyAppVisibilityService NEVER claims canOpenLink(HTTPS) proves specific Huawei Browser identity', () => {
    const visSrc = fs.readFileSync(path.join(ETS_ROOT, 'services', 'HarmonyAppVisibilityService.ets'), 'utf8');
    assert.equal(
      visSrc.includes('已通过系统 HTTPS 可达性核验'),
      false,
      'Must NOT claim canOpenLink(HTTPS) verified specific Huawei Browser'
    );
    assert.ok(
      visSrc.includes('canOpenLink("https://...") 仅能确认系统存在可打开网页的处理器，并不能证明具体浏览器身份'),
      'Must explicitly explain canOpenLink(HTTPS) limitation'
    );
    assert.ok(
      visSrc.includes('HTTPS 可达性不单独代表特定浏览器身份'),
      'Browser subtitle must disclose HTTPS reachability limitation'
    );
  });
});

describe('2. Active-vs-Draft Scope Receipt & Snapshot Revert', () => {
  test('ActiveScopeReceiptTracker strictly binds to same-session ACTIVE receipt and rejects stale/failed/mismatched callbacks', () => {
    const { ConnectionState, ExtensionLifecycleState, SplitTunnelMode, Stage1ProbePhase, createDefaultExtensionSnapshot, createIdleVpnSnapshot } = ProbeModelsMod;
    const { ActiveScopeReceiptTracker } = ActiveScopeReceiptTrackerMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const tracker = new ActiveScopeReceiptTracker();
    const storage = new FailToggleStorage();
    const splitStore = new SplitTunnelStore(storage);
    const initialRes = splitStore.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    const appliedSnapshot = splitStore.captureEditableSnapshot();

    const vpnActive = createIdleVpnSnapshot();
    vpnActive.generation = 10;
    vpnActive.requestId = 'client_10';
    vpnActive.phase = Stage1ProbePhase.TUN_PROBE_ACTIVE;
    vpnActive.dataPlaneAttached = true;
    vpnActive.tunFd = 42;
    vpnActive.extensionAlive = true;

    const extActive = createDefaultExtensionSnapshot();
    extActive.generation = 10;
    extActive.requestId = 'client_10';
    extActive.lifecycleState = ExtensionLifecycleState.ACTIVE;
    extActive.phase = Stage1ProbePhase.TUN_PROBE_ACTIVE;
    extActive.connectionStateMirror = ConnectionState.CONNECTED;
    extActive.extensionAlive = true;
    extActive.coreRunning = true;
    extActive.dataPlaneAttached = true;
    extActive.tunFd = 42;
    extActive.activeSplitMode = initialRes.mode;
    extActive.appliedTrustedApplications = initialRes.trustedApplications.slice();
    extActive.appliedSplitCount = 1;
    extActive.appliedScopeFingerprint = initialRes.candidateScopeFingerprint;
    extActive.appliedRoutingPolicy = initialRes.routingPolicy;
    extActive.appliedScopeSummary = initialRes.summaryText;

    // 1. Mismatched requestId callback must be rejected
    const badReqExt = { ...extActive, requestId: 'client_old_9' };
    tracker.reconcileFromRuntime(ConnectionState.CONNECTED, 10, 'client_10', badReqExt, vpnActive);
    assert.equal(tracker.getReceipt().active, false, 'Mismatched requestId must NOT mark draft active');

    // 2. Stale generation callback must be rejected
    const staleExt = { ...extActive, generation: 9 };
    tracker.reconcileFromRuntime(ConnectionState.CONNECTED, 10, 'client_10', staleExt, vpnActive);
    assert.equal(tracker.getReceipt().active, false, 'Stale generation must NOT mark draft active');

    // 3. Genuine same-session ACTIVE receipt is accepted
    tracker.reconcileFromRuntime(ConnectionState.CONNECTED, 10, 'client_10', extActive, vpnActive);
    assert.equal(tracker.getReceipt().active, true);
    assert.equal(tracker.getReceipt().appliedScopeFingerprint, initialRes.candidateScopeFingerprint);

    const syncedStatus = tracker.compareWithDraft(ConnectionState.CONNECTED, initialRes, true);
    assert.equal(syncedStatus.isSessionActive, true);
    assert.equal(syncedStatus.hasPendingChanges, false);

    // 4. Editing draft produces pending diff while active receipt stays unchanged!
    splitStore.setRoutingPolicy('designated_only', 'com.linkflow.harmonyos.probe');
    const editedRes = splitStore.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    const pendingStatus = tracker.compareWithDraft(ConnectionState.CONNECTED, editedRes, true);
    assert.equal(pendingStatus.hasPendingChanges, true);
    assert.equal(pendingStatus.activeFingerprint, initialRes.candidateScopeFingerprint);
    assert.notEqual(pendingStatus.draftFingerprint, pendingStatus.activeFingerprint);
    assert.equal(pendingStatus.canReconnectApply, true);
    assert.equal(pendingStatus.canRevertDraft, true);

    // 5. Reverting editable snapshot restores draft to active receipt cleanly
    splitStore.restoreEditableSnapshot(appliedSnapshot);
    const revertedRes = splitStore.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    const afterRevert = tracker.compareWithDraft(ConnectionState.CONNECTED, revertedRes, true);
    assert.equal(afterRevert.hasPendingChanges, false);

    // 6. AUTH_DENIED / ERROR callback clears active receipt and never marks edited draft active
    const authDeniedVpn = { ...vpnActive, phase: Stage1ProbePhase.AUTH_DENIED };
    tracker.reconcileFromRuntime(ConnectionState.ACTION_REQUIRED, 10, 'client_10', extActive, authDeniedVpn);
    assert.equal(tracker.getReceipt().active, false);
  });
});

describe('3. ProfileSwitchCoordinator Delayed Failure, Stop Failure & Rollback', () => {
  test('NEVER treats CONNECTING as success; rolls back to previous working profile on delayed failure/timeout', async () => {
    const { ConnectionState } = ProbeModelsMod;
    const { ProfileSwitchCoordinator } = ProfileSwitchCoordinatorMod;

    // A. Delayed connect failure (connectProfile returns CONNECTING, settlement returns FAILED)
    let selected = 'p1';
    let state = ConnectionState.CONNECTED;
    const calls = [];
    const delayedFail = await ProfileSwitchCoordinator.switchProfile('p2', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => { selected = id; return true; },
      disconnectCurrent: async () => { calls.push('stop'); state = ConnectionState.DISCONNECTED; return state; },
      connectProfile: async (id) => {
        calls.push(`start:${id}`);
        state = ConnectionState.CONNECTING;
        return { state, errorCode: '', errorMessage: '' };
      },
      awaitConnectSettlement: async (id) => {
        calls.push(`settle:${id}`);
        if (id === 'p2') {
          state = ConnectionState.FAILED;
          return { state, errorCode: 'ERR_HANDSHAKE_TIMEOUT', errorMessage: '目标节点握手超时' };
        }
        state = ConnectionState.CONNECTED;
        return { state, errorCode: '', errorMessage: '' };
      }
    });
    assert.equal(delayedFail.ok, false);
    assert.equal(delayedFail.rolledBack, true);
    assert.equal(delayedFail.activeProfileId, 'p1');
    assert.equal(delayedFail.finalState, ConnectionState.CONNECTED);
    assert.deepEqual(calls, ['stop', 'start:p2', 'settle:p2', 'start:p1', 'settle:p1']);

    // B. Stuck CONNECTING without settlement -> treated as timeout failure, stopped cleanly, rolled back to p1
    selected = 'p1';
    state = ConnectionState.CONNECTED;
    const timeoutCalls = [];
    const stuckConnecting = await ProfileSwitchCoordinator.switchProfile('p2', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => { selected = id; return true; },
      disconnectCurrent: async () => { timeoutCalls.push('stop'); state = ConnectionState.DISCONNECTED; return state; },
      connectProfile: async (id) => {
        timeoutCalls.push(`start:${id}`);
        if (id === 'p2') {
          state = ConnectionState.CONNECTING;
          return { state, errorCode: '', errorMessage: '' };
        }
        state = ConnectionState.CONNECTED;
        return { state, errorCode: '', errorMessage: '' };
      }
    });
    assert.equal(stuckConnecting.ok, false);
    assert.equal(stuckConnecting.errorCode, 'ERR_SWITCH_CONNECT_TIMEOUT');
    assert.equal(stuckConnecting.rolledBack, true);
    assert.equal(stuckConnecting.activeProfileId, 'p1');
    assert.deepEqual(timeoutCalls, ['stop', 'start:p2', 'stop', 'start:p1']);

    // C. Stop fails before switch -> aborts switch, preserves p1 without calling connectProfile!
    selected = 'p1';
    state = ConnectionState.CONNECTED;
    let connectCalled = false;
    const stopFail = await ProfileSwitchCoordinator.switchProfile('p2', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => { selected = id; return true; },
      disconnectCurrent: async () => { state = ConnectionState.FAILED; return state; },
      connectProfile: async () => { connectCalled = true; return { state: ConnectionState.CONNECTED, errorCode: '', errorMessage: '' }; }
    });
    assert.equal(stopFail.ok, false);
    assert.equal(stopFail.errorCode, 'ERR_STOP_BEFORE_SWITCH_FAILED');
    assert.equal(selected, 'p1');
    assert.equal(connectCalled, false);
  });
});

describe('4. Subscription Diff, Full Vault/Persist Rollback, Atomic Delete & Favorites/Latency', () => {
  test('commitSubscriptionImport restores ALL old credentials & URL on persist() or mid-batch vault failure, and delete preserves vault on persist() failure', () => {
    const { ProfileImportParser } = ProfileImportParserMod;
    const { ProfileStore } = ProfileStoreMod;
    const { SecureCredentialVault } = SecureCredentialVaultMod;

    const storage = new FailToggleStorage();
    const vaultBackend = new SelectiveFailVaultBackend();
    const vault = new SecureCredentialVault(vaultBackend);
    const store = new ProfileStore(storage, vault);

    const subUrl = 'https://sub.example.invalid/feed/v1';
    const initialParsed = ProfileImportParser.parseImportContent(`${SAMPLE_VLESS_1}\n${SAMPLE_VLESS_2}`, 'https_subscription');
    const initRes = store.commitSubscriptionImport('主力订阅', subUrl, true, initialParsed.candidates);
    assert.equal(initRes.ok, true);
    assert.equal(store.getProfileCount(), 2);

    const subs = store.listSubscriptions();
    assert.equal(subs.length, 1);
    const sourceId = subs[0].sourceId;
    const p1Before = store.listProfiles('', 'name').find((p) => p.name.includes('SG-Node-1'));
    const p2Before = store.listProfiles('', 'name').find((p) => p.name.includes('JP-Node-2'));
    assert.ok(p1Before && p2Before);
    const origSecret1 = store.resolveProfileForConnect(p1Before.profileId).profile.credential;
    const origSecret2 = store.resolveProfileForConnect(p2Before.profileId).profile.credential;
    const initialVaultSize = vaultBackend.store.size; // 2 profiles + 1 subscription URL = 3

    // 1. Compute refresh diff: node1 renamed/updated, node2 removed, node3 added
    const nextParsed = ProfileImportParser.parseImportContent(`${SAMPLE_VLESS_1_UPDATED}\n${SAMPLE_VLESS_3}`, 'https_subscription');
    const diff = store.computeSubscriptionRefreshDiff(sourceId, nextParsed.candidates);
    assert.equal(diff.addedCount, 1);
    assert.equal(diff.updatedCount, 1);
    assert.equal(diff.removedCount, 1);
    assert.ok(diff.addedNames.some((n) => n.includes('US-Node-3')));
    assert.ok(diff.removedNames.some((n) => n.includes('JP-Node-2')));

    // 2. Inject persist() failure during subscription refresh -> MUST restore overwritten secret1, keep secret2, delete new node3 secret, and keep original URL!
    storage.failWrite = true;
    const failedPersistRefresh = store.commitSubscriptionImport('主力订阅', 'https://sub.example.invalid/feed/v2', true, nextParsed.candidates, sourceId);
    storage.failWrite = false;
    assert.equal(failedPersistRefresh.ok, false);
    assert.equal(failedPersistRefresh.errorCode, 'ERR_METADATA_PERSIST');
    assert.equal(store.getProfileCount(), 2);
    assert.equal(vaultBackend.store.size, initialVaultSize, 'No orphan vault entries may remain after persist failure');
    assert.equal(store.getProfileMeta(p1Before.profileId).name, p1Before.name, 'Original profile metadata must remain intact');
    assert.equal(store.resolveProfileForConnect(p1Before.profileId).profile.credential, origSecret1, 'Overwritten secret1 MUST be restored on persist failure');
    assert.equal(store.resolveProfileForConnect(p2Before.profileId).profile.credential, origSecret2, 'Stale node2 secret MUST NOT be deleted before persist succeeds');
    assert.equal(store.loadSubscriptionUrlFromVault(sourceId), subUrl, 'Original subscription URL MUST be restored on failure');

    // 3. Inject mid-batch vault failure (fail on 3rd put: URL=1, node1=2, node3=3 fails) -> MUST restore node1 secret + URL!
    vaultBackend.putCalls = 0;
    vaultBackend.failPutOnCall = 3;
    const failedVaultRefresh = store.commitSubscriptionImport('主力订阅', 'https://sub.example.invalid/feed/v2', true, nextParsed.candidates, sourceId);
    vaultBackend.failPutOnCall = -1;
    assert.equal(failedVaultRefresh.ok, false);
    assert.equal(vaultBackend.store.size, initialVaultSize, 'No orphan vault entries may remain after mid-batch vault failure');
    assert.equal(store.resolveProfileForConnect(p1Before.profileId).profile.credential, origSecret1);
    assert.equal(store.resolveProfileForConnect(p2Before.profileId).profile.credential, origSecret2);
    assert.equal(store.loadSubscriptionUrlFromVault(sourceId), subUrl);

    // 4. Delete failure (persist() fails) MUST NOT delete vault credentials!
    storage.failWrite = true;
    assert.equal(store.deleteSubscriptionSource(sourceId), false);
    storage.failWrite = false;
    assert.equal(store.getProfileCount(), 2);
    assert.equal(vaultBackend.store.size, initialVaultSize);
    assert.equal(store.resolveProfileForConnect(p1Before.profileId).ok, true);
    assert.equal(store.resolveProfileForConnect(p2Before.profileId).ok, true);
    assert.equal(store.loadSubscriptionUrlFromVault(sourceId), subUrl);

    // 5. Favorites pin first, on-demand latency check & availableOnly filter, clearAllLatencyHistory
    assert.equal(store.toggleFavorite(p2Before.profileId), true);
    const listedFavFirst = store.listProfiles('', 'name', false);
    assert.equal(listedFavFirst[0].profileId, p2Before.profileId, 'Favorite node must be pinned first');

    store.recordLatencyCheckResult(p2Before.profileId, 88, 1700000100000);
    store.recordLatencyCheckResult(p1Before.profileId, -1, 1700000200000);
    const availOnly = store.listProfiles('', 'latency', true);
    assert.equal(availOnly.length, 1);
    assert.equal(availOnly[0].profileId, p2Before.profileId);
    assert.equal(availOnly[0].lastTcpLatencyMs, 88, 'Default TCP check must record lastTcpLatencyMs');
    assert.equal(availOnly[0].lastTcpReachable, true);
    assert.equal(availOnly[0].lastVerifiedLatencyMs, -1, 'Raw TCP probe MUST NOT clobber tunnel-verified lastVerifiedLatencyMs');
    assert.equal(store.getProfileMeta(p1Before.profileId).lastTcpLatencyMs, -1);
    assert.equal(store.getProfileMeta(p1Before.profileId).lastTcpReachable, false);
    assert.equal(store.getProfileMeta(p1Before.profileId).lastVerifiedLatencyMs, -1);

    // Explicit verified tunnel latency writes lastVerifiedLatencyMs without disturbing TCP fields
    store.recordVerifiedLatency(p2Before.profileId, 112);
    assert.equal(store.getProfileMeta(p2Before.profileId).lastVerifiedLatencyMs, 112);
    assert.equal(store.getProfileMeta(p2Before.profileId).lastTcpLatencyMs, 88);

    assert.equal(store.clearAllLatencyHistory(), true);
    assert.equal(store.listProfiles('', 'latency', true).length, 0);
    assert.equal(store.getProfileCount(), 2, 'Clearing latency history must retain all profiles');
  });
});

describe('5. A-Slow B-Fast Preview Race Guard & Privacy Defaults', () => {
  test('ImportPreviewGuard drops slow request A after fast request B, URL edit, mode switch, or cancel', () => {
    const { ImportPreviewGuard } = ImportPreviewGuardMod;
    const guard = new ImportPreviewGuard();

    // Scenario 1: Request A issued, user edits input and issues Request B, B returns first, then A arrives late
    const tokenA = guard.beginAsyncRequest();
    guard.onInputEdited();
    const tokenB = guard.beginAsyncRequest();

    assert.equal(guard.isResponseCurrent(tokenA), false, 'A must be invalidated immediately by edit + B');
    assert.equal(guard.isResponseCurrent(tokenB), true, 'B must be current');
    assert.equal(guard.tryAcceptResponse(tokenB), true, 'B response accepted');
    assert.equal(guard.tryAcceptResponse(tokenA), false, 'Late A response MUST be rejected (zero cross-source contamination)');

    // Scenario 2: Request C issued, user edits input BEFORE C finishes -> late C rejected
    const tokenC = guard.beginAsyncRequest();
    guard.onInputEdited();
    assert.equal(guard.tryAcceptResponse(tokenC), false);

    // Scenario 3: Request D issued, user cancels modal -> late D rejected
    const tokenD = guard.beginAsyncRequest();
    guard.onCancelledOrClosed();
    assert.equal(guard.tryAcceptResponse(tokenD), false);
    assert.equal(guard.hasInFlightRequest(), false);
  });

  test('ProfilesTabView & EntryAbility enforce default-off encrypted URL save, masked input, window privacy mode, and 2-step delete', () => {
    const profSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    const entrySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability', 'EntryAbility.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');

    assert.ok(profSrc.includes('saveSubUrlInVault: boolean = false'), 'HTTPS URL vault save MUST default to false');
    assert.ok(profSrc.includes('加密保存地址供更新（默认关闭）'), 'Must prominently surface opt-in toggle with default-off copy');
    assert.ok(profSrc.includes('maskSensitiveInput: boolean = true'), 'Sensitive pasted input must be masked by default');
    assert.ok(profSrc.includes('confirmDeleteSubId'), 'Subscription delete must require 2-step confirmation');
    assert.ok(profSrc.includes('sub.nodeCount'), 'Subscription delete confirmation must show affected node count');
    assert.ok(entrySrc.includes('setWindowPrivacyMode'), 'EntryAbility must expose setWindowPrivacyMode for task-switcher privacy');
    assert.ok(indexSrc.includes('ensureSessionStoppedBeforeDelete'), 'Index must stop & verify DISCONNECTED before deleting active/retrying nodes');
  });
});

describe('6. Home Single Authoritative Status, Cancelability & Midnight/Future TrafficStats', () => {
  test('ConnectionDiagnostics separates DISCONNECTING from ESTABLISHING and ACTION_REQUIRED/FAILED from CONFIRMED_STALLED', () => {
    const { ConnectionState } = ProbeModelsMod;
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;
    const { ClientFormatters } = ThemeTokensMod;

    const emptyTun = { rxBytes: 0, txBytes: 0, rxDeltaBytes: 0, txDeltaBytes: 0, errorCount: 0, dropCount: 0, observationState: 'IDLE_UNKNOWN' };
    const untestedE2e = { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false, detail: '' };

    const disc = ConnectionDiagnostics.evaluateHealth(ConnectionState.DISCONNECTING, false, -1, false, true, emptyTun, untestedE2e, 1000);
    assert.equal(disc.verificationStage, 'DISCONNECTING');
    assert.notEqual(disc.verificationStage, 'ESTABLISHING', 'DISCONNECTING must NEVER report ESTABLISHING');
    assert.ok(ClientFormatters.verificationStageLabel(disc.verificationStage).includes('断开'));

    const authReq = ConnectionDiagnostics.evaluateHealth(ConnectionState.ACTION_REQUIRED, false, -1, false, true, emptyTun, untestedE2e, 1000);
    assert.equal(authReq.verificationStage, 'ACTION_REQUIRED');
    assert.notEqual(authReq.verificationStage, 'CONFIRMED_STALLED', 'ACTION_REQUIRED / AUTH_DENIED must NEVER report CONFIRMED_STALLED (断流)');

    const failed = ConnectionDiagnostics.evaluateHealth(ConnectionState.FAILED, false, -1, false, true, emptyTun, untestedE2e, 1000);
    assert.equal(failed.verificationStage, 'FAILED');
    assert.notEqual(failed.verificationStage, 'CONFIRMED_STALLED');

    const readyUntested = ConnectionDiagnostics.evaluateHealth(ConnectionState.CONNECTED, true, 42, true, true, emptyTun, untestedE2e, 1000);
    assert.equal(readyUntested.verificationStage, 'CORE_READY');
    assert.notEqual(readyUntested.verificationStage, 'VERIFIED_USABLE', 'Unverified tunnel must NEVER claim VERIFIED_USABLE');
  });

  test('HomeConnectionUiPolicy keeps cancelable CONNECTING & RETRYING states clickable even while start is busy', () => {
    const { ConnectionState } = ProbeModelsMod;
    const { HomeConnectionUiPolicy } = HomeConnectionUiPolicyMod;

    const connBtn = HomeConnectionUiPolicy.resolvePrimaryButton(ConnectionState.CONNECTING, 1, true, true, false);
    assert.equal(connBtn.canTap, true, 'CONNECTING cancel button MUST be clickable');
    assert.equal(connBtn.action, 'disconnect');

    const retryBtn = HomeConnectionUiPolicy.resolvePrimaryButton(ConnectionState.RETRYING, 1, false, true, false);
    assert.equal(retryBtn.canTap, true, 'RETRYING stop button MUST be clickable');
    assert.equal(retryBtn.action, 'disconnect');

    const stoppingBtn = HomeConnectionUiPolicy.resolvePrimaryButton(ConnectionState.CONNECTING, 1, true, true, true);
    assert.equal(stoppingBtn.canTap, false, 'Disable duplicate taps only while stop is actively running');
    assert.equal(stoppingBtn.action, 'noop_busy');
  });

  test('TrafficHistoryStore leaves future time slots blank (isFuture=true) and accurately clips midnight-crossing sessions across both days', () => {
    const { TrafficHistoryStore } = TrafficHistoryStoreMod;
    const storage = new FailToggleStorage();
    const store = new TrafficHistoryStore(storage);

    // Day 1: 2026-12-17 23:15:00 local -> Day 2: 2026-12-18 01:45:00 local (total = 2h30m = 9,000,000 ms)
    const day1Start = new Date(2026, 11, 17, 23, 15, 0, 0).getTime();
    const day1TrafficTs = new Date(2026, 11, 17, 23, 30, 0, 0).getTime();
    const day2TrafficTs = new Date(2026, 11, 18, 1, 10, 0, 0).getTime();
    const day2End = new Date(2026, 11, 18, 1, 45, 0, 0).getTime();
    const nowOnDay2Morning = new Date(2026, 11, 18, 10, 30, 0, 0).getTime();

    store.startSession('SG-Node-1', day1Start);
    store.recordRealTrafficDelta(day1TrafficTs, 4000, 1000, 'SG-Node-1');
    store.recordRealTrafficDelta(day2TrafficTs, 6000, 2000, 'SG-Node-1');
    store.endActiveSession(day2End, 'user_manual_stop');

    const day1View = store.getDailyView(day1Start, nowOnDay2Morning);
    const day2View = store.getDailyView(nowOnDay2Morning, nowOnDay2Morning);

    // Midnight clipping: Day 1 gets 45 min (2,700,000 ms); Day 2 gets 1h45m (6,300,000 ms)
    assert.equal(day1View.sessions.length, 1);
    assert.equal(day2View.sessions.length, 1);
    assert.equal(day1View.totalDurationMs, 45 * 60 * 1000, 'Day 1 must sum exact pre-midnight 45m');
    assert.equal(day2View.totalDurationMs, 105 * 60 * 1000, 'Day 2 must sum exact post-midnight 105m');
    assert.equal(day1View.totalDurationMs + day2View.totalDurationMs, day2End - day1Start);
    assert.equal(day1View.totalRxBytes, 4000);
    assert.equal(day2View.totalRxBytes, 6000);

    // Future slot blanking on Day 2 at 10:30 AM: slots 00:00, 04:00, 08:00 observed; 12:00, 16:00, 20:00 future!
    assert.equal(day2View.points.length, 6);
    assert.equal(day2View.points[0].isFuture, false); // 00:00
    assert.equal(day2View.points[1].isFuture, false); // 04:00
    assert.equal(day2View.points[2].isFuture, false); // 08:00
    assert.equal(day2View.points[3].isFuture, true);  // 12:00
    assert.equal(day2View.points[4].isFuture, true);  // 16:00
    assert.equal(day2View.points[5].isFuture, true);  // 20:00
    assert.equal(day1View.points.every((pt) => pt.isFuture === false), true, 'Past day has zero future slots');
  });
});

describe('7. Theme Coverage, Sole Stats Entry, Back Priority, Settings Privacy/Licenses, Release Guard & Migration Plan', () => {
  test('All 6 UI screens and Index use dynamic palette (zero hardcoded ThemeColors.<UPPER> or #hex)', () => {
    const files = [
      path.join(ETS_ROOT, 'pages', 'Index.ets'),
      path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'TrafficStatsView.ets'),
      path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'DiagnosticsLogView.ets')
    ];
    for (const file of files) {
      const src = fs.readFileSync(file, 'utf8');
      assert.equal(/ThemeColors\.[A-Z_]+/.test(src), false, `${path.basename(file)} must not use static ThemeColors.<UPPER>`);
      assert.equal(/['"]#[0-9a-fA-F]{3,8}['"]/.test(src), false, `${path.basename(file)} must not hardcode hex colors`);
    }
  });

  test('Traffic Card is sole stats entry, Settings has privacy/GPL/real version, Index handles onBackPress, engineering page is absent, and Beta 2 identity verified', () => {
    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'), 'utf8');
    const settingsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const appJsonSrc = fs.readFileSync(path.join(APP_ROOT, 'AppScope', 'app.json5'), 'utf8');

    assert.equal(homeSrc.includes('查看流量趋势'), false, 'Home must NOT have duplicate bottom Traffic Stats button');
    assert.equal(settingsSrc.includes('日周流量统计'), false, 'Settings must NOT duplicate Traffic Stats entry');
    assert.doesNotMatch(settingsSrc, /1\.0\.0-beta\.[12]/, 'Settings must NOT hardcode beta version');
    assert.ok(settingsSrc.includes('appVersionDisplay'), 'Settings must display real installed version');
    assertLabel(settingsSrc, 'settingsPrivacyTitle', '隐私与数据控制', 'Text(this.t().settingsPrivacyTitle)');
    assertLabel(settingsSrc, 'settingsClearTrafficBtn', '清除流量与会话', 'Button(this.t().settingsClearTrafficBtn)');
    assertLabel(settingsSrc, 'settingsClearLogsBtn', '清除诊断日志', 'Button(this.t().settingsClearLogsBtn)');
    assertLabel(settingsSrc, 'settingsClearLatencyBtn', '清除延迟记录', 'Button(this.t().settingsClearLatencyBtn)');
    assert.ok(settingsSrc.includes('GPL-3.0-or-later') && settingsSrc.includes('https://github.com/qiulei6386-stack/harmonyos-linkflow'));

    assert.ok(indexSrc.includes('onBackPress(): boolean'), 'Index must implement prioritized onBackPress()');
    assert.equal(fs.existsSync(path.join(ETS_ROOT, 'pages', 'ProbeDebugPage.ets')), false);
    assert.doesNotMatch(indexSrc + settingsSrc, /ProbeDebugPage|onOpenDebugProbe|开发者调试与底层验证面板/);
    assert.ok(appJsonSrc.includes('"bundleName": "com.qiulei.linkflow"'), 'Must match the registered distribution bundle');
    assert.equal(fs.existsSync(path.join(REPO_ROOT, 'docs', 'package-name-migration-plan.md')), true, 'Must provide package migration plan doc');
  });
});
