// Offline replay for LinkFlow's 2026-12-21 17:45 handover. No device, storage, network, or real profiles.
// Run with Node 24. See README.md for the exact boundaries of this test.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { pathToFileURL } from 'node:url';

if (!process.argv[2]) throw Error('Pass the LinkFlow source root as the first argument');
const mode = process.argv[3] || '--observe';
assert(['--observe', '--check', '--check-shadow', '--baseline'].includes(mode));
const root = resolve(process.argv[2], 'app/entry/src/main/ets');
const baseURL = pathToFileURL(root + '/').href;
registerHooks({
  resolve(spec, ctx, next) {
    if (spec.startsWith('.') && ctx.parentURL?.endsWith('.ets')) {
      const url = new URL(spec + '.ets', ctx.parentURL).href;
      assert(url.startsWith(baseURL), 'expected a local ArkTS module');
      return { url, shortCircuit: true };
    }
    return next(spec, ctx);
  },
  load(url, ctx, next) {
    if (!url.endsWith('.ets')) return next(url, ctx);
    assert(url.startsWith(baseURL));
    return { format: 'module', shortCircuit: true,
      source: stripTypeScriptTypes(readFileSync(new URL(url), 'utf8'), { mode: 'transform' }) };
  }
});
const load = rel => import(pathToFileURL(join(root, rel + '.ets')).href);
const { ProfileConfigManager: PCM } = await load('core/ProfileConfigManager');
const { SmartRoutingRules: SRR } = await load('core/SmartRoutingRules');
const { MiniBoxRoutingCompiler: MBRC } = await load('core/MiniBoxRoutingCompiler');
const { SmartNodeSelector: SNS, SmartNodeSelectionCoordinator: Coordinator } = await load('core/SmartNodeSelector');
const { FastestNodePicker: FNP } = await load('core/FastestNodePicker');
const { SplitTunnelMode } = await load('common/ProbeModels');
const now = 1_770_000_000_000;

// Select ten distinct, non-conflicting synthetic assignments. No particular catalog order is required.
const services = SRR.createBuiltinServiceGroups();
const items = services.groups.flatMap(g => g.services);
const enabled = ['google_search','google_youtube','openai_chatgpt_web','openai_api_core'];
const names = s => [...s.domains, ...s.domainSuffixes].map(x => x.trim().toLowerCase().replace(/^\.+|\.+$/g, ''));
const uses = new Map();
for (const s of items) for (const name of new Set(names(s))) uses.set(name, 1 + (uses.get(name) || 0));
const serviceIds = items.filter(s => !enabled.includes(s.id) && !s.dependencyServiceIds?.length &&
  !s.ipCidrs.length && names(s).length && names(s).every(x => uses.get(x) === 1) &&
  s.domains.every(x => MBRC.miniName(x, false)) && s.domainSuffixes.every(x => MBRC.miniName(x,true)))
  .slice(0,10).map(s => s.id);
assert.equal(serviceIds.length, 10);
const node = rank => ({
  profileId: 'N' + String(rank).padStart(2,'0'), label: 'synthetic', protocol: 'trojan',
  server: '198.51.100.' + rank, serverPort:443, credential:'synthetic-only', tlsEnabled:true,
  serverName:'n' + rank + '.example.test', cipherMethod:'', alterId:0
});
const meta = p => ({
  profileId:p.profileId, name:p.profileId, regionTag:'XX', protocol:p.protocol,
  maskedServer:'198.51.x.x', serverPort:443, tlsEnabled:true, hasReality:false,
  utlsFingerprint:'', flow:'', cipherMethod:'', alterId:0, dedupHash:'h_' + p.profileId,
  sourceId:'sub_1', sourceKind:'https_subscription', createdAtMs:1000, updatedAtMs:1000, lastUsedAtMs:0,
  lastVerifiedLatencyMs:-1, lastVerifiedCheckedAtMs:0, lastLatencyCheckedAtMs:0, lastLatencyReachable:null,
  lastLatencySource:'', lastTcpLatencyMs:-1, lastTcpCheckedAtMs:0, lastTcpReachable:null, lastTcpTimedOut:false
});
function selection(nodes, ids = serviceIds) {
  const assigned = nodes.map((profile,i) => ({
    profile, profileId:profile.profileId, outboundTag:'proxy_node_' + (i+1), dnsServerTag:'dns_node_' + (i+1)
  }));
  const bindings = assigned.map(({profile, ...tags},i) => ({...tags, serviceId:ids[i], profileName:'synthetic'}));
  const selection = { routingPolicy:'overseas_proxy', enabledServiceIds:enabled.slice(),
    userDirectDomains:[], userProxyDomains:[], userDirectExactDomains:[], userProxyExactDomains:[],
    enableIpv6Rules:false, activeRuleSetDir:'', serviceOutboundAssignments:bindings };
  const config = { selection, serviceGroups:services, cnDomainsPath:'', cnIpPath:'',
    hasExtraNodes:true, extraNodes:assigned, usesClashGroups:false,
    dns:{bootstrapServerIp:'192.0.2.53',remoteDnsServer:'192.0.2.54',remoteDnsType:'tls',bypassPrivateCidrs:true},
    tun:{tunAddressCidr:'10.88.0.2/24',mtu:1400,stack:'gvisor',splitMode:SplitTunnelMode.ALLOW_LIST,
      splitBundleNames:['com.example.browser']} };
  return { config, ids:nodes.map(x => x.profileId), plan:profile => PCM.planMiniBoxRun({...config,profile}) };
}

// This is the 17:45 call boundary. If Index adds a new pre-probe API, adapt here to exercise it.
function gateFor(lookup, spec, checks) {
  return SNS.miniBoxGate((id, verdict) => {
    checks.push(id);
    const plan = spec.plan(lookup.get(id));
    if (plan.configJson) return '';
    if (verdict && plan.exitLimitNodes !== undefined) verdict.onlyAmong = plan.exitLimitNodes.slice();
    if (verdict && !PCM.miniBoxRefusesOnlyTheNode(plan)) verdict.planRefused = true;
    return PCM.describeMiniBoxRun(plan,'en');
  });
}
function groupPlan(ids, current, lowPower) {
  return FNP.planCandidates(ids, current, () => true, () => false, () => false, lowPower).ids;
}
const rows = [];
for (const [size,rank,n] of [[30,15,9], [100,41,9], [100,41,10], [100,41,8]]) {
  const profiles = Array.from({length:size}, (_,i) => node(i+1));
  const lookup = new Map(profiles.map(p => [p.profileId,p]));
  const current = profiles.at(-1).profileId;
  const spec = selection(profiles.slice(rank-1, rank-1+n));
  const probed = [], checked = [];
  const gate = gateFor(lookup, spec, checked);
  const req = {candidates:profiles.map(meta),currentSelectedId:current,pinnedCurrentNode:false,
    dedicatedBindingProfileIds:spec.ids, isPhysicalOnline:true,probeIfNoFreshRecord:true,
    preferVerifiedOnPick:true,gate};
  const res = await new Coordinator(undefined, () => now, 0).runSmartSelection(req, async pid => {
    probed.push(pid);
    return {reachable:true,latencyMs:30+Number(pid.slice(1))};
  });
  // This compares the original group planner with an oracle; the oracle is not part of the app.
  const eligible = id => n <= 8 || (n === 9 && spec.ids.includes(id));
  const group = {};
  for (const low of [false,true]) {
    const ids = profiles.map(p => p.profileId);
    const actual = groupPlan(ids, current, low);
    const want = groupPlan(ids.filter(eligible), current, low);
    group[low?'powerSave':'normal'] = {planned:actual.length, eligible:actual.filter(eligible).length,
      oraclePlanned:want.length, matchesOracle:JSON.stringify(actual) === JSON.stringify(want)};
  }
  const target = n <= 8 ? 'N01' : n === 9 ? spec.ids[0] : '';
  const wasted = probed.filter(id => !eligible(id)).length;
  rows.push({scenario:'cold', size, rank, n, probes:probed.length, wasted, checked,
    selected:res.recommendedProfileId, code:res.blockedReasonCode, group,
    pass:wasted===0 && checked.length<=8 && res.recommendedProfileId===target &&
      (n!==10 || res.blockedReasonCode==='PLAN_REFUSED') && group.normal.matchesOracle && group.powerSave.matchesOracle});
}

// Tenth service has only the same patterns as the first service. The canonical first one wins.
// The tenth node therefore cannot reduce the nine other exits. A winner can still serve as primary.
const sorted = serviceIds.slice().sort();
const first = items.find(x => x.id===sorted[0]);
const shadow = items.find(x => x.id===sorted[9]);
shadow.domains = first.domains.slice();
shadow.domainSuffixes = first.domainSuffixes.slice();
shadow.ipCidrs = [];
const nodes = Array.from({length:10},(_,i) => node(i+1));
const spec = selection(nodes, sorted);
for (const [role,candidate] of [['outside',node(11)],['shadowed',nodes[9]],['winner',nodes[0]]]) {
  const plan = spec.plan(candidate);
  const extras = plan.configJson ? JSON.parse(plan.configJson).outbounds?.length : null;
  const eligible = plan.exitLimitNodes?.slice().sort() ?? [];
  const ok = role==='winner' ? !plan.refusals.length && extras===8 :
    plan.refusals.length===1 && plan.refusals[0]==='exit_limit' && !plan.configJson &&
    JSON.stringify(eligible)===JSON.stringify(spec.ids.slice(0,9).sort());
  rows.push({scenario:'shadow',role,refusals:plan.refusals,eligible,extras,pass:ok});
}
const result = JSON.stringify(rows,null,2) + '\n';
process.stdout.write(result);
if (mode === '--baseline') assert.deepEqual(rows,JSON.parse(readFileSync(new URL('./before.json',import.meta.url),'utf8')));
if (mode === '--check' && rows.some(x => !x.pass)) process.exitCode = 1;
if (mode === '--check-shadow' && rows.some(x => x.scenario==='shadow' && !x.pass)) process.exitCode = 1;
