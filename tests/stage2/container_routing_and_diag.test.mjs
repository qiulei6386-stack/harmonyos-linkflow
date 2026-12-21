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
let AppSearchEngineMod;
let SmartRoutingRulesMod;
let ProfileConfigManagerMod;
let SplitTunnelStoreMod;
let ContainerHostPresetMod;
let HarmonyNativeAppProbeCatalogMod;
let AppVisibilityRefreshCoordinatorMod;
let OwnerUidDiagnosticGuardMod;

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

function makeFakeProfile(id, label, port) {
  return {
    profileId: id,
    label,
    protocol: 'vless',
    server: 'example.invalid',
    serverPort: port,
    credential: '00000000-0000-4000-8000-000000000001',
    tlsEnabled: true,
    serverName: 'example.invalid',
    cipherMethod: '',
    alterId: 0,
    reality: {
      publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      shortId: '01234567',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    }
  };
}

function findMatchingRuleAction(rules, ruleSetMap, hostname, ipAddr) {
  const host = (hostname || '').trim().toLowerCase();
  const ip = (ipAddr || '').trim();
  for (const r of rules) {
    if (r.action === 'sniff' || r.action === 'hijack-dns' || r.action === 'evaluate' || r.action === 'respond') {
      continue;
    }
    if (r.ip_is_private && ip && (ip.startsWith('10.') || ip.startsWith('192.168.') || ip.startsWith('127.'))) {
      return r.outbound || r.server || r.action;
    }
    if (host && Array.isArray(r.domain) && r.domain.includes(host)) {
      return r.outbound || r.server || r.action;
    }
    if (host && Array.isArray(r.domain_suffix)) {
      if (r.domain_suffix.some((suf) => host === suf || host.endsWith('.' + suf))) {
        return r.outbound || r.server || r.action;
      }
    }
    if (Array.isArray(r.rule_set)) {
      for (const tag of r.rule_set) {
        const rs = ruleSetMap.get(tag);
        if (!rs || !Array.isArray(rs.rules)) continue;
        for (const entry of rs.rules) {
          if (host && Array.isArray(entry.domain) && entry.domain.includes(host)) {
            return r.outbound || r.server || r.action;
          }
          if (host && Array.isArray(entry.domain_suffix)) {
            if (entry.domain_suffix.some((suf) => host === suf || host.endsWith('.' + suf))) {
              return r.outbound || r.server || r.action;
            }
          }
        }
      }
    }
  }
  return null;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-container-diag-'));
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
    'core/AppVisibilityRefreshCoordinator.ets',
    'core/OwnerUidDiagnosticGuard.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModelsMod = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  AppSearchEngineMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSearchEngine.mjs')).href);
  SmartRoutingRulesMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
  ProfileConfigManagerMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileConfigManager.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  ContainerHostPresetMod = await import(pathToFileURL(path.join(tmpDir, 'core/ContainerHostPreset.mjs')).href);
  HarmonyNativeAppProbeCatalogMod = await import(pathToFileURL(path.join(tmpDir, 'core/HarmonyNativeAppProbeCatalog.mjs')).href);
  AppVisibilityRefreshCoordinatorMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppVisibilityRefreshCoordinator.mjs')).href);
  OwnerUidDiagnosticGuardMod = await import(pathToFileURL(path.join(tmpDir, 'core/OwnerUidDiagnosticGuard.mjs')).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. Independent Container Presets (出境易/出镜易 & 卓易通) & Clue-Only Guard', () => {
  test('Searching 出境易 and 出镜易 maps to the same entry; 卓易通 is separate; clues never verified', () => {
    const engine = new AppSearchEngineMod.AppSearchEngine();
    const hit1 = engine.search('出境易');
    const hit2 = engine.search('出镜易');
    const hit3 = engine.search('卓易通');
    assert.ok(hit1.length > 0 && hit2.length > 0 && hit3.length > 0);
    assert.equal(hit1[0].candidate.stableId, 'cand_132_chujingyi');
    assert.equal(hit2[0].candidate.stableId, 'cand_132_chujingyi');
    assert.equal(hit3[0].candidate.stableId, 'cand_133_zhuoyitong');

    assert.equal(hit1[0].candidate.identityStatus, 'unverified_candidate');
    assert.equal(hit1[0].candidate.verifiedBundleName, '');
    assert.equal(hit1[0].candidate.thirdPartyClueBundleName, 'com.easy.hmos.abroad');
    assert.equal(hit1[0].candidate.referenceBundleName, undefined);

    assert.equal(hit3[0].candidate.identityStatus, 'unverified_candidate');
    assert.equal(hit3[0].candidate.verifiedBundleName, '');
    assert.equal(hit3[0].candidate.thirdPartyClueBundleName, 'com.droi.tong');
    assert.equal(hit3[0].candidate.referenceBundleName, undefined);
  });

  test('Unverified clue-only host blocks VpnConfig write yet still compiles preview config & gap notice', () => {
    const prior = {
      mode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: [HUAWEI_BROWSER],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_search'],
      userProxyDomains: [],
      userDirectDomains: []
    };
    const res = ContainerHostPresetMod.ContainerHostPreset.evaluateContainerHostPlan({
      hostId: 'easyabroad',
      routingMode: 'host_all_to_node',
      priorScope: prior,
      requestedTrustedBundles: [],
      userConfirmedHostScope: true,
      attestation: null,
      nowMs: 1000,
      profile: makeFakeProfile('p_main', 'Main', 443),
      dnsPolicy: { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'https', bypassPrivateCidrs: true },
      tunConfig: { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] },
      smartRoutingEnabledServiceIds: ['google_search'],
      userDirectDomains: [],
      userProxyDomains: [],
      serviceOutboundAssignments: []
    });
    assert.equal(res.ok, false);
    assert.equal(res.canWriteVpnConfig, false);
    assert.equal(res.errorCode, ContainerHostPresetMod.ERR_CONTAINER_IDENTITY_UNVERIFIED);
    assert.deepEqual(res.targetScope.trustedApplications, [HUAWEI_BROWSER]);
    assert.ok(res.compiledConfig && res.compiledConfig.valid);
    const parsed = JSON.parse(res.compiledConfig.configJson);
    assert.equal(parsed.route.final, 'proxy');
    assert.equal(parsed.dns.final, 'dns-remote');
    assert.equal(parsed.route.rule_set, undefined); // No CN direct rule_set in host_all_to_node!
    assert.equal(res.gapDisclosure.noDirectFallbackOnNodeFailure, true);
    assert.equal(res.gapDisclosure.ipv6HandledByTunnel, false);
    assert.match(res.gapDisclosure.subAppIdentityCaveatZh, /其他独立应用身份/);
  });

  test('Verified simulation requires active confirmation, rejects mixed lists, and rolls back safely on all errors', () => {
    const prior = {
      mode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: [HUAWEI_BROWSER],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_search'],
      userProxyDomains: [],
      userDirectDomains: ['example.cn']
    };
    const fakeAttestation = {
      hostId: 'easyabroad',
      evidenceKind: 'authorized_device_verified',
      bundleName: 'com.example.container.sim',
      verifiedDate: '2026-12-18',
      platformVersion: '7.0',
      compatibilityNoteZh: 'synthetic unit-test attestation',
      expiresAtMs: 50000
    };
    const dnsPolicy = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'https', bypassPrivateCidrs: true };
    const tunConfig = { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] };

    // 1. Mixed list rejected in host_all_to_node
    const mixed = ContainerHostPresetMod.ContainerHostPreset.evaluateContainerHostPlan({
      hostId: 'easyabroad',
      routingMode: 'host_all_to_node',
      priorScope: prior,
      requestedTrustedBundles: ['com.example.container.sim', HUAWEI_BROWSER],
      userConfirmedHostScope: true,
      attestation: fakeAttestation,
      nowMs: 2000,
      profile: makeFakeProfile('p_main', 'Main', 443),
      dnsPolicy,
      tunConfig,
      smartRoutingEnabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      serviceOutboundAssignments: []
    });
    assert.equal(mixed.ok, false);
    assert.equal(mixed.errorCode, ContainerHostPresetMod.ERR_HOST_ONLY_MIXED_LIST_FORBIDDEN);

    // 2. Active user confirmation required
    const unconfirmed = ContainerHostPresetMod.ContainerHostPreset.evaluateContainerHostPlan({
      hostId: 'easyabroad',
      routingMode: 'host_all_to_node',
      priorScope: prior,
      requestedTrustedBundles: ['com.example.container.sim'],
      userConfirmedHostScope: false,
      attestation: fakeAttestation,
      nowMs: 2000,
      profile: makeFakeProfile('p_main', 'Main', 443),
      dnsPolicy,
      tunConfig,
      smartRoutingEnabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      serviceOutboundAssignments: []
    });
    assert.equal(unconfirmed.ok, false);
    assert.equal(unconfirmed.requiresConfirmation, true);
    assert.equal(unconfirmed.errorCode, ContainerHostPresetMod.ERR_CONTAINER_CONFIRMATION_REQUIRED);

    // 3. Confirmed host_all_to_node passes and targets ONLY verified container
    const confirmed = ContainerHostPresetMod.ContainerHostPreset.evaluateContainerHostPlan({
      hostId: 'easyabroad',
      routingMode: 'host_all_to_node',
      priorScope: prior,
      requestedTrustedBundles: ['com.example.container.sim'],
      userConfirmedHostScope: true,
      attestation: fakeAttestation,
      nowMs: 2000,
      profile: makeFakeProfile('p_main', 'Main', 443),
      dnsPolicy,
      tunConfig,
      smartRoutingEnabledServiceIds: [],
      userDirectDomains: ['example.cn'],
      userProxyDomains: [],
      serviceOutboundAssignments: []
    });
    assert.equal(confirmed.ok, true);
    assert.equal(confirmed.canWriteVpnConfig, true);
    assert.deepEqual(confirmed.targetScope.trustedApplications, ['com.example.container.sim']);
    assert.equal(confirmed.targetScope.routingPolicy, 'global_proxy');

    // 4. Expired attestation refused
    const expired = ContainerHostPresetMod.ContainerHostPreset.evaluateContainerHostPlan({
      hostId: 'easyabroad',
      routingMode: 'host_all_to_node',
      priorScope: prior,
      requestedTrustedBundles: ['com.example.container.sim'],
      userConfirmedHostScope: true,
      attestation: fakeAttestation,
      nowMs: 99999,
      profile: null,
      dnsPolicy,
      tunConfig,
      smartRoutingEnabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      serviceOutboundAssignments: []
    });
    assert.equal(expired.ok, false);
    assert.equal(expired.errorCode, ContainerHostPresetMod.ERR_CONTAINER_IDENTITY_EXPIRED);

    // 5. Rollback on cancel, failure, identity expired, empty list, receipt mismatch (NEVER ALL_APPS)
    for (const outcome of [
      { cancelled: true, applyFailed: false, identityExpired: false, receipt: null },
      { cancelled: false, applyFailed: true, identityExpired: false, receipt: null },
      { cancelled: false, applyFailed: false, identityExpired: true, receipt: null },
      {
        cancelled: false, applyFailed: false, identityExpired: false,
        receipt: {
          sessionActive: true,
          mode: ProbeModelsMod.SplitTunnelMode.ALL_APPS,
          trustedApplications: [],
          blockedApplications: [],
          routingPolicy: 'global_proxy',
          sessionGeneration: 2
        }
      }
    ]) {
      const rb = ContainerHostPresetMod.ContainerHostPreset.evaluateTransitionOrRollback(
        prior,
        confirmed.targetScope,
        outcome
      );
      assert.equal(rb.rollbackRequired, true);
      assert.equal(rb.activeScope.mode, ProbeModelsMod.SplitTunnelMode.ALLOW_LIST);
      assert.deepEqual(rb.activeScope.trustedApplications, [HUAWEI_BROWSER]);
      assert.deepEqual(rb.activeScope.userDirectDomains, ['example.cn']);
    }

    const okRb = ContainerHostPresetMod.ContainerHostPreset.evaluateTransitionOrRollback(
      prior,
      confirmed.targetScope,
      {
        cancelled: false, applyFailed: false, identityExpired: false,
        receipt: {
          sessionActive: true,
          mode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST,
          trustedApplications: ['com.example.container.sim'],
          blockedApplications: [],
          routingPolicy: 'global_proxy',
          sessionGeneration: 3
        }
      }
    );
    assert.equal(okRb.rollbackRequired, false);
    assert.deepEqual(okRb.activeScope.trustedApplications, ['com.example.container.sim']);
  });

  test('Six-stage status shows ONLY 已配置 when disconnected; 6 chips when connected; manifest adapter unavailable', () => {
    const off = ContainerHostPresetMod.ContainerHostPreset.buildContainerSixStageStatus({
      connected: false,
      entryStatus: 'entry_reachable',
      userConfirmed: true,
      independentlyManageable: true,
      policyDispatched: true,
      serviceHitObserved: true,
      responseOkObserved: true
    });
    assert.equal(off.chips.length, 1);
    assert.equal(off.chips[0].valueZh, '已配置');

    const on = ContainerHostPresetMod.ContainerHostPreset.buildContainerSixStageStatus({
      connected: true,
      entryStatus: 'no_probe',
      userConfirmed: false,
      independentlyManageable: false,
      policyDispatched: false,
      serviceHitObserved: false,
      responseOkObserved: false
    });
    assert.equal(on.chips.length, 6);
    assert.deepEqual(on.chips.map((c) => c.key), ['entry', 'confirmed', 'manageable', 'dispatched', 'service_hit', 'response']);
    assert.equal(on.chips[0].valueZh, '暂不可自动检测');

    const adapter = new ContainerHostPresetMod.UnavailableVendorManifestAdapter();
    const manifest = adapter.queryAuthorizedManifest('easyabroad');
    assert.equal(manifest.available, false);
    assert.equal(manifest.items.length, 0);
  });

  test('SplitTunnelStore persists one-time container preferences without modifying trustedApplications', () => {
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    store.setPreferredContainerHost('easyabroad', true);
    store.setPreferredContainerServices(['google_translate', 'google_photos', 'invalid_id'], true, SELF_BUNDLE);

    const reloaded = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    assert.deepEqual(reloaded.getPreferredContainerHosts(), ['easyabroad']);
    assert.deepEqual(reloaded.getPreferredContainerServiceIds(), ['google_photos', 'google_translate']);
    const resolved = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(resolved.trustedApplications, [HUAWEI_BROWSER]);
  });
});

describe('2. Structured Visibility Status & Async Batched Refresh Coordinator', () => {
  test('querySchemes cap stays conservative at 50 (49 declared) with API 21+ doc limit 200 recorded', () => {
    assert.equal(HarmonyNativeAppProbeCatalogMod.HarmonyNativeAppProbeCatalog.API20_QUERY_SCHEMES_LIMIT, 50);
    assert.equal(HarmonyNativeAppProbeCatalogMod.HarmonyNativeAppProbeCatalog.API21_PLUS_DOC_QUERY_SCHEMES_LIMIT, 200);
    assert.equal(HarmonyNativeAppProbeCatalogMod.HarmonyNativeAppProbeCatalog.MAX_QUERY_SCHEMES_LIMIT, 50);
    const schemes = HarmonyNativeAppProbeCatalogMod.HarmonyNativeAppProbeCatalog.getAllRequiredQuerySchemes();
    assert.ok(schemes.length <= 50, `Expected <= 50 declared schemes, got ${schemes.length}`);
  });

  test('Distinguishes entry_reachable, not_found, query_failed, and no_probe (出境易/卓易通)', () => {
    const result = HarmonyNativeAppProbeCatalogMod.HarmonyNativeAppProbeCatalog.probeInstalledApps((link) => {
      if (link.startsWith('weixin://')) return true;
      if (link.startsWith('qqopenapi://') || link.startsWith('mqq://')) {
        throw new Error('simulated error');
      }
      return false;
    });
    const byId = new Map(result.probedPresenceItems.map((i) => [i.stableId, i]));
    assert.equal(byId.get('cand_002_weixin').entryStatus, 'entry_reachable');
    assert.equal(byId.get('cand_001_qq').entryStatus, 'query_failed');
    assert.equal(byId.get('cand_003_qiyeweixin').entryStatus, 'not_found');
    assert.equal(byId.get('cand_132_chujingyi').entryStatus, 'no_probe');
    assert.equal(byId.get('cand_133_zhuoyitong').entryStatus, 'no_probe');
  });

  test('Async batched refresh deduplicates overlapping calls and cancels stale generations', async () => {
    const coord = new AppVisibilityRefreshCoordinatorMod.AppVisibilityRefreshCoordinator(10);
    let releaseGate;
    const gate = new Promise((res) => { releaseGate = res; });
    let batchesStarted = 0;

    const p1 = coord.refreshAsync((link) => link.startsWith('weixin://'), {
      batchSize: 10,
      yieldBetweenBatches: async () => {
        batchesStarted += 1;
        if (batchesStarted === 1) await gate;
      }
    });
    const p2 = coord.refreshAsync((link) => link.startsWith('weixin://'), { batchSize: 10 });
    releaseGate();
    const [r1, r2] = await Promise.all([p1, p2]);
    assert.equal(r1.completed, true);
    assert.equal(r2.deduplicated, true);
    assert.ok(r1.batchesExecuted >= 2);
    assert.ok(coord.getCachedResult() !== null);

    // Cancel stale run
    let releaseStale;
    const staleGate = new Promise((res) => { releaseStale = res; });
    const staleP = coord.refreshAsync(() => false, {
      batchSize: 10,
      forceManual: true,
      yieldBetweenBatches: () => staleGate
    });
    coord.cancelPending();
    releaseStale();
    const staleOut = await staleP;
    assert.equal(staleOut.cancelled, true);
    assert.equal(staleOut.completed, false);
  });
});

describe('3. SmartRoutingRules & ProfileConfigManager Specificity Ordering (Preview/DNS/Route Parity)', () => {
  test('google.com does NOT preempt translate.google.com, photos.google.com, or translate.googleapis.com (both directions)', () => {
    const svcDoc = SmartRoutingRulesMod.SmartRoutingRules.createBuiltinServiceGroups();
    const pMain = makeFakeProfile('p_main', 'Main', 443);
    const pA = makeFakeProfile('p_a', 'NodeA', 8443);
    const pB = makeFakeProfile('p_b', 'NodeB', 9443);
    const pC = makeFakeProfile('p_c', 'NodeC', 10443);
    const dnsPolicy = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'https', bypassPrivateCidrs: true };
    const tunConfig = { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModelsMod.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [HUAWEI_BROWSER] };

    const extras = [
      { profileId: 'p_a', outboundTag: SmartRoutingRulesMod.SmartRoutingRules.buildOutboundTagForProfile('p_a'), dnsServerTag: SmartRoutingRulesMod.SmartRoutingRules.buildDnsTagForProfile('p_a'), profile: pA },
      { profileId: 'p_b', outboundTag: SmartRoutingRulesMod.SmartRoutingRules.buildOutboundTagForProfile('p_b'), dnsServerTag: SmartRoutingRulesMod.SmartRoutingRules.buildDnsTagForProfile('p_b'), profile: pB },
      { profileId: 'p_c', outboundTag: SmartRoutingRulesMod.SmartRoutingRules.buildOutboundTagForProfile('p_c'), dnsServerTag: SmartRoutingRulesMod.SmartRoutingRules.buildDnsTagForProfile('p_c'), profile: pC }
    ];

    const scenarios = [
      {
        name: 'Search->A, Translate->B, Photos->C, Account/googleapis->A',
        assignments: [
          { serviceId: 'google_search', profileId: 'p_a', profileName: 'NodeA', outboundTag: extras[0].outboundTag, dnsServerTag: extras[0].dnsServerTag },
          { serviceId: 'google_translate', profileId: 'p_b', profileName: 'NodeB', outboundTag: extras[1].outboundTag, dnsServerTag: extras[1].dnsServerTag },
          { serviceId: 'google_photos', profileId: 'p_c', profileName: 'NodeC', outboundTag: extras[2].outboundTag, dnsServerTag: extras[2].dnsServerTag },
          { serviceId: 'google_account_assets', profileId: 'p_a', profileName: 'NodeA', outboundTag: extras[0].outboundTag, dnsServerTag: extras[0].dnsServerTag },
          { serviceId: 'facebook_core', profileId: 'p_a', profileName: 'NodeA', outboundTag: extras[0].outboundTag, dnsServerTag: extras[0].dnsServerTag },
          { serviceId: 'messenger_core', profileId: 'p_b', profileName: 'NodeB', outboundTag: extras[1].outboundTag, dnsServerTag: extras[1].dnsServerTag }
        ],
        checks: [
          ['translate.google.com', extras[1].outboundTag, extras[1].dnsServerTag],
          ['translate.googleapis.com', extras[1].outboundTag, extras[1].dnsServerTag],
          ['photos.google.com', extras[2].outboundTag, extras[2].dnsServerTag],
          ['www.google.com', extras[0].outboundTag, extras[0].dnsServerTag]
        ]
      },
      {
        name: 'Reversed: Search->B, Translate->A',
        assignments: [
          { serviceId: 'google_search', profileId: 'p_b', profileName: 'NodeB', outboundTag: extras[1].outboundTag, dnsServerTag: extras[1].dnsServerTag },
          { serviceId: 'google_translate', profileId: 'p_a', profileName: 'NodeA', outboundTag: extras[0].outboundTag, dnsServerTag: extras[0].dnsServerTag },
          { serviceId: 'facebook_core', profileId: 'p_a', profileName: 'NodeA', outboundTag: extras[0].outboundTag, dnsServerTag: extras[0].dnsServerTag },
          { serviceId: 'messenger_core', profileId: 'p_b', profileName: 'NodeB', outboundTag: extras[1].outboundTag, dnsServerTag: extras[1].dnsServerTag }
        ],
        checks: [
          ['translate.google.com', extras[0].outboundTag, extras[0].dnsServerTag],
          ['translate.googleapis.com', extras[0].outboundTag, extras[0].dnsServerTag],
          ['www.google.com', extras[1].outboundTag, extras[1].dnsServerTag]
        ]
      }
    ];

    for (const sc of scenarios) {
      const sel = {
        routingPolicy: 'overseas_proxy',
        enabledServiceIds: ['google_search', 'google_translate', 'google_photos', 'google_account_assets', 'facebook_core', 'messenger_core'],
        userDirectDomains: ['custom-direct.google.com'],
        userProxyDomains: [],
        enableIpv6Rules: true,
        activeRuleSetDir: '',
        serviceOutboundAssignments: sc.assignments
      };
      const built = ProfileConfigManagerMod.ProfileConfigManager.buildSingBoxConfig(
        pMain, dnsPolicy, tunConfig, sel, svcDoc, '', '', extras
      );
      assert.equal(built.valid, true, sc.name);
      const parsed = JSON.parse(built.configJson);
      const rsMap = new Map((parsed.route.rule_set || []).map((r) => [r.tag, r]));

      for (const [host, expOut, expDns] of sc.checks) {
        const preview = SmartRoutingRulesMod.SmartRoutingRules.evaluateTarget(host, sel, svcDoc);
        assert.equal(preview.outboundTag, expOut, `${sc.name} preview ${host}`);
        assert.equal(preview.dnsServerTag, expDns, `${sc.name} preview dns ${host}`);
        assert.match(preview.caveatZh, /域名命中不能推断流量来自具体 App/);

        const routeHit = findMatchingRuleAction(parsed.route.rules, rsMap, host, '');
        const dnsHit = findMatchingRuleAction(parsed.dns.rules, rsMap, host, '');
        assert.equal(routeHit, expOut, `${sc.name} route ${host}`);
        assert.equal(dnsHit, expDns, `${sc.name} dns ${host}`);
      }

      // User exception & LAN still strictly win over P4 services!
      assert.equal(findMatchingRuleAction(parsed.route.rules, rsMap, 'custom-direct.google.com', ''), 'direct');
      assert.equal(findMatchingRuleAction(parsed.dns.rules, rsMap, 'custom-direct.google.com', ''), 'dns-direct');
      assert.equal(findMatchingRuleAction(parsed.route.rules, rsMap, '', '192.168.1.10'), 'direct');

      // Shared CDN caveat preserved
      const fbCdn = SmartRoutingRulesMod.SmartRoutingRules.evaluateTarget('static.xx.fbcdn.net', sel, svcDoc);
      assert.match(fbCdn.caveatZh, /共享资源域名/);

      // Pure IP & empty target handled honestly
      const noDom = SmartRoutingRulesMod.SmartRoutingRules.evaluateTarget('', sel, svcDoc);
      assert.equal(noDom.priorityLayer, 'fallback_proxy');
      assert.match(noDom.matchedDetail, /无域名/);
      assert.match(noDom.caveatZh, /域名命中不能推断流量来自具体 App/);
      const pureIp = SmartRoutingRulesMod.SmartRoutingRules.evaluateTarget('203.0.113.42', sel, svcDoc);
      assert.equal(pureIp.outbound, 'proxy');
    }
  });
});

describe('4. Default-OFF Source Owner UID Diagnostic Guard (API 23+ getConnectOwnerUid)', () => {
  test('Default OFF skips queries, enforces UDP weak-match/rate-limit/-1/timeout/anonymous invariants', () => {
    const offGuard = new OwnerUidDiagnosticGuardMod.OwnerUidDiagnosticGuard();
    assert.equal(offGuard.isEnabled(), false);
    assert.equal(offGuard.canQueryNow('tcp', 1000).reason, 'disabled');
    const offSnap = offGuard.getAnonymousSnapshot();
    assert.equal(offSnap.skippedDisabled, 1);
    assert.equal(offSnap.uidIsNotBundleName, true);
    assert.equal(offSnap.autoBindAllowed, false);
    assert.equal(offSnap.requiresPermission, 'ohos.permission.GET_NETWORK_INFO');
    assert.equal(offSnap.sdkSignatureVerificationPending, true);

    const onGuard = new OwnerUidDiagnosticGuardMod.OwnerUidDiagnosticGuard({
      enabled: true,
      maxQueriesPerSec: 2,
      queryTimeoutMs: 100,
      targetHostUidKnown: true,
      expectedHostUid: 20010
    });
    assert.equal(onGuard.canQueryNow('udp', 1000).reason, 'udp_weak');
    assert.equal(onGuard.canQueryNow('tcp', 1000).allowed, true);
    assert.equal(onGuard.canQueryNow('tcp', 1001).allowed, true);
    assert.equal(onGuard.canQueryNow('tcp', 1002).reason, 'rate_limited');

    assert.equal(onGuard.recordOutcome({ protocol: 'tcp', uid: 20010, timedOut: false, hasError: false }), 'same');
    assert.equal(onGuard.recordOutcome({ protocol: 'tcp', uid: 20099, timedOut: false, hasError: false }), 'different');
    assert.equal(onGuard.recordOutcome({ protocol: 'tcp', uid: -1, timedOut: false, hasError: false }), 'unknown');
    assert.equal(onGuard.recordOutcome({ protocol: 'tcp', uid: 20010, timedOut: true, hasError: false }), 'unknown');
    assert.equal(onGuard.recordOutcome({ protocol: 'tcp', uid: 20010, timedOut: false, hasError: true }), 'unknown');

    const snap = onGuard.getAnonymousSnapshot();
    assert.equal(snap.same, 1);
    assert.equal(snap.different, 1);
    assert.equal(snap.skippedUdpWeakMatch, 1);
    assert.equal(snap.skippedRateLimited, 1);
    assert.equal(snap.invalidUid, 1);
    assert.equal(snap.timedOut, 1);
    assert.equal(snap.queryErrors, 1);
    assert.equal(snap.unknown, 5);
    assert.equal(snap.autoBindAllowed, false);
    const jsonText = JSON.stringify(snap);
    assert.ok(!jsonText.includes('20010') && !jsonText.includes('20099'));
  });
});
