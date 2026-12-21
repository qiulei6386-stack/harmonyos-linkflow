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
let ProfileStoreMod;
let SecureVaultMod;

class MemoryVaultBackend {
  constructor() {
    this.available = true;
    this.items = new Map();
  }
  isAvailable() { return this.available; }
  putSecret(alias, secretUtf8) {
    this.items.set(alias, secretUtf8);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    if (!this.items.has(alias)) {
      return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    }
    return { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

function makeCand(label, server, port, uuid) {
  return {
    displayName: label,
    regionTag: 'SG',
    dedupHash: `${server}:${port}:${uuid.slice(0, 8)}`,
    profile: {
      profileId: '',
      label,
      protocol: 'vless',
      server,
      serverPort: port,
      credential: uuid,
      tlsEnabled: true,
      serverName: 'edge.example.com',
      cipherMethod: 'none',
      alterId: 0
    }
  };
}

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
    return this.writeTextAtomic(key, value);
  }
  writeTextAtomic(key, value) {
    this.writeCount += 1;
    if (this.failWrites) {
      return false;
    }
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
  remove(key) {
    return this.deleteKey(key);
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
    'core/LocaleManager.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/SecureCredentialVault.ets',
    'core/ProfileStore.ets',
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
  SecureVaultMod = await import(pathToFileURL(path.join(tmpDir, 'core/SecureCredentialVault.mjs')).href);
  ProfileStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileStore.mjs')).href);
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

  for (const removeSource of [false, true]) {
    it('does not silently pick an unrelated node after removing the selected ' +
      (removeSource ? 'subscription' : 'node'), () => {
      const storage = new CountingFailingStorage();
      const vault = new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend());
      const open = () => new ProfileStoreMod.ProfileStore(storage, vault);
      const store = open();
      const a = makeCand('A', '192.0.2.1', 443, '00000000-0000-4000-8000-000000000001');
      const b = makeCand('B', '192.0.2.2', 443, '00000000-0000-4000-8000-000000000002');
      assert.ok(store.commitSubscriptionImport('A', 'https://example.org/demo', false, [a]).ok);
      const first = store.getSelectedProfileMeta();
      assert.ok(first && first.sourceId);
      assert.ok(store.commitCandidates([b], 'single_uri').ok);
      const remove = () => removeSource ? store.deleteSubscriptionSourceDetailed(first.sourceId) :
        store.deleteProfileDetailed(first.profileId);
      storage.failWrites = true;
      assert.equal(remove().ok, false);
      assert.equal(store.getSelectedProfileId(), first.profileId);
      storage.failWrites = false;
      assert.equal(remove().ok, true);
      for (const instance of [store, open()]) {
        assert.equal(instance.getProfileCount(), 1);
        assert.equal(instance.getSelectedProfileId(), '');
        assert.equal(instance.resolveSelectedProfileForConnect().errorCode, 'ERR_NO_PROFILE_SELECTED');
      }
      const remaining = store.listProfiles('', 'recent', false)[0];
      assert.ok(store.selectProfile(remaining.profileId));
      assert.equal(open().getSelectedProfileId(), remaining.profileId);
    });
  }

  it('keeps node A selected and leaves B unused when writing the selection fails', () => {
    const storage = new CountingFailingStorage();
    const vault = new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend());
    const open = () => new ProfileStoreMod.ProfileStore(storage, vault);
    const store = open();
    for (const i of [1, 2]) {
      const candidate = makeCand('Profile-' + i, '192.0.2.' + i, 443, '00000000-0000-4000-8000-00000000000' + i);
      assert.ok(store.commitCandidates([candidate], 'single_uri').ok);
    }
    const before = store.getSelectedProfileId();
    const target = store.listProfiles('', 'recent', false).find(meta => meta.profileId !== before);
    assert.ok(before && target);
    storage.failWrites = true;
    assert.equal(store.selectProfile(target.profileId), false);
    assert.equal(store.getSelectedProfileId(), before);
    assert.equal(store.getProfileMeta(target.profileId).lastUsedAtMs, target.lastUsedAtMs);
    assert.equal(open().getSelectedProfileId(), before);
    storage.failWrites = false;
    assert.ok(store.selectProfile(target.profileId));
    assert.equal(open().getSelectedProfileId(), target.profileId);
  });

  it('never silently switches selectedProfileId when importing single or deduped node B while node A is already selected', () => {
    const storage = new CountingFailingStorage();
    const vault = new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend());
    const pStore = new ProfileStoreMod.ProfileStore(storage, vault);

    const candA = makeCand('Node-A', '203.0.113.10', 443, '11111111-1111-4111-8111-111111111111');
    const candB = makeCand('Node-B', '203.0.113.11', 443, '22222222-2222-4222-8222-222222222222');

    // First import when no node is selected selects A
    const rA = pStore.commitCandidates([candA], 'single_uri');
    assert.equal(rA.ok, true);
    const idA = pStore.getSelectedProfileId();
    assert.ok(idA.length > 0);

    // Single import of B (even with default autoSelectFirst=true) MUST NOT switch away from A!
    const rB = pStore.commitCandidates([candB], 'single_uri');
    assert.equal(rB.ok, true);
    assert.equal(pStore.getSelectedProfileId(), idA, 'importing B must keep selectedProfileId pinned to A');

    // Batch import containing duplicate A + new C (deduped to 1 new item) with autoSelectFirst=false also keeps A!
    const candC = makeCand('Node-C', '203.0.113.12', 443, '33333333-3333-4333-8333-333333333333');
    const rBatch = pStore.commitCandidates([candA, candC], 'offline_body', '', false);
    assert.equal(rBatch.ok, true);
    assert.equal(rBatch.importedCount, 1);
    assert.equal(pStore.getSelectedProfileId(), idA, 'deduped batch import must keep selectedProfileId pinned to A');
  });

  it('detects and scrubs deleted profile references inside preManualPresetSnapshot and preserves undo snapshot if revert persist fails', () => {
    const storage = new CountingFailingStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);

    // 1. Bind YouTube to node-B, then make a manual preset edit so preManualPresetSnapshot captures node-B!
    assert.equal(store.setAppTargetNode('cand_027_youtube', 'node-B', 'JP-B', SELF_BUNDLE, true).ok, true);
    assert.equal(store.toggleManualPresetApp('cand_133_zhuoyitong', true, false, SELF_BUNDLE).ok, true);
    assert.equal(store.hasPreManualPresetSnapshot(), true);

    // 2. Rebind active YouTube to node-A -> active store no longer references node-B, ONLY preManualPresetSnapshot does!
    assert.equal(store.setAppTargetNode('cand_027_youtube', 'node-A', 'SG-A', SELF_BUNDLE, true).ok, true);
    assert.equal(store.getAppsReferencingProfiles(['node-B']).length, 0);
    assert.equal(
      store.hasAnyProfileReferences(['node-B']),
      true,
      'hasAnyProfileReferences MUST detect deleted profile references still stored in preManualPresetSnapshot'
    );

    // 3. Delete node-B -> clearDeletedProfileAssignmentsDetailed scrubs preManualPresetSnapshot too!
    const cleanRes = store.clearDeletedProfileAssignmentsDetailed(['node-B'], SELF_BUNDLE);
    assert.equal(cleanRes.ok, true);
    assert.equal(store.hasAnyProfileReferences(['node-B']), false);

    // 4. Fail storage write during 1-click undo -> MUST return ok=false AND keep preManualPresetSnapshot for retry!
    storage.failWrites = true;
    const failUndo = store.revertManualPresetChanges(SELF_BUNDLE);
    assert.equal(failUndo.ok, false, 'revertManualPresetChanges MUST NOT claim ok=true on persist failure');
    assert.equal(store.hasPreManualPresetSnapshot(), true, 'undo snapshot MUST be preserved for retry when persist fails');

    // 5. Retry undo after storage recovers -> succeeds cleanly and NEVER resurrects deleted node-B!
    storage.failWrites = false;
    const okUndo = store.revertManualPresetChanges(SELF_BUNDLE);
    assert.equal(okUndo.ok, true);
    assert.equal(store.hasPreManualPresetSnapshot(), false);
    const snapAfterUndo = store.captureEditableSnapshot();
    assert.equal(
      snapAfterUndo.serviceNodeOverrides.some((o) => o.profileId === 'node-B'),
      false,
      '1-click undo MUST NEVER resurrect deleted node-B binding'
    );
  });

  it('static wiring verifies Index protects running session primary/extra nodes, separates Home display, unconditionally scrubs snapshots, and re-verifies shared-node candidates', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const profilesSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    assert.ok(indexSrc.includes('getRunningSessionPrimaryProfileId()'));
    assert.ok(indexSrc.includes('getRunningSessionProtectedProfileIds()'));
    assert.ok(indexSrc.includes('clearDeletedProfileAssignmentsDetailed('));
    assert.ok(indexSrc.includes('SplitTunnelStore.scrubDeletedProfilesInSnapshot(this.appliedSplitSnapshot'));
    assert.ok(indexSrc.includes('this.profileStore.resolveProfileForConnect(targetPid)'));
    assert.ok(indexSrc.includes('this.pendingSharedNodeTargetUpdatedAtMs'));
    assert.ok(indexSrc.includes('getProfileReferencedApps:'));
    assert.ok(indexSrc.includes('getSubscriptionReferencedApps:'));
    assert.ok(profilesSrc.includes('this.getProfileReferencedApps(item.profileId)'));
    assert.ok(profilesSrc.includes('this.getSubscriptionReferencedApps(sub.sourceId)'));
  });
});
