// Offline only; use trusted LinkFlow sources, memory-only bridge and synthetic timer/connection.
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {setImmediate as drain} from 'node:timers/promises';
const test=resolve(process.argv[2]??'.','tests/stage2/reconnect_preference_races.test.mjs');
const src=readFileSync(test,'utf8');
if (!src.includes('// Use the real preference synchronizer')) throw Error('Fixture boundary missing');
const fixtureSrc=src.slice(0,src.indexOf('// Use the real preference synchronizer')).replaceAll('import.meta.url',JSON.stringify(pathToFileURL(test).href))+'\nexport {fixture};';
const {fixture}=await import('data:text/javascript;base64,'+Buffer.from(fixtureSrc).toString('base64'));
const rejects=[];
process.on('unhandledRejection',e=>rejects.push(e?.name??'unknown'));
for (const tier of [2,3]) for (const mode of ['no_stop','stop_during','stop_after','stop_reentrant','stop_stale_owner','null_rejection','success']) {
  const f=fixture(true,true), {ext,bridge,recovery,fd,events,coreCalls,jobs,advance,telemetry}=f;
  const old=Promise.withResolvers();
  let destroyCalls=0;
  const snap=()=>{const d=bridge.loadExtensionSnapshot(); return [d.lifecycleState,d.connectionStateMirror,d.destroyResult,d.lastErrorCode,d.coreErrorCode,d.previousTunFd,d.rebuildMarker?.operationId]};
  ext.vpnConnection={destroy(){destroyCalls++; if(mode==='stop_reentrant'&&destroyCalls===1)ext.onDestroy(); return old.promise}};
  if(tier===2)telemetry.map=()=>null;
  fd.resolve(33);
  const step=recovery.reportFault(7,'synthetic','ERR_TUN_IO_EXITED','synthetic',tier===2?'LEVEL_2_CORE_RESTART':'LEVEL_3_TUN_REBUILD');
  await advance(step.delayMs);
  const initial=snap();
  if(mode==='stop_during'||mode==='stop_stale_owner')ext.onDestroy();
  const stopped=snap();
  if(mode==='stop_stale_owner'){
    const replacement={...bridge.loadExtensionSnapshot(),generation:8,requestId:'test_8',lifecycleState:'ACTIVE',connectionStateMirror:'CONNECTED',coreRunning:true,tunFd:99,destroyResult:'NONE'};
    bridge.saveExtensionSnapshot(replacement,true);
    ext.activeGeneration=8; ext.activeRequestId='test_8'; ext.destroying=false;
  }
  if(mode==='success')old.resolve();
  else old.reject(mode==='null_rejection'?null:{code:888,message:'synthetic'});
  await drain();await drain();
  const after=snap();
  if(mode==='stop_after')ext.onDestroy();
  await drain();await drain();
  console.log(JSON.stringify({tier,mode,initial,stopped,after,final:snap(),destroyCalls,events,coreCalls,pending:jobs.size,pub:telemetry.publications.map(e=>e.code),unhandled:rejects.splice(0)}));
}
