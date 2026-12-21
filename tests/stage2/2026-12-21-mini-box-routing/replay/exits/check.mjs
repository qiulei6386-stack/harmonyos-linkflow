// Run with Node 24+. Synthetic profiles only. No network, HDC, native library, UI or live app storage.
// Go parseMini receives the ArkTS document over stdin using a local test overlay. checkConfig loading and
// storage availability are fixture stubs. All candidate rejection decisions come from project source.
import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { stripTypeScriptTypes } from 'node:module';
import { pathToFileURL, fileURLToPath } from 'node:url';
const HERE = path.dirname(fileURLToPath(import.meta.url));
assert(process.argv[2], 'Pass the source root (containing app/, tests/, core/)');
const ROOT = fs.realpathSync(process.argv[2]);
const ETS = path.join(ROOT, 'app/entry/src/main/ets');
const build = path.join(HERE, 'transpiled');
const read = name => fs.readFileSync(path.join(ETS, name + '.ets'), 'utf8');
const fixture = fs.readFileSync(path.join(ROOT,'tests/stage2/minibox_mixed_node_pick.test.mjs'),'utf8');
const f = fixture.indexOf('const NOW =');
const g = fixture.indexOf('function mixed30(', f);
assert(f >= 0 && g > f, 'missing node fixture');
const {NOW, node} = new Function(fixture.slice(f,g) + '\nreturn { NOW, node };')();
const transpile = text => stripTypeScriptTypes(text, {mode:'transform'});
const seen = new Set();
function translate(rel) {
  if (seen.has(rel)) return;
  seen.add(rel);
  const text = transpile(read(rel)).replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_,pre,spec,post) => {
    const child = path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec));
    assert(!child.startsWith('..'));
    translate(child);
    return pre + spec + '.mjs' + post;
  });
  const file = path.join(build, rel + '.mjs');
  fs.mkdirSync(path.dirname(file), {recursive:true});
  fs.writeFileSync(file,text);
}
async function load(rel) {
  translate(rel);
  return import(pathToFileURL(path.join(build,rel + '.mjs')).href);
}
const {SmartNodeSelector, SMART_MAX_RUNNABLE_CHECKS} = await load('core/SmartNodeSelector');
const {ProfileConfigManager} = await load('core/ProfileConfigManager');
const {ProfileStore} = await load('core/ProfileStore');
const {SmartRoutingRules} = await load('core/SmartRoutingRules');
const {SplitServiceNodeRules} = await load('core/SplitServiceNodeRules');
const {createBuiltinAppCatalogCandidates} = await load('core/AppSearchCatalogData');
const {SplitTunnelMode} = await load('common/ProbeModels');
const services = SmartRoutingRules.createBuiltinServiceGroups();
const candidates = createBuiltinAppCatalogCandidates();
execFileSync('/bin/sh', [path.join(HERE,'build.sh'),ROOT], {cwd:HERE,stdio:'inherit'});
const logs = [];
let active;
const NativeCoreAdapter = {
  probeCoreLibrary: () => ({ version:'[mini-box/1]' }),
  checkConfig(text) {
    const response = execFileSync(path.join(HERE,'parser'), ['-test.run=^TestLinkFlowReviewParse$'], {
      cwd:HERE,input:text,encoding:'utf8',env:{HOME:HERE,TMPDIR:path.join(HERE,'temp')}
    });
    const parsed = /PARSED=(true|false) EXITS=([0-9]+)/.exec(response);
    assert(parsed,'Go parser did not execute');
    const valid = parsed[1] === 'true';
    const doc = JSON.parse(text);
    active.go = valid;
    active.rules = doc.routing.rules.length;
    active.extra = doc.outbounds?.length ?? 0;
    if (valid) assert.equal(+parsed[2],active.extra);
    return {valid};
  }
};
function methods(file,names,env) {
  const src = read(file);
  const bodies = names.map(name => {
    const match = new RegExp('^  (?:public |private |protected )?' + name + '\\(', 'm').exec(src);
    assert(match,'missing ' + name);
    const end = src.indexOf('\n  }',match.index);
    assert(end > match.index,'unclosed '+name);
    return src.slice(match.index,end+4);
  });
  const cls = transpile('class Wrapper {\n'+bodies.join('\n')+'\n}');
  return new Function(...Object.keys(env), cls + '\nreturn new Wrapper();')(...Object.values(env));
}
const controller = methods('core/ConnectionController', [
  'buildFormalTunConfig','buildSmartRoutingSelection','bindingsMatch','previewMiniBoxCandidateScope','previewMiniBoxRun'
], {ProfileConfigManager,SplitTunnelMode});
controller.rulePackManager = null;
controller.currentRuleSource = () => ({serviceGroups:services,cnDomainsPath:'',cnIpPath:''});
const preview = controller.previewMiniBoxRun.bind(controller);
controller.previewMiniBoxRun = (...args) => {
  active.inputExtra = args[5].length;
  const plan = preview(...args);
  active.refusals = plan.refusals;
  return plan;
};
const page = methods('pages/Index', [
  'resolveExtraOutboundsForSplit','miniCandidateError','miniPickError','miniPickScope','miniRunnableGate'
], {SmartNodeSelector,ProfileConfigManager,NativeCoreAdapter});
page.controller = controller;
page.getResolvedLocale = () => 'zh-Hans';
page.hasActiveClashRoutingGroup = () => false;
page.settingsSnap = {useMiniBox:true, mtu:1400, ipv6DualStackEnabled:false};
page.probeService = {getSelfBundleName: () => 'local.fixture'};
const ids = ['facebook_core','x_twitter_core','instagram_core','reddit_core','snapchat_core',
             'linkedin_core','pinterest_core','bluesky_core','whatsapp_core','telegram_core'];
const all = Array.from({length:11},(_,i) => node(i+1,'trojan',20 + 35*i,{server:'192.0.2.'+(i+1)}));
page.profileStore = {
  resolveExtraProfilesForRouting: ProfileStore.prototype.resolveExtraProfilesForRouting,
  resolveProfileForConnect(id) {
    const item = all.find(x => x.profile.profileId === id);
    assert(item,'unknown candidate');
    return {...item,ok:true};
  }
};
function run(count) {
  const selected = ids.slice(0,count);
  const apps = selected.map(service => {
    const item = candidates.find(c => c.linkedServiceIds.includes(service));
    assert(item,'missing service owner '+service);
    return {stableId:item.stableId,policy:'force_vpn'};
  });
  const overrides = selected.map((serviceId,i)=>({serviceId,profileId:all[i+1].profile.profileId,updatedAtMs:NOW}));
  const bindings = SplitServiceNodeRules.buildServiceNodeBindingsFromRecords(apps,overrides);
  assert.equal(bindings.length,count);
  const split = {
    valid:true,requiresScopeConfirmation:false,mode:SplitTunnelMode.ALLOW_LIST,
    trustedApplications:['com.huawei.hmos.browser'], routingPolicy:'overseas_proxy',
    enabledServiceIds:selected,userDirectDomains:[],userProxyDomains:[],
    serviceNodeBindings:bindings,rawServiceNodeBindingKeys:bindings.map(b=>b.serviceId+'='+b.profileId)
  };
  page.splitStore = {resolveEffectiveSplitConfig: () => split};
  function inspect(id,verdict) {
    active = {id,go:null};
    const reason = page.miniPickError(id,verdict);
    active.refused = !!reason;
    active.planRefused = verdict.planRefused;
    return reason;
  }
  const checks = [];
  for (const id of ['N01','N02']) {
    inspect(id,{planRefused:false});
    checks.push({...active});
  }
  const gate = page.miniRunnableGate(null);
  const decision = SmartNodeSelector.selectBestRunnableNode(
    all.map(e=>e.meta),'N11',false,bindings.map(b=>b.profileId),NOW,gate);
  const checked = decision.checkedProfileIds;
  assert(checked.length <= SMART_MAX_RUNNABLE_CHECKS);
  const expected = count === 8 ? 'N01' : count === 9 ? 'N02' : '';
  const selectedId = decision.recommendedProfileId;
  const row = {bindings:count,current:'N11',checks,checked,selected:selectedId,code:decision.blockedReasonCode,expected,
    pass:expected === selectedId && Boolean(expected) === decision.ok};
  logs.push(row);
  console.log(JSON.stringify(row));
}
for (const n of [8,9,10]) run(n);
assert.equal(logs[0].checks[0].go,true,'8 extras must reach and pass the host parser');
assert.equal(logs[0].checks[0].extra,8);
assert.equal(logs[1].checks[1].go,true,'9 bindings with a bound primary must pass 8 extras');
assert.equal(logs[1].checks[1].extra,8);
assert(logs[1].checks[0].refused,'9 actual extras must not silently lose an exit');
assert(logs[2].checks.every(c=>c.refused),'no candidate should fit 10 unique bindings');
if (logs.some(r=>!r.pass)) {
  console.error('FAIL: selection did not return the fastest eligible candidate.');
  process.exitCode=1;
} else console.log('PASS: 8/9/10 bindings and bounded selection');
