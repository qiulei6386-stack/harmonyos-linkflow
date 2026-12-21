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
  return {ext,logs,network,samples,transitions,listeners,commands,thermal,reads};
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
