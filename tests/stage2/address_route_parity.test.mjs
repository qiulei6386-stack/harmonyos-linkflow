// Node 24, no sockets. Execute the same ArkTS helpers that produce the preview and rule plans.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
const ets = new URL('../../app/entry/src/main/ets/', import.meta.url).href;
const hooks = registerHooks({
  resolve(spec, ctx, next) {
    if (!ctx.parentURL?.startsWith(ets) || !spec.startsWith('.')) return next(spec, ctx);
    const url = new URL(spec, ctx.parentURL);
    if (!url.pathname.endsWith('.ets')) url.pathname += '.ets';
    return { url: url.href, shortCircuit: true };
  },
  load(url, ctx, next) {
    if (!url.startsWith(ets) || !url.endsWith('.ets')) return next(url, ctx);
    const source = stripTypeScriptTypes(readFileSync(new URL(url), 'utf8'), { mode: 'transform' });
    return { source, format: 'module', shortCircuit: true };
  }
});
const { SmartRoutingRules: S } = await import(ets + 'core/SmartRoutingRules.ets');
const { MiniBoxRoutingCompiler: M } = await import(ets + 'core/MiniBoxRoutingCompiler.ets');
const { ProfileConfigManager: Config } = await import(ets + 'core/ProfileConfigManager.ets');
const { LocalRoutePredictor: P } = await import(ets + 'core/LocalRoutePredictor.ets');
const { SplitTunnelMode } = await import(ets + 'common/ProbeModels.ets');
hooks.deregister();

function catalog(sets) {
  const services = Object.entries(sets).map(([id, ipCidrs]) => ({
    id, titleZh:id, groupId:'group', subtitleZh:'', iconKey:'', domains:[], domainSuffixes:[],
    accessForm:'web_or_shared_container', ipCidrs, dependencyServiceIds:[], sharedCdnNoteZh:''
  }));
  return { schemaVersion:1, packVersion:'synthetic', groups:[{ id:'group', services }] };
}
const pin = { serviceId:'pin', profileId:'special', profileName:'Special', outboundTag:'specific', dnsServerTag:'specific_dns' };
const selection = {
  routingPolicy:'designated_only', enabledServiceIds:['base','pin'], serviceOutboundAssignments:[pin],
  userDirectDomains:[], userProxyDomains:[], userDirectExactDomains:[], userProxyExactDomains:[]
};
const choose = (target, sets) => S.evaluateTarget(target, selection, catalog(sets), [], [], []);
const forms = ['203.0.113.7', '::ffff:203.0.113.7', '::FFFF:cb00:7107', '0:0:0000:0:0:ffff:cb00:7107'];
const single = {...selection, enabledServiceIds:['base'], serviceOutboundAssignments:[], enableIpv6Rules:true};
function compile(sets) {
  return M.compile({selection:single, serviceGroups:catalog(sets), primaryProfileId:'main', bypassPrivateCidrs:true,
    cnDomainsPath:'', cnIpPath:'', hasExtraNodes:false, usesClashGroups:false});
}

function check(target, rule, expected) {
  const label = target + ' vs ' + rule;
  assert.equal(S.matchesCidr(target, rule), expected, label);
  assert.equal(S.matchesAnyCidr(target, [rule]), expected, label);
}

test('effective address family is identical across all IPv4 and mapped prefix lengths', () => {
  for (let bits = 0; bits <= 32; bits++) {
    const mask = bits ? (0xffffffff << (32 - bits)) >>> 0 : 0;
    for (const candidate of [0xcb007107, 0xcb007106, 0xcb0071ff, 0x4b007107, 0xcb007007, 0, 0xffffffff]) {
      const dotted = [24,16,8,0].map(n => (candidate >>> n) & 255).join('.');
      const hit = (candidate & mask) === (0xcb007107 & mask);
      for (const ip of forms) {
        check(ip, dotted + '/' + bits, hit);
        check(ip, '::ffff:' + dotted + '/' + (bits + 96), hit);
      }
    }
  }
});

test('bare IPs use numeric equality and malformed rules never become wildcards', () => {
  check('2001:db8::1', '2001:0db8:0:0::1', true);
  check('::ffff:cb00:7107', '203.0.113.7', true);
  check('203.0.113.7', '::ffff:203.0.113.8', false);
  check('bad', 'bad', false);
  for (const c of ['0.0.0.0/00','::ffff:0:0/096','::ffff:0:0/129','::ffff:0:0/96/0','::ffff:0:0/','::ffff:0:0/-1']) {
    check('::ffff:203.0.113.7', c, false);
  }
});

test('a prefix shorter than the 96 marker bits stays IPv6, including IPv6 default', () => {
  for (const ip of forms) {
    check(ip, '::/0', false);
    check(ip, '::ffff:0:0/95', false);
    check(ip, '::ffff:0:0/96', true);
  }
  check('::fffe:0:1','::ffff:0:0/95',true);
  for (const ip of ['::cb00:7107','::203.0.113.7','64:ff9b::203.0.113.7','2001:db8::ffff:cb00:7107']) {
    check(ip,'::/0',true);
    check(ip,'0.0.0.0/0',false);
    check(ip,'::ffff:0:0/96',false);
  }
});

test('a mapped literal hits the service or domestic rule before the opposite fallback', () => {
  for (const ip of forms) {
    const r = choose(ip,{pin:['203.0.113.0/24']});
    assert.deepEqual([r.priorityLayer,r.outboundTag,r.dnsServerTag],['designated_service','specific','specific_dns'],ip);
    const cn = S.evaluateTarget(ip,{...selection,routingPolicy:'overseas_proxy'},catalog({}),[],[],['203.0.113.0/24']);
    assert.deepEqual([cn.priorityLayer,cn.outboundTag,cn.dnsServerTag],['cn_direct_ip','direct','dns-direct'],ip);
  }
});

test('effective /24 wins over a pinned mapped /112 and both route buckets carry IPv4', () => {
  const sets = {pin:['::FFFF:cb00:17/112'],base:['203.0.113.0/24']};
  const plan = S.compileServiceRulePlan(catalog(sets),selection.enabledServiceIds,[pin]);
  assert.deepEqual(plan.ipRules.map(r=>[r.pattern,r.cidrPrefixLen]),[['203.0.113.0/24',24],['203.0.0.0/16',16]]);
  assert.deepEqual(plan.ipBuckets.map(r=>r.patterns),[['203.0.113.0/24'],['203.0.0.0/16']]);
  for (const ip of forms) assert.equal(choose(ip,sets).outboundTag,'proxy');
  assert.equal(choose('203.0.114.7',sets).outboundTag,'specific');
});

test('equally specific ranges respect the pin regardless of host bits or address spelling', () => {
  for (const [ip,base,pinned] of [
    ['203.0.113.7','203.0.113.255/24','203.0.113.0/24'],
    ['203.0.113.7','::ffff:203.0.113.0/120','203.0.113.0/24'],
    ['2001:db8::7','2001:0db8:0000:0000::/64','2001:db8::/64']
  ]) assert.equal(choose(ip,{base:[base],pin:[pinned]}).outboundTag,'specific',base);
});

test('IPv4-only preview accepts mapped URLs while respecting app scope and native IPv6 coverage', () => {
  const scope = {...selection, valid:true, mode:SplitTunnelMode.ALLOW_LIST, trustedApplications:['demo.browser'],
    blockedApplications:[], serviceNodeBindings:[], requiresScopeConfirmation:false, errorMessage:'', ipv6CoverageState:'disabled_ipv4_only'};
  const predict = (ip,bundleName='demo.browser') => P.predictSingle('https://['+ip+']:443/',{bundleName,label:'Demo'},scope,
    [{profileId:'saved',name:'Saved'}],'saved',catalog({base:['203.0.113.0/24']}));
  for (const ip of forms.slice(1)) {
    const r = predict(ip);
    assert.deepEqual([r.normalizedTarget,r.priorityLayer,r.outboundTag],['203.0.113.7','designated_service','proxy'],ip);
    assert.equal(predict(ip,'demo.unselected').category,'outside_app_scope');
  }
  for (const ip of ['::203.0.113.7','64:ff9b::cb00:7107','2001:db8::1']) assert.equal(predict(ip).category,'ipv6_not_captured');
});

test('large service and domestic lists reuse the parsed destination without retaining it', () => {
  const ranges = Array.from({length:1024},(_,i)=>'198.51.'+(i>>>8)+'.'+(i&255)+'/32');
  const parse = S.parseIpv4ToUint32;
  let reads = 0;
  try {
    S.parseIpv4ToUint32 = text => { if (text === forms[0]) reads++; return parse(text); };
    const r = S.evaluateTarget(forms[0],selection,catalog({base:ranges}),[],[],ranges);
    assert.equal(r.priorityLayer,'fallback_direct');
    assert.equal(reads,1);
  } finally { S.parseIpv4ToUint32 = parse; }
});

test('ambiguous or malformed literals cannot be widened to a catch-all when unmapping', () => {
  for (const rule of ['::ffff:001.0.0.0/96','::ffff: 203.0.113.1/96','::ffff:ff00:0 /96','::ffff:0:0/ 96',
    '010.0.0.1/0','0.0.0.0 /0','::ffff:256.0.0.0/96','::ffff:001.1.1.1/95','::ffff:1:2 /0']) {
    for (const target of ['192.0.2.33','::ffff:192.0.2.33','::fffe:0:1']) check(target,rule,false);
    const plan = S.compileServiceRulePlan(catalog({base:[rule]}),['base'],[]);
    assert.deepEqual(plan.ipBuckets[0].patterns,[rule],rule);
    const result = compile({base:[rule]});
    assert.equal(result.plan,null,rule);
    assert.ok(result.refusals.includes('invalid_cidr'),rule);
  }
  assert.equal(S.isPrivateIp('::ffff:010.000.000.001'),false);
  check('::ffff:010.000.000.001','0.0.0.0/0',false);
});

test('the single-node mini-box plan and generated sing-box service rules use the same effective subnet', () => {
  const sets = {base:['::ffff:203.0.113.77/120']};
  const result = compile(sets);
  assert.deepEqual(result.refusals,[]);
  assert.deepEqual(result.plan.rules.filter(r=>r.action==='proxy').flatMap(r=>r.cidrs||[]),['203.0.113.0/24']);
  const profile = {profileId:'main',label:'synthetic',protocol:'trojan',server:'192.0.2.1',serverPort:443,
    credential:'placeholder',tlsEnabled:true,serverName:'example.invalid',cipherMethod:'',alterId:0};
  const built = Config.buildSingBoxConfig(profile,Config.createDefaultDnsPolicy(),
    Config.createDefaultTunRuntimeConfig(),single,catalog(sets),'','',[],undefined);
  assert.ok(built.valid,built.validation.errors.join(', '));
  const rules = JSON.parse(built.configJson).route.rule_set;
  const cidrs = rules.flatMap(set=>set.rules||[]).flatMap(r=>r.ip_cidr||[]);
  assert.ok(cidrs.includes('203.0.113.0/24'));
  assert.ok(cidrs.every(r=>!r.toLowerCase().includes('ffff:cb00') && !r.includes('::ffff:203.0.113')));
});
