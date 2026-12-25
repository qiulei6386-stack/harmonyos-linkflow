// Offline, no build. Read .ets source from a checkout and replay extension events.
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { createContext, runInContext } from 'node:vm';
import assert from 'node:assert/strict';

const root = fileURLToPath(new URL('../../', import.meta.url));
const modules = [
  'core/PowerPolicyEngine', 'common/RuntimeCommandQueue', 'common/ProbeBridge',
  'core/ConnectionController', 'vpn/LinkFlowVpnExtensionAbility'
];
const sources = modules.map(file => {
    const raw = readFileSync(join(root,'app/entry/src/main/ets',file+'.ets'), 'utf8');
    // Only remove type annotations, import declarations and export modifiers.
    const code = stripTypeScriptTypes(raw, {mode:'strip'})
      .replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+(?:default\s+)?/gm,'');
    const name = file.split('/').at(-1);
    return [file, '(()=>{ "use strict";\n' + code + '\nreturn ' + name + '; })()'];
  });


const T = 10_000_000;
const MiB = 1024 * 1024;
const sleepHours = 8 * 60 * 60 * 1000;
const noop = ()=>{};
function createSession({lowPower = true, age = 5000, stream = false, visible = false, keepalive = 0}={}) {
  let time = -age, sequence = 0, isOn=true, mode='normal', observer, watcher;
  let bytes=64000, streaming=false, snapshots=0, reads=0;
  let bytesPerSecond = MiB;
  const timers = new Map(), files = new Map(), updates=[], fired=[];
  const baseMb = lowPower ? 32 : 40;
  function advance(target) {
    assert(target >= time);
    for (let limit=0; ; limit++) {
      if(limit > 1000) throw Error('单次推进超过 1000 次定时回调');
      const first=[...timers].sort((a,b)=>a[1].due-b[1].due)[0];
      const end = first && first[1].due <= target ? first[1].due : target;
      if(streaming) bytes += (end-time) * bytesPerSecond / 1000;
      time=end;
      if(!first || first[1].due > target) return;
      timers.delete(first[0]);
      fired.push(time);
      first[1].fn();
    }
  }
  const defaults = {
    schemaVersion:1, generation:1, prefsRevision:1, uiInstanceId:'session', updatedAtMs:T-age,
    userLowPowerMode:lowPower, userBaseMemLimitMb:baseMb, autoReconnectEnabled:true,
    allowBackgroundRun:true, allowFreeOsMemoryOnDrop:true, uiVisible:visible
  };
  const scope = createContext({
    Date:class extends Date {static now(){return T+time;}},
    setTimeout(fn, ms) {
      assert(Number.isFinite(ms) && ms > 0);
      timers.set(++sequence,{fn,due:time+ms});
      return sequence;
    },
    clearTimeout:id=>timers.delete(id),
    PrivacyConsent:{FILE_NAME:'privacy_consent'},
    VpnExtensionAbility:class {},
    NetworkEventCoalescer:class {getStats(){return {networkEpoch:1};}},
    VpnDestroyResult:{NONE:'NONE'}, ExtensionLifecycleState:{ACTIVE:'ACTIVE'},
    Stage1ProbePhase:{TUN_PROBE_ACTIVE:'TUN_PROBE_ACTIVE'}, ConnectionState:{CONNECTED:'CONNECTED'},
    SplitTunnelMode:{ALL_APPS:'ALL_APPS'}, VPN_EVENT_CODE_ERROR:9,VPN_EVENT_CODE_POWER_APPLIED:7, VPN_EVENT_CODE_RUNNING:8,
    VPN_EVENT_CODE_RECOVERY:3006,
    createDefaultRuntimePreferenceSnapshot:()=>({...defaults}),
    createDefaultExtensionSnapshot:()=>({generation:0}),
    hilog:{info:noop,warn:noop},
    commonEventManager:{
      Support:{COMMON_EVENT_SCREEN_OFF:'OFF',COMMON_EVENT_SCREEN_ON:'ON',
        COMMON_EVENT_POWER_SAVE_MODE_CHANGED:'POWER',COMMON_EVENT_THERMAL_LEVEL_CHANGED:'THERMAL'},
      createSubscriber:(info,cb)=>cb(null,info), subscribe:(_,cb)=>{observer=cb;}, unsubscribe:noop
    },
    power:{isActive:()=>isOn, getPowerMode:()=>600},
    thermal:{getLevel:()=>0,registerThermalLevelCallback(cb){this.send=cb;},unregisterThermalLevelCallback:noop},
    fileIo:{createWatcher(_dir,_mask,cb) {watcher=cb;return {start:noop,stop:noop};}},
    NativeCoreAdapter:{
      getCoreMetrics(){
        reads++;
        return {running:true,sessionId:11,tunChannelAlive:true,tunRxBytes:Math.round(bytes),tunTxBytes:1000,
          effectivePowerMode:mode,baseMemLimitMb:baseMb,activeConnections:streaming ? 1 : 0,
          protectSuccess:1,protectFailure:0,uptimeMs:age+time+100000};
      },
      updatePowerMode(command){
        mode=command.split(':')[0];
        updates.push({at:time,mode});
        return {ok:true,running:true};
      }
    }
  });
  for (const [file, code] of sources) scope[file.split('/').at(-1)]=runInContext(code, scope, {filename:file+'.ets'});
  const makeBridge=()=>Object.assign(Object.create(scope.ProbeBridge.prototype),{
    baseDir:'mem', setLogFlushIntervalMs:noop, appendEvent:noop,flushPendingEvents:noop,
    readTextSafe:key=>files.get(key) ?? null,
    writeAtomicText(key,text){files.set(key,text);return true;},
    saveExtensionSnapshot(s){snapshots++; files.set(this.getExtensionSnapshotPath(),JSON.stringify(s));return true;}
  });
  const bridge=makeBridge(), sender=makeBridge();
  files.set(bridge.getUiRuntimePrefsPath(),JSON.stringify(defaults));
  const ext=Object.assign(new scope.LinkFlowVpnExtensionAbility(),{
    bridge,activeGeneration:1,currentTunFd:9,coreRunning:true,userLowPowerHint:lowPower,
    activeMemLimitMb:baseMb,uiVisibleHint:visible,appliedPrefsRevision:1,publishStateEvent:noop
  });
  const ui=Object.assign(Object.create(scope.ConnectionController.prototype),{
    probeService:{getBridge:()=>sender},activeStage2Mode:true,activeExtensionGeneration:1,
    activeCtrlGeneration:1,uiInstanceId:'session',cmdSeq:0,uiVisible:visible,
    isScreenActive:true,lowPowerModeEnabled:lowPower,userBaseMemLimitMb:baseMb,
    allowBackgroundRun:true,allowFreeOsMemoryOnDrop:true,lastSystemPowerMode:600,lastThermalLevel:0,
    telemetry:{recordMarker:noop,updatePowerSnapshot:noop},rateTracker:{getLatest:()=>({rxRateBps:0,txRateBps:0})},
    reconnectPolicy:{isNetworkAvailable:()=>true}
  });
  ext.registerPowerAndThermalObservers();
  ext.registerCommandWatcher();
  assert.equal(typeof observer,'function');
  assert.equal(typeof watcher,'function');
  // Real metrics ingestion establishes a positive pre-lock counter movement.
  ext.reevaluateExtensionPowerPolicy('session_started');
  bytes+=65536;
  ext.captureAndPersistCoreMetrics('ui_sync_metrics');
  streaming=stream;
  advance(0);
  isOn=false;
  observer(null,{event:'OFF'});
  bytes+=keepalive;
  function hints(){
    advance(50);
    ui.onVisibilityChanged(false,{isScreenActive:false,powerMode:600,thermalLevel:0});
    assert(sender.loadRuntimePreferences().prefsRevision > 1);
    assert(sender.loadCriticalCommandQueue().entries.some(e=>e.action==='UPDATE_POWER_MODE'));
    advance(100);
    watcher({fileName:'ui_runtime_prefs.json'});
    advance(200);
    watcher({fileName:'ui_runtime_cmd_queue.json'});
    assert.equal(ext.appliedPrefsRevision,sender.loadRuntimePreferences().prefsRevision);
    // Only the UI reclaims the command after the extension has saved its receipt.
    assert(sender.loadCriticalCommandQueue().entries.some(e=>e.action==='UPDATE_POWER_MODE'));
    ui.reclaimAckedCommandsFromSnapshot(sender.loadExtensionSnapshot(),T+time);
    assert.equal(sender.loadCriticalCommandQueue().entries.length,0);
  }
  return {
    advance,hints,updates,fired,observer,scope,ext,
    nativeSleep(){ mode="screen_off"; },
    metrics(){ ext.captureAndPersistCoreMetrics('ui_sync_metrics'); },
    screenOffAgain(){isOn=false; observer(null,{event:'OFF'});},
    wake(){isOn=true; observer(null,{event:'ON'});},
    stop(){streaming=false;},
    setRate(rate){bytesPerSecond=rate;},
    pendingCheck(){
      assert.equal(timers.size,1);
      return timers.values().next().value;
    },
    state(){return {at:time,mode,due:[...timers.values()].map(x=>x.due),fired:[...fired],reads,snapshots};},
    idle(){
      const before=this.state();
      assert.equal(mode,'screen_off',JSON.stringify(before));
      assert.equal(timers.size,0,JSON.stringify(before));
      advance(time+sleepHours);
      assert.deepEqual(this.state(),{...before,at:time},'空闲八小时内不应再触发采样或写快照');
    }
  };
}

function firstCheck(opts,pair=false){
  const s=createSession(opts);
  assert.deepEqual(s.state().due,[8000],'近期活跃时应只安排一次 8 秒检查');
  if(pair) s.hints();
  const before=s.state();
  s.advance(8000);
  const after=s.state();
  if(after.mode !== 'screen_off' || after.due.length>0){
    s.advance(90_000);
    assert.fail(JSON.stringify({before,after,changedAt:s.updates.find(x=>x.mode==='screen_off')?.at}));
  }
  assert.deepEqual(after.fired,[8000]);
  s.idle();
}
function download(opts) {
  const s=createSession({...opts,stream:true});
  const start=s.state();
  s.advance(180000);
  const state=s.state();
  const detail=JSON.stringify({start,state});
  assert(!s.updates.some(u=>u.at>=0 && u.mode==='screen_off'),'持续下载时误入深度空闲 '+detail);
  assert.equal(state.mode,'screen_off_active',detail);
  assert(state.fired.length>0 && state.fired.length<=5 && state.due.length===1,'回调丢失、重复或过密 '+detail);
  s.stop();
  // Two 5 minute windows allow one final sample to include bytes sent before stopping.
  s.advance(180000+600000);
  s.idle();
}
test('锁前已空闲 30 秒，立即降档且随后八小时无采样',()=>createSession({age:30000}).idle());
test('省电模式，锁前 5 秒停止传输，8 秒复核后休眠',()=>firstCheck({}));
test('普通模式，锁后只有 156 字节保活，8 秒复核后休眠',()=>firstCheck({lowPower:false,keepalive:156}));
test('锁屏后 100 和 200 毫秒收到同版偏好与命令，首次复核不延后',()=>firstCheck({visible:true},true));
test('普通模式，亮屏后台持续下载 30 MiB 后锁屏，继续下载 3 分钟再停止',()=>download({age:30000,lowPower:false}));
test('省电模式，亮屏后台持续下载 30 MiB 后锁屏，继续下载 3 分钟再停止',()=>download({age:30000,lowPower:true}));
test('普通模式，近期活跃且锁后继续下载 3 分钟，停传后进入空闲',()=>download({age:5000,lowPower:false}));
test('首次复核前亮屏，取消休眠计时且保持普通模式',()=>{
  const s=createSession({lowPower:false});
  assert.deepEqual(s.state().due,[8000]);
  s.advance(3000);s.wake();
  const before=s.state();
  assert.equal(before.mode,'normal');assert.equal(before.due.length,0);
  s.advance(600000);
  assert.deepEqual(s.state(),{...before,at:600000});
});

test('一次锁屏的首个窗口不受中途采样和重复事件影响', () => {
  const s = createSession({lowPower:false, stream:true});
  s.advance(5000);
  s.stop();
  s.metrics();
  s.screenOffAgain();
  assert.deepEqual(s.state().due,[8000]);
  s.advance(8000);
  assert.equal(s.state().mode,'screen_off_active');
  assert.deepEqual(s.state().due,[28500]);
  s.advance(28500);
  s.idle();
});

for (const lowPower of [false, true]) {
  test(`${lowPower ? '省电' : '普通'}模式，退避至五分钟后仅余 12 B/s 保活，降档后八小时没有继续采样`, () => {
    const s = createSession({lowPower, stream:true});
    s.advance(268500);
    assert.equal(s.pendingCheck().due,568500);
    s.setRate(12); // 3,600 B in five minutes, above a fixed 2 KiB threshold.
    s.advance(568500);
    assert.deepEqual(s.state().fired,[8000,28500,88500,268500,568500]);
    s.idle();
  });
}

test('锁屏后保持低速音频传输，停传时降档', () => {
  const s = createSession({lowPower:false,stream:true});
  s.setRate(1024); // 8 kbit/s, including the short first window.
  s.advance(268500+3*300000);
  assert.equal(s.state().mode,'screen_off_active');
  assert.equal(s.state().fired.length,7);
  assert.equal(s.pendingCheck().due,268500+4*300000);
  s.stop();
  s.advance(268500+4*300000);
  s.idle();
});

test('系统延迟首次锁屏复核，按实际经过时间识别微流量', () => {
  const s = createSession({lowPower:false,stream:true});
  s.setRate(12);
  const pending = s.pendingCheck();
  assert.equal(pending.due,8000);
  pending.due=300000;
  s.advance(300000);
  s.idle();
});

test('观察窗口异常、短窗口、临界速率和 24 小时上限', () => {
  const policy = runInContext(sources.find(([file])=>file==='core/PowerPolicyEngine')[1],createContext({}));
  const sample = (bytes, ms, screenOn=false) => policy.evaluateTrafficActivity(
    bytes,0,0,0,0,T,screenOn,true,3,undefined,false,true,ms
  );
  for (const ms of [undefined,-500,NaN,Infinity,8000,64000]) {
    assert.equal(sample(2047,ms).trickleIgnored,true);
    assert.equal(sample(2048,ms).hasActiveTraffic,true);
  }
  assert.equal(sample(2048,64001).hasActiveTraffic,false);
  assert.equal(sample(2049,64001).hasActiveTraffic,true);
  assert.equal(sample(9599,300000).hasActiveTraffic,false);
  assert.equal(sample(9600,300000).hasActiveTraffic,true);
  assert.equal(sample(1,300000,true).hasActiveTraffic,true);
  assert.equal(sample(86400 * 32 - 1,Number.MAX_VALUE).hasActiveTraffic,false);
  assert.equal(sample(86400 * 32,Number.MAX_VALUE).hasActiveTraffic,true);
});

test('同一会话再次锁屏后，旧的已取消回调不能覆盖新计时器', () => {
  const s = createSession({lowPower:false,stream:true});
  const oldCheck = s.pendingCheck().fn;
  s.advance(3000);
  s.wake();
  s.advance(4000);
  s.screenOffAgain();
  assert.equal(s.pendingCheck().due,12000);
  s.advance(8000);
  const before = s.state();
  oldCheck(); // Simulate a callback already queued when clearTimeout ran.
  assert.deepEqual(s.state(),before);
  s.advance(9000);
  s.wake();
  const awake = s.state();
  assert.equal(awake.mode,'normal');
  assert.deepEqual(awake.due,[]);
  s.advance(60000);
  assert.deepEqual(s.state(),{...awake,at:60000});
});

// Exercise power and network callbacks through the production extension.
function start(args={}) {
  const s=createSession({lowPower:false, age:5000,stream:true,...args});
  s.ext.recordEvent=()=>{};
  s.ext.publishStateEvent=()=>{};
  s.power=(value=601)=>{ s.scope.power.getPowerMode=()=>value;s.observer(null,{event:'POWER'}); };
  s.temp=(value=3)=>{ s.scope.thermal.getLevel=()=>value;s.scope.thermal.send(value); };
  s.net=(up,kind=up?'RESTORED':'OFFLINE')=>{
    s.scope.NativeCoreAdapter.notifyNetworkChange=()=>({ok:true});
    s.ext.applyCoalescedNetworkDecision(up?'netAvailable':'netUnavailable',1,{
      changeKind:kind,networkEpoch:up?3:2,shouldNotifyCore:true,
      coreNetPayload:'',effectiveBearer:'WIFI', effectiveNetId:1,effectiveAvailable:up
    });
  };
  s.dead=()=>{
    const read=s.scope.NativeCoreAdapter.getCoreMetrics;
    s.scope.NativeCoreAdapter.getCoreMetrics=()=>({...read(),running:false,tunChannelAlive:false});
  };
  return s;
}
test('extension keeps edge cooldown across a delayed screen read and a thermal callback',()=>{
  const s=start();
  s.advance(50);
  const query=s.scope.power.isActive;
  s.scope.power.isActive=()=>true;
  s.temp();
  s.scope.power.isActive=query;
  assert.deepEqual(s.state().due,[8000]);
  s.advance(8000);
  assert.deepEqual(s.state().due,[28500]);
  s.wake();
  assert.deepEqual(s.state().due,[]);
});
test('observed dead tunnel during unchanged policy handled immediately once',()=>{
  const s=start();
  s.advance(268500);
  let faults=0;
  s.ext.recoveryExecutor={getStats:()=>({activeNetworkEpoch:1}),setCoreSessionId(){},reportFault(){faults++;}};
  s.dead();
  s.temp(1);
  s.temp(1);
  assert.equal(s.ext.coreRunning,false);
  assert.equal(faults,1);
  assert.deepEqual(s.state().due,[]);
});
test('unexpected core exit immediately disarms five-minute screen timer',()=>{
  const s=start();
  s.advance(268500);
  assert.deepEqual(s.state().due,[568500]);
  s.dead();
  s.metrics();
  assert.equal(s.ext.coreRunning,false);
  assert.deepEqual(s.state().due,[]);
});
test('offline during long screen-off transfer does not wake for dead-network sampling',()=>{
  const s=start();
  s.advance(268500);
  assert.deepEqual(s.state().due,[568500]);
  s.stop();
  s.net(false);
  assert.equal(s.state().mode,'screen_off');
  assert.deepEqual(s.state().due,[]);
});
for(const event of ['temp','power'])test(event+' event after 10 minutes of 12 B/s keepalives does not wake a sleeping tunnel',()=>{
  const s=start();
  s.setRate(12);
  s.advance(8000);
  assert.deepEqual(s.state().due,[]);
  s.advance(608000);
  s[event]();
  assert.equal(s.state().mode,'screen_off');
  assert.deepEqual(s.state().due,[]);
});
test('genuine long screen-off transfer remains eligible after power-save release',()=>{
  const s=start();
  s.advance(268500);
  s.power(601);
  assert.equal(s.state().mode,'screen_off_active');
  s.temp(3);
  s.power(600);
  assert.equal(s.state().mode,'screen_off_active');
  s.temp(0);
  assert.equal(s.state().mode,'screen_off_active');
  assert.deepEqual(s.state().due,[568500]);
  s.stop();
  s.advance(568500);
  s.idle();
});
test('a single tiny post-idle packet noted by a metrics sync cannot re-arm thermal polling',()=>{
  const s=start();
  s.setRate(12);
  s.advance(8000);
  assert.deepEqual(s.state().due,[]);
  s.advance(9000);
  s.metrics();
  s.advance(9100);
  s.temp(3);
  assert.deepEqual(s.state().due,[]);
  assert.equal(s.state().mode,'screen_off');
});
test('extension trusts HOT callback even if synchronous level still reports normal',()=>{
  const s=start();
  s.wake();
  assert.equal(s.state().mode,'normal');
  s.scope.thermal.send(3);
  assert.equal(s.state().mode,'power_save');
  s.scope.thermal.send(0);
  assert.equal(s.state().mode,'normal');
});
test('failed system power lookup does not override a known extreme power-save mode',()=>{
  const s=start();
  s.wake();
  s.power(603);
  assert.equal(s.state().mode,'power_save');
  s.scope.power.getPowerMode=()=>{throw Error('transient');};
  s.temp(1);
  assert.equal(s.state().mode,'power_save');
  s.power(600);
  assert.equal(s.state().mode,'normal');
});
test('after a timer was dropped offline, recovery can still observe a fresh transfer',()=>{
  const s=start();
  s.advance(280000);
  s.net(false);
  s.setRate(0);
  s.advance(880000);
  assert.equal(s.state().mode,'screen_off');
  s.net(true);
  s.setRate(32768);
  s.advance(890000);
  s.temp(0);
  assert.equal(s.state().mode,'screen_off_active');
  assert.equal(s.state().due.length,1);
  s.wake();
  assert.deepEqual(s.state().due,[]);
});

test('identical thermal callbacks coalesce without delaying a real change, wake or expiry', () => {
  const s=start();
  s.stop();
  s.advance(8000);
  const before=s.state();
  for(let i=0;i<1000;i++) {
    s.temp(1);
    s.observer(null,{event:'THERMAL'});
  }
  assert.equal(s.state().reads-before.reads,1);
  assert.deepEqual(s.state().due,[]);
  s.advance(8100);
  s.temp(1);
  assert.equal(s.state().reads-before.reads,2);
  s.wake();
  assert.equal(s.state().mode,'normal');
  s.temp(3);
  assert.equal(s.state().mode,'power_save');
  s.temp(0);
  assert.equal(s.state().mode,'normal');
});

test('eight hours offline with queued outgoing traffic do not re-arm a sleeping tunnel', () => {
  for(const lowPower of [false,true]) {
    const s=start({lowPower});
    s.advance(268500);
    const cancelled=s.pendingCheck().fn;
    s.net(false);
    s.setRate(1024);
    s.idle();
    s.net(true);
    assert.deepEqual(s.state().due,[]);
    s.advance(s.state().at+3000);
    s.temp(0);
    assert.equal(s.state().due.length,1);
    const valid=s.state();
    cancelled();
    assert.deepEqual(s.state(),valid);
  }
});

test('an old screen event does not block later screen reads if the next broadcast is missed', () => {
  const s=start();
  s.scope.power.isActive=()=>true;
  s.advance(50);
  s.temp(1);
  assert.deepEqual(s.state().due,[8000]);
  s.advance(1200);
  s.temp(1);
  assert.deepEqual(s.state().due,[]);
  assert.equal(s.state().mode,'normal');
});

test('a stale thermal query cannot undo either a HOT or a COOL callback',()=>{
  const s=start();
  s.wake();
  for (const [reported,stale,expected] of [[3,0,'power_save'],[0,3,'normal']]){
    s.scope.thermal.getLevel=()=>stale;
    s.scope.thermal.send(reported);
    s.observer(null,{event:'THERMAL'});
    assert.equal(s.state().mode,expected);
  }
});

test('a failed initial temperature query does not prevent subscribing or invalidate a later callback',()=>{
  const s=start();
  s.wake();
  const old=s.scope.thermal.send;
  s.scope.thermal.getLevel=()=>{ throw Error('temperature temporarily unavailable'); };
  s.ext.registerPowerAndThermalObservers();
  assert.notEqual(s.scope.thermal.send,old);
  s.scope.thermal.send(4);
  assert.equal(s.state().mode,'power_save');
  old(0);
  assert.equal(s.state().mode,'power_save');
  s.scope.thermal.send(0);
  assert.equal(s.state().mode,'normal');
});

for (const kind of ['RESTORED','HARD_SWITCH']) {
  test(kind+' resets the pre-switch counters and observes continued downloading once',()=>{
    const s=start();
    s.advance(268500);
    const stale=s.pendingCheck().fn;
    if(kind==='RESTORED') s.net(false);
    s.advance(270000);
    s.net(true,kind);
    assert.deepEqual(s.state().due,[278000]);
    stale();
    s.advance(278000);
    assert.equal(s.state().mode,'screen_off_active');
    assert.deepEqual(s.state().due,[298500]);
    s.stop();
    s.advance(298500);
    s.idle();
  });
}

test('system power, thermal and repeated screen bursts use one bounded window without polling',()=>{
  for (const lowPower of [true,false]) {
    const s=start({stream:false,lowPower});
    s.advance(8000);
    const idle=s.state();
    for(let i=0;i<1000;i++) s.power(600);
    assert.equal(s.state().reads-idle.reads,1);
    const off=s.state();
    for(let i=0;i<1000;i++) s.screenOffAgain();
    assert.equal(s.state().reads-off.reads,1);
    s.advance(8100);
    const before=s.state();
    for(let i=0;i<1000;i++){
      s.screenOffAgain();
      s.power(601);
      s.temp(0);
    }
    assert.ok(s.state().reads-before.reads<=4);
    assert.deepEqual(s.state().due,[]);
    const wake=s.state();
    for(let i=0;i<1000;i++) s.wake();
    assert.equal(s.state().reads-wake.reads,1,'nobody looks: the sample from before the command still holds');
    assert.equal(s.state().snapshots-wake.snapshots,1);
    assert.equal(s.state().mode,'power_save');
    s.screenOffAgain();
    s.ext.uiVisibleHint=true;
    const seen=s.state();
    for(let i=0;i<1000;i++) s.wake();
    assert.equal(s.state().reads-seen.reads,2,'LinkFlow is on the screen: awake, and sampled again');
    assert.equal(s.state().snapshots-seen.snapshots,1);
    assert.equal(s.state().mode,'power_save');
    s.screenOffAgain();
    assert.equal(s.state().mode,'screen_off');
    s.idle();
  }
});

test('a power sample expires at 100 ms, after clock rollback, on genuine changes and on resume',()=>{
  const s=start({stream:false});
  s.advance(8000);
  s.wake();
  s.power(601);
  assert.equal(s.state().mode,'power_save');
  s.power(600);
  assert.equal(s.state().mode,'normal');
  const before=s.state();
  s.advance(8099);
  s.power(600);
  assert.equal(s.state().reads,before.reads);
  s.advance(8100);
  s.power(600);
  assert.equal(s.state().reads,before.reads+1);
  s.scope.Date=class extends Date {static now(){return T+8000;}};
  s.power(600);
  assert.equal(s.state().reads,before.reads+2);
  s.ext.reevaluateExtensionPowerPolicy('ui_foreground_resume');
  assert.equal(s.state().snapshots,before.snapshots+1);
  s.wake();
  assert.equal(s.state().snapshots,before.snapshots+2);
});

test('failed power reads, updates and wake snapshots never suppress an immediate retry',()=>{
  const s=start({stream:false});
  s.advance(8000);
  const api=s.scope.NativeCoreAdapter;
  const read=api.getCoreMetrics;
  api.getCoreMetrics=()=>null;
  s.power(600);
  api.getCoreMetrics=read;
  const before=s.state();
  s.power(600);
  assert.equal(s.state().reads,before.reads+1);
  s.wake();
  const update=api.updatePowerMode;
  api.updatePowerMode=()=>({ok:false});
  s.power(601);
  api.updatePowerMode=update;
  s.power(601);
  assert.equal(s.state().mode,'power_save');
  s.advance(8100);
  const capture=s.ext.captureAndPersistCoreMetrics;
  s.ext.captureAndPersistCoreMetrics=()=>false;
  s.wake();
  s.ext.captureAndPersistCoreMetrics=capture;
  const after=s.state();
  s.wake();
  assert.equal(s.state().snapshots,after.snapshots+1);
});

test('late power observer creation failures do not log into a different session',()=>{
  const s=start();
  let late;
  s.scope.commonEventManager.createSubscriber=(_info,cb)=>{late=cb;};
  s.ext.registerPowerAndThermalObservers();
  s.ext.unregisterPowerAndThermalObservers();
  let events=0;
  s.ext.recordEvent=()=>events++;
  late({code:1},null);
  assert.equal(events,0);
});

test('a wall-clock rollback cannot shorten a scheduled five-minute traffic window',()=>{
  for(const shiftMs of [240000,3600000]){
    for(const rate of [12,32]){
      const s=createSession({lowPower:false,stream:true});
      s.advance(268500);
      assert.equal(s.pendingCheck().due,568500);
      const clock=s.scope.Date;
      s.scope.Date=class extends Date {static now(){return clock.now()-shiftMs;}};
      s.setRate(rate);
      s.advance(568500);
      assert.equal(s.ext.lastScreenOffTimerDeferralMs,0);
      if (rate===12) s.idle();
      else assert.equal(s.state().mode,'screen_off_active');
    }
  }
});

for (const kind of ['HARD_SWITCH', 'RESTORED']) {
  test(kind + ' samples a live transfer across both the first and five-minute cooldown windows', () => {
    for (const lowPower of [false, true]) {
      for (const at of [3000, 450000]) {
        const s = start({lowPower});
        s.advance(at);
        const stale = s.pendingCheck().fn;
        if (kind === 'RESTORED') {
          s.net(false);
          assert.deepEqual(s.state().due, []);
          s.advance(at + 500);
        }
        s.net(true, kind);
        const cutoff = s.state().at + 8000;
        assert.deepEqual(s.state().due, [cutoff]);
        const valid = s.state();
        stale();
        assert.deepEqual(s.state(), valid);
        s.advance(cutoff);
        assert.equal(s.state().mode, 'screen_off_active');
        s.stop();
        s.advance(cutoff + 20500);
        s.idle();
      }
    }
  });
}

test('offline bytes and a trickle before a physical switch do not extend idle observation', () => {
  for (const kind of ['HARD_SWITCH', 'RESTORED']) {
    const s = start();
    s.advance(268500);
    s.setRate(12);
    s.advance(550000);
    if (kind === 'RESTORED') {
      s.net(false);
      s.setRate(32768);
      s.advance(550500);
      s.setRate(12);
    }
    s.net(true, kind);
    s.idle();
  }
});

for (const reason of ['core_restarted', 'tunnel_rebuilt']) {
  test(reason + ' retains one recent transfer check without carrying counters or reviving expired idle work', () => {
    for (const variant of ['live', 'pending', 'stopped', 'expired', 'idle']) {
      const s = start({stream:variant !== 'idle'});
      s.advance(450000);
      const stale = variant === 'idle' ? undefined : s.pendingCheck().fn;
      if (stale) s.ext.cancelScreenOffIdleCooldown(true);
      if (variant === 'expired') s.advance(470000);
      const api = s.scope.NativeCoreAdapter;
      const read = api.getCoreMetrics;
      const baseline = read().tunRxBytes;
      let opened = variant === 'live';
      api.getCoreMetrics = () => {
        const raw = read();
        return {...raw, sessionId:12, activeConnections:opened ? 1 : 0, tunRxBytes:raw.tunRxBytes - baseline};
      };
      s.ext.expectedCoreSessionId = 12;
      s.ext.reevaluateExtensionPowerPolicy(reason);
      const valid = s.state();
      stale?.();
      assert.deepEqual(s.state(), valid);
      if (variant === 'expired' || variant === 'idle') {
        s.idle();
        continue;
      }
      const cutoff = s.state().at + 8000;
      assert.deepEqual(s.state().due, [cutoff]);
      if (variant === 'stopped') s.stop();
      else opened = true;
      s.advance(cutoff);
      if (variant !== 'stopped') {
        assert.equal(s.state().mode, 'screen_off_active');
        s.stop();
        s.advance(cutoff + 20500);
      }
      s.idle();
    }
  });
}

test('a newer foreground hint plus an awake screen recovers a missed wake broadcast within one second', () => {
  for (const lowPower of [false, true]) {
    for (const event of ['fresh', 'stale', 'unknown', 'missing', 'future', 'stillOff']) {
      const s = start({stream:false, lowPower, age:30000});
      const prefs = s.ext.bridge.loadRuntimePreferences();
      s.advance(300);
      s.scope.power.isActive = () => {
        if (event === 'unknown') throw Error('transient');
        return event !== 'stillOff';
      };
      const now = s.scope.Date.now();
      const updatedAtMs = event === 'stale' ? now - 2000 : event === 'missing' ? 0 : event === 'future' ? now + 1000 : now;
      s.ext.bridge.loadRuntimePreferences = () => ({...prefs, prefsRevision:2, updatedAtMs, uiVisible:true});
      s.ext.handleRuntimePreferenceUpdate();
      const expected = event === 'fresh' ? (lowPower ? 'power_save' : 'normal') : 'screen_off';
      assert.equal(s.state().mode, expected);
      s.advance(5300);
      s.metrics();
      assert.equal(s.state().mode, expected);
      assert.deepEqual(s.state().due, []);
    }
  }
});

test('locked transfers keep the same caps but arm native downshift under power and thermal constraints', () => {
  const policy = runInContext(sources.find(([file])=>file==='core/PowerPolicyEngine')[1],createContext({}));
  for (const constraint of [{userLowPowerMode:true}, {systemPowerMode:601}, {systemPowerMode:603}, {thermalLevel:3}]) {
    for (const base of [24, 28, 32, 48]) {
      for (const free of [true, false]) {
        const suffix = free ? '' : ':nofree';
        const decide = (isScreenActive, hasActiveTraffic, isPhysicalNetworkAvailable = true) => policy.evaluate({
          isUiVisible:false, systemPowerMode:600,thermalLevel:0, userBaseMemLimitMb:base,
          isScreenActive, hasActiveTraffic, isPhysicalNetworkAvailable, allowFreeOsMemoryOnDrop:free, ...constraint
        });
        const locked = decide(false,true);
        assert.equal(locked.scenario, 'POWER_SAVE_OR_THERMAL');
        assert.equal(locked.corePowerMode, 'power_save');
        assert.equal(locked.coreCommandMode, 'screen_off_active'+suffix);
        assert.equal(locked.effectiveMemLimitMb, Math.min(base, 32));
        assert.equal(locked.effectiveGoGc, 30);
        assert.equal(locked.allowOptionalProbes, false);
        assert.equal(locked.metricsSyncIntervalMs, 0);
        assert.equal(locked.uiRefreshIntervalMs, 0);
        for (const traffic of [true,false]) {
          const awake = decide(true,traffic);
          assert.equal(awake.coreCommandMode, 'power_save'+suffix);
          assert.equal(awake.effectiveMemLimitMb, locked.effectiveMemLimitMb);
          assert.equal(awake.effectiveGoGc, locked.effectiveGoGc);
        }
        for (const idle of [decide(false,false),decide(false,true,false)]) {
          assert.equal(idle.coreCommandMode, 'screen_off'+suffix);
          assert.equal(idle.effectiveMemLimitMb, Math.min(base, 28));
          assert.equal(idle.effectiveGoGc, 25);
        }
      }
    }
  }
});

test('a native downshift cancels a deferred ArkTS check without rearming on a second thermal event', () => {
  for (const constraint of ['user','system','extreme','thermal']) {
    const s=start({lowPower:constraint==='user'});
    if (constraint==='system') s.power(601);
    if (constraint==='extreme') s.power(603);
    if (constraint==='thermal') s.temp(3);
    s.advance(8000);
    assert.equal(s.ext.lastPowerScenario,'POWER_SAVE_OR_THERMAL');
    const stale=s.pendingCheck();
    stale.due=300000;
    s.advance(12000);
    s.stop();
    // The transfer stops between two ArkTS samples. The Go timer has independently
    // confirmed a quiet window and changed the effective mode by the next read.
    s.advance(81000);
    s.nativeSleep();
    const count=s.updates.length;
    s.metrics();
    assert.equal(s.ext.lastEffectivePowerCommand,'screen_off');
    assert.equal(s.ext.lastPowerScenario,'POWER_SAVE_OR_THERMAL');
    assert.deepEqual(s.state().due,[]);
    const sampled=s.state();
    stale.fn();
    assert.deepEqual(s.state(),sampled);
    s.temp(4);
    assert.equal(s.updates.length,count);
    s.idle();
    s.wake();
    assert.equal(s.state().mode,'power_save');
    assert.deepEqual(s.state().due,[]);
  }
});
