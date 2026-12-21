// Guard for the archived Stage 2 suites.
//
// Many archived suites transpile a FIXED list of modules next to ProfileStore and the subscription
// refresh coordinator (for example airport_and_qr, batch3_sub_latency_clash, p1_everyday_features).
// When either module gains a value import of a NEW file, those suites stop loading with
// ERR_MODULE_NOT_FOUND and every test in them is cancelled, although nothing they check changed.
// A new runtime dependency must also be included in every affected suite.
//
// The allowed sets are the value-import closures at baseline ace6189 plus the routing compiler. Type-only imports are erased
// by the transpile step and do not count.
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

const PROFILE_STORE_ARCHIVED_CLOSURE = [
  'common/ProbeModels.ets',
  'common/Sanitizer.ets',
  'common/SplitScopeFingerprint.ets',
  'common/VpnConfigRules.ets',
  'core/AirportSubscriptionParser.ets',
  'core/MiniBoxRoutingCompiler.ets',
  'core/ProfileConfigManager.ets',
  'core/ProfileImportParser.ets',
  'core/ProfileStore.ets',
  'core/SecureCredentialVault.ets',
  'core/SmartRoutingRules.ets'
];
// Every archived suite that loads the coordinator also loads the whole ProfileStore closure.
const AUTO_REFRESH_ARCHIVED_CLOSURE = PROFILE_STORE_ARCHIVED_CLOSURE.concat([
  'core/SubscriptionAutoRefreshCoordinator.ets'
]);

let tmpDir = '';
let ScheduleMod;
let CoordinatorMod;
let ProfileStoreMod;

function relativeValueImports(rel) {
  const stripped = stripTypeScriptTypes(fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8'), { mode: 'transform' });
  const out = [];
  for (const m of stripped.matchAll(/from\s+(['"])(\.[^'"]+)\1/g)) {
    out.push(`${path.posix.normalize(path.posix.join(path.posix.dirname(rel), m[2]))}.ets`);
  }
  return out;
}

function valueImportClosure(entryRel) {
  const seen = new Set();
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (seen.has(rel)) {
      continue;
    }
    seen.add(rel);
    queue.push(...relativeValueImports(rel));
  }
  return [...seen].sort();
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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-archived-closure-'));
  const done = new Set();
  transpileClosure('core/SubscriptionCheckSchedule.ets', tmpDir, done);
  transpileClosure('core/SubscriptionAutoRefreshCoordinator.ets', tmpDir, done);
  transpileClosure('core/ProfileStore.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  ScheduleMod = await load('core/SubscriptionCheckSchedule.mjs');
  CoordinatorMod = await load('core/SubscriptionAutoRefreshCoordinator.mjs');
  ProfileStoreMod = await load('core/ProfileStore.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Archived suites keep loading ProfileStore and the subscription refresh coordinator', () => {
  it('ProfileStore needs no module outside what the archived suites transpile', () => {
    const extra = valueImportClosure('core/ProfileStore.ets').filter(
      (m) => !PROFILE_STORE_ARCHIVED_CLOSURE.includes(m)
    );
    assert.deepEqual(extra, []);
  });

  it('the subscription refresh coordinator needs no module outside what the archived suites transpile', () => {
    const extra = valueImportClosure('core/SubscriptionAutoRefreshCoordinator.ets').filter(
      (m) => !AUTO_REFRESH_ARCHIVED_CLOSURE.includes(m)
    );
    assert.deepEqual(extra, []);
  });

  it('storage, scheduling and the profiles page still read ONE interval list', () => {
    // The page imports the list from SubscriptionCheckSchedule; it must be the very list storage uses.
    assert.equal(ScheduleMod.SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS, ProfileStoreMod.SUB_CHECK_INTERVAL_OPTIONS_HOURS);
    assert.deepEqual(ProfileStoreMod.SUB_CHECK_INTERVAL_OPTIONS_HOURS, [6, 12, 24, 72, 168]);
    assert.equal(ScheduleMod.SUBSCRIPTION_CHECK_DEFAULT_INTERVAL_HOURS, ProfileStoreMod.SUB_CHECK_DEFAULT_INTERVAL_HOURS);
    const store = ProfileStoreMod.ProfileStore;
    const schedule = ScheduleMod.SubscriptionCheckSchedule;
    const coordinator = CoordinatorMod.SubscriptionAutoRefreshCoordinator;
    for (const value of [undefined, NaN, -1, 0, 1, 5, 6, 7, 12, 13, 24, 48, 72, 100, 168, 720, Infinity]) {
      const stored = store.normalizeSubscriptionCheckIntervalHours(value);
      assert.equal(schedule.normalizeIntervalHours(value), stored, String(value));
      assert.equal(coordinator.sanitizeIntervalHours(value), stored, String(value));
      assert.ok(ProfileStoreMod.SUB_CHECK_INTERVAL_OPTIONS_HOURS.includes(stored), String(value));
    }
  });
});
