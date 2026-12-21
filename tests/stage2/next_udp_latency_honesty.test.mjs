// Risk 3: TCP port checks mean nothing for UDP (QUIC) nodes such as Hysteria2 and TUIC.
// - A failed TCP handshake must not mark such a node unavailable; a successful one must not count as
//   a working tunnel.
// - Single, batch, group and global picks skip the TCP check for them; mixed groups show either a
//   real-channel result or "not verified", never an invented score.
// Synthetic metas and probe results only: no network, no device, fake clock.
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
const NOW = 1_800_000_000_000;
const H = 60 * 60 * 1000;

let tmpDir = '';
let StoreMod;
let BatchMod;
let PickMod;
let SmartMod;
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

function meta(profileId, protocol, extra = {}) {
  return {
    profileId,
    name: profileId,
    regionTag: '',
    protocol,
    maskedServer: 'n***.example.invalid',
    serverPort: 443,
    tlsEnabled: true,
    hasReality: false,
    utlsFingerprint: '',
    flow: '',
    cipherMethod: '',
    alterId: 0,
    dedupHash: `h_${profileId}`,
    sourceId: 'src',
    sourceKind: 'clash_yaml',
    createdAtMs: NOW - 10 * H,
    updatedAtMs: NOW - 10 * H,
    lastUsedAtMs: 0,
    lastVerifiedLatencyMs: -1,
    ...extra
  };
}

const tcpFailed = { lastTcpLatencyMs: -1, lastTcpCheckedAtMs: NOW - 60_000, lastTcpReachable: false, lastTcpTimedOut: false };
const tcpOk = { lastTcpLatencyMs: 35, lastTcpCheckedAtMs: NOW - 60_000, lastTcpReachable: true, lastTcpTimedOut: false };
const verified = {
  lastVerifiedLatencyMs: 140,
  lastVerifiedCheckedAtMs: NOW - 5 * 60_000,
  lastLatencyCheckedAtMs: NOW - 5 * 60_000,
  lastLatencySource: 'tunnel_verified',
  lastLatencyReachable: true
};

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-next-udp-'));
  const done = new Set();
  for (const rel of ['core/ProfileStore.ets', 'core/BatchLatencyTestCoordinator.ets', 'core/FastestNodePicker.ets', 'core/SmartNodeSelector.ets', 'core/LocaleManager.ets']) {
    transpileClosure(rel, tmpDir, done);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  StoreMod = await load('core/ProfileStore.mjs');
  BatchMod = await load('core/BatchLatencyTestCoordinator.mjs');
  PickMod = await load('core/FastestNodePicker.mjs');
  SmartMod = await load('core/SmartNodeSelector.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Risk 3: UDP nodes are never judged by a TCP port check', () => {
  it('knows which protocols a TCP port check can say something about', () => {
    const S = StoreMod.ProfileStore;
    for (const p of ['hysteria2', 'tuic']) {
      assert.equal(S.isTcpPortCheckMeaningful(p), false, p);
    }
    for (const p of ['vless', 'vmess', 'trojan', 'shadowsocks', 'anytls']) {
      assert.equal(S.isTcpPortCheckMeaningful(p), true, p);
    }
  });

  it('shows a UDP node with only TCP records as not verified: neither "port down" nor "available"', () => {
    const S = StoreMod.ProfileStore;
    for (const protocol of ['hysteria2', 'tuic']) {
      const failed = S.evaluateLatencyDisplayState(meta('u1', protocol, tcpFailed));
      assert.notEqual(failed.effectiveStatus, 'tcp_failed', `${protocol}: a TCP failure is not a node failure`);
      assert.equal(failed.isCurrentlyAvailable, false);
      assert.equal(failed.tcpNotApplicable, true);
      const okPort = S.evaluateLatencyDisplayState(meta('u2', protocol, tcpOk));
      assert.notEqual(okPort.effectiveStatus, 'tcp_ok', `${protocol}: an open TCP port is not a working tunnel`);
      assert.equal(okPort.isCurrentlyAvailable, false);
      const real = S.evaluateLatencyDisplayState(meta('u3', protocol, { ...tcpFailed, ...verified }));
      assert.equal(real.effectiveStatus, 'verified_ok', `${protocol}: real-channel evidence still counts`);
      assert.equal(real.verifiedMs, 140);
    }
    // TCP protocols keep their behaviour.
    assert.equal(S.evaluateLatencyDisplayState(meta('t1', 'vless', tcpFailed)).effectiveStatus, 'tcp_failed');
    assert.equal(S.evaluateLatencyDisplayState(meta('t2', 'trojan', tcpOk)).effectiveStatus, 'tcp_ok');
    assert.equal(S.evaluateLatencyDisplayState(meta('t3', 'vless', tcpOk)).tcpNotApplicable, false);
  });

  it('the shared tester reports "not applicable" instead of a failure, and counts it apart', async () => {
    const coord = new BatchMod.BatchLatencyTestCoordinator(3, () => NOW);
    const progress = await coord.runBatch(
      [
        { profileId: 'hy2', label: 'hy2', sourceId: 'src' },
        { profileId: 'vl', label: 'vl', sourceId: 'src' }
      ],
      'mixed',
      async (pid) => (pid === 'hy2'
        ? { reachable: false, latencyMs: -1, timedOut: false, errorMessage: '', notApplicable: true }
        : { reachable: true, latencyMs: 80, timedOut: false, errorMessage: '' })
    );
    const byId = new Map(progress.results.map((r) => [r.profileId, r]));
    assert.equal(byId.get('hy2').status, 'not_applicable');
    assert.equal(byId.get('hy2').tcpLatencyMs, -1);
    assert.equal(byId.get('hy2').proxyVerified, false);
    assert.equal(byId.get('vl').status, 'tcp_reachable');
    assert.equal(progress.failedCount, 0, 'a skipped UDP node is not a failure');
    assert.equal(progress.timeoutCount, 0);
    assert.equal(progress.reachableCount, 1);
    assert.equal(progress.completedCount, 2);
    assert.equal(progress.notApplicableCount, 1);
  });

  it('group pick: mixed groups rank UDP nodes only on real evidence and never switch on guesses', () => {
    const P = PickMod.FastestNodePicker;
    const input = (profileId, tcpStatus, tcpLatencyMs, realSamples = []) => ({ profileId, tcpStatus, tcpLatencyMs, realSamples });
    const okSample = { atMs: NOW - H, ok: true, latencyMs: 120 };
    const ranked = P.rank([
      input('hy2_unverified', 'not_applicable', -1),
      input('vless_port', 'tcp_reachable', 80),
      input('tuic_verified', 'not_applicable', -1, [okSample])
    ], NOW);
    assert.deepEqual(ranked.map((r) => r.profileId), ['tuic_verified', 'vless_port', 'hy2_unverified']);
    assert.equal(ranked[0].tier, 'verified');
    assert.equal(ranked[2].tier, 'unverified');
    assert.equal(ranked[2].scoreMs, -1, 'no evidence, no score');

    // The current UDP node has no evidence against it: an open port elsewhere does not replace it.
    const keep = P.decide([input('hy2_cur', 'not_applicable', -1), input('vless_port', 'tcp_reachable', 40)], 'hy2_cur', NOW);
    assert.equal(keep.action, 'keep');
    assert.equal(keep.reasonCode, 'PICK_KEEP_NO_BETTER');
    // Real-channel evidence does.
    const sw = P.decide([input('hy2_cur', 'not_applicable', -1), input('tuic_ok', 'not_applicable', -1, [okSample])], 'hy2_cur', NOW);
    assert.equal(sw.action, 'switch');
    assert.equal(sw.targetProfileId, 'tuic_ok');
    assert.equal(sw.targetVerified, true);
    // Only UDP nodes without evidence: nothing is chosen, and the message says why.
    const none = P.decide([input('a', 'not_applicable', -1), input('b', 'not_applicable', -1)], '', NOW);
    assert.equal(none.action, 'none');
    assert.equal(none.reasonCode, 'PICK_NO_EVIDENCE');
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      const text = P.describeDecision(none, () => '', b, false);
      assert.equal(text, b.smartPickNoEvidence);
      assert.ok(text.length > 0 && !text.includes('{'));
    }
  });

  it('global pick: never probes UDP nodes over TCP and never selects them without real evidence', async () => {
    const Sel = SmartMod.SmartNodeSelector;
    assert.equal(Sel.evaluateCandidate(meta('h', 'hysteria2', tcpFailed), NOW).tier, 'untested');
    assert.equal(Sel.evaluateCandidate(meta('h', 'hysteria2', tcpOk), NOW).selectable, false);
    assert.equal(Sel.evaluateCandidate(meta('h', 'hysteria2', verified), NOW).tier, 'fresh_verified');

    const probed = [];
    const coord = new SmartMod.SmartNodeSelectionCoordinator(new BatchMod.BatchLatencyTestCoordinator(3, () => NOW), () => NOW);
    const decision = await coord.runSmartSelection(
      {
        candidates: [meta('hy2', 'hysteria2'), meta('tuic', 'tuic'), meta('vl', 'vless')],
        currentSelectedId: 'hy2',
        pinnedCurrentNode: false,
        dedicatedBindingProfileIds: [],
        isPhysicalOnline: true,
        probeIfNoFreshRecord: true
      },
      async (pid) => {
        probed.push(pid);
        return { reachable: true, latencyMs: 50, timedOut: false, errorMessage: '' };
      }
    );
    assert.deepEqual(probed, ['vl'], 'only the TCP node is port-checked');
    const evals = new Map(decision.evaluations.map((e) => [e.profileId, e]));
    assert.equal(evals.get('hy2').selectable, false);
    assert.equal(evals.get('tuic').selectable, false);
    assert.equal(evals.get('hy2').endToEndVerified, false);
  });

  it('wiring: every probe entry skips UDP nodes and port results never land on them', () => {
    const index = readEts('pages/Index.ets');
    for (const fn of ['private async handleCheckProfileLatency(', 'private async handleStartBatchLatencyTest(', 'private async handleStartSmartPick(']) {
      const body = sliceBetween(index, fn, '\n  private ');
      assert.ok(body.includes('ProfileStore.isTcpPortCheckMeaningful('), `${fn} skips the TCP check for UDP nodes`);
      assert.ok(body.includes('notApplicable: true'), fn);
    }
    const store = readEts('core/ProfileStore.ets');
    const rec = sliceBetween(store, 'public recordTcpLatencyCheckResult(', '\n  public ');
    assert.ok(rec.includes('ProfileStore.isTcpPortCheckMeaningful('), 'a TCP result is never stored on a UDP node');
  });
});
