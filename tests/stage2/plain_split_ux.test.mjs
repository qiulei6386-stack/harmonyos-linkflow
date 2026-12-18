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

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';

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
      '目前只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。'
    );
    assert.equal(online.lifecycleBadge, '正在生效');
    assert.equal(online.isPureConservativeDefault, true);
    assertNoForbiddenJargon(online.explanation, 'online default');
    assertNoForbiddenJargon(online.managedAppsLine, 'online managedAppsLine');
    assertNoForbiddenJargon(online.routingBehaviorLine, 'online routingBehaviorLine');

    // Offline / disconnected
    const offline = SplitPlainLanguagePresenter.buildPlainSummary(res, false, false, apps, map);
    assert.equal(offline.headline, '自动选择（推荐）');
    assert.equal(
      offline.explanation,
      '连接后只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。'
    );
    assert.equal(offline.lifecycleBadge, '下次连接生效');
    assertNoForbiddenJargon(offline.explanation, 'offline default');

    // Connected but receipt NOT yet verified
    const unverifiedLive = SplitPlainLanguagePresenter.buildPlainSummary(res, true, false, apps, map);
    assert.equal(unverifiedLive.isUnverifiable, true);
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

    // C. ALL_APPS + overseas_proxy -> accurately mentions all third-party apps
    const s3 = new SplitTunnelStore(new MemoryStorage());
    s3.setMode(SplitTunnelMode.ALL_APPS, false, SELF_BUNDLE);
    s3.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const r3 = s3.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const p3 = SplitPlainLanguagePresenter.buildPlainSummary(r3, true, true, s3.getAllApps(), s3.getKnownBundleNameMap());
    assert.ok(p3.explanation.includes('目前管理手机上所有第三方应用'));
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

describe('2. Single-App Capability Gating: QQ (Unverified & CN-Conflict Safe Plan), WeChat, WhatsApp/ChatGPT/Google Web Rules', () => {
  test('Searching QQ unverified disables un-realizable options and shows exact "暂时无法识别这个应用，设置还没生效"', () => {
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
    assert.equal(plan.statusNotice, '暂时无法识别这个应用，设置还没生效');
    assert.ok(plan.feasibleNextStep.length > 0);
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
    assert.equal(p1.statusNotice, '暂时无法识别这个应用，设置还没生效');
    assert.ok(p1.feasibleNextStep.includes('微信本来就照常直接上网'));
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

    // Enable WhatsApp website rule while offline -> row says 下次连接生效 (NOT 已生效!)
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const afterWa = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const offlineSync = {
      isSessionActive: false,
      hasReceipt: false,
      hasPendingChanges: false,
      activeSummaryText: '未连接（下次连接生效）',
      draftSummaryText: afterWa.summaryText,
      activeFingerprint: '',
      draftFingerprint: afterWa.candidateScopeFingerprint,
      canReconnectApply: false,
      canRevertDraft: false,
      pendingStatusBadgeZh: '下次连接生效'
    };
    const rows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(afterWa, offlineSync);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].statusBadge, '仅浏览器网站 · 下次连接生效');
    assert.equal(rows[0].detailLine, '只影响浏览器里的 WhatsApp 网站，不影响 WhatsApp 应用。');
    assertNoForbiddenJargon(rows[0].detailLine, 'WhatsApp custom row');

    // 1-tap "改回自动" restores pure conservative browser default cleanly
    store.setAppException('cand_007_whatsapp', 'auto', SELF_BUNDLE);
    const reverted = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(reverted.twoLayerAudit.items.length, 0);
    const revertedPlain = SplitPlainLanguagePresenter.buildPlainSummary(reverted, false, false, store.getAllApps(), store.getKnownBundleNameMap());
    assert.equal(revertedPlain.isPureConservativeDefault, true);
    assert.equal(revertedPlain.explanation, '连接后只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。');

    // When Huawei Browser is bypassed -> WhatsApp website rule is disabled and offers includeBrowserAndEnableWebRule
    store.setMode(SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const bypassedBrowserRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(SplitPlainLanguagePresenter.isBrowserManaged(bypassedBrowserRes), false);
    const waBlockedPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(wa, 'auto', bypassedBrowserRes, store.getAllApps());
    assert.equal(waBlockedPlan.options[1].enabled, false);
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
    assert.equal(preview.previousStateLine, '目前只管华为浏览器。国内网站直接打开，其他网站用 VPN。其他 App 照常上网。');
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

    // SplitTunnel primary view (excluding buildAdvancedSubpage)
    const advIdx = splitSrc.indexOf('private buildAdvancedSubpage()');
    const buildIdx = splitSrc.indexOf('  build() {');
    assert.ok(advIdx > 0 && buildIdx > advIdx);
    const splitPrimaryOnly = splitSrc.slice(0, advIdx) + splitSrc.slice(buildIdx);

    // Must contain required plain-language primary UI entries & buttons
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
          const literal = m[2];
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
