// The UI and extension have separate network observers. Exercise the actual UI
// observer, controller, coalescer and retry policy against in-memory OS callbacks.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const code = ['core/NetworkEventCoalescer','core/ReconnectPolicy','core/ConnectionController','services/SystemProbeService']
  .map(name => readFileSync(new URL('../../app/entry/src/main/ets/'+name+'.ets',import.meta.url),'utf8')
    .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+['"][^'"]+['"];?\s*$/gm,'')
    .replace(/^export /gm, '')).join('\n');
const compiled = stripTypeScriptTypes(code,{mode:'transform'}) +
  '\n;({NetworkEventCoalescer,ReconnectPolicy,ConnectionController,SystemProbeService})';

const flush = () => new Promise(resolve => setImmediate(resolve));
function lab(seed=0) {
  const subs = [], writes = [], notices = [], queries = [], effects = [];
  const pending = Promise.withResolvers();
  const env = {current: seed, bearers: new Map(), reads:0};
  const connection = {
    NetBearType:{ BEARER_WIFI:1, BEARER_CELLULAR:2, BEARER_VPN:3 },
    createNetConnection() {
      const sub={}; subs.push(sub);
      return {on:(k,v)=>sub[k]=v,register:cb=>{sub.registered=cb;},
        unregister:()=>sub.unregisterCalls=(sub.unregisterCalls??0)+1};
    },
    getDefaultNetSync() {env.reads++; if(env.failDefault) throw Error('no default'); return {netId:env.current};},
    getNetCapabilitiesSync(handle) {
      queries.push(handle.netId);
      if (env.failCaps===handle.netId) throw new Error('capabilities unavailable');
      return {bearerTypes:env.bearers.get(handle.netId)??[1]};
    },
    getNetCapabilities:()=>{env.asyncReads=(env.asyncReads??0)+1;return pending.promise;}
  };
  const M = runInNewContext(compiled,{connection,ConnectionState:{CONNECTED:'connected'}});
  const svc=Object.assign(Object.create(M.SystemProbeService.prototype),{
    disposed:false, netConn:null, networkMonitorSeq:0, networkEvents:[],
    appendUiEvent:(...args)=>writes.push(args),bridge:{flushPendingEvents(){}},
    stopPowerAndThermalMonitor(){},unsubscribeExtensionState(){},vpnObserver:null
  });
  const ctrl=Object.assign(Object.create(M.ConnectionController.prototype),{
    uiNetCoalescer:new M.NetworkEventCoalescer(),reconnectPolicy:new M.ReconnectPolicy(),
    retryScheduler:{cancel:()=>effects.push('cancel')},stateMachine:{getState:()=> 'idle'},
    telemetry:{recordNetworkSwitch:()=>effects.push('switch')},onStatePushHook:()=>notices.push(ctrl.isPhysicalNetworkAvailable()),
    invalidateInFlightVerification:()=>effects.push('invalidated'),disposed:false,activeStage2Mode:false
  });
  svc.setNetworkEventHook((...a)=>ctrl.handleNetworkEvent(...a));
  ctrl.reconnectPolicy.onUserStartRequested();
  svc.startNetworkMonitor();
  return {svc,ctrl,env,subs,writes,notices,pending,queries,effects};
}

test('UI ignores callbacks from the previous observer even after restart, including late default lookup',async()=>{
  const {svc,ctrl,subs,env,pending,writes,notices,queries}=lab(8);
  const old=subs[0];
  svc.stopNetworkMonitor();
  env.current=0;
  svc.startNetworkMonitor();
  env.current=9;
  subs[1].netAvailable({netId:9});
  const baseline=[writes.length,notices.length,queries.length,svc.getNetworkEvents().length];
  old.netUnavailable();
  old.netLost({netId:9});
  old.netAvailable({netId:8});
  old.netCapabilitiesChange({netHandle:{netId:8},netCap:{bearerTypes:[1]}});
  old.registered({code:1});
  pending.resolve({bearerTypes:[1]}); await flush();
  assert.deepEqual([writes.length,notices.length,queries.length,svc.getNetworkEvents().length],baseline);
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,9);
  assert.equal(ctrl.isPhysicalNetworkAvailable(),true);
});

test('initial physical network seeds the UI so unrelated late losses cannot pause a live session',async()=>{
  const {pending,subs,ctrl,notices}=lab(8);
  pending.resolve({bearerTypes:[1]}); await flush();
  subs[0].netLost({netId:7});
  assert.equal(ctrl.isPhysicalNetworkAvailable(),true);
  assert.deepEqual(notices,[]);
  subs[0].netLost({netId:8});
  assert.deepEqual(notices,[false]);
});

test('late initial capabilities cannot resurrect a lost network',async()=>{
  const {pending,subs,ctrl,notices}=lab(8);
  subs[0].netLost({netId:8});
  pending.resolve({bearerTypes:[1]}); await flush();
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  assert.deepEqual(notices,[false]);
});

test('a secondary bearer cannot cause a false return to service or displace the active network',()=>{
  const {subs,ctrl,notices,env}=lab();
  const sub=subs[0];
  env.current=8;
  sub.netCapabilitiesChange({netHandle:{netId:7},netCap:{bearerTypes:[2]}});
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  sub.netAvailable({netId:8});
  sub.netCapabilitiesChange({netHandle:{netId:7},netCap:{bearerTypes:[2]}});
  sub.netLost({netId:7});
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,8);
  assert.deepEqual(notices,[false,true]);
  env.current=7;
  sub.netCapabilitiesChange({netHandle:{netId:7},netCap:{bearerTypes:[2]}});
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,7);
});

test('1,000 duplicate capability reports create only one diagnostic entry and retain the next loss and restore',()=>{
  const {subs,svc,writes,notices,env}=lab();
  env.current=8;
  const count=writes.length;
  for (let i=0;i<1000;i++) subs[0].netCapabilitiesChange({netHandle:{netId:8},netCap:{bearerTypes:[1]}});
  assert.equal(writes.length-count,1);
  assert.equal(svc.getNetworkEvents().length,2);
  assert.ok(env.reads<=3);
  subs[0].netLost({netId:8});
  subs[0].netAvailable({netId:8});
  assert.deepEqual(notices,[false,true,false,true]);
});

test('registration failure releases the stale observer and disposal prevents new subscriptions',()=>{
  const {svc,subs,writes}=lab();
  subs[0].registered({code:1});
  svc.startNetworkMonitor();
  assert.equal(subs.length,2);
  svc.dispose();
  const len=writes.length;
  svc.startNetworkMonitor();
  subs[1].netUnavailable();
  subs[1].registered();
  assert.equal(subs.length,2);
  assert.equal(writes.length,len);
});

test('a VPN default is not a physical return, but an underlying Wi-Fi handoff remains visible',()=>{
  const {subs,ctrl,env,notices}=lab();
  env.current=12;
  env.bearers.set(12,[3]);
  const sub=subs[0];
  sub.netAvailable({netId:12});
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  sub.netAvailable({netId:8});
  sub.netLost({netId:12});
  sub.netAvailable({netId:9});
  sub.netLost({netId:8});
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,9);
  sub.netUnavailable();
  sub.netUnavailable();
  sub.netCapabilitiesChange({netHandle:{netId:9},netCap:{bearerTypes:[1]}});
  assert.deepEqual(notices,[false,true,false,true]);
});

test('unrelated loss before initial capabilities cannot hide the actual default',async()=>{
  const {pending,ctrl,subs,notices}=lab(8);
  subs[0].netLost({netId:7});
  pending.resolve({bearerTypes:[1]}); await flush();
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,8);
  assert.equal(ctrl.isPhysicalNetworkAvailable(),true);
  assert.deepEqual(notices,[]);
});

test('a replacement first announced as secondary is adopted when the old default is lost',()=>{
  const {ctrl,subs,env,notices}=lab();
  const sub=subs[0];
  env.current=8;
  sub.netAvailable({netId:8});
  env.bearers.set(9,[2]);
  sub.netAvailable({netId:9});
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,8);
  env.current=9;
  sub.netLost({netId:8});
  assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,9);
  assert.equal(ctrl.uiNetCoalescer.getStats().activeBearer,'CELLULAR');
  sub.netCapabilitiesChange({netHandle:{netId:9},netCap:{bearerTypes:[2]}});
  assert.deepEqual(notices,[false,true]);
  env.current=0;
  sub.netLost({netId:9});
  assert.deepEqual(notices,[false,true,false]);
});

test('a VPN default cannot substitute for the physical network being lost',()=>{
  const {ctrl,subs,env,notices}=lab();
  env.current=8;
  subs[0].netAvailable({netId:8});
  env.current=12;
  env.bearers.set(12,[3]);
  subs[0].netLost({netId:8});
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  assert.deepEqual(notices,[false,true,false]);
});

test('a late capability of a lost network must not resurrect it under a VPN default',()=>{
  const {ctrl,subs,env,notices}=lab();
  env.current=12;
  env.bearers.set(12,[3]);
  const sub=subs[0];
  sub.netAvailable({netId:8});
  sub.netLost({netId:8});
  sub.netCapabilitiesChange({netHandle:{netId:8},netCap:{bearerTypes:[1]}});
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  sub.netAvailable({netId:8});
  assert.deepEqual(notices,[false,true,false,true]);
});

test('an unknown default later classified as VPN cannot restore the UI',async()=>{
  const {ctrl,subs,env,pending,notices}=lab();
  env.current=12;
  env.failCaps=12;
  subs[0].netAvailable({netId:12});
  subs[0].netCapabilitiesChange({netHandle:{netId:12},netCap:{bearerTypes:[3]}});
  pending.resolve({bearerTypes:[3]}); await flush();
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  assert.deepEqual(notices,[false]);
});

test('one fallback read can confirm a physical return when synchronous capabilities lag',async()=>{
  const {ctrl,subs,env,pending,notices}=lab();
  env.current=9;
  env.failCaps=9;
  subs[0].netAvailable({netId:9});
  assert.deepEqual(notices,[false]);
  pending.resolve({bearerTypes:[2]}); await flush();
  assert.equal(ctrl.uiNetCoalescer.getStats().activeBearer,'CELLULAR');
  assert.deepEqual(notices,[false,true]);
});

test('a late fallback cannot reverse an explicit loss',async()=>{
  const {ctrl,subs,env,pending,notices}=lab();
  env.current=9;
  env.failCaps=9;
  subs[0].netAvailable({netId:9});
  env.current=0;
  subs[0].netLost({netId:9});
  pending.resolve({bearerTypes:[2]}); await flush();
  assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
  assert.deepEqual(notices,[false]);
});

for(const loss of ['two losses','secondary first','replacement','lookup error','burst']) {
  test('UI ignores delayed metadata without resuming retries: '+loss,()=>{
    const {ctrl,env,subs,notices,effects,writes}=lab();
    const [sub]=subs, h={netId:8}, other={netId:9};
    env.current=12;
    env.bearers.set(12,[3]);
    sub.netAvailable(h);
    if(loss==='secondary first') sub.netAvailable(other);
    sub.netLost(h);
    if(loss==='replacement') sub.netAvailable(other);
    if(loss==='lookup error') env.failDefault=true;
    else if(loss==='burst') {
      for(let i=20;i<1020;i++) sub.netLost({netId:i});
    } else if(loss!=='replacement') sub.netLost(other);
    const state=()=>[notices.length,writes.length,effects.length,
      ctrl.uiNetCoalescer.getStats().activePhysicalNetId,ctrl.uiNetCoalescer.getNetworkEpoch()];
    const before=state();
    const metadata=()=>sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:[1]}});
    for(let i=0;i<50;i++) metadata();
    assert.deepEqual(state(),before);
    env.failDefault=false;
    env.current=8;
    metadata();
    assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,8);
    assert.equal(ctrl.isPhysicalNetworkAvailable(),true);
  });
}
for(const result of ['physical','lost','vpn','replaced','unavailable','stopped']) {
  test('UI preserves live return across stale metadata: '+result,async()=>{
    const {ctrl,env,subs,notices,svc,pending}=lab();
    const [sub]=subs, h={netId:8};
    env.current=12;
    env.bearers.set(12,[3]);
    sub.netAvailable(h);
    sub.netLost(h);
    env.failCaps=8;
    for(let i=0;i<100;i++) {
      sub.netAvailable(h);
      sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:[1]}});
    }
    assert.equal(ctrl.isPhysicalNetworkAvailable(),false);
    if(result==='lost') sub.netLost(h);
    if(result==='vpn') sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:[3]}});
    if(result==='replaced') sub.netAvailable({netId:9});
    if(result==='unavailable') sub.netUnavailable();
    if(result==='stopped') svc.stopNetworkMonitor();
    pending.resolve({bearerTypes:[1]});
    await flush();
    assert.equal(ctrl.uiNetCoalescer.getStats().activePhysicalNetId,result==='physical'?8:result==='replaced'?9:0);
    assert.equal(notices.length,['physical','replaced'].includes(result)?4:3);
    assert.equal(env.asyncReads,1);
  });
}
