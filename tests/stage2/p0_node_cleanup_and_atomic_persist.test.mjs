// P0 #3 regression suite:
// - Deleting a dedicated node / subscription / subscription-removed node clears BOTH `appExceptions`
//   and authoritative `serviceNodeOverrides`, plus confirmed/undo/applied snapshots, so restart or
//   undo NEVER resurrects `ERR_ASSIGNED_NODE_MISSING`.
// - Preserves unrelated service bindings (Google TV/Play on A, YouTube on B -> delete B keeps A intact)
//   and NEVER silently converts deleted-node apps to direct.
// - First dedicated node binding (`setAppTargetNode`) and container selection (`selectContainerHostPreset`)
//   construct candidate state, validate, persist ONCE atomically, and roll back 100% on write failure.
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
const SELF_BUNDLE = 'com.linkflow.client.demo';

let tmpDir = '';
let ProbeModels;
let SplitTunnelStoreMod;

class CountingFailingStorage {
  constructor() {
    this.map = new Map();
    this.writeCount = 0;
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeText(key, value) {
    this.writeCount += 1;
    if (this.failWrites) {
      return false;
    }
    this.map.set(key, value);
    return true;
  }
  remove(key) {
    this.map.delete(key);
    return true;
  }
}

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-node-cleanup-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitTunnelStore.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 #3: Deleted-node service cleanup & single-persist atomic transactions', () => {
  it('deletes Node B from Google TV/Play=A + YouTube=B, preserves A, keeps VPN policy, and prevents restart/undo resurrection', () => {
    const storage = new CountingFailingStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);

    // Google Play + Google TV on Node A, YouTube on Node B
    assert.equal(store.setAppTargetNode('cand_105_googleplayshangdian', 'node-a', 'Node-A', SELF_BUNDLE, true).ok, true);
    assert.equal(store.setAppTargetNode('cand_109_googletv', 'node-a', 'Node-A', SELF_BUNDLE, true).ok, true);
    assert.equal(store.setAppTargetNode('cand_027_youtube', 'node-b', 'Node-B', SELF_BUNDLE, true).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    // Also capture a running-session snapshot and a manual-preset undo snapshot that still held node-b
    const runningSnap = store.captureEditableSnapshot();
    assert.equal(store.toggleManualPresetApp('cand_133_zhuoyitong', true, false, SELF_BUNDLE).ok, true);

    // Preview impacted apps before deletion
    const referenced = store.getAppsReferencingProfiles(['node-b']);
    assert.ok(referenced.includes('YouTube'));
    assert.ok(referenced.includes('Google TV'));
    assert.equal(referenced.includes('Google Play 商店'), false);

    // Delete Node B cleanly
    const writesBeforeCleanup = storage.writeCount;
    const cleanupRes = store.clearDeletedProfileAssignmentsDetailed(['node-b'], SELF_BUNDLE);
    assert.equal(cleanupRes.ok, true);
    assert.equal(cleanupRes.persisted, true);
    assert.deepEqual(cleanupRes.clearedServiceIds, ['google_youtube']);
    assert.equal(storage.writeCount - writesBeforeCleanup, 1, 'cleanup must persist exactly once');

    // Authoritative serviceNodeOverrides & bindings MUST retain google_play -> node-a and drop google_youtube -> node-b
    const bindings = store.getServiceNodeBindings();
    assert.equal(bindings.length, 1);
    assert.equal(bindings[0].serviceId, 'google_play');
    assert.equal(bindings[0].profileId, 'node-a');
    assert.equal(store.hasAnyProfileReferences(['node-b']), false);

    // YouTube MUST stay force_vpn (follow primary), NEVER switched to force_direct or auto!
    const ytEx = store.getAppExceptions().find((e) => e.stableId === 'cand_027_youtube');
    assert.ok(ytEx);
    assert.equal(ytEx.policy, 'force_vpn');
    assert.equal(ytEx.targetProfileId, '');

    // Play Store MUST keep node-a intact!
    assert.equal(store.getAppTargetProfileId('cand_105_googleplayshangdian'), 'node-a');

    // Cold reload from storage MUST NOT resurrect node-b
    const reloaded = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    assert.equal(reloaded.hasAnyProfileReferences(['node-b']), false);
    assert.equal(reloaded.getServiceNodeBindings().length, 1);
    assert.equal(reloaded.getServiceNodeBindings()[0].serviceId, 'google_play');
    assert.equal(reloaded.getServiceNodeBindings()[0].profileId, 'node-a');

    // Reverting manual preset undo snapshot MUST NOT resurrect node-b
    assert.equal(store.revertManualPresetChanges(SELF_BUNDLE).ok, true);
    assert.equal(store.hasAnyProfileReferences(['node-b']), false);
    assert.equal(store.getServiceNodeBindings().find((b) => b.profileId === 'node-b'), undefined);
    assert.equal(store.getServiceNodeBindings().find((b) => b.serviceId === 'google_play')?.profileId, 'node-a');

    // Scrubbing running appliedSplitSnapshot removes node-b while keeping node-a
    assert.equal(SplitTunnelStoreMod.SplitTunnelStore.scrubDeletedProfilesInSnapshot(runningSnap, ['node-b']), true);
    assert.equal(runningSnap.serviceNodeOverrides.find((o) => o.profileId === 'node-b'), undefined);
    assert.equal(runningSnap.serviceNodeOverrides.find((o) => o.serviceId === 'google_play')?.profileId, 'node-a');
  });

  it('persists ONCE for first dedicated binding and container selection, and rolls back 100% when storage write fails', () => {
    const storage = new CountingFailingStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);

    // 1. First dedicated binding (cand_079_googlephotos has no prior exception) -> MUST persist ONCE!
    const w0 = storage.writeCount;
    const firstBind = store.setAppTargetNode('cand_079_googlephotos', 'node-sg', 'SG-Node', SELF_BUNDLE, true);
    assert.equal(firstBind.ok, true);
    assert.equal(storage.writeCount - w0, 1, 'first dedicated binding must perform exactly one persist write');

    // Now fail persist on another first dedicated binding -> ZERO partial appException or override left behind!
    storage.failWrites = true;
    const failBind = store.setAppTargetNode('cand_020_reddit', 'node-us', 'US-Node', SELF_BUNDLE, true);
    assert.equal(failBind.ok, false);
    assert.equal(store.getAppExceptions().find((e) => e.stableId === 'cand_020_reddit'), undefined);
    assert.equal(store.getServiceNodeOverrides().find((o) => o.serviceId === 'reddit_core'), undefined);
    assert.equal(store.getServiceNodeOverrides().find((o) => o.serviceId === 'google_photos')?.profileId, 'node-sg');

    // 2. Container host selection with routingPolicy -> MUST persist ONCE on success and roll back fully on failure!
    storage.failWrites = false;
    const w1 = storage.writeCount;
    const containerOk = store.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF_BUNDLE);
    assert.equal(containerOk.ok, true);
    assert.equal(storage.writeCount - w1, 1, 'selectContainerHostPreset with routingPolicy must persist exactly once');
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);
    assert.equal(store.getRoutingPolicy(), 'global_proxy');

    // Fail persist on switching container to easyabroad + overseas_proxy -> full rollback!
    storage.failWrites = true;
    const containerFail = store.selectContainerHostPreset('easyabroad', true, 'overseas_proxy', true, SELF_BUNDLE);
    assert.equal(containerFail.ok, false);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);
    assert.equal(store.getRoutingPolicy(), 'global_proxy');

    // 3. Failed persist during deleted-profile cleanup rolls back in-memory state cleanly
    const cleanupFail = store.clearDeletedProfileAssignmentsDetailed(['node-sg'], SELF_BUNDLE);
    assert.equal(cleanupFail.ok, false);
    assert.equal(cleanupFail.persisted, false);
    assert.equal(store.getServiceNodeOverrides().find((o) => o.serviceId === 'google_photos')?.profileId, 'node-sg');
  });

  it('static wiring verifies Index and ProfilesTabView preview affected apps and check detailed cleanup results', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const profilesSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    assert.ok(indexSrc.includes('clearDeletedProfileAssignmentsDetailed('));
    assert.ok(indexSrc.includes('SplitTunnelStore.scrubDeletedProfilesInSnapshot(this.appliedSplitSnapshot'));
    assert.ok(indexSrc.includes('getProfileReferencedApps:'));
    assert.ok(indexSrc.includes('getSubscriptionReferencedApps:'));
    assert.ok(profilesSrc.includes('this.getProfileReferencedApps(item.profileId)'));
    assert.ok(profilesSrc.includes('this.getSubscriptionReferencedApps(sub.sourceId)'));
  });
});
