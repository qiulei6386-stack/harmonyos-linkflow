// Replay system pressure notifications on the real extension without a device or network.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import {createContext, runInContext} from 'node:vm';
const src=readFileSync(new URL('../../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets',import.meta.url),'utf8');
const code=stripTypeScriptTypes(src).replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+(?:default\s+)?/gm,'');
const MemoryLevel={MEMORY_LEVEL_MODERATE:0,MEMORY_LEVEL_LOW:1,MEMORY_LEVEL_CRITICAL:2,MEMORY_LEVEL_UI_HIDDEN:3,
  MEMORY_LEVEL_BACKGROUND_MODERATE:4,MEMORY_LEVEL_BACKGROUND_LOW:5,MEMORY_LEVEL_BACKGROUND_CRITICAL:6};
function simulate(accept = () => true){
 const calls=[],callbacks=[],off=[];
 let now=100000;
 const app={on(event,cb){assert.equal(event,'environment');callbacks.push(cb);return callbacks.length-1;},
  off(event,id){assert.equal(event,'environment');off.push(id);return Promise.resolve();}};
 const fail=()=>assert.fail('no polling or lifecycle changes during pressure');
 const scope=createContext({VpnExtensionAbility:class{},SplitTunnelMode:{ALL_APPS:'ALL_APPS'},Date:{now:()=>now},
  NetworkEventCoalescer:class{},NetworkLossHistory:class{},AbilityConstant:{MemoryLevel},
  NativeCoreAdapter:{requestMemoryRelief:id=>{calls.push(id);return accept();},stopCore:fail,startCore:fail},
  setTimeout:fail,setInterval:fail,PrivacyConsent:{isCurrent:()=>true},thermal:{registerThermalLevelCallback(){},unregisterThermalLevelCallback(){}},
  commonEventManager:{Support:{},createSubscriber(){}}});
 const Ext=runInContext(code+'\nLinkFlowVpnExtensionAbility',scope);
 const ext=Object.assign(new Ext(),{activeGeneration:42,expectedCoreSessionId:9,coreRunning:true,lastScreenActive:false,
  context:{getApplicationContext:()=>app},allowFreeOsMemoryOnDrop:true,activeRequest:{generation:42},
  recordEvent:()=>{},lastAppliedPowerBaseMb:32,recoveryIntentMatches:()=>true});
 Ext.liveInstance=ext;
 return {ext,Ext,app,calls,callbacks,off,tick:ms=>now+=ms};
}
test('VPN listens for real low levels only and does not poll or repeatedly wake the core',()=>{
 const {ext,callbacks,calls,tick}=simulate();
 ext.registerPowerAndThermalObservers();
 assert.equal(callbacks.length,1);
 callbacks[0].onConfigurationUpdated({});
 for(const n of [0,3,4,100,-1])callbacks[0].onMemoryLevel(n);
 assert.deepEqual(calls,[]);
 for(let i=0;i<500;i++)callbacks[0].onMemoryLevel([1,2,5,6][i%4]);
 assert.deepEqual(calls,[9]);
 for(const n of [1,2,5,6]){tick(60001);callbacks[0].onMemoryLevel(n);}
 assert.deepEqual(calls,[9,9,9,9,9]);
});
test('registration ID zero, late callback, re-registration, asynchronous unsubscribe failure',async()=>{
 const {ext,callbacks,calls,off,app}=simulate();
 ext.registerPowerAndThermalObservers();
 ext.registerPowerAndThermalObservers();
 assert.deepEqual(off,[0]);
 callbacks[0].onMemoryLevel(6);
 assert.deepEqual(calls,[]);
 callbacks[1].onMemoryLevel(5);
 assert.deepEqual(calls,[9]);
 app.off=()=>Promise.reject(new Error('OS closed the observer'));
 ext.unregisterPowerAndThermalObservers();
 ext.unregisterPowerAndThermalObservers();
 await Promise.resolve();
 callbacks[1].onMemoryLevel(2);
 assert.deepEqual(calls,[9]);
});
test('no action on foreground, stopped, replaced or rebuilding sessions, nofree or failed start',()=>{
 for(const change of [{destroying:true},{lastScreenActive:true},{activeGeneration:43},{coreRunning:false},
   {allowFreeOsMemoryOnDrop:false},{expectedCoreSessionId:0},{rebuildingTunnel:true},{lastAppliedPowerBaseMb:0}]){
  const {ext,callbacks,calls}=simulate();
  ext.registerPowerAndThermalObservers(); Object.assign(ext,change);
  callbacks[0].onMemoryLevel(6);assert.deepEqual(calls,[],JSON.stringify(change));
 }
 const {ext,callbacks,calls,Ext}=simulate();
 ext.registerPowerAndThermalObservers();Ext.liveInstance=null;callbacks[0].onMemoryLevel(1);
 assert.deepEqual(calls,[]);
});
test('environment registration failure and synchronous off failure do not stop VPN, failed off invalidates observer',()=>{
 const {ext,app,callbacks,calls}=simulate();
 const register=app.on;
 app.on=()=>{throw Error('unsupported')};
 ext.registerPowerAndThermalObservers();
 app.on=register;ext.registerPowerAndThermalObservers();
 app.off=()=>{throw Error('already closed')};
 ext.unregisterPowerAndThermalObservers();callbacks[0].onMemoryLevel(2);
 assert.deepEqual(calls,[]);
});

test('a declined hint at 59s cannot hide critical pressure after the native cooldown ends', () => {
  let nativeReady = false;
  const { ext, callbacks, calls, tick } = simulate(() => nativeReady);
  ext.registerPowerAndThermalObservers();
  tick(59000);
  callbacks[0].onMemoryLevel(MemoryLevel.MEMORY_LEVEL_BACKGROUND_LOW);
  tick(2000);
  nativeReady = true;
  callbacks[0].onMemoryLevel(MemoryLevel.MEMORY_LEVEL_BACKGROUND_CRITICAL);
  assert.deepEqual(calls, [9, 9]);
});

test('a rejected low hint allows one escalation, not a storm of synchronous retries', () => {
  const { ext, callbacks, calls, tick } = simulate(() => false);
  ext.registerPowerAndThermalObservers();
  for (let i = 0; i < 500; i++) {
    callbacks[0].onMemoryLevel([1, 2, 5, 6][i % 4]);
  }
  assert.deepEqual(calls, [9, 9]);
  tick(999);
  callbacks[0].onMemoryLevel(6);
  assert.equal(calls.length, 2);
  tick(1);
  callbacks[0].onMemoryLevel(6);
  assert.equal(calls.length, 3);
});

test('queuing a sample does not prove that the worker actually released memory', () => {
  const { ext, callbacks, calls, tick } = simulate();
  ext.registerPowerAndThermalObservers();
  callbacks[0].onMemoryLevel(5);
  tick(1000);
  callbacks[0].onMemoryLevel(1);
  assert.deepEqual(calls, [9]);
  callbacks[0].onMemoryLevel(6);
  assert.deepEqual(calls, [9, 9]);
  tick(14999);
  callbacks[0].onMemoryLevel(2);
  assert.equal(calls.length, 2);
  tick(1);
  callbacks[0].onMemoryLevel(2);
  assert.equal(calls.length, 3);
});

test('pressure throttling cannot carry over into a replacement core or a new listener', () => {
  const { ext, callbacks, calls } = simulate();
  ext.registerPowerAndThermalObservers();
  callbacks[0].onMemoryLevel(6);
  ext.expectedCoreSessionId = 10;
  callbacks[0].onMemoryLevel(6);
  ext.registerPowerAndThermalObservers();
  callbacks[0].onMemoryLevel(6);
  callbacks[1].onMemoryLevel(6);
  assert.deepEqual(calls, [9, 10, 10]);
});
