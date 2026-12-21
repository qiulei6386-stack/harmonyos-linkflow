// Refactor lock, step 2 (SplitTunnelTabView presentation model): what the split page shows for an
// app's exit node ("指定节点"): service titles, node names, split per-service exits and the single
// assigned node. The page's real methods run in a VM with synthetic props, before and after the
// presentation model is extracted; the results must not change.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ETS_ROOT = path.join(path.resolve(__dirname, '..', '..'), 'app', 'entry', 'src', 'main', 'ets');
const MODEL_REL = 'core/SplitAppNodeAssignmentModel.ets';

let tmpDir = '';
let StoreMod;
let ModelMod = null;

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

// The page's real methods (plain TypeScript bodies inside the ArkUI struct).
function pageMethods(names, optional) {
  const src = fs.readFileSync(path.join(ETS_ROOT, 'ui/SplitTunnelTabView.ets'), 'utf8');
  const bodies = [];
  for (const name of names.concat(optional)) {
    const start = src.search(new RegExp('^  private ' + name + '\\(', 'm'));
    if (start < 0) {
      assert.ok(optional.includes(name), `the page keeps private ${name}(`);
      continue;
    }
    const end = src.indexOf('\n  }', start);
    assert.ok(end > start, name);
    bodies.push(src.slice(start, end + 4));
  }
  const globals = { SplitTunnelStore: StoreMod.SplitTunnelStore };
  if (ModelMod !== null) {
    globals.SplitAppNodeAssignmentModel = ModelMod.SplitAppNodeAssignmentModel;
  }
  return vm.runInNewContext(
    stripTypeScriptTypes(`class Harness {\n${bodies.join('\n')}\n}\nnew Harness()`, { mode: 'transform' }),
    globals
  );
}

// Arrays made inside the VM have that realm's prototype; compare plain copies.
const plain = (v) => JSON.parse(JSON.stringify(v));

const HELPERS = [
  'getExceptionPolicy', 'resolveServiceDisplayTitle', 'resolveNodeDisplayNameById', 'getDistinctLinkedServiceProfileIds',
  'isMultiServiceSplitExit', 'getPerServiceNodeBreakdownText', 'getAssignedNodeId', 'findLinkedServiceIdsForApp',
  'getAssignedNodeName'
];

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-lock-nodeassign-'));
  const done = new Set();
  transpileClosure('core/SplitTunnelStore.ets', tmpDir, done);
  StoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  if (fs.existsSync(path.join(ETS_ROOT, MODEL_REL))) {
    transpileClosure(MODEL_REL, tmpDir, done);
    ModelMod = await import(pathToFileURL(path.join(tmpDir, MODEL_REL.replace(/\.ets$/, '.mjs'))).href);
  }
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function page() {
  const p = pageMethods(HELPERS, ['nodeAssignmentInputs']);
  const item = (stableId, linkedServiceIds) => ({ candidate: { stableId, linkedServiceIds } });
  Object.assign(p, {
    appExceptions: [
      { stableId: 'split_app', policy: 'force_vpn', targetProfileId: '', targetProfileNameHint: '' },
      { stableId: 'single_app', policy: 'force_vpn', targetProfileId: 'node_a', targetProfileNameHint: 'Hint A' },
      { stableId: 'plain_vpn', policy: 'force_vpn', targetProfileId: ' node_z ', targetProfileNameHint: ' Zed ' },
      { stableId: 'direct_app', policy: 'force_direct', targetProfileId: 'node_q', targetProfileNameHint: 'Q' },
      { stableId: 'gone_node_app', policy: 'force_vpn', targetProfileId: 'node_gone', targetProfileNameHint: '' }
    ],
    serviceGroups: {
      groups: [
        { services: [{ id: 'svc_play', titleZh: ' 应用商店 ' }, { id: 'svc_video', titleZh: '视频' }] },
        { services: [{ id: 'svc_blank', titleZh: '   ' }] }
      ]
    },
    availableNodes: [
      { profileId: 'node_a', name: ' Node A ' },
      { profileId: 'node_b', name: 'Node B' },
      { profileId: 'node_blank', name: '  ' }
    ],
    resolution: {
      serviceNodeBindings: [
        { serviceId: 'svc_play', profileId: 'node_a', profileName: 'Bound A' },
        { serviceId: 'svc_video', profileId: 'node_b', profileName: 'Bound B' },
        { serviceId: 'svc_single_1', profileId: 'node_a', profileName: 'Bound A' },
        { serviceId: 'svc_single_2', profileId: ' node_a ', profileName: 'Bound A' },
        { serviceId: 'svc_hint_only', profileId: 'node_hint', profileName: ' Hinted Node ' }
      ]
    },
    // The first pool that knows an app wins; the shared catalog is only the fallback.
    quickShortcutApps: [item('split_app', ['svc_play', 'svc_video'])],
    moreCommonApps: [item('single_app', ['svc_single_1', 'svc_single_2']), item('split_app', ['svc_ignored'])],
    priorityApps: [item('hint_app', ['svc_hint_only'])],
    catalogSearchResults: [item('unbound_app', ['svc_unbound'])]
  });
  return p;
}

describe('Refactor lock: what the split page shows for an app exit node', () => {
  it('policies, service titles and node names', () => {
    const p = page();
    assert.equal(p.getExceptionPolicy('direct_app'), 'force_direct');
    assert.equal(p.getExceptionPolicy('unknown'), 'auto');
    assert.equal(p.resolveServiceDisplayTitle('svc_play'), '应用商店');
    assert.equal(p.resolveServiceDisplayTitle('svc_blank'), 'svc_blank', 'a blank title shows the id');
    assert.equal(p.resolveServiceDisplayTitle('svc_unknown'), 'svc_unknown');
    assert.equal(p.resolveNodeDisplayNameById('  '), '跟随当前主节点');
    assert.equal(p.resolveNodeDisplayNameById(' node_a '), 'Node A');
    assert.equal(p.resolveNodeDisplayNameById('node_blank', ' Fallback '), 'Fallback', 'a nameless node uses the hint');
    assert.equal(p.resolveNodeDisplayNameById('node_missing', ''), 'node_missing');
  });

  it('linked services come from the first pool that knows the app, then the shared catalog', () => {
    const p = page();
    assert.deepEqual(plain(p.findLinkedServiceIdsForApp('split_app')), ['svc_play', 'svc_video']);
    assert.deepEqual(plain(p.findLinkedServiceIdsForApp('hint_app')), ['svc_hint_only']);
    assert.deepEqual(plain(p.findLinkedServiceIdsForApp('unbound_app')), ['svc_unbound']);
    assert.deepEqual(plain(p.findLinkedServiceIdsForApp('not_in_any_pool_or_catalog')), []);
  });

  it('an app split across nodes never shows one node; a single node is shown as such', () => {
    const p = page();
    assert.deepEqual(plain(p.getDistinctLinkedServiceProfileIds('split_app')), ['node_a', 'node_b']);
    assert.equal(p.isMultiServiceSplitExit('split_app'), true);
    assert.equal(p.getAssignedNodeId('split_app'), '', 'never pretends the first binding is the whole app');
    assert.equal(p.getPerServiceNodeBreakdownText('split_app'), '应用商店：Node A；视频：Node B');
    assert.equal(p.getAssignedNodeName('split_app'), '分服务出口（应用商店：Node A；视频：Node B）');

    assert.deepEqual(plain(p.getDistinctLinkedServiceProfileIds('single_app')), ['node_a']);
    assert.equal(p.isMultiServiceSplitExit('single_app'), false);
    assert.equal(p.getAssignedNodeId('single_app'), 'node_a');
    assert.equal(p.getAssignedNodeName('single_app'), ' Node A ', 'the node name as listed');
  });

  it('fallbacks: binding name, exception hint, the id itself, and unbound services', () => {
    const p = page();
    // Bound to a node that is not in the list: the binding's own name.
    assert.equal(p.getAssignedNodeId('hint_app'), 'node_hint');
    assert.equal(p.getAssignedNodeName('hint_app'), 'Hinted Node');
    assert.equal(p.getPerServiceNodeBreakdownText('hint_app'), 'svc_hint_only：Hinted Node');
    // No linked services: the exception's own target and hint.
    assert.equal(p.getAssignedNodeId('plain_vpn'), 'node_z');
    assert.equal(p.getAssignedNodeName('plain_vpn'), 'Zed');
    assert.equal(p.getAssignedNodeId('gone_node_app'), 'node_gone');
    assert.equal(p.getAssignedNodeName('gone_node_app'), 'node_gone', 'nothing else known: the id');
    assert.equal(p.getAssignedNodeId('direct_app'), '', 'only a VPN exception carries a node');
    assert.equal(p.getAssignedNodeName('direct_app'), '');
    // A linked service without a binding follows the primary node.
    assert.deepEqual(plain(p.getDistinctLinkedServiceProfileIds('unbound_app')), ['']);
    assert.equal(p.getAssignedNodeId('unbound_app'), '');
    assert.equal(p.getPerServiceNodeBreakdownText('unbound_app'), 'svc_unbound：跟随当前主节点');
    assert.equal(p.getAssignedNodeName('unbound_app'), '');
    assert.equal(p.getPerServiceNodeBreakdownText('nobody'), '');
  });

  it('reads the page props at call time (no cached copy)', () => {
    const p = page();
    assert.equal(p.getAssignedNodeName('single_app'), ' Node A ');
    p.availableNodes = [{ profileId: 'node_a', name: 'Renamed A' }];
    assert.equal(p.getAssignedNodeName('single_app'), 'Renamed A');
    p.resolution = { serviceNodeBindings: [] };
    assert.equal(p.getAssignedNodeId('single_app'), '');
  });
});
