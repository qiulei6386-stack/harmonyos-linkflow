import {test,after} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync,readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {stripTypeScriptTypes} from 'node:module';
import vm from 'node:vm';

const root=fileURLToPath(new URL('../../app/entry/src/main/ets/',import.meta.url));
const temp=mkdtempSync(join(tmpdir(),'lf-core-choice-'));
after(()=>rmSync(temp,{recursive:true,force:true}));
const seen=new Set();
function compile(rel){
  if (seen.has(rel))return;
  seen.add(rel);
  let js=stripTypeScriptTypes(readFileSync(join(root,rel+'.ets'),'utf8'),{mode:'transform'});
  js=js.replace(/from (['"])(\.[^'"]+)\1/g,(_,q,child)=>{
    compile(join(dirname(rel),child));
    return 'from '+q+child+'.mjs'+q;
  });
  mkdirSync(join(temp,dirname(rel)),{recursive:true});
  writeFileSync(join(temp,rel+'.mjs'),js);
}
async function load(rel){
  compile(rel);
  return import(pathToFileURL(join(temp,rel+'.mjs')).href);
}

const {AppSettingsStore}=await load('core/AppSettingsStore');
const {ProfileConfigManager:P}=await load('core/ProfileConfigManager');
const {InMemoryStorageBackend}=await load('core/FileStorageBackend');
const {ConnectionState,SplitTunnelMode}=await load('common/ProbeModels');
const {SplitScopeFingerprint}=await load('common/SplitScopeFingerprint');
const {SmartRoutingRules}=await load('core/SmartRoutingRules');
const {ProfileStore}=await load('core/ProfileStore');
const {SplitTunnelStore}=await load('core/SplitTunnelStore');
// Use real controller methods without constructing HarmonyOS system services.
const controllerSource=stripTypeScriptTypes(readFileSync(join(root,'core/ConnectionController.ets'),'utf8'),{mode:'strip'})
  .replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+/gm,'');
const Controller=vm.runInNewContext(controllerSource+'\nConnectionController',{
  ProfileConfigManager:P,SplitScopeFingerprint,SplitTunnelMode,SmartRoutingRules,ConnectionState
});
const node={protocol:'trojan',credential:'fixture',serverName:'proxy.invalid',server:'192.0.2.1',serverPort:443,
  tlsEnabled:true,profileId:'offline',label:'fixture',cipherMethod:'',alterId:0};
const policy={mode:SplitTunnelMode.ALLOW_LIST,trustedApplications:['com.huawei.hmos.browser'],blockedApplications:[],
  routingPolicy:'global_proxy',enabledServiceIds:[],userDirectDomains:[],userProxyDomains:[], enableIpv6Rules:false};
const dns=P.createDefaultDnsPolicy(), tun=P.createDefaultTunRuntimeConfig();
test('mini-box choice survives cold start, local writes roll back, backups cannot opt in',()=>{
  const memory=new InMemoryStorageBackend();
  const s=new AppSettingsStore(memory);
  assert.equal(s.getSnapshot().useMiniBox,false);
  s.restoreSnapshot({...s.getSnapshot(),useMiniBox:true});
  assert.equal(s.getSnapshot().useMiniBox,false);
  assert.ok(s.selectMiniBox(true).ok);
  assert.ok(new AppSettingsStore(memory).getSnapshot().useMiniBox);
  memory.failWrites=true;
  assert.equal(s.selectMiniBox(false).ok,false);
  assert.ok(s.getSnapshot().useMiniBox);
  memory.failWrites=false;
  assert.equal(s.selectMiniBox(false).snapshot.useMiniBox,false);
});
test('mini-box builds a distinct envelope while preserving tunnel MTU and IPv6 parity',()=>{
  for (const acceptIpv6 of [true,false]){
    const cfg=P.buildMiniBoxConfig(node,dns,{...tun,acceptIpv6},policy,false);
    assert.equal(JSON.parse(cfg).linkflow_core,'mini-box');
    assert.equal(JSON.parse(cfg).outbounds,undefined);
    assert.ok(P.validateMtuAlignment(1400,cfg).valid);
    assert.ok(P.validateIpv6Alignment(acceptIpv6,cfg).valid);
    assert.equal(P.validateConfigJson(cfg).valid,false);
  }
});
test('unsupported nodes, rules and options never degrade to a different route',()=>{
  for(const changes of [{protocol:'vless'},{protocol:'vmess'},{protocol:'shadowsocks'},{protocol:'wireguard'},{protocol:'tuic'},{tlsEnabled:false},{reality:{}},
    {transport:{type:'grpc'}},{alpn:['h 2']},{tlsInsecure:true},{server:'2001:db8::1'},{server:'localhost'},{serverName:''}]){
    assert.equal(P.buildMiniBoxConfig({...node,...changes},dns,tun,policy,false),'');
  }
  for(const changes of [{routingPolicy:'overseas_proxy'},{routingPolicy:'designated_only'},
    {userProxyDomains:['site.invalid']},{userDirectExactDomains:['a.test']},{serviceOutboundAssignments:[{}]}]){
    assert.equal(P.buildMiniBoxConfig(node,dns,tun,{...policy,...changes},false),'');
  }
  assert.equal(P.buildMiniBoxConfig(node,dns,tun,policy,true),'');
  assert.equal(P.buildMiniBoxConfig(node,{...dns,remoteDnsType:'https'},tun,policy,false),'');
});
const page=readFileSync(join(root,'pages/Index.ets'),'utf8');
const method=page.slice(page.indexOf('  private resolveExtraOutboundsForSplit('),page.indexOf('  private hasActiveClashRoutingGroup('));
const {ProfileSwitchCoordinator}=await load('core/ProfileSwitchCoordinator');
function body(from,to){
  const start=page.indexOf('  private async '+from+'(');
  const end=page.indexOf('  private '+to+'(',start);
  assert.ok(start>=0 && end>start);
  return page.slice(start,end);
}
const actions=body('handleReconnectApplySplitChanges','handleRevertPendingSplitDraft')+
  body('switchProfileWithRollback','isFailoverCandidateAvailable');
function ui(){
  let version='[mini-box/1]',state=ConnectionState.DISCONNECTED,alive=false,selected=node;
  const called=[],checked=[];
  const native={probeCoreLibrary:()=>({version}),checkConfig:json=>{
    const document=JSON.parse(json);
    checked.push(document);
    return {valid:document.server_name==='proxy.invalid'};
  }};
  const Cls=vm.runInNewContext(stripTypeScriptTypes('class Fixture {\n'+method+actions+'\n}\nFixture',{mode:'transform'}),
    {ProfileConfigManager:P,NativeCoreAdapter:native,ConnectionState,ProfileSwitchCoordinator,SplitScopeFingerprint,SplitTunnelMode});
  const settingsStore=new AppSettingsStore(new InMemoryStorageBackend());
  const controller=Object.assign(Object.create(Controller.prototype),{
    sessionRuleSource:null,rulePackManager:null,rebuildGate:null,
    getStateSnapshot:()=>({state}),setMiniBoxChoice:m=>called.push(m)
  });
  const instance=Object.assign(new Cls(),{
    getResolvedLocale:()=> 'zh-Hans',settingsStore,settingsSnap:settingsStore.getSnapshot(),
    probeService:{getBridge:()=>({loadExtensionSnapshot:()=>({extensionAlive:alive})}),getSelfBundleName:()=> 'self'},
    controller,
    profileStore:{resolveSelectedProfileForConnect:()=>({profile:selected,ok:selected!==null,errorMessage:''}),
      resolveProfileForConnect:id=>({profile:selected,ok:true,errorMessage:''}),
      resolveExtraProfilesForRouting:ProfileStore.prototype.resolveExtraProfilesForRouting},
    selectedProfileId:'test',hasActiveClashRoutingGroup:()=>false,
    splitStore:{resolveEffectiveSplitConfig:()=>({...policy,valid:true})}
  });
  return {instance,called,checked,setState:s=>state=s,alive:a=>alive=a,version:v=>version=v,node:n=>selected=n};
}
test('real settings handler blocks live or pending connections and stale extension state',()=>{
  const h=ui();
  for (const state of ['CONNECTED','CONNECTING','RETRYING','DISCONNECTING']){
    h.setState(state);
    h.instance.chooseNetworkCore(true);
    assert.ok(h.instance.coreSelectionHint);
  }
  h.setState('DISCONNECTED');
  h.instance.controller.rebuildGate={hasPendingRebuild:()=>true};
  h.instance.chooseNetworkCore(true);
  assert.deepEqual(h.called,[]);
  h.instance.controller.rebuildGate=null;
  h.alive(true);h.instance.chooseNetworkCore(true);
  assert.deepEqual(h.called,[]);
});
test('old native package or unsupported node retains preference, explicit return is always possible offline',()=>{
  const h=ui();
  h.version('old');h.instance.chooseNetworkCore(true);
  assert.ok(h.instance.coreSelectionHint);
  h.version('[mini-box/1]');h.node({...node,protocol:'vless'});h.instance.chooseNetworkCore(true);
  assert.deepEqual(h.called,[]);
  h.node(node);h.instance.chooseNetworkCore(true);
  assert.equal(h.instance.settingsSnap.useMiniBox,true);
  h.setState(ConnectionState.FAILED);
  h.node(null);h.version('old');h.instance.chooseNetworkCore(false);
  assert.equal(h.instance.settingsSnap.useMiniBox,false);
  assert.deepEqual(h.called,[true,false]);
});

test('reject unsupported split drafts before stopping the active connection',async()=>{
  const h=ui(), u=h.instance;
  u.chooseNetworkCore(true);
  h.setState(ConnectionState.CONNECTED);
  u.resolveActiveClashGroupPlanForConnect=()=>null;
  let stops=0;
  u.controller.stopSession=async()=>{stops++};
  for(const changes of [{routingPolicy:'overseas_proxy'},{userProxyDomains:['example.invalid']},
    {serviceNodeBindings:[{}]},{rawServiceNodeBindingKeys:['demo']}]){
    u.splitStore.resolveEffectiveSplitConfig=()=>({...policy,valid:true,...changes});
    u.splitFeedbackText='';
    await u.handleReconnectApplySplitChanges();
    assert.match(u.splitFeedbackText,changes.serviceNodeBindings ? /指定节点信息不完整/ : /mini-box/);
    assert.equal(u.splitFeedbackError,true);
    assert.equal(stops,0);
  }
  assert.deepEqual(h.called,[true]);
});

function useSmartRules(u) {
  const groups=SmartRoutingRules.createBuiltinServiceGroups();
  u.controller.rulePackManager={getStatus:()=>({activeDirPath:''}),getActiveSlotGeneration:()=>7,
    getServiceGroups:()=>groups,getActiveCnDomainsPath:()=>'',getActiveCnIpPath:()=>''};
}
function assignment(profileId) {
  const serviceId='google_youtube';
  return {enabledServiceIds:[serviceId],serviceNodeBindings:[{profileId,serviceId,profileName:'demo',
    outboundTag:SmartRoutingRules.buildOutboundTagForProfile(profileId),dnsServerTag:SmartRoutingRules.buildDnsTagForProfile(profileId)}],
    rawServiceNodeBindingKeys:[serviceId+'='+profileId]};
}
test('a real three-app smart scope and a service on the primary reach native preflight unchanged',()=>{
  const h=ui(), u=h.instance;
  useSmartRules(u);
  const store=new SplitTunnelStore(new InMemoryStorageBackend());
  assert.ok(store.applySimpleSmartChoice(true,'com.example.self').ok);
  const draft={...store.resolveEffectiveSplitConfig('com.example.self'),...assignment(node.profileId)};
  const original=structuredClone(draft);
  assert.equal(draft.mode,SplitTunnelMode.ALLOW_LIST);
  assert.deepEqual(draft.trustedApplications.slice().sort(),['com.droi.tong','com.easy.hmos.abroad','com.huawei.hmos.browser']);
  u.splitStore.resolveEffectiveSplitConfig=()=>draft;
  u.chooseNetworkCore(true);
  assert.deepEqual(h.called,[true],u.coreSelectionHint);
  assert.equal(h.checked.length,1);
  assert.equal(h.checked[0].routing.policy,'overseas_proxy');
  assert.ok(h.checked[0].routing.rules.some(rule=>rule.action==='proxy' && rule.suffixes?.includes('youtube.com')));
  assert.deepEqual(draft,original);
});
// The node a service is bound to ('other'), as the vault would resolve it; null: it no longer resolves, in
// the shape ProfileStore.resolveProfileForConnect gives a missing node (no profile, no saved record).
function otherNode(changes={}) {
  return {...node,profileId:'other',label:'other',server:'192.0.2.2',...changes};
}
function resolveWith(u,other) {
  u.profileStore.resolveProfileForConnect=id=>id==='other'
    ? (other===null ? {profile:null,meta:null,ok:false,errorCode:'ERR_PROFILE_NOT_FOUND',errorMessage:'synthetic: node removed'}
      : {profile:other,ok:true,errorMessage:''})
    : {profile:node,ok:true,errorMessage:''};
}
// 12-21 17:45: mini-box now runs several exits, so a legal binding to another node it can run is accepted
// (the old expectation refused it). The protections stay, each on its own: stale bindings, missing nodes and
// nodes mini-box cannot run are refused before a running session is touched, and a running session takes a
// legal binding only through the controlled reconnect, with the scope it confirmed.
test('a legal binding to another node mini-box can run reaches native preflight with its own exit',()=>{
  const h=ui(),u=h.instance;
  u.chooseNetworkCore(true);
  useSmartRules(u);
  resolveWith(u,otherNode());
  const draft={...policy,valid:true,routingPolicy:'overseas_proxy',...assignment('other')};
  const before=structuredClone(draft);
  u.splitStore.resolveEffectiveSplitConfig=()=>draft;
  for (const state of [ConnectionState.DISCONNECTED,ConnectionState.CONNECTED]){
    h.setState(state);
    assert.equal(u.miniPickError('fast'),'',state);
    const doc=h.checked.at(-1);
    assert.deepEqual(doc.outbounds.map(o=>[o.tag,o.server]),[['x1','192.0.2.2']]);
    assert.ok(doc.routing.rules.some(rule=>rule.action==='proxy' && rule.outbound==='x1' && rule.suffixes?.includes('youtube.com')));
    assert.equal(JSON.stringify(doc).includes('com.huawei.hmos.browser'),false,'the core document carries no app list');
  }
  assert.deepEqual(draft,before);
  assert.deepEqual(h.called,[true]);
});
test('stale bindings and missing or unrunnable nodes are refused before the running session is touched',async()=>{
  const h=ui(),u=h.instance;
  u.chooseNetworkCore(true);
  useSmartRules(u);
  h.setState(ConnectionState.CONNECTED);
  u.resolveActiveClashGroupPlanForConnect=()=>null;
  let stops=0;
  u.controller.stopSession=async()=>{stops++};
  const cases=[
    ['stale: resolved to the primary, saved for another node',otherNode(),
      {...assignment(node.profileId),rawServiceNodeBindingKeys:['google_youtube=other']},true],
    ['missing: only the saved key is left',otherNode(),{rawServiceNodeBindingKeys:['google_youtube=other']},true],
    // The reason may come from resolving the node (its own message) or from the planner (mini-box's).
    ['missing: the bound node no longer resolves',null,assignment('other'),false],
    ['a bound node mini-box cannot run',otherNode({transport:{type:'grpc'}}),assignment('other'),true]
  ];
  for (const [label,other,binding,miniText] of cases){
    resolveWith(u,other);
    const draft={...policy,valid:true,routingPolicy:'overseas_proxy',...binding};
    const before=structuredClone(draft);
    u.splitStore.resolveEffectiveSplitConfig=()=>draft;
    assert.match(u.miniPickError('fast'),/mini-box/,label);
    u.splitFeedbackText='';
    await u.handleReconnectApplySplitChanges();
    if (miniText) assert.match(u.splitFeedbackText,/mini-box/,label);
    else assert.ok(u.splitFeedbackText.length>0,label);
    assert.equal(u.splitFeedbackError,true,label);
    assert.deepEqual(draft,before,label);
    assert.equal(stops,0,label);
  }
  assert.deepEqual(h.called,[true]);
  assert.equal(h.checked.length,1,'no refused draft reaches native preflight');
});
test('a running session takes a legal binding only through the controlled reconnect, with the same scope',async()=>{
  const h=ui(),u=h.instance;
  u.chooseNetworkCore(true);
  useSmartRules(u);
  resolveWith(u,otherNode());
  h.setState(ConnectionState.CONNECTED);
  u.resolveActiveClashGroupPlanForConnect=()=>null;
  const draft={...policy,valid:true,routingPolicy:'overseas_proxy',candidateScopeFingerprint:'scope-1',...assignment('other')};
  const before=structuredClone(draft);
  u.splitStore.resolveEffectiveSplitConfig=()=>draft;
  u.splitStore.captureEditableSnapshot=()=>({synthetic:true});
  const events=[],starts=[];
  const settle=[ConnectionState.DISCONNECTED,ConnectionState.CONNECTED];
  Object.assign(u,{
    cancelActiveSmartNodeSelection:()=>events.push('cancel pick'),
    cancelActiveFailoverSwitch:()=>events.push('cancel failover'),
    buildCurrentRulePackContext:()=>null,captureFailoverBlueprintIfVerified:()=>{},
    syncRuntimeAndRefreshUi:()=>{},refreshSplitView:()=>{}
  });
  Object.assign(u.controller,{
    stopSession:async()=>{events.push('stop')},
    awaitSessionSettlement:async()=>({state:settle.shift(),errorMessage:''}),
    startFormalClientSession:async(profile,splitRes,_dns,_mtu,_low,_auto,_bg,extras)=>{
      events.push('start');
      starts.push({profile,splitRes,extras});
    },
    getActiveScopeReceipt:splitRes=>({active:true,appliedScopeFingerprint:splitRes.candidateScopeFingerprint,
      appliedSplitMode:splitRes.mode,appliedRoutingPolicy:splitRes.routingPolicy})
  });
  await u.handleReconnectApplySplitChanges();
  assert.equal(u.splitFeedbackError,false,u.splitFeedbackText);
  assert.deepEqual(events,['cancel pick','cancel failover','stop','start']);
  assert.equal(starts.length,1);
  assert.equal(starts[0].profile.profileId,node.profileId,'the primary node is unchanged');
  assert.equal(starts[0].splitRes,draft,'the confirmed scope, as it is');
  assert.deepEqual(starts[0].splitRes.trustedApplications,['com.huawei.hmos.browser'],'no application added');
  assert.deepEqual(starts[0].extras.map(e=>e.profileId),['other']);
  assert.deepEqual(draft,before);
  assert.deepEqual(h.called,[true]);
});
test('mixed subscription, failed native preflight and stale recovery candidate preserve the working node', async()=>{
  const h=ui(),u=h.instance;
  u.chooseNetworkCore(true);
  assert.equal(u.miniPickError('fast'),'');
  h.setState(ConnectionState.CONNECTED);
  let writes=0,stops=0;
  Object.assign(u,{activeSwitchExec:null,failoverSettings:{pinned:false}});
  Object.assign(u.controller,{bumpConfigRevision(){},stopSession:async()=>{stops++}});
  Object.assign(u.profileStore,{getSelectedProfileId:()=>'original',selectProfile:()=>{writes++;return true}});
  for (const bad of [{...node,protocol:'vless'},{...node,serverName:'bad name'}]){
    h.node(bad);
    assert.match(u.miniPickError('fast'),/mini-box/);
    for (const kind of ['manual','failover','smart_pick']){
      u.activeSwitchExec=kind==='manual'?null:{kind,blueprint:{splitResolution:{...policy,valid:true},mtu:1400,dnsPolicy:dns}};
      const result=await u.switchProfileWithRollback('fast');
      assert.equal(result.errorCode,'ERR_TARGET_PROFILE_INVALID');
      assert.equal(result.activeProfileId,'original');
      assert.equal(result.finalState,ConnectionState.CONNECTED);
    }
  }
  assert.deepEqual([writes,stops],[0,0]);
});

test('failover and smart pick never import a pending all-apps draft into the running three-app plan',async()=>{
  for(const kind of ['failover','smart_pick']){
    const h=ui(),u=h.instance;
    u.chooseNetworkCore(true);
    useSmartRules(u);
    const store=new SplitTunnelStore(new InMemoryStorageBackend());
    assert.ok(store.applySimpleSmartChoice(true,'com.example.self').ok);
    const live=store.resolveEffectiveSplitConfig('com.example.self');
    const held={splitResolution:live,mtu:1330,acceptIpv6:true,dnsPolicy:dns};
    u.activeSwitchExec={kind,blueprint:held,cancelled:false};
    u.failoverSettings={pinned:false};
    u.splitStore.resolveEffectiveSplitConfig=()=>({...policy,mode:SplitTunnelMode.ALL_APPS,trustedApplications:[],valid:true});
    h.setState(ConnectionState.CONNECTED);
    const events=[];
    Object.assign(u.profileStore,{getSelectedProfileId:()=>'original',selectProfile:id=>{events.push('select '+id);return true;}});
    Object.assign(u.controller,{
      bumpConfigRevision(){},
      sessionRuleSource:{generation:4,serviceGroups:SmartRoutingRules.createBuiltinServiceGroups(),
        cnDomainsPath:'synthetic/rules_v4_cn_domains.json',cnIpPath:'synthetic/rules_v4_cn_ip.json'},
      stopForControlledSwitch:async()=>{events.push('stop');return {state:ConnectionState.DISCONNECTED};},
      enqueueOp:work=>work(),reconnectPolicy:{setAutoReconnectEnabled(){}},
      startStage2SessionInternal:async(profile,policyDns,tunnel,_formal,_dry,_auto,_start,confirmed,selection,fingerprint)=>{
        events.push('start');
        assert.equal(profile.profileId,node.profileId);
        assert.equal(policyDns,dns);
        assert.equal(tunnel.mtu,held.mtu);
        assert.equal(tunnel.acceptIpv6,true);
        assert.equal(tunnel.splitMode,SplitTunnelMode.ALLOW_LIST);
        assert.deepEqual(tunnel.splitBundleNames.slice().sort(),['com.droi.tong','com.easy.hmos.abroad','com.huawei.hmos.browser']);
        assert.equal(selection.routingPolicy,'overseas_proxy');
        assert.equal(confirmed,true);
        assert.equal(fingerprint,live.confirmedScopeFingerprint);
        return {generation:5,state:ConnectionState.CONNECTED};
      }
    });
    const result=await u.switchProfileWithRollback(node.profileId);
    assert.equal(result.ok,true,result.errorMessage);
    assert.deepEqual(events,['stop','select '+node.profileId,'start']);
    const preview=h.checked.at(-1);
    assert.equal(preview.inbounds[0].mtu,held.mtu);
    assert.equal(preview.inbounds[0].address.length,2);
    assert.equal(preview.routing.cn_domains_file,u.controller.sessionRuleSource.cnDomainsPath);
    assert.equal(preview.routing.cn_ip_file,u.controller.sessionRuleSource.cnIpPath);
    assert.deepEqual(h.called,[true]);
  }
});
