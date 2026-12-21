import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
const test=resolve(process.argv[2]??'.','tests/stage2/reconnect_preference_races.test.mjs');
let src=readFileSync(test,'utf8');
if(process.argv[3])src=src.replace('readFileSync(new URL(`../../app/entry/src/main/ets/${name}.ets`, import.meta.url)', 'readFileSync(new URL(`../../app/entry/src/main/ets/${name}.ets`, ["common/VpnStateReconciler","services/SystemProbeService"].includes(name)?'+JSON.stringify(pathToFileURL(resolve(process.argv[3],'tests/stage2/test.mjs')).href)+':import.meta.url)');
const fixtureSrc=src.slice(0,src.indexOf('// Use the real preference synchronizer')).replaceAll('import.meta.url',JSON.stringify(pathToFileURL(test).href))+'\nexport {fixture};';
const {fixture}=await import('data:text/javascript;base64,'+Buffer.from(fixtureSrc).toString('base64'));
for(const cold of [false,true]) for(const entry of ['active','terminal','created'])for (const set of ['old','new']) {
 const f=fixture(true,true),ctrl=f.ctrl;
 const ui={...f.bridge.loadUiControlState(),requestId:'next',phase:'REQUESTING_AUTH',connectionStateMirror:'CONNECTING',authorizationGranted:null};
 f.bridge.saveUiControlState(ui);
 if(entry!=='active')f.bridge.saveExtensionSnapshot({...f.bridge.loadExtensionSnapshot(),extensionAlive:true,coreRunning:false,tunFd:-1,dataPlaneAttached:false,lifecycleState:entry==='terminal'?'ERROR':'CREATED',lastErrorCode:entry==='terminal'?-2005:0,coreErrorCode:entry==='terminal'?'ERR_TUN_IO_EXITED':'',connectionStateMirror:entry==='terminal'?'FAILED':'CONNECTING'},true);
 if(set==='new') {ctrl.activeRequestId=ui.requestId;ctrl.activeCtrlGeneration=ctrl.stateMachine.beginConnecting(ui.requestId,'test',f.nowForTest);ctrl.retryScheduler.resetForGeneration(ctrl.activeCtrlGeneration);}
 if(cold){ctrl.activeStage2Mode=false;ctrl.stateMachine.completeDisconnected(ctrl.activeCtrlGeneration,'test',f.nowForTest);}
 let stats={ingested:0,sync:0};
 ctrl.ingestExtensionMetrics=()=>stats.ingested++;
 ctrl.maybeRequestMetricsSync=()=>stats.sync++;
 try {const result=cold?ctrl.reattachFromRuntimeIfActive():ctrl.syncStateFromRuntime(); console.log(JSON.stringify({cold,set,entry,state:result.state,code:result.errorCode,...stats}));}catch(e){console.log(String(e).slice(0,90));}
}
