// Offline only; use trusted LinkFlow sources, memory-only bridge and synthetic timer/connection.
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {setImmediate as drain} from 'node:timers/promises';
const test=resolve(process.argv[2]??'.','tests/stage2/reconnect_preference_races.test.mjs');
const src=readFileSync(test,'utf8');
if (!src.includes('// Use the real preference synchronizer')) throw Error('Fixture boundary missing');
const fixtureSrc=src.replace("destroy: async () => { events.push('destroy new'); }","destroy: async () => {events.push('destroy new'); return telemetry.onDestroyNew();}").split("// Use the real preference synchronizer")[0].replaceAll('import.meta.url',JSON.stringify(pathToFileURL(test).href))+'\nexport {fixture};';
if (!fixtureSrc.includes('telemetry.onDestroyNew()')) throw Error('Fixture for new handle changed');
const {fixture}=await import('data:text/javascript;base64,'+Buffer.from(fixtureSrc).toString('base64'));
const rejects=[];
process.on('unhandledRejection',e=>rejects.push(e?.name??'unknown'));
for (const failure of [false,true]) for (const when of ['during_create','after_timeout','reject_start']){
  const {ext,bridge,recovery,fd,events,coreCalls,jobs,advance,telemetry}=fixture(true,true);
  const gate=Promise.withResolvers();
  const snap=()=>{const d=bridge.loadExtensionSnapshot();return [d.lifecycleState,d.connectionStateMirror,d.destroyResult,d.lastErrorCode,d.coreErrorCode,d.previousTunFd,d.rebuildMarker?.operationId]};
  telemetry.onDestroyNew=()=>gate.promise;
  if(when==='reject_start')telemetry.map=()=>null;
  const step=recovery.reportFault(7,'synthetic','ERR_TUN_IO_EXITED','synthetic','LEVEL_3_TUN_REBUILD');
  await advance(step.delayMs);
  if(when==='after_timeout')await advance(46000);
  const initial=snap();
  if(when==='during_create')ext.onDestroy();
  const stop=snap();
  fd.resolve(33);
  await drain();
  const before=snap();
  if(failure)gate.reject({code:888,message:'synthetic'}); else gate.resolve();
  await drain();await drain();
  const final=snap();
  console.log(JSON.stringify({when,failure,initial,stop,before,final,events,coreCalls,pending:jobs.size,pub:telemetry.publications.map(e=>e.code),unhandled:rejects.splice(0)}));
}
