// Synthetic cold-selection replay for LinkFlow. Run only against a trusted source tree.
// Source for offline fixtures is the published 17:45 cold-selection/replay.mjs.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { pathToFileURL } from 'node:url';

if (!process.argv[2]) throw Error('Pass the LinkFlow source root as the first argument');
const mode = process.argv[3] || '--observe';
assert(['--observe', '--check'].includes(mode));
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
const now = Date.now();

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

// Exercise the actual page entry points, down to the TCP probe boundary. Only
// use the methods listed here; ArkUI and HarmonyOS APIs don't run under Node.
const {ConnectionState} = await load('common/ProbeModels');
const {ProfileStore} = await load('core/ProfileStore');
const {LocaleManager} = await load('core/LocaleManager');
const {SMART_MAX_RUNNABLE_CHECKS} = await load('core/SmartNodeSelector');
const {BatchLatencyTestCoordinator: Batch} = await load('core/BatchLatencyTestCoordinator');
const profilePath = join(root,'pages/Index.ets');
const controllerPath = join(root,'core/ConnectionController.ets');
const pageText = readFileSync(profilePath,'utf8');
const ctlText = readFileSync(controllerPath,'utf8');
const method = (text,name) => {
  const start = text.search(new RegExp('^  (?:public|private) (?:async )?'+name+'\\(','m'));
  assert(start>=0, 'Missing method '+name);
  const end = text.indexOf('\n  }',start);
  assert(end>=0);
  return text.slice(start,end+4);
};
function bind(text,names,env){
  const ts='class Page {\n'+names.map(n=>method(text,n)).join('\n')+'\n}';
  const body=stripTypeScriptTypes(ts,{mode:'transform'});
  return new Function(...Object.keys(env),'"use strict";\n'+body+'; return Page;')(...Object.values(env));
}
const tracing={};
const controllerEnv = {ProfileConfigManager:PCM,SplitTunnelMode};
const ctlMethods=['buildFormalTunConfig','buildSmartRoutingSelection','bindingsMatch','currentRuleSource','previewMiniBoxRun'];
if(ctlText.includes('public previewMiniBoxCandidateScope(')) ctlMethods.push('previewMiniBoxCandidateScope');
const Ctrl=bind(ctlText,ctlMethods,controllerEnv);
const pageMethods=['handleStartSmartPick','handleSmartPickFastestNode','miniCandidateError','miniRunnableGate','miniPickError','hasActiveClashRoutingGroup','resolveExtraOutboundsForSplit','collectDedicatedBindingProfileIds','realSamplesFor','isConnectionStateBusyForProfileMutation'];
if(pageText.includes('private miniPickScope('))pageMethods.push('miniPickScope');
const NativeCoreAdapter={
  probeCoreLibrary:()=>({version:'[mini-box/1]'}),
  checkConfig:json=>{
    const n=JSON.parse(json).outbounds?.length ?? 0;
    tracing.native.push(n);
    return {valid:n<=8};
  }
};
const ProfileLatencyService={
 async probeTcpEndpoint(server){
  const rank=Number(server.split('.').at(-1));
  assert(server==='198.51.100.'+rank && rank>=1 && rank<=100);
  const id=node(rank).profileId;
  tracing.probed.push(id);
  ++tracing.busy; tracing.peak=Math.max(tracing.busy,tracing.peak);
  await Promise.resolve();
  --tracing.busy;
  return {ok:true,latencyMs:30+rank*5,detail:''};
 }
};
const Page=bind(pageText,pageMethods,{SmartNodeSelector:SNS,FastestNodePicker:FNP,SMART_MAX_RUNNABLE_CHECKS,ConnectionState,LocaleManager,ProfileStore,ProfileConfigManager:PCM,NativeCoreAdapter,ProfileLatencyService});
function splitFor(spec){
  const {selection:s}=spec.config;
  const bindings=s.serviceOutboundAssignments.map(x=>({...x,outboundTag:SRR.buildOutboundTagForProfile(x.profileId),dnsServerTag:SRR.buildDnsTagForProfile(x.profileId)}));
  return {...s,mode:SplitTunnelMode.ALLOW_LIST,trustedApplications:['com.example.browser'],valid:true,requiresScopeConfirmation:false,serviceNodeBindings:bindings,rawServiceNodeBindingKeys:bindings.map(b=>b.serviceId+'='+b.profileId)};
}
const sorted=serviceIds.slice().sort();
const first=items.find(x=>x.id===sorted[0]), shadow=items.find(x=>x.id===sorted[9]);
const initialShadow=structuredClone(shadow);
function setupShadow(how){
  Object.assign(shadow,structuredClone(initialShadow));
  if(!['full','partial'].includes(how))return;
  shadow.domains=first.domains.slice();
  shadow.domainSuffixes=first.domainSuffixes.slice();
  shadow.ipCidrs=[];
  if(how==='partial')shadow.domains.push('dedicated.partial.example');
}
const rows=[];
async function scenario({size,rank,n,overlap='none',kind,history='cold',lang='en',pinned=false,offline=false,running=false,subset=false}){
  const group=kind!=='global', low=kind==='group-power';
  setupShadow(overlap);
  const profiles=Array.from({length:size},(_,i)=>node(i+1)), ids=profiles.map(p=>p.profileId);
  const map=new Map(profiles.map(p=>[p.profileId,p]));
  const assigned=profiles.slice(rank-1,rank-1+n);
  if(overlap==='duplicate')assigned[9]=assigned[0];
  const spec=selection(assigned,sorted);
  const realIds=(overlap==='full'||overlap==='duplicate')?spec.ids.slice(0,9):spec.ids;
  const live=splitFor(spec);
  const draft=running?splitFor(selection(profiles.slice(0,8),sorted)):live;
  const inputIds=subset?ids.slice(0,rank-1):ids;
  const current=ids.at(-1);
  let selected=current,decision=null;
  Object.assign(tracing,{busy:0,peak:0,probed:[],native:[]});
  const checked=[],reads=[],writes=[],plans=[];
  const metadatas=profiles.map(meta);
  if(history!=='cold'){
    const when=now-(history==='stale'?48*3600e3:1000);
    for(let i=0;i<metadatas.length;i++)Object.assign(metadatas[i],{lastVerifiedCheckedAtMs:when,lastVerifiedLatencyMs:33+i*5,lastLatencyCheckedAtMs:when,lastLatencySource:'tunnel_verified',lastLatencyReachable:true});
  }
  const index=new Map(metadatas.map(m=>[m.profileId,m]));
  const store={
   getProfileMeta:id=>index.get(id)??null,
   resolveProfileForConnect(id){ reads.push(id);return {ok:map.has(id),profile:map.get(id)??null,errorMessage:''}; },
   resolveExtraProfilesForRouting:ProfileStore.prototype.resolveExtraProfilesForRouting,
   listProfiles:()=>metadatas,
   getSelectedProfileId:()=>selected,
   selectProfile(id){ selected=id; return true; },
   recordTcpLatencyCheckResult(id){writes.push(id);return true;}
  };
  const controller=Object.assign(new Ctrl(),{
   getStateSnapshot:()=>({state:running?ConnectionState.CONNECTED:ConnectionState.DISCONNECTED}),
   isPhysicalNetworkAvailable:()=>!offline,
   getVerifyEpoch:()=>1,
   rulePackManager:{getStatus:()=>({activeDirPath:''}),getActiveSlotGeneration:()=>1,getServiceGroups:()=>services,getActiveCnDomainsPath:()=>'',getActiveCnIpPath:()=>''},
   sessionRuleSource:running?{serviceGroups:services,cnDomainsPath:'',cnIpPath:'',generation:1}:null
  });
  const batch=new Batch(3);
  const originalBatch=batch.runBatch.bind(batch);
  batch.runBatch=async function(targets,...args){
    plans.push(...targets.map(t=>t.profileId));
    return originalBatch(targets,...args);
  };
  const coordinator=new Coordinator(batch);
  const originalCoord=coordinator.runSmartSelection.bind(coordinator);
  coordinator.runSmartSelection=async function(...args){
    assert.equal(args[0].candidates.length,size);
    decision=await originalCoord(...args);
    return decision;
  };
  const session={splitResolution:live,mtu:1400,acceptIpv6:false,dnsPolicy:spec.config.dns,dedicatedProfileIds:spec.ids};
  const blank=()=>{};
  const p=Object.assign(new Page(),{
   controller,profileStore:store,
   splitStore:{resolveEffectiveSplitConfig:()=>draft},
   probeService:{getSelfBundleName:()=>'com.example.linkflow'},
   settingsSnap:{useMiniBox:true,mtu:1400,ipv6DualStackEnabled:false,lowPowerModeEnabled:low},
   failoverSettings:{pinned},clashGroupsDoc:{activeGroupId:'',activeSourceId:''},
   getLocalizedBundle:()=>LocaleManager.getBundle(lang),getResolvedLocale:()=>lang,
   connState:controller.getStateSnapshot().state,lastFailoverBlueprint:running?session:null,
   batchLatencyCoordinator:batch,smartNodeCoordinator:coordinator,
   activeSmartPickUiToken:0,activeBatchLatencyUiToken:0,activeSmartPickToken:0,
   batchLatencyRunning:false,smartPickRunning:false,checkingLatencyProfileId:'',
   isPhysicalOnline:!offline,profileNameOf:id=>id,
   refreshProfilesView:blank,syncRuntimeAndRefreshUi:blank,refreshNodeFailoverLists:blank,
   updateQuickSurfaceStatusText:blank,refreshNodeFailoverView:blank,
   nodeQualityStore:null,nodeFailoverPolicy:{onManualSelect:blank},
   verifyFailoverPreservedBlueprint:()=>({ok:true,blueprint:session,extraRes:{entries:[]}}),
   async switchProfileWithRollback(id){
     selected=id;
     return {ok:true,switched:true,activeProfileId:id};
   }
  });
  const checkedFn=p.miniPickError.bind(p);
  p.miniPickError=(id,...args)=>{checked.push(id); return checkedFn(id,...args);};
  if(group)await p.handleStartSmartPick(inputIds,'synthetic');
  else await p.handleSmartPickFastestNode();

  // Oracle affects assertions only. Page saw the entire input, including nodes before the first usable one.
  const eligible=id=>realIds.length<=8||(realIds.length===9&&realIds.includes(id));
  const noWork=pinned||offline||realIds.length>9||subset;
  const cap=group?(low?12:40):size;
  const expected=noWork||(!group&&history==='fresh')?0:Math.min(cap,realIds.length<=8?size:9);
  const expectedId=noWork?current:realIds.length===9?realIds[0]:ids[0];
  const wasted=tracing.probed.filter(id=>!eligible(id)).length;
  const badReads=reads.filter(id=>!eligible(id)&&!spec.ids.includes(id)).length;
  const even=arr=>JSON.stringify(arr.slice().sort())===JSON.stringify(tracing.probed.slice().sort());
  const message=p.profileBannerText ?? '';
  const actionable = subset ? {'zh-Hans':/改用已指定给服务的节点/,'zh-Hant':/改用已指定給服務的節點/,en:/already assigned to a service/i}
    : realIds.length>9 ? {'zh-Hans':/减少.*节点/,'zh-Hant':/減少.*節點/,en:/fewer.*nodes/i} : null;
  const wordingOK = !actionable || (actionable[lang].test(message) &&
    !/N[0-9]+|synthetic|198[.]51[.]|example[.]test|proxy_node_|dns_node_|sub_1|too_many_exits|exit_limit/.test(message));
  const ok=wordingOK&&tracing.probed.length===expected&&!wasted&&!badReads&&checked.length<=8&&selected===expectedId&&
    (!noWork||(checked.length===0&&reads.length===0))&&(!noWork||!tracing.native.length)&&
    (noWork||(tracing.native.length===1&&tracing.native[0]===8))&&tracing.peak<=3&&even(plans)&&even(writes)&&
    new Set(tracing.probed).size===expected&&checked.every(eligible);
  const result={scenario:'page',size,rank,n,overlap,kind,history,lang,pinned,offline,running,subset,
    probes:tracing.probed.length,expected,wasted,badReads,checked,selected,expectedId,
    planned:plans.length,written:writes.length,peak:tracing.peak,exits:tracing.native,
    blocked:decision?.blockedReasonCode??null,wordingOK,pass:ok};
  if(noWork||!ok)result.message=message;
  rows.push(result);
}
for(const [size,rank] of [[30,15],[100,41]]){
  for(const kind of ['global','group-normal','group-power']){
   for(const n of [8,9,10])await scenario({size,rank,n,kind});
   for(const overlap of ['full','partial','duplicate'])await scenario({size,rank,n:10,kind,overlap});
   for(const history of ['fresh','stale'])await scenario({size,rank,n:9,kind,history});
   await scenario({size,rank,n:9,kind,pinned:true});
   await scenario({size,rank,n:9,kind,offline:true});
   await scenario({size,rank,n:9,kind,running:true});
  }
}
for(const lang of ['zh-Hans','zh-Hant','en'])for(const kind of ['global','group-normal','group-power']){
  await scenario({size:100,rank:41,n:10,kind,lang,running:true});
  if(kind!=='global')await scenario({size:100,rank:41,n:9,kind,lang,subset:true});
}
setupShadow('full');
const nodes=Array.from({length:10},(_,i)=>node(i+1));
const spec=selection(nodes,sorted);
for(const [role,candidate] of [['outside',node(11)],['shadowed',nodes[9]],['winner',nodes[0]]]){
 const plan=spec.plan(candidate);
 const extras=plan.configJson?JSON.parse(plan.configJson).outbounds?.length:null;
 const eligible=plan.exitLimitNodes?.slice().sort()??[];
 const ok=role==='winner'?!plan.refusals.length&&extras===8:
   plan.refusals.length===1&&plan.refusals[0]==='exit_limit'&&!plan.configJson&&
   JSON.stringify(eligible)===JSON.stringify(spec.ids.slice(0,9).sort());
 rows.push({scenario:'shadow',role,refusals:plan.refusals,eligible,extras,pass:ok});
}
process.stdout.write(JSON.stringify(rows,null,2)+'\n');
console.error('Passed',rows.filter(r=>r.pass).length,'of',rows.length);
if(mode==='--check'&&rows.some(r=>!r.pass))process.exitCode=1;
