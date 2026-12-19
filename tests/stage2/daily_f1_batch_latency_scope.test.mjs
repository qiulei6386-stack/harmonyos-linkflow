// Daily feature 1: "test this subscription" must cover EVERY saved node of that subscription.
// The profiles list handed to ProfilesTabView is already narrowed by the search box and the
// "reachable only" filter, so taking the subscription's nodes from it silently skipped untested and
// previously failed nodes (exactly the ones that most need a re-test).
// - Subscription scope = all saved nodes of that source, de-duplicated by id.
// - Filtered scope = what the list currently shows, de-duplicated by id.
// - Both entries are labelled with their own count; concurrency cap and cancel keep working.
// Synthetic nodes and a fake probe only: no sockets, no real hosts.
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
let BatchMod;
let LocaleMod;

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

function node(profileId, sourceId) {
  return { profileId, sourceId, name: profileId };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f1-'));
  const done = new Set();
  transpileClosure('core/BatchLatencyTestCoordinator.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  BatchMod = await import(pathToFileURL(path.join(tmpDir, 'core/BatchLatencyTestCoordinator.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 1: batch latency test scope', () => {
  const allSaved = [
    node('a1', 'sub_a'),
    node('a2', 'sub_a'),
    node('m1', ''),
    node('a3', 'sub_a'),
    node('b1', 'sub_b'),
    node('a4', 'sub_a'),
    node('a2', 'sub_a'),
    node('a5', 'sub_a')
  ];
  // What the list shows after "reachable only": the untested / failed a3..a5 are filtered out.
  const filtered = [node('a1', 'sub_a'), node('a2', 'sub_a'), node('a1', 'sub_a')];

  it('subscription scope covers every saved node of that subscription, de-duplicated, ignoring list filters', () => {
    assert.equal(typeof BatchMod.BatchLatencyScope, 'function', 'BatchLatencyScope must exist');
    assert.deepEqual(
      BatchMod.BatchLatencyScope.collectSourceProfileIds(allSaved, 'sub_a'),
      ['a1', 'a2', 'a3', 'a4', 'a5']
    );
    assert.deepEqual(BatchMod.BatchLatencyScope.collectSourceProfileIds(allSaved, 'sub_b'), ['b1']);
    assert.deepEqual(BatchMod.BatchLatencyScope.collectSourceProfileIds(allSaved, 'sub_missing'), []);
    // An empty source id never means "every manual node".
    assert.deepEqual(BatchMod.BatchLatencyScope.collectSourceProfileIds(allSaved, ''), []);
  });

  it('filtered scope is exactly what the list shows, de-duplicated', () => {
    assert.deepEqual(BatchMod.BatchLatencyScope.collectFilteredProfileIds(filtered), ['a1', 'a2']);
    assert.deepEqual(BatchMod.BatchLatencyScope.collectFilteredProfileIds([]), []);
  });

  it('a subscription run probes the untested and failed nodes too, within the concurrency cap, and can be cancelled', async () => {
    const ids = BatchMod.BatchLatencyScope.collectSourceProfileIds(allSaved, 'sub_a');
    const targets = ids.map((id) => ({ profileId: id, label: id, sourceId: 'sub_a' }));
    const coordinator = new BatchMod.BatchLatencyTestCoordinator(3);
    const probed = [];
    let inFlight = 0;
    let peak = 0;
    const progress = await coordinator.runBatch(
      targets,
      'sub_a',
      async (pid) => {
        inFlight += 1;
        peak = Math.max(peak, inFlight);
        await new Promise((resolve) => setTimeout(resolve, 5));
        inFlight -= 1;
        probed.push(pid);
        return pid === 'a3' || pid === 'a4'
          ? { reachable: false, latencyMs: -1, timedOut: false, errorMessage: 'synthetic failure' }
          : { reachable: true, latencyMs: 42 };
      },
      () => {},
      () => {}
    );
    assert.equal(progress.totalCount, 5);
    assert.deepEqual(probed.slice().sort(), ['a1', 'a2', 'a3', 'a4', 'a5']);
    assert.equal(progress.reachableCount, 3);
    assert.equal(progress.failedCount, 2);
    assert.ok(peak <= 3, `concurrency cap exceeded: ${peak}`);

    const second = new BatchMod.BatchLatencyTestCoordinator(3);
    let started = 0;
    const pending = second.runBatch(
      targets,
      'sub_a',
      async (_pid, _runId, cancelToken) => {
        started += 1;
        await new Promise((resolve) => {
          const timer = setTimeout(resolve, 200);
          if (cancelToken !== undefined) {
            cancelToken.onCancel(() => {
              clearTimeout(timer);
              resolve();
            });
          }
        });
        return { reachable: true, latencyMs: 10 };
      },
      () => {},
      () => {}
    );
    await new Promise((resolve) => setTimeout(resolve, 10));
    second.cancel('user_cancelled');
    const cancelled = await pending;
    assert.equal(cancelled.cancelled, true);
    assert.ok(started <= 3, 'cancel must stop further probes from starting');
    assert.equal(cancelled.reachableCount, 0, 'results arriving after cancel are discarded');
  });

  it('the profiles page takes the subscription scope from all saved nodes and labels both entries with their own count', () => {
    const view = readEts('ui/ProfilesTabView.ets');
    assert.match(view, /@Prop allSavedProfiles: Array<StoredProfileMeta> = \[\];/);
    assert.match(
      view,
      /private getProfileIdsForSubscription\(sourceId: string\): Array<string> \{\s*return BatchLatencyScope\.collectSourceProfileIds\(this\.allSavedProfiles, sourceId\);\s*\}/
    );
    assert.match(
      view,
      /private getCurrentVisibleProfileIds\(\): Array<string> \{\s*return BatchLatencyScope\.collectFilteredProfileIds\(this\.profiles\);\s*\}/
    );
    assert.ok(view.includes('this.t().profilesTestSubscriptionCount'), 'subscription entry must use its own counted label');
    assert.ok(view.includes('this.t().profilesTestFilteredCount'), 'filtered entry must use its own counted label');
    assert.ok(view.includes('Button(this.subscriptionTestLabel(sub.sourceId))'), 'each subscription has its own counted entry');
    assert.ok(view.includes('Text(this.filteredTestLabel())'), 'the batch button states how many filtered nodes it covers');
    assert.ok(
      view.includes('this.onStartBatchLatencyTest(this.getCurrentVisibleProfileIds(), this.t().profilesTestFilteredScope)'),
      'the filtered run is named after the filter, not after the whole page'
    );
    assert.ok(!view.includes("Button('测本组')"), 'the old unlabelled subscription button must be gone');

    const index = readEts('pages/Index.ets');
    assert.ok(index.includes('allSavedProfiles: this.allSavedNodes'), 'Index must hand the unfiltered node list to the profiles page');
  });

  it('all three locales carry the counted labels and the scope hints', () => {
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const bundle = LocaleMod.LocaleManager.getBundle(pref);
      for (const key of ['profilesTestSubscriptionCount', 'profilesTestFilteredCount']) {
        assert.equal(typeof bundle[key], 'string', `${pref}.${key}`);
        assert.ok(bundle[key].includes('{n}'), `${pref}.${key} must carry the count placeholder`);
      }
      for (const key of ['profilesTestSubscriptionHint', 'profilesTestFilteredHint', 'profilesTestFilteredScope']) {
        assert.ok(typeof bundle[key] === 'string' && bundle[key].length > 0, `${pref}.${key}`);
      }
    }
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    assert.equal(LocaleMod.LocaleManager.fillCount(zh.profilesTestSubscriptionCount, 5), '测本订阅 5 个');
    assert.equal(LocaleMod.LocaleManager.fillCount(zh.profilesTestFilteredCount, 2), '测当前筛选 2 个');
  });
});
