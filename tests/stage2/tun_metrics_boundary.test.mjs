// Exercise the actual metrics bridge with only a synthetic NAPI reply and
// in-memory JSON. No VPN, filesystem snapshots, real nodes or device calls.
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';
import assert from 'node:assert/strict';

let reply, reads = 0;
const counts = { named: 5, dnsKept: 7, undetermined: 2, refusedQuic: 1 };
const ctx = createContext({
  linkflowNapi: { getCoreMetrics() { reads++; return JSON.stringify(reply); } },
  VpnExtensionAbility: class {}, VPN_EVENT_CODE_ERROR: 0, VPN_EVENT_CODE_RUNNING: 1,
  ExtensionLifecycleState: {}, Stage1ProbePhase: {}, ConnectionState: {}
});
for (const file of ['core/TelemetryMetrics', 'core/NativeCoreAdapter', 'common/EventLogBuffer',
  'common/ProbeBridge', 'vpn/LinkFlowVpnExtensionAbility', 'core/ConnectionController']) {
  const name = file.split('/')[1];
  const source = readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
  const code = stripTypeScriptTypes(source, {mode:'strip'}).replace(/^import\s+[^;]+;/gm, '')
    .replace(/^export\s+(?:default\s+)?/gm, '');
  ctx[name] = runInContext('(()=>{\n' + code + '\nreturn ' + name + ';})()', ctx);
}
const plain = x => JSON.parse(JSON.stringify(x));
function metrics(extra = {}) {
  return { sessionId: 3, running: true, tunChannelAlive: true, uptimeMs: 100,
    tunRxBytes: 150, tunTxBytes: 90, activeConnections: 1, ...extra };
}
function capture(payload) {
  let disk;
  const ext = Object.assign(Object.create(ctx.LinkFlowVpnExtensionAbility.prototype), {
    coreRunning: true, currentTunFd: 9, expectedCoreSessionId: 3, recoveryExecutor: null,
    netCoalescer: { getStats: () => ({networkEpoch: 1}) },
    buildBaseSnapshot: () => ({}), publishStateEvent() {}, recordEvent() {},
    saveExtensionSnapshot(snap) { disk = plain(snap); return true; }
  });
  reply = payload;
  const before = reads;
  ext.captureAndPersistCoreMetrics('synthetic');
  assert.equal(reads, before + 1, 'a sample must not need a second native read');
  return disk;
}
function ingest(disk) {
  const ui = Object.assign(Object.create(ctx.ConnectionController.prototype), {
    telemetry: new ctx.TelemetryMetrics(), lastConsumedMetricsMs: Number.MAX_SAFE_INTEGER
  });
  ui.ingestExtensionMetrics(disk);
  return plain(ui.telemetry.getSnapshot(disk.coreMetrics.sampledAtMs).latestCoreMetrics);
}

test('native JSON accepts only the four counts without dropping the rest of the sample', () => {
  for (const value of [{...counts, extra: 'discard'}, {...counts, named: -1}, [], null, 42]) {
    reply = metrics({routingDecisions: value});
    const got = plain(ctx.NativeCoreAdapter.getCoreMetrics());
    assert.equal(got.tunRxBytes, 150);
    assert.deepEqual(got.routingDecisions, value?.extra ? counts : undefined);
  }
});
test('routed metrics survive extension JSON and UI ingestion, stopped sessions lose the counts', () => {
  const saved = capture(metrics({routingDecisions: {...counts, extra: 'discard'}}));
  assert.deepEqual(saved.coreMetrics.routingDecisions, counts);
  assert.deepEqual(ingest(saved).routingDecisions, counts);
  for (const o of [{running: false}, {tunChannelAlive: false}]) {
    const stopped = capture(metrics({routingDecisions: counts, ...o}));
    assert.equal(stopped.coreMetrics.running, false);
    assert.equal(stopped.coreMetrics.routingDecisions, undefined);
  }
  assert.equal(capture(metrics({sessionId: 2, routingDecisions: counts})), undefined);
});
test('legacy and malformed native metrics never synthesize a new route decision', () => {
  for (const extra of [{}, {routingDecisions: {...counts, dnsKept: -1}}]) {
    const saved = capture(metrics(extra));
    assert.equal(Object.hasOwn(saved.coreMetrics, 'routingDecisions'), false);
    assert.equal(Object.hasOwn(ingest(saved), 'routingDecisions'), false);
  }
});
test('changed counts alone invalidate deduplication while identical counts stay quiet', () => {
  const sig = block => ctx.EventLogBuffer.buildExtensionSnapshotSignature({coreMetrics: metrics({routingDecisions: block})});
  const good = sig(counts);
  assert.equal(sig({...counts}), good);
  assert.notEqual(sig(undefined), good);
  for (const key of Object.keys(counts)) {
    assert.notEqual(sig({...counts, [key]: counts[key]+1}), good);
  }
});
for (const save of ['saveUiControlState', 'saveExtensionSnapshot']) {
  test(save + ' retries a failed write and deduplicates only after success', () => {
    let disk = { generation: 1, lifecycleState: 'ACTIVE', note: 'old' };
    let writes = 0;
    const bridge = Object.assign(Object.create(ctx.ProbeBridge.prototype), {
      logBuffer: new ctx.EventLogBuffer(), loadExtensionSnapshot: () => disk, loadUiControlState: () => disk,
      writeAtomicText(_path, json) {
        if (++writes === 1) return false;
        disk = JSON.parse(json);
        return true;
      }
    });
    const next = { ...disk, note: 'new', updatedAtMs: 100 };
    assert.equal(bridge[save](next), false);
    assert.equal(disk.note, 'old');
    assert.equal(writes, 1, 'no automatic retry');
    assert.equal(bridge[save](next), true);
    assert.equal(disk.note, 'new');
    assert.equal(bridge[save]({ ...next, updatedAtMs: 200 }), true);
    assert.equal(writes, 2, 'timestamp-only change stays quiet');
    assert.equal(disk.updatedAtMs, 100);
    const last = { ...next, note: 'last' };
    assert.throws(() => bridge[save]({ ...last, toJSON() { throw Error('serialization'); } }), /serialization/);
    assert.equal(bridge[save](last), true);
    assert.equal(disk.note, 'last');
    assert.equal(writes, 3);
  });
}
test('explicit metrics sync announces only a successfully saved sample', () => {
  const events = [];
  let writes = 0;
  const ext = Object.assign(Object.create(ctx.LinkFlowVpnExtensionAbility.prototype), {
    coreRunning: true, currentTunFd: 9, expectedCoreSessionId: 3, recoveryExecutor: null, metricsSampleSeq: 0,
    netCoalescer: { getStats: () => ({ networkEpoch: 1 }) },
    buildBaseSnapshot: () => ({}), publishStateEvent: (code, note) => events.push([code, note]),
    saveExtensionSnapshot(_snapshot, force) { assert.equal(force, true); return ++writes === 2; }
  });
  assert.equal(ext.captureAndPersistCoreMetrics('ui_sync_metrics', metrics(), true), false);
  assert.deepEqual(events, []);
  assert.equal(ext.captureAndPersistCoreMetrics('ui_sync_metrics', metrics(), true), true);
  assert.deepEqual(events, [[ctx.VPN_EVENT_CODE_RUNNING, 'metrics_synced:2']]);
  assert.equal(writes, 2);
});
test('a dead tunnel ends elapsed time once and cannot keep an old routing snapshot alive', () => {
  const t = new ctx.TelemetryMetrics();
  t.recordConnected(1000, false);
  t.updateCoreMetrics(metrics({routingDecisions: counts}), 1100);
  for (const now of [2000, 3000]) {
    t.updateCoreMetrics(metrics({tunChannelAlive:false, routingDecisions:counts}), now);
    const stopped = t.getSnapshot(now + 200);
    assert.equal(stopped.continuousTunnelUptimeMs, 0);
    assert.equal(stopped.activeSessionUptimeMs, 0);
    assert.equal(stopped.cumulativeConnectedDurationMs, 1000);
    assert.equal(stopped.latestCoreMetrics.running, false);
    assert.equal(stopped.latestCoreMetrics.routingDecisions, undefined);
  }
});
