// Independent offline acceptance. No network, SDK, device, user profile, or write to source tree.
// Node >= 24. LINKFLOW_SRC=... node --test failover.integration.test.mjs
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';

const dir = path.dirname(fileURLToPath(import.meta.url));
const root = process.env.LINKFLOW_SRC || process.cwd();
const read = name => fs.readFileSync(path.join(root,'app/entry/src/main/ets',name+'.ets'),'utf8');
const js = src => stripTypeScriptTypes(src, {mode:'transform'});
const modules = {};
function load(rel, ...expose) {
  const body = js(read(rel)).replace(/^import .*;$/gm,'').replace(/^export /gm,'');
  const m = Function(...Object.keys(modules), body + '\nreturn {' + expose.join(',') + '}')(...Object.values(modules));
  Object.assign(modules,m);
}
load('common/ProbeModels','ConnectionState','Stage1ProbePhase','ExtensionLifecycleState','SystemVpnActiveCheck','StateTransitionGuard','VpnDestroyResult','SplitTunnelMode','DesiredVpnAction','TUNNEL_REBUILD_MARKER_TTL_MS','createIdleVpnSnapshot','createDefaultUiControlState','createDefaultExtensionSnapshot');
load('common/Sanitizer','Sanitizer');
load('common/VpnStateReconciler','VpnStateReconciler');
load('common/VpnEventProtocol','VpnEventProtocol','VPN_EVENT_CODE_ERROR','VPN_EVENT_CODE_RECOVERY');
for (const name of ['ConnectionStateMachine','ConnectionDiagnostics','NetworkEventCoalescer','ReconnectPolicy','RetryScheduler','GradedRecoveryExecutor','LocaleManager','NodeFailoverPolicy']) load('core/'+name,name);
const S=modules.ConnectionState;
const L4='ERR_RECOVERY_TERMINAL_L4';
const NOOP=()=>{};
const injected = {
  ...modules,
  PrivacyConsent: {isCurrent:()=>true, setAccepted:()=>true},
  EntryAbility: {refreshPrivacyConsent:NOOP},
  SubscriptionFetchService:{cancelForPrivacy:NOOP}, RulePackUpdateFetchService:{cancelForPrivacy:NOOP},
  HarmonyAppVisibilityService:{cancelPendingRefresh:NOOP},
  NativeCoreAdapter: {notifyNetworkChange:()=>({ok:false}),stopCore:NOOP,startCore:()=>({ok:false,running:false,errorCode:'stub'})}
};
// Extract ordinary class methods (two-space member indent) and run original source in memory.
// An unknown method is a harness incompatibility, never a product failure.
function compile(rel,names) {
  const src=read(rel);
  const methods=names.map(name=>{
    const opt=name.startsWith('?'); if(opt) name=name.slice(1);
    const prefix = new RegExp('^  (?:private |public )?(?:async )?'+name+'\\(','m');
    const found = src.search(prefix);
    if(found<0 && opt) return '';
    assert.ok(found>=0,'missing method '+name);
    const body=src.slice(found);
    const end=body.search(/^  \}\s*$/m);
    assert.ok(end>0,'missing end of '+name);
    return body.slice(0,end+3);
  });
  return Function(...Object.keys(injected), js('class Subject {\n'+methods.join('\n')+'\n}') + '\nreturn Subject;')(...Object.values(injected));
}
const Page = compile('pages/Index',[
  'syncBackgroundQuickSurfaceFromController','evaluateNodeFailover','?evaluateNodeFailoverInBackground','?decideNodeFailover',
  'runAutomaticFailover','isFailoverSwitchCancelled','startFailoverTargetFromIdle','cleanupUnfinishedSwitchAttempt',
  'verifyFailoverPreservedBlueprint','hasActiveClashRoutingGroup','resolveExtraOutboundsForSplit','isConnectionStateBusyForProfileMutation',
  'cancelAnyInFlightSwitch','withdrawConsent'
]);
const Controller=compile('core/ConnectionController',[
  'setOnStatePushHook','rearmExtensionCommonEvent','runAuthorizedEndToEndVerify','handleNetworkEvent','getLastEndToEndEvidence','invalidateInFlightVerification','notifyMetricsWaiters',
  'getStateSnapshot','isPhysicalNetworkAvailable','isManuallyStoppedOrRevoked','reconcileIntoStateMachine','syncOrReadStateForUi'
]);
const Extension=compile('vpn/LinkFlowVpnExtensionAbility',['ensureRecoveryExecutor','?recoveryIntentMatches','buildBaseSnapshot','buildRecoverySummary','currentRebuildMarker','saveExtensionSnapshot']);
export {modules,create,generatedTerminal};
function create({allow=true,armed=true}={}) {
  const page=new Page(),ctrl=new Controller(),policy=new modules.NodeFailoverPolicy(()=>true);
  const sm=new modules.ConnectionStateMachine(), rp=new modules.ReconnectPolicy();
  const gen=sm.beginConnecting('sim','sim',100);
  sm.confirmConnected(gen,4,true,true,'active',120);
  rp.onUserStartRequested();
  const failoverSettings={enabled:true,pinned:false,candidateProfileIds:['backup','fallback']};
  policy.updateSettings(failoverSettings);
  if(armed)policy.onUserStarted(100);
  const starts=[], stops=[], attempts=[], applied={tag:'last-applied'}, dns={tag:'original'}, split={
    valid:true,requiresScopeConfirmation:false,candidateScopeFingerprint:'one-browser',serviceNodeBindings:[{profileId:'dedicated',serviceId:'google_youtube'}],rawServiceNodeBindingKeys:['google_youtube=dedicated']
  };
  const gate=Promise.withResolvers();
  const status={selected:'primary',pushes:0,revoked:false};
  const extension={generation:gen,updatedAtMs:200,extensionAlive:true};
  let deliver;
  Object.assign(ctrl,{
    stateMachine:sm,reconnectPolicy:rp,uiNetCoalescer:new modules.NetworkEventCoalescer(),activeCtrlGeneration:gen,
    activeStage2Mode:true,activeExtensionGeneration:gen,retryScheduler:new modules.RetryScheduler(),connectWatchdog:new modules.RetryScheduler(),
    telemetry:{recordMarker:NOOP,recordNetworkSwitch:NOOP,recordDisconnect:NOOP,recordAuthDenied:NOOP},
    probeService:{getBridge:()=>({loadExtensionSnapshot:()=>extension}),rearmExtensionStateSubscription:fn=>{deliver=fn}}, lastEndToEnd:{status:'UNTESTED',checkedAtMs:0},
    isReattachVerificationPending:()=>false,getTelemetrySnapshot:()=>({continuousTunnelUptimeMs:0}),
    getScopeSyncStatus:()=>({}), syncStateFromRuntime:()=>sm.getSnapshot(),pushNotificationUpdate:NOOP,
    getActiveScopeReceipt:()=>({active:true}),setAutoReconnectEnabled:v=>rp.setAutoReconnectEnabled(v),
    startFormalClientSession:(...args)=>{starts.push(args);return gate.promise},
    stopSessionIfGenerationMatches:async(g,why)=>{stops.push([g,why]);return {state:S.DISCONNECTED,generation:g}},
    safeResetUnverifiedSession:async()=>({state:S.DISCONNECTED})
  });
  Object.assign(page,{
    nodeFailoverPolicy:policy,controller:ctrl,settingsSnap:{mtu:1450,allowBackgroundRun:allow,autoReconnectOnNetworkSwitch:true,lowPowerModeEnabled:true},
    isPhysicalOnline:true,failoverSettings,clashGroupsDoc:{activeGroupId:'',activeSourceId:''},rulePackManager:null,serviceGroupsDoc:{packVersion:'v1'},
    activeSwitchExec:null,uiVisible:false,withdrawing:false,isBusy:false,isSwitchingProfile:false,isStoppingBusy:false,
    profileStore:{
      getSelectedProfileId:()=>status.selected,selectProfile:id=>{status.selected=id;return true},
      resolveProfileForConnect:id=>({ok:true,profile:{id}}),
      resolveExtraProfilesForRouting:ids=>({ok:true,entries:ids.map(profileId=>({profileId}))})
    },
    probeService:{getLastOsVpnCheck:()=>modules.SystemVpnActiveCheck.NO_VPN},splitStore:{},
    lastFailoverBlueprint:{receiptVerified:true,appliedScopeFingerprint:'one-browser',splitResolution:split,
      appliedSplitSnapshot:applied,dnsPolicy:dns,mtu:1380,rulePackVersion:'v1',serviceGroupsVersion:'v1',dedicatedProfileIds:['dedicated']},
    profileNameOf:id=>id,getLocalizedBundle:()=>({failoverSwitchingNow:'switch',failoverSwitchDone:'done',failoverContextUnverifiedPaused:'paused'}),
    buildCurrentRulePackContext:()=>({packVersion:'v1'}), setHomeFeedback:NOOP,updateQuickSurfaceStatusText:NOOP,
    refreshNodeFailoverView:NOOP,refreshProfilesView:NOOP,refreshNodeFailoverLists:NOOP,syncRuntimeAndRefreshUi:NOOP,
    cancelActiveSmartNodeSelection:NOOP,getUIContext:()=>({getHostContext:()=>({})}),stopForegroundDisplayTimer:NOOP,
    autoRefreshCoordinator:{cancelAll:NOOP},clearDiagnosticPreview:NOOP,cancelActiveBatchLatencyTest:NOOP,onRevoked:v=>{status.revoked=v}
  });
  const run=page.runAutomaticFailover.bind(page);
  page.runAutomaticFailover=(...args)=>{const p=run(...args); attempts.push(p); return p};
  const push=()=>{status.pushes++;page.syncBackgroundQuickSurfaceFromController(false,true)};
  const wake=()=>{page.uiVisible=true;page.isPhysicalOnline=ctrl.isPhysicalNetworkAvailable();page.evaluateNodeFailover(sm.getSnapshot(),{endToEnd:ctrl.getLastEndToEndEvidence()})};
  ctrl.setOnStatePushHook(()=>page.uiVisible?wake():push());
  ctrl.rearmExtensionCommonEvent();
  const network=(kind,id)=>ctrl.handleNetworkEvent(kind,id,['WIFI']);
  network('netAvailable',7);
  function terminal(coreErrorCode=L4,detail={}) {
    Object.assign(extension,{phase:modules.Stage1ProbePhase.ERROR,lastErrorCode:-2005,lastErrorMessage:'simulated terminal',coreErrorCode,
      recoverySummary:{episodeStage:'TERMINAL_FAILURE'}, ...detail});
    ctrl.reconcileIntoStateMachine({...extension},extension);
    assert.equal(sm.getState(),S.FAILED);
    deliver({epoch:gen,code:modules.VPN_EVENT_CODE_ERROR});
  }
  async function settle(){
    gate.resolve({generation:gen+1,state:S.CONNECTED});
    await Promise.all(attempts);
  }
  return {ctrl,gen,sm,policy,page,rp,network,push,wake,terminal,starts,stops,attempts,settle,status,split,dns,applied,deliver};
}
function generatedTerminal(t,reason='FAKE_TUNNEL_FAILURE') {
  t.mock.timers.enable({apis:['Date','setTimeout'],now:1000000});
  const ext=new Extension();let saved;
  Object.assign(ext,{destroying:false,coreRunning:true,activeGeneration:1,currentTunFd:4,activeSingBoxConfigJson:'{}',
    activeWant:{},activeRequest:{requestId:'test',generation:1},activeRequestId:'test',context:{},recoveryExecutor:null,netCoalescer:new modules.NetworkEventCoalescer(),
    recordEvent:NOOP,publishStateEvent:NOOP,bridge:{loadUiControlState:()=>({generation:1,requestId:'test',desiredAction:'START',authorizationGranted:true}),saveExtensionSnapshot:snap=>{saved=structuredClone(snap)}},
    rebuildTunnelForRecovery:(why,g,op)=>ext.recoveryExecutor.onTunnelRebuildOutcome(g,false,why,op)
  });
  ext.ensureRecoveryExecutor();
  const executor=ext.recoveryExecutor;
  executor.startSession(1);
  executor.reportFault(1,'one',reason,'simulated tunnel fault');
  for(let i=0;i<10&&!saved;i++) t.mock.timers.tick(60000);
  assert.ok(saved,'the extension must write a terminal snapshot');
  assert.equal(saved.recoverySummary.episodeStage,'TERMINAL_FAILURE');
  assert.equal(saved.lastErrorCode,-2005);
  return saved;
}

test('real automatic switch starts one verified session with original scope, DNS, MTU and dedicated path', async()=>{
  const h=create();h.terminal();
  for(let i=0;i<10;i++)h.push();
  h.wake();await h.settle();
  for(let i=0;i<10;i++)h.wake();
  assert.equal(h.attempts.length,1);assert.equal(h.starts.length,1);
  const [profile,scope,dns,mtu,low,auto,background,dedicated]=h.starts[0];
  assert.deepEqual([profile.id,scope,dns,mtu,low,auto,background,dedicated],['backup',h.split,h.dns,1380,true,true,true,[{profileId:'dedicated'}]]);
  assert.equal(h.page.appliedSplitSnapshot,h.applied);assert.equal(h.status.selected,'backup');
});
test('real L1-L3 exhaustion event for tunnel failure reaches policy without fabricating an L4 code',async t=>{
  const saved=generatedTerminal(t);
  const h=create();h.terminal(saved.coreErrorCode,saved);await h.settle();
  const s=saved.recoverySummary;
  t.diagnostic(JSON.stringify({tiers:[s.l1Calls,s.l2Calls,s.l3Calls,s.l4Calls],
    extension:saved.coreErrorCode,controller:h.sm.getSnapshot().errorCode,decision:h.policy.getStatus(Date.now()).stateCode}));
  assert.equal(h.starts.length,1);
});
test('non-recoverable configuration error must never select backup',async t=>{
  const s=generatedTerminal(t,'ERR_CONFIG_INVALID');const h=create();
  h.terminal(s.coreErrorCode,s);await h.settle();assert.equal(h.starts.length,0);
});
test('real controller network restoration alone wakes eligible L4 decision once without a second extension event',async t=>{
  const h=create();
  h.network('netLost',7);h.terminal();assert.equal(h.starts.length,0);
  for(let i=0;i<8;i++)h.network('netAvailable',8);
  await h.settle();
  t.diagnostic(JSON.stringify({physicalOnline:h.ctrl.isPhysicalNetworkAvailable(),pushes:h.status.pushes,starts:h.starts.length}));
  assert.equal(h.starts.length,1);
});
test('offline L4 with a follow-up extension push starts one backup after restoration',async()=>{
  const h=create();
  h.network('netLost',7);h.terminal();assert.equal(h.starts.length,0);
  h.network('netAvailable',8);h.push();h.push();h.wake();
  await h.settle();assert.equal(h.starts.length,1);
});
test('an old offline verification must not block later terminal failover after physical recovery',async()=>{
  const h=create();
  h.network('netLost',7);assert.equal(h.ctrl.isPhysicalNetworkAvailable(),false);
  const offline=await h.ctrl.runAuthorizedEndToEndVerify('',true,'primary');
  assert.equal(offline.status,'OFFLINE_PHYSICAL');h.terminal();assert.equal(h.starts.length,0);
  h.network('netAvailable',8);h.push();h.wake();await h.settle();assert.equal(h.starts.length,1);
});
test('revoking consent before L4 blocks stale background and foreground decisions',async()=>{
  const h=create();await h.page.withdrawConsent();assert.equal(h.status.revoked,true);
  h.terminal();h.wake();await h.settle();assert.equal(h.attempts.length,0);assert.equal(h.starts.length,0);
});
test('revoking consent while awaiting a backup rejects the late successful connection and cleans up its generation only',async()=>{
  const h=create();h.terminal();assert.equal(h.starts.length,1);
  await h.page.withdrawConsent();await h.settle();h.push();h.wake();
  assert.equal(h.starts.length,1);assert.deepEqual(h.stops.map(s=>s[0]),[h.gen+1]);
  assert.equal(h.status.selected,'primary');assert.equal(h.page.activeSwitchExec,null);assert.equal(h.policy.getStatus(Date.now()).lastSwitch,null);
});
test('system revocation between start and result leaves a new manual selection untouched',async()=>{
  const h=create();h.terminal();assert.equal(h.starts.length,1);
  h.ctrl.manuallyStoppedOrRevoked=true;
  h.sm.enterActionRequired(h.gen,'AUTH_DENIED','denied',Date.now());
  h.push();h.status.selected='manual';await h.settle();
  assert.equal(h.status.selected,'manual');assert.deepEqual(h.stops.map(s=>s[0]),[h.gen+1]);assert.equal(h.page.lastFailoverBlueprint,null);
});
test('a stale L4 push after a manual stop never claims even a policy switch',async()=>{
  const h=create();h.ctrl.manuallyStoppedOrRevoked=true;
  h.terminal();await h.settle();assert.equal(h.starts.length,0);assert.equal(h.attempts.length,0);
});
test('a stale error event for an old extension generation is ignored even after cooldown', async t=>{
  t.mock.timers.enable({apis:['Date'],now:1000000});
  const h=create();h.terminal();await h.settle();
  h.ctrl.activeExtensionGeneration=h.gen+1;
  const before=h.status.pushes;
  t.mock.timers.tick(31*60*1000);
  for(let i=0;i<20;i++)h.deliver({epoch:h.gen,code:modules.VPN_EVENT_CODE_ERROR});
  assert.equal(h.status.pushes,before);assert.equal(h.starts.length,1);
});
test('non-node terminal conditions cannot initiate an automatic connection',async()=>{
  for(const error of ['ERR_MTU_MISMATCH','ERR_RECOVERY_RATE_LIMITED','ERR_TUN_REBUILD_FAILED','ERR_CONFIG_MISSING']) {
    const h=create();h.terminal(error);h.push();h.wake();await h.settle();
    assert.equal(h.starts.length,0,error);
  }
});
test('background opt-out and cold start are respected',async()=>{
  const cold=create({armed:false});cold.terminal();cold.wake();await cold.settle();assert.equal(cold.starts.length,0);
  const h=create({allow:false});h.terminal();assert.equal(h.starts.length,0);h.wake();h.wake();await h.settle();assert.equal(h.starts.length,1);
});
