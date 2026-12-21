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
let ProfileImportParserMod;
let SecureCredentialVaultMod;
let FileStorageBackendMod;
let ProfileStoreMod;
let SplitTunnelStoreMod;
let TrafficHistoryStoreMod;
let AppSettingsStoreMod;
let ProfileSwitchCoordinatorMod;
let ConnectionStateMachineMod;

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

const SAMPLE_UUID_A = '11111111-2222-3333-4444-555555555555';
const SAMPLE_UUID_B = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
const SAMPLE_PBK_43 = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE';
const SAMPLE_VLESS_REALITY_1 =
  `vless://${SAMPLE_UUID_A}@edge1.example.invalid:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.example.com&fp=chrome&pbk=${SAMPLE_PBK_43}&sid=a1b2c3d4&type=tcp#${encodeURIComponent('新加坡 01 · REALITY')}`;
const SAMPLE_VLESS_REALITY_2 =
  `vless://${SAMPLE_UUID_B}@edge2.example.invalid:8443?encryption=none&security=reality&sni=cdn.example.net&fp=safari&pbk=${SAMPLE_PBK_43}&sid=0011&type=tcp#${encodeURIComponent('日本 东京 02')}`;
const SAMPLE_TROJAN =
  `trojan://syntheticPass987@trojan.example.invalid:443?sni=trojan.example.invalid#${encodeURIComponent('美国 美西 Trojan')}`;
const SAMPLE_HY2 =
  `hysteria2://hy2SyntheticKey@hy2.example.invalid:443?sni=hy2.example.invalid#${encodeURIComponent('香港 HY2')}`;
const SAMPLE_SS =
  `ss://${Buffer.from('aes-256-gcm:ssSyntheticSecret').toString('base64')}@ss.example.invalid:8388#${encodeURIComponent('德国 法兰克福 SS')}`;

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-client-v1-test-'));
  const modelsPath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const vaultPath = transpileRelFile('core/SecureCredentialVault.ets', tmpDir);
  transpileRelFile('core/AirportSubscriptionParser.ets', tmpDir);
  const parserPath = transpileRelFile('core/ProfileImportParser.ets', tmpDir);
  const profileStorePath = transpileRelFile('core/ProfileStore.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitStorePath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const trafficStorePath = transpileRelFile('core/TrafficHistoryStore.ets', tmpDir);
  transpileRelFile('core/LocaleManager.ets', tmpDir);
  const settingsStorePath = transpileRelFile('core/AppSettingsStore.ets', tmpDir);
  const switchPath = transpileRelFile('core/ProfileSwitchCoordinator.ets', tmpDir);
  const smPath = transpileRelFile('core/ConnectionStateMachine.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  FileStorageBackendMod = await import(pathToFileURL(storagePath).href);
  SecureCredentialVaultMod = await import(pathToFileURL(vaultPath).href);
  ProfileImportParserMod = await import(pathToFileURL(parserPath).href);
  ProfileStoreMod = await import(pathToFileURL(profileStorePath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitStorePath).href);
  TrafficHistoryStoreMod = await import(pathToFileURL(trafficStorePath).href);
  AppSettingsStoreMod = await import(pathToFileURL(settingsStorePath).href);
  ProfileSwitchCoordinatorMod = await import(pathToFileURL(switchPath).href);
  ConnectionStateMachineMod = await import(pathToFileURL(smPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('ProfileImportParser.ets (Single URI, Offline Plain/Base64 Body, HTTPS Subscription URL)', () => {
  it('parses single VLESS REALITY URI with sanitized fragment name, region tag, masked server, and secret-free dedup hash', () => {
    const { ProfileImportParser } = ProfileImportParserMod;
    const preview = ProfileImportParser.parseImportContent(SAMPLE_VLESS_REALITY_1, 'single_uri');

    assert.equal(preview.valid, true);
    assert.equal(preview.candidates.length, 1);
    const cand = preview.candidates[0];
    assert.equal(cand.displayName, '新加坡 01 · REALITY');
    assert.equal(cand.regionTag, '新加坡');
    assert.equal(cand.profile.protocol, 'vless');
    assert.equal(cand.profile.reality.publicKey, SAMPLE_PBK_43);
    assert.equal(cand.profile.reality.shortId, 'a1b2c3d4');
    assert.equal(cand.profile.reality.flow, 'xtls-rprx-vision');
    assert.ok(!cand.dedupHash.includes(SAMPLE_UUID_A));
    assert.ok(!cand.dedupHash.includes('edge1.example.invalid'));
    assert.ok(!cand.maskedServer.includes('edge1.example.invalid'));
  });

  it('decodes Base64/Base64URL subscription bodies, deduplicates duplicates, and skips invalid entries', () => {
    const { ProfileImportParser } = ProfileImportParserMod;
    const rawBody = [
      '# comment line ignored',
      SAMPLE_VLESS_REALITY_1,
      SAMPLE_VLESS_REALITY_1, // exact duplicate in same batch
      SAMPLE_VLESS_REALITY_2,
      SAMPLE_TROJAN,
      SAMPLE_HY2,
      SAMPLE_SS,
      'invalid://not-a-valid-node',
      'vless://bad-uuid@bad.example.invalid:443?security=reality'
    ].join('\n');

    const b64Body = Buffer.from(rawBody, 'utf8').toString('base64');
    const preview = ProfileImportParser.parseImportContent(b64Body, 'offline_body');

    assert.equal(preview.valid, true);
    assert.equal(preview.decodedFromBase64, true);
    assert.equal(preview.candidates.length, 5);
    assert.equal(preview.duplicateCount, 1);
    assert.equal(preview.invalidCount, 2);
    assert.deepEqual(
      preview.candidates.map((c) => c.regionTag),
      ['新加坡', '日本', '美国', '香港', '德国']
    );
  });

  it('enforces strict HTTPS-only subscription URL validation and rejects HTTP, embedded auth, and localhost', () => {
    const { ProfileImportParser } = ProfileImportParserMod;

    assert.equal(ProfileImportParser.validateSubscriptionUrl('http://sub.example.invalid/feed').valid, false);
    assert.equal(ProfileImportParser.validateSubscriptionUrl('https://user:pass@sub.example.invalid/feed').valid, false);
    assert.equal(ProfileImportParser.validateSubscriptionUrl('https://127.0.0.1/feed').valid, false);
    assert.equal(ProfileImportParser.validateSubscriptionUrl('https://sub.example.invalid/feed\nmalicious').valid, false);

    const ok = ProfileImportParser.validateSubscriptionUrl('https://sub.example.invalid/v1/nodes?fmt=base64');
    assert.equal(ok.valid, true);
    assert.ok(ok.maskedHost.length > 0);
    assert.ok(!ok.maskedHost.includes('sub.example.invalid'));
  });
});

describe('SecureCredentialVault.ets & ProfileStore.ets (Fail-Closed Platform Storage & Cold-Start Restore)', () => {
  it('stores ONLY sanitized metadata on disk, keeps all credentials in vault, and restores across cold start', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { InMemoryCredentialVaultBackend, SecureCredentialVault } = SecureCredentialVaultMod;
    const { ProfileStore, PROFILES_STORAGE_KEY } = ProfileStoreMod;

    const storage = new InMemoryStorageBackend();
    const vaultBackend = new InMemoryCredentialVaultBackend();
    const vault = new SecureCredentialVault(vaultBackend);
    const store = new ProfileStore(storage, vault);

    assert.equal(store.isEmpty(), true);
    const preview = store.previewImport(`${SAMPLE_VLESS_REALITY_1}\n${SAMPLE_TROJAN}`, 'offline_body');
    const res = store.commitCandidates(preview.candidates, 'offline_body');
    assert.equal(res.ok, true);
    assert.equal(res.importedCount, 2);
    assert.equal(vaultBackend.size(), 2);

    // Inspect raw persisted JSON metadata: MUST contain ZERO raw hosts, UUIDs, passwords, or REALITY keys!
    const rawDiskJson = storage.readText(PROFILES_STORAGE_KEY);
    assert.ok(rawDiskJson !== null && rawDiskJson.length > 0);
    assert.ok(!rawDiskJson.includes('edge1.example.invalid'), 'Raw server host must never be written to metadata JSON');
    assert.ok(!rawDiskJson.includes(SAMPLE_UUID_A), 'Raw UUID must never be written to metadata JSON');
    assert.ok(!rawDiskJson.includes(SAMPLE_PBK_43), 'Raw REALITY public key must never be written to metadata JSON');
    assert.ok(!rawDiskJson.includes('a1b2c3d4'), 'Raw REALITY shortId must never be written to metadata JSON');
    assert.ok(!rawDiskJson.includes('syntheticPass987'), 'Raw Trojan password must never be written to metadata JSON');

    // Rename, search, record latency, and select second profile
    const list = store.listProfiles();
    assert.equal(list.length, 2);
    assert.equal(store.renameProfile(list[1].profileId, '美国 节点主备'), true);
    store.recordVerifiedLatency(list[1].profileId, 86);
    assert.equal(store.selectProfile(list[1].profileId), true);
    assert.equal(store.listProfiles('美').length, 1);

    // Simulate app cold start with brand-new ProfileStore instance reading same storage + vault
    const restarted = new ProfileStore(storage, vault);
    assert.equal(restarted.getProfileCount(), 2);
    assert.equal(restarted.getSelectedProfileId(), list[1].profileId);
    assert.equal(restarted.getSelectedProfileMeta().name, '美国 节点主备');
    assert.equal(restarted.getSelectedProfileMeta().lastVerifiedLatencyMs, 86);

    const resolved = restarted.resolveSelectedProfileForConnect();
    assert.equal(resolved.ok, true);
    assert.equal(resolved.profile.server, 'trojan.example.invalid');
    assert.equal(resolved.profile.credential, 'syntheticPass987');

    // Delete removes both metadata and vault secret cleanly
    assert.equal(restarted.deleteProfile(list[1].profileId), true);
    assert.equal(restarted.getProfileCount(), 1);
    assert.equal(vaultBackend.size(), 1);
  });

  it('FAILS CLOSED when platform secure storage is unavailable or write fails — NEVER falls back to plaintext', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { InMemoryCredentialVaultBackend, SecureCredentialVault } = SecureCredentialVaultMod;
    const { ProfileStore, PROFILES_STORAGE_KEY } = ProfileStoreMod;

    const storage = new InMemoryStorageBackend();
    const vaultBackend = new InMemoryCredentialVaultBackend();
    vaultBackend.available = false; // Simulate HarmonyOS AssetStoreKit failure!
    const vault = new SecureCredentialVault(vaultBackend);
    const store = new ProfileStore(storage, vault);

    const preview = store.previewImport(SAMPLE_VLESS_REALITY_1, 'single_uri');
    assert.equal(preview.valid, true);

    const saveRes = store.commitCandidates(preview.candidates, 'single_uri');
    assert.equal(saveRes.ok, false);
    assert.equal(saveRes.errorCode, 'ERR_VAULT_UNAVAILABLE');
    assert.equal(store.getProfileCount(), 0);
    assert.equal(storage.readText(PROFILES_STORAGE_KEY), null, 'Zero plaintext metadata or secrets written on vault failure');
    assert.equal(storage.writeCount, 0);

    // Also test mid-batch vault failure rollback (available=true, failPut=true)
    vaultBackend.available = true;
    vaultBackend.failPut = true;
    const subRes = store.commitSubscriptionImport(
      'My Sub',
      'https://sub.example.invalid/feed',
      true,
      preview.candidates
    );
    assert.equal(subRes.ok, false);
    assert.equal(store.getProfileCount(), 0);
    assert.equal(vaultBackend.size(), 0);
    assert.equal(storage.readText(PROFILES_STORAGE_KEY), null);
  });

  it('supports subscription refresh (updates existing, adds new, deletes stale vault secrets) without leaking subscription URL on disk', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { InMemoryCredentialVaultBackend, SecureCredentialVault } = SecureCredentialVaultMod;
    const { ProfileStore, PROFILES_STORAGE_KEY } = ProfileStoreMod;

    const storage = new InMemoryStorageBackend();
    const vaultBackend = new InMemoryCredentialVaultBackend();
    const vault = new SecureCredentialVault(vaultBackend);
    const store = new ProfileStore(storage, vault);

    const subUrl = 'https://sub.example.invalid/api/v1?token=SuperSecretSubToken';
    const firstBatch = store.previewImport(`${SAMPLE_VLESS_REALITY_1}\n${SAMPLE_VLESS_REALITY_2}`, 'https_subscription');
    const r1 = store.commitSubscriptionImport('主订阅', subUrl, true, firstBatch.candidates);
    assert.equal(r1.ok, true);
    assert.equal(r1.importedCount, 2);

    const rawDisk = storage.readText(PROFILES_STORAGE_KEY);
    assert.ok(!rawDisk.includes('SuperSecretSubToken'), 'Subscription URL token must never appear in metadata JSON');

    const subs = store.listSubscriptions();
    assert.equal(subs.length, 1);
    assert.equal(store.loadSubscriptionUrlFromVault(subs[0].sourceId), subUrl);

    // Refresh subscription: node 2 removed, Trojan added
    const secondBatch = store.previewImport(`${SAMPLE_VLESS_REALITY_1}\n${SAMPLE_TROJAN}`, 'https_subscription');
    // Parse fresh without store dedup so refresh sees retained node 1 + new Trojan
    const { ProfileImportParser } = ProfileImportParserMod;
    const freshRefresh = ProfileImportParser.parseImportContent(`${SAMPLE_VLESS_REALITY_1}\n${SAMPLE_TROJAN}`, 'https_subscription');
    const r2 = store.commitSubscriptionImport('主订阅', subUrl, true, freshRefresh.candidates, subs[0].sourceId);
    assert.equal(r2.ok, true);
    assert.equal(r2.updatedCount, 1);
    assert.equal(r2.importedCount, 1);
    assert.equal(store.getProfileCount(), 2);
    // Vault should have 2 profile secrets + 1 saved subscription URL = 3 entries (stale node 2 cleaned!)
    assert.equal(vaultBackend.size(), 3);
    assert.ok(secondBatch.duplicateCount >= 1);
  });
});

describe('SplitTunnelStore.ets (Conservative Default, Scope Confirmation, Fail-Closed Allow-List)', () => {
  it('defaults conservatively to ALLOW_LIST with device-verified system browser and marks unverified presets explicitly', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore, DEFAULT_CONSERVATIVE_BUNDLE } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new SplitTunnelStore(storage);

    assert.equal(store.getMode(), SplitTunnelMode.ALLOW_LIST);
    const resolved = store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    assert.equal(resolved.valid, true);
    assert.equal(resolved.isExpandedBeyondConservativeDefault, false);
    assert.deepEqual(resolved.trustedApplications, [DEFAULT_CONSERVATIVE_BUNDLE]);
    assert.deepEqual(resolved.blockedApplications, []);

    // All 6 categories present and unverified placeholders clearly flagged
    assert.equal(store.getCategories().length, 6);
    const aiApps = store.filterApps('ai_tools', '', false);
    assert.ok(aiApps.length >= 2);
    assert.equal(aiApps[0].verificationStatus, 'unverified');
    assert.equal(aiApps[0].bundleName, '');

    // Batch-selecting AI Tools now activates real OpenAI/Gemini service rules without requiring manual bundleName!
    const toggleAi = store.toggleCategory('ai_tools', true, 'com.linkflow.harmonyos.probe');
    assert.equal(toggleAi.ok, true);
    assert.ok(toggleAi.affectedCount >= 4);
    assert.equal(store.isCategoryEnabled('ai_tools'), true);

    // Enabling a category with neither verified native apps nor backing service rules (messaging) still fails gracefully
    const toggleMsg = store.toggleCategory('messaging', true, 'com.linkflow.harmonyos.probe');
    assert.equal(toggleMsg.ok, false);
    assert.ok(toggleMsg.skippedUnverifiedCount >= 1);
  });

  it('REJECTS empty ALLOW_LIST and self-bundle loopback (NEVER silently falls back to global)', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore, DEFAULT_CONSERVATIVE_BUNDLE } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new SplitTunnelStore(storage);

    // Unselect the only app -> ALLOW_LIST becomes empty
    store.toggleAppSelection(DEFAULT_CONSERVATIVE_BUNDLE, 'com.linkflow.harmonyos.probe');
    const emptyRes = store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    assert.equal(emptyRes.valid, false);
    assert.equal(emptyRes.errorCode, 'ERR_SPLIT_ALLOW_LIST_EMPTY');
    assert.equal(emptyRes.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(emptyRes.trustedApplications, []);

    // Rejects adding LinkFlow itself to ALLOW_LIST
    const selfAdd = store.addManualApp('com.linkflow.harmonyos.probe', 'LinkFlow', true, 'com.linkflow.harmonyos.probe');
    assert.equal(selfAdd.ok, false);
  });

  it('requires explicit user confirmation when expanding scope beyond browser-only or switching to BYPASS/ALL_APPS', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new SplitTunnelStore(storage);

    // Add a manual app to ALLOW_LIST -> expanded beyond conservative default -> requires explicit confirmation!
    const addRes = store.addManualApp('com.example.reader', '示例阅读器', true, 'com.linkflow.harmonyos.probe');
    assert.equal(addRes.ok, true);
    const unconfirmed = store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    assert.equal(unconfirmed.valid, false);
    assert.equal(unconfirmed.requiresScopeConfirmation, true);
    assert.equal(unconfirmed.errorCode, 'ERR_SCOPE_CONFIRMATION_REQUIRED');

    // After explicit confirmation -> valid with both bundles
    store.setScopeExpansionConfirmed(true);
    const confirmed = store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    assert.equal(confirmed.valid, true);
    assert.deepEqual(confirmed.trustedApplications, ['com.huawei.hmos.browser', 'com.example.reader']);

    // Switch to BYPASS_LIST without confirmation -> requires confirmation; once confirmed, auto-includes selfBundleName!
    store.setMode(SplitTunnelMode.BYPASS_LIST, false);
    assert.equal(store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe').requiresScopeConfirmation, true);
    store.setScopeExpansionConfirmed(true);
    const bypass = store.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe');
    assert.equal(bypass.valid, true);
    assert.ok(bypass.blockedApplications.includes('com.linkflow.harmonyos.probe'));
    assert.deepEqual(bypass.trustedApplications, []);

    // Switch to ALL_APPS with explicit confirmation + cold-start reload persistence
    store.setMode(SplitTunnelMode.ALL_APPS, true);
    const reloaded = new SplitTunnelStore(storage);
    assert.equal(reloaded.getMode(), SplitTunnelMode.ALL_APPS);
    assert.equal(reloaded.resolveEffectiveSplitConfig('com.linkflow.harmonyos.probe').valid, true);
  });
});

describe('ProfileSwitchCoordinator.ets (Safe Profile Switch & Rollback)', () => {
  it('pre-validates before interrupting active tunnel, rolls back on target start failure, and never auto-rolls back on AUTH_DENIED', async () => {
    const { ConnectionState } = ProbeModels;
    const { ProfileSwitchCoordinator } = ProfileSwitchCoordinatorMod;

    // 1. Pre-validation fails -> zero disconnect calls!
    let disconnects = 0;
    let selected = 'p1';
    const preFail = await ProfileSwitchCoordinator.switchProfile('p_bad', {
      getCurrentState: () => ConnectionState.CONNECTED,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: false, errorMessage: '凭据损坏' }),
      selectProfile: (id) => { selected = id; return true; },
      disconnectCurrent: async () => { disconnects += 1; return ConnectionState.DISCONNECTED; },
      connectProfile: async () => ({ state: ConnectionState.CONNECTED, errorCode: '', errorMessage: '' })
    });
    assert.equal(preFail.ok, false);
    assert.equal(disconnects, 0);
    assert.equal(selected, 'p1');

    // 2. Active tunnel -> switch to p2 fails -> rolls back cleanly to p1!
    const connectOrder = [];
    let state = ConnectionState.CONNECTED;
    const rollbackRes = await ProfileSwitchCoordinator.switchProfile('p2', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => { selected = id; return true; },
      disconnectCurrent: async () => { state = ConnectionState.DISCONNECTED; return state; },
      connectProfile: async (id) => {
        connectOrder.push(id);
        if (id === 'p2') {
          state = ConnectionState.FAILED;
          return { state, errorCode: 'ERR_START_FAILED', errorMessage: '节点握手失败' };
        }
        state = ConnectionState.CONNECTED;
        return { state, errorCode: '', errorMessage: '' };
      }
    });
    assert.equal(rollbackRes.ok, false);
    assert.equal(rollbackRes.rolledBack, true);
    assert.equal(rollbackRes.activeProfileId, 'p1');
    assert.equal(rollbackRes.finalState, ConnectionState.CONNECTED);
    assert.deepEqual(connectOrder, ['p2', 'p1']);

    // 3. Active tunnel -> user denies VPN authorization on p3 -> MUST NOT auto-rollback!
    const authConnectOrder = [];
    state = ConnectionState.CONNECTED;
    const authRes = await ProfileSwitchCoordinator.switchProfile('p3', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => { selected = id; return true; },
      disconnectCurrent: async () => { state = ConnectionState.DISCONNECTED; return state; },
      connectProfile: async (id) => {
        authConnectOrder.push(id);
        state = ConnectionState.ACTION_REQUIRED;
        return { state, errorCode: 'AUTH_DENIED', errorMessage: '用户取消授权' };
      }
    });
    assert.equal(authRes.ok, false);
    assert.equal(authRes.rolledBack, false);
    assert.equal(authRes.finalState, ConnectionState.ACTION_REQUIRED);
    assert.deepEqual(authConnectOrder, ['p3']);
  });
});

describe('TrafficHistoryStore.ets & AppSettingsStore.ets (Truthful Stats & Cold-Start Settings)', () => {
  it('reports truthful empty state when no traffic recorded, aggregates real deltas into daily/weekly views, and persists across reload', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { TrafficHistoryStore } = TrafficHistoryStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new TrafficHistoryStore(storage);
    const anchor = new Date(2026, 11, 18, 10, 30, 0).getTime();

    const emptyDay = store.getDailyView(anchor);
    assert.equal(emptyDay.hasData, false);
    assert.equal(emptyDay.totalRxBytes, 0);
    assert.equal(emptyDay.totalTxBytes, 0);
    assert.equal(emptyDay.points.length, 6);

    // Zero/negative deltas ignored
    store.recordRealTrafficDelta(anchor, 0, -50, '新加坡 01');
    assert.equal(store.getDailyView(anchor).hasData, false);

    // Record real session + deltas across 2 hours
    store.startSession('新加坡 01', anchor);
    store.recordRealTrafficDelta(anchor + 5000, 1048576, 262144, '新加坡 01');
    store.recordRealTrafficDelta(anchor + 3600000, 2097152, 524288, '新加坡 01');
    store.endActiveSession(anchor + 3700000, 'user_manual_stop');

    const reloaded = new TrafficHistoryStore(storage);
    const dayView = reloaded.getDailyView(anchor);
    assert.equal(dayView.hasData, true);
    assert.equal(dayView.totalRxBytes, 3145728);
    assert.equal(dayView.totalTxBytes, 786432);
    assert.equal(dayView.sessions.length, 1);
    assert.equal(dayView.sessions[0].active, false);

    const weekView = reloaded.getWeeklyView(anchor);
    assert.equal(weekView.hasData, true);
    assert.equal(weekView.points.length, 7);
    assert.equal(weekView.totalRxBytes, 3145728);
  });

  it('persists AppSettingsStore switches and validates MTU bounds', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { AppSettingsStore } = AppSettingsStoreMod;

    const storage = new InMemoryStorageBackend();
    const settings = new AppSettingsStore(storage);
    assert.equal(settings.getSnapshot().allowBackgroundRun, true);
    assert.equal(settings.getSnapshot().lowPowerModeEnabled, true);
    assert.equal(settings.getSnapshot().autoReconnectOnNetworkSwitch, true);

    settings.setAllowBackgroundRun(false);
    settings.setLowPowerModeEnabled(false);
    settings.setAutoReconnectOnNetworkSwitch(false);
    assert.equal(settings.setMtu(400), false);
    assert.equal(settings.setMtu(1380), true);

    const reloaded = new AppSettingsStore(storage);
    const snap = reloaded.getSnapshot();
    assert.equal(snap.allowBackgroundRun, false);
    assert.equal(snap.lowPowerModeEnabled, false);
    assert.equal(snap.autoReconnectOnNetworkSwitch, false);
    assert.equal(snap.mtu, 1380);
  });
});

describe('7-State Machine Daily Client Interactions', () => {
  it('distinguishes CONNECTING -> CONNECTED vs ACTION_REQUIRED (auth denied) vs RETRYING -> FAILED -> DISCONNECTED', () => {
    const { ConnectionState } = ProbeModels;
    const { ConnectionStateMachine } = ConnectionStateMachineMod;

    const sm = new ConnectionStateMachine();
    assert.equal(sm.getState(), ConnectionState.DISCONNECTED);

    // 1. Auth denied enters ACTION_REQUIRED cleanly (never CONNECTED)
    const g1 = sm.beginConnecting('req_auth', 'user_tap', 1000);
    assert.equal(sm.getState(), ConnectionState.CONNECTING);
    assert.equal(sm.enterActionRequired(g1, 'AUTH_DENIED', '用户取消 VPN 授权', 1200), true);
    assert.equal(sm.getState(), ConnectionState.ACTION_REQUIRED);

    // 2. Subsequent connect -> TUN attached -> core ready -> DISCONNECTING -> DISCONNECTED
    const g2 = sm.beginConnecting('req_ok', 'user_retry', 2000);
    assert.equal(sm.attachTunDescriptor(g2, 42, 2200), true);
    assert.equal(sm.confirmConnected(g2, 42, true, true, '核心就绪', 2500), true);
    assert.equal(sm.getState(), ConnectionState.CONNECTED);
    assert.equal(sm.beginDisconnecting(g2, 'user_manual_stop', 5000), true);
    assert.equal(sm.getState(), ConnectionState.DISCONNECTING);
    assert.equal(sm.completeDisconnected(g2, '已断开', 5200), true);
    assert.equal(sm.getState(), ConnectionState.DISCONNECTED);
    assert.equal(sm.getSnapshot().tunFd, -1);

    // 3. Stale generation callbacks cannot corrupt current state
    assert.equal(sm.confirmConnected(g1, 99, true, true, 'stale', 5300), false);
    assert.equal(sm.getState(), ConnectionState.DISCONNECTED);
  });
});
