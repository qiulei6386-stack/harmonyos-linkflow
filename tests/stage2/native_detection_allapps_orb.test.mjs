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
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const pcmPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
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
      // Messenger and Facebook share a CDN domain. Reproduce the preview and explicit confirmation used by Index.
      const conflict = store.previewAppTargetNodeAssignment(msId, msProfile.profileId, msProfile.name);
      assert.equal(conflict.hasConflict, true);
      assert.ok(conflict.overlappingApps.some((app) => app.stableId === fbId));
      assert.ok(conflict.conflictSnapshotHash);
      const blocked = store.setAppTargetNode(msId, msProfile.profileId, msProfile.name, SELF_BUNDLE);
      assert.equal(blocked.ok, false);
      assert.equal(blocked.requiresConfirmation, true);
      assert.equal(store.setAppTargetNode(msId, msProfile.profileId, msProfile.name, SELF_BUNDLE, true, conflict.conflictSnapshotHash).ok, true);
      assert.equal(store.getAppTargetProfileId(fbId), fbProfile.profileId);
      assert.equal(store.getAppTargetProfileId(msId), msProfile.profileId);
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

    // Case 1: Facebook=A (suffix fbcdn.net), Messenger=B (exact static.xx.fbcdn.net) -> exact messenger_core wins across ALL 3 (preview, route, DNS)
    checkPair(profileA, profileB, profileB, tagB, dnsB, [extraB]);
    // Case 2: Facebook=B (suffix fbcdn.net), Messenger=A (exact static.xx.fbcdn.net) -> exact messenger_core wins across ALL 3
    checkPair(profileB, profileA, profileA, 'proxy', 'dns-remote', [extraB]);
    // Case 3: Facebook=B (suffix fbcdn.net), Messenger=C (exact static.xx.fbcdn.net) -> exact messenger_core wins across ALL 3
    checkPair(profileB, profileC, profileC, tagC, dnsC, [extraB, extraC]);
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
    assert.ok(splitSrc.includes('网站（') || splitSrc.includes('海外 App 与规则（'), 'SplitTunnelTabView must section overseas app & website rules');
    assert.ok(splitSrc.includes('待核实（'), 'SplitTunnelTabView must section unverified entries');
    assert.ok(splitSrc.includes('检测本机是否安装'), 'SplitTunnelTabView must offer on-demand native probe');
  });
});

describe('5. App-First All-Apps Mode, Installed-Only Proxied List & Visual Contrast', () => {
  test('13 overseas presence probes stay within 50 querySchemes, map to catalog, never guess Android bundleNames, and report detected_presence_only accurately', () => {
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;
    const { createBuiltinAppCatalogCandidates } = AppSearchCatalogDataMod;
    const catalogIds = new Set(createBuiltinAppCatalogCandidates().map((c) => c.stableId));
    const overseasSpecs = HarmonyNativeAppProbeCatalog.createOverseasPresenceProbeSpecs();
    assert.equal(overseasSpecs.length, 13, 'must include 13 top overseas presence probes');
    for (const spec of overseasSpecs) {
      assert.ok(catalogIds.has(spec.stableId), `overseas probe ${spec.stableId} must map to built-in catalog`);
      assert.equal(spec.bundleName, '', `overseas presence probe ${spec.stableId} must NEVER inject a guessed bundleName`);
      assert.ok(spec.probeSchemes.length >= 1, `overseas probe ${spec.stableId} must declare at least 1 scheme`);
    }

    const batch = HarmonyNativeAppProbeCatalog.probeInstalledApps((link) => {
      return link.startsWith('weixin://') || link.startsWith('whatsapp://') || link.startsWith('twitter://');
    });
    assert.ok(batch.probedPresenceItems.length >= 46, 'must report presence for browser + 32 official + 13 overseas apps');

    const byId = new Map(batch.probedPresenceItems.map((p) => [p.stableId, p]));
    assert.equal(byId.get('cand_051_huaweiliulanqi').installedOnDevice, true);
    assert.equal(byId.get('cand_002_weixin').installedOnDevice, true);
    assert.equal(byId.get('cand_002_weixin').hasVerifiedBundle, true);
    assert.equal(byId.get('cand_001_qq').installedOnDevice, false);
    assert.equal(byId.get('cand_007_whatsapp').installedOnDevice, true);
    assert.equal(byId.get('cand_007_whatsapp').hasVerifiedBundle, false);
    assert.equal(byId.get('cand_007_whatsapp').bundleName, '');
    assert.equal(byId.get('cand_016_x').installedOnDevice, true);
    assert.equal(byId.get('cand_006_telegram').installedOnDevice, false);

    // Single overseas probe: detected_presence_only on true (no fake bundleName), unknown on false
    const waHit = HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      'cand_007_whatsapp',
      (link) => link.startsWith('whatsapp://')
    );
    assert.equal(waHit.status, 'detected_presence_only');
    assert.equal(waHit.bundleName, '');
    assert.equal(waHit.identityRecord, null);
    assert.match(waHit.messageZh, /全部 App 用 VPN/);

    const waMiss = HarmonyNativeAppProbeCatalog.probeSingleCandidate(
      'cand_007_whatsapp',
      () => false
    );
    assert.equal(waMiss.status, 'unknown_not_openable');
    assert.equal(waMiss.identityRecord, null);
  });

  test('buildProxiedInstalledApps strictly excludes every uninstalled app and honors ALLOW_LIST, ALL_APPS, BYPASS_LIST, force_direct, and dedicated nodes', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
    const { HarmonyNativeAppProbeCatalog } = HarmonyNativeAppProbeCatalogMod;
    const { SplitTunnelMode } = ProbeModelsMod;

    const store = new SplitTunnelStore(new CountingMemoryStorage());
    // Simulate a phone with Huawei Browser + WeChat + WhatsApp + LinkedIn installed; QQ + Telegram + X NOT installed.
    const probe = HarmonyNativeAppProbeCatalog.probeInstalledApps((link) => {
      return link.startsWith('weixin://') || link.startsWith('whatsapp://') || link.startsWith('linkedin://');
    });
    store.setDiscoveredNativeApps(probe.discoveredApps);
    store.mergeDetectedNativeIdentities(probe.verifiedIdentities, SELF_BUNDLE);
    const serviceLinkedIds = store
      .getAppSearchEngine()
      .getAllCandidates()
      .filter((c) => c.linkedServiceIds.length > 0)
      .map((c) => c.stableId);

    // 1. Default ALLOW_LIST ([华为浏览器]): ONLY Huawei Browser appears — installed WeChat/WhatsApp NOT included yet, uninstalled apps NEVER shown
    const resDefault = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const rowsDefault = SplitPlainLanguagePresenter.buildProxiedInstalledApps(
      probe.probedPresenceItems,
      resDefault,
      serviceLinkedIds
    );
    assert.deepEqual(rowsDefault.map((r) => r.stableId), ['cand_051_huaweiliulanqi']);

    // 2. Enable ALL_APPS + confirm: installed Huawei Browser, WeChat, WhatsApp, LinkedIn appear; ALL uninstalled apps (QQ, Telegram, X, etc.) strictly absent!
    const upRes = store.enableAllAppsSmartMode(SELF_BUNDLE);
    assert.equal(upRes.ok, true);
    assert.equal(upRes.requiresConfirmation, true, 'enableAllAppsSmartMode MUST require explicit user confirmation');
    // Verify cancel restores browser-only cleanly first!
    store.cancelPendingScopeExpansion();
    assert.equal(store.getMode(), SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(store.resolveEffectiveSplitConfig(SELF_BUNDLE).trustedApplications, [HUAWEI_BROWSER]);

    // Now re-enable ALL_APPS and confirm
    store.enableAllAppsSmartMode(SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    // Pin LinkedIn to US dedicated node
    const pinRes = store.setAppTargetNode('cand_123_linkedin', 'prof_us', '美国节点', SELF_BUNDLE);
    assert.equal(pinRes.ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const resAll = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const rowsAll = SplitPlainLanguagePresenter.buildProxiedInstalledApps(
      probe.probedPresenceItems,
      resAll,
      serviceLinkedIds
    );
    const idsAll = rowsAll.map((r) => r.stableId);
    assert.ok(idsAll.includes('cand_051_huaweiliulanqi'));
    assert.ok(idsAll.includes('cand_002_weixin'));
    assert.ok(idsAll.includes('cand_007_whatsapp'));
    assert.ok(idsAll.includes('cand_123_linkedin'));
    // Uninstalled apps MUST NEVER appear!
    assert.equal(idsAll.includes('cand_001_qq'), false, 'uninstalled QQ must NEVER appear in proxied list');
    assert.equal(idsAll.includes('cand_006_telegram'), false, 'uninstalled Telegram must NEVER appear in proxied list');
    assert.equal(idsAll.includes('cand_016_x'), false, 'uninstalled X must NEVER appear in proxied list');
    // Dedicated node app sorts to the very top with its node badge!
    assert.equal(rowsAll[0].stableId, 'cand_123_linkedin');
    assert.equal(rowsAll[0].proxyBadge, '专用节点：美国节点');
    assert.equal(rowsAll[0].canSelectNode, true);

    // 3. Quick-exclude WeChat from ALL_APPS -> switches to BYPASS_LIST, removes WeChat from proxied list WITHOUT excluding Huawei Browser!
    const exWx = store.quickExcludeInstalledApp('com.tencent.wechat', 'cand_002_weixin', SELF_BUNDLE);
    assert.equal(exWx.ok, true);
    const resBypass = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resBypass.mode, SplitTunnelMode.BYPASS_LIST);
    assert.ok(resBypass.blockedApplications.includes('com.tencent.wechat'));
    assert.equal(
      resBypass.blockedApplications.includes(HUAWEI_BROWSER),
      false,
      'switching ALL_APPS -> BYPASS_LIST via quickExcludeInstalledApp MUST NOT accidentally exclude Huawei Browser'
    );
    const rowsBypass = SplitPlainLanguagePresenter.buildProxiedInstalledApps(
      probe.probedPresenceItems,
      resBypass,
      serviceLinkedIds
    );
    assert.equal(rowsBypass.some((r) => r.stableId === 'cand_002_weixin'), false, 'excluded WeChat must leave proxied list');
    assert.equal(rowsBypass.some((r) => r.stableId === 'cand_051_huaweiliulanqi'), true, 'Huawei Browser must stay proxied');
    assert.equal(rowsBypass.some((r) => r.stableId === 'cand_007_whatsapp'), true, 'installed WhatsApp must stay proxied');

    // 4. Quick-exclude a second app while already in BYPASS_LIST preserves WeChat exclusion too
    const exExtra = store.quickExcludeInstalledApp('com.taobao.taobao4hmos', '', SELF_BUNDLE);
    assert.equal(exExtra.ok, true);
    const resBypass2 = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.ok(resBypass2.blockedApplications.includes('com.tencent.wechat'));
    assert.ok(resBypass2.blockedApplications.includes('com.taobao.taobao4hmos'));
    assert.equal(resBypass2.blockedApplications.includes(HUAWEI_BROWSER), false);
  });

  test('In ALL_APPS mode overseas apps show App-first rules (NOT 仅支持网站), and SplitTunnelTabView enforces deepened installed vs disabled grey uninstalled UI with zero jargon', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    const store = new SplitTunnelStore(new CountingMemoryStorage());
    store.enableAllAppsSmartMode(SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const resAll = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    for (const q of ['WhatsApp', 'Facebook', 'X', 'ChatGPT', 'LinkedIn']) {
      const item = store.searchCatalogApps(q, 'all')[0];
      assert.ok(item, `must find ${q}`);
      const plan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(item, 'auto', resAll, store.getAllApps());
      assert.equal(plan.scopeKindBadge, 'App 规则（全 App 走 VPN）', `${q} in ALL_APPS must show App-first badge, not 仅支持网站`);
      assert.match(plan.options[1].effectLine, /App 与网页/);
    }

    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    const appsStart = splitSrc.indexOf('private buildAdvancedSubpage()');
    const simpleStart = splitSrc.indexOf('private buildSimpleRouting()');
    assert.ok(appsStart > 0 && simpleStart > appsStart);
    const advancedApps = splitSrc.slice(appsStart, simpleStart);
    assert.ok(!splitSrc.slice(simpleStart).includes('onEnableAllAppsSmartMode'));

    assert.ok(advancedApps.includes('开启全部 App 用 VPN（智能分流 · 需确认）'), 'Advanced must keep the explicit All-App VPN action');
    assert.ok(advancedApps.includes('当前走代理的 App（'), 'Must include dedicated installed-only proxied apps card');
    assert.ok(advancedApps.includes('仅显示本机已安装'), 'Proxied apps card must declare installed-only guarantee');
    assert.ok(advancedApps.includes('未发现公开入口的应用（'), 'Must render not_found apps clearly in grey disabled section without claiming uninstalled');
    assert.ok(advancedApps.includes('.opacity(0.42)'), 'Uninstalled apps must be greyed out visually');
    assert.ok(advancedApps.includes('.enabled(false)') || advancedApps.includes('.enabled(!this.isEntryUninstalledLocked(entry))'), 'Uninstalled apps must be non-operable');
    assert.ok(advancedApps.includes('bgElevated'), 'Installed apps must use deepened high-contrast surface');

    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('splitProbedPresenceItems'), 'Index.ets must wire splitProbedPresenceItems');
    assert.ok(indexSrc.includes('splitProxiedInstalledApps'), 'Index.ets must wire splitProxiedInstalledApps');
    assert.ok(indexSrc.includes('onEnableAllAppsSmartMode'), 'Index.ets must wire onEnableAllAppsSmartMode');
    assert.ok(indexSrc.includes('onQuickExcludeInstalledApp'), 'Index.ets must wire onQuickExcludeInstalledApp');
  });
});

