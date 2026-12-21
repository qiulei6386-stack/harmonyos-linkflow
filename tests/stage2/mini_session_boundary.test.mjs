// Exercise the real planner, formal connection, and file lifecycle. No platform service or socket is started.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {registerHooks, stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';
import {createHash} from 'node:crypto';

const main = new URL('../../app/entry/src/main/', import.meta.url);
const ets = new URL('ets/', main).href;
const hooks = registerHooks({
  resolve(specifier, context, next) {
    if (context.parentURL?.startsWith(ets) && specifier.startsWith('.')) {
      return {url:new URL(specifier+'.ets', context.parentURL).href,shortCircuit:true};
    }
    return next(specifier,context);
  },
  load(url,context,next) {
    if (!url.startsWith(ets)) return next(url,context);
    return {format:'module',shortCircuit:true,source:stripTypeScriptTypes(readFileSync(new URL(url),'utf8'),{mode:'transform'})};
  }
});
const {ProfileConfigManager:P}=await import(ets+'core/ProfileConfigManager.ets');
const {SplitTunnelStore}=await import(ets+'core/SplitTunnelStore.ets');
const {RulePackManager:R}=await import(ets+'core/RulePackManager.ets');
const {InMemoryStorageBackend:Memory}=await import(ets+'core/FileStorageBackend.ets');
const {ConnectionState:S,SplitTunnelMode}=await import(ets+'common/ProbeModels.ets');
const {SplitScopeFingerprint}=await import(ets+'common/SplitScopeFingerprint.ets');
const {VpnStateReconciler}=await import(ets+'common/VpnStateReconciler.ets');
const {ReconnectPolicy}=await import(ets+'core/ReconnectPolicy.ets');
const {NetworkEventCoalescer}=await import(ets+'core/NetworkEventCoalescer.ets');
hooks.deregister();
const code=rel=>readFileSync(new URL(rel+'.ets',ets),'utf8');
const src=stripTypeScriptTypes(code('core/ConnectionController'),{mode:'strip'})
  .replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+/gm,'');
const Controller=runInNewContext(src+'\nConnectionController',{
  ProfileConfigManager:P,SplitTunnelMode,ConnectionState:S,VpnStateReconciler,SplitScopeFingerprint,
  CONNECT_WATCHDOG_TIMEOUT_MS:45000,NativeCoreAdapter:{checkConfig:()=>({valid:true})}
});
const raw=name=>readFileSync(new URL('resources/rawfile/rules/'+name+'.json',main),'utf8');
const baseline={manifestJson:raw('manifest'),serviceGroupsJson:raw('service_groups'),
  cnIpJson:raw('cn_ip'),cnDomainsJson:raw('cn_domains')};
const node={profileId:'primary',label:'fixture',protocol:'trojan',tlsEnabled:true,serverName:'host.example.test',
  server:'192.0.2.3',serverPort:443,credential:'fixture',cipherMethod:'',alterId:0};
const dns=P.createDefaultDnsPolicy();
const apps=['com.droi.tong','com.easy.hmos.abroad','com.huawei.hmos.browser'];
const noop=()=>{};
function fixture() {
  const db=new Memory();
  const mgr=new R(db,{sha256Hex:text=>createHash('sha256').update(text).digest('hex')},'/memory',baseline);
  const store=new SplitTunnelStore(new Memory(),mgr.getServiceGroups());
  assert.ok(store.applySimpleSmartChoice(true,'com.example.self').ok);
  const scope=store.resolveEffectiveSplitConfig('com.example.self');
  const docs=[],requests=[];
  let status=S.DISCONNECTED,online=true,revision=0, error='';
  const bridge={saveSingBoxConfig:json=>{docs.push(JSON.parse(json));return 'memory';},
    loadExtensionSnapshot:()=>({extensionAlive:false})};
  const ctrl=Object.assign(Object.create(Controller.prototype),{
    sessionRuleSource:null,sessionUsesMiniBox:false,miniBoxChoice:false,rulePackManager:mgr,
    opChain:Promise.resolve(),configRevision:0,disposed:false,activeCtrlGeneration:0,activeExtensionGeneration:0,
    telemetry:{recordSessionAttempt:noop,recordMarker:noop,recordReconnectAttempt:noop},
    stateMachine:{getSnapshot:()=>({state:status,errorCode:error}),getState:()=>status,
      beginConnecting:()=>{status=S.CONNECTING;return ++revision;},getActiveGeneration:()=>revision,
      enterFailed:(_gen,code)=>{status=S.FAILED;error=code;},enterRetrying:()=>{status=S.RETRYING;},
      enterActionRequired:(_gen,code)=>{status=S.ACTION_REQUIRED;error=code;}},
    reconnectPolicy:{onUserStartRequested:()=>({action:online?'START_CONNECT':'PAUSE_OFFLINE',reason:'user'}),
      onUserManualStop:noop,onCoreError:noop,setAutoReconnectEnabled:noop,isAutoReconnectEnabled:()=>true,
      isUserDesiringConnected:()=>true,isNetworkAvailable:()=>online,getAttemptCount:()=>0},
    probeService:{getBridge:()=>bridge,startFormalVpnSession:async(...args)=>{
      requests.push(args);return {generation:revision,requestId:'req'+revision};}},
    rateTracker:{reset:noop},pushNotificationUpdate:async()=>{},trafficHistoryStore:null,
    retryScheduler:{cancel:noop,resetForGeneration:noop},connectWatchdog:{cancel:noop,resetForGeneration:noop,schedule:noop},
    rearmExtensionCommonEvent:noop,invalidateInFlightVerification:noop,clearControlledRebuildStop:noop,
    persistRuntimePreferencePatch:noop,sendRuntimeCommand:noop,syncObservedExtensionGeneration:noop,
    ingestExtensionMetrics:noop,reconcileIntoStateMachine:()=>{status=S.CONNECTED;}
  });
  const launch=(s=scope,preserve=false)=>ctrl.startFormalClientSession(node,s,dns,1400,true,true,true,[],false,null,preserve);
  const resume=()=>ctrl.launchConfirmedRebuildInternal(true);
  const preview=(s=scope)=>ctrl.previewMiniBoxRun(node,s,dns,1400,false,[],false,false);
  const upgrade=n=>{
    const manifest=JSON.parse(baseline.manifestJson);
    manifest.packVersion='2027.01.01-r'+n;
    const res=mgr.applyVerifiedUpdate({...baseline,manifestJson:JSON.stringify(manifest)});
    assert.ok(res.ok,res.errorCode);
  };
  return {ctrl,db,mgr,scope,docs,requests,launch,resume,preview,upgrade,network:v=>{online=v;}};
}

for(const mini of [true,false]) test('offline start after changing core takes the NEW rules and core: '+mini,async()=>{
  const x=fixture();
  x.ctrl.setMiniBoxChoice(!mini);
  assert.equal((await x.launch()).state,S.CONNECTED);
  x.ctrl.clearRetainedSessionContext('stop');
  x.upgrade(1);
  const wanted=x.mgr.getActiveSlotGeneration();
  x.ctrl.setMiniBoxChoice(mini);
  x.network(false);
  assert.equal((await x.launch()).state,S.RETRYING);
  assert.equal(x.docs.length,1);
  x.upgrade(2); // Simulate the manager moving on. The waiting session must already own its plan.
  x.network(true);
  await x.resume();
  assert.equal(x.docs.length,2);
  assert.equal(x.ctrl.sessionRuleSource.generation,wanted);
  assert.equal(!!x.docs[1].routing,mini);
  assert.deepEqual(x.requests[1][1].slice().sort(),apps);
  assert.equal(x.requests[1][11],x.scope.confirmedScopeFingerprint);
});

test('smart pick and failover keep the previous rule source and core but replace the node',async()=>{
  const x=fixture();
  x.ctrl.setMiniBoxChoice(true);
  await x.launch();
  const held=x.docs[0].routing.cn_domains_file;
  x.upgrade(1);
  x.ctrl.setMiniBoxChoice(false);
  await x.ctrl.startFormalClientSession({...node,server:'192.0.2.4'},x.scope,dns,1400,true,true,true,[],false,null,true);
  assert.equal(x.docs[1]?.routing?.cn_domains_file,held);
  assert.equal(x.docs[1].server,'192.0.2.4');
  assert.deepEqual(x.requests[1][1].slice().sort(),apps);
});
test('preview never pins a generation, even when repeated or refused',()=>{
  const x=fixture();
  const g=x.mgr.getActiveSlotGeneration();
  for(let i=0;i<30;i++){
    assert.ok(x.preview().configJson);
    assert.equal(x.preview({...x.scope,userProxyDomains:['*.test.invalid']}).configJson,'');
  }
  x.upgrade(1);
  x.upgrade(2);
  for(const key of Object.values(R.buildSlotKeys(g))) assert.equal(x.db.readText(key)===null,true,key);
  assert.equal(x.mgr.pinnedSessionGens.size,0);
});

test('rules used by active sessions survive a preview, then retire on a confirmed idle update',async()=>{
  const x=fixture();
  await x.launch();
  const gen=x.mgr.getActiveSlotGeneration();
  const keys=Object.values(R.buildSlotKeys(gen));
  x.preview();
  assert.ok(x.mgr.pinnedSessionGens.has(gen));
  const index=code('pages/Index');
  const method=name=>{
    const begin=index.indexOf('  private '+name+'(');
    return index.slice(begin,index.indexOf('\n  }',begin)+4);
  };
  const Page=runInNewContext(stripTypeScriptTypes('(class {\n'+method('handleApplyRulePackMutation')+
    '\n'+method('isRulePackHeldBySession')+'\n})',{mode:'transform'}),{
      RulePackUpdate:{gateRuleReplacement:held=>held?'blocked':''}
    });
  const page=Object.assign(new Page(),{rulePackManager:x.mgr,controller:x.ctrl,
    isConnectionStateBusyForProfileMutation:()=>false,finalizeRulePackMutation:noop,getLocalizedBundle:()=>({})});
  x.ctrl.pendingAutoRecovery=null;
  x.ctrl.hasPendingConfirmedRebuild=()=>false;
  page.handleApplyRulePackMutation('baseline');
  assert.ok(x.mgr.pinnedSessionGens.has(gen));
  x.ctrl.activeStage2Mode=false;
  page.handleApplyRulePackMutation('baseline');
  assert.equal(x.mgr.pinnedSessionGens.size,0);
  x.upgrade(1);x.upgrade(2);
  for(const key of keys) assert.equal(x.db.readText(key)===null,true,key);
});

for(const mini of [true,false]) {
  test('inconsistent service bindings cannot create a tunnel: '+mini,async()=>{
    const x=fixture();x.ctrl.setMiniBoxChoice(mini);
    await x.launch({...x.scope,rawServiceNodeBindingKeys:['google_youtube=stale']});
    assert.equal(x.docs.length,0);
    assert.equal(x.requests.length,0);
  });
  for(const kind of ['absent','empty','dependency','bound']) {
    test('never silently use direct for a service with issue '+kind+': '+mini,async()=>{
      const x=fixture();x.ctrl.setMiniBoxChoice(mini);
      const doc=structuredClone(x.mgr.getServiceGroups());
      const owner=doc.groups.find(g=>g.services.some(s=>s.id==='google_youtube'));
      const svc=owner.services.find(s=>s.id==='google_youtube');
      if(kind==='absent'||kind==='bound') owner.services=owner.services.filter(s=>s!==svc);
      if(kind==='empty') Object.assign(svc,{domains:[],domainSuffixes:[],ipCidrs:[]});
      if(kind==='dependency') svc.dependencyServiceIds=['missing_fixture_dependency'];
      x.mgr.getServiceGroups=()=>doc;
      const scope={...x.scope,routingPolicy:'designated_only',enabledServiceIds:['google_youtube']};
      if(kind==='bound') Object.assign(scope,{enabledServiceIds:[],
        serviceNodeBindings:[{serviceId:'google_youtube',profileId:'primary',profileName:'fixture',
          outboundTag:'proxy',dnsServerTag:'dns-remote'}],rawServiceNodeBindingKeys:['google_youtube=primary']});
      if(mini) assert.equal(x.preview(scope).configJson.length,0);
      const result=await x.launch(scope);
      assert.equal(result.state,S.FAILED);
      assert.equal(x.docs.length,0);
      assert.equal(x.requests.length,0);
    });
  }
}

// A notification, including a permission prompt, can outlive both a network transition and the
// user's intent. Pause only the first notification. No wall-clock timers or network calls.
async function duringNotification(x, callback) {
  const reached=Promise.withResolvers(),gate=Promise.withResolvers();
  x.ctrl.pushNotificationUpdate=async()=>{x.ctrl.pushNotificationUpdate=async()=>{};reached.resolve();await gate.promise;};
  const work=x.launch();
  await Promise.race([reached.promise,work.then(()=>assert.fail('did not reach notification'))]);
  try { callback(); } finally { gate.resolve(); }
  await work;
  await x.ctrl.opChain;
}
function physical(x) {
  x.ctrl.uiNetCoalescer=new NetworkEventCoalescer();
  x.ctrl.reconnectPolicy=new ReconnectPolicy();
  x.ctrl.telemetry.recordNetworkSwitch=noop;
  x.ctrl.onStatePushHook=null;
  x.ctrl.handleNetworkEvent('initial_default_net',0,[]);
}
for(const event of ['netAvailable','netCapabilitiesChange']) {
  test('the first return via '+event+' during notification starts exactly once',async()=>{
    const x=fixture(); physical(x);
    let extra=0;
    x.ctrl.executeAutoRecovery=()=>{extra++;};
    await duringNotification(x,()=>{
      assert.ok(x.ctrl.reconnectPolicy.isWaitingForNetwork());
      for(let i=0;i<100;i++) x.ctrl.handleNetworkEvent(event,31,['WIFI']);
      assert.equal(x.ctrl.reconnectPolicy.isNetworkAvailable(),true);
    });
    assert.equal(x.requests.length,1);
    assert.equal(x.ctrl.stateMachine.getState(),S.CONNECTED);
    assert.equal(extra,0);
    assert.equal(x.ctrl.reconnectPolicy.getAttemptCount(),0);
  });
}
test('a second outage before notification completion schedules no retry',async()=>{
  const x=fixture(); physical(x);
  let timers=0;
  x.ctrl.retryScheduler.schedule=()=>{timers++;};
  await duringNotification(x,()=>{
    x.ctrl.handleNetworkEvent('netAvailable',33,['WIFI']);
    x.ctrl.handleNetworkEvent('netLost',33,[]);
  });
  assert.equal(x.ctrl.stateMachine.getState(),S.RETRYING);
  assert.equal(x.docs.length+x.requests.length+timers,0);
});
for (const when of ['queued','notification','controlled','disposed','generation','timeout','revoked']) {
  test('a pending manual connection cannot launch late: '+when,async()=>{
    const x=fixture();
    x.ctrl.stopSessionInternal=async()=>{};
    if(when==='queued') {
      await Promise.all([x.launch(),x.ctrl.stopSession()]);
    } else {
      await duringNotification(x,()=>{
        if(when==='notification') void x.ctrl.stopSession();
        if(when==='controlled') void x.ctrl.stopForControlledSwitch();
        if(when==='disposed') x.ctrl.disposed=true;
        if(when==='generation') x.ctrl.activeCtrlGeneration++;
        if(when==='timeout') x.ctrl.stateMachine.enterFailed(1,'ERR_CONNECT_WATCHDOG_TIMEOUT');
        if(when==='revoked') x.ctrl.manuallyStoppedOrRevoked=true;
      });
    }
    assert.equal(x.docs.length,0);
    assert.equal(x.requests.length,0);
  });
}
test('turning off automatic reconnect alone does not cancel a manual start',async()=>{
  const x=fixture();
  x.ctrl.clearPendingRecoveryCommand=noop;
  await duringNotification(x,()=>x.ctrl.setAutoReconnectEnabled(false));
  assert.equal(x.requests.length,1);
});
test('confirmation is mandatory even if a stale draft still says valid',async()=>{
  const x=fixture();
  const unsafe={...x.scope,mode:SplitTunnelMode.ALL_APPS,trustedApplications:[],requiresScopeConfirmation:true,
    scopeExpansionConfirmed:false,errorCode:'ERR_SCOPE_CONFIRMATION_REQUIRED',errorMessage:'review',valid:true};
  const result=await x.launch(unsafe);
  assert.equal(result.state,S.ACTION_REQUIRED);
  assert.equal(x.docs.length+x.requests.length,0);
});
for(const mode of [SplitTunnelMode.ALLOW_LIST,SplitTunnelMode.BYPASS_LIST]) {
  test('an edit during notification cannot replace the confirmed list: '+mode,async()=>{
    const x=fixture();
    const names=mode===SplitTunnelMode.ALLOW_LIST ? 'trustedApplications' : 'blockedApplications';
    Object.assign(x.scope,{mode,[names]:apps.slice()});
    await duringNotification(x,()=>{x.scope[names].splice(0,3,'com.example.other');});
    assert.equal(x.requests[0][0],mode);
    assert.deepEqual(x.requests[0][1].slice().sort(),apps);
    await x.resume();
    assert.deepEqual(x.requests[1][1].slice().sort(),apps);
  });
}
