// Exercise the real file-backed consent and entry classes with in-memory SDK boundaries.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

function load(name, scope) {
  const source = readFileSync(new URL('../../app/entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
    .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+['"][^'"]+['"];?\s*$/gm, '')
    .replace(/^export (?:default )?/gm, '');
  return runInNewContext(stripTypeScriptTypes(source, { mode: 'transform' }) + '\n' + name.split('/').at(-1), scope);
}

function fixture() {
  const context = { filesDir: 'private', config: {} };
  const files = new Map();
  let nonce = 1;
  const io = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    accessSync: p => files.has(p),
    mkdirSync: p => files.set(p, ''),
    openSync: p => ({ fd: p }),
    writeSync: (fd, text) => { files.set(fd, text); return text.length; },
    closeSync: () => {}, fsyncSync: () => {},
    readTextSync: p => files.get(p) ?? '',
    renameSync: (a, b) => { files.set(b, files.get(a)); files.delete(a); },
    unlinkSync: p => files.delete(p)
  };
  const util = { generateRandomUUID: () => ('00000000-0000-4000-8000-' + String(nonce++).padStart(12, '0')) };
  const fromDisk = () => load('common/PrivacyConsent', { fileIo: io, util });
  return { context, files, io, fromDisk, PrivacyConsent: fromDisk() };
}

test('only the current version and grant are accepted by independent process readers', () => {
  const { context, files, fromDisk, PrivacyConsent: ui } = fixture();
  const ext = fromDisk();
  assert.equal(ext.isAccepted(context), false);
  assert.equal(files.size, 0, 'first read cannot create a startup preference or directory');
  assert.equal(ui.setAccepted(context, true), true);
  const old = ui.grant(context);
  assert.equal(ext.isCurrent(context, old), true);
  assert.equal(ui.setAccepted(context, false), true);
  assert.equal(ext.isAccepted(context), false);
  assert.equal(ui.setAccepted(context, true), true);
  assert.equal(ext.isCurrent(context, old), false);
  const file = [...files.keys()].find(k => k.endsWith('/' + ui.FILE_NAME));
  for (const bad of ['', old.replace(ui.VERSION, 'previous'), old.slice(0, -1), old + '\n', 'true']) {
    files.set(file, bad);
    assert.equal(ext.isAccepted(context), false);
  }
});

test('partial, failed and unverified writes cannot grant consent or falsely report success', () => {
  for (const op of ['openSync', 'writeSync', 'fsyncSync', 'renameSync', 'readTextSync']) {
    const { context, files, io, PrivacyConsent: ui } = fixture();
    const original = io[op];
    io[op] = () => { if (op === 'writeSync') return 1; throw Error('I/O failure'); };
    assert.equal(ui.setAccepted(context, true), false, op);
    io[op] = original;
    assert.equal(ui.isAccepted(context), false, op);
    assert.equal([...files.keys()].some(p => p.endsWith('.tmp')), false);
  }
  const { context, io, PrivacyConsent: ui } = fixture();
  ui.setAccepted(context, true);
  io.unlinkSync = () => { throw Error('denied'); };
  assert.equal(ui.setAccepted(context, false), false);
});

test('initial and late quick actions, event observation and theme reads are gated across revoke', () => {
  const { context, PrivacyConsent } = fixture();
  const noop = () => {};
  const state = new Map();
  let watcher, bridges = 0, removed = 0, redactions = 0, reads = 0;
  const Entry = load('entryability/EntryAbility', {
    PrivacyConsent, UIAbility: class {}, hilog: { info: noop },
    AppStorage: { setOrCreate: (key, value) => state.set(key, value) },
    ConfigurationConstant: { ColorMode: { COLOR_MODE_LIGHT: 0 } },
    HarmonyLocaleService: { getSystemLanguageTag: () => 'zh' },
    ProbeBridge: class { constructor() { bridges++; } },
    hiAppEvent: {
      domain: {}, event: {}, addWatcher: w => { watcher = w; }, removeWatcher: () => { removed++; }
    },
    HarmonyQuickSurfaceService: { redactDesktopWidgets: () => { redactions++; } }
  });
  const entry = Object.assign(new Entry(), { context, loadSavedThemePreference: () => { reads++; } });
  const want = { parameters: { linkflowWidgetAction: 'connect', linkflowNotificationAction: 'reconnect' } };
  entry.onCreate(want, {});
  entry.onWindowStageCreate({ loadContent: noop });
  entry.onNewWant(want, {});
  assert.equal(state.get('linkflowPendingWidgetAction'), '');
  assert.equal(state.get('linkflowPendingNotificationAction'), '');
  assert.equal(bridges + reads, 0);
  assert.equal(watcher, undefined);
  PrivacyConsent.setAccepted(context, true);
  Entry.refreshPrivacyConsent();
  assert.equal(bridges, 1);
  assert.ok(watcher);
  entry.onNewWant(want, {});
  assert.equal(state.get('linkflowPendingWidgetAction'), 'connect');
  PrivacyConsent.setAccepted(context, false);
  Entry.refreshPrivacyConsent();
  assert.equal(removed, 1);
  assert.equal(redactions, 1);
  assert.equal(state.get('linkflowPendingWidgetAction'), '');
  assert.equal(state.get('linkflowPendingNotificationAction'), '');
  watcher.onReceive('OS', [{ get appEventInfos() { throw Error('late callback read private event'); } }]);
});

test('widget added or refreshed without consent cannot read settings or connection snapshots', async () => {
  const { context, PrivacyConsent } = fixture();
  const updates = [];
  let reads = 0;
  const WidgetAndLiveViewAdapter = load('core/WidgetAndLiveViewAdapter', {});
  const Form = load('formability/LinkFlowFormAbility', {
    PrivacyConsent, WidgetAndLiveViewAdapter, FormExtensionAbility: class {},
    hilog: { info: () => {}, warn: () => {} },
    formInfo: { FormParam: { IDENTITY_KEY: 'id' } },
    formBindingData: { createFormBindingData: payload => payload },
    formProvider: { updateForm: async (_id, payload) => { updates.push(payload); } },
    SandboxFileStorageBackend: class { constructor() { reads++; } }
  });
  const card = Object.assign(new Form(), { context });
  const first = card.onAddForm({ parameters: { id: 'id' } });
  card.onCastToNormalForm('id');
  card.onUpdateForm('id');
  assert.equal(reads, 0);
  assert.equal(first.primaryAction, 'open_app');
  assert.equal(updates[0].isConnected, false);
  assert.equal(updates[0].durationText, '');
});
