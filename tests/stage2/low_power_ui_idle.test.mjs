// Execute the production scheduler, UI power observers and the pre-build portion
// of HomeTabView. No device, native core, network, wall-clock delay or fixture data.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const read = name => readFileSync(new URL('../../app/entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8');
const ConnectionState = { CONNECTED:'connected', CONNECTING:'connecting', RETRYING:'retrying',
  DISCONNECTING:'disconnecting', DISCONNECTED:'disconnected', FAILED:'failed', ACTION_REQUIRED:'action' };
function load(source, name, globals = {}) {
  const js = stripTypeScriptTypes(source, {mode:'strip'}).replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+/gm,'');
  return runInNewContext(js + '\n' + name, {ConnectionState, ...globals});
}

const Scheduler = load(read('core/PowerDrivenRefreshScheduler'), 'PowerDrivenRefreshScheduler');
const visible = {uiVisible:true, isScreenActive:true, isLiveTelemetryScreen:true,
  connectionState:ConnectionState.CONNECTED, isVerifyingConnection:false, isBusy:false,
  isStoppingBusy:false, policyUiRefreshIntervalMs:5000};

test('queued telemetry cannot refresh on a hidden page or steal the first refresh after resume', () => {
  const callbacks = [], calls = [];
  // The scheduler must tolerate id reuse, even immediately after hiding.
  const scheduler = new Scheduler(cb => {callbacks.push(cb); return 7;}, () => {});
  scheduler.reconcile(visible, () => calls.push('old'));
  scheduler.reconcile({...visible, uiVisible:false}, () => assert.fail('hidden'));
  callbacks[0]();
  scheduler.reconcile(visible, () => calls.push('current'));
  callbacks[0]();
  callbacks[1]();
  assert.deepEqual(calls, ['current']);
  assert.equal(scheduler.getStats().tickCount, 1);
});

async function monitor() {
  const events = [], thermal = [], intervals = new Set();
  const env = {active:true, badMode:false, badActive:false, time:10_000, batteryReads:0, deliveries:0, logs:0};
  const clock = class extends Date {static now() {return env.time;}};
  const Sanitizer = load(read('common/Sanitizer'), 'Sanitizer');
  const Log = load(read('common/EventLogBuffer'), 'EventLogBuffer', {Sanitizer});
  const Bridge = load(read('common/ProbeBridge'), 'ProbeBridge', {Date:clock});
  const bridge = Object.assign(Object.create(Bridge.prototype), {
    logBuffer:new Log(8,60000),
    // Count the production buffer's requests to write. Do not touch a device or disk.
    flushStream(source,now) {this.logBuffer.drainStream(source,now);}
  });
  const Service = load(read('services/SystemProbeService'), 'SystemProbeService', {
    Date:clock, hilog:{info(){env.logs++;}},
    commonEventManager: {
      Support:{COMMON_EVENT_SCREEN_OFF:'off', COMMON_EVENT_SCREEN_ON:'on',
        COMMON_EVENT_POWER_SAVE_MODE_CHANGED:'save', COMMON_EVENT_THERMAL_LEVEL_CHANGED:'heat'},
      createSubscriber:async info => info, subscribe:(_sub, cb) => events.push(cb), unsubscribe() {}
    },
    thermal:{registerThermalLevelCallback:cb=>thermal.push(cb), unregisterThermalLevelCallback(){}, getLevel:()=>env.level??0},
    power:{getPowerMode(){if(env.badMode) throw Error('mode');return env.mode??600;},
           isActive(){if(env.badActive) throw Error('state');return env.active;}},
    batteryInfo:{get batterySOC(){env.batteryReads++;return 67;},batteryTemperature:280,chargingStatus:0},
    deviceInfo:{}, SystemDiagnosticsParser:{labelThermalLevel:()=>''}
  });
  const svc = Object.assign(Object.create(Service.prototype), {disposed:false, powerSubSeq:0,
    powerEventSubscriber:null, thermalCallbackRegistered:false, lastPowerSnapshot:null,
    bridge, uiEventSeq:0, labelPowerMode(){return '';}});
  const scheduler = new Scheduler((_cb,ms) => {intervals.add(ms);return ms;}, ms => intervals.delete(ms));
  const start = async () => {
    svc.startPowerAndThermalMonitor(snap => {
      env.deliveries++;
      scheduler.reconcile({...visible, isScreenActive:snap.isScreenActive}, () => {});
    });
    await Promise.resolve();
  };
  await start();
  return {env, svc, start, intervals, thermal, emit:event => events.at(-1)(null, {event})};
}

test('screen-off thermal callback and matching broadcast share one sample and no extra log flush', async () => {
  const m=await monitor();
  m.env.active=false;
  m.emit('off');
  const counters=()=>[m.env.deliveries,m.env.batteryReads,m.env.logs,m.svc.bridge.getIoStats().logBatchFlushes];
  const before=counters();
  for(let i=0;i<1000;i++) {
    m.thermal[0](3);
    m.emit('heat');
  }
  const cost=counters().map((n,i)=>n-before[i]);
  assert.deepEqual(cost,[1,1,1,0]);
  assert.equal(m.intervals.size,0);
  assert.equal(m.svc.getLastPowerSnapshot().thermalLevel,3);
  m.env.time+=99;
  m.thermal[0](3);
  assert.equal(m.env.deliveries-before[0],1);
  m.env.time+=1;
  m.thermal[0](3);
  assert.equal(m.env.deliveries-before[0],2,'repeated callbacks must not extend a fixed window');
});

test('thermal suppression never swallows screen, power, direct sample, restart or real temperature changes', async () => {
  const m=await monitor();
  m.thermal[0](1);
  m.env.mode=603;
  m.thermal[0](1);
  assert.equal(m.svc.getLastPowerSnapshot().powerMode,603);
  m.env.active=false;
  m.thermal[0](1);
  assert.equal(m.intervals.size,0);
  m.thermal[0](3);
  m.thermal[0](0);
  assert.equal(m.env.deliveries,5);
  m.emit('on');
  assert.equal(m.intervals.size,1);
  m.emit('save');
  m.thermal[0](0);
  assert.equal(m.env.deliveries,8);
  const before=m.env.batteryReads;
  m.svc.samplePowerAndDevice();
  assert.equal(m.env.batteryReads,before+1);
  m.thermal[0](0);
  await m.start();
  m.thermal[1](0);
  assert.equal(m.env.deliveries,10);
  m.env.time-=1;
  m.thermal[1](0);
  assert.equal(m.env.deliveries,11);
});

test('late subscription failures do not write to the log after teardown', async () => {
  const pending=[], messages=[];
  const Service=load(read('services/SystemProbeService'),'SystemProbeService',{
    VPN_STATE_COMMON_EVENT:'extension',
    commonEventManager:{Support:{},createSubscriber(){return new Promise((_,reject)=>pending.push(reject));}},
    thermal:{registerThermalLevelCallback(){},unregisterThermalLevelCallback(){}}
  });
  const svc=Object.assign(Object.create(Service.prototype),{
    disposed:false,powerSubSeq:0,extSubSeq:0,powerEventSubscriber:null,extEventSubscriber:null,
    thermalCallbackRegistered:false,appendUiEvent(...args){messages.push(args);}
  });
  const watch=()=>{
    svc.startPowerAndThermalMonitor(()=>{});
    svc.rearmExtensionStateSubscription(()=>{});
  };
  watch();watch();
  const rejectPair=async()=>{
    pending.shift()({code:1});pending.shift()({code:1});
    await Promise.resolve();await Promise.resolve();
  };
  await rejectPair();
  assert.equal(messages.length,0,'ignore replaced subscription');
  await rejectPair();
  assert.equal(messages.length,2,'live warnings still reach the log');
  watch();
  svc.stopPowerAndThermalMonitor();
  svc.unsubscribeExtensionState();
  await rejectPair();
  assert.equal(messages.length,2,'ignore stopped subscription');
});

test('screen-off immediately stops telemetry even if the system query lags, wake restores it', async () => {
  const m = await monitor();
  m.emit('on');
  assert.equal(m.intervals.size, 1);
  m.emit('off'); // query still says ON, page hide has not arrived yet
  assert.equal(m.intervals.size, 0);
  assert.equal(m.svc.getLastPowerSnapshot().isScreenActive, false);
  m.env.active = false;
  m.emit('on');
  assert.deepEqual([...m.intervals], [5000]);
});

test('power-mode query errors do not mask off state, nor do read errors resume a sleeping display', async () => {
  const m = await monitor();
  m.env.active = false;
  m.env.badMode = true;
  m.emit('save');
  assert.equal(m.intervals.size, 0);
  m.env.badActive = true;
  m.thermal[0](2);
  assert.equal(m.intervals.size, 0);
  m.emit('on');
  assert.equal(m.intervals.size, 1);
});

test('old thermal callbacks cannot restart polling after monitor replacement or shutdown', async () => {
  const m = await monitor();
  await m.start();
  m.thermal[0](2);
  assert.equal(m.intervals.size, 0);
  m.svc.stopPowerAndThermalMonitor();
  m.thermal[1](2);
  assert.equal(m.intervals.size, 0);
});

const home = read('ui/HomeTabView');
function orb(lowPower = true, connection = ConnectionState.CONNECTED) {
  let seq = 0;
  const loops = new Map(), pending = new Map(), animations = [];
  const source = 'class HomeTabView {\n' +
    home.slice(home.indexOf('  private prevConnState:'),home.indexOf('  private handleOrbTouch(')) +
    home.slice(home.indexOf('  private isConnectedOrActive('),home.indexOf('  private isConnectingLike(')) + '}';
  const Home = load(source, 'HomeTabView', {
    Curve:{},
    setInterval(cb,ms){loops.set(++seq,{cb,ms});return seq;}, clearInterval:id=>loops.delete(id),
    setTimeout(cb,ms){pending.set(++seq,{cb,ms});return seq;}, clearTimeout:id=>pending.delete(id)
  });
  const view = Object.assign(new Home(), {uiVisible:true, lowPowerModeEnabled:lowPower,
    isVerifyingConnection:false, connectionState:connection, orbitalAngle:0,
    getUIContext:()=>({animateTo(options, update){animations.push(options.duration);update();}})});
  view.aboutToAppear();
  const toggle = enabled => {
    view.lowPowerModeEnabled = enabled;
    const method = home.match(/@Watch\('([^']+)'\) lowPowerModeEnabled:/)?.[1];
    if (method) view[method]();
  };
  return {view, loops, pending, animations, toggle};
}

test('stable low-power home is static through repeated hides and resumes, with no decorative timers', () => {
  const {view, loops, pending, animations} = orb();
  for(let i=0;i<20;i++) {
    view.uiVisible = false;
    view.onUiVisibleChanged();
    view.uiVisible = true;
    view.onUiVisibleChanged();
  }
  assert.equal(loops.size, 0);
  assert.equal(pending.size, 0);
  assert.equal(animations.length, 0);
  assert.equal(view.haloBreathScale, 1);
  assert.equal(view.liveDotScale, 1);
});

test('enabling low power stops the live decorative loop immediately and normal mode restores it once', () => {
  const {loops, toggle, animations} = orb(false);
  assert.equal(loops.size, 1);
  const old = [...loops.values()][0];
  assert.equal(old.ms, 2400);
  toggle(true);
  assert.equal(loops.size, 0);
  const before = animations.length;
  old.cb();
  assert.equal(animations.length, before);
  toggle(false);
  assert.equal(loops.size, 1);
});

test('keep connection progress in low power, but queued callbacks do nothing after page disposal', () => {
  const {view, loops, pending, animations} = orb(true, ConnectionState.CONNECTING);
  assert.equal(loops.size, 1);
  assert.ok(pending.size > 0);
  const old = [...loops.values(),...pending.values()];
  view.aboutToDisappear();
  const before = animations.length;
  for (const item of old) item.cb();
  assert.equal(loops.size + pending.size, 0);
  assert.equal(animations.length, before);
});

test('screen off, delayed isActive() and a thermal callback do not resume UI polling before page hide',async()=>{
  const ui=await monitor();
  ui.emit('on');
  ui.emit('off');
  assert.equal(ui.intervals.size,0);
  ui.thermal[0](3);
  assert.equal(ui.intervals.size,0);
  ui.emit('on');
  assert.equal(ui.intervals.size,1);
});

test('temporary power API failure preserves a valid extreme power-saving setting', async () => {
  const m = await monitor();
  m.env.mode = 603;
  m.emit('save');
  m.env.badMode = true;
  m.emit('save');
  assert.equal(m.svc.getLastPowerSnapshot().powerMode,603);
  m.env.badMode = false;
  m.env.mode = 600;
  m.emit('save');
  assert.equal(m.svc.getLastPowerSnapshot().powerMode,600);
});

test('thermal notifications survive a simultaneous stale broadcast in either direction', async () => {
  const m=await monitor();
  for(const [reported,stale] of [[3,0],[0,3]]){
    m.env.level=stale;
    m.thermal[0](reported);
    m.emit('heat');
    assert.equal(m.svc.getLastPowerSnapshot().thermalLevel,reported);
  }
  m.thermal[0](NaN);
  assert.equal(m.svc.getLastPowerSnapshot().thermalLevel,0);
});
