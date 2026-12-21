// Batch 3 Regression Suite (Subscription Fairness, Accurate Diff/Impact, Batch Latency Cancel Race, Clash Semantics):
// 1. Fair due-subscription ordering using lastAutoRefreshCheckedAtMs + independent quota/expiry updates
//    on unchanged refreshes + unified manual/auto in-flight deduplication.
// 2. ProfileStore.computeSubscriptionRefreshDiff accurately sets affectsSelectedProfile and affectedProfileIds
//    only on real metadata/credential changes or removals (never merely because selected profile belongs to source).
// 3. BatchLatencyTestCoordinator rapid cancel-and-restart: active LatencyCancelToken aborts underlying probes,
//    cross-batch global concurrency stays <= maxConcurrency across Run A + Run B, and late Run A completion
//    never clears Run B's running state or progress.
// 4. Clash DOMAIN vs DOMAIN-SUFFIX exactness (in parser, SmartRoutingRules, and sing-box buildSingBoxConfig),
//    strict target allowlist (unknown targets & relay groups rejected instead of mapped to PROXY), and
//    SplitTunnelStore.importClashDomainRulesAtomically complete rollback on invalid input or persist failure.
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
let ProfileImportParserMod;
let SubAutoRefreshMod;
let BatchLatencyMod;
let AirportParserMod;
let SmartRoutingMod;
let ProfileConfigMod;
let SplitTunnelStoreMod;
let SecureVaultMod;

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
  putSecret(alias, secret) { this.items.set(alias, secret); return { ok: true, errorCode: '', errorMessage: '' }; }
  getSecret(alias) {
    if (!this.items.has(alias)) return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    return { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) { this.items.delete(alias); return { ok: true, errorCode: '', errorMessage: '' }; }
}

function makeCand(label, server, port, uuid) {
  const profile = {
    profileId: '',
    label,
    protocol: 'vless',
    server,
    serverPort: port,
    credential: uuid,
    tlsEnabled: true,
    serverName: 'www.example.com',
    cipherMethod: 'none',
    alterId: 0
  };
  return {
    displayName: label,
    regionTag: 'SG',
    dedupHash: `${server}:${port}:${uuid.slice(0, 8)}`,
    profile
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-batch3-'));
  const rels = [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'common/SplitScopeFingerprint.ets',
    'common/VpnConfigRules.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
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
    'core/SubscriptionAutoRefreshCoordinator.ets',
    'core/BatchLatencyTestCoordinator.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets'
  ];
  const mods = {};
  for (const r of rels) {
    mods[r] = transpileRelFile(r, tmpDir);
  }
  SmartRoutingMod = await import(pathToFileURL(mods['core/SmartRoutingRules.ets']).href);
  ProfileConfigMod = await import(pathToFileURL(mods['core/ProfileConfigManager.ets']).href);
  AirportParserMod = await import(pathToFileURL(mods['core/AirportSubscriptionParser.ets']).href);
  ProfileImportParserMod = await import(pathToFileURL(mods['core/ProfileImportParser.ets']).href);
  SecureVaultMod = await import(pathToFileURL(mods['core/SecureCredentialVault.ets']).href);
  ProfileStoreMod = await import(pathToFileURL(mods['core/ProfileStore.ets']).href);
  SubAutoRefreshMod = await import(pathToFileURL(mods['core/SubscriptionAutoRefreshCoordinator.ets']).href);
  BatchLatencyMod = await import(pathToFileURL(mods['core/BatchLatencyTestCoordinator.ets']).href);
  SplitTunnelStoreMod = await import(pathToFileURL(mods['core/SplitTunnelStore.ets']).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 3: Subscription Fairness, Accurate Diff, Batch Latency Race & Strict Clash Semantics', () => {
  it('SubscriptionAutoRefreshCoordinator orders fairly, avoids starving other sources after unchanged metadata update, and deduplicates manual/auto', () => {
    let fakeNow = 10_000_000_000;
    const coord = new SubAutoRefreshMod.SubscriptionAutoRefreshCoordinator(() => fakeNow);
    const storage = new MemoryStorage();
    const vault = new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend());
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const c1 = makeCand('A-1', '198.51.100.1', 443, '11111111-1111-4111-8111-111111111111');
    const c2 = makeCand('B-1', '198.51.100.2', 443, '22222222-2222-4222-8222-222222222222');
    store.commitSubscriptionImport('Sub A', 'https://sub-a.example.com/feed', true, [c1]);
    store.commitSubscriptionImport('Sub B', 'https://sub-b.example.com/feed', true, [c2]);
    const subs = store.listSubscriptions();
    assert.equal(subs.length, 2);
    store.setSubscriptionAutoRefresh(subs[0].sourceId, true, 24);
    store.setSubscriptionAutoRefresh(subs[1].sourceId, true, 24);

    // Move clock forward 30h -> both sources due
    fakeNow = Date.now() + 30 * 3600 * 1000;
    const due1 = coord.findDueSubscriptions(store.listSubscriptions(), true, true, true);
    assert.equal(due1.length, 2);

    // Source A checks cleanly with 0 node changes -> updates lastAutoRefreshCheckedAtMs + quota independently
    const okMeta = store.updateSubscriptionMetadataOnly(
      due1[0].sourceId,
      { uploadBytes: 1024, downloadBytes: 2048, totalBytes: 1024 * 1024 * 1024, expireAtSec: 1893456000 },
      fakeNow
    );
    assert.equal(okMeta, true);
    const updatedSubA = store.getSubscriptionMeta(due1[0].sourceId);
    assert.equal(updatedSubA.lastAutoRefreshCheckedAtMs, fakeNow);
    assert.equal(updatedSubA.totalBytes, 1024 * 1024 * 1024);

    // Immediately re-query due list -> Source A is NO LONGER due; Source B is now first (zero starvation!)
    const due2 = coord.findDueSubscriptions(store.listSubscriptions(), true, true, true);
    assert.equal(due2.length, 1);
    assert.equal(due2[0].sourceId, due1[1].sourceId);

    // Manual & Auto deduplication share inFlightSourceIds
    assert.equal(coord.tryBeginManualRefresh(due2[0].sourceId), true);
    assert.equal(coord.tryBeginRefresh(due2[0].sourceId), -1, 'Auto refresh must not overlap manual refresh for same source');
    coord.finishManualRefresh(due2[0].sourceId, true);
    assert.ok(coord.tryBeginRefresh(due2[0].sourceId) >= 0);
  });

  it('ProfileStore.computeSubscriptionRefreshDiff reports affectsSelectedProfile and affectedProfileIds strictly for real edits or removals', () => {
    const storage = new MemoryStorage();
    const vault = new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend());
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const n1 = makeCand('Node-Primary', '198.51.100.10', 443, '11111111-1111-4111-8111-aaaaaaaaaaaa');
    const n2 = makeCand('Node-AppBound', '198.51.100.11', 443, '22222222-2222-4222-8222-bbbbbbbbbbbb');
    const n3 = makeCand('Node-New', '198.51.100.12', 443, '33333333-3333-4333-8333-cccccccccccc');
    store.commitSubscriptionImport('Airport', 'https://airport.example.com/sub', true, [n1, n2]);
    const subId = store.listSubscriptions()[0].sourceId;
    const profiles = store.listProfiles('', 'recent', false);
    const primaryMeta = profiles.find((p) => p.name === 'Node-Primary');
    const boundMeta = profiles.find((p) => p.name === 'Node-AppBound');
    store.selectProfile(primaryMeta.profileId);

    // Case 1: Only adding n3 while n1 & n2 are completely unchanged -> affectsSelectedProfile MUST be false, affectedProfileIds MUST be empty!
    const diffAddOnly = store.computeSubscriptionRefreshDiff(subId, [n1, n2, n3]);
    assert.equal(diffAddOnly.addedCount, 1);
    assert.equal(diffAddOnly.updatedCount, 0);
    assert.equal(diffAddOnly.removedCount, 0);
    assert.equal(diffAddOnly.affectsSelectedProfile, false, 'Unchanged selected node in same sub must NOT be marked affected');
    assert.deepEqual(diffAddOnly.affectedProfileIds, [], 'Unchanged app-bound nodes must NOT be marked affected');

    // Case 2: Removing n2 while n1 is untouched -> affectsSelectedProfile is false, ONLY n2 is in removedProfileIds/affectedProfileIds
    const diffRemoveBound = store.computeSubscriptionRefreshDiff(subId, [n1]);
    assert.equal(diffRemoveBound.affectsSelectedProfile, false);
    assert.equal(diffRemoveBound.selectedProfileWillBeRemoved, false);
    assert.deepEqual(diffRemoveBound.removedProfileIds, [boundMeta.profileId]);
    assert.deepEqual(diffRemoveBound.affectedProfileIds, [boundMeta.profileId]);

    // Case 3: Modifying n1 secret credential while keeping dedupHash -> affectsSelectedProfile is true and updatedProfileIds contains n1
    const n1Edited = makeCand('Node-Primary', '198.51.100.10', 443, '11111111-9999-4999-8999-zzzzzzzzzzzz');
    n1Edited.dedupHash = n1.dedupHash;
    const diffSecretChange = store.computeSubscriptionRefreshDiff(subId, [n1Edited, n2]);
    assert.equal(diffSecretChange.updatedCount, 1);
    assert.equal(diffSecretChange.affectsSelectedProfile, true);
    assert.deepEqual(diffSecretChange.updatedProfileIds, [primaryMeta.profileId]);
  });

  it('BatchLatencyTestCoordinator rapid cancel + immediate restart aborts underlying sockets, caps cross-batch concurrency, and protects newer progress', async () => {
    const coord = new BatchLatencyMod.BatchLatencyTestCoordinator(2);
    const abortedSockets = [];
    const resolvers = [];

    const makeSlowProbe = (tag) => (pid, _runId, cancelToken) => new Promise((resolve) => {
      let done = false;
      const finish = (out) => {
        if (done) return;
        done = true;
        resolve(out);
      };
      if (cancelToken) {
        cancelToken.onCancel(() => {
          abortedSockets.push(`${tag}:${pid}`);
          // Simulate brief socket close teardown before resolving so overlap is tested!
          setTimeout(() => finish({ reachable: false, latencyMs: -1, errorMessage: 'cancelled' }), 15);
        });
      }
      resolvers.push(() => finish({ reachable: true, latencyMs: 42 }));
    });

    const targetsA = [
      { profileId: 'a1', label: 'A1', sourceId: 's1' },
      { profileId: 'a2', label: 'A2', sourceId: 's1' },
      { profileId: 'a3', label: 'A3', sourceId: 's1' }
    ];
    const targetsB = [
      { profileId: 'b1', label: 'B1', sourceId: 's2' },
      { profileId: 'b2', label: 'B2', sourceId: 's2' },
      { profileId: 'b3', label: 'B3', sourceId: 's2' }
    ];

    const runAPromise = coord.runBatch(targetsA, 'Group A', makeSlowProbe('A'));
    await new Promise((r) => setTimeout(r, 5));

    // Cancel Run A and IMMEDIATELY start Run B before Run A's sockets finish closing!
    coord.cancel('user_cancelled');
    assert.ok(abortedSockets.length >= 1, 'Cancel must immediately trigger cancelToken on active sockets');

    const runBPromise = coord.runBatch(targetsB, 'Group B', async (_pid) => {
      await new Promise((r) => setTimeout(r, 25));
      return { reachable: true, latencyMs: 30 };
    });

    // Run A finishes unwinding while Run B is still running
    const resA = await runAPromise;
    assert.equal(resA.cancelled, true);
    assert.equal(coord.isRunning(), true, 'Late completion of cancelled Run A MUST NOT clear Run B running state');
    assert.equal(coord.getProgress().scopeLabel, 'Group B');

    const resB = await runBPromise;
    assert.equal(resB.cancelled, false);
    assert.equal(resB.reachableCount, 3);
    assert.equal(coord.isRunning(), false);
    assert.ok(
      coord.getPeakGlobalConcurrencyObserved() <= 2,
      `Cross-batch global concurrency exceeded limit: ${coord.getPeakGlobalConcurrencyObserved()}`
    );
  });

  it('Clash parser preserves DOMAIN vs DOMAIN-SUFFIX semantics, rejects unknown/relay targets, and SplitTunnelStore rolls back atomically on error', () => {
    const yaml = [
      'proxies:',
      '  - { name: "SG-01", type: trojan, server: 198.51.100.55, port: 443, password: "secret", sni: "sg.example.com" }',
      'proxy-groups:',
      '  - name: "MyProxy"',
      '    type: select',
      '    proxies:',
      '      - SG-01',
      '  - name: "BadRelay"',
      '    type: relay',
      '    proxies:',
      '      - SG-01',
      'rules:',
      '  - DOMAIN,exact-only.example.org,MyProxy',
      '  - DOMAIN-SUFFIX,suffix-wide.example.org,PROXY',
      '  - DOMAIN,direct-host.example.cn,DIRECT',
      '  - DOMAIN-SUFFIX,corp-cn.example.cn,DIRECT',
      '  - DOMAIN-SUFFIX,unknown-target.example.net,MYSTERY_POLICY',
      '  - DOMAIN-SUFFIX,relay-target.example.net,BadRelay',
      '  - MATCH,MyProxy'
    ].join('\n');

    const compatDefault = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(yaml);
    assert.deepEqual(
      compatDefault.importableProxyExactDomains,
      [],
      'Rules targeting Clash select proxy-group MyProxy must default to skipped until user explicitly remaps'
    );
    const myProxyGroup = compatDefault.groups.find((g) => g.name === 'MyProxy');
    assert.ok(myProxyGroup && myProxyGroup.requiresGroupRemap === true && myProxyGroup.appliedRemap === 'skip');

    // Explicit per-group remap unlocks MyProxy -> follow_primary while BadRelay remains rejected
    const compat = AirportParserMod.AirportSubscriptionParser.reconcileClashCompatibilityWithExisting(
      compatDefault,
      [],
      [],
      [],
      [],
      [
        { groupName: 'MyProxy', remap: 'follow_primary' },
        { groupName: 'BadRelay', remap: 'follow_primary' }
      ]
    );
    assert.deepEqual(compat.importableProxyExactDomains, ['exact-only.example.org']);
    assert.deepEqual(compat.importableProxyDomains, ['suffix-wide.example.org']);
    assert.deepEqual(compat.importableDirectExactDomains, ['direct-host.example.cn']);
    assert.deepEqual(compat.importableDirectDomains, ['corp-cn.example.cn']);

    const unknownRule = compat.rules.find((r) => r.pattern === 'unknown-target.example.net');
    assert.equal(unknownRule.mappedAction, 'unsupported', 'Unknown Clash target must NOT be mapped to proxy');
    assert.equal(unknownRule.importable, false);

    const relayRule = compat.rules.find((r) => r.pattern === 'relay-target.example.net');
    assert.equal(relayRule.mappedAction, 'unsupported', 'Unsupported relay group target must NOT be mapped even if remap attempted');
    assert.equal(relayRule.importable, false);

    // Verify SmartRoutingRules & sing-box config distinguish exact DOMAIN vs DOMAIN-SUFFIX
    const svcDoc = SmartRoutingMod.SmartRoutingRules.createBuiltinServiceGroups();
    const sel = {
      routingPolicy: 'designated_only',
      enabledServiceIds: [],
      userDirectDomains: compat.importableDirectDomains,
      userProxyDomains: compat.importableProxyDomains,
      userDirectExactDomains: compat.importableDirectExactDomains,
      userProxyExactDomains: compat.importableProxyExactDomains,
      enableIpv6Rules: true
    };
    assert.equal(SmartRoutingMod.SmartRoutingRules.evaluateTarget('exact-only.example.org', sel, svcDoc).outbound, 'proxy');
    assert.equal(
      SmartRoutingMod.SmartRoutingRules.evaluateTarget('sub.exact-only.example.org', sel, svcDoc).outbound,
      'direct',
      'Exact DOMAIN proxy rule must NOT match subdomains'
    );
    assert.equal(SmartRoutingMod.SmartRoutingRules.evaluateTarget('sub.suffix-wide.example.org', sel, svcDoc).outbound, 'proxy');
    assert.equal(SmartRoutingMod.SmartRoutingRules.evaluateTarget('direct-host.example.cn', sel, svcDoc).outbound, 'direct');

    const built = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      {
        profileId: 'p1',
        label: 'SG-01',
        protocol: 'trojan',
        server: '198.51.100.55',
        serverPort: 443,
        credential: 'secret',
        tlsEnabled: true,
        serverName: 'sg.example.com',
        cipherMethod: 'none',
        alterId: 0
      },
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: 'ALLOW_LIST', splitBundleNames: [] },
      sel,
      svcDoc
    );
    assert.equal(built.valid, true);
    const parsedCfg = JSON.parse(built.configJson);
    const exactProxyRule = parsedCfg.route.rules.find((r) => Array.isArray(r.domain) && r.domain.includes('exact-only.example.org'));
    assert.ok(exactProxyRule && exactProxyRule.outbound === 'proxy', 'sing-box route must emit exact domain rule for Clash DOMAIN');
    const suffixProxyRule = parsedCfg.route.rules.find((r) => Array.isArray(r.domain_suffix) && r.domain_suffix.includes('suffix-wide.example.org'));
    assert.ok(suffixProxyRule && suffixProxyRule.outbound === 'proxy', 'sing-box route must emit domain_suffix rule for Clash DOMAIN-SUFFIX');

    // Atomic rollback in SplitTunnelStore on invalid domain OR persist failure
    const storeStorage = new MemoryStorage();
    const splitStore = new SplitTunnelStoreMod.SplitTunnelStore(storeStorage, svcDoc);
    const badRes = splitStore.importClashDomainRulesAtomically(['good.example.com'], ['bad domain!'], ['exact.example.com'], []);
    assert.equal(badRes.ok, false);
    assert.equal(badRes.rolledBack, true);
    assert.deepEqual(splitStore.getUserDirectDomains(), []);
    assert.deepEqual(splitStore.getUserDirectExactDomains(), []);

    storeStorage.failWrites = true;
    const diskFailRes = splitStore.importClashDomainRulesAtomically(
      compat.importableDirectDomains,
      compat.importableProxyDomains,
      compat.importableDirectExactDomains,
      compat.importableProxyExactDomains
    );
    assert.equal(diskFailRes.ok, false);
    assert.equal(diskFailRes.rolledBack, true);
    assert.deepEqual(splitStore.getUserDirectDomains(), [], 'Failed persist must roll back 100% of imported rules');
    assert.deepEqual(splitStore.getUserProxyExactDomains(), []);

    storeStorage.failWrites = false;
    const okRes = splitStore.importClashDomainRulesAtomically(
      compat.importableDirectDomains,
      compat.importableProxyDomains,
      compat.importableDirectExactDomains,
      compat.importableProxyExactDomains
    );
    assert.equal(okRes.ok, true);
    assert.equal(okRes.addedProxyExactCount, 1);
    assert.deepEqual(splitStore.getUserProxyExactDomains(), ['exact-only.example.org']);
  });
});
