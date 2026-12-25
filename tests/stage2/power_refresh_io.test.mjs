// Count native metrics calls and actual snapshot writes past ProbeBridge's
// signature filter. All I/O is memory-backed and no node or network is used.
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';
import assert from 'node:assert/strict';

const load = file => {
  const src = readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
  return stripTypeScriptTypes(src, {mode:'strip'}).replace(/^import\s+[^;]+;/gm,'')
    .replace(/^export\s+(?:default\s+)?/gm,'');
};
const modules = ['core/PowerPolicyEngine', 'common/RuntimeCommandQueue', 'common/EventLogBuffer',
  'common/ProbeBridge', 'vpn/LinkFlowVpnExtensionAbility'].map(f=>[f.split('/').at(-1),load(f)]);
function session() {
  const prefs = {generation:1, prefsRevision:1, uiVisible:false, userLowPowerMode:true,
    userBaseMemLimitMb:32, autoReconnectEnabled:true, allowBackgroundRun:true, allowFreeOsMemoryOnDrop:true};
  const io = {reads:0, writes:0, failWrite:false, missRead:0, screen:true, badQuery:false};
  let mode = 'normal', disk = {generation:0};
  const scope = createContext({
    VpnExtensionAbility:class {}, NetworkEventCoalescer:class {getStats(){return {networkEpoch:1};}},
    SplitTunnelMode:{ALL_APPS:'ALL_APPS'}, VpnDestroyResult:{NONE:'NONE'},
    ExtensionLifecycleState:{CREATED:'CREATED',ACTIVE:'ACTIVE',ERROR:'ERROR',DESTROYED:'DESTROYED'},
    Stage1ProbePhase:{TUN_PROBE_ACTIVE:'ACTIVE',ERROR:'ERROR'},ConnectionState:{CONNECTED:'CONNECTED',CONNECTING:'CONNECTING',RETRYING:'RETRYING'},
    VPN_EVENT_CODE_ERROR:9, DesiredVpnAction:{START:'START'},
    VPN_EVENT_CODE_POWER_APPLIED:7, VPN_EVENT_CODE_RUNNING:8,
    power:{isActive(){if(io.badQuery) throw Error('system');return io.screen;}, getPowerMode:()=>600},
    commonEventManager:{Support:{COMMON_EVENT_SCREEN_ON:'ON',COMMON_EVENT_SCREEN_OFF:'OFF'}},
    thermal:{getLevel:()=>0},
    PrivacyConsent:{isCurrent:()=>true}, VPN_EVENT_CODE_CORE_READY:6,
    VpnConfigRules:{buildProbeDescriptor:()=>({valid:true,routes:[],mtu:1400,dnsAddresses:[],
      trustedApplications:['com.huawei.hmos.browser'],blockedApplications:[]}),
      validateMtuAlignment:()=>({valid:true}),validateIpv6Alignment:()=>({valid:true})},
    vpnExtension:{createVpnConnection:()=>({async protectProcessNet(){},async create(){return 9;}})},
    NativeCoreAdapter:{
      startCore:()=>({ok:true,running:true,sessionId:2}),
      getCoreMetrics(){
        if(++io.reads === io.missRead) return null;
        return {sessionId:2,running:true,tunChannelAlive:io.reads !== io.deadAt,tunRxBytes:0,tunTxBytes:0,
          activeConnections:0,effectivePowerMode:mode};
      },
      // A sleeping core keeps such a command for the first traffic. There is none here.
      updatePowerMode(command){if(command.endsWith(':wait')) return {ok:mode==='screen_off'};mode=command.split(':')[0];return {ok:true};}
    }
  });
  for (const [name,js] of modules) {
    scope[name]=runInContext('(()=>{\n'+js+'\nreturn '+name+';})()',scope);
  }
  const bridge = Object.assign(Object.create(scope.ProbeBridge.prototype), {
    logBuffer:new scope.EventLogBuffer(), baseDir:'mem',
    loadUiControlState:()=>({generation:1,requestId:'test_power',desiredAction:'START',authorizationGranted:null}),
    loadRuntimePreferences:()=>({...prefs}), loadExtensionSnapshot:()=>disk, flushPendingEvents(){},
    writeAtomicText(key, text){
      assert.equal(key, this.getExtensionSnapshotPath());
      io.writes++;
      if(io.failWrite) { io.failWrite=false;return false; }
      disk=JSON.parse(text);
      if(io.history) io.history.push(disk);
      return true;
    }
  });
  const ext=Object.assign(new scope.LinkFlowVpnExtensionAbility(),{bridge,activeGeneration:1,activeRequestId:'test_power',
    currentTunFd:9,coreRunning:true,userLowPowerHint:true,activeMemLimitMb:32,uiVisibleHint:false,
    appliedPrefsRevision:1,recordEvent(){},publishStateEvent(){}});
  ext.reevaluateExtensionPowerPolicy('session_started');
  io.reads=io.writes=0;
  return {io, ext, snapshot:()=>disk,
    update(values){Object.assign(prefs,values);prefs.prefsRevision++;ext.handleRuntimePreferenceUpdate();}};
}

test('100 low-power hide/resume pairs persist every revision once without redundant native reads', () => {
  const s=session();
  for(let n=0;n<100;n++) {
    s.update({uiVisible:true});
    s.update({uiVisible:false});
  }
  assert.equal(s.snapshot().appliedPrefsRevision,201);
  assert.deepEqual([s.io.reads,s.io.writes],[200,200]);
  s.ext.handleRuntimePreferenceUpdate();
  assert.deepEqual([s.io.reads,s.io.writes],[200,200], 'duplicate watcher does no more work');
});

test('a changed power profile samples after applying the new mode and writes exactly once', () => {
  const s=session();
  s.update({uiVisible:true,userLowPowerMode:false,userBaseMemLimitMb:40});
  assert.equal(s.snapshot().coreMetrics.effectivePowerMode,'normal');
  assert.equal(s.snapshot().appliedPrefsRevision,2);
  assert.deepEqual([s.io.reads,s.io.writes],[2,1]);
});

test('transient native failure still produces a fresh revision, failed writes get one immediate fallback', () => {
  const s=session();
  s.io.missRead=2;
  s.update({uiVisible:true,userLowPowerMode:false,userBaseMemLimitMb:40});
  assert.equal(s.snapshot().appliedPrefsRevision,2);
  assert.equal(s.snapshot().coreMetrics.effectivePowerMode,'normal');
  s.io.failWrite=true;
  s.update({uiVisible:false});
  assert.equal(s.snapshot().appliedPrefsRevision,3);
  assert.equal(s.io.writes,3);
});

test('screen-query failure after locking cannot promote idle mode, and screen-on restores the power profile once somebody is there', () => {
  const s=session();
  s.ext.reevaluateExtensionPowerPolicy('sys_event:OFF');
  assert.equal(s.snapshot().coreMetrics.effectivePowerMode,'screen_off');
  s.io.badQuery=true;
  s.ext.reevaluateExtensionPowerPolicy('thermal_cb:0');
  assert.equal(s.snapshot().coreMetrics.effectivePowerMode,'screen_off');
  s.ext.reevaluateExtensionPowerPolicy('sys_event:ON');
  assert.equal(s.snapshot().coreMetrics.effectivePowerMode,'screen_off', 'a lit lock screen wakes nothing');
  s.ext.uiVisibleHint=true;
  s.ext.reevaluateExtensionPowerPolicy('ui_foreground_resume');
  assert.equal(s.snapshot().coreMetrics.effectivePowerMode,'power_save');
});

test('dry-run tunnel startup preserves the ready note and only samples before and after the power command', async () => {
  const s=session();
  Object.assign(s.ext,{activeSingBoxConfigJson:'{}',context:{filesDir:'mem',cacheDir:'mem'},coreRunning:false,currentTunFd:-1});
  await s.ext.initializeProbeTunnel({}, {enableSingBoxCore:true,isDryRunOnly:true,isDefaultRoute:false},1);
  const disk=s.snapshot();
  assert.equal(disk.coreRunning,true);
  assert.match(disk.note,/Dry-run local TUN/);
  assert.equal(disk.coreMetrics.effectivePowerMode,'power_save');
  assert.deepEqual([s.io.reads,s.io.writes],[2,2]);
});

for (const deadAt of [1,2]) {
  test('TUN exit on startup sample '+deadAt+' never announces ready or a successful power change',async()=>{
    const s=session(), events=[];
    Object.assign(s.io,{deadAt,history:[]});
    Object.assign(s.ext,{activeSingBoxConfigJson:'{}',context:{filesDir:'mem',cacheDir:'mem'},coreRunning:false,
      currentTunFd:-1,publishStateEvent:code=>events.push(code)});
    await s.ext.initializeProbeTunnel({}, {enableSingBoxCore:true,isDryRunOnly:true,isDefaultRoute:false},1);
    assert.deepEqual(events,[9]);
    assert.deepEqual(s.io.history.map(d=>d.lifecycleState),['CREATED','ERROR']);
    assert.equal(s.snapshot().coreRunning,false);
    assert.equal(s.io.history.some(d=>d.dataPlaneAttached || d.coreRunning),false);
    assert.equal(s.snapshot().coreErrorCode,'ERR_TUN_IO_EXITED');
  });
}

test('native metrics are decoded once, malformed replies cannot confirm a new core',()=>{
  const code=load('core/NativeCoreAdapter');
  let data='', parses=0;
  const adapter=runInContext(code+'\nNativeCoreAdapter', createContext({
    linkflowNapi:{getCoreMetrics:()=>data}, JSON:{parse(s){parses++;return JSON.parse(s);}}
  }));
  data=JSON.stringify({sessionId:9,running:true,tunChannelAlive:true,tunRxBytes:123});
  for(let i=0;i<1000;i++) assert.equal(adapter.getCoreMetrics().tunRxBytes,123);
  assert.equal(parses,1000);
  for (data of ['null','[]','{}','{"ok":false}','invalid',
    '{"running":true,"sessionId":-1}', '{"running":true,"sessionId":1,"tunChannelAlive":"false"}']) {
    assert.equal(adapter.getCoreMetrics(),null);
  }
});
