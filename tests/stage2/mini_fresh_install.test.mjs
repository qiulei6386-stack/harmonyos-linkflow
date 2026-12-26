// Exercise the consented client page, its stores, and the controller together.
// The OS kits and vault are simulated. No VPN connection or device is needed.
import { test, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Core, Phone } from './whole_app.mjs';

const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
let app, phone, dir, settings;
before(async () => { app = await loadApp(ROOT); });
after(() => app?.unload());
afterEach(() => {
  const unknown = [...(phone?.unknown ?? [])];
  phone?.discard();
  phone = null;
  assert.deepEqual(unknown, [], 'unexpected calls to the OS');
});

function start() {
  phone = new Phone();
  dir = path.join(phone.context.filesDir, 'linkflow_client');
  settings = path.join(dir, app.code.ui.SETTINGS_STORAGE_KEY);
}

const AUTO = [false, true];
const SING = [false, false];
const MINI = [true, false];

function check(page, expected) {
  for (const state of [page.settingsSnap, page.settingsStore.getSnapshot()]) {
    assert.deepEqual([state.useMiniBox, state.automaticCore], expected, 'page and settings store');
  }
  assert.deepEqual([page.controller.miniBoxChoice, page.controller.automaticCore], expected, 'controller');
}

async function reopen() {
  phone.kill('ui');
  return phone.open();
}

function addNode(store) {
  const text = 'trojan://synthetic-password@192.0.2.1:443?sni=node1.example#node-1';
  const source = 'offline_body';
  assert.ok(store.commitCandidates(store.previewImport(text, source).candidates, source).ok);
}

// Fault injection is scoped to the file under test. Ensure the requested
// failure was actually exercised so a backend API change cannot hide a bug.
function deny(method, target, argIndex = 0) {
  const io = phone.kits.ui.fileIo;
  const original = io[method];
  let hits = 0;
  io[method] = (...args) => {
    if (args[argIndex] === target) {
      hits++;
      throw Object.assign(new Error('denied'), { code: 'EACCES' });
    }
    return original(...args);
  };
  return () => {
    io[method] = original;
    assert.ok(hits > 0, 'expected the failure of ' + method);
  };
}

test('a read-only settings consumer on a clean install leaves automatic selection to the page', async () => {
  start();
  const { SandboxFileStorageBackend, AppSettingsStore } = app.code.ui;
  const backend = new SandboxFileStorageBackend(phone.context.filesDir);
  const reader = new AppSettingsStore(backend);
  assert.equal(reader.getSnapshot().automaticCore, false);
  assert.deepEqual(fs.readdirSync(dir), []);
  check(await phone.open(), AUTO);
  const saved = JSON.parse(fs.readFileSync(settings, 'utf8'));
  assert.equal(saved.automaticCore, true);
  assert.equal(saved.useMiniBox, false);
  check(await reopen(), AUTO);
});

for (const [label, fields, expected] of [
  ['legacy settings without a core', {}, SING],
  ['explicit sing-box', { useMiniBox: false }, SING],
  ['explicit mini-box', { useMiniBox: true }, MINI],
  ['conflicting flags prefer explicit mini-box', { useMiniBox: true, automaticCore: true }, MINI]
]) {
  test('upgrade preserves ' + label, async () => {
    start();
    fs.mkdirSync(dir);
    fs.writeFileSync(settings, JSON.stringify({ schemaVersion: 2, mtu: 1332, ...fields }));
    const page = await phone.open();
    check(page, expected);
    assert.equal(page.settingsSnap.mtu, 1332);
    check(await reopen(), expected);
  });
}

test('a saved node alone distinguishes an upgrade even without settings', async () => {
  start();
  const ui = app.code.ui;
  const store = new ui.ProfileStore(new ui.SandboxFileStorageBackend(phone.context.filesDir),
    new ui.SecureCredentialVault(new ui.HarmonyAssetVaultBackend()));
  addNode(store);
  assert.deepEqual(fs.readdirSync(dir), [ui.PROFILES_STORAGE_KEY]);
  const page = await phone.open();
  assert.equal(page.allSavedNodes.length, 1);
  check(page, SING);
  check(await reopen(), SING);
});

test('a failed directory listing cannot enable automatic selection', async () => {
  start();
  const release = deny('listFileSync', dir);
  check(await phone.open(), SING);
  release();
  assert.equal(fs.existsSync(settings), false);
});

test('unreadable existing settings are not overwritten and recover on the next open', async () => {
  start();
  fs.mkdirSync(dir);
  const saved = JSON.stringify({ schemaVersion: 2, useMiniBox: true });
  fs.writeFileSync(settings, saved);
  const release = deny('readTextSync', settings);
  check(await phone.open(), SING);
  release();
  assert.equal(fs.readFileSync(settings, 'utf8'), saved);
  check(await reopen(), MINI);
});

test('a truncated settings file is not a clean install', async () => {
  start();
  fs.mkdirSync(dir);
  fs.writeFileSync(settings, '{"schemaVersion":');
  check(await phone.open(), SING);
  assert.equal(fs.readFileSync(settings, 'utf8'), '{"schemaVersion":');
});

test('a failed initial save keeps the conservative choice in memory', async () => {
  start();
  const release = deny('renameSync', settings, 1);
  check(await phone.open(), SING);
  release();
  assert.equal(fs.existsSync(settings), false);
});

test('manual selection, failed writes and returning to automatic survive cold starts', async () => {
  start();
  let page = await phone.open();
  check(page, AUTO);
  addNode(page.profileStore);
  page.refreshProfilesView();
  assert.ok(page.profileStore.selectProfile(page.allSavedNodes[0].profileId));
  page.refreshProfilesView();
  page.chooseNetworkCore(false);
  check(page, SING);
  page = await reopen();
  check(page, SING);
  page.chooseNetworkCore(true);
  check(page, MINI);
  page = await reopen();
  check(page, MINI);
  const release = deny('renameSync', settings, 1);
  page.chooseNetworkCore(false, true);
  release();
  assert.ok(page.coreSelectionHint.length > 0);
  check(page, MINI);
  page = await reopen();
  check(page, MINI);
  page.chooseNetworkCore(false, true);
  check(page, AUTO);
  check(await reopen(), AUTO);
});

for (const [label, local, incoming] of [
  ['automatic', AUTO, MINI], ['manual sing-box', SING, AUTO], ['manual mini-box', MINI, SING]
]) {
  test('backup confirmation restores the theme but retains local ' + label, async () => {
    start();
    if (local !== AUTO) {
      fs.mkdirSync(dir);
      fs.writeFileSync(settings, JSON.stringify({ schemaVersion: 2, useMiniBox: local[0] }));
    }
    const page = await phone.open();
    check(page, local);
    const current = page.settingsStore.getSnapshot();
    const split = page.splitStore.captureEditableSnapshot();
    const incomingSettings = { ...current, useMiniBox: incoming[0], automaticCore: incoming[1], themePreference: 'light' };
    assert.notEqual(current.themePreference, incomingSettings.themePreference);
    // Begin at the decrypted payload. Everything from preview to the page's
    // confirmation and the atomic settings/split write is production code.
    const payload = page.backupService.buildPortablePayload(incomingSettings, split, [], phone.now);
    page.backupRestorePreview = app.code.ui.EncryptedBackupService.buildPreviewFromCanonicalPayload(
      payload, current, split, page.collectExistingProfileIds(), false);
    assert.ok(page.backupRestorePreview.ok);
    page.handleConfirmEncryptedRestore([]);
    assert.equal(page.backupStatusIsError, false);
    assert.equal(page.settingsSnap.themePreference, 'light');
    check(page, local);
    const next = await reopen();
    assert.equal(next.settingsSnap.themePreference, 'light');
    check(next, local);
  });
}

for (const [scenario, existing, expected] of [
  ['clean install', null, 'mini-box'],
  ['upgrade without a core field', {}, 'sing-box'],
  ['upgrade explicitly using sing-box', { useMiniBox: false }, 'sing-box'],
  ['upgrade explicitly using MINI-BOX', { useMiniBox: true }, 'mini-box']
]) {
  test(scenario + ' launches ' + expected + ' without any tap on the core selector', async () => {
    start();
    if (existing !== null) {
      fs.mkdirSync(dir);
      fs.writeFileSync(settings, JSON.stringify({ schemaVersion: 2, ...existing }));
    }
    const page = await phone.open();
    addNode(page.profileStore);
    page.refreshProfilesView();
    assert.ok(page.profileStore.selectProfile(page.allSavedNodes[0].profileId));
    page.refreshProfilesView();
    await page.handleToggleConnection();
    await phone.advance(3000);
    assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
    assert.equal(phone.core.starts.length, 1);
    assert.equal(Core.kindOf(phone.core.starts[0]), expected);
    if (existing === null) {
      page.chooseNetworkCore(false, true);
      assert.equal(page.coreSelectionHint, '');
      page.chooseNetworkCore(false, false);
      assert.ok(page.coreSelectionHint.length > 0);
      check(page, AUTO);
      await page.handleToggleConnection();
      await phone.advance(3000);
      assert.equal(page.connState, 'DISCONNECTED');
      assert.equal(page.coreSelectionHint, '');
    }
  });
}
