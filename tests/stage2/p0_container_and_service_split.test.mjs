// P0 #2 & #3 Regression Suite (deferred execution until real-device verification window):
// 1. Container host additive action in ALL_APPS / BYPASS_LIST MUST preserve current mode & other apps;
//    BYPASS_LIST removes ONLY that container host from exclusions; ONLY explicit only_this_container replaces scope.
// 2. Setting a website-only app policy or dedicated node MUST NOT silently inject Huawei Browser into
//    selectedBundles; container-only scope (Droitong / EasyAbroad) keeps pure scope, empty list stays blocked.
// 3. Container recommended service toggles track provenance in containerDerivedServiceIds so unchecking
//    revokes container-derived rules while preserving manually enabled or app-exception required rules.
// 4. Service-level shared exit routing (Google TV = google_play + google_youtube): Play Store & TV on Node A,
//    then YouTube -> Node B splits cleanly so google_play / Play Store stays on Node A while google_youtube
//    moves to Node B across preview, confirmation, save, DNS, and sing-box routes; stale pre-confirm hash
//    refuses overwrite; cancel or persist failure leaves state untouched.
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
let SplitTunnelStoreMod;
let ProfileConfigManagerMod;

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

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, value) {
    if (this.failWrites) return false;
    this.map.set(key, value);
    return true;
  }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteFile(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-container-svc-split-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  ProfileConfigManagerMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileConfigManager.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 #2: Container scope preservation, zero silent browser injection, and service provenance', () => {
  const SELF = 'com.linkflow.app';

  it('preserves ALL_APPS and BYPASS_LIST modes on additive container actions and replaces ONLY on only_this_container', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());

    // 1. ALL_APPS mode + add_to_current -> preserves ALL_APPS, refuses host-exclusive global_proxy
    store.setMode(ProbeModels.SplitTunnelMode.ALL_APPS, true, SELF);
    const allPreview = store.previewContainerHostAction('droitong', 'add_to_current', null, SELF);
    assert.equal(allPreview.canApply, true);
    assert.equal(allPreview.willReplaceExistingApps, false);
    const allGlobalPrev = store.previewContainerHostAction('droitong', 'add_to_current', 'global_proxy', SELF);
    assert.equal(allGlobalPrev.canApply, false);

    const allApply = store.selectContainerHostPreset('droitong', true, null, false, SELF);
    assert.equal(allApply.ok, true);
    assert.equal(store.getMode(), ProbeModels.SplitTunnelMode.ALL_APPS, 'ALL_APPS MUST NOT be replaced by additive container action');

    // 2. BYPASS_LIST excluding WeChat + Droitong -> add_to_current removes ONLY Droitong from exclusion list, keeps BYPASS_LIST & WeChat excluded!
    store.setMode(ProbeModels.SplitTunnelMode.BYPASS_LIST, false, SELF);
    // ALL_APPS has no exclusions. Do not inherit a dormant allow-list as exclusions.
    assert.deepEqual(store.getSelectedBundles(), []);
    assert.equal(store.toggleAppSelection('com.tencent.wechat', SELF).ok, true);
    assert.equal(store.toggleAppSelection('com.droi.tong', SELF).ok, true);
    assert.deepEqual(store.getSelectedBundles(), ['com.tencent.wechat', 'com.droi.tong']);
    store.setScopeExpansionConfirmed(true, SELF);

    const bypassPrev = store.previewContainerHostAction('droitong', 'add_to_current', null, SELF);
    assert.equal(bypassPrev.canApply, true);
    assert.equal(bypassPrev.willReplaceExistingApps, false);
    assert.deepEqual(bypassPrev.addedAppNames, ['卓易通']);

    const bypassRes = store.selectContainerHostPreset('droitong', true, null, false, SELF);
    assert.equal(bypassRes.ok, true);
    assert.equal(store.getMode(), ProbeModels.SplitTunnelMode.BYPASS_LIST, 'BYPASS_LIST MUST remain BYPASS_LIST');
    assert.deepEqual(store.getSelectedBundles(), ['com.tencent.wechat'], 'Other excluded apps MUST stay excluded');
    assert.equal(bypassRes.requiresConfirmation, true, 'Removing Droitong from bypass exclusion expands scope and MUST require confirmation');

    // 3. Explicit only_this_container replaces BYPASS_LIST into ALLOW_LIST([com.droi.tong])
    const onlyPrev = store.previewContainerHostAction('droitong', 'only_this_container', 'global_proxy', SELF);
    assert.equal(onlyPrev.canApply, true);
    assert.equal(onlyPrev.willReplaceExistingApps, true);
    const onlyRes = store.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF);
    assert.equal(onlyRes.ok, true);
    assert.equal(store.getMode(), ProbeModels.SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);
  });

  it('never silently injects Huawei Browser when assigning website-only service rules or dedicated nodes in container-only or empty scope', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    // Select ONLY Droitong (no Huawei Browser)
    assert.equal(store.selectContainerHostPreset('droitong', true, 'overseas_proxy', true, SELF).ok, true);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);

    // Assign website-only service (Google Photos) dedicated node -> Huawei Browser MUST NOT be added!
    const nodeRes = store.setAppTargetNode('cand_079_googlephotos', 'node_sg', '新加坡节点', SELF, false);
    assert.equal(nodeRes.ok, true);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong'], 'Huawei Browser MUST NOT be silently injected into container-only scope');

    // Empty allow-list MUST stay empty and fail closed even after setting website-only rule!
    store.toggleManualPresetApp('cand_133_zhuoyitong', false, false, SELF);
    assert.deepEqual(store.getSelectedBundles(), []);
    assert.equal(store.setAppException('cand_007_whatsapp', 'force_vpn', SELF).ok, true);
    assert.deepEqual(store.getSelectedBundles(), [], 'Empty allow-list MUST NOT silently inject browser');
    const resolved = store.resolveEffectiveSplitConfig(SELF);
    assert.equal(resolved.valid, false);
    assert.equal(resolved.errorCode, 'ERR_SPLIT_ALLOW_LIST_EMPTY');
  });

  it('tracks container-recommended service provenance and revokes only container-derived rules on uncheck', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());

    // Manually enable google_maps, and enable google_translate + google_maps via container toggles
    store.toggleServiceItem('google_maps', true, SELF);
    assert.equal(store.toggleContainerRecommendedService('google_translate', true, SELF).ok, true);
    assert.equal(store.toggleContainerRecommendedService('google_maps', true, SELF).ok, true);
    assert.ok(store.getEffectiveExplicitServiceIds().includes('google_translate'));
    assert.ok(store.getEffectiveExplicitServiceIds().includes('google_maps'));

    // Unchecking google_translate MUST revoke it (only container-derived)
    assert.equal(store.toggleContainerRecommendedService('google_translate', false, SELF).ok, true);
    assert.equal(store.getEffectiveExplicitServiceIds().includes('google_translate'), false);

    // Unchecking google_maps from container toggles MUST preserve manually enabled google_maps!
    assert.equal(store.toggleContainerRecommendedService('google_maps', false, SELF).ok, true);
    assert.equal(store.getEffectiveExplicitServiceIds().includes('google_maps'), true);
  });
});

describe('P0 #3: Service-level shared exit routing (Google TV = google_play + google_youtube)', () => {
  const SELF = 'com.linkflow.app';

  it('splits Google TV cleanly so moving YouTube to Node B keeps Play Store / google_play on Node A across UI, DNS, and sing-box routes', () => {
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);

    // Play Store (google_play) -> Node A, Google TV (google_play + google_youtube) -> Node A
    assert.equal(store.setAppTargetNode('cand_105_googleplayshangdian', 'node_a', 'Node-A', SELF, false).ok, true);
    assert.equal(store.setAppTargetNode('cand_109_googletv', 'node_a', 'Node-A', SELF, false).ok, true);

    // Move YouTube (google_youtube) -> Node B: MUST detect conflict with Google TV (and NOT touch Play Store!)
    const preview = store.previewAppTargetNodeAssignment('cand_027_youtube', 'node_b', 'Node-B');
    assert.equal(preview.hasConflict, true);
    assert.equal(preview.overlappingApps.length, 1);
    assert.equal(preview.overlappingApps[0].stableId, 'cand_109_googletv');
    assert.deepEqual(preview.overlappingApps[0].sharedServiceIds, ['google_youtube']);
    assert.deepEqual(preview.overlappingApps[0].unaffectedServiceIds, ['google_play']);
    assert.ok(preview.overlappingApps[0].partialImpactNoteZh.includes('Node-A'));

    // Unconfirmed write MUST be blocked
    const unconfirmed = store.setAppTargetNode('cand_027_youtube', 'node_b', 'Node-B', SELF, false);
    assert.equal(unconfirmed.ok, false);
    assert.equal(unconfirmed.requiresConfirmation, true);

    // Stale conflict snapshot hash MUST be refused
    const stale = store.setAppTargetNode('cand_027_youtube', 'node_b', 'Node-B', SELF, true, 'stale_hash');
    assert.equal(stale.ok, false);
    assert.equal(stale.requiresConfirmation, true);

    // Persist failure MUST roll back 100%
    storage.failWrites = true;
    const failSave = store.setAppTargetNode('cand_027_youtube', 'node_b', 'Node-B', SELF, true, preview.conflictSnapshotHash);
    assert.equal(failSave.ok, false);
    storage.failWrites = false;
    assert.equal(store.getAppTargetProfileId('cand_105_googleplayshangdian'), 'node_a');
    assert.equal(store.getAppTargetProfileId('cand_109_googletv'), 'node_a');

    // Confirmed write with fresh hash succeeds and splits google_play=node_a vs google_youtube=node_b!
    const committed = store.setAppTargetNode('cand_027_youtube', 'node_b', 'Node-B', SELF, true, preview.conflictSnapshotHash);
    assert.equal(committed.ok, true);
    assert.equal(store.getAppTargetProfileId('cand_105_googleplayshangdian'), 'node_a', 'Play Store MUST stay on Node A!');
    assert.equal(store.getAppTargetProfileId('cand_027_youtube'), 'node_b', 'YouTube MUST move to Node B');
    assert.equal(store.getAppTargetProfileId('cand_109_googletv'), '', 'Split multi-service app returns empty uniform id');
    assert.ok(store.getAppTargetProfileName('cand_109_googletv').includes('Node-A'));
    assert.ok(store.getAppTargetProfileName('cand_109_googletv').includes('Node-B'));
    assert.deepEqual(store.getRawServiceNodeBindingKeys(), ['google_play=node_a', 'google_youtube=node_b']);

    // Compile real sing-box config and verify DNS & route rules send play -> node_a and youtube -> node_b!
    const mkProf = (id, label, ip) => ({
      profileId: id,
      label: label,
      protocol: 'vless',
      server: ip,
      serverPort: 443,
      credential: '11111111-1111-4111-8111-111111111111',
      tlsEnabled: true,
      serverName: 'example.com',
      cipherMethod: '',
      alterId: 0,
      reality: { publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', shortId: 'abcd', fingerprint: 'chrome', flow: 'xtls-rprx-vision' }
    });
    const bindings = store.getServiceNodeBindings();
    const built = ProfileConfigManagerMod.ProfileConfigManager.buildSingBoxConfig(
      mkProf('primary', 'Primary', '203.0.113.1'),
      { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true, directDnsServerIp: '223.5.5.5' },
      { tunAddressCidr: '172.19.0.1/30', mtu: 1500, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'] },
      {
        routingPolicy: 'overseas_proxy',
        enabledServiceIds: store.getEffectiveExplicitServiceIds(),
        userDirectDomains: [],
        userProxyDomains: [],
        serviceOutboundAssignments: bindings.map((b) => ({
          serviceId: b.serviceId,
          profileId: b.profileId,
          profileName: b.profileName,
          outboundTag: b.outboundTag,
          dnsServerTag: b.dnsServerTag
        }))
      },
      undefined,
      '',
      '',
      [
        { profileId: 'node_a', outboundTag: bindings.find((b) => b.serviceId === 'google_play').outboundTag, dnsServerTag: bindings.find((b) => b.serviceId === 'google_play').dnsServerTag, profile: mkProf('node_a', 'Node-A', '203.0.113.2') },
        { profileId: 'node_b', outboundTag: bindings.find((b) => b.serviceId === 'google_youtube').outboundTag, dnsServerTag: bindings.find((b) => b.serviceId === 'google_youtube').dnsServerTag, profile: mkProf('node_b', 'Node-B', '203.0.113.3') }
      ]
    );
    assert.equal(built.valid, true, built.validation.errors.join('; '));
    const cfg = JSON.parse(built.configJson);
    const playOutTag = bindings.find((b) => b.serviceId === 'google_play').outboundTag;
    const ytOutTag = bindings.find((b) => b.serviceId === 'google_youtube').outboundTag;
    assert.notEqual(playOutTag, ytOutTag);
    assert.ok(cfg.route.rules.some((r) => r.outbound === playOutTag));
    assert.ok(cfg.route.rules.some((r) => r.outbound === ytOutTag));
    assert.ok(cfg.dns.rules.some((r) => r.server === bindings.find((b) => b.serviceId === 'google_play').dnsServerTag));
    assert.ok(cfg.dns.rules.some((r) => r.server === bindings.find((b) => b.serviceId === 'google_youtube').dnsServerTag));

    // Deleting Node A MUST flag both Play Store and Google TV as referencing Node A!
    const refsA = store.getAppsReferencingProfiles(['node_a']);
    assert.ok(refsA.includes('Google Play 商店'));
    assert.ok(refsA.includes('Google TV'));
  });
});
