// Daily feature 2: the split page's three "pick a node" entries share ONE searchable picker.
// - Filter by name / region keyword, by subscription, and by node favorites; ids and order stay stable.
// - "Follow the primary node" is always offered, whatever the filters say.
// - Latency state comes from ProfileStore.evaluateLatencyDisplayState only. A node that verified fine
//   earlier but whose port stopped answering later must show the RECENT failure, with the older value
//   marked as an old record; a port check is never presented as a verified exit.
// Synthetic nodes only.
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
let PickerMod;
let LocaleMod;
let zh;

function transpileClosure(entryRel, outRoot, done) {
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (done.has(rel)) {
      continue;
    }
    done.add(rel);
    const raw = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
    const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
    const rewritten = stripped.replace(/from\s+(['"])(\.[^'"]+)\1/g, (_m, q, spec) => {
      queue.push(`${path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec))}.ets`);
      return `from ${q}${spec}.mjs${q}`;
    });
    const outPath = path.join(outRoot, rel.replace(/\.ets$/, '.mjs'));
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, rewritten, 'utf8');
  }
}

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function meta(profileId, name, regionTag, sourceId, extra = {}) {
  return {
    profileId,
    name,
    regionTag,
    protocol: 'vless',
    maskedServer: 'ex***.example.com',
    serverPort: 443,
    tlsEnabled: true,
    hasReality: false,
    utlsFingerprint: '',
    flow: '',
    cipherMethod: 'none',
    alterId: 0,
    dedupHash: `hash_${profileId}`,
    sourceId,
    sourceKind: sourceId.length > 0 ? 'https_subscription' : 'single_uri',
    createdAtMs: 1000,
    updatedAtMs: 1000,
    lastUsedAtMs: 0,
    lastVerifiedLatencyMs: -1,
    isFavorite: false,
    ...extra
  };
}

const SUBS = [
  { sourceId: 'sub_a', name: 'Airport A', maskedHost: 'a***.example.com', hasSavedUrlInVault: true, lastUpdatedAtMs: 1, nodeCount: 3 },
  { sourceId: 'sub_b', name: 'Airport B', maskedHost: 'b***.example.com', hasSavedUrlInVault: true, lastUpdatedAtMs: 1, nodeCount: 1 }
];

function sampleNodes() {
  return [
    meta('p_hk1', 'Hong Kong 01', 'HK', 'sub_a', { isFavorite: true }),
    meta('p_us1', 'US West 01', 'US', 'sub_a'),
    meta('p_us2', 'us east 02', 'US', 'sub_b', { isFavorite: true }),
    meta('p_jp1', 'Tokyo Manual', 'JP', ''),
    meta('p_sg1', 'Singapore 01', 'SG', 'sub_a'),
    meta('p_us1', 'US West 01 duplicate id', 'US', 'sub_a')
  ];
}

function view(filterPatch = {}, primary = '', assigned = '', nodes = sampleNodes()) {
  const filter = { ...PickerMod.NodePickerModel.emptyFilter(), ...filterPatch };
  return PickerMod.NodePickerModel.buildView(nodes, SUBS, filter, primary, assigned, zh);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f2-'));
  const done = new Set();
  transpileClosure('core/NodePickerModel.ets', tmpDir, done);
  PickerMod = await import(pathToFileURL(path.join(tmpDir, 'core/NodePickerModel.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
  zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 2: shared searchable node picker', () => {
  it('lists every saved node once, in the given order, with stable ids', () => {
    const v = view();
    assert.deepEqual(v.rows.map((r) => r.profileId), ['p_hk1', 'p_us1', 'p_us2', 'p_jp1', 'p_sg1']);
    assert.equal(v.totalCount, 5);
    assert.equal(v.matchedCount, 5);
    assert.equal(v.filterActive, false);
  });

  it('filters by name or region keyword, case-insensitively, and every term must match', () => {
    assert.deepEqual(view({ keyword: 'us' }).rows.map((r) => r.profileId), ['p_us1', 'p_us2']);
    assert.deepEqual(view({ keyword: '  US   east ' }).rows.map((r) => r.profileId), ['p_us2']);
    assert.deepEqual(view({ keyword: 'jp' }).rows.map((r) => r.profileId), ['p_jp1'], 'region tag is searchable');
    const none = view({ keyword: 'nowhere' });
    assert.equal(none.rows.length, 0);
    assert.equal(none.matchedCount, 0);
    assert.equal(none.totalCount, 5, 'the total stays visible so an empty result is clearly a filter result');
    assert.equal(none.filterActive, true);
  });

  it('filters by subscription and by manually added nodes, and offers only sources that have nodes', () => {
    assert.deepEqual(view({ sourceId: 'sub_a' }).rows.map((r) => r.profileId), ['p_hk1', 'p_us1', 'p_sg1']);
    assert.deepEqual(view({ sourceId: 'sub_b' }).rows.map((r) => r.profileId), ['p_us2']);
    assert.deepEqual(
      view({ sourceId: PickerMod.NODE_PICKER_MANUAL_SOURCE }).rows.map((r) => r.profileId),
      ['p_jp1']
    );
    const sources = view().sources;
    assert.deepEqual(
      sources.map((s) => `${s.sourceId}:${s.nodeCount}`),
      [':5', 'sub_a:3', 'sub_b:1', `${PickerMod.NODE_PICKER_MANUAL_SOURCE}:1`]
    );
    assert.equal(sources[1].label, 'Airport A');
    // A subscription that was deleted meanwhile must not leave the list permanently empty.
    assert.equal(view({ sourceId: 'sub_deleted' }).rows.length, 5);
  });

  it('filters by node favorites and combines with the other filters', () => {
    assert.deepEqual(view({ favoritesOnly: true }).rows.map((r) => r.profileId), ['p_hk1', 'p_us2']);
    assert.deepEqual(view({ favoritesOnly: true, keyword: 'us' }).rows.map((r) => r.profileId), ['p_us2']);
    assert.deepEqual(view({ favoritesOnly: true, sourceId: 'sub_a' }).rows.map((r) => r.profileId), ['p_hk1']);
    assert.equal(view().favoriteCount, 2);
  });

  it('marks the primary node and the node currently assigned to this entry', () => {
    const v = view({}, 'p_hk1', 'p_us2');
    const byId = new Map(v.rows.map((r) => [r.profileId, r]));
    assert.equal(byId.get('p_hk1').isPrimary, true);
    assert.equal(byId.get('p_hk1').isAssigned, false);
    assert.equal(byId.get('p_us2').isAssigned, true);
    assert.equal(byId.get('p_us1').isPrimary, false);
    assert.ok(byId.get('p_us2').metaLabel.includes('Airport B'), 'the source is shown so same-named nodes can be told apart');
    assert.ok(byId.get('p_jp1').metaLabel.includes(zh.nodePickerManualSource));
  });

  it('caps the rendered rows but never hides the assigned node behind the cap', () => {
    const many = [];
    for (let i = 0; i < PickerMod.NODE_PICKER_MAX_ROWS + 25; i++) {
      many.push(meta(`p_${i}`, `Node ${i}`, 'US', 'sub_a'));
    }
    const assignedId = `p_${PickerMod.NODE_PICKER_MAX_ROWS + 20}`;
    const v = PickerMod.NodePickerModel.buildView(many, SUBS, PickerMod.NodePickerModel.emptyFilter(), '', assignedId, zh);
    assert.equal(v.rows.length, PickerMod.NODE_PICKER_MAX_ROWS);
    assert.equal(v.matchedCount, many.length);
    assert.equal(v.hiddenCount, 25);
    assert.ok(v.rows.some((r) => r.profileId === assignedId), 'the assigned node must stay visible');
  });

  it('shows a recent port failure instead of an older verified value, and marks the old value as old', () => {
    const node = meta('p_x', 'Stale Verified', 'US', 'sub_a', {
      lastVerifiedLatencyMs: 120,
      lastLatencySource: 'tunnel_verified',
      lastVerifiedCheckedAtMs: 10_000,
      lastLatencyCheckedAtMs: 10_000,
      lastLatencyReachable: true,
      lastTcpLatencyMs: -1,
      lastTcpCheckedAtMs: 20_000,
      lastTcpReachable: false
    });
    const text = PickerMod.NodePickerModel.describeLatency(node, zh);
    assert.equal(text.statusTone, 'error');
    assert.equal(text.statusLabel, zh.profilesLatencyTcpUnreachable);
    assert.ok(!text.statusLabel.includes('120'), 'the old verified value must not look current');
    assert.ok(text.staleNote.includes('120'), 'the old value is still shown, as an old record');
    assert.equal(text.staleNote, LocaleMod.LocaleManager.fillCount(zh.nodePickerStaleVerified, 120));
  });

  it('never presents a port check as a verified exit', () => {
    const tcpOnly = meta('p_t', 'Tcp Only', 'US', 'sub_a', {
      lastTcpLatencyMs: 45,
      lastTcpCheckedAtMs: 20_000,
      lastTcpReachable: true
    });
    const text = PickerMod.NodePickerModel.describeLatency(tcpOnly, zh);
    assert.equal(text.statusTone, 'neutral');
    assert.ok(text.statusLabel.includes('45'));
    assert.ok(text.statusLabel.includes(zh.profilesLatencyTcpOnlySub));
    assert.ok(!text.statusLabel.includes(zh.profilesLatencyVerifiedPrefix));
  });

  it('covers verified, failed-after-port-ok, legacy and untested states from the single shared evaluator', () => {
    const verified = meta('p_v', 'Verified', 'US', 'sub_a', {
      lastVerifiedLatencyMs: 88,
      lastLatencySource: 'tunnel_verified',
      lastVerifiedCheckedAtMs: 30_000,
      lastLatencyCheckedAtMs: 30_000,
      lastLatencyReachable: true
    });
    const v = PickerMod.NodePickerModel.describeLatency(verified, zh);
    assert.equal(v.statusTone, 'ok');
    assert.equal(v.statusLabel, `${zh.profilesLatencyVerifiedPrefix} 88 ms`);
    assert.equal(v.staleNote, '');

    const verifyFailedLater = meta('p_f', 'Verify Failed', 'US', 'sub_a', {
      lastLatencySource: 'tunnel_verified',
      lastVerifiedCheckedAtMs: 40_000,
      lastLatencyCheckedAtMs: 40_000,
      lastLatencyReachable: false,
      lastTcpLatencyMs: 50,
      lastTcpCheckedAtMs: 30_000,
      lastTcpReachable: true
    });
    const f = PickerMod.NodePickerModel.describeLatency(verifyFailedLater, zh);
    assert.equal(f.statusTone, 'error');
    assert.equal(f.statusLabel, zh.profilesLatencyUnreachable);
    assert.equal(f.staleNote, LocaleMod.LocaleManager.fillCount(zh.nodePickerStaleTcp, 50));

    const legacy = meta('p_l', 'Legacy', 'US', 'sub_a', { lastVerifiedLatencyMs: 200 });
    const l = PickerMod.NodePickerModel.describeLatency(legacy, zh);
    assert.equal(l.statusTone, 'warn');
    assert.ok(l.statusLabel.includes(zh.profilesLatencyLegacyReview));

    const untested = PickerMod.NodePickerModel.describeLatency(meta('p_u', 'Untested', 'US', 'sub_a'), zh);
    assert.equal(untested.statusTone, 'neutral');
    assert.equal(untested.statusLabel, zh.nodePickerUntested);
  });

  it('the split page renders all three entries through the one shared picker and keeps the stable-id callback', () => {
    const src = readEts('ui/SplitTunnelTabView.ets');
    assert.equal((src.match(/@Builder\s+private buildSharedNodePicker\(/g) ?? []).length, 1, 'exactly one shared picker builder');
    assert.equal((src.match(/this\.buildSharedNodePicker\(/g) ?? []).length, 3, 'all three entries use it');
    assert.equal(src.match(/ForEach\(\s*this\.availableNodes/g), null, 'no entry keeps its own unfiltered node list');
    assert.ok(!src.includes('node.lastVerifiedLatencyMs'), 'latency text must come from the shared evaluator, not raw fields');
    assert.ok(src.includes('NodePickerModel.buildView('), 'rows come from the shared model');
    assert.ok(src.includes('this.t().nodePickerFollowPrimaryTitle'), 'the follow-primary option is kept');
    assert.ok(src.includes('onPick(row.profileId, row.name)'), 'selection passes the stable profile id');
    assert.equal((src.match(/this\.onSetAppTargetNode\([a-zA-Z]+\.stableId, profileId, profileName\)/g) ?? []).length, 3);
    assert.match(src, /@Prop nodeSubscriptions: Array<StoredSubscriptionMeta> = \[\];/);

    const index = readEts('pages/Index.ets');
    assert.equal((index.match(/nodeSubscriptions: this\.subscriptions/g) ?? []).length, 1, 'the split page gets the saved subscriptions');
  });

  it('all three locales carry the picker copy', () => {
    const keys = [
      'nodePickerSearchPlaceholder', 'nodePickerAllSources', 'nodePickerManualSource', 'nodePickerFavoritesOnly',
      'nodePickerFollowPrimaryTitle', 'nodePickerFollowPrimaryDesc', 'nodePickerUseAction', 'nodePickerAssignedBadge',
      'nodePickerPrimaryBadge', 'nodePickerFavoriteBadge', 'nodePickerNoSavedNodes', 'nodePickerNoMatch',
      'nodePickerClearFilters', 'nodePickerMatchCount', 'nodePickerMoreHidden', 'nodePickerUntested',
      'nodePickerStaleVerified', 'nodePickerStaleTcp', 'nodePickerPickA11y', 'nodePickerFollowA11y'
    ];
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const bundle = LocaleMod.LocaleManager.getBundle(pref);
      for (const key of keys) {
        assert.ok(typeof bundle[key] === 'string' && bundle[key].length > 0, `${pref}.${key}`);
      }
      assert.ok(bundle.nodePickerStaleVerified.includes('{n}'), `${pref}.nodePickerStaleVerified`);
      assert.ok(bundle.nodePickerStaleTcp.includes('{n}'), `${pref}.nodePickerStaleTcp`);
      assert.ok(bundle.nodePickerMoreHidden.includes('{n}'), `${pref}.nodePickerMoreHidden`);
    }
  });
});
