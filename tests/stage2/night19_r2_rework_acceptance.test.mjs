// Night19 R2 Acceptance Rework Verification Suite
// Covers R2-A (ArkTS compile fixes & source-scoped Clash imports), R2-B (Clash group + dedicated node
// non-aliasing, explicit url-test opt-in, coexistence), R2-C (RulePackManager atomic versioned staging
// + single pointer commit + crash/running isolation), R2-D (ReattachVerificationCoordinator per-generation
// isolation), R2-E (IPv6 error classification + shared single-destroy ownership + bounded claims),
// R2-F (smart-pick cancel through switch + pin/tab-leave + verified blueprint X preservation),
// R2-G1 (mid-switch candidate removal selection restoration active & L4), and R2-G2 (group-only refresh
// preview + clearing groups + active group removal warning).
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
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
let FileStorageMod;
let VaultMod;
let ProfileStoreMod;
let ProfileConfigMod;
let SmartRoutingMod;
let ClashMgrMod;
let ClashStoreMod;
let RulePackMod;
let ReattachMod;
let SwitchCoordMod;
let StateMachineMod;
let FailoverMod;
let SmartSelectorMod;
let LocaleMod;
let ThemeTokensMod;

function readEts(relPath) {
  return fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
}

function transpileFile(relPath, targetRoot, visited = new Set()) {
  const norm = relPath.replace(/\\/g, '/').replace(/\.ets$/, '') + '.ets';
  if (visited.has(norm)) {
    return path.join(targetRoot, norm.replace(/\.ets$/, '.mjs'));
  }
  visited.add(norm);
  const raw = readEts(norm);
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const baseDir = path.posix.dirname(norm);
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => {
      const targetRel = path.posix.normalize(path.posix.join(baseDir, rel.replace(/\.mjs$/, '')));
      const fullEts = path.join(ETS_ROOT, `${targetRel}.ets`);
      if (fs.existsSync(fullEts)) {
        transpileFile(`${targetRel}.ets`, targetRoot, visited);
      }
      return `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`;
    }
  );
  const outPath = path.join(targetRoot, norm.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

function extractBalancedMethod(src, signaturePrefix) {
  const idx = src.indexOf(signaturePrefix);
  assert.ok(idx >= 0, `Method signature not found: ${signaturePrefix}`);
  let i = idx;
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  let inLineComment = false;
  let inBlockComment = false;
  let parenDepth = 0;
  let seenParen = false;
  let bodyStart = -1;
  let depth = 0;

  for (; i < src.length; i++) {
    const ch = src[i];
    const next = i + 1 < src.length ? src[i + 1] : '';
    if (inLineComment) {
      if (ch === '\n') inLineComment = false;
      continue;
    }
    if (inBlockComment) {
      if (ch === '*' && next === '/') {
        inBlockComment = false;
        i += 1;
      }
      continue;
    }
    if (inSingle) {
      if (ch === '\\') i += 1;
      else if (ch === "'") inSingle = false;
      continue;
    }
    if (inDouble) {
      if (ch === '\\') i += 1;
      else if (ch === '"') inDouble = false;
      continue;
    }
    if (inTemplate) {
      if (ch === '\\') i += 1;
      else if (ch === '`') inTemplate = false;
      continue;
    }
    if (ch === '/' && next === '/') {
      inLineComment = true;
      i += 1;
      continue;
    }
    if (ch === '/' && next === '*') {
      inBlockComment = true;
      i += 1;
      continue;
    }
    if (ch === "'") { inSingle = true; continue; }
    if (ch === '"') { inDouble = true; continue; }
    if (ch === '`') { inTemplate = true; continue; }

    if (bodyStart < 0) {
      if (ch === '(') { parenDepth += 1; seenParen = true; }
      else if (ch === ')') { parenDepth -= 1; }
      else if (ch === '{' && seenParen && parenDepth === 0) {
        bodyStart = i;
        depth = 1;
      }
    } else {
      if (ch === '{') depth += 1;
      else if (ch === '}') {
        depth -= 1;
        if (depth === 0) {
          return src.slice(idx, i + 1);
        }
      }
    }
  }
  throw new Error(`Unclosed method for ${signaturePrefix}`);
}

function compileMethodsToClass(src, className, prefixes, extraBody = '') {
  const methods = prefixes.map((p) => extractBalancedMethod(src, p)).join('\n\n');
  const wrapped = `export class ${className} {\n${extraBody}\n${methods}\n}`;
  return stripTypeScriptTypes(wrapped, { mode: 'transform' });
}

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

const nodeHasher = {
  sha256Hex(contentUtf8) {
    return crypto.createHash('sha256').update(contentUtf8, 'utf8').digest('hex');
  }
};

function makeVlessCandidate(name, server, port, uuid) {
  return {
    displayName: name,
    regionTag: 'HK',
    maskedServer: server,
    dedupHash: crypto.createHash('sha256').update(`vless|${server}|${port}|${uuid}`).digest('hex').slice(0, 16),
    sanitizedSummary: `VLESS ${server}:${port}`,
    profile: {
      profileId: '',
      label: name,
      protocol: 'vless',
      server,
      serverPort: port,
      credential: uuid,
      tlsEnabled: true,
      serverName: server,
      utlsFingerprint: 'chrome',
      flow: '',
      cipherMethod: '',
      alterId: 0,
      alpn: [],
      tlsInsecure: false
    }
  };
}

function makeRuleBundle({ packVersion, suffixes, fullDomains, cidrs, serviceGroups }) {
  const cnDomainsJson = JSON.stringify({
    version: 3,
    rules: [{ domain: fullDomains, domain_suffix: suffixes }]
  });
  const cnIpJson = JSON.stringify({
    version: 3,
    rules: [{ ip_cidr: cidrs }]
  });
  const serviceGroupsJson = JSON.stringify(serviceGroups ?? SmartRoutingMod.SmartRoutingRules.createBuiltinServiceGroups());
  const files = [
    { name: 'cn_domains.json', sizeBytes: Buffer.byteLength(cnDomainsJson, 'utf8'), sha256: nodeHasher.sha256Hex(cnDomainsJson) },
    { name: 'cn_ip.json', sizeBytes: Buffer.byteLength(cnIpJson, 'utf8'), sha256: nodeHasher.sha256Hex(cnIpJson) },
    { name: 'service_groups.json', sizeBytes: Buffer.byteLength(serviceGroupsJson, 'utf8'), sha256: nodeHasher.sha256Hex(serviceGroupsJson) }
  ];
  const manifestJson = JSON.stringify({
    schemaVersion: 1,
    packVersion,
    builtAtUtc: '2026-12-19T00:00:00Z',
    singBoxRuleSetVersion: 3,
    upstreams: [
      { name: 'v2fly', repository: 'https://github.com/v2fly/domain-list-community', commitSha: 'abc123', license: 'MIT', usage: 'cn' }
    ],
    stats: {
      cnDomainSuffixCount: suffixes.length,
      cnDomainFullCount: fullDomains.length,
      cnIpv4CidrCount: cidrs.filter((c) => !c.includes(':')).length,
      cnIpv6CidrCount: cidrs.filter((c) => c.includes(':')).length,
      serviceGroupCount: 1,
      serviceItemCount: 1
    },
    files
  });
  return { manifestJson, cnDomainsJson, cnIpJson, serviceGroupsJson };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-r2-'));
  for (const rel of [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'common/SplitScopeFingerprint.ets',
    'common/VpnConfigRules.ets',
    'common/VpnStateReconciler.ets',
    'core/FileStorageBackend.ets',
    'core/SecureCredentialVault.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ImportPreviewGuard.ets',
    'core/EncryptedBackupService.ets',
    'core/ProfileFileImport.ets',
    'core/ProfileImportParser.ets',
    'core/ProfileStore.ets',
    'core/ClashProxyGroupManager.ets',
    'core/ClashProxyGroupStore.ets',
    'core/RulePackManager.ets',
    'core/ReattachVerificationCoordinator.ets',
    'core/ProfileSwitchCoordinator.ets',
    'core/ConnectionStateMachine.ets',
    'core/NodeFailoverPolicy.ets',
    'core/BatchLatencyTestCoordinator.ets',
    'core/SmartNodeSelector.ets',
    'core/SubscriptionAutoRefreshCoordinator.ets',
    'core/LocaleManager.ets',
    'ui/ThemeTokens.ets'
  ]) {
    transpileFile(rel, tmpDir);
  }
  const load = async (rel) => await import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  ProbeModels = await load('common/ProbeModels');
  FileStorageMod = await load('core/FileStorageBackend');
  VaultMod = await load('core/SecureCredentialVault');
  ProfileStoreMod = await load('core/ProfileStore');
  ProfileConfigMod = await load('core/ProfileConfigManager');
  SmartRoutingMod = await load('core/SmartRoutingRules');
  ClashMgrMod = await load('core/ClashProxyGroupManager');
  ClashStoreMod = await load('core/ClashProxyGroupStore');
  RulePackMod = await load('core/RulePackManager');
  ReattachMod = await load('core/ReattachVerificationCoordinator');
  SwitchCoordMod = await load('core/ProfileSwitchCoordinator');
  StateMachineMod = await load('core/ConnectionStateMachine');
  FailoverMod = await load('core/NodeFailoverPolicy');
  SmartSelectorMod = await load('core/SmartNodeSelector');
  LocaleMod = await load('core/LocaleManager');
  ThemeTokensMod = await load('ui/ThemeTokens');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

// ============================================================================
// R2-A: ArkTS compile fixes & sourceId-scoped Clash group binding isolation
// ============================================================================
describe('R2-A: ArkTS ThemePalette/UI integrity and sourceId-scoped Clash group isolation', () => {
  it('1. Every palette() property referenced in UI views exists in DARK & LIGHT palettes; ProfilesTabView has no duplicate @State and executes QR/file/paste/cancel paths cleanly', async () => {
    const dark = ThemeTokensMod.ThemeColors.getPalette('dark');
    const light = ThemeTokensMod.ThemeColors.getPalette('light');
    const darkKeys = new Set(Object.keys(dark));
    const lightKeys = new Set(Object.keys(light));

    for (const rel of [
      'ui/SplitTunnelTabView.ets',
      'ui/ProfilesTabView.ets',
      'ui/SettingsTabView.ets',
      'ui/HomeTabView.ets',
      'pages/Index.ets'
    ]) {
      const src = readEts(rel);
      const matches = src.matchAll(/this\.palette\(\)\.([A-Za-z0-9_]+)/g);
      for (const m of matches) {
        const key = m[1];
        assert.ok(darkKeys.has(key), `${rel} references nonexistent DARK ThemePalette key: ${key}`);
        assert.ok(lightKeys.has(key), `${rel} references nonexistent LIGHT ThemePalette key: ${key}`);
      }
    }

    // ProfilesTabView must have ZERO duplicate @State field declarations and no undefined `res.text` in QR scan branch
    const profSrc = readEts('ui/ProfilesTabView.ets');
    const stateNames = [];
    for (const m of profSrc.matchAll(/@State\s+(?:private\s+)?([A-Za-z0-9_]+)\s*:/g)) {
      stateNames.push(m[1]);
    }
    assert.equal(stateNames.length, new Set(stateNames).size, `ProfilesTabView has duplicate @State fields: ${stateNames.join(', ')}`);
    assert.ok(stateNames.includes('clashGroupsExpanded'));
    assert.ok(stateNames.includes('savedClashGroupsExpanded'));

    // Extract and EXECUTE real ProfilesTabView QR scan, file import, paste, subscription fetch & cancel paths!
    const profJs = compileMethodsToClass(profSrc, 'RealProfilesImportHarness', [
      'private triggerQrScanFromPanel(',
      'private triggerFileImportFromPanel(',
      'private runUniversalPreview(',
      'private triggerHttpsSubscriptionPreview(',
      'private clearImportForm('
    ]);
    const pProf = path.join(tmpDir, `r2a_prof_${Date.now()}.mjs`);
    fs.writeFileSync(
      pProf,
      `import { ProfileImportParser } from './core/ProfileImportParser.mjs';
import { ProfileFileImport } from './core/ProfileFileImport.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
${profJs}`,
      'utf8'
    );
    const profMod = await import(pathToFileURL(pProf).href);
    const pv = new profMod.RealProfilesImportHarness();
    const sampleClashYaml = `proxies:\n  - { name: HK-01, type: vless, server: 203.0.113.11, port: 443, uuid: 11111111-1111-4111-8111-111111111111, tls: true, servername: hk1.example.test }\nproxy-groups:\n  - name: MainSel\n    type: select\n    proxies:\n      - HK-01\n`;
    pv.isScanningQr = false;
    pv.isReadingImportFile = false;
    pv.localFetchInFlight = false;
    pv.showImportModal = true;
    pv.universalInput = '';
    pv.subNameInput = '';
    pv.saveSubUrl = true;
    pv.pendingHttpsUrl = '';
    pv.pendingClashYamlRaw = '';
    pv.previewResult = null;
    pv.resolvedSaveKind = 'manual_uri';
    pv.importFeedback = '';
    pv.importFeedbackError = false;
    const guardMod = await import(pathToFileURL(path.join(tmpDir, 'core/ImportPreviewGuard.mjs')).href);
    pv.locale = 'zh-Hans';
    pv.clashGroupRemaps = new Map();
    pv.previewGuard = new guardMod.ImportPreviewGuard();
    pv.t = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    pv.buildExistingHashSet = () => new Set();
    pv.onRequestQrScan = (cb) => cb(true, false, sampleClashYaml, '');
    pv.onRequestImportFile = (cb) => cb({ ok: true, cancelled: false, text: sampleClashYaml, fileName: 'a.yaml', byteLength: sampleClashYaml.length, errorCode: '' });
    pv.onFetchAndPreviewSubscription = (_u, _n, _s, cb) => cb(true, sampleClashYaml, '', 'MySub', undefined);

    // 1a. QR scan with Clash YAML populates pendingClashYamlRaw via rawText (never undefined res.text!)
    pv.triggerQrScanFromPanel();
    assert.equal(pv.pendingClashYamlRaw, sampleClashYaml);
    assert.equal(pv.previewResult.valid, true);

    // 1b. Cancelling QR scan preserves existing preview & pendingClashYamlRaw!
    pv.onRequestQrScan = (cb) => cb(false, true, '', '');
    pv.triggerQrScanFromPanel();
    assert.equal(pv.pendingClashYamlRaw, sampleClashYaml);

    // 1c. Paste of plain non-Clash URI clears stale pendingClashYamlRaw!
    pv.universalInput = 'vless://11111111-1111-4111-8111-111111111111@203.0.113.11:443?security=tls&sni=hk1.example.test#HK-01';
    pv.runUniversalPreview();
    assert.equal(pv.pendingClashYamlRaw, '');

    // 1d. Subscription fetch sets pendingClashYamlRaw from fetched Clash body
    pv.triggerHttpsSubscriptionPreview('https://sub.example.test/clash', 'sub.example.test');
    assert.equal(pv.pendingClashYamlRaw, sampleClashYaml);

    // 1e. File import with Clash YAML sets pendingClashYamlRaw, and clearImportForm clears it!
    pv.pendingClashYamlRaw = '';
    pv.triggerFileImportFromPanel();
    assert.equal(pv.pendingClashYamlRaw, sampleClashYaml);
    pv.clearImportForm();
    assert.equal(pv.pendingClashYamlRaw, '');

    // The extension types the IPv6 check explicitly and has no fallback that would pass it unchecked
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    assert.ok(extSrc.includes('const ipv6Check: TunParityResult = VpnConfigRules.validateIpv6Alignment('));
    assert.ok(!extSrc.includes('fallbackIpv6Check'));
  });

  it('2. ProfileStore.commitSubscriptionImport returns real sourceId; two sources with same node name & local Clash import stay strictly isolated', async () => {
    const storage = new FileStorageMod.InMemoryStorageBackend();
    const vault = new VaultMod.SecureCredentialVault(new VaultMod.InMemoryCredentialVaultBackend());
    const pStore = new ProfileStoreMod.ProfileStore(storage, vault);
    const gStore = new ClashStoreMod.ClashProxyGroupStore(storage);

    // Pre-existing unrelated manual profile named "HK-01"
    const unrelatedRes = pStore.commitCandidates([makeVlessCandidate('HK-01', '198.51.100.1', 443, '11111111-1111-4111-8111-111111111111')], 'manual_uri');
    assert.equal(unrelatedRes.ok, true);
    const unrelatedId = unrelatedRes.committedProfileIds[0];

    // Subscription A with node "HK-01" and group MainA
    const subAUrl = 'https://sub-a.example.test/clash';
    const subAYaml = `
proxy-groups:
  - name: MainA
    type: select
    proxies:
      - HK-01
`;
    const subARes = pStore.commitSubscriptionImport(
      'Sub A',
      subAUrl,
      true,
      [makeVlessCandidate('HK-01', '203.0.113.10', 443, '22222222-2222-4222-8222-222222222222')]
    );
    assert.equal(subARes.ok, true);
    assert.ok(subARes.sourceId && subARes.sourceId.startsWith('sub_'), 'must return real subscription sourceId');
    const subAHkId = subARes.committedProfileIds[0];
    assert.equal(pStore.getProfileMeta(subAHkId).sourceId, subARes.sourceId);

    // Subscription B ALSO has node named "HK-01" (different server) and group MainB
    const subBUrl = 'https://sub-b.example.test/clash';
    const subBYaml = `
proxy-groups:
  - name: MainB
    type: select
    proxies:
      - HK-01
`;
    const subBRes = pStore.commitSubscriptionImport(
      'Sub B',
      subBUrl,
      true,
      [makeVlessCandidate('HK-01', '203.0.113.20', 443, '33333333-3333-4333-8333-333333333333')]
    );
    assert.equal(subBRes.ok, true);
    assert.notEqual(subBRes.sourceId, subARes.sourceId);
    const subBHkId = subBRes.committedProfileIds[0];

    // Run real Index.syncClashGroupsFromYaml + handleCommitCandidates + handleCommitSubscription
    const idxSrc = readEts('pages/Index.ets');
    const idxJs = compileMethodsToClass(idxSrc, 'RealIdxSourceScopeHarness', [
      'private syncClashGroupsFromYaml(',
      'private saveClashGroupsFromCandidates(',
      'private handleCommitCandidates(',
      'private handleCommitSubscription('
    ]);
    const modPath = path.join(tmpDir, `r2a_idx_${Date.now()}.mjs`);
    fs.writeFileSync(
      modPath,
      `import { ClashProxyGroupManager } from './core/ClashProxyGroupManager.mjs';
${idxJs}`,
      'utf8'
    );
    const mod = await import(pathToFileURL(modPath).href);
    const idx = new mod.RealIdxSourceScopeHarness();
    idx.profileStore = pStore;
    idx.clashGroupStore = gStore;
    idx.splitStore = null;
    idx.probeService = null;
    idx.clashGroupsDoc = gStore.getSnapshot();
    idx.localClashImportSeq = 0;
    idx.profileBannerText = '';
    idx.profileBannerIsError = false;
    idx.connState = ProbeModels.ConnectionState.DISCONNECTED;
    idx.isConnectionStateBusyForProfileMutation = () => false;
    idx.refreshProfilesView = () => {};
    idx.refreshSplitView = () => {};

    // Sync Sub A and Sub B groups via real syncClashGroupsFromYaml
    idx.syncClashGroupsFromYaml(subARes.sourceId, 'Sub A', subAYaml);
    idx.syncClashGroupsFromYaml(subBRes.sourceId, 'Sub B', subBYaml);

    const docA = gStore.getSourceDocument(subARes.sourceId);
    const docB = gStore.getSourceDocument(subBRes.sourceId);
    assert.equal(docA.executableGroups[0].members[0].profileId, subAHkId, 'Sub A group must bind strictly to Sub A HK-01');
    assert.equal(docB.executableGroups[0].members[0].profileId, subBHkId, 'Sub B group must bind strictly to Sub B HK-01');
    assert.notEqual(docA.executableGroups[0].members[0].profileId, unrelatedId);

    // Refreshing Sub A reuses the exact same sourceId and clears groups when proxy-groups removed!
    const subARefresh = pStore.commitSubscriptionImport(
      'Sub A',
      subAUrl,
      true,
      [makeVlessCandidate('HK-01', '203.0.113.10', 443, '22222222-2222-4222-8222-222222222222')],
      subARes.sourceId
    );
    assert.equal(subARefresh.sourceId, subARes.sourceId);
    idx.syncClashGroupsFromYaml(subARefresh.sourceId, 'Sub A', 'proxies: []\n');
    assert.equal(gStore.getSourceDocument(subARes.sourceId), null, 'removing proxy-groups must clear prior source groups');

    // Local Clash YAML import gets its own local_clash_* sourceId and NEVER binds to unrelated old "HK-01"!
    const localYaml = `
proxy-groups:
  - name: LocalSel
    type: select
    proxies:
      - Local-JP
      - HK-01
`;
    const okLocal = idx.handleCommitCandidates(
      [makeVlessCandidate('Local-JP', '203.0.113.30', 443, '44444444-4444-4444-8444-444444444444')],
      'file_import',
      undefined,
      localYaml
    );
    assert.equal(okLocal, true);
    const localSource = gStore.getSnapshot().sources.find((s) => s.sourceId.startsWith('local_clash_'));
    assert.ok(localSource, 'local Clash import must create its own local_clash_* sourceId');
    const localGrp = localSource.executableGroups.find((g) => g.name === 'LocalSel');
    assert.equal(localGrp.members.find((m) => m.rawName === 'Local-JP').executable, true);
    assert.equal(
      localGrp.members.find((m) => m.rawName === 'HK-01').kind,
      'missing',
      'unrelated previously saved HK-01 MUST NOT leak into local Clash group!'
    );
  });
});

// ============================================================================
// R2-B: Clash group + dedicated node A non-aliasing, explicit url-test opt-in
// ============================================================================
describe('R2-B (P0): Dedicated node A non-aliasing with active Clash group, url-test opt-in, and switch/failover coexistence', () => {
  it('3. Exact repro: single node A + Google Translate dedicated to A + Clash selector [B, Z] selecting B emits out-svc-A & dns-svc-A, routes translate to A and others to B, and fails closed if A missing', () => {
    const storage = new FileStorageMod.InMemoryStorageBackend();
    const vault = new VaultMod.SecureCredentialVault(new VaultMod.InMemoryCredentialVaultBackend());
    const pStore = new ProfileStoreMod.ProfileStore(storage, vault);

    const impRes = pStore.commitCandidates([
      makeVlessCandidate('Node-A', '203.0.113.1', 443, 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
      makeVlessCandidate('Node-B', '203.0.113.2', 443, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
      makeVlessCandidate('Node-Z', '203.0.113.3', 443, 'cccccccc-cccc-4ccc-8ccc-cccccccccccc')
    ], 'manual_uri', 'sub_clash_b');
    assert.equal(impRes.ok, true);
    const [pidA, pidB, pidZ] = impRes.committedProfileIds;
    assert.equal(pStore.selectProfile(pidA), true, 'single-node selection is A');

    const yaml = `
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - Node-B
      - Node-Z
`;
    const metas = pStore.listProfiles('', 'recent', false);
    const analysis = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(yaml, 'sub_clash_b', 'SubB', metas);
    const mainGrp = analysis.executableGroups[0];
    mainGrp.selectedMemberKey = `profile:${pidB}`;

    const dedOutTag = SmartRoutingMod.SmartRoutingRules.buildOutboundTagForProfile(pidA);
    const dedDnsTag = SmartRoutingMod.SmartRoutingRules.buildDnsTagForProfile(pidA);
    const dedicatedBindings = [
      {
        serviceId: 'google_translate',
        profileId: pidA,
        profileName: 'Node-A',
        outboundTag: dedOutTag,
        dnsServerTag: dedDnsTag
      }
    ];

    const compiled = ClashMgrMod.ClashProxyGroupManager.compileGroupForSingBox(
      mainGrp.groupId,
      analysis.executableGroups,
      {
        resolveProfile: (pid) => {
          const r = pStore.resolveProfileForConnect(pid);
          return r.ok ? r.profile : null;
        }
      },
      dedicatedBindings,
      new Set([pidA, pidB, pidZ]),
      false
    );
    assert.equal(compiled.ok, true);
    assert.ok(compiled.plan);

    // Production ProfileStore resolution with clashGroupActive=true passes primaryProfileId='' so A is NOT skipped!
    const extraRes = pStore.resolveExtraProfilesForRouting([pidA], '');
    assert.equal(extraRes.ok, true);
    assert.equal(extraRes.entries.length, 1);
    assert.equal(extraRes.entries[0].profileId, pidA);
    assert.equal(extraRes.entries[0].outboundTag, dedOutTag);

    const profA = pStore.resolveProfileForConnect(pidA).profile;
    const built = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      profA,
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      {
        tunAddressCidr: '10.88.0.2/24',
        mtu: 1400,
        stack: 'gvisor',
        splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
        splitBundleNames: ['com.huawei.hmos.browser'],
        acceptIpv6: false
      },
      {
        routingPolicy: 'overseas_proxy',
        enabledServiceIds: ['google_translate', 'google_search'],
        userDirectDomains: [],
        userProxyDomains: [],
        userDirectExactDomains: [],
        userProxyExactDomains: [],
        enableIpv6Rules: false,
        activeRuleSetDir: '',
        serviceOutboundAssignments: dedicatedBindings
      },
      undefined,
      '',
      '',
      extraRes.entries,
      compiled.plan
    );
    assert.equal(built.valid, true, `buildSingBoxConfig failed: ${built.validation.errors.join('; ')}`);
    const doc = JSON.parse(built.configJson);

    // 1. Dedicated outbound for A and dedicated DNS server for A MUST exist (NOT folded into proxy/dns-remote!)
    const outA = doc.outbounds.find((o) => o.tag === dedOutTag);
    assert.ok(outA, 'Dedicated outbound for node A MUST exist when Clash group owns proxy');
    assert.equal(outA.server, '203.0.113.1');
    const dnsA = doc.dns.servers.find((s) => s.tag === dedDnsTag);
    assert.ok(dnsA, 'Dedicated DNS server for node A MUST exist when Clash group owns proxy');
    assert.equal(dnsA.detour, dedOutTag);

    // 2. Google Translate route rule & DNS rule MUST point to dedicated A, NOT to Clash selector 'proxy'!
    const translateRoute = doc.route.rules.find((r) => r.outbound === dedOutTag);
    assert.ok(translateRoute, 'google_translate route rule must target dedicated A outbound');
    const translateDns = doc.dns.rules.find((r) => r.server === dedDnsTag);
    assert.ok(translateDns, 'google_translate DNS rule must target dedicated A DNS');

    // 3. Main 'proxy' outbound is the Clash selector defaulting to B (NOT A!)
    const proxyOb = doc.outbounds.find((o) => o.tag === 'proxy');
    assert.equal(proxyOb.type, 'selector');
    assert.equal(proxyOb.default, ClashMgrMod.ClashProxyGroupManager.buildLeafOutboundTag(pidB));
    assert.equal(proxyOb.outbounds.includes(dedOutTag), false);

    // 4. Fail-closed: if extraOutbounds omits dedicated node A (even though single profile A is passed), MUST REJECT!
    const missingExtraBuild = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      profA,
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      {
        tunAddressCidr: '10.88.0.2/24',
        mtu: 1400,
        stack: 'gvisor',
        splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
        splitBundleNames: ['com.huawei.hmos.browser'],
        acceptIpv6: false
      },
      {
        routingPolicy: 'overseas_proxy',
        enabledServiceIds: ['google_translate'],
        userDirectDomains: [],
        userProxyDomains: [],
        userDirectExactDomains: [],
        userProxyExactDomains: [],
        enableIpv6Rules: false,
        activeRuleSetDir: '',
        serviceOutboundAssignments: dedicatedBindings
      },
      undefined,
      '',
      '',
      [], // Missing dedicated outbound A!
      compiled.plan
    );
    assert.equal(missingExtraBuild.valid, false, 'Missing dedicated outbound A with active Clash group MUST fail closed');
  });

  it('4. Enforces explicit Clash url-test opt-in (default OFF) and pauses single-node select/failover/smart-pick/pre-connect auto-pick when Clash group is active', async () => {
    const storage = new FileStorageMod.InMemoryStorageBackend();
    const gStore = new ClashStoreMod.ClashProxyGroupStore(storage);
    assert.equal(gStore.getSnapshot().allowUrlTestProbe, false, 'url-test opt-in must default FALSE');

    const yaml = `
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - AutoTest
      - Node-B
  - name: AutoTest
    type: url-test
    url: https://www.gstatic.com/generate_204
    interval: 600
    tolerance: 100
    proxies:
      - Node-A
      - Node-B
`;
    const metas = [
      { profileId: 'pid_a', name: 'Node-A', sourceId: 'sub_1', lastVerifiedLatencyMs: 25, lastVerifiedCheckedAtMs: Date.now(), lastLatencyReachable: true, lastLatencySource: 'tunnel_verified' },
      { profileId: 'pid_b', name: 'Node-B', sourceId: 'sub_1', lastVerifiedLatencyMs: 90, lastVerifiedCheckedAtMs: Date.now(), lastLatencyReachable: true, lastLatencySource: 'tunnel_verified' }
    ];
    const analysis = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(yaml, 'sub_1', 'Sub1', metas);
    assert.equal(gStore.saveSourceAnalysisDetailed(analysis).ok, true);
    const mainId = analysis.executableGroups.find((g) => g.name === 'MainSelect').groupId;
    const autoId = analysis.executableGroups.find((g) => g.name === 'AutoTest').groupId;

    // Default opt-in OFF: BOTH direct url-test AND select nesting url-test are rejected!
    const rejDirect = gStore.setActiveRoutingGroupDetailed('sub_1', autoId);
    assert.equal(rejDirect.ok, false);
    assert.equal(rejDirect.errorCode, 'ERR_CLASH_URLTEST_OPT_IN_REQUIRED');
    const rejNested = gStore.setActiveRoutingGroupDetailed('sub_1', mainId);
    assert.equal(rejNested.ok, false);
    assert.equal(rejNested.errorCode, 'ERR_CLASH_URLTEST_OPT_IN_REQUIRED');

    // Explicit opt-in ON -> activation succeeds!
    assert.equal(gStore.setAllowUrlTestProbeDetailed(true).ok, true);
    assert.equal(gStore.setActiveRoutingGroupDetailed('sub_1', mainId).ok, true);
    assert.equal(gStore.getSnapshot().activeGroupId, mainId);

    // Turning opt-in back OFF automatically deactivates url-test routing group cleanly!
    const offRes = gStore.setAllowUrlTestProbeDetailed(false);
    assert.equal(offRes.ok, true);
    assert.equal(offRes.snapshot.activeGroupId, '');

    // Now activate a pure manual select group and test Index coexistence with single-node select, failover, smart-pick & pre-connect auto-pick!
    const pureYaml = `
proxy-groups:
  - name: PureSelect
    type: select
    proxies:
      - Node-B
      - Node-A
`;
    const pureAnalysis = ClashMgrMod.ClashProxyGroupManager.analyzeAndReconcileClashYaml(pureYaml, 'sub_2', 'Sub2', [
      { profileId: 'pid_a', name: 'Node-A', sourceId: 'sub_2' },
      { profileId: 'pid_b', name: 'Node-B', sourceId: 'sub_2' }
    ]);
    assert.equal(gStore.saveSourceAnalysisDetailed(pureAnalysis).ok, true);
    const pureId = pureAnalysis.executableGroups[0].groupId;
    assert.equal(gStore.setActiveRoutingGroupDetailed('sub_2', pureId).ok, true);

    const idxSrc = readEts('pages/Index.ets');
    const idxJs = compileMethodsToClass(idxSrc, 'RealIdxClashCoexistHarness', [
      'private hasActiveClashRoutingGroup(',
      'private getActiveClashRoutingGroupRecord(',
      'private getActiveClashRoutingGroupName(',
      'private verifyFailoverPreservedBlueprint(',
      'private async handleSelectProfile(',
      'private async handleSmartPickFastestNode(',
      'private refreshProfilesView(',
      'private isConnectionStateBusyForProfileMutation('
    ]);
    const pMod = path.join(tmpDir, `r2b_coexist_${Date.now()}.mjs`);
    fs.writeFileSync(
      pMod,
      `import { ConnectionState, SplitTunnelMode } from './common/ProbeModels.mjs';
import { ProfileStore } from './core/ProfileStore.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
${idxJs}`,
      'utf8'
    );
    const mod = await import(pathToFileURL(pMod).href);
    const idx = new mod.RealIdxClashCoexistHarness();
    let selectedId = 'pid_b';
    idx.clashGroupsDoc = gStore.getSnapshot();
    idx.connState = ProbeModels.ConnectionState.DISCONNECTED;
    idx.activeRunningClashGroupName = '';
    idx.activeRunningClashGroupSummary = '';
    idx.settingsSnap = { smartFastestAutoOnManualConnect: true };
    idx.failoverSettings = { enabled: true, pinned: false, candidateProfileIds: ['pid_a'] };
    idx.isDeletingBusy = false;
    idx.batchLatencyRunning = false;
    idx.isSwitchingProfile = false;
    idx.activeSwitchExec = null;
    idx.profileBannerText = '';
    idx.profileBannerIsError = false;
    idx.profileSearchQuery = '';
    idx.profileSortMode = 'recent';
    idx.profileAvailableOnly = false;
    idx.profileStore = {
      getProfileCount: () => 2,
      listQuickSwitchProfiles: () => [],
      getExistingDedupHashes: () => [],
      getSelectedProfileId: () => selectedId,
      getSelectedProfileMeta: () => ({ profileId: 'pid_b', name: 'Node-B', protocol: 'vless', maskedServer: '203.0.113.2', serverPort: 443, hasReality: false, lastVerifiedLatencyMs: 90 }),
      listProfiles: () => [
        { profileId: 'pid_a', name: 'Node-A', dedupHash: 'h1', protocol: 'vless', maskedServer: '203.0.113.1', serverPort: 443, hasReality: false, lastVerifiedLatencyMs: 20 },
        { profileId: 'pid_b', name: 'Node-B', dedupHash: 'h2', protocol: 'vless', maskedServer: '203.0.113.2', serverPort: 443, hasReality: false, lastVerifiedLatencyMs: 90 }
      ],
      listSubscriptions: () => [],
      getProfileMeta: (id) => ({ profileId: id, name: id === 'pid_a' ? 'Node-A' : 'Node-B', protocol: 'vless', maskedServer: '203.0.113.2', serverPort: 443, hasReality: false, lastVerifiedLatencyMs: 90 }),
      selectProfile: (id) => { selectedId = id; return true; }
    };
    idx.splitStore = {};
    idx.controller = {};
    idx.probeService = {};
    idx.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    idx.collectDedicatedBindingProfileIds = () => [];
    idx.getRunningSessionPrimaryProfileId = () => '';
    idx.refreshNodeFailoverLists = () => {};
    idx.refreshNodeFailoverView = () => {};
    idx.refreshSubscriptionBackoffState = () => {};
    idx.cancelActiveSmartNodeSelection = () => {};

    // 1. Idle coexistence display: shows Clash group AND notes pre-connect single-node auto-pick is paused!
    idx.refreshProfilesView();
    assert.ok(idx.activeProfileName.includes('PureSelect'), `expected group name in activeProfileName, got: ${idx.activeProfileName}`);
    assert.ok(idx.activeProfileMetaLine.includes('连接前单节点优选已暂停'), `expected coexistence note, got: ${idx.activeProfileMetaLine}`);

    // 2. Manual single-node select pauses instead of silently conflicting with active Clash group!
    await idx.handleSelectProfile('pid_a');
    assert.equal(selectedId, 'pid_b', 'must not silently switch single node while Clash group active');
    assert.equal(idx.profileBannerIsError, true);
    assert.ok(idx.profileBannerText.includes('PureSelect'));

    // 3. Single-node smart-pick pauses cleanly!
    await idx.handleSmartPickFastestNode();
    assert.equal(selectedId, 'pid_b');
    assert.equal(idx.profileBannerIsError, true);
    assert.ok(idx.profileBannerText.includes('PureSelect'));

    // 4. Single-node failover blueprint check refuses with ERR_FAILOVER_CLASH_GROUP_ACTIVE!
    const bpCheck = idx.verifyFailoverPreservedBlueprint('pid_a');
    assert.equal(bpCheck.ok, false);
    assert.equal(bpCheck.errorCode, 'ERR_FAILOVER_CLASH_GROUP_ACTIVE');
  });
});

// ============================================================================
// R2-F: Smart-pick cancellation during slow stop + pinning + blueprint X
// ============================================================================
describe('R2-F (P0): Smart-pick cancellation token survives through switch, cancels on tab-leave/pin, and preserves active blueprint X (never draft Y)', () => {
  async function buildSmartPickHarness() {
    const idxSrc = readEts('pages/Index.ets');
    const idxJs = compileMethodsToClass(idxSrc, 'RealIdxSmartPickHarness', [
      'private miniRunnableGate(',
      'private cancelActiveSmartNodeSelection(',
      'private async handleSmartPickFastestNode(',
      'private cancelActiveFailoverSwitch(',
      'private cancelAnyInFlightSwitch(',
      'private verifyFailoverPreservedBlueprint(',
      'private async cleanupUnfinishedSwitchAttempt(',
      'private async switchProfileWithRollback(',
      'private applyNodeFailoverSave(',
      'private hasActiveClashRoutingGroup(',
      'private getActiveClashRoutingGroupRecord(',
      'private getActiveClashRoutingGroupName('
    ]);
    const pMod = path.join(tmpDir, `r2f_smart_${Date.now()}_${Math.random().toString(16).slice(2)}.mjs`);
    fs.writeFileSync(
      pMod,
      `import { ConnectionState, SplitTunnelMode } from './common/ProbeModels.mjs';
import { ProfileSwitchCoordinator } from './core/ProfileSwitchCoordinator.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
const FAILOVER_MAX_CANDIDATES = 5;
${idxJs}`,
      'utf8'
    );
    return await import(pathToFileURL(pMod).href);
  }

  function wireSmartPickCase(mod, { slowStop = true, verifiedReceipt = true } = {}) {
    const now = Date.now();
    const activeSplitX = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      allowedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_translate'],
      userDirectDomains: [],
      userProxyDomains: ['active-x.example'],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [{ serviceId: 'google_translate', profileId: 'node_x', outboundTag: 'out-svc-x', dnsServerTag: 'dns-svc-x' }],
      valid: true,
      requiresScopeConfirmation: false,
      scopeExpansionConfirmed: true,
      candidateScopeFingerprint: 'fp_active_x',
      summaryText: 'Active X'
    };
    const draftSplitY = {
      ...activeSplitX,
      userProxyDomains: ['draft-y.example'],
      serviceNodeBindings: [{ serviceId: 'google_translate', profileId: 'node_y', outboundTag: 'out-svc-y', dnsServerTag: 'dns-svc-y' }],
      candidateScopeFingerprint: 'fp_draft_y',
      summaryText: 'Draft Y'
    };
    const activeDns = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };

    let selectedId = 'node_a';
    let state = ProbeModels.ConnectionState.CONNECTED;
    let ctrlGen = 10;
    const stopDeferred = deferred();
    const startedSessions = [];

    const idx = new mod.RealIdxSmartPickHarness();
    idx.connState = state;
    idx.isDeletingBusy = false;
    idx.batchLatencyRunning = false;
    idx.isSwitchingProfile = false;
    idx.isBusy = false;
    idx.isStoppingBusy = false;
    idx.smartPickRunning = false;
    idx.smartPickProgressText = '';
    idx.activeSmartPickUiToken = 0;
    idx.activeSwitchExec = null;
    idx.switchExecSeq = 0;
    idx.isPhysicalOnline = true;
    idx.profileBannerText = '';
    idx.profileBannerIsError = false;
    idx.failoverFeedbackText = '';
    idx.failoverFeedbackIsError = false;
    idx.settingsFeedbackText = '';
    idx.settingsFeedbackIsError = false;
    idx.failoverSwitchSyncRev = 0;
    idx.failoverPinSyncRev = 0;
    idx.clashGroupsDoc = { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] };
    idx.failoverSettings = { enabled: false, pinned: false, candidateProfileIds: [] };
    idx.settingsSnap = { mtu: 1320, lowPowerModeEnabled: true, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true, ipv6DualStackEnabled: false };
    idx.appliedSplitSnapshot = { tag: 'active_x' };
    idx.appliedSplitResolution = activeSplitX;
    idx.serviceGroupsDoc = { packVersion: 'v1', groups: [] };
    idx.rulePackManager = { getStatus: () => ({ activeVersion: 'v1' }) };
    idx.lastFailoverBlueprint = verifiedReceipt
      ? {
          receiptVerified: true,
          appliedScopeFingerprint: 'fp_active_x',
          splitResolution: activeSplitX,
          appliedSplitSnapshot: { tag: 'active_x' },
          dnsPolicy: activeDns,
          mtu: 1400,
          acceptIpv6: false,
          rulePackVersion: 'v1',
          serviceGroupsVersion: 'v1',
          dedicatedProfileIds: ['node_x']
        }
      : null;

    idx.smartNodeCoordinator = new SmartSelectorMod.SmartNodeSelectionCoordinator();
    idx.nodeFailoverPolicy = {
      cancelPendingSwitch: () => {},
      updateSettings: () => {}
    };
    idx.probeService = { getSelfBundleName: () => 'com.linkflow.self' };
    idx.splitStore = {
      resolveEffectiveSplitConfig: () => draftSplitY
    };
    idx.profileStore = {
      getProfileCount: () => 2,
      listQuickSwitchProfiles: () => [],
      getExistingDedupHashes: () => [],
      getSelectedProfileId: () => selectedId,
      selectProfile: (id) => { selectedId = id; return true; },
      listProfiles: () => [
        { profileId: 'node_a', name: 'Node A', lastVerifiedLatencyMs: 180, lastVerifiedCheckedAtMs: now - 1000, lastLatencyReachable: true, lastLatencySource: 'tunnel_verified' },
        { profileId: 'node_b', name: 'Node B', lastVerifiedLatencyMs: 32, lastVerifiedCheckedAtMs: now - 1000, lastLatencyReachable: true, lastLatencySource: 'tunnel_verified' }
      ],
      resolveProfileForConnect: (id) => ({
        ok: true,
        profile: { profileId: id, label: id, protocol: 'vless', server: '203.0.113.1', serverPort: 443 },
        errorCode: '',
        errorMessage: ''
      })
    };
    idx.controller = {
      getVerifyEpoch: () => 10,
      isPhysicalNetworkAvailable: () => true,
      bumpConfigRevision: () => {},
      getStateSnapshot: () => ({ state, generation: ctrlGen, errorCode: '', errorMessage: '' }),
      getActiveScopeReceipt: () => ({
        active: verifiedReceipt,
        appliedScopeFingerprint: 'fp_active_x',
        appliedSplitMode: activeSplitX.mode,
        appliedRoutingPolicy: activeSplitX.routingPolicy
      }),
      getActiveSessionDnsPolicy: () => activeDns,
      getActiveSessionMtu: () => 1400,
      stopForControlledSwitch: async () => {
        state = slowStop ? ProbeModels.ConnectionState.DISCONNECTING : ProbeModels.ConnectionState.DISCONNECTED;
        idx.connState = state;
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      awaitSessionSettlement: async () => {
        if (state === ProbeModels.ConnectionState.DISCONNECTING) {
          await stopDeferred.promise;
          state = ProbeModels.ConnectionState.DISCONNECTED;
          idx.connState = state;
        }
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      startFormalClientSession: async (profile, splitRes, dnsPolicy, mtu, _lp, _ar, _bg, extraEntries) => {
        ctrlGen += 1;
        state = ProbeModels.ConnectionState.CONNECTED;
        idx.connState = state;
        startedSessions.push({ profileId: profile.profileId, splitRes, dnsPolicy, mtu, extraEntries });
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      stopSessionIfGenerationMatches: async () => ({ state: ProbeModels.ConnectionState.DISCONNECTED, generation: ctrlGen })
    };
    idx.resolveExtraOutboundsForSplit = (splitRes, primaryId) => {
      const entries = (splitRes.serviceNodeBindings || [])
        .filter((b) => b.profileId !== primaryId)
        .map((b) => ({ profileId: b.profileId, outboundTag: b.outboundTag, dnsServerTag: b.dnsServerTag, profile: { profileId: b.profileId } }));
      return { ok: true, entries, errorCode: '', errorMessage: '' };
    };
    idx.collectDedicatedBindingProfileIds = () => ['node_y']; // Draft has Y!
    idx.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    idx.refreshProfilesView = () => {};
    idx.refreshNodeFailoverLists = () => {};
    idx.refreshNodeFailoverView = () => {};
    idx.syncRuntimeAndRefreshUi = () => {};
    idx.updateQuickSurfaceStatusText = () => {};

    return {
      idx,
      stopDeferred,
      startedSessions,
      getSelectedId: () => selectedId,
      getState: () => state
    };
  }

  for (const event of ['stable', 'epoch', 'offline', 'controller', 'manual', 'superseded']) {
    it('global pick ignores late measurements and selections after ' + event, async () => {
      const mod = await buildSmartPickHarness();
      const { idx, getSelectedId } = wireSmartPickCase(mod, { slowStop: false });
      idx.connState = ProbeModels.ConnectionState.DISCONNECTED;
      let writes = 0;
      let resolutions = 0;
      let postChangeProbes = 0;
      const barrier = deferred();
      const original = idx.profileStore.resolveProfileForConnect;
      idx.profileStore.resolveProfileForConnect = (id) => {
        resolutions++;
        return original(id);
      };
      idx.profileStore.recordTcpLatencyCheckResult = () => { writes++; };
      idx.smartNodeCoordinator = {
        cancel() {},
        async runSmartSelection(req, probe, item) {
          await barrier.promise;
          item('node_b', 32, false, Date.now());
          if (event !== 'stable') {
            // Unavailable in this harness: a stale callback must stop before reading the selected profile.
            try { await probe('node_b', 1); } catch { postChangeProbes++; }
          }
          return { ok: true, alreadyOptimal: false, recommendedProfileId: 'node_b',
            recommendedProfileName: 'Node B', recommendedLatencyMs: 32, endToEndVerified: false,
            preservedDedicatedBindingCount: 0, blockedReasonCode: '' };
        }
      };
      const run = idx.handleSmartPickFastestNode();
      if (event === 'epoch') idx.controller.getVerifyEpoch = () => 11;
      if (event === 'offline') idx.controller.isPhysicalNetworkAvailable = () => false;
      if (event === 'controller') idx.controller = { ...idx.controller };
      if (event === 'manual') idx.profileStore.selectProfile('node_c');
      if (event === 'superseded') idx.activeSmartPickUiToken++;
      barrier.resolve();
      await run;
      assert.deepEqual([writes, getSelectedId(), resolutions, postChangeProbes],
        [event === 'stable' ? 1 : 0, event === 'stable' ? 'node_b' : event === 'manual' ? 'node_c' : 'node_a', 0, 0]);
      if (event !== 'superseded') assert.equal(idx.smartPickRunning, false);
    });
  }

  it('a late connected pick cannot stop the current session after network replacement', async () => {
    const mod = await buildSmartPickHarness();
    const { idx, startedSessions, getSelectedId } = wireSmartPickCase(mod, { slowStop: false });
    const run = idx.handleSmartPickFastestNode();
    idx.controller.getVerifyEpoch = () => 11;
    await run;
    assert.deepEqual([startedSessions.length, getSelectedId(), idx.smartPickRunning], [0, 'node_a', false]);
  });

  it('a live session never attempts a controlled switch on a cached winner while offline', async () => {
    const mod = await buildSmartPickHarness();
    const { idx, startedSessions, getSelectedId } = wireSmartPickCase(mod, { slowStop: false });
    idx.controller.isPhysicalNetworkAvailable = () => false;
    let starts = 0;
    const run = idx.smartNodeCoordinator.runSmartSelection.bind(idx.smartNodeCoordinator);
    idx.smartNodeCoordinator.runSmartSelection = (...args) => { starts++; return run(...args); };
    await idx.handleSmartPickFastestNode();
    assert.deepEqual([starts, startedSessions.length, getSelectedId(), idx.smartPickRunning], [0, 0, 'node_a', false]);
    assert.equal(idx.profileBannerText, idx.getLocalizedBundle().smartPickOffline);
  });

  it('5. Exact repro: leaving Profiles tab or enabling "固定当前节点" while A is STOPPING cancels smart-pick cleanly (0 starts for B, no draft Y, no false banner)', async () => {
    const mod = await buildSmartPickHarness();

    // Case 5a: User leaves Profiles tab AND turns on Pin while A is STOPPING!
    const c1 = wireSmartPickCase(mod, { slowStop: true, verifiedReceipt: true });
    const smartPromise1 = c1.idx.handleSmartPickFastestNode();
    // Wait until A enters STOPPING / DISCONNECTING inside switchProfileWithRollback
    await new Promise((r) => setImmediate(r));
    assert.equal(c1.getState(), ProbeModels.ConnectionState.DISCONNECTING);
    assert.equal(c1.idx.smartPickRunning, true, 'smartPickRunning must stay true while switch is in flight');
    assert.equal(c1.idx.activeSwitchExec.kind, 'smart_pick', 'activeSwitchExec.kind must be smart_pick, NOT manual');
    assert.ok(c1.idx.activeSwitchExec.blueprint, 'smart_pick must carry verified active blueprint X');

    // User leaves Profiles tab and turns on "固定当前节点"
    c1.idx.cancelActiveSmartNodeSelection('left_profiles_tab');
    c1.idx.applyNodeFailoverSave({
      ok: true,
      errorCode: '',
      settings: { enabled: false, pinned: true, candidateProfileIds: [] }
    }, 'pin');
    assert.equal(c1.idx.activeSwitchExec.cancelled, true, 'leaving tab / pinning MUST mark smart_pick switch cancelled=true');

    // Now A finishes disconnecting
    c1.stopDeferred.resolve();
    await smartPromise1;

    assert.equal(c1.startedSessions.length, 0, 'B MUST NOT start after smart-pick was cancelled during slow stop');
    assert.equal(c1.getSelectedId(), 'node_a', 'persisted selection MUST remain A');
    assert.equal(c1.idx.failoverSettings.pinned, true);
    assert.equal(c1.idx.smartPickRunning, false);
    assert.equal(c1.idx.profileBannerText.includes('已保留'), false, 'MUST NOT show false success/dedicated-preserved banner after cancellation');

    // Case 5b: Pure pinning (without leaving tab) while A is STOPPING also cancels cleanly!
    const c2 = wireSmartPickCase(mod, { slowStop: true, verifiedReceipt: true });
    const smartPromise2 = c2.idx.handleSmartPickFastestNode();
    await new Promise((r) => setImmediate(r));
    c2.idx.applyNodeFailoverSave({
      ok: true,
      errorCode: '',
      settings: { enabled: false, pinned: true, candidateProfileIds: [] }
    }, 'pin');
    c2.stopDeferred.resolve();
    await smartPromise2;
    assert.equal(c2.startedSessions.length, 0, 'pinning alone during slow stop MUST cancel B start');
    assert.equal(c2.getSelectedId(), 'node_a');
  });

  it('6. Connected smart-pick without cancellation preserves active dedicated node X & MTU 1400 (NOT draft Y / MTU 1320), and pauses when receipt is unverified', async () => {
    const mod = await buildSmartPickHarness();

    // Case 6a: Verified receipt -> connects B with preserved active X (NOT draft Y!)
    const cOk = wireSmartPickCase(mod, { slowStop: true, verifiedReceipt: true });
    const pOk = cOk.idx.handleSmartPickFastestNode();
    await new Promise((r) => setImmediate(r));
    cOk.stopDeferred.resolve();
    await pOk;
    assert.equal(cOk.startedSessions.length, 1);
    assert.equal(cOk.startedSessions[0].profileId, 'node_b');
    assert.equal(cOk.startedSessions[0].mtu, 1400, 'must preserve running MTU 1400, NOT draft 1320');
    assert.deepEqual(cOk.startedSessions[0].extraEntries.map((e) => e.profileId), ['node_x'], 'must preserve active dedicated node X, NOT draft Y');
    assert.deepEqual(cOk.startedSessions[0].splitRes.userProxyDomains, ['active-x.example']);
    assert.equal(cOk.idx.profileBannerIsError, false);

    // Case 6b: Unverified receipt -> pauses cleanly with 0 starts!
    const cUnv = wireSmartPickCase(mod, { slowStop: false, verifiedReceipt: false });
    await cUnv.idx.handleSmartPickFastestNode();
    assert.equal(cUnv.startedSessions.length, 0);
    assert.equal(cUnv.getSelectedId(), 'node_a');
    assert.equal(cUnv.idx.profileBannerIsError, true);
  });
});

// ============================================================================
// R2-G1: Mid-switch candidate removal restores selection A (active & L4 idle)
// ============================================================================
describe('R2-G1 (P0): Removing candidate B while B is CONNECTING restores selection A (active & L4), preserves manual C, and reports persist failure honestly', () => {
  async function buildFailoverCancelHarness() {
    const idxSrc = readEts('pages/Index.ets');
    const idxJs = compileMethodsToClass(idxSrc, 'RealIdxFailoverCancelHarness', [
      'private isConnectionStateBusyForProfileMutation(',
      'private cancelActiveFailoverSwitch(',
      'private cancelActiveSmartNodeSelection(',
      'private isFailoverSwitchCancelled(',
      'private verifyFailoverPreservedBlueprint(',
      'private async cleanupUnfinishedSwitchAttempt(',
      'private async switchProfileWithRollback(',
      'private async runAutomaticFailover(',
      'private async startFailoverTargetFromIdle(',
      'private applyNodeFailoverSave(',
      'private hasActiveClashRoutingGroup(',
      'private getActiveClashRoutingGroupRecord(',
      'private getActiveClashRoutingGroupName('
    ]);
    const pMod = path.join(tmpDir, `r2g1_fo_${Date.now()}_${Math.random().toString(16).slice(2)}.mjs`);
    fs.writeFileSync(
      pMod,
      `import { ConnectionState, SplitTunnelMode } from './common/ProbeModels.mjs';
import { ProfileSwitchCoordinator } from './core/ProfileSwitchCoordinator.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
const FAILOVER_MAX_CANDIDATES = 5;
${idxJs}`,
      'utf8'
    );
    return await import(pathToFileURL(pMod).href);
  }

  function wireFailoverRun(mod, { initialState, failRestoreSelectA = false } = {}) {
    let selectedId = 'node_a';
    let state = initialState;
    let ctrlGen = 5;
    const connectBDeferred = deferred();
    const startedProfiles = [];
    const stoppedGens = [];
    const feedbacks = [];

    const activeSplit = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      allowedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      serviceNodeBindings: [],
      valid: true,
      requiresScopeConfirmation: false,
      scopeExpansionConfirmed: true,
      candidateScopeFingerprint: 'fp_a',
      summaryText: 'A'
    };
    const activeDns = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };

    const policy = new FailoverMod.NodeFailoverPolicy((id) => ['node_a', 'node_b', 'node_c'].includes(id));
    policy.updateSettings({ enabled: true, pinned: false, candidateProfileIds: ['node_b', 'node_c'] });

    const idx = new mod.RealIdxFailoverCancelHarness();
    idx.connState = state;
    idx.isBusy = false;
    idx.isStoppingBusy = false;
    idx.isSwitchingProfile = false;
    idx.activeSwitchExec = null;
    idx.switchExecSeq = 0;
    idx.clashGroupsDoc = { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] };
    idx.failoverSettings = { enabled: true, pinned: false, candidateProfileIds: ['node_b', 'node_c'] };
    idx.settingsSnap = { mtu: 1400, lowPowerModeEnabled: true, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true, ipv6DualStackEnabled: false };
    idx.appliedSplitSnapshot = { tag: 'a' };
    idx.appliedSplitResolution = activeSplit;
    idx.serviceGroupsDoc = { packVersion: 'v1', groups: [] };
    idx.rulePackManager = { getStatus: () => ({ activeVersion: 'v1' }) };
    idx.lastFailoverBlueprint = {
      receiptVerified: true,
      appliedScopeFingerprint: 'fp_a',
      splitResolution: activeSplit,
      appliedSplitSnapshot: { tag: 'a' },
      dnsPolicy: activeDns,
      mtu: 1400,
      acceptIpv6: false,
      rulePackVersion: 'v1',
      serviceGroupsVersion: 'v1',
      dedicatedProfileIds: []
    };
    idx.nodeFailoverPolicy = policy;
    idx.smartNodeCoordinator = { isRunning: () => false, cancel: () => {} };
    idx.probeService = { getSelfBundleName: () => 'com.linkflow.self' };
    idx.splitStore = {
      captureEditableSnapshot: () => ({ tag: 'a' }),
      resolveEffectiveSplitConfig: () => activeSplit
    };
    idx.profileStore = {
      getProfileCount: () => 2,
      listQuickSwitchProfiles: () => [],
      getExistingDedupHashes: () => [],
      getSelectedProfileId: () => selectedId,
      selectProfile: (id) => {
        if (failRestoreSelectA && id === 'node_a') {
          return false;
        }
        selectedId = id;
        return true;
      },
      resolveProfileForConnect: (id) => ({
        ok: true,
        profile: { profileId: id, label: id, protocol: 'vless', server: '203.0.113.1', serverPort: 443 },
        errorCode: '',
        errorMessage: ''
      })
    };
    idx.controller = {
      bumpConfigRevision: () => {},
      getStateSnapshot: () => ({ state, generation: ctrlGen, errorCode: '', errorMessage: '' }),
      getActiveScopeReceipt: () => ({ active: state === ProbeModels.ConnectionState.CONNECTED, appliedScopeFingerprint: 'fp_a', appliedSplitMode: activeSplit.mode, appliedRoutingPolicy: activeSplit.routingPolicy }),
      getActiveSessionDnsPolicy: () => activeDns,
      getActiveSessionMtu: () => 1400,
      stopForControlledSwitch: async () => {
        state = ProbeModels.ConnectionState.DISCONNECTED;
        idx.connState = state;
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      startFormalClientSession: async (profile) => {
        ctrlGen += 1;
        startedProfiles.push(profile.profileId);
        state = ProbeModels.ConnectionState.CONNECTING;
        idx.connState = state;
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      awaitSessionSettlement: async () => {
        await connectBDeferred.promise;
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      stopSessionIfGenerationMatches: async (gen) => {
        stoppedGens.push(gen);
        if (gen === ctrlGen) {
          state = ProbeModels.ConnectionState.DISCONNECTED;
          idx.connState = state;
        }
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      }
    };
    idx.buildCurrentRulePackContext = () => null;
    idx.resolveExtraOutboundsForSplit = () => ({ ok: true, entries: [], errorCode: '', errorMessage: '' });
    idx.profileNameOf = (id) => id;
    idx.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    idx.setHomeFeedback = (msg, isError) => feedbacks.push({ msg, isError });
    idx.refreshProfilesView = () => {};
    idx.refreshNodeFailoverLists = () => {};
    idx.refreshNodeFailoverView = () => {};
    idx.syncRuntimeAndRefreshUi = () => {};

    return {
      idx,
      policy,
      connectBDeferred,
      startedProfiles,
      stoppedGens,
      feedbacks,
      getSelectedId: () => selectedId,
      setSelectedId: (id) => { selectedId = id; },
      getState: () => state
    };
  }

  it('7. Restores selection A without auto-reconnect on candidate_removed (active & L4 idle), never overwrites manual pick C, and pauses honestly on restore persist failure', async () => {
    const mod = await buildFailoverCancelHarness();

    // 7a. Active connected A -> B enters CONNECTING -> remove B while C remains!
    const rActive = wireFailoverRun(mod, { initialState: ProbeModels.ConnectionState.CONNECTED });
    const pActive = rActive.idx.runAutomaticFailover('node_b', 'E2E_FAILED');
    await new Promise((r) => setImmediate(r));
    assert.equal(rActive.getState(), ProbeModels.ConnectionState.CONNECTING);
    assert.equal(rActive.getSelectedId(), 'node_b');

    // Remove B while C remains in failover candidates -> cancels in-flight B!
    rActive.idx.applyNodeFailoverSave({
      ok: true,
      errorCode: '',
      settings: { enabled: true, pinned: false, candidateProfileIds: ['node_c'] }
    }, 'list');
    rActive.connectBDeferred.resolve();
    await pActive;

    assert.equal(rActive.getState(), ProbeModels.ConnectionState.DISCONNECTED);
    assert.equal(rActive.getSelectedId(), 'node_a', 'active path MUST restore persisted selection A after candidate_removed');
    assert.deepEqual(rActive.startedProfiles, ['node_b'], 'MUST NOT auto-reconnect A after cancel');

    // 7b. L4 idle path (FAILED -> startFailoverTargetFromIdle) -> B enters CONNECTING -> remove B!
    const rIdle = wireFailoverRun(mod, { initialState: ProbeModels.ConnectionState.FAILED });
    const pIdle = rIdle.idx.runAutomaticFailover('node_b', 'L4_TERMINAL');
    await new Promise((r) => setImmediate(r));
    assert.equal(rIdle.getState(), ProbeModels.ConnectionState.CONNECTING);
    assert.equal(rIdle.getSelectedId(), 'node_b');

    rIdle.idx.applyNodeFailoverSave({
      ok: true,
      errorCode: '',
      settings: { enabled: true, pinned: false, candidateProfileIds: ['node_c'] }
    }, 'list');
    rIdle.connectBDeferred.resolve();
    await pIdle;

    assert.equal(rIdle.getState(), ProbeModels.ConnectionState.DISCONNECTED);
    assert.equal(rIdle.getSelectedId(), 'node_a', 'L4 idle path MUST restore persisted selection A after candidate_removed');
    assert.deepEqual(rIdle.startedProfiles, ['node_b'], 'L4 idle cancel MUST NOT auto-reconnect A');

    // 7c. User manually picks C while B is CONNECTING -> cancel MUST NOT overwrite C with A!
    const rPickC = wireFailoverRun(mod, { initialState: ProbeModels.ConnectionState.FAILED });
    const pPickC = rPickC.idx.runAutomaticFailover('node_b', 'L4_TERMINAL');
    await new Promise((r) => setImmediate(r));
    rPickC.setSelectedId('node_c');
    rPickC.idx.cancelActiveFailoverSwitch('manual_select');
    rPickC.connectBDeferred.resolve();
    await pPickC;
    assert.equal(rPickC.getSelectedId(), 'node_c', 'cancel MUST NOT overwrite user manual pick C with A');

    // 7d. Restoring A fails to persist on disk during cancel (L4 idle) -> pauses failover & shows honest error!
    const rFailDisk = wireFailoverRun(mod, { initialState: ProbeModels.ConnectionState.FAILED, failRestoreSelectA: true });
    const pFailDisk = rFailDisk.idx.runAutomaticFailover('node_b', 'L4_TERMINAL');
    await new Promise((r) => setImmediate(r));
    rFailDisk.idx.applyNodeFailoverSave({
      ok: true,
      errorCode: '',
      settings: { enabled: true, pinned: false, candidateProfileIds: ['node_c'] }
    }, 'list');
    rFailDisk.connectBDeferred.resolve();
    await pFailDisk;
    assert.equal(rFailDisk.getSelectedId(), 'node_b', 'actual disk selection stays node_b when restore write failed');
    assert.equal(rFailDisk.policy.getStatus(Date.now()).stateCode, 'PAUSED_NEED_REVIEW', 'failover MUST pause on restore persist failure');
    assert.ok(rFailDisk.feedbacks.some((f) => f.isError && f.msg.includes('node_b')), 'must report honest error with actual current node');
  });
});

// ============================================================================
// R2-G2: Group-only subscription refresh preview, clearing groups & active warn
// ============================================================================
describe('R2-G2 (P0): Subscription refresh detects group-only changes and clearing all groups with active-group removal warning', () => {
  it('8. Surfaces group-only refresh preview (nodes unchanged), warns & stops session when active group is removed, and applies cleanly on confirmation', async () => {
    const storage = new FileStorageMod.InMemoryStorageBackend();
    const vault = new VaultMod.SecureCredentialVault(new VaultMod.InMemoryCredentialVaultBackend());
    const pStore = new ProfileStoreMod.ProfileStore(storage, vault);
    const gStore = new ClashStoreMod.ClashProxyGroupStore(storage);

    const subUrl = 'https://sub-groups.example.test/clash';
    const subYamlV1 = `
proxies:
  - { name: HK-01, type: vless, server: 203.0.113.11, port: 443, uuid: 11111111-1111-4111-8111-111111111111, tls: true, servername: hk1.example.test }
  - { name: US-01, type: vless, server: 203.0.113.12, port: 443, uuid: 22222222-2222-4222-8222-222222222222, tls: true, servername: us1.example.test }
proxy-groups:
  - name: MainRoute
    type: select
    proxies:
      - HK-01
      - US-01
`;
    const subYamlV2GroupOnlyChange = `
proxies:
  - { name: HK-01, type: vless, server: 203.0.113.11, port: 443, uuid: 11111111-1111-4111-8111-111111111111, tls: true, servername: hk1.example.test }
  - { name: US-01, type: vless, server: 203.0.113.12, port: 443, uuid: 22222222-2222-4222-8222-222222222222, tls: true, servername: us1.example.test }
proxy-groups:
  - name: MainRoute
    type: select
    proxies:
      - US-01
  - name: MediaRoute
    type: select
    proxies:
      - HK-01
`;
    const subYamlV3ClearGroups = `
proxies:
  - { name: HK-01, type: vless, server: 203.0.113.11, port: 443, uuid: 11111111-1111-4111-8111-111111111111, tls: true, servername: hk1.example.test }
  - { name: US-01, type: vless, server: 203.0.113.12, port: 443, uuid: 22222222-2222-4222-8222-222222222222, tls: true, servername: us1.example.test }
`;

    // Initial import of V1
    const parseMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileImportParser.mjs')).href);
    const parsedV1 = parseMod.ProfileImportParser.parseImportContent(subYamlV1, 'https_subscription');
    assert.equal(parsedV1.valid, true);
    const commitRes = pStore.commitSubscriptionImport('AirportGrp', subUrl, true, parsedV1.candidates);
    assert.equal(commitRes.ok, true);
    const sourceId = commitRes.sourceId;

    const idxSrc = readEts('pages/Index.ets');
    const idxJs = compileMethodsToClass(idxSrc, 'RealIdxGroupRefreshHarness', [
      'private syncClashGroupsFromYaml(',
      'private computeClashGroupRefreshPreview(',
      'private computeSubProfileIdsSnapshotHash(',
      'private computeSubscriptionDiffSignature(',
      'private collectSubscriptionProfileIds(',
      'private clearPendingSubscriptionRefresh(',
      'private revalidatePendingSubscriptionRefresh(',
      'private async handleRefreshSubscription(',
      'private async handleConfirmSubscriptionRefresh(',
      'private isConnectionStateBusyForProfileMutation('
    ]);
    const pMod = path.join(tmpDir, `r2g2_ref_${Date.now()}.mjs`);
    fs.writeFileSync(
      pMod,
      `import { ConnectionState } from './common/ProbeModels.mjs';
import { ClashProxyGroupManager } from './core/ClashProxyGroupManager.mjs';
import { ProfileImportParser } from './core/ProfileImportParser.mjs';
export const env = { nextFetchBody: '' };
const SubscriptionFetchService = {
  fetchHttpsSubscription: async () => ({ ok: true, bodyText: env.nextFetchBody, errorMessage: '', quotaInfo: undefined })
};
${idxJs}`,
      'utf8'
    );
    const mod = await import(pathToFileURL(pMod).href);
    const autoMod = await import(pathToFileURL(path.join(tmpDir, 'core/SubscriptionAutoRefreshCoordinator.mjs')).href);

    let stopBeforeDeleteCalls = 0;
    const idx = new mod.RealIdxGroupRefreshHarness();
    idx.profileStore = pStore;
    idx.clashGroupStore = gStore;
    idx.splitStore = null;
    idx.probeService = null;
    idx.autoRefreshCoordinator = new autoMod.SubscriptionAutoRefreshCoordinator();
    idx.isFetchingSubscription = false;
    idx.subscriptionPreviewToken = 0;
    idx.pendingRefreshPayload = null;
    idx.pendingRefreshDiff = null;
    idx.pendingRefreshAffectedApps = [];
    idx.pendingRefreshFromAutoCheck = false;
    idx.profileBannerText = '';
    idx.profileBannerIsError = false;
    idx.connState = ProbeModels.ConnectionState.DISCONNECTED;
    idx.clashGroupsDoc = gStore.getSnapshot();
    idx.refreshProfilesView = () => {};
    idx.refreshSplitView = () => {};
    idx.getRunningSessionProtectedProfileIds = () => [];
    idx.ensureSessionStoppedBeforeDelete = async () => {
      stopBeforeDeleteCalls += 1;
      idx.connState = ProbeModels.ConnectionState.DISCONNECTED;
      return true;
    };

    // New candidate summaries must reflect the same optional nested REALITY field as ProfileStore.
    const { ClashProxyGroupManager } = await import(pathToFileURL(path.join(tmpDir, 'core/ClashProxyGroupManager.mjs')).href);
    const analyze = ClashProxyGroupManager.analyzeAndReconcileClashYaml;
    let previewReality;
    try {
      ClashProxyGroupManager.analyzeAndReconcileClashYaml = function (...args) {
        previewReality = args[3].map((p) => p.hasReality);
        return analyze.apply(this, args);
      };
      const previewOnly = parsedV1.candidates.map((c, i) => ({
        ...c, dedupHash: 'new-' + i, profile: { ...c.profile, reality: i === 0 ? {} : undefined }
      }));
      idx.computeClashGroupRefreshPreview(sourceId, 'AirportGrp', subYamlV1, previewOnly);
      assert.deepEqual(previewReality, [true, false]);
    } finally {
      ClashProxyGroupManager.analyzeAndReconcileClashYaml = analyze;
    }

    // Sync initial V1 groups and activate MainRoute
    idx.syncClashGroupsFromYaml(sourceId, 'AirportGrp', subYamlV1);
    const mainGrpId = gStore.getSourceDocument(sourceId).executableGroups[0].groupId;
    assert.equal(gStore.setActiveRoutingGroupDetailed(sourceId, mainGrpId).ok, true);
    idx.clashGroupsDoc = gStore.getSnapshot();

    // 8a. Group-only refresh (nodes IDENTICAL, groups changed!) -> MUST stage preview instead of returning early!
    mod.env.nextFetchBody = subYamlV2GroupOnlyChange;
    await idx.handleRefreshSubscription(sourceId);
    assert.ok(idx.pendingRefreshDiff, 'group-only change MUST open refresh preview instead of saying up-to-date');
    assert.equal(idx.pendingRefreshDiff.addedCount, 0);
    assert.equal(idx.pendingRefreshDiff.updatedCount, 0);
    assert.equal(idx.pendingRefreshDiff.removedCount, 0);
    assert.ok(idx.pendingRefreshDiff.clashGroupDeltaSummary.includes('Clash 策略组变动'));

    // A failed disk write must leave the current selection and retryable preview intact.
    const persistGroups = gStore.persist;
    const originalPreview = idx.pendingRefreshPayload;
    const originalChecked = pStore.getSubscriptionMeta(sourceId).lastAutoRefreshCheckedAtMs;
    gStore.persist = () => false;
    await idx.handleConfirmSubscriptionRefresh();
    assert.equal(idx.profileBannerIsError, true);
    assert.doesNotMatch(idx.profileBannerText, /已同步更新/);
    assert.equal(idx.pendingRefreshPayload, originalPreview);
    assert.equal(gStore.getSourceDocument(sourceId).executableGroups.length, 1);
    assert.equal(gStore.getSnapshot().activeGroupId, mainGrpId);
    assert.equal(pStore.getSubscriptionMeta(sourceId).lastAutoRefreshCheckedAtMs, originalChecked);
    gStore.persist = persistGroups;
    // Confirm group-only refresh again -> applies cleanly!
    await idx.handleConfirmSubscriptionRefresh();
    const docAfterV2 = gStore.getSourceDocument(sourceId);
    assert.equal(docAfterV2.executableGroups.length, 2, 'MediaRoute must be persisted after group-only confirm');
    assert.equal(idx.pendingRefreshDiff, null);

    // 8b. Clear ALL groups while MainRoute is active and session is CONNECTED!
    idx.connState = ProbeModels.ConnectionState.CONNECTED;
    mod.env.nextFetchBody = subYamlV3ClearGroups;
    await idx.handleRefreshSubscription(sourceId);
    assert.ok(idx.pendingRefreshDiff, 'clearing all groups MUST open confirmation preview');
    assert.equal(idx.pendingRefreshDiff.clashGroupsCleared, true);
    assert.equal(idx.pendingRefreshDiff.activeClashGroupRemoved, true);
    assert.equal(idx.profileBannerIsError, true, 'removing active Clash group MUST surface high-visibility warning');

    // The clear branch must also preserve its preview after a failed write.
    gStore.persist = () => false;
    await idx.handleConfirmSubscriptionRefresh();
    assert.equal(idx.profileBannerIsError, true);
    assert.doesNotMatch(idx.profileBannerText, /已同步更新|已切回单节点/);
    assert.ok(idx.pendingRefreshDiff);
    assert.equal(gStore.getSnapshot().activeGroupId, mainGrpId);
    gStore.persist = persistGroups;
    // Confirming stops active session BEFORE clearing groups, then removes stored & active group!
    await idx.handleConfirmSubscriptionRefresh();
    assert.equal(stopBeforeDeleteCalls, 1, 'removing active Clash group while connected MUST stop session first');
    assert.equal(gStore.getSourceDocument(sourceId), null, 'stored groups must be cleared cleanly');
    assert.equal(gStore.getSnapshot().activeGroupId, '', 'active group must be cleared cleanly');
  });
});

// ============================================================================
// R2-C: RulePackManager atomic versioned staging, rollback failure & isolation
// ============================================================================
describe('R2-C (P0): RulePackManager atomic versioned staging, zero mixed-version corruption, crash recovery & running-session path isolation', () => {
  function createFaultyStorage() {
    const map = new Map();
    let failOnKey = '';
    let corruptReadOnKey = '';
    let failNextWrite = false;
    return {
      map,
      setFailOnKey: (k) => { failOnKey = k; },
      setCorruptReadOnKey: (k) => { corruptReadOnKey = k; },
      setFailNextWrite: (v) => { failNextWrite = v; },
      readText: (key) => {
        if (corruptReadOnKey && key === corruptReadOnKey) {
          return '{corrupted_readback';
        }
        return map.has(key) ? map.get(key) : null;
      },
      writeTextAtomic: (key, content) => {
        if (failNextWrite || (failOnKey && key === failOnKey)) {
          return false;
        }
        map.set(key, content);
        return true;
      },
      deleteKey: (key) => map.delete(key)
    };
  }

  it('9. Preserves 100% version consistency across per-file staging failure, readback failure, backup corruption, rollback pointer failure, crash restart, and running-session sing-box paths', () => {
    const storage = createFaultyStorage();
    const packA = makeRuleBundle({
      packVersion: '2026.12.18-r1',
      suffixes: ['cn', 'alpha.cn'],
      fullDomains: ['a.cn'],
      cidrs: ['1.1.1.0/24', '2400:3200::/32']
    });
    const packB = makeRuleBundle({
      packVersion: '2026.12.19-r2',
      suffixes: ['cn', 'beta.cn'],
      fullDomains: ['b.cn'],
      cidrs: ['2.2.2.0/24', '240e::/18']
    });
    const packC = makeRuleBundle({
      packVersion: '2026.12.20-r3',
      suffixes: ['cn', 'gamma.cn'],
      fullDomains: ['c.cn'],
      cidrs: ['3.3.3.0/24', '2408::/20']
    });

    const mgr = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', packA);
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r1');
    const genA = mgr.getActiveSlotGeneration();
    const runningDomPathA = mgr.getActiveCnDomainsPath();
    const runningIpPathA = mgr.getActiveCnIpPath();
    assert.equal(runningDomPathA, `/sandbox/rules/rules_v${genA}_cn_domains.json`);
    assert.equal(runningIpPathA, `/sandbox/rules/rules_v${genA}_cn_ip.json`);

    // 9a. Per-file staging write failures (cn_domains, cn_ip, service_groups, manifest, AND pointer) all keep 100% A!
    for (const suffix of ['cn_domains.json', 'cn_ip.json', 'service_groups.json', 'manifest.json', 'POINTER']) {
      const nextGen = genA + 1;
      storage.setFailOnKey(suffix === 'POINTER' ? 'rules_pack_pointer_v1.json' : `rules_v${nextGen}_${suffix}`);
      const failRes = mgr.applyVerifiedUpdate(packB);
      storage.setFailOnKey('');
      assert.equal(failRes.ok, false, `staging failure on ${suffix} must fail`);
      assert.equal(failRes.errorCode, 'ERR_RULE_WRITE_FAILED');
      assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r1');
      assert.deepEqual(mgr.getCnDomainSuffixes(), ['cn', 'alpha.cn']);
      assert.deepEqual(mgr.getCnIpCidrs(), ['1.1.1.0/24', '2400:3200::/32']);
      // Cold restart MUST also load 100% consistent A!
      const restarted = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', packA);
      assert.equal(restarted.getStatus().activeVersion, '2026.12.18-r1');
      assert.deepEqual(restarted.getCnIpCidrs(), ['1.1.1.0/24', '2400:3200::/32']);
    }

    // 9b. Post-write readback verification failure MUST return ok=false (NEVER fake ok=true via rollback!)
    storage.setCorruptReadOnKey(`rules_v${genA + 1}_cn_ip.json`);
    const badVerify = mgr.applyVerifiedUpdate(packB);
    storage.setCorruptReadOnKey('');
    assert.equal(badVerify.ok, false, 'stage verify failure must NEVER return ok=true');
    assert.equal(badVerify.errorCode, 'ERR_RULE_STAGE_VERIFY_FAILED');
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r1');

    // 9c. A -> B succeeds cleanly, then inject write failure during rollback -> memory AND cold-restarted disk stay 100% B (ZERO mixed A manifest/domains + B IP!)
    const okB = mgr.applyVerifiedUpdate(packB);
    assert.equal(okB.ok, true);
    assert.equal(mgr.getStatus().activeVersion, '2026.12.19-r2');
    assert.equal(mgr.getStatus().backupVersion, '2026.12.18-r1');

    storage.setFailOnKey('rules_pack_pointer_v1.json');
    const failRb = mgr.rollbackToPrevious();
    storage.setFailOnKey('');
    assert.equal(failRb.ok, false);
    assert.equal(failRb.errorCode, 'ERR_RULE_ROLLBACK_WRITE_FAILED');
    assert.equal(mgr.getStatus().activeVersion, '2026.12.19-r2');
    assert.deepEqual(mgr.getCnDomainSuffixes(), ['cn', 'beta.cn']);
    assert.deepEqual(mgr.getCnIpCidrs(), ['2.2.2.0/24', '240e::/18']);
    const afterFailedRbRestart = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', packA);
    assert.equal(afterFailedRbRestart.getStatus().activeVersion, '2026.12.19-r2');
    assert.deepEqual(afterFailedRbRestart.getCnDomainSuffixes(), ['cn', 'beta.cn']);
    assert.deepEqual(afterFailedRbRestart.getCnIpCidrs(), ['2.2.2.0/24', '240e::/18']);

    // 9d. Power-loss crash leaving partial orphan rules_v99_* while pointer still at B -> cold restart loads clean B & cleans orphan!
    const nextOrphan = afterFailedRbRestart.getActiveSlotGeneration() + 1;
    storage.writeTextAtomic(`rules_v${nextOrphan}_cn_domains.json`, '{partial_crash');
    const afterCrash = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', packA);
    assert.equal(afterCrash.getStatus().activeVersion, '2026.12.19-r2');
    assert.equal(storage.readText(`rules_v${nextOrphan}_cn_domains.json`), null, 'orphan partial slot cleaned on restart');

    // 9e. Backup integrity check: if current active slot on disk was tampered before update -> abort cleanly!
    const corruptStorage = createFaultyStorage();
    const corruptMgr = new RulePackMod.RulePackManager(corruptStorage, nodeHasher, '/sandbox/rules', packA);
    const activeG = corruptMgr.getActiveSlotGeneration();
    corruptStorage.map.set(`rules_v${activeG}_cn_ip.json`, '{tampered');
    const backupFailRes = corruptMgr.applyVerifiedUpdate(packB);
    assert.equal(backupFailRes.ok, false);
    assert.equal(backupFailRes.errorCode, 'ERR_RULE_BACKUP_UNVERIFIED');

    // 9f. Running-session isolation: update B -> C while session A's paths were handed out -> rules_v1_* files stay 100% intact on disk!
    const okC = mgr.applyVerifiedUpdate(packC);
    assert.equal(okC.ok, true);
    assert.equal(mgr.getStatus().activeVersion, '2026.12.20-r3');
    assert.notEqual(mgr.getActiveCnDomainsPath(), runningDomPathA, 'new session uses new immutable slot path');
    assert.equal(
      storage.readText(`rules_v${genA}_cn_domains.json`),
      packA.cnDomainsJson,
      'running session A cn_domains file on disk MUST remain immutable and unmixed!'
    );
    assert.equal(
      storage.readText(`rules_v${genA}_cn_ip.json`),
      packA.cnIpJson,
      'running session A cn_ip file on disk MUST remain immutable and unmixed!'
    );

    // Build real sing-box config with mgr's current paths and verify exact slot parity in JSON!
    const prof = makeVlessCandidate('S1', '203.0.113.9', 443, '99999999-9999-4999-8999-999999999999').profile;
    prof.profileId = 'p1';
    const built = ProfileConfigMod.ProfileConfigManager.buildSingBoxConfig(
      prof,
      ProfileConfigMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'], acceptIpv6: false },
      { routingPolicy: 'overseas_proxy', enabledServiceIds: ['openai_chatgpt_web'], userDirectDomains: [], userProxyDomains: [], userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '/sandbox/rules' },
      mgr.getServiceGroups(),
      mgr.getActiveCnDomainsPath(),
      mgr.getActiveCnIpPath()
    );
    assert.equal(built.valid, true);
    const cfg = JSON.parse(built.configJson);
    const rsDom = cfg.route.rule_set.find((r) => r.tag === 'lf-cn-domains');
    const rsIp = cfg.route.rule_set.find((r) => r.tag === 'lf-cn-ip');
    assert.equal(rsDom.path, mgr.getActiveCnDomainsPath());
    assert.equal(rsIp.path, mgr.getActiveCnIpPath());
  });
});

// ============================================================================
// R2-D: ReattachVerificationCoordinator per-generation timer/cleanup isolation
// ============================================================================
describe('R2-D (P0): ReattachVerificationCoordinator isolates per-generation timers, inFlight, and cleanup across late settlements & multiple re-entries', () => {
  it('10. Exact repro: late settlement of old hanging performRecheck NEVER clears new verification deadline timer across screen toggles and multiple re-entries', async () => {
    let nowMs = 10000;
    let nextTimerId = 1;
    const timers = new Map();
    const scheduleFn = (fn, delayMs) => {
      const id = nextTimerId++;
      timers.set(id, { fn, dueAt: nowMs + delayMs });
      return id;
    };
    const clearFn = (id) => {
      timers.delete(id);
    };
    const advanceTo = async (targetMs) => {
      while (true) {
        let nextId = -1;
        let nextDue = Infinity;
        for (const [id, t] of timers.entries()) {
          if (t.dueAt <= targetMs && t.dueAt < nextDue) {
            nextDue = t.dueAt;
            nextId = id;
          }
        }
        if (nextId < 0) {
          nowMs = targetMs;
          break;
        }
        nowMs = nextDue;
        const entry = timers.get(nextId);
        timers.delete(nextId);
        entry.fn();
        await new Promise((r) => setImmediate(r));
      }
    };

    const coord = new ReattachMod.ReattachVerificationCoordinator([1500, 3000, 5000], 12000, () => nowMs, scheduleFn, clearFn);
    let visible = true;
    const timeouts = [];
    const settled = [];
    const hang1 = deferred();
    const hang2 = deferred();
    const hang3 = deferred();
    let callCount = 0;

    const handlers = {
      performRecheck: () => {
        callCount += 1;
        if (callCount === 1) return hang1.promise;
        if (callCount === 2) return hang2.promise;
        return hang3.promise;
      },
      getCurrentCtrlGeneration: () => 1,
      isUiVisible: () => visible,
      onSettled: (r) => settled.push(r),
      onTimeout: (r) => timeouts.push(r)
    };

    // Run #1 starts, tick fires at +1500ms, performRecheck #1 hangs!
    coord.beginVerification(1, 1, 'req_1', handlers);
    assert.equal(timers.size, 1);
    await advanceTo(11500);
    assert.equal(callCount, 1);
    assert.equal(timers.size, 1, 'deadline timer armed for run #1');

    // Screen-off pauses run #1 while hang1 is STILL pending
    visible = false;
    coord.pauseForBackground();
    assert.equal(coord.isPending(), false);
    assert.equal(timers.size, 0, 'zero timers while screen off');

    // Screen-on starts run #2; tick fires at +1500ms, performRecheck #2 hangs!
    visible = true;
    coord.beginVerification(1, 1, 'req_1', handlers);
    await advanceTo(13000);
    assert.equal(callCount, 2);
    assert.equal(timers.size, 1, 'deadline timer armed for run #2');

    // NOW hang1 from OLD run #1 resolves late while run #2 is in-flight!
    hang1.resolve({
      outcome: 'still_pending',
      osVpnCheck: ProbeModels.SystemVpnActiveCheck.UNAVAILABLE,
      hasExtensionResponse: false,
      note: 'late old run 1'
    });
    await new Promise((r) => setImmediate(r));

    // CRITICAL R2-D ASSERTION: run #2's deadline timer MUST STILL BE ARMED (NOT wiped by run #1's finally)!
    assert.equal(coord.isPending(), true);
    assert.equal(timers.size, 1, 'run #2 deadline timer MUST survive run #1 late settlement!');

    // Second screen toggle & re-entry (run #3), then hang2 also settles late!
    visible = false;
    coord.pauseForBackground();
    assert.equal(timers.size, 0);
    visible = true;
    coord.beginVerification(1, 1, 'req_1', handlers);
    await advanceTo(14500);
    assert.equal(callCount, 3);
    assert.equal(timers.size, 1);

    hang2.resolve({
      outcome: 'verified_connected',
      osVpnCheck: ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE,
      hasExtensionResponse: true,
      note: 'late old run 2 MUST be ignored!'
    });
    await new Promise((r) => setImmediate(r));
    assert.equal(settled.length, 0, 'stale run #2 settlement MUST NOT settle run #3');
    assert.equal(timers.size, 1, 'run #3 deadline timer MUST remain intact');

    // Advance past 15s (run #3 maxDurationMs = 12000ms from 13000 -> deadline at 25000ms)
    await advanceTo(28000);
    assert.equal(timeouts.length, 1, 'run #3 MUST time out cleanly at deadline');
    assert.equal(coord.isPending(), false, 'must NOT stay stuck pending=true after 15s');
    assert.equal(timers.size, 0, '0 leaked timers after timeout');

    // Even if hang3 resolves after timeout -> no-op!
    hang3.resolve({ outcome: 'verified_connected', osVpnCheck: ProbeModels.SystemVpnActiveCheck.VPN_STILL_ACTIVE, hasExtensionResponse: true, note: '' });
    await new Promise((r) => setImmediate(r));
    assert.equal(settled.length, 0);
    assert.equal(timers.size, 0);
  });
});

// ============================================================================
// R2-E: Dual-stack IPv6 error classification & shared single-destroy ownership
// ============================================================================
describe('R2-E (P0): Accurate dual-stack IPv6 error classification, shared single-destroy ownership, and bounded destroyClaims memory', () => {
  async function buildExtensionHarness() {
    const extSrc = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const extJs = compileMethodsToClass(extSrc, 'RealExtR2EHarness', [
      'onDestroy(',
      'private async initializeProbeTunnel(',
      'private isConfirmedIpv6UnsupportedError(',
      'private destroyConnectionOnce(',
      'private pruneSettledDestroyClaims(',
      'private async destroyAbandonedConnection(',
      'private async finalizeDestroy(',
      'private explainVpnError(',
      'private buildBaseSnapshot(',
      'private buildDestroyedSnapshot('
    ]);
    const pExt = path.join(tmpDir, `r2e_ext_${Date.now()}_${Math.random().toString(16).slice(2)}.mjs`);
    fs.writeFileSync(
      pExt,
      `import { ConnectionState, ExtensionLifecycleState, SplitTunnelMode, Stage1ProbePhase, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnConfigRules } from './common/VpnConfigRules.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
const LOG_DOMAIN = 0;
const LOG_TAG = 'r2e';
const MAX_SETTLED_DESTROY_CLAIMS = 8;
const VPN_EVENT_CODE_DISCONNECTED = 2;
const VPN_EVENT_CODE_ERROR = 3;
const VPN_EVENT_CODE_RUNNING = 4;
const VPN_EVENT_CODE_CORE_READY = 5;
const hilog = { info: () => {}, warn: () => {} };
export const env = {
  createConnFn: null,
  startCoreFn: () => ({ ok: true, running: true, sessionId: 1, errorCode: '', errorMessage: '' }),
  stopCoreFn: () => ({ ok: true, detail: 'ok', errorCode: '' })
};
const PrivacyConsent = { isCurrent: () => true };
const vpnExtension = { createVpnConnection: () => env.createConnFn() };
const NativeCoreAdapter = {
  startCore: (...a) => env.startCoreFn(...a),
  stopCore: () => env.stopCoreFn()
};
${extJs}
const LinkFlowVpnExtensionAbility = RealExtR2EHarness;`,
      'utf8'
    );
    return await import(pathToFileURL(pExt).href);
  }

  function makeExtInstance(mod, configJson, req) {
    const e = new mod.RealExtR2EHarness();
    e.context = { filesDir: '/mem/f', cacheDir: '/mem/c', extensionAbilityInfo: { bundleName: 'com.linkflow.self' } };
    e.activeGeneration = req.generation;
    e.activeRequestId = req.requestId;
    e.activeRequest = req;
    e.activeSplitMode = req.splitMode;
    e.destroying = false;
    e.rebuildingTunnel = false;
    e.activeRebuildOpId = 0;
    e.coreRunning = false;
    e.coreEnabledForSession = req.enableSingBoxCore === true;
    e.vpnConnection = null;
    e.currentTunFd = -1;
    e.currentTunMtu = req.mtu;
    e.appliedAcceptIpv6 = false;
    e.ipv6CoverageState = 'unknown';
    e.appliedSplitCount = 0;
    e.appliedTrustedApplications = [];
    e.appliedScopeFingerprint = '';
    e.appliedRoutingPolicy = 'overseas_proxy';
    e.appliedScopeSummary = '';
    e.protectStatus = 'ok';
    e.metricsSampleSeq = 0;
    e.activeMemLimitMb = 40;
    e.netCoalescer = { getStats: () => ({ networkEpoch: 1 }) };
    e.recoveryExecutor = null;
    e.destroyClaims = new Map();
    e.diskSnap = null;
    e.snapshots = [];
    e.bridge = {
      loadSingBoxConfig: () => configJson,
      clearRuntimeSingBoxConfig: () => {},
      loadExtensionSnapshot: () => e.diskSnap,
      saveExtensionSnapshot: (s) => {
        e.diskSnap = JSON.parse(JSON.stringify(s));
        e.snapshots.push(e.diskSnap);
      },
      flushPendingEvents: () => {}
    };
    e.saveExtensionSnapshot = (s) => e.bridge.saveExtensionSnapshot(s);
    e.currentRebuildMarker = () => undefined;
    e.buildRecoverySummary = () => undefined;
    e.recordEvent = () => {};
    e.publishStateEvent = () => {};
    e.cancelScreenOffIdleCooldown = () => {};
    e.unregisterPowerAndThermalObservers = () => {};
    e.unregisterCommandWatcher = () => {};
    e.unregisterNetworkObserver = () => {};
    e.reevaluateExtensionPowerPolicy = () => {};
    e.captureAndPersistCoreMetrics = () => {};
    return e;
  }

  function makeDualStackSingBoxJson(mtu = 1400, withIpv6Addr = true) {
    return JSON.stringify({
      inbounds: [{ type: 'tun', tag: 'tun-in', mtu, address: withIpv6Addr ? ['10.88.0.2/24', 'fd88:1088::2/126'] : ['10.88.0.2/24'] }]
    });
  }

  function makeDualStackRequest(gen = 1) {
    return {
      requestId: `req_ds_${gen}`,
      generation: gen,
      createdAtMs: 1000,
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.huawei.hmos.browser'],
      isDefaultRoute: true,
      acceptIpv4: true,
      acceptIpv6: true,
      enableSingBoxCore: true,
      isDryRunOnly: false,
      singBoxConfigPath: '/mem/sb.json',
      routingPolicy: 'overseas_proxy',
      confirmedScopeFingerprint: ''
    };
  }

  it('11. Does NOT misclassify 2200002 (service unavailable), 2203002 (other VPN), or 2203001 (auth denied) as ERR_IPV6_UNSUPPORTED; controller keeps retryability for 2200002', async () => {
    const extMod = await buildExtensionHarness();
    const ctrlSrc = readEts('core/ConnectionController.ets');
    const ctrlJs = compileMethodsToClass(ctrlSrc, 'RealCtrlR2EHarness', ['private reconcileIntoStateMachine(']);
    const pCtrl = path.join(tmpDir, `r2e_ctrl_${Date.now()}.mjs`);
    fs.writeFileSync(
      pCtrl,
      `import { ConnectionState, DesiredVpnAction, ExtensionLifecycleState, Stage1ProbePhase, SystemVpnActiveCheck, TUNNEL_REBUILD_MARKER_TTL_MS, VpnDestroyResult } from './common/ProbeModels.mjs';
import { VpnStateReconciler } from './common/VpnStateReconciler.mjs';
${ctrlJs}`,
      'utf8'
    );
    const ctrlMod = await import(pathToFileURL(pCtrl).href);

    const runCreateRejection = async (errObj) => {
      extMod.env.createConnFn = () => ({
        protectProcessNet: async () => {},
        create: async () => { throw errObj; },
        destroy: async () => {}
      });
      const req = makeDualStackRequest(1);
      const e = makeExtInstance(extMod, makeDualStackSingBoxJson(1400, true), req);
      await e.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, req, 1, 0);
      return e;
    };

    // 11a. 2200002 (service unavailable) -> NOT ERR_IPV6_UNSUPPORTED, controller ALLOWS retry!
    const e2200002 = await runCreateRejection({ code: 2200002, message: 'Cannot connect to VPN system service' });
    assert.notEqual(e2200002.diskSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
    assert.equal(e2200002.diskSnap.ipv6CoverageState, 'unknown');
    assert.equal(e2200002.diskSnap.lastErrorCode, 2200002);

    let retryScheduledFor2200002 = 0;
    const ctrl = new ctrlMod.RealCtrlR2EHarness();
    ctrl.activeCtrlGeneration = 1;
    ctrl.activeRequestId = 'req_ds_1';
    ctrl.desiredAction = ProbeModels.DesiredVpnAction.CONNECT;
    ctrl.stateMachine = new StateMachineMod.ConnectionStateMachine();
    ctrl.stateMachine.beginConnecting('req_ds_1', 'connect', 1000);
    ctrl.clearConnectWatchdog = () => {};
    ctrl.clearPendingRetry = () => {};
    ctrl.scheduleBoundedRetry = () => { retryScheduledFor2200002 += 1; };
    ctrl.cancelBoundedReattachVerification = () => {};
    ctrl.isPhysicalNetworkAvailable = () => true;
    ctrl.isAutoReconnectEnabled = () => true;
    ctrl.hasActiveReconnectContext = () => true;
    ctrl.reconnectPolicy = {
      isUserDesiringConnected: () => true,
      onCoreError: (_code, recoverable) => (recoverable
        ? { action: 'SCHEDULE_RETRY', delayMs: 1000, attempt: 1, reason: 'transient' }
        : { action: 'FAIL_EXHAUSTED', delayMs: -1, attempt: 0, reason: 'non_recoverable' })
    };
    ctrl.activeScopeTracker = { clear: () => {} };
    ctrl.telemetry = { recordDisconnect: () => {} };
    ctrl.connectWatchdog = { cancel: () => {} };
    ctrl.retryScheduler = {
      markErrorProcessed: () => true,
      cancel: () => {}
    };
    ctrl.rebuildGate = {
      isRebuildWindowActive: () => false,
      isErrorAlreadyProcessed: () => false,
      markErrorProcessed: () => true
    };
    ctrl.reconcileIntoStateMachine(
      { phase: ProbeModels.Stage1ProbePhase.ERROR, generation: 1, requestId: 'req_ds_1', lastErrorCode: 2200002, coreErrorCode: e2200002.diskSnap.coreErrorCode || '', lastErrorMessage: e2200002.diskSnap.lastErrorMessage, updatedAtMs: 1010, note: e2200002.diskSnap.note },
      e2200002.diskSnap
    );
    assert.equal(retryScheduledFor2200002, 1, 'transient 2200002 during dual-stack MUST remain retryable in Controller');

    // 11b. 2203002 (another VPN occupied) -> NOT ERR_IPV6_UNSUPPORTED!
    const e2203002 = await runCreateRejection({ code: 2203002, message: 'Another VPN already exists' });
    assert.notEqual(e2203002.diskSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
    assert.equal(e2203002.diskSnap.ipv6CoverageState, 'unknown');
    assert.equal(e2203002.diskSnap.lastErrorCode, 2203002);

    // 11c. 2203001 (auth denied) -> AUTH_DENIED / ACTION_REQUIRED!
    const e2203001 = await runCreateRejection({ code: 2203001, message: 'VPN permission denied' });
    assert.notEqual(e2203001.diskSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
    assert.equal(e2203001.diskSnap.phase, ProbeModels.Stage1ProbePhase.AUTH_DENIED);
    assert.equal(e2203001.diskSnap.connectionStateMirror, ProbeModels.ConnectionState.ACTION_REQUIRED);

    // 11d. Genuine IPv6 unsupport evidence -> ERR_IPV6_UNSUPPORTED + unsupported_by_device!
    const eIpv6 = await runCreateRejection({ code: 2200001, message: 'AF_INET6 ipv6 address family unsupported' });
    assert.equal(eIpv6.diskSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
    assert.equal(eIpv6.diskSnap.ipv6CoverageState, 'unsupported_by_device');
    const eLocalized = await runCreateRejection({ code: 2200001, message: '此设备不支持 IPv6。' });
    assert.equal(eLocalized.diskSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED');
    for (const message of ['Invalid IPv6 prefix length', 'unsupported IPv6 prefix length', 'IPv6: unsupported MTU value', 'invalid address family', 'unsupported protocol']) {
      const malformed = await runCreateRejection({ code: 2200001, message });
      assert.notEqual(malformed.diskSnap.coreErrorCode, 'ERR_IPV6_UNSUPPORTED', message);
      assert.equal(malformed.diskSnap.ipv6CoverageState, 'unknown', message);
    }
  });

  it('12. Shares ONE destroy() promise across failure cleanup + concurrent onDestroy (never stuck in TEARDOWN_STARTED), preserves MTU/IPv6 destroy rejection & gen guard, and bounds destroyClaims memory', async () => {
    const extMod = await buildExtensionHarness();

    // 12a. create() rejects -> cleanup starts deferred destroy() -> onDestroy() arrives mid-destroy -> resolves -> DESTROYED (NOT stuck in TEARDOWN_STARTED!) & destroyCalls===1!
    const dDestroy1 = deferred();
    let destroyCalls1 = 0;
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async () => { throw { code: 2200002, message: 'service busy' }; },
      destroy: async () => {
        destroyCalls1 += 1;
        return await dDestroy1.promise;
      }
    });
    const req1 = makeDualStackRequest(1);
    const e1 = makeExtInstance(extMod, makeDualStackSingBoxJson(1400, true), req1);
    const initP1 = e1.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, req1, 1, 0);
    await new Promise((r) => setImmediate(r));
    assert.equal(destroyCalls1, 1, 'failure cleanup should have started single destroy()');

    // onDestroy fires while destroy() is STILL pending!
    e1.onDestroy();
    assert.equal(e1.diskSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.TEARDOWN_STARTED);
    assert.equal(destroyCalls1, 1, 'onDestroy MUST share in-flight destroy() instead of calling destroy() twice');

    // Resolve the single destroy() -> finalizeDestroy MUST write terminal DESTROYED!
    dDestroy1.resolve();
    await initP1;
    await new Promise((r) => setImmediate(r));
    assert.equal(destroyCalls1, 1);
    assert.equal(e1.diskSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.DESTROYED, 'MUST NOT remain stuck in TEARDOWN_STARTED');
    assert.equal(e1.diskSnap.destroyResult, ProbeModels.VpnDestroyResult.SUCCEEDED);

    // 12b. ERR_MTU_MISMATCH cleanup has deferred destroy() -> onDestroy() arrives -> destroy() REJECTS -> terminal ERROR/FAILED with real code!
    const dDestroy2 = deferred();
    let destroyCalls2 = 0;
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async () => 55,
      destroy: async () => {
        destroyCalls2 += 1;
        return await dDestroy2.promise;
      }
    });
    const req2 = makeDualStackRequest(2);
    // Deliberate MTU mismatch (1400 vs 1280 in sing-box JSON)
    const e2 = makeExtInstance(extMod, makeDualStackSingBoxJson(1280, true), req2);
    const initP2 = e2.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, req2, 2, 0);
    await new Promise((r) => setImmediate(r));
    assert.equal(destroyCalls2, 1);

    e2.onDestroy();
    assert.equal(e2.diskSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.TEARDOWN_STARTED);
    dDestroy2.reject({ code: -9001, message: 'kernel tun close EBUSY' });
    await initP2;
    await new Promise((r) => setImmediate(r));
    assert.equal(destroyCalls2, 1);
    assert.equal(e2.diskSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.ERROR);
    assert.equal(e2.diskSnap.destroyResult, ProbeModels.VpnDestroyResult.FAILED);
    assert.equal(e2.diskSnap.lastErrorCode, -9001);

    // 12c. ERR_MTU_MISMATCH without onDestroy: (i) destroy rejection is preserved (not swallowed), (ii) next-gen rollover while destroy pending does NOT clobber gen 4!
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async () => 66,
      destroy: async () => { throw { code: -9002, message: 'mtu destroy fail' }; }
    });
    const req3 = makeDualStackRequest(3);
    const e3 = makeExtInstance(extMod, makeDualStackSingBoxJson(1280, true), req3);
    await e3.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, req3, 3, 0);
    assert.equal(e3.diskSnap.coreErrorCode, 'ERR_MTU_MISMATCH');
    assert.equal(e3.diskSnap.destroyResult, ProbeModels.VpnDestroyResult.FAILED, 'MTU cleanup must preserve destroy rejection');
    assert.equal(e3.diskSnap.lastErrorCode, -9002);

    const dDestroy4 = deferred();
    extMod.env.createConnFn = () => ({
      protectProcessNet: async () => {},
      create: async () => 77,
      destroy: async () => await dDestroy4.promise
    });
    const req4 = makeDualStackRequest(4);
    const e4 = makeExtInstance(extMod, makeDualStackSingBoxJson(1280, true), req4);
    const initP4 = e4.initializeProbeTunnel({ bundleName: 'com.linkflow.self' }, req4, 4, 0);
    await new Promise((r) => setImmediate(r));
    // Next generation 5 takes over while gen 4's MTU destroy() is still pending!
    e4.activeGeneration = 5;
    e4.diskSnap = { generation: 5, lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE, tunFd: 88 };
    dDestroy4.resolve();
    await initP4;
    assert.equal(e4.diskSnap.generation, 5, 'late gen 4 MTU cleanup callback MUST NOT clobber gen 5 snapshot');
    assert.equal(e4.diskSnap.lifecycleState, ProbeModels.ExtensionLifecycleState.ACTIVE);

    // 12d. destroyClaims map stays O(1) bounded (<= MAX_SETTLED_DESTROY_CLAIMS = 8) across 20 handles!
    for (let i = 0; i < 20; i++) {
      const fakeConn = { destroy: async () => {} };
      const out = await e4.destroyConnectionOnce(fakeConn);
      assert.equal(out.ok, true);
    }
    assert.ok(e4.destroyClaims.size <= 8, `destroyClaims must stay bounded <= 8, got ${e4.destroyClaims.size}`);
  });
});
