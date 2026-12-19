// Daily feature 5: each subscription can be checked every 6 / 12 / 24 / 72 hours or every 7 days.
// - 24 hours stays the default and the existing on/off switch is kept.
// - Storage and scheduling use ONE set of allowed intervals.
// - The page can show the last check, the earliest next foreground check and a failure back-off.
// - A failed save rolls back the switch, the interval and the revision, and "no saved address"
//   is reported differently from "could not write".
// - Checks happen only while the app is open and online: no background timer, no background request.
// Fake clock and synthetic subscriptions only.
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
const HOUR = 3600 * 1000;

let tmpDir = '';
let ScheduleMod;
let CoordinatorMod;
let ProfileStoreMod;
let SecureVaultMod;
let LocaleMod;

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

class MemoryVaultBackend {
  constructor() {
    this.items = new Map();
  }
  isAvailable() {
    return true;
  }
  putSecret(alias, secretUtf8) {
    this.items.set(alias, secretUtf8);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    return this.items.has(alias)
      ? { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' }
      : { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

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

function candidate(label, host, uuid) {
  return {
    displayName: label,
    regionTag: 'SG',
    dedupHash: `${host}:443:${uuid.slice(0, 8)}`,
    profile: {
      profileId: '',
      label,
      protocol: 'vless',
      server: host,
      serverPort: 443,
      credential: uuid,
      tlsEnabled: true,
      serverName: 'edge.example.com',
      cipherMethod: 'none',
      alterId: 0
    }
  };
}

function openStore(storage, backend) {
  return new ProfileStoreMod.ProfileStore(storage, new SecureVaultMod.SecureCredentialVault(backend));
}

function seedSubscriptions(store) {
  assert.equal(
    store.commitSubscriptionImport('Saved Sub', 'https://sub.example.com/saved', true, [
      candidate('Saved-1', 'saved1.example.com', '11111111-1111-4111-8111-111111111111')
    ]).ok,
    true
  );
  assert.equal(
    store.commitSubscriptionImport('One-off Sub', 'https://sub.example.com/oneoff', false, [
      candidate('Oneoff-1', 'oneoff1.example.com', '22222222-2222-4222-8222-222222222222')
    ]).ok,
    true
  );
  const subs = store.listSubscriptions();
  return {
    saved: subs.find((s) => s.name === 'Saved Sub'),
    oneOff: subs.find((s) => s.name === 'One-off Sub')
  };
}

function sub(patch) {
  return {
    sourceId: 'sub_x',
    name: 'Synthetic',
    maskedHost: 's***.example.com',
    hasSavedUrlInVault: true,
    lastUpdatedAtMs: 0,
    nodeCount: 1,
    autoRefreshEnabled: true,
    autoRefreshIntervalHours: 24,
    ...patch
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f5-'));
  const done = new Set();
  transpileClosure('core/SubscriptionCheckSchedule.ets', tmpDir, done);
  transpileClosure('core/SubscriptionAutoRefreshCoordinator.ets', tmpDir, done);
  transpileClosure('core/ProfileStore.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  ScheduleMod = await load('core/SubscriptionCheckSchedule.mjs');
  CoordinatorMod = await load('core/SubscriptionAutoRefreshCoordinator.mjs');
  ProfileStoreMod = await load('core/ProfileStore.mjs');
  SecureVaultMod = await load('core/SecureCredentialVault.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 5: per-subscription check interval', () => {
  it('offers exactly 6 / 12 / 24 / 72 hours and 7 days, with 24 hours as the default', () => {
    assert.deepEqual(ScheduleMod.SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS, [6, 12, 24, 72, 168]);
    assert.equal(ScheduleMod.SUBSCRIPTION_CHECK_DEFAULT_INTERVAL_HOURS, 24);
    const S = ScheduleMod.SubscriptionCheckSchedule;
    for (const bad of [undefined, NaN, 0, -5, Infinity]) {
      assert.equal(S.normalizeIntervalHours(bad), 24, String(bad));
    }
    for (const opt of [6, 12, 24, 72, 168]) {
      assert.equal(S.normalizeIntervalHours(opt), opt);
    }
    // Values saved by older builds never become MORE frequent than what was chosen.
    assert.equal(S.normalizeIntervalHours(1), 6);
    assert.equal(S.normalizeIntervalHours(8), 12);
    assert.equal(S.normalizeIntervalHours(48), 72);
    assert.equal(S.normalizeIntervalHours(100), 168);
    assert.equal(S.normalizeIntervalHours(720), 168);
  });

  it('storage and scheduling share the same allowed intervals', () => {
    const S = ScheduleMod.SubscriptionCheckSchedule;
    const C = CoordinatorMod.SubscriptionAutoRefreshCoordinator;
    for (const value of [undefined, 1, 5, 6, 8, 24, 48, 72, 100, 168, 720]) {
      assert.equal(C.sanitizeIntervalHours(value), S.normalizeIntervalHours(value), String(value));
    }
  });

  it('saves the chosen interval, keeps it across restarts and does not reset it when the switch is toggled', () => {
    const storage = new MemoryStorage();
    const backend = new MemoryVaultBackend();
    const store = openStore(storage, backend);
    const { saved } = seedSubscriptions(store);
    const revBefore = store.getSubscriptionMeta(saved.sourceId).revision;

    const on = store.setSubscriptionAutoRefreshDetailed(saved.sourceId, true, 72);
    assert.equal(on.ok, true);
    assert.equal(on.errorCode, '');
    assert.equal(on.enabled, true);
    assert.equal(on.intervalHours, 72);
    assert.equal(on.revision, revBefore + 1);

    const restarted = openStore(storage, backend);
    const meta = restarted.getSubscriptionMeta(saved.sourceId);
    assert.equal(meta.autoRefreshEnabled, true);
    assert.equal(meta.autoRefreshIntervalHours, 72);

    const off = restarted.setSubscriptionAutoRefreshDetailed(saved.sourceId, false);
    assert.equal(off.ok, true);
    assert.equal(off.enabled, false);
    assert.equal(off.intervalHours, 72, 'switching off keeps the chosen interval');
    const onAgain = restarted.setSubscriptionAutoRefreshDetailed(saved.sourceId, true);
    assert.equal(onAgain.intervalHours, 72, 'switching back on does not fall back to 24 hours');

    const weekly = restarted.setSubscriptionAutoRefreshDetailed(saved.sourceId, true, 168);
    assert.equal(weekly.intervalHours, 168);
    assert.equal(restarted.setSubscriptionAutoRefreshDetailed(saved.sourceId, true, 5).intervalHours, 6);
    assert.equal(restarted.setSubscriptionAutoRefreshDetailed(saved.sourceId, true, 1000).intervalHours, 168);
    // The older boolean API keeps working.
    assert.equal(restarted.setSubscriptionAutoRefresh(saved.sourceId, true, 24), true);
    assert.equal(restarted.getSubscriptionMeta(saved.sourceId).autoRefreshIntervalHours, 24);
  });

  it('tells "no saved address" apart from "could not write", and a failed write rolls everything back', () => {
    const storage = new MemoryStorage();
    const backend = new MemoryVaultBackend();
    const store = openStore(storage, backend);
    const { saved, oneOff } = seedSubscriptions(store);

    const noUrl = store.setSubscriptionAutoRefreshDetailed(oneOff.sourceId, true, 12);
    assert.equal(noUrl.ok, false);
    assert.equal(noUrl.errorCode, 'ERR_SUB_URL_NOT_SAVED');
    assert.equal(store.getSubscriptionMeta(oneOff.sourceId).autoRefreshEnabled === true, false);

    assert.equal(store.setSubscriptionAutoRefreshDetailed('sub_missing', true, 12).errorCode, 'ERR_SUB_NOT_FOUND');

    assert.equal(store.setSubscriptionAutoRefreshDetailed(saved.sourceId, true, 12).ok, true);
    const before = store.getSubscriptionMeta(saved.sourceId);
    const savedDocBefore = storage.readText(ProfileStoreMod.PROFILES_STORAGE_KEY);

    storage.failWrites = true;
    const failed = store.setSubscriptionAutoRefreshDetailed(saved.sourceId, false, 168);
    assert.equal(failed.ok, false);
    assert.equal(failed.errorCode, 'ERR_SUB_AUTO_REFRESH_PERSIST');
    assert.equal(failed.enabled, true, 'the reported switch is the real, unchanged one');
    assert.equal(failed.intervalHours, 12);
    assert.equal(failed.revision, before.revision);
    const after = store.getSubscriptionMeta(saved.sourceId);
    assert.equal(after.autoRefreshEnabled, true);
    assert.equal(after.autoRefreshIntervalHours, 12);
    assert.equal(after.revision, before.revision, 'a failed save must not invalidate an open refresh preview');
    assert.equal(store.setSubscriptionAutoRefresh(saved.sourceId, false, 24), false);

    storage.failWrites = false;
    assert.equal(storage.readText(ProfileStoreMod.PROFILES_STORAGE_KEY), savedDocBefore);
    const restarted = openStore(storage, backend).getSubscriptionMeta(saved.sourceId);
    assert.equal(restarted.autoRefreshEnabled, true);
    assert.equal(restarted.autoRefreshIntervalHours, 12);
  });

  it('is due only after the chosen interval, and only in the foreground with a network', () => {
    let now = 1_000_000_000_000;
    const coordinator = new CoordinatorMod.SubscriptionAutoRefreshCoordinator(() => now);
    const six = sub({ sourceId: 'sub_6h', autoRefreshIntervalHours: 6, lastAutoRefreshCheckedAtMs: now });
    const week = sub({ sourceId: 'sub_7d', autoRefreshIntervalHours: 168, lastAutoRefreshCheckedAtMs: now });
    const subs = [six, week];
    const due = () => coordinator.findDueSubscriptions(subs, true, true, true).map((d) => d.sourceId);

    now += 6 * HOUR - 1;
    assert.deepEqual(due(), []);
    now += 1;
    assert.deepEqual(due(), ['sub_6h']);
    assert.deepEqual(coordinator.findDueSubscriptions(subs, false, true, true), [], 'not while the app is in the background');
    assert.deepEqual(coordinator.findDueSubscriptions(subs, true, false, true), [], 'not while the screen is off');
    assert.deepEqual(coordinator.findDueSubscriptions(subs, true, true, false), [], 'not while offline');

    now += 162 * HOUR - 1;
    assert.deepEqual(due(), ['sub_6h']);
    now += 1;
    assert.deepEqual(due().sort(), ['sub_6h', 'sub_7d']);
  });

  it('describes the last check, the earliest next foreground check and the failure back-off', () => {
    let now = 1_000_000_000_000;
    const coordinator = new CoordinatorMod.SubscriptionAutoRefreshCoordinator(() => now);
    const S = ScheduleMod.SubscriptionCheckSchedule;
    const item = sub({ sourceId: 'sub_12h', autoRefreshIntervalHours: 12, lastAutoRefreshCheckedAtMs: now, lastUpdatedAtMs: now - HOUR });

    let view = S.describe(item, now, coordinator.getBackoffUntilMs(item.sourceId));
    assert.equal(view.canAutoCheck, true);
    assert.equal(view.enabled, true);
    assert.equal(view.intervalHours, 12);
    assert.equal(view.lastCheckedAtMs, now);
    assert.equal(view.nextEarliestAtMs, now + 12 * HOUR);
    assert.equal(view.backoffUntilMs, 0);
    assert.equal(view.isDueNow, false);

    now += 12 * HOUR;
    assert.equal(S.describe(item, now, coordinator.getBackoffUntilMs(item.sourceId)).isDueNow, true);

    // A failed check backs off: nothing is due again until the back-off has passed.
    const gen = coordinator.tryBeginRefresh(item.sourceId);
    assert.ok(gen >= 0);
    const delay = coordinator.markFailure(item.sourceId, gen);
    assert.ok(delay > 0);
    view = S.describe(item, now, coordinator.getBackoffUntilMs(item.sourceId));
    assert.equal(view.backoffUntilMs, now + delay);
    assert.equal(view.nextEarliestAtMs, now + delay);
    assert.equal(view.isDueNow, false);
    assert.deepEqual(coordinator.findDueSubscriptions([item], true, true, true), []);
    now += delay;
    view = S.describe(item, now, coordinator.getBackoffUntilMs(item.sourceId));
    assert.equal(view.backoffUntilMs, 0, 'a back-off that has passed is no longer shown');
    assert.equal(view.isDueNow, true);
    assert.equal(coordinator.findDueSubscriptions([item], true, true, true).length, 1);

    const disabled = S.describe(sub({ autoRefreshEnabled: false }), now, 0);
    assert.equal(disabled.enabled, false);
    assert.equal(disabled.nextEarliestAtMs, 0);
    assert.equal(disabled.isDueNow, false);
    const oneOff = S.describe(sub({ hasSavedUrlInVault: false, autoRefreshEnabled: true }), now, 0);
    assert.equal(oneOff.canAutoCheck, false);
    assert.equal(oneOff.enabled, false, 'a subscription without a saved address can never be auto-checked');
    const never = S.describe(sub({ lastUpdatedAtMs: 0, lastAutoRefreshCheckedAtMs: 0 }), now, 0);
    assert.equal(never.lastCheckedAtMs, 0);
    assert.equal(never.isDueNow, true);
  });

  it('the profiles page offers the interval and shows the schedule; Index saves with rollback and distinct errors', () => {
    const view = readEts('ui/ProfilesTabView.ets');
    assert.ok(view.includes('onSetSubscriptionCheckInterval: (sourceId: string, intervalHours: number) => void'));
    assert.ok(view.includes('SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS'), 'interval choices come from the shared list');
    assert.ok(view.includes('SubscriptionCheckSchedule.describe('));
    for (const key of ['subCheckLastChecked', 'subCheckNextEarliest', 'subCheckBackoffUntil', 'subCheckIntervalTitle']) {
      assert.ok(view.includes(`this.t().${key}`), key);
    }

    const index = readEts('pages/Index.ets');
    assert.ok(index.includes('setSubscriptionAutoRefreshDetailed('), 'Index uses the rollback-aware store call');
    assert.ok(!index.includes('setSubscriptionAutoRefresh(sourceId, enabled, 24)'), 'toggling no longer forces 24 hours');
    assert.ok(index.includes("'ERR_SUB_URL_NOT_SAVED'"));
    assert.ok(index.includes('subCheckSaveFailed'));
    assert.ok(index.includes('subCheckNeedsSavedUrl'));
    assert.ok(index.includes('onSetSubscriptionCheckInterval: ('));
    assert.ok(index.includes('subscriptionBackoffUntil: this.subscriptionBackoffUntil'));

    // Still foreground-only: the only trigger is the existing visible-and-online check.
    const coordinator = readEts('core/SubscriptionAutoRefreshCoordinator.ets');
    assert.ok(coordinator.includes('if (!isUiVisible || !isScreenActive || !isNetworkAvailable) {'));
    for (const src of [coordinator, readEts('core/SubscriptionCheckSchedule.ets')]) {
      assert.ok(!/setInterval\(|setTimeout\(|workScheduler|backgroundTaskManager|reminderAgent/.test(src), 'no timer or background task');
    }
  });

  it('all three locales carry the interval and schedule copy', () => {
    const keys = [
      'subCheckIntervalTitle', 'subCheckIntervalHours', 'subCheckIntervalDays', 'subCheckLastChecked',
      'subCheckNeverChecked', 'subCheckNextEarliest', 'subCheckDueNow', 'subCheckBackoffUntil',
      'subCheckForegroundOnly', 'subCheckSwitchTitle', 'subCheckSwitchDesc', 'subCheckSaved', 'subCheckTurnedOff',
      'subCheckSaveFailed', 'subCheckNeedsSavedUrl'
    ];
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const bundle = LocaleMod.LocaleManager.getBundle(pref);
      for (const key of keys) {
        assert.ok(typeof bundle[key] === 'string' && bundle[key].length > 0, `${pref}.${key}`);
      }
      assert.ok(bundle.subCheckIntervalHours.includes('{n}'), `${pref}.subCheckIntervalHours`);
      assert.ok(bundle.subCheckIntervalDays.includes('{n}'), `${pref}.subCheckIntervalDays`);
      assert.ok(bundle.subCheckLastChecked.includes('{time}'), `${pref}.subCheckLastChecked`);
      assert.ok(bundle.subCheckNextEarliest.includes('{time}'), `${pref}.subCheckNextEarliest`);
      assert.ok(bundle.subCheckBackoffUntil.includes('{time}'), `${pref}.subCheckBackoffUntil`);
    }
  });
});
