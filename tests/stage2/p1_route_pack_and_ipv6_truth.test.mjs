// Addendum Items 1 & 2 regression suite (unexecuted during static-review-only session):
// - Item 1: "会走哪条线路" uses real active full CN domain/IP rule pack (same version as active sing-box config),
//           aligns primary/dedicated outbound & DNS tags with ProfileConfigManager, reports "暂不能连接" when
//           primary or dedicated node is deleted/unavailable, marks unmatched smart-routing domains as
//           "取决于解析结果" without network/DNS/storage, and reports "当前生效配置未知" instead of substituting draft.
// - Item 2: IPv6 runtime coverage truth aligned across ConnectionController (IPv4 by default),
//           SystemProbeService (acceptIpv6: false), LinkFlowVpnExtensionAbility (appliedAcceptIpv6 / ipv6CoverageState),
//           ConnectionDiagnostics, LocalRoutePredictor, SplitTunnelTabView, HomeTabView, and DiagnosticsLogView.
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
const RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');

let tmpDir = '';
let ProbeModels;
let SmartRoutingMod;
let ProfileConfigMod;
let RoutePredictorMod;
let DiagnosticsMod;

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

function makeNodeMeta(profileId, name) {
  return {
    profileId,
    name,
    protocol: 'vless',
    maskedServer: 'example.***',
    serverPort: 443,
    hasReality: true,
    regionTag: 'SG',
    sourceKind: 'manual',
    dedupHash: `hash_${profileId}`,
    createdAtMs: 1700000000000,
    updatedAtMs: 1700000000000,
    lastUsedAtMs: 0,
    lastVerifiedLatencyMs: -1,
    isFavorite: false
  };
}

function loadBundledRulePackContext() {
  const manifest = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'manifest.json'), 'utf8'));
  const cnDomDoc = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'cn_domains.json'), 'utf8'));
  const cnIpDoc = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'cn_ip.json'), 'utf8'));
  const serviceDoc = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'service_groups.json'), 'utf8'));
  const cnFull = [];
  const cnSuffixes = [];
  const cnCidrs = [];
  for (const r of cnDomDoc.rules || []) {
    if (Array.isArray(r.domain)) {
      cnFull.push(...r.domain);
    }
    if (Array.isArray(r.domain_suffix)) {
      cnSuffixes.push(...r.domain_suffix);
    }
  }
  for (const r of cnIpDoc.rules || []) {
    if (Array.isArray(r.ip_cidr)) {
      cnCidrs.push(...r.ip_cidr);
    }
  }
  return {
    serviceDoc,
    rulePack: {
      packVersion: manifest.packVersion,
      source: 'bundled_offline',
      verifiedSha256: true,
      cnFullDomains: cnFull,
      cnDomainSuffixes: cnSuffixes,
      cnIpCidrs: cnCidrs
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-route-ipv6-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/ConnectionDiagnostics.ets',
    'core/LocalRoutePredictor.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SmartRoutingMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
  ProfileConfigMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileConfigManager.mjs')).href);
  RoutePredictorMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocalRoutePredictor.mjs')).href);
  DiagnosticsMod = await import(pathToFileURL(path.join(tmpDir, 'core/ConnectionDiagnostics.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Addendum Item 1: Full-pack LocalRoutePredictor, tag alignment, DNS-dependent smart domains, and unknown active snapshot', () => {
  const nodes = [
    makeNodeMeta('node-hk', 'HK Primary'),
    makeNodeMeta('node-sg', 'SG Dedicated'),
    makeNodeMeta('node-us', 'US Dedicated')
  ];

  function baseScope(overrides = {}) {
    return {
      valid: true,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_translate', 'google_search'],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [
        {
          serviceId: 'google_translate',
          profileId: 'node-sg',
          profileName: 'SG Dedicated',
          outboundTag: SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile('node-sg'),
          dnsServerTag: SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile('node-sg')
        },
        {
          serviceId: 'google_search',
          profileId: 'node-hk',
          profileName: 'HK Primary',
          outboundTag: SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile('node-hk'),
          dnsServerTag: SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile('node-hk')
        }
      ],
      requiresScopeConfirmation: false,
      errorMessage: '',
      ipv6CoverageState: 'disabled_ipv4_only',
      ...overrides
    };
  }

  it('uses the full bundled CN domain/IP rule pack rather than minimal fallback and reports rulePackVersion', () => {
    const { serviceDoc, rulePack } = loadBundledRulePackContext();
    const fallbackSet = new Set(SmartRoutingMod.FALLBACK_CORE_CN_SUFFIXES);
    const fullOnlySuffix = rulePack.cnDomainSuffixes.find(
      (s) => s.includes('.') && !s.endsWith('.cn') && !fallbackSet.has(s)
    );
    assert.ok(fullOnlySuffix, 'Bundled full CN rule pack must contain non-.cn domains beyond fallback list');

    const withFullPack = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      `www.${fullOnlySuffix}`,
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope(),
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(withFullPack.category, 'predicted_direct');
    assert.equal(withFullPack.usingFullRulePack, true);
    assert.equal(withFullPack.rulePackVersion, rulePack.packVersion);
    assert.equal(withFullPack.outboundTag, 'direct');
    assert.equal(withFullPack.dnsServerTag, 'dns-direct');

    // Without full rule pack, that domain is NOT matched by the tiny fallback and must NOT claim full pack
    const withoutPack = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      `www.${fullOnlySuffix}`,
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope(),
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      null
    );
    assert.equal(withoutPack.usingFullRulePack, false);
    assert.equal(withoutPack.category, 'depends_on_dns_resolution');
    assert.ok(withoutPack.caveatSummary.includes('精简清单'));
  });

  it('aligns primary & dedicated outbound/DNS tags with ProfileConfigManager and blocks deleted primary or dedicated nodes', () => {
    const { serviceDoc, rulePack } = loadBundledRulePackContext();

    // Dedicated node tags MUST match SmartRoutingRules.buildOutboundTagForProfile / buildDnsTagForProfile
    const dedRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'translate.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope(),
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(dedRes.category, 'predicted_dedicated_node');
    assert.equal(dedRes.outboundTag, SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile('node-sg'));
    assert.equal(dedRes.dnsServerTag, SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile('node-sg'));

    // Service bound to primary node itself MUST collapse to primary 'proxy' / 'dns-remote' (same as ProfileConfigManager!)
    const priRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'www.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope(),
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(priRes.category, 'predicted_primary_vpn');
    assert.equal(priRes.outboundTag, 'proxy');
    assert.equal(priRes.dnsServerTag, 'dns-remote');

    // Deleted primary node -> explicit blocked_invalid_node ("暂不能连接")
    const missingPrimary = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'www.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope(),
      nodes,
      'node-deleted-primary',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(missingPrimary.category, 'blocked_invalid_node');
    assert.ok(missingPrimary.outboundLabel.includes('暂不能连接'));

    // Deleted dedicated node anywhere in active bindings -> blocked_invalid_node (matches ProfileConfigManager fail-closed!)
    const brokenDedicated = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'www.baidu.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope({
        serviceNodeBindings: [
          {
            serviceId: 'google_translate',
            profileId: 'node-deleted-sg',
            profileName: 'Deleted SG',
            outboundTag: SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile('node-deleted-sg'),
            dnsServerTag: SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile('node-deleted-sg')
          }
        ]
      }),
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(brokenDedicated.category, 'blocked_invalid_node');
    assert.ok(brokenDedicated.outboundLabel.includes('暂不能连接'));
  });

  it('marks unmatched smart-routing domains as depends_on_dns_resolution without DNS/network calls', () => {
    const { serviceDoc, rulePack } = loadBundledRulePackContext();
    const res = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'unlisted-random-site-2026.example',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      baseScope(),
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(res.category, 'depends_on_dns_resolution');
    assert.ok(res.outboundLabel.includes('取决于解析结果'));
    assert.ok(res.dnsSummary.includes('dns-remote'));
    assert.ok(res.dnsSummary.includes('dns-direct'));
  });

  it('separates active vs draft and displays active_snapshot_unavailable instead of substituting draft', () => {
    const { serviceDoc, rulePack } = loadBundledRulePackContext();
    const draft = baseScope();

    const unknownCmp = RoutePredictorMod.LocalRoutePredictor.compareActiveAndDraft(
      'translate.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      null,
      draft,
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack,
      'unavailable_unknown',
      '',
      null
    );
    assert.equal(unknownCmp.activeAvailability, 'unavailable_unknown');
    assert.ok(unknownCmp.activeResult !== null);
    assert.equal(unknownCmp.activeResult.category, 'active_snapshot_unavailable');
    assert.ok(unknownCmp.activeResult.outboundLabel.includes('未知'));
    assert.equal(unknownCmp.differsFromActive, true);
    assert.equal(unknownCmp.draftResult.category, 'predicted_dedicated_node');

    // Disconnected -> activeResult is null
    const discCmp = RoutePredictorMod.LocalRoutePredictor.compareActiveAndDraft(
      'translate.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      null,
      draft,
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack,
      'disconnected'
    );
    assert.equal(discCmp.activeResult, null);
    assert.equal(discCmp.differsFromActive, false);
  });
});

describe('Addendum Item 2: IPv6 runtime coverage truth across controller, extension, diagnostics, predictor, and UI', () => {
  const nodes = [makeNodeMeta('node-hk', 'HK Primary')];

  it('refuses to claim IPv6 route from rule pack when tunnel IPv6 is disabled, unsupported, or unknown', () => {
    const { serviceDoc, rulePack } = loadBundledRulePackContext();
    const cnIpv6Sample = '2400:3200::1'; // Alibaba China IPv6 inside CN IPv6 rule pack

    for (const ipv6State of ['disabled_ipv4_only', 'unsupported_by_device', 'unknown']) {
      const res = RoutePredictorMod.LocalRoutePredictor.predictSingle(
        cnIpv6Sample,
        { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
        {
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
          ipv6CoverageState: ipv6State
        },
        nodes,
        'node-hk',
        serviceDoc,
        'zh-Hans',
        rulePack
      );
      assert.equal(res.category, 'ipv6_not_captured', `IPv6 state ${ipv6State} must not claim routed/direct from rule pack`);
      if (ipv6State === 'unknown') {
        assert.ok(res.outboundLabel.includes('未知'));
      } else {
        assert.ok(res.outboundLabel.includes('IPv6'));
      }
    }

    // Only when live tunnel reports enabled_attached do IPv6 rule-pack entries apply
    const enabledRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      cnIpv6Sample,
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      {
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
        ipv6CoverageState: 'enabled_attached'
      },
      nodes,
      'node-hk',
      serviceDoc,
      'zh-Hans',
      rulePack
    );
    assert.equal(enabledRes.category, 'predicted_direct');
  });

  it('publishes honest IPv6 coverage boundary in ConnectionDiagnostics and aligns ConnectionController with SystemProbeService acceptIpv6=false', () => {
    for (const st of ['disabled_ipv4_only', 'enabled_attached', 'unsupported_by_device', 'unknown']) {
      const zh = DiagnosticsMod.ConnectionDiagnostics.describeIpv6Boundary(st, 'zh-Hans');
      const en = DiagnosticsMod.ConnectionDiagnostics.describeIpv6Boundary(st, 'en');
      assert.ok(zh.length > 0 && en.length > 0);
    }

    const ctrlSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'ConnectionController.ets'), 'utf8');
    const probeSrc = fs.readFileSync(path.join(ETS_ROOT, 'services', 'SystemProbeService.ets'), 'utf8');
    const extSrc = fs.readFileSync(path.join(ETS_ROOT, 'vpn', 'LinkFlowVpnExtensionAbility.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'), 'utf8');
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    const diagSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'DiagnosticsLogView.ets'), 'utf8');

    assert.ok(probeSrc.includes('acceptIpv6: false'), 'SystemProbeService must keep acceptIpv6: false (no silent IPv6 expansion)');
    assert.match(ctrlSrc, /public startFormalClientSession\([^)]*acceptIpv6: boolean = false/);
    assert.match(ctrlSrc, /this\.buildSmartRoutingSelection\(splitResolution, tunConfig\.acceptIpv6 === true\)/);
    assert.match(ctrlSrc, /private buildSmartRoutingSelection\([\s\S]*?enableIpv6Rules: acceptIpv6,/,
      'IPv6 routing must be derived from the actual session TUN opt-in');
    assert.ok(ctrlSrc.includes('getRuntimeIpv6CoverageState()'), 'ConnectionController must expose getRuntimeIpv6CoverageState()');
    assert.ok(extSrc.includes('appliedAcceptIpv6') && extSrc.includes('ipv6CoverageState'), 'VPN extension must persist real IPv6 tunnel coverage');
    assert.ok(indexSrc.includes("activeScopeAvailability = 'unavailable_unknown'"), 'Index.ets must report unavailable_unknown instead of substituting draft');
    assert.ok(homeSrc.includes('ipv6CoverageNote'), 'HomeTabView must display IPv6 coverage note');
    assert.ok(splitSrc.includes('ipv6CoverageNote') && splitSrc.includes('rulePackContext'), 'SplitTunnelTabView must bind rulePackContext and ipv6CoverageNote');
    assert.ok(diagSrc.includes('ipv6CoverageNote'), 'DiagnosticsLogView must display IPv6 coverage note');
  });
});
