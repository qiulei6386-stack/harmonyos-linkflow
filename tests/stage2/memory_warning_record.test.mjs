// What the real extension leaves on disk about a system memory warning. The phone's third kill had no trace of any: the last
// snapshot was 159 seconds old. System, clock, disk and core are stand-ins.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';

const root = process.env.LINKFLOW_ROOT ? new URL(`file://${process.env.LINKFLOW_ROOT}/`) : new URL('../../', import.meta.url);
const read = (file) => stripTypeScriptTypes(readFileSync(new URL('app/entry/src/main/ets/' + file, root), 'utf8'), { mode: 'transform' })
  .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
const LEVEL = { MEMORY_LEVEL_MODERATE: 0, MEMORY_LEVEL_LOW: 1, MEMORY_LEVEL_CRITICAL: 2, MEMORY_LEVEL_UI_HIDDEN: 3,
  MEMORY_LEVEL_BACKGROUND_MODERATE: 4, MEMORY_LEVEL_BACKGROUND_LOW: 5, MEMORY_LEVEL_BACKGROUND_CRITICAL: 6 };
const LOW = 5;
const CRITICAL = 6;

function extension() {
  let now = 1_000_000;
  const disk = [];
  const order = [];
  const core = { accept: true, releases: 0, running: true, samples: 0, inCallback: false };
  let persisted;
  const listeners = [];
  const metrics = () => {
    assert.equal(core.inCallback, false, 'a memory callback must not wait for native metrics');
    core.samples += 1;
    order.push('sample');
    return { sessionId: 9, running: core.running, tunChannelAlive: core.running, tunRxBytes: 5, tunTxBytes: 5, activeConnections: 6,
      openFdCount: 53, processRssBytes: 100343808,
      processMemory: { anonBytes: 41e6, fileBytes: 58e6, sharedBytes: 0, swapBytes: 7e6, peakBytes: 130e6 }, heapAllocBytes: 3799320, forcedFreeOsCount: core.releases, memLimitMb: 28 };
  };
  const never = () => assert.fail('a warning must start no timer');
  class Bare { static isCurrent() { return true; } }
  const scope = createContext({
    VpnExtensionAbility: class {}, Date: { now: () => now }, AbilityConstant: { MemoryLevel: LEVEL },
    NativeCoreAdapter: { getCoreMetrics: metrics, requestMemoryRelief: () => { order.push('release'); return core.accept; },
      getMemoryRelief: () => { assert.equal(core.inCallback, false, 'a memory callback must not wait for the core'); return null; } },
    setTimeout: never, setInterval: never, PrivacyConsent: Bare,
    NetworkEventCoalescer: class { getStats() { return { networkEpoch: 1 }; } }, NetworkLossHistory: class {},
    PowerPolicyEngine: { evaluateTrafficActivity: () => ({ bytesMoved: false }) },
    thermal: { registerThermalLevelCallback() {}, unregisterThermalLevelCallback() {} },
    commonEventManager: { Support: {}, createSubscriber() {} }
  });
  const Ext = runInContext(`${read('common/ProbeModels.ets')}\n${read('vpn/LinkFlowVpnExtensionAbility.ets')}\nLinkFlowVpnExtensionAbility`, scope);
  const ext = Object.assign(new Ext(), {
    activeGeneration: 42, activeRequestId: 'r', activeRequest: { generation: 42 }, expectedCoreSessionId: 9, coreRunning: true,
    currentTunFd: 30, lastScreenActive: false, allowFreeOsMemoryOnDrop: true, lastAppliedPowerBaseMb: 32,
    context: { getApplicationContext: () => ({ on: (_event, cb) => listeners.push(cb) - 1, off: async () => {} }) },
    bridge: {
      loadExtensionSnapshot: () => {
        assert.equal(core.inCallback, false, 'no synchronous disk read in the callback');
        return structuredClone(persisted);
      },
      saveExtensionSnapshot: (snap, force) => {
        assert.equal(core.inCallback, false, 'no synchronous disk write in the callback');
        order.push('disk');
        persisted = JSON.parse(JSON.stringify(snap));
        disk.push({ snap: persisted, force });
        return true;
      }
    }
  });
  Ext.liveInstance = ext;
  ext.recordEvent = () => {};
  ext.registerPowerAndThermalObservers();
  const seed = () => {
    ext.captureAndPersistCoreMetrics('ready', undefined, true);
    core.samples = 0;
    disk.length = order.length = 0;
  };
  seed();
  const warn = (level) => {
    core.inCallback = true;
    try { listeners.at(-1).onMemoryLevel(level); } finally { core.inCallback = false; }
  };
  return { ext, core, disk, order, warn, seed, persisted: () => persisted, pass: (ms) => { now += ms; }, now: () => now,
    record: () => disk.at(-1)?.snap.coreMetrics?.memoryWarnings };
}

test('pressure reaches the core first without a blocking sample or making old metrics look fresh', async () => {
  const f = extension();
  const sampleTime = f.now();
  f.pass(159000);
  f.warn(CRITICAL);
  assert.deepEqual(f.order, ['release']);
  await Promise.resolve();
  assert.equal(f.disk.length, 1, 'nothing on disk tells of the warning');
  const { snap, force } = f.disk[0];
  assert.equal(force, true);
  assert.deepEqual([snap.connectionStateMirror, snap.extensionAlive, snap.updatedAtMs, snap.coreMetrics.sampledAtMs], ['CONNECTED', true, sampleTime, sampleTime]);
  assert.deepEqual([snap.coreMetrics.processRssBytes, snap.coreMetrics.openFdCount, snap.coreMetrics.activeConnections], [100343808, 53, 6]);
  assert.equal(snap.coreMetrics.processMemory.anonBytes, 41e6, 'and what the memory consists of');
  assert.deepEqual(f.record(), { count: 1, criticalCount: 1, acceptedCount: 1, lastAtMs: f.now(), lastCritical: true, lastOutcome: 'accepted', releasesBefore: 0 });
  assert.deepEqual(f.order, ['release', 'disk']);
});

test('a refused warning that turns critical is on disk too, and a later sample shows whether memory was returned', async () => {
  const f = extension();
  f.core.accept = false;
  f.core.releases = 4;
  f.seed();
  f.warn(LOW);
  await Promise.resolve();
  assert.equal(f.record().lastOutcome, 'refused');
  f.core.accept = true;
  f.pass(1);
  f.warn(CRITICAL);
  await Promise.resolve();
  assert.deepEqual(f.record(), { count: 2, criticalCount: 1, acceptedCount: 1, lastAtMs: f.now(), lastCritical: true, lastOutcome: 'accepted', releasesBefore: 4 });
  f.core.releases = 5;
  f.pass(60_000);
  f.ext.captureAndPersistCoreMetrics('network_change', undefined, true);
  const { coreMetrics } = f.disk.at(-1).snap;
  assert.equal(coreMetrics.forcedFreeOsCount - coreMetrics.memoryWarnings.releasesBefore, 1);
});

test('a storm of warnings costs no native samples and two small writes in fifteen seconds', async () => {
  const f = extension();
  f.core.accept = false;
  for (let i = 0; i < 15_000; i += 10) {
    f.warn(i % 20 === 0 ? LOW : CRITICAL);
    await Promise.resolve();
    f.pass(10);
  }
  assert.equal(f.core.samples, 0);
  assert.equal(f.disk.length, 2);
  f.pass(1000);
  f.warn(LOW);
  await Promise.resolve();
  assert.equal(f.disk.length, 3);
  assert.equal(f.record().count, 1501, 'every warning is counted');
});

test('warnings that lead to nothing are counted without a sample, a write or a call into the core', () => {
  const f = extension();
  for (const [state, outcome] of [[{ lastScreenActive: true }, 'in_use'], [{ allowFreeOsMemoryOnDrop: false }, 'in_use'],
    [{ rebuildingTunnel: true }, 'not_ready'], [{ coreRunning: false }, 'not_ready']]) {
    const before = Object.fromEntries(Object.keys(state).map((k) => [k, f.ext[k]]));
    Object.assign(f.ext, state);
    f.warn(CRITICAL);
    assert.equal(f.ext.memoryWarnings.lastOutcome, outcome);
    Object.assign(f.ext, before);
  }
  f.warn(LEVEL.MEMORY_LEVEL_MODERATE);
  f.warn(LEVEL.MEMORY_LEVEL_UI_HIDDEN);
  assert.equal(f.ext.memoryWarnings.count, 4);
  assert.deepEqual(f.order, []);
  f.ext.captureAndPersistCoreMetrics('network_change', undefined, true);
  assert.deepEqual([f.record().count, f.record().acceptedCount], [4, 0], 'the next ordinary sample carries them');
});

test('an ended or replaced extension writes nothing, and the record holds numbers and fixed words only', async () => {
  const f = extension();
  f.warn(LOW);
  await Promise.resolve();
  const record = f.record();
  f.ext.destroying = true;
  f.pass(60_000);
  f.warn(CRITICAL);
  f.ext.destroying = false;
  f.ext.activeGeneration = 43;
  f.warn(CRITICAL);
  await Promise.resolve();
  assert.equal(f.disk.length, 1);
  for (const [key, value] of Object.entries(record)) {
    assert.ok(typeof value === 'number' || typeof value === 'boolean' || /^[a-z_]{1,12}$/.test(value), key);
  }
});

test('a delayed warning never overwrites another session, a terminal snapshot or a missing sample', async () => {
  for (const change of [
    f => { f.ext.destroying = true; },
    f => { f.ext.expectedCoreSessionId++; },
    f => { f.ext.activeGeneration++; },
    f => { f.ext.registerPowerAndThermalObservers(); },
    f => { f.persisted().generation++; },
    f => { f.persisted().requestId = 'replacement'; },
    f => { f.persisted().lifecycleState = 'DESTROYED'; },
    f => { f.persisted().coreMetrics.sessionId++; },
    f => { delete f.persisted().coreMetrics; }
  ]) {
    const f = extension();
    f.warn(CRITICAL);
    change(f);
    await Promise.resolve();
    assert.deepEqual(f.order, ['release'], String(change));
  }
});
