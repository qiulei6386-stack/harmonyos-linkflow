// Batch 1 Regression Suite (deferred execution until real-device verification window):
// 1. Container host checkbox / additive mode MUST preserve existing selected apps (e.g. Huawei Browser),
//    explicitly separate 'add_to_current' vs 'only_this_container' with preview & zero-side-effect cancel.
// 2. Mixed non-container scope (e.g. Huawei Browser + 卓易通) MUST refuse host-exclusive global_proxy.
// 3. Shared-service / shared-domain dedicated node conflicts (YouTube / YouTube Music / Google TV sharing
//    google_youtube) MUST detect real service/domain overlap, refuse silent last-write-wins overwrite until
//    explicit user confirmation, synchronize effective node across all co-sharing apps, and never diverge
//    between UI display and compiled sing-box serviceNodeBindings.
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
  constructor() { this.map = new Map(); }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, value) { this.map.set(key, value); return true; }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteFile(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-batch1-split-'));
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
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 1: Container Host Additive vs Replace-Only & Mixed-List Guard', () => {
  it('defaults to preserving Huawei Browser when adding a container host and blocks host-only global_proxy on mixed lists', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const selfBundle = 'com.linkflow.app';

    // Default starts with Huawei Browser
    assert.deepEqual(store.getSelectedBundles(), ['com.huawei.hmos.browser']);

    // Preview additive add -> keeps Huawei Browser + adds 卓易通
    const addPrev = store.previewContainerHostAction('droitong', 'add_to_current', null, selfBundle);
    assert.equal(addPrev.canApply, true);
    assert.equal(addPrev.willReplaceExistingApps, false);
    assert.equal(addPrev.removedAppNames.length, 0);
    assert.ok(addPrev.nextAppNames.includes('华为浏览器'));
    assert.ok(addPrev.nextAppNames.includes('卓易通'));

    // Applying additive container selection preserves Huawei Browser
    const addRes = store.selectContainerHostPreset('droitong', true, null, false, selfBundle);
    assert.equal(addRes.ok, true);
    assert.ok(store.getSelectedBundles().includes('com.huawei.hmos.browser'));
    assert.ok(store.getSelectedBundles().includes('com.droi.tong'));

    // Mixed list MUST refuse host-exclusive global_proxy (cannot silently switch browser to global_proxy)
    const mixedPrev = store.previewContainerHostAction('droitong', 'add_to_current', 'global_proxy', selfBundle);
    assert.equal(mixedPrev.canApply, false);
    assert.equal(mixedPrev.isMixedNonContainerScope, true);
    assert.ok(mixedPrev.blockedReasonZh.includes('非容器应用'));

    const mixedRes = store.selectContainerHostPreset('droitong', true, 'global_proxy', false, selfBundle);
    assert.equal(mixedRes.ok, false);
    assert.equal(store.getRoutingPolicy(), 'overseas_proxy', 'Refused mixed-list global_proxy must not mutate routingPolicy');

    // Explicit 'only_this_container' previews removing Huawei Browser and allows host-exclusive global_proxy
    const onlyPrev = store.previewContainerHostAction('droitong', 'only_this_container', 'global_proxy', selfBundle);
    assert.equal(onlyPrev.canApply, true);
    assert.equal(onlyPrev.willReplaceExistingApps, true);
    assert.ok(onlyPrev.removedAppNames.includes('华为浏览器'));
    assert.deepEqual(onlyPrev.nextAppNames, ['卓易通']);

    // Cancel leaves state untouched (preview did not mutate!)
    assert.ok(store.getSelectedBundles().includes('com.huawei.hmos.browser'));

    // Explicit confirmed replace applies cleanly
    const onlyRes = store.selectContainerHostPreset('droitong', true, 'global_proxy', true, selfBundle);
    assert.equal(onlyRes.ok, true);
    assert.deepEqual(store.getSelectedBundles(), ['com.droi.tong']);
    assert.equal(store.getRoutingPolicy(), 'global_proxy');
  });
});

describe('Batch 1: Shared-Service / Shared-Domain Per-App Node Conflict Detection & Effective Sync', () => {
  it('blocks silent overwrite across YouTube & YouTube Music (google_youtube), requires confirmation, and synchronizes UI + bindings', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const selfBundle = 'com.linkflow.app';

    // 1. Set YouTube -> US Node A (no prior conflict)
    const first = store.setAppTargetNode('cand_027_youtube', 'node_us', 'US-Node-A', selfBundle, false);
    assert.equal(first.ok, true);
    assert.equal(store.getAppTargetProfileId('cand_027_youtube'), 'node_us');

    // 2. Preview assigning YouTube Music -> SG Node B -> detects google_youtube & youtube.com overlap with YouTube!
    const preview = store.previewAppTargetNodeAssignment('cand_028_youtubemusic', 'node_sg', 'SG-Node-B');
    assert.equal(preview.hasConflict, true);
    assert.ok(preview.overlappingApps.some((o) => o.stableId === 'cand_027_youtube'));
    assert.ok(preview.sharedServiceIds.includes('google_youtube'));
    assert.ok(preview.coSharingCatalogApps.includes('YouTube'));
    assert.ok(preview.cannotSeparateNoticeZh.includes('共用服务会按服务粒度同步走同一节点'));
    assert.ok(preview.cannotSeparateNoticeZh.includes('未共用的其他服务保持原出口不变'));

    // 3. Unconfirmed write MUST fail closed without overwriting YouTube!
    const blocked = store.setAppTargetNode('cand_028_youtubemusic', 'node_sg', 'SG-Node-B', selfBundle, false);
    assert.equal(blocked.ok, false);
    assert.equal(blocked.requiresConfirmation, true);
    assert.equal(store.getAppTargetProfileId('cand_027_youtube'), 'node_us');

    // 4. Confirmed overwrite synchronizes BOTH YouTube and YouTube Music to SG Node B (zero UI/routing divergence!)
    assert.ok(preview.conflictSnapshotHash);
    const confirmed = store.setAppTargetNode('cand_028_youtubemusic', 'node_sg', 'SG-Node-B', selfBundle, true, preview.conflictSnapshotHash);
    assert.equal(confirmed.ok, true);
    assert.equal(store.getAppTargetProfileId('cand_027_youtube'), 'node_sg');
    assert.equal(store.getAppTargetProfileId('cand_028_youtubemusic'), 'node_sg');
    assert.equal(store.getAppTargetProfileName('cand_027_youtube'), 'SG-Node-B');
    assert.equal(store.getAppTargetProfileName('cand_028_youtubemusic'), 'SG-Node-B');

    const bindings = store.getServiceNodeBindings();
    const ytBinding = bindings.find((b) => b.serviceId === 'google_youtube');
    assert.ok(ytBinding !== undefined);
    assert.equal(ytBinding.profileId, 'node_sg');
  });
});
