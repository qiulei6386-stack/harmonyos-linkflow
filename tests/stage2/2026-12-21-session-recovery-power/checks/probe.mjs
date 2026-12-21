import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
const test=resolve(process.argv[2]??'.','tests/stage2/reconnect_preference_races.test.mjs');
let src=readFileSync(test,'utf8');
if(process.argv[3])src=src.replace('readFileSync(new URL(`../../app/entry/src/main/ets/${name}.ets`, import.meta.url)', 'readFileSync(new URL(`../../app/entry/src/main/ets/${name}.ets`, ["common/VpnStateReconciler","services/SystemProbeService"].includes(name)?'+JSON.stringify(pathToFileURL(resolve(process.argv[3],'tests/stage2/test.mjs')).href)+':import.meta.url)');
const fixtureSrc=src.slice(0,src.indexOf('// Use the real preference synchronizer')).replaceAll('import.meta.url',JSON.stringify(pathToFileURL(test).href))+'\nexport {fixture};';
const {fixture}=await import('data:text/javascript;base64,'+Buffer.from(fixtureSrc).toString('base64'));
let pass=0,fail=0;
function check(title,cond,values) {
 console.log(JSON.stringify({title,pass:cond,...values}));
 if(cond)pass++;else fail++;
}
const start=(f,id='B')=>f.bridge.saveUiControlState({...f.bridge.loadUiControlState(),requestId:id,phase:'REQUESTING_AUTH',connectionStateMirror:'CONNECTING',authorizationGranted:null});
const stop=(f,confirmed=true,id='B')=>f.bridge.saveUiControlState({...f.bridge.loadUiControlState(),requestId:id,desiredAction:'STOP',phase:'STOPPING',connectionStateMirror:'DISCONNECTING',stopConfirmedBySystem:confirmed});
for(const os of ['UNAVAILABLE','VPN_STILL_ACTIVE','NO_VPN']) {
 let f=fixture(); start(f);
 const s=await f.check(os);
 const action=f.bridge.loadUiControlState().desiredAction;
 const ext=f.bridge.loadExtensionSnapshot();
 check('start_'+os,s.requestId==='B'&&s.connectionStateMirror==='CONNECTING'&&s.tunFd===-1&&action==='START'&&ext.lifecycleState==='ACTIVE',{state:s.connectionStateMirror,fd:s.tunFd,action,ext:ext.lifecycleState});
 for(const outcome of ['NONE','SUCCEEDED','FAILED']) {
 f=fixture(); stop(f);
 f.bridge.saveExtensionSnapshot({...f.bridge.loadExtensionSnapshot(),destroyResult:outcome},true);
 const r=await f.check(os);
 const end=f.bridge.loadExtensionSnapshot();
 check('stop_'+os+'_'+outcome,r.connectionStateMirror===(os==='NO_VPN'?'DISCONNECTED':'DISCONNECTING')&&r.tunFd===-1&&end.requestId==='test_7'&&end.lifecycleState==='ACTIVE',{state:r.connectionStateMirror,fd:r.tunFd,end:end.lifecycleState});
 }
}
for(const id of ['B','test_7','']) {
 const f=fixture(); start(f,id);
 const sync=f.ctrl.probeService.syncControlStateConnected(7,id,'ALLOW_LIST');
 check('sync_'+id,sync===(id!=='B'),{sync});
}
for(const phase of ['ERROR','IDLE']) {
 const f=fixture();start(f);
 f.bridge.saveExtensionSnapshot({...f.bridge.loadExtensionSnapshot(),lifecycleState:phase==='ERROR'?'ERROR':'DESTROYED',phase,connectionStateMirror:phase==='ERROR'?'FAILED':'DISCONNECTED',extensionAlive:false,tunFd:-1},true);
 const s=f.ctrl.probeService.readSnapshot();
 check('start_'+phase,s.requestId==='B'&&s.connectionStateMirror==='CONNECTING',{state:s.connectionStateMirror});
}
{
 const f=fixture(), svc=f.ctrl.probeService, pending=Promise.withResolvers(); let hits=0;
 start(f);
 svc.checkSystemVpnActive=async()=>{hits++;return hits===1?pending.promise:'VPN_STILL_ACTIVE';};
 const p=svc.refreshSnapshotWithSystemCheck();
 f.bridge.saveExtensionSnapshot({...f.bridge.loadExtensionSnapshot(),requestId:'B'},true);
 const q=svc.refreshSnapshotWithSystemCheck();
 pending.resolve('NO_VPN');
 await Promise.all([p,q]);
 const curr=svc.readSnapshot();
 check('shared-os-check',hits===2&&curr.connectionStateMirror==='CONNECTED'&&f.bridge.loadUiControlState().desiredAction==='START',{hits,state:curr.connectionStateMirror});
}
{
 const f=fixture(); start(f,'test_7');
 const prev=f.bridge.loadExtensionSnapshot();
 f.bridge.saveExtensionSnapshot({...prev,lifecycleState:'CREATED',phase:'REQUESTING_AUTH',connectionStateMirror:'CONNECTING',tunFd:-1,dataPlaneAttached:false,coreRunning:false},true);
 await f.check('NO_VPN');
 start(f);
 f.bridge.saveExtensionSnapshot({...prev,requestId:'B'},true);
 const curr=f.ctrl.probeService.readSnapshot();
 check('cache-replaced',curr.connectionStateMirror==='CONNECTED'&&curr.osVpnCheck==='UNAVAILABLE',{state:curr.connectionStateMirror,os:curr.osVpnCheck});
}
for (const id of ['B','test_7']) {
 const f=fixture();stop(f,true,id);f.bridge.saveExtensionSnapshot({...f.bridge.loadExtensionSnapshot(),destroyResult:'FAILED'},true);
 const svc=f.ctrl.probeService;svc.checkSystemVpnActive=async()=>'NO_VPN';
 const snap=await svc.reconcilePendingStopWithSystemCheck(7,id);
 check('bounded_stop_'+id,snap.connectionStateMirror===(id==='B'?'DISCONNECTED':'FAILED')&&f.bridge.loadUiControlState().phase===(id==='B'?'IDLE':'STOPPING'),{state:snap.connectionStateMirror,phase:f.bridge.loadUiControlState().phase});
}
console.error({pass,fail});process.exitCode=fail?1:0;
