// Node 24; trusted local ArkTS sources only. No network, devices or app data.
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
import {setImmediate as drain} from 'node:timers/promises';
const test=resolve(process.argv[2]??'.','tests/stage2/reconnect_preference_races.test.mjs');
const src=readFileSync(test,'utf8').replace('protectProcessNet: async () => {},','protectProcessNet: async () => { if(telemetry.holdProtect){events.push("protect");await telemetry.holdProtect.promise;} },');
const fixtureSrc=src.slice(0,src.indexOf("// Use the real preference synchronizer")).replaceAll('import.meta.url',JSON.stringify(pathToFileURL(test).href))+'\nexport {fixture};';
const {fixture}=await import('data:text/javascript;base64,'+Buffer.from(fixtureSrc).toString('base64'));
export async function probe(mode,settle='success',lag=false) {
 const {ext,bridge,events,jobs,advance,fd,recovery,coreCalls,telemetry}=fixture(true,true);
 let revision=1,enabled=true;
 const prefs=(on,watch=true)=>{revision++;enabled=on;if(watch)ext.handleRuntimePreferenceUpdate();};
 ext.bridge.loadRuntimePreferences=()=>({generation:7,prefsRevision:revision,updatedAtMs:100+revision,userLowPowerMode:true,userBaseMemLimitMb:32,autoReconnectEnabled:enabled,allowBackgroundRun:true,allowFreeOsMemoryOnDrop:false,uiVisible:true});
 const gate=Promise.withResolvers();
 ext.vpnConnection.destroy=()=>{events.push('destroy old');return gate.promise;};
 const stop=()=>bridge.saveUiControlState({...bridge.loadUiControlState(),generation:8,desiredAction:'STOP',phase:'STOPPING',connectionStateMirror:'DISCONNECTING'});
 const net=(on,epoch)=>ext.applyCoalescedNetworkDecision(on?'netAvailable':'netUnavailable',on?3:0,{changeKind:on?'RESTORED':'OFFLINE',networkEpoch:epoch,shouldNotifyCore:true,effectiveAvailable:on,effectiveNetId:on?3:0,effectiveBearer:on?'WIFI':'NONE',coreNetPayload:on?'WIFI':'NONE',physicalIdentityChanged:true});
 const snap=()=>{
  const s=bridge.loadExtensionSnapshot(),r=recovery.getStats();
  return [s.connectionStateMirror,s.coreErrorCode??'-',s.destroyResult,s.rebuildMarker?.operationId??0,s.appliedAutoReconnectEnabled,r.episodeStage,r.userDesiresConnected,r.autoReconnectEnabled,r.tunRebuildCalls,jobs.size];
 };
 const start=recovery.reportFault(7,'error','ERR_TUN_IO_EXITED','synthetic','LEVEL_3_TUN_REBUILD');
 await advance(start.delayMs);
 if(mode.includes('offline')) net(false,2);
 if(mode.includes('pause')) await advance(46000);
 if(mode.includes('drain')) {net(true,3); await advance(0);}
 const protectedGate=mode.includes('protect'),post=mode.includes('post');
 const release=async()=>{if(settle==='success')gate.resolve();else gate.reject({code:888,message:'synthetic'});await drain();await drain();await advance(0);};
 if(protectedGate)telemetry.holdProtect=Promise.withResolvers();
 if(protectedGate||post)await release();
 if(protectedGate&&!events.includes('protect'))throw Error('protect not reached');
 if(mode.includes('storm')) {
   for(let i=0;i<20;i++){net(false,4+i*2);await advance(20);net(true,5+i*2);await advance(3250);}
 }
 if(mode.includes('stop'))stop();
 if(mode.includes('destroyed')){ext.onDestroy();ext.onDestroy();}

 if(mode.includes('disable'))prefs(false,!lag);
 if(mode.includes('toggle')){prefs(false);prefs(true);}
 if(mode.includes('late'))await advance(46000);
 if(mode.includes('endstop')){ext.onDestroy();ext.onDestroy();}

 const mid=snap();
 if(!mode.includes('hang'))fd.resolve(33);
 if(protectedGate){telemetry.holdProtect.resolve();await drain();await drain();await advance(0);}else if(!post)await release();
 const early=snap();
 if(mode.includes('more')){net(false,4);net(true,5);net(false,6);net(true,7);}
 if(!mode.includes('drain')&&mode.includes('offline'))net(true,8);
 await advance(61000);
 const end=snap();
 return {mode,settle,lag,mid,early,end,events,coreCalls,pub:telemetry.publications.map(e=>e.code)};
}
if (import.meta.url===pathToFileURL(process.argv[1]).href) {
 for(const mode of ['normal','disable','disable_hang','toggle','stop','stop_late','offline','offline_late','offline_disable','offline_pause_disable','offline_pause_stop','offline_pause_drain','offline_pause_drain_more','offline_pause_drain_disable','offline_pause_drain_toggle','offline_pause_drain_stop','offline_pause_drain_stop_late']) {
  for(const settle of ['success','failure'])for(const lag of mode.includes('disable')?[true,false]:[false])console.log(JSON.stringify(await probe(mode,settle,lag)));
 }
}
