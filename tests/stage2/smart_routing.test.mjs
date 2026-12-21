import { after, before, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../..');
const ETS_ROOT = path.join(REPO_ROOT, 'app/entry/src/main/ets');
const RAWFILE_RULES_DIR = path.join(REPO_ROOT, 'app/entry/src/main/resources/rawfile/rules');

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';
const SAMPLE_UUID = '11111111-2222-3333-4444-555555555555';
const SAMPLE_PBK_43 = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE';

let tmpDir = '';
let ProbeModels;
let VpnConfigRulesMod;
let SplitScopeFingerprintMod;
let SmartRoutingRulesMod;
let RulePackManagerMod;
let FileStorageBackendMod;
let SplitTunnelStoreMod;
let ProfileConfigManagerMod;
let ProfileStoreMod;
let SecureCredentialVaultMod;
let ProfileImportParserMod;
let HomeConnectionUiPolicyMod;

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

const nodeSha256Hasher = {
  sha256Hex(contentUtf8) {
    return crypto.createHash('sha256').update(contentUtf8, 'utf8').digest('hex');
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

function makeSampleProfile() {
  return {
    profileId: 'p_smart_test',
    label: '测试授权节点',
    protocol: 'vless',
    server: 'edge.example.invalid',
    serverPort: 443,
    credential: SAMPLE_UUID,
    tlsEnabled: true,
    serverName: 'www.example.com',
    cipherMethod: 'aes-128-gcm',
    alterId: 0,
    reality: {
      publicKey: SAMPLE_PBK_43,
      shortId: 'a1b2c3d4',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    }
  };
}

/**
 * Extracts and executes LinkFlowVpnExtensionAbility.initializeProbeTunnel() in a strict VM sandbox
 * to verify the 3rd independent enforcement layer (VPN Extension bound fingerprint check,
 * 256-entry cap, mutual exclusion, fail-closed ALLOW_LIST, and preserved probe browser-only guard).
 */
function buildExtensionEnforcementHarness() {
  const extSource = fs.readFileSync(path.join(ETS_ROOT, 'vpn/LinkFlowVpnExtensionAbility.ets'), 'utf8');
  const extractMethod = (name) => {
    const start = extSource.search(new RegExp('^  (?:private|public) (?:static )?(?:async )?' + name + '\\(', 'm'));
    const end = extSource.indexOf('\n  }', start);
    assert.ok(start >= 0 && end > start, `Method ${name} not found in LinkFlowVpnExtensionAbility.ets`);
    return extSource.slice(start, end + 4);
  };
  const code = [
    'class ExtHarness {',
    extractMethod('initializeProbeTunnel'),
    extractMethod('buildBaseSnapshot'),
    extractMethod('currentRebuildMarker'),
    extractMethod('saveExtensionSnapshot'),
    '}',
    'ExtHarness'
  ].join('\n');
  const script = new vm.Script(stripTypeScriptTypes(code, { mode: 'transform' }), { filename: 'ext-scope-harness.js' });
  const labels = new Proxy({}, { get: (_t, key) => String(key) });

  return async function runExtensionInit(request, { configJson = '{"inbounds":[{"type":"tun","mtu":1400,"auto_route":false}]}' } = {}) {
    let createCalls = 0;
    let coreStarts = 0;
    let savedSnap = null;
    const events = [];
    const ctx = {
      Date,
      SplitTunnelMode: ProbeModels.SplitTunnelMode,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      ConnectionState: ProbeModels.ConnectionState,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      API26_MAX_SPLIT_APPS: VpnConfigRulesMod.API26_MAX_SPLIT_APPS,
      VpnConfigRules: VpnConfigRulesMod.VpnConfigRules,
      SplitScopeFingerprint: SplitScopeFingerprintMod.SplitScopeFingerprint,
      ProfileConfigManager: { validateMtuAlignment: () => ({ valid: true, errors: [], warnings: [] }) },
      VPN_EVENT_CODE_CORE_READY: 'core_ready',
      VPN_EVENT_CODE_RUNNING: 'running',
      VPN_EVENT_CODE_ERROR: 'error',
      PrivacyConsent: { isCurrent: () => true },
      vpnExtension: {
        createVpnConnection: () => ({
          protectProcessNet: async () => {},
          create: async () => {
            createCalls += 1;
            return 33;
          },
          destroy: async () => {}
        })
      },
      NativeCoreAdapter: {
        startCore: () => {
          coreStarts += 1;
          return { ok: true, running: true, sessionId: 1, errorCode: '', detail: 'ok' };
        },
        getCoreMetrics: () => ({ sessionId: 1, running: true, tunChannelAlive: true, tunRxBytes: 0, tunTxBytes: 0 })
      },
      labels
    };
    const ExtHarness = script.runInNewContext(ctx);
    const ext = new ExtHarness();
    ext.destroying = false;
    ext.activeGeneration = request.generation || 1;
    ext.activeRequestId = request.requestId || 'req_1';
    ext.activeSplitMode = request.splitMode;
    ext.currentTunFd = -1;
    ext.currentTunMtu = request.mtu || 1400;
    ext.appliedSplitCount = 0;
    ext.coreRunning = false;
    ext.coreEnabledForSession = request.enableSingBoxCore === true;
    ext.currentDryRun = request.isDryRunOnly === true;
    ext.activeSingBoxConfigJson = '';
    ext.activeMemLimitMb = 40;
    ext.protectStatus = 'pending';
    ext.lastCoreMetrics = null;
    ext.context = {};
    ext.netCoalescer = { getStats: () => ({ networkEpoch: 1 }) };
    ext.recoveryExecutor = null;
    const stagedRequest = { ...request, singBoxConfigPath: '/mem/singbox_runtime_config_smart.json' };
    ext.bridge = {
      loadSingBoxConfig: path => path === stagedRequest.singBoxConfigPath ? configJson : null,
      clearRuntimeSingBoxConfig: path => assert.equal(path, stagedRequest.singBoxConfigPath),
      saveExtensionSnapshot: (s) => { savedSnap = s; }
    };
    ext.recordEvent = (cat, lvl, code, msg) => events.push({ cat, lvl, code, msg });
    ext.publishStateEvent = () => {};
    ext.reevaluateExtensionPowerPolicy = () => {};
    ext.explainVpnError = (_code, msg) => msg;
    ext.captureAndPersistCoreMetrics = () => {};
    ext.capturePostRecoveryBaseline = () => {};
    ext.buildRecoverySummary = () => undefined;
    ext.destroyAbandonedConnection = async () => {};

    await ext.initializeProbeTunnel({ bundleName: SELF_BUNDLE }, stagedRequest, ext.activeGeneration, 0);
    return { createCalls, coreStarts, savedSnap, events };
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-smart-routing-test-'));
  const modelsPath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  const rulesPath = transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  const fpPath = transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  const smartPath = transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const rulePackPath = transpileRelFile('core/RulePackManager.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitStorePath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const cfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  const vaultPath = transpileRelFile('core/SecureCredentialVault.ets', tmpDir);
  transpileRelFile('core/AirportSubscriptionParser.ets', tmpDir);
  const parserPath = transpileRelFile('core/ProfileImportParser.ets', tmpDir);
  const profileStorePath = transpileRelFile('core/ProfileStore.ets', tmpDir);
  const homePolicyPath = transpileRelFile('core/HomeConnectionUiPolicy.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  VpnConfigRulesMod = await import(pathToFileURL(rulesPath).href);
  SplitScopeFingerprintMod = await import(pathToFileURL(fpPath).href);
  SmartRoutingRulesMod = await import(pathToFileURL(smartPath).href);
  FileStorageBackendMod = await import(pathToFileURL(storagePath).href);
  RulePackManagerMod = await import(pathToFileURL(rulePackPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitStorePath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);
  SecureCredentialVaultMod = await import(pathToFileURL(vaultPath).href);
  ProfileImportParserMod = await import(pathToFileURL(parserPath).href);
  ProfileStoreMod = await import(pathToFileURL(profileStorePath).href);
  HomeConnectionUiPolicyMod = await import(pathToFileURL(homePolicyPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 Confirmation Reuse Fix (Bound Scope Fingerprint across UI, Persistence & Reload)', () => {
  it('blocks reusing 2-app confirmation when adding a 3rd app, persists invalidation across reload, and restores 2-app config on cancel', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore, DEFAULT_CONSERVATIVE_BUNDLE } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new SplitTunnelStore(storage);

    // Step 1: Default 1 browser -> valid without extra confirmation
    const r0 = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(r0.valid, true);
    assert.deepEqual(r0.trustedApplications, [DEFAULT_CONSERVATIVE_BUNDLE]);

    // Step 2: Add 2nd app -> requires confirmation
    assert.equal(store.addManualApp('com.example.app2', '示例应用二', true, SELF_BUNDLE).ok, true);
    const r2Before = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(r2Before.valid, false);
    assert.equal(r2Before.requiresScopeConfirmation, true);
    assert.equal(r2Before.errorCode, 'ERR_SCOPE_CONFIRMATION_REQUIRED');
    assert.ok(r2Before.expansionDiff.addedTrustedApps.includes('com.example.app2'));
    assert.ok(r2Before.expansionDiff.impactLines.length >= 1);

    // Confirm 2-app scope
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const r2Confirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(r2Confirmed.valid, true);
    assert.equal(r2Confirmed.scopeExpansionConfirmed, true);
    assert.ok(r2Confirmed.confirmedScopeFingerprint.startsWith('lfscope2_'));
    assert.equal(r2Confirmed.confirmedScopeFingerprint, r2Confirmed.candidateScopeFingerprint);

    // Step 3 (Codex 2b5c7cb exact failure repro!): Add 3rd app -> MUST NOT reuse confirmation!
    assert.equal(store.addManualApp('com.example.app3', '示例应用三', true, SELF_BUNDLE).ok, true);
    const r3 = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(r3.valid, false);
    assert.equal(r3.requiresScopeConfirmation, true);
    assert.equal(r3.scopeExpansionConfirmed, false);
    assert.notEqual(r3.candidateScopeFingerprint, r3.confirmedScopeFingerprint);
    assert.deepEqual(r3.expansionDiff.addedTrustedApps, ['com.example.app3']);

    // Step 4: Cold reload from persisted storage -> MUST STILL require confirmation (never stays confirmed!)
    const reloaded = new SplitTunnelStore(storage);
    const r3Reloaded = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(r3Reloaded.valid, false);
    assert.equal(r3Reloaded.requiresScopeConfirmation, true);
    assert.deepEqual(r3Reloaded.expansionDiff.addedTrustedApps, ['com.example.app3']);

    // Step 5: Cancel expansion -> MUST cleanly restore prior 2-app confirmed scope!
    reloaded.cancelPendingScopeExpansion();
    const rRestored = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(rRestored.valid, true);
    assert.equal(rRestored.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(
      rRestored.trustedApplications.slice().sort(),
      ['com.example.app2', DEFAULT_CONSERVATIVE_BUNDLE].sort()
    );

    // Step 6: Shrinking back to conservative browser-only clears 2-app baseline so re-adding app2 requires re-confirm!
    assert.equal(reloaded.toggleAppSelection('com.example.app2', SELF_BUNDLE).ok, true);
    assert.equal(reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE).valid, true);
    assert.equal(reloaded.toggleAppSelection('com.example.app2', SELF_BUNDLE).ok, true);
    const rReadded = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(rReadded.valid, false);
    assert.equal(rReadded.requiresScopeConfirmation, true);
  });

  it('requires fresh confirmation when removing an excluded app in BYPASS_LIST, persists across reload, and restores exclusion on cancel', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new SplitTunnelStore(storage);

    store.setMode(SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    store.addManualApp('com.example.bank', '银行客户端', true, SELF_BUNDLE);
    store.addManualApp('com.example.pay', '本地支付', true, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmedBypass = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(confirmedBypass.valid, true);
    assert.ok(confirmedBypass.blockedApplications.includes('com.example.bank'));
    assert.ok(confirmedBypass.blockedApplications.includes('com.example.pay'));
    assert.ok(confirmedBypass.blockedApplications.includes(SELF_BUNDLE));

    // Codex 2b5c7cb exact failure repro: removing one bypassed exclusion EXPANDS VPN scope -> MUST require re-confirm!
    store.toggleAppSelection('com.example.pay', SELF_BUNDLE);
    const afterRemove = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterRemove.valid, false);
    assert.equal(afterRemove.requiresScopeConfirmation, true);
    assert.deepEqual(afterRemove.expansionDiff.removedBlockedApps, ['com.example.pay']);

    // Survives cold reload
    const reloaded = new SplitTunnelStore(storage);
    assert.equal(reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE).valid, false);
    assert.equal(reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE).requiresScopeConfirmation, true);

    // Cancel restores removed exclusion cleanly
    reloaded.cancelPendingScopeExpansion();
    const restored = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(restored.valid, true);
    assert.ok(restored.blockedApplications.includes('com.example.pay'));
    assert.ok(restored.blockedApplications.includes('com.example.bank'));
  });

  it('refuses legacy unbound v1 boolean scopeExpansionConfirmed on upgrade while preserving conservative browser-only users', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore, SPLIT_TUNNEL_STORAGE_KEY, DEFAULT_CONSERVATIVE_BUNDLE } = SplitTunnelStoreMod;

    // Case A: Legacy v1 user on ALL_APPS with unbound boolean -> MUST re-confirm on v2 upgrade
    const expandedStorage = new InMemoryStorageBackend();
    expandedStorage.writeTextAtomic(
      SPLIT_TUNNEL_STORAGE_KEY,
      JSON.stringify({
        schemaVersion: 1,
        mode: SplitTunnelMode.ALL_APPS,
        selectedBundles: [],
        favoriteIds: [],
        presetBundleOverrides: [],
        manualApps: [],
        scopeExpansionConfirmed: true,
        updatedAtMs: 1000
      })
    );
    const upgradedExpanded = new SplitTunnelStore(expandedStorage);
    const resExpanded = upgradedExpanded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resExpanded.valid, false);
    assert.equal(resExpanded.requiresScopeConfirmation, true);

    // Case B: Legacy v1 user on conservative browser-only -> stays untouched & valid!
    const conservativeStorage = new InMemoryStorageBackend();
    conservativeStorage.writeTextAtomic(
      SPLIT_TUNNEL_STORAGE_KEY,
      JSON.stringify({
        schemaVersion: 1,
        mode: SplitTunnelMode.ALLOW_LIST,
        selectedBundles: [DEFAULT_CONSERVATIVE_BUNDLE],
        favoriteIds: ['verified_hmos_browser'],
        presetBundleOverrides: [],
        manualApps: [],
        scopeExpansionConfirmed: false,
        updatedAtMs: 1000
      })
    );
    const upgradedConservative = new SplitTunnelStore(conservativeStorage);
    const resCons = upgradedConservative.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resCons.valid, true);
    assert.deepEqual(resCons.trustedApplications, [DEFAULT_CONSERVATIVE_BUNDLE]);
    assert.equal(resCons.isExpandedBeyondConservativeDefault, false);
  });
});

describe('VPN Extension 3rd-Layer Scope Fingerprint Enforcement & Probe Guard', () => {
  it('rejects stale/reused fingerprint, empty ALLOW_LIST, self-bundle, >256 cap, and preserves probe browser-only guard', async () => {
    const { SplitTunnelMode } = ProbeModels;
    const { SplitScopeFingerprint, CONSERVATIVE_BROWSER_BUNDLE } = SplitScopeFingerprintMod;
    const runExt = buildExtensionEnforcementHarness();

    // Compute valid fingerprint for 2 apps
    const scope2 = SplitScopeFingerprint.canonicalize(
      SplitTunnelMode.ALLOW_LIST,
      [CONSERVATIVE_BROWSER_BUNDLE, 'com.example.app2'],
      [],
      SELF_BUNDLE,
      'overseas_proxy',
      ['openai_chatgpt_web'],
      [],
      []
    );
    const fp2 = SplitScopeFingerprint.computeFingerprint(scope2);

    // 1. Reusing fp2 when sending 3 apps MUST BE REJECTED by VPN Extension (zero VpnConnection.create calls!)
    const reusedAttempt = await runExt({
      requestId: 'client_reuse',
      generation: 1,
      createdAtMs: Date.now(),
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: [CONSERVATIVE_BROWSER_BUNDLE, 'com.example.app2', 'com.example.app3'],
      includeSelfInSplit: false,
      isDefaultRoute: true,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: true,
      isDryRunOnly: false,
      isProbeSession: false,
      scopeExpansionConfirmed: true,
      confirmedScopeFingerprint: fp2,
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['openai_chatgpt_web'],
      userProxyDomains: [],
      userDirectDomains: []
    });
    assert.equal(reusedAttempt.createCalls, 0);
    assert.equal(reusedAttempt.savedSnap.lastErrorCode, 401);
    assert.match(reusedAttempt.savedSnap.lastErrorMessage, /指纹不匹配/);

    // 2. Matching bound fp2 for exact 2 apps SUCCEEDS in VPN Extension
    const validAttempt = await runExt({
      requestId: 'client_valid2',
      generation: 2,
      createdAtMs: Date.now(),
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: [CONSERVATIVE_BROWSER_BUNDLE, 'com.example.app2'],
      includeSelfInSplit: false,
      isDefaultRoute: true,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: true,
      isDryRunOnly: false,
      isProbeSession: false,
      scopeExpansionConfirmed: true,
      confirmedScopeFingerprint: fp2,
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['openai_chatgpt_web'],
      userProxyDomains: [],
      userDirectDomains: []
    });
    assert.equal(validAttempt.createCalls, 1);
    assert.equal(validAttempt.coreStarts, 1);

    // 3. Empty ALLOW_LIST rejected fail-closed
    const emptyAttempt = await runExt({
      requestId: 'client_empty',
      generation: 3,
      createdAtMs: Date.now(),
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: [],
      includeSelfInSplit: false,
      isDefaultRoute: true,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: true,
      isDryRunOnly: false,
      isProbeSession: false,
      scopeExpansionConfirmed: true,
      confirmedScopeFingerprint: fp2
    });
    assert.equal(emptyAttempt.createCalls, 0);
    assert.equal(emptyAttempt.savedSnap.lastErrorCode, 401);

    // 4. Exceeding API 26 256-entry limit rejected
    const tooMany = [];
    for (let i = 0; i < 257; i++) {
      tooMany.push(`com.example.pkg${i}`);
    }
    const capAttempt = await runExt({
      requestId: 'client_cap',
      generation: 4,
      createdAtMs: Date.now(),
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: tooMany,
      includeSelfInSplit: false,
      isDefaultRoute: true,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: true,
      isDryRunOnly: false,
      isProbeSession: false,
      scopeExpansionConfirmed: true,
      confirmedScopeFingerprint: fp2
    });
    assert.equal(capAttempt.createCalls, 0);
    assert.equal(capAttempt.savedSnap.lastErrorCode, 401);

    // 5. Probe session STILL enforces strict browser-only guard even with scopeExpansionConfirmed=true!
    const probeAttempt = await runExt({
      requestId: 'probe_guard',
      generation: 5,
      createdAtMs: Date.now(),
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: [CONSERVATIVE_BROWSER_BUNDLE, 'com.example.app2'],
      includeSelfInSplit: false,
      isDefaultRoute: true,
      acceptIpv4: true,
      acceptIpv6: false,
      enableSingBoxCore: true,
      isDryRunOnly: false,
      isProbeSession: true,
      scopeExpansionConfirmed: true,
      confirmedScopeFingerprint: fp2
    });
    assert.equal(probeAttempt.createCalls, 0);
    assert.equal(probeAttempt.savedSnap.lastErrorCode, 401);
    assert.match(probeAttempt.savedSnap.lastErrorMessage, /探针\/调试模式仅允许系统浏览器/);
  });
});

describe('Zero-ID Fallback Path, Batch Preset Activation & Shared Container Notices', () => {
  it('activates real AI/Google service rules via batch category or one-tap Smart CN Direct without manual bundleName input', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore, DEFAULT_CONSERVATIVE_BUNDLE } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const store = new SplitTunnelStore(storage);

    // Batch-selecting AI Tools now ACTUALLY WORKS (fixes empty PresetCatalog bundleName no-op!)
    const aiRes = store.toggleCategory('ai_tools', true, SELF_BUNDLE);
    assert.equal(aiRes.ok, true);
    assert.ok(aiRes.affectedCount >= 4);
    assert.equal(store.isCategoryEnabled('ai_tools'), true);

    const resolvedAfterAi = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.ok(resolvedAfterAi.enabledServiceIds.includes('openai_chatgpt_web'));
    assert.ok(resolvedAfterAi.enabledServiceIds.includes('google_gemini'));
    // Automatically includes google_account_assets dependency + emits shared-container warning!
    assert.ok(resolvedAfterAi.effectiveServiceIds.includes('google_account_assets'));
    assert.ok(resolvedAfterAi.sharedContainerWarnings.length >= 1);
    // Conservative app scope NOT silently expanded to ALL_APPS!
    assert.equal(resolvedAfterAi.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(resolvedAfterAi.trustedApplications, [DEFAULT_CONSERVATIVE_BUNDLE]);

    // One-tap Smart CN Direct enables OpenAI (3) + ALL 13 Google sub-services while preserving app mode
    const oneTap = store.applyOneTapSmartCnDirect(SELF_BUNDLE);
    assert.equal(oneTap.ok, true);
    assert.equal(store.getRoutingPolicy(), 'overseas_proxy');
    const afterOneTap = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterOneTap.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(afterOneTap.trustedApplications, [DEFAULT_CONSERVATIVE_BUNDLE]);
    assert.equal(afterOneTap.effectiveServiceIds.length, 16);
    assert.equal(afterOneTap.requiresScopeConfirmation, true);

    // Confirm and verify persistence across restart
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const reloaded = new SplitTunnelStore(storage);
    const reloadedRes = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(reloadedRes.valid, true);
    assert.equal(reloadedRes.effectiveServiceIds.length, 16);
    assert.equal(reloaded.isCategoryEnabled('ai_tools'), true);

    // Unenumerable category with no service rules (messaging) honestly explains API 26 boundary
    const msgRes = reloaded.toggleCategory('messaging', true, SELF_BUNDLE);
    assert.equal(msgRes.ok, false);
    assert.match(msgRes.errorMessage, /智能分流/);
  });
});

describe('Smart Routing Engine, Split DNS, IPv4/IPv6 & sing-box v1.14.9 Config Compilation', () => {
  it('enforces exact priority across user exceptions, LAN, OpenAI, all 13 Google services, real CN domains/IPv4/IPv6, and unmatched policies', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const { RulePackManager } = RulePackManagerMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;

    const storage = new InMemoryStorageBackend();
    const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
    const svcDoc = rpm.getServiceGroups();
    const cnFull = rpm.getCnFullDomains();
    const cnSuffixes = rpm.getCnDomainSuffixes();
    const cnCidrs = rpm.getCnIpCidrs();

    const allServiceIds = svcDoc.groups.flatMap((g) => g.services.map((s) => s.id));
    assert.equal(allServiceIds.length, 55);

    const overseasSelection = {
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: allServiceIds,
      userDirectDomains: ['custom-direct.openai.com'],
      userProxyDomains: ['force-proxy.qq.com'],
      enableIpv6Rules: true
    };
    const designatedSelection = {
      routingPolicy: 'designated_only',
      enabledServiceIds: allServiceIds,
      userDirectDomains: ['custom-direct.openai.com'],
      userProxyDomains: ['force-proxy.qq.com'],
      enableIpv6Rules: true
    };

    // 1. User direct exception beats OpenAI service rule
    const rUserDirect = SmartRoutingRules.evaluateTarget('custom-direct.openai.com', overseasSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
    assert.equal(rUserDirect.outbound, 'direct');
    assert.equal(rUserDirect.dnsServer, 'dns-direct');
    assert.equal(rUserDirect.priorityLayer, 'user_direct_exception');

    // 2. User proxy exception beats CN direct domain
    const rUserProxy = SmartRoutingRules.evaluateTarget('force-proxy.qq.com', designatedSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
    assert.equal(rUserProxy.outbound, 'proxy');
    assert.equal(rUserProxy.dnsServer, 'dns-remote');
    assert.equal(rUserProxy.priorityLayer, 'user_proxy_exception');

    // 3. LAN IPv4, IPv6, and .local
    for (const lanTarget of ['192.168.1.1', '10.88.0.1', 'fe80::1', 'fc00::1', '::1', 'printer.local']) {
      const rLan = SmartRoutingRules.evaluateTarget(lanTarget, overseasSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
      assert.equal(rLan.outbound, 'direct', `LAN target ${lanTarget} must be direct`);
      assert.equal(rLan.priorityLayer, 'lan_private');
    }

    // 4. OpenAI & ALL 12 Google Suite services route proxy + dns-remote
    const requiredOverseasHosts = [
      'chatgpt.com',
      'api.openai.com',
      'cdn.oaistatic.com',
      'gemini.google.com',
      'www.google.com',
      'mail.google.com',
      'www.youtube.com',
      'maps.google.com',
      'photos.google.com',
      'drive.google.com',
      'docs.google.com',
      'calendar.google.com',
      'translate.google.com',
      'meet.google.com',
      'accounts.google.com'
    ];
    for (const host of requiredOverseasHosts) {
      const rSvc = SmartRoutingRules.evaluateTarget(host, designatedSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
      assert.equal(rSvc.outbound, 'proxy', `Service host ${host} must route proxy`);
      assert.equal(rSvc.dnsServer, 'dns-remote', `Service host ${host} must use dns-remote`);
      assert.equal(rSvc.priorityLayer, 'designated_service');
    }

    // 5. Real CN domains (incl. domestic DoH) + real CN IPv4 + real CN IPv6 CIDRs -> direct + dns-direct
    for (const cnHost of ['www.qq.com', 'www.taobao.com', 'consumer.huawei.com', 'dns.alidns.com', 'doh.pub']) {
      const rCn = SmartRoutingRules.evaluateTarget(cnHost, overseasSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
      assert.equal(rCn.outbound, 'direct', `CN domain ${cnHost} must route direct`);
      assert.equal(rCn.dnsServer, 'dns-direct');
      assert.equal(rCn.priorityLayer, 'cn_direct_domain');
      assert.match(rCn.caveatZh, /不代表应用国别/);
    }
    for (const cnIp of ['223.5.5.5', '114.114.114.114', '2400:3200::1', '2409:8a00::1']) {
      const rCnIp = SmartRoutingRules.evaluateTarget(cnIp, overseasSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
      assert.equal(rCnIp.outbound, 'direct', `CN IP ${cnIp} must route direct`);
      assert.equal(rCnIp.priorityLayer, 'cn_direct_ip');
    }

    // 6. Unmatched target differs strictly between designated_only (direct) and overseas_proxy (proxy)
    const rUnmatchedDes = SmartRoutingRules.evaluateTarget('unlisted-global-service.org', designatedSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
    assert.equal(rUnmatchedDes.outbound, 'direct');
    assert.equal(rUnmatchedDes.dnsServer, 'dns-direct');
    assert.equal(rUnmatchedDes.priorityLayer, 'fallback_direct');

    const rUnmatchedOv = SmartRoutingRules.evaluateTarget('unlisted-global-service.org', overseasSelection, svcDoc, cnFull, cnSuffixes, cnCidrs);
    assert.equal(rUnmatchedOv.outbound, 'proxy');
    assert.equal(rUnmatchedOv.dnsServer, 'dns-remote');
    assert.equal(rUnmatchedOv.priorityLayer, 'fallback_proxy');
  });

  it('compiles valid sing-box v1.14.9 split DNS + rule_set JSON without IP rule_set in dns.rules or legacy geosite/geoip', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const { RulePackManager } = RulePackManagerMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelMode } = ProbeModels;

    const storage = new InMemoryStorageBackend();
    const rpm = new RulePackManager(storage, nodeSha256Hasher, '/data/storage/el2/base/files/linkflow_client', loadRealRawfileBundle());
    const profile = makeSampleProfile();
    const dnsPolicy = ProfileConfigManager.createDefaultDnsPolicy();
    const tunConfig = {
      tunAddressCidr: '10.88.0.2/24',
      mtu: 1400,
      stack: 'gvisor',
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.huawei.hmos.browser'],
      acceptIpv6: true
    };

    for (const policy of ['overseas_proxy', 'designated_only']) {
      const built = ProfileConfigManager.buildSingBoxConfig(
        profile,
        dnsPolicy,
        tunConfig,
        {
          routingPolicy: policy,
          enabledServiceIds: ['openai_chatgpt_web', 'google_gemini', 'google_youtube'],
          userDirectDomains: ['corp.example.cn'],
          userProxyDomains: ['custom.overseas.example'],
          enableIpv6Rules: true
        },
        rpm.getServiceGroups(),
        rpm.getActiveCnDomainsPath(),
        rpm.getActiveCnIpPath()
      );
      assert.equal(built.valid, true, built.validation.errors.join('; '));
      assert.equal(ProfileConfigManager.validateConfigJson(built.configJson).valid, true);

      const parsed = JSON.parse(built.configJson);
      assert.equal(parsed.route.rules[0].action, 'sniff');
      assert.equal(parsed.route.rules[1].action, 'hijack-dns');
      assert.equal(parsed.inbounds[0].auto_route, false);
      assert.equal(parsed.inbounds[0].address.length, 2);
      assert.equal(parsed.route.final, policy === 'designated_only' ? 'direct' : 'proxy');
      assert.equal(parsed.dns.final, policy === 'designated_only' ? 'dns-direct' : 'dns-remote');

      // Verify no legacy geosite/geoip
      assert.equal(built.configJson.includes('"geosite"'), false);
      assert.equal(built.configJson.includes('"geoip"'), false);

      // Verify dns-direct & dns-bootstrap omit deprecated detour:'direct' and dns-remote detours via proxy
      const dnsByTag = new Map(parsed.dns.servers.map((s) => [s.tag, s]));
      assert.equal(dnsByTag.get('dns-bootstrap').detour, undefined);
      assert.equal(dnsByTag.get('dns-direct').detour, undefined);
      assert.equal(dnsByTag.get('dns-remote').detour, 'proxy');
      assert.equal(dnsByTag.get('dns-remote').domain_resolver, 'dns-bootstrap');

      // Verify sing-box v1.14.9 strict DNS rule invariants:
      // - NEVER reference an IP-only rule_set without match_response===true
      // - In overseas_proxy mode, emit official `evaluate (dns-remote)` -> `match_response:true (lf-cn-ip -> dns-direct)` -> `respond`
      // - In designated_only mode, unmatched domains already go to dns-direct without evaluate/lf-cn-ip
      const dnsRules = parsed.dns.rules || [];
      const dnsRuleSetTags = dnsRules.flatMap((r) => r.rule_set || []);
      assert.equal(dnsRuleSetTags.includes('lf-services-proxy-ip'), false);
      assert.ok(dnsRuleSetTags.includes('lf-services-proxy'));
      assert.ok(dnsRuleSetTags.includes('lf-cn-domains'));

      const unguardedIpDnsRule = dnsRules.find(
        (r) => Array.isArray(r.rule_set) && r.rule_set.some((t) => t.includes('-ip')) && r.match_response !== true
      );
      assert.equal(unguardedIpDnsRule, undefined, 'No IP-only rule_set may appear in dns.rules without match_response=true');

      if (policy === 'overseas_proxy') {
        const evalIdx = dnsRules.findIndex((r) => r.action === 'evaluate' && r.server === 'dns-remote');
        const cnIpRespIdx = dnsRules.findIndex(
          (r) => r.match_response === true && Array.isArray(r.rule_set) && r.rule_set.includes('lf-cn-ip') && r.action === 'route' && r.server === 'dns-direct'
        );
        const respondIdx = dnsRules.findIndex((r) => r.action === 'respond');
        assert.ok(evalIdx >= 0, 'overseas_proxy must emit dns evaluate(dns-remote)');
        assert.ok(cnIpRespIdx > evalIdx, 'match_response lf-cn-ip must follow evaluate');
        assert.ok(respondIdx > cnIpRespIdx, 'action=respond must follow match_response lf-cn-ip');

        // Negative validation checks: reject match_response or respond without preceding evaluate
        const noEvalCfg = JSON.parse(built.configJson);
        noEvalCfg.dns.rules = noEvalCfg.dns.rules.filter((r) => r.action !== 'evaluate');
        assert.equal(ProfileConfigManager.validateConfigJson(JSON.stringify(noEvalCfg)).valid, false);
      } else {
        assert.equal(dnsRuleSetTags.includes('lf-cn-ip'), false);
        assert.equal(dnsRules.some((r) => r.action === 'evaluate' || r.action === 'respond'), false);
      }

      // Verify local rule_sets point to active verified sandbox paths
      const rsByTag = new Map((parsed.route.rule_set || []).map((rs) => [rs.tag, rs]));
      assert.equal(rsByTag.get('lf-cn-domains').type, 'local');
      assert.equal(rsByTag.get('lf-cn-domains').path, rpm.getActiveCnDomainsPath());
      assert.equal(rsByTag.get('lf-cn-ip').type, 'local');
      assert.equal(rsByTag.get('lf-cn-ip').path, rpm.getActiveCnIpPath());
    }
  });

  it('recognizes comprehensive domestic CN websites directly (fixing v2fly include gaps) without overseas spillover', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const { RulePackManager } = RulePackManagerMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;

    const rpm = new RulePackManager(
      new InMemoryStorageBackend(),
      nodeSha256Hasher,
      '/sandbox/rules',
      loadRealRawfileBundle()
    );
    const sel = {
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      enableIpv6Rules: true
    };
    const sg = rpm.getServiceGroups();
    const cnFull = rpm.getCnFullDomains();
    const cnSuf = rpm.getCnDomainSuffixes();
    const cnIp = rpm.getCnIpCidrs();

    const domesticMustDirect = [
      'www.xiaohongshu.com', 'sns-webpic-qc.xhscdn.com', 'www.kuaishou.com', 'www.iqiyi.com',
      'www.youku.com', 'www.mgtv.com', 'www.sohu.com', 'www.ifeng.com', 'blog.csdn.net',
      'www.cnblogs.com', 'www.oschina.net', 'gitee.com', 'www.amap.com', 'www.ctrip.com',
      'www.qunar.com', 'www.ele.me', 'www.didi.com', 'www.xiaojukeji.com', 'www.sf-express.com',
      'www.cainiao.com', 'chat.deepseek.com', 'www.doubao.com', 'kimi.com', 'www.dingtalk.com',
      'www.yuque.com', 'www.mihoyo.com', 'www.miyoushe.com', 'www.taptap.com', 'www.eastmoney.com',
      'xueqiu.com', 'www.futunn.com', 'www.pingan.com', 'www.oppo.com', 'www.vivo.com',
      'www.honor.com', 'www.byd.com', 'www.nio.com', 'www.ximalaya.com', 'www.qidian.com',
      'www.58.com', 'www.lianjia.com', 'www.ke.com', 'www.suning.com', 'www.dewu.com',
      'www.xianyu.com', 'www.goofish.com', 'www.alipan.com', 'www.aliyundrive.com',
      'www.123pan.com', 'cn-hangzhou.aliyuncs.com', 'cos.ap-shanghai.myqcloud.com',
      'www.volcengine.com', 'www.qiniu.com', 'cn.bing.com', 'dl.steam.clngaa.com',
      'appleid.cdn-apple.com', 'www.gov.cn', 'www.12306.cn'
    ];
    for (const host of domesticMustDirect) {
      const ev = SmartRoutingRules.evaluateTarget(host, sel, sg, cnFull, cnSuf, cnIp);
      assert.equal(ev.outbound, 'direct', `Domestic site ${host} must route direct, got ${ev.outbound} (${ev.priorityLayer})`);
      assert.equal(ev.dnsServer, 'dns-direct', `Domestic site ${host} must use dns-direct`);
    }

    const overseasMustProxy = [
      'www.google.com', 'www.gstatic.com', 'www.youtube.com', 'chatgpt.com', 'api.openai.com',
      'www.facebook.com', 'x.com', 'www.instagram.com', 'www.threads.net', 'www.reddit.com',
      'github.com', 'www.linkedin.com', 'www.netflix.com', 'open.spotify.com', 'music.apple.com',
      'en.wikipedia.org', 'www.v2ex.com'
    ];
    for (const host of overseasMustProxy) {
      const ev = SmartRoutingRules.evaluateTarget(host, sel, sg, cnFull, cnSuf, cnIp);
      assert.equal(ev.outbound, 'proxy', `Overseas site ${host} must stay proxy, got ${ev.outbound} (${ev.priorityLayer})`);
      assert.equal(ev.dnsServer, 'dns-remote', `Overseas site ${host} must use dns-remote`);
    }
  });
});

describe('RulePackManager.ets (Offline SHA-256 Verification, Atomic Update, Auto-Upgrade, Rollback & Self-Heal)', () => {
  it('verifies bundled offline rule pack, auto-upgrades stale sandbox packs on HAP update, rejects tampered updates, rolls back, and heals corrupted files', () => {
    const { RulePackManager } = RulePackManagerMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;

    const storage = new InMemoryStorageBackend();
    const baseline = loadRealRawfileBundle();
    const mgr = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', baseline);

    const st1 = mgr.getStatus();
    assert.equal(st1.ready, true);
    assert.equal(st1.verifiedSha256, true);
    assert.equal(st1.activeVersion, '2026.12.18-r3');
    assert.ok(st1.stats.cnIpv4CidrCount >= 4000);
    assert.ok(st1.stats.cnIpv6CidrCount >= 1300);
    assert.ok(st1.stats.cnDomainSuffixCount >= 6000);

    // Build a valid newer custom v4 update with recomputed SHA-256 manifest
    const m2 = JSON.parse(baseline.manifestJson);
    m2.packVersion = '2026.12.19-r4';
    const v2Bundle = {
      manifestJson: JSON.stringify(m2, null, 2),
      cnDomainsJson: baseline.cnDomainsJson,
      cnIpJson: baseline.cnIpJson,
      serviceGroupsJson: baseline.serviceGroupsJson
    };
    const upRes = mgr.applyVerifiedUpdate(v2Bundle);
    assert.equal(upRes.ok, true);
    assert.equal(mgr.getStatus().activeVersion, '2026.12.19-r4');
    assert.equal(mgr.getStatus().hasRollbackBackup, true);
    assert.equal(mgr.getStatus().backupVersion, '2026.12.18-r3');

    // Reloading with older bundled baseline MUST NOT downgrade newer user-imported v2026.12.19-r4!
    const noDowngrade = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', baseline);
    assert.equal(noDowngrade.getStatus().activeVersion, '2026.12.19-r4');

    // Tampered SHA-256 update MUST be rejected atomically without touching active v4
    const tampered = {
      manifestJson: v2Bundle.manifestJson,
      cnDomainsJson: v2Bundle.cnDomainsJson + ' ',
      cnIpJson: v2Bundle.cnIpJson,
      serviceGroupsJson: v2Bundle.serviceGroupsJson
    };
    const badRes = noDowngrade.applyVerifiedUpdate(tampered);
    assert.equal(badRes.ok, false);
    assert.equal(badRes.errorCode, 'ERR_RULE_SHA256_MISMATCH');
    assert.equal(noDowngrade.getStatus().activeVersion, '2026.12.19-r4');

    // Corrupt active file directly on disk -> new RulePackManager auto-recovers from verified backup!
    storage.writeTextAtomic('rules_active_cn_domains.json', '{corrupt json');
    const recovered = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', baseline);
    assert.equal(recovered.getStatus().verifiedSha256, true);
    assert.equal(recovered.getStatus().activeVersion, '2026.12.18-r3');
    assert.match(recovered.getStatus().lastOperationNote, /自动回滚/);

    // Apply v4 again and test manual rollback
    assert.equal(recovered.applyVerifiedUpdate(v2Bundle).ok, true);
    const rb = recovered.rollbackToPrevious();
    assert.equal(rb.ok, true);
    assert.equal(rb.rolledBack, true);
    assert.equal(recovered.getStatus().activeVersion, '2026.12.18-r3');

    // Simulate HAP upgrade over an older sandbox pack (e.g. old v2026.12.18-r2 on disk, new v2026.12.18-r3 bundled in HAP):
    // RulePackManager MUST auto-upgrade active sandbox pack to r3 AND back up r2 for rollback!
    const upgradeStorage = new InMemoryStorageBackend();
    const oldManifest = JSON.parse(baseline.manifestJson);
    oldManifest.packVersion = '2026.12.18-r2';
    const oldBundle = {
      manifestJson: JSON.stringify(oldManifest, null, 2),
      cnDomainsJson: baseline.cnDomainsJson,
      cnIpJson: baseline.cnIpJson,
      serviceGroupsJson: baseline.serviceGroupsJson
    };
    const oldMgr = new RulePackManager(upgradeStorage, nodeSha256Hasher, '/sandbox/rules', oldBundle);
    assert.equal(oldMgr.getStatus().activeVersion, '2026.12.18-r2');

    const upgradedMgr = new RulePackManager(upgradeStorage, nodeSha256Hasher, '/sandbox/rules', baseline);
    assert.equal(upgradedMgr.getStatus().activeVersion, '2026.12.18-r3');
    assert.equal(upgradedMgr.getStatus().verifiedSha256, true);
    assert.equal(upgradedMgr.getStatus().hasRollbackBackup, true);
    assert.equal(upgradedMgr.getStatus().backupVersion, '2026.12.18-r2');
    assert.match(upgradedMgr.getStatus().lastOperationNote, /自动升级/);
  });
});

describe('HomeConnectionUiPolicy.ets (Search Filter Isolation & Active Disconnect Safety)', () => {
  it('keeps hasProfiles true when Profiles search returns 0 matches and NEVER blocks disconnecting an active session', () => {
    const { ConnectionState } = ProbeModels;
    const { HomeConnectionUiPolicy } = HomeConnectionUiPolicyMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { InMemoryCredentialVaultBackend, SecureCredentialVault } = SecureCredentialVaultMod;
    const { ProfileStore } = ProfileStoreMod;

    const storage = new InMemoryStorageBackend();
    const vault = new SecureCredentialVault(new InMemoryCredentialVaultBackend());
    const pStore = new ProfileStore(storage, vault);
    const uri = `vless://${SAMPLE_UUID}@edge.example.invalid:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.example.com&fp=chrome&pbk=${SAMPLE_PBK_43}&sid=a1b2c3d4&type=tcp#${encodeURIComponent('香港节点')}`;
    const preview = pStore.previewImport(uri, 'single_uri');
    assert.equal(pStore.commitCandidates(preview.candidates, 'single_uri').ok, true);

    // Search filter returns 0 items, yet unfiltered getProfileCount() stays 1!
    assert.equal(pStore.listProfiles('__unmatched_query__', 'recent').length, 0);
    assert.equal(pStore.getProfileCount(), 1);

    const idleWithProfiles = HomeConnectionUiPolicy.resolvePrimaryButton(
      ConnectionState.DISCONNECTED,
      pStore.getProfileCount(),
      true,
      false
    );
    assert.equal(idleWithProfiles.hasProfiles, true);
    assert.equal(idleWithProfiles.action, 'connect');

    // Even if totalProfileCount === 0 while a session is active/transitioning, disconnect is NEVER blocked!
    for (const activeState of [
      ConnectionState.CONNECTED,
      ConnectionState.CONNECTING,
      ConnectionState.RETRYING,
      ConnectionState.DISCONNECTING
    ]) {
      const btn = HomeConnectionUiPolicy.resolvePrimaryButton(activeState, 0, true, false);
      assert.equal(btn.isActiveSession, true);
      assert.equal(btn.action, 'disconnect', `State ${activeState} MUST allow disconnect even when profileCount=0`);
    }

    // Disconnected with truly 0 profiles opens add profile
    const trulyEmpty = HomeConnectionUiPolicy.resolvePrimaryButton(ConnectionState.DISCONNECTED, 0, true, false);
    assert.equal(trulyEmpty.hasProfiles, false);
    assert.equal(trulyEmpty.action, 'open_add_profile');
  });
});
