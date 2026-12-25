import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';
const HUAWEI_BROWSER = 'com.huawei.hmos.browser';
const EASYABROAD_BUNDLE = 'com.easy.hmos.abroad';
const DROITONG_BUNDLE = 'com.droi.tong';
const SAMPLE_UUID = '11111111-2222-4333-8444-555555555555';
const SAMPLE_PBK_43 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789_';

let tmpDir = '';
let ProbeModels;
let VpnConfigRulesMod;
let SplitScopeFingerprintMod;
let AppSearchEngineMod;
let CatalogBundleNamesMod;
let ActiveScopeReceiptTrackerMod;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let ProfileConfigManagerMod;
let HomeRuntimePresenterMod;
let SmartRoutingRulesMod;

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

function makeSampleProfile() {
  return {
    profileId: 'p_manual_test',
    label: '测试节点',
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

function makeDefaultDnsPolicy() {
  return {
    bootstrapServerIp: '223.5.5.5',
    remoteDnsServer: '1.1.1.1',
    remoteDnsType: 'https',
    bypassPrivateCidrs: true
  };
}

/**
 * Executes real LinkFlowVpnExtensionAbility.initializeProbeTunnel() in a VM sandbox
 * with real VpnConfigRules, SplitScopeFingerprint, CatalogBundleNames, and explainVpnError
 * to prove end-to-end VpnConfig.trustedApplications dispatch, catalog enforcement,
 * receipt recording, and OS rejection fail-closed behavior.
 */
function buildRealExtensionHarness() {
  const extSource = fs.readFileSync(path.join(ETS_ROOT, 'vpn', 'LinkFlowVpnExtensionAbility.ets'), 'utf8');
  const extractMethod = (name) => {
    const start = extSource.search(new RegExp('^  (?:private|public) (?:static )?(?:async )?' + name + '\\(', 'm'));
    const end = extSource.indexOf('\n  }', start);
    assert.ok(start >= 0 && end > start, `Method ${name} not found in LinkFlowVpnExtensionAbility.ets`);
    return extSource.slice(start, end + 4);
  };
  const code = [
    'class ExtE2EHarness {',
    extractMethod('initializeProbeTunnel'),
    extractMethod('shareNetworkResolvers'),
    extractMethod('captureAndPersistCoreMetrics'),
    extractMethod('buildBaseSnapshot'),
    extractMethod('currentRebuildMarker'),
    extractMethod('explainVpnError'),
    extractMethod('saveExtensionSnapshot'),
    '}',
    'ExtE2EHarness'
  ].join('\n');
  const script = new vm.Script(stripTypeScriptTypes(code, { mode: 'transform' }), { filename: 'ext-manual-e2e.js' });

  return async function runExtension(request, { createError = null, configJson = '{"inbounds":[{"type":"tun","mtu":1400,"auto_route":false}]}' } = {}) {
    let createCalls = 0;
    let coreStarts = 0;
    let capturedVpnConfig = null;
    let savedSnap = null;
    const events = [];

    const ctx = {
      Date,
      Array,
      SplitTunnelMode: ProbeModels.SplitTunnelMode,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      ConnectionState: ProbeModels.ConnectionState,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      API26_MAX_SPLIT_APPS: VpnConfigRulesMod.API26_MAX_SPLIT_APPS,
      VpnConfigRules: VpnConfigRulesMod.VpnConfigRules,
      SplitScopeFingerprint: SplitScopeFingerprintMod.SplitScopeFingerprint,
      CatalogBundleNames: CatalogBundleNamesMod.CatalogBundleNames,
      VPN_EVENT_CODE_CORE_READY: 'core_ready',
      VPN_EVENT_CODE_RUNNING: 'running',
      VPN_EVENT_CODE_ERROR: 'error',
      PrivacyConsent: { isCurrent: () => true },
      vpnExtension: {
        createVpnConnection: () => ({
          protectProcessNet: async () => {},
          create: async (vpnConfig) => {
            createCalls += 1;
            capturedVpnConfig = JSON.parse(JSON.stringify(vpnConfig));
            if (createError !== null) {
              throw createError;
            }
            return 41;
          },
          destroy: async () => {}
        })
      },
      NativeCoreAdapter: {
        getCoreMetrics: () => ({running:true, tunChannelAlive:true, sessionId:99, tunRxBytes:0, tunTxBytes:0}),
        startCore: () => {
          coreStarts += 1;
          return { ok: true, running: true, sessionId: 99, errorCode: '', errorMessage: '', detail: 'ok' };
        },
        stopCore: () => ({ ok: true, running: false, detail: 'stopped', errorCode: '', errorMessage: '' })
      }
    };

    const HarnessClass = script.runInNewContext(ctx);
    const inst = new HarnessClass();
    inst.context = {
      extensionAbilityInfo: { bundleName: SELF_BUNDLE },
      filesDir: '/tmp/lf_test_files',
      cacheDir: '/tmp/lf_test_cache'
    };
    const stagedRequest = { ...request, singBoxConfigPath: '/mem/singbox_runtime_config_manual.json' };
    inst.bridge = {
      loadSingBoxConfig: path => path === stagedRequest.singBoxConfigPath ? configJson : null,
      clearRuntimeSingBoxConfig: path => assert.equal(path, stagedRequest.singBoxConfigPath),
      saveExtensionSnapshot: (s) => {
        savedSnap = JSON.parse(JSON.stringify(s));
        return true;
      }
    };
    inst.activeGeneration = request.generation;
    inst.activeRequestId = request.requestId;
    inst.activeSplitMode = request.splitMode;
    inst.activeMemLimitMb = 40;
    inst.currentTunMtu = request.mtu;
    inst.currentTunFd = -1;
    inst.destroying = false;
    inst.rebuildingTunnel = false;
    inst.activeRebuildOpId = 0;
    inst.coreRunning = false;
    inst.appliedSplitCount = 0;
    inst.appliedTrustedApplications = [];
    inst.appliedScopeFingerprint = '';
    inst.appliedRoutingPolicy = request.routingPolicy || 'overseas_proxy';
    inst.appliedScopeSummary = '';
    inst.protectStatus = 'ok';
    inst.netCoalescer = { getStats: () => ({ networkEpoch: 1 }) };
    inst.recoveryExecutor = null;
    inst.buildRecoverySummary = () => undefined;
    inst.recordEvent = (_cat, _lvl, code, msg) => events.push({ code, msg });
    inst.publishStateEvent = () => {};
    // Exercise the real first metrics read and persistence, including its exact application receipt.
    inst.reevaluateExtensionPowerPolicy = () => false;
    inst.destroyAbandonedConnection = async () => {};

    await inst.initializeProbeTunnel({ bundleName: SELF_BUNDLE }, stagedRequest, request.generation);
    return { createCalls, coreStarts, capturedVpnConfig, savedSnap, events };
  };
}

function buildRequestFromResolution(res, generation = 1) {
  return {
    requestId: `client_manual_${generation}`,
    generation,
    createdAtMs: Date.now(),
    tunAddress: '10.88.0.2',
    prefixLength: 24,
    mtu: 1400,
    dnsAddresses: ['223.5.5.5'],
    splitMode: res.mode,
    splitBundleNames: res.mode === ProbeModels.SplitTunnelMode.BYPASS_LIST
      ? res.blockedApplications.slice()
      : res.trustedApplications.slice(),
    includeSelfInSplit: false,
    isDefaultRoute: true,
    acceptIpv4: true,
    acceptIpv6: false,
    enableSingBoxCore: true,
    isDryRunOnly: false,
    isProbeSession: false,
    scopeExpansionConfirmed: res.scopeExpansionConfirmed,
    confirmedScopeFingerprint: res.confirmedScopeFingerprint,
    routingPolicy: res.routingPolicy,
    enabledServiceIds: res.enabledServiceIds.slice(),
    userProxyDomains: res.userProxyDomains.slice(),
    userDirectDomains: res.userDirectDomains.slice(),
    serviceNodeBindings: (res.rawServiceNodeBindingKeys || []).slice(),
    requestedScopeSummary: res.summaryText,
    enforceCatalogPresetBundlesOnly: res.manualPresetSelectionActive === true
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-manual-e2e-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  const rulesPath = transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  const fpPath = transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  const searchPath = transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  const smartPath = transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const receiptPath = transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const presenterPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const cfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  const homePresenterPath = transpileRelFile('core/HomeRuntimePresenter.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(probePath).href);
  VpnConfigRulesMod = await import(pathToFileURL(rulesPath).href);
  SplitScopeFingerprintMod = await import(pathToFileURL(fpPath).href);
  AppSearchEngineMod = await import(pathToFileURL(searchPath).href);
  CatalogBundleNamesMod = await import(pathToFileURL(transpileRelFile('core/CatalogBundleNames.ets', tmpDir)).href);
  ActiveScopeReceiptTrackerMod = await import(pathToFileURL(receiptPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(presenterPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);
  SmartRoutingRulesMod = await import(pathToFileURL(smartPath).href);
  HomeRuntimePresenterMod = await import(pathToFileURL(homePresenterPath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. End-to-End Manual Host & Multi-Host Selection (出境易 / 卓易通 / Both)', () => {
  test('Only 出境易 (alias 出镜易): exclusive trustedApplications without Huawei Browser, global_proxy config, real VPN create, and 5-state receipt progression', async () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const { ActiveScopeReceiptTracker } = ActiveScopeReceiptTrackerMod;
    const { ConnectionState, SplitTunnelMode } = ProbeModels;

    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage);
    const runExt = buildRealExtensionHarness();

    // Alias search 出镜易 hits 出境易 in the selectable preset picker
    const searchHits = store.getSelectablePresetApps('出镜易');
    assert.ok(searchHits.length >= 1, '出镜易 must find 出境易');
    assert.equal(searchHits[0].stableId, 'cand_132_chujingyi');
    assert.equal(searchHits[0].bundleName, EASYABROAD_BUNDLE);
    assert.equal(searchHits[0].primaryStatusCode, 'preset');
    assert.equal(searchHits[0].primaryStatusLabelZh, '未选择');
    assert.equal(searchHits[0].canManuallySelect, true);

    // Select ONLY 出境易 + 全部走所选节点 (replacing conservative browser default -> NO Huawei Browser attached!)
    const sel = store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF_BUNDLE);
    assert.equal(sel.ok, true);
    assert.equal(sel.requiresConfirmation, true, 'must require explicit user confirmation');

    const unconfirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(unconfirmed.valid, false);
    assert.equal(unconfirmed.requiresScopeConfirmation, true);
    assert.equal(unconfirmed.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(unconfirmed.trustedApplications, [EASYABROAD_BUNDLE], 'MUST NOT auto-attach Huawei Browser');
    assert.equal(unconfirmed.manualPresetSelectionActive, true);

    // Must NEVER mark as device_verified or "检测到"
    const easyCatalog = store.searchCatalogApps('出境易', 'all')[0];
    assert.equal(easyCatalog.effectiveIdentityStatus, 'unverified_candidate', 'manual preset MUST NOT become device_verified');

    const beforeConnectItem = store.getSelectablePresetApps('出境易')[0];
    assert.equal(beforeConnectItem.selected, true);
    assert.equal(beforeConnectItem.primaryStatusCode, 'manual_selected_unverified_install');
    assert.equal(beforeConnectItem.primaryStatusLabelZh, '已选择，连接后生效');
    assert.deepEqual(beforeConnectItem.statusBadges, ['已选择，连接后生效'], 'Must show ONE primary status pill, never stacked badges');
    assert.match(beforeConnectItem.detailNoteZh, /系统暂不支持自动检测安装状态|系统可能查不到/);
    assert.match(beforeConnectItem.detailNoteZh, /容器内部分应用或独立进程可能不走当前分流/);
    assert.equal(beforeConnectItem.statusBadges.includes('已检测到入口'), false);

    // Pre-confirmation preview must disclose final list, replacement, background traffic, child-process/IPv6, LAN direct, reconnect, and zero jargon
    const preview = store.buildManualPresetConfirmationPreview(SELF_BUNDLE, false);
    assert.equal(preview.hasManualPresetSelection, true);
    assert.deepEqual(preview.finalAppNames, ['出境易']);
    assert.deepEqual(preview.finalBundleNames, [EASYABROAD_BUNDLE]);
    assert.equal(preview.willReplacePriorScope, true);
    assert.match(preview.hostBackgroundTrafficNoteZh, /后台请求/);
    assert.match(preview.hostBackgroundTrafficNoteZh, /IPv6/);
    assert.match(preview.lanDirectDisclosureZh, /公网 TCP、UDP、DNS/);
    assert.match(preview.lanDirectDisclosureZh, /局域网/);
    assert.match(preview.lanDirectDisclosureZh, /不会自动改走直连/);
    for (const line of preview.warningLines) {
      assert.equal(SplitPlainLanguagePresenter.findForbiddenJargon(line), '', `Jargon leaked in preview line: ${line}`);
    }

    // Confirm explicitly
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(confirmed.valid, true);
    assert.equal(confirmed.scopeExpansionConfirmed, true);
    assert.deepEqual(confirmed.trustedApplications, [EASYABROAD_BUNDLE]);

    // Build sing-box config for global_proxy on ONLY 出境易
    const built = ProfileConfigManager.buildSingBoxConfig(
      makeSampleProfile(),
      makeDefaultDnsPolicy(),
      {
        tunAddressCidr: '10.88.0.2/24',
        mtu: 1400,
        stack: 'gvisor',
        splitMode: confirmed.mode,
        splitBundleNames: confirmed.trustedApplications
      },
      store.getSmartRoutingSelection(),
      store.getServiceGroupsDocument()
    );
    assert.equal(built.valid, true);
    const sbCfg = JSON.parse(built.configJson);
    assert.equal(sbCfg.route.final, 'proxy', 'global_proxy must send unknown public targets to proxy');
    assert.equal(sbCfg.dns.final, 'dns-remote', 'global_proxy must send public DNS to remote DNS');
    assert.equal(
      sbCfg.route.rules.some((r) => r.ip_is_private === true && r.outbound === 'direct'),
      true,
      'LAN private CIDR direct exception must be preserved'
    );
    assert.equal(
      sbCfg.route.rules.some((r) => Array.isArray(r.rule_set) && (r.rule_set.includes('lf-cn-domains') || r.rule_set.includes('lf-cn-ip'))),
      false,
      'global_proxy must NOT route CN rules direct'
    );

    // Run real VPN Extension pre-flight + VpnConnection.create() + receipt
    const req = buildRequestFromResolution(confirmed, 10);
    const extRes = await runExt(req, { configJson: built.configJson });
    assert.equal(extRes.createCalls, 1);
    assert.equal(extRes.coreStarts, 1);
    assert.deepEqual(extRes.capturedVpnConfig.trustedApplications, [EASYABROAD_BUNDLE]);
    assert.equal(extRes.capturedVpnConfig.blockedApplications, undefined);
    assert.deepEqual(extRes.savedSnap.appliedTrustedApplications, [EASYABROAD_BUNDLE]);

    // Reconcile receipt -> UI shows ONE primary status 「已为出境易开启分流」 + honest detailNoteZh (still NOT device_verified!)
    const tracker = new ActiveScopeReceiptTracker();
    const receipt = tracker.reconcileFromRuntime(
      ConnectionState.CONNECTED,
      10,
      req.requestId,
      extRes.savedSnap,
      { phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE }
    );
    assert.equal(receipt.active, true);
    assert.deepEqual(receipt.appliedTrustedApplications, [EASYABROAD_BUNDLE]);

    const afterApplyItem = store.getSelectablePresetApps('出境易', new Map(), receipt.appliedTrustedApplications, true, true)[0];
    assert.equal(afterApplyItem.appliedInActiveSession, true);
    assert.equal(afterApplyItem.primaryStatusCode, 'applied_after_reconnect');
    assert.equal(afterApplyItem.primaryStatusLabelZh, '已为出境易开启分流');
    assert.deepEqual(afterApplyItem.statusBadges, ['已为出境易开启分流']);
    assert.match(afterApplyItem.detailNoteZh, /实际流量覆盖尚未单独验证/);
    assert.match(afterApplyItem.detailNoteZh, /容器内部分应用或独立进程可能不走当前分流/);
    // Disconnecting immediately withdraws the active label
    const afterDisconnectItem = store.getSelectablePresetApps('出境易', new Map(), [], false, false)[0];
    assert.equal(afterDisconnectItem.primaryStatusLabelZh, '已选择，连接后生效');
    assert.equal(afterDisconnectItem.appliedInActiveSession, false);
  });

  test('Only 卓易通 (com.droi.tong) with smart-by-service (overseas_proxy): exclusive trustedApplications without Huawei Browser', async () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    const runExt = buildRealExtensionHarness();

    const sel = store.selectContainerHostPreset('droitong', true, 'overseas_proxy', true, SELF_BUNDLE);
    assert.equal(sel.ok, true);
    assert.equal(sel.requiresConfirmation, true);

    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(confirmed.valid, true);
    assert.equal(confirmed.routingPolicy, 'overseas_proxy');
    assert.deepEqual(confirmed.trustedApplications, [DROITONG_BUNDLE]);

    const built = ProfileConfigManager.buildSingBoxConfig(
      makeSampleProfile(),
      makeDefaultDnsPolicy(),
      {
        tunAddressCidr: '10.88.0.2/24',
        mtu: 1400,
        stack: 'gvisor',
        splitMode: confirmed.mode,
        splitBundleNames: confirmed.trustedApplications
      },
      store.getSmartRoutingSelection(),
      store.getServiceGroupsDocument()
    );
    assert.equal(built.valid, true);
    const sbCfg = JSON.parse(built.configJson);
    assert.equal(sbCfg.route.final, 'proxy');
    assert.equal(
      sbCfg.route.rules.some((r) => Array.isArray(r.rule_set) && r.rule_set.includes('lf-cn-domains') && r.outbound === 'direct'),
      true,
      'overseas_proxy smart mode keeps CN direct rules'
    );

    const extRes = await runExt(buildRequestFromResolution(confirmed, 11), { configJson: built.configJson });
    assert.equal(extRes.createCalls, 1);
    assert.deepEqual(extRes.capturedVpnConfig.trustedApplications, [DROITONG_BUNDLE]);
    assert.deepEqual(extRes.savedSnap.appliedTrustedApplications, [DROITONG_BUNDLE]);
  });

  test('Both 出境易 + 卓易通 checked together: exact pair in trustedApplications + unified multi-app policy disclosure', async () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const store = new SplitTunnelStore(new MemoryStorage());
    const runExt = buildRealExtensionHarness();

    assert.equal(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF_BUNDLE).ok, true);
    assert.equal(store.selectContainerHostPreset('droitong', true, null, false, SELF_BUNDLE).ok, true);
    assert.equal(store.isContainerHostChecked('easyabroad'), true);
    assert.equal(store.isContainerHostChecked('droitong'), true);

    const preview = store.buildManualPresetConfirmationPreview(SELF_BUNDLE, true);
    assert.equal(preview.finalBundleNames.length, 2);
    assert.ok(preview.finalBundleNames.includes(EASYABROAD_BUNDLE));
    assert.ok(preview.finalBundleNames.includes(DROITONG_BUNDLE));
    assert.equal(preview.finalBundleNames.includes(HUAWEI_BROWSER), false, 'must NOT auto-attach Huawei Browser');
    assert.match(preview.unifiedMultiAppNoticeZh, /同时勾选了 2 个应用/);
    assert.match(preview.unifiedMultiAppNoticeZh, /统一适用于全部已勾选项/);

    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const confirmed = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(confirmed.valid, true);
    assert.deepEqual(confirmed.trustedApplications.slice().sort(), [DROITONG_BUNDLE, EASYABROAD_BUNDLE]);

    const extRes = await runExt(buildRequestFromResolution(confirmed, 12));
    assert.equal(extRes.createCalls, 1);
    assert.deepEqual(extRes.capturedVpnConfig.trustedApplications.slice().sort(), [DROITONG_BUNDLE, EASYABROAD_BUNDLE]);
  });
});

describe('2. All 157 Presets Selectable Regardless of Probe Status, Exact Case, Persistence & Auto-Refresh Safety', () => {
  test('All 157 preset apps are searchable & manually selectable under no_probe/not_found/query_failed, preserve mixed case, dedupe, and survive cold restart', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage);

    const probeMap = new Map([
      ['cand_116_yuanshen', 'no_probe'],
      ['cand_087_tielu12306', 'not_found'],
      ['hmos_com_happyelements_ohosanimal', 'query_failed'],
      ['cand_001_qq', 'entry_reachable']
    ]);

    const all157 = store.getSelectablePresetApps('', probeMap);
    assert.equal(all157.length, 157, 'must expose all 157 HarmonyOS preset apps in one picker');
    assert.equal(all157.every((item) => item.canManuallySelect === true), true, 'every preset app must be manually selectable regardless of probe status');

    // Verify entry_reachable vs preset badges before manual selection
    const qqItem = all157.find((x) => x.stableId === 'cand_001_qq');
    assert.equal(qqItem.primaryStatusCode, 'entry_reachable');
    assert.equal(qqItem.primaryStatusLabelZh, '已检测到入口');

    const ysItem = all157.find((x) => x.stableId === 'cand_116_yuanshen');
    assert.equal(ysItem.bundleName, 'com.miHoYo.Yuanshen');
    assert.equal(ysItem.entryStatus, 'no_probe');
    assert.equal(ysItem.primaryStatusCode, 'preset');

    // Manually select mixed-case & unprobed/not_found/query_failed apps (plus duplicate toggle check)
    assert.equal(store.toggleManualPresetApp('cand_116_yuanshen', true, true, SELF_BUNDLE).ok, true);
    assert.equal(store.toggleManualPresetApp('cand_116_yuanshen', true, false, SELF_BUNDLE).ok, true); // duplicate
    assert.equal(store.toggleManualPresetApp('cand_087_tielu12306', true, false, SELF_BUNDLE).ok, true);
    assert.equal(store.toggleManualPresetApp('hmos_com_happyelements_ohosanimal', true, false, SELF_BUNDLE).ok, true);

    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const beforeReload = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(beforeReload.valid, true);
    assert.deepEqual(beforeReload.trustedApplications, [
      'com.miHoYo.Yuanshen',
      'com.chinarailway.ticketingHM',
      'com.happyelements.OhosAnimal'
    ]);

    // Cold restart with fresh SplitTunnelStore instance reading same persisted storage
    const reopened = new SplitTunnelStore(storage);
    const afterReload = reopened.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterReload.valid, true, 'confirmed manual preset selection must persist across restart');
    assert.equal(afterReload.scopeExpansionConfirmed, true);
    assert.equal(afterReload.manualPresetSelectionActive, true);
    assert.deepEqual(afterReload.trustedApplications, [
      'com.miHoYo.Yuanshen',
      'com.chinarailway.ticketingHM',
      'com.happyelements.OhosAnimal'
    ]);
    assert.equal(reopened.hasPreManualPresetSnapshot(), true, 'one-click revert snapshot must survive restart');
  });

  test('Auto-discovery refresh (mergeDetectedNativeIdentities) NEVER wipes manual selections or silently expands scope', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage);

    assert.equal(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF_BUNDLE).ok, true);
    assert.equal(store.toggleManualPresetApp('cand_116_yuanshen', true, false, SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const before = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Simulate cold-start / foreground / manual refresh detecting QQ & WeChat
    store.mergeDetectedNativeIdentities(
      [
        {
          stableId: 'cand_001_qq',
          bundleName: 'com.tencent.mqq',
          sourceZh: '本机公开入口检测',
          verifiedDate: '',
          platformVersion: ''
        },
        {
          stableId: 'cand_002_weixin',
          bundleName: 'com.tencent.wechat',
          sourceZh: '本机公开入口检测',
          verifiedDate: '',
          platformVersion: ''
        }
      ],
      SELF_BUNDLE
    );

    const after = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(after.trustedApplications, before.trustedApplications, 'auto-refresh MUST NOT overwrite or widen manual selections');
    assert.equal(after.candidateScopeFingerprint, before.candidateScopeFingerprint);
    assert.equal(after.valid, true);
  });
});

describe('3. Security Rejections, Empty List Fail-Closed, OS Rejection (No ALL_APPS Fallback) & Lossless Revert', () => {
  test('Rejects website-only apps without preset bundle, unknown bundles, marketAppId, wrong case, self bundle, empty list, and OS 2200001 rejection without ALL_APPS fallback', async () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitScopeFingerprint } = SplitScopeFingerprintMod;
    const { SplitTunnelMode, ExtensionLifecycleState } = ProbeModels;

    const store = new SplitTunnelStore(new MemoryStorage());
    const runExt = buildRealExtensionHarness();

    // 1. Website-only overseas app without presetBundleName MUST be rejected (no fabricated or Android ID!)
    const waRes = store.toggleManualPresetApp('cand_007_whatsapp', true, false, SELF_BUNDLE);
    assert.equal(waRes.ok, false);
    assert.match(waRes.errorMessage, /仅支持网站分流/);
    assert.match(waRes.errorMessage, /不会编造/);

    // 2. Unknown stableId rejected
    const unkRes = store.toggleManualPresetApp('nonexistent_app_id', true, false, SELF_BUNDLE);
    assert.equal(unkRes.ok, false);

    // 3. Self bundle rejected even if selfBundleName matches a preset bundle
    const selfRes = store.toggleManualPresetApp('cand_132_chujingyi', true, false, EASYABROAD_BUNDLE);
    assert.equal(selfRes.ok, false);
    assert.match(selfRes.errorMessage, /LinkFlow 自身/);

    // 4. Unchecking the ONLY selected app -> empty ALLOW_LIST MUST be rejected fail-closed (NEVER turns ALL_APPS!)
    assert.equal(store.selectContainerHostPreset('easyabroad', true, 'overseas_proxy', true, SELF_BUNDLE).ok, true);
    const uncheckLast = store.toggleManualPresetApp('cand_132_chujingyi', false, false, SELF_BUNDLE);
    assert.equal(uncheckLast.ok, true);
    const emptyRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(emptyRes.valid, false);
    assert.equal(emptyRes.mode, SplitTunnelMode.ALLOW_LIST, 'must NEVER switch to ALL_APPS when allow-list becomes empty');
    assert.equal(emptyRes.errorCode, 'ERR_SPLIT_ALLOW_LIST_EMPTY');

    const emptyExt = await runExt({
      requestId: 'client_empty_manual',
      generation: 20,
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
      confirmedScopeFingerprint: 'lfscope2_dummy',
      enforceCatalogPresetBundlesOnly: true
    });
    assert.equal(emptyExt.createCalls, 0);
    assert.equal(emptyExt.savedSnap.lastErrorCode, 401);

    // 5. Layer-3 VPN Extension rejects unknown injected bundle, marketAppId, and case-tampered bundle
    for (const badBundle of ['com.evil.injected', 'C5765880207855657821', 'com.mihoyo.yuanshen']) {
      const badScope = SplitScopeFingerprint.canonicalize(
        SplitTunnelMode.ALLOW_LIST,
        [badBundle],
        [],
        SELF_BUNDLE,
        'global_proxy',
        [],
        [],
        []
      );
      const badFp = SplitScopeFingerprint.computeFingerprint(badScope);
      const badExt = await runExt({
        requestId: `client_bad_${badBundle}`,
        generation: 21,
        createdAtMs: Date.now(),
        tunAddress: '10.88.0.2',
        prefixLength: 24,
        mtu: 1400,
        dnsAddresses: ['223.5.5.5'],
        splitMode: SplitTunnelMode.ALLOW_LIST,
        splitBundleNames: [badBundle],
        includeSelfInSplit: false,
        isDefaultRoute: true,
        acceptIpv4: true,
        acceptIpv6: false,
        enableSingBoxCore: true,
        isDryRunOnly: false,
        isProbeSession: false,
        scopeExpansionConfirmed: true,
        confirmedScopeFingerprint: badFp,
        routingPolicy: 'global_proxy',
        enforceCatalogPresetBundlesOnly: true
      });
      assert.equal(badExt.createCalls, 0, `Extension MUST reject ${badBundle} before VpnConnection.create()`);
      assert.equal(badExt.savedSnap.lastErrorCode, 401);
    }

    // 6. OS rejects uninstalled manually selected preset (2200001) -> honest error, ZERO fallback to ALL_APPS!
    assert.equal(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const validEasy = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const osReject = await runExt(buildRequestFromResolution(validEasy, 22), {
      createError: { code: 2200001, message: 'Invalid parameter value' }
    });
    assert.equal(osReject.createCalls, 1, 'MUST NOT silently retry VpnConnection.create with ALL_APPS');
    assert.equal(osReject.coreStarts, 0);
    assert.equal(osReject.savedSnap.lifecycleState, ExtensionLifecycleState.ERROR);
    assert.equal(osReject.savedSnap.lastErrorCode, 2200001);
    assert.deepEqual(osReject.savedSnap.appliedTrustedApplications, []);
    assert.match(osReject.savedSnap.lastErrorMessage, /可能未在本机安装/);
    assert.match(osReject.savedSnap.lastErrorMessage, /未自动退回全设备代理/);
  });

  test('Cancel and one-click lossless revert restore prior nodes, dedicated per-app nodes, rules, domains, and prior selected apps completely', () => {
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage);

    // Rich prior user state: Browser + QQ, manual domain, enabled service, dedicated node for Google Photos -> Singapore
    const photosCand = store.searchCatalogApps('Google 相册', 'all').find((r) => r.candidate.linkedServiceIds.includes('google_photos'));
    assert.ok(photosCand, 'Google Photos candidate must exist in catalog');
    const photosStableId = photosCand.candidate.stableId;
    assert.equal(store.enableReferenceIdentity('cand_001_qq', SELF_BUNDLE), '');
    assert.equal(store.addNativeAppToSmartScope('cand_001_qq', SELF_BUNDLE).ok, true);
    assert.equal(store.addUserDomainException('corp.example.local', 'direct', SELF_BUNDLE).ok, true);
    assert.equal(store.toggleServiceItem('openai_chatgpt_web', true, SELF_BUNDLE).ok, true);
    assert.equal(store.setAppTargetNode(photosStableId, 'node_sg_01', '新加坡节点', SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const baseline = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(baseline.valid, true);
    assert.deepEqual(baseline.trustedApplications.slice().sort(), [HUAWEI_BROWSER, 'com.tencent.mqq']);
    assert.equal(baseline.serviceNodeBindings.some((b) => b.profileId === 'node_sg_01' && b.serviceId === 'google_photos'), true);

    // Mutate to ONLY 出境易 + global_proxy, then CANCEL before confirm -> restores baseline
    assert.equal(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF_BUNDLE).ok, true);
    assert.equal(store.cancelPendingScopeExpansion(), true);
    const afterCancel = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(afterCancel.candidateScopeFingerprint, baseline.candidateScopeFingerprint);
    assert.deepEqual(afterCancel.trustedApplications.slice().sort(), [HUAWEI_BROWSER, 'com.tencent.mqq']);

    // Mutate again to ONLY 出境易 + global_proxy AND CONFIRM it -> then 1-click revert!
    assert.equal(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const activeEasy = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(activeEasy.trustedApplications, [EASYABROAD_BUNDLE]);
    assert.equal(activeEasy.routingPolicy, 'global_proxy');

    // One-click revert restores EVERYTHING losslessly (prior selected list, routingPolicy, services, domains, dedicated node!)
    const rev = store.revertManualPresetChanges(SELF_BUNDLE);
    assert.equal(rev.ok, true);
    const restored = new SplitTunnelStore(storage).resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(restored.valid, true);
    assert.equal(restored.candidateScopeFingerprint, baseline.candidateScopeFingerprint);
    assert.equal(restored.routingPolicy, 'overseas_proxy');
    assert.deepEqual(restored.trustedApplications.slice().sort(), [HUAWEI_BROWSER, 'com.tencent.mqq']);
    assert.deepEqual(restored.userDirectDomains, ['corp.example.local']);
    assert.ok(restored.enabledServiceIds.includes('openai_chatgpt_web'));
    assert.equal(
      restored.serviceNodeBindings.some((b) => b.profileId === 'node_sg_01' && b.serviceId === 'google_photos'),
      true,
      'per-app dedicated node binding MUST survive 1-click revert losslessly'
    );
  });
});

describe('4. DevEco 26 ArkTS Strict Fix & Real End-to-End UI Wiring Verification', () => {
  test('HarmonyNativeAppProbeCatalog line 620 fix applied and ZERO indexed-property ternary narrowing exists in ets/', () => {
    const probeCatalogSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'HarmonyNativeAppProbeCatalog.ets'), 'utf8');
    assert.ok(
      probeCatalogSrc.includes('const docUrls: Array<string> = specs[i].documentedProbeUrls ?? [];'),
      'HarmonyNativeAppProbeCatalog.ets must use specs[i].documentedProbeUrls ?? []'
    );

    const indexedNarrowRe = /\[[^\]]+\]\.[a-zA-Z0-9_]+\s*!==\s*undefined\s*\?/;
    const walk = (dir) => {
      for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) {
          walk(full);
        } else if (entry.name.endsWith('.ets')) {
          const lines = fs.readFileSync(full, 'utf8').split(/\r?\n/);
          for (let i = 0; i < lines.length; i++) {
            assert.equal(
              indexedNarrowRe.test(lines[i]),
              false,
              `Strict DevEco 26 ArkTS indexed narrowing hazard at ${full}:${i + 1}: ${lines[i]}`
            );
          }
        }
      }
    };
    walk(ETS_ROOT);
  });

  test('Index.ets & SplitTunnelTabView.ets replace preview-only stub with real checkbox + 157-app selector wiring and zero jargon', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');

    assert.equal(indexSrc.includes('userConfirmedHostScope: false'), false, 'Index.ets must remove preview-only userConfirmedHostScope: false stub');
    assert.equal(indexSrc.includes('attestation: null'), false, 'Index.ets must remove preview-only attestation: null stub');
    assert.ok(indexSrc.includes('onToggleContainerHostCheckbox:'), 'Index.ets must wire independent container host checkboxes');
    assert.ok(indexSrc.includes('onToggleManualPresetApp:'), 'Index.ets must wire manual 157-app checkboxes');
    assert.ok(indexSrc.includes('onRevertManualPresetChanges:'), 'Index.ets must wire 1-click revert');

    assert.ok(splitSrc.includes("Text('选择应用')"), 'SplitTunnelTabView must expose direct 选择应用 entry');
    assert.ok(splitSrc.includes('containerHostCardStatus('), 'SplitTunnelTabView must render single primary status via containerHostCardStatus');
    assert.equal(splitSrc.includes('重连后已应用'), false, 'SplitTunnelTabView must NOT stack 重连后已应用 pill');
    assert.equal(splitSrc.includes('流量覆盖未验证'), false, 'SplitTunnelTabView must NOT stack 流量覆盖未验证 pill');
    assert.ok(splitSrc.includes('pItem.detailNoteZh'), 'SplitTunnelTabView picker must display honest detailNoteZh');
    assert.ok(splitSrc.includes('一键撤回'), 'SplitTunnelTabView must expose 1-click revert');
  });
});

describe('Simple smart switch across storage, rule compilation, VPN descriptor and receipt', () => {
  const trio = ['com.easy.hmos.abroad', 'com.droi.tong', 'com.huawei.hmos.browser'];
  function pickThree() {
    const db = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(db);
    assert.equal(store.applySimpleSmartChoice(true, SELF_BUNDLE).ok,true);
    const reloaded = new SplitTunnelStoreMod.SplitTunnelStore(db);
    const split = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(split.valid,true);
    assert.deepEqual(split.trustedApplications.slice().sort(),trio.slice().sort());
    return {reloaded,split,req:buildRequestFromResolution(split,42)};
  }

  test('one tap preserves exactly the two hosts plus browser, CN direct and proxy fallback', async () => {
    const {reloaded,split,req}=pickThree();
    const config = ProfileConfigManagerMod.ProfileConfigManager.buildSingBoxConfig(makeSampleProfile(),
      makeDefaultDnsPolicy(),{tunAddressCidr:'10.88.0.2/24',mtu:1400,stack:'gvisor',
        splitMode:split.mode,splitBundleNames:split.trustedApplications},
      reloaded.getSmartRoutingSelection(),reloaded.getServiceGroupsDocument());
    assert.equal(config.valid,true);
    const {route,dns}=JSON.parse(config.configJson);
    assert.equal(route.final,'proxy');
    assert.equal(dns.final,'dns-remote');
    for (const tag of ['lf-cn-domains','lf-cn-ip']) {
      assert.ok(route.rules.some(r=>r.rule_set?.includes(tag) && r.outbound==='direct'),tag);
    }
    assert.ok(dns.rules.some(r=>r.rule_set?.includes('lf-cn-domains') && r.server==='dns-direct'));
    const result = await buildRealExtensionHarness()(req,{configJson:config.configJson});
    assert.equal(result.createCalls,1);
    assert.equal(result.coreStarts,1);
    assert.equal(result.capturedVpnConfig.blockedApplications,undefined);
    assert.deepEqual(result.capturedVpnConfig.trustedApplications.slice().sort(),trio.slice().sort());
    assert.deepEqual(result.savedSnap.appliedTrustedApplications.slice().sort(),trio.slice().sort());
    assert.equal(result.savedSnap.appliedSplitCount,3);
    assert.equal(result.savedSnap.appliedScopeFingerprint,split.candidateScopeFingerprint);
  });

  test('losing the two hosts cannot masquerade as an authorized browser-only fallback', async () => {
    const {req}=pickThree();
    const run=buildRealExtensionHarness();
    for(const names of [[trio[2]],trio.slice(0,2),[...trio,'com.example.other'],[]]){
      const broken=await run({...req,splitBundleNames:names});
      assert.equal(broken.createCalls,0,JSON.stringify(names));
      assert.equal(broken.coreStarts,0);
    }
    const browser=new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage()).resolveEffectiveSplitConfig(SELF_BUNDLE);
    const legacy=await run({...buildRequestFromResolution(browser,43),confirmedScopeFingerprint:''});
    assert.equal(legacy.createCalls,1);
  });

  test('receipt consistency requires exact membership even with the expected fingerprint', async () => {
    const {split,req}=pickThree();
    const {savedSnap}=await buildRealExtensionHarness()(req);
    const tracker=new ActiveScopeReceiptTrackerMod.ActiveScopeReceiptTracker();
    function compare(fields) {
      tracker.reconcileFromRuntime(ProbeModels.ConnectionState.CONNECTED,42,req.requestId,
        {...savedSnap,...fields},{phase:ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE});
      return tracker.compareWithDraft(ProbeModels.ConnectionState.CONNECTED,split,true);
    }
    assert.equal(compare({appliedTrustedApplications:trio.slice().reverse()}).hasPendingChanges,false);
    for (const mutation of [
      {appliedSplitCount:1},{appliedTrustedApplications:[]},{appliedTrustedApplications:[trio[0],trio[0],trio[2]]},
      {appliedTrustedApplications:[trio[0],'com.example.other',trio[2]]},
      {activeSplitMode:'ALL_APPS'},{appliedRoutingPolicy:'global_proxy'},{appliedScopeFingerprint:''}
    ]) assert.equal(compare(mutation).hasPendingChanges,true,JSON.stringify(mutation));
  });

  // Exercise the production receipt through the controller and the page's actual decision points.
  // Only the system connection and profile I/O are simulated, not the success checks.
  async function liveSmartPage() {
    const {reloaded, split, req} = pickThree();
    const {savedSnap} = await buildRealExtensionHarness()(req);
    const tracker = new ActiveScopeReceiptTrackerMod.ActiveScopeReceiptTracker();
    const {ConnectionState} = ProbeModels;
    function receive(fields = {}) {
      tracker.reconcileFromRuntime(ConnectionState.CONNECTED,42,req.requestId,
        {...savedSnap,...fields},{phase:ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE});
    }
    function methods(file, names) {
      const src = fs.readFileSync(path.join(ETS_ROOT,file),'utf8');
      const body = names.map((name) => {
        const start = src.search(new RegExp('^  (?:private|public) (?:async )?' + name + '\\(', 'm'));
        const end = src.indexOf('\n  }',start);
        assert.ok(start >= 0 && end > start, name);
        return src.slice(start,end+4);
      }).join('\n');
      return vm.runInNewContext(stripTypeScriptTypes('class Harness {\n'+body+'\n}\nnew Harness()', {mode:'transform'}), {
        ConnectionState, Stage1ProbePhase:ProbeModels.Stage1ProbePhase, SplitTunnelStore:SplitTunnelStoreMod.SplitTunnelStore,
        ProfileConfigManager:ProfileConfigManagerMod.ProfileConfigManager,
        ActiveScopeReceiptTracker:ActiveScopeReceiptTrackerMod.ActiveScopeReceiptTracker,
        HomeRuntimePresenter:HomeRuntimePresenterMod.HomeRuntimePresenter
      });
    }
    receive({appliedTrustedApplications:trio.slice().reverse()});
    const controller = Object.assign(methods('core/ConnectionController.ets',['getActiveScopeReceipt','getScopeSyncStatus']), {
      stateMachine:{getState:()=>ConnectionState.CONNECTED}, reattachVerificationPending:false,
      syncOrReadStateForUi:()=>({state:ConnectionState.CONNECTED}), getTelemetrySnapshot:()=>({latestCoreMetrics:null}),
      getLayeredEvidence:()=>({singBoxCore:{running:true},healthAssessment:{}}), getLatestTrafficRate:()=>({}),
      getNotificationStatus:()=>({}), isReattachVerificationPending:()=>false, isReattachVerificationTimedOut:()=>false,
      getReattachVerificationNote:()=>'', getVpnLoss:()=>null, isPhysicalNetworkAvailable:()=>true, isManuallyStoppedOrRevoked:()=>false,
      getActiveSessionProfileId:()=>makeSampleProfile().profileId,
      activeScopeTracker:tracker, getStateSnapshot:()=>({state:ConnectionState.CONNECTED}),
      getActiveSessionDnsPolicy:makeDefaultDnsPolicy, getActiveSessionMtu:()=>1400,
      getActiveSessionAcceptIpv6:()=>false, getActiveSessionPlanGeneration:()=>1,
      isActiveSessionClashGroup:()=>false, stopSession:async()=>{}, startFormalClientSession:async()=>{},
      awaitSessionSettlement:async ms=>({state:ms===8000?ConnectionState.DISCONNECTED:ConnectionState.CONNECTED,errorMessage:''})
    });
    const page = Object.assign(methods('pages/Index.ets',[
      'smartChoiceGuard','isSimpleRoutingBusy','captureFailoverBlueprintIfVerified',
      'verifyFailoverPreservedBlueprint','handleReconnectApplySplitChanges',
      'syncRuntimeAndRefreshUi','syncBackgroundQuickSurfaceFromController'
    ]), {
      controller, connState:ConnectionState.CONNECTED, splitStore:reloaded,
      probeService:{getSelfBundleName:()=>SELF_BUNDLE,readSnapshot:()=>({})},
      activeTab:2, splitShowAdvancedPage:false, pendingContainerActionPreview:null, pendingSharedNodeConflict:null,
      pendingChangePreview:{hasPendingChanges:false}, splitResolution:split, appliedSplitResolution:split,
      appliedSplitSnapshot:reloaded.captureEditableSnapshot(), settingsSnap:{mtu:1400}, activeRulePackContext:null,
      activeServiceGroupsDoc:null, serviceGroupsDoc:reloaded.getServiceGroupsDocument(), rulePackManager:null,
      hasActiveClashRoutingGroup:()=>false, resolveExtraOutboundsForSplit:()=>({ok:true,entries:[]}),
      profileStore:{resolveSelectedProfileForConnect:()=>({ok:true,profile:makeSampleProfile()})},
      resolveActiveClashGroupPlanForConnect:()=>null, cancelActiveSmartNodeSelection:()=>{},
      cancelActiveFailoverSwitch:()=>{}, refreshSplitView:()=>{}, buildCurrentRulePackContext:()=>null,
      evaluateNodeFailover:()=>{}, evaluateNodeFailoverInBackground:()=>{}, recordNodeQualityFromEvidence:()=>{},
      refreshIpv6TunnelText:()=>{}, showBackgroundKeep:()=>{}, refreshPlainSplitPresentations:()=>{}, refreshManualPresetPickerState:()=>{},
      updateQuickSurfaceStatusText:()=>{},ensureForegroundDisplayTimerState:()=>{},lastFailoverBlueprint:null
    });
    return {page, receive, split};
  }

  const partial = {appliedSplitCount:1,appliedTrustedApplications:[HUAWEI_BROWSER]};

  test('cold foreground sync must not adopt a partial trio as the saved configuration',async()=>{
    const {page,receive} = await liveSmartPage();
    page.appliedSplitSnapshot = null;
    page.appliedSplitResolution = null;
    receive(partial);
    page.syncRuntimeAndRefreshUi();
    assert.equal(page.scopeSyncStatus.hasPendingChanges,true);
    assert.equal(page.appliedSplitSnapshot,null);
    assert.equal(page.lastFailoverBlueprint,null);
    receive();
    page.syncRuntimeAndRefreshUi();
    assert.equal(page.verifyFailoverPreservedBlueprint('node_b').ok,true);
    receive(partial);
    page.syncRuntimeAndRefreshUi();
    assert.equal(page.appliedSplitResolution,null);
    assert.equal(page.lastFailoverBlueprint,null);
  });

  test('a background receipt becoming partial invalidates the previously verified failover plan',async()=>{
    const {page,receive} = await liveSmartPage();
    page.captureFailoverBlueprintIfVerified();
    page.syncBackgroundQuickSurfaceFromController();
    assert.ok(page.lastFailoverBlueprint);
    receive(partial);
    page.syncBackgroundQuickSurfaceFromController();
    assert.equal(page.lastFailoverBlueprint,null);
  });

  test('a partial trio receipt cannot advertise successful reconnect, even with the same fingerprint', async()=>{
    const {page,receive} = await liveSmartPage();
    await page.handleReconnectApplySplitChanges();
    assert.equal(page.splitFeedbackError,false);
    receive(partial);
    await page.handleReconnectApplySplitChanges();
    assert.equal(page.splitFeedbackError,true);
    assert.match(page.splitFeedbackText,/已连接，但无法确认/);
    assert.equal(page.appliedSplitResolution,null);
    assert.equal(page.lastFailoverBlueprint,null);
    assert.deepEqual(page.controller.getActiveScopeReceipt().appliedTrustedApplications,[HUAWEI_BROWSER]);
  });

  test('a changed receipt defeats a smart switch confirmation even before the next presentation refresh', async()=>{
    const {page,receive} = await liveSmartPage();
    assert.notEqual(page.smartChoiceGuard(false),'');
    receive(partial);
    assert.equal(page.smartChoiceGuard(false),'');
  });

  test('a partial trio receipt blocks failover and invalidates the old plan before terminal recovery', async()=>{
    const {page, receive} = await liveSmartPage();
    for (const mutation of [partial, {appliedSplitCount:2}, {appliedTrustedApplications:[]},
      {appliedTrustedApplications:[trio[0],trio[0],trio[2]]},
      {appliedTrustedApplications:[trio[0],'com.example.other',trio[2]]}]) {
      receive({appliedTrustedApplications:trio.slice().reverse()});
      page.captureFailoverBlueprintIfVerified();
      assert.equal(page.verifyFailoverPreservedBlueprint('node_b').ok,true);
      receive(mutation);
      assert.equal(page.verifyFailoverPreservedBlueprint('node_b').ok,false,JSON.stringify(mutation));
      page.captureFailoverBlueprintIfVerified();
      assert.equal(page.lastFailoverBlueprint,null);
    }
  });

  test('editing a draft domain cannot invalidate a matching live trio or leak the draft into failover', async()=>{
    const {page,split} = await liveSmartPage();
    assert.equal(page.splitStore.addUserDomainException('example.org','direct',SELF_BUNDLE).ok,true);
    page.splitResolution = page.splitStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.notEqual(page.splitResolution.candidateScopeFingerprint,split.candidateScopeFingerprint);
    page.captureFailoverBlueprintIfVerified();
    const result = page.verifyFailoverPreservedBlueprint('node_b');
    assert.equal(result.ok,true);
    assert.equal(result.blueprint.appliedScopeFingerprint,split.candidateScopeFingerprint);
    assert.equal(page.smartChoiceGuard(false),'');
  });

  test('unknown mode in the runtime handoff never degrades into a valid all-apps descriptor',()=>{
    const {req}=pickThree();
    for (const splitMode of [undefined,'ALLOW','']) {
      assert.equal(VpnConfigRulesMod.VpnConfigRules.buildProbeDescriptor({...req,splitMode},SELF_BUNDLE).valid,false);
    }
  });
});

test('real extension descriptor and cold scope receipt agree for exclusions including self and for all apps', async()=>{
  const run=buildRealExtensionHarness();
  for(const mode of [ProbeModels.SplitTunnelMode.BYPASS_LIST,ProbeModels.SplitTunnelMode.ALL_APPS]){
    const mem=new MemoryStorage(),store=new SplitTunnelStoreMod.SplitTunnelStore(mem);
    store.setMode(mode,false,SELF_BUNDLE);
    if(store.resolveEffectiveSplitConfig(SELF_BUNDLE).requiresScopeConfirmation)store.setScopeExpansionConfirmed(true,SELF_BUNDLE);
    const split=new SplitTunnelStoreMod.SplitTunnelStore(mem).resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.ok(split.valid);
    assert.equal(split.mode,mode);
    const req=buildRequestFromResolution(split,63);
    const {savedSnap,createCalls,capturedVpnConfig}=await run(req);
    assert.equal(createCalls,1,mode);
    const excluded=capturedVpnConfig.blockedApplications??[];
    assert.deepEqual(excluded,split.blockedApplications);
    assert.equal(excluded.filter(b=>b===SELF_BUNDLE).length,mode===ProbeModels.SplitTunnelMode.BYPASS_LIST?1:0);
    assert.equal(savedSnap.appliedSplitCount,excluded.length);
    assert.deepEqual(savedSnap.appliedTrustedApplications,[]);
    const tracker=new ActiveScopeReceiptTrackerMod.ActiveScopeReceiptTracker();
    tracker.reconcileFromRuntime(ProbeModels.ConnectionState.CONNECTED,63,req.requestId,savedSnap,
      {phase:ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE});
    const sync=tracker.compareWithDraft(ProbeModels.ConnectionState.CONNECTED,split,false);
    assert.equal(sync.hasReceipt,true);
    assert.equal(sync.hasPendingChanges,false);
  }
});
