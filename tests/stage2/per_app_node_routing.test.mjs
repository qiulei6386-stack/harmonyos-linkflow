import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
const RAWFILE_RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');
const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';

// Synthetic RFC 2606 non-routable endpoints (zero real credentials/servers)
const SAMPLE_JP_NODE = 'vless://00000000-0000-4000-8000-000000000011@jp-edge.example.invalid:443?encryption=none&security=reality&sni=www.example.com&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=11223344&flow=xtls-rprx-vision#%E6%97%A5%E6%9C%AC%E8%8A%82%E7%82%B9';
const SAMPLE_US_NODE = 'trojan://synthetic-us-pass-01@us-edge.example.invalid:443?security=tls&sni=us.example.com#%E7%BE%8E%E5%9B%BD%E8%8A%82%E7%82%B9';
const SAMPLE_SG_NODE = 'vless://00000000-0000-4000-8000-000000000022@sg-edge.example.invalid:443?encryption=none&security=reality&sni=sg.example.com&fp=chrome&pbk=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB&sid=aabbccdd&flow=xtls-rprx-vision#%E6%96%B0%E5%8A%A0%E5%9D%A1%E8%8A%82%E7%82%B9';

let tmpDir = '';
let ProbeModelsMod;
let SplitScopeFingerprintMod;
let FileStorageBackendMod;
let SecureCredentialVaultMod;
let ProfileImportParserMod;
let ProfileStoreMod;
let SmartRoutingRulesMod;
let RulePackManagerMod;
let SplitTunnelStoreMod;
let ProfileConfigManagerMod;
let ActiveScopeReceiptTrackerMod;
let SplitPlainLanguagePresenterMod;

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

const nodeSha256Hasher = {
  sha256Hex(text) {
    return crypto.createHash('sha256').update(text, 'utf8').digest('hex');
  }
};

function loadRealRawfileBundle() {
  return {
    manifestJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'manifest.json'), 'utf8'),
    cnDomainsJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'cn_domains.json'), 'utf8'),
    cnIpJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'cn_ip.json'), 'utf8'),
    serviceGroupsJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'service_groups.json'), 'utf8')
  };
}

class InMemoryVaultBackend {
  constructor() {
    this.map = new Map();
  }
  isAvailable() {
    return true;
  }
  putSecret(alias, secret) {
    this.map.set(alias, secret);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    if (!this.map.has(alias)) {
      return { ok: true, found: false, secretUtf8: '', errorCode: 'ERR_NOT_FOUND', errorMessage: 'not found' };
    }
    return { ok: true, found: true, secretUtf8: this.map.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.map.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

function createEnv() {
  const { InMemoryStorageBackend } = FileStorageBackendMod;
  const { SecureCredentialVault } = SecureCredentialVaultMod;
  const { ProfileImportParser } = ProfileImportParserMod;
  const { ProfileStore } = ProfileStoreMod;
  const { RulePackManager } = RulePackManagerMod;
  const { SplitTunnelStore } = SplitTunnelStoreMod;

  const storage = new InMemoryStorageBackend();
  const vaultBackend = new InMemoryVaultBackend();
  const vault = new SecureCredentialVault(vaultBackend);
  const profileStore = new ProfileStore(storage, vault);

  const parsed = ProfileImportParser.parseImportContent(
    `${SAMPLE_JP_NODE}\n${SAMPLE_US_NODE}\n${SAMPLE_SG_NODE}`,
    'manual_uri'
  );
  assert.equal(parsed.valid, true);
  const committed = profileStore.commitCandidates(parsed.candidates, 'manual_uri');
  assert.equal(committed.ok, true);
  assert.equal(profileStore.getProfileCount(), 3);

  const allNodes = profileStore.listProfiles('', 'name', false);
  const jpNode = allNodes.find((n) => n.name.includes('日本'));
  const usNode = allNodes.find((n) => n.name.includes('美国'));
  const sgNode = allNodes.find((n) => n.name.includes('新加坡'));
  assert.ok(jpNode && usNode && sgNode, 'JP, US, SG synthetic nodes must exist');

  // Set JP as primary default node
  assert.equal(profileStore.selectProfile(jpNode.profileId), true);

  const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
  assert.equal(rpm.getStatus().ready, true);

  const splitStore = new SplitTunnelStore(storage);
  splitStore.setServiceGroupsDocument(rpm.getServiceGroups());

  const liCand = splitStore.searchCatalogApps('领英', 'all')[0]?.candidate;
  const gpCand = splitStore.searchCatalogApps('GOOGLE 相册', 'all')[0]?.candidate;
  const ytCand = splitStore.searchCatalogApps('YouTube', 'all')[0]?.candidate;
  const qqCand = splitStore.searchCatalogApps('QQ', 'all')[0]?.candidate;
  const wxCand = splitStore.searchCatalogApps('微信', 'all')[0]?.candidate;
  const brCand = splitStore.searchCatalogApps('华为浏览器', 'all')[0]?.candidate;
  assert.ok(liCand && gpCand && ytCand && qqCand && wxCand && brCand, 'All test apps must resolve via searchCatalogApps');

  const ids = {
    linkedin: liCand.stableId,
    linkedinName: liCand.name,
    googlePhotos: gpCand.stableId,
    youtube: ytCand.stableId,
    qq: qqCand.stableId,
    wechat: wxCand.stableId,
    browser: brCand.stableId
  };

  return { storage, vaultBackend, vault, profileStore, rpm, splitStore, jpNode, usNode, sgNode, ids };
}

function compileMultiOutboundConfig(env, splitRes) {
  const { ProfileConfigManager } = ProfileConfigManagerMod;
  const primaryRes = env.profileStore.resolveSelectedProfileForConnect();
  assert.equal(primaryRes.ok, true);
  const targetIds = [];
  for (const b of splitRes.serviceNodeBindings || []) {
    if (b.profileId && !targetIds.includes(b.profileId)) {
      targetIds.push(b.profileId);
    }
  }
  const extraRes = env.profileStore.resolveExtraProfilesForRouting(targetIds, primaryRes.profile.profileId);
  assert.equal(extraRes.ok, true, `extra profile resolution failed: ${extraRes.errorMessage}`);

  const tunConfig = {
    tunAddressCidr: '10.88.0.2/24',
    mtu: 1400,
    stack: 'gvisor',
    splitMode: splitRes.mode,
    splitBundleNames: splitRes.mode === ProbeModelsMod.SplitTunnelMode.BYPASS_LIST
      ? splitRes.blockedApplications
      : splitRes.trustedApplications,
    acceptIpv6: true
  };
  const serviceAssignments = (splitRes.serviceNodeBindings || []).map((b) => ({
    serviceId: b.serviceId,
    profileId: b.profileId,
    profileName: b.profileName,
    outboundTag: b.outboundTag,
    dnsServerTag: b.dnsServerTag
  }));
  const built = ProfileConfigManager.buildSingBoxConfig(
    primaryRes.profile,
    ProfileConfigManager.createDefaultDnsPolicy(),
    tunConfig,
    {
      routingPolicy: splitRes.routingPolicy,
      enabledServiceIds: splitRes.effectiveServiceIds,
      userDirectDomains: splitRes.userDirectDomains,
      userProxyDomains: splitRes.userProxyDomains,
      enableIpv6Rules: true,
      serviceOutboundAssignments: serviceAssignments
    },
    env.rpm.getServiceGroups(),
    env.rpm.getActiveCnDomainsPath(),
    env.rpm.getActiveCnIpPath(),
    extraRes.entries
  );
  assert.equal(built.valid, true, `buildSingBoxConfig failed: ${built.validation.errors.join('; ')}`);
  const recheck = ProfileConfigManager.validateConfigJson(built.configJson);
  assert.equal(recheck.valid, true, `validateConfigJson failed: ${recheck.errors.join('; ')}`);
  return {
    primaryProfile: primaryRes.profile,
    extraRes,
    built,
    parsed: JSON.parse(built.configJson),
    serviceAssignments
  };
}

function findInlineRuleSet(parsedCfg, tag) {
  const list = parsedCfg.route?.rule_set || [];
  return list.find((rs) => rs.tag === tag) || null;
}

function ruleSetContainsHost(ruleSet, host) {
  const norm = host.toLowerCase();
  for (const r of ruleSet?.rules || []) {
    for (const d of r.domain || []) {
      if (norm === d.toLowerCase()) return true;
    }
    for (const s of r.domain_suffix || []) {
      const low = s.toLowerCase();
      if (norm === low || norm.endsWith(`.${low}`)) return true;
    }
  }
  return false;
}

function simulateSingBoxRouteForHost(parsedCfg, host) {
  const norm = host.toLowerCase();
  const rsMap = new Map();
  for (const rs of parsedCfg.route?.rule_set || []) {
    rsMap.set(rs.tag, rs);
  }
  for (const rule of parsedCfg.route?.rules || []) {
    if (rule.action) continue;
    if (Array.isArray(rule.domain) && rule.domain.some((d) => norm === d.toLowerCase())) {
      return rule.outbound;
    }
    if (Array.isArray(rule.domain_suffix) && rule.domain_suffix.some((s) => norm === s.toLowerCase() || norm.endsWith(`.${s.toLowerCase()}`))) {
      return rule.outbound;
    }
    const tags = Array.isArray(rule.rule_set) ? rule.rule_set : (typeof rule.rule_set === 'string' ? [rule.rule_set] : []);
    for (const tag of tags) {
      const rs = rsMap.get(tag);
      if (rs && rs.type === 'inline' && ruleSetContainsHost(rs, norm)) {
        return rule.outbound;
      }
    }
  }
  return parsedCfg.route?.final || '';
}

function simulateSingBoxDnsForHost(parsedCfg, host) {
  const norm = host.toLowerCase();
  const rsMap = new Map();
  for (const rs of parsedCfg.route?.rule_set || []) {
    rsMap.set(rs.tag, rs);
  }
  for (const rule of parsedCfg.dns?.rules || []) {
    if (Array.isArray(rule.domain) && rule.domain.some((d) => norm === d.toLowerCase())) {
      return rule.server;
    }
    if (Array.isArray(rule.domain_suffix) && rule.domain_suffix.some((s) => norm === s.toLowerCase() || norm.endsWith(`.${s.toLowerCase()}`))) {
      return rule.server;
    }
    const tags = Array.isArray(rule.rule_set) ? rule.rule_set : (typeof rule.rule_set === 'string' ? [rule.rule_set] : []);
    for (const tag of tags) {
      const rs = rsMap.get(tag);
      if (rs && rs.type === 'inline' && ruleSetContainsHost(rs, norm)) {
        return rule.server;
      }
    }
  }
  return parsedCfg.dns?.final || '';
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-per-app-node-'));
  const relFiles = [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'common/VpnConfigRules.ets',
    'common/PresetCatalog.ets',
    'common/SplitScopeFingerprint.ets',
    'core/FileStorageBackend.ets',
    'core/SecureCredentialVault.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/ProfileStore.ets',
    'core/SmartRoutingRules.ets',
    'core/RulePackManager.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ActiveScopeReceiptTracker.ets',
    'core/SplitPlainLanguagePresenter.ets'
  ];
  for (const rf of relFiles) {
    transpileRelFile(rf, tmpDir);
  }
  ProbeModelsMod = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SplitScopeFingerprintMod = await import(pathToFileURL(path.join(tmpDir, 'common/SplitScopeFingerprint.mjs')).href);
  FileStorageBackendMod = await import(pathToFileURL(path.join(tmpDir, 'core/FileStorageBackend.mjs')).href);
  SecureCredentialVaultMod = await import(pathToFileURL(path.join(tmpDir, 'core/SecureCredentialVault.mjs')).href);
  ProfileImportParserMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileImportParser.mjs')).href);
  ProfileStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileStore.mjs')).href);
  SmartRoutingRulesMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
  RulePackManagerMod = await import(pathToFileURL(path.join(tmpDir, 'core/RulePackManager.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  ProfileConfigManagerMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileConfigManager.mjs')).href);
  ActiveScopeReceiptTrackerMod = await import(pathToFileURL(path.join(tmpDir, 'core/ActiveScopeReceiptTracker.mjs')).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitPlainLanguagePresenter.mjs')).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. Exact User Scenario: LinkedIn -> US Node, Google Photos -> Singapore Node, Primary -> Japan Node', () => {
  test('compiles multi-outbound sing-box v1.14.9 config with per-outbound GeoDNS and isolated shared dependencies', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const env = createEnv();

    // 1. User searches "领英" and assigns "美国节点"
    const liSearch = env.splitStore.searchCatalogApps('领英', 'all');
    assert.ok(liSearch.length > 0 && liSearch[0].candidate.stableId === env.ids.linkedin);
    const liRes = env.splitStore.setAppTargetNode(env.ids.linkedin, env.usNode.profileId, env.usNode.name, SELF_BUNDLE);
    assert.equal(liRes.ok, true);

    // 2. User searches "GOOGLE 相册" (exact user phrasing with space!) and assigns "新加坡节点"
    const gpSearch = env.splitStore.searchCatalogApps('GOOGLE 相册', 'all');
    assert.ok(gpSearch.length > 0 && gpSearch[0].candidate.stableId === env.ids.googlePhotos);
    const gpRes = env.splitStore.setAppTargetNode(env.ids.googlePhotos, env.sgNode.profileId, env.sgNode.name, SELF_BUNDLE);
    assert.equal(gpRes.ok, true);

    // Confirm expanded scope cleanly
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const splitRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(splitRes.valid, true);
    assert.equal(splitRes.requiresScopeConfirmation, false);
    assert.equal(splitRes.serviceNodeBindings.length, 2);

    // Compile real multi-outbound sing-box JSON
    const { parsed, serviceAssignments } = compileMultiOutboundConfig(env, splitRes);

    const usOutboundTag = SmartRoutingRules.buildOutboundTagForProfile(env.usNode.profileId);
    const sgOutboundTag = SmartRoutingRules.buildOutboundTagForProfile(env.sgNode.profileId);
    const usDnsTag = SmartRoutingRules.buildDnsTagForProfile(env.usNode.profileId);
    const sgDnsTag = SmartRoutingRules.buildDnsTagForProfile(env.sgNode.profileId);

    // 4 outbounds: primary JP ("proxy"), US ("proxy_node_..."), SG ("proxy_node_..."), direct
    const outboundTags = parsed.outbounds.map((o) => o.tag);
    assert.equal(outboundTags.length, 4);
    assert.ok(outboundTags.includes('proxy'));
    assert.ok(outboundTags.includes(usOutboundTag));
    assert.ok(outboundTags.includes(sgOutboundTag));
    assert.ok(outboundTags.includes('direct'));

    // Verify exact endpoints bound to each outbound tag
    const jpOut = parsed.outbounds.find((o) => o.tag === 'proxy');
    const usOut = parsed.outbounds.find((o) => o.tag === usOutboundTag);
    const sgOut = parsed.outbounds.find((o) => o.tag === sgOutboundTag);
    assert.equal(jpOut.server, 'jp-edge.example.invalid');
    assert.equal(usOut.server, 'us-edge.example.invalid');
    assert.equal(sgOut.server, 'sg-edge.example.invalid');

    // Verify per-outbound GeoDNS servers with matching detour + domain_resolver: dns-bootstrap
    const usDnsSrv = parsed.dns.servers.find((s) => s.tag === usDnsTag);
    const sgDnsSrv = parsed.dns.servers.find((s) => s.tag === sgDnsTag);
    assert.ok(usDnsSrv, 'US dedicated DNS server must be emitted');
    assert.ok(sgDnsSrv, 'SG dedicated DNS server must be emitted');
    assert.equal(usDnsSrv.detour, usOutboundTag);
    assert.equal(usDnsSrv.domain_resolver, 'dns-bootstrap');
    assert.equal(sgDnsSrv.detour, sgOutboundTag);
    assert.equal(sgDnsSrv.domain_resolver, 'dns-bootstrap');

    // Verify routing decisions in BOTH compiled sing-box JSON AND SmartRoutingRules.evaluateTarget()
    assert.equal(simulateSingBoxRouteForHost(parsed, 'www.linkedin.com'), usOutboundTag);
    assert.equal(simulateSingBoxRouteForHost(parsed, 'media.licdn.com'), usOutboundTag);
    assert.equal(simulateSingBoxDnsForHost(parsed, 'www.linkedin.com'), usDnsTag);

    assert.equal(simulateSingBoxRouteForHost(parsed, 'photos.google.com'), sgOutboundTag);
    assert.equal(simulateSingBoxRouteForHost(parsed, 'photoslibrary.googleapis.com'), sgOutboundTag);
    assert.equal(simulateSingBoxDnsForHost(parsed, 'photos.google.com'), sgDnsTag);

    // Shared dependency google_account_assets stays on primary 'proxy' (JP), NOT hijacked by SG!
    assert.equal(simulateSingBoxRouteForHost(parsed, 'accounts.google.com'), 'proxy');
    assert.equal(simulateSingBoxDnsForHost(parsed, 'accounts.google.com'), 'dns-remote');

    // Other overseas traffic goes via primary JP ('proxy')
    assert.equal(simulateSingBoxRouteForHost(parsed, 'x.com'), 'proxy');

    // Verify evaluator matches compiled sing-box JSON 1:1
    const sel = {
      routingPolicy: splitRes.routingPolicy,
      enabledServiceIds: splitRes.effectiveServiceIds,
      userDirectDomains: splitRes.userDirectDomains,
      userProxyDomains: splitRes.userProxyDomains,
      enableIpv6Rules: true,
      serviceOutboundAssignments: serviceAssignments
    };
    const evLi = SmartRoutingRules.evaluateTarget('www.linkedin.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs());
    assert.equal(evLi.outbound, 'proxy');
    assert.equal(evLi.outboundTag, usOutboundTag);
    assert.equal(evLi.dnsServerTag, usDnsTag);
    assert.equal(evLi.assignedProfileId, env.usNode.profileId);

    const evGp = SmartRoutingRules.evaluateTarget('photos.google.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs());
    assert.equal(evGp.outbound, 'proxy');
    assert.equal(evGp.outboundTag, sgOutboundTag);
    assert.equal(evGp.dnsServerTag, sgDnsTag);
    assert.equal(evGp.assignedProfileId, env.sgNode.profileId);

    const evAcc = SmartRoutingRules.evaluateTarget('accounts.google.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs());
    assert.equal(evAcc.outbound, 'proxy');
    assert.equal(evAcc.outboundTag, 'proxy');

    // Domestic CN anti-examples remain direct + dns-direct
    const evBaidu = SmartRoutingRules.evaluateTarget('www.baidu.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs());
    assert.equal(evBaidu.outbound, 'direct');
    assert.equal(evBaidu.dnsServer, 'dns-direct');

    const evWechat = SmartRoutingRules.evaluateTarget('weixin.qq.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs());
    assert.equal(evWechat.outbound, 'direct');
    assert.equal(evWechat.dnsServer, 'dns-direct');
  });

  test('two Google services on different nodes (Google Photos -> SG, YouTube -> US) do not collide on google_account_assets', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const env = createEnv();

    assert.equal(env.splitStore.setAppTargetNode(env.ids.googlePhotos, env.sgNode.profileId, env.sgNode.name, SELF_BUNDLE).ok, true);
    assert.equal(env.splitStore.setAppTargetNode(env.ids.youtube, env.usNode.profileId, env.usNode.name, SELF_BUNDLE).ok, true);
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const splitRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const { parsed } = compileMultiOutboundConfig(env, splitRes);

    const sgTag = SmartRoutingRules.buildOutboundTagForProfile(env.sgNode.profileId);
    const usTag = SmartRoutingRules.buildOutboundTagForProfile(env.usNode.profileId);

    assert.equal(simulateSingBoxRouteForHost(parsed, 'photos.google.com'), sgTag);
    assert.equal(simulateSingBoxRouteForHost(parsed, 'www.youtube.com'), usTag);
    assert.equal(simulateSingBoxRouteForHost(parsed, 'googlevideo.com'), usTag);
    assert.equal(simulateSingBoxRouteForHost(parsed, 'accounts.google.com'), 'proxy');

    // Confirm no dedicated-node rule_set stole accounts.google.com, and primary 'proxy' rule_set owns it
    const routeRules = parsed.route.rules || [];
    const rsByTag = new Map((parsed.route.rule_set || []).map((rs) => [rs.tag, rs]));
    const dedicatedSets = [];
    const primarySets = [];
    for (const r of routeRules) {
      if (!Array.isArray(r.rule_set) || r.rule_set.length === 0) continue;
      for (const tag of r.rule_set) {
        if (!tag.startsWith('lf-svc-')) continue;
        const rs = rsByTag.get(tag);
        if (!rs) continue;
        if (r.outbound === 'proxy') primarySets.push(rs);
        else if (r.outbound === sgTag || r.outbound === usTag) dedicatedSets.push(rs);
      }
    }
    assert.ok(dedicatedSets.length >= 2, 'expected dedicated-node service rule_sets for SG and US');
    for (const rs of dedicatedSets) {
      assert.equal(ruleSetContainsHost(rs, 'accounts.google.com'), false, `${rs.tag} must not steal shared dependency accounts.google.com`);
    }
    assert.ok(primarySets.some((rs) => ruleSetContainsHost(rs, 'accounts.google.com')), 'primary proxy rule_set must contain accounts.google.com');
  });
});

describe('2. Primary Deduplication, Priority 1 Direct Override, and Designated-Only Mode', () => {
  test('deduplicates when assigned node equals primary node, and emits dedicated outbound once primary changes', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const env = createEnv();

    // Primary is currently US; assign LinkedIn to US
    assert.equal(env.profileStore.selectProfile(env.usNode.profileId), true);
    assert.equal(env.splitStore.setAppTargetNode(env.ids.linkedin, env.usNode.profileId, env.usNode.name, SELF_BUNDLE).ok, true);
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const splitRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const compiled1 = compileMultiOutboundConfig(env, splitRes);
    // Primary == US => NO duplicate outbound or duplicate DNS server!
    assert.deepEqual(compiled1.parsed.outbounds.map((o) => o.tag), ['proxy', 'direct']);
    assert.equal(compiled1.extraRes.entries.length, 0);
    assert.equal(simulateSingBoxRouteForHost(compiled1.parsed, 'www.linkedin.com'), 'proxy');

    // Now switch primary to JP -> LinkedIn MUST remain pinned to US via proxy_node_<us>!
    assert.equal(env.profileStore.selectProfile(env.jpNode.profileId), true);
    const compiled2 = compileMultiOutboundConfig(env, splitRes);
    const usTag = SmartRoutingRules.buildOutboundTagForProfile(env.usNode.profileId);
    assert.equal(compiled2.extraRes.entries.length, 1);
    assert.deepEqual(compiled2.parsed.outbounds.map((o) => o.tag).sort(), ['direct', 'proxy', usTag].sort());
    assert.equal(simulateSingBoxRouteForHost(compiled2.parsed, 'www.linkedin.com'), usTag);
    assert.equal(simulateSingBoxRouteForHost(compiled2.parsed, 'x.com'), 'proxy');
  });

  test('Priority 1 userDirectDomains still overrides per-app custom node, and designated_only routes non-pinned hosts direct', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const env = createEnv();

    assert.equal(env.splitStore.setRoutingPolicy('designated_only', SELF_BUNDLE).ok, true);
    assert.equal(env.splitStore.addUserDomainException('linkedin.com', 'direct', SELF_BUNDLE).ok, true);
    assert.equal(env.splitStore.setAppTargetNode(env.ids.linkedin, env.usNode.profileId, env.usNode.name, SELF_BUNDLE).ok, true);
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const splitRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const { parsed, serviceAssignments } = compileMultiOutboundConfig(env, splitRes);
    const usTag = SmartRoutingRules.buildOutboundTagForProfile(env.usNode.profileId);

    // linkedin.com was explicitly marked manual direct -> Priority 1 wins!
    assert.equal(simulateSingBoxRouteForHost(parsed, 'www.linkedin.com'), 'direct');
    // licdn.com (sibling asset domain of linkedin_core) STILL uses US node!
    assert.equal(simulateSingBoxRouteForHost(parsed, 'media.licdn.com'), usTag);
    // Unselected overseas domain in designated_only stays direct!
    assert.equal(simulateSingBoxRouteForHost(parsed, 'reddit.com'), 'direct');

    const sel = {
      routingPolicy: splitRes.routingPolicy,
      enabledServiceIds: splitRes.effectiveServiceIds,
      userDirectDomains: splitRes.userDirectDomains,
      userProxyDomains: splitRes.userProxyDomains,
      enableIpv6Rules: true,
      serviceOutboundAssignments: serviceAssignments
    };
    assert.equal(
      SmartRoutingRules.evaluateTarget('www.linkedin.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs()).outbound,
      'direct'
    );
    assert.equal(
      SmartRoutingRules.evaluateTarget('media.licdn.com', sel, env.rpm.getServiceGroups(), env.rpm.getCnFullDomains(), env.rpm.getCnDomainSuffixes(), env.rpm.getCnIpCidrs()).outboundTag,
      usTag
    );
  });
});

describe('3. Live-Edit Sync, Scope Confirmation Boundary, Cancel/Revert/Auto Cleanup', () => {
  test('swapping US -> SG on an already-confirmed service triggers pending reconnect WITHOUT false scope expansion nag, and revert/auto leave zero residue', () => {
    const { ActiveScopeReceiptTracker } = ActiveScopeReceiptTrackerMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
    const env = createEnv();

    // Assign LinkedIn -> US and confirm
    assert.equal(env.splitStore.setAppTargetNode(env.ids.linkedin, env.usNode.profileId, env.usNode.name, SELF_BUNDLE).ok, true);
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const activeRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(activeRes.requiresScopeConfirmation, false);
    const appliedSnapshot = env.splitStore.captureEditableSnapshot();

    // Simulate active connected session receipt bound to US node fingerprint
    const tracker = new ActiveScopeReceiptTracker();
    const { ConnectionState, ExtensionLifecycleState, Stage1ProbePhase } = ProbeModelsMod;
    tracker.reconcileFromRuntime(
      ConnectionState.CONNECTED,
      1,
      'req-1',
      {
        generation: 1,
        requestId: 'req-1',
        extensionAlive: true,
        coreRunning: true,
        lifecycleState: ExtensionLifecycleState.ACTIVE,
        phase: Stage1ProbePhase.TUN_ACTIVE,
        dataPlaneAttached: true,
        tunFd: 42,
        lastErrorCode: 0,
        activeSplitMode: activeRes.mode,
        appliedSplitCount: activeRes.trustedApplications.length,
        appliedRoutingPolicy: activeRes.routingPolicy,
        appliedScopeFingerprint: activeRes.candidateScopeFingerprint,
        appliedScopeSummary: activeRes.summaryText,
        updatedAtMs: Date.now()
      },
      { phase: Stage1ProbePhase.TUN_ACTIVE }
    );
    assert.equal(tracker.compareWithDraft(ConnectionState.CONNECTED, activeRes, true).hasPendingChanges, false);

    // Now swap LinkedIn from US -> SG while connected!
    const swapRes = env.splitStore.setAppTargetNode(env.ids.linkedin, env.sgNode.profileId, env.sgNode.name, SELF_BUNDLE);
    assert.equal(swapRes.ok, true);
    assert.equal(swapRes.requiresConfirmation, false, 'Swapping exit node on already-confirmed service must NOT trigger false scope expansion nag');

    const draftRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(draftRes.requiresScopeConfirmation, false);
    assert.notEqual(draftRes.candidateScopeFingerprint, activeRes.candidateScopeFingerprint, 'Canonical fingerprint MUST change when assigned node changes');

    const syncStatus = tracker.compareWithDraft(ConnectionState.CONNECTED, draftRes, true);
    assert.equal(syncStatus.hasPendingChanges, true, 'Connected UI must detect pending node change for reconnect-apply');
    assert.equal(syncStatus.canReconnectApply, true);

    const preview = SplitPlainLanguagePresenter.buildPendingChangePreview(
      syncStatus,
      draftRes,
      activeRes,
      env.splitStore.getAllApps(),
      env.rpm.getServiceGroups()
    );
    assert.equal(preview.hasPendingChanges, true);
    assert.ok(
      preview.previousStateLine.includes('美国节点') && preview.nextImpactLine.includes('新加坡节点'),
      `Expected US->SG node diff in pending change preview, got: ${JSON.stringify(preview)}`
    );

    // Revert draft -> returns cleanly to US node with zero pending changes!
    env.splitStore.restoreEditableSnapshot(appliedSnapshot);
    const revertedRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(env.splitStore.getAppTargetProfileId(env.ids.linkedin), env.usNode.profileId);
    assert.equal(tracker.compareWithDraft(ConnectionState.CONNECTED, revertedRes, true).hasPendingChanges, false);

    // Cold reload from storage preserves targetProfileId & targetProfileNameHint
    const reloaded = new SplitTunnelStoreMod.SplitTunnelStore(env.storage);
    reloaded.setServiceGroupsDocument(env.rpm.getServiceGroups());
    assert.equal(reloaded.getAppTargetProfileId(env.ids.linkedin), env.usNode.profileId);
    assert.equal(reloaded.getAppTargetProfileName(env.ids.linkedin), env.usNode.name);

    // Set LinkedIn back to 'auto' -> removes exception AND custom node completely -> outbounds back to [proxy, direct]
    assert.equal(reloaded.setAppException(env.ids.linkedin, 'auto', SELF_BUNDLE).ok, true);
    const autoRes = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(autoRes.serviceNodeBindings.length, 0);
    assert.equal(autoRes.rawServiceNodeBindingKeys.length, 0);
    const autoCompiled = compileMultiOutboundConfig(env, autoRes);
    assert.deepEqual(autoCompiled.parsed.outbounds.map((o) => o.tag), ['proxy', 'direct']);
  });
});

describe('4. Lifecycle Deletion, Missing-Vault Failure Safety, Security, Honesty, & Cross-Process Fingerprint', () => {
  test('deleting assigned profile cleans up SplitTunnelStore cleanly, and missing vault secret fails explicitly with ERR_ASSIGNED_NODE_MISSING', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const env = createEnv();

    assert.equal(env.splitStore.setAppTargetNode(env.ids.linkedin, env.usNode.profileId, env.usNode.name, SELF_BUNDLE).ok, true);
    assert.equal(env.splitStore.setAppTargetNode(env.ids.googlePhotos, env.sgNode.profileId, env.sgNode.name, SELF_BUNDLE).ok, true);
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    // Simulate vault secret loss for US node -> MUST fail explicitly (never silently route LinkedIn via JP!)
    env.vault.deleteProfileSecret(env.usNode.profileId);
    const missingVaultRes = env.profileStore.resolveExtraProfilesForRouting(
      [env.usNode.profileId, env.sgNode.profileId],
      env.jpNode.profileId
    );
    assert.equal(missingVaultRes.ok, false);
    assert.equal(missingVaultRes.errorCode, 'ERR_ASSIGNED_NODE_MISSING');
    assert.deepEqual(missingVaultRes.missingProfileIds, [env.usNode.profileId]);

    // Deleting US profile -> getAppsReferencingProfiles finds LinkedIn; clearDeletedProfileAssignments reverts ONLY LinkedIn while keeping Google Photos -> SG!
    assert.deepEqual(env.splitStore.getAppsReferencingProfiles([env.usNode.profileId]), [env.ids.linkedinName]);
    assert.equal(env.profileStore.deleteProfile(env.usNode.profileId), true);
    const cleared = env.splitStore.clearDeletedProfileAssignments([env.usNode.profileId], SELF_BUNDLE);
    assert.deepEqual(cleared, [env.ids.linkedinName]);
    assert.equal(env.splitStore.getAppTargetProfileId(env.ids.linkedin), '');
    assert.equal(env.splitStore.getAppTargetProfileId(env.ids.googlePhotos), env.sgNode.profileId);

    // Config validator MUST reject undeclared route outbound and undeclared DNS detour
    const splitRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const { built } = compileMultiOutboundConfig(env, splitRes);
    const brokenOutbound = built.configJson.replace(/"outbound":\s*"proxy_node_[^"]+"/, '"outbound": "proxy_node_ghost"');
    assert.notEqual(brokenOutbound, built.configJson, 'brokenOutbound mutation must match');
    assert.equal(ProfileConfigManager.validateConfigJson(brokenOutbound).valid, false);
    const brokenDetour = built.configJson.replace(/"detour":\s*"proxy_node_[^"]+"/, '"detour": "proxy_node_ghost"');
    assert.notEqual(brokenDetour, built.configJson, 'brokenDetour mutation must match');
    assert.equal(ProfileConfigManager.validateConfigJson(brokenDetour).valid, false);
  });

  test('SplitTunnelStore NEVER persists server hosts/secrets; rejects unverified native apps & Huawei Browser; cross-process fingerprint matches; zero forbidden jargon', () => {
    const { SplitScopeFingerprint } = SplitScopeFingerprintMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
    const { SPLIT_TUNNEL_STORAGE_KEY } = SplitTunnelStoreMod;
    const env = createEnv();

    assert.equal(env.splitStore.setAppTargetNode(env.ids.linkedin, env.usNode.profileId, env.usNode.name, SELF_BUNDLE).ok, true);
    env.splitStore.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    // 1. Security check: persisted SplitTunnelStore JSON contains ZERO server hosts, ports, UUIDs, or passwords
    const persistedRaw = env.storage.readText(SPLIT_TUNNEL_STORAGE_KEY) || '';
    assert.ok(persistedRaw.length > 0);
    assert.equal(persistedRaw.includes('us-edge.example.invalid'), false);
    assert.equal(persistedRaw.includes('synthetic-us-pass-01'), false);
    assert.equal(persistedRaw.includes('jp-edge.example.invalid'), false);

    // 2. Honesty check: QQ / WeChat (unverified native-only) and Huawei Browser (shared container) CANNOT select a per-app node
    const qqAttempt = env.splitStore.setAppTargetNode(env.ids.qq, env.usNode.profileId, env.usNode.name, SELF_BUNDLE);
    assert.equal(qqAttempt.ok, false);
    const wxAttempt = env.splitStore.setAppTargetNode(env.ids.wechat, env.usNode.profileId, env.usNode.name, SELF_BUNDLE);
    assert.equal(wxAttempt.ok, false);
    const browserAttempt = env.splitStore.setAppTargetNode(env.ids.browser, env.usNode.profileId, env.usNode.name, SELF_BUNDLE);
    assert.equal(browserAttempt.ok, false);

    // 3. Cross-process SplitScopeFingerprint canonical check (matching LinkFlowVpnExtensionAbility verification)
    const splitRes = env.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const extScope = SplitScopeFingerprint.canonicalize(
      splitRes.mode,
      splitRes.trustedApplications,
      splitRes.blockedApplications,
      SELF_BUNDLE,
      splitRes.routingPolicy,
      splitRes.enabledServiceIds,
      splitRes.userProxyDomains,
      splitRes.userDirectDomains,
      splitRes.rawServiceNodeBindingKeys
    );
    const extFp = SplitScopeFingerprint.computeFingerprint(extScope);
    assert.equal(extFp, splitRes.confirmedScopeFingerprint);
    assert.equal(extFp, splitRes.candidateScopeFingerprint);

    // Tampered / missing serviceNodeBindings MUST fail cross-process fingerprint verification
    const tamperedScope = SplitScopeFingerprint.canonicalize(
      splitRes.mode,
      splitRes.trustedApplications,
      splitRes.blockedApplications,
      SELF_BUNDLE,
      splitRes.routingPolicy,
      splitRes.enabledServiceIds,
      splitRes.userProxyDomains,
      splitRes.userDirectDomains,
      []
    );
    assert.notEqual(SplitScopeFingerprint.computeFingerprint(tamperedScope), splitRes.confirmedScopeFingerprint);

    // 4. Plain-language UI & presenter check: zero forbidden jargon
    const FORBIDDEN = ['接管', '例外', '两层', '指纹', '回执', '兜底', '协议栈', 'API', 'bundleName'];
    const liItem = env.splitStore.searchCatalogApps('领英', 'all')[0];
    const liPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      liItem,
      'force_vpn',
      splitRes,
      env.splitStore.getAllApps(),
      env.rpm.getServiceGroups(),
      null,
      env.usNode.profileId,
      env.usNode.name
    );
    assert.equal(liPlan.canSelectTargetNode, true);
    assert.equal(liPlan.targetProfileName, env.usNode.name);

    const browserItem = env.splitStore.searchCatalogApps('华为浏览器', 'all')[0];
    const browserPlan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
      browserItem,
      'auto',
      splitRes,
      env.splitStore.getAllApps(),
      env.rpm.getServiceGroups(),
      null,
      '',
      ''
    );
    assert.equal(browserPlan.canSelectTargetNode, false);

    const rows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(
      splitRes,
      {
        isSessionActive: false,
        hasReceipt: false,
        hasPendingChanges: false,
        activeSummaryText: '',
        draftSummaryText: '',
        activeFingerprint: '',
        draftFingerprint: splitRes.candidateScopeFingerprint,
        canReconnectApply: false,
        canRevertDraft: false,
        pendingStatusBadgeZh: '下次连接生效'
      },
      ProbeModelsMod.ConnectionState.DISCONNECTED
    );
    assert.equal(rows.length, 1);
    assert.equal(rows[0].targetProfileName, env.usNode.name);

    const serializedCopy = JSON.stringify({ liPlan, browserPlan, rows });
    for (const term of FORBIDDEN) {
      assert.equal(serializedCopy.includes(term), false, `Forbidden jargon "${term}" leaked into plain-language per-app node copy`);
    }
  });
});
