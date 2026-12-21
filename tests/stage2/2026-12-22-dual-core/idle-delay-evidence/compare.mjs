import {readFileSync,writeFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import assert from 'node:assert/strict';
// Test-only virtual clock. No application source is written or loaded from a modified tree.
// In the alternate trace, the fixture excludes bytes sent before the final verified
// close at an already scheduled long observation. No second timer is added.
async function plan(root, alternate=false) {
 const file=resolve(root,'tests/stage2/screen_off_transfer.test.mjs');
 let code=readFileSync(file,'utf8').split('function firstCheck(')[0];
 function replace(a,b){
   assert.equal(code.split(a).length,2,a);
   code=code.replace(a,b);
 }
 replace('import.meta.url',JSON.stringify(pathToFileURL(file).href));
 replace('let bytesPerSecond = MiB;',`let bytesPerSecond = MiB;
   const extra=arguments[0] || {};
   let lastClose=null,stopBytes=0;
   function data() {
    if(extra.flag==='missing')return undefined;
    const confirmed=lastClose!==null && !streaming && bytes===stopBytes &&
                      time-lastClose>=20_000 && extra.flag!=='abnormal';
    return {activeTotal:streaming || extra.flag==='busy'?1:0,
            quietAfterClose:extra.flag==='wrongType'?'true':confirmed};
   }`);
 replace('const baseMb = lowPower ? 32 : 40;', 'const baseMb=extra.memory ?? (lowPower?32:40);');
 replace('allowFreeOsMemoryOnDrop:true, uiVisible:visible','allowFreeOsMemoryOnDrop:extra.allow ?? true, uiVisible:visible');
 replace('getPowerMode:()=>600','getPowerMode:()=>extra.system ?? 600');
 replace('getLevel:()=>0','getLevel:()=>extra.thermal ?? 0');
 replace('activeConnections:streaming ? 1 : 0,','activeConnections:streaming||extra.flag==="busyTop" ? 1 : 0, connectionLifecycle:data(),');
 replace('updates.push({at:time,mode});','updates.push({at:time,mode,command});');
 replace('activeMemLimitMb:baseMb,uiVisibleHint','activeMemLimitMb:baseMb,allowFreeOsMemoryOnDrop:extra.allow ?? true,uiVisibleHint');
 replace('stop(){streaming=false;},',`stop(){streaming=false;lastClose=time;stopBytes=bytes;},
     restart(){streaming=true;lastClose=null;},lateBytes(){bytes+=1;},`);
 if(alternate)replace('first[1].fn();',`
      const life=data();
      if(ext.lastPowerScenario==='POWER_SAVE_OR_THERMAL' && ext.screenOffCooldownStep>=2 &&
        !streaming && extra.flag!=='busyTop' && life?.activeTotal===0 && life.quietAfterClose===true){
        ext.cooldownStartRxBytes=Math.round(bytes);ext.cooldownStartTxBytes=1000;
      }
      first[1].fn();
    `);
 return (await import('data:text/javascript;base64,'+Buffer.from(code+'export {createSession};').toString('base64'))).createSession;
}
const [original,candidate]=await Promise.all([plan(process.argv[2]),plan(process.argv[2],true)]);
const profiles=[
 {key:'normal',lowPower:false},
 {key:'preference',lowPower:true},
 {key:'system',system:601,lowPower:false},
 {key:'extreme',system:603,lowPower:false},
 {key:'hot',thermal:3,lowPower:false},
 {key:'veryHot',thermal:7,lowPower:true,system:603}
];
const options=(p,x={})=>({memory:32,allow:false,stream:true,...p,...x});
const compact=s=>{
 const x=s.state();
 return {first:s.updates.find(u=>u.at>=0&&u.mode==='screen_off')?.at??null,
  fired:x.fired,reads:x.reads,snapshots:x.snapshots,mode:x.mode,pending:x.due,commands:s.updates.map(c=>[c.at,c.command])};
};
const pair=(p,assign)=>{
 const build=f=>{const s=f(p);assign(s);return compact(s)};
 return {original:build(original),candidate:build(candidate)};
};
function scenario(s,h=180000,t=780000) {s.advance(h);s.stop();s.advance(t);s.idle();}
const result={steady:{},events:{},tests:{},sweep:{}};
for(const p of profiles) {
 let x=pair(options(p),s=>scenario(s));
 assert.equal(x.original.first,568500);
 assert.equal(x.candidate.first,p.key==='normal'?568500:268500);
 if(p.key!=='normal'){
   assert.equal(x.candidate.fired.length,x.original.fired.length-1);
   assert.equal(x.candidate.reads,x.original.reads-1);
   assert.equal(x.candidate.snapshots,x.original.snapshots);
   assert.equal(x.candidate.commands.length,x.original.commands.length);
 }
 result.steady[p.key]=x;
}
const low=options(profiles[1]);
for (const [key,action,overrides] of [
 ['quietBeforeLock',s=>s.idle(),{stream:false,age:30000}],
 ['recentBeforeLock',s=>{s.advance(8000);s.idle()},{stream:false,age:5000}],
 ['stillTransferring',s=>s.advance(8*3600000),{}],
 ['longSmallTransfer',s=>{s.setRate(1024);s.advance(8*3600000)},{}],
 ['trickle',s=>{s.advance(268500);s.setRate(12);s.advance(568500);s.idle()},{}],
 ['untrackedTailBytes',s=>{s.advance(180000);s.stop();s.advance(211000);s.lateBytes();s.advance(780000);s.idle()},{}],
 ['lateQuiet',s=>scenario(s,248501),{}],
 ['earlyClose',s=>scenario(s,5000),{}],
 ['restartBeforeCheck',s=>{s.advance(180000);s.stop();s.advance(260000);s.restart();s.advance(780000)},{}],
 ['wakeBeforeCheck',s=>{s.advance(180000);s.stop();s.advance(230000);s.wake();s.advance(780000)},{}],
 ['wakeAndRelock',s=>{s.advance(180000);s.stop();s.advance(220000);s.wake();s.advance(230000);s.restart();s.screenOffAgain();s.advance(780000)},{}],
 ...['missing','abnormal','wrongType','busy','busyTop'].map(flag=>[flag,s=>scenario(s),{flag}])
]) {
 const x=pair({...low,...overrides},action);
 assert.deepEqual(x.original,x.candidate,key);
 result.tests[key]={unchanged:true,first:x.candidate.first,checks:x.candidate.fired.length};
}
const boundary=pair(low,s=>scenario(s,248500));
assert.equal(boundary.candidate.first,268500);
result.events.boundary=boundary;
for (const at of [269000,275000,330000,500000,568489,568490,568491,568499]) {
 const x=pair(low,s=>{s.advance(180000);s.stop();s.advance(at);s.restart();s.advance(780000)});
 // Record the counterexample. Do not silently classify this as successful.
 // The active threshold over the 300s window is 9,600 B. At 1MiB/s
 // a 10ms lead crosses it while 9ms falls below it.
 const crossed=Math.round((568500-at)*1048576/1000)>=9600;
 assert.equal(x.original.mode,crossed?'power_save':'screen_off',JSON.stringify({at,x}));
 assert.equal(x.candidate.mode,'screen_off');
 assert.equal(x.candidate.pending.length,0);assert.equal(x.original.pending.length,Number(crossed));
 result.events['restartAt'+at]=x;
}
for(const at of [269000,300000,568499,568501,780000]) {
 const x=pair(low,s=>{s.advance(180000);s.stop();s.advance(at);s.wake();s.advance(780000)});
 assert.equal(x.original.mode,'power_save');assert.equal(x.candidate.mode,'power_save');
 result.events['wakeAt'+at]=x;
}
for(const at of [5000,7900,15000,28499,28500,50000,68000,68500,68501,88500,90000,180000,240000,248499,248500,248501,268500,270000,350000,500000,548499,548500,548501,568500,577000,658500]){
 const x=pair(low,s=>scenario(s,at,1500000));
 const a=x.original,b=x.candidate;
 assert(a.first>=b.first && b.first>=at && b.reads<=a.reads);
 result.sweep[at]={initialDelay:a.first-at,proposedDelay:b.first-at,savedReads:a.reads-b.reads};
}
let checks=0;
const a=original({}).scope.PowerPolicyEngine,b=candidate({}).scope.PowerPolicyEngine;
for(const base of [1,24,25,27,28,29,31,32,35,40,64,128])for(const user of [true,false])for(const mode of [600,601,603])
 for(const thermal of [0,1,2,3,4,5,6,7])for(const hasActiveTraffic of [true,false])for(const isScreenActive of [true,false])
 for(const isUiVisible of [true,false])for(const isPhysicalNetworkAvailable of [true,false])for(const allowFreeOsMemoryOnDrop of [true,false]){
  const input={isUiVisible,isScreenActive,systemPowerMode:mode,thermalLevel:thermal,hasActiveTraffic,isPhysicalNetworkAvailable,userBaseMemLimitMb:base,allowFreeOsMemoryOnDrop,userLowPowerMode:user};
  const x=b.evaluate(input);
  assert.equal(JSON.stringify(x),JSON.stringify(a.evaluate(input)));
  assert(x.effectiveMemLimitMb>=24&&x.effectiveMemLimitMb<=Math.max(24,base));
  if(!isScreenActive&&(mode!==600||user||thermal>=3)){
    assert(x.effectiveMemLimitMb<=(hasActiveTraffic?32:28));assert(x.effectiveGoGc<=(hasActiveTraffic?30:25));
    assert.equal(x.allowOptionalProbes,false);assert.equal(x.metricsSyncIntervalMs,0);
    assert.equal(x.uiRefreshIntervalMs,0);assert.equal(x.allowDecorativeNotificationUpdates,false);
  }
  checks++;
}
result.staticInputChecks=checks;
writeFileSync(process.argv[3] ?? 'virtual-pair.json',JSON.stringify(result,null,2)+'\n');
console.log('policy constraints',checks,'profiles',Object.keys(result.steady).length,'unchanged',Object.keys(result.tests).length,'stop times',Object.keys(result.sweep).length);
console.log(JSON.stringify(result.steady.preference));
console.log('counterexample at 275s',JSON.stringify(result.events.restartAt275000));
console.log('wake at 300s',JSON.stringify(result.events.wakeAt300000));
