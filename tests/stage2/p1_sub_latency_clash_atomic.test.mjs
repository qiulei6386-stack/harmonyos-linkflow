// P1 #6 Regression Suite (Subscription Revision Re-Verify, TCP vs Tunnel Latency Split & Shared Cancel,
// Clash Per-Group Remap, and Atomic Nodes + Clash Rules Commit/Rollback):
// 1. ProfileStore.verifySubscriptionForRefresh + commitSubscriptionImport(expectedRevision, requireExistingSource):
//    rejects deleted sources (never resurrects), revision changes, URL edits, and disabled auto-refresh.
// 2. ProfileStore strictly separates TCP handshake latency (lastTcpLatencyMs/lastTcpReachable) from real
//    tunnel-verified latency (lastVerifiedLatencyMs); BatchLatencyTestCoordinator.runSingle shares global
//    maxConcurrency slots and cancellation tokens with runBatch.
// 3. AirportSubscriptionParser defaults Clash select/url-test/fallback/load-balance proxy-groups to skipped
//    until explicitly remapped per group (follow_primary / direct), while relay remains non-remappable.
// 4. ProfileStore.captureTransactionCheckpoint / rollbackTransactionCheckpoint rolls back newly imported nodes,
//    subscriptions, and SecureCredentialVault secrets 100% atomically if SplitTunnelStore Clash rule import fails.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProfileStoreMod;
let SecureVaultMod;
let BatchLatencyMod;
let AirportParserMod;
let SplitTunnelStoreMod;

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

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, content) {
    if (this.failWrites) return false;
    this.map.set(key, content);
    return true;
  }
  writeTextAtomic(key, content) { return this.writeText(key, content); }
  deleteFile(key) { this.map.delete(key); return true; }
  deleteKey(key) { this.map.delete(key); }
  exists(key) { return this.map.has(key); }
}

class MemoryVaultBackend {
  constructor() {
    this.available = true;
    this.items = new Map();
  }
  isAvailable() { return this.available; }
  putSecret(alias, secret) {
    this.items.set(alias, secret);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    if (!this.items.has(alias)) {
      return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    }
    return { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

function makeCand(label, server, port, uuid) {
  return {
    displayName: label,
    regionTag: 'JP',
    dedupHash: `${server}:${port}:${uuid.slice(0, 8)}`,
    profile: {
      profileId: '',
      label,
      protocol: 'vless',
      server,
      serverPort: port,
      credential: uuid,
      tlsEnabled: true,
      serverName: 'edge.example.com',
      cipherMethod: 'none',
      alterId: 0
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p1-sub-clash-'));
  const rels = [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'common/SplitScopeFingerprint.ets',
    'common/VpnConfigRules.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/AppSearchCatalogData.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/SecureCredentialVault.ets',
    'core/ProfileStore.ets',
    'core/BatchLatencyTestCoordinator.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets'
  ];
  const mods = {};
  for (const r of rels) {
    mods[r] = transpileRelFile(r, tmpDir);
  }
  SecureVaultMod = await import(pathToFileURL(mods['core/SecureCredentialVault.ets']).href);
  ProfileStoreMod = await import(pathToFileURL(mods['core/ProfileStore.ets']).href);
  BatchLatencyMod = await import(pathToFileURL(mods['core/BatchLatencyTestCoordinator.ets']).href);
  AirportParserMod = await import(pathToFileURL(mods['core/AirportSubscriptionParser.ets']).href);
  SplitTunnelStoreMod = await import(pathToFileURL(mods['core/SplitTunnelStore.ets']).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P1 #6: Subscription Re-Verification, TCP/Verified Latency Split, Clash Remap & Atomic Rollback', () => {
  it('re-verifies subscription source, revision, URL, and auto-refresh flag; never resurrects deleted sources', () => {
    const storage = new MemoryStorage();
    const vaultBackend = new MemoryVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(vaultBackend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const subUrl = 'https://sub.example.com/v1/nodes?token=synthetic-token-1';
    const c1 = makeCand('JP-01', '203.0.113.10', 443, '11111111-1111-4111-8111-111111111111');
    const c2 = makeCand('SG-01', '203.0.113.11', 443, '22222222-2222-4222-8222-222222222222');

    const init = store.commitSubscriptionImport('MainSub', subUrl, true, [c1]);
    assert.equal(init.ok, true);
    const sub0 = store.listSubscriptions()[0];
    assert.equal(sub0.revision, 1);

    // Enable auto-refresh bumps revision -> 2
    assert.equal(store.setSubscriptionAutoRefresh(sub0.sourceId, true, 24), true);
    const sub1 = store.getSubscriptionMeta(sub0.sourceId);
    assert.equal(sub1.revision, 2);
    assert.equal(sub1.autoRefreshEnabled, true);

    const okCheck = store.verifySubscriptionForRefresh(sub0.sourceId, 2, subUrl, true);
    assert.equal(okCheck.valid, true);

    // Turning auto-refresh OFF mid-flight bumps revision -> 3 and invalidates auto-refresh preview
    assert.equal(store.setSubscriptionAutoRefresh(sub0.sourceId, false, 24), true);
    const revCheck = store.verifySubscriptionForRefresh(sub0.sourceId, 2, subUrl, true);
    assert.equal(revCheck.valid, false);
    assert.equal(revCheck.reasonCode, 'ERR_SUBSCRIPTION_REVISION_CHANGED');

    const autoOffCheck = store.verifySubscriptionForRefresh(sub0.sourceId, 3, subUrl, true);
    assert.equal(autoOffCheck.valid, false);
    assert.equal(autoOffCheck.reasonCode, 'ERR_SUBSCRIPTION_AUTO_REFRESH_DISABLED');

    // Stale revision commit MUST fail
    const staleCommit = store.commitSubscriptionImport('MainSub', subUrl, true, [c1, c2], sub0.sourceId, undefined, 2, true);
    assert.equal(staleCommit.ok, false);
    assert.equal(staleCommit.errorCode, 'ERR_SUBSCRIPTION_REVISION_CHANGED');

    // Delete subscription while refresh preview is open -> verify & commit MUST fail and never resurrect
    assert.equal(store.deleteSubscriptionSource(sub0.sourceId), true);
    assert.equal(store.listSubscriptions().length, 0);
    const deletedCheck = store.verifySubscriptionForRefresh(sub0.sourceId, 3, subUrl, false);
    assert.equal(deletedCheck.valid, false);
    assert.equal(deletedCheck.reasonCode, 'ERR_SUBSCRIPTION_DELETED');

    const resurrectAttempt = store.commitSubscriptionImport('MainSub', subUrl, true, [c1, c2], sub0.sourceId, undefined, 3, true);
    assert.equal(resurrectAttempt.ok, false);
    assert.equal(resurrectAttempt.errorCode, 'ERR_SUBSCRIPTION_DELETED');
    assert.equal(store.listSubscriptions().length, 0, 'Deleted subscription must NEVER be resurrected');
    assert.equal(store.getProfileCount(), 0);
  });

  it('separates TCP handshake latency from verified tunnel latency and shares global concurrency/cancel across single & batch', async () => {
    const storage = new MemoryStorage();
    const vaultBackend = new MemoryVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(vaultBackend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const c1 = makeCand('HK-01', '198.51.100.1', 443, '33333333-3333-4333-8333-333333333333');
    const c2 = makeCand('US-01', '198.51.100.2', 443, '44444444-4444-4444-8444-444444444444');
    assert.equal(store.commitCandidates([c1, c2], 'single_uri').ok, true);
    const [p1, p2] = store.listProfiles('', 'name', false);

    // TCP probe updates ONLY TCP fields, NEVER lastVerifiedLatencyMs
    assert.equal(store.recordTcpLatencyCheckResult(p1.profileId, 42, 1700001000000), true);
    const afterTcp = store.getProfileMeta(p1.profileId);
    assert.equal(afterTcp.lastTcpLatencyMs, 42);
    assert.equal(afterTcp.lastTcpReachable, true);
    assert.equal(afterTcp.lastVerifiedLatencyMs, -1, 'TCP handshake MUST NOT masquerade as verified tunnel latency');

    // Verified tunnel latency persists independently without overwriting TCP latency
    store.recordVerifiedLatency(p1.profileId, 135);
    const afterBoth = store.getProfileMeta(p1.profileId);
    assert.equal(afterBoth.lastVerifiedLatencyMs, 135);
    assert.equal(afterBoth.lastTcpLatencyMs, 42);

    // Single + batch share global concurrency cap = 2 and shared cancel()
    const coord = new BatchLatencyMod.BatchLatencyTestCoordinator(2);
    const resolvers = [];
    let cancelledTokens = 0;

    const makeControllableProbe = (pid, _runId, cancelToken) => new Promise((resolve) => {
      cancelToken.onCancel(() => {
        cancelledTokens += 1;
        resolve({ reachable: false, latencyMs: -1, timedOut: false, errorMessage: 'aborted' });
      });
      resolvers.push({ pid, resolve });
    });

    const batchPromise = coord.runBatch(
      [
        { profileId: p1.profileId, label: p1.name, sourceId: '' },
        { profileId: p2.profileId, label: p2.name, sourceId: '' }
      ],
      'All',
      makeControllableProbe
    );
    const singlePromise = coord.runSingle(
      { profileId: 'p_extra', label: 'Extra', sourceId: '' },
      makeControllableProbe
    );

    await new Promise((r) => setTimeout(r, 10));
    assert.equal(coord.getPeakGlobalConcurrencyObserved(), 2, 'Single + batch combined must respect maxConcurrency=2');
    assert.equal(coord.getGlobalInFlightCount(), 2);

    // Cancelling immediately aborts both batch and queued/active single probes
    coord.cancel('page_hidden');
    const [batchRes, singleRes] = await Promise.all([batchPromise, singlePromise]);
    assert.equal(batchRes.cancelled, true);
    assert.equal(singleRes.status, 'cancelled');
    assert.ok(cancelledTokens >= 2, 'Active probe cancel tokens must fire immediately');
    assert.equal(coord.getGlobalInFlightCount(), 0);
  });

  it('requires explicit per-group Clash remap for select/url-test/fallback/load-balance and rolls back nodes+vault atomically when Clash rule import fails', () => {
    const yaml = [
      'proxies:',
      '  - { name: "JP-A", type: trojan, server: 198.51.100.88, port: 443, password: "pw", sni: "jp.example.com" }',
      'proxy-groups:',
      '  - name: "AutoFast"',
      '    type: url-test',
      '    proxies: [JP-A]',
      '  - name: "DirectChoice"',
      '    type: select',
      '    proxies: [DIRECT, JP-A]',
      '  - name: "ChainRelay"',
      '    type: relay',
      '    proxies: [JP-A]',
      'rules:',
      '  - DOMAIN,exact-auto.example.org,AutoFast',
      '  - DOMAIN-SUFFIX,local-choice.example.cn,DirectChoice',
      '  - DOMAIN-SUFFIX,chain.example.net,ChainRelay',
      '  - DOMAIN-SUFFIX,std-proxy.example.org,PROXY'
    ].join('\n');

    const basePreview = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(yaml);
    assert.deepEqual(basePreview.importableProxyDomains, ['std-proxy.example.org']);
    assert.deepEqual(basePreview.importableProxyExactDomains, [], 'url-test group rules skipped by default');
    assert.deepEqual(basePreview.importableDirectDomains, [], 'select group rules skipped by default');

    const remapped = AirportParserMod.AirportSubscriptionParser.reconcileClashCompatibilityWithExisting(
      basePreview,
      [],
      [],
      [],
      [],
      [
        { groupName: 'AutoFast', remap: 'follow_primary' },
        { groupName: 'DirectChoice', remap: 'direct' },
        { groupName: 'ChainRelay', remap: 'follow_primary' }
      ]
    );
    assert.deepEqual(remapped.importableProxyExactDomains, ['exact-auto.example.org']);
    assert.deepEqual(remapped.importableDirectDomains, ['local-choice.example.cn']);
    assert.equal(
      remapped.importableProxyDomains.includes('chain.example.net'),
      false,
      'Relay group must remain non-remappable'
    );

    // Atomic rollback test: ProfileStore + SplitTunnelStore
    const profStorage = new MemoryStorage();
    const splitStorage = new MemoryStorage();
    const vaultBackend = new MemoryVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(vaultBackend);
    const profStore = new ProfileStoreMod.ProfileStore(profStorage, vault);
    const splitStore = new SplitTunnelStoreMod.SplitTunnelStore(splitStorage);

    // Pre-existing baseline node
    const existingCand = makeCand('Baseline-01', '203.0.113.50', 443, '55555555-5555-4555-8555-555555555555');
    assert.equal(profStore.commitCandidates([existingCand], 'single_uri').ok, true);
    const initialProfileCount = profStore.getProfileCount();
    const initialVaultSize = vaultBackend.items.size;
    const initialSelectedId = profStore.getSelectedProfileId();

    // Capture checkpoint, commit new Clash node, then simulate SplitTunnelStore write failure
    const cp = profStore.captureTransactionCheckpoint();
    const newCand = makeCand('Clash-JP-A', '198.51.100.88', 443, '66666666-6666-4666-8666-666666666666');
    assert.equal(profStore.commitCandidates([newCand], 'offline_body').ok, true);
    assert.equal(profStore.getProfileCount(), initialProfileCount + 1);

    splitStorage.failWrites = true;
    const ruleRes = splitStore.importClashDomainRulesAtomically(
      remapped.importableDirectDomains,
      remapped.importableProxyDomains,
      remapped.importableDirectExactDomains,
      remapped.importableProxyExactDomains,
      'com.example.linkflow'
    );
    assert.equal(ruleRes.ok, false);

    // Roll back ProfileStore checkpoint -> zero leaked nodes, zero leaked vault secrets
    assert.equal(profStore.rollbackTransactionCheckpoint(cp), true);
    assert.equal(profStore.getProfileCount(), initialProfileCount);
    assert.equal(profStore.getSelectedProfileId(), initialSelectedId);
    assert.equal(vaultBackend.items.size, initialVaultSize, 'Newly added vault secret MUST be deleted on rollback');
    assert.equal(profStore.resolveProfileForConnect(initialSelectedId).ok, true);
  });
});
