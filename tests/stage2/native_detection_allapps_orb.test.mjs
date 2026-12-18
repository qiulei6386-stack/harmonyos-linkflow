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
let AppSearchCatalogDataMod;
let SmartRoutingRulesMod;
let ProfileConfigManagerMod;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let HarmonyNativeAppProbeCatalogMod;
let ThemeTokensMod;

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

class CountingMemoryStorage {
  constructor() {
    this.map = new Map();
    this.writeCount = 0;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, content) {
    this.writeCount += 1;
    this.map.set(key, content);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
  }
}

function makeDummyProfile(profileId, name, server) {
  return {
    profileId,
    name,
    protocol: 'vless',
    server,
    serverPort: 443,
    credential: '11111111-2222-3333-4444-555555555555',
    tlsEnabled: true,
    serverName: 'example.com',
    reality: {
      publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      shortId: '01234567',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    },
    transport: {
      type: 'tcp',
      path: '',
      host: '',
      serviceName: ''
    }
  };
}

function matchRuleEntry(domain, entry) {
  if (Array.isArray(entry.domain) && entry.domain.includes(domain)) {
    return true;
  }
  if (Array.isArray(entry.domain_suffix)) {
    for (const suf of entry.domain_suffix) {
      if (domain === suf || domain.endsWith(`.${suf}`)) {
        return true;
      }
    }
  }
  return false;
}

function replaySingBoxDomain(domain, cfg, cnRuleEntry) {
  const rsMap = new Map();
  for (const rs of cfg.route.rule_set || []) {
    if (rs.type === 'inline') {
      rsMap.set(rs.tag, rs.rules || []);
    } else if (rs.tag === 'lf-cn-domains') {
      rsMap.set(rs.tag, [cnRuleEntry]);
    } else {
      rsMap.set(rs.tag, []);
    }
  }
  const matchRule = (rule) => {
    if (Array.isArray(rule.rule_set)) {
      return rule.rule_set.some((tag) => (rsMap.get(tag) || []).some((entry) => matchRuleEntry(domain, entry)));
    }
    return matchRuleEntry(domain, rule);
  };
  let routeOutbound = cfg.route.final;
  for (const r of cfg.route.rules || []) {
    if (r.outbound && matchRule(r)) {
      routeOutbound = r.outbound;
      break;
    }
  }
  let dnsServer = cfg.dns.final;
  for (const r of cfg.dns.rules || []) {
    if (r.action === 'evaluate' || r.action === 'respond' || r.match_response) {
      continue;
    }
    if (r.server && matchRule(r)) {
      dnsServer = r.server;
      break;
    }
  }
  return { routeOutbound, dnsServer };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p1-native-orb-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  const catalogDataPath = transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  const rulesPath = transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  const pcmPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const presenterPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);
  const nativeProbePath = transpileRelFile('core/HarmonyNativeAppProbeCatalog.ets', tmpDir);
  const themePath = transpileRelFile('ui/ThemeTokens.ets', tmpDir);

  ProbeModelsMod = await import(pathToFileURL(probePath).href);
  AppSearchCatalogDataMod = await import(pathToFileURL(catalogDataPath).href);
  SmartRoutingRulesMod = await import(pathToFileURL(rulesPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(pcmPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(presenterPath).href);
  HarmonyNativeAppProbeCatalogMod = await import(pathToFileURL(nativeProbePath).href);
  ThemeTokensMod = await import(pathToFileURL(themePath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. Lawful On-Device HarmonyOS 7.0 Recognition (Batch + On-Demand Single Probe)', () => {
  test('module.json5 declares required public querySchemes (<=50), zero duplicates, zero privileged permissions, zero Android package guesses', () => {
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;
    const { createBuiltinAppCatalogCandidates } = AppSearchCatalogDataMod;

    const modJson = JSON.parse(fs.readFileSync(path.join(ENTRY_MAIN, 'module.json5'), 'utf8'));
    const declaredSchemes = modJson.module.querySchemes || [];
    const requiredSchemes = HarmonyNativeAppProbeCatalog.getAllRequiredQuerySchemes();

    assert.ok(
      declaredSchemes.length <= HarmonyNativeAppProbeCatalog.MAX_QUERY_SCHEMES_LIMIT,
      `querySchemes count (${declaredSchemes.length}) must stay <= 50`
    );
    assert.equal(new Set(declaredSchemes).size, declaredSchemes.length, 'querySchemes must not contain duplicates');
    for (const req of requiredSchemes) {
      assert.ok(declaredSchemes.includes(req), `module.json5 querySchemes missing "${req}"`);
    }

    const perms = (modJson.module.requestPermissions || []).map((p) => p.name);
    for (const forbidden of [
      'ohos.permission.GET_BUNDLE_INFO_PRIVILEGED',
      'ohos.permission.GET_INSTALLED_BUNDLE_LIST',
      'ohos.permission.MANAGE_VPN'
    ]) {
      assert.equal(perms.includes(forbidden), false, `module.json5 must NEVER request ${forbidden}`);
    }

    const catalogIds = new Set(createBuiltinAppCatalogCandidates().map((c) => c.stableId));
    const forbiddenAndroid = new Set([
      'com.tencent.mm',
      'com.tencent.mobileqq',
      'com.whatsapp',
      'com.twitter.android',
      'com.facebook.katana',
      'com.instagram.android'
    ]);
    for (const spec of HarmonyNativeAppProbeCatalog.createOfficialProbeSpecs()) {
      assert.ok(catalogIds.has(spec.stableId), `probe spec ${spec.stableId} must map to built-in catalog`);
      assert.equal(forbiddenAndroid.has(spec.bundleName), false, `must not guess Android package ${spec.bundleName}`);
    }
  });

  test('probeSingleCandidate detects installed QQ/WeChat and NEVER claims uninstalled on false or error', () => {
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;

    const qqHit = HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      'cand_001_qq',
      (link) => link.startsWith('mqq://')
    );
    assert.equal(qqHit.status, 'detected');
    assert.equal(qqHit.bundleName, 'com.tencent.mqq');
    assert.ok(qqHit.identityRecord !== null);
    assert.match(qqHit.messageZh, /分流范围未变/);

    const wxFalse = HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      'cand_002_weixin',
      () => false
    );
    assert.equal(wxFalse.status, 'unknown_not_openable');
    assert.equal(wxFalse.identityRecord, null);
    assert.match(wxFalse.messageZh, /未知/);
    assert.match(wxFalse.messageZh, /未直接判为未安装/);

    const wxError = HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      'cand_002_weixin',
      () => {
        throw new Error('17700055 query denied');
      }
    );
    assert.equal(wxError.status, 'permission_or_error_unknown');
    assert.equal(wxError.identityRecord, null);
    assert.match(wxError.messageZh, /未知/);

    const unsupported = HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      'cand_003_whatsapp',
      () => true
    );
    assert.equal(unsupported.status, 'unsupported_candidate');
    assert.equal(unsupported.identityRecord, null);
  });
});

describe('2. Unified Native Identity Merge + Browser-Preserving Smart Scope + Single-Tunnel Disclosure', () => {
  test('mergeDetectedNativeIdentities preserves opt-in references, never expands scope, and keeps dormant exceptions inactive', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;

    const storage = new CountingMemoryStorage();
    const store = new SplitTunnelStore(storage);

    // User manually opts in WeChat via reference identity (40a07d6 flow)
    const err = store.enableReferenceIdentity('cand_002_weixin', SELF_BUNDLE);
    assert.equal(err, '');

    // Device probe detects QQ (but not WeChat)
    const probe = HarmonyNativeAppProbeCatalog.probeInstalledApps((link) => link.startsWith('mqq://'));
    store.mergeDetectedNativeIdentities(probe.verifiedIdentities, SELF_BUNDLE);

    // Both QQ (device-detected) AND WeChat (user opt-in reference) remain verified!
    const qqItem = store.searchCatalogApps('QQ', 'all')[0];
    const wxItem = store.searchCatalogApps('微信', 'all')[0];
    assert.equal(qqItem.effectiveIdentityStatus, 'device_verified');
    assert.equal(qqItem.effectiveBundleName, 'com.tencent.mqq');
    assert.match(qqItem.effectiveIdentitySourceZh, /检测到/);
    assert.equal(wxItem.effectiveIdentityStatus, 'device_verified');
    assert.equal(wxItem.effectiveBundleName, 'com.tencent.wechat');

    // Default scope stays untouched (browser-only, valid, no silent expansion)
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(res.trustedApplications, [HUAWEI_BROWSER]);
    assert.equal(res.valid, true);
    assert.equal(res.requiresScopeConfirmation, false);
  });

  test('addNativeAppToSmartScope preserves Huawei Browser, requires explicit confirmation, and restores cleanly on cancel', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;
    const { SplitTunnelMode } = ProbeModelsMod;

    const storage = new CountingMemoryStorage();
    const store = new SplitTunnelStore(storage);
    const probe = HarmonyNativeAppProbeCatalog.probeInstalledApps((link) => link.startsWith('mqq://'));
    store.setDiscoveredNativeApps(probe.discoveredApps);
    store.mergeDetectedNativeIdentities(probe.verifiedIdentities, SELF_BUNDLE);

    const qqSearch = store.searchCatalogApps('QQ', 'all')[0];
    const plan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      qqSearch,
      'auto',
      store.resolveEffectiveSplitConfig(SELF_BUNDLE),
      store.getAllApps()
    );
    // Both safe plans offered: allow_list_all_vpn (for 100% VPN) AND add_app_follow_smart (preserving browser)
    const kinds = plan.safePlans.map((p) => p.actionKind);
    assert.ok(kinds.includes('allow_list_all_vpn'), 'must offer allow_list_all_vpn safe plan');
    assert.ok(kinds.includes('add_app_follow_smart'), 'must offer browser-preserving add_app_follow_smart safe plan');
    // Single-tunnel limitation must be honestly disclosed in BOTH statusNotice and add_app_follow_smart preview!
    assert.match(plan.statusNotice, /单隧道内同一名单共用同一套/);
    assert.match(plan.safePlans.find((p) => p.actionKind === 'add_app_follow_smart').impactPreview, /单隧道内同一名单共用同一套/);

    // Execute browser-preserving smart scope addition
    const addRes = store.addNativeAppToSmartScope('cand_001_qq', SELF_BUNDLE);
    assert.equal(addRes.ok, true);
    assert.equal(addRes.requiresConfirmation, true);

    const pending = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(pending.mode, SplitTunnelMode.ALLOW_LIST);
    assert.ok(pending.trustedApplications.includes(HUAWEI_BROWSER), 'Huawei Browser MUST be preserved');
    assert.ok(pending.trustedApplications.includes('com.tencent.mqq'), 'QQ MUST be added');
    assert.equal(pending.requiresScopeConfirmation, true);
    assert.equal(pending.valid, false, 'unconfirmed scope expansion must not be valid');

    // Cancel restores exact original browser-only scope!
    store.cancelPendingScopeExpansion();
    const canceled = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(canceled.trustedApplications, [HUAWEI_BROWSER]);
    assert.equal(canceled.valid, true);
    assert.equal(canceled.requiresScopeConfirmation, false);

    // Re-apply and confirm succeeds cleanly
    store.addNativeAppToSmartScope('cand_001_qq', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(confirmed.valid, true);
    assert.equal(confirmed.requiresScopeConfirmation, false);
    assert.deepEqual(confirmed.trustedApplications.slice().sort(), [HUAWEI_BROWSER, 'com.tencent.mqq'].sort());
  });

  test('4-way distinction: native app vs website-only vs unverified vs shared container — never fakes native VPN from web hit', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new CountingMemoryStorage());
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const apps = store.getAllApps();

    // 1. Website-only apps (WhatsApp, Facebook, X, ChatGPT, Google Photos) must explicitly say browser/website only
    for (const query of ['WhatsApp', 'Facebook', 'X', 'ChatGPT', 'Google 相册']) {
      const item = store.searchCatalogApps(query, 'all')[0];
      assert.ok(item, `must find ${query}`);
      const plan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(item, 'auto', res, apps);
      assert.equal(plan.isWebsiteRuleOnly, true, `${query} must be website-only when native ID unverified`);
      assert.match(plan.scopeKindBadge, /仅浏览器网站|仅支持网站|网站规则/);
      const forceOpt = plan.options.find((o) => o.policy === 'force_vpn');
      assert.ok(forceOpt, `${query} must expose force_vpn option`);
      assert.match(forceOpt.effectLine, /只影响浏览器里的|不影响/);
    }

    // 2. Shared container (unverified shared container like Chrome/Edge -> 共享容器; verified 华为浏览器 -> 已核实浏览器)
    const sharedCandidate = store.getAppSearchEngine().getAllCandidates().find(
      (c) => c.variantType === 'shared_container' && c.identityStatus !== 'device_verified' && c.linkedServiceIds.length === 0
    );
    assert.ok(sharedCandidate, 'catalog must contain an unverified shared_container candidate');
    const sharedItem = store.searchCatalogApps(sharedCandidate.name, 'all').find((r) => r.candidate.stableId === sharedCandidate.stableId);
    assert.ok(sharedItem);
    const sharedPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(sharedItem, 'auto', res, apps);
    assert.match(sharedPlan.scopeKindBadge, /共享容器/);

    const huaweiBrowser = store.searchCatalogApps('华为浏览器', 'all')[0];
    assert.ok(huaweiBrowser);
    const browserPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(huaweiBrowser, 'auto', res, apps);
    assert.match(browserPlan.scopeKindBadge, /已核实浏览器/);

    // 3. Unverified non-web app must honestly state identity unknown and disable force_vpn
    const unverifiedItem = store.searchCatalogApps('美团', 'all')[0];
    assert.ok(unverifiedItem);
    const unverifiedPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(unverifiedItem, 'auto', res, apps);
    assert.equal(unverifiedPlan.isIdentityVerified, false);
    assert.match(unverifiedPlan.statusNotice, /暂时无法识别|未知/);
    const unvForce = unverifiedPlan.options.find((o) => o.policy === 'force_vpn');
    assert.equal(unvForce.enabled, false, 'unverified app without web rules must disable force_vpn');
  });
});

describe('3. Unified Shared CDN Priority (static.xx.fbcdn.net) & Dedicated Node A->B->A + CN Direct Regression', () => {
  test('static.xx.fbcdn.net resolves identically across SmartRoutingRules.evaluateTarget, sing-box route, and sing-box DNS for A/B, B/A, and B/C', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const svcDoc = SmartRoutingRules.createBuiltinServiceGroups();
    const profileA = makeDummyProfile('prof_a', 'Node-A-US', '198.51.100.10');
    const profileB = makeDummyProfile('prof_b', 'Node-B-SG', '198.51.100.20');
    const profileC = makeDummyProfile('prof_c', 'Node-C-JP', '198.51.100.30');
    const tagB = SmartRoutingRules.buildOutboundTagForProfile(profileB.profileId);
    const dnsB = SmartRoutingRules.buildDnsTagForProfile(profileB.profileId);
    const tagC = SmartRoutingRules.buildOutboundTagForProfile(profileC.profileId);
    const dnsC = SmartRoutingRules.buildDnsTagForProfile(profileC.profileId);
    const cnSuffixes = ['baidu.com', 'qq.com', 'taobao.com'];
    const cnRuleEntry = { domain_suffix: cnSuffixes };

    const checkPair = (fbProfile, msProfile, expectedWinProfile, expectedOutboundTag, expectedDnsTag, extras) => {
      const store = new SplitTunnelStore(new CountingMemoryStorage());
      store.setRoutingPolicy('designated_only', SELF_BUNDLE);
      store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

      const fbId = store.searchCatalogApps('Facebook', 'all')[0].candidate.stableId;
      const msId = store.searchCatalogApps('Messenger', 'all')[0].candidate.stableId;
      assert.equal(store.setAppTargetNode(fbId, fbProfile.profileId, fbProfile.name, SELF_BUNDLE).ok, true);
      assert.equal(store.setAppTargetNode(msId, msProfile.profileId, msProfile.name, SELF_BUNDLE).ok, true);
      store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

      const eff = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
      const selection = {
        routingPolicy: eff.routingPolicy,
        enabledServiceIds: eff.enabledServiceIds,
        userDirectDomains: eff.userDirectDomains,
        userProxyDomains: eff.userProxyDomains,
        enableIpv6Rules: true,
        serviceOutboundAssignments: eff.serviceNodeBindings
      };

      const built = ProfileConfigManager.buildSingBoxConfig(
        profileA,
        ProfileConfigManager.createDefaultDnsPolicy(),
        {
          tunAddressCidr: '10.88.0.2/24',
          mtu: 1400,
          stack: 'gvisor',
          splitMode: eff.mode,
          splitBundleNames: eff.trustedApplications
        },
        selection,
        svcDoc,
        'cn_domains.json',
        'cn_ip.json',
        extras
      );
      assert.equal(built.valid, true, built.validation.errors.join('; '));
      const cfg = JSON.parse(built.configJson);

      const replay = replaySingBoxDomain('static.xx.fbcdn.net', cfg, cnRuleEntry);
      const preview = SmartRoutingRules.evaluateTarget(
        'static.xx.fbcdn.net',
        selection,
        svcDoc,
        [],
        cnSuffixes,
        []
      );

      // Map preview profileId to actual sing-box outbound/DNS tag (primary uses proxy/dns-remote)
      const previewResolvedOutbound = preview.assignedProfileId === profileA.profileId ? 'proxy' : preview.outboundTag;
      const previewResolvedDns = preview.assignedProfileId === profileA.profileId ? 'dns-remote' : preview.dnsServerTag;

      assert.equal(preview.assignedProfileId, expectedWinProfile.profileId);
      assert.equal(replay.routeOutbound, expectedOutboundTag);
      assert.equal(replay.dnsServer, expectedDnsTag);
      assert.equal(previewResolvedOutbound, replay.routeOutbound, 'preview outbound must match sing-box route');
      assert.equal(previewResolvedDns, replay.dnsServer, 'preview DNS must match sing-box DNS');
      assert.match(preview.caveatZh, /共享资源域名/, 'preview must warn about shared CDN conflict');

      // Domestic sites ALWAYS stay direct
      for (const cnHost of ['www.baidu.com', 'weixin.qq.com', 'im.qq.com']) {
        const cnReplay = replaySingBoxDomain(cnHost, cfg, cnRuleEntry);
        assert.equal(cnReplay.routeOutbound, 'direct', `${cnHost} must route direct`);
        assert.equal(cnReplay.dnsServer, 'dns-direct', `${cnHost} DNS must route direct`);
      }
    };

    const extraB = {
      profileId: profileB.profileId,
      profileName: profileB.name,
      outboundTag: tagB,
      dnsServerTag: dnsB,
      profile: profileB
    };
    const extraC = {
      profileId: profileC.profileId,
      profileName: profileC.name,
      outboundTag: tagC,
      dnsServerTag: dnsC,
      profile: profileC
    };

    // Case 1: Facebook=A (primary), Messenger=B (dedicated) -> canonical facebook_core wins across ALL 3 (preview, route, DNS)
    checkPair(profileA, profileB, profileA, 'proxy', 'dns-remote', [extraB]);
    // Case 2: Facebook=B (dedicated), Messenger=A (primary) -> canonical facebook_core wins across ALL 3
    checkPair(profileB, profileA, profileB, tagB, dnsB, [extraB]);
    // Case 3: Facebook=B, Messenger=C -> canonical facebook_core wins across ALL 3
    checkPair(profileB, profileC, profileB, tagB, dnsB, [extraB, extraC]);
  });

  test('A -> B -> A dedicated node switch and restore leaves zero stale outbounds or DNS servers', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const svcDoc = SmartRoutingRules.createBuiltinServiceGroups();
    const profileA = makeDummyProfile('prof_a', 'Node-A', '198.51.100.10');
    const profileB = makeDummyProfile('prof_b', 'Node-B', '198.51.100.20');
    const extraB = {
      profileId: profileB.profileId,
      profileName: profileB.name,
      outboundTag: 'node_prof_b',
      dnsServerTag: 'dns-node-prof_b',
      profile: profileB
    };
    const cnRuleEntry = { domain_suffix: ['baidu.com', 'qq.com'] };

    const store = new SplitTunnelStore(new CountingMemoryStorage());
    store.applyOneTapSmartCnDirect(SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const xId = store.searchCatalogApps('X', 'all')[0].candidate.stableId;

    const buildAndCheck = (extras) => {
      const eff = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
      const built = ProfileConfigManager.buildSingBoxConfig(
        profileA,
        ProfileConfigManager.createDefaultDnsPolicy(),
        {
          tunAddressCidr: '10.88.0.2/24',
          mtu: 1400,
          stack: 'gvisor',
          splitMode: eff.mode,
          splitBundleNames: eff.trustedApplications
        },
        {
          routingPolicy: eff.routingPolicy,
          enabledServiceIds: eff.enabledServiceIds,
          userDirectDomains: eff.userDirectDomains,
          userProxyDomains: eff.userProxyDomains,
          enableIpv6Rules: true,
          serviceOutboundAssignments: eff.serviceNodeBindings
        },
        svcDoc,
        'cn_domains.json',
        'cn_ip.json',
        extras
      );
      assert.equal(built.valid, true);
      return JSON.parse(built.configJson);
    };

    // Phase 1: Baseline A
    const cfg1 = buildAndCheck([]);
    assert.equal(replaySingBoxDomain('x.com', cfg1, cnRuleEntry).routeOutbound, 'proxy');
    assert.equal(replaySingBoxDomain('www.baidu.com', cfg1, cnRuleEntry).routeOutbound, 'direct');

    // Phase 2: Pin X -> B
    assert.equal(store.setAppTargetNode(xId, profileB.profileId, profileB.name, SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const cfg2 = buildAndCheck([extraB]);
    assert.equal(replaySingBoxDomain('x.com', cfg2, cnRuleEntry).routeOutbound, 'node_prof_b');
    assert.equal(replaySingBoxDomain('x.com', cfg2, cnRuleEntry).dnsServer, 'dns-node-prof_b');
    assert.equal(replaySingBoxDomain('www.baidu.com', cfg2, cnRuleEntry).routeOutbound, 'direct');

    // Phase 3: Restore X -> A (clear pin)
    assert.equal(store.setAppTargetNode(xId, '', '', SELF_BUNDLE).ok, true);
    const cfg3 = buildAndCheck([]);
    assert.equal(replaySingBoxDomain('x.com', cfg3, cnRuleEntry).routeOutbound, 'proxy');
    assert.equal(cfg3.outbounds.some((o) => o.tag === 'node_prof_b'), false, 'stale B outbound must not remain');
    assert.equal(cfg3.dns.servers.some((s) => s.tag === 'dns-node-prof_b'), false, 'stale B DNS must not remain');
  });
});

describe('4. Flagship Animated Power Orb & Verifying-State Safety + Zero Jargon', () => {
  test('ThemeTokens dark/light palettes provide all orb visual tokens and HomeTabView pauses animation when hidden & shows calm radar while verifying', () => {
    const { ThemeColors } = ThemeTokensMod;
    for (const mode of ['dark', 'light']) {
      const p = ThemeColors.getPalette(mode);
      assert.ok(p.orbSpecularBorder.startsWith('#'));
      assert.ok(p.orbPulseWave.startsWith('#'));
      assert.ok(p.orbConnectedBurst.startsWith('#'));
      assert.ok(p.orbSweepTrack.startsWith('#'));
      assert.ok(p.orbPressedTint.startsWith('#'));
    }

    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'), 'utf8');
    assert.ok(homeSrc.includes('isVerifyingConnection'), 'HomeTabView must accept isVerifyingConnection');
    assert.ok(homeSrc.includes('aboutToDisappear'), 'HomeTabView must stop timers in aboutToDisappear');
    assert.ok(homeSrc.includes('uiVisible'), 'HomeTabView must gate animations by uiVisible');
    assert.ok(homeSrc.includes('ProgressType.Ring'), 'HomeTabView must render animated spinner ring');

    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    assert.ok(splitSrc.includes('本机应用（'), 'SplitTunnelTabView must section native apps');
    assert.ok(splitSrc.includes('网站（'), 'SplitTunnelTabView must section website services');
    assert.ok(splitSrc.includes('待核实（'), 'SplitTunnelTabView must section unverified entries');
    assert.ok(splitSrc.includes('检测本机是否安装'), 'SplitTunnelTabView must offer on-demand native probe');
  });
});
