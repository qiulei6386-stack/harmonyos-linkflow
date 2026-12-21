// Stage 7 (keepalive), deterministic pieces on a fake clock:
// - a timer callback that is no longer current must not clear the current timer's handle (otherwise a
//   stop or revoke cannot cancel it and the app is woken once for nothing);
// - old "offline" evidence must not block a network that has come back, and failures seen before a
//   session (or before a switch) must not count against the next one.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ETS_ROOT = path.join(path.resolve(__dirname, '..', '..'), 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let SchedMod;
let RecMod;
let FailoverMod;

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-next-keepalive-timers-'));
  const done = new Set();
  for (const rel of ['core/RetryScheduler.ets', 'core/GradedRecoveryExecutor.ets', 'core/NodeFailoverPolicy.ets']) {
    transpileClosure(rel, tmpDir, done);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  SchedMod = await load('core/RetryScheduler.mjs');
  RecMod = await load('core/GradedRecoveryExecutor.mjs');
  FailoverMod = await load('core/NodeFailoverPolicy.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

// A fake timer service that counts every wake-up. `dispatched(id)` hands out a callback as if the
// platform had already queued it before it was cancelled (a cancel that came too late).
function fakeTimers() {
  let now = 0;
  let seq = 0;
  let wakes = 0;
  const timers = new Map();
  const all = new Map();
  return {
    schedule: (cb, ms) => {
      seq += 1;
      const entry = { cb, at: now + ms };
      timers.set(seq, entry);
      all.set(seq, entry);
      return seq;
    },
    cancel: (id) => { timers.delete(id); },
    dispatched: (id) => all.get(id).cb,
    lastId: () => seq,
    pending: () => timers.size,
    wakes: () => wakes,
    advance(ms) {
      const until = now + ms;
      for (;;) {
        let next = null;
        for (const [id, t] of timers) {
          if (t.at <= until && (next === null || t.at < next[1].at)) next = [id, t];
        }
        if (next === null) break;
        timers.delete(next[0]);
        now = next[1].at;
        wakes += 1;
        next[1].cb();
      }
      now = until;
    },
    now: () => now
  };
}

describe('Stage 7 timers: a stale callback never takes the current timer handle', () => {
  it('RetryScheduler: an old callback that fires late keeps the new timer cancellable; a stop leaves zero wake-ups', () => {
    const t = fakeTimers();
    const s = new SchedMod.RetryScheduler(t.schedule, t.cancel);
    s.resetForGeneration(1);
    let fired = 0;
    assert.equal(s.schedule(1, 1000, () => { fired += 1; }), true);
    const oldId = t.lastId();
    assert.equal(s.schedule(1, 1000, () => { fired += 1; }), true, 'replaces the first timer');
    // The first timer's callback had already been queued: it runs now, late.
    t.dispatched(oldId)();
    assert.equal(fired, 0, 'the old callback does nothing');
    assert.equal(s.hasPending(), true, 'the current timer is still known');
    // The user stops: the current timer is cancelled for real.
    s.cancel();
    assert.equal(t.pending(), 0);
    t.advance(10_000);
    assert.equal(t.wakes(), 0, 'no wake-up after the stop');
    assert.equal(fired, 0);
  });

  it('graded recovery: a late rebuild timeout of an older rebuild keeps the current one cancellable; stop and revoke leave zero wake-ups', () => {
    for (const end of ['stop', 'revoke']) {
      const t = fakeTimers();
      const calls = { l3: 0, l4: 0 };
      const exec = new RecMod.GradedRecoveryExecutor(
        {
          resetOutbound: () => false,
          restartCore: () => false,
          rebuildTunnel: () => { calls.l3 += 1; return true; },
          onTerminalFailure: () => { calls.l4 += 1; }
        },
        { maxOutboundResets: 0, maxCoreRestarts: 0, maxTunRebuilds: 2, baseDelayMs: 1000, maxDelayMs: 8000, tunnelRebuildTimeoutMs: 30_000 },
        t.schedule,
        t.cancel,
        t.now
      );
      exec.startSession(5, true, 1);
      exec.reportFault(5, 'f1', 'ERR_X', 'synthetic', 'LEVEL_3_TUN_REBUILD');
      t.advance(1000);
      assert.equal(calls.l3, 1);
      const firstTimeoutId = t.lastId();
      const op1 = exec.getStats().pendingRebuildOpId;
      assert.equal(exec.onTunnelRebuildOutcome(5, false, 'synthetic_failed', op1), true);
      // The second rebuild arms its own timeout.
      t.advance(10_000);
      assert.equal(calls.l3, 2);
      assert.equal(exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
      // The first rebuild's timeout had already been queued and runs late.
      t.dispatched(firstTimeoutId)();
      assert.equal(exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT', 'the late timeout changes nothing');
      if (end === 'stop') {
        exec.onUserManualStop();
      } else {
        exec.onAuthorizationRevoked();
      }
      assert.equal(t.pending(), 0, `${end}: every timer is cancelled`);
      const wakesBefore = t.wakes();
      t.advance(120_000);
      assert.equal(t.wakes(), wakesBefore, `${end}: no wake-up afterwards`);
      assert.equal(calls.l4, 0);
    }
  });
});

describe('Stage 7 graded recovery: the last L3 during an outage', () => {
  function rig(rebuildAccepts = () => true) {
    const t = fakeTimers();
    const calls = { l3: 0, l4: 0, paused: [] };
    const exec = new RecMod.GradedRecoveryExecutor(
      {
        resetOutbound: () => false,
        restartCore: () => false,
        rebuildTunnel: () => { calls.l3 += 1; return rebuildAccepts(); },
        onTerminalFailure: () => { calls.l4 += 1; },
        onRebuildPausedOffline: (generation, operationId) => { calls.paused.push([generation, operationId]); }
      },
      { maxOutboundResets: 0, maxCoreRestarts: 0, maxTunRebuilds: 1, baseDelayMs: 1000, maxDelayMs: 8000, tunnelRebuildTimeoutMs: 30_000 },
      t.schedule,
      t.cancel,
      t.now
    );
    exec.startSession(9, true, 1);
    exec.reportFault(9, 'f', 'ERR_TUN_IO_EXITED', 'synthetic', 'LEVEL_3_TUN_REBUILD');
    t.advance(1000);
    return { t, calls, exec, op1: exec.getStats().pendingRebuildOpId };
  }

  it('failure or timeout offline tells the extension once, with the original operation id; online failures do not', () => {
    const fail = rig();
    fail.exec.setNetworkAvailable(false, 2);
    fail.exec.onTunnelRebuildOutcome(9, false, 'synthetic_failed', fail.op1);
    assert.equal(fail.exec.getStats().episodeStage, 'OFFLINE_PAUSED');
    assert.deepEqual(fail.calls.paused, [[9, fail.op1]]);
    assert.equal(fail.exec.getStats().offlineRetryRefundCount, 1);

    const timeout = rig();
    timeout.exec.setNetworkAvailable(false, 2);
    timeout.t.advance(30_000);
    assert.equal(timeout.exec.getStats().episodeStage, 'OFFLINE_PAUSED');
    assert.deepEqual(timeout.calls.paused, [[9, timeout.op1]]);
    assert.equal(timeout.calls.l4, 0);
    assert.equal(timeout.t.pending(), 0, 'no timer while paused offline');

    const online = rig();
    online.exec.onTunnelRebuildOutcome(9, false, 'synthetic_failed', online.op1);
    assert.deepEqual(online.calls.paused, []);
    assert.equal(online.exec.getStats().episodeStage, 'TERMINAL_FAILURE', 'a real failure online still ends the episode');
  });

  it('an abandoned rebuild that never reports its exit holds the next one back for one rebuild window only', () => {
    let busy = false;
    const r = rig(() => !busy);
    // op1 was accepted; it then times out offline and never reports back (stuck in the extension).
    busy = true;
    r.exec.setNetworkAvailable(false, 2);
    r.t.advance(30_000);
    r.exec.setNetworkAvailable(true, 3);
    r.t.advance(0);
    assert.equal(r.calls.l3, 1, 'held back: the old rebuild has not left');
    assert.equal(r.exec.getStats().deferredRebuildCount, 1);
    assert.equal(r.exec.getStats().episodeStage, 'RECOVERY_SCHEDULED');
    // After one rebuild window it is tried once; the extension still refuses (stuck), which is a real
    // failure now and ends the episode honestly instead of waiting forever.
    r.t.advance(30_000);
    assert.equal(r.calls.l3, 2);
    assert.equal(r.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    assert.equal(r.t.pending(), 0);
    busy = false;
  });

  it('the old rebuild reporting its exit releases the held-back one at once', () => {
    const r = rig();
    r.exec.setNetworkAvailable(false, 2);
    r.t.advance(30_000);
    r.exec.setNetworkAvailable(true, 3);
    r.t.advance(0);
    assert.equal(r.calls.l3, 1);
    assert.equal(r.exec.onTunnelRebuildOutcome(9, false, 'late_exit', r.op1), false, 'its result counts for nothing');
    r.t.advance(0);
    assert.equal(r.calls.l3, 2, 'the one new rebuild runs right after');
    const op2 = r.exec.getStats().pendingRebuildOpId;
    assert.ok(op2 > r.op1);
    assert.equal(r.exec.onTunnelRebuildOutcome(9, true, 'ok', op2), true);
    assert.equal(r.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');
    assert.equal(r.calls.l4, 0);
  });
});

describe('Stage 7 failover policy: old evidence never blocks a new network or crosses sessions', () => {
  const failedL4 = (activeProfileId, extra = {}) => ({
    activeProfileId,
    connectionState: 'FAILED',
    errorCode: 'ERR_RECOVERY_TERMINAL_L4',
    physicalOnline: true,
    endToEndStatus: 'UNTESTED',
    endToEndCheckedAtMs: 0,
    ...extra
  });
  const connected = (activeProfileId, status, checkedAtMs, extra = {}) => ({
    activeProfileId,
    connectionState: 'CONNECTED',
    errorCode: '',
    physicalOnline: true,
    endToEndStatus: status,
    endToEndCheckedAtMs: checkedAtMs,
    ...extra
  });
  const policy = () => {
    const p = new FailoverMod.NodeFailoverPolicy(() => true);
    p.updateSettings({ enabled: true, candidateProfileIds: ['node_b', 'node_c'], pinned: false });
    p.onUserStarted(0);
    return p;
  };

  it('an OFFLINE_PHYSICAL result from the outage does not keep the policy offline once the network is back', () => {
    const p = policy();
    assert.equal(p.evaluate(failedL4('node_a', { physicalOnline: false }), 1000).reasonCode, 'OFFLINE');
    // Back online; the newest end-to-end result is still the one taken during the outage.
    const d = p.evaluate(failedL4('node_a', { endToEndStatus: 'OFFLINE_PHYSICAL', endToEndCheckedAtMs: 1000 }), 5000);
    assert.equal(d.action, 'switch');
    assert.equal(d.reasonCode, 'SWITCH_RECOVERY_EXHAUSTED');
  });

  it('an offline result taken after the network came back still means offline (unchanged)', () => {
    const p = policy();
    p.evaluate(failedL4('node_a', { physicalOnline: false }), 1000);
    assert.equal(p.evaluate(failedL4('node_a', { endToEndStatus: 'OFFLINE_PHYSICAL', endToEndCheckedAtMs: 5000 }), 5000).reasonCode, 'OFFLINE');
  });

  it('an old offline result the policy never saw the outage for expires instead of blocking forever', () => {
    const p = policy();
    const d = p.evaluate(failedL4('node_a', { endToEndStatus: 'OFFLINE_PHYSICAL', endToEndCheckedAtMs: 1000 }), 1000 + 3 * 60_000);
    assert.equal(d.action, 'switch');
  });

  it('failures from before a new session never count in it', () => {
    const p = policy();
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 100), 100);
    p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 200), 200);
    assert.equal(p.getStatus(200).consecutiveFailures, 2);
    // A failure checked at 300 is still the newest result when the user stops and starts again at 400.
    p.onUserStopped(350);
    p.onUserStarted(400);
    assert.equal(p.evaluate(connected('node_a', 'TUNNEL_FAILURE', 300), 500).action, 'none');
    assert.equal(p.getStatus(500).consecutiveFailures, 0, "the old session's result is not counted");
    for (const at of [600, 700]) {
      p.evaluate(connected('node_a', 'TUNNEL_FAILURE', at), at);
    }
    assert.equal(p.getStatus(700).consecutiveFailures, 2, 'new results count from zero');
  });

  it('a result bound to another node, or checked before a switch finished, never counts against the new node', () => {
    const p = policy();
    let d = p.evaluate(failedL4('node_a'), 1000);
    const token = p.beginSwitch('node_a', d.targetProfileId, d.reasonCode, 1000);
    assert.equal(p.completeSwitch(token, true, 'node_b', '', 2000), true);
    // node_a's last failed checks show up on node_b's syncs: one bound to node_a, one checked before the
    // switch finished, and another bound to node_a.
    const stale = [
      connected('node_b', 'TUNNEL_FAILURE', 2500, { endToEndBoundProfileId: 'node_a' }),
      connected('node_b', 'TUNNEL_FAILURE', 1500),
      connected('node_b', 'TUNNEL_FAILURE', 2600, { endToEndBoundProfileId: 'node_a' })
    ];
    for (let i = 0; i < stale.length; i++) {
      d = p.evaluate(stale[i], 3000 + i);
      assert.equal(d.action, 'none');
    }
    assert.equal(p.getStatus(4000).consecutiveFailures, 0);
    // node_b's own failures do count.
    p.evaluate(connected('node_b', 'TUNNEL_FAILURE', 5000, { endToEndBoundProfileId: 'node_b' }), 5000);
    assert.equal(p.getStatus(5000).consecutiveFailures, 1);
  });
});
