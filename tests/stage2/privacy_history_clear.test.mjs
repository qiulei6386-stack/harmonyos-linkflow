// All data and files are synthetic. Exercise the actual store, bridge and picker logic.
import { it } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const read = file => readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
function load(file, names, deps = {}) {
  const js = stripTypeScriptTypes(read(file), { mode: 'transform' })
    .replace(/^import .*;$/gm, '').replace(/^export /gm, '');
  return Function(...Object.keys(deps), '"use strict";\n' + js + '\nreturn {' + names + '};')(...Object.values(deps));
}
const { InMemoryStorageBackend } = load('core/FileStorageBackend', 'InMemoryStorageBackend');
const { ProfileStore, PROFILES_STORAGE_KEY } = load('core/ProfileStore', 'ProfileStore, PROFILES_STORAGE_KEY');
const { NodeQualityHistoryStore } = load('core/FastestNodePicker', 'NodeQualityHistoryStore');
const { TrafficHistoryStore } = load('core/TrafficHistoryStore', 'TrafficHistoryStore');
const now = 1766000000000;

it('clears both latency sources, including smart-pick samples, without losing a saved profile', () => {
  const backend = new InMemoryStorageBackend();
  backend.writeTextAtomic(PROFILES_STORAGE_KEY, JSON.stringify({
    selectedProfileId: 'alpha', subscriptions: [{ sourceId: 'demo' }],
    profiles: [{ profileId: 'alpha', name: 'Test', sourceId: 'demo', isFavorite: true, lastVerifiedLatencyMs: 15,
      lastLatencySource: 'tunnel_verified', lastVerifiedCheckedAtMs: now - 10, lastTcpTimedOut: true }]
  }));
  const store = new ProfileStore(backend, null);
  const quality = new NodeQualityHistoryStore(backend);
  const sample = { atMs: now - 10, ok: true, latencyMs: 15 };
  quality.recordSample('alpha', sample);
  backend.failWrites = true;
  assert.equal(store.clearAllLatencyHistory(), false);
  assert.equal(quality.clearHistory(now), false);
  assert.equal(store.getSelectedProfileMeta().lastVerifiedLatencyMs, 15);
  assert.equal(quality.getTrackedCount(), 1);
  backend.failWrites = false;
  assert.equal(store.clearAllLatencyHistory(), true);
  assert.equal(quality.clearHistory(now), true);
  const saved = new ProfileStore(backend, null).getSelectedProfileMeta();
  assert.equal(saved.profileId, 'alpha');
  assert.equal(saved.isFavorite, true);
  assert.equal(saved.lastTcpTimedOut, false);
  assert.equal(saved.lastVerifiedLatencyMs, -1);
  assert.equal(saved.lastVerifiedCheckedAtMs, 0);
  assert.equal(JSON.parse(backend.readText(PROFILES_STORAGE_KEY)).subscriptions[0].sourceId, 'demo');
  const cold = new NodeQualityHistoryStore(backend);
  assert.equal(cold.load(), 0);
  assert.equal(cold.recordSample('alpha', sample), false, 'repeated UI sync cannot restore an old sample');
  assert.equal(cold.recordSample('alpha', { ...sample, atMs: now + 10 }), true);
  assert.equal(cold.load(), 1);
  assert.equal(cold.getSamples('alpha')[0].atMs, now + 10);
});

it('a failed traffic clear can be retried, and a late snapshot or cold reattach cannot restore old totals', () => {
  const backend = new InMemoryStorageBackend();
  const traffic = new TrafficHistoryStore(backend);
  traffic.recordRealTrafficDelta(now - 5000, 300, 400, 'old');
  backend.failWrites = true;
  assert.equal(traffic.clearHistory(now), false);
  assert.equal(traffic.getDailyView(now, now).totalRxBytes, 300);
  backend.failWrites = false;
  assert.equal(traffic.clearHistory(now), true);
  traffic.flush(now + 100);
  const reopened = new TrafficHistoryStore(backend);
  reopened.recordRealTrafficDelta(now - 50, 300, 400, 'old', now - 1000);
  reopened.recordRealTrafficDelta(now + 2000, 300, 400, 'old', 0);
  assert.equal(reopened.getDailyView(now, now + 2000).hasData, false);
  reopened.recordRealTrafficDelta(now + 3000, 3, 8, 'new', now + 2000);
  reopened.flush(now + 4000);
  const stats = new TrafficHistoryStore(backend).getDailyView(now, now + 5000);
  assert.equal(stats.totalRxBytes, 3);
  assert.equal(stats.totalTxBytes, 8);
  assert.deepEqual(stats.sessions.map(s => s.profileName), ['new']);
});

function bridgePair() {
  const opt = { busy: false, failDelete: '' };
  const files = new Map();
  const open = new Set();
  const fileIo = {
    OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4, APPEND: 8, WRITE_ONLY: 16 },
    accessSync: name => files.has(name),
    readTextSync: name => files.get(name),
    statSync: name => ({ size: files.get(name).length }),
    listFileSync: dir => [...files.keys()].filter(name => name.startsWith(dir + '/')).map(name => name.slice(dir.length + 1)),
    mkdirSync: name => files.set(name, ''),
    openSync(name, mode) {
      if ((mode & 4) || !files.has(name)) files.set(name, '');
      open.add(name);
      return { fd: name, tryLock: () => { if (opt.busy) throw Error('busy'); }, unlock() {} };
    },
    closeSync: fd => open.delete(fd),
    writeSync: (fd, data) => { files.set(fd, files.get(fd) + data); return Buffer.byteLength(data); },
    renameSync(from, to) { files.set(to, files.get(from)); files.delete(from); },
    unlinkSync(name) { if (name === opt.failDelete) throw Error('denied'); files.delete(name); }
  };
  const { Sanitizer } = load('common/Sanitizer', 'Sanitizer');
  const { EventLogBuffer } = load('common/EventLogBuffer', 'EventLogBuffer', { Sanitizer });
  const { ProbeBridge } = load('common/ProbeBridge', 'ProbeBridge', {
    EventLogBuffer, fileIo, Sanitizer, util: { TextDecoder: { create: () => null } }
  });
  return { ui: new ProbeBridge('/sandbox', 'ui'), ext: new ProbeBridge('/sandbox', 'ext'), files, opt, open };
}

it('clears private report copies and stale temp files only, rejecting pre-clear events from another process', () => {
  const { ui, ext, files, open } = bridgePair();
  const oldTemp = ui.getStage2TelemetryPath() + '.ui.12345.1.tmp';
  const otherTemp = ui.getBaseDir() + '/other.ui.12345.1.tmp';
  const event = { id: 'a', level: 'info', source: 'extension', timestampMs: 1, message: 'older', category: 'system', code: 1 };
  for (const file of [oldTemp, otherTemp, ui.getReportPath(), ui.getStage2TelemetryPath(), '/user/copy.json']) {
    files.set(file, 'prior');
  }
  ext.appendEvent(event);
  ext.appendEvent({ ...event, id: 'b', timestampMs: 2 });
  assert.equal(ui.clearEvents(), true);
  for (const name of [oldTemp, ui.getReportPath(), ui.getStage2TelemetryPath()]) assert.equal(files.has(name), false);
  for (const name of [otherTemp, '/user/copy.json']) assert.equal(files.get(name), 'prior');
  ext.flushPendingEvents();
  assert.equal(files.get(ui.getExtensionEventsPath()), '');
  ext.appendEvent({ ...event, id: 'c', timestampMs: Date.now() + 1, message: 'newer' });
  ext.flushPendingEvents();
  assert.equal(JSON.parse(files.get(ui.getExtensionEventsPath())).message, 'newer');
  assert.equal(open.size, 0);
});

it('contention and partial unlink failures fail visibly, release the guard, and permit retry', () => {
  const { ui, files, opt, open } = bridgePair();
  files.set(ui.getReportPath(), 'prior');
  files.set(ui.getStage2TelemetryPath(), 'prior');
  opt.busy = true;
  assert.equal(ui.clearEvents(), false);
  assert.equal(open.size, 0);
  opt.busy = false;
  opt.failDelete = ui.getReportPath();
  assert.equal(ui.clearEvents(), false);
  assert.equal(files.has(ui.getStage2TelemetryPath()), false);
  opt.failDelete = '';
  assert.equal(ui.clearEvents(), true);
  assert.equal(files.has(ui.getReportPath()), false);
  assert.equal(open.size, 0);
});

it('a picker returning after a clear or withdrawal never opens or truncates its destination', async () => {
  const writes = [];
  let current = true;
  const picker = { DocumentSaveOptions: class {}, DocumentViewPicker: class { async save() { return ['mock.json']; } } };
  const { DiagnosticsReportFileService } = load('services/DiagnosticsReportFileService', 'DiagnosticsReportFileService', {
    picker, fileIo: { openSync: name => writes.push(name) },
    EncryptedBackupService: { encodeUtf8: s => Buffer.from(s) },
    DiagnosticsReportExport: { checkPayloadBeforeSave: () => null, cancelledSave: () => ({ status: 'cancelled' }) }
  });
  const pending = DiagnosticsReportFileService.saveReportFile({}, '{}', 'mock.json', () => current);
  current = false;
  assert.equal((await pending).status, 'cancelled');
  assert.deepEqual(writes, []);
  assert.doesNotMatch(read('core/ConnectionController'), /writeSanitizedStage2Report/);
  assert.doesNotMatch(read('common/ProbeBridge'), /writeSanitized(Stage2)?Report/);
});
