// Node 24. Usage: node --disable-warning=ExperimentalWarning routing-round7.mjs <source-root>
// No USB, network, persisted settings, real node data, third party modules or file writes.
// Executes trusted LinkFlow ArkTS modules via in-memory type stripping. This is NOT a sing-box runtime test.
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { stripTypeScriptTypes, registerHooks } from 'node:module';
import { createHash, randomUUID } from 'node:crypto';
import { BlockList, isIP } from 'node:net';
import assert from 'node:assert/strict';

if (!process.argv[2]) throw Error('Expected a LinkFlow source directory');
const base = path.resolve(process.argv[2], 'app/entry/src/main');
const raw = n => fs.readFileSync(path.join(base,'resources/rawfile/rules',n),'utf8');
const load = n => JSON.parse(raw(n));
const sha = x => createHash('sha256').update(x).digest('hex');
const manifest = load('manifest.json');
for (const f of manifest.files) assert.equal(sha(raw(f.name)),f.sha256,'Rule pack integrity');
const dir = path.join(base,'ets') + path.sep;
const used = new Map();
const hooks = registerHooks({
  resolve(specifier, context, next) {
    if (specifier.startsWith('.') && context.parentURL?.endsWith('.ets')) {
      const url = new URL(specifier+'.ets',context.parentURL);
      assert(fileURLToPath(url).startsWith(dir));
      return {url:url.href,shortCircuit:true};
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (!url.endsWith('.ets')) return next(url,context);
    const f = fileURLToPath(url);
    assert(f.startsWith(dir));
    const text = fs.readFileSync(f,'utf8');
    used.set(path.relative(dir,f).split(path.sep).join('/'),sha(text));
    return {format:'module',source:stripTypeScriptTypes(text,{mode:'transform'}),shortCircuit:true};
  }
});
const core = n => import(pathToFileURL(path.join(dir,'core',n+'.ets')).href);
const {SplitTunnelStore:Store} = await core('SplitTunnelStore');
const {InMemoryStorageBackend:Storage} = await core('FileStorageBackend');
const {SmartRoutingRules:Rules} = await core('SmartRoutingRules');
const {ProfileConfigManager:Manager} = await core('ProfileConfigManager');
hooks.deregister();

const svc = load('service_groups.json');
const cn = load('cn_domains.json').rules;
const ip = load('cn_ip.json').rules;
const cnFull = cn.flatMap(r=>r.domain||[]);
const cnSuffix = cn.flatMap(r=>r.domain_suffix||[]);
const cnCidr = ip.flatMap(r=>r.ip_cidr||[]);
const self = 'com.linkflow.harmonyos.probe', browser = 'com.huawei.hmos.browser';
const idA='synthetic-a', idB='synthetic-b';
const tag = id=>Rules.buildOutboundTagForProfile(id);
const dns = id=>Rules.buildDnsTagForProfile(id);
const profile = id=>({
  profileId:id,label:id,protocol:'vless',server:id+'.invalid',serverPort:443,
  credential:randomUUID(),tlsEnabled:true,serverName:id+'.invalid',
  cipherMethod:'aes-128-gcm',alterId:0
});
const profileA = profile(idA), profileB = profile(idB);
const extraB = {profileId:idB,profile:profileB,outboundTag:tag(idB),dnsServerTag:dns(idB)};
const names = new Map([['proxy','A'],['direct','D'],[tag(idA),'A'],[tag(idB),'B'],
  ['dns-remote','A'],['dns-direct','D'],[dns(idA),'A'],[dns(idB),'B']]);
function alias(k) {assert(names.has(k),'Unrecognized route or DNS tag');return names.get(k);}
const report = {
  baseline:'00e08c3c2d5f3228ad393b79952d9b58115d6aab',
  inputDigest:sha(JSON.stringify([...used.entries(),['manifest',sha(raw('manifest.json'))]].sort())),
  pack:manifest.packVersion,sha256Checked:manifest.files.length,
  limits:'Offline ArkTS and first-match replay of generated JSON. No native sing-box, device or traffic. Hosts and IPs evaluated separately, assuming host is known. Default fallback cases use one synthetic non-CN answer. Additional DNS vectors use one synthetic A or AAAA answer. No live DNS answers or packet sniffing.',
  legend:'D = direct, A = primary, B = pinned. Host groups show observed route and DNS path (route/DNS if different). IP-only checks exclude DNS. AD means remote evaluation via A followed by a DNS query via D. The actual direct resolver reply is unknown.',
  summary:{cases:0,targets:0,domainDnsChecks:0,scopeVerified:0,validationPasses:0},
  search:{},cases:[],differences:[],dnsResponseVectors:[]
};
const stats=report.summary;
report.sameInputsAsBaseline=report.inputDigest==='140995c9e3a3d0aa011051d707196a1f73d0bb0cccf22900af4c13e4c15222e9';
const out=report.differences;
const fresh=(mem=new Storage())=>new Store(mem,svc);
const info=s=>s.resolveEffectiveSplitConfig(self);
const confirm=s=>s.setScopeExpansionConfirmed(true,self);
const find=(s,q)=>s.searchCatalogApps(q,'all')[0]?.candidate;
const app=(s,q)=>find(s,q).stableId;
const pin=(s,q,id=idB)=>assert(s.setAppTargetNode(app(s,q),id,id,self).ok);
const rule=(s,q,mode='force_vpn')=>assert(s.setAppException(app(s,q),mode,self).ok);
function setup(mode,mem) {
  const s=fresh(mem);
  if(mode==='auto') assert(s.applyOneTapSmartCnDirect(self).ok);
  else assert(s.setRoutingPolicy('designated_only',self).ok);
  confirm(s);
  return s;
}
function compile(s) {
  const r=info(s);
  assert(r.valid && !r.requiresScopeConfirmation,'Unconfirmed configuration');
  assert.equal(r.mode,'ALLOW_LIST');
  assert.deepEqual(r.trustedApplications,[browser]);
  assert.equal(r.blockedApplications.length,0);
  stats.scopeVerified++;
  // Match ConnectionController.ets including enabledServiceIds (not expanded dependencies).
  const selection={
    routingPolicy:r.routingPolicy, enabledServiceIds:r.enabledServiceIds,
    userDirectDomains:r.userDirectDomains,userProxyDomains:r.userProxyDomains,enableIpv6Rules:true,
    serviceOutboundAssignments:r.serviceNodeBindings
  };
  const extras=r.serviceNodeBindings.some(b=>b.profileId===idB)?[extraB]:[];
  const tun={tunAddressCidr:'10.88.0.2/24',mtu:1400,stack:'gvisor',splitMode:r.mode,splitBundleNames:r.trustedApplications};
  const built=Manager.buildSingBoxConfig(profileA,Manager.createDefaultDnsPolicy(),tun,
    selection,svc,'cn_domains.json','cn_ip.json',extras);
  assert(built.valid && Manager.validateConfigJson(built.configJson).valid,'ArkTS config validation failed');
  stats.validationPasses++;
  const cfg=JSON.parse(built.configJson);
  for(const server of cfg.dns.servers) {
    if(server.tag==='dns-bootstrap') continue;
    assert.equal(alias(server.tag),alias(server.detour??'direct'),'Resolver path mismatch');
  }
  const sets=new Map(cfg.route.rule_set.map(r=>[r.tag,r.type==='inline'?r.rules:load(r.path).rules]));
  return {cfg,sets,selection};
}
// Independent replay of the emitted rule order, not a call to SmartRoutingRules for the verdict.
const ipLists = new WeakMap();
function inBlock(addr,cidrs) {
  if(!ipLists.has(cidrs)) {
    const list=new BlockList();
    for (const cidr of cidrs) {
      const [net,bits]=cidr.split('/');
      list.addSubnet(net,Number(bits),isIP(net)===4?'ipv4':'ipv6');
    }
    ipLists.set(cidrs,list);
  }
  return ipLists.get(cidrs).check(addr,isIP(addr)===4?'ipv4':'ipv6');
}
const privateRanges=['10.0.0.0/8','192.168.0.0/16','172.16.0.0/12','fc00::/7'];
function match(x,r,sets) {
  const ip=isIP(x);
  if (r.rule_set) return r.rule_set.some(t=>sets.get(t).some(part=>match(x,part,sets)));
  if (ip) return (r.ip_is_private && inBlock(x,privateRanges)) || (r.ip_cidr && inBlock(x,r.ip_cidr));
  if (r.domain?.includes(x)) return true;
  return r.domain_suffix?.some(s=>x===s || x.endsWith('.'+s));
}
function first(x,block,field,sets) {
  const idx=block.rules.findIndex(r=>r[field] && match(x,r,sets));
  return alias(idx<0?block.final:block.rules[idx][field]);
}
// Independent replay of the policy emitted by this build for one synthetic DNS result.
// A first evaluate action is not terminal. A match_response rule is evaluated against
// the synthetic answer, not against the queried domain. No live DNS traffic is sent.
function dnsPath(x,block,sets,answer='192.0.2.9') {
  const queries=[];
  let evaluated=false;
  for(const r of block.rules){
    if(r.action==='evaluate') {
      assert(!evaluated && !r.rule_set && !r.match_response && !r.domain_suffix);
      evaluated=true;
      queries.push(alias(r.server));
      continue;
    }
    if(r.action==='respond') {
      assert(evaluated && !r.rule_set && !r.match_response);
      return queries.join('');
    }
    assert.equal(r.action,'route');
    if(r.match_response)assert(evaluated && isIP(answer));
    if(!match(r.match_response?answer:x,r,sets))continue;
    queries.push(alias(r.server));
    return queries.join('');
  }
  assert(!evaluated,'Unconsumed DNS evaluation');
  return alias(block.final);
}
function checkSyntheticDns(title,cfg,sets) {
  // These test addresses are constants used by offline logic only. They do not
  // represent actual addresses of a website or an authorized proxy node.
  const automatic=title.startsWith('auto');
  const dedicated=title.endsWith('-all-pinned-B')?'B':null;
  const tests=[
    ['www.baidu.com','D'],['weixin.qq.com','D'],['im.qq.com','D'],
    ['www.facebook.com',dedicated],['x.com',dedicated],['www.whatsapp.com',dedicated],
    ['httpbin.org',null],['fallback.example.invalid',null]
  ];
  const vectors=[['CN4','1.1.8.1',true],['CN6','2001:250::1',true],['other4','192.0.2.9',false],['other6','2001:db8::1',false]];
  for (const [x,explicit] of tests) {
    const paths={};
    for(const [key,answer,cn] of vectors) {
      assert.equal(inBlock(answer,cnCidr),cn);
      const expected=explicit??(automatic?(cn?'AD':'A'):'D');
      paths[key]=dnsPath(x,cfg.dns,sets,answer);
      assert.equal(paths[key],expected,title+' '+x+' '+key);
    }
    report.dnsResponseVectors.push({title,x,paths});
  }
}
function order(block,key) {
  return block.rules.map(r=>{
    if(!r[key]) return r.action;
    if(r.action==='evaluate')return 'evaluate→'+alias(r[key]);
    if(r.match_response)return 'match_response('+r.rule_set.join('+')+')→'+alias(r[key]);
    const label=r.rule_set?.join('+')??(r.ip_is_private?'private':r.domain_suffix.join('|'));
    return label+'→'+alias(r[key]);
  }).concat('final→'+alias(block.final));
}
function run(title,s,expected,details=false) {
  const {cfg,sets,selection}=compile(s);
  const item={title,policy:selection.routingPolicy,outbounds:cfg.outbounds.map(o=>alias(o.tag)),groups:{}};
  if(selection.serviceOutboundAssignments.length) {
    item.pins=Object.fromEntries(selection.serviceOutboundAssignments.map(a=>[a.serviceId,alias(a.outboundTag)]));
  }
  if(title.endsWith('-all-pinned-B')||title.endsWith('-baseline'))checkSyntheticDns(title,cfg,sets);
  if(details){
    item.routeOrder=order(cfg.route,'outbound');
    item.dnsOrder=order(cfg.dns,'server');
  }
  for(const [expect,targets] of Object.entries(expected)) for(const x of targets) {
    stats.targets++;
    const route=first(x,cfg.route,'outbound',sets);
    const resolver=isIP(x)?null:dnsPath(x,cfg.dns,sets);
    if(resolver) stats.domainDnsChecks++;
    const verdict=resolver && route!==resolver?route+'/'+resolver:route;
    (item.groups[verdict]??=[]).push(x);
    const ev=Rules.evaluateTarget(x,selection,svc,cnFull,cnSuffix,cnCidr);
    const ark=alias(ev.outboundTag),ad=resolver?alias(ev.dnsServerTag):null;
    if(verdict!==expect || route!==ark || resolver!==ad)
      out.push({title,x,expect,route,resolver,ark,arkDns:ad,layer:ev.priorityLayer});
  }
  report.cases.push(item); stats.cases++;
  return item;
}

const facebook=['facebook.com','www.facebook.com','m.facebook.com','connect.facebook.net','fb.com','fb.me','scontent.xx.fbcdn.net','www.fbsbx.com'];
const twitter=['x.com','api.x.com','twitter.com','mobile.twitter.com','t.co','pbs.twimg.com','video.twimg.com','tweetdeck.com','twttr.com'];
const whatsapp=['web.whatsapp.com','www.whatsapp.com','wa.me','g.whatsapp.net','media.whatsapp.net'];
const all=[...facebook,...twitter,...whatsapp];
const domestic=['www.baidu.com','weixin.qq.com','im.qq.com','www.taobao.com','4.ipw.cn','consumer.huawei.com','1.1.8.1'];
const lan=['printer.local','192.168.1.1','fd00::1'];
const other=['www.google.com','chatgpt.com','www.reddit.com','www.instagram.com','www.messenger.com','meta.com','signal.org','grok.com','x.ai'];
const misses=['fb.watch','wa.link','twitpic.com','notfacebook.com','nottwitter.com','notx.com','notwhatsapp.net','x.com.example.invalid','facebook.com.example.invalid','example.invalid'];
const picked=['Facebook','X','WhatsApp'];
{
  const s=fresh();
  const entries=s.getAppSearchEngine().getAllCandidates();
  report.search.total=entries.length;
  report.search.verified=entries.filter(c=>c.identityStatus==='device_verified').map(c=>c.name);
  report.search.firstMatches={};
  for(const q of ['Facebook','臉書','ＦＢ','X','Ｘ','推特','Twitter','WhatsApp','WA','WhatsApp Web','WhatsApp Business','Messenger','Signal Messenger','微信','QQ']){
    const c=find(s,q);
    report.search.firstMatches[q]=c?[c.name,...c.linkedServiceIds]:null;
  }
  report.search.rejectedPins=['微信','QQ','华为浏览器'].filter(q=>!s.setAppTargetNode(app(s,q),idB,idB,self).ok);
}
for(const mode of ['auto','selected']){
  const mem=new Storage(), s=setup(mode,mem);
  const fallback=mode==='auto'?'A':'D';
  const baseTargets={D:[...domestic,...lan]};
  baseTargets[fallback]=[...(baseTargets[fallback]??[]),...all,...other,...misses];
  run(mode+'-baseline',s,baseTargets);
  for(const q of picked)pin(s,q);
  const pending=info(s);
  assert(!pending.valid && pending.requiresScopeConfirmation,'New services require consent');
  confirm(s);
  const selected={D:[...domestic,...lan,...(mode==='selected'?[...other,...misses]:[])],B:all};
  if(mode==='auto')selected.A=[...other,...misses];
  run(mode+'-all-pinned-B',s,selected,true);
  const restored=fresh(mem);
  run(mode+'-reloaded',restored,{B:['facebook.com','x.com','web.whatsapp.com'],D:['weixin.qq.com']});
  for(const q of picked)pin(restored,q,'');
  const toA=run(mode+'-clear-pin-keep-service',fresh(mem),{A:['facebook.com','x.com','web.whatsapp.com'],D:['weixin.qq.com']});
  assert(!toA.outbounds.includes('B'));
  for(const q of picked)rule(restored,q,'auto');
  const after=fresh(mem);
  const cleaned=run(mode+'-remove-exceptions-reloaded',after,{[fallback]:['facebook.com','x.com','web.whatsapp.com']});
  cleaned.leftBindings=info(after).serviceNodeBindings.length;
  cleaned.leftServices=info(after).effectiveServiceIds.filter(id=>['facebook_core','x_twitter_core','whatsapp_core'].includes(id));
}
for(const q of picked) {
  const s=setup('selected');
  pin(s,q); confirm(s);
  const primary=q==='Facebook'?facebook:q==='X'?twitter:whatsapp;
  run(q+'-only',s,{B:primary,D:[...all.filter(x=>!primary.includes(x)),...other,...domestic]});
}
{
  const s=setup('auto');
  for(const q of picked)pin(s,q);
  assert(s.addUserDomainException('facebook.com','direct',self).ok);
  assert(s.addUserDomainException('x.com','proxy',self).ok);
  assert(s.addUserDomainException('web.whatsapp.com','direct',self).ok);
  confirm(s);
  run('manual-overrides-B',s,{
    D:['m.facebook.com','web.whatsapp.com','www.baidu.com'],
    A:['x.com','api.x.com','www.google.com'],
    B:['twitter.com','wa.me','www.whatsapp.com','scontent.xx.fbcdn.net']
  },true);
}
{
  const mem=new Storage(),s=setup('selected',mem);
  pin(s,'WhatsApp');confirm(s);
  pin(s,'Facebook');pin(s,'X');
  assert(!info(s).valid && info(s).requiresScopeConfirmation);
  s.cancelPendingScopeExpansion();
  const next=fresh(mem);
  run('cancel-new-pins-preserve-confirmed',next,{B:['web.whatsapp.com'],D:['facebook.com','x.com']});
  assert(next.setRoutingPolicy('global_proxy',self).ok);
  assert(info(next).requiresScopeConfirmation);
  next.cancelPendingScopeExpansion();
  rule(next,'WhatsApp','auto');
  const z=fresh(mem);
  const result=run('cancel-expanded-policy-then-auto',z,{D:['web.whatsapp.com','wa.me','facebook.com','x.com']});
  result.leftBindings=info(z).serviceNodeBindings.length;
  result.leftServices=info(z).effectiveServiceIds;
}
{
  const s=setup('selected');
  pin(s,'Facebook',idA);pin(s,'X');rule(s,'WhatsApp');confirm(s);
  run('mixed-A-B',s,{A:[...facebook,...whatsapp],B:twitter,D:domestic});
}
{
  const mem=new Storage(),s=setup('selected',mem);
  assert(s.toggleServiceItem('facebook_core',true,self).ok);
  confirm(s);
  pin(s,'Facebook');pin(s,'X');pin(s,'WhatsApp');confirm(s);
  const z=fresh(mem);
  const removed=z.clearDeletedProfileAssignments([idB],self);
  const deleted=run('delete-B-services-stay-enabled',fresh(mem),{A:['www.facebook.com','x.com','wa.me'],D:['weixin.qq.com','twitter.com.example.invalid']});
  deleted.cleared=removed.sort();
  for(const q of picked)rule(z,q,'auto');
  run('keep-only-original-manual-service',fresh(mem),{A:['www.facebook.com'],D:['x.com','wa.me','weixin.qq.com']});
}
{
  const s=setup('selected');
  pin(s,'Messenger');confirm(s);
  run('messenger-only-shared-asset',s,{B:['messenger.com','m.me','static.xx.fbcdn.net'],D:['www.facebook.com','scontent.xx.fbcdn.net','www.instagram.com','web.whatsapp.com','signal.org']});
}
for(const service of ['Facebook','Messenger']) {
  const s=setup('selected');
  const pinned='Facebook'===service?'Messenger':'Facebook';
  pin(s,service,idA);pin(s,pinned,idB);confirm(s);
  const fb=['www.facebook.com','scontent.xx.fbcdn.net'];
  const im=['www.messenger.com','m.me'];
  // A host shared by two services cannot be attributed to a specific caller by name alone.
  // Here both claims exist. The check expects the first emitted dedicated B rule, not intent.
  run('shared-CDN-'+pinned+'-B',s,{
    A:service==='Facebook'?fb:im,B:[...(pinned==='Facebook'?fb:im),'static.xx.fbcdn.net'],
    D:['www.instagram.com','web.whatsapp.com']
  });
}
stats.uniqueTargets=new Set(report.cases.flatMap(c=>Object.values(c.groups).flat())).size;
stats.expectedPathMismatches=out.filter(d=>d.route!==d.expect || (d.resolver && d.resolver!==d.expect)).length;
stats.arkPredictionMismatches=out.filter(d=>d.route!==d.ark || d.resolver!==d.arkDns).length;
stats.syntheticDnsChecks=report.dnsResponseVectors.reduce((n,a)=>n+Object.keys(a.paths).length,0);
// SHA-256 of case names and route/DNS groupings from the r2 companion report.
report.pathGroupsDigest=sha(JSON.stringify(report.cases.map(c=>[c.title,c.groups])));
report.samePathGroupsAsR2=report.pathGroupsDigest==='08fbc6ba37a78af0e8b55bda2ea695f11da9fab3bb6f579045b3f0344152bdfc';
console.log(JSON.stringify(report,null,2));
