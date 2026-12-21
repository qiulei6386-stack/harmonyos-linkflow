// Replay late platform events against the actual VPN extension and coalescer.
// The core, device notification APIs and preferences are in-memory fakes.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, runInContext } from 'node:vm';

function load(scope, path) {
  const source = readFileSync(new URL('../../app/entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8');
  const code = stripTypeScriptTypes(source, { mode: 'strip' })
    .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
  const name = path.split('/').at(-1);
  if (name === 'NetworkEventCoalescer') {
    Object.assign(scope,runInContext('(() => { "use strict";\n'+code+'\nreturn {NetworkEventCoalescer,NetworkLossHistory}; })()',scope));
    return;
  }
  scope[name] = runInContext('(() => { "use strict";\n' + code + '\nreturn ' + name + '; })()', scope);
}

function setup() {
  const logs = [], samples = [], network = [], transitions = [], reads = [], listeners = [], commands = [], thermal = [];
  const noop = () => {};
  const scope = createContext({
    VpnExtensionAbility: class {}, SplitTunnelMode: { ALL_APPS:'ALL_APPS' },
    PrivacyConsent: { FILE_NAME:'consent' },
    fileIo: {createWatcher(_dir, _flags, fn) { commands.push(fn); return {start:noop, stop:noop}; }},
    thermal: { getLevel:()=>0, registerThermalLevelCallback: fn=>thermal.push(fn), unregisterThermalLevelCallback:noop },
    commonEventManager: { Support:{},createSubscriber:noop },
    connection: {
      createNetConnection() {
        const callbacks = {};
        listeners.push(callbacks);
        return {
          on: (name, cb) => { callbacks[name]=cb; },
          register: cb => { callbacks.registered=cb; },
          unregister: noop
        };
      }
    },
    NativeCoreAdapter:{notifyNetworkChange(...args) { network.push(args);return {ok:true}; }}
  });
  load(scope,'core/NetworkEventCoalescer');
  load(scope,'vpn/LinkFlowVpnExtensionAbility');
  const ext = Object.assign(new scope.LinkFlowVpnExtensionAbility(),{
    activeGeneration:1, coreRunning:true,
    bridge:{getBaseDir:()=> 'mem'},
    handleCriticalCommandQueue:noop,
    handleUiRuntimeCommand:()=> reads.push('command'),
    handleRuntimePreferenceUpdate:()=> reads.push('preferences'),
    stopOnRevocation:()=> reads.push('consent'),
    recoveryExecutor:{setNetworkAvailable:on=>transitions.push(on),onNetworkEpochChanged:noop},
    recordEvent:(...args)=>logs.push(args),
    readSafeNetBearers: h => h.bearers ?? ['WIFI'],
    readSafeNetDigest: h=>({interfaceName:h.name ?? '',dnsSignature:'',routeSignature:''}),
    mapBearers:types => types,
    isDefaultPhysicalNet: id=>id!==999,
    captureAndPersistCoreMetrics: reason=>samples.push(reason),
    reevaluateExtensionPowerPolicy: reason=>reads.push(reason)
  });
  return {ext,logs,network,samples,transitions,listeners,commands,thermal,reads,system:scope.connection};
}

test('handoff where the new network arrived before becoming default never stalls offline',()=>{
  const {ext,system,network,transitions,listeners}=setup();
  let reads=0, active={netId:8,name:'wlan0',bearers:['WIFI']};
  system.getDefaultNetSync=()=>{reads++;return active;};
  delete ext.isDefaultPhysicalNet;
  ext.registerNetworkObserver();
  const [monitor]=listeners;
  monitor.netAvailable(active);
  const next={netId:9,name:'rmnet0',bearers:['CELLULAR']};
  monitor.netAvailable(next);
  assert.equal(network.length,1);
  active=next;
  monitor.netLost({netId:8});
  assert.equal(ext.isPhysicalNetAvailable,true);
  assert.equal(ext.netCoalescer.getStats().activePhysicalNetId,9);
  const before=reads;
  for(let i=0;i<500;i++) monitor.netLost({netId:8});
  assert.equal(reads,before);
  monitor.netAvailable(next);
  assert.deepEqual(network,[['WIFI|wlan0|#',8,true],['CELLULAR|rmnet0|#',9,true]]);
  assert.deepEqual(transitions,[true,true]);
});

test('VPN, missing and ambiguous defaults never count as physical replacements on loss',()=>{
  for(const bearer of [['VPN'],['VPN','WIFI'],[],['UNKNOWN'],null]) {
    const {ext,system,network,listeners}=setup();
    system.getDefaultNetSync=()=>{
      if (!bearer) throw Error('no OS answer');
      return {netId:9,bearers:bearer};
    };
    ext.registerNetworkObserver();
    listeners[0].netAvailable({netId:8});
    listeners[0].netLost({netId:8});
    assert.equal(ext.isPhysicalNetAvailable,false);
    assert.equal(network.at(-1)[2],false);
  }
});

test('metadata for a lost link is not a return when the current default is a VPN',()=>{
  const {ext,system,network,listeners}=setup();
  let primary={netId:12,bearers:['VPN']};
  delete ext.isDefaultPhysicalNet;
  system.getDefaultNetSync=()=>primary;
  ext.extractSafePropsDigest=()=>({interfaceName:'wlan0',dnsSignature:'',routeSignature:''});
  ext.registerNetworkObserver();
  const sub=listeners[0];
  const h={netId:8};
  sub.netAvailable(h);
  sub.netLost(h);
  sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:['WIFI']}});
  sub.netConnectionPropertiesChange({netHandle:h,connectionProperties:{interfaceName:'wlan0'}});
  assert.equal(ext.isPhysicalNetAvailable,false);
  assert.equal(network.length,2);
  primary=h;
  sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:['WIFI']}});
  assert.equal(ext.isPhysicalNetAvailable,true);
  assert.equal(network.length,3);
  sub.netLost(h);
  primary={netId:12,bearers:['VPN']};
  sub.netAvailable(h);
  assert.equal(ext.isPhysicalNetAvailable,true);
  assert.equal(network.length,5);
});

for(const kind of ['VPN','WIFI','offline','replaced','known-network','newer-subscription']) {
  test('unknown bearer uses one confirmation, no speculative resume: '+kind, async()=>{
    const {ext,system,network,listeners}=setup();
    const pending=Promise.withResolvers();
    let calls=0;
    system.getNetCapabilities=()=>{calls++;return pending.promise;};
    ext.registerNetworkObserver();
    const n=listeners[0];
    n.netUnavailable();
    for(let i=0;i<200;i++) n.netAvailable({netId:9,bearers:[]});
    assert.equal(ext.isPhysicalNetAvailable,false);
    assert.equal(calls,1);
    if(kind==='offline') n.netUnavailable();
    if(kind==='replaced') n.netLost({netId:9});
    if(kind==='known-network') n.netAvailable({netId:13,bearers:['WIFI']});
    if(kind==='newer-subscription') ext.registerNetworkObserver();
    pending.resolve({bearerTypes:[kind==='VPN'?'VPN':'WIFI']});
    await new Promise(resolve=>setImmediate(resolve));
    assert.equal(ext.isPhysicalNetAvailable,kind==='WIFI'||kind==='known-network');
    assert.equal(ext.netCoalescer.getStats().activePhysicalNetId,kind==='WIFI'?9:kind==='known-network'?13:0);
    assert.equal(network.length,ext.isPhysicalNetAvailable?2:1);
  });
}

test('a queued callback from an old subscription cannot take a live replacement offline', () => {
  const {ext,listeners,network,logs,samples,transitions}=setup();
  ext.registerNetworkObserver();
  ext.registerNetworkObserver(); // same generation, new registration
  const [old,now]=listeners;
  now.netAvailable({netId:101,name:'wlan0'});
  const before = ext.netCoalescer.getStats();
  old.netUnavailable();
  old.netAvailable({netId:102});
  old.netLost({netId:101});
  old.netCapabilitiesChange({netHandle:{netId:103},netCap:{bearerTypes:['CELLULAR']}});
  old.netConnectionPropertiesChange({netHandle:{netId:101},connectionProperties:{interfaceName:'wlan1'}});
  old.registered({code:1});
  assert.deepEqual(ext.netCoalescer.getStats(),before);
  assert.equal(ext.isPhysicalNetAvailable,true);
  assert.deepEqual(transitions,[true]);
  assert.deepEqual([network.length,samples.length,logs.length],[1,1,1]);
  now.netLost({netId:101});
  now.netAvailable({netId:999});
  assert.equal(ext.isPhysicalNetAvailable,false);
  now.netAvailable({netId:102});
  assert.deepEqual(transitions,[true,false,true]);
  ext.unregisterNetworkObserver();
  now.netUnavailable();
  assert.equal(ext.isPhysicalNetAvailable,true);
});

test('ignored network bursts stay in coalescer counters without per-event logs or snapshots', () => {
  const {ext,listeners,network,logs,samples}=setup();
  ext.registerNetworkObserver();
  const [net]=listeners;
  for (let i=0;i<500;i++) net.netAvailable({netId:101,name:'wlan0'});
  assert.equal(ext.netCoalescer.getStats().ignoredDuplicateCount,499);
  assert.deepEqual([network.length,samples.length,logs.length],[1,1,1]);
});

test('confirmed interface change reaches Go despite initial metadata being absorbed', () => {
  const {ext,listeners,network}=setup();
  ext.registerNetworkObserver();
  const [net]=listeners;
  net.netAvailable({netId:101});
  net.netAvailable({netId:101,name:'wlan0'});
  net.netAvailable({netId:101,name:'wlan1'});
  assert.deepEqual(network,[['WIFI||#',101,true],['WIFI|wlan1|#|physical',101,true]]);
});

test('a replaced watcher ignores queued preferences and thermal events, current consent checks stay live',()=>{
  const {ext,reads,commands,thermal}=setup();
  for(let i=0;i<2;i++){
    ext.registerPowerAndThermalObservers();
    ext.registerCommandWatcher();
  }
  thermal[0](3);
  commands[0]({fileName:'ui_runtime_prefs.json'});
  commands[0]({fileName:'ui_runtime_command.json'});
  commands[0]({fileName:'consent'});
  assert.deepEqual(reads,[]);
  thermal[1](3);
  commands[1]({fileName:'consent'});
  ext.unregisterCommandWatcher();
  commands[1]({fileName:'ui_runtime_command.json'});
  assert.deepEqual(reads,['thermal_cb:3','consent']);
});

test('one failed initial queue read cannot disable later stop or consent notifications', () => {
  const {ext,commands,reads}=setup();
  let calls=0;
  ext.handleCriticalCommandQueue=()=>{
    if (++calls===1) throw new Error('transient snapshot read failure');
  };
  ext.registerCommandWatcher();
  commands[0]({fileName:'ui_runtime_cmd_queue.json'});
  commands[0]({fileName:'consent'});
  assert.equal(calls,2);
  assert.deepEqual(reads,['consent']);
});

test('failed or superseded network registration is inert while a replacement still works', () => {
  const {ext,listeners,network}=setup();
  ext.registerNetworkObserver();
  listeners[0].registered({code:1});
  listeners[0].netAvailable({netId:100});
  ext.registerNetworkObserver();
  ext.activeGeneration++;
  listeners[1].netAvailable({netId:101});
  ext.registerNetworkObserver();
  listeners[2].netAvailable({netId:102});
  ext.destroying=true;
  listeners[2].netLost({netId:102});
  assert.equal(ext.netCoalescer.getStats().rawCallbackCount,1);
  assert.deepEqual(network,[['WIFI||#',102,true]]);
});

for (const source of ['capability','property']) {
  for (const loss of ['two losses','secondary first','replacement','lookup error','burst']) {
    test('extension rejects late metadata without resuming: '+source+' / '+loss, () => {
      const {ext,system,network,transitions,listeners,reads,samples}=setup();
      delete ext.isDefaultPhysicalNet;
      let primary={netId:12,bearers:['VPN']};
      system.getDefaultNetSync=()=>{if(!primary) throw Error('temporarily unavailable'); return primary;};
      ext.extractSafePropsDigest=()=>({interfaceName:'wlan0',dnsSignature:'',routeSignature:''});
      ext.registerNetworkObserver();
      const [sub]=listeners, h={netId:8}, other={netId:9};
      sub.netAvailable(h);
      if(loss==='secondary first') sub.netAvailable(other);
      sub.netLost(h);
      if(loss==='replacement') sub.netAvailable(other);
      if(loss==='lookup error') primary=null;
      else if(loss==='burst') {
        for(let i=20;i<1020;i++) sub.netLost({netId:i});
      } else if(loss!=='replacement') sub.netLost(other);
      const state=()=>[network.length,reads.length,samples.length,transitions.length,
        ext.netCoalescer.getStats().activePhysicalNetId,ext.netCoalescer.getNetworkEpoch()];
      const before=state();
      const metadata=()=>source==='capability'
        ? sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:['WIFI']}})
        : sub.netConnectionPropertiesChange({netHandle:h,connectionProperties:{interfaceName:'wlan0'}});
      for(let i=0;i<50;i++) metadata();
      assert.deepEqual(state(),before);
      primary=h;
      if(loss==='replacement'||loss==='lookup error') sub.netAvailable(h);
      else metadata();
      assert.equal(ext.netCoalescer.getStats().activePhysicalNetId,8);
      assert.equal(network.length,before[0]+1);
    });
  }
  for (const result of ['physical','lost','vpn','replaced','unavailable','stopped']) {
    test('extension preserves live return across stale metadata: '+source+' / '+result, async()=>{
      const {ext,system,network,listeners}=setup();
      delete ext.isDefaultPhysicalNet;
      const gate=Promise.withResolvers();
      let requests=0;
      system.getDefaultNetSync=()=>({netId:12,bearers:['VPN']});
      system.getNetCapabilities=()=>{requests++;return gate.promise;};
      ext.extractSafePropsDigest=()=>({interfaceName:'wlan0',dnsSignature:'',routeSignature:''});
      ext.registerNetworkObserver();
      const [sub]=listeners, h={netId:8};
      sub.netAvailable(h);
      sub.netLost(h);
      for(let i=0;i<100;i++) {
        sub.netAvailable({netId:8,bearers:[]});
        if(source==='capability') sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:['WIFI']}});
        else sub.netConnectionPropertiesChange({netHandle:h,connectionProperties:{interfaceName:'wlan0'}});
      }
      assert.equal(ext.isPhysicalNetAvailable,false);
      if(result==='lost') sub.netLost(h);
      if(result==='vpn') sub.netCapabilitiesChange({netHandle:h,netCap:{bearerTypes:['VPN']}});
      if(result==='replaced') sub.netAvailable({netId:9});
      if(result==='unavailable') sub.netUnavailable();
      if(result==='stopped') ext.unregisterNetworkObserver();
      gate.resolve({bearerTypes:['WIFI']});
      await new Promise(resolve=>setImmediate(resolve));
      assert.equal(ext.netCoalescer.getStats().activePhysicalNetId,result==='physical'?8:result==='replaced'?9:0);
      assert.equal(network.length,['physical','replaced'].includes(result)?3:2);
      assert.equal(requests,1);
    });
  }
}
