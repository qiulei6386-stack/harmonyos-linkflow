// mini-box node selection before any port test, rules that shadow an assignment, and plain prompts
// (12-21 19:12 task list, items 1 and 2; Codex's cold-selection replay is the input).
// - The nodes the service assignments really need are read from the rules that win (one shared function,
//   ProfileConfigManager.miniBoxNeededNodes over SmartRoutingRules.compileServiceRulePlan): the planner's
//   exit-limit verdict and the selections' scope use it, so a tenth assignment whose rules are all shadowed
//   no longer turns a candidate-level refusal into "every candidate".
// - Global and group picks leave out the candidates that must exceed the limit before any port test and
//   before the group's tested share (40, or 12 power saving) is cut; ten or more needed nodes stop a pick
//   before anything is tested. Eight or fewer change nothing.
// - The pages say why in three languages (one candidate over the limit, every candidate over it, a missing
//   assigned node, no compatible node) and name no node, address, rule or ID.
// Synthetic nodes on documentation addresses; stubs for the store, the native core and the port tester.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
const NOW = 1_770_000_000_000;
const ENABLED = ['google_search', 'google_youtube', 'openai_chatgpt_web', 'openai_api_core'];

let tmpDir = '';
let PCM;
let SRR;
let MBRC;
let SNS;
let Coordinator;
let SMART_MAX_RUNNABLE_CHECKS;
let FNP;
let LocaleManager;
let BatchLatencyTestCoordinator;
let ProfileStore;
let ProfileSwitchCoordinator;
let SplitScopeFingerprint;
let ProbeModels;
let NodeFailoverPolicy;
let serviceIds;

function transpileClosure(entryRel, outRoot, done) {
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (done.has(rel)) continue;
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

const pad = (n) => String(n).padStart(2, '0');

// A synthetic Trojan node on a documentation address.
function node(rank) {
  return {
    profileId: `N${pad(rank)}`, label: 'synthetic', protocol: 'trojan', server: `198.51.100.${rank}`, serverPort: 443,
    credential: 'synthetic-only', tlsEnabled: true, serverName: `n${rank}.example.test`, cipherMethod: '', alterId: 0
  };
}

// Saved metadata: no latency history, a two-hour-old tunnel result, or a fresh one.
function meta(p, history, ms) {
  const base = {
    profileId: p.profileId, name: p.profileId, regionTag: 'XX', protocol: p.protocol, maskedServer: '198.51.x.x',
    serverPort: 443, tlsEnabled: true, hasReality: false, utlsFingerprint: '', flow: '', cipherMethod: '', alterId: 0,
    dedupHash: `h_${p.profileId}`, sourceId: 'sub_1', sourceKind: 'https_subscription', createdAtMs: 1000, updatedAtMs: 1000,
    lastUsedAtMs: 0, lastVerifiedLatencyMs: -1, lastVerifiedCheckedAtMs: 0, lastLatencyCheckedAtMs: 0,
    lastLatencyReachable: null, lastLatencySource: '', lastTcpLatencyMs: -1, lastTcpCheckedAtMs: 0, lastTcpReachable: null,
    lastTcpTimedOut: false
  };
  if (history === 'none') return base;
  const age = history === 'fresh' ? 2000 : 2 * 3600_000;
  return {
    ...base, lastVerifiedLatencyMs: ms, lastVerifiedCheckedAtMs: NOW - age, lastLatencyCheckedAtMs: NOW - age,
    lastLatencyReachable: true, lastLatencySource: 'tunnel_verified'
  };
}

// Rule-pack services with names no other service has (exact or suffix), no dependency, no address range.
function ownNameServices(groups) {
  const all = groups.groups.flatMap((g) => g.services);
  const norm = (x) => x.trim().toLowerCase().replace(/^\.+|\.+$/g, '');
  const names = (s) => [...s.domains, ...s.domainSuffixes].map(norm);
  const uses = new Map();
  for (const s of all) for (const n of new Set(names(s))) uses.set(n, 1 + (uses.get(n) ?? 0));
  return all.filter((s) => !ENABLED.includes(s.id) && (s.dependencyServiceIds ?? []).length === 0 && s.ipCidrs.length === 0 &&
    names(s).length > 0 && names(s).every((x) => uses.get(x) === 1) &&
    s.domains.every((x) => MBRC.miniName(x, false).length > 0) &&
    s.domainSuffixes.every((x) => MBRC.miniName(x, true).length > 0)).map((s) => s.id);
}

function assignmentOf(serviceId, profile, n) {
  return { serviceId, profileId: profile.profileId, profileName: 'synthetic', outboundTag: `proxy_node_${n}`, dnsServerTag: `dns_node_${n}` };
}

// A session: pairs [serviceId, node] in order; the session's other nodes are every node of the pairs plus
// `alsoInSession`. plan(candidate) is the real planner; scope() the shared pre-check over the same inputs.
function sessionOf(pairs, groups, alsoInSession = []) {
  const assignments = pairs.map(([s, p], i) => assignmentOf(s, p, i + 1));
  const sessionNodes = [];
  for (const p of [...pairs.map(([, q]) => q), ...alsoInSession]) {
    if (!sessionNodes.some((q) => q.profileId === p.profileId)) sessionNodes.push(p);
  }
  const selection = {
    routingPolicy: 'overseas_proxy', enabledServiceIds: ENABLED.slice(), userDirectDomains: [], userProxyDomains: [],
    userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '',
    serviceOutboundAssignments: assignments
  };
  const base = {
    selection, serviceGroups: groups, cnDomainsPath: '', cnIpPath: '',
    hasExtraNodes: sessionNodes.length > 0,
    extraNodes: sessionNodes.map((p, i) => ({ profileId: p.profileId, outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`, profile: p })),
    usesClashGroups: false,
    dns: { bootstrapServerIp: '192.0.2.53', remoteDnsServer: '192.0.2.54', remoteDnsType: 'tls', bypassPrivateCidrs: true },
    tun: { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.example.browser'] }
  };
  return {
    selection, assignments,
    ids: [...new Set(pairs.map(([, p]) => p.profileId))],
    plan: (profile) => PCM.planMiniBoxRun({ ...base, profile }),
    scope: () => PCM.miniBoxCandidateScope(selection, groups)
  };
}

// The per-candidate check as Index.miniCandidateError makes it.
function indexCheck(session, lookup, checks) {
  return (id, verdict) => {
    checks.push(id);
    const plan = session.plan(lookup.get(id));
    if (plan.configJson.length > 0) return '';
    const refusal = PCM.describeMiniBoxRun(plan, 'en');
    if (verdict !== undefined && plan.exitLimitNodes !== undefined) verdict.onlyAmong = plan.exitLimitNodes.slice();
    if (verdict !== undefined && !PCM.miniBoxRefusesOnlyTheNode(plan)) verdict.planRefused = true;
    return refusal;
  };
}

const sorted = (list) => [...list].sort();
const range = (from, count) => Array.from({ length: count }, (_v, i) => node(from + i));

describe('mini-box selection before port tests and plain prompts', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-cold-'));
    const done = new Set();
    for (const e of ['core/ProfileConfigManager.ets', 'common/ProbeModels.ets', 'core/SmartNodeSelector.ets',
      'core/FastestNodePicker.ets', 'core/LocaleManager.ets', 'core/BatchLatencyTestCoordinator.ets', 'core/ProfileStore.ets',
      'core/ProfileSwitchCoordinator.ets', 'common/SplitScopeFingerprint.ets', 'core/NodeFailoverPolicy.ets']) {
      transpileClosure(e, tmpDir, done);
    }
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
    PCM = (await load('core/ProfileConfigManager.mjs')).ProfileConfigManager;
    SRR = (await load('core/SmartRoutingRules.mjs')).SmartRoutingRules;
    MBRC = (await load('core/MiniBoxRoutingCompiler.mjs')).MiniBoxRoutingCompiler;
    const selector = await load('core/SmartNodeSelector.mjs');
    SNS = selector.SmartNodeSelector;
    Coordinator = selector.SmartNodeSelectionCoordinator;
    SMART_MAX_RUNNABLE_CHECKS = selector.SMART_MAX_RUNNABLE_CHECKS;
    FNP = (await load('core/FastestNodePicker.mjs')).FastestNodePicker;
    LocaleManager = (await load('core/LocaleManager.mjs')).LocaleManager;
    BatchLatencyTestCoordinator = (await load('core/BatchLatencyTestCoordinator.mjs')).BatchLatencyTestCoordinator;
    ProfileStore = (await load('core/ProfileStore.mjs')).ProfileStore;
    ProfileSwitchCoordinator = (await load('core/ProfileSwitchCoordinator.mjs')).ProfileSwitchCoordinator;
    SplitScopeFingerprint = (await load('common/SplitScopeFingerprint.mjs')).SplitScopeFingerprint;
    ProbeModels = await load('common/ProbeModels.mjs');
    NodeFailoverPolicy = (await load('core/NodeFailoverPolicy.mjs')).NodeFailoverPolicy;
    serviceIds = ownNameServices(SRR.createBuiltinServiceGroups());
    assert.ok(serviceIds.length >= 10, `only ${serviceIds.length} rule-pack services have names of their own`);
  });

  after(() => {
    if (tmpDir) fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('reads the needed nodes from the rules that win, never from the raw assignments', () => {
    // Codex's shadow case: ten services by ID, the tenth copies all of the first's names, so the first wins
    // every one of them and the tenth node is needed for nothing.
    const groups = SRR.createBuiltinServiceGroups();
    const all = groups.groups.flatMap((g) => g.services);
    const ids = serviceIds.slice(0, 10).sort();
    const first = all.find((s) => s.id === ids[0]);
    const tenth = all.find((s) => s.id === ids[9]);
    const ownDomains = tenth.domains.slice();
    const ownSuffixes = tenth.domainSuffixes.slice();
    tenth.domains = first.domains.slice();
    tenth.domainSuffixes = first.domainSuffixes.slice();
    const nodes = range(1, 10);
    const nine = nodes.slice(0, 9).map((p) => p.profileId);
    const shadowed = sessionOf(ids.map((s, i) => [s, nodes[i]]), groups);
    const scope = shadowed.scope();
    assert.deepEqual(sorted(scope.needed), nine);
    assert.deepEqual(sorted(scope.onlyAmong), nine, 'one too many: only a needed node keeps within the limit');
    assert.equal(scope.refusedForEvery, false, 'a fully shadowed tenth assignment is not a tenth node');
    for (const [role, candidate] of [['outside', node(11)], ['shadowed', nodes[9]]]) {
      const plan = shadowed.plan(candidate);
      assert.deepEqual(plan.refusals, ['exit_limit'], role);
      assert.deepEqual(sorted(plan.exitLimitNodes), nine, role);
      assert.equal(PCM.miniBoxRefusesOnlyTheNode(plan), true, `${role}: another candidate may pass`);
    }
    const winner = shadowed.plan(nodes[0]);
    assert.deepEqual(winner.refusals, []);
    assert.equal(JSON.parse(winner.configJson).outbounds.length, 8);

    // Partly shadowed: the tenth keeps names of its own, so its node is needed: ten, no candidate fits.
    tenth.domains = [...first.domains, ...ownDomains];
    tenth.domainSuffixes = [...first.domainSuffixes, ...ownSuffixes];
    const partly = sessionOf(ids.map((s, i) => [s, nodes[i]]), groups);
    assert.equal(partly.scope().refusedForEvery, true);
    for (const candidate of [node(11), nodes[9], nodes[0]]) {
      assert.deepEqual(partly.plan(candidate).refusals, ['too_many_exits'], candidate.profileId);
    }

    // One node serving two services counts once; a later assignment of a service already assigned is not used.
    const fresh = SRR.createBuiltinServiceGroups();
    const twoOnOne = sessionOf(serviceIds.slice(0, 10).map((s, i) => [s, nodes[Math.min(i, 8)]]), fresh);
    assert.deepEqual(sorted(twoOnOne.scope().needed), nine);
    assert.deepEqual(twoOnOne.plan(nodes[8]).refusals, []);
    const late = node(50);
    const lateDuplicate = sessionOf([...serviceIds.slice(0, 9).map((s, i) => [s, nodes[i]]), [serviceIds[0], late]], fresh);
    assert.deepEqual(sorted(lateDuplicate.scope().needed), nine);
    assert.deepEqual(lateDuplicate.plan(late).refusals, ['exit_limit'], 'the late node carries no service: one too many');
  });

  it('excludes nothing it cannot be sure of', () => {
    const groups = SRR.createBuiltinServiceGroups();
    const nodes = range(1, 9);
    const pairs = serviceIds.slice(0, 9).map((s, i) => [s, nodes[i]]);
    const unknown = [
      ['global proxy', { ...sessionOf(pairs, groups).selection, routingPolicy: 'global_proxy' }, groups],
      ['no service table', sessionOf(pairs, groups).selection, undefined],
      ['an assignment without a node', { ...sessionOf(pairs, groups).selection,
        serviceOutboundAssignments: [{ ...assignmentOf(serviceIds[0], nodes[0], 1), profileId: '  ' }] }, groups],
      ['a service the rule pack lacks', { ...sessionOf(pairs, groups).selection,
        serviceOutboundAssignments: [assignmentOf('no_such_service', nodes[0], 1)] }, groups]
    ];
    for (const [label, selection, serviceGroups] of unknown) {
      const scope = PCM.miniBoxCandidateScope(selection, serviceGroups);
      assert.equal(scope.known, false, label);
      assert.equal(PCM.miniBoxScopeAdmits(scope, 'N77'), true, label);
      const gate = SNS.miniBoxGate(() => '', scope, 'en');
      assert.equal(gate.admits, undefined, label);
      assert.equal(gate.planRefusal, undefined, label);
    }
    // Eight needed nodes: every candidate keeps within the limit, as before.
    const eight = sessionOf(serviceIds.slice(0, 8).map((s, i) => [s, nodes[i]]), groups).scope();
    assert.equal(eight.known, true);
    assert.equal(eight.onlyAmong, null);
    assert.equal(PCM.miniBoxScopeAdmits(eight, 'N77'), true);
    // The old entry still works: a gate without a scope has neither.
    assert.equal(SNS.miniBoxGate(() => '').admits, undefined);
  });

  it('never leaves out a candidate the final check would accept', () => {
    const variants = ['plain', 'shadow-last', 'two-on-one', 'late-duplicate'];
    const sizes = [1, 7, 8, 9, 10, ...(serviceIds.length >= 11 ? [11] : [])];
    for (const n of sizes) {
      for (const variant of variants) {
        const groups = SRR.createBuiltinServiceGroups();
        const ids = serviceIds.slice(0, n).sort();
        if (variant === 'shadow-last' && n >= 2) {
          const all = groups.groups.flatMap((g) => g.services);
          const last = all.find((s) => s.id === ids[n - 1]);
          const firstService = all.find((s) => s.id === ids[0]);
          last.domains = firstService.domains.slice();
          last.domainSuffixes = firstService.domainSuffixes.slice();
        }
        const nodes = range(1, n);
        let pairs = ids.map((s, i) => [s, nodes[i]]);
        let also = [];
        if (variant === 'two-on-one' && n >= 2) pairs = ids.map((s, i) => [s, nodes[Math.min(i, n - 2)]]);
        if (variant === 'late-duplicate') {
          pairs = [...pairs, [ids[0], node(60)]];
          also = [node(60)];
        }
        const session = sessionOf(pairs, groups, also);
        const scope = session.scope();
        const candidates = [...nodes, node(60), node(61), node(62)];
        for (const c of candidates) {
          const plan = session.plan(c);
          const admitted = PCM.miniBoxScopeAdmits(scope, c.profileId);
          const label = `${n} ${variant} ${c.profileId}`;
          if (plan.configJson.length > 0) assert.ok(admitted, `${label}: a runnable candidate was left out`);
          if (!admitted) assert.equal(plan.configJson, '', `${label}: left out yet runnable`);
          if (scope.refusedForEvery) assert.equal(PCM.miniBoxRefusesOnlyTheNode(plan), false, label);
        }
      }
    }
  });

  it('global pick: no port test for a candidate that must exceed the limit, with or without history', async () => {
    const groups = SRR.createBuiltinServiceGroups();
    for (const history of ['none', 'stale', 'fresh']) {
      for (const [size, rank, n] of [[30, 15, 9], [100, 41, 9], [100, 41, 10], [100, 41, 8]]) {
        const label = `${history} ${size}/${rank}/${n}`;
        const profiles = range(1, size);
        const lookup = new Map(profiles.map((p) => [p.profileId, p]));
        const assigned = profiles.slice(rank - 1, rank - 1 + n);
        const session = sessionOf(serviceIds.slice(0, n).map((s, i) => [s, assigned[i]]), groups);
        const checks = [];
        const probed = [];
        const gate = SNS.miniBoxGate(indexCheck(session, lookup, checks), session.scope(), 'en');
        const res = await new Coordinator(undefined, () => NOW, 0).runSmartSelection({
          candidates: profiles.map((p, i) => meta(p, history, 20 + i)), currentSelectedId: profiles.at(-1).profileId,
          pinnedCurrentNode: false, dedicatedBindingProfileIds: session.ids, isPhysicalOnline: true,
          probeIfNoFreshRecord: true, preferVerifiedOnPick: true, gate
        }, async (pid) => {
          probed.push(pid);
          return { reachable: true, latencyMs: 30 + Number(pid.slice(1)) };
        });
        const eligible = (id) => n <= 8 || (n === 9 && session.ids.includes(id));
        assert.deepEqual(probed.filter((id) => !eligible(id)), [], `${label}: tested a node that must exceed the limit`);
        assert.ok(checks.length <= SMART_MAX_RUNNABLE_CHECKS, label);
        if (n === 10) {
          assert.equal(res.blockedReasonCode, 'PLAN_REFUSED', label);
          assert.deepEqual(probed, [], label);
          assert.deepEqual(checks, [], `${label}: nothing read either`);
          assert.match(res.refusalReason, /assign fewer different nodes to services/, label);
          continue;
        }
        assert.equal(res.recommendedProfileId, n <= 8 ? 'N01' : session.ids[0], label);
        if (history === 'fresh') assert.deepEqual(probed, [], `${label}: fresh results need no port test`);
        if (history !== 'fresh' && n === 9) assert.deepEqual(sorted(probed), sorted(session.ids), label);
        if (n === 9) assert.deepEqual(checks, [session.ids[0]], `${label}: the first check is already an assigned node`);
      }
    }
  });

  it('group pick: the plan leaves out what must exceed the limit before it cuts the share', () => {
    const groups = SRR.createBuiltinServiceGroups();
    for (const lowPower of [false, true]) {
      for (const [size, rank, n] of [[30, 15, 9], [100, 41, 9], [100, 41, 10], [100, 41, 8]]) {
        const label = `${lowPower ? 'power saving' : 'normal'} ${size}/${rank}/${n}`;
        const profiles = range(1, size);
        const ids = profiles.map((p) => p.profileId);
        const current = ids.at(-1);
        const session = sessionOf(serviceIds.slice(0, n).map((s, i) => [s, profiles[rank - 1 + i]]), groups);
        const gate = SNS.miniBoxGate(() => '', session.scope(), 'en');
        if (n === 10) {
          assert.match(gate.planRefusal, /assign fewer different nodes to services/, label);
          continue;
        }
        const planned = FNP.planCandidates(ids, current, (id) => SNS.gateAdmits(gate, id), () => false, () => false, lowPower).ids;
        const eligible = (id) => n <= 8 || session.ids.includes(id);
        // Reference only (not app code): the eligible nodes planned the old way.
        const oracle = FNP.planCandidates(ids.filter(eligible), current, () => true, () => false, () => false, lowPower).ids;
        assert.deepEqual(planned, oracle, label);
        assert.equal(planned.length, n === 9 ? 9 : (lowPower ? 12 : 40), label);
      }
    }
  });

  it('says why in plain words, three languages, naming nothing private', () => {
    const phrases = {
      exit_limit: { 'zh-Hans': '请改用已指定给服务的节点', 'zh-Hant': '請改用已指定給服務的節點', en: 'Use a node already assigned to a service' },
      too_many_exits: { 'zh-Hans': '请减少为不同服务指定的节点', 'zh-Hant': '請減少為不同服務指定的節點', en: 'Assign fewer different nodes to services' },
      assigned_missing: { 'zh-Hans': '重新选择节点', 'zh-Hant': '重新選擇節點', en: 'Choose another node for that service' },
      node: { 'zh-Hans': 'Shadowsocks、VMess、Hysteria2、TUIC 或 AnyTLS', 'zh-Hant': 'Shadowsocks、VMess、Hysteria2、TUIC 或 AnyTLS', en: 'Shadowsocks, VMess, Hysteria2, TUIC or AnyTLS' }
    };
    const banned = [/N\d\d/, /198\.51\.100\./, /example\.test/, /synthetic/, /proxy_node_/, /:\s*any\b/, /\bas\s+any\b/,
      /:\s*unknown\b/, /\bas\s+unknown\b/];
    for (const [kind, byLocale] of Object.entries(phrases)) {
      for (const [locale, phrase] of Object.entries(byLocale)) {
        const text = PCM.describeMiniBoxNoRunnable(3, 2, locale, kind);
        assert.ok(text.includes(phrase), `${kind} ${locale}: ${text}`);
        for (const pattern of banned) assert.doesNotMatch(text, pattern, `${kind} ${locale}`);
      }
    }
    // The single-candidate refusals say the same in their own words.
    const refusalPhrases = {
      exit_limit: { 'zh-Hans': '请改用已指定给服务的节点', en: 'use a node already assigned to a service' },
      too_many_exits: { 'zh-Hans': '请减少为不同服务指定的节点', en: 'assign fewer different nodes to services' },
      assigned_missing: { 'zh-Hans': '重新选择节点', en: 'Choose another node for that service' }
    };
    for (const [kind, byLocale] of Object.entries(refusalPhrases)) {
      for (const [locale, phrase] of Object.entries(byLocale)) {
        const text = PCM.describeMiniBoxRun({ configJson: '', refusals: [kind], rejectedPatterns: [] }, locale);
        assert.ok(text.includes(phrase), `${kind} ${locale}: ${text}`);
        assert.match(text, /mini-box/, `${kind} ${locale}`);
        for (const pattern of banned) assert.doesNotMatch(text, pattern, `${kind} ${locale}`);
      }
    }
    // The ArkTS files this round changed keep clear of what the repository's static checks reject.
    for (const rel of ['core/ProfileConfigManager.ets', 'core/SmartNodeSelector.ets', 'core/FastestNodePicker.ets',
      'core/SmartRoutingRules.ets', 'core/ConnectionController.ets', 'pages/Index.ets']) {
      const src = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
      for (const pattern of [/:\s*any\b/, /\bas\s+any\b/, /:\s*unknown\b/, /\bas\s+unknown\b/, /\bfor\s*\([^)]*\bin\b/]) {
        assert.doesNotMatch(src, pattern, rel);
      }
    }
  });

  // From the real Index handlers to the port tester: the gate, its scope, the planner and the probe callback
  // are the production ones; only the store, the native core check, the port tester and the page are stubs.
  describe('from the real entries to the port tester', () => {
    let Fixture;
    let Controller;
    const nativeChecks = [];
    const native = {
      probeCoreLibrary: () => ({ version: '[mini-box/1]' }),
      checkConfig: (json) => {
        nativeChecks.push(JSON.parse(json).server);
        return { valid: true, errors: [] };
      }
    };
    const probedServers = [];
    const latency = {
      probeTcpEndpoint: async (server) => {
        probedServers.push(server);
        return { ok: true, latencyMs: 30 + Number(server.split('.').at(-1)), detail: '' };
      }
    };
    const rankOf = (server) => `N${pad(Number(server.split('.').at(-1)))}`;

    before(() => {
      const controllerSource = stripTypeScriptTypes(fs.readFileSync(path.join(ETS_ROOT, 'core', 'ConnectionController.ets'), 'utf8'),
        { mode: 'strip' }).replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+/gm, '');
      Controller = vm.runInNewContext(`${controllerSource}\nConnectionController`, {
        ProfileConfigManager: PCM, SplitScopeFingerprint, SplitTunnelMode: ProbeModels.SplitTunnelMode, SmartRoutingRules: SRR,
        ConnectionState: ProbeModels.ConnectionState
      });
      const page = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
      const slice = (from, to) => {
        const a = page.indexOf(from);
        const b = page.indexOf(to, a + 1);
        assert.ok(a >= 0 && b > a, from);
        return page.slice(a, b);
      };
      const source = slice('  private resolveExtraOutboundsForSplit(', '  private hasActiveClashRoutingGroup(') +
        slice('  private async handleStartSmartPick(', '  private async handleStartBatchLatencyTest(') +
        slice('  private async handleSmartPickFastestNode(', '  private cancelActiveFailoverSwitch(') +
        slice('  private async switchProfileWithRollback(', '  private isFailoverCandidateAvailable(') +
        slice('  private isFailoverCandidateAvailable(', '  private profileNameOf(');
      Fixture = vm.runInNewContext(stripTypeScriptTypes(`class Fixture {\n${source}\n}\nFixture`, { mode: 'transform' }), {
        ProfileConfigManager: PCM, NativeCoreAdapter: native, ConnectionState: ProbeModels.ConnectionState, SmartNodeSelector: SNS,
        SMART_MAX_RUNNABLE_CHECKS, FastestNodePicker: FNP, LocaleManager, ProfileLatencyService: latency, ProfileStore,
        ProfileSwitchCoordinator, SplitScopeFingerprint, SplitTunnelMode: ProbeModels.SplitTunnelMode
      });
    });

    // A page with `size` saved nodes (no latency history), the services of `n` bindings assigned to the nodes
    // ranked from `rank`, the last node selected.
    function page({ size, rank, n, locale = 'zh-Hans', lowPower = false, pinned = false, online = true, connected = false, mini = true }) {
      const groups = SRR.createBuiltinServiceGroups();
      const profiles = range(1, size);
      const byId = new Map(profiles.map((p) => [p.profileId, p]));
      const metas = profiles.map((p) => meta(p, 'none', 0));
      const metaById = new Map(metas.map((m) => [m.profileId, m]));
      const assigned = profiles.slice(rank - 1, rank - 1 + n);
      const bindings = assigned.map((p, i) => ({
        profileId: p.profileId, serviceId: serviceIds[i], profileName: 'synthetic',
        outboundTag: SRR.buildOutboundTagForProfile(p.profileId), dnsServerTag: SRR.buildDnsTagForProfile(p.profileId)
      }));
      const split = {
        mode: ProbeModels.SplitTunnelMode.ALLOW_LIST, trustedApplications: ['com.example.browser'], blockedApplications: [],
        routingPolicy: 'overseas_proxy', enabledServiceIds: ENABLED.slice(), userDirectDomains: [], userProxyDomains: [],
        userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, valid: true,
        requiresScopeConfirmation: false, scopeExpansionConfirmed: true, serviceNodeBindings: bindings,
        rawServiceNodeBindingKeys: bindings.map((b) => `${b.serviceId}=${b.profileId}`),
        candidateScopeFingerprint: 'scope-1', confirmedScopeFingerprint: 'scope-1', summaryText: ''
      };
      const state = connected ? ProbeModels.ConnectionState.CONNECTED : ProbeModels.ConnectionState.DISCONNECTED;
      let selected = profiles.at(-1).profileId;
      const selections = [];
      let stops = 0;
      const store = {
        listProfiles: () => metas.slice(),
        getSelectedProfileId: () => selected,
        selectProfile: (id) => { selected = id; selections.push(id); return true; },
        resolveProfileForConnect: (id) => (byId.has(id)
          ? { ok: true, profile: byId.get(id), meta: metaById.get(id), errorCode: '', errorMessage: '' }
          : { ok: false, profile: null, meta: null, errorCode: 'ERR_PROFILE_NOT_FOUND', errorMessage: 'synthetic' }),
        resolveSelectedProfileForConnect: () => store.resolveProfileForConnect(selected),
        recordTcpLatencyCheckResult: () => {},
        getProfileMeta: (id) => metaById.get(id) ?? null,
        resolveExtraProfilesForRouting: ProfileStore.prototype.resolveExtraProfilesForRouting
      };
      const controller = Object.assign(Object.create(Controller.prototype), {
        sessionRuleSource: null,
        rulePackManager: {
          getStatus: () => ({ activeDirPath: '' }), getActiveSlotGeneration: () => 7, getServiceGroups: () => groups,
          getActiveCnDomainsPath: () => '', getActiveCnIpPath: () => ''
        },
        getVerifyEpoch: () => 1, isPhysicalNetworkAvailable: () => online, getStateSnapshot: () => ({ state }),
        bumpConfigRevision() {}, stopSession: async () => { stops += 1; }
      });
      const bundle = new Proxy({}, { get: (_t, k) => (typeof k === 'string' ? `«${k}»` : undefined) });
      const u = Object.assign(new Fixture(), {
        controller, profileStore: store, splitStore: { resolveEffectiveSplitConfig: () => split },
        probeService: { getSelfBundleName: () => 'self' },
        settingsSnap: { useMiniBox: mini, lowPowerModeEnabled: lowPower, mtu: 1400, ipv6DualStackEnabled: false },
        failoverSettings: { pinned }, connState: state, isPhysicalOnline: online,
        isDeletingBusy: false, batchLatencyRunning: false, smartPickRunning: false, checkingLatencyProfileId: '',
        isSwitchingProfile: false, isBusy: false, isStoppingBusy: false, activeSmartPickUiToken: 0,
        activeBatchLatencyUiToken: 0, activeSmartPickToken: 0, activeSwitchExec: null,
        lastFailoverBlueprint: connected ? { splitResolution: split, mtu: 1400, acceptIpv6: false, dnsPolicy: PCM.createDefaultDnsPolicy() } : null,
        smartPickProgressText: '', batchLatencyProgressText: '', profileBannerText: '', profileBannerIsError: false,
        smartNodeCoordinator: new Coordinator(undefined, () => NOW, 0),
        batchLatencyCoordinator: new BatchLatencyTestCoordinator(3, () => NOW),
        nodeFailoverPolicy: { onManualSelect() {} },
        getLocalizedBundle: () => bundle, getResolvedLocale: () => locale, collectDedicatedBindingProfileIds: () => [],
        hasActiveClashRoutingGroup: () => false, getActiveClashRoutingGroupName: () => '',
        refreshProfilesView() {}, refreshNodeFailoverLists() {}, updateQuickSurfaceStatusText() {}, syncRuntimeAndRefreshUi() {},
        refreshNodeFailoverView() {}, isConnectionStateBusyForProfileMutation: () => connected, realSamplesFor: () => [],
        profileNameOf: (id) => id, cancelActiveSmartNodeSelection() {}
      });
      probedServers.length = 0;
      nativeChecks.length = 0;
      return {
        u, assigned: assigned.map((p) => p.profileId), selections, ids: profiles.map((p) => p.profileId),
        probed: () => probedServers.map(rankOf), stops: () => stops
      };
    }

    const privateBits = [/N\d\d/, /198\.51\.100\./, /example\.test/, /synthetic/, /proxy_node_/];

    it('global pick: only the assigned nodes are port-tested and the first of them is chosen', async () => {
      for (const [size, rank] of [[30, 15], [100, 41]]) {
        const p = page({ size, rank, n: 9 });
        await p.u.handleSmartPickFastestNode();
        assert.deepEqual(sorted(p.probed()), sorted(p.assigned), `${size}/${rank}: port tests`);
        assert.deepEqual(p.selections, [p.assigned[0]], `${size}/${rank}: selection`);
        assert.deepEqual(nativeChecks, [`198.51.100.${rank}`], `${size}/${rank}: one detailed check`);
        assert.equal(p.u.profileBannerIsError, false, p.u.profileBannerText);
      }
    });

    it('global pick: ten needed nodes, pinned or offline test nothing; a refusal leaves the running tunnel alone', async () => {
      for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
        const p = page({ size: 100, rank: 41, n: 10, locale });
        await p.u.handleSmartPickFastestNode();
        assert.deepEqual(p.probed(), [], locale);
        assert.deepEqual(p.selections, [], locale);
        assert.equal(p.u.profileBannerIsError, true, locale);
        const want = { 'zh-Hans': '请减少为不同服务指定的节点', 'zh-Hant': '請減少為不同服務指定的節點', en: 'assign fewer different nodes to services' };
        assert.ok(p.u.profileBannerText.includes(want[locale]), `${locale}: ${p.u.profileBannerText}`);
        for (const pattern of privateBits) assert.doesNotMatch(p.u.profileBannerText, pattern, locale);
      }
      const running = page({ size: 100, rank: 41, n: 10, connected: true });
      await running.u.handleSmartPickFastestNode();
      assert.deepEqual(running.probed(), []);
      assert.equal(running.stops(), 0, 'the working tunnel is not stopped');
      assert.deepEqual(running.selections, []);
      const pinned = page({ size: 100, rank: 41, n: 9, pinned: true });
      await pinned.u.handleSmartPickFastestNode();
      assert.deepEqual(pinned.probed(), []);
      assert.equal(pinned.u.profileBannerText, '«smartPickBlockedByPin»');
      const offline = page({ size: 100, rank: 41, n: 9, online: false });
      await offline.u.handleSmartPickFastestNode();
      assert.deepEqual(offline.probed(), [], 'offline: no port test');
      assert.deepEqual(offline.selections, []);
    });

    it('group pick: the share is planned from the assigned nodes, in normal and power-saving mode', async () => {
      for (const lowPower of [false, true]) {
        const p = page({ size: 100, rank: 41, n: 9, lowPower });
        await p.u.handleStartSmartPick(p.ids, 'synthetic group');
        assert.deepEqual(sorted(p.probed()), sorted(p.assigned), `${lowPower}: port tests`);
        assert.deepEqual(p.selections, [p.assigned[0]], `${lowPower}: selection`);
        assert.equal(p.u.profileBannerIsError, false, p.u.profileBannerText);
      }
      // A group without any assigned node: nothing is tested, and the page says to use an assigned node.
      for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
        const p = page({ size: 100, rank: 41, n: 9, locale });
        await p.u.handleStartSmartPick(p.ids.slice(0, 30), 'synthetic group');
        assert.deepEqual(p.probed(), [], locale);
        assert.equal(p.u.profileBannerIsError, true, locale);
        const want = { 'zh-Hans': '请改用已指定给服务的节点', 'zh-Hant': '請改用已指定給服務的節點', en: 'Use a node already assigned to a service' };
        assert.ok(p.u.profileBannerText.includes(want[locale]), `${locale}: ${p.u.profileBannerText}`);
        for (const pattern of privateBits) assert.doesNotMatch(p.u.profileBannerText, pattern, locale);
      }
      // Ten needed nodes: the group is not tested at all.
      const ten = page({ size: 100, rank: 41, n: 10, lowPower: true });
      await ten.u.handleStartSmartPick(ten.ids, 'synthetic group');
      assert.deepEqual(ten.probed(), []);
      assert.equal(ten.u.profileBannerIsError, true);
      assert.ok(ten.u.profileBannerText.includes('请减少为不同服务指定的节点'), ten.u.profileBannerText);
    });

    // 19:50 round: the failover backups get the same pre-check (Index.isFailoverCandidateAvailable, fed to the real
    // NodeFailoverPolicy), against the running session's verified blueprint.
    it('failover: a backup that must exceed the limit is never tried, spending no switch, cooldown or tunnel', () => {
      const at = 1_800_000_000_000;
      const failed = (active) => ({
        activeProfileId: active, connectionState: 'FAILED', errorCode: 'ERR_RECOVERY_TERMINAL_L4', physicalOnline: true,
        endToEndStatus: 'UNTESTED', endToEndCheckedAtMs: 0
      });
      const decideWith = (p, candidates, pinned = false) => {
        const policy = new NodeFailoverPolicy((id) => p.u.isFailoverCandidateAvailable(id));
        policy.updateSettings({ enabled: true, candidateProfileIds: candidates, pinned });
        policy.onUserStarted(at);
        const decision = policy.evaluate(failed(p.assigned[0]), at + 1000);
        return { decision, status: policy.getStatus(at + 1000) };
      };
      // Nine assigned nodes N41..N49, the session runs on N41: backup N05 is outside them, N42 one of them.
      const p = page({ size: 100, rank: 41, n: 9, connected: true });
      const both = decideWith(p, ['N05', 'N42']);
      assert.equal(both.decision.action, 'switch');
      assert.equal(both.decision.targetProfileId, 'N42', 'the backup that must exceed the limit is skipped');
      const outsideOnly = decideWith(p, ['N05']);
      assert.equal(outsideOnly.decision.action, 'none');
      assert.equal(outsideOnly.decision.reasonCode, 'NO_CANDIDATE');
      assert.equal(outsideOnly.status.nextEligibleAtMs, 0, 'no cooldown spent');
      assert.equal(p.stops(), 0, 'the running tunnel is not touched');
      assert.deepEqual(p.probed(), [], 'nothing is tested for it');
      // Ten needed nodes: every backup would be refused, so none is tried.
      const ten = page({ size: 100, rank: 41, n: 10, connected: true });
      assert.equal(decideWith(ten, ['N05', 'N42']).decision.reasonCode, 'NO_CANDIDATE');
      // Not known (no verified running blueprint): nothing is left out. sing-box: as before. A pin answers first.
      p.u.lastFailoverBlueprint = null;
      assert.equal(decideWith(p, ['N05']).decision.targetProfileId, 'N05');
      const sing = page({ size: 100, rank: 41, n: 9, connected: true, mini: false });
      assert.equal(decideWith(sing, ['N05']).decision.targetProfileId, 'N05');
      assert.equal(decideWith(page({ size: 100, rank: 41, n: 9, connected: true }), ['N42'], true).decision.reasonCode, 'PINNED');
    });

    it('a missing assigned node is named by kind, never by its name or the store message', () => {
      const p = page({ size: 30, rank: 15, n: 9, locale: 'en' });
      const store = p.u.profileStore;
      const original = store.resolveProfileForConnect;
      store.resolveProfileForConnect = (id) => (id === p.assigned[3]
        ? { ok: false, profile: null, meta: { name: 'Synthetic Node Name' }, errorCode: 'ERR_PROFILE_NOT_FOUND', errorMessage: 'store detail' }
        : original(id));
      const reason = p.u.miniPickError(p.assigned[0]);
      assert.match(reason, /Choose another node for that service/);
      for (const pattern of [...privateBits, /Synthetic Node Name/, /store detail/]) assert.doesNotMatch(reason, pattern);
    });
  });
});
