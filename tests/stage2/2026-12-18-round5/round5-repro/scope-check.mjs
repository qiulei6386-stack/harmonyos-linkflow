// Run from the LinkFlow project root with Node 24. Only simulated apps and in-memory settings.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
const root='app/entry/src/main/ets';
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'linkflow-split-v1-'));
const mod = f => import(pathToFileURL(path.join(tmp, f+'.mjs')).href);
try {
 for (const f of ['common/ProbeModels','common/VpnConfigRules','common/PresetCatalog','core/SplitTunnelStore','core/FileStorageBackend']) {
  const source=fs.readFileSync(path.join(root, f+'.ets'),'utf8');
  const js=stripTypeScriptTypes(source,{mode:'transform'}).replace(/from\s+(['"])(\.[^'"]+)\1/g,(_,q,rel)=>'from '+q+rel+'.mjs'+q);
  fs.mkdirSync(path.dirname(path.join(tmp,f)),{recursive:true});
  fs.writeFileSync(path.join(tmp,f+'.mjs'),js);
 }
 const {SplitTunnelMode:mode}=await mod('common/ProbeModels');
 const {InMemoryStorageBackend}=await mod('core/FileStorageBackend');
 const {SplitTunnelStore:S}=await mod('core/SplitTunnelStore');
 const self='com.linkflow.harmonyos.probe';
 const storage=new InMemoryStorageBackend(),s=new S(storage);
 const read=t=>{const z=t.resolveEffectiveSplitConfig(self);return {mode:z.mode,allowed:z.trustedApplications.length,excluded:z.blockedApplications.length,valid:z.valid,requiresConfirmation:z.requiresScopeConfirmation}};
 const result={initial:read(s)};
 result.emptyTargets=s.getAllApps().filter(a=>/ChatGPT|Google|YouTube|Gemini/.test(a.displayName)&&!a.bundleName).map(a=>a.displayName);
 s.toggleCategory('ai_tools',true);result.afterAI=read(s);
 s.addManualApp('com.example.one','A',true,self);
 result.firstExpansion=read(s);
 s.setScopeExpansionConfirmed(true);
 result.afterConfirmation=read(s);
 s.addManualApp('com.example.two','B',true,self);
 result.secondExpansion=read(s);
 result.secondAfterReload=read(new S(storage));
 s.setMode(mode.BYPASS_LIST,false);
 result.bypass=read(s);
 s.setScopeExpansionConfirmed(true);
 result.bypassConfirmed=read(s);
 s.toggleAppSelection('com.example.one',self);
 result.afterRemovingExclusion=read(s);
 console.log(JSON.stringify(result,null,2));
}finally{fs.rmSync(tmp,{recursive:true,force:true})}
