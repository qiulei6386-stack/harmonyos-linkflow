import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { strict as assert } from 'node:assert';
import { test } from 'node:test';
const ets=resolve(process.argv[2] || '.', 'app/entry/src/main/ets');
const src=rel=>readFileSync(resolve(ets,rel+'.ets'),'utf8');
const compile=ts=>stripTypeScriptTypes(ts, {mode:'transform'});
const loadClass=(source,name,deps={})=>Function(...Object.keys(deps),compile(source.replace(/^import .*$/gm,'').replace(/^export /gm,''))+'\nreturn '+name)(...Object.values(deps));
const RetryScheduler=loadClass(src('core/RetryScheduler'),'RetryScheduler');
const Executor=loadClass(src('core/GradedRecoveryExecutor'),'GradedRecoveryExecutor',{RetryScheduler});
const extSrc=src('vpn/LinkFlowVpnExtensionAbility');
function method(name) {
  const start=extSrc.search(new RegExp('^  private (async )?'+name+'\\(','m'));
  assert.ok(start>=0,name);
  return extSrc.slice(start,extSrc.indexOf('\n  }',start)+4);
}
const extCode='class Ext {\n'+['ensureRecoveryExecutor','persistPausedRebuild','recoveryIntentMatches','initializeProbeTunnel','syncRuntimePreferencesFromBridge','rebuildTunnelForRecovery','destroyConnectionOnce','pruneSettledDestroyClaims','destroyAbandonedConnection','applyCoalescedNetworkDecision'].map(method).join('\n')+'\n}';
function setup() {
  let now=1000000, seq=0;
  const pending=new Map(), calls=[], errors=[];
  const schedule=(cb,d)=>{pending.set(++seq,{cb,d});return seq;};
  const cancel=id=>pending.delete(id);
  const next=()=>{const [id,task]=pending.entries().next().value||[];assert.ok(task,'no pending action');pending.delete(id); now+=task.d;task.cb();};
  const peek=()=>pending.values().next().value?.cb;
  const GradedRecoveryExecutor=class extends Executor {constructor(handlers){super(handlers,undefined,schedule,cancel,()=>now);}};
  const counts={stops:0,starts:0,destroys:0};
  const NativeCoreAdapter={stopCore(){counts.stops++},startCore(){counts.starts++;return {ok:true,running:true,sessionId:1}},notifyNetworkChange(){return {ok:true}}};
  const VpnConfigRules={buildProbeDescriptor(){return {valid:true,trustedApplications:['com.huawei.hmos.browser'],blockedApplications:[],routes:[],mtu:1400,errors:[]}}};
  const ProfileConfigManager={validateMtuAlignment:()=>({valid:true})};
  const vpnExtension={createVpnConnection(){return {protectProcessNet:async()=>{},create:async()=>100,destroy:async()=>{counts.destroys++;}}}};
  const Ext=loadClass(extCode,'Ext',{GradedRecoveryExecutor,DesiredVpnAction:{START:'START'}, PrivacyConsent:{isCurrent:()=>true},NativeCoreAdapter,VpnConfigRules,ProfileConfigManager,vpnExtension,MAX_SETTLED_DESTROY_CLAIMS:8,VPN_EVENT_CODE_RECOVERY:1,VPN_EVENT_CODE_ERROR:2, ExtensionLifecycleState:{ERROR:'ERROR'},Stage1ProbePhase:{ERROR:'ERROR'},ConnectionState:{FAILED:'FAILED'}});
  const ext=new Ext();
  Object.assign(ext,{activeRequest:{},activeWant:{},activeGeneration:10,recoveryExecutor:null,coreRunning:false,coreEnabledForSession:true,isPhysicalNetAvailable:true, currentTunFd:-1,vpnConnection:null,rebuildingTunnel:false,activeRebuildOpId:0,destroying:false,activeRequestId:'synth',autoReconnectEnabled:true,bridge:{loadExtensionSnapshot:()=>({generation:10}),loadUiControlState:()=>({generation:ext.activeGeneration,requestId:'synth',desiredAction:'START',authorizationGranted:true}),flushPendingEvents(){},loadRuntimePreferences:()=>null}, recordEvent(){},publishStateEvent(){},reevaluateExtensionPowerPolicy(){},capturePostRecoveryBaseline(){},captureAndPersistCoreMetrics(){},buildBaseSnapshot(){return {}},saveExtensionSnapshot(s){errors.push(s)},persistRebuildMarkerBeforeTeardown(gen,id){this.activeRebuildMarker={generation:gen,operationId:id};return true},initializeProbeTunnel(w,r,g,id){let finish; const awaiting=new Promise(res=>{finish=res});calls.push({id,g,finish});return awaiting;}});
  ext.ensureRecoveryExecutor();
  const ex=ext.recoveryExecutor; ex.startSession(10);
  const trigger=(gen=10)=>ex.reportFault(gen,'fault-'+gen,'ERR_TUN_LOST','synthetic','LEVEL_3_TUN_REBUILD');
  let epoch=10;
  const net=online=>ext.applyCoalescedNetworkDecision('synthetic',1,{changeKind:online?'RESTORED':'OFFLINE',networkEpoch:++epoch,shouldNotifyCore:true,effectiveAvailable:online,effectiveNetId:1});
  return {ex,ext,calls,errors,pending,peek,next,trigger,net,counts};
}
const flush=()=>new Promise(r=>setImmediate(r));
// An OS create() may have timed out without releasing its handle. Do not require
// a competing create() while the old one is still unwinding.
function timedOutOffline() {
  const h=setup();
  h.trigger();h.next();h.net(false);h.next();
  assert.equal(h.errors.length,0,'a physical outage is not a node failure');
  assert.equal(h.pending.size,0,'no offline retry polling');
  assert.equal(h.calls.length,1);
  return h;
}
for (const cause of ['failed','timeout-before-return','timeout-after-return']) {
  test('last L3 interrupted by outage, '+cause+' → resume once',async()=>{
    const h=cause==='failed'?setup():timedOutOffline();
    if(cause==='failed'){h.trigger();h.next();h.net(false);}
    if(cause!=='timeout-after-return'){
      h.calls[0].finish();await flush();
      assert.equal(h.ex.getStats().episodeStage,'OFFLINE_PAUSED');
      assert.equal(h.pending.size,0);
    }
    assert.equal(h.errors.length,0);
    for(let i=0;i<20;i++)h.net(true);
    if(cause==='timeout-after-return'){
      assert.equal(h.calls.length,1,'must wait for old teardown');
      assert.ok(h.pending.size<=1);
      h.calls[0].finish();await flush();
    }
    if(h.calls.length===1) h.next();
    assert.equal(h.calls.length,2,'one live retry after restore');
    assert.equal(h.pending.size,1,'one live deadline');
    assert.notEqual(h.calls[1].id,h.calls[0].id);
    h.ex.onTunnelRebuildOutcome(10,false,'late_duplicate',h.calls[0].id);
    assert.equal(h.ext.activeRebuildOpId,h.calls[1].id,'obsolete completion must not cancel live op');
    assert.equal(h.ex.getStats().pendingRebuildOpId,h.calls[1].id);
    Object.assign(h.ext,{coreRunning:true,currentTunFd:123});
    h.calls[1].finish();await flush();
    assert.equal(h.ex.getStats().episodeStage,'AWAITING_VERIFICATION');
    assert.equal(h.errors.length,0);
    h.ex.onUserManualStop();assert.equal(h.pending.size,0);
  });
}
test('never returned OS call → bounded terminal after network returns, no second create',async()=>{
  const h=timedOutOffline();h.net(true);
  for(let n=0;n<3&&h.pending.size;n++)h.next();
  assert.equal(h.pending.size,0,'cannot loop indefinitely');
  assert.equal(h.errors.length,1,'eventually signal that the old operation is stuck');
  assert.equal(h.calls.length,1);
  h.calls[0].finish();await flush();h.net(true);
  assert.equal(h.errors.length,1);assert.equal(h.pending.size,0);
});
for (const stop of ['manual','off','revoked']){
  test('waiting for late release respects '+stop, async()=>{
    const h=timedOutOffline();h.net(true);const late=h.peek();
    if(stop==='manual') h.ex.onUserManualStop();
    if(stop==='off')h.ex.setAutoReconnectEnabled(false);
    if(stop==='revoked')h.ex.onAuthorizationRevoked();
    assert.equal(h.pending.size,0);
    h.calls[0].finish();await flush();if(late)late();h.net(true);
    assert.equal(h.pending.size,0);assert.equal(h.calls.length,1);assert.equal(h.errors.length,0);
  });
}
test('1,000 flaps before retry, queued callbacks cannot leak timers or consume attempts',async()=>{
  const h=setup();h.trigger();const stale=[];
  for(let i=0;i<1000;i++){
    assert.equal(h.pending.size,1);stale.push(h.peek());
    h.net(false);assert.equal(h.pending.size,0);h.net(true);h.net(true);
  }
  stale.reverse().forEach(fn=>fn());
  assert.equal(h.calls.length,0);assert.equal(h.errors.length,0);assert.equal(h.pending.size,1);
  h.ex.onUserManualStop();assert.equal(h.pending.size,0);
});
test('cancelled retry callback cannot orphan replacement timer',()=>{
  const h=setup(); h.trigger();const old=h.peek();h.net(false);h.net(true);
  assert.equal(h.pending.size,1);
  old();h.ex.onUserManualStop();
  assert.equal(h.pending.size,0,'stale callback lost the restored retry handle, leaving a wake after stop');
});
test('cancelled deadline callback cannot orphan new session deadline',()=>{
  const h=setup();h.trigger();h.next();const old=h.peek();h.ex.onUserManualStop();
  h.ext.activeGeneration=11;h.ext.rebuildingTunnel=false;h.ext.activeRebuildOpId=0;
  h.ex.startSession(11);h.trigger(11);h.next();assert.equal(h.pending.size,1);
  old();h.ex.onAuthorizationRevoked();
  assert.equal(h.pending.size,0,'stale deadline lost the current deadline handle, leaving a wake after revoke');
});
test('late create only releases its own connection once',async()=>{
  const h=setup();let released=0;
  const old={destroy:async()=>{released++;}};const current={};
  Object.assign(h.ext,{activeGeneration:11,coreRunning:true,currentTunFd:808,vpnConnection:current});
  await Promise.all([1,2].map(()=>h.ext.destroyAbandonedConnection(old,900,10,'test',1)));
  assert.equal(released,1);assert.equal(h.ext.vpnConnection,current);assert.equal(h.ext.currentTunFd,808);assert.equal(h.ext.coreRunning,true);
});
test('online terminal and late callback produce only one error',async()=>{
  const h=setup();h.trigger();h.next();h.next();
  assert.equal(h.errors.length,1);h.calls[0].finish();await flush();assert.equal(h.errors.length,1);
  assert.equal(h.ex.getStats().episodeStage,'TERMINAL_FAILURE');assert.equal(h.pending.size,0);
});
function armPrefs(h) {
  const ext=h.ext;
  Object.assign(ext,{context:{filesDir:'/fake',cacheDir:'/fake'},autoReconnectEnabled:true,activeMemLimitMb:40,activeSingBoxConfigJson:'{}',appliedPrefsRevision:1,currentTunFd:55,coreRunning:true,
    activeRequest:{enableSingBoxCore:true,isDryRunOnly:true},
    bridge:{loadExtensionSnapshot:()=>({generation:10}),loadUiControlState:()=>({generation:ext.activeGeneration,requestId:'synth',desiredAction:'START',authorizationGranted:true}),flushPendingEvents(){},loadRuntimePreferences(){return {generation:10,prefsRevision:2,updatedAtMs:999999,userLowPowerMode:true,autoReconnectEnabled:false,allowBackgroundRun:true,uiVisible:false};}}
  });
}
test('runtime auto reconnect OFF read at L2 entry → no native restart',async()=>{
  const h=setup();armPrefs(h);
  h.ex.reportFault(10,'fault-10','ERR_CORE_NOT_RUNNING','synthetic','LEVEL_2_CORE_RESTART');h.next();await flush();
  assert.equal(h.ex.isAutoReconnectEnabled(),false);
  assert.equal(h.counts.starts,0,'L2 cannot call startCore after it read the newer disabled preference');
});
test('runtime auto reconnect OFF read at L3 entry → no native restart',async()=>{
  const h=setup();armPrefs(h);delete h.ext.initializeProbeTunnel;
  h.trigger();h.next();await flush();
  assert.equal(h.ex.isAutoReconnectEnabled(),false);
  assert.equal(h.counts.starts,0,'L3 cannot call startCore after it read the newer disabled preference');
  assert.equal(h.pending.size,0);
});
