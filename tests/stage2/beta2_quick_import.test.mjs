// Exercise actual panel actions without a camera, clipboard, device, vault or network.
import { it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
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
const source = fs.readFileSync(path.join(ETS_ROOT, 'ui/ProfilesTabView.ets'), 'utf8');
const LINK = 'https://sub.example.test/plans/mock?code=sensitive-example';
const NODE = 'vless://11111111-1111-4111-8111-111111111111@203.0.113.11:443?security=tls&sni=hk1.example.test#HK-01';
let out;
let Panel;

before(async () => {
  out = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-quick-import-'));
  const done = new Set();
  for (const rel of ['core/ProfileImportParser.ets', 'core/ImportPreviewGuard.ets']) {
    transpileClosure(rel, out, done);
  }
  const names = [
    'buildExistingHashSet', 'clearImportForm', 'label', 'onImportTextChanged', 'canAddWithoutReview',
    'confirmImportAction', 'confirmImportLabel', 'needsImportReview', 'importSummary', 'reviewNotice',
    'editImportText', 'triggerQrScanFromPanel', 'runUniversalPreview', 'triggerHttpsSubscriptionPreview',
    'confirmSavePreview', 'getReconciledClashCompatibility'
  ];
  const methods = names.map(name => {
    const start = source.indexOf('  private ' + name + '(');
    const end = source.indexOf('\n  }\n', start);
    assert.ok(start >= 0 && end > start, name);
    return source.slice(start, end + 4);
  }).join('\n');
  const code = `
    import { ProfileImportParser } from './core/ProfileImportParser.mjs';
    import { ImportPreviewGuard } from './core/ImportPreviewGuard.mjs';
    export class ImportPanel {
      previewGuard = new ImportPreviewGuard();
      ${methods}
    }
  `;
  const dest = path.join(out, 'panel.mjs');
  fs.writeFileSync(dest, stripTypeScriptTypes(code, {mode: 'transform'}));
  Panel = (await import(pathToFileURL(dest).href)).ImportPanel;
});

after(() => {
  if (out) fs.rmSync(out, { recursive: true, force: true });
});

function panel() {
  const view = new Panel();
  const reads = [];
  const saved = [];
  view.clearImportForm();
  Object.assign(view, {
    showImportModal: true, isReadingImportFile: false, isScanningQr: false, existingDedupHashes: [],
    onToggleImportModal: open => { view.showImportModal = open; },
    onFetchAndPreviewSubscription: (url, name, keep, reply) => reads.push({ url, name, keep, reply }),
    onCommitSubscriptionCandidates: (...args) => { saved.push(['subscription', ...args]); return true; },
    onCommitParsedCandidates: (...args) => { saved.push(['node', ...args]); return true; },
    onRequestQrScan: cb => { view.receiveScan = cb; },
    t: () => ({ profilesCommitFailedCheckBanner: 'Unable to save' })
  });
  function scan(text) {
    view.triggerQrScanFromPanel();
    view.receiveScan(true, false, text, '');
  }
  return { view, reads, saved, scan };
}

for (const sourceKind of ['camera', 'paste']) {
  it(sourceKind + ' stages HTTPS locally, then one explicit tap reads and adds a clean subscription exactly once', () => {
    const { view, reads, saved, scan } = panel();
    if (sourceKind === 'camera') scan(LINK);
    else view.onImportTextChanged(LINK);
    assert.equal(reads.length, 0);
    assert.equal(saved.length, 0);
    assert.ok(view.pendingMaskedHost.length > 0);
    assert.doesNotMatch(view.importSummary() + view.importFeedback, /sensitive-example|plans/);
    assert.equal(view.confirmImportLabel(), '确认读取并添加');
    view.confirmImportAction();
    view.confirmImportAction();
    assert.equal(reads.length, 1);
    assert.equal(reads[0].keep, false);
    reads[0].reply(true, NODE, '', 'Mock subscription');
    reads[0].reply(true, NODE, '', 'Late duplicate response');
    assert.equal(saved.length, 1);
    const [kind, title, , keep, nodes, , rules, yaml] = saved[0];
    assert.equal(kind, 'subscription');
    assert.equal(title, 'Mock subscription');
    assert.equal(keep, false);
    assert.equal(nodes.length, 1);
    assert.equal(rules, undefined);
    assert.equal(yaml, undefined);
    assert.equal(view.showImportModal, false);
    assert.equal(view.pendingHttpsUrl, '');
    assert.equal(view.universalInput, '');
  });

  it(sourceKind + ' recognizes a single node without network and commits only on confirmation', () => {
    const { view, reads, saved, scan } = panel();
    if (sourceKind === 'camera') scan(NODE);
    else view.onImportTextChanged(NODE);
    assert.equal(view.confirmImportLabel(), '确认添加');
    assert.equal(saved.length, 0);
    view.confirmImportAction();
    assert.equal(reads.length, 0);
    assert.equal(saved.length, 1);
    assert.equal(saved[0][0], 'node');
    assert.equal(saved[0][1].length, 1);
    assert.equal(view.showImportModal, false);
  });
}

it('cancel, edit, or a late scan cannot commit a stale subscription', () => {
  for (const action of ['cancel', 'edit', 'replace']) {
    const { view, reads, saved, scan } = panel();
    scan(LINK);
    view.confirmImportAction();
    if (action === 'cancel') view.clearImportForm();
    if (action === 'edit') view.editImportText();
    if (action === 'replace') view.onImportTextChanged(LINK + '-next');
    reads[0].reply(true, NODE, '', 'Stale subscription');
    assert.equal(saved.length, 0);
    assert.equal(view.previewResult, null);
  }
  const { view } = panel();
  view.triggerQrScanFromPanel();
  view.onImportTextChanged(NODE);
  view.receiveScan(true, false, LINK, '');
  assert.equal(view.pendingHttpsUrl, '');
  assert.equal(view.confirmImportLabel(), '确认添加');
});

it('explicit preview never auto-adds, and opting in to saving a link cannot affect the next import', () => {
  const { view, reads, saved, scan } = panel();
  scan(LINK);
  view.saveSubUrlInVault = true;
  view.triggerHttpsSubscriptionPreview(view.pendingHttpsUrl, view.pendingMaskedHost);
  reads[0].reply(true, NODE, '', 'Review');
  assert.equal(saved.length, 0);
  view.confirmImportAction();
  assert.equal(saved[0][3], true);
  assert.equal(view.saveSubUrlInVault, false);
});

it('partial, duplicate, invalid, insecure and rule-bearing subscriptions never silently commit', () => {
  const clash = [
    'proxies:', '  - name: "A"', '    type: trojan', '    server: node.example.test',
    '    port: 443', '    password: mock', 'rules:', '  - DOMAIN,example.test,DIRECT'
  ].join('\n');
  for (const body of [NODE + '\n' + NODE, NODE + '\nvless://not-a-node', 'invalid', clash]) {
    const { view, saved, scan, reads } = panel();
    scan(LINK);
    view.confirmImportAction();
    reads[0].reply(true, body, '', '');
    assert.equal(saved.length, 0);
    assert.ok(view.needsImportReview() || view.importFeedbackError);
  }
  const { view, scan } = panel();
  scan(NODE);
  assert.equal(view.canAddWithoutReview(view.previewResult), true);
  view.previewResult.candidates[0].profile.tlsInsecure = true;
  assert.equal(view.needsImportReview(), true);
  assert.match(view.reviewNotice(), /证书校验/);
});

it('unsafe URLs never request the network and duplicate imports cannot overwrite current nodes', () => {
  const { view, reads, saved, scan } = panel();
  scan('http://sub.example.test/list');
  view.confirmImportAction();
  assert.equal(reads.length, 0);
  scan(NODE);
  view.existingDedupHashes = [view.previewResult.candidates[0].dedupHash];
  scan(LINK);
  view.confirmImportAction();
  reads[0].reply(true, NODE, '', '');
  assert.equal(saved.length, 0);
  assert.equal(view.importFeedbackError, true);
});

it('first screen has scan and paste actions and folds technical controls', () => {
  const list = source.slice(source.indexOf('  private buildProfileList()'));
  assert.match(list, /profilesQrScanBtn[\s\S]+this\.triggerQrScanFromPanel\(\)[\s\S]+profilesAddButton/);
  assert.ok(list.includes('if (this.showProfileTools || this.filteredPick())'));
  assert.ok(list.includes('if (this.expandedSubscription === sub.sourceId)'));
  assert.ok(list.includes('if (this.expandedProfile === item.profileId)'));
  assert.doesNotMatch(source, /pasteboard|getSystemPasteboard|buildModePill/);
});
