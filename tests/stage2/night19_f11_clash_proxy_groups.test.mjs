// Night19 Batch 3 — Item 11: Clash Proxy Group Compatibility (parsing, stable member IDs,
// nesting, cycles, missing/duplicate handling, persistence & rollback, subscription refresh,
// dedicated-node priority/conflicts, select/url-test/fallback/load-balance distinction, real sing-box routing).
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
let ProfileConfigMod;
let SmartRoutingMod;
let ClashMgrMod;
let ClashStoreMod;
let LocaleMod;

function readEts(relPath) {
  return fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
}

function transpileFile(relPath, targetRoot) {
  const raw = readEts(relPath);
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outPath = path.join(targetRoot, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

function makeMemStorage() {
  const m = new Map();
  let failWrites = false;
  return {
    setFailWrites: (v) => { failWrites = v; },
    readText: (k) => (m.has(k) ? m.get(k) : null),
    writeTextAtomic: (k, v) => { if (failWrites) return false; m.set(k, v); return true; },
    deleteKey: (k) => m.delete(k),
    exists: (k) => m.has(k)
  };
}

function makeMeta(profileId, name, subId = 'sub_1') {
  return {
    profileId,
    name,
    protocol: 'vless',
    maskedServer: 'edge.***',
    serverPort: 443,
    hasReality: false,
    regionTag: 'HK',
    sourceKind: 'https_subscription',
    subscriptionSourceId: subId,
    dedupHash: `hash_${profileId}`,
    createdAtMs: 1700000000000,
    updatedAtMs: 1700000000000,
    lastUsedAtMs: 0,
    lastVerifiedLatencyMs: -1,
    isFavorite: false
  };
}

function makeProfile(profileId, label, server) {
  return {
    profileId,
    label,
    protocol: 'vless',
    server,
    serverPort: 443,
    credential: '22222222-2222-4222-8222-222222222222',
    tlsEnabled: true,
    serverName: server,
    cipherMethod: '',
    alterId: 0
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-f11-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ClashProxyGroupManager.ets',
    'core/ClashProxyGroupStore.ets'
  ];
  for (const rel of files) {
    transpileFile(rel, tmpDir);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  ProbeModels = await load('common/ProbeModels');
  ProfileConfigMod = await load('core/ProfileConfigManager');
  SmartRoutingMod = await load('core/SmartRoutingRules');
  ClashMgrMod = await load('core/ClashProxyGroupManager');
  ClashStoreMod = await load('core/ClashProxyGroupStore');
  LocaleMod = await load('core/LocaleManager');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Item 11: Clash Proxy Group Compatibility (select/url-test/fallback/load-balance, cycles, persistence & real sing-box routing)', () => {
  it('1. Parses block + inline YAML, distinguishes select & url-test vs unsupported fallback/load-balance/relay/use/filter/duplicates, and handles missing & cycles without auto-direct', () => {
    const yaml = `
proxies:
  - { name: HK-01, type: vless, server: hk1.example.com, port: 443 }
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - AutoFast
      - HK-01
      - SG-01
      - GhostNode
      - FallbackGrp
      - DIRECT
  - { name: AutoFast, type: url-test, proxies: [HK-01, SG-01, DIRECT], url: 'http://www.gstatic.com/generate_204', interval: 60, tolerance: 20 }
  - name: FallbackGrp
    type: fallback
    proxies:
      - HK-01
      - SG-01
  - name: BalanceGrp
    type: load-balance
    strategy: round-robin
    proxies:
      - HK-01
      - SG-01
  - name: RelayGrp
    type: relay
    proxies:
      - HK-01
      - SG-01
  - name: ProviderGrp
    type: select
    use:
      - airport_provider_a
  - name: FilterGrp
    type: url-test
    filter: 'HK|SG'
    proxies:
      - HK-01
  - name: MainSelect
    type: select
    proxies:
      - SG-01
  - name: CycleA
    type: select
    proxies:
      - CycleB
  - name: CycleB
    type: select
    proxies:
      - CycleA
  - name: PartialCycle
    type: select
    proxies:
      - PartialCycle
      - HK-01
  - name: DIRECT
    type: select
    proxies:
      - HK-01
`;
    const metas = [
      makeMeta('pid_hk1', 'HK-01'),
      makeMeta('pid_hk1_dup', 'HK-01'), // duplicate node name in same subscription!
      makeMeta('pid_sg1', 'SG-01')
    ];

    const res = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(yaml, 'sub_1', 'TestAirport', metas);
    assert.equal(res.hasAnyProxyGroups, true);

    // Executable groups: MainSelect (select), AutoFast (url-test), PartialCycle (self-loop trimmed, HK-01 survives)
    const execNames = res.executableGroups.map((g) => g.name);
    assert.deepEqual(execNames, ['MainSelect', 'AutoFast', 'PartialCycle']);

    // Unsupported groups MUST explicitly list fallback, load-balance, relay, use:, filter:, duplicate MainSelect, CycleA, CycleB, and builtin DIRECT collision!
    const unsupByName = new Map(res.unsupportedGroups.map((u) => [`${u.name}:${u.reasonCode}`, u]));
    assert.ok(unsupByName.has('FallbackGrp:UNSUPPORTED_FALLBACK_NO_EQUIVALENT'));
    assert.ok(unsupByName.has('BalanceGrp:UNSUPPORTED_LOAD_BALANCE'));
    assert.ok(unsupByName.has('RelayGrp:UNSUPPORTED_GROUP_TYPE'));
    assert.ok(unsupByName.has('ProviderGrp:UNSUPPORTED_PROXY_PROVIDER'));
    assert.ok(unsupByName.has('FilterGrp:UNSUPPORTED_DYNAMIC_FILTER'));
    assert.ok(unsupByName.has('MainSelect:ERR_DUPLICATE_GROUP_NAME'));
    assert.ok(unsupByName.has('DIRECT:ERR_BUILTIN_NAME_COLLISION'));
    assert.ok(res.unsupportedGroups.some((u) => u.name === 'CycleA' && u.reasonCode === 'ERR_CYCLIC_OR_EMPTY_GROUP'));
    assert.ok(res.unsupportedGroups.some((u) => u.name === 'CycleB'));

    // Duplicate node name warning + stable profileId binding
    assert.equal(res.duplicateNodeNameWarnings.length, 1);
    const mainGrp = res.executableGroups.find((g) => g.name === 'MainSelect');
    const hkMem = mainGrp.members.find((m) => m.rawName === 'HK-01');
    assert.equal(hkMem.profileId, 'pid_hk1');
    assert.equal(hkMem.memberKey, 'profile:pid_hk1');
    assert.equal(hkMem.executable, true);

    // Missing member & unsupported target member are marked non-executable (NEVER auto-direct!)
    const ghostMem = mainGrp.members.find((m) => m.rawName === 'GhostNode');
    assert.equal(ghostMem.kind, 'missing');
    assert.equal(ghostMem.executable, false);
    const fbMem = mainGrp.members.find((m) => m.rawName === 'FallbackGrp');
    assert.equal(fbMem.kind, 'unsupported_target');
    assert.equal(fbMem.executable, false);

    // url-test clamps interval >= 300s, tolerance >= 50ms, drops plaintext http:// url, and skips DIRECT!
    const autoGrp = res.executableGroups.find((g) => g.name === 'AutoFast');
    assert.equal(autoGrp.groupType, 'url-test');
    assert.equal(autoGrp.urlTestIntervalSec, 300);
    assert.equal(autoGrp.urlTestToleranceMs, 50);
    assert.equal(autoGrp.urlTestUrl, '', 'plaintext http:// url-test url must not be kept');
    assert.equal(autoGrp.members.find((m) => m.rawName === 'DIRECT').executable, false);

    // Cycle warnings recorded and PartialCycle trimmed its self-loop cleanly
    assert.ok(res.cycleWarnings.length >= 2);
    const partialGrp = res.executableGroups.find((g) => g.name === 'PartialCycle');
    assert.equal(partialGrp.hasCycleTrimmed, true);
    assert.equal(partialGrp.members.find((m) => m.rawName === 'PartialCycle').kind, 'cycle_broken');
    assert.equal(partialGrp.members.find((m) => m.rawName === 'HK-01').executable, true);
  });

  it('2. Persists selections by stable ID across reloads & subscription refresh (even on node rename), handles write failure rollback, and never auto-falls back to DIRECT on removal', () => {
    const storage = makeMemStorage();
    const store = new ClashStoreMod.ClashProxyGroupStore(storage);

    const yamlV1 = `
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - DIRECT
      - HK-01
      - SG-01
`;
    const metasV1 = [makeMeta('pid_hk1', 'HK-01'), makeMeta('pid_sg1', 'SG-01')];
    const a1 = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(yamlV1, 'sub_1', 'SubOne', metasV1);
    const mainId = a1.executableGroups[0].groupId;
    // Default selection picks FIRST PROXY member ('profile:pid_hk1'), NOT 'direct' even though DIRECT is listed first!
    assert.equal(a1.executableGroups[0].selectedMemberKey, 'profile:pid_hk1', 'default selection must NEVER auto-pick DIRECT');

    assert.equal(store.saveSourceAnalysisDetailed(a1).ok, true);
    // User explicitly selects SG-01
    assert.equal(store.setGroupSelectionDetailed('sub_1', mainId, 'profile:pid_sg1').ok, true);
    assert.equal(store.setActiveRoutingGroupDetailed('sub_1', mainId).ok, true);

    // Write failure rolls back selection change!
    storage.setFailWrites(true);
    const failSel = store.setGroupSelectionDetailed('sub_1', mainId, 'profile:pid_hk1');
    assert.equal(failSel.ok, false);
    assert.equal(failSel.snapshot.sources[0].executableGroups[0].selectedMemberKey, 'profile:pid_sg1', 'write failure must roll back selection');
    storage.setFailWrites(false);

    // Cold reload preserves persisted selection & active routing group
    const store2 = new ClashStoreMod.ClashProxyGroupStore(storage);
    assert.equal(store2.getSnapshot().activeGroupId, mainId);
    assert.equal(store2.getPriorSelectionsForSource('sub_1')[0].selectedMemberKey, 'profile:pid_sg1');

    // Subscription refresh #1: SG-01 renamed to "Singapore-Premium" with SAME stable profileId 'pid_sg1' -> selection PRESERVED!
    const yamlV2 = `
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - DIRECT
      - HK-01
      - Singapore-Premium
`;
    const metasV2 = [makeMeta('pid_hk1', 'HK-01'), makeMeta('pid_sg1', 'Singapore-Premium')];
    const a2 = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(
      yamlV2, 'sub_1', 'SubOne', metasV2, store2.getPriorSelectionsForSource('sub_1')
    );
    assert.equal(a2.executableGroups[0].selectedMemberKey, 'profile:pid_sg1', 'selection preserved by stable profileId across rename');
    assert.equal(a2.driftNotices.length, 0);

    // Subscription refresh #2: SG-01 REMOVED completely -> drift notice emitted, switches strictly to first valid PROXY ('profile:pid_hk1'), NEVER to DIRECT!
    const yamlV3 = `
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - DIRECT
      - HK-01
`;
    const metasV3 = [makeMeta('pid_hk1', 'HK-01')];
    const a3 = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(
      yamlV3, 'sub_1', 'SubOne', metasV3, store2.getPriorSelectionsForSource('sub_1')
    );
    assert.equal(a3.driftNotices.length, 1);
    assert.equal(a3.driftNotices[0].reasonCode, 'MEMBER_REMOVED');
    assert.equal(a3.executableGroups[0].selectedMemberKey, 'profile:pid_hk1', 'removed member falls back to valid proxy, NEVER auto-direct');
    assert.equal(store2.saveSourceAnalysisDetailed(a3).ok, true);

    // Deleting last proxy node ('pid_hk1') leaves selectedMemberKey='' (NEVER auto-picks 'direct'!)
    const afterDel = store2.reconcileDeletedProfileDetailed('pid_hk1');
    assert.equal(afterDel.ok, true);
    assert.equal(afterDel.snapshot.sources[0].executableGroups[0].selectedMemberKey, '');
  });

  it('3. Compiles nested select + url-test into valid sing-box JSON, preserves per-app dedicated node priority & reports conflicts, and fails closed if credentials/nodes are missing', () => {
    const yaml = `
proxy-groups:
  - name: MainRoute
    type: select
    proxies:
      - AutoRegion
      - US-01
  - name: AutoRegion
    type: url-test
    url: https://www.gstatic.com/generate_204
    interval: 600
    tolerance: 120
    proxies:
      - HK-01
      - SG-01
`;
    const metas = [
      makeMeta('pid_hk1', 'HK-01'),
      makeMeta('pid_sg1', 'SG-01'),
      makeMeta('pid_us1', 'US-01')
    ];
    const profiles = new Map([
      ['pid_hk1', makeProfile('pid_hk1', 'HK-01', 'hk1.example.com')],
      ['pid_sg1', makeProfile('pid_sg1', 'SG-01', 'sg1.example.com')],
      ['pid_us1', makeProfile('pid_us1', 'US-01', 'us1.example.com')],
      ['pid_ded_jp', makeProfile('pid_ded_jp', 'JP Dedicated', 'jp.example.com')]
    ]);

    const analysis = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(yaml, 'sub_1', 'SubOne', metas);
    const mainGrp = analysis.executableGroups.find((g) => g.name === 'MainRoute');
    const autoGrp = analysis.executableGroups.find((g) => g.name === 'AutoRegion');
    // User selects US-01 inside MainRoute
    mainGrp.selectedMemberKey = 'profile:pid_us1';

    const dedicatedBindings = [
      {
        serviceId: 'google_translate',
        profileId: 'pid_ded_jp',
        profileName: 'JP Dedicated',
        outboundTag: SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile('pid_ded_jp'),
        dnsServerTag: SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile('pid_ded_jp')
      },
      {
        serviceId: 'openai_chatgpt',
        profileId: 'pid_deleted_x',
        profileName: 'Deleted Node X',
        outboundTag: SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile('pid_deleted_x'),
        dnsServerTag: SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile('pid_deleted_x')
      }
    ];

    // Without explicit opt-in, a selector nesting url-test MUST fail closed instead of silently enabling URL probing!
    const blockedNoOptIn = ClashMgrMod.ClashProxyGroupManager.compileGroupForSingBox(
      mainGrp.groupId,
      analysis.executableGroups,
      { resolveProfile: (pid) => profiles.get(pid) ?? null },
      dedicatedBindings,
      new Set(['pid_hk1', 'pid_sg1', 'pid_us1', 'pid_ded_jp'])
    );
    assert.equal(blockedNoOptIn.ok, false);
    assert.equal(blockedNoOptIn.errorCode, 'ERR_CLASH_URLTEST_OPT_IN_REQUIRED');

    const compiled = ClashMgrMod.ClashProxyGroupManager.compileGroupForSingBox(
      mainGrp.groupId,
      analysis.executableGroups,
      { resolveProfile: (pid) => profiles.get(pid) ?? null },
      dedicatedBindings,
      new Set(['pid_hk1', 'pid_sg1', 'pid_us1', 'pid_ded_jp']),
      true
    );
    assert.equal(compiled.ok, true);
    assert.ok(compiled.plan);
    assert.equal(compiled.dedicatedConflicts.length, 2);
    assert.equal(compiled.dedicatedConflicts[0].conflictKind, 'DEDICATED_TAKES_PRIORITY');
    assert.equal(compiled.dedicatedConflicts[1].conflictKind, 'DEDICATED_NODE_DELETED');

    // Build real sing-box JSON with BOTH nested Clash group plan AND active per-app dedicated outbound!
    const validBindingsOnly = [dedicatedBindings[0]];
    const extraOutbounds = [
      {
        profileId: 'pid_ded_jp',
        outboundTag: validBindingsOnly[0].outboundTag,
        dnsServerTag: validBindingsOnly[0].dnsServerTag,
        profile: profiles.get('pid_ded_jp')
      }
    ];
    const built = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      profiles.get('pid_us1'),
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'], acceptIpv6: false },
      {
        routingPolicy: 'overseas_proxy',
        enabledServiceIds: ['google_translate', 'google_search'],
        userDirectDomains: [],
        userProxyDomains: [],
        userDirectExactDomains: [],
        userProxyExactDomains: [],
        enableIpv6Rules: false,
        activeRuleSetDir: '',
        serviceOutboundAssignments: validBindingsOnly
      },
      undefined,
      '',
      '',
      extraOutbounds,
      compiled.plan
    );
    assert.equal(built.valid, true, `sing-box config with Clash groups must be valid: ${built.validation.errors.join('; ')}`);
    const doc = JSON.parse(built.configJson);

    // Root 'proxy' outbound is a real selector with default = US-01 leaf tag and nested urltest group!
    const rootOb = doc.outbounds.find((o) => o.tag === 'proxy');
    assert.equal(rootOb.type, 'selector');
    assert.equal(rootOb.default, ClashMgrMod.ClashProxyGroupManager.buildLeafOutboundTag('pid_us1'));
    const nestedAutoTag = ClashMgrMod.ClashProxyGroupManager.buildGroupOutboundTag(autoGrp.groupId);
    assert.ok(rootOb.outbounds.includes(nestedAutoTag));

    const autoOb = doc.outbounds.find((o) => o.tag === nestedAutoTag);
    assert.equal(autoOb.type, 'urltest');
    assert.equal(autoOb.interval, '600s');
    assert.equal(autoOb.tolerance, 120);
    assert.equal(autoOb.url, 'https://www.gstatic.com/generate_204');
    assert.equal(autoOb.outbounds.length, 2);

    // Per-app dedicated outbound for google_translate STILL exists and takes priority in route.rules!
    assert.ok(doc.outbounds.some((o) => o.tag === validBindingsOnly[0].outboundTag));
    assert.ok(doc.route.rules.some((r) => r.outbound === validBindingsOnly[0].outboundTag));

    // Fail-closed: if ALL member profiles are missing/unresolvable -> ok=false (NEVER auto-direct!)
    const failComp = ClashMgrMod.ClashProxyGroupManager.compileGroupForSingBox(
      mainGrp.groupId,
      analysis.executableGroups,
      { resolveProfile: () => null },
      [],
      new Set(),
      true
    );
    assert.equal(failComp.ok, false);
    assert.equal(failComp.errorCode, 'ERR_CLASH_GROUP_NO_USABLE_MEMBERS');
  });

  it('4. Wires ProfilesTabView, Index, ConnectionController, and 3-locale strings without breaking archived module closures', () => {
    const profUi = readEts('ui/ProfilesTabView.ets');
    const idxSrc = readEts('pages/Index.ets');
    const ctrlSrc = readEts('core/ConnectionController.ets');
    assert.ok(profUi.includes('clashGroupsDoc') && profUi.includes('onSelectClashGroupMember') && profUi.includes('onToggleActiveClashGroup'));
    assert.ok(idxSrc.includes('ClashProxyGroupStore') && idxSrc.includes('resolveActiveClashGroupPlanForConnect') && idxSrc.includes('syncClashGroupsFromYaml'));
    assert.ok(ctrlSrc.includes('clashGroupPlan'));
    for (const loc of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(loc);
      assert.ok(b.clashGroupsSectionTitle.length > 0 && b.clashGroupsUnsupportedTitle.length > 0);
    }
  });
});
