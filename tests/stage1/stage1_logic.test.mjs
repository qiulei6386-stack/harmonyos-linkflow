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

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  SanitizerMod = await import(pathToFileURL(sanitizerPath).href);
  VpnConfigRulesMod = await import(pathToFileURL(rulesPath).href);
  PresetCatalogMod = await import(pathToFileURL(catalogPath).href);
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

  it('masks identifiers safely and sanitizes full Stage1Report', () => {
    const { Sanitizer } = SanitizerMod;
    const { createIdleVpnSnapshot } = ProbeModels;

    assert.equal(Sanitizer.maskIdentifier('ab'), '****');
    assert.equal(Sanitizer.maskIdentifier('provider_42'), 'pr****42');

    const snap = createIdleVpnSnapshot();
    snap.lastErrorCode = 2203002;
    snap.lastErrorMessage = 'token=secretValue999';
    const report = {
      reportVersion: '1.0.0-stage1',
      generatedAtMs: 123456,
      disclaimer: 'test',
      selfBundleName: 'com.linkflow.harmonyos.probe',
      vpnSnapshot: snap,
      powerSnapshot: null,
      appVisibilityChecks: [],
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
    assert.ok(!clean.vpnSnapshot.lastErrorMessage.includes('secretValue999'));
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

    // Allow list with duplicates
    const allowRes = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.ALLOW_LIST,
      ['com.example.a', ' com.example.a ', 'com.example.b'],
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(allowRes.valid, true);
    assert.deepEqual(allowRes.trustedApplications, ['com.example.a', 'com.example.b']);
    assert.deepEqual(allowRes.blockedApplications, []);

    // Empty allow list must fail
    const emptyAllow = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.ALLOW_LIST,
      [],
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(emptyAllow.valid, false);

    // Bypass list automatically appends self bundle when includeSelf=false
    const bypassRes = VpnConfigRules.validateSplitTunnelSelection(
      SplitTunnelMode.BYPASS_LIST,
      ['com.example.a'],
      'com.linkflow.harmonyos.probe',
      false
    );
    assert.equal(bypassRes.valid, true);
    assert.deepEqual(bypassRes.trustedApplications, []);
    assert.deepEqual(bypassRes.blockedApplications, ['com.example.a', 'com.linkflow.harmonyos.probe']);

    // Over 256 apps must fail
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
