// Run with Node.js 24 from the LinkFlow source root. All records are synthetic.
// Tests manual smart selection in an isolated coordinator. No signing, devices, sockets or persistent profiles.
// Native config/plan checks are simulated per candidate, probes count calls only.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';
import {pathToFileURL} from 'node:url';
const ETS_ROOT = path.resolve('app/entry/src/main/ets');
const suite = fs.readFileSync('tests/stage2/night19_f8_smart_fastest_node.test.mjs','utf8');
const part = (src,a,b) => {
  const i=src.indexOf(a), j=src.indexOf(b,i+1);
  assert.ok(i>=0 && j>i,'expected source block not found');
  return src.slice(i,j);
};
const transpile = new Function('fs','path','ETS_ROOT','stripTypeScriptTypes',part(suite,'function transpileFile(', 'class MemoryStorage')+'\nreturn transpileFile;')(fs,path,ETS_ROOT,stripTypeScriptTypes);
const mkMeta = new Function(part(suite,'function mkMeta(', 'before(async')+'\nreturn mkMeta;')();
const out=fs.mkdtempSync(path.join(os.tmpdir(),'lf-mixed-rank-'));
try {
  const visited=new Set();
  for (const s of ['core/SmartNodeSelector','core/ProfileConfigManager']) transpile(s,out,visited);
  const load=s=>import(pathToFileURL(path.join(out,'core',s+'.mjs')).href);
  const {SmartNodeSelector}=await load('SmartNodeSelector');

  const {SmartNodeSelectionCoordinator}=await load('SmartNodeSelector');
  assert.match(fs.readFileSync(path.join(ETS_ROOT,'pages/Index.ets'),'utf8'),/preferVerifiedOnPick: true/);
  const now=1770000000000;
  const records=Array.from({length:30},(_,i)=>mkMeta('N'+String(i+1).padStart(2,'0'),'node',{protocol:'trojan',transportType:i===0?'grpc':undefined,utlsFingerprint:'',...(i===1?{lastVerifiedLatencyMs:45,lastVerifiedCheckedAtMs:now-1000,lastLatencyCheckedAtMs:now-1000,lastLatencyReachable:true,lastLatencySource:'tunnel_verified'}:{})}));
  async function run(mode,online,probe,refuse='',pinned=false,noCache=false) {
    const values=noCache?records.slice(2):records;
    const checked=[],tcp=[];
    const gate=SmartNodeSelector.miniBoxGate((id,verdict)=>{checked.push(id);if(id==='N02' && refuse) {verdict.planRefused=refuse==='plan'; return 'refused';}return '';});
    const coordinator=new SmartNodeSelectionCoordinator(undefined,()=>now);
    const decision=await coordinator.runSmartSelection({candidates:values,currentSelectedId:'N30',pinnedCurrentNode:pinned,dedicatedBindingProfileIds:[],isPhysicalOnline:online,preferVerifiedOnPick:true,probeIfNoFreshRecord:probe,gate},async id=>{tcp.push(id);return {reachable:true,latencyMs:Number(id.slice(1))};});
    const result={mode,checked,tcp:tcp.length,selected:decision.recommendedProfileId,tier:decision.recommendedTier,blocked:decision.blockedReasonCode,ok:decision.ok};
    console.log(JSON.stringify(result));
    assert.equal(tcp.includes('N01'),false);
    assert.equal(new Set(checked).size,checked.length);
    assert.ok(checked.length<=8);
    return result;
  }
  const cached=await run('cached',true,true);
  const offline=await run('offline',false,true);
  const pinned=await run('pinned',true,true,'',true);
  const plan=await run('plan',true,true,'plan');
  const refused=await run('node',true,true,'node');
  const noCache=await run('uncached',true,true,'',false,true);
  const coldOff=await run('coldOffline',false,true,'',false,true);
  assert.equal(cached.selected,'N02');assert.equal(cached.tier,'fresh_verified');
  assert.equal(offline.tcp+pinned.tcp+coldOff.tcp,0);assert.equal(plan.blocked,'PLAN_REFUSED');
  assert.equal(coldOff.blocked,'OFFLINE');assert.equal(noCache.tcp,28);assert.equal(refused.tcp,28);
  assert.equal(refused.selected,'N03');assert.equal(refused.tier,'fresh_tcp_only');
  for(const count of [1,7,8,9]){
    const candidates=records.slice(1).map((m,i)=>i<count?{...m,lastVerifiedLatencyMs:i+10,lastVerifiedCheckedAtMs:now-500,lastLatencyCheckedAtMs:now-500,lastLatencyReachable:true,lastLatencySource:'tunnel_verified'}:{...m,lastTcpLatencyMs:i+1,lastTcpCheckedAtMs:now-500,lastTcpReachable:true});
    const checked=[],tcp=[];
    const gate=SmartNodeSelector.miniBoxGate((id,verdict)=>{checked.push(id);return Number(id.slice(1))<=count+1?'refused':'';});
    const coordinator=new SmartNodeSelectionCoordinator(undefined,()=>now);
    const result=await coordinator.runSmartSelection({candidates,currentSelectedId:'N30',pinnedCurrentNode:false,dedicatedBindingProfileIds:[],isPhysicalOnline:true,preferVerifiedOnPick:true,probeIfNoFreshRecord:true,gate},async id=>{tcp.push(id);return {reachable:true,latencyMs:Number(id.slice(1))};});
    console.log(JSON.stringify({mode:'budget',count,checked,tcp:tcp.length,ok:result.ok,tier:result.recommendedTier,blocked:result.blockedReasonCode}));
    assert.equal(result.ok,count<8); assert.equal(checked.length,Math.min(count+1,8));assert.equal(new Set(checked).size,checked.length);
    if(count>=8){assert.equal(result.blockedReasonCode,'NONE_RUNNABLE');assert.equal(tcp.length,0);}
    else assert.equal(result.recommendedProfileId,checked.at(-1));
  }
  assert.equal(cached.tcp+plan.tcp,0,'do not probe when a runnable verified winner is cached or all candidates are blocked');
} finally {fs.rmSync(out,{recursive:true,force:true});}
