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
    SplitTunnelMode:{ALL_APPS:'ALL_APPS'}, VPN_EVENT_CODE_POWER_APPLIED:7, VPN_EVENT_CODE_RUNNING:8,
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
    thermal:{getLevel:()=>0,registerThermalLevelCallback:noop,unregisterThermalLevelCallback:noop},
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
    advance,hints,updates,fired,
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
  assert.equal(state.mode,opts.lowPower?'power_save':'screen_off_active',detail);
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
