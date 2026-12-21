// Core metrics relay: the mini-box routing decision counts cross from the VPN extension to the UI process
// inside ExtensionCoreMetrics (common/ProbeModels.ets). Every hop must keep the block:
//   1. the relay type is the telemetry type, so the field names cannot drift;
//   2. the extension copies it from the native sample only while the core is actually running;
//   3. the snapshot write-skip signature changes when only the counts change, so they are persisted;
//   4. the bridge hands the parsed snapshot back as written;
//   5. the controller carries it into telemetry, which validates it (core_metrics_routing_decisions).
// mini-box smart routing is still not offered, so no running build sends the block yet. Synthetic values only.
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
let ELB;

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

// The brace-balanced block that opens at the first `{` at or after `needle`.
function blockAfter(src, needle) {
  const at = src.indexOf(needle);
  assert.ok(at >= 0, `missing: ${needle}`);
  const open = src.indexOf('{', at);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{') {
      depth += 1;
    } else if (src[i] === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(open, i + 1);
      }
    }
  }
  assert.fail(`unbalanced block after: ${needle}`);
}

const COUNTS = { named: 4, dnsKept: 2, undetermined: 1, refusedQuic: 3 };

// An extension runtime snapshot as the extension writes it; `block` undefined means no routing block.
function extSnapshot(block) {
  const coreMetrics = {
    sessionId: 7, running: true, tunChannelAlive: true, uptimeMs: 10, tunInterface: 'linkflow-fd',
    tunRxBytes: 100, tunTxBytes: 200, tunRxPackets: 1, tunTxPackets: 2, tunRxErrors: 0, tunTxErrors: 0,
    tunRxDrops: 0, tunTxDrops: 0, activeConnections: 2, protectSuccess: 1, protectFailure: 0,
    heapAllocBytes: 0, heapSysBytes: 0, numGoroutine: 1, numGc: 1, memLimitMb: 40, openFdCount: 30,
    sampledAtMs: 1000
  };
  if (block !== undefined) {
    coreMetrics.routingDecisions = block;
  }
  return {
    generation: 3, requestId: 'req_synthetic', lifecycleState: 'ACTIVE', phase: 'TUN_PROBE_ACTIVE',
    connectionStateMirror: 'CONNECTED', dataPlaneAttached: true, coreRunning: true, tunFd: 5, previousTunFd: -1,
    extensionAlive: true, destroyResult: 'NONE', lastErrorCode: 0, lastErrorMessage: '', note: '',
    updatedAtMs: 1000, coreMetrics: coreMetrics
  };
}

describe('core metrics relay: mini-box routing decisions from the extension to the UI', () => {
  before(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-routing-relay-'));
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('relays the telemetry type itself, with no runtime dependency of common on core', () => {
    const models = readEts('common/ProbeModels.ets');
    const relay = /export interface ExtensionCoreMetrics \{([\s\S]*?)\n\}/.exec(models);
    assert.ok(relay, 'ExtensionCoreMetrics');
    assert.match(relay[1], /\n  routingDecisions\?: CoreRoutingDecisionCounts;/);
    assert.match(models, /^import type \{[^}]*\bCoreRoutingDecisionCounts\b[^}]*\} from '\.\.\/core\/TelemetryMetrics';$/m);
    // Only type imports: the extension and the UI load ProbeModels without loading any core module.
    const valueImportsFromCore = [...models.matchAll(/^import (?!type\b)[^;]*from '\.\.\/core\/[^']+';$/gm)];
    assert.deepEqual(valueImportsFromCore.map((m) => m[0]), []);
  });

  it('copies the native block only while the core is actually running, before publishing the sample', () => {
    const ext = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    const publish = ext.indexOf('this.lastCoreMetrics = metrics;');
    assert.ok(publish > 0, 'the extension publishes its metrics sample');
    const builder = ext.slice(Math.max(0, publish - 4000), publish);
    assert.match(builder, /const metrics: ExtensionCoreMetrics = \{/);
    assert.match(builder, /if \(coreActuallyRunning &&[^{]*\{\s*metrics\.routingDecisions = [^;]*raw\.routingDecisions[^;]*;\s*\}\s*$/);
  });

  it('persists a change in the counts alone (snapshot write-skip signature)', async () => {
    transpileClosure('common/EventLogBuffer.ets', tmpDir, new Set());
    ELB = (await import(pathToFileURL(path.join(tmpDir, 'common/EventLogBuffer.mjs')).href)).EventLogBuffer;
    const sig = (snap) => ELB.buildExtensionSnapshotSignature(snap);

    const base = sig(extSnapshot({ ...COUNTS }));
    assert.equal(sig(extSnapshot({ ...COUNTS })), base, 'same counts, same signature');
    for (const key of Object.keys(COUNTS)) {
      const bumped = { ...COUNTS };
      bumped[key] += 1;
      assert.notEqual(sig(extSnapshot(bumped)), base, `${key} alone changes the signature`);
    }
    assert.notEqual(sig(extSnapshot(undefined)), base, 'losing the block is persisted too');
    assert.equal(sig(extSnapshot(undefined)), sig(extSnapshot(undefined)), 'no block, stable signature');

    const buffer = new ELB(8, 5000);
    assert.equal(buffer.shouldWriteSnapshot('ext_snapshot', base), true);
    assert.equal(buffer.shouldWriteSnapshot('ext_snapshot', base), false, 'an unchanged sample is skipped');
    assert.equal(
      buffer.shouldWriteSnapshot('ext_snapshot', sig(extSnapshot({ ...COUNTS, undetermined: 2 }))), true,
      'one more undetermined request is written');
  });

  it('comes back from the snapshot file as written', () => {
    const roundTrip = JSON.parse(JSON.stringify(extSnapshot({ ...COUNTS })));
    assert.deepEqual(roundTrip.coreMetrics.routingDecisions, COUNTS);
    // The bridge returns the parsed document; it must not rebuild coreMetrics field by field.
    const body = blockAfter(readEts('common/ProbeBridge.ets'), 'public loadExtensionSnapshot(): ExtensionRuntimeSnapshot');
    assert.match(body, /return parsed;/);
    assert.doesNotMatch(body, /coreMetrics/);
  });

  it('is carried into telemetry by the controller, which then validates it', async () => {
    const controller = readEts('core/ConnectionController.ets');
    const body = blockAfter(controller, 'private ingestExtensionMetrics(extSnap: ExtensionRuntimeSnapshot): void');
    const copy = body.search(/snap\.routingDecisions = [^;]*em\.routingDecisions/);
    const update = body.indexOf('this.telemetry.updateCoreMetrics(snap');
    assert.ok(copy >= 0, 'the controller copies the block');
    assert.ok(update > copy, 'before telemetry checks and keeps it');
    // Exercise the actual telemetry class. A dead channel must never retain
    // even a syntactically valid block from the previous session.
    transpileClosure('core/TelemetryMetrics.ets', tmpDir, new Set());
    const { TelemetryMetrics } = await import(pathToFileURL(path.join(tmpDir, 'core/TelemetryMetrics.mjs')).href);
    const telemetry = new TelemetryMetrics();
    for (const [block, flags, expected] of [
      [{ ...COUNTS, extra: 1 }, {}, COUNTS],
      [{ ...COUNTS, named: -1 }, {}, undefined],
      [COUNTS, { running: false }, undefined],
      [COUNTS, { tunChannelAlive: false }, undefined]
    ]) {
      const metrics = { ...extSnapshot(block).coreMetrics, ...flags };
      telemetry.updateCoreMetrics(metrics, 1000);
      assert.deepEqual(telemetry.getSnapshot(1000).latestCoreMetrics.routingDecisions, expected);
    }
  });

  it('an explicit null block has the same snapshot signature as an omitted block', async () => {
    transpileClosure('common/EventLogBuffer.ets', tmpDir, new Set());
    const { EventLogBuffer } = await import(pathToFileURL(path.join(tmpDir, 'common/EventLogBuffer.mjs')).href);
    const sig = (block) => EventLogBuffer.buildExtensionSnapshotSignature(extSnapshot(block));
    assert.equal(sig(null), sig(undefined));
  });
});
