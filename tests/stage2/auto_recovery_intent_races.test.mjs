import assert from 'node:assert/strict';
import {test} from 'node:test';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';

function read(name, env = {}, dir = 'core') {
  const code = readFileSync(new URL('../../app/entry/src/main/ets/'+dir+'/'+name+'.ets', import.meta.url),'utf8');
  const js = stripTypeScriptTypes(code,{mode:'strip'}).replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+/gm,'');
  return runInNewContext(js+'\n'+name,env);
}
const RebuildGateCoordinator=read('RebuildGateCoordinator');
const VpnStateReconciler=read('VpnStateReconciler',{},'common');
const ConnectionState = Object.fromEntries(['FAILED','DISCONNECTED','CONNECTING','CONNECTED','RETRYING','DISCONNECTING'].map(k=>[k,k]));
const Controller=read('ConnectionController',{RebuildGateCoordinator, VpnStateReconciler, ConnectionState, SplitTunnelMode:{ALLOW_LIST:'list'},
  Stage1ProbePhase:{IDLE:'idle',ERROR:'err',STOPPING:'stopping'}, CONNECT_WATCHDOG_TIMEOUT_MS:45000,
  ProfileConfigManager:{isProfileConfigured:()=>true,buildSingBoxConfig:()=>({valid:true,configJson:'{}'}),validateMtuAlignment:()=>({valid:true})}
});
function fixture() {
  const counts={stop:0,start:0,write:0};
  const noop=()=>{};
  let status='CONNECTED',enabled=true;
  const ctrl=Object.assign(Object.create(Controller.prototype),{
    opChain:Promise.resolve(),activeCtrlGeneration:1,activeExtensionGeneration:1,activeRequestId:'old',
    configRevision:1,activeStage2Mode:true,manuallyStoppedOrRevoked:false,disposed:false,autoReconnectEnabled:true,
    reconnectPolicy:{isAutoReconnectEnabled:()=>enabled,setAutoReconnectEnabled:v=>enabled=v,
      isUserDesiringConnected:()=>true, isNetworkAvailable:()=>true,getAttemptCount:()=>1,onUserStartRequested:()=>({reason:'manual'})},
    telemetry:{recordMarker:noop,recordReconnectAttempt:noop,recordSessionAttempt:noop},
    stateMachine:{getSnapshot:()=>({state:status}),getState:()=>status,getActiveGeneration:()=>ctrl.activeCtrlGeneration,
      beginConnecting(){status='CONNECTING';return ctrl.activeCtrlGeneration+1;},enterFailed(){status='FAILED';}},
    stopSessionInternal:async ()=>{counts.stop++;status='DISCONNECTED';ctrl.lastStopProbeSnapshot={phase:'idle',generation:1,requestId:'old'};},
    lastProfile:{label:'mock'},lastDnsPolicy:{},lastTunConfig:{splitMode:'list',splitBundleNames:['com.huawei.hmos.browser'],tunAddressCidr:'mock/24'},
    lastFormalMode:true,lastExtraOutbounds:[],lastServiceNodeBindings:[],lastScopeExpansionConfirmed:true,
    retryScheduler:{cancel:noop,resetForGeneration:noop}, connectWatchdog:{cancel:noop,resetForGeneration:noop,schedule:noop},
    rebuildGate:new RebuildGateCoordinator(),clearControlledRebuildStop:noop,clearPendingRecoveryCommand:noop,
    invalidateInFlightVerification:noop,rearmExtensionCommonEvent:noop,persistRuntimePreferencePatch:noop,sendRuntimeCommand:noop,
    pushNotificationUpdate:async()=>{},sessionRuleSource:null,miniBoxChoice:false,sessionUsesMiniBox:false,rulePackManager:null,trafficHistoryStore:null,rateTracker:{reset:noop},
    probeService:{getBridge:()=>({saveSingBoxConfig(){counts.write++;return 'memory';},loadExtensionSnapshot:()=>({})}),
      async startFormalVpnSession(){counts.start++;return {generation:2,requestId:'new'};}},
    syncObservedExtensionGeneration:noop,ingestExtensionMetrics:noop,reconcileIntoStateMachine:noop
  });
  return {ctrl, counts};
}

test('duplicate auto recoveries stay single-flight within the same live intent', async()=>{
  const {ctrl,counts}=fixture();
  const a=ctrl.executeAutoRecovery('restore');
  const b=ctrl.executeAutoRecovery('restore-again');
  assert.equal(a,b);
  await a;
  assert.deepEqual(counts,{start:1,stop:1,write:1});
});

test('old queued recovery may not stop a newer user session',async()=>{
  const {ctrl,counts}=fixture();
  ctrl.enqueueOp(async()=>{ctrl.activeCtrlGeneration++;ctrl.activeExtensionGeneration++;ctrl.configRevision++;ctrl.activeRequestId='manual';});
  await ctrl.executeAutoRecovery('restore');
  assert.deepEqual(counts,{start:0,stop:0,write:0});
});

test('toggle off then on cannot resurrect a stale queued retry',async()=>{
  const {ctrl,counts}=fixture();
  const p=ctrl.executeAutoRecovery('restore');
  ctrl.setAutoReconnectEnabled(false);
  ctrl.setAutoReconnectEnabled(true);
  await p;
  assert.deepEqual(counts,{start:0,stop:0,write:0});
});

for(const action of ['disable','stop','swap']) test('while the CONNECTING notification awaits, '+action+' preempts automatic launch',async()=>{
  const {ctrl,counts}=fixture();
  const pending=Promise.withResolvers(), reached=Promise.withResolvers();
  let first=true;
  ctrl.pushNotificationUpdate=async()=>{if(first){first=false;reached.resolve();await pending.promise;}};
  const p=ctrl.executeAutoRecovery('restore');
  await Promise.race([reached.promise,p.then(()=>assert.fail('did not reach CONNECTING'))]);
  if(action==='disable') ctrl.setAutoReconnectEnabled(false);
  if(action==='stop') void ctrl.stopSession();
  if(action==='swap') void ctrl.stopForControlledSwitch();
  pending.resolve();
  await p;
  await ctrl.opChain;
  assert.equal(counts.write,0);
  assert.equal(counts.start,0);
  assert.notEqual(ctrl.stateMachine.getState(),'CONNECTING');
});

test('off then on while release is pending cannot arm an obsolete deferred launch',async()=>{
  const {ctrl}=fixture();
  const pending=Promise.withResolvers(), reached=Promise.withResolvers();
  ctrl.stopSessionInternal=async()=>{
    reached.resolve();
    await pending.promise;
    ctrl.lastStopProbeSnapshot={phase:'stopping',generation:1,requestId:'old'};
  };
  const p=ctrl.executeAutoRecovery('restore');
  await Promise.race([reached.promise,p.then(()=>assert.fail('no pre-clean'))]);
  ctrl.setAutoReconnectEnabled(false);
  ctrl.setAutoReconnectEnabled(true);
  pending.resolve();
  await p;
  assert.equal(ctrl.rebuildGate.hasPendingRebuild(),false);
});

test('an explicit new retry after restoring permission owns a new operation',async()=>{
  const {ctrl,counts}=fixture();
  const old=ctrl.executeAutoRecovery('restore');
  ctrl.setAutoReconnectEnabled(false);
  ctrl.setAutoReconnectEnabled(true);
  const fresh=ctrl.executeAutoRecovery('next-outage');
  const separate=old!==fresh;
  await Promise.all([old,fresh]);
  assert.equal(separate,true);
  assert.deepEqual(counts,{start:1,stop:1,write:1});
});

test('manual startup remains possible with automatic reconnect disabled',async()=>{
  const {ctrl,counts}=fixture();
  ctrl.setAutoReconnectEnabled(false);
  await ctrl.startStage2SessionInternal(ctrl.lastProfile,ctrl.lastDnsPolicy,ctrl.lastTunConfig,true,false,false,true);
  assert.deepEqual(counts,{start:1,stop:0,write:1});
});

test('after delayed stop confirmation, a queued automatic launch cannot survive a switch-off and on', async()=>{
  const {ctrl,counts}=fixture();
  ctrl.stateMachine.completeDisconnected=()=>{};
  ctrl.telemetry.recordDisconnect=()=>{};
  ctrl.onStatePushHook=null;
  ctrl.rebuildGate.armPendingRebuild('auto_recovery','restore',1,1,'old',1,1);
  ctrl.handleStopVerifyOutcome({outcome:'confirmed_stopped',ctrlGeneration:1,stopGeneration:1,requestId:'old',snapshot:null},false,'mock');
  ctrl.setAutoReconnectEnabled(false);
  ctrl.setAutoReconnectEnabled(true);
  await ctrl.opChain;
  assert.equal(counts.start,0);
});
