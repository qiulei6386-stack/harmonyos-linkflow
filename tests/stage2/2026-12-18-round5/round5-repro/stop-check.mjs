// Run at LinkFlow 2b5c7cb repo root, Node 24. In-memory UI, OS and bridge, no phone or filesystem writes.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';
const read = name => fs.readFileSync('app/entry/src/main/ets/'+name+'.ets','utf8');
const src = (file,names) => names.map(name=>{
  const lines = read(file).split('\n');
  const i=lines.findIndex(s=>new RegExp('^  (public|private) (async )?'+name+'\\(').test(s));
  const j=lines.indexOf('  }',i+1);
  assert.ok(i>=0 && j>i);
  return lines.slice(i,j+1).join('\n');
}).join('\n');
const moduleCode = [
 read('common/ProbeModels'),
 read('common/VpnStateReconciler').replace(/import (?:type )?\{[^}]*\} from '.\/ProbeModels';/g,''),
 'export class Service {',
 src('services/SystemProbeService',['stopVpnProbe','readSnapshot','refreshSnapshotWithSystemCheck','finalizeExtensionSnapshotAfterOsStop']),'}',
 'export class Controller {',src('core/ConnectionController',['stopSessionInternal','syncStateFromRuntime']),'}',
 "const VPN_EXT_ABILITY_NAME='mock';const vpnExtension={stopVpnExtensionAbility:async ()=>{}};"
].join('\n');
const mod = stripTypeScriptTypes(moduleCode,{mode:'transform'});
const {Service,Controller,VpnStateReconciler, SystemVpnActiveCheck:OS}=await import('data:text/javascript;base64,'+Buffer.from(mod).toString('base64'));
async function replay(firstCheck, destroyResult='PENDING'){
  const noop=()=>{};
  let ui={generation:1,requestId:'mock',activeSplitMode:'ALLOW_LIST',authorizationGranted:true};
  let ext={...ui,lifecycleState:'TEARDOWN_STARTED',phase:'STOPPING',connectionStateMirror:'DISCONNECTING',destroyResult,
    extensionAlive:false,tunFd:-1,previousTunFd:7,coreRunning:false,lastErrorMessage:'',lastErrorCode:0,updatedAtMs:1};
  const bridge={loadExtensionSnapshot:()=>ext,saveExtensionSnapshot:s=>ext=s,loadUiControlState:()=>ui,
    saveUiControlState:s=>ui=s,clearRuntimeSingBoxConfig:noop,getIoStats:noop,
    loadReconciledSnapshot:os=>VpnStateReconciler.reconcile(ui,ext,os)};
  let reported=firstCheck, checks=0, state='CONNECTED', cardCancellations=0;
  const p=Object.assign(new Service(),{bridge,sessionGeneration:1,getBridge:()=>bridge,
    checkSystemVpnActive:async()=>{checks++;return reported;},appendUiEvent:noop});
  const stateMachine={getActiveGeneration:()=>1,getSnapshot:()=>({state}),
    beginDisconnecting:()=>state='DISCONNECTING',enterFailed:()=>state='FAILED',completeDisconnected:()=>state='DISCONNECTED'};
  const c=Object.assign(new Controller(),{probeService:p,activeStage2Mode:true,stateMachine,
    retryScheduler:{cancel:noop},connectWatchdog:{cancel:noop},reconnectPolicy:{onUserManualStop:noop},
    pushNotificationUpdate:noop,trafficHistoryStore:null,rateTracker:{reset:noop},
    notificationService:{cancelCard:()=>cardCancellations++},telemetry:{recordDisconnect:noop,updateIoStats:noop},
    absorbSystemMarkers:noop,ingestExtensionMetrics:noop});
  const stage=()=>({checks, state:c.syncStateFromRuntime().state,computedPhase:p.readSnapshot().phase,
    uiPhase:ui.phase,extensionState:ext.lifecycleState,cardCancellations});
  await c.stopSessionInternal('user_manual_stop',true);
  const atStop=stage();
  reported=OS.NO_VPN;
  for(let i=0;i<10;i++)c.syncStateFromRuntime();
  const after10Refreshes=stage();
  await p.refreshSnapshotWithSystemCheck();
  return {firstCheck,destroyResult,atStop,after10Refreshes,afterExplicitOsCheck:stage()};
}
const result={immediate:await replay(OS.NO_VPN),late:await replay(OS.VPN_STILL_ACTIVE),
  explicitError:await replay(OS.VPN_STILL_ACTIVE,'FAILED')};
assert.equal(result.immediate.atStop.state,'DISCONNECTED');
assert.equal(result.late.after10Refreshes.state,'DISCONNECTING');
assert.equal(result.late.after10Refreshes.checks,1);
assert.equal(result.late.afterExplicitOsCheck.computedPhase,'IDLE');
assert.equal(result.late.afterExplicitOsCheck.state,'DISCONNECTING');
assert.equal(result.explicitError.afterExplicitOsCheck.state,'FAILED');
console.log(JSON.stringify(result,null,2));
