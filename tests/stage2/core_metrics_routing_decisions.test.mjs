// Core metrics: the mini-box routing decision counts in the ArkTS metrics model (TelemetryMetrics.ets).
// Only a mini-box instance that routes by name reports them, and mini-box smart routing is still not
// offered, so no running build sends the block yet. The model must take the Go JSON as it is, drop a
// malformed block alone, and never add the key when the core did not send it. Synthetic values only.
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
const GO_TYPES = path.join(REPO_ROOT, 'core', 'linkflow-singbox', 'pkg', 'engine', 'types.go');

let tmpDir = '';
let TM;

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

// The fields every core metrics snapshot carries; the routing block is added per case.
function baseMetrics() {
  return {
    sessionId: 3, running: true, uptimeMs: 10, startCount: 1, startFailureCount: 0, stopCount: 0,
    networkSwitches: 0, protectSuccess: 0, protectFailure: 0, heapAllocBytes: 0, heapSysBytes: 0,
    numGoroutine: 1, numGc: 0, memLimitMb: 0
  };
}

const COUNTS = { named: 4, dnsKept: 2, undetermined: 1, refusedQuic: 3 };

describe('core metrics: mini-box routing decisions', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-routing-metrics-'));
    transpileClosure('core/TelemetryMetrics.ets', tmpDir, new Set());
    TM = (await import(pathToFileURL(path.join(tmpDir, 'core/TelemetryMetrics.mjs')).href)).TelemetryMetrics;
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('keeps exactly four non-negative integer counts and drops anything else', () => {
    assert.deepEqual(TM.normalizeRoutingDecisions({ ...COUNTS, extra: 9 }), COUNTS);
    const zeros = { named: 0, dnsKept: 0, undetermined: 0, refusedQuic: 0 };
    assert.deepEqual(TM.normalizeRoutingDecisions(zeros), zeros);
    const copy = TM.normalizeRoutingDecisions(COUNTS);
    assert.notEqual(copy, COUNTS, 'a copy, not the bridge object');
    for (const bad of [
      undefined, null, 5, 'named', [], {},
      { ...COUNTS, named: -1 }, { ...COUNTS, dnsKept: 1.5 }, { ...COUNTS, undetermined: NaN },
      { ...COUNTS, refusedQuic: Infinity }, { ...COUNTS, named: '4' }, { ...COUNTS, named: Number.MAX_SAFE_INTEGER + 1 },
      { named: 4, dnsKept: 2, undetermined: 1 }
    ]) {
      assert.equal(TM.normalizeRoutingDecisions(bad), undefined, String(JSON.stringify(bad)));
    }
  });

  it('takes the exact JSON the Go core writes', () => {
    const fromGo = JSON.parse(`{"sessionId":7,"running":true,"routingDecisions":{"named":4,"dnsKept":2,"undetermined":1,"refusedQuic":3}}`);
    assert.deepEqual(TM.normalizeRoutingDecisions(fromGo.routingDecisions), COUNTS);
  });

  it('uses the Go JSON field names, and the core omits the block when it has none', () => {
    const go = fs.readFileSync(GO_TYPES, 'utf8');
    const goBlock = /type RoutingDecisionCounts struct \{([\s\S]*?)\n\}/.exec(go);
    assert.ok(goBlock, 'Go RoutingDecisionCounts');
    const goKeys = [...goBlock[1].matchAll(/json:"([a-zA-Z]+)"/g)].map((m) => m[1]);
    assert.deepEqual(goKeys, Object.keys(COUNTS));
    assert.match(go, /RoutingDecisions\s+\*RoutingDecisionCounts\s+`json:"routingDecisions,omitempty"`/);
    assert.match(go, /Routing\s+\*RoutingDecisionCounts/);

    const ets = fs.readFileSync(path.join(ETS_ROOT, 'core', 'TelemetryMetrics.ets'), 'utf8');
    const etsBlock = /export interface CoreRoutingDecisionCounts \{([\s\S]*?)\n\}/.exec(ets);
    assert.ok(etsBlock, 'ArkTS CoreRoutingDecisionCounts');
    assert.deepEqual([...etsBlock[1].matchAll(/^\s+([a-zA-Z]+): number;/gm)].map((m) => m[1]), goKeys);
    assert.match(ets, /routingDecisions\?: CoreRoutingDecisionCounts;/);
    // The native payload extends the model, so the block reaches telemetry with no adapter change.
    const adapter = fs.readFileSync(path.join(ETS_ROOT, 'core', 'NativeCoreAdapter.ets'), 'utf8');
    assert.match(adapter, /interface NativeMetricsPayload extends CoreRuntimeMetricsSnapshot/);
  });

  it('is checked on the way into telemetry and never invented', () => {
    const t = new TM();
    t.updateCoreMetrics({ ...baseMetrics(), routingDecisions: { named: 1, dnsKept: 0, undetermined: 2, refusedQuic: 0, junk: 'x' } }, 1000);
    assert.deepEqual(t.getSnapshot(1000).latestCoreMetrics.routingDecisions, { named: 1, dnsKept: 0, undetermined: 2, refusedQuic: 0 });

    t.updateCoreMetrics({ ...baseMetrics(), routingDecisions: { named: -1, dnsKept: 0, undetermined: 0, refusedQuic: 0 } }, 2000);
    const dropped = t.getSnapshot(2000);
    assert.equal(dropped.latestCoreMetrics.routingDecisions, undefined);
    assert.equal(JSON.stringify(dropped).includes('routingDecisions'), false, 'a dropped block is not exported');

    const plain = baseMetrics();
    t.updateCoreMetrics(plain, 3000);
    const snap = t.getSnapshot(3000);
    assert.equal(snap.latestCoreMetrics, plain);
    assert.equal(Object.hasOwn(snap.latestCoreMetrics, 'routingDecisions'), false, 'no key when the core sent none');
  });
});
