// Daily feature 8: on-demand "pick the best node" inside a group or candidate set the user chose.
// - Ranks by recent real-channel results (success rate, latency, stability, sample age); an open TCP
//   port is only "port reachable" and never counts as a verified exit.
// - Reuses the shared batch tester (concurrency cap, cancel, late-result guard); keeps the current
//   node when the difference is small.
// - Handles no result, timeouts, network changes, manual switches and late results; never scans on
//   its own (no timers, no background or screen-off runs).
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
const H = 60 * 60 * 1000;
const NOW = 1_800_000_000_000;

let tmpDir = '';
let PickMod;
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

function sliceBetween(src, startNeedle, endNeedle) {
  const start = src.indexOf(startNeedle);
  assert.ok(start >= 0, startNeedle);
  const end = src.indexOf(endNeedle, start + startNeedle.length);
  assert.ok(end > start, endNeedle);
  return src.slice(start, end);
}

// Same method extraction the night19 acceptance suites use: real Index method bodies in a harness class.
function extractBalancedMethod(src, signaturePrefix) {
  const idx = src.indexOf(signaturePrefix);
  assert.ok(idx >= 0, `Method signature not found: ${signaturePrefix}`);
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  let inLineComment = false;
  let inBlockComment = false;
  let parenDepth = 0;
  let seenParen = false;
  let bodyStart = -1;
  let depth = 0;
  for (let i = idx; i < src.length; i++) {
    const ch = src[i];
    const next = i + 1 < src.length ? src[i + 1] : '';
    if (inLineComment) { if (ch === '\n') inLineComment = false; continue; }
    if (inBlockComment) { if (ch === '*' && next === '/') { inBlockComment = false; i += 1; } continue; }
    if (inSingle) { if (ch === '\\') i += 1; else if (ch === "'") inSingle = false; continue; }
    if (inDouble) { if (ch === '\\') i += 1; else if (ch === '"') inDouble = false; continue; }
    if (inTemplate) { if (ch === '\\') i += 1; else if (ch === '`') inTemplate = false; continue; }
    if (ch === '/' && next === '/') { inLineComment = true; i += 1; continue; }
    if (ch === '/' && next === '*') { inBlockComment = true; i += 1; continue; }
    if (ch === "'") { inSingle = true; continue; }
    if (ch === '"') { inDouble = true; continue; }
    if (ch === '`') { inTemplate = true; continue; }
    if (bodyStart < 0) {
      if (ch === '(') { parenDepth += 1; seenParen = true; } else if (ch === ')') { parenDepth -= 1; } else if (ch === '{' && seenParen && parenDepth === 0) { bodyStart = i; depth = 1; }
    } else if (ch === '{') {
      depth += 1;
    } else if (ch === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(idx, i + 1);
      }
    }
  }
  throw new Error(`Unclosed method for ${signaturePrefix}`);
}

function compileMethodsToClass(src, className, prefixes) {
  const methods = prefixes.map((p) => extractBalancedMethod(src, p)).join('\n\n');
  return stripTypeScriptTypes(`export class ${className} {\n${methods}\n}`, { mode: 'transform' });
}

function deferred() {
  let resolve;
  const promise = new Promise((res) => { resolve = res; });
  return { promise, resolve };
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

function input(profileId, tcpStatus, tcpLatencyMs, realSamples = []) {
  return { profileId, tcpStatus, tcpLatencyMs, realSamples };
}
function ok(atMs, latencyMs) {
  return { atMs, ok: true, latencyMs };
}
function bad(atMs) {
  return { atMs, ok: false, latencyMs: -1 };
}
function e2e(boundProfileId, status, extra = {}) {
  return {
    boundProfileId,
    status,
    latencyMs: 120,
    checkedAtMs: NOW - 1000,
    independentEgressConfirmed: true,
    physicalOnline: true,
    ...extra
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f8-'));
  const done = new Set();
  transpileClosure('core/FastestNodePicker.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  PickMod = await load('core/FastestNodePicker.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 8: on-demand smart pick of the best node', () => {
  it('a fast open port never outranks a node whose real channel was verified, and is never called verified', () => {
    const P = PickMod.FastestNodePicker;
    const group = [
      input('port_fast', 'tcp_reachable', 20),
      input('verified', 'tcp_reachable', 180, [ok(NOW - 1 * H, 220)])
    ];
    const ranked = P.rank(group, NOW);
    assert.deepEqual(ranked.map((r) => r.profileId), ['verified', 'port_fast']);
    assert.equal(ranked[0].tier, 'verified');
    assert.equal(ranked[1].tier, 'port_only');

    const fromPort = P.decide(group, 'port_fast', NOW);
    assert.equal(fromPort.action, 'switch');
    assert.equal(fromPort.targetProfileId, 'verified');
    assert.equal(fromPort.reasonCode, 'PICK_SWITCH_VERIFIED');
    assert.equal(fromPort.targetVerified, true);

    // The verified current node stays, however fast another port answers.
    const stay = P.decide(group, 'verified', NOW);
    assert.equal(stay.action, 'keep');
    assert.equal(stay.reasonCode, 'PICK_ALREADY_BEST');

    // With no real-channel record anywhere the pick goes by port latency and says it is unverified.
    const portOnly = P.decide(
      [input('slow', 'tcp_reachable', 300), input('quick', 'tcp_reachable', 40)],
      'slow',
      NOW
    );
    assert.equal(portOnly.action, 'switch');
    assert.equal(portOnly.targetProfileId, 'quick');
    assert.equal(portOnly.reasonCode, 'PICK_SWITCH_PORT_ONLY');
    assert.equal(portOnly.targetVerified, false);
  });

  it('success rate, stability and sample age decide the order among real-channel results', () => {
    const P = PickMod.FastestNodePicker;
    const ranked = P.rank([
      input('jittery', 'tcp_reachable', 50, [ok(NOW - 1 * H, 90), ok(NOW - 2 * H, 400)]),
      input('steady', 'tcp_reachable', 80, [ok(NOW - 1 * H, 150), ok(NOW - 3 * H, 140), ok(NOW - 5 * H, 160)]),
      input('flaky', 'tcp_reachable', 30, [bad(NOW - 1 * H), ok(NOW - 2 * H, 60), bad(NOW - 3 * H)]),
      input('stale', 'tcp_reachable', 40, [ok(NOW - 25 * H, 50)]),
      input('future', 'tcp_reachable', 45, [ok(NOW + 2 * H, 10)]),
      input('mostly', 'tcp_reachable', 70, [ok(NOW - 1 * H, 100), bad(NOW - 2 * H), ok(NOW - 3 * H, 120)]),
      input('rarely', 'tcp_reachable', 25, [ok(NOW - 1 * H, 80), bad(NOW - 2 * H), bad(NOW - 3 * H)])
    ], NOW);
    assert.deepEqual(
      ranked.map((r) => r.profileId),
      ['steady', 'mostly', 'jittery', 'stale', 'future', 'rarely', 'flaky']
    );
    const byId = new Map(ranked.map((r) => [r.profileId, r]));
    // median 150 + half the 20 ms spread, no failures
    assert.equal(byId.get('steady').scoreMs, 160);
    assert.equal(byId.get('steady').verifiedMedianMs, 150);
    assert.equal(byId.get('steady').successCount, 3);
    // median 110 + 10 (spread) + 1/3 failures * 400
    assert.equal(byId.get('mostly').scoreMs, 253);
    assert.equal(byId.get('jittery').jitterMs, 310);
    assert.equal(byId.get('jittery').scoreMs, 400);
    // A sample older than a day, or stamped in the future, is not evidence.
    assert.equal(byId.get('stale').tier, 'port_only');
    assert.equal(byId.get('future').tier, 'port_only');
    assert.equal(byId.get('future').sampleCount, 0);
    // The newest result failed, or most results failed: listed after port-only nodes.
    assert.equal(byId.get('flaky').tier, 'recent_failure');
    assert.equal(byId.get('rarely').tier, 'recent_failure');
  });

  it('small differences keep the current node; only a clear gain switches', () => {
    const P = PickMod.FastestNodePicker;
    const verified = (id, ms) => input(id, 'tcp_reachable', 60, [ok(NOW - H, ms)]);

    const close = P.decide([verified('cur', 200), verified('other', 170)], 'cur', NOW);
    assert.equal(close.action, 'keep');
    assert.equal(close.reasonCode, 'PICK_KEEP_CLOSE');
    assert.equal(close.currentScoreMs, 200);
    assert.equal(close.bestScoreMs, 170);

    const clear = P.decide([verified('cur', 200), verified('other', 155)], 'cur', NOW);
    assert.equal(clear.action, 'switch');
    assert.equal(clear.reasonCode, 'PICK_SWITCH_FASTER');
    assert.equal(clear.targetProfileId, 'other');

    // 70 ms is more than the absolute margin but under 20 % of a 400 ms node.
    const relClose = P.decide([verified('cur', 400), verified('other', 330)], 'cur', NOW);
    assert.equal(relClose.action, 'keep');
    const relClear = P.decide([verified('cur', 400), verified('other', 315)], 'cur', NOW);
    assert.equal(relClear.action, 'switch');

    const portClose = P.decide([input('cur', 'tcp_reachable', 100), input('o', 'tcp_reachable', 70)], 'cur', NOW);
    assert.equal(portClose.action, 'keep');
    assert.equal(portClose.reasonCode, 'PICK_KEEP_CLOSE');
    const portClear = P.decide([input('cur', 'tcp_reachable', 100), input('o', 'tcp_reachable', 55)], 'cur', NOW);
    assert.equal(portClear.action, 'switch');
    assert.equal(portClear.reasonCode, 'PICK_SWITCH_PORT_ONLY');
  });

  it('a current node that is down, failing recently or outside the group is replaced; nothing reachable keeps it', () => {
    const P = PickMod.FastestNodePicker;
    const down = P.decide([input('cur', 'timeout', -1), input('b', 'tcp_reachable', 90)], 'cur', NOW);
    assert.equal(down.action, 'switch');
    assert.equal(down.reasonCode, 'PICK_SWITCH_CURRENT_DOWN');
    assert.equal(down.targetProfileId, 'b');
    assert.equal(down.targetVerified, false);

    const failing = P.decide(
      [input('cur', 'tcp_reachable', 30, [bad(NOW - H)]), input('b', 'tcp_reachable', 90)],
      'cur',
      NOW
    );
    assert.equal(failing.action, 'switch');
    assert.equal(failing.reasonCode, 'PICK_SWITCH_CURRENT_DOWN');

    const bothFailing = P.decide(
      [input('cur', 'tcp_reachable', 90, [bad(NOW - H)]), input('b', 'tcp_reachable', 20, [bad(NOW - 2 * H)])],
      'cur',
      NOW
    );
    assert.equal(bothFailing.action, 'keep');
    assert.equal(bothFailing.reasonCode, 'PICK_KEEP_NO_BETTER');

    const outside = P.decide([input('b', 'tcp_reachable', 90), input('c', 'tcp_reachable', 50)], 'elsewhere', NOW);
    assert.equal(outside.action, 'switch');
    assert.equal(outside.reasonCode, 'PICK_SWITCH_OUTSIDE_GROUP');
    assert.equal(outside.targetProfileId, 'c');
    const noneSelected = P.decide([input('b', 'tcp_reachable', 90)], '', NOW);
    assert.equal(noneSelected.action, 'switch');
    assert.equal(noneSelected.reasonCode, 'PICK_SWITCH_OUTSIDE_GROUP');

    const nothing = P.decide(
      [input('cur', 'failed', -1), input('b', 'timeout', -1), input('c', 'cancelled', -1)],
      'cur',
      NOW
    );
    assert.equal(nothing.action, 'none');
    assert.equal(nothing.reasonCode, 'PICK_NO_REACHABLE');
    assert.equal(nothing.targetProfileId, '');
    assert.equal(nothing.reachableCount, 0);
    assert.equal(nothing.testedCount, 3);

    const empty = P.decide([], 'cur', NOW);
    assert.equal(empty.action, 'none');
    assert.equal(empty.reasonCode, 'PICK_NO_CANDIDATES');

    const dup = P.rank([input('b', 'tcp_reachable', 90), input('b', 'tcp_reachable', 10)], NOW);
    assert.equal(dup.length, 1);
    assert.equal(dup[0].tcpLatencyMs, 90);
  });

  it('the test plan stays inside the group, puts likely winners first and is bounded (tighter in power saving)', () => {
    const P = PickMod.FastestNodePicker;
    const exists = (id) => id !== 'gone';
    const hasEvidence = (id) => id === 'ev1';
    const isFav = (id) => id === 'fav1';
    const plan = P.planCandidates(['n1', 'n2', 'gone', 'n3', 'n2', 'fav1', 'ev1', ''], 'n3', exists, hasEvidence, isFav, false);
    assert.deepEqual(plan.ids, ['n3', 'ev1', 'fav1', 'n1', 'n2']);
    assert.equal(plan.totalInGroup, 5);
    assert.equal(plan.skippedCount, 0);

    const outside = P.planCandidates(['n1', 'n2'], 'elsewhere', exists, hasEvidence, isFav, false);
    assert.deepEqual(outside.ids, ['n1', 'n2']);

    const many = [];
    for (let i = 0; i < 50; i++) {
      many.push(`m${i}`);
    }
    const normal = P.planCandidates(many, '', exists, hasEvidence, isFav, false);
    assert.equal(normal.ids.length, PickMod.PICK_MAX_TESTED);
    assert.equal(normal.skippedCount, 50 - PickMod.PICK_MAX_TESTED);
    const saving = P.planCandidates(many, '', exists, hasEvidence, isFav, true);
    assert.equal(saving.ids.length, PickMod.PICK_MAX_TESTED_LOW_POWER);
    assert.ok(PickMod.PICK_MAX_TESTED_LOW_POWER < PickMod.PICK_MAX_TESTED);
    assert.equal(saving.cap, PickMod.PICK_MAX_TESTED_LOW_POWER);

    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    assert.equal(P.describePlanCap(plan, zh), '');
    const capText = P.describePlanCap(saving, zh);
    assert.ok(capText.includes('50') && capText.includes(String(PickMod.PICK_MAX_TESTED_LOW_POWER)), capText);
  });

  it('results are dropped when superseded, cancelled, offline, after a manual switch or a network change', () => {
    const P = PickMod.FastestNodePicker;
    const start = { runToken: 5, selectedProfileId: 'a', connectionEpoch: 10, physicalOnline: true };
    assert.equal(P.checkRunStillValid(start, { ...start }, false), '');
    assert.equal(P.checkRunStillValid(start, { ...start, runToken: 6, physicalOnline: false }, true), 'PICK_ABORT_SUPERSEDED');
    assert.equal(P.checkRunStillValid(start, { ...start }, true), 'PICK_ABORT_CANCELLED');
    assert.equal(P.checkRunStillValid(start, { ...start, physicalOnline: false }, false), 'PICK_ABORT_OFFLINE');
    assert.equal(P.checkRunStillValid(start, { ...start, selectedProfileId: 'b' }, false), 'PICK_ABORT_MANUAL_SWITCH');
    assert.equal(P.checkRunStillValid(start, { ...start, connectionEpoch: 11 }, false), 'PICK_ABORT_NETWORK_CHANGED');

    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      assert.equal(P.describeAbort('PICK_ABORT_SUPERSEDED', b), '');
      for (const code of ['PICK_ABORT_CANCELLED', 'PICK_ABORT_OFFLINE', 'PICK_ABORT_MANUAL_SWITCH', 'PICK_ABORT_NETWORK_CHANGED']) {
        const text = P.describeAbort(code, b);
        assert.ok(text.length > 0, `${pref} ${code}`);
        assert.ok(!text.includes('{'), text);
      }
    }
  });

  it('real-channel history keeps only confirmed results, once each, bounded and persisted', () => {
    const storage = new MemoryStorage();
    const h = new PickMod.NodeQualityHistoryStore(storage);
    assert.equal(h.load(), 0);

    assert.equal(h.recordFromEndToEnd(e2e('a', 'VERIFIED_EXPECTED_CHANNEL')), true);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'VERIFIED_EXPECTED_CHANNEL')), false, 'the same check is recorded once');
    assert.equal(h.recordFromEndToEnd(e2e('a', 'VERIFIED_EXPECTED_CHANNEL', { checkedAtMs: NOW - 900, independentEgressConfirmed: false })), false);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'VERIFIED_EXPECTED_CHANNEL', { checkedAtMs: NOW - 800, latencyMs: 0 })), false);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED', { checkedAtMs: NOW - 700 })), false);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'VERIFY_SAMPLE_TIMEOUT', { checkedAtMs: NOW - 600 })), false);
    assert.equal(h.recordFromEndToEnd(e2e('', 'VERIFIED_EXPECTED_CHANNEL', { checkedAtMs: NOW - 500 })), false);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'TUNNEL_FAILURE', { checkedAtMs: NOW - 400, physicalOnline: false })), false);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'TUNNEL_FAILURE', { checkedAtMs: NOW - 300 })), true);
    assert.equal(h.recordFromEndToEnd(e2e('a', 'DNS_ERROR', { checkedAtMs: NOW - 200 })), true);
    const a = h.getSamples('a');
    assert.deepEqual(a.map((s) => s.ok), [false, false, true], 'newest first');
    assert.equal(a[2].latencyMs, 120);
    assert.equal(a[0].latencyMs, -1);

    for (let i = 0; i < 12; i++) {
      h.recordSample('b', ok(NOW - (20 - i) * 1000, 100 + i));
    }
    const b = h.getSamples('b');
    assert.equal(b.length, PickMod.NODE_QUALITY_MAX_SAMPLES);
    assert.equal(b[0].latencyMs, 111);

    const reloaded = new PickMod.NodeQualityHistoryStore(storage);
    assert.equal(reloaded.load(), 2);
    assert.deepEqual(reloaded.getSamples('a'), a);
    assert.deepEqual(reloaded.getSamples('b'), b);

    for (let i = 0; i < PickMod.NODE_QUALITY_MAX_NODES + 5; i++) {
      reloaded.recordSample(`x${i}`, ok(NOW - 1000, 90));
    }
    assert.equal(reloaded.getTrackedCount(), PickMod.NODE_QUALITY_MAX_NODES);
    assert.equal(reloaded.getSamples('a').length, 0, 'the least recently updated node is dropped first');
    assert.equal(reloaded.getSamples(`x${PickMod.NODE_QUALITY_MAX_NODES + 4}`).length, 1);

    assert.equal(reloaded.getSamples('x1').length, 0);
    assert.equal(reloaded.pruneMissing(['x10', 'x11', 'gone']), true);
    assert.equal(reloaded.getTrackedCount(), 2);
    assert.equal(reloaded.pruneMissing(['x10', 'x11']), false, 'nothing to remove, nothing written');
    const again = new PickMod.NodeQualityHistoryStore(storage);
    assert.equal(again.load(), 2);

    storage.failWrites = true;
    assert.equal(again.recordSample('x10', ok(NOW - 10, 70)), true, 'history is advisory: kept in memory when the write fails');
    assert.equal(again.getSamples('x10').length, 2);

    const broken = new MemoryStorage();
    broken.map.set(PickMod.NODE_QUALITY_STORAGE_KEY, '{not json');
    const fromBroken = new PickMod.NodeQualityHistoryStore(broken);
    assert.equal(fromBroken.load(), 0);
    broken.map.set(PickMod.NODE_QUALITY_STORAGE_KEY, JSON.stringify({ version: 1, entries: [{ profileId: 'z', samples: [{ atMs: 'x', ok: 1 }] }, { profileId: 7 }] }));
    assert.equal(fromBroken.load(), 0);
  });

  it('the last real-channel record saved with the node counts once; port checks and legacy values do not', () => {
    const P = PickMod.FastestNodePicker;
    const verifiedMeta = {
      lastVerifiedLatencyMs: 140,
      lastVerifiedCheckedAtMs: NOW - 2 * H,
      lastLatencyCheckedAtMs: NOW - 2 * H,
      lastLatencySource: 'tunnel_verified',
      lastLatencyReachable: true
    };
    assert.deepEqual(P.mergeRealSamples([], verifiedMeta), [ok(NOW - 2 * H, 140)]);
    assert.equal(P.mergeRealSamples([ok(NOW - 2 * H, 140)], verifiedMeta).length, 1);

    const failedMeta = {
      lastVerifiedLatencyMs: -1,
      lastVerifiedCheckedAtMs: NOW - H,
      lastLatencyCheckedAtMs: NOW - H,
      lastLatencySource: 'tunnel_verified',
      lastLatencyReachable: false
    };
    assert.deepEqual(P.mergeRealSamples([], failedMeta), [bad(NOW - H)]);

    const tcpMeta = { lastVerifiedLatencyMs: -1, lastLatencySource: 'tcp_probe', lastTcpLatencyMs: 30, lastTcpCheckedAtMs: NOW - H, lastTcpReachable: true };
    assert.deepEqual(P.mergeRealSamples([], tcpMeta), []);
    const legacyMeta = { lastVerifiedLatencyMs: 90, lastLatencyCheckedAtMs: NOW - H };
    assert.deepEqual(P.mergeRealSamples([], legacyMeta), []);
    assert.deepEqual(P.mergeRealSamples([ok(NOW - H, 80)], null), [ok(NOW - H, 80)]);

    assert.equal(P.hasFreshRealEvidence([ok(NOW - 2 * H, 140)], NOW), true);
    assert.equal(P.hasFreshRealEvidence([ok(NOW - 30 * H, 140)], NOW), false);
    assert.equal(P.hasFreshRealEvidence([bad(NOW - H)], NOW), false);
  });

  it('every message exists in three languages, names the node and leaves no placeholder', () => {
    const P = PickMod.FastestNodePicker;
    const keys = [
      'smartPickAction', 'smartPickActionA11y', 'smartPickFilteredAction', 'smartPickProgress', 'smartPickOffline',
      'smartPickNoCandidates', 'smartPickCapped', 'smartPickNoReachable', 'smartPickAlreadyBest', 'smartPickKeepClose',
      'smartPickKeepNoBetter', 'smartPickSwitchFaster', 'smartPickSwitchVerified', 'smartPickSwitchCurrentDown',
      'smartPickSwitchOutsideGroup', 'smartPickSwitchPortOnly', 'smartPickUnverifiedNote', 'smartPickSelectedOnly',
      'smartPickSwitchFailed', 'smartPickCancelled', 'smartPickAbortNetwork', 'smartPickAbortManual',
      'smartPickAbortOffline', 'smartPickScopeBlocked', 'smartPickDedicatedBlocked', 'smartPickBusy'
    ];
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const tw = LocaleMod.LocaleManager.getBundle('zh-Hant');
    const en = LocaleMod.LocaleManager.getBundle('en');
    for (const k of keys) {
      for (const b of [zh, tw, en]) {
        assert.equal(typeof b[k], 'string', `${b.locale}.${k}`);
        assert.ok(b[k].length > 0, `${b.locale}.${k}`);
      }
      assert.notEqual(zh[k], en[k], k);
    }

    const names = new Map([['cur', '当前甲'], ['b', '备选乙'], ['c', '备选丙']]);
    const nameOf = (id) => names.get(id) ?? '';
    const verified = (id, ms) => input(id, 'tcp_reachable', 60, [ok(NOW - H, ms)]);
    const decisions = [
      P.decide([], 'cur', NOW),
      P.decide([input('cur', 'failed', -1)], 'cur', NOW),
      P.decide([verified('cur', 100), verified('b', 300)], 'cur', NOW),
      P.decide([verified('cur', 200), verified('b', 170)], 'cur', NOW),
      P.decide([input('cur', 'tcp_reachable', 90, [bad(NOW - H)]), input('b', 'tcp_reachable', 20, [bad(NOW - H)])], 'cur', NOW),
      P.decide([verified('cur', 300), verified('b', 100)], 'cur', NOW),
      P.decide([input('cur', 'tcp_reachable', 50), verified('b', 300)], 'cur', NOW),
      P.decide([input('cur', 'timeout', -1), input('b', 'tcp_reachable', 90)], 'cur', NOW),
      P.decide([input('b', 'tcp_reachable', 90)], 'other', NOW),
      P.decide([input('cur', 'tcp_reachable', 300), input('b', 'tcp_reachable', 40)], 'cur', NOW)
    ];
    const seenCodes = new Set();
    for (const b of [zh, tw, en]) {
      for (const d of decisions) {
        seenCodes.add(d.reasonCode);
        for (const sessionActive of [true, false]) {
          const text = P.describeDecision(d, nameOf, b, sessionActive);
          assert.ok(text.length > 0, `${b.locale} ${d.reasonCode}`);
          assert.ok(!text.includes('{'), text);
          if (d.action !== 'none') {
            const shown = d.action === 'switch' ? d.targetProfileId : d.currentProfileId;
            assert.ok(text.includes(nameOf(shown)), `${b.locale} ${d.reasonCode}: ${text}`);
          }
          if (d.action === 'switch' && !sessionActive) {
            assert.ok(text.includes(b.smartPickSelectedOnly), 'not connected: only the selection changed');
          }
          if (d.action === 'switch' && !d.targetVerified && d.reasonCode !== 'PICK_SWITCH_PORT_ONLY') {
            assert.ok(text.includes(b.smartPickUnverifiedNote), 'an unverified pick says so');
          }
        }
      }
    }
    assert.equal(seenCodes.size, 10);
  });

  it('wiring: one shared tester, run guards, rollback switch, scope checks, no timers and no background runs', () => {
    const picker = readEts('core/FastestNodePicker.ets');
    assert.ok(!picker.includes('@kit'), 'pure logic only');
    assert.ok(!/setInterval|setTimeout/.test(picker), 'no timers');

    const index = readEts('pages/Index.ets');
    const pick = sliceBetween(index, 'private async handleStartSmartPick(', '\n  private ');
    for (const needle of [
      'this.batchLatencyCoordinator.runBatch(',
      'FastestNodePicker.planCandidates(',
      'this.settingsSnap.lowPowerModeEnabled',
      'ctrl.getVerifyEpoch()',
      'FastestNodePicker.checkRunStillValid(',
      'FastestNodePicker.decide(',
      // Scope, per-app nodes, DNS and MTU come from the verified running session (risk 1), the same
      // check the global pick and failover use; it covers the split validity and dedicated nodes.
      'this.verifyFailoverPreservedBlueprint(',
      "kind: 'smart_pick'",
      'this.switchProfileWithRollback(',
      'this.nodeFailoverPolicy.onManualSelect(',
      'store.recordTcpLatencyCheckResult('
    ]) {
      assert.ok(pick.includes(needle), needle);
    }
    // Scope and per-app node checks run before a running session is touched; port results never
    // reach the verified fields; a superseded run leaves a newer pick's flag alone.
    assert.ok(pick.indexOf('if (sessionActive) {') < pick.indexOf('this.verifyFailoverPreservedBlueprint('));
    assert.ok(pick.indexOf('this.verifyFailoverPreservedBlueprint(') < pick.indexOf('this.switchProfileWithRollback('));
    assert.ok(!pick.includes('splitStore.resolveEffectiveSplitConfig('), 'the pending split draft is never read for a pick');
    assert.ok(!pick.includes('recordVerifiedLatency') && !pick.includes("'tunnel_verified'"));
    assert.ok(pick.includes('if (myPickToken === this.activeSmartPickToken) {'));
    // Started only by a tap: the profiles-page buttons and the Clash url-test group action.
    assert.equal(index.split('this.handleStartSmartPick(').length - 1, 2, 'started only from tap handlers');
    assert.ok(sliceBetween(index, 'private handleClashGroupSmartPick(', '\n  private ').includes('this.handleStartSmartPick('));
    assert.ok(index.includes('onStartSmartPick: (profileIds: Array<string>, scopeLabel: string) => {'));
    assert.ok(index.includes('this.lifecycle.hide = () => this.clientHide();'));
    assert.ok(/onPageHide\(\): void \{[^]*?this\.lifecycle\.hide\(\);/.test(index));
    assert.ok(/private clientHide\(\): void \{[\s\S]*?this\.cancelActiveBatchLatencyTest\('page_hidden'\);/.test(index));
    const sync = sliceBetween(index, 'private syncRuntimeAndRefreshUi(', '\n  private ');
    assert.ok(sync.includes('this.recordNodeQualityFromEvidence(evidence);'));
    const cancel = sliceBetween(index, 'private cancelActiveBatchLatencyTest(', '\n  private ');
    assert.ok(cancel.includes('this.smartPickRunning = false;'));
    assert.ok(cancel.includes('smartPickCancelled'));

    const ctrl = readEts('core/ConnectionController.ets');
    assert.ok(/public getVerifyEpoch\(\): number \{\s*return this\.verifyEpoch;/.test(ctrl));

    const view = readEts('ui/ProfilesTabView.ets');
    assert.ok(view.includes('onStartSmartPick: (profileIds: Array<string>, scopeLabel: string) => void = () => {};'));
    assert.ok(view.includes('@Prop smartPickRunning: boolean = false;'));
    const subPick = sliceBetween(view, 'Button(this.t().smartPickAction)', '.onClick(');
    assert.ok(subPick.includes('.accessibilityText('));
    assert.ok(subPick.includes('ThemeMetrics.TOUCH_MIN'));
    assert.ok(view.includes('this.onStartSmartPick(this.getProfileIdsForSubscription(sub.sourceId), sub.name);'));
    assert.ok(view.includes('this.onStartSmartPick(this.getCurrentVisibleProfileIds(), this.t().profilesTestFilteredScope);'));
  });
});

// Risk 1: the group / filter pick and the global pick are the same automated recommendation. While a
// session runs A (dedicated node X, MTU 1400, active scope), a pending split/DNS draft B (node Y, MTU
// 1320) must never ride along: not on the switch, not on the rollback; pin and leaving the page cancel
// a switch that is still stopping the old session.
describe('Daily feature 8 (behaviour): group pick shares the running snapshot and the cancellable switch', () => {
  let ProbeModels;
  let HarnessMod;

  before(async () => {
    const done = new Set();
    for (const rel of [
      'common/ProbeModels.ets',
      'core/ProfileSwitchCoordinator.ets',
      'core/MiniBoxRoutingCompiler.ets',
      'core/ProfileConfigManager.ets',
      'core/FastestNodePicker.ets',
      'core/LocaleManager.ets',
      // Index imports the real selector for its mini-box gate (miniRunnableGate, the group pick's scope).
      'core/SmartNodeSelector.ets'
    ]) {
      transpileClosure(rel, tmpDir, done);
    }
    ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
    const idxJs = compileMethodsToClass(readEts('pages/Index.ets'), 'GroupPickHarness', [
      'private async handleStartSmartPick(',
      'private cancelActiveBatchLatencyTest(',
      'private miniRunnableGate(',
      'private miniPickScope(',
      'private cancelActiveSmartNodeSelection(',
      'private cancelActiveFailoverSwitch(',
      'private cancelAnyInFlightSwitch(',
      'private verifyFailoverPreservedBlueprint(',
      'private async cleanupUnfinishedSwitchAttempt(',
      'private async switchProfileWithRollback(',
      'private applyNodeFailoverSave(',
      'private hasActiveClashRoutingGroup(',
      'private getActiveClashRoutingGroupRecord(',
      'private getActiveClashRoutingGroupName(',
      'private isConnectionStateBusyForProfileMutation(',
      'private realSamplesFor(',
      'private profileNameOf('
    ]);
    const modPath = path.join(tmpDir, `group_pick_harness_${Date.now()}.mjs`);
    fs.writeFileSync(modPath, `import { ConnectionState, SplitTunnelMode } from './common/ProbeModels.mjs';
import { ProfileSwitchCoordinator } from './core/ProfileSwitchCoordinator.mjs';
import { ProfileConfigManager } from './core/ProfileConfigManager.mjs';
import { FastestNodePicker } from './core/FastestNodePicker.mjs';
import { LocaleManager } from './core/LocaleManager.mjs';
import { SmartNodeSelector, SMART_MAX_RUNNABLE_CHECKS } from './core/SmartNodeSelector.mjs';
const FAILOVER_MAX_CANDIDATES = 8;
const ProfileLatencyService = { probeTcpEndpoint: async () => { throw new Error('the harness never probes'); } };
${idxJs}`, 'utf8');
    HarnessMod = await import(pathToFileURL(modPath).href);
  });

  function wire({ slowStop = true, verifiedReceipt = true, failTarget = false, pinned = false } = {}) {
    const S = ProbeModels.ConnectionState;
    const activeX = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      allowedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_translate'],
      userDirectDomains: [],
      userProxyDomains: ['active-x.example'],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [{ serviceId: 'google_translate', profileId: 'node_x', outboundTag: 'out-svc-x', dnsServerTag: 'dns-svc-x' }],
      valid: true,
      requiresScopeConfirmation: false,
      scopeExpansionConfirmed: true,
      candidateScopeFingerprint: 'fp_active_x',
      summaryText: 'Active X'
    };
    const draftY = {
      ...activeX,
      userProxyDomains: ['draft-y.example'],
      serviceNodeBindings: [{ serviceId: 'google_translate', profileId: 'node_y', outboundTag: 'out-svc-y', dnsServerTag: 'dns-svc-y' }],
      candidateScopeFingerprint: 'fp_draft_y',
      summaryText: 'Draft Y'
    };
    const activeDns = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };
    let selectedId = 'node_a';
    let state = S.CONNECTED;
    let ctrlGen = 10;
    const stopDeferred = deferred();
    const started = [];
    const metas = new Map([
      ['node_a', { profileId: 'node_a', name: 'Node A', sourceId: 'src', isFavorite: false, lastVerifiedLatencyMs: -1 }],
      ['node_b', { profileId: 'node_b', name: 'Node B', sourceId: 'src', isFavorite: false, lastVerifiedLatencyMs: -1 }]
    ]);

    const idx = new HarnessMod.GroupPickHarness();
    Object.assign(idx, {
      connState: state,
      isDeletingBusy: false,
      batchLatencyRunning: false,
      batchLatencyProgressText: '',
      checkingLatencyProfileId: '',
      isSwitchingProfile: false,
      isBusy: false,
      isStoppingBusy: false,
      smartPickRunning: false,
      smartPickProgressText: '',
      activeBatchLatencyUiToken: 0,
      activeSingleLatencyUiToken: 0,
      activeSmartPickToken: 0,
      activeSmartPickUiToken: 0,
      activeSwitchExec: null,
      switchExecSeq: 0,
      isPhysicalOnline: true,
      profileBannerText: '',
      profileBannerIsError: false,
      failoverFeedbackText: '',
      failoverFeedbackIsError: false,
      settingsFeedbackText: '',
      settingsFeedbackIsError: false,
      failoverSwitchSyncRev: 0,
      failoverPinSyncRev: 0,
      clashGroupsDoc: { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] },
      failoverSettings: { enabled: false, pinned, candidateProfileIds: [] },
      settingsSnap: { mtu: 1320, lowPowerModeEnabled: false, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true, ipv6DualStackEnabled: false },
      appliedSplitSnapshot: { tag: 'active_x' },
      appliedSplitResolution: activeX,
      activePrimaryProfileId: 'node_a',
      serviceGroupsDoc: { packVersion: 'v1', groups: [] },
      rulePackManager: { getStatus: () => ({ activeVersion: 'v1' }) },
      nodeQualityStore: null,
      lastFailoverBlueprint: verifiedReceipt
        ? {
            receiptVerified: true,
            appliedScopeFingerprint: 'fp_active_x',
            splitResolution: activeX,
            appliedSplitSnapshot: { tag: 'active_x' },
            dnsPolicy: activeDns,
            mtu: 1400,
            acceptIpv6: false,
            rulePackVersion: 'v1',
            serviceGroupsVersion: 'v1',
            dedicatedProfileIds: ['node_x']
          }
        : null
    });
    idx.smartNodeCoordinator = { isRunning: () => false, cancel: () => {} };
    idx.nodeFailoverPolicy = { cancelPendingSwitch: () => {}, updateSettings: () => {}, onManualSelect: () => {} };
    idx.batchLatencyCoordinator = {
      isRunning: () => false,
      cancel: () => {},
      // Fake tester: port answers only (no real-channel record), B is much faster than A.
      runBatch: async (targets, scopeLabel, _probe, _onProgress, onItem) => {
        const results = targets.map((t) => ({
          profileId: t.profileId,
          label: t.label,
          status: 'tcp_reachable',
          tcpLatencyMs: t.profileId === 'node_b' ? 40 : 300,
          proxyVerified: false,
          checkedAtMs: Date.now(),
          errorMessage: ''
        }));
        for (const r of results) {
          onItem(r, 1);
        }
        return { runId: 1, running: false, cancelled: false, cancelReason: '', scopeLabel, totalCount: results.length, completedCount: results.length, reachableCount: results.length, timeoutCount: 0, failedCount: 0, results };
      }
    };
    idx.probeService = { getSelfBundleName: () => 'com.linkflow.self' };
    idx.splitStore = { resolveEffectiveSplitConfig: () => draftY };
    idx.profileStore = {
      getSelectedProfileId: () => selectedId,
      selectProfile: (id) => { selectedId = id; return true; },
      getProfileMeta: (id) => metas.get(id) ?? null,
      recordTcpLatencyCheckResult: () => true,
      resolveProfileForConnect: (id) => ({
        ok: true,
        profile: { profileId: id, label: id, protocol: 'vless', server: '203.0.113.1', serverPort: 443 },
        errorCode: '',
        errorMessage: ''
      })
    };
    idx.controller = {
      bumpConfigRevision: () => {},
      getVerifyEpoch: () => 7,
      isPhysicalNetworkAvailable: () => true,
      getStateSnapshot: () => ({ state, generation: ctrlGen, errorCode: '', errorMessage: '' }),
      getActiveScopeReceipt: () => ({
        active: verifiedReceipt,
        appliedScopeFingerprint: 'fp_active_x',
        appliedSplitMode: activeX.mode,
        appliedRoutingPolicy: activeX.routingPolicy
      }),
      getActiveSessionDnsPolicy: () => activeDns,
      getActiveSessionMtu: () => 1400,
      stopForControlledSwitch: async () => {
        state = slowStop ? S.DISCONNECTING : S.DISCONNECTED;
        idx.connState = state;
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      awaitSessionSettlement: async () => {
        if (state === S.DISCONNECTING) {
          await stopDeferred.promise;
          state = S.DISCONNECTED;
          idx.connState = state;
        }
        return { state, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      startFormalClientSession: async (profile, splitRes, dnsPolicy, mtu, _lp, _ar, _bg, extraEntries) => {
        ctrlGen += 1;
        state = failTarget && profile.profileId === 'node_b' ? S.FAILED : S.CONNECTED;
        idx.connState = state;
        started.push({ profileId: profile.profileId, splitRes, dnsPolicy, mtu, extraEntries });
        return { state, generation: ctrlGen, errorCode: state === S.FAILED ? 'ERR_SYNTHETIC' : '', errorMessage: '' };
      },
      stopSessionIfGenerationMatches: async () => {
        state = S.DISCONNECTED;
        idx.connState = state;
        return { state, generation: ctrlGen };
      }
    };
    idx.resolveExtraOutboundsForSplit = (splitRes, primaryId) => ({
      ok: true,
      entries: (splitRes.serviceNodeBindings || [])
        .filter((b) => b.profileId !== primaryId)
        .map((b) => ({ profileId: b.profileId, outboundTag: b.outboundTag, dnsServerTag: b.dnsServerTag, profile: { profileId: b.profileId } })),
      errorCode: '',
      errorMessage: ''
    });
    idx.collectDedicatedBindingProfileIds = () => ['node_y'];
    idx.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    for (const noop of ['refreshProfilesView', 'refreshNodeFailoverLists', 'refreshNodeFailoverView', 'syncRuntimeAndRefreshUi', 'updateQuickSurfaceStatusText']) {
      idx[noop] = () => {};
    }
    return { idx, stopDeferred, started, getSelectedId: () => selectedId };
  }

  for (const event of ['epoch', 'offline', 'controller', 'manual']) {
    it('group pick never records a delayed result after ' + event, async () => {
      const { idx, started, getSelectedId } = wire({ slowStop: false });
      let writes = 0;
      let resolutions = 0;
      idx.profileStore.recordTcpLatencyCheckResult = () => { writes++; };
      const resolve = idx.profileStore.resolveProfileForConnect;
      idx.profileStore.resolveProfileForConnect = (id) => { resolutions++; return resolve(id); };
      const runBatch = idx.batchLatencyCoordinator.runBatch;
      idx.batchLatencyCoordinator.runBatch = async (...args) => {
        await Promise.resolve();
        if (event === 'epoch') idx.controller.getVerifyEpoch = () => 8;
        if (event === 'offline') idx.controller.isPhysicalNetworkAvailable = () => false;
        if (event === 'controller') idx.controller = { ...idx.controller };
        if (event === 'manual') idx.profileStore.selectProfile('node_c');
        try { await args[2]('node_b', 1); } catch { /* stale probe would reach the harness stub */ }
        return runBatch(...args);
      };
      await idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
      assert.deepEqual([writes, started.length, getSelectedId(), resolutions], [0, 0, event === 'manual' ? 'node_c' : 'node_a', 0]);
      assert.equal(idx.smartPickRunning, false);
      assert.equal(idx.batchLatencyRunning, false);
    });
  }

  it('group pick observes controller offline before the next UI refresh and opens no batch', async () => {
    const { idx, started, getSelectedId } = wire({ slowStop: false });
    idx.controller.isPhysicalNetworkAvailable = () => false;
    let batches = 0;
    const runBatch = idx.batchLatencyCoordinator.runBatch;
    idx.batchLatencyCoordinator.runBatch = (...args) => { batches++; return runBatch(...args); };
    await idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
    assert.deepEqual([batches, started.length, getSelectedId(), idx.smartPickRunning], [0, 0, 'node_a', false]);
  });

  it('connected: switches with the running A (X, MTU 1400, active scope and DNS), never the draft B', async () => {
    const c = wire({ slowStop: true });
    const run = c.idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
    await new Promise((r) => setImmediate(r));
    assert.equal(c.idx.activeSwitchExec?.kind, 'smart_pick', 'a group pick runs as the cancellable smart-pick switch');
    assert.ok(c.idx.activeSwitchExec?.blueprint, 'it carries the verified running blueprint');
    c.stopDeferred.resolve();
    await run;
    assert.equal(c.started.length, 1);
    assert.equal(c.started[0].profileId, 'node_b');
    assert.equal(c.started[0].mtu, 1400, 'running MTU, not the draft 1320');
    assert.deepEqual(c.started[0].extraEntries.map((e) => e.profileId), ['node_x'], 'running dedicated node X, not draft Y');
    assert.deepEqual(c.started[0].splitRes.userProxyDomains, ['active-x.example']);
    assert.equal(c.started[0].dnsPolicy.remoteDnsServer, '1.1.1.1', 'running DNS, not the default draft');
    assert.equal(c.getSelectedId(), 'node_b');
    assert.equal(c.idx.activeSwitchExec, null);
    assert.equal(c.idx.isSwitchingProfile, false);
  });

  it('pinning while A is still stopping cancels the switch: B never starts, and the stopped session is explained', async () => {
    const c = wire({ slowStop: true });
    const run = c.idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
    await new Promise((r) => setImmediate(r));
    c.idx.applyNodeFailoverSave({ ok: true, errorCode: '', settings: { enabled: false, pinned: true, candidateProfileIds: [] } }, 'pin');
    c.stopDeferred.resolve();
    await run;
    assert.equal(c.started.some((s) => s.profileId === 'node_b'), false, 'pin: B must not start');
    assert.equal(c.getSelectedId(), 'node_a', 'pin: selection stays A');
    assert.equal(c.idx.smartPickRunning, false);
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    assert.equal(c.idx.profileBannerText, zh.smartPickPinnedStopped, 'A was already stopped: say so and how to resume');
    assert.equal(c.idx.profileBannerIsError, true);
  });

  it('leaving the tab or locking the screen while A is stopping does not strand the user: the switch finishes on B', async () => {
    for (const reason of ['left_profiles_tab', 'page_hidden']) {
      const c = wire({ slowStop: true });
      const run = c.idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
      await new Promise((r) => setImmediate(r));
      c.idx.cancelActiveSmartNodeSelection(reason);
      c.stopDeferred.resolve();
      await run;
      assert.equal(c.started.length, 1, `${reason}: exactly one start, no half-done switch`);
      assert.equal(c.started[0].profileId, 'node_b', reason);
      assert.equal(c.started[0].mtu, 1400, `${reason}: still the running snapshot`);
      assert.deepEqual(c.started[0].extraEntries.map((e) => e.profileId), ['node_x'], reason);
      assert.equal(c.getSelectedId(), 'node_b', reason);
      assert.equal(c.idx.activeSwitchExec, null, reason);
      assert.equal(c.idx.isSwitchingProfile, false, reason);
    }
  });

  it('a failed target rolls back to A with the same running snapshot, never the draft', async () => {
    const c = wire({ slowStop: false, failTarget: true });
    await c.idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
    const rollback = c.started.find((s) => s.profileId === 'node_a');
    assert.ok(rollback !== undefined, 'A is reconnected after B fails');
    assert.equal(rollback.mtu, 1400);
    assert.deepEqual(rollback.extraEntries.map((e) => e.profileId), ['node_x']);
    assert.deepEqual(rollback.splitRes.userProxyDomains, ['active-x.example']);
    assert.equal(c.getSelectedId(), 'node_a');
  });

  it('an unverified running context pauses the pick; pinned blocks it; nothing starts', async () => {
    const unverified = wire({ slowStop: false, verifiedReceipt: false });
    await unverified.idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
    assert.equal(unverified.started.length, 0);
    assert.equal(unverified.getSelectedId(), 'node_a');
    assert.equal(unverified.idx.profileBannerIsError, true);

    const pinned = wire({ slowStop: false, pinned: true });
    await pinned.idx.handleStartSmartPick(['node_a', 'node_b'], 'Group');
    assert.equal(pinned.started.length, 0);
    assert.equal(pinned.getSelectedId(), 'node_a', 'the pinned node is never replaced by a pick');
  });
});
