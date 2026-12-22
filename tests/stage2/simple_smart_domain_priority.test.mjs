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
const { ProfileConfigManager: Config } = await import(ets + 'core/ProfileConfigManager.ets');
const { SplitTunnelStore } = await import(ets + 'core/SplitTunnelStore.ets');
const { InMemoryStorageBackend } = await import(ets + 'core/FileStorageBackend.ets');
const { LocalRoutePredictor } = await import(ets + 'core/LocalRoutePredictor.ets');
hooks.deregister();

const self = 'test.linkflow.fixture';
const store = new SplitTunnelStore(new InMemoryStorageBackend());
assert.equal(store.applySimpleSmartChoice(true, self).ok, true);
const active = store.resolveEffectiveSplitConfig(self);
const apps = active.trustedApplications;
assert.equal(active.valid, true);
assert.equal(active.requiresScopeConfirmation, false);
assert.deepEqual(active.enabledServiceIds, []);
const services = S.createBuiltinServiceGroups();
const profile = { profileId:'main', label:'synthetic', protocol:'trojan', server:'192.0.2.1', serverPort:443,
  credential:'placeholder', tlsEnabled:true, serverName:'node.example.invalid', cipherMethod:'', alterId:0 };
const dns = Config.createDefaultDnsPolicy();
const tun = { ...Config.createDefaultTunRuntimeConfig(), splitMode:active.mode, splitBundleNames:apps.slice().reverse() };
const base = store.getSmartRoutingSelection();
const domains = ['www.google.com','translate.googleapis.com','photosdata-pa.googleapis.com',
  'youtubei.googleapis.com','r1.googlevideo.com','www.youtube.com',
  'i.ytimg.com','chatgpt.com','auth.openai.com','cdn.oaistatic.com','files.oaiusercontent.com'];
function build(scope=tun, selection=base, extraNodes=[]) {
  const sing = Config.buildSingBoxConfig(profile, dns, scope, selection, services, '/cn.domains', '/cn.ip', extraNodes);
  assert.equal(sing.valid, true, sing.validation.errors.join(', '));
  const mini = Config.planMiniBoxRun({ profile, dns, tun:scope, selection, serviceGroups:services,
    cnDomainsPath:'/cn.domains', cnIpPath:'/cn.ip', hasExtraNodes:extraNodes.length>0, extraNodes, usesClashGroups:false });
  assert.deepEqual(mini.refusals, []);
  return { sing:JSON.parse(sing.configJson), mini:JSON.parse(mini.configJson).routing };
}
// Replay a public destination for which the resolved IP matches the domestic IP list.
// A rule before that IP or DNS check must name the host explicitly to take precedence.
function singAnswer(doc, host, dns=false) {
  const rules = dns ? doc.dns.rules : doc.route.rules;
  for (const rule of rules) {
    if (rule.rule_set?.includes('lf-cn-ip')) return dns ? rule.server : rule.outbound;
    const entries = rule.rule_set ? doc.route.rule_set.find(x=>x.tag===rule.rule_set[0])?.rules ?? [] : [rule];
    if (entries.some(r => S.matchesDomainOrSuffix(host, r.domain ?? [], r.domain_suffix ?? []))) {
      return dns ? rule.server : rule.outbound;
    }
  }
  return dns ? doc.dns.final : doc.route.final;
}
function miniAnswer(plan, host) {
  for (const rule of plan.rules) {
    if (rule.rule_set === 'cn_ip' || S.matchesDomainOrSuffix(host, rule.domains ?? [], rule.suffixes ?? [])) {
      return rule.outbound ?? rule.action;
    }
  }
  return plan.fallback;
}
test('three confirmed apps, empty manual services: core traffic and DNS keep recognized sites on the node',()=>{
  const {sing, mini} = build();
  const pack=JSON.parse(readFileSync(new URL('../resources/rawfile/rules/cn_domains.json',ets),'utf8'));
  const cnNames = pack.rules.flatMap(r=>r.domain ?? []);
  const cnSuffixes = pack.rules.flatMap(r=>r.domain_suffix ?? []);
  sing.route.rule_set.find(x=>x.tag==='lf-cn-domains').rules=pack.rules;
  Object.assign(mini.rules.find(x=>x.rule_set==='cn_domains'), {domains:cnNames,suffixes:cnSuffixes});
  for (const host of domains) {
    assert.equal(singAnswer(sing,host), 'proxy', host);
    assert.equal(singAnswer(sing,host,true), 'dns-remote', host);
    assert.equal(miniAnswer(mini,host), 'proxy',host);
  }
  assert.deepEqual(store.resolveEffectiveSplitConfig(self),active);
  assert.deepEqual(base.enabledServiceIds,[]);
  for (const host of ['notgoogle.com','youtube.com.example','other.googleapis.com','www.baidu.com','203.0.113.45']) {
    assert.equal(singAnswer(sing,host),'direct', host);
    assert.equal(singAnswer(sing,host,true),'dns-direct',host);
    assert.equal(miniAnswer(mini,host),'direct',host);
  }
});
test('other app lists, bypass, all-app and selected-sites plans keep their own fallback',()=>{
  for (const scope of [{...tun,splitBundleNames:[apps[0]]},{...tun,splitBundleNames:[...apps,'other.test']},
    {...tun,splitBundleNames:[apps[0],apps[1],apps[1]]},{...tun,splitMode:'ALL_APPS'},{...tun,splitMode:'BYPASS_LIST'}]) {
    const {sing,mini}=build(scope);
    assert.equal(singAnswer(sing,'chatgpt.com',true),'dns-direct');
    assert.equal(miniAnswer(mini,'chatgpt.com'),'direct');
  }
  const {sing, mini}=build(tun,{...base,routingPolicy:'designated_only'});
  assert.equal(singAnswer(sing,'chatgpt.com'),'direct');
  assert.equal(miniAnswer(mini,'chatgpt.com'),'direct');
});
test('manual direct, dedicated exits and the domestic domain list keep precedence',()=>{
  const pin={serviceId:'google_youtube',profileId:'backup',profileName:'Other',outboundTag:'proxy-alt',dnsServerTag:'dns-alt'};
  const {sing, mini}=build(tun,{...base,userDirectDomains:['openai.com'],userDirectExactDomains:['i.ytimg.com'],
    enabledServiceIds:['google_youtube'],serviceOutboundAssignments:[pin]},
    [{...pin,profile:{...profile,profileId:'backup',server:'192.0.2.2'}}]);
  for (const host of ['auth.openai.com','i.ytimg.com']) {
    assert.equal(singAnswer(sing,host),'direct');
    assert.equal(singAnswer(sing,host,true),'dns-direct');
    assert.equal(miniAnswer(mini,host),'direct');
  }
  assert.equal(singAnswer(sing,'music.youtube.com'),'proxy-alt');
  assert.equal(singAnswer(sing,'music.youtube.com',true),'dns-alt');
  assert.equal(miniAnswer(mini,'music.youtube.com'),'x1');
  const cn=sing.route.rule_set.find(x=>x.tag==='lf-cn-domains');
  cn.rules=[{domain_suffix:['cnfixture.google.com']}];
  mini.rules.find(x=>x.rule_set==='cn_domains').suffixes=['cnfixture.google.com'];
  assert.equal(singAnswer(sing,'cnfixture.google.com'),'direct');
  assert.equal(singAnswer(sing,'cnfixture.google.com',true),'dns-direct');
  assert.equal(miniAnswer(mini,'cnfixture.google.com'),'direct');
});
test('prediction distinguishes known sites, ordinary names and unselected apps',()=>{
  const scope=LocalRoutePredictor.fromEffectiveResolution(active);
  const predict=(host, bundleName=apps[0])=>LocalRoutePredictor.predictSingle(host,{bundleName,label:'Test'},scope,
    [{profileId:'main',name:'Primary'}],'main',services);
  for (const app of apps) assert.equal(predict('chatgpt.com',app).category,'predicted_primary_vpn');
  assert.equal(predict('other.example').category,'depends_on_dns_resolution');
  assert.equal(predict('chatgpt.com','test.other').category,'outside_app_scope');
  const pending = LocalRoutePredictor.predictSingle('chatgpt.com',{bundleName:apps[0],label:'Test'},
    {...scope,requiresScopeConfirmation:true},[{profileId:'main',name:'Primary'}],'main',services);
  assert.equal(pending.category,'blocked_unconfirmed_scope');
});
