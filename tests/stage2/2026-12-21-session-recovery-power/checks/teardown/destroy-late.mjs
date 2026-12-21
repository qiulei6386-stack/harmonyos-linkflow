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
for (const fresh of ['same_gen','new_gen','same_gen_disk_only','new_gen_disk_only'])for(const rejected of [true,false]){
  const f=fixture(true,true), {ext,bridge,recovery,fd,events,coreCalls,jobs,advance,telemetry}=f;
  const old=Promise.withResolvers();
  ext.vpnConnection={destroy(){return old.promise}};
  ext.onDestroy();
  const same=fresh.includes('same');
  const replacement={...bridge.loadExtensionSnapshot(),generation:same?7:8,requestId:'replacement',lifecycleState:'ACTIVE',phase:'TUN_PROBE_ACTIVE',dataPlaneAttached:true,extensionAlive:true,connectionStateMirror:'CONNECTED',coreRunning:true,tunFd:99,destroyResult:'NONE'};
  bridge.saveExtensionSnapshot(replacement,true);
  if(!fresh.endsWith('disk_only')){
    ext.activeGeneration=replacement.generation;ext.activeRequestId='replacement';ext.destroying=false;
    ext.vpnConnection={destroy:async()=>{events.push('destroy replacement')}}; ext.currentTunFd=99; ext.coreRunning=true;
  }
  if (rejected) old.reject({code:888,message:'synthetic'}); else old.resolve();
  await drain();
  const d=bridge.loadExtensionSnapshot();
  console.log(JSON.stringify({fresh,rejected,generation:d.generation,owner:d.requestId,phase:d.lifecycleState,destroy:d.destroyResult,fd:d.tunFd,unhandled:rejects.splice(0)}));
}
