// Daily feature 7: automatic switch to a backup node when the current node keeps failing.
// - Works only after the user turns it on and picks the backup nodes and their order.
// - The physical network comes first: offline only waits. The same node is repaired first; a switch
//   happens only after the bounded same-node recovery gave up, or after several distinct failed checks.
// - One switch at a time, cooldown with back-off, a cap per window, no ping-pong to a node just left.
// - Pin and stop are honoured; never switches to direct and never outside the user's list; split
//   scope and per-app dedicated nodes are checked before connecting and are never changed.
// - Shows the current node and the last switch with its reason.
// Fake clock and synthetic profile IDs only: no timers, no network, no device.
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
const MIN = 60 * 1000;

let tmpDir = '';
let FailoverMod;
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

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, value) {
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
}

const SAVED = new Set(['node_a', 'node_b', 'node_c', 'node_d']);

function policyWith(settings, available = SAVED) {
  const p = new FailoverMod.NodeFailoverPolicy((id) => available.has(id));
  p.updateSettings({ enabled: true, candidateProfileIds: ['node_b', 'node_c'], pinned: false, ...settings });
  p.onUserStarted(0);
  return p;
}

function connected(activeProfileId, e2eStatus, checkedAtMs, extra = {}) {
  return {
    activeProfileId,
    connectionState: 'CONNECTED',
    errorCode: '',
    physicalOnline: true,
    endToEndStatus: e2eStatus,
    endToEndCheckedAtMs: checkedAtMs,
    ...extra
  };
}

function failedL4(activeProfileId, extra = {}) {
  return {
    activeProfileId,
    connectionState: 'FAILED',
    errorCode: 'ERR_RECOVERY_TERMINAL_L4',
    physicalOnline: true,
    endToEndStatus: 'UNTESTED',
    endToEndCheckedAtMs: 0,
    ...extra
  };
}

function sliceBetween(src, startNeedle, endNeedle) {
  const start = src.indexOf(startNeedle);
  assert.ok(start >= 0, startNeedle);
  const end = src.indexOf(endNeedle, start + startNeedle.length);
  assert.ok(end > start, endNeedle);
  return src.slice(start, end);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f7-'));
  const done = new Set();
  transpileClosure('core/NodeFailoverPolicy.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  FailoverMod = await load('core/NodeFailoverPolicy.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 7: automatic node failover', () => {
  it('is off by default; turning it on needs at least one backup node; settings survive a restart and roll back on a failed save', () => {
    const storage = new MemoryStorage();
    const store = new FailoverMod.NodeFailoverSettingsStore(storage);
    const initial = store.load();
    assert.deepEqual(initial, { enabled: false, candidateProfileIds: [], pinned: false });

    const needs = store.setEnabled(true);
    assert.equal(needs.ok, false);
    assert.equal(needs.errorCode, 'ERR_FAILOVER_NEEDS_CANDIDATE');
    assert.equal(store.getSettings().enabled, false);

    assert.equal(store.addCandidate('node_b').ok, true);
    assert.equal(store.addCandidate('node_c').ok, true);
    assert.equal(store.addCandidate('node_b').ok, true, 'adding twice keeps one entry');
    assert.deepEqual(store.getSettings().candidateProfileIds, ['node_b', 'node_c']);
    assert.equal(store.moveCandidate('node_c', -1).ok, true);
    assert.deepEqual(store.getSettings().candidateProfileIds, ['node_c', 'node_b']);
    assert.equal(store.setEnabled(true).ok, true);

    const restarted = new FailoverMod.NodeFailoverSettingsStore(storage);
    assert.deepEqual(restarted.load(), { enabled: true, candidateProfileIds: ['node_c', 'node_b'], pinned: false });

    storage.failWrites = true;
    const failed = restarted.setPinned(true);
    assert.equal(failed.ok, false);
    assert.equal(failed.errorCode, 'ERR_FAILOVER_PERSIST');
    assert.equal(restarted.getSettings().pinned, false, 'memory matches disk after a failed save');
    assert.equal(restarted.removeCandidate('node_c').ok, false);
    assert.deepEqual(restarted.getSettings().candidateProfileIds, ['node_c', 'node_b']);
    storage.failWrites = false;

    // Removing the last backup node also turns the feature off, so it can never be on with nothing to use.
    assert.equal(restarted.removeCandidate('node_c').ok, true);
    assert.equal(restarted.removeCandidate('node_b').ok, true);
    assert.deepEqual(restarted.getSettings(), { enabled: false, candidateProfileIds: [], pinned: false });

    // Deleted nodes are pruned; damaged files load as "off".
    assert.equal(restarted.addCandidate('node_a').ok, true);
    assert.equal(restarted.addCandidate('node_gone').ok, true);
    assert.equal(restarted.setEnabled(true).ok, true);
    assert.equal(restarted.pruneMissing(['node_a']).ok, true);
    assert.deepEqual(restarted.getSettings().candidateProfileIds, ['node_a']);
    storage.map.set(FailoverMod.NODE_FAILOVER_STORAGE_KEY, '{not json');
    assert.deepEqual(new FailoverMod.NodeFailoverSettingsStore(storage).load(), { enabled: false, candidateProfileIds: [], pinned: false });
    const tooMany = new FailoverMod.NodeFailoverSettingsStore(new MemoryStorage());
    tooMany.load();
    for (let i = 0; i < FailoverMod.FAILOVER_MAX_CANDIDATES; i++) {
      assert.equal(tooMany.addCandidate(`n${i}`).ok, true);
    }
    assert.equal(tooMany.addCandidate('one_more').errorCode, 'ERR_FAILOVER_TOO_MANY');
  });

  it('offline only waits: no failure is counted and nothing is switched until the network is back', () => {
    const p = policyWith({});
    let d = p.evaluate(failedL4('node_a', { physicalOnline: false }), 1000);
    assert.equal(d.action, 'none');
    assert.equal(d.reasonCode, 'OFFLINE');
    d = p.evaluate(connected('node_a', 'OFFLINE_PHYSICAL', 2000, { physicalOnline: true }), 2000);
    assert.equal(d.reasonCode, 'OFFLINE');
    for (let i = 0; i < 5; i++) {
      d = p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 3000 + i, { physicalOnline: false }), 3000 + i);
      assert.equal(d.action, 'none');
    }
    assert.equal(p.getStatus(4000).consecutiveFailures, 0);
  });

  it('repairs the same node first and switches only after the bounded recovery gave up', () => {
    const p = policyWith({});
    for (const state of ['CONNECTING', 'RETRYING', 'DISCONNECTING']) {
      const d = p.evaluate({ ...failedL4('node_a'), connectionState: state, errorCode: '' }, 1000);
      assert.equal(d.action, 'none', state);
      assert.equal(d.reasonCode, 'SAME_NODE_RECOVERY', state);
    }
    const d = p.evaluate(failedL4('node_a'), 2000);
    assert.equal(d.action, 'switch');
    assert.equal(d.targetProfileId, 'node_b');
    assert.equal(d.reasonCode, 'SWITCH_RECOVERY_EXHAUSTED');
  });

  it('failures that a new node cannot fix never cause a switch, and a user action stops it for good', () => {
    for (const code of ['ERR_MTU_MISMATCH', 'ERR_CONFIG_MISSING', 'ERR_NO_REAL_PROFILE', 'ERR_ALLOW_LIST_EMPTY', 'ERR_TUN_REBUILD_FAILED']) {
      const p = policyWith({});
      const d = p.evaluate(failedL4('node_a', { errorCode: code }), 1000);
      assert.equal(d.action, 'none', code);
      assert.equal(d.reasonCode, 'NOT_NODE_FAILURE', code);
    }
    const p = policyWith({});
    let d = p.evaluate({ ...failedL4('node_a'), connectionState: 'ACTION_REQUIRED', errorCode: 'AUTH_DENIED' }, 1000);
    assert.equal(d.reasonCode, 'NEEDS_USER');
    d = p.evaluate(failedL4('node_a'), 2000);
    assert.equal(d.action, 'none', 'after a revoked or denied authorization nothing restarts on its own');
    assert.equal(d.reasonCode, 'STOPPED');
    p.onUserStarted(3000);
    assert.equal(p.evaluate(failedL4('node_a'), 4000).action, 'switch');
  });

  it('counts each distinct failed check once and resets on a healthy result', () => {
    const p = policyWith({});
    assert.equal(p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 100), 100).reasonCode, 'WATCHING');
    // The same check seen again on every screen refresh is still one failure.
    for (let i = 0; i < 5; i++) {
      assert.equal(p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 100), 200 + i).action, 'none');
    }
    assert.equal(p.getStatus(300).consecutiveFailures, 1);
    p.evaluate(connected('node_a', 'VERIFY_SAMPLE_TIMEOUT', 400), 400);
    assert.equal(p.getStatus(400).consecutiveFailures, 2);
    assert.equal(p.evaluate(connected('node_a', 'VERIFIED_EXPECTED_CHANNEL', 500), 500).reasonCode, 'HEALTHY');
    assert.equal(p.getStatus(500).consecutiveFailures, 0);
    // Results that do not say anything about the node change nothing.
    for (const s of ['UNTESTED', 'VERIFYING', 'VERIFY_INVALIDATED', 'TARGET_ERROR', 'CHANNEL_BYPASSED']) {
      assert.equal(p.evaluate(connected('node_a', s, 600), 600).action, 'none', s);
    }
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 700), 700);
    p.evaluate(connected('node_a', 'DNS_ERROR', 800), 800);
    const d = p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 900), 900);
    assert.equal(d.action, 'switch');
    assert.equal(d.reasonCode, 'SWITCH_REPEATED_FAILURES');
    assert.equal(d.consecutiveFailures, FailoverMod.FAILOVER_FAILURE_THRESHOLD);
  });

  it('a network that comes back starts the count again, once', () => {
    const p = policyWith({});
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 100), 100);
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 200), 200);
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 200, { physicalOnline: false }), 300);
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 200), 400);
    assert.equal(p.getStatus(400).consecutiveFailures, 0, 'the failure seen before the outage is not counted again');
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 500), 500);
    assert.equal(p.getStatus(500).consecutiveFailures, 1);
  });

  it('only uses the user list, top first, skipping the current and deleted nodes; never direct', () => {
    const p = policyWith({ candidateProfileIds: ['node_gone', 'node_a', 'node_c', 'node_b'] });
    const d = p.evaluate(failedL4('node_a'), 1000);
    assert.equal(d.action, 'switch');
    assert.equal(d.targetProfileId, 'node_c', 'deleted and current nodes are skipped; order is the user order');

    const outside = policyWith({ candidateProfileIds: ['node_b'] });
    assert.equal(outside.evaluate(failedL4('node_d'), 1000).targetProfileId, 'node_b', 'the current node may be outside the list');

    const onlySelf = policyWith({ candidateProfileIds: ['node_a'] });
    const none = onlySelf.evaluate(failedL4('node_a'), 1000);
    assert.equal(none.action, 'none');
    assert.equal(none.reasonCode, 'NO_CANDIDATE');
    assert.equal(none.targetProfileId, '');

    const src = readEts('core/NodeFailoverPolicy.ets');
    assert.equal(/['"](direct|DIRECT|block|BLOCK)['"]/.test(src), false, 'no direct or block target exists in the policy');
  });

  it('runs one switch at a time and ignores answers from a switch that was stopped', () => {
    const p = policyWith({});
    const d = p.evaluate(failedL4('node_a'), 1000);
    const token = p.beginSwitch('node_a', d.targetProfileId, d.reasonCode, 1000);
    assert.ok(token > 0);
    assert.equal(p.beginSwitch('node_a', 'node_c', d.reasonCode, 1001), -1, 'a second trigger merges into the first');
    assert.equal(p.evaluate(failedL4('node_a'), 1002).reasonCode, 'SWITCH_IN_FLIGHT');
    p.onUserStopped(1003);
    assert.equal(p.completeSwitch(token, true, 'node_b', '', 1004), false, 'a stale answer changes nothing');
    assert.equal(p.getStatus(1005).lastSwitch, null);
    assert.equal(p.evaluate(failedL4('node_a'), 1006).reasonCode, 'STOPPED');
  });

  it('cools down with back-off, never goes straight back to the node it left, and stops after too many switches', () => {
    const p = policyWith({ candidateProfileIds: ['node_a', 'node_b', 'node_c', 'node_d'] });
    let now = 10 * MIN;
    let d = p.evaluate(failedL4('node_a'), now);
    assert.equal(d.targetProfileId, 'node_b');
    let t = p.beginSwitch('node_a', 'node_b', d.reasonCode, now);
    assert.equal(p.completeSwitch(t, true, 'node_b', '', now), true);
    const firstCooldown = p.getStatus(now).nextEligibleAtMs - now;
    assert.equal(firstCooldown, FailoverMod.FAILOVER_BASE_COOLDOWN_MS);

    now += MIN;
    assert.equal(p.evaluate(failedL4('node_b'), now).reasonCode, 'COOLDOWN');
    now += FailoverMod.FAILOVER_BASE_COOLDOWN_MS;
    d = p.evaluate(failedL4('node_b'), now);
    assert.equal(d.action, 'switch');
    assert.equal(d.targetProfileId, 'node_c', 'node_a was just left and is skipped for a while');
    t = p.beginSwitch('node_b', 'node_c', d.reasonCode, now);
    p.completeSwitch(t, true, 'node_c', '', now);
    assert.equal(p.getStatus(now).nextEligibleAtMs - now, FailoverMod.FAILOVER_BASE_COOLDOWN_MS * 2, 'cooldown doubles');

    now += FailoverMod.FAILOVER_BASE_COOLDOWN_MS * 2;
    d = p.evaluate(failedL4('node_c'), now);
    assert.equal(d.targetProfileId, 'node_d');
    t = p.beginSwitch('node_c', 'node_d', d.reasonCode, now);
    p.completeSwitch(t, true, 'node_d', '', now);

    now += FailoverMod.FAILOVER_BASE_COOLDOWN_MS * 4;
    d = p.evaluate(failedL4('node_d'), now);
    assert.equal(d.action, 'none');
    assert.equal(d.reasonCode, 'EXHAUSTED', `at most ${FailoverMod.FAILOVER_MAX_SWITCHES_PER_WINDOW} switches per window`);
    assert.equal(p.getStatus(now).autoStopped, true);
    assert.equal(p.evaluate(failedL4('node_d'), now + 60 * MIN).reasonCode, 'EXHAUSTED', 'stays stopped until the user acts');
    p.onManualSelect('node_a', now + 61 * MIN);
    assert.equal(p.getStatus(now + 61 * MIN).autoStopped, false);
  });

  it('a backup that also fails is remembered, the next one is tried after the cooldown, and nothing is left to direct', () => {
    const p = policyWith({ candidateProfileIds: ['node_b', 'node_c'] });
    let now = 1000;
    let d = p.evaluate(failedL4('node_a'), now);
    let t = p.beginSwitch('node_a', 'node_b', d.reasonCode, now);
    assert.equal(p.completeSwitch(t, false, 'node_a', 'ERR_SWITCH_CONNECT_TIMEOUT', now), true);
    const last = p.getStatus(now).lastSwitch;
    assert.deepEqual(
      { from: last.fromProfileId, to: last.toProfileId, ok: last.ok, err: last.errorCode },
      { from: 'node_a', to: 'node_b', ok: false, err: 'ERR_SWITCH_CONNECT_TIMEOUT' }
    );
    now += FailoverMod.FAILOVER_BASE_COOLDOWN_MS;
    d = p.evaluate(failedL4('node_a'), now);
    assert.equal(d.targetProfileId, 'node_c');
    t = p.beginSwitch('node_a', 'node_c', d.reasonCode, now);
    p.completeSwitch(t, false, 'node_a', 'ERR_SWITCH_FAILED', now);
    now += FailoverMod.FAILOVER_BASE_COOLDOWN_MS * 2;
    d = p.evaluate(failedL4('node_a'), now);
    assert.equal(d.action, 'none');
    assert.equal(d.reasonCode, 'NO_CANDIDATE', 'every backup failed recently: keep the current choice, do not go direct');
  });

  it('a failure left over from before this app run never connects anything on its own', () => {
    // Cold start into a terminal failure: the controller shows it honestly and does not retry, so
    // failover must not connect a backup just because the app was opened.
    const p = new FailoverMod.NodeFailoverPolicy((id) => SAVED.has(id));
    p.updateSettings({ enabled: true, candidateProfileIds: ['node_b'], pinned: false });
    const d = p.evaluate(failedL4('node_a'), 1000);
    assert.equal(d.action, 'none');
    assert.equal(d.reasonCode, 'NOT_CONNECTED');
    // A session that is live in this run (for example re-attached after the app restarted) is covered.
    p.evaluate(connected('node_a', 'VERIFIED_EXPECTED_CHANNEL', 1), 2000);
    assert.equal(p.evaluate(failedL4('node_a'), 3000).action, 'switch');
    // After the session ended (disconnect, revoke, a backup that did not come up) it is not armed again
    // until a session runs or the user connects.
    const q = policyWith({});
    q.evaluate({ ...failedL4('node_a'), connectionState: 'DISCONNECTED', errorCode: '' }, 1000);
    assert.equal(q.evaluate(failedL4('node_a'), 2000).reasonCode, 'NOT_CONNECTED');
    q.onUserStarted(3000);
    assert.equal(q.evaluate(failedL4('node_a'), 4000).action, 'switch');
  });

  it('pin, stop and turning it off are honoured', () => {
    const pinned = policyWith({ pinned: true });
    assert.equal(pinned.evaluate(failedL4('node_a'), 1000).reasonCode, 'PINNED');
    const off = policyWith({ enabled: false });
    assert.equal(off.evaluate(failedL4('node_a'), 1000).reasonCode, 'DISABLED');
    const stopped = policyWith({});
    stopped.onUserStopped(1000);
    assert.equal(stopped.evaluate(failedL4('node_a'), 2000).reasonCode, 'STOPPED');
    const disconnected = policyWith({});
    const d = disconnected.evaluate({ ...failedL4('node_a'), connectionState: 'DISCONNECTED', errorCode: '' }, 1000);
    assert.equal(d.action, 'none');
    assert.equal(d.reasonCode, 'NOT_CONNECTED');
    // A manual choice resets the count, so the user's own pick is not switched away at once.
    const manual = policyWith({});
    manual.evaluate(connected('node_a', 'TUNNEL_FAILURE', 1), 1);
    manual.evaluate(connected('node_a', 'TUNNEL_FAILURE', 2), 2);
    manual.onManualSelect('node_c', 3);
    assert.equal(manual.getStatus(3).consecutiveFailures, 0);
  });

  it('explains the state and the last switch in plain words in all three locales', () => {
    const P = FailoverMod.NodeFailoverPolicy;
    const names = { node_a: 'Alpha', node_b: 'Bravo' };
    const nameOf = (id) => names[id] || '';
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      const base = { enabled: true, pinned: false, candidateCount: 2, consecutiveFailures: 1, threshold: 3, nextEligibleAtMs: 0, autoStopped: false, lastSwitch: null };
      const texts = [
        P.describeStatus({ ...base, enabled: false, stateCode: 'DISABLED' }, b, 0),
        P.describeStatus({ ...base, pinned: true, stateCode: 'PINNED' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'OFFLINE' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'COOLDOWN', nextEligibleAtMs: 3600000 }, b, 0),
        P.describeStatus({ ...base, stateCode: 'NO_CANDIDATE' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'EXHAUSTED', autoStopped: true }, b, 0),
        P.describeStatus({ ...base, stateCode: 'STOPPED' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'NEEDS_USER' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'NOT_NODE_FAILURE' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'WATCHING' }, b, 0),
        P.describeStatus({ ...base, stateCode: 'HEALTHY', consecutiveFailures: 0 }, b, 0),
        P.describeLastSwitch(null, nameOf, b, 0),
        P.describeLastSwitch({ atMs: 0, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_RECOVERY_EXHAUSTED', ok: true, errorCode: '' }, nameOf, b, 0),
        P.describeLastSwitch({ atMs: 0, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_REPEATED_FAILURES', ok: true, errorCode: '' }, nameOf, b, 0),
        P.describeLastSwitch({ atMs: 0, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_REPEATED_FAILURES', ok: false, errorCode: 'ERR_SWITCH_FAILED' }, nameOf, b, 0),
        P.describeLastSwitch({ atMs: 0, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_RECOVERY_EXHAUSTED', ok: false, errorCode: 'ERR_FAILOVER_SCOPE_UNCONFIRMED' }, nameOf, b, 0),
        P.describeLastSwitch({ atMs: 0, fromProfileId: 'node_a', toProfileId: 'node_b', reasonCode: 'SWITCH_RECOVERY_EXHAUSTED', ok: false, errorCode: 'ERR_FAILOVER_DEDICATED_CONFLICT' }, nameOf, b, 0)
      ];
      for (const t of texts) {
        assert.ok(typeof t === 'string' && t.length > 0, pref);
        assert.equal(/\{[a-z]+\}/.test(t), false, `unfilled placeholder: ${t}`);
      }
      assert.equal(new Set(texts).size, texts.length, `${pref}: every state has its own message`);
      assert.ok(texts[12].includes('Alpha') && texts[12].includes('Bravo'));
      for (const key of [
        'failoverTitle', 'failoverDesc', 'failoverSwitchLabel', 'failoverCandidatesTitle', 'failoverCandidatesEmpty',
        'failoverAddCandidate', 'failoverMoveUp', 'failoverMoveDown', 'failoverRemove', 'failoverPinLabel',
        'failoverCurrentNode', 'failoverNeedCandidate', 'failoverSaveFailed', 'failoverSwitchingNow',
        'failoverSwitchDone', 'failoverSwitchFailedKeep'
      ]) {
        assert.ok(typeof b[key] === 'string' && b[key].length > 0, `${pref}.${key}`);
      }
    }
  });

  it('Index evaluates on existing state updates only, checks scope and dedicated nodes, and reuses the manual switch path', () => {
    const policySrc = readEts('core/NodeFailoverPolicy.ets');
    assert.equal(/setInterval\(|setTimeout\(|workScheduler|backgroundTaskManager|reminderAgent|@kit\./.test(policySrc), false, 'pure: no timer, no system API');

    const index = readEts('pages/Index.ets');
    const sync = sliceBetween(index, 'private syncRuntimeAndRefreshUi(fromPushHook: boolean = false): void {', '\n  }\n');
    assert.ok(sync.includes('this.evaluateNodeFailover(smSnap, evidence)'), 'evaluated on the existing sync, no new timer');
    const run = sliceBetween(index, 'private async runAutomaticFailover(', '\n  }\n');
    assert.ok(run.includes('splitRes.valid'), 'split scope must be confirmed before connecting');
    assert.ok(run.includes('this.resolveExtraOutboundsForSplit(splitRes, targetProfileId)'), 'dedicated nodes are resolved for the target first');
    assert.ok(run.includes('this.switchProfileWithRollback(targetProfileId)'), 'while connected: same switch path as a manual choice');
    assert.ok(run.includes('this.startFailoverTargetFromIdle('), 'after the session ended: connect the backup');
    assert.ok(run.includes('this.nodeFailoverPolicy.beginSwitch('));
    assert.ok(run.includes('this.nodeFailoverPolicy.completeSwitch('));
    assert.ok(run.includes('this.isSwitchingProfile'), 'manual and automatic switches never overlap');
    const idle = sliceBetween(index, 'private async startFailoverTargetFromIdle(', '\n  }\n');
    assert.ok(idle.includes('store.selectProfile(fromProfileId)'), 'a backup that does not connect gives the old choice back');
    assert.ok(idle.includes('ctrl.stopSession()'), 'a half-open attempt is stopped before giving up');
    assert.ok(idle.includes('ctrl.awaitSessionSettlement('), 'only a settled CONNECTED counts');
    const manual = sliceBetween(index, 'private async handleSelectProfile(profileId: string): Promise<void> {', '\n  }\n');
    assert.ok(manual.includes('this.switchProfileWithRollback(profileId)'));
    assert.ok(manual.includes('this.nodeFailoverPolicy.onManualSelect('));
    const toggle = sliceBetween(index, 'private async handleToggleConnection(): Promise<void> {', '\n  }\n');
    assert.ok(toggle.includes('this.nodeFailoverPolicy.onUserStopped('), 'a manual disconnect stops every automatic step');
    assert.ok(toggle.includes('this.nodeFailoverPolicy.onUserStarted('));

    const settings = readEts('ui/SettingsTabView.ets');
    for (const key of ['failoverTitle', 'failoverSwitchLabel', 'failoverCandidatesTitle', 'failoverPinLabel', 'failoverMoveUp', 'failoverMoveDown', 'failoverRemove']) {
      assert.ok(settings.includes(`this.t().${key}`), key);
    }
    assert.ok(settings.includes('onSetNodeFailoverEnabled'));
    assert.ok(settings.includes('onMoveNodeFailoverCandidate'));
    assert.ok(settings.includes('this.failoverStatusText'));
    assert.ok(settings.includes('this.failoverLastSwitchText'));
  });
});
