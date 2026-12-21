// Portable offline acceptance gate for trusted LinkFlow sources on Node 24.
// All fixtures are local and synthetic. Neither account data nor device access is used.
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {resolve} from 'node:path';
const root=resolve(process.argv[2]??'.');
function data(file){
  const rows=execFileSync(process.execPath,[fileURLToPath(new URL(file,import.meta.url)),root],{encoding:'utf8',stdio:['ignore','pipe','pipe']});
  return rows.trim().split('\n').map(x=>JSON.parse(x));
}
const edges=data('destroy-edges.mjs'),late=data('destroy-late.mjs'),create=data('destroy-create.mjs');
let passed=0,failed=0;
function check(label,ok) {
  if(ok)passed++;else failed++;
  console.log((ok?'PASS ':'FAIL ')+label);
}
check('synthetic coverage',edges.length===14&&late.length===8&&create.length===6);
const row=(tier,mode)=>edges.find(e=>e.tier===tier&&e.mode===mode);
check('L3 cannot create after previous handle rejected teardown',!row(3,'no_stop').events.includes('create')&&!row(3,'no_stop').coreCalls.includes(33)&&row(3,'no_stop').final[1]!=='CONNECTED');
check('L3 must still resume after successful teardown',row(3,'success').final[1]==='CONNECTED'&&row(3,'success').coreCalls.includes(33));
for(const tier of [2,3]){
  check('L'+tier+' only one destroy even on synchronous stop',edges.filter(e=>e.tier===tier).every(e=>e.destroyCalls===1));
  check('L'+tier+' no unhandled cleanup rejections',edges.filter(e=>e.tier===tier).every(e=>e.unhandled.length===0));
  check('L'+tier+' stop joins a pending destroy',row(tier,'stop_during').stopped[2]==='PENDING'&&row(tier,'stop_during').final[2]==='FAILED');
  check('L'+tier+' stop after cleanup rejection keeps failure',row(tier,'stop_after').final[2]==='FAILED');
  check('L'+tier+' late failed destroy leaves new generation alone',row(tier,'stop_stale_owner').final[0]==='ACTIVE');
  check('L'+tier+' no silent cleanup rejection while running',row(tier,'no_stop').final[2]==='FAILED');
}
for(const key of ['same_gen','new_gen','same_gen_disk_only','new_gen_disk_only']){
  check('late result preserves the replacement '+key,late.filter(e=>e.fresh===key).every(e=>e.owner==='replacement'&&e.phase==='ACTIVE'&&e.fd===99));
}
check('L3 stop during new creation must not report success early',create.filter(e=>e.when==='during_create').every(e=>e.stop[2]!=='SUCCEEDED'&&e.final[2]===(e.failure?'FAILED':'SUCCEEDED')));
check('L3 expired creator never starts a new core',create.filter(e=>e.when==='after_timeout').every(e=>!e.coreCalls.includes(33)&&e.final[1]==='FAILED'));
check('L3 cleanup failure after invalid core read is recorded',create.find(e=>e.when==='reject_start'&&e.failure).final[2]==='FAILED');
console.log(JSON.stringify({passed,failed}));
if(failed>0)process.exitCode=1;
