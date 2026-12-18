import { after, before, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../..');
const COMMON_ETS_DIR = path.join(REPO_ROOT, 'app/entry/src/main/ets/common');

let tmpDir = '';
let ProbeModels;
let SanitizerMod;
let VpnConfigRulesMod;
let PresetCatalogMod;
let VpnStateReconcilerMod;
let AppVisibilityClassifierMod;

function transpilePureEtsToMjs(filename, targetDir) {
  const srcPath = path.join(COMMON_ETS_DIR, filename);
  const raw = fs.readFileSync(srcPath, 'utf8');
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  // Rewrite extensionless relative ArkTS imports ('./ProbeModels') -> './ProbeModels.mjs'
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outName = filename.replace(/\.ets$/, '.mjs');
  const outPath = path.join(targetDir, outName);
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-stage1-test-'));
  const modelsPath = transpilePureEtsToMjs('ProbeModels.ets', tmpDir);
  const sanitizerPath = transpilePureEtsToMjs('Sanitizer.ets', tmpDir);
  const rulesPath = transpilePureEtsToMjs('VpnConfigRules.ets', tmpDir);
  const catalogPath = transpilePureEtsToMjs('PresetCatalog.ets', tmpDir);
  const reconcilerPath = transpilePureEtsToMjs('VpnStateReconciler.ets', tmpDir);
  const visibilityPath = transpilePureEtsToMjs('AppVisibilityClassifier.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  SanitizerMod = await import(pathToFileURL(sanitizerPath).href);
  VpnConfigRulesMod = await import(pathToFileURL(rulesPath).href);
  PresetCatalogMod = await import(pathToFileURL(catalogPath).href);
  VpnStateReconcilerMod = await import(pathToFileURL(reconcilerPath).href);
  AppVisibilityClassifierMod = await import(pathToFileURL(visibilityPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Sanitizer.ets', () => {
  it('redacts Bearer tokens, passwords, private keys, query tokens, and proxy URIs while keeping error codes', () => {
    const { Sanitizer } = SanitizerMod;
    const raw = [
      'code=2200003',
      'Authorization: Bearer abcdef1234567890TOKEN',
      'sub=https://user99:superPass!@sub.example.com/list?token=xyz987&flag=1',
      'vless://11111111-2222-3333-4444-555555555555@example.com:443?security=reality#node',
      'password="mySecretPassword"',
      '-----BEGIN RSA PRIVATE KEY-----\nMIIBOgIBAAJBALeaked\n-----END RSA PRIVATE KEY-----'
    ].join(' | ');

    const redacted = Sanitizer.redactText(raw);
    assert.ok(redacted.includes('code=2200003'), 'Should preserve HarmonyOS error code');
    assert.ok(!redacted.includes('abcdef1234567890TOKEN'));
    assert.ok(!redacted.includes('superPass!'));
    assert.ok(!redacted.includes('xyz987'));
    assert.ok(!redacted.includes('11111111-2222-3333-4444-555555555555'));
    assert.ok(!redacted.includes('mySecretPassword'));
    assert.ok(!redacted.includes('MIIBOgIBAAJBALeaked'));
    assert.ok(redacted.includes('[REDACTED]'));
    assert.ok(redacted.includes('[REDACTED_PRIVATE_KEY]'));
  });

  it('masks identifiers safely and sanitizes full Stage1Report including visibility statusText', () => {
    const { Sanitizer } = SanitizerMod;
    const { AppVisibilityOutcome, createIdleVpnSnapshot } = ProbeModels;

    assert.equal(Sanitizer.maskIdentifier('ab'), '****');
    assert.equal(Sanitizer.maskIdentifier('provider_42'), 'pr****42');

    const snap = createIdleVpnSnapshot();
    snap.generation = 7;
    snap.previousTunFd = 32;
    snap.lastErrorCode = 2203002;
    snap.lastErrorMessage = 'token=secretValue999';
    const report = {
      reportVersion: '1.1.0-stage1-fix',
      generatedAtMs: 123456,
      disclaimer: 'test',
      selfBundleName: 'com.linkflow.harmonyos.probe',
      vpnSnapshot: snap,
      powerSnapshot: null,
      appVisibilityChecks: [
        {
          name: 'test',
          queryTarget: 'https://example.com?token=leak123',
          method: 'canOpenLink',
          supported: true,
          outcome: AppVisibilityOutcome.OPENABLE,
          errorCode: 0,
          statusText: 'Bearer secretVisToken'
        }
      ],
      networkEvents: [],
      events: [
        {
          id: 'e1',
          timestampMs: 123456,
          category: 'vpn',
          source: 'extension',
          level: 'error',
          code: 2200003,
          message: 'Bearer verySecretBearerToken123 failed code=2200003'
        }
      ]
    };

    const clean = Sanitizer.sanitizeReport(report);
    assert.equal(clean.vpnSnapshot.generation, 7);
    assert.equal(clean.vpnSnapshot.previousTunFd, 32);
    assert.ok(!clean.vpnSnapshot.lastErrorMessage.includes('secretValue999'));
    assert.ok(!clean.appVisibilityChecks[0].queryTarget.includes('leak123'));
    assert.ok(!clean.appVisibilityChecks[0].statusText.includes('secretVisToken'));
    assert.ok(!clean.events[0].message.includes('verySecretBearerToken123'));
    assert.ok(clean.events[0].message.includes('code=2200003'));
  });
});

describe('VpnConfigRules.ets', () => {
  it('validates HarmonyOS bundleName format strictly', () => {
    const { VpnConfigRules } = VpnConfigRulesMod;
    assert.equal(VpnConfigRules.isValidBundleName('com.huawei.hmos.browser'), true);
    assert.equal(VpnConfigRules.isValidBundleName('com.linkflow.harmonyos.probe'), true);
    assert.equal(VpnConfigRules.isValidBundleName('single'), false);
    assert.equal(VpnConfigRules.isValidBundleName('com.bad..bundle'), false);
    assert.equal(VpnConfigRules.isValidBundleName('com.bad name.app'), false);
    assert.equal(VpnConfigRules.isValidBundleName('com.wild.*'), false);
  });

  it('enforces mutual exclusion, deduplication, and API 26 256-app cap', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { VpnConfigRules, API26_MAX_SPLIT_APPS } = VpnConfigRulesMod;

    const allowRes = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.ALLOW_LIST,
      ['com.example.a', ' com.example.a ', 'com.example.b'],
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(allowRes.valid, true);
    assert.deepEqual(allowRes.trustedApplications, ['com.example.a', 'com.example.b']);
    assert.deepEqual(allowRes.blockedApplications, []);

    const emptyAllow = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.ALLOW_LIST,
      [],
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(emptyAllow.valid, false);

    const bypassRes = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.BYPASS_LIST,
      ['com.example.a'],
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(bypassRes.valid, true);
    assert.deepEqual(bypassRes.trustedApplications, []);
    assert.deepEqual(bypassRes.blockedApplications, ['com.example.a', 'com.linkflow.harmonyos.probe']);

    const tooMany = [];
    for (let i = 0; i <= API26_MAX_SPLIT_APPS; i++) {
      tooMany.push(`com.example.app${i}`);
    }
    const capRes = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.ALLOW_LIST,
      tooMany,
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(capRes.valid, false);
    assert.ok(capRes.errors.some((e) => e.includes('256')));
  });

  it('validates MTU bounds [576, 1500], IPv4 address, and non-default vs default route builder', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { VpnConfigRules } = VpnConfigRulesMod;

    const badReq = {
      requestId: 'r1',
      generation: 1,
      createdAtMs: 1,
      tunAddress: '999.0.0.1',
      prefixLength: 24,
      mtu: 400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALL_APPS,
      splitBundleNames: [],
      includeSelfInSplit: false,
      isDefaultRoute: false,
      acceptIpv4: true,
      acceptIpv6: false
    };
    const badDesc = VpnConfigRules.buildProbeDescriptor(badReq, 'com.linkflow.harmonyos.probe');
    assert.equal(badDesc.valid, false);
    assert.ok(badDesc.errors.length >= 2);

    const goodReq = {
      requestId: 'r2',
      generation: 2,
      createdAtMs: 2,
      tunAddress: '10.88.0.2',
      prefixLength: 24,
      mtu: 1400,
      dnsAddresses: ['223.5.5.5'],
      splitMode: SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.example.target'],
      includeSelfInSplit: false,
      isDefaultRoute: false,
      acceptIpv4: true,
      acceptIpv6: false
    };
    const goodDesc = VpnConfigRules.buildProbeDescriptor(goodReq, 'com.linkflow.harmonyos.probe');
    assert.equal(goodDesc.valid, true);
    assert.equal(goodDesc.routes[0].isDefaultRoute, false);
    assert.equal(goodDesc.routes[0].destinationAddress, '10.88.0.0');
    assert.equal(goodDesc.trustedApplications.length, 1);
    assert.equal(goodDesc.blockedApplications.length, 0);
  });
});

describe('ProbeModels.ets StateTransitionGuard', () => {
  it('permits valid state lifecycle and rejects invalid direct jumps', () => {
    const { ConnectionState, StateTransitionGuard } = ProbeModels;
    assert.equal(
      StateTransitionGuard.canTransition(ConnectionState.DISCONNECTED, ConnectionState.CONNECTING),
      true
    );
    assert.equal(
      StateTransitionGuard.canTransition(ConnectionState.CONNECTING, ConnectionState.CONNECTED),
      true
    );
    assert.equal(
      StateTransitionGuard.canTransition(ConnectionState.CONNECTING, ConnectionState.ACTION_REQUIRED),
      true
    );
    assert.equal(
      StateTransitionGuard.canTransition(ConnectionState.DISCONNECTED, ConnectionState.CONNECTED),
      false
    );
    assert.equal(
      StateTransitionGuard.canTransition(ConnectionState.ACTION_REQUIRED, ConnectionState.CONNECTED),
      false
    );
  });
});

describe('VpnStateReconciler.ets (Stage 1 Issue 1 Regression)', () => {
  it('recovers IDLE/DISCONNECTED with tunFd=-1 when extension exited in TEARDOWN_STARTED and OS confirms NO_VPN', () => {
    const {
      ConnectionState,
      DesiredVpnAction,
      ExtensionLifecycleState,
      Stage1ProbePhase,
      SystemVpnActiveCheck,
      VpnDestroyResult,
      createDefaultExtensionSnapshot,
      createDefaultUiControlState
    } = ProbeModels;
    const { VpnStateReconciler } = VpnStateReconcilerMod;

    // Simulates real-device observation: extension wrote TEARDOWN_STARTED synchronously onDestroy
    // with previousTunFd=32 before OS terminated extension process (so async destroy() callback never wrote).
    const uiControl = createDefaultUiControlState();
    uiControl.generation = 2;
    uiControl.requestId = 'probe_100_1';
    uiControl.desiredAction = DesiredVpnAction.STOP;
    uiControl.phase = Stage1ProbePhase.IDLE;
    uiControl.connectionStateMirror = ConnectionState.DISCONNECTED;
    uiControl.authorizationGranted = true;
    uiControl.stopConfirmedBySystem = true;
    uiControl.updatedAtMs = 2000;

    const extSnap = createDefaultExtensionSnapshot();
    extSnap.generation = 1;
    extSnap.requestId = 'probe_stop_req_1';
    extSnap.lifecycleState = ExtensionLifecycleState.TEARDOWN_STARTED;
    extSnap.phase = Stage1ProbePhase.STOPPING;
    extSnap.connectionStateMirror = ConnectionState.DISCONNECTING;
    extSnap.tunFd = -1;
    extSnap.previousTunFd = 32;
    extSnap.extensionAlive = false;
    extSnap.destroyResult = VpnDestroyResult.PENDING;

    uiControl.requestId = 'probe_stop_req_1';
    const reconciled = VpnStateReconciler.reconcile(uiControl, extSnap, SystemVpnActiveCheck.NO_VPN);
    assert.equal(reconciled.phase, Stage1ProbePhase.IDLE);
    assert.equal(reconciled.connectionStateMirror, ConnectionState.DISCONNECTED);
    assert.equal(reconciled.tunFd, -1);
    assert.equal(reconciled.previousTunFd, 32);
    assert.equal(reconciled.extensionAlive, false);
    assert.equal(reconciled.dataPlaneAttached, false);
  });

  it('refuses to fake IDLE while OS reports VPN_STILL_ACTIVE', () => {
    const {
      ConnectionState,
      DesiredVpnAction,
      ExtensionLifecycleState,
      Stage1ProbePhase,
      SystemVpnActiveCheck,
      createDefaultExtensionSnapshot,
      createDefaultUiControlState
    } = ProbeModels;
    const { VpnStateReconciler } = VpnStateReconcilerMod;

    const uiControl = createDefaultUiControlState();
    uiControl.generation = 2;
    uiControl.requestId = 'probe_still_active';
    uiControl.desiredAction = DesiredVpnAction.STOP;
    uiControl.stopConfirmedBySystem = true;

    const extSnap = createDefaultExtensionSnapshot();
    extSnap.generation = 2;
    extSnap.requestId = 'probe_still_active';
    extSnap.lifecycleState = ExtensionLifecycleState.ACTIVE;
    extSnap.extensionAlive = true;
    extSnap.tunFd = 49;

    const reconciled = VpnStateReconciler.reconcile(uiControl, extSnap, SystemVpnActiveCheck.VPN_STILL_ACTIVE);
    assert.equal(reconciled.phase, Stage1ProbePhase.STOPPING);
    assert.equal(reconciled.connectionStateMirror, ConnectionState.DISCONNECTING);
    assert.equal(reconciled.tunFd, 49);
  });

  it('blocks stale extension snapshots from overwriting newer start generations during rapid start-stop-start', () => {
    const {
      ConnectionState,
      DesiredVpnAction,
      ExtensionLifecycleState,
      Stage1ProbePhase,
      SystemVpnActiveCheck,
      VpnDestroyResult,
      createDefaultExtensionSnapshot,
      createDefaultUiControlState
    } = ProbeModels;
    const { VpnStateReconciler } = VpnStateReconcilerMod;

    // User triggered START gen=3
    const uiControl = createDefaultUiControlState();
    uiControl.generation = 3;
    uiControl.requestId = 'probe_new_3';
    uiControl.desiredAction = DesiredVpnAction.START;
    uiControl.phase = Stage1ProbePhase.REQUESTING_AUTH;
    uiControl.connectionStateMirror = ConnectionState.CONNECTING;

    // Late callback from gen=1 extension teardown arrives
    const staleExt = createDefaultExtensionSnapshot();
    staleExt.generation = 1;
    staleExt.requestId = 'probe_old_1';
    staleExt.lifecycleState = ExtensionLifecycleState.DESTROYED;
    staleExt.extensionAlive = false;
    staleExt.destroyResult = VpnDestroyResult.SUCCEEDED;
    staleExt.tunFd = -1;

    const reconciled = VpnStateReconciler.reconcile(uiControl, staleExt, SystemVpnActiveCheck.NO_VPN);
    assert.equal(reconciled.generation, 3);
    assert.equal(reconciled.requestId, 'probe_new_3');
    assert.equal(reconciled.phase, Stage1ProbePhase.REQUESTING_AUTH);
    assert.equal(reconciled.connectionStateMirror, ConnectionState.CONNECTING);
  });

  it('preserves real destroy() failure error code across stop generation bump when requestId matches', () => {
    const {
      ConnectionState,
      DesiredVpnAction,
      ExtensionLifecycleState,
      Stage1ProbePhase,
      SystemVpnActiveCheck,
      VpnDestroyResult,
      createDefaultExtensionSnapshot,
      createDefaultUiControlState
    } = ProbeModels;
    const { VpnStateReconciler } = VpnStateReconcilerMod;

    const uiControl = createDefaultUiControlState();
    uiControl.generation = 5; // stop bumped generation from 4 -> 5
    uiControl.requestId = 'probe_err_4';
    uiControl.desiredAction = DesiredVpnAction.STOP;
    uiControl.stopConfirmedBySystem = true;

    const extSnap = createDefaultExtensionSnapshot();
    extSnap.generation = 4;
    extSnap.requestId = 'probe_err_4';
    extSnap.lifecycleState = ExtensionLifecycleState.ERROR;
    extSnap.destroyResult = VpnDestroyResult.FAILED;
    extSnap.lastErrorCode = 2200003;
    extSnap.lastErrorMessage = 'System internal error on destroy';
    extSnap.tunFd = -1;
    extSnap.previousTunFd = 32;

    const reconciled = VpnStateReconciler.reconcile(uiControl, extSnap, SystemVpnActiveCheck.NO_VPN);
    assert.equal(reconciled.phase, Stage1ProbePhase.ERROR);
    assert.equal(reconciled.connectionStateMirror, ConnectionState.FAILED);
    assert.equal(reconciled.lastErrorCode, 2200003);
    assert.equal(reconciled.previousTunFd, 32);
    assert.ok(reconciled.lastErrorMessage.includes('destroy'));
  });

  it('merges simultaneous UI and Extension event streams losslessly (regression for 08:37:10.625 dropped event)', () => {
    const { VpnStateReconciler } = VpnStateReconcilerMod;
    const uiEvents = [
      { id: 'ui_1', timestampMs: 1000, category: 'network', source: 'ui', level: 'info', code: 0, message: '08:37:10.625 WIFI' },
      { id: 'ui_2', timestampMs: 3000, category: 'vpn', source: 'ui', level: 'info', code: 0, message: 'stop requested' }
    ];
    const extEvents = [
      { id: 'ext_1', timestampMs: 1007, category: 'network', source: 'extension', level: 'info', code: 0, message: '08:37:10.632 WIFI' },
      { id: 'ui_1', timestampMs: 1000, category: 'network', source: 'ui', level: 'info', code: 0, message: 'duplicate id ignored' }
    ];

    const merged = VpnStateReconciler.mergeEventsChronologically(uiEvents, extEvents, 500);
    assert.equal(merged.length, 3);
    assert.deepEqual(merged.map((e) => e.id), ['ui_1', 'ext_1', 'ui_2']);
  });
});

describe('AppVisibilityClassifier.ets (Stage 1 Issue 2 Regression)', () => {
  it('distinguishes OPENABLE, NOT_OPENABLE, INVALID_LINK_FORMAT (17700055), SCHEME_NOT_DECLARED (17700056), 401, and 201', () => {
    const { AppVisibilityOutcome } = ProbeModels;
    const { AppVisibilityClassifier } = AppVisibilityClassifierMod;

    assert.equal(AppVisibilityClassifier.hasHierarchicalSchemeSyntax('mailto://'), true);
    assert.equal(AppVisibilityClassifier.hasHierarchicalSchemeSyntax('https://example.com'), true);
    assert.equal(AppVisibilityClassifier.hasHierarchicalSchemeSyntax('mailto:test@example.com'), false);
    assert.equal(AppVisibilityClassifier.extractScheme('mailto:test@example.com'), 'mailto');

    const openable = AppVisibilityClassifier.classifyCanOpenLinkSuccess('HTTPS', 'https://example.com', true);
    assert.equal(openable.outcome, AppVisibilityOutcome.OPENABLE);
    assert.equal(openable.supported, true);

    const notOpenable = AppVisibilityClassifier.classifyCanOpenLinkSuccess('Mail', 'mailto://', false);
    assert.equal(notOpenable.outcome, AppVisibilityOutcome.NOT_OPENABLE);
    assert.equal(notOpenable.supported, false);
    assert.equal(notOpenable.errorCode, 0);

    const invalid17700055 = AppVisibilityClassifier.classifyCanOpenLinkError(
      'mailto syntax',
      'mailto:test@example.com',
      17700055,
      'The specified link is invalid'
    );
    assert.equal(invalid17700055.outcome, AppVisibilityOutcome.INVALID_LINK_FORMAT);
    assert.notEqual(invalid17700055.outcome, AppVisibilityOutcome.NOT_OPENABLE);
    assert.equal(invalid17700055.errorCode, 17700055);
    assert.ok(invalid17700055.statusText.includes('不可误判为应用未安装'));

    const notDeclared = AppVisibilityClassifier.classifyCanOpenLinkError(
      'undeclared scheme',
      'tg://resolve',
      17700056,
      'The scheme is not in querySchemes'
    );
    assert.equal(notDeclared.outcome, AppVisibilityOutcome.SCHEME_NOT_DECLARED);
    assert.equal(notDeclared.errorCode, 17700056);

    const invalidParam = AppVisibilityClassifier.classifyCanOpenLinkError('param err', '', 401, 'Parameter error');
    assert.equal(invalidParam.outcome, AppVisibilityOutcome.INVALID_PARAMETER);

    const permDenied = AppVisibilityClassifier.classifyCanOpenLinkError('perm err', 'x://', 201, 'Permission denied');
    assert.equal(permDenied.outcome, AppVisibilityOutcome.PERMISSION_RESTRICTED);

    const boundary = AppVisibilityClassifier.buildPrivilegedEnumerationBoundaryItem();
    assert.equal(boundary.outcome, AppVisibilityOutcome.PERMISSION_RESTRICTED);
    assert.equal(boundary.supported, false);
  });
});

describe('PresetCatalog.ets', () => {
  it('contains all 6 required categories and keeps unverified placeholders empty', () => {
    const { createInitialPresetCatalog, filterPresetEntries } = PresetCatalogMod;
    const catalog = createInitialPresetCatalog();

    const categoryIds = catalog.categories.map((c) => c.id);
    assert.deepEqual(categoryIds, ['ai_tools', 'browser', 'mail', 'maps', 'video', 'messaging']);

    const names = catalog.entries.map((e) => e.displayName);
    for (const expected of ['ChatGPT', 'Gemini', 'Google 地图', 'Google 相册', 'YouTube']) {
      assert.ok(names.includes(expected), `Missing user example entry: ${expected}`);
    }

    for (const entry of catalog.entries) {
      assert.equal(entry.verificationStatus, 'unverified');
      assert.equal(entry.bundleName, '');
    }

    const aiMatches = filterPresetEntries(catalog, 'ai_tools', 'gem');
    assert.equal(aiMatches.length, 1);
    assert.equal(aiMatches[0].displayName, 'Gemini');
  });
});
