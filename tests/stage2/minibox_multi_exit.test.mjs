// mini-box with several exits (item 3 of the 12-21 16:25 task list). In one connection a service may leave
// through another node while the rest uses the primary node and domestic sites stay direct. The planner
// (ProfileConfigManager.planMiniBoxRun) takes the session's other nodes as the connect path gives them to
// sing-box, checks each like the primary node, and writes the exits the compiled rules really use; Go
// parseMini reads the same keys. Nothing moves to another node, goes direct, widens the scope or switches core:
// a node mini-box cannot run, an assignment to a node the session lacks, Clash groups and global proxy with
// other nodes are refused with reasons. Synthetic values only.
//
// 12-21 17:45 round: the profile IDs here hold underscores, which a TLS server name may not; the synthetic
// server names are now built from the ID's letters and digits only, and a name with an underscore is kept as
// a negative case. Go parseMini takes at most 8 other exits (maxMiniExits): one exit too many is the
// candidate's refusal alone when an assigned node as the primary would need one fewer (exit_limit, a node
// selection goes on within its budget); more is every candidate's (too_many_exits, the selection stops).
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
const GO_ENGINE = path.join(REPO_ROOT, 'core', 'linkflow-singbox', 'pkg', 'engine');

let tmpDir = '';
let PCM;
let SRR;
let MBRC;
let SNS;
let SMART_MAX_RUNNABLE_CHECKS;
let MINI_MAX_EXITS;
let Coordinator;
let FNP;
let ProbeModels;
let services;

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

function blockAfter(src, needle) {
  const at = src.indexOf(needle);
  assert.ok(at >= 0, `missing: ${needle}`);
  const open = src.indexOf('{', at);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{') depth += 1;
    else if (src[i] === '}') {
      depth -= 1;
      if (depth === 0) return src.slice(open, i + 1);
    }
  }
  assert.fail(`unbalanced block after: ${needle}`);
}

function goJsonTags(structName) {
  const src = fs.readFileSync(path.join(GO_ENGINE, 'mini_select.go'), 'utf8');
  const body = new RegExp(`type ${structName} struct \\{([\\s\\S]*?)\\n\\}`).exec(src);
  assert.ok(body, structName);
  // An embedded struct (a line holding only a type name) lends its fields to the document.
  const embedded = [...body[1].matchAll(/^\t([A-Za-z]\w*)$/gm)].flatMap((m) => goJsonTags(m[1]));
  return [...[...body[1].matchAll(/json:"([a-z_]+)"/g)].map((m) => m[1]), ...embedded];
}

const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');
const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };
const ENABLED = ['google_search', 'google_youtube', 'openai_chatgpt_web', 'openai_api_core'];

// A synthetic Trojan node. Its TLS server name uses the ID's letters and digits only: IDs may hold
// underscores, host names may not (ProfileConfigManager.isDomain).
function trojan(id, server) {
  return {
    profileId: id, label: 'synthetic', protocol: 'trojan', server, serverPort: 443,
    credential: `synthetic-${id}`, tlsEnabled: true,
    serverName: `${id.replace(/[^A-Za-z0-9]/g, '').toLowerCase()}.example.test`,
    cipherMethod: '', alterId: 0
  };
}

function vless(id) {
  return {
    profileId: id, label: 'synthetic', protocol: 'vless', server: '203.0.113.7', serverPort: 443,
    credential: UUID, tlsEnabled: true, serverName: 'reality.example.test', cipherMethod: '', alterId: 0,
    reality: { publicKey: KEY, shortId: '0123456789abcdef', fingerprint: 'chrome', flow: 'xtls-rprx-vision' }
  };
}

function entry(profile, n) {
  return { profileId: profile.profileId, outboundTag: `proxy_node_${n}`, dnsServerTag: `dns_node_${n}`, profile };
}

function assignment(serviceId, profile, n) {
  return { serviceId, profileId: profile.profileId, profileName: 'Other', outboundTag: `proxy_node_${n}`, dnsServerTag: `dns_node_${n}` };
}

function input(policy, assignments, extraNodes, extra = {}) {
  return {
    profile: trojan('p_primary', '203.0.113.5'), dns: { ...DNS },
    tun: { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'] },
    selection: {
      routingPolicy: policy, enabledServiceIds: ENABLED.slice(), userDirectDomains: [], userProxyDomains: [],
      userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '',
      serviceOutboundAssignments: assignments
    },
    serviceGroups: services, cnDomainsPath: '', cnIpPath: '',
    hasExtraNodes: extraNodes !== undefined && extraNodes.length > 0, extraNodes, usesClashGroups: false, ...extra
  };
}

// Rule-pack services that need no dependency and whose names no other service has (as an exact name or a
// suffix alike), written as mini-box can express them: pinned each to its own node, each brings its own exit
// into the compiled rules, and its own first name is decided by its own rule.
function ownPatternServices(n) {
  const all = services.groups.flatMap((g) => g.services);
  const norm = (p) => p.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
  const namesOf = (s) => [...s.domains, ...s.domainSuffixes].map(norm);
  const holders = new Map();
  for (const s of all) {
    for (const p of new Set(namesOf(s))) holders.set(p, (holders.get(p) ?? 0) + 1);
  }
  const out = all.filter((s) => !ENABLED.includes(s.id) && (s.dependencyServiceIds ?? []).length === 0 &&
    s.ipCidrs.length === 0 && namesOf(s).length > 0 && namesOf(s).every((p) => holders.get(p) === 1) &&
    s.domains.every((d) => MBRC.miniName(d, false).length > 0) &&
    s.domainSuffixes.every((d) => MBRC.miniName(d, true).length > 0)).map((s) => s.id);
  assert.ok(out.length >= n, `only ${out.length} rule-pack services have names of their own`);
  return out.slice(0, n);
}

// Each service's first name, decided over the compiled plan, leaves through the node nodeOf(i) gives (null:
// the primary node), whatever tag the exit got.
function assertServicesLeaveThrough(doc, serviceIds, nodeOf) {
  const all = services.groups.flatMap((g) => g.services);
  serviceIds.forEach((id, i) => {
    const s = all.find((x) => x.id === id);
    const name = MBRC.miniName([...s.domains, ...s.domainSuffixes][0], s.domains.length === 0);
    const got = decide(doc.routing, name);
    assert.equal(got.action, 'proxy', `${id} (${name})`);
    const want = nodeOf(i);
    if (want === null) {
      assert.equal(got.outbound, '', `${id} stays on the primary node`);
      return;
    }
    const exit = (doc.outbounds ?? []).find((o) => o.tag === got.outbound);
    assert.ok(exit !== undefined, `${id} leaves through a listed exit, not ${got.outbound || 'the primary'}`);
    assert.equal(exit.server, want.server, `${id} leaves through its own node`);
  });
}

// The i-th assigned node.
function nodeAt(i) {
  return trojan(`p_exit_${i}`, `198.51.100.${20 + i}`);
}

// n services, service i assigned to node i; the session's other nodes are every assigned node (the planner
// skips the candidate itself). edit may change the assignments.
function boundary(n, candidate, edit = (list) => list) {
  const ids = ownPatternServices(n);
  const nodes = ids.map((_s, i) => nodeAt(i));
  const assignments = edit(ids.map((s, i) => assignment(s, nodes[i], i + 1)));
  return PCM.planMiniBoxRun(input('overseas_proxy', assignments, nodes.map((p, i) => entry(p, i + 1)), { profile: candidate }));
}

// Saved metadata of a node with a tunnel-verified latency (SmartNodeSelector's evidence), ageMs old.
const NOW = 1_770_000_000_000;
function meta(id, ms, ageMs = 2000) {
  return {
    profileId: id, name: id, regionTag: 'HK', protocol: 'trojan', maskedServer: '198.51.x.x', serverPort: 443,
    tlsEnabled: true, hasReality: false, utlsFingerprint: '', flow: '', cipherMethod: '', alterId: 0,
    dedupHash: `h_${id}`, sourceId: 'sub_1', sourceKind: 'https_subscription', createdAtMs: 1000, updatedAtMs: 1000,
    lastUsedAtMs: 1000, lastVerifiedLatencyMs: ms, lastVerifiedCheckedAtMs: NOW - ageMs, lastLatencyCheckedAtMs: NOW - ageMs,
    lastLatencyReachable: true, lastLatencySource: 'tunnel_verified', lastTcpLatencyMs: -1, lastTcpCheckedAtMs: 0,
    lastTcpReachable: null, lastTcpTimedOut: false
  };
}

// A node selection's check as Index.miniCandidateError makes it: the real planner with the candidate as the
// primary node and the session's assigned nodes as its other nodes; a refusal for every node stops the pick,
// and one exit over the limit names the only candidates left (plan.exitLimitNodes → verdict.onlyAmong).
function plannerGate(profiles, assignments) {
  const byId = new Map(profiles.map((p) => [p.profileId, p]));
  const assigned = profiles.filter((p) => assignments.some((a) => a.profileId === p.profileId));
  const checked = [];
  const check = (id, verdict) => {
    checked.push(id);
    const plan = PCM.planMiniBoxRun(input('overseas_proxy', assignments, assigned.map((p, i) => entry(p, i + 1)),
      { profile: byId.get(id) }));
    if (plan.configJson.length > 0) return '';
    const refusal = PCM.describeMiniBoxRun(plan, 'en');
    if (verdict !== undefined && plan.exitLimitNodes !== undefined) verdict.onlyAmong = plan.exitLimitNodes.slice();
    if (!PCM.miniBoxRefusesOnlyTheNode(plan)) verdict.planRefused = true;
    return refusal;
  };
  return { gate: SNS.miniBoxGate(check), check, checked };
}

// Codex's binding pool (extra-acceptance/binding-pool.md): `size` saved Trojan nodes N01.., latency rising
// with the rank; `bindings` services each assigned to its own node, the fastest of them ranked `rank`, the
// others right after it; the current node is the last one. ageMs: how old every record is, except N01's.
function bindingPool(size, rank, bindings = 9, ageMs = 2000) {
  const ids = ownPatternServices(bindings);
  const name = (i) => `N${String(i).padStart(2, '0')}`;
  const profiles = Array.from({ length: size }, (_v, i) => trojan(name(i + 1), `198.51.100.${i + 1}`));
  const assigned = profiles.slice(rank - 1, rank - 1 + bindings);
  assert.equal(assigned.length, bindings);
  const assignments = ids.map((s, i) => assignment(s, assigned[i], i + 1));
  const metas = profiles.map((p, i) => meta(p.profileId, 20 + 5 * i, i === 0 ? 2000 : ageMs));
  return { profiles, assigned: assigned.map((p) => p.profileId), assignments, metas, current: name(size) };
}

// mini-box's first-match decision over a compiled plan: { action, outbound } for a name.
function decide(plan, name) {
  for (const rule of plan.rules) {
    const domains = rule.domains ?? [];
    const suffixes = rule.suffixes ?? [];
    if (domains.includes(name) || suffixes.some((s) => name === s || name.endsWith(`.${s}`))) {
      return { action: rule.action, outbound: rule.outbound ?? '' };
    }
  }
  return { action: plan.fallback, outbound: '' };
}

describe('mini-box several exits in one connection', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-exits-'));
    const done = new Set();
    for (const e of ['core/ProfileConfigManager.ets', 'common/ProbeModels.ets', 'core/SmartNodeSelector.ets',
      'core/FastestNodePicker.ets']) {
      transpileClosure(e, tmpDir, done);
    }
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
    const pcmModule = await load('core/ProfileConfigManager.mjs');
    PCM = pcmModule.ProfileConfigManager;
    MINI_MAX_EXITS = pcmModule.MINI_MAX_EXITS;
    SRR = (await load('core/SmartRoutingRules.mjs')).SmartRoutingRules;
    MBRC = (await load('core/MiniBoxRoutingCompiler.mjs')).MiniBoxRoutingCompiler;
    const selector = await load('core/SmartNodeSelector.mjs');
    SNS = selector.SmartNodeSelector;
    SMART_MAX_RUNNABLE_CHECKS = selector.SMART_MAX_RUNNABLE_CHECKS;
    Coordinator = selector.SmartNodeSelectionCoordinator;
    FNP = (await load('core/FastestNodePicker.mjs')).FastestNodePicker;
    ProbeModels = await load('common/ProbeModels.mjs');
    services = SRR.createBuiltinServiceGroups();
  });

  after(() => {
    if (tmpDir) fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('sends an assigned service through its own node, the rest through the primary, for both node kinds', () => {
    for (const other of [trojan('p_other', '198.51.100.5'), vless('p_other')]) {
      for (const policy of ['overseas_proxy', 'designated_only']) {
        const plan = PCM.planMiniBoxRun(input(policy, [assignment('google_youtube', other, 1)], [entry(other, 1)]));
        assert.deepEqual(plan.refusals, [], `${other.protocol} ${policy}`);
        const doc = JSON.parse(plan.configJson);
        assert.equal(doc.outbounds.length, 1);
        const exit = doc.outbounds[0];
        assert.equal(exit.tag, 'x1');
        assert.equal(exit.protocol, other.protocol);
        assert.equal(exit.server, other.server);
        assert.equal(exit.server_name, other.serverName);
        if (other.protocol === 'vless') {
          assert.equal(exit.uuid, UUID);
          assert.equal(exit.reality_public_key, KEY);
          assert.equal(Object.hasOwn(exit, 'password'), false);
        } else {
          assert.equal(exit.password, other.credential);
        }
        assert.deepEqual(decide(doc.routing, 'www.youtube.com'), { action: 'proxy', outbound: 'x1' });
        assert.deepEqual(decide(doc.routing, 'chatgpt.com'), { action: 'proxy', outbound: '' }, 'ChatGPT stays on the primary');
        // Only proxy rules name an exit, and only the exits listed.
        for (const rule of doc.routing.rules) {
          if (rule.outbound !== undefined) {
            assert.equal(rule.action, 'proxy');
            assert.equal(rule.outbound, 'x1');
            assert.equal(Object.hasOwn(rule, 'rule_set'), false);
          }
        }
        assert.equal(doc.routing.fallback, policy === 'designated_only' ? 'direct' : 'proxy');
        assert.equal(JSON.stringify(doc).includes('proxy_node_1'), false, "the App's sing-box tags are not mini-box's");
      }
    }
  });

  it('keeps the primary-only plan as it was, and leaves out an unused node', () => {
    const other = trojan('p_other', '198.51.100.5');
    const none = PCM.planMiniBoxRun(input('overseas_proxy', [], []));
    const legacy = PCM.planMiniBoxRun(input('overseas_proxy', [], undefined));
    assert.equal(none.configJson, legacy.configJson, 'no exits: the same document as before');
    assert.equal(Object.hasOwn(JSON.parse(none.configJson), 'outbounds'), false);
    // A node bound to a service that is not enabled carries no rule: not written, not refused.
    const unused = PCM.planMiniBoxRun(input('overseas_proxy', [], [entry(other, 1)]));
    assert.deepEqual(unused.refusals, []);
    assert.equal(Object.hasOwn(JSON.parse(unused.configJson), 'outbounds'), false);
  });

  it('rejects only a used private secondary exit and still considers it as the primary', () => {
    for (const server of ['192.168.1.5', '10.1.2.3', '172.16.0.8', '172.31.1.2']) {
      const other = trojan('p_local', server);
      const entries = [entry(other, 1)];
      const rules = [assignment('google_youtube', other, 1)];
      const secondary = PCM.planMiniBoxRun(input('overseas_proxy', rules, entries));
      assert.deepEqual(secondary.refusals, ['exit_private']);
      assert.equal(secondary.configJson, '');
      assert.equal(PCM.miniBoxRefusesOnlyTheNode(secondary), true);
      const asPrimary = PCM.planMiniBoxRun(input('overseas_proxy', rules, entries, { profile: other }));
      assert.deepEqual(asPrimary.refusals, []);
      assert.deepEqual(PCM.planMiniBoxRun(input('overseas_proxy', [], entries)).refusals, []);
    }
    for (const server of ['172.15.255.9', '172.32.0.1', '198.51.100.5', 'other.example.test']) {
      const other = trojan('p_other', server);
      const plan = PCM.planMiniBoxRun(input('overseas_proxy', [assignment('google_youtube', other, 1)], [entry(other, 1)]));
      assert.deepEqual(plan.refusals, []);
      assert.equal(JSON.parse(plan.configJson).outbounds[0].server, server);
    }
  });

  it('refuses what it cannot run, with reasons, and never moves a service', () => {
    const other = trojan('p_other', '198.51.100.5');
    const overGrpc = { ...trojan('p_grpc', '198.51.100.6'), transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } };
    const cases = [
      ['assigned node mini-box cannot run', input('overseas_proxy', [assignment('google_youtube', overGrpc, 1)], [entry(overGrpc, 1)]), 'exit_node'],
      ['assigned node the session lacks', input('overseas_proxy', [assignment('google_youtube', other, 1)], []), 'designated_node'],
      ['Clash groups', input('overseas_proxy', [assignment('google_youtube', other, 1)], [entry(other, 1)], { usesClashGroups: true }), 'clash_groups'],
      ['global proxy with other nodes', input('global_proxy', [], [entry(other, 1)]), 'extra_nodes'],
      ['an old caller without the nodes', { ...input('overseas_proxy', [assignment('google_youtube', other, 1)], undefined), hasExtraNodes: true }, 'extra_nodes']
    ];
    for (const [label, inp, code] of cases) {
      const plan = PCM.planMiniBoxRun(inp);
      assert.equal(plan.configJson, '', label);
      assert.ok(plan.refusals.includes(code), `${label}: ${plan.refusals}`);
      for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
        const text = PCM.describeMiniBoxRun(plan, locale);
        assert.match(text, /sing-box/, `${label} ${locale}`);
        assert.equal(text.includes(UUID) || text.includes('synthetic-'), false, `${label} ${locale}: no credential`);
      }
    }
    assert.equal(PCM.miniBoxRefusesOnlyTheNode(PCM.planMiniBoxRun(cases[0][1])), false,
      'an unrunnable other node stops a node selection: it holds for every primary');
  });

  it('keeps the host-name check: an underscore in a server name is refused, never fixed up', () => {
    const other = trojan('p_other', '198.51.100.5');
    const primary = { ...trojan('p_primary', '203.0.113.5'), serverName: 'p_primary.example.test' };
    const bad = PCM.planMiniBoxRun(input('overseas_proxy', [], [], { profile: primary }));
    assert.deepEqual(bad.refusals, ['node']);
    assert.equal(bad.configJson, '');
    const exit = { ...other, serverName: 'p_other.example.test' };
    const badExit = PCM.planMiniBoxRun(input('overseas_proxy', [assignment('google_youtube', exit, 1)], [entry(exit, 1)]));
    assert.ok(badExit.refusals.includes('exit_node'), `${badExit.refusals}`);
    assert.equal(badExit.configJson, '');
    assert.equal(PCM.miniBoxRefusesOnlyTheNode(badExit), false);
    // The same nodes with host names run.
    assert.deepEqual(PCM.planMiniBoxRun(input('overseas_proxy', [assignment('google_youtube', other, 1)], [entry(other, 1)])).refusals, []);
  });

  it("takes at most 8 other exits: one more is the candidate's refusal alone, any more every candidate's", () => {
    assert.equal(MINI_MAX_EXITS, 8);
    assert.match(fs.readFileSync(path.join(GO_ENGINE, 'mini_select.go'), 'utf8'), /const maxMiniExits = 8\b/, 'the limit Go applies');
    const outside = trojan('p_primary', '203.0.113.5');
    const eight = boundary(8, outside);
    assert.deepEqual(eight.refusals, []);
    // Tags follow the order the rules first use them (by specificity), not the assignments'; Go matches by tag.
    const eightDoc = JSON.parse(eight.configJson);
    assert.deepEqual(eightDoc.outbounds.map((o) => o.tag).sort(), ['x1', 'x2', 'x3', 'x4', 'x5', 'x6', 'x7', 'x8']);
    assertServicesLeaveThrough(eightDoc, ownPatternServices(8), (i) => nodeAt(i));

    // Nine assigned nodes and a candidate outside them: only an assigned node as the primary needs 8.
    const nine = boundary(9, outside);
    assert.deepEqual(nine.refusals, ['exit_limit']);
    assert.equal(nine.configJson, '');
    assert.equal(PCM.miniBoxRefusesOnlyTheNode(nine), true, 'another candidate may pass: a selection goes on');
    assert.deepEqual([...nine.exitLimitNodes].sort(), Array.from({ length: 9 }, (_v, i) => nodeAt(i).profileId).sort(),
      'exactly the assigned nodes the rules use');
    const inside = boundary(9, nodeAt(0));
    assert.deepEqual(inside.refusals, []);
    const doc = JSON.parse(inside.configJson);
    assert.equal(doc.outbounds.length, 8);
    assert.equal(doc.outbounds.some((o) => o.server === nodeAt(0).server), false, 'the primary is not also an exit');
    // Service 0 stays on the primary node; every other service leaves through its own node.
    assertServicesLeaveThrough(doc, ownPatternServices(9), (i) => (i === 0 ? null : nodeAt(i)));

    // Ten: at least nine other exits for any primary.
    for (const candidate of [outside, nodeAt(0)]) {
      const ten = boundary(10, candidate);
      assert.deepEqual(ten.refusals, ['too_many_exits'], candidate.profileId);
      assert.equal(ten.exitLimitNodes, undefined);
      assert.equal(PCM.miniBoxRefusesOnlyTheNode(ten), false, 'no candidate fits: a selection stops');
    }

    // The candidate's own node refused as well: still the candidate's alone. A reason for every node is not.
    const both = boundary(9, { ...outside, serverName: 'p_primary.example.test' });
    assert.deepEqual(both.refusals, ['node', 'exit_limit']);
    assert.equal(PCM.miniBoxRefusesOnlyTheNode(both), true);
    for (const refusals of [['exit_limit', 'dns'], ['node', 'too_many_exits'], []]) {
      assert.equal(PCM.miniBoxRefusesOnlyTheNode({ configJson: '', refusals, rejectedPatterns: [] }), false, `${refusals}`);
    }
    // 19:12 round: plain next steps instead of exit counts (one candidate over: use an assigned node; every
    // candidate over: assign fewer different nodes), in three languages, naming no node, address or credential.
    const hints = {
      exit_limit: { 'zh-Hans': /请改用已指定给服务的节点/, 'zh-Hant': /請改用已指定給服務的節點/, en: /use a node already assigned to a service/ },
      too_many_exits: { 'zh-Hans': /请减少为不同服务指定的节点/, 'zh-Hant': /請減少為不同服務指定的節點/, en: /assign fewer different nodes to services/ }
    };
    for (const [kind, plan] of [['exit_limit', nine], ['too_many_exits', boundary(10, outside)]]) {
      for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
        const text = PCM.describeMiniBoxRun(plan, locale);
        assert.match(text, hints[kind][locale], `${kind} ${locale}`);
        assert.match(text, /sing-box/, locale);
        assert.equal(text.includes('synthetic-') || text.includes('198.51.100.') || text.includes('p_exit_'), false,
          `${locale}: no credential, address or ID`);
      }
    }
  });

  it('counts each node once and each service once, as the compiler does', () => {
    const outside = trojan('p_primary', '203.0.113.5');
    // Nine services on eight nodes: eight exits.
    const shared = boundary(9, outside, (list) => list.map((a, i) => (i === 8 ? { ...a, profileId: list[7].profileId } : a)));
    assert.deepEqual(shared.refusals, []);
    assert.equal(JSON.parse(shared.configJson).outbounds.length, 8);
    // One node listed twice among the session's other nodes: one exit.
    const ids8 = ownPatternServices(8);
    const nodes8 = ids8.map((_s, i) => nodeAt(i));
    const twice = PCM.planMiniBoxRun(input('overseas_proxy', ids8.map((s, i) => assignment(s, nodes8[i], i + 1)),
      [...nodes8, nodes8[0]].map((p, i) => entry(p, i + 1))));
    assert.deepEqual(twice.refusals, []);
    assert.equal(JSON.parse(twice.configJson).outbounds.length, 8);
    // A later assignment of a service already assigned is not the one used: nine nodes, not ten; and a
    // candidate holding only such an assignment carries no service.
    const ids9 = ownPatternServices(9);
    const nodes9 = ids9.map((_s, i) => nodeAt(i));
    const late = nodeAt(20);
    const lateList = [...ids9.map((s, i) => assignment(s, nodes9[i], i + 1)), assignment(ids9[0], late, 21)];
    const lateExtras = [...nodes9, late].map((p, i) => entry(p, i + 1));
    const lateOutside = PCM.planMiniBoxRun(input('overseas_proxy', lateList, lateExtras, { profile: outside }));
    assert.deepEqual(lateOutside.refusals, ['exit_limit']);
    assert.equal(lateOutside.exitLimitNodes.includes(late.profileId), false);
    const lateCandidate = PCM.planMiniBoxRun(input('overseas_proxy', lateList, lateExtras, { profile: late }));
    assert.deepEqual(lateCandidate.refusals, ['exit_limit']);
  });

  it('never drops a stale binding to fit the limit, and refuses bindings it cannot use', () => {
    const ids = ownPatternServices(9);
    const nodes = ids.map((_s, i) => nodeAt(i));
    const assignments = ids.map((s, i) => assignment(s, nodes[i], i + 1));
    // The ninth node is gone from the session: refused for every candidate, never counted as eight.
    const gone = PCM.planMiniBoxRun(input('overseas_proxy', assignments, nodes.slice(0, 8).map((p, i) => entry(p, i + 1))));
    assert.deepEqual(gone.refusals, ['designated_node']);
    assert.equal(gone.exitLimitNodes, undefined);
    assert.equal(PCM.miniBoxRefusesOnlyTheNode(gone), false);
    // A binding without a node, or for a service the rule pack lacks.
    for (const stale of [{ ...assignments[0], profileId: '  ' }, { ...assignments[0], serviceId: 'no_such_service' }]) {
      const plan = PCM.planMiniBoxRun(input('overseas_proxy', [stale, ...assignments.slice(1)], nodes.map((p, i) => entry(p, i + 1))));
      assert.deepEqual(plan.refusals, ['missing_service']);
      assert.equal(PCM.miniBoxRefusesOnlyTheNode(plan), false);
    }
    // A binding to a node mini-box cannot run.
    const overGrpc = { ...nodeAt(8), transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } };
    const unrunnable = PCM.planMiniBoxRun(input('overseas_proxy',
      assignments.map((a, i) => (i === 8 ? assignment(a.serviceId, overGrpc, 9) : a)), [...nodes.slice(0, 8), overGrpc].map((p, i) => entry(p, i + 1))));
    assert.ok(unrunnable.refusals.includes('exit_node'), `${unrunnable.refusals}`);
    assert.equal(PCM.miniBoxRefusesOnlyTheNode(unrunnable), false);
  });

  it('a node selection skips the candidates that must exceed the limit (binding pool of 30 and 100 nodes)', () => {
    for (const size of [30, 100]) {
      for (const rank of [1, 2, 8, 9, 15]) {
        const label = `${size} nodes, the first assigned node ranked ${rank}`;
        const pool = bindingPool(size, rank);
        const before = JSON.stringify(pool.assignments);
        const g = plannerGate(pool.profiles, pool.assignments);
        const d = SNS.selectBestRunnableNode(pool.metas, pool.current, false, [], NOW, g.gate);
        assert.equal(d.ok, true, label);
        assert.equal(d.recommendedProfileId, pool.assigned[0], label);
        assert.deepEqual(g.checked, rank === 1 ? ['N01'] : ['N01', pool.assigned[0]], `${label}: one check spent on N01 at most`);
        if (rank > 1) {
          assert.deepEqual([...d.onlyAmong].sort(), [...pool.assigned].sort(), label);
        }
        assert.equal(JSON.stringify(pool.assignments), before, `${label}: the bindings are untouched`);
      }
    }

    // Ten assigned nodes: no primary fits, the pick stops after one check.
    const ten = bindingPool(30, 9, 10);
    const tg = plannerGate(ten.profiles, ten.assignments);
    const td = SNS.selectBestRunnableNode(ten.metas, ten.current, false, [], NOW, tg.gate);
    assert.equal(td.blockedReasonCode, 'PLAN_REFUSED');
    assert.deepEqual(tg.checked, ['N01']);

    // No assigned node among the candidates: one check, then nothing left to read or test.
    const nine = bindingPool(30, 9);
    const outsiders = nine.metas.filter((m) => !nine.assigned.includes(m.profileId));
    const og = plannerGate(nine.profiles, nine.assignments);
    const od = SNS.selectBestRunnableNode(outsiders, nine.current, false, [], NOW, og.gate);
    assert.equal(od.blockedReasonCode, 'NONE_RUNNABLE');
    assert.deepEqual(og.checked, ['N01']);
    assert.match(od.refusalReason, /use a node already assigned to a service/);

    // The pin keeps the current node and nothing is read; sing-box (no gate) is unchanged.
    const pg = plannerGate(nine.profiles, nine.assignments);
    const pd = SNS.selectBestRunnableNode(nine.metas, nine.current, true, [], NOW, pg.gate);
    assert.equal(pd.blockedByPin, true);
    assert.deepEqual(pg.checked, []);
    assert.deepEqual(SNS.selectBestRunnableNode(nine.metas, nine.current, false, [], NOW, null),
      SNS.selectBestNode(nine.metas, nine.current, false, [], NOW));

    // The real check passes the plan's node set on (Index.miniCandidateError), and keeps its other verdicts.
    const index = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const candidate = blockAfter(index, 'private miniCandidateError(');
    assert.match(candidate, /const onlyAmong: Array<string> \| undefined = plan\.exitLimitNodes;/);
    assert.match(candidate, /verdict\.onlyAmong = onlyAmong\.slice\(\);/);
    assert.match(candidate, /ProfileConfigManager\.miniBoxRefusesOnlyTheNode\(plan\) \? refusal : forEveryNode\(refusal\)/);
  });

  it('global smart pick: what a check established holds after the port tests, which skip the other candidates', async () => {
    for (const size of [30, 100]) {
      for (const rank of [9, 15]) {
        // Only N01 has a fresh tunnel-verified record; every other one is two hours old and needs a port test.
        const pool = bindingPool(size, rank, 9, 2 * 3600_000);
        const g = plannerGate(pool.profiles, pool.assignments);
        const probed = [];
        const res = await new Coordinator(undefined, () => NOW, 0).runSmartSelection({
          candidates: pool.metas, currentSelectedId: pool.current, pinnedCurrentNode: false, dedicatedBindingProfileIds: [],
          isPhysicalOnline: true, probeIfNoFreshRecord: true, preferVerifiedOnPick: true, gate: g.gate
        }, async (pid) => {
          probed.push(pid);
          return { reachable: true, latencyMs: 30 + Number(pid.slice(1)) };
        });
        const label = `${size} nodes, rank ${rank}`;
        assert.equal(res.ok, true, label);
        assert.equal(res.recommendedProfileId, pool.assigned[0], label);
        assert.deepEqual(g.checked, ['N01', pool.assigned[0]], label);
        assert.deepEqual([...probed].sort(), [...pool.assigned].sort(), `${label}: only the assigned nodes are port-tested`);
      }
    }
  });

  it('group pick: a refusal naming the only nodes left ends on the first assigned node', () => {
    const pool = bindingPool(30, 9);
    const g = plannerGate(pool.profiles, pool.assignments);
    const inputs = pool.metas.map((m) => ({
      profileId: m.profileId, tcpStatus: 'tcp_reachable', tcpLatencyMs: m.lastVerifiedLatencyMs,
      realSamples: [{ atMs: NOW - 1000, ok: true, latencyMs: m.lastVerifiedLatencyMs }]
    }));
    const d = FNP.decideRunnable(inputs, pool.current, NOW, g.check, SMART_MAX_RUNNABLE_CHECKS);
    assert.equal(d.planRefused, false);
    assert.equal(d.decision.action, 'switch');
    assert.equal(d.decision.targetProfileId, 'N09');
    assert.equal(d.decision.reasonCode, 'PICK_SWITCH_CURRENT_DOWN', 'the current node cannot run with this plan either');
    assert.deepEqual(g.checked, ['N01', 'N09']);
  });

  it('writes only keys Go reads, and every path passes the session nodes', () => {
    const other = vless('p_other');
    const doc = JSON.parse(PCM.planMiniBoxRun(input('overseas_proxy', [assignment('google_youtube', other, 1)], [entry(other, 1)])).configJson);
    const requestTags = goJsonTags('miniRequest');
    assert.ok(requestTags.includes('outbounds'));
    for (const key of Object.keys(doc)) {
      assert.ok(requestTags.includes(key), `Go miniRequest declares ${key}`);
    }
    const exitTags = goJsonTags('miniExitRequest');
    for (const key of Object.keys(doc.outbounds[0])) {
      assert.ok(exitTags.includes(key), `Go miniExitRequest declares ${key}`);
    }
    const routing = fs.readFileSync(path.join(GO_ENGINE, 'mini_routing.go'), 'utf8');
    assert.match(routing, /Outbound string\s+`json:"outbound"`/);

    const ctrl = fs.readFileSync(path.join(ETS_ROOT, 'core', 'ConnectionController.ets'), 'utf8');
    assert.match(blockAfter(ctrl, 'public previewMiniBoxRun('), /extraNodes: extraOutbounds/);
    const branch = blockAfter(blockAfter(ctrl, 'private async startStage2SessionInternal('), 'if (isFormalClient && this.sessionUsesMiniBox === true)');
    assert.match(branch, /extraNodes: extraOutbounds/, 'connect, recovery and rebuild plan with the same nodes');
  });
});
