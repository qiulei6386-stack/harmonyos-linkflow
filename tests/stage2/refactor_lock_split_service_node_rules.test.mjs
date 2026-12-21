// Refactor lock, step 1 (SplitTunnelStore): the per-service node rules the store exposes as public
// statics. Written against the code before the split and kept unchanged after it, so the extracted
// module must behave exactly like the original statics (same results, same in-place updates, one
// shared search engine). Synthetic data and an injected catalog only.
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
let StoreMod;
let SmartMod;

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
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-lock-snr-'));
  const done = new Set();
  transpileClosure('core/SplitTunnelStore.ets', tmpDir, done);
  StoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  SmartMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

// An injected catalog: only `getCandidateById` is used by these rules.
function catalog() {
  const apps = {
    appA: { stableId: 'appA', name: 'App A', linkedServiceIds: ['svc_b', 'svc_a'] },
    appB: { stableId: 'appB', name: 'App B', linkedServiceIds: ['svc_a', 'svc_c'] },
    appE: { stableId: 'appE', name: 'App E', linkedServiceIds: ['svc_e'] },
    noLinks: { stableId: 'noLinks', name: 'No Links', linkedServiceIds: [] }
  };
  return { getCandidateById: (id) => apps[id] ?? null };
}

const tags = (pid) => ({
  outboundTag: SmartMod.SmartRoutingRules.buildOutboundTagForProfile(pid),
  dnsServerTag: SmartMod.SmartRoutingRules.buildDnsTagForProfile(pid)
});

describe('Refactor lock: SplitTunnelStore per-service node rules', () => {
  it('normalizeServiceNodeOverride: canonical fields first, legacy fallback, trimming, caps and timestamps', () => {
    const S = StoreMod.SplitTunnelStore;
    assert.equal(S.normalizeServiceNodeOverride(null), null);
    assert.equal(S.normalizeServiceNodeOverride(undefined), null);
    assert.equal(S.normalizeServiceNodeOverride({ serviceId: '  ', profileId: 'p' }, 1), null);
    assert.equal(S.normalizeServiceNodeOverride({ serviceId: 's', profileId: '   ' }, 1), null);
    assert.deepEqual(
      S.normalizeServiceNodeOverride({ serviceId: ' google_translate ', profileId: ' node_x ', profileNameHint: ' Node\tX\n1 ', updatedAtMs: 5 }, 9),
      { serviceId: 'google_translate', profileId: 'node_x', profileNameHint: 'Node X 1', updatedAtMs: 5 }
    );
    assert.deepEqual(
      S.normalizeServiceNodeOverride({ serviceId: 's1', targetProfileId: ' legacy_p ', targetProfileNameHint: 'Legacy' }, 7),
      { serviceId: 's1', profileId: 'legacy_p', profileNameHint: 'Legacy', updatedAtMs: 7 },
      'legacy backup fields are still read'
    );
    const both = S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'canon', targetProfileId: 'legacy', profileNameHint: '', targetProfileNameHint: 'Old' }, 1);
    assert.equal(both.profileId, 'canon', 'canonical id wins');
    assert.equal(both.profileNameHint, 'Old', 'an empty canonical name falls back to the legacy one');
    assert.equal(S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'p' }, 1).profileNameHint, 'p', 'no name: the id is shown');
    const capped = S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'x'.repeat(100), profileNameHint: 'n'.repeat(60) }, 1);
    assert.equal(capped.profileId.length, 80);
    assert.equal(capped.profileNameHint.length, 48);
    assert.equal(S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'p', updatedAtMs: Number.NaN }, 42).updatedAtMs, 42);
    assert.equal(S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'p', updatedAtMs: Number.POSITIVE_INFINITY }, 42).updatedAtMs, 42);
    assert.equal(S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'p', updatedAtMs: '5' }, 42).updatedAtMs, 42);
    assert.equal(typeof S.normalizeServiceNodeOverride({ serviceId: 's', profileId: 'p' }).updatedAtMs, 'number', 'default timestamp is a number');
  });

  it('normalizeServiceNodeOverrides: non-arrays give an empty list, invalid entries are skipped, the first record per service wins', () => {
    const S = StoreMod.SplitTunnelStore;
    assert.deepEqual(S.normalizeServiceNodeOverrides(null), []);
    assert.deepEqual(S.normalizeServiceNodeOverrides(undefined), []);
    assert.deepEqual(S.normalizeServiceNodeOverrides({ serviceId: 's', profileId: 'p' }), []);
    assert.deepEqual(
      S.normalizeServiceNodeOverrides([
        { serviceId: 'svc_a', profileId: 'p1', updatedAtMs: 1 },
        null,
        { serviceId: '', profileId: 'p2', updatedAtMs: 1 },
        { serviceId: 'svc_a', profileId: 'dup', updatedAtMs: 1 },
        { serviceId: 'svc_b', targetProfileId: 'p2', updatedAtMs: 2 }
      ], 3),
      [
        { serviceId: 'svc_a', profileId: 'p1', profileNameHint: 'p1', updatedAtMs: 1 },
        { serviceId: 'svc_b', profileId: 'p2', profileNameHint: 'p2', updatedAtMs: 2 }
      ]
    );
  });

  it('buildServiceNodeBindingsFromRecords: only force_vpn owners count, orphans are dropped, the first owner wins, sorted by service', () => {
    const S = StoreMod.SplitTunnelStore;
    const engine = catalog();
    const exceptions = [
      { stableId: 'appA', policy: 'force_vpn' },
      { stableId: 'appB', policy: 'force_vpn' },
      { stableId: 'appE', policy: 'force_direct' },
      { stableId: 'noLinks', policy: 'force_vpn' },
      { stableId: 'missing', policy: 'force_vpn' }
    ];
    const overrides = [
      { serviceId: 'svc_c', profileId: 'p3', updatedAtMs: 1 },
      { serviceId: 'svc_a', profileId: 'p1', profileNameHint: 'One', updatedAtMs: 1 },
      { serviceId: 'svc_orphan', profileId: 'p9', updatedAtMs: 1 },
      { serviceId: 'svc_e', profileId: 'p5', updatedAtMs: 1 },
      { serviceId: 'svc_a', profileId: 'dup', updatedAtMs: 1 },
      { serviceId: 'svc_b', targetProfileId: 'p2', updatedAtMs: 1 }
    ];
    assert.deepEqual(S.buildServiceNodeBindingsFromRecords(exceptions, overrides, engine), [
      { stableId: 'appA', appName: 'App A', serviceId: 'svc_a', profileId: 'p1', profileName: 'One', ...tags('p1') },
      { stableId: 'appA', appName: 'App A', serviceId: 'svc_b', profileId: 'p2', profileName: 'p2', ...tags('p2') },
      { stableId: 'appB', appName: 'App B', serviceId: 'svc_c', profileId: 'p3', profileName: 'p3', ...tags('p3') }
    ]);
    assert.deepEqual(S.buildServiceNodeBindingsFromRecords(null, overrides, engine), []);
    assert.deepEqual(S.buildServiceNodeBindingsFromRecords(exceptions, null, engine), []);
    const snap = { appExceptions: exceptions, serviceNodeOverrides: overrides };
    assert.deepEqual(
      S.buildServiceNodeBindingsFromSnapshot(snap, engine),
      S.buildServiceNodeBindingsFromRecords(exceptions, overrides, engine),
      'the snapshot form reads the same two lists'
    );
  });

  it('syncExceptionSummariesInRecords: one node is shown, a split app shows none, other policies are cleared, unknown apps untouched', () => {
    const S = StoreMod.SplitTunnelStore;
    const exceptions = [
      { stableId: 'appA', policy: 'force_vpn', targetProfileId: 'old', targetProfileNameHint: 'Old' },
      { stableId: 'appB', policy: 'force_vpn', targetProfileId: 'old', targetProfileNameHint: 'Old' },
      { stableId: 'appE', policy: 'force_direct', targetProfileId: 'x', targetProfileNameHint: 'X' },
      { stableId: 'missing', policy: 'force_vpn', targetProfileId: 'keep', targetProfileNameHint: 'Keep' },
      { stableId: 'noLinks', policy: 'force_vpn', targetProfileId: 'keep2', targetProfileNameHint: 'Keep2' }
    ];
    const overrides = [
      { serviceId: 'svc_a', profileId: 'p1', profileNameHint: 'One', updatedAtMs: 1 },
      { serviceId: 'svc_b', profileId: 'p1', profileNameHint: 'One', updatedAtMs: 1 },
      { serviceId: 'svc_c', profileId: 'p3', profileNameHint: 'Three', updatedAtMs: 1 }
    ];
    S.syncExceptionSummariesInRecords(exceptions, overrides, catalog());
    assert.deepEqual(exceptions.map((e) => [e.stableId, e.targetProfileId, e.targetProfileNameHint]), [
      ['appA', 'p1', 'One'],
      ['appB', '', ''],
      ['appE', '', ''],
      ['missing', 'keep', 'Keep'],
      ['noLinks', 'keep2', 'Keep2']
    ]);
    const unbound = [{ stableId: 'appE', policy: 'force_vpn', targetProfileId: 'stale', targetProfileNameHint: 'Stale' }];
    S.syncExceptionSummariesInRecords(unbound, overrides, catalog());
    assert.deepEqual([unbound[0].targetProfileId, unbound[0].targetProfileNameHint], ['', ''], 'no override for its service: nothing shown');
  });

  it('scrubDeletedProfilesInSnapshot: deleted nodes leave active and confirmed records, other bindings stay, the change is reported', () => {
    const S = StoreMod.SplitTunnelStore;
    const make = () => ({
      appExceptions: [
        { stableId: 'appA', policy: 'force_vpn', targetProfileId: 'p1', targetProfileNameHint: 'One' },
        { stableId: 'appB', policy: 'force_vpn', targetProfileId: '', targetProfileNameHint: '' },
        { stableId: 'appE', policy: 'force_vpn', targetProfileId: 'p5', targetProfileNameHint: 'Five' }
      ],
      serviceNodeOverrides: [
        { serviceId: 'svc_a', profileId: 'p1', profileNameHint: 'One', updatedAtMs: 1 },
        { serviceId: 'svc_b', profileId: 'p2', profileNameHint: 'Two', updatedAtMs: 1 },
        { serviceId: 'svc_c', profileId: 'p3', profileNameHint: 'Three', updatedAtMs: 1 },
        { serviceId: 'svc_e', profileId: 'p5', profileNameHint: 'Five', updatedAtMs: 1 }
      ],
      confirmedAppExceptionsSnapshot: [
        { stableId: 'appA', policy: 'force_vpn', targetProfileId: 'p1', targetProfileNameHint: 'One' }
      ],
      confirmedServiceNodeOverridesSnapshot: [
        { serviceId: 'svc_a', profileId: 'p1', profileNameHint: 'One', updatedAtMs: 1 },
        { serviceId: 'svc_b', profileId: 'p1', profileNameHint: 'One', updatedAtMs: 1 }
      ]
    });
    const snap = make();
    assert.equal(S.scrubDeletedProfilesInSnapshot(snap, [' p1 '], catalog()), true);
    assert.deepEqual(snap.serviceNodeOverrides.map((o) => `${o.serviceId}->${o.profileId}`), ['svc_b->p2', 'svc_c->p3', 'svc_e->p5']);
    assert.deepEqual(snap.appExceptions.map((e) => [e.stableId, e.targetProfileId, e.targetProfileNameHint]), [
      ['appA', '', ''],
      ['appB', '', ''],
      ['appE', 'p5', 'Five']
    ]);
    assert.deepEqual(snap.confirmedServiceNodeOverridesSnapshot, [], 'confirmed records are scrubbed too (no resurrection on undo)');
    assert.deepEqual(snap.confirmedAppExceptionsSnapshot.map((e) => [e.targetProfileId, e.targetProfileNameHint]), [['', '']]);

    const untouched = make();
    assert.equal(S.scrubDeletedProfilesInSnapshot(untouched, ['p_none'], catalog()), false);
    assert.equal(S.scrubDeletedProfilesInSnapshot(make(), [], catalog()), false);
    assert.equal(S.scrubDeletedProfilesInSnapshot(make(), ['   '], catalog()), false);
    assert.equal(S.scrubDeletedProfilesInSnapshot(null, ['p1'], catalog()), false);
    assert.equal(S.scrubDeletedProfilesInSnapshot(undefined, ['p1'], catalog()), false);
  });

  it('one shared search engine for every caller', () => {
    const S = StoreMod.SplitTunnelStore;
    const a = S.getSharedSearchEngine();
    assert.ok(a !== null && typeof a.getCandidateById === 'function');
    assert.equal(S.getSharedSearchEngine(), a);
  });
});
