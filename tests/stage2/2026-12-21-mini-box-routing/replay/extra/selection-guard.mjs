// Run with Node.js 24 from the LinkFlow source root. All records are synthetic.
// Tests the automatic preselection block only. No signing, devices, sockets or persistent profiles.
// Native config/plan checks are replaced with the real protocol compatibility predicate.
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
const src=fs.readFileSync(path.join(ETS_ROOT,'pages/Index.ets'),'utf8');
const block=part(src,'const clashGroupModeActive: boolean = this.hasActiveClashRoutingGroup();\n      if (\n        !clashGroupModeActive &&\n        this.settingsSnap.smartFastestAutoOnManualConnect','const resolved: ResolvedProfileResult = this.profileStore.resolveSelectedProfileForConnect();');
const out=fs.mkdtempSync(path.join(os.tmpdir(),'lf-mixed-rank-'));
try {
  const visited=new Set();
  for (const s of ['core/SmartNodeSelector','core/ProfileConfigManager']) transpile(s,out,visited);
  const load=s=>import(pathToFileURL(path.join(out,'core',s+'.mjs')).href);
  const {SmartNodeSelector}=await load('SmartNodeSelector');
  const {ProfileConfigManager}=await load('ProfileConfigManager');
  const connect = new Function('SmartNodeSelector',stripTypeScriptTypes(block,{mode:'transform'}));
  const now=Date.now(), mock=Array.from({length:30},(_,i)=>{
    const profileId='N'+String(i+1).padStart(2,'0'),ms=i===0?20:i===1?45:i===29?180:60+i;
    const protocol=i===0?'vmess':'trojan';
    const profile={profileId,protocol,server:'192.0.2.1',serverName:'test.example',serverPort:443,tlsEnabled:true,credential:'synthetic-only'};
    return {profile,meta:mkMeta(profileId,profileId,{protocol,utlsFingerprint:'',lastVerifiedLatencyMs:ms,lastVerifiedCheckedAtMs:now-2000,lastLatencyCheckedAtMs:now-2000,lastLatencyReachable:true,lastLatencySource:'tunnel_verified'})};
  });
  function run(mode,mini,items,pinned=false,dedicated=[],refuse=0,planRefused=false) {
    let current='N30';const checked=[];
    const ctx={hasActiveClashRoutingGroup:()=>false,settingsSnap:{smartFastestAutoOnManualConnect:true,useMiniBox:mini},failoverSettings:{pinned},collectDedicatedBindingProfileIds:()=>dedicated,refreshProfilesView(){},refreshNodeFailoverLists(){},profileStore:{listProfiles:()=>items.map(x=>x.meta),getSelectedProfileId:()=>current,selectProfile(id){current=id;return true;}},miniPickError(id, verdict){checked.push(id);if(checked.length <= refuse) {verdict.planRefused=planRefused;return 'rejected';}return ProfileConfigManager.miniBoxNodeCompatible(mock.find(x=>x.profile.profileId===id).profile)?'':'unsupported';}};
    connect.call(ctx,SmartNodeSelector);
    const result={mode,count:items.length,checked,selected:current,syntheticLatencyMs:mock.find(x=>x.profile.profileId===current).meta.lastVerifiedLatencyMs};
    console.log(JSON.stringify(result));return result;
  }
  const compatible=mock.filter(x=>ProfileConfigManager.miniBoxNodeCompatible(x.profile));
  assert.equal(compatible.length,29);
  const mixed=run('mini_mixed',true,mock);
  const filtered=run('mini_compatible_control',true,compatible);
  const original=run('sing_mixed_control',false,mock);
  const pinned=run('mini_pinned_control',true,mock,true);
  assert.equal(filtered.selected,'N02');assert.equal(original.selected,'N01');assert.equal(pinned.selected,'N30');

  assert.equal(mixed.selected,'N02');assert.deepEqual(mixed.checked,['N02']);
  assert.deepEqual(original.checked,[]);assert.deepEqual(pinned.checked,[]);
  const refused=run('mini_refusal',true,mock,false,[],1);
  assert.deepEqual(refused.checked,['N02','N03']); assert.equal(refused.selected,'N03');
  const plan=run('mini_plan',true,mock,false,[],1,true);
  assert.deepEqual(plan.checked,['N02']);assert.equal(plan.selected,'N30');
  const limit=run('mini_limit',true,mock,false,[],20);
  assert.equal(limit.checked.length,8);assert.equal(new Set(limit.checked).size,8); assert.equal(limit.selected,'N30');
  // A binding is a mapping to preserve and can also be selected for the default. Freeze the input.
  const ids=Object.freeze(['N02']);const dedicated=run('mini_dedicated',true,mock,false,ids);
  assert.deepEqual(ids,['N02']);assert.deepEqual(dedicated.checked,['N02']);assert.equal(dedicated.selected,'N02');
  const old=mock.map(m=>({...m,meta:{...m.meta,lastVerifiedCheckedAtMs:now-86400000,lastLatencyCheckedAtMs:now-86400000}}));
  const stale=run('mini_stale',true,old);
  assert.deepEqual(stale.checked,[]);assert.equal(stale.selected,'N30');
} finally {fs.rmSync(out,{recursive:true,force:true});}
