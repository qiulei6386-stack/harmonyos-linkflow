// Offline soak for LinkFlow. Invoke with Node 24 and a frozen, verified source tree.
// No device APIs, servers, user data, installed apps or synthetic traffic leave this process.
// Only the retry scheduler uses wall-clock timers. Power observations are virtual.
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import assert from 'node:assert/strict';
import {setTimeout as sleep} from 'node:timers/promises';

const base = resolve(process.argv[2] || '.');
const rounds=process.argv[3]==='--batch' ? 128 : 1;
const until = process.argv[3] && rounds===1 ? Date.parse(process.argv[3]) : 0;
const seed = Number(process.argv[4] ?? 20261221);
if(!Number.isFinite(until) || !Number.isInteger(seed)) throw Error('Provide ISO deadline and integer seed');
let x = seed >>> 0;
function roll(stop) {
  x ^= x << 13; x ^= x >>> 17; x ^= x << 5;
  return (x >>> 0) % stop;
}
async function fixture(name, marker, names) {
  const f = resolve(base,'tests/stage2/'+name+'.test.mjs');
  const source = readFileSync(f,'utf8');
  const k = source.indexOf(marker);
  if (k < 0) throw Error('Fixture changed: '+name);
  const body = source.slice(0,k).replaceAll('import.meta.url',JSON.stringify(pathToFileURL(f).href));
  return import('data:text/javascript;base64,'+Buffer.from(body+'\nexport {'+names+'};').toString('base64'));
}
function production(name) {
  const s=readFileSync(resolve(base,'app/entry/src/main/ets/core/'+name+'.ets'),'utf8');
  return runInNewContext(stripTypeScriptTypes(s,{mode:'transform'}).replace(/^export /gm,'')+'\n'+name,{setTimeout,clearTimeout});
}
const {createSession}=await fixture('screen_off_transfer','function firstCheck(','createSession');
const {lab}=await fixture('ui_network_observer_lifetime',"test('UI ignores",'lab');
const {fixture:openStore,applied,compiled,target,primary,direct,self,confirmIfNeeded,resolution} =
  await fixture('split_scope_and_dedicated_regression',"test('全机智能分流",'fixture,applied,compiled,target,primary,direct,self,confirmIfNeeded,resolution');
const Retry=production('RetryScheduler');
const picker=new Retry();
const counters={windows:0,lockCycles:0,networkEvents:0,routePairs:0,fired:0};
const apps=['com.droi.tong','com.easy.hmos.abroad','com.huawei.hmos.browser'].sort();
const domains=['google.com','youtube.com','googlevideo.com','ytimg.com','chatgpt.com','openai.com','oaistatic.com'];
const cn=['baidu.com','jd.com','qq.com','taobao.com','alipay.com'];
const dayStart=Date.now();

function network() {
  const {subs,ctrl,env,notices,svc}=lab();
  const sub=subs[0];
  const expected=[false];
  let up=false;
  for(let i=0;i<800;i++) {
    const n=roll(12);
    if(n<2) {
      if(up) expected.push(false);
      if(n===0 || !up) sub.netUnavailable();
      else sub.netLost({netId:env.current});
      env.current=0; up=false;
    } else if(n<10) {
      if(!up) expected.push(true);
      if(!up || n===9) env.current=11+roll(4);
      up=true;
      if(n%2) sub.netAvailable({netId:env.current});
      else sub.netCapabilitiesChange({netHandle:{netId:env.current},netCap:{bearerTypes:[1]}});
    } else if(up && n===10) {
      sub.netCapabilitiesChange({netHandle:{netId:20},netCap:{bearerTypes:[2]}});
    } else {
      sub.netLost({netId:20});
    }
    assert.equal(ctrl.isPhysicalNetworkAvailable(),up,'network callback '+i);
    assert.equal(notices.length,expected.length);
    counters.networkEvents++;
  }
  assert.deepEqual(notices,expected);
  svc.stopNetworkMonitor();
  assert.ok(svc.getNetworkEvents().length<=100);
}
function screen() {
  const s=createSession({lowPower:!!roll(2),stream:true});
  const stale=s.pendingCheck().fn;
  s.setRate(1024+roll(256000));
  s.advance(roll(1200000));
  s.setRate(roll(30));
  const start=s.state();
  s.advance(start.at+610000);
  assert.ok(s.state().fired.length-start.fired.length<=2);
  s.idle();
  s.wake();
  const before=s.state();
  stale();
  assert.deepEqual(s.state(),before);
  assert.equal(before.due.length,0);
  counters.lockCycles++;
}
function routing() {
  const open=openStore();
  const s=open();
  applied(s.applySimpleSmartChoice(true,self));
  confirmIfNeeded(s);
  const restored=open();
  const current=resolution(restored);
  assert.deepEqual([...current.trustedApplications].sort(),apps);
  const host='r'+roll(100000);
  const g=host+'.'+domains[roll(domains.length)];
  const c=host+'.'+cn[roll(cn.length)];
  const regular=compiled(current);
  assert.deepEqual(target(regular,g),primary);
  assert.deepEqual(target(regular,c),direct);
  applied(restored.addUserDomainException(g,'direct',self,'exact'));
  applied(restored.addUserDomainException(c,'proxy',self,'exact'));
  confirmIfNeeded(restored);
  const after=compiled(resolution(open()));
  assert.deepEqual(target(after,g),direct);
  assert.deepEqual(target(after,c),primary);
  assert.deepEqual(target(after,'inner.'+g),primary);
  assert.deepEqual(target(after,'inner.'+c),direct);
  counters.routePairs+=6;
}
console.log(JSON.stringify({event:'start',at:new Date(),seed}));
do {
  if(until && Date.now()>=until) break;
  const iteration=++counters.windows;
  const previous=counters.fired;
  const lag=until ? Math.min(Math.max(1,until-Date.now()-250),64000+roll(42000)) : 12;
  picker.resetForGeneration(iteration);
  picker.schedule(iteration,lag,()=>{ throw Error('cancelled timer'); });
  assert.ok(picker.schedule(iteration,lag,()=>counters.fired++));
  assert.equal(picker.schedule(iteration-1,12,()=>assert.fail('old timer')),false);
  network();
  for(let i=0;i<8;i++) {screen();routing();}
  if(picker.hasPending()) await sleep(lag+50);
  assert.equal(counters.fired,previous+1);
  assert.ok(!picker.hasPending());
  console.log(JSON.stringify({event:'pass',at:new Date(),elapsedSeconds:Math.round((Date.now()-dayStart)/1000),nextSeed:x>>>0,...counters}));
} while (until ? until-Date.now()>1500 : counters.windows < rounds);
picker.dispose();
console.log(JSON.stringify({event:'end',at:new Date(),...counters}));
