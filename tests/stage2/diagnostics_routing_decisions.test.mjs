// Diagnostics page: the routing decision counts of a mini-box instance that routes each flow by name
// (RoutingDecisionPresenter.ets, DiagnosticsLogView.ets, Index.ets). The card shows exactly the four counts
// the core reported, with undetermined requests (no name and no DNS record, so only the IP rules decided)
// listed last and apart; nothing for a core that reports none. The page reads the counts when it opens or
// is refreshed, never on a timer. mini-box smart routing is still not offered, so no running build shows
// the card yet. Synthetic values only.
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
let Presenter;
let LM;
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

function listEts(dir) {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      out.push(...listEts(full));
    } else if (entry.name.endsWith('.ets')) {
      out.push(full);
    }
  }
  return out;
}

// The fields every core metrics snapshot carries; the routing block is added per case.
function baseMetrics() {
  return {
    sessionId: 3, running: true, uptimeMs: 10, startCount: 1, startFailureCount: 0, stopCount: 0,
    networkSwitches: 0, protectSuccess: 0, protectFailure: 0, heapAllocBytes: 0, heapSysBytes: 0,
    numGoroutine: 1, numGc: 0, memLimitMb: 0
  };
}

// The two snapshot fields the presenter reads; `block` undefined means the core sent no routing block.
function telemetryWith(block) {
  const metrics = baseMetrics();
  if (block !== undefined) {
    metrics.routingDecisions = block;
  }
  return { latestCoreMetrics: metrics, lastMetricsSampledAtMs: 5000 };
}

const COUNTS = { named: 4, dnsKept: 2, undetermined: 1, refusedQuic: 3 };
const EMPTY = { sampledAtMs: 0, lines: [] };
const LOCALES = ['zh-Hans', 'zh-Hant', 'en'];
const COUNT_KEYS = ['diagRoutingNamed', 'diagRoutingDnsKept', 'diagRoutingRefusedQuic', 'diagRoutingUndetermined'];
const ALL_KEYS = ['diagRoutingTitle', ...COUNT_KEYS, 'diagRoutingUndeterminedNote', 'diagRoutingSampledAt'];

describe('diagnostics page: mini-box routing decision counts', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-diag-routing-'));
    transpileClosure('core/RoutingDecisionPresenter.ets', tmpDir, new Set());
    const load = async (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
    Presenter = (await load('core/RoutingDecisionPresenter.mjs')).RoutingDecisionPresenter;
    LM = (await load('core/LocaleManager.mjs')).LocaleManager;
    TM = (await load('core/TelemetryMetrics.mjs')).TelemetryMetrics;
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('shows nothing unless the core reported four valid counts', () => {
    const zh = LM.getBundle('zh-Hans');
    assert.deepEqual(Presenter.empty(), EMPTY);
    assert.deepEqual(Presenter.fromTelemetry(null, zh), EMPTY);
    assert.deepEqual(Presenter.fromTelemetry({ latestCoreMetrics: null, lastMetricsSampledAtMs: 0 }, zh), EMPTY);
    assert.deepEqual(Presenter.fromTelemetry(telemetryWith(undefined), zh), EMPTY, 'sing-box or mini-box global mode');
    for (const bad of [
      null, 'named', 7, [], {}, { ...COUNTS, named: -1 }, { ...COUNTS, dnsKept: 1.5 },
      { ...COUNTS, undetermined: NaN }, { ...COUNTS, refusedQuic: '3' }, { named: 4, dnsKept: 2, undetermined: 1 }
    ]) {
      assert.deepEqual(Presenter.fromTelemetry(telemetryWith(bad), zh), EMPTY, String(JSON.stringify(bad)));
    }
  });

  it('lists the four counts in a fixed order, the undetermined ones last and apart, in all three locales', () => {
    for (const locale of LOCALES) {
      const bundle = LM.getBundle(locale);
      const view = Presenter.fromTelemetry(telemetryWith({ ...COUNTS }), bundle);
      assert.equal(view.sampledAtMs, 5000, locale);
      assert.deepEqual(view.lines.map((l) => l.key), ['named', 'dnsKept', 'refusedQuic', 'undetermined'], locale);
      assert.deepEqual(view.lines.map((l) => l.count), [4, 2, 3, 1], locale);
      assert.deepEqual(view.lines.map((l) => l.undetermined), [false, false, false, true], locale);
      assert.deepEqual(view.lines.map((l) => l.text), [
        bundle.diagRoutingNamed.replace('{n}', '4'),
        bundle.diagRoutingDnsKept.replace('{n}', '2'),
        bundle.diagRoutingRefusedQuic.replace('{n}', '3'),
        bundle.diagRoutingUndetermined.replace('{n}', '1')
      ], locale);
    }
    // A routed instance that has decided nothing yet still says so.
    const zeros = Presenter.fromTelemetry(
      telemetryWith({ named: 0, dnsKept: 0, undetermined: 0, refusedQuic: 0 }), LM.getBundle('en'));
    assert.deepEqual(zeros.lines.map((l) => l.text),
      ['By request name: 0', 'No name, kept on proxy by DNS record: 0', 'Unnamed QUIC refused: 0', 'Undetermined, IP rules only: 0']);
  });

  it('labels what each count rests on, and never changes the snapshot it reads', () => {
    const undeterminedWord = { 'zh-Hans': '无法确定', 'zh-Hant': '無法確定', en: 'Undetermined' };
    for (const locale of LOCALES) {
      const bundle = LM.getBundle(locale);
      assert.ok(bundle.diagRoutingUndetermined.includes(undeterminedWord[locale]), locale);
      assert.ok(bundle.diagRoutingDnsKept.includes('DNS'), locale);
      assert.ok(bundle.diagRoutingRefusedQuic.includes('QUIC'), locale);
    }
    const snap = telemetryWith({ ...COUNTS, extra: 9 });
    const before = JSON.stringify(snap);
    const first = Presenter.fromTelemetry(snap, LM.getBundle('zh-Hant'));
    assert.equal(JSON.stringify(snap), before, 'the snapshot is not modified');
    assert.deepEqual(Presenter.fromTelemetry(snap, LM.getBundle('zh-Hant')), first, 'same input, same lines');
  });

  it('reads what telemetry kept from the core JSON, and nothing once the core stops reporting', () => {
    const zh = LM.getBundle('zh-Hans');
    const t = new TM();
    const fromGo = JSON.parse(
      '{"sessionId":7,"running":true,"uptimeMs":10,"startCount":1,"startFailureCount":0,"stopCount":0,' +
      '"networkSwitches":0,"protectSuccess":0,"protectFailure":0,"heapAllocBytes":0,"heapSysBytes":0,' +
      '"numGoroutine":1,"numGc":0,"memLimitMb":0,' +
      '"routingDecisions":{"named":4,"dnsKept":2,"undetermined":1,"refusedQuic":3}}');
    t.updateCoreMetrics(fromGo, 7000);
    const view = Presenter.fromTelemetry(t.getSnapshot(7500), zh);
    assert.equal(view.sampledAtMs, 7000);
    assert.deepEqual(view.lines.map((l) => l.count), [4, 2, 3, 1]);

    t.updateCoreMetrics(baseMetrics(), 8000);
    assert.deepEqual(Presenter.fromTelemetry(t.getSnapshot(8000), zh), EMPTY, 'a core without the block');
    t.updateCoreMetrics({ ...baseMetrics(), routingDecisions: { ...COUNTS, refusedQuic: -3 } }, 9000);
    assert.deepEqual(Presenter.fromTelemetry(t.getSnapshot(9000), zh), EMPTY, 'a malformed block');
    t.resetActiveSessionUptime();
    assert.deepEqual(Presenter.fromTelemetry(t.getSnapshot(9500), zh), EMPTY, 'no core metrics');
  });

  it('has every string in all three locales, with its placeholder', () => {
    const src = readEts('core/LocaleManager.ets');
    for (const key of ALL_KEYS) {
      assert.match(src, new RegExp(`\\n  ${key}: string;\\n`), `interface declares ${key}`);
      for (const locale of LOCALES) {
        const value = LM.getBundle(locale)[key];
        assert.equal(typeof value, 'string', `${locale} ${key}`);
        assert.ok(value.trim().length > 0, `${locale} ${key}`);
      }
      assert.notEqual(LM.getBundle('zh-Hant')[key], LM.getBundle('zh-Hans')[key], `${key} is written for zh-Hant`);
    }
    for (const locale of LOCALES) {
      const bundle = LM.getBundle(locale);
      for (const key of COUNT_KEYS) {
        assert.equal(bundle[key].split('{n}').length, 2, `${locale} ${key} has one {n}`);
      }
      assert.equal(bundle.diagRoutingSampledAt.split('{time}').length, 2, `${locale} sampled-at has one {time}`);
    }
  });

  it('renders the card only with counts, and re-renders refreshed counts', () => {
    const view = readEts('ui/DiagnosticsLogView.ets');
    assert.match(view, /@Prop routingDecisions: RoutingDecisionView = RoutingDecisionPresenter\.empty\(\);/);
    assert.match(view, /if \(this\.routingDecisions\.lines\.length > 0\) \{/);
    assert.match(view, /Text\(this\.t\(\)\.diagRoutingTitle\)/);
    assert.match(view, /if \(line\.undetermined\) \{\s*Text\(this\.t\(\)\.diagRoutingUndeterminedNote\)/);
    // ForEach keeps an item whose key is unchanged, so the key carries the text: a new count re-renders.
    assert.match(view, /\(line: RoutingDecisionLine\) => `\$\{line\.key\}:\$\{line\.text\}`/);
  });

  it('is read when the page opens or is refreshed, never on a timer', () => {
    const index = readEts('pages/Index.ets');
    const helper = blockAfter(index, 'private refreshDiagRoutingDecisions(): void');
    assert.match(helper, /RoutingDecisionPresenter\.fromTelemetry\(/);
    assert.match(helper, /this\.controller\.getTelemetrySnapshot\(\)/);
    assert.doesNotMatch(helper, /setInterval|setTimeout|sendRuntimeCommand|SYNC_METRICS|syncRuntime/);

    assert.equal(index.split('this.refreshDiagRoutingDecisions();').length - 1, 4, 'exactly the four entry points');
    for (const callback of [
      'onOpenDiagnostics: () =>', 'onOpenDiagnosticsLog: () =>', 'onExportAndPreviewDiagnostics: () =>', 'onRefreshLogs: () =>'
    ]) {
      assert.match(blockAfter(index, callback), /this\.refreshDiagRoutingDecisions\(\);/, callback);
    }
    assert.match(blockAfter(index, 'DiagnosticsLogView({'), /\n\s+routingDecisions: this\.diagRoutingDecisions,\n/);
  });

  it('stays a pure display: no config, core choice or native path, and only the page uses it', () => {
    const presenter = readEts('core/RoutingDecisionPresenter.ets');
    const specs = [...presenter.matchAll(/from\s+'([^']+)'/g)].map((m) => m[1]);
    assert.deepEqual([...new Set(specs)].sort(), ['./LocaleManager', './TelemetryMetrics']);

    const users = listEts(ETS_ROOT)
      .filter((file) => fs.readFileSync(file, 'utf8').includes('RoutingDecisionPresenter'))
      .map((file) => path.relative(ETS_ROOT, file).split(path.sep).join('/'))
      .sort();
    assert.deepEqual(users, ['core/RoutingDecisionPresenter.ets', 'pages/Index.ets', 'ui/DiagnosticsLogView.ets']);
  });
});
