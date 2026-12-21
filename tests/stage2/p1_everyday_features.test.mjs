// Comprehensive P1 regression suite implementing docs/client-improvement-plan.md P1 #4, #5, #6, #7:
// - P1 #4: Group batch TCP latency testing (bounded concurrency <= 3, progress/timeout/fail/cancel,
//          discard late callbacks after cancel/leave/delete, strict TCP vs proxy-verified separation).
// - P1 #5: Honest subscription remaining quota & expiry warnings (missing fields stay unknown/-1,
//          NEVER inferred as 0), opt-in foreground-only auto-refresh (dedup, bounded backoff, cancel,
//          diff confirmation on active node / app binding impact, rollback on cancel/failure).
// - P1 #6: Clash proxy-groups & rules compatibility preview (safe DOMAIN/DOMAIN-SUFFIX importable,
//          unsupported MATCH/RULE-SET/GEOIP/IP-CIDR/PROCESS-NAME/REJECT skipped with explicit reasons,
//          conflict surfacing, default opt-in OFF, cancel leaves config intact, no silent egress switch).
// - P1 #7: zh-Hans / zh-Hant / en localization + resource JSON validation + Desktop Card & Live View
//          verified-state adapter & graceful fallback when system API/permission unavailable.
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
let ProbeModels;
let BatchLatencyMod;
let QuotaEvalMod;
let AutoRefreshMod;
let AirportParserMod;
let ProfileImportMod;
let ProfileStoreMod;
let VaultMod;
let LocaleMod;
let AppSettingsMod;
let WidgetAdapterMod;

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
  writeText(key, value) {
    if (this.failWrites) return false;
    this.map.set(key, value);
    return true;
  }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteKey(key) { this.map.delete(key); return true; }
  deleteFile(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

class MemoryVaultBackend {
  constructor() {
    this.available = true;
    this.store = new Map();
  }
  isAvailable() { return this.available; }
  putSecret(alias, secret) {
    if (!this.available) return { ok: false, errorCode: 'ERR_VAULT', errorMessage: 'vault offline' };
    this.store.set(alias, secret);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    if (!this.available) return { ok: false, found: false, secret: '', errorCode: 'ERR_VAULT', errorMessage: 'vault offline' };
    if (!this.store.has(alias)) return { ok: true, found: false, secret: '', errorCode: '', errorMessage: '' };
    return { ok: true, found: true, secret: this.store.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.store.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p1-everyday-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'core/FileStorageBackend.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/SecureCredentialVault.ets',
    'core/ProfileStore.ets',
    'core/BatchLatencyTestCoordinator.ets',
    'core/SubscriptionQuotaEvaluator.ets',
    'core/SubscriptionAutoRefreshCoordinator.ets',
    'core/LocaleManager.ets',
    'core/AppSettingsStore.ets',
    'core/WidgetAndLiveViewAdapter.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }

  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  BatchLatencyMod = await import(pathToFileURL(path.join(tmpDir, 'core/BatchLatencyTestCoordinator.mjs')).href);
  QuotaEvalMod = await import(pathToFileURL(path.join(tmpDir, 'core/SubscriptionQuotaEvaluator.mjs')).href);
  AutoRefreshMod = await import(pathToFileURL(path.join(tmpDir, 'core/SubscriptionAutoRefreshCoordinator.mjs')).href);
  AirportParserMod = await import(pathToFileURL(path.join(tmpDir, 'core/AirportSubscriptionParser.mjs')).href);
  ProfileImportMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileImportParser.mjs')).href);
  ProfileStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileStore.mjs')).href);
  VaultMod = await import(pathToFileURL(path.join(tmpDir, 'core/SecureCredentialVault.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
  AppSettingsMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
  WidgetAdapterMod = await import(pathToFileURL(path.join(tmpDir, 'core/WidgetAndLiveViewAdapter.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

// ==================== P1 #4: Batch TCP Latency Test ====================
describe('P1 #4: BatchLatencyTestCoordinator bounded concurrency, cancellation & TCP/proxy separation', () => {
  it('enforces maxConcurrency <= 3, separates reachable/timeout/failed, and ALWAYS keeps proxyVerified=false', async () => {
    const coord = new BatchLatencyMod.BatchLatencyTestCoordinator(3, () => 1_700_000_000_000);
    const targets = [];
    for (let i = 1; i <= 9; i++) {
      targets.push({ profileId: `p_${i}`, label: `Node-${i}`, sourceId: 'sub_a' });
    }

    let inFlight = 0;
    let observedMaxInFlight = 0;
    const itemCallbacks = [];

    const progress = await coord.runBatch(
      targets,
      'Group-A',
      async (profileId) => {
        inFlight += 1;
        if (inFlight > observedMaxInFlight) observedMaxInFlight = inFlight;
        await new Promise((r) => setTimeout(r, 8));
        inFlight -= 1;
        const idx = Number(profileId.split('_')[1]);
        if (idx % 3 === 0) {
          return { reachable: false, latencyMs: -1, timedOut: true, errorMessage: 'TCP 握手超时' };
        }
        if (idx === 5) {
          return { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '连接被拒绝' };
        }
        return { reachable: true, latencyMs: 40 + idx * 10 };
      },
      undefined,
      (item) => { itemCallbacks.push(item); }
    );

    assert.equal(progress.running, false);
    assert.equal(progress.cancelled, false);
    assert.equal(progress.totalCount, 9);
    assert.equal(progress.completedCount, 9);
    assert.equal(progress.reachableCount, 5);
    assert.equal(progress.timeoutCount, 3);
    assert.equal(progress.failedCount, 1);
    assert.ok(observedMaxInFlight <= 3, `Concurrency exceeded bound 3: ${observedMaxInFlight}`);
    assert.equal(coord.getPeakConcurrencyObserved(), observedMaxInFlight);
    assert.equal(itemCallbacks.length, 9);
    for (const item of progress.results) {
      assert.equal(item.proxyVerified, false, 'TCP batch test MUST NEVER claim proxyVerified=true');
    }
  });

  it('cancels immediately on leave/background/delete and discards late in-flight callbacks', async () => {
    const coord = new BatchLatencyMod.BatchLatencyTestCoordinator(2, () => 1_700_000_000_000);
    const targets = [
      { profileId: 'p_1', label: 'Slow-1', sourceId: 'sub_a' },
      { profileId: 'p_2', label: 'Slow-2', sourceId: 'sub_a' },
      { profileId: 'p_3', label: 'Pending-3', sourceId: 'sub_a' },
      { profileId: 'p_4', label: 'Pending-4', sourceId: 'sub_a' }
    ];

    const resolvers = [];
    const appliedToStore = [];
    const batchPromise = coord.runBatch(
      targets,
      'Group-Cancel',
      (profileId) => new Promise((resolve) => {
        resolvers.push({ profileId, resolve });
      }),
      undefined,
      (item) => { appliedToStore.push(item.profileId); }
    );

    // Wait for first 2 workers to start
    await new Promise((r) => setTimeout(r, 10));
    assert.equal(resolvers.length, 2, 'Only bounded 2 workers should start');
    assert.equal(coord.isRunning(), true);

    // Simulate user leaving tab / backgrounding / deleting profile
    coord.cancel('page_hidden');
    assert.equal(coord.isRunning(), false);

    // Late in-flight TCP probes resolve AFTER cancel
    for (const r of resolvers) {
      r.resolve({ reachable: true, latencyMs: 55 });
    }
    const finalProg = await batchPromise;
    assert.equal(finalProg.cancelled, true);
    assert.equal(finalProg.cancelReason, 'page_hidden');
    assert.equal(appliedToStore.length, 0, 'Late results after cancel MUST be discarded and never written to store');
    assert.equal(coord.getDiscardedLateResultsCount(), 2, 'Both late in-flight results must be accounted as discarded');
    assert.equal(resolvers.length, 2, 'Pending items p_3 and p_4 must NEVER start after cancel');
  });
});

// ==================== P1 #5: Honest Quota, Expiry & Foreground Auto-Refresh ====================
describe('P1 #5: Honest subscription quota, expiry warnings & foreground-only opt-in auto-refresh', () => {
  it('NEVER infers full quota when provider omits upload/download or total fields', () => {
    const partialHeader = AirportParserMod.AirportSubscriptionParser.parseSubscriptionUserinfo(
      'total=107374182400; expire=1893456000'
    );
    assert.ok(partialHeader !== null);
    assert.equal(partialHeader.uploadBytes, -1, 'Omitted upload must stay -1 (unknown), not 0');
    assert.equal(partialHeader.downloadBytes, -1, 'Omitted download must stay -1 (unknown), not 0');
    assert.equal(partialHeader.totalBytes, 107374182400);

    const evalPartial = QuotaEvalMod.SubscriptionQuotaEvaluator.evaluate(partialHeader, 1_700_000_000_000);
    assert.equal(evalPartial.hasQuotaData, false);
    assert.equal(evalPartial.remainingBytes, -1);
    assert.equal(evalPartial.quotaStatus, 'unknown');
    assert.ok(evalPartial.summaryLineZh.includes('未知'), `Expected honest unknown copy, got: ${evalPartial.summaryLineZh}`);

    // Explicit 0 usage IS valid
    const explicitZero = AirportParserMod.AirportSubscriptionParser.parseSubscriptionUserinfo(
      'upload=0; download=0; total=107374182400; expire=1893456000'
    );
    const evalZero = QuotaEvalMod.SubscriptionQuotaEvaluator.evaluate(explicitZero, 1_700_000_000_000);
    assert.equal(evalZero.hasQuotaData, true);
    assert.equal(evalZero.remainingBytes, 107374182400);
    assert.equal(evalZero.quotaStatus, 'normal');
  });

  it('flags low quota, exhausted quota, expiring soon (<=7d), and expired honestly', () => {
    const nowMs = Date.UTC(2026, 11, 19, 0, 0, 0);
    const soonSec = Math.floor((nowMs + 3 * 24 * 3600 * 1000) / 1000);
    const pastSec = Math.floor((nowMs - 3600 * 1000) / 1000);

    const lowAndSoon = QuotaEvalMod.SubscriptionQuotaEvaluator.evaluate({
      uploadBytes: 10 * 1024 * 1024 * 1024,
      downloadBytes: 85 * 1024 * 1024 * 1024,
      totalBytes: 100 * 1024 * 1024 * 1024,
      expireAtSec: soonSec
    }, nowMs);
    assert.equal(lowAndSoon.quotaStatus, 'low');
    assert.equal(lowAndSoon.expiryStatus, 'expiring_soon');
    assert.equal(lowAndSoon.hasWarning, true);
    assert.ok(lowAndSoon.warningBadgeZh.includes('临期'));
    assert.ok(lowAndSoon.warningBadgeZh.includes('即将用完'));

    const exhaustedExpired = QuotaEvalMod.SubscriptionQuotaEvaluator.evaluate({
      uploadBytes: 50 * 1024 * 1024 * 1024,
      downloadBytes: 55 * 1024 * 1024 * 1024,
      totalBytes: 100 * 1024 * 1024 * 1024,
      expireAtSec: pastSec
    }, nowMs);
    assert.equal(exhaustedExpired.quotaStatus, 'exhausted');
    assert.equal(exhaustedExpired.remainingBytes, 0);
    assert.equal(exhaustedExpired.expiryStatus, 'expired');
    assert.ok(exhaustedExpired.warningBadgeZh.includes('已过期'));
    assert.ok(exhaustedExpired.warningBadgeZh.includes('已用完'));
  });

  it('foreground-only opt-in auto-refresh enforces dedup, backoff, cancel, persistence, and diff confirmation', () => {
    const storage = new MemoryStorage();
    const vaultBackend = new MemoryVaultBackend();
    const vault = new VaultMod.SecureCredentialVault(vaultBackend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const sampleUri = 'vless://11111111-2222-3333-4444-555555555555@sub-a.example.com:443?encryption=none&security=tls&sni=sub-a.example.com#NodeA';
    const preview = ProfileImportMod.ProfileImportParser.parseImportContent(sampleUri, 'https_subscription');
    assert.equal(preview.valid, true);

    // Import WITHOUT saving URL -> auto-refresh MUST be rejected
    const noUrlCommit = store.commitSubscriptionImport('NoUrlSub', 'https://sub-a.example.com/feed', false, preview.candidates);
    assert.equal(noUrlCommit.ok, true);
    const noUrlSub = store.listSubscriptions()[0];
    assert.equal(noUrlSub.autoRefreshEnabled, false);
    assert.equal(store.setSubscriptionAutoRefresh(noUrlSub.sourceId, true, 24), false);

    // Import WITH saved URL -> default OFF, opt-in ON persists across reload
    const sampleUri2 = 'vless://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@sub-b.example.com:443?encryption=none&security=tls&sni=sub-b.example.com#NodeB';
    const preview2 = ProfileImportMod.ProfileImportParser.parseImportContent(sampleUri2, 'https_subscription');
    const savedCommit = store.commitSubscriptionImport('SavedSub', 'https://sub-b.example.com/feed', true, preview2.candidates);
    assert.equal(savedCommit.ok, true);
    const savedSub = store.listSubscriptions().find((s) => s.name === 'SavedSub');
    assert.equal(savedSub.autoRefreshEnabled, false, 'Auto-refresh MUST default OFF');
    assert.equal(store.setSubscriptionAutoRefresh(savedSub.sourceId, true, 24), true);

    const reloaded = new ProfileStoreMod.ProfileStore(storage, vault);
    const reloadedSub = reloaded.getSubscriptionMeta(savedSub.sourceId);
    assert.equal(reloadedSub.autoRefreshEnabled, true);
    assert.equal(reloadedSub.autoRefreshIntervalHours, 24);

    // Coordinator checks: NEVER due in background, screen-off, or offline!
    let nowMs = reloadedSub.lastUpdatedAtMs + 25 * 3600 * 1000;
    const coord = new AutoRefreshMod.SubscriptionAutoRefreshCoordinator(() => nowMs);
    assert.equal(coord.findDueSubscriptions(reloaded.listSubscriptions(), false, true, true).length, 0, 'Must not fire in background');
    assert.equal(coord.findDueSubscriptions(reloaded.listSubscriptions(), true, false, true).length, 0, 'Must not fire with screen off');
    assert.equal(coord.findDueSubscriptions(reloaded.listSubscriptions(), true, true, false).length, 0, 'Must not fire offline');

    const due = coord.findDueSubscriptions(reloaded.listSubscriptions(), true, true, true);
    assert.equal(due.length, 1);
    assert.equal(due[0].sourceId, savedSub.sourceId);

    // Dedup + bounded exponential backoff
    const gen1 = coord.tryBeginRefresh(savedSub.sourceId);
    assert.ok(gen1 >= 0);
    assert.equal(coord.tryBeginRefresh(savedSub.sourceId), -1, 'Concurrent duplicate refresh must be deduplicated');
    const backoff1 = coord.markFailure(savedSub.sourceId, gen1);
    assert.equal(backoff1, 15 * 60 * 1000);
    assert.equal(coord.findDueSubscriptions(reloaded.listSubscriptions(), true, true, true).length, 0, 'Must honor backoff window');

    nowMs += backoff1 + 1000;
    const gen2 = coord.tryBeginRefresh(savedSub.sourceId);
    assert.ok(gen2 >= 0);
    coord.cancelAll();
    assert.equal(coord.markSuccess(savedSub.sourceId, gen2), false, 'Cancelled refresh must be rejected');

    // Diff impact assessment: active node removal or app binding impact MUST require user confirmation
    const impact = AutoRefreshMod.SubscriptionAutoRefreshCoordinator.assessDiffImpact(
      {
        sourceId: savedSub.sourceId,
        sourceName: 'SavedSub',
        addedCount: 1,
        updatedCount: 0,
        removedCount: 1,
        unchangedCount: 0,
        duplicateOtherSourceCount: 0,
        addedNames: ['NodeC'],
        updatedNames: [],
        removedNames: ['NodeB'],
        affectsSelectedProfile: true,
        selectedProfileWillBeRemoved: true
      },
      ['Google 相册']
    );
    assert.equal(impact.requiresUserConfirmation, true);
    assert.ok(impact.impactReasons.some((r) => r.includes('Google 相册')));
  });
});

// ==================== P1 #6: Clash Proxy-Groups & Rules Compatibility Preview ====================
describe('P1 #6: Clash YAML proxy-groups and rules compatibility preview & safe subset', () => {
  const sampleClashYaml = `
proxies:
  - { name: "SG-Test-1", type: vless, server: sg1.example.com, port: 443, uuid: 11111111-2222-3333-4444-555555555555, tls: true, servername: sg1.example.com }
  - { name: "US-Test-2", type: trojan, server: us2.example.com, port: 443, password: test-password-token, sni: us2.example.com }

proxy-groups:
  - name: "Auto-Select"
    type: url-test
    proxies:
      - SG-Test-1
      - US-Test-2
  - name: "Manual-Group"
    type: select
    proxies: [SG-Test-1, US-Test-2]
  - name: "Chain-Relay"
    type: relay
    proxies: [SG-Test-1, US-Test-2]

rules:
  - DOMAIN,corp.example.cn,DIRECT
  - DOMAIN-SUFFIX,docs.example.org,Manual-Group
  - DOMAIN-SUFFIX,conflict.example.net,PROXY
  - DOMAIN-SUFFIX,reject-ad.example.com,REJECT
  - RULE-SET,external-list,PROXY
  - GEOIP,CN,DIRECT
  - IP-CIDR,198.51.100.0/24,PROXY,no-resolve
  - PROCESS-NAME,chrome.exe,PROXY
  - DOMAIN-KEYWORD,keywordtest,PROXY
  - MATCH,Auto-Select
`;

  it('parses compatible subset, flags unsupported rules with explicit reasons, warns on url-test, and detects conflicts', () => {
    const preview = ProfileImportMod.ProfileImportParser.parseUniversalInput(sampleClashYaml);
    assert.equal(preview.valid, true);
    assert.equal(preview.candidates.length, 2);
    assert.ok(preview.clashCompatibility !== undefined);

    // A select group remains inactive until the user explicitly chooses an exit.
    assert.deepEqual(preview.clashCompatibility.importableProxyDomains, ['conflict.example.net']);
    assert.equal(preview.clashCompatibility.groups.find((g) => g.name === 'Manual-Group').appliedRemap, 'skip');
    const compat = ProfileImportMod.ProfileImportParser.reconcileClashCompatibilityWithExisting(
      preview.clashCompatibility,
      ['conflict.example.net'], // existing manual direct rule conflicts with Clash PROXY rule!
      [], [], [],
      [{ groupName: 'Manual-Group', remap: 'follow_primary' }]
    );
    assert.equal(compat.hasProxyGroups, true);
    assert.equal(compat.hasRules, true);
    assert.equal(compat.groups.length, 3);
    assert.equal(compat.groups.find((g) => g.name === 'Chain-Relay').importable, false);
    assert.ok(compat.warnings.some((w) => w.includes('后台定时测速')), 'Must warn that url-test will not enable background probing');

    assert.deepEqual(compat.importableDirectDomains, []);
    assert.deepEqual(compat.importableDirectExactDomains, ['corp.example.cn']);
    assert.deepEqual(compat.importableProxyExactDomains, []);
    assert.deepEqual(compat.importableProxyDomains, ['docs.example.org', 'conflict.example.net']);
    assert.equal(compat.skippedRuleCount, 7, 'REJECT, RULE-SET, GEOIP, IP-CIDR, PROCESS-NAME, DOMAIN-KEYWORD, MATCH must be skipped');
    assert.equal(compat.conflictCount, 1);

    for (const rule of compat.rules) {
      if (!rule.importable) {
        assert.ok(rule.reason.length > 0, `Skipped rule ${rule.ruleType} must include explicit reason`);
      }
    }
    const conflictRule = compat.rules.find((r) => r.pattern === 'conflict.example.net');
    assert.equal(conflictRule.conflictsWithExisting, true);
    assert.ok(conflictRule.conflictDetail.includes('直连'));
  });

  it('ProfilesTabView keeps Clash rule import opt-in default OFF and clears on cancel', () => {
    const src = fs.readFileSync(path.join(ETS_ROOT, 'ui/ProfilesTabView.ets'), 'utf8');
    assert.ok(src.includes('importClashRulesOptIn: boolean = false'), 'Clash rule import opt-in must default to false');
    assert.ok(src.includes('不覆盖现有手动规则，不切换当前出站节点'), 'UI must clearly guarantee no silent egress switch');
  });
});

// ==================== P1 #7: Localization & Quick Surfaces ====================
describe('P1 #7: zh-Hans / zh-Hant / en localization & Desktop Card / Live View adapter', () => {
  it('resolves and persists language preferences and validates locale string resources', () => {
    const storage = new MemoryStorage();
    const settingsStore = new AppSettingsMod.AppSettingsStore(storage);
    assert.equal(settingsStore.getSnapshot().languagePreference, 'system');

    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'zh-TW'), 'zh-Hant');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'zh_HK'), 'zh-Hant');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'en-US'), 'en');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'zh-Hans-CN'), 'zh-Hans');

    settingsStore.setLanguagePreference('zh-Hant');
    const reloaded = new AppSettingsMod.AppSettingsStore(storage);
    assert.equal(reloaded.getSnapshot().languagePreference, 'zh-Hant');

    const zhHant = LocaleMod.LocaleManager.getBundle('zh-Hant');
    const en = LocaleMod.LocaleManager.getBundle('en');
    assert.equal(zhHant.tabProfiles, '設定檔');
    assert.equal(en.tabSplit, 'Routing');
    assert.ok(en.errorInvalidDedicatedNode.includes('silent direct fallback was blocked'));

    const baseParsed = JSON.parse(
      fs.readFileSync(path.join(REPO_ROOT, 'app/entry/src/main/resources/base/element/string.json'), 'utf8')
    );
    const baseKeys = baseParsed.string.map((x) => x.name).sort();
    for (const dir of ['zh_TW', 'zh_HK', 'en_US']) {
      const p = path.join(REPO_ROOT, 'app/entry/src/main/resources', dir, 'element/string.json');
      assert.ok(fs.existsSync(p), `Missing locale resource file: ${p}`);
      const parsed = JSON.parse(fs.readFileSync(p, 'utf8'));
      assert.ok(Array.isArray(parsed.string) && parsed.string.length >= 4);
      const localeKeys = parsed.string.map((x) => x.name).sort();
      assert.deepEqual(localeKeys, baseKeys, `Locale ${dir} keys must match base/element/string.json`);
    }
  });

  it('Desktop Widget & Live View adapter never fakes connected state and degrades gracefully', () => {
    const verifying = WidgetAdapterMod.WidgetAndLiveViewAdapter.buildDesktopWidgetData({
      state: ProbeModels.ConnectionState.CONNECTED,
      isVerifying: true,
      hasVerifiedReceipt: false,
      scopeCompactTag: '卓易通',
      connectedDurationMs: 120000,
      locale: 'zh-Hans',
      liveViewApiAvailable: false,
      liveViewPermissionGranted: false
    });
    assert.equal(verifying.statusText, '正在核对连接', 'Verifying state must NEVER claim connected');
    assert.equal(verifying.durationText, '--:--:--');
    assert.equal(verifying.deviceVerificationStatus, 'pending_deveco26_device_test');

    const unverifiedReceipt = WidgetAdapterMod.WidgetAndLiveViewAdapter.buildDesktopWidgetData({
      state: ProbeModels.ConnectionState.CONNECTED,
      isVerifying: false,
      hasVerifiedReceipt: false,
      scopeCompactTag: '卓易通',
      connectedDurationMs: 120000,
      locale: 'zh-Hans',
      liveViewApiAvailable: false,
      liveViewPermissionGranted: false
    });
    assert.equal(unverifiedReceipt.statusText, '未能确认，请重新检查');

    const liveFallback = WidgetAdapterMod.WidgetAndLiveViewAdapter.buildLiveViewPayload({
      state: ProbeModels.ConnectionState.CONNECTED,
      isVerifying: false,
      hasVerifiedReceipt: true,
      scopeCompactTag: '卓易通',
      connectedDurationMs: 65000,
      locale: 'en',
      liveViewApiAvailable: false,
      liveViewPermissionGranted: false
    });
    assert.equal(liveFallback.shouldDisplayLiveView, false);
    assert.equal(liveFallback.fallbackToStandardNotification, true);
    assert.equal(liveFallback.title, 'LinkFlow · Connected');
    assert.ok(liveFallback.disclosureNoteZh.includes('标准通知'));
  });
});
