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
const ENTRY_MAIN = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main');
const ETS_ROOT = path.join(ENTRY_MAIN, 'ets');

let tmpDir = '';
let ProbeModelsMod;
let AppSearchEngineMod;
let AppSearchCatalogDataMod;
let SplitTunnelStoreMod;
let HarmonyNativeAppProbeCatalogMod;
let AppVisibilityRefreshCoordinatorMod;
let ContainerHostPresetMod;

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';
const HUAWEI_BROWSER = 'com.huawei.hmos.browser';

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-presets-int-'));
  const files = [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'common/VpnConfigRules.ets',
    'common/PresetCatalog.ets',
    'common/SplitScopeFingerprint.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/AppVisibilityRefreshCoordinator.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModelsMod = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  AppSearchCatalogDataMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSearchCatalogData.mjs')).href);
  AppSearchEngineMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSearchEngine.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  HarmonyNativeAppProbeCatalogMod = await import(pathToFileURL(path.join(tmpDir, 'core/HarmonyNativeAppProbeCatalog.mjs')).href);
  AppVisibilityRefreshCoordinatorMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppVisibilityRefreshCoordinator.mjs')).href);
  ContainerHostPresetMod = await import(pathToFileURL(path.join(tmpDir, 'core/ContainerHostPreset.mjs')).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. 157 HarmonyOS Presets Manifest, Counts, Exact Case, & marketAppId Isolation', () => {
  test('Manifest & catalog match exact 157 apps / 246 aliases / 89 Huawei / 68 3rd-party / 62 cand_ / 2 container / 93 new', () => {
    const manifest = JSON.parse(
      fs.readFileSync(path.join(ENTRY_MAIN, 'resources/rawfile/rules/harmonyos_presets_manifest.json'), 'utf8')
    );
    assert.equal(manifest.totalRead, 157);
    assert.equal(manifest.uniqueBundleCount, 157);
    assert.equal(manifest.presetAliasCount, 246);
    assert.equal(manifest.byEvidence['华为公开文档'], 89);
    assert.equal(manifest.byEvidence['第三方候选'], 68);
    assert.equal(manifest.mergedExistingCandIds, 62);
    assert.equal(manifest.mergedContainerOverlaps, 2);
    assert.equal(manifest.addedNewEntries, 93);
    assert.equal(manifest.defaultSelectedCount, 0);
    assert.equal(manifest.initialPresenceAllUnknown, true);
    assert.equal(manifest.documentedProbeUrlCount, 3);
    assert.equal(manifest.projectSchemesForReviewCount, 32);
    assert.equal(manifest.nonAutoDetectableCount, 125);

    const engine = new AppSearchEngineMod.AppSearchEngine();
    const all = engine.getAllCandidates();
    assert.equal(all.length, 226);

    // Exact case sensitivity preserved for mixed-case HarmonyOS bundleNames
    for (const exact of ['com.chinarailway.ticketingHM', 'com.happyelements.OhosAnimal', 'com.miHoYo.Yuanshen']) {
      const hit = engine.getCandidateByPresetBundleName(exact);
      assert.ok(hit !== null, `exact bundleName missing: ${exact}`);
      assert.equal(hit.presetBundleName, exact);
      assert.equal(engine.getCandidateByPresetBundleName(exact.toLowerCase()), null, `case must be preserved for ${exact}`);
    }

    // marketAppId NEVER used as bundleName; ONLY 华为浏览器 is device_verified
    let verifiedCount = 0;
    for (const c of all) {
      if (c.identityStatus === 'device_verified') {
        verifiedCount += 1;
        assert.equal(c.verifiedBundleName, HUAWEI_BROWSER);
      } else {
        assert.equal(c.verifiedBundleName, '');
      }
      if (c.marketAppId) {
        assert.notEqual(c.marketAppId, c.presetBundleName || '');
        assert.notEqual(c.marketAppId, c.verifiedBundleName);
        assert.notEqual(c.marketAppId, c.referenceBundleName || '');
      }
    }
    assert.equal(verifiedCount, 1);
  });

  test('Preserves disambiguation, alias conflicts, and old-to-new rename (饿了么 / 淘宝闪购 share cand_098_eleme)', () => {
    const engine = new AppSearchEngineMod.AppSearchEngine();

    const eleOld = engine.search('饿了么')[0];
    const eleNew = engine.search('淘宝闪购')[0];
    assert.equal(eleOld.candidate.stableId, 'cand_098_eleme');
    assert.equal(eleNew.candidate.stableId, 'cand_098_eleme');
    assert.equal(eleOld.candidate.presetBundleName, 'me.ele.eleme');

    // QQ family separated
    const qq = engine.getCandidateByName('QQ');
    const qqMusic = engine.getCandidateByName('QQ音乐');
    const qqBrowser = engine.getCandidateByName('QQ浏览器');
    const qqMail = engine.getCandidateByName('QQ邮箱');
    const qqSpeed = engine.getCandidateByName('QQ飞车');
    assert.equal(new Set([qq.stableId, qqMusic.stableId, qqBrowser.stableId, qqMail.stableId, qqSpeed.stableId]).size, 5);
    assert.deepEqual(qq.linkedServiceIds, []);

    // WeChat vs WeCom separated
    const wx = engine.getCandidateByName('微信');
    const wecom = engine.getCandidateByName('企业微信');
    assert.notEqual(wx.stableId, wecom.stableId);

    // Keep (CN fitness) vs Google Keep (notes) separated
    const cnKeep = engine.getCandidateByName('Keep');
    const gKeep = engine.getCandidateByName('Google Keep');
    assert.notEqual(cnKeep.stableId, gKeep.stableId);
    assert.equal(cnKeep.presetBundleName, 'com.gotokeep.hm.keep');
    assert.deepEqual(cnKeep.linkedServiceIds, []);
    assert.ok(gKeep.linkedServiceIds.includes('google_workspace_docs'));

    // Douyin / Douyin Lite / TikTok separated
    const dy = engine.getCandidateByName('抖音');
    const dyLite = engine.getCandidateByName('抖音极速版');
    const tk = engine.getCandidateByName('TikTok');
    assert.equal(new Set([dy.stableId, dyLite.stableId, tk.stableId]).size, 3);
    assert.deepEqual(dyLite.linkedServiceIds, []);

    // 出境易 / 出镜易 same entry, 卓易通 separate; presetStableId lookup works!
    const cjy1 = engine.search('出境易')[0];
    const cjy2 = engine.search('出镜易')[0];
    const zyt = engine.search('卓易通')[0];
    assert.equal(cjy1.candidate.stableId, 'cand_132_chujingyi');
    assert.equal(cjy2.candidate.stableId, 'cand_132_chujingyi');
    assert.equal(zyt.candidate.stableId, 'cand_133_zhuoyitong');
    assert.equal(engine.getCandidateById('hmos_com_easy_hmos_abroad').stableId, 'cand_132_chujingyi');
    assert.equal(engine.getCandidateById('hmos_com_droi_tong').stableId, 'cand_133_zhuoyitong');
    assert.equal(zyt.candidate.evidenceLevel, '华为公开文档');
    assert.equal(cjy1.candidate.evidenceLevel, '第三方候选');
    assert.equal(cjy1.candidate.marketAppId, 'C5765880207855325039');
  });

  test('Repeated store reloads stay idempotent and never modify existing scope, exceptions, or node assignments', () => {
    const storage = new MemoryStorage();
    const s1 = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    assert.equal(s1.setAppTargetNode('cand_079_googlephotos', 'p_sg', 'SG', SELF_BUNDLE).ok, true);
    s1.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const snap1 = s1.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Reload twice — exact preservation, zero duplication, zero scope expansion
    const s2 = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const s3 = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const snap3 = s3.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(snap3.trustedApplications, [HUAWEI_BROWSER]);
    assert.deepEqual(snap3.enabledServiceIds, snap1.enabledServiceIds);
    assert.equal(s2.getAppTargetProfileId('cand_079_googlephotos'), 'p_sg');
    assert.equal(s3.getAppTargetProfileId('cand_079_googlephotos'), 'p_sg');
  });
});

describe('2. Documented Probe URLs, module.json5 Sync, Shared Probe Logic & Non-Auto-Verification', () => {
  test('module.json5 querySchemes includes maps (50/50 exact API 20 ceiling) with zero duplicates', () => {
    const modJson = JSON.parse(fs.readFileSync(path.join(ENTRY_MAIN, 'module.json5'), 'utf8'));
    const declared = modJson.module.querySchemes || [];
    const required = HarmonyNativeAppProbeCatalogMod.HarmonyNativeAppProbeCatalog.getAllRequiredQuerySchemes();
    assert.equal(declared.length, 50);
    assert.equal(new Set(declared).size, declared.length);
    assert.ok(declared.includes('maps'));
    for (const r of required) {
      assert.ok(declared.includes(r), `module.json5 missing queryScheme "${r}"`);
    }
  });

  test('Tries documentedProbeUrls verbatim FIRST (Petal Maps, AMap, Baidu Maps) and never auto-verifies boolean hits', () => {
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;
    const cases = [
      ['cand_084_huabanditu', 'maps://navigation'],
      ['cand_081_gaodeditu', 'amapuri://com.amap.hmapp/open'],
      ['cand_082_baiduditu', 'baidumap://map/show']
    ];
    for (const [sid, expectedFirstUrl] of cases) {
      const tried = [];
      const res = HarmonyNativeAppProbeCatalog.probeSingleCandidate(sid, (url) => {
        tried.push(url);
        return url === expectedFirstUrl;
      });
      assert.equal(tried[0], expectedFirstUrl, `${sid} must probe documentedProbeUrl verbatim first`);
      // Single boolean hit MUST NOT auto-promote to device_verified!
      assert.equal(res.status, 'detected_presence_only', `${sid} must not auto-promote to detected/verified`);
      assert.equal(res.identityRecord, null);
      assert.equal(res.bundleName, '');
      assert.match(res.messageZh, /不自动升格/);
    }

    // Also verify batch probeInstalledApps respects documentedProbeUrl and sets canIndependentlySplit=false
    const batch = HarmonyNativeAppProbeCatalog.probeInstalledApps((url) => url === 'maps://navigation');
    const petal = batch.probedPresenceItems.find((i) => i.stableId === 'cand_084_huabanditu');
    assert.equal(petal.entryStatus, 'entry_reachable');
    assert.equal(petal.matchedProbeUrl, 'maps://navigation');
    assert.equal(petal.probeEvidenceKind, 'vendor_documented_url');
    assert.equal(petal.canIndependentlySplit, false);
    assert.equal(batch.verifiedIdentities.length, 0);

    // Search still finds non-probed apps honestly without reporting "未安装"
    const notFound = HarmonyNativeAppProbeCatalog.probeSingleCandidate('cand_081_gaodeditu', () => false);
    assert.equal(notFound.status, 'unknown_not_openable');
    assert.match(notFound.messageZh, /未直接判为未安装/);

    const errRes = HarmonyNativeAppProbeCatalog.probeSingleCandidate('cand_081_gaodeditu', () => {
      throw new Error('17700055');
    });
    assert.equal(errRes.status, 'permission_or_error_unknown');
    assert.match(errRes.messageZh, /未知/);
  });

  test('Handles install/uninstall transitions across foreground refreshes & never leaks stale generation', async () => {
    const coord = new AppVisibilityRefreshCoordinatorMod.AppVisibilityRefreshCoordinator(12);
    let weixinInstalled = true;
    const probeFn = (link) => weixinInstalled && link.startsWith('weixin://');

    const run1 = await coord.refreshAsync(probeFn, { batchSize: 12 });
    assert.equal(run1.completed, true);
    assert.equal(run1.result.probedPresenceItems.find((i) => i.stableId === 'cand_002_weixin').entryStatus, 'entry_reachable');

    // Simulate user uninstalling WeChat and returning to foreground
    weixinInstalled = false;
    const run2 = await coord.refreshAsync(probeFn, { batchSize: 12, forceManual: true });
    assert.equal(run2.completed, true);
    assert.equal(run2.result.probedPresenceItems.find((i) => i.stableId === 'cand_002_weixin').entryStatus, 'not_found');
  });

  test('Both 出境易 and 卓易通 use identical host-only guard, reject unverified/mixed, and keep sub-app caveat', () => {
    const prior = {
      mode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: [HUAWEI_BROWSER],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userProxyDomains: [],
      userDirectDomains: []
    };
    const dnsPolicy = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'https', bypassPrivateCidrs: true };
    const tunConfig = { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] };

    for (const hostId of ['easyabroad', 'droitong']) {
      const res = ContainerHostPresetMod.ContainerHostPreset.evaluateContainerHostPlan({
        hostId,
        routingMode: 'host_all_to_node',
        priorScope: prior,
        requestedTrustedBundles: [],
        userConfirmedHostScope: true,
        attestation: null,
        nowMs: 1000,
        profile: null,
        dnsPolicy,
        tunConfig,
        smartRoutingEnabledServiceIds: [],
        userDirectDomains: [],
        userProxyDomains: [],
        serviceOutboundAssignments: []
      });
      assert.equal(res.ok, false);
      assert.equal(res.canWriteVpnConfig, false);
      assert.deepEqual(res.targetScope.trustedApplications, [HUAWEI_BROWSER]);
      assert.match(res.unavailableReasonZh, /已收录，暂不能自动确认/);
      assert.match(res.gapDisclosure.subAppIdentityCaveatZh, /无法保证全部覆盖/);
    }
  });
});
