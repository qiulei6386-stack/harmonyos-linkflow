// Daily feature 11: Clash proxy groups, parsed completely and mapped honestly.
// - Parse, import preview, in-group choice, rule references, real runtime use and subscription update
//   for select / url-test / fallback / load-balance and nested groups.
// - relay, providers, filters, duplicate names, cycles, broken references and rule order are checked.
// - url-test and fallback reuse the on-demand pick (item 8) and failover (item 7): no background tests.
// - A type that cannot be mapped is explained and the user decides; importing nodes is never reported
//   as a running group; probe and provider addresses inside the file are never requested.
// Synthetic YAML, synthetic profile IDs, in-memory storage only.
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
const NOW = 1_800_000_000_000;

let tmpDir = '';
let AspMod;
let RtMod;
let LocaleMod;
let FailoverMod;
let ImportMod;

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

function sliceBetween(src, startNeedle, endNeedle) {
  const start = src.indexOf(startNeedle);
  assert.ok(start >= 0, startNeedle);
  const end = src.indexOf(endNeedle, start + startNeedle.length);
  assert.ok(end > start, endNeedle);
  return src.slice(start, end);
}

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

const YAML = `
proxies:
  - {name: "HK 01", type: ss, server: hk1.example.invalid, port: 8388, cipher: aes-128-gcm, password: "synthetic"}
  - name: "HK 02"
    type: ss
    server: hk2.example.invalid
    port: 8388
    cipher: aes-128-gcm
    password: "synthetic"
  - {name: "JP 01", type: ss, server: jp1.example.invalid, port: 8388, cipher: aes-128-gcm, password: "synthetic"}
  - {name: "US 01", type: ss, server: us1.example.invalid, port: 8388, cipher: aes-128-gcm, password: "synthetic"}
proxy-providers:
  airport-extra:
    type: http
    url: "https://provider.example.invalid/sub?token=synthetic"
    interval: 3600
proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - 自动选择
      - HK 01
      - JP 01
      - DIRECT
  - name: 自动选择
    type: url-test
    url: http://probe.example.invalid/generate_204
    interval: 300
    tolerance: 50
    proxies: [HK 01, HK 02, JP 01]
  - name: 故障转移
    type: fallback
    proxies: [JP 01, HK 02]
  - name: 均衡
    type: load-balance
    strategy: consistent-hashing
    proxies: [HK 01, US 01]
  - name: 链式
    type: relay
    proxies: [HK 01, US 01]
  - name: 香港
    type: select
    include-all: true
    filter: "(?i)hk"
  - name: 非香港
    type: select
    include-all-proxies: true
    exclude-filter: "HK"
  - name: 提供方
    type: select
    use: [airport-extra]
  - name: 循环甲
    type: select
    proxies: [循环乙, HK 01]
  - name: 循环乙
    type: select
    proxies: [循环甲]
  - name: 坏引用
    type: select
    proxies: [不存在的节点, US 01]
  - name: 节点选择
    type: select
    proxies: [US 01]
  - name: HK 02
    type: select
    proxies: [JP 01]
  - name: 坏过滤
    type: select
    include-all: true
    filter: "(["
  - name: 只拦截
    type: select
    proxies: [REJECT]
rules:
  - DOMAIN-SUFFIX,google.com,节点选择
  - DOMAIN-SUFFIX,youtube.com,自动选择
  - DOMAIN,x.example.com,链式
  - DOMAIN-SUFFIX,bad.example.com,不存在的组
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - MATCH,节点选择
  - DOMAIN-SUFFIX,late.example.com,DIRECT
`;

const IDS = { 'HK 01': 'p_hk1', 'HK 02': 'p_hk2', 'JP 01': 'p_jp1', 'US 01': 'p_us1' };

function groupOf(model, name) {
  const g = model.groups.find((x) => x.name === name);
  assert.ok(g !== undefined, name);
  return g;
}

function savedGroup(source, name) {
  const g = source.groups.find((x) => x.name === name);
  assert.ok(g !== undefined, name);
  return g;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f11-'));
  const done = new Set();
  transpileClosure('core/AirportSubscriptionParser.ets', tmpDir, done);
  transpileClosure('core/ClashGroupRuntime.ets', tmpDir, done);
  transpileClosure('core/ProfileImportParser.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  transpileClosure('core/NodeFailoverPolicy.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  AspMod = await load('core/AirportSubscriptionParser.mjs');
  RtMod = await load('core/ClashGroupRuntime.mjs');
  ImportMod = await load('core/ProfileImportParser.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
  FailoverMod = await load('core/NodeFailoverPolicy.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 11: Clash proxy groups', () => {
  it('parses every group type, nested groups, filters and providers into ordered node lists', () => {
    const model = AspMod.AirportSubscriptionParser.parseClashGroupModel(YAML);
    assert.deepEqual(model.nodeNames, ['HK 01', 'HK 02', 'JP 01', 'US 01']);
    assert.deepEqual(model.providerNames, ['airport-extra']);
    assert.equal(model.providersWithUrlCount, 1);

    const main = groupOf(model, '节点选择');
    assert.equal(main.kind, 'select');
    assert.deepEqual(main.memberRefs, ['自动选择', 'HK 01', 'JP 01', 'DIRECT'], 'the first definition is used');
    assert.deepEqual(main.leafNodeNames, ['HK 01', 'HK 02', 'JP 01'], 'nested group expanded in order, no repeats');
    assert.deepEqual(main.nestedGroupNames, ['自动选择']);
    assert.equal(main.includesDirect, true);
    assert.equal(main.mapping, 'manual_select');
    assert.equal(main.equivalence, 'partial');
    assert.ok(main.issues.includes('NESTED_FLATTENED') && main.issues.includes('HAS_DIRECT_OR_REJECT'));
    assert.deepEqual(model.duplicateGroupNames, ['节点选择']);

    const auto = groupOf(model, '自动选择');
    assert.equal(auto.kind, 'url-test');
    assert.equal(auto.mapping, 'on_demand_pick');
    assert.equal(auto.equivalence, 'partial');
    assert.equal(auto.hasHealthCheckUrl, true);
    assert.ok(auto.issues.includes('AUTO_PROBE_IGNORED'));
    assert.deepEqual(auto.leafNodeNames, ['HK 01', 'HK 02', 'JP 01']);

    const fb = groupOf(model, '故障转移');
    assert.equal(fb.mapping, 'failover_list');
    assert.deepEqual(fb.leafNodeNames, ['JP 01', 'HK 02'], 'order kept for the backup list');

    const lb = groupOf(model, '均衡');
    assert.equal(lb.mapping, 'user_decides');
    assert.equal(lb.equivalence, 'not_equivalent');
    assert.equal(lb.strategy, 'consistent-hashing');

    const relay = groupOf(model, '链式');
    assert.equal(relay.mapping, 'unsupported');
    assert.ok(relay.issues.includes('RELAY'));

    const hk = groupOf(model, '香港');
    assert.deepEqual(hk.leafNodeNames, ['HK 01', 'HK 02'], 'case-insensitive filter');
    assert.ok(hk.issues.includes('PROVIDER_NOT_LOADED'), 'include-all also means providers, which are not loaded');
    assert.equal(hk.equivalence, 'partial');
    const notHk = groupOf(model, '非香港');
    assert.deepEqual(notHk.leafNodeNames, ['JP 01', 'US 01']);
    assert.equal(notHk.equivalence, 'equivalent');
    assert.deepEqual(notHk.issues, []);

    const prov = groupOf(model, '提供方');
    assert.deepEqual(prov.providerRefs, ['airport-extra']);
    assert.deepEqual(prov.leafNodeNames, []);
    assert.equal(prov.mapping, 'unsupported');
    assert.ok(prov.issues.includes('PROVIDER_NOT_LOADED') && prov.issues.includes('EMPTY'));

    for (const name of ['循环甲', '循环乙']) {
      const g = groupOf(model, name);
      assert.ok(g.issues.includes('CYCLE'), name);
      assert.equal(g.mapping, 'unsupported', name);
    }
    const badRef = groupOf(model, '坏引用');
    assert.ok(badRef.issues.includes('INVALID_REF'));
    assert.deepEqual(badRef.leafNodeNames, ['US 01']);
    const collide = groupOf(model, 'HK 02');
    assert.ok(collide.issues.includes('NAME_COLLIDES_NODE'));
    assert.equal(collide.mapping, 'unsupported');
    const badFilter = groupOf(model, '坏过滤');
    assert.ok(badFilter.issues.includes('BAD_FILTER'));
    assert.deepEqual(badFilter.leafNodeNames, [], 'a broken filter never widens the group to every node');
    const rejectOnly = groupOf(model, '只拦截');
    assert.equal(rejectOnly.includesReject, true);
    assert.equal(rejectOnly.mapping, 'unsupported');

    // Probe and provider addresses are not kept, so nothing can request them later.
    const serialized = JSON.stringify(model);
    assert.ok(!serialized.includes('probe.example.invalid') && !serialized.includes('provider.example.invalid'));
    assert.ok(!serialized.includes('synthetic'), 'no secrets from the node lines');
  });

  it('checks rule references and order: unknown targets, unsupported targets, rules after MATCH', () => {
    const model = AspMod.AirportSubscriptionParser.parseClashGroupModel(YAML);
    assert.equal(model.ruleCount, 7);
    assert.equal(model.unreachableRuleCount, 1);
    const codes = model.ruleIssues.map((i) => `${i.index}:${i.code}`);
    assert.deepEqual(codes, ['2:TARGET_UNSUPPORTED', '3:UNKNOWN_TARGET', '6:UNREACHABLE_AFTER_MATCH']);
    assert.equal(groupOf(model, '节点选择').ruleTargetCount, 2);
    assert.equal(groupOf(model, '自动选择').ruleTargetCount, 1);
    assert.equal(groupOf(model, '链式').ruleTargetCount, 1);

    // The import preview carries the model next to the nodes; no request is made to parse it.
    const preview = ImportMod.ProfileImportParser.parseImportContent(YAML, 'https_subscription');
    assert.ok(preview.clashGroupModel !== undefined);
    assert.equal(preview.clashGroupModel.groups.length, model.groups.length);
    assert.ok(preview.candidates.length >= 4);

    const plain = AspMod.AirportSubscriptionParser.parseClashGroupModel('proxies:\n  - {name: a, type: ss, server: s.example.invalid, port: 1, cipher: aes-128-gcm, password: x}\n');
    assert.deepEqual(plain.groups, []);
    assert.equal(plain.ruleCount, 0);
  });

  it('saves the groups per subscription, keeps choices across a subscription update and prunes deleted nodes', () => {
    const model = AspMod.AirportSubscriptionParser.parseClashGroupModel(YAML);
    const storage = new MemoryStorage();
    const store = new RtMod.ClashGroupStore(storage);
    assert.equal(store.load(), 0);
    const first = store.saveForSource('src_a', model, (raw) => IDS[raw] ?? '', NOW);
    assert.equal(first.ok, true);
    const main = savedGroup(first.source, '节点选择');
    assert.deepEqual(main.leafProfileIds, ['p_hk1', 'p_hk2', 'p_jp1']);
    assert.equal(main.selectedProfileId, '');
    assert.equal(main.decision, '');

    assert.equal(store.setSelected('src_a', '节点选择', 'p_jp1').ok, true);
    assert.equal(store.setSelected('src_a', '节点选择', 'p_us1').errorCode, 'ERR_CLASH_GROUP_NOT_MEMBER');
    assert.equal(store.setSelected('src_a', '没有这个组', 'p_us1').errorCode, 'ERR_CLASH_GROUP_NOT_FOUND');
    assert.equal(store.setDecision('src_a', '均衡', 'as_select').ok, true);

    // Subscription update: JP 01 is gone. Its selection is dropped, the user's decision stays.
    const ids2 = { 'HK 01': 'p_hk1', 'HK 02': 'p_hk2', 'US 01': 'p_us1' };
    const updated = store.saveForSource('src_a', model, (raw) => ids2[raw] ?? '', NOW + 1);
    const main2 = savedGroup(updated.source, '节点选择');
    assert.deepEqual(main2.leafProfileIds, ['p_hk1', 'p_hk2']);
    assert.equal(main2.unresolvedLeafCount, 1);
    assert.equal(main2.selectedProfileId, '');
    assert.equal(savedGroup(updated.source, '均衡').decision, 'as_select');
    assert.equal(store.setSelected('src_a', '节点选择', 'p_hk2').ok, true);
    const again = store.saveForSource('src_a', model, (raw) => ids2[raw] ?? '', NOW + 2);
    assert.equal(savedGroup(again.source, '节点选择').selectedProfileId, 'p_hk2', 'a choice that still exists is kept');

    const reloaded = new RtMod.ClashGroupStore(storage);
    assert.equal(reloaded.load(), 1);
    assert.equal(savedGroup(reloaded.getSource('src_a'), '节点选择').selectedProfileId, 'p_hk2');

    storage.failWrites = true;
    const failed = reloaded.setDecision('src_a', '均衡', 'skip');
    assert.equal(failed.ok, false);
    assert.equal(failed.errorCode, 'ERR_CLASH_GROUP_PERSIST');
    assert.equal(savedGroup(reloaded.getSource('src_a'), '均衡').decision, 'as_select', 'memory equals disk');
    storage.failWrites = false;

    assert.equal(reloaded.pruneMissing(['p_hk1', 'p_us1']), true);
    const pruned = reloaded.getSource('src_a');
    assert.deepEqual(savedGroup(pruned, '节点选择').leafProfileIds, ['p_hk1']);
    assert.equal(savedGroup(pruned, '节点选择').selectedProfileId, '', 'a deleted node is no longer the choice');
    assert.equal(reloaded.removeSource('src_a'), true);
    assert.equal(reloaded.getSource('src_a'), null);

    const broken = new MemoryStorage();
    broken.map.set(RtMod.CLASH_GROUP_STORAGE_KEY, '{oops');
    assert.equal(new RtMod.ClashGroupStore(broken).load(), 0);
  });

  it('reports a group as running only when it really is; otherwise says what is missing', () => {
    const model = AspMod.AirportSubscriptionParser.parseClashGroupModel(YAML);
    const store = new RtMod.ClashGroupStore(new MemoryStorage());
    store.load();
    store.saveForSource('src_a', model, (raw) => IDS[raw] ?? '', NOW);
    const R = RtMod.ClashGroupRuntime;
    const g = (name) => savedGroup(store.getSource('src_a'), name);

    assert.equal(R.liveState(g('节点选择'), 'p_hk1', false, []), 'not_active', 'nodes imported is not a running group');
    store.setSelected('src_a', '节点选择', 'p_hk1');
    assert.equal(R.liveState(g('节点选择'), 'p_hk1', false, []), 'active_primary');
    assert.equal(R.liveState(g('节点选择'), 'p_jp1', false, []), 'not_active', 'the primary was changed elsewhere');

    assert.equal(R.liveState(g('自动选择'), 'p_jp1', false, []), 'on_demand');
    assert.equal(R.liveState(g('故障转移'), 'p_hk1', false, ['p_jp1', 'p_hk2']), 'not_active', 'failover off');
    assert.equal(R.liveState(g('故障转移'), 'p_hk1', true, ['p_jp1', 'p_hk2']), 'active_failover');
    assert.equal(R.liveState(g('故障转移'), 'p_hk1', true, ['p_hk2', 'p_jp1']), 'not_active', 'a different order is a different list');

    assert.equal(R.liveState(g('均衡'), 'p_hk1', false, []), 'needs_decision');
    store.setDecision('src_a', '均衡', 'skip');
    assert.equal(R.liveState(g('均衡'), 'p_hk1', false, []), 'skipped');
    store.setDecision('src_a', '均衡', 'as_select');
    assert.equal(R.effectiveMapping(g('均衡')), 'manual_select');
    store.setSelected('src_a', '均衡', 'p_us1');
    assert.equal(R.liveState(g('均衡'), 'p_us1', false, []), 'active_primary');

    assert.equal(R.liveState(g('链式'), 'p_hk1', true, []), 'unsupported');
    assert.equal(R.liveState(g('提供方'), 'p_hk1', true, []), 'unsupported');

    const many = { ...g('故障转移'), leafProfileIds: Array.from({ length: 12 }, (_v, i) => `n${i}`) };
    assert.equal(R.failoverCandidatesFor(many).length, FailoverMod.FAILOVER_MAX_CANDIDATES);
    assert.deepEqual(R.failoverCandidatesFor(g('故障转移')), ['p_jp1', 'p_hk2']);
  });

  it('replacing the failover list keeps the on/off switch and the order, and never exceeds the cap', () => {
    const storage = new MemoryStorage();
    const fs1 = new FailoverMod.NodeFailoverSettingsStore(storage);
    fs1.load();
    fs1.addCandidate('x1');
    fs1.setEnabled(true);
    const res = fs1.replaceCandidates(['p_jp1', 'p_hk2', 'p_jp1', '']);
    assert.equal(res.ok, true);
    assert.deepEqual(res.settings.candidateProfileIds, ['p_jp1', 'p_hk2']);
    assert.equal(res.settings.enabled, true, 'the switch is not changed by replacing the list');
    const off = new FailoverMod.NodeFailoverSettingsStore(new MemoryStorage());
    off.load();
    assert.equal(off.replaceCandidates(['a', 'b']).settings.enabled, false, 'replacing never turns failover on');
    const capped = off.replaceCandidates(Array.from({ length: 12 }, (_v, i) => `c${i}`));
    assert.equal(capped.settings.candidateProfileIds.length, FailoverMod.FAILOVER_MAX_CANDIDATES);
    const cleared = fs1.replaceCandidates([]);
    assert.deepEqual(cleared.settings.candidateProfileIds, []);
    assert.equal(cleared.settings.enabled, false, 'no backups left: off, as when the last one is removed');
  });

  it('lists the compatibility matrix per type and describes every state in three languages', () => {
    const R = RtMod.ClashGroupRuntime;
    const rows = R.compatMatrix();
    assert.deepEqual(
      rows.map((r) => r.topic),
      ['select', 'url-test', 'fallback', 'load-balance', 'relay', 'nested', 'providers', 'filter', 'rules']
    );
    assert.deepEqual(rows.map((r) => r.equivalence), [
      'equivalent', 'partial', 'partial', 'not_equivalent', 'not_equivalent', 'partial', 'not_equivalent', 'partial', 'partial'
    ]);
    const states = ['active_primary', 'active_failover', 'on_demand', 'needs_decision', 'skipped', 'not_active', 'unsupported'];
    const issues = ['DUPLICATE_NAME', 'NAME_COLLIDES_NODE', 'NAME_COLLIDES_BUILTIN', 'CYCLE', 'INVALID_REF', 'EMPTY', 'RELAY',
      'PROVIDER_NOT_LOADED', 'BAD_FILTER', 'NESTED_FLATTENED', 'HAS_DIRECT_OR_REJECT', 'AUTO_PROBE_IGNORED', 'TOO_MANY_MEMBERS',
      'UNKNOWN_TYPE'];
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const en = LocaleMod.LocaleManager.getBundle('en');
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      for (const row of rows) {
        const text = R.describeMatrixRow(row, b);
        assert.ok(text.length > 20 && !text.includes('{'), `${pref} ${row.topic}`);
      }
      for (const st of states) {
        const text = R.describeLiveState(st, '节点甲', b);
        assert.ok(text.length > 0 && !text.includes('{'), `${pref} ${st}`);
      }
      for (const code of issues) {
        const text = R.describeIssue(code, b);
        assert.ok(text.length > 0 && !text.includes('{'), `${pref} ${code}`);
      }
      for (const kind of ['select', 'url-test', 'fallback', 'load-balance', 'relay', 'unknown']) {
        assert.ok(R.describeKind(kind, b).length > 0);
      }
      for (const eq of ['equivalent', 'partial', 'not_equivalent']) {
        assert.ok(R.describeEquivalence(eq, b).length > 0);
      }
    }
    assert.notEqual(R.describeLiveState('not_active', 'x', zh), R.describeLiveState('not_active', 'x', en));
    const inactive = R.describeLiveState('not_active', 'x', zh);
    assert.match(inactive, /主节点.*备用列表.*未使用/, 'The group is not selected for primary or backups');
    assert.doesNotMatch(inactive, /路由策略.*未生效|只导入了节点/, 'Independent routing policy and import status are not inferred from the node list');
    assert.ok(R.describeLiveState('active_primary', '节点甲', zh).includes('节点甲'));
  });

  it('wiring: parser keeps its module list, Index saves on import and update, actions reuse items 7 and 8', () => {
    const asp = readEts('core/AirportSubscriptionParser.ets');
    const imports = asp.split('\n').filter((l) => /^import /.test(l) || /^} from /.test(l));
    assert.deepEqual(
      imports.map((l) => (l.match(/from '([^']+)'/) || [])[1]).filter((x) => x !== undefined),
      ['../common/Sanitizer', './ProfileConfigManager', './ProfileConfigManager'],
      'older suites load this parser with a fixed module list'
    );
    assert.ok(!/@kit|http\.|createHttp|fetch\(/.test(asp), 'no request API in the parser');
    const pip = readEts('core/ProfileImportParser.ets');
    assert.ok(pip.includes('clashGroupModel: structured.clashGroupModel'));

    const index = readEts('pages/Index.ets');
    assert.ok(index.includes('new ClashGroupStore(fileBackend)'));
    const commitSub = sliceBetween(index, 'private handleCommitSubscription(', '\n  private ');
    assert.ok(commitSub.includes('this.saveClashGroupsFromCandidates('));
    const confirmRefresh = sliceBetween(index, 'private async handleConfirmSubscriptionRefresh(', '\n  private ');
    assert.ok(confirmRefresh.includes('this.saveClashGroupsFromCandidates('));
    assert.ok(index.split('this.saveClashGroupsFromCandidates(').length - 1 >= 4, 'import, parsed import, refresh, unchanged refresh');
    const pick = sliceBetween(index, 'private async handleClashGroupPick(', '\n  private ');
    assert.ok(pick.includes('this.handleSelectProfile(') && pick.includes('.setSelected('));
    const smart = sliceBetween(index, 'private handleClashGroupSmartPick(', '\n  private ');
    assert.ok(smart.includes('this.handleStartSmartPick('));
    const fbk = sliceBetween(index, 'private handleClashGroupUseAsFailover(', '\n  private ');
    assert.ok(fbk.includes('.replaceCandidates(') && !fbk.includes('.setEnabled('), 'never switches failover on by itself');

    const view = readEts('ui/ProfilesTabView.ets');
    for (const needle of [
      'onClashGroupPick: (sourceId: string, groupName: string, profileId: string) => void = () => {};',
      'onClashGroupSmartPick: (sourceId: string, groupName: string) => void = () => {};',
      'onClashGroupUseAsFailover: (sourceId: string, groupName: string) => void = () => {};',
      'onClashGroupDecide: (sourceId: string, groupName: string, decision: string) => void = () => {};',
      'this.buildClashGroupsSection()'
    ]) {
      assert.ok(view.includes(needle), needle);
    }
    const section = sliceBetween(view, 'private buildClashGroupsSection()', '\n  @Builder');
    assert.ok((section.match(/\.accessibilityText\(/g) ?? []).length >= 4);
    assert.ok(section.includes('ThemeMetrics.TOUCH_MIN'));
  });
});
