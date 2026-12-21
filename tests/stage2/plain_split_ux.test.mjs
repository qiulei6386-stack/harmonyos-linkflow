import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProbeModelsMod;
let SplitScopeFingerprintMod;
let ActiveScopeReceiptTrackerMod;
let SplitTunnelStoreMod;
let SmartRoutingRulesMod;
let SplitPlainLanguagePresenterMod;

const SELF_BUNDLE = JSON.parse(
  fs.readFileSync(path.join(REPO_ROOT, 'app', 'AppScope', 'app.json5'), 'utf8')
).app.bundleName;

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

class MemoryStorage {
  constructor() {
    this.map = new Map();
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, content) {
    this.map.set(key, content);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
  }
}

function assertNoForbiddenJargon(text, contextLabel) {
  const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
  const hit = SplitPlainLanguagePresenter.findForbiddenJargon(text);
  assert.equal(hit, '', `Forbidden technical jargon "${hit}" found in ${contextLabel}: ${text}`);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-plain-split-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  const fpPath = transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  const rulesPath = transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const receiptPath = transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const presenterPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);

  ProbeModelsMod = await import(pathToFileURL(probePath).href);
  SplitScopeFingerprintMod = await import(pathToFileURL(fpPath).href);
  ActiveScopeReceiptTrackerMod = await import(pathToFileURL(receiptPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  SmartRoutingRulesMod = await import(pathToFileURL(rulesPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(presenterPath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. First-Time Browser Default Copy: Online, Offline, Unverifiable & Non-Default Accuracy', () => {
  test('Newcomer default shows exact plain Chinese online ("目前…") and offline ("连接后…"), never misleading all-traffic copy', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const apps = store.getAllApps();
    const map = store.getKnownBundleNameMap();

    // Online + verified receipt
    const online = SplitPlainLanguagePresenter.buildPlainSummary(res, true, true, apps, map);
    assert.equal(online.headline, '自动选择（推荐）');
    assert.equal(
      online.explanation,
      '目前只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。'
    );
    assert.equal(online.lifecycleBadge, '已为华为浏览器开启分流');
    assert.equal(online.isPureConservativeDefault, true);
    assertNoForbiddenJargon(online.explanation, 'online default');
    assertNoForbiddenJargon(online.managedAppsLine, 'online managedAppsLine');
    assertNoForbiddenJargon(online.routingBehaviorLine, 'online routingBehaviorLine');

    // Offline / disconnected
    const offline = SplitPlainLanguagePresenter.buildPlainSummary(res, false, false, apps, map);
    assert.equal(offline.headline, '自动选择（推荐）');
    assert.equal(
      offline.explanation,
      '连接后只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。'
    );
    assert.equal(offline.lifecycleBadge, '已选择，连接后生效');
    assertNoForbiddenJargon(offline.explanation, 'offline default');

    // Connected but receipt NOT yet verified
    const unverifiedLive = SplitPlainLanguagePresenter.buildPlainSummary(res, true, false, apps, map);
    assert.equal(unverifiedLive.isUnverifiable, true);
    assert.equal(unverifiedLive.lifecycleBadge, '未能确认，请重新检查');
    assert.ok(unverifiedLive.explanation.includes('暂时无法核实'));
    assert.equal(unverifiedLive.explanation.includes('目前只管华为浏览器'), false);
    assertNoForbiddenJargon(unverifiedLive.explanation, 'unverified live');
  });

  test('Non-default states (designated services, manual domain rules, all apps, empty allowlist) produce accurate plain sentences', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    // A. Browser-only + manual domain rule -> must NOT use pure default sentence
    const s1 = new SplitTunnelStore(new MemoryStorage());
    s1.addUserDomainException('docs.example.test', 'proxy', SELF_BUNDLE);
    const r1 = s1.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const p1 = SplitPlainLanguagePresenter.buildPlainSummary(r1, false, false, s1.getAllApps(), s1.getKnownBundleNameMap());
    assert.equal(p1.isPureConservativeDefault, false);
    assert.ok(p1.explanation.includes('1 条手动网站规则'));
    assert.ok(p1.explanation.includes('连接后只管华为浏览器'));
    assertNoForbiddenJargon(p1.explanation, 'manual domain rule');

    // B. designated_only without services -> honest warning that nothing routes via VPN yet
    const s2 = new SplitTunnelStore(new MemoryStorage());
    s2.setRoutingPolicy('designated_only', SELF_BUNDLE);
    const r2 = s2.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const p2 = SplitPlainLanguagePresenter.buildPlainSummary(r2, true, true, s2.getAllApps(), s2.getKnownBundleNameMap());
    assert.equal(p2.headline, '只让指定网站用 VPN');
    assert.ok(p2.explanation.includes('目前还没勾选指定网站'));
    assertNoForbiddenJargon(p2.explanation, 'designated_only empty');

    // C. ALL_APPS + overseas_proxy -> accurately mentions all third-party apps (全机)
    const s3 = new SplitTunnelStore(new MemoryStorage());
    s3.setMode(SplitTunnelMode.ALL_APPS, false, SELF_BUNDLE);
    s3.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const r3 = s3.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const p3 = SplitPlainLanguagePresenter.buildPlainSummary(r3, true, true, s3.getAllApps(), s3.getKnownBundleNameMap());
    assert.ok(p3.explanation.includes('目前管理手机上全部第三方应用（全机）'));
    assertNoForbiddenJargon(p3.explanation, 'ALL_APPS summary');

    // D. Empty ALLOW_LIST -> blocked honestly, never pretends all apps
    const s4 = new SplitTunnelStore(new MemoryStorage());
    s4.toggleAppSelection('com.huawei.hmos.browser', SELF_BUNDLE);
    const r4 = s4.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const p4 = SplitPlainLanguagePresenter.buildPlainSummary(r4, false, false, s4.getAllApps(), s4.getKnownBundleNameMap());
    assert.equal(r4.valid, false);
    assert.ok(p4.explanation.includes('没有选择任何应用'));
    assertNoForbiddenJargon(p4.explanation, 'empty allowlist');
  });
});

describe('Native app reference identities are opt-in and separate from scope', () => {
  for (const [name, alias, bundle] of [['QQ', '腾讯QQ', 'com.tencent.mqq'], ['微信', 'wx', 'com.tencent.wechat']]) {
    test(name + ' can use a reference without changing scope, and requires confirmation for VPN', () => {
      const storage = new MemoryStorage();
      const { SplitTunnelStore } = SplitTunnelStoreMod;
      const store = new SplitTunnelStore(storage);
      const before = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
      const item = store.searchCatalogApps(alias, 'all').find(r => r.candidate.name === name);
      const id = item.candidate.stableId;
      assert.equal(item.candidate.referenceBundleName, bundle);
      assert.equal(item.effectiveBundleName, '');
      assert.equal(store.enableReferenceIdentity(id, SELF_BUNDLE), '');
      const reopened = new SplitTunnelStore(storage);
      const selected = reopened.getPrimaryQuickShortcuts().find(r => r.candidate.stableId === id);
      assert.equal(selected.effectiveBundleName, bundle);
      assert.match(selected.installStateZh, /安装状态未知/);
      const unchanged = reopened.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.deepEqual(unchanged.trustedApplications, ['com.huawei.hmos.browser']);
      assert.equal(unchanged.candidateScopeFingerprint, before.candidateScopeFingerprint);
      assert.deepEqual(reopened.getAppExceptions(), []);
      const plan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
        selected, 'auto', unchanged, reopened.getAllApps());
      assert.match(plan.statusNotice, /实际流量是否经过 VPN 仍未核实/);
      assert.match(plan.safePlan.impactPreview, /替换原有范围/);
      const change = reopened.applySafeForceVpnPlanForCandidate(id, SELF_BUNDLE);
      assert.equal(change.requiresConfirmation, true);
      const pending = reopened.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.deepEqual(pending.trustedApplications, [bundle]);
      assert.equal(pending.routingPolicy, 'global_proxy');
      assert.equal(pending.valid, false);
      assert.equal(reopened.cancelPendingScopeExpansion(), true);
      const restored = new SplitTunnelStore(storage).resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.equal(restored.candidateScopeFingerprint, before.candidateScopeFingerprint);
      assert.deepEqual(restored.trustedApplications, before.trustedApplications);

      reopened.applySafeForceVpnPlanForCandidate(id, SELF_BUNDLE);
      reopened.setScopeExpansionConfirmed(true, SELF_BUNDLE);
      const confirmed = reopened.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.deepEqual(confirmed.trustedApplications, [bundle]);
      const rows = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
        confirmed, { isSessionActive: true, hasReceipt: true, hasPendingChanges: false },
        ProbeModelsMod.ConnectionState.CONNECTED);
      assert.equal(rows[0].statusBadge, '规则已下发');
      assert.match(rows[0].detailLine, /实际流量尚未核实/);
    });
  }

  test('No family, browser, web-service or self substitution, no mutation on write failure', () => {
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const candidates = store.getAppSearchEngine().getAllCandidates();
    assert.deepEqual(candidates.filter(c => c.referenceBundleName).map(c => c.name), ['QQ', '微信']);
    for (const name of ['QQ音乐', '企业微信', '华为浏览器', 'WhatsApp', 'Facebook', 'X']) {
      const id = candidates.find(c => c.name === name).stableId;
      assert.notEqual(store.enableReferenceIdentity(id, SELF_BUNDLE), '');
    }
    const unknown = store.searchCatalogApps('企业微信', 'all').find(r => r.candidate.name === '企业微信');
    const plan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      unknown, 'auto', store.resolveEffectiveSplitConfig(SELF_BUNDLE), store.getAllApps());
    assert.equal(plan.statusNotice, '暂时无法识别这个应用，设置还没生效');
    assert.notEqual(store.enableReferenceIdentity('cand_001_qq', 'com.tencent.mqq'), '');
    storage.writeTextAtomic = () => false;
    assert.match(store.enableReferenceIdentity('cand_001_qq', SELF_BUNDLE), /保存失败/);
    assert.equal(store.searchCatalogApps('QQ', 'all')[0].effectiveBundleName, '');
    assert.equal(storage.map.size, 0);
  });

  test('Opt-in preserves an existing confirmed scope, other overrides and manually configured rules', () => {
    const storage = new MemoryStorage();
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const store = new SplitTunnelStore(storage);
    store.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_001_qq', bundleName: 'com.example.hmos.qq', sourceZh: 'fixture' }], SELF_BUNDLE);
    store.addUserDomainException('docs.example.test', 'proxy', SELF_BUNDLE);
    store.applySafeForceVpnPlanForCandidate('cand_001_qq', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const before = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(before.valid, true);
    assert.match(store.enableReferenceIdentity('cand_001_qq', SELF_BUNDLE), /未覆盖/);
    assert.equal(store.enableReferenceIdentity('cand_002_weixin', SELF_BUNDLE), '');
    const after = new SplitTunnelStore(storage).resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(after.valid, true);
    assert.equal(after.candidateScopeFingerprint, before.candidateScopeFingerprint);
    assert.deepEqual(after.trustedApplications, ['com.example.hmos.qq']);
    assert.deepEqual(after.userProxyDomains, ['docs.example.test']);
  });

  test('Dormant intent stays inactive on reload and cannot be activated by opting into either identity', () => {
    const storage = new MemoryStorage();
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const old = new SplitTunnelStore(storage);
    old.setAppException('cand_001_qq', 'force_vpn', SELF_BUNDLE);
    const before = old.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const store = new SplitTunnelStore(storage);
    assert.match(store.enableReferenceIdentity('cand_001_qq', SELF_BUNDLE), /旧规则/);
    assert.equal(store.enableReferenceIdentity('cand_002_weixin', SELF_BUNDLE), '');
    const reload = new SplitTunnelStore(storage);
    assert.deepEqual(reload.getAppExceptions(), old.getAppExceptions());
    assert.equal(reload.searchCatalogApps('QQ', 'all')[0].effectiveBundleName, '');
    const after = reload.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(after.candidateScopeFingerprint, before.candidateScopeFingerprint);
    assert.deepEqual(after.trustedApplications, ['com.huawei.hmos.browser']);
  });
});

describe('2. Single-App Capability Gating: QQ (Unverified & CN-Conflict Safe Plan), WeChat, WhatsApp/ChatGPT/Google Web Rules', () => {
  test('QQ shows reference status and disables options before opt-in', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    const results = store.searchCatalogApps('QQ', 'all');
    const qq = results.find((r) => r.candidate.stableId === 'cand_001_qq');
    assert.ok(qq, 'QQ must be found by local search');

    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const plan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(qq, 'auto', res, store.getAllApps());

    assert.equal(plan.options.length, 3);
    assert.deepEqual(
      plan.options.map((o) => o.label),
      ['自动选择（推荐）', '总是用 VPN', '不用 VPN']
    );
    assert.equal(plan.options[0].enabled, true, '自动选择（推荐） must stay clickable');
    assert.equal(plan.options[1].enabled, false, 'Unverified QQ 总是用 VPN must NOT be clickable');
    assert.equal(plan.options[2].enabled, false, 'Unverified QQ 不用 VPN must NOT be clickable');
    assert.match(plan.statusNotice, /系统暂未查到本机安装状态/);
    assert.match(plan.feasibleNextStep, /先使用已核对的标识/);
    assertNoForbiddenJargon(plan.statusNotice, 'QQ unverified statusNotice');
    assertNoForbiddenJargon(plan.feasibleNextStep, 'QQ unverified nextStep');
    for (const opt of plan.options) {
      assertNoForbiddenJargon(opt.effectLine, `QQ unverified ${opt.policy}`);
    }
  });

  test('Verified QQ under CN-direct detects conflict honestly, refuses fake success, and offers user-confirmed safe plan without expanding to all apps', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    store.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_001_qq', bundleName: 'com.example.hmos.qq', sourceZh: 'device_test' }],
      SELF_BUNDLE
    );

    const qq = store.searchCatalogApps('QQ', 'all').find((r) => r.candidate.stableId === 'cand_001_qq');
    assert.ok(qq);
    const resBefore = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const planBefore = SplitPlainLanguagePresenter.evaluateAppOptionPlan(qq, 'auto', resBefore, store.getAllApps());

    assert.equal(planBefore.hasConflict, true);
    assert.equal(planBefore.options[1].enabled, false, 'Direct 总是用 VPN must not fake success under CN-direct conflict');
    assert.equal(planBefore.safePlan.available, true);
    assert.equal(planBefore.safePlan.actionKind, 'allow_list_all_vpn');
    assert.ok(planBefore.safePlan.impactPreview.includes('不会偷偷扩大到全部应用'));
    assertNoForbiddenJargon(planBefore.statusNotice, 'QQ conflict notice');
    assertNoForbiddenJargon(planBefore.safePlan.impactPreview, 'QQ safe plan preview');

    // User clicks the safe plan -> strictly ALLOW_LIST=[QQ] + global_proxy, NEVER ALL_APPS, and REQUIRES confirmation!
    const mut = store.applySafeForceVpnPlanForCandidate('cand_001_qq', SELF_BUNDLE);
    assert.equal(mut.ok, true);
    assert.equal(mut.requiresConfirmation, true, 'Safe plan must require explicit confirmation');

    const unconfirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(unconfirmed.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(unconfirmed.trustedApplications, ['com.example.hmos.qq']);
    assert.equal(unconfirmed.routingPolicy, 'global_proxy');
    assert.equal(unconfirmed.valid, false, 'Must block connect until user confirms expanded scope');

    // Expansion impact lines list human name "QQ", NEVER raw bundleName!
    const impactLines = SplitPlainLanguagePresenter.buildPlainExpansionImpactLines(
      unconfirmed,
      store.getAllApps(),
      SmartRoutingRulesMod.SmartRoutingRules.createBuiltinServiceGroups(),
      store.getKnownBundleNameMap()
    );
    assert.ok(impactLines.some((l) => l.includes('QQ')), 'Impact lines must name QQ explicitly');
    for (const l of impactLines) {
      assert.equal(l.includes('com.example.hmos.qq'), false, 'Impact lines must NEVER leak raw bundleName');
      assertNoForbiddenJargon(l, 'QQ expansion impact');
    }

    // Confirm -> becomes valid and honest plain summary reflects QQ only
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(confirmed.valid, true);
    assert.equal(confirmed.twoLayerAudit.effectiveCount, 1);
    const summary = SplitPlainLanguagePresenter.buildPlainSummary(
      confirmed,
      false,
      false,
      store.getAllApps(),
      store.getKnownBundleNameMap()
    );
    assert.ok(summary.explanation.includes('连接后只管 QQ'));
    assert.ok(summary.explanation.includes('其余 App 照常上网'));
    assertNoForbiddenJargon(summary.explanation, 'QQ confirmed summary');
  });

  test('WeChat "不用 VPN": honest when unverified under browser-only, and safe BYPASS_LIST switch when verified in ALL_APPS', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    // A. Unverified WeChat under default browser-only
    const s1 = new SplitTunnelStore(new MemoryStorage());
    const wx1 = s1.searchCatalogApps('wx', 'all').find((r) => r.candidate.stableId === 'cand_002_weixin');
    assert.ok(wx1, 'Search "wx" must find 微信');
    const p1 = SplitPlainLanguagePresenter.evaluateAppOptionPlan(wx1, 'auto', s1.resolveEffectiveSplitConfig(SELF_BUNDLE), s1.getAllApps());
    assert.equal(p1.options[2].enabled, false);
    assert.match(p1.statusNotice, /系统暂未查到本机安装状态/);
    assert.match(p1.feasibleNextStep, /先使用已核对的标识/);
    assertNoForbiddenJargon(p1.feasibleNextStep, 'WeChat unverified nextStep');

    // B. Verified WeChat under ALL_APPS -> safe plan switches to BYPASS_LIST excluding WeChat
    const s2 = new SplitTunnelStore(new MemoryStorage());
    s2.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_002_weixin', bundleName: 'com.example.hmos.wechat', sourceZh: 'device_test' }],
      SELF_BUNDLE
    );
    s2.setMode(SplitTunnelMode.ALL_APPS, false, SELF_BUNDLE);
    s2.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const wx2 = s2.searchCatalogApps('微信', 'all').find((r) => r.candidate.stableId === 'cand_002_weixin');
    const p2 = SplitPlainLanguagePresenter.evaluateAppOptionPlan(wx2, 'auto', s2.resolveEffectiveSplitConfig(SELF_BUNDLE), s2.getAllApps());
    assert.equal(p2.options[2].enabled, false, 'Under ALL_APPS must guide through safe BYPASS_LIST switch');
    const bypassPlan = p2.safePlans.find((sp) => sp.actionKind === 'bypass_list_direct');
    assert.ok(bypassPlan && bypassPlan.available, 'Must surface bypass_list_direct safe plan for WeChat in ALL_APPS');
    assertNoForbiddenJargon(bypassPlan.impactPreview, 'WeChat ALL_APPS safe plan');

    const mut = s2.applySafeForceDirectPlanForCandidate('cand_002_weixin', SELF_BUNDLE);
    assert.equal(mut.ok, true);
    const after = s2.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(after.mode, SplitTunnelMode.BYPASS_LIST);
    assert.ok(after.blockedApplications.includes('com.example.hmos.wechat'), 'WeChat must be excluded in BYPASS_LIST');
    assert.ok(after.blockedApplications.includes(SELF_BUNDLE), 'Anti-loopback self bundle must remain protected');
    const summary = SplitPlainLanguagePresenter.buildPlainSummary(after, true, true, s2.getAllApps(), s2.getKnownBundleNameMap());
    assert.ok(summary.explanation.includes('微信 照常直接上网'), `Expected clean WeChat summary, got: ${summary.explanation}`);
    assert.equal(summary.explanation.includes('已核实应用'), false, 'Must NOT count anti-loopback self bundle as a user-excluded app');
    assert.ok(summary.compactTag.includes('排除 1 个应用'));
    assertNoForbiddenJargon(summary.explanation, 'WeChat bypass summary');
  });

  test('WhatsApp / ChatGPT / Google clearly separate website rules from whole App, and 1-tap revert to auto restores default cleanly', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    const wa = store.searchCatalogApps('WA', 'all').find((r) => r.candidate.stableId === 'cand_007_whatsapp');
    const gpt = store.searchCatalogApps('ChatGPT', 'all').find((r) => r.candidate.stableId === 'cand_041_chatgpt');
    const yt = store.searchCatalogApps('YouTube', 'all').find((r) => r.candidate.stableId === 'cand_027_youtube');
    assert.ok(wa && gpt && yt, 'WA, ChatGPT, and YouTube must be searchable locally');

    const defaultRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const waPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(wa, 'auto', defaultRes, store.getAllApps());
    assert.equal(waPlan.isWebsiteRuleOnly, true);
    assert.equal(waPlan.scopeKindBadge, '仅浏览器网站');
    assert.equal(waPlan.options[1].enabled, true, 'WhatsApp website rule MUST be clickable when browser is managed');
    assert.equal(waPlan.options[1].effectLine, '只影响浏览器里的 WhatsApp 网站，不影响 WhatsApp 应用。');
    assert.equal(waPlan.options[2].enabled, false, 'Cannot fake native 不用 VPN for unverified WhatsApp');
    assertNoForbiddenJargon(waPlan.options[1].effectLine, 'WhatsApp website effect');
    assertNoForbiddenJargon(waPlan.options[2].effectLine, 'WhatsApp direct effect');

    // Enable WhatsApp website rule while offline -> row says 已选择，连接后生效 (NOT 已生效!)
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const afterWa = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const offlineSync = {
      isSessionActive: false,
      hasReceipt: false,
      hasPendingChanges: false,
      activeSummaryText: '未连接（已选择，连接后生效）',
      draftSummaryText: afterWa.summaryText,
      activeFingerprint: '',
      draftFingerprint: afterWa.candidateScopeFingerprint,
      canReconnectApply: false,
      canRevertDraft: false,
      pendingStatusBadgeZh: '已选择，连接后生效'
    };
    const rows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(afterWa, offlineSync);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].statusBadge, '仅浏览器网站 · 已选择，连接后生效');
    assert.equal(rows[0].detailLine, '只影响浏览器里的 WhatsApp 网站，不影响 WhatsApp 应用。');
    assertNoForbiddenJargon(rows[0].detailLine, 'WhatsApp custom row');

    // 1-tap "改回自动" restores pure conservative browser default cleanly
    store.setAppException('cand_007_whatsapp', 'auto', SELF_BUNDLE);
    const reverted = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(reverted.twoLayerAudit.items.length, 0);
    const revertedPlain = SplitPlainLanguagePresenter.buildPlainSummary(reverted, false, false, store.getAllApps(), store.getKnownBundleNameMap());
    assert.equal(revertedPlain.isPureConservativeDefault, true);
    assert.equal(revertedPlain.explanation, '连接后只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。');

    // When Huawei Browser is bypassed in BYPASS_LIST: default Huawei Browser is excluded (never claimed managed),
    // remaining unexcluded catalog browsers/containers are recognized honestly, AND safePlan still offers un-excluding Huawei Browser.
    store.setMode(SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const bypassedBrowserRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(SplitPlainLanguagePresenter.isDefaultBrowserManaged(bypassedBrowserRes), false);
    const waPartialPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(wa, 'auto', bypassedBrowserRes, store.getAllApps());
    assert.equal(waPartialPlan.options[1].enabled, true);
    assert.equal(waPartialPlan.canSelectTargetNode, true);
    assert.ok(waPartialPlan.statusNotice.includes('华为浏览器'));
    assert.equal(waPartialPlan.statusNotice.includes('全部 App 用 VPN'), false);
    assert.equal(waPartialPlan.safePlan.available, true);
    assert.equal(waPartialPlan.safePlan.actionKind, 'include_browser_for_web');

    // When ALL catalog browsers & containers are excluded in BYPASS_LIST -> fully blocked
    const remainingCarriers = SplitPlainLanguagePresenter.resolveCapturedWebCarriers(bypassedBrowserRes);
    const toExclude = remainingCarriers.capturedBrowserBundles.concat(remainingCarriers.capturedContainerBundles);
    for (const b of toExclude) {
      store.toggleAppSelection(b, SELF_BUNDLE);
    }
    const allExcludedRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(SplitPlainLanguagePresenter.isBrowserManaged(allExcludedRes), false);
    const waBlockedPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(wa, 'auto', allExcludedRes, store.getAllApps());
    assert.equal(waBlockedPlan.options[1].enabled, false);
    assert.equal(waBlockedPlan.canSelectTargetNode, false);
    assert.equal(waBlockedPlan.safePlan.available, true);
    assert.equal(waBlockedPlan.safePlan.actionKind, 'include_browser_for_web');
  });
});

describe('3. Pending Edit Preview (原状态 vs 改后影响), Cancel Reconnect Honesty & Normal-Page Zero-Jargon Gate', () => {
  test('Editing while connected shows exact 原状态 vs 改后影响, and canceling/reverting NEVER falsely claims new draft is active', () => {
    const { ConnectionState, ExtensionLifecycleState, Stage1ProbePhase, createDefaultExtensionSnapshot, createIdleVpnSnapshot } = ProbeModelsMod;
    const { ActiveScopeReceiptTracker } = ActiveScopeReceiptTrackerMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    const tracker = new ActiveScopeReceiptTracker();
    const initialRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const initialSnap = store.captureEditableSnapshot();

    const vpn = createIdleVpnSnapshot();
    vpn.generation = 21;
    vpn.requestId = 'req_21';
    vpn.phase = Stage1ProbePhase.TUN_PROBE_ACTIVE;
    vpn.extensionAlive = true;
    vpn.dataPlaneAttached = true;
    vpn.tunFd = 33;

    const ext = createDefaultExtensionSnapshot();
    ext.generation = 21;
    ext.requestId = 'req_21';
    ext.lifecycleState = ExtensionLifecycleState.ACTIVE;
    ext.phase = Stage1ProbePhase.TUN_PROBE_ACTIVE;
    ext.connectionStateMirror = ConnectionState.CONNECTED;
    ext.extensionAlive = true;
    ext.coreRunning = true;
    ext.dataPlaneAttached = true;
    ext.tunFd = 33;
    ext.activeSplitMode = initialRes.mode;
    ext.appliedTrustedApplications = initialRes.trustedApplications.slice();
    ext.appliedSplitCount = 1;
    ext.appliedScopeFingerprint = initialRes.candidateScopeFingerprint;
    ext.appliedRoutingPolicy = initialRes.routingPolicy;
    ext.appliedScopeSummary = initialRes.summaryText;

    tracker.reconcileFromRuntime(ConnectionState.CONNECTED, 21, 'req_21', ext, vpn);

    // Edit draft while connected: enable WhatsApp website rule & confirm scope
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const editedRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const syncEdited = tracker.compareWithDraft(ConnectionState.CONNECTED, editedRes, true);
    const preview = SplitPlainLanguagePresenter.buildPendingChangePreview(
      syncEdited,
      editedRes,
      initialRes,
      store.getAllApps(),
      SmartRoutingRulesMod.SmartRoutingRules.createBuiltinServiceGroups(),
      store.getKnownBundleNameMap()
    );

    assert.equal(preview.hasPendingChanges, true);
    assert.equal(preview.previousStateLine, '目前只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。');
    assert.ok(preview.nextImpactLine.includes('1 项指定网站用 VPN'));
    assert.equal(preview.canReconnectApply, true);
    assert.equal(preview.canRevertDraft, true);
    assertNoForbiddenJargon(preview.previousStateLine, 'pending previousStateLine');
    assertNoForbiddenJargon(preview.nextImpactLine, 'pending nextImpactLine');

    // User cancels ("撤销修改") -> restores initialSnap cleanly, active receipt stays original, zero pending diff
    store.restoreEditableSnapshot(initialSnap);
    const afterCancel = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const syncAfterCancel = tracker.compareWithDraft(ConnectionState.CONNECTED, afterCancel, true);
    assert.equal(syncAfterCancel.hasPendingChanges, false);
    assert.equal(tracker.getReceipt().appliedScopeFingerprint, initialRes.candidateScopeFingerprint);
  });

  test('Normal user pages (Home, Profiles, Settings, Index, and SplitTunnel primary view) have ZERO forbidden jargon and preserve 6-category removal', () => {
    const { NORMAL_PAGE_FORBIDDEN_JARGON } = SplitPlainLanguagePresenterMod;
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'), 'utf8');
    const profilesSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    const settingsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');

    // App controls are now in Advanced. Keep the original plain-language checks for
    // those controls and the simple switch, excluding only the technical website settings.
    const websites = splitSrc.indexOf('private buildWebsiteSettings()');
    const apps = splitSrc.indexOf('private buildContainerHostCard(');
    const simple = splitSrc.indexOf('private buildSimpleRouting()');
    assert.ok(websites > 0 && apps > websites && simple > apps);
    const splitPrimaryOnly = splitSrc.slice(0, websites) + splitSrc.slice(apps);
    assert.ok(!splitSrc.slice(simple).includes('选择哪些应用使用 VPN'));

    assert.ok(splitPrimaryOnly.includes('选择哪些应用使用 VPN'));
    assert.ok(splitPrimaryOnly.includes('单独设置一个应用'));
    assert.ok(splitPrimaryOnly.includes('重新连接并生效'));
    assert.ok(splitPrimaryOnly.includes('撤销修改'));
    assert.ok(splitPrimaryOnly.includes('改回自动'));
    assert.ok(homeSrc.includes('重新连接并生效'));
    assert.ok(homeSrc.includes('撤销修改'));

    // Must NEVER mislead browser-only users with "全部流量由智能分流自动处理"
    assert.equal(splitSrc.includes('全部流量由智能分流自动处理'), false);
    assert.equal(splitSrc.includes('ForEach(this.categories'), false);
    assert.equal(splitSrc.includes('onToggleCategory'), false);

    // Scan string literals across all normal pages for forbidden technical jargon
    const normalPages = [
      ['SplitTunnelTabView (primary)', splitPrimaryOnly],
      ['HomeTabView', homeSrc],
      ['ProfilesTabView', profilesSrc],
      ['SettingsTabView', settingsSrc],
      ['Index', indexSrc]
    ];

    const stringLiteralRe = /(['"`])((?:\\.|(?!\1).)*)\1/g;
    for (const [label, src] of normalPages) {
      const lines = src.split(/\r?\n/);
      for (let i = 0; i < lines.length; i++) {
        const trimmed = lines[i].trim();
        if (trimmed.startsWith('//') || trimmed.startsWith('*')) {
          continue;
        }
        let m;
        while ((m = stringLiteralRe.exec(lines[i])) !== null) {
          // Internal keys may interpolate obj.bundleName. Do not mistake its
          // property name for copy, but still scan static text and nested strings.
          const literal = m[1] === '`'
            ? m[2].replace(/\$\{[^{}'"`]*\}/g, expr => expr.replace(/\.bundleName\b/g, ''))
            : m[2];
          for (const term of NORMAL_PAGE_FORBIDDEN_JARGON) {
            assert.equal(
              literal.includes(term),
              false,
              `Forbidden jargon "${term}" leaked in ${label}:${i + 1} -> ${literal}`
            );
          }
        }
      }
    }
  });
});

describe('4. Offline-Reproduced False-Effective Regressions (Bugs ①–⑤, Bundled Rule Pack Simulation)', () => {
  const RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');
  const bundledServiceGroups = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'service_groups.json'), 'utf8'));
  const bundledCnDomainsDoc = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'cn_domains.json'), 'utf8'));
  const bundledCnIpDoc = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'cn_ip.json'), 'utf8'));
  const bundledCnFull = bundledCnDomainsDoc.rules[0].domain || [];
  const bundledCnSuffixes = bundledCnDomainsDoc.rules[0].domain_suffix || [];
  const bundledCnCidrs = bundledCnIpDoc.rules[0].ip_cidr || [];

  function evaluateBundledTarget(target, resolution) {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    return SmartRoutingRules.evaluateTarget(
      target,
      {
        routingPolicy: resolution.routingPolicy,
        enabledServiceIds: resolution.enabledServiceIds,
        userDirectDomains: resolution.userDirectDomains,
        userProxyDomains: resolution.userProxyDomains
      },
      bundledServiceGroups,
      bundledCnFull,
      bundledCnSuffixes,
      bundledCnCidrs
    );
  }

  function makeSyncStatus(resolution, opts = {}) {
    return {
      isSessionActive: Boolean(opts.isSessionActive),
      hasReceipt: Boolean(opts.hasReceipt),
      hasPendingChanges: Boolean(opts.hasPendingChanges),
      activeSummaryText: opts.activeSummaryText || resolution.summaryText,
      draftSummaryText: resolution.summaryText,
      activeFingerprint: opts.hasReceipt ? resolution.candidateScopeFingerprint : '',
      draftFingerprint: resolution.candidateScopeFingerprint,
      canReconnectApply: Boolean(opts.hasPendingChanges),
      canRevertDraft: Boolean(opts.hasPendingChanges),
      pendingStatusBadgeZh: opts.isSessionActive
        ? (opts.hasPendingChanges ? '重连后生效' : '正在生效')
        : '下次连接生效'
    };
  }

  test('Bug ①: BYPASS_LIST explicitly excluding Huawei Browser + WhatsApp VPN MUST NOT report effective_service_rule_shared_container', () => {
    const { ConnectionState, SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage(), bundledServiceGroups);
    // Switch to BYPASS_LIST where selectedBundles still holds com.huawei.hmos.browser (explicitly bypassed!)
    store.setMode(SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const beforeWa = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.ok(beforeWa.blockedApplications.includes('com.huawei.hmos.browser'));
    assert.equal(SplitPlainLanguagePresenter.isDefaultBrowserManaged(beforeWa), false);

    // Force WhatsApp to VPN while Huawei Browser is explicitly bypassed (other catalog browsers/containers remain unexcluded)
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    const afterWa = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterWa.twoLayerAudit.items.length, 1);
    const waAudit = afterWa.twoLayerAudit.items[0];
    assert.notEqual(waAudit.effectiveStatus, 'effective_service_rule_shared_container');
    assert.equal(waAudit.effectiveStatus, 'partial_web_carriers_excluded_in_bypass');
    assert.equal(waAudit.effective, false);
    assert.equal(waAudit.partialEffective, true);
    assert.equal(afterWa.twoLayerAudit.effectiveCount, 0);
    assert.equal(afterWa.twoLayerAudit.conflictCount, 1);

    // Plain rows MUST NOT claim Huawei Browser took effect, even on a connected session
    const rows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      afterWa,
      makeSyncStatus(afterWa, { isSessionActive: true, hasReceipt: true }),
      ConnectionState.CONNECTED
    );
    assert.equal(rows.length, 1);
    assert.equal(rows[0].isEffective, false);
    assert.equal(rows[0].isPartialEffective, true);
    assert.ok(rows[0].statusBadge.includes('已排除华为浏览器'));
    assert.ok(rows[0].detailLine.includes('华为浏览器排除在外'));
    assert.equal(rows[0].safePlanActionKind, 'include_browser_for_web');
    assertNoForbiddenJargon(rows[0].statusBadge, 'Bug 1 row badge');
    assertNoForbiddenJargon(rows[0].detailLine, 'Bug 1 row detail');

    // Explicit user action to include Huawei Browser removes browser from BYPASS_LIST and requires fresh confirmation
    const fixRes = store.includeBrowserAndEnableWebRule('cand_007_whatsapp', SELF_BUNDLE);
    assert.equal(fixRes.ok, true);
    assert.equal(fixRes.requiresConfirmation, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const resolvedAfterFix = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resolvedAfterFix.blockedApplications.includes('com.huawei.hmos.browser'), false);
    assert.equal(resolvedAfterFix.twoLayerAudit.items[0].effectiveStatus, 'effective_service_rule_shared_container');
    assert.equal(resolvedAfterFix.twoLayerAudit.items[0].effective, true);
  });

  test('Bug ②: Manual direct whatsapp.com + WhatsApp VPN reports partial/full override honestly and removes conflicting direct rules ONLY after user confirmation', () => {
    const { ConnectionState } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage(), bundledServiceGroups);
    // Keep an unrelated manual direct domain to ensure confirmed removal only removes conflicting ones
    store.addUserDomainException('example.cn', 'direct', SELF_BUNDLE);
    store.addUserDomainException('whatsapp.com', 'direct', SELF_BUNDLE);
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Verify exact bundled routing priority: web.whatsapp.com -> user_direct_exception, whatsapp.net -> designated_service
    const webWaEval = evaluateBundledTarget('web.whatsapp.com', res);
    assert.equal(webWaEval.outbound, 'direct');
    assert.equal(webWaEval.priorityLayer, 'user_direct_exception');
    const waNetEval = evaluateBundledTarget('g.whatsapp.net', res);
    assert.equal(waNetEval.outbound, 'proxy');
    assert.equal(waNetEval.priorityLayer, 'designated_service');

    // Audit MUST report partial_overridden_by_user_direct (NEVER blind success!)
    assert.equal(res.twoLayerAudit.items.length, 1);
    const auditItem = res.twoLayerAudit.items[0];
    assert.equal(auditItem.effectiveStatus, 'partial_overridden_by_user_direct');
    assert.equal(auditItem.effective, false);
    assert.equal(auditItem.partialEffective, true);
    assert.deepEqual(auditItem.conflictingDirectDomains, ['whatsapp.com']);
    assert.ok(auditItem.remainingProxyDomains.includes('whatsapp.net'));

    // Presenter (both picker & custom rows) clearly says "只有部分网站使用 VPN" and offers inspect/keep/confirmed-remove
    const waCandidate = store.searchCatalogApps('WA', 'all').find((r) => r.candidate.stableId === 'cand_007_whatsapp');
    const waPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      waCandidate,
      'force_vpn',
      res,
      store.getAllApps(),
      bundledServiceGroups
    );
    assert.equal(waPlan.hasConflict, true);
    assert.ok(waPlan.statusNotice.includes('只有部分网站使用 VPN'));
    assert.equal(waPlan.conflictingDomainsText, 'whatsapp.com');
    assert.equal(waPlan.safePlans.some((sp) => sp.actionKind === 'remove_conflicting_direct_domains'), true);
    assertNoForbiddenJargon(waPlan.statusNotice, 'Bug 2 picker partial notice');

    const rows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      res,
      makeSyncStatus(res, { isSessionActive: true, hasReceipt: true }),
      ConnectionState.CONNECTED
    );
    assert.equal(rows[0].isEffective, false);
    assert.equal(rows[0].isPartialEffective, true);
    assert.ok(rows[0].statusBadge.includes('只有部分网站使用 VPN'));
    assert.ok(rows[0].detailLine.includes('只有部分网站使用 VPN'));
    assert.equal(rows[0].needsSafePlanConfirmation, true);
    assert.equal(rows[0].safePlanActionKind, 'remove_conflicting_direct_domains');
    assertNoForbiddenJargon(rows[0].detailLine, 'Bug 2 row partial detail');

    // Full override case: all WhatsApp rule domains manually set direct -> blocked_overridden_by_user_direct
    store.addUserDomainException('whatsapp.net', 'direct', SELF_BUNDLE);
    store.addUserDomainException('wa.me', 'direct', SELF_BUNDLE);
    const fullOverrideRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const fullAudit = fullOverrideRes.twoLayerAudit.items[0];
    assert.equal(fullAudit.effectiveStatus, 'blocked_overridden_by_user_direct');
    assert.equal(fullAudit.effective, false);
    assert.equal(fullAudit.partialEffective, false);
    const fullPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      waCandidate,
      'force_vpn',
      fullOverrideRes,
      store.getAllApps(),
      bundledServiceGroups
    );
    assert.ok(fullPlan.statusNotice.includes('这条设置被已有规则覆盖'));
    assert.equal(fullPlan.options[1].enabled, false, 'Fully overridden force_vpn must not look freely actionable');
    const fullRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      fullOverrideRes,
      makeSyncStatus(fullOverrideRes, { isSessionActive: true, hasReceipt: true }),
      ConnectionState.CONNECTED
    );
    assert.ok(fullRows[0].detailLine.includes('这条设置被已有规则覆盖'));
    assertNoForbiddenJargon(fullRows[0].detailLine, 'Bug 2 row full override detail');

    // User explicitly confirms removal of conflicting direct domains -> widens proxy coverage -> requires scope confirmation
    const rmRes = store.removeConflictingDirectDomainsForCandidate('cand_007_whatsapp', SELF_BUNDLE);
    assert.equal(rmRes.ok, true);
    assert.equal(rmRes.affectedCount, 3);
    assert.equal(rmRes.requiresConfirmation, true);
    assert.deepEqual(store.getUserDirectDomains(), ['example.cn'], 'Unrelated manual direct rule must remain untouched');
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const afterConfirmRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterConfirmRes.twoLayerAudit.items[0].effectiveStatus, 'effective_service_rule_shared_container');
    assert.equal(evaluateBundledTarget('web.whatsapp.com', afterConfirmRes).outbound, 'proxy');
  });

  test('Bug ③: Verified QQ safe plan -> revert QQ to auto clearly distinguishes removing single-app rule vs restoring prior overall mode (no silent scope mutation)', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage, bundledServiceGroups);
    const SIM_QQ_BUNDLE = 'com.sim.ohos.qq.demo';
    store.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_001_qq', bundleName: SIM_QQ_BUNDLE, sourceZh: 'offline-sim' }],
      SELF_BUNDLE
    );

    // Enter safe plan ("只选 QQ + 全部代理") and confirm
    const safeRes = store.applySafeForceVpnPlanForCandidate('cand_001_qq', SELF_BUNDLE);
    assert.equal(safeRes.ok, true);
    assert.equal(safeRes.requiresConfirmation, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const afterSafe = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterSafe.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(afterSafe.trustedApplications, [SIM_QQ_BUNDLE]);
    assert.equal(afterSafe.routingPolicy, 'global_proxy');

    // Clicking "自动" ONLY removes QQ's single-app record; MUST NOT silently mutate overall mode/scope!
    const autoRes = store.setAppException('cand_001_qq', 'auto', SELF_BUNDLE);
    assert.equal(autoRes.ok, true);
    assert.equal(store.getAppExceptions().length, 0);

    // Reload from storage to confirm both scope and preSafePlanScopeSnapshot persist cleanly
    const reloaded = new SplitTunnelStore(storage, bundledServiceGroups);
    const resAfterAuto = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resAfterAuto.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(resAfterAuto.trustedApplications, [SIM_QQ_BUNDLE]);
    assert.equal(resAfterAuto.routingPolicy, 'global_proxy');

    // Both Home & SplitTunnel summaries honestly reflect the still-active "只管 QQ · 全部用 VPN"
    const summary = SplitPlainLanguagePresenter.buildPlainSummary(
      resAfterAuto,
      false,
      false,
      reloaded.getAllApps(),
      reloaded.getKnownBundleNameMap()
    );
    assert.ok(summary.managedAppsLine.includes('QQ'));
    assert.ok(summary.headline.includes('所选应用都走 VPN'));
    assertNoForbiddenJargon(summary.explanation, 'Bug 3 summary after auto');

    // Pre-safe-plan restore preview explicitly separates "移除单独设置" vs "恢复之前的上网方式"
    const preSnap = reloaded.getPreSafePlanScopeSnapshot();
    assert.ok(preSnap !== null);
    const restorePreview = SplitPlainLanguagePresenter.buildPreSafePlanRestorePreview(
      preSnap,
      resAfterAuto,
      reloaded.getAllApps(),
      reloaded.getKnownBundleNameMap()
    );
    assert.equal(restorePreview.available, true);
    assert.ok(restorePreview.currentModeLine.includes('QQ') && restorePreview.currentModeLine.includes('所选应用都走 VPN'));
    assert.ok(restorePreview.previousModeLine.includes('华为浏览器') && restorePreview.previousModeLine.includes('自动选择'));
    assert.ok(restorePreview.differenceSummary.includes('移除单独设置'));
    assertNoForbiddenJargon(restorePreview.differenceSummary, 'Bug 3 differenceSummary');
    assertNoForbiddenJargon(restorePreview.impactNote, 'Bug 3 impactNote');

    // User explicitly confirms restoring prior overall mode -> cleanly returns to browser-only auto
    const restoredMut = reloaded.restorePreSafePlanScope('cand_001_qq', SELF_BUNDLE);
    assert.equal(restoredMut.ok, true);
    const resRestored = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resRestored.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(resRestored.trustedApplications, ['com.huawei.hmos.browser']);
    assert.equal(resRestored.routingPolicy, 'overseas_proxy');
    assert.equal(reloaded.getPreSafePlanScopeSnapshot(), null);

    // Widening restore case: if prior mode was ALL_APPS + overseas_proxy, restoring requires confirmation AND cancel keeps QQ safe plan intact!
    const storage2 = new MemoryStorage();
    const s2 = new SplitTunnelStore(storage2, bundledServiceGroups);
    s2.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_001_qq', bundleName: SIM_QQ_BUNDLE, sourceZh: 'offline-sim' }],
      SELF_BUNDLE
    );
    s2.setMode(SplitTunnelMode.ALL_APPS, false, SELF_BUNDLE);
    s2.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    s2.applySafeForceVpnPlanForCandidate('cand_001_qq', SELF_BUNDLE);
    s2.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const widenRestore = s2.restorePreSafePlanScope('cand_001_qq', SELF_BUNDLE);
    assert.equal(widenRestore.ok, true);
    assert.equal(widenRestore.requiresConfirmation, true, 'Restoring to wider ALL_APPS MUST require confirmation');
    s2.cancelPendingScopeExpansion();
    const afterCancelRestore = s2.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterCancelRestore.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(afterCancelRestore.trustedApplications, [SIM_QQ_BUNDLE]);
    assert.ok(s2.getPreSafePlanScopeSnapshot() !== null, 'Cancelling widening restore must preserve preSafePlan snapshot');
  });

  test('Bug ④ (Critical Regression): Cancel global_proxy expansion + revert WhatsApp + reload MUST NOT leak whatsapp_core; verified hand-selected QQ MUST NOT be deleted on revert', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    // 1. Exact offline repro (designated_only -> WhatsApp VPN & confirm -> global_proxy -> cancel -> WhatsApp auto -> reload)
    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage, bundledServiceGroups);
    store.setRoutingPolicy('designated_only', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    assert.deepEqual(store.getManualEnabledServiceIds(), [], 'Manual services must stay separate from appException-derived whatsapp_core');
    assert.ok(store.resolveEffectiveSplitConfig(SELF_BUNDLE).effectiveServiceIds.includes('whatsapp_core'));

    // Expand to global_proxy, then cancel expansion
    const expRes = store.setRoutingPolicy('global_proxy', SELF_BUNDLE);
    assert.equal(expRes.requiresConfirmation, true);
    store.cancelPendingScopeExpansion();
    assert.deepEqual(
      store.getManualEnabledServiceIds(),
      [],
      'cancelPendingScopeExpansion MUST NOT copy derived whatsapp_core into manual enabledServiceIds!'
    );

    // Revert WhatsApp back to auto and reload from persisted storage
    store.setAppException('cand_007_whatsapp', 'auto', SELF_BUNDLE);
    const reloaded = new SplitTunnelStore(storage, bundledServiceGroups);
    const reloadedRes = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(reloaded.getAppExceptions().length, 0);
    assert.deepEqual(reloaded.getManualEnabledServiceIds(), []);
    assert.deepEqual(reloadedRes.enabledServiceIds, []);
    assert.deepEqual(reloadedRes.effectiveServiceIds, []);
    assert.equal(
      evaluateBundledTarget('web.whatsapp.com', reloadedRes).outbound,
      'direct',
      'After reverting WhatsApp to auto and reloading, web.whatsapp.com MUST route direct under designated_only!'
    );

    // 2. Control group (omitting cancel step) also cleanly restores
    const ctrlStorage = new MemoryStorage();
    const ctrl = new SplitTunnelStore(ctrlStorage, bundledServiceGroups);
    ctrl.setRoutingPolicy('designated_only', SELF_BUNDLE);
    ctrl.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    ctrl.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    ctrl.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    ctrl.setAppException('cand_007_whatsapp', 'auto', SELF_BUNDLE);
    const ctrlReloaded = new SplitTunnelStore(ctrlStorage, bundledServiceGroups);
    assert.deepEqual(ctrlReloaded.resolveEffectiveSplitConfig(SELF_BUNDLE).effectiveServiceIds, []);
    assert.equal(evaluateBundledTarget('web.whatsapp.com', ctrlReloaded.resolveEffectiveSplitConfig(SELF_BUNDLE)).outbound, 'direct');

    // 3. Legacy persisted doc without confirmedManualEnabledServiceIds migrates safely without polluting whatsapp_core
    const legacyDoc = JSON.parse(storage.readText('linkflow_split_tunnel_v1.json'));
    // Reconstruct pre-fix legacy confirmed snapshot that stored merged whatsapp_core
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const snapJson = JSON.parse(storage.readText('linkflow_split_tunnel_v1.json'));
    delete snapJson.confirmedManualEnabledServiceIds;
    storage.writeTextAtomic('linkflow_split_tunnel_v1.json', JSON.stringify(snapJson));
    const migrated = new SplitTunnelStore(storage, bundledServiceGroups);
    migrated.setRoutingPolicy('global_proxy', SELF_BUNDLE);
    migrated.cancelPendingScopeExpansion();
    migrated.setAppException('cand_007_whatsapp', 'auto', SELF_BUNDLE);
    assert.deepEqual(migrated.resolveEffectiveSplitConfig(SELF_BUNDLE).effectiveServiceIds, []);
    assert.ok(legacyDoc.schemaVersion === 2);

    // 4. Verified QQ originally manually selected BEFORE app exception MUST NOT be deleted by cancel/revert
    const qqStorage = new MemoryStorage();
    const qqStore = new SplitTunnelStore(qqStorage, bundledServiceGroups);
    const SIM_QQ_BUNDLE = 'com.sim.ohos.qq.demo';
    qqStore.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_001_qq', bundleName: SIM_QQ_BUNDLE, sourceZh: 'offline-sim' }],
      SELF_BUNDLE
    );
    // User manually selects QQ in ALLOW_LIST first and confirms
    qqStore.toggleAppSelection(SIM_QQ_BUNDLE, SELF_BUNDLE);
    qqStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    assert.ok(qqStore.resolveEffectiveSplitConfig(SELF_BUNDLE).trustedApplications.includes(SIM_QQ_BUNDLE));

    // User sets QQ app exception, attempts global_proxy expansion, cancels, then reverts QQ exception to auto
    qqStore.setAppException('cand_001_qq', 'force_vpn', SELF_BUNDLE);
    qqStore.setRoutingPolicy('global_proxy', SELF_BUNDLE);
    qqStore.cancelPendingScopeExpansion();
    qqStore.setAppException('cand_001_qq', 'auto', SELF_BUNDLE);
    const qqReloaded = new SplitTunnelStore(qqStorage, bundledServiceGroups);
    const qqAfter = qqReloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(qqAfter.mode, SplitTunnelMode.ALLOW_LIST);
    assert.ok(
      qqAfter.trustedApplications.includes(SIM_QQ_BUNDLE),
      'Reverting QQ app exception MUST NEVER delete QQ when user originally manually selected it!'
    );

    // Contrast: when QQ was NOT manually selected beforehand, adding via setAppException and reverting to auto DOES clean it up
    const qqAutoOnly = new SplitTunnelStore(new MemoryStorage(), bundledServiceGroups);
    qqAutoOnly.setVerifiedIdentityOverrides(
      [{ stableId: 'cand_001_qq', bundleName: SIM_QQ_BUNDLE, sourceZh: 'offline-sim' }],
      SELF_BUNDLE
    );
    qqAutoOnly.setAppException('cand_001_qq', 'force_vpn', SELF_BUNDLE);
    assert.ok(qqAutoOnly.resolveEffectiveSplitConfig(SELF_BUNDLE).trustedApplications.includes(SIM_QQ_BUNDLE));
    qqAutoOnly.setAppException('cand_001_qq', 'auto', SELF_BUNDLE);
    assert.equal(
      qqAutoOnly.resolveEffectiveSplitConfig(SELF_BUNDLE).trustedApplications.includes(SIM_QQ_BUNDLE),
      false,
      'When QQ was only added by setAppException, reverting to auto cleanly removes it'
    );
  });

  test('Bug ⑤: designated_only with zero services + Huawei Browser VPN MUST NOT report effective; unconfirmed, pre-reconnect, and failed sessions NEVER declare active success', () => {
    const { ConnectionState } = ProbeModelsMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new MemoryStorage(), bundledServiceGroups);
    store.setRoutingPolicy('designated_only', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    store.setAppException('cand_051_huaweiliulanqi', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const resZero = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Actual bundled routing evaluation: Google, Baidu, and WhatsApp web ALL route direct!
    assert.equal(evaluateBundledTarget('www.google.com', resZero).outbound, 'direct');
    assert.equal(evaluateBundledTarget('www.baidu.com', resZero).outbound, 'direct');
    assert.equal(evaluateBundledTarget('web.whatsapp.com', resZero).outbound, 'direct');

    // Audit MUST report blocked_designated_only_no_proxy_rules (NEVER effective_native_and_core!)
    assert.equal(resZero.twoLayerAudit.items.length, 1);
    assert.equal(resZero.twoLayerAudit.items[0].effectiveStatus, 'blocked_designated_only_no_proxy_rules');
    assert.equal(resZero.twoLayerAudit.items[0].effective, false);
    assert.equal(resZero.twoLayerAudit.items[0].layer2Ok, false);
    assert.equal(resZero.twoLayerAudit.effectiveCount, 0);
    assert.equal(resZero.twoLayerAudit.conflictCount, 1);

    // Picker disables misleading force_vpn on Huawei Browser under designated_only + 0 services
    const browserItem = store.searchCatalogApps('华为浏览器', 'all').find((r) => r.candidate.stableId === 'cand_051_huaweiliulanqi');
    const browserPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      browserItem,
      'force_vpn',
      resZero,
      store.getAllApps(),
      bundledServiceGroups
    );
    assert.equal(browserPlan.options[1].enabled, false);
    assert.equal(browserPlan.safePlans.some((sp) => sp.actionKind === 'switch_to_auto_select'), true);
    assertNoForbiddenJargon(browserPlan.statusNotice, 'Bug 5 browser picker notice');

    // Custom rows also refuse to claim active even when session is CONNECTED
    const zeroRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      resZero,
      makeSyncStatus(resZero, { isSessionActive: true, hasReceipt: true }),
      ConnectionState.CONNECTED
    );
    assert.equal(zeroRows[0].isEffective, false);
    assert.equal(zeroRows[0].statusBadge, '未选指定网站 · 还没生效');
    assertNoForbiddenJargon(zeroRows[0].detailLine, 'Bug 5 zero-service row detail');

    // With 1 designated service enabled (openai_chatgpt_web), designated_only reports partial_designated_only_scope
    store.toggleServiceItem('openai_chatgpt_web', true, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const resPartial = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(evaluateBundledTarget('chatgpt.com', resPartial).outbound, 'proxy');
    assert.equal(evaluateBundledTarget('www.google.com', resPartial).outbound, 'direct');
    assert.equal(resPartial.twoLayerAudit.items[0].effectiveStatus, 'partial_designated_only_scope');
    assert.equal(resPartial.twoLayerAudit.items[0].effective, false);
    assert.equal(resPartial.twoLayerAudit.items[0].partialEffective, true);

    // Now test session & confirmation honesty when rules themselves ARE valid (overseas_proxy + WhatsApp web)
    const sHonest = new SplitTunnelStore(new MemoryStorage(), bundledServiceGroups);
    sHonest.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    // 1. Unconfirmed scope -> NEVER active
    const unconfirmedRes = sHonest.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(unconfirmedRes.requiresScopeConfirmation, true);
    const unconfirmedRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      unconfirmedRes,
      makeSyncStatus(unconfirmedRes, { isSessionActive: true, hasReceipt: true }),
      ConnectionState.CONNECTED
    );
    assert.equal(unconfirmedRows[0].isEffective, false);
    assert.ok(unconfirmedRows[0].statusBadge.includes('待确认范围'));

    // Confirm scope now
    sHonest.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmedRes = sHonest.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // 2. Pre-reconnect (hasPendingChanges === true while connected on old session) -> NEVER active
    const pendingRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      confirmedRes,
      makeSyncStatus(confirmedRes, { isSessionActive: true, hasReceipt: true, hasPendingChanges: true }),
      ConnectionState.CONNECTED
    );
    assert.equal(pendingRows[0].isEffective, false);
    assert.ok(pendingRows[0].statusBadge.includes('已修改，重连后生效'));

    // 3. Recovery failed / FAILED / ACTION_REQUIRED -> NEVER active
    const failedRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      confirmedRes,
      makeSyncStatus(confirmedRes, { isSessionActive: false, hasReceipt: false }),
      ConnectionState.FAILED
    );
    assert.equal(failedRows[0].isEffective, false);
    assert.ok(failedRows[0].statusBadge.includes('连接未成功，请重试'));
    const failedSummary = SplitPlainLanguagePresenter.buildPlainSummary(
      confirmedRes,
      false,
      false,
      sHonest.getAllApps(),
      sHonest.getKnownBundleNameMap(),
      ConnectionState.FAILED
    );
    assert.equal(failedSummary.lifecycleBadge, '连接未成功，请重试');
    assertNoForbiddenJargon(failedSummary.lifecycleBadge, 'Bug 5 failed summary badge');

    // 4. Connected without verified receipt -> NEVER active
    const noReceiptRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      confirmedRes,
      makeSyncStatus(confirmedRes, { isSessionActive: true, hasReceipt: false, hasPendingChanges: false }),
      ConnectionState.CONNECTED
    );
    assert.equal(noReceiptRows[0].isEffective, false);
    assert.ok(noReceiptRows[0].statusBadge.includes('未能确认，请重新检查'));

    // 5. ONLY when confirmed + CONNECTED + hasReceipt + !hasPendingChanges + audit ok -> isEffective === true!
    const liveRows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      confirmedRes,
      makeSyncStatus(confirmedRes, { isSessionActive: true, hasReceipt: true, hasPendingChanges: false }),
      ConnectionState.CONNECTED
    );
    assert.equal(liveRows[0].isEffective, true);
    assert.equal(liveRows[0].statusBadge, '仅浏览器网站 · 已开启分流');
  });
});

