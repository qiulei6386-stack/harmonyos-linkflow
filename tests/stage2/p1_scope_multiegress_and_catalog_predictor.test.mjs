// P1 #5 & P1 #6 regression suite (unexecuted in static-only round; queued for evening test pass):
// P1 #5:
//   - Container-only ALLOW_LIST (DroiTong / EasyAbroad) and catalog browsers (QQ Browser / UC / Quark)
//     are recognized via AppSearchEngine.resolveCapturedWebCarriers single source of truth so website
//     rules and dedicated nodes work cleanly without requiring Huawei Browser or ALL_APPS.
//   - Checkbox selection & status formatting align consistently across ALLOW_LIST, BYPASS_LIST, and ALL_APPS.
//   - Exact direct domain conflicts (userDirectExactDomains) are detected distinctly from suffix direct
//     conflicts and atomically removed without affecting unrelated rules.
//   - Multi-egress apps (Google TV: google_play -> A, google_youtube -> B) never falsely highlight Node A
//     or default primary node as the whole app's exit.
// P1 #6:
//   - LocalRoutePredictor derives browser/container bundles strictly from AppSearchCatalogData (no stale
//     com.tencent.mtt / com.uc.browser / com.quark.browser hardcoding).
//   - Generic website queries under BYPASS_LIST with an excluded browser NEVER assume another unexcluded
//     browser captures traffic; explicit browser/container carriers evaluate accurately.
//   - compareActiveAndDraft separates active vs draft primary node, serviceDoc, and rule pack context,
//     and SplitTunnelTabView binds @Watch('onRouteContextChanged') + input-change clearing hooks.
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
const SELF_BUNDLE = 'com.linkflow.client.demo';

let tmpDir = '';
let ProbeModels;
let AppSearchEngineMod;
let SmartRoutingRulesMod;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let LocalRoutePredictorMod;

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeText(key, value) {
    return this.writeTextAtomic(key, value);
  }
  writeTextAtomic(key, value) {
    if (this.failWrites) {
      return false;
    }
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
  remove(key) {
    return this.deleteKey(key);
  }
}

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

function makeFakeNode(profileId, name, regionTag) {
  return {
    profileId,
    name,
    protocol: 'vless',
    maskedServer: 'example.***',
    serverPort: 443,
    hasReality: true,
    regionTag,
    sourceKind: 'manual',
    sourceId: '',
    dedupHash: `hash_${profileId}`,
    isFavorite: false,
    lastUsedAtMs: 0,
    lastVerifiedLatencyMs: 80,
    lastLatencyCheckedAtMs: 1730000000000,
    lastLatencyReachable: true,
    createdAtMs: 1730000000000,
    updatedAtMs: 1730000000000
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p1-scope-predictor-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/SecureCredentialVault.ets',
    'core/ProfileStore.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/ActiveScopeReceiptTracker.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/SplitPlainLanguagePresenter.ets',
    'core/LocalRoutePredictor.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  AppSearchEngineMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSearchEngine.mjs')).href);
  SmartRoutingRulesMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  SplitPlainLanguagePresenterMod = await import(
    pathToFileURL(path.join(tmpDir, 'core/SplitPlainLanguagePresenter.mjs')).href
  );
  LocalRoutePredictorMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocalRoutePredictor.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P1 #5: Unified container/catalog web carriers, exact direct conflicts, and 3-mode checkbox alignment', () => {
  it('enables website rules and dedicated node assignment in container-only (DroiTong) and catalog-browser (QQ Browser) scopes without demanding Huawei Browser', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const engine = SplitTunnelStoreMod.SplitTunnelStore.getSharedSearchEngine();
    const waHits = engine.search('WhatsApp', 'all', [], [], false);
    const waItem = waHits.find((h) => h.candidate.stableId === 'cand_007_whatsapp');
    assert.ok(waItem, 'WhatsApp catalog entry must exist');

    // 1. Container-only scope: ONLY DroiTong (com.droi.tong)
    const onlyDroi = store.selectContainerHostPreset('droitong', true, 'overseas_proxy', true, SELF_BUNDLE);
    assert.equal(onlyDroi.ok, true);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);
    const droiRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const droiPlan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      waItem,
      'auto',
      droiRes,
      [],
      store.getServiceGroupsDocument()
    );
    assert.equal(droiPlan.canSelectTargetNode, true, 'Container-only DroiTong scope MUST allow dedicated node selection');
    assert.equal(droiPlan.options[1].enabled, true, 'Container-only DroiTong scope MUST enable force_vpn web rule');
    assert.equal(droiPlan.hasConflict, false, 'Container-only DroiTong scope MUST NOT report missing Huawei Browser conflict');
    assert.ok(droiPlan.options[1].effectLine.includes('卓易通'), 'Effect copy must clearly scope to DroiTong');
    assert.equal(
      SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.findForbiddenJargon(
        `${droiPlan.statusNotice} ${droiPlan.feasibleNextStep} ${droiPlan.options[1].effectLine}`
      ),
      '',
      'Normal-page container web copy must contain zero forbidden jargon'
    );

    // 2. Catalog browser scope: ONLY QQ Browser (com.tencent.mtthm)
    const qqBrowserToggle = store.toggleManualPresetApp('cand_055_qqliulanqi', true, true, SELF_BUNDLE);
    assert.equal(qqBrowserToggle.ok, true);
    assert.deepEqual(store.getSelectedBundles(), ['com.tencent.mtthm']);
    const qqbRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const qqbPlan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      waItem,
      'auto',
      qqbRes,
      [],
      store.getServiceGroupsDocument()
    );
    assert.equal(qqbPlan.canSelectTargetNode, true, 'Catalog QQ Browser scope MUST allow web rule and dedicated node');
    assert.equal(qqbPlan.options[1].enabled, true);
    assert.ok(qqbPlan.options[1].effectLine.includes('QQ浏览器'));
  });

  it('aligns isPresetAppSelected, getSelectablePresetApps, and uncheck semantics across ALLOW_LIST, BYPASS_LIST, and ALL_APPS', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());

    // ALLOW_LIST default: Huawei Browser selected, DroiTong unselected
    assert.equal(store.isPresetAppSelected('cand_051_huaweiliulanqi'), true);
    assert.equal(store.isContainerHostChecked('droitong'), false);

    // Switch to ALL_APPS: DroiTong and EasyAbroad MUST report covered/selected=true
    store.setMode(ProbeModels.SplitTunnelMode.ALL_APPS, false, SELF_BUNDLE);
    assert.equal(store.isContainerHostChecked('droitong'), true);
    assert.equal(store.isContainerHostChecked('easyabroad'), true);
    const allItems = store.getSelectablePresetApps('卓易通');
    assert.equal(allItems.length, 1);
    assert.equal(allItems[0].selected, true);
    assert.equal(allItems[0].scopeCoverageState, 'covered_all_apps');

    // Unchecking DroiTong in ALL_APPS narrows cleanly to BYPASS_LIST excluding ONLY DroiTong
    const uncheckInAll = store.toggleManualPresetApp('cand_133_zhuoyitong', false, false, SELF_BUNDLE);
    assert.equal(uncheckInAll.ok, true);
    assert.equal(store.getMode(), ProbeModels.SplitTunnelMode.BYPASS_LIST);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);
    assert.equal(store.isContainerHostChecked('droitong'), false);
    assert.equal(store.isPresetAppExcludedInBypass('cand_133_zhuoyitong'), true);
    assert.equal(store.isContainerHostChecked('easyabroad'), true);

    const bypassDroi = store.getSelectablePresetApps('卓易通');
    assert.equal(bypassDroi[0].selected, false);
    assert.equal(bypassDroi[0].scopeCoverageState, 'excluded_bypass');
    assert.ok(bypassDroi[0].primaryStatusLabelZh.includes('排除'));

    // Re-checking DroiTong in BYPASS_LIST removes ONLY DroiTong from exclusion list and requires confirmation
    const recheckBypass = store.toggleManualPresetApp('cand_133_zhuoyitong', true, false, SELF_BUNDLE);
    assert.equal(recheckBypass.ok, true);
    assert.equal(store.getMode(), ProbeModels.SplitTunnelMode.BYPASS_LIST);
    assert.deepEqual(store.getSelectedBundles(), []);
    assert.equal(store.isContainerHostChecked('droitong'), true);
  });

  it('distinguishes exact vs suffix direct domain conflicts and removes exact direct conflicts atomically', () => {
    const doc = SmartRoutingRulesMod.SmartRoutingRules.createBuiltinServiceGroups();

    // Exact direct `web.whatsapp.com` inside suffix service `whatsapp.com` -> partial override, tracked in exact list
    const exactSub = SmartRoutingRulesMod.SmartRoutingRules.analyzeServiceDirectOverrides(
      doc,
      ['whatsapp_core'],
      [],
      ['web.whatsapp.com']
    );
    assert.equal(exactSub.overrideSeverity, 'partial');
    assert.deepEqual(exactSub.conflictingDirectExactDomains, ['web.whatsapp.com']);
    assert.deepEqual(exactSub.conflictingDirectSuffixDomains, []);

    // Exact direct `whatsapp.com` against suffix rule `whatsapp.com` -> partial (apex only, *.whatsapp.com still proxies!)
    const exactApex = SmartRoutingRulesMod.SmartRoutingRules.analyzeServiceDirectOverrides(
      doc,
      ['whatsapp_core'],
      [],
      ['whatsapp.com']
    );
    assert.equal(exactApex.overrideSeverity, 'partial');
    assert.ok(exactApex.remainingProxyDomains.includes('whatsapp.com'));

    // Exact direct `example.com` does NOT match exact-only service domain `sub.example.com`
    const customDoc = {
      schemaVersion: 1,
      packVersion: 'test',
      groups: [
        {
          id: 'g_custom',
          titleZh: 'Test',
          subtitleZh: 'Test',
          iconKey: 'svc_smart',
          category: 'test',
          requiresSharedContainerNotice: false,
          sharedContainerNoticeZh: '',
          services: [
            {
              id: 'svc_exact_only',
              groupId: 'g_custom',
              titleZh: 'ExactOnly',
              subtitleZh: '',
              iconKey: 'svc_smart',
              accessForm: 'web_or_shared_container',
              domains: ['sub.example.com'],
              domainSuffixes: [],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: ''
            }
          ]
        }
      ]
    };
    const nonMatch = SmartRoutingRulesMod.SmartRoutingRules.analyzeServiceDirectOverrides(
      customDoc,
      ['svc_exact_only'],
      [],
      ['example.com']
    );
    assert.equal(nonMatch.overrideSeverity, 'none');

    const exactMatch = SmartRoutingRulesMod.SmartRoutingRules.analyzeServiceDirectOverrides(
      customDoc,
      ['svc_exact_only'],
      [],
      ['sub.example.com']
    );
    assert.equal(exactMatch.overrideSeverity, 'full');

    // End-to-end SplitTunnelStore exact conflict audit + atomic removal (with rollback on write failure)
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    assert.equal(store.addUserDomainException('web.whatsapp.com', 'direct', SELF_BUNDLE, 'exact').ok, true);
    assert.equal(store.addUserDomainException('unrelated.example.org', 'direct', SELF_BUNDLE, 'exact').ok, true);
    assert.equal(store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE).ok, true);

    const resBefore = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const waAudit = resBefore.twoLayerAudit.items.find((i) => i.stableId === 'cand_007_whatsapp');
    assert.ok(waAudit, 'WhatsApp audit item must exist');
    assert.equal(waAudit.effectiveStatus, 'partial_overridden_by_user_direct');
    assert.deepEqual(waAudit.conflictingDirectDomains, ['web.whatsapp.com']);

    // Failed persist must roll back exact direct domain intact
    storage.failWrites = true;
    const failedRemove = store.removeConflictingDirectDomainsForCandidate('cand_007_whatsapp', SELF_BUNDLE);
    assert.equal(failedRemove.ok, false);
    assert.ok(store.getUserDirectExactDomains().includes('web.whatsapp.com'));

    // Succeeding removal removes ONLY conflicting exact direct domain, keeping unrelated exact direct intact
    storage.failWrites = false;
    const okRemove = store.removeConflictingDirectDomainsForCandidate('cand_007_whatsapp', SELF_BUNDLE);
    assert.equal(okRemove.ok, true);
    assert.equal(store.getUserDirectExactDomains().includes('web.whatsapp.com'), false);
    assert.equal(store.getUserDirectExactDomains().includes('unrelated.example.org'), true);
  });

  it('preserves split multi-service exit breakdown for Google TV (Play Store on A, YouTube on B) without highlighting a single node', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    assert.equal(store.setAppTargetNode('cand_105_googleplayshangdian', 'node_a', 'Node-A', SELF_BUNDLE, false).ok, true);
    assert.equal(store.setAppTargetNode('cand_109_googletv', 'node_a', 'Node-A', SELF_BUNDLE, false).ok, true);
    const preview = store.previewAppTargetNodeAssignment('cand_027_youtube', 'node_b', 'Node-B');
    assert.equal(
      store.setAppTargetNode('cand_027_youtube', 'node_b', 'Node-B', SELF_BUNDLE, true, preview.conflictSnapshotHash).ok,
      true
    );

    assert.equal(store.getAppTargetProfileId('cand_109_googletv'), '', 'Split Google TV must not return a single profileId');
    const tvName = store.getAppTargetProfileName('cand_109_googletv');
    assert.ok(tvName.includes('分服务出口'), 'Split Google TV must explain per-service exits');
    assert.ok(tvName.includes('Node-A') && tvName.includes('Node-B'));

    const engine = SplitTunnelStoreMod.SplitTunnelStore.getSharedSearchEngine();
    const tvItem = engine.search('Google TV', 'all', [], [], false).find((h) => h.candidate.stableId === 'cand_109_googletv');
    assert.ok(tvItem);
    const plan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      tvItem,
      'force_vpn',
      store.resolveEffectiveSplitConfig(SELF_BUNDLE),
      [],
      store.getServiceGroupsDocument(),
      null,
      store.getAppTargetProfileId('cand_109_googletv'),
      tvName
    );
    assert.equal(plan.targetProfileId, '');
    assert.ok(plan.targetProfileName.includes('Node-A') && plan.targetProfileName.includes('Node-B'));
  });
});

describe('P1 #6: Catalog-derived LocalRoutePredictor, BYPASS_LIST browser honesty, activeServiceDoc isolation, and stale clearing', () => {
  it('derives browser and container bundles strictly from AppSearchCatalogData with zero stale Android/legacy browser IDs', () => {
    const browsers = LocalRoutePredictorMod.LocalRoutePredictor.getCatalogBrowserBundles();
    const containers = LocalRoutePredictorMod.LocalRoutePredictor.getCatalogContainerHostBundles();
    assert.ok(browsers.includes('com.huawei.hmos.browser'));
    assert.ok(browsers.includes('com.tencent.mtthm'), 'QQ Browser must use catalog HarmonyOS bundle com.tencent.mtthm');
    assert.ok(browsers.includes('com.uc.mobile'), 'UC Browser must use catalog HarmonyOS bundle com.uc.mobile');
    assert.ok(browsers.includes('com.quark.ohosbrowser'), 'Quark must use catalog HarmonyOS bundle com.quark.ohosbrowser');
    assert.equal(browsers.includes('com.tencent.mtt'), false, 'Legacy wrong com.tencent.mtt must be removed');
    assert.equal(browsers.includes('com.uc.browser'), false, 'Legacy wrong com.uc.browser must be removed');
    assert.equal(browsers.includes('com.quark.browser'), false, 'Legacy wrong com.quark.browser must be removed');
    assert.deepEqual(containers.slice().sort(), ['com.droi.tong', 'com.easy.hmos.abroad']);

    // Searchable catalog inputs return matching browsers/containers/apps dynamically
    const quarkHits = LocalRoutePredictorMod.LocalRoutePredictor.buildCatalogAppInputs([], '夸克', 10);
    assert.ok(quarkHits.some((x) => x.bundleName === 'com.quark.ohosbrowser'));
  });

  it('never claims a website query is captured in BYPASS_LIST when the user excluded their browser', () => {
    const nodes = [makeFakeNode('node_us', 'US-Primary', 'US')];
    const bypassHuaweiScope = {
      valid: true,
      mode: ProbeModels.SplitTunnelMode.BYPASS_LIST,
      trustedApplications: [],
      blockedApplications: ['com.huawei.hmos.browser'],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['whatsapp_core'],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [],
      requiresScopeConfirmation: false,
      errorMessage: '',
      ipv6CoverageState: 'disabled_ipv4_only'
    };

    // Generic website query (empty bundleName) MUST return outside_app_scope with carrier guidance
    const genericRes = LocalRoutePredictorMod.LocalRoutePredictor.predictSingle(
      'web.whatsapp.com',
      { label: 'WhatsApp（网站）', bundleName: '', websiteOnly: true },
      bypassHuaweiScope,
      nodes,
      'node_us'
    );
    assert.equal(genericRes.category, 'outside_app_scope');
    assert.ok(genericRes.reasonSummary.includes('排除'));

    // Explicit excluded Huawei Browser carrier -> outside_app_scope
    const huaweiRes = LocalRoutePredictorMod.LocalRoutePredictor.predictSingle(
      'web.whatsapp.com',
      { label: 'WhatsApp（经华为浏览器）', bundleName: 'com.huawei.hmos.browser', websiteOnly: true },
      bypassHuaweiScope,
      nodes,
      'node_us'
    );
    assert.equal(huaweiRes.category, 'outside_app_scope');

    // Explicit unexcluded Quark browser carrier -> enters VPN
    const quarkRes = LocalRoutePredictorMod.LocalRoutePredictor.predictSingle(
      'web.whatsapp.com',
      { label: 'WhatsApp（经夸克）', bundleName: 'com.quark.ohosbrowser', websiteOnly: true },
      bypassHuaweiScope,
      nodes,
      'node_us'
    );
    assert.equal(quarkRes.category, 'predicted_primary_vpn');
  });

  it('uses separate activeServiceDoc, activePrimaryProfileId, and activeRulePack in compareActiveAndDraft', () => {
    const nodes = [makeFakeNode('node_a', 'Node-A', 'US'), makeFakeNode('node_b', 'Node-B', 'SG')];
    const baseScope = {
      valid: true,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'designated_only',
      enabledServiceIds: ['svc_custom_live'],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [],
      requiresScopeConfirmation: false,
      errorMessage: '',
      ipv6CoverageState: 'disabled_ipv4_only'
    };
    const activeDoc = {
      schemaVersion: 1,
      packVersion: 'v1',
      groups: [
        {
          id: 'g1',
          titleZh: 'Live',
          subtitleZh: '',
          iconKey: 'svc_smart',
          category: 'test',
          requiresSharedContainerNotice: false,
          sharedContainerNoticeZh: '',
          services: [
            {
              id: 'svc_custom_live',
              groupId: 'g1',
              titleZh: 'LiveSvc',
              subtitleZh: '',
              iconKey: 'svc_smart',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['active-only.example.org'],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: ''
            }
          ]
        }
      ]
    };
    const draftDoc = {
      schemaVersion: 1,
      packVersion: 'v2',
      groups: [
        {
          id: 'g1',
          titleZh: 'Draft',
          subtitleZh: '',
          iconKey: 'svc_smart',
          category: 'test',
          requiresSharedContainerNotice: false,
          sharedContainerNoticeZh: '',
          services: [
            {
              id: 'svc_custom_live',
              groupId: 'g1',
              titleZh: 'DraftSvc',
              subtitleZh: '',
              iconKey: 'svc_smart',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['draft-only.example.org'],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: ''
            }
          ]
        }
      ]
    };
    const cmp = LocalRoutePredictorMod.LocalRoutePredictor.compareActiveAndDraft(
      'active-only.example.org',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser', websiteOnly: false },
      baseScope,
      baseScope,
      nodes,
      'node_b',
      draftDoc,
      'zh-Hans',
      null,
      'available',
      'node_a',
      null,
      activeDoc
    );
    assert.equal(cmp.activeResult.category, 'predicted_primary_vpn');
    assert.equal(cmp.activeResult.assignedProfileId, 'node_a');
    assert.equal(cmp.draftResult.category, 'predicted_direct');
    assert.equal(cmp.differsFromActive, true);
  });

  it('wires SplitTunnelTabView @Watch invalidation hooks, dynamic catalog picker, and multi-egress helpers', () => {
    const uiSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    assert.ok(uiSrc.includes("@Watch('onRouteContextChanged') resolution:"));
    assert.ok(uiSrc.includes("@Watch('onRouteContextChanged') primaryProfileId:"));
    assert.ok(uiSrc.includes("@Watch('onRouteContextChanged') activeServiceGroupsDoc:"));
    assert.ok(uiSrc.includes('private isMultiServiceSplitExit('));
    assert.ok(uiSrc.includes('private getRoutePredictorCatalogOptions('));
    assert.ok(uiSrc.includes('private getRoutePredictorWebCarrierOptions('));
    assert.equal(uiSrc.includes('this.quickShortcuts,'), false, 'Invalid quickShortcuts typo must stay fixed');
    // P1 #5: Priority guide explicitly explains manual proxy uses primary node and overrides dedicated nodes
    assert.ok(
      uiSrc.includes('优先于应用/服务专用节点'),
      'SplitTunnelTabView priority guide must state manual proxy overrides dedicated node'
    );
    // P1 #5: BYPASS_LIST routing toggle uses 除已排除应用外的其余应用 instead of 所选应用都走 VPN
    assert.ok(uiSrc.includes('其余应用都走 VPN'));
    assert.ok(uiSrc.includes('除已排除应用外的其余应用都走 VPN'));
  });

  it('P1 #5: BYPASS_LIST recognizes remaining unexcluded browsers/containers when Huawei Browser is excluded, never describes BYPASS_LIST as ALL_APPS, and explains manual-proxy precedence', () => {
    const carriers = AppSearchEngineMod.AppSearchEngine.resolveCapturedWebCarriers(
      ProbeModels.SplitTunnelMode.BYPASS_LIST,
      [],
      ['com.huawei.hmos.browser']
    );
    assert.equal(carriers.hasDefaultBrowser, false);
    assert.equal(carriers.hasBrowser, true, 'Quark/UC/QQ Browser remain unexcluded in BYPASS_LIST');
    assert.equal(carriers.hasContainerHost, true, 'DroiTong/EasyAbroad remain unexcluded in BYPASS_LIST');
    assert.equal(carriers.hasAnyWebCarrier, true);
    assert.ok(carriers.capturedBrowserBundles.includes('com.quark.ohosbrowser'));
    assert.ok(carriers.capturedContainerBundles.includes('com.droi.tong'));
    assert.deepEqual(carriers.excludedBrowserBundles, ['com.huawei.hmos.browser']);

    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    // Add manual proxy domain to verify precedence warning on dedicated node selection
    store.addUserDomainException('photos.google.com', 'proxy', SELF_BUNDLE, 'exact');
    store.setMode(ProbeModels.SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    store.setAppException('cand_007_whatsapp', 'force_vpn', SELF_BUNDLE);
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    const engine = SplitTunnelStoreMod.SplitTunnelStore.getSharedSearchEngine();
    const waItem = engine.search('WhatsApp', 'all', [], [], false).find((h) => h.candidate.stableId === 'cand_007_whatsapp');
    assert.ok(waItem);
    const plan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      waItem,
      'force_vpn',
      res,
      [],
      store.getServiceGroupsDocument()
    );
    assert.equal(plan.canSelectTargetNode, true, 'Remaining unexcluded carriers MUST allow dedicated node assignment');
    assert.equal(plan.options[1].enabled, true);
    assert.equal(plan.statusNotice.includes('全部 App 用 VPN'), false, 'BYPASS_LIST must NEVER say 全部 App 用 VPN');
    assert.equal(plan.options[1].effectLine.includes('全部 App 用 VPN'), false);
    assert.ok(plan.options[1].effectLine.includes('除已排除应用'));
    assert.ok(plan.nodeAssignmentNote.includes('手动代理网站优先于此处专用节点'));
    assert.equal(
      SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.findForbiddenJargon(
        `${plan.statusNotice} ${plan.feasibleNextStep} ${plan.options[1].effectLine} ${plan.nodeAssignmentNote}`
      ),
      ''
    );

    // Pure BYPASS_LIST excluding only WeChat (no browsers excluded) must STILL never say 全部 App 用 VPN
    const storeWechat = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    storeWechat.setMode(ProbeModels.SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    storeWechat.toggleAppSelection('com.huawei.hmos.browser', SELF_BUNDLE); // remove Huawei Browser from excluded
    storeWechat.toggleAppSelection('com.tencent.wechat', SELF_BUNDLE); // exclude WeChat only
    storeWechat.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const wcRes = storeWechat.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const wcPlan = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      waItem,
      'auto',
      wcRes,
      [],
      storeWechat.getServiceGroupsDocument()
    );
    assert.equal(wcPlan.statusNotice.includes('全部 App 用 VPN'), false);
    assert.ok(wcPlan.statusNotice.includes('除已排除应用外的其余应用'));
    assert.equal(wcPlan.scopeKindBadge.includes('全 App'), false);

    // Precedence note contains zero forbidden jargon and clarifies manual proxy primary > dedicated node
    const precNote = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.buildRoutingPrecedenceNote(true, true);
    assert.ok(precNote.includes('手动直连网站'));
    assert.ok(precNote.includes('手动代理网站'));
    assert.ok(precNote.includes('优先于应用专用节点'));
    assert.equal(
      SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.findForbiddenJargon(precNote),
      ''
    );
  });

  it('P1 #5: compareActiveAndDraft NEVER substitutes draft node/rules when active primary or rule pack is missing on cold start', () => {
    const nodes = [makeFakeNode('node_draft', 'Draft-Node', 'JP')];
    const scope = {
      valid: true,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [],
      requiresScopeConfirmation: false,
      errorMessage: '',
      ipv6CoverageState: 'disabled_ipv4_only'
    };
    const draftPack = {
      packVersion: 'v2026-draft',
      source: 'bundled',
      verifiedSha256: 'abc',
      cnFullDomains: ['example.cn'],
      cnDomainSuffixes: ['cn'],
      cnIpCidrs: []
    };
    const draftDoc = SmartRoutingRulesMod.SmartRoutingRules.createBuiltinServiceGroups();

    // 1. Missing activePrimaryProfileId ('') -> MUST return active_snapshot_unavailable instead of using node_draft!
    const cmpMissingPrimary = LocalRoutePredictorMod.LocalRoutePredictor.compareActiveAndDraft(
      'example.org',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser', websiteOnly: false },
      scope,
      scope,
      nodes,
      'node_draft',
      draftDoc,
      'zh-Hans',
      draftPack,
      'available',
      '',
      draftPack,
      draftDoc
    );
    assert.equal(cmpMissingPrimary.activeAvailability, 'unavailable_unknown');
    assert.equal(cmpMissingPrimary.activeResult.category, 'active_snapshot_unavailable');
    assert.equal(cmpMissingPrimary.activeResult.assignedProfileId, '');

    // 2. Missing activeRulePack (null while draft has draftPack) -> MUST return active_snapshot_unavailable!
    const cmpMissingPack = LocalRoutePredictorMod.LocalRoutePredictor.compareActiveAndDraft(
      'example.org',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser', websiteOnly: false },
      scope,
      scope,
      nodes,
      'node_draft',
      draftDoc,
      'zh-Hans',
      draftPack,
      'available',
      'node_draft',
      null,
      draftDoc
    );
    assert.equal(cmpMissingPack.activeAvailability, 'unavailable_unknown');
    assert.equal(cmpMissingPack.activeResult.category, 'active_snapshot_unavailable');

    // 3. Disclosure distinguishes rule prediction, observed tunnel total traffic, and verified egress across 3 locales
    assert.ok(LocalRoutePredictorMod.LocalRoutePredictor.getDisclosureText('zh-Hans').includes('总流量也不能证明'));
    assert.ok(LocalRoutePredictorMod.LocalRoutePredictor.getDisclosureText('zh-Hant').includes('總流量也不代表'));
    assert.ok(LocalRoutePredictorMod.LocalRoutePredictor.getDisclosureText('en').includes('total tunnel traffic'));
  });
});
