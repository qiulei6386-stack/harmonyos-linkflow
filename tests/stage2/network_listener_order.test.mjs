// Offline, no build. Replays scripted @ohos.net.connection callbacks into the real extension network observer
// (LinkFlowVpnExtensionAbility) and the real UI network monitor (SystemProbeService), loaded from source.
// SDK 26 NetConnection: register first, then subscribe. These cases pin what that order must not cost.
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { createContext, runInContext } from 'node:vm';
import assert from 'node:assert/strict';

const root = fileURLToPath(new URL('../../', import.meta.url));
const ets = (file) => readFileSync(join(root, 'app/entry/src/main/ets', file + '.ets'), 'utf8');
// Only remove type annotations, import declarations and export modifiers.
const strip = (raw) => stripTypeScriptTypes(raw, { mode: 'strip' })
  .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
const wrap = (code, ret) => '(()=>{ "use strict";\n' + code + '\nreturn ' + ret + '; })()';
const flush = () => new Promise((resolve) => setImmediate(resolve));

const NetBearType = { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_ETHERNET: 3, BEARER_VPN: 4 };
const SUBSCRIPTIONS_EXT = ['netAvailable', 'netCapabilitiesChange', 'netConnectionPropertiesChange', 'netLost', 'netUnavailable'];
const SUBSCRIPTIONS_UI = ['netAvailable', 'netCapabilitiesChange', 'netLost', 'netUnavailable'];

// One default network, per-network bearers, and NetConnection objects that record the call order and keep
// their callbacks until the test delivers them (or drops them, as a lost first callback).
function fakeConnection() {
  const net = {
    defaultId: 100,
    bearers: new Map([[100, [NetBearType.BEARER_WIFI]], [200, [NetBearType.BEARER_CELLULAR]],
      [300, [NetBearType.BEARER_WIFI]], [900, [NetBearType.BEARER_VPN]]]),
    defaultThrows: false,
    registerThrows: false,
    defaultReads: 0,
    conns: []
  };
  const api = {
    NetBearType,
    createNetConnection() {
      const conn = {
        calls: [],
        handlers: new Map(),
        registerCb: null,
        unregistered: false,
        register(cb) {
          conn.calls.push('register');
          if (net.registerThrows) {
            throw { code: 2100003, message: 'register failed' };
          }
          conn.registerCb = cb;
        },
        on(type, cb) {
          conn.calls.push(type);
          conn.handlers.set(type, cb);
        },
        unregister(cb) {
          conn.calls.push('unregister');
          conn.unregistered = true;
          if (typeof cb === 'function') {
            cb(undefined);
          }
        },
        fire(type, arg) {
          const handler = conn.handlers.get(type);
          if (handler) {
            handler(arg);
          }
        },
        registered(err) {
          conn.registerCb(err);
        }
      };
      net.conns.push(conn);
      return conn;
    },
    getDefaultNetSync() {
      net.defaultReads += 1;
      if (net.defaultThrows) {
        throw { code: 2100002, message: 'default unavailable' };
      }
      return { netId: net.defaultId };
    },
    getNetCapabilitiesSync(handle) {
      const bearers = net.bearers.get(handle.netId);
      if (bearers === undefined) {
        throw { code: 2100001, message: 'no such network' };
      }
      return { bearerTypes: bearers };
    },
    getNetCapabilities(handle) {
      try {
        return Promise.resolve(api.getNetCapabilitiesSync(handle));
      } catch (err) {
        return Promise.reject(err);
      }
    },
    getConnectionPropertiesSync() {
      return { interfaceName: 'wlan0', dnses: [], routes: [] };
    }
  };
  return { net, api };
}

function loadInto(scope) {
  const coalescer = runInContext(wrap(strip(ets('core/NetworkEventCoalescer')),
    '{ NetworkEventCoalescer, NetworkLossHistory }'), scope, { filename: 'NetworkEventCoalescer.ets' });
  scope.NetworkEventCoalescer = coalescer.NetworkEventCoalescer;
  scope.NetworkLossHistory = coalescer.NetworkLossHistory;
}

function extensionHarness() {
  const { net, api } = fakeConnection();
  const scope = createContext({
    connection: api,
    hilog: { info() {}, warn() {}, error() {} },
    VpnExtensionAbility: class {},
    SplitTunnelMode: { ALL_APPS: 'ALL_APPS', ALLOW_LIST: 'ALLOW_LIST', BYPASS_LIST: 'BYPASS_LIST' },
    commonEventManager: { Support: { COMMON_EVENT_SCREEN_ON: 'ON', COMMON_EVENT_SCREEN_OFF: 'OFF' } }
  });
  loadInto(scope);
  const Ext = runInContext(wrap(strip(ets('vpn/LinkFlowVpnExtensionAbility')), 'LinkFlowVpnExtensionAbility'),
    scope, { filename: 'LinkFlowVpnExtensionAbility.ets' });
  const ext = new Ext();
  const decisions = [];
  const events = [];
  Object.assign(ext, { activeGeneration: 1, activeRequest: { generation: 1 }, destroying: false });
  ext.recordEvent = (category, level, code, message) => events.push({ category, level, code, message });
  // Observe what reaches the shared coalescer decision path; the real one would also notify the core.
  ext.applyCoalescedNetworkDecision = (label, netId, decision) => {
    if (decision.changeKind !== 'NONE') {
      decisions.push({ label, netId, kind: decision.changeKind, reason: decision.reason });
    }
  };
  return { net, api, ext, decisions, events, kinds: () => decisions.map((d) => `${d.label}:${d.netId}:${d.kind}`) };
}

function uiHarness() {
  const { net, api } = fakeConnection();
  const subs = [];
  const scope = createContext({
    connection: api,
    hilog: { info() {}, warn() {}, error() {} },
    commonEventManager: {
      Support: {
        COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'POWER', COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'THERMAL',
        COMMON_EVENT_SCREEN_OFF: 'OFF', COMMON_EVENT_SCREEN_ON: 'ON'
      },
      createSubscriber: (info) => Promise.resolve({ events: info.events }),
      subscribe: (sub, cb) => { subs.push({ events: sub.events, cb }); },
      unsubscribe() {}
    },
    thermal: { registerThermalLevelCallback() {}, unregisterThermalLevelCallback() {} },
    SystemDiagnosticsParser: { labelThermalLevel: () => 'L0' },
    VPN_STATE_COMMON_EVENT: 'linkflow.state'
  });
  loadInto(scope);
  const Svc = runInContext(wrap(strip(ets('services/SystemProbeService')), 'SystemProbeService'),
    scope, { filename: 'SystemProbeService.ets' });
  const hooks = [];
  const events = [];
  const svc = Object.create(Svc.prototype);
  Object.assign(svc, {
    disposed: false, netConn: null, networkMonitorSeq: 0, networkMonitorFailed: false, networkMonitorRearms: 0,
    networkEvents: [], uiEventSeq: 0, extSubSeq: 0, extEventSubscriber: null, powerSubSeq: 0,
    powerEventSubscriber: null, thermalCallbackRegistered: false, screenEventAtMs: -1, thermalEventAtMs: -1,
    thermalSampleAtMs: -1, vpnObserver: null, authCallbackRegistered: false, selfBundleName: 'com.qiulei.linkflow',
    bridge: { appendEvent: (event) => events.push(event), flushPendingEvents() {} },
    onNetworkEventHook: (type, netId) => hooks.push(`${type}:${netId}`)
  });
  return { net, api, svc, hooks, events, subs };
}

// ---------------------------------------------------------------- extension observer

test('extension: register comes before every subscription, all in one turn', () => {
  const { net, ext } = extensionHarness();
  ext.registerNetworkObserver();
  const conn = net.conns[0];
  assert.equal(conn.calls[0], 'register');
  assert.deepEqual([...conn.calls.slice(1)].sort(), [...SUBSCRIPTIONS_EXT].sort());
  assert.equal(ext.netConn, conn);
  assert.equal(ext.networkObserverFailed, false);
});

test('extension: a first netAvailable lost before the subscriptions is recovered by one bounded check, once', () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const conn = net.conns[0];
  net.defaultReads = 0;
  conn.registered(undefined);
  assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
  assert(net.defaultReads <= 2, `bounded check read the default ${net.defaultReads} times`);
  // The real callback arriving late is a duplicate: no second switch.
  conn.fire('netAvailable', { netId: 100 });
  assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
});

test('extension: when the first event arrives, a successful registration adds no check', () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const conn = net.conns[0];
  conn.fire('netAvailable', { netId: 100 });
  net.defaultReads = 0;
  conn.registered(undefined);
  assert.equal(net.defaultReads, 0);
  assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
});

test('extension: start without a network, then recovery; netLost and netUnavailable keep their own meaning', () => {
  const { net, ext, decisions, kinds } = extensionHarness();
  net.defaultId = 0;
  ext.registerNetworkObserver();
  const conn = net.conns[0];
  conn.registered(undefined);
  assert.deepEqual(kinds(), [], 'no network at start: nothing assumed');
  net.defaultId = 200;
  conn.fire('netAvailable', { netId: 200 });
  net.defaultId = 0;
  conn.fire('netLost', { netId: 200 });
  conn.fire('netUnavailable');
  net.defaultId = 300;
  conn.fire('netAvailable', { netId: 300 });
  net.defaultId = 0;
  conn.fire('netUnavailable');
  assert.deepEqual(kinds(), [
    'netAvailable:200:HARD_SWITCH', 'netLost:200:OFFLINE', 'netAvailable:300:RESTORED', 'netUnavailable:0:OFFLINE'
  ]);
  assert.match(decisions[1].reason, /^effective_netLost\(netId=200\)/);
  assert.equal(decisions[3].reason, 'effective_netUnavailable');
});

test('extension: the VPN itself or an unreadable default at registration changes nothing', () => {
  const vpn = extensionHarness();
  vpn.net.defaultId = 900;
  vpn.ext.registerNetworkObserver();
  vpn.net.conns[0].registered(undefined);
  assert.deepEqual(vpn.kinds(), []);

  const unreadable = extensionHarness();
  unreadable.net.defaultThrows = true;
  unreadable.ext.registerNetworkObserver();
  unreadable.net.conns[0].registered(undefined);
  assert.deepEqual(unreadable.kinds(), []);
  assert.equal(unreadable.ext.netConn, unreadable.net.conns[0], 'a failed check never drops the registration');
});

test('extension: a synchronous register failure leaves nothing registered; retries are bounded per session', () => {
  const { net, ext, events } = extensionHarness();
  net.registerThrows = true;
  ext.registerNetworkObserver();
  assert.equal(ext.netConn, null);
  assert.equal(ext.networkObserverFailed, true);
  assert.equal(net.conns[0].unregistered, true);
  assert(events.some((e) => e.level === 'warn' && /registerNetworkObserver exception/.test(e.message)));
  for (let i = 0; i < 5; i++) {
    ext.rearmNetworkObserverIfFailed('ui_foreground_resume');
  }
  assert.equal(net.conns.length, 4, 'one failed start plus at most three retries');
  assert.equal(events.filter((e) => /re-armed/.test(e.message)).length, 3);
  // A new session generation has its own budget; a success ends the retries.
  ext.activeGeneration = 2;
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.equal(net.conns.length, 5);
  net.registerThrows = false;
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.equal(net.conns.length, 6);
  const live = net.conns[5];
  assert.equal(ext.netConn, live);
  live.registered(undefined);
  assert.equal(ext.networkObserverFailed, false);
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.equal(net.conns.length, 6, 'a healthy observer is never re-registered');
});

test('extension: an asynchronous register failure stops the observer and its late callbacks change nothing', () => {
  const { net, ext, events, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const conn = net.conns[0];
  conn.registered({ code: 2100003 });
  assert.equal(ext.netConn, null);
  assert.equal(conn.unregistered, true);
  assert.equal(ext.networkObserverFailed, true);
  assert(events.some((e) => e.level === 'warn' && e.code === 2100003));
  conn.fire('netAvailable', { netId: 100 });
  conn.fire('netLost', { netId: 100 });
  conn.fire('netUnavailable');
  conn.registered(undefined);
  assert.deepEqual(kinds(), []);
});

test('extension: stop, revocation and destroy leave nothing to retry or revive', () => {
  const { net, ext } = extensionHarness();
  net.registerThrows = true;
  ext.registerNetworkObserver();
  net.registerThrows = false;
  assert.equal(ext.networkObserverFailed, true);
  ext.unregisterNetworkObserver();
  assert.equal(ext.networkObserverFailed, false, 'an intentional unregister is not a failure');
  ext.rearmNetworkObserverIfFailed('ui_foreground_resume');
  assert.equal(net.conns.length, 1);
  ext.networkObserverFailed = true;
  ext.destroying = true;
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.equal(net.conns.length, 1, 'never while destroying');
  ext.destroying = false;
  ext.activeRequest = null;
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.equal(net.conns.length, 1, 'never without a session');
  const src = ets('vpn/LinkFlowVpnExtensionAbility');
  const onDestroy = src.slice(src.indexOf('  onDestroy(): void {'), src.indexOf('  private stopOnRevocation(): boolean {'));
  assert.match(onDestroy, /this\.destroying = true;[\s\S]*this\.unregisterNetworkObserver\(\);/);
  assert.match(src, /private stopOnRevocation\(\): boolean \{[\s\S]{0,200}this\.onDestroy\(\);/);
});

test('extension: repeated registrations keep exactly one live NetConnection; older ones are ignored', () => {
  const { net, ext, kinds } = extensionHarness();
  for (let i = 0; i < 4; i++) {
    ext.registerNetworkObserver();
  }
  const live = net.conns.filter((c) => !c.unregistered);
  assert.equal(live.length, 1);
  assert.equal(ext.netConn, live[0]);
  net.conns[0].fire('netAvailable', { netId: 100 });
  net.conns[1].registered(undefined);
  net.conns[2].fire('netUnavailable');
  assert.deepEqual(kinds(), []);
  live[0].fire('netAvailable', { netId: 100 });
  assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
});

test('extension: callbacks of an earlier session generation never reach the new one', () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const old = net.conns[0];
  ext.activeGeneration = 2;
  old.fire('netAvailable', { netId: 100 });
  old.registered(undefined);
  old.fire('netUnavailable');
  assert.deepEqual(kinds(), []);
});

test('extension: only a failed observer is re-armed, only from screen-on or UI foreground, never by a timer', () => {
  const src = ets('vpn/LinkFlowVpnExtensionAbility');
  assert.match(src, /if \(this\.networkObserverFailed === true && \(triggerReason === 'ui_foreground_resume' \|\|\s+triggerReason === `sys_event:\$\{commonEventManager\.Support\.COMMON_EVENT_SCREEN_ON\}`\)\) \{/);
  assert.equal(src.split('this.rearmNetworkObserverIfFailed(').length - 1, 1, 'one call site');
  const observer = src.slice(src.indexOf('  private registerNetworkObserver(): void {'), src.indexOf('  private adoptNewPhysicalDefault('));
  assert.doesNotMatch(observer, /setTimeout|setInterval/);
  assert.match(src, /const NETWORK_OBSERVER_MAX_REARMS: number = 3;/);
});

// ---------------------------------------------------------------- UI monitor

test('UI: register comes before the subscriptions; an unchanged default adds no event', async () => {
  const { net, svc, hooks } = uiHarness();
  svc.startNetworkMonitor();
  const conn = net.conns[0];
  assert.equal(conn.calls[0], 'register');
  assert.deepEqual(conn.calls.slice(1), SUBSCRIPTIONS_UI);
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:100']);
  conn.registered(undefined);
  assert.deepEqual(hooks, ['initial_default_net:100']);
  conn.fire('netAvailable', { netId: 100 });
  assert.deepEqual(hooks, ['initial_default_net:100', 'netAvailable:100']);
});

test('UI: a default that changed during registration is taken once; the stale start-up read is dropped', async () => {
  const { net, svc, hooks } = uiHarness();
  svc.startNetworkMonitor();
  const conn = net.conns[0];
  net.defaultId = 200;
  conn.registered(undefined);
  await flush();
  assert.deepEqual(hooks, ['netAvailable:200']);
  conn.fire('netAvailable', { netId: 200 });
  conn.fire('netCapabilitiesChange', { netHandle: { netId: 200 }, netCap: { bearerTypes: [NetBearType.BEARER_CELLULAR] } });
  assert.equal(hooks.filter((h) => h === 'netAvailable:200').length, 2, 'later callbacks keep flowing as before');
});

test('UI: start without a network, then recovery; netLost and netUnavailable stay distinct', async () => {
  const { net, svc, hooks } = uiHarness();
  net.defaultId = 0;
  svc.startNetworkMonitor();
  const conn = net.conns[0];
  conn.registered(undefined);
  net.defaultId = 300;
  conn.fire('netAvailable', { netId: 300 });
  net.defaultId = 0;
  conn.fire('netLost', { netId: 300 });
  conn.fire('netUnavailable');
  net.defaultId = 200;
  conn.fire('netAvailable', { netId: 200 });
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:0', 'netAvailable:300', 'netLost:300', 'netUnavailable:0', 'netAvailable:200']);
});

test('UI: the VPN itself or an unreadable default at registration changes nothing', async () => {
  const vpn = uiHarness();
  vpn.svc.startNetworkMonitor();
  await flush();
  vpn.net.defaultId = 900;
  vpn.net.conns[0].registered(undefined);
  assert.deepEqual(vpn.hooks, ['initial_default_net:100']);

  const unreadable = uiHarness();
  unreadable.net.defaultThrows = true;
  unreadable.svc.startNetworkMonitor();
  unreadable.net.conns[0].registered(undefined);
  await flush();
  assert.deepEqual(unreadable.hooks, []);
  assert.equal(unreadable.svc.netConn, unreadable.net.conns[0]);
});

test('UI: synchronous and asynchronous register failures stop cleanly and are diagnosable', async () => {
  const sync = uiHarness();
  sync.net.registerThrows = true;
  sync.svc.startNetworkMonitor();
  assert.equal(sync.svc.netConn, null);
  assert.equal(sync.svc.networkMonitorFailed, true);
  assert.equal(sync.net.conns[0].unregistered, true);
  assert(sync.events.some((e) => e.category === 'network' && e.level === 'error'));

  const late = uiHarness();
  late.svc.startNetworkMonitor();
  const conn = late.net.conns[0];
  conn.registered({ code: 2100003 });
  assert.equal(late.svc.netConn, null);
  assert.equal(late.svc.networkMonitorFailed, true);
  assert.equal(conn.unregistered, true);
  assert(late.events.some((e) => e.level === 'warn' && e.code === 2100003));
  await flush();
  conn.fire('netAvailable', { netId: 100 });
  conn.fire('netUnavailable');
  assert.deepEqual(late.hooks, [], 'nothing from a stopped monitor, the start-up read included');
});

test('UI: a failed monitor returns only on foreground, at most three times', () => {
  const { net, svc, events } = uiHarness();
  net.registerThrows = true;
  svc.startNetworkMonitor();
  for (let i = 0; i < 5; i++) {
    svc.rearmExtensionStateSubscription(() => {});
  }
  assert.equal(net.conns.length, 4);
  assert.equal(events.filter((e) => /re-armed/.test(e.message)).length, 3);
});

test('UI: screen-on restores a failed monitor once; screen-off and a healthy monitor add nothing', async () => {
  const { net, svc, subs } = uiHarness();
  net.registerThrows = true;
  svc.startNetworkMonitor();
  svc.samplePowerAndDevice = () => ({ sampledAtMs: Date.now(), isScreenActive: false, powerModeLabel: 'normal', thermalLevel: 0 });
  svc.startPowerAndThermalMonitor(() => {});
  await flush();
  const power = subs.find((s) => s.events.indexOf('ON') >= 0);
  assert(power, 'power subscription');
  net.registerThrows = false;
  power.cb(null, { event: 'OFF' });
  assert.equal(net.conns.length, 1);
  power.cb(null, { event: 'ON' });
  assert.equal(net.conns.length, 2);
  assert.equal(svc.netConn, net.conns[1]);
  assert.equal(svc.networkMonitorFailed, false);
  power.cb(null, { event: 'ON' });
  assert.equal(net.conns.length, 2);
});

test('UI: an intentional stop or dispose leaves nothing to retry, no duplicate listener and no revival', async () => {
  const { net, svc, hooks } = uiHarness();
  net.registerThrows = true;
  svc.startNetworkMonitor();
  net.registerThrows = false;
  svc.stopNetworkMonitor();
  assert.equal(svc.networkMonitorFailed, false);
  svc.rearmExtensionStateSubscription(() => {});
  assert.equal(net.conns.length, 1);

  svc.startNetworkMonitor();
  svc.startNetworkMonitor();
  assert.equal(net.conns.length, 2, 'a running monitor is never registered twice');
  const conn = net.conns[1];
  svc.dispose();
  assert.equal(conn.unregistered, true);
  svc.networkMonitorFailed = true;
  svc.rearmExtensionStateSubscription(() => {});
  svc.startNetworkMonitor();
  assert.equal(net.conns.length, 2, 'nothing after dispose');
  conn.registered(undefined);
  conn.fire('netAvailable', { netId: 100 });
  await flush();
  assert.deepEqual(hooks, []);
});

test('UI: a healthy monitor survives many foreground/background and screen cycles with one listener', async () => {
  const { net, svc, subs, hooks } = uiHarness();
  svc.startNetworkMonitor();
  net.conns[0].registered(undefined);
  svc.samplePowerAndDevice = () => ({ sampledAtMs: Date.now(), isScreenActive: true, powerModeLabel: 'normal', thermalLevel: 0 });
  svc.startPowerAndThermalMonitor(() => {});
  await flush();
  const power = subs.find((s) => s.events.indexOf('ON') >= 0);
  for (let i = 0; i < 20; i++) {
    svc.rearmExtensionStateSubscription(() => {});
    power.cb(null, { event: i % 2 === 0 ? 'OFF' : 'ON' });
    svc.startNetworkMonitor();
  }
  await flush();
  assert.equal(net.conns.length, 1);
  assert.equal(net.conns[0].unregistered, false);
  assert.deepEqual(hooks, ['initial_default_net:100'], 'no event is invented by a wake');
  net.conns[0].fire('netAvailable', { netId: 100 });
  assert.deepEqual(hooks, ['initial_default_net:100', 'netAvailable:100']);
});

test('UI: the re-arm has exactly two wake call sites and no timer', () => {
  const src = ets('services/SystemProbeService');
  assert.equal(src.split('this.rearmNetworkMonitorIfFailed(').length - 1, 2);
  assert.match(src, /COMMON_EVENT_SCREEN_ON\) \{[\s\S]{0,200}this\.rearmNetworkMonitorIfFailed\('screen_on'\);/);
  assert.match(src, /const NETWORK_MONITOR_MAX_REARMS: number = 3;/);
  const monitor = src.slice(src.indexOf('  public startNetworkMonitor(): void {'), src.indexOf('  public stopNetworkMonitor(): void {'));
  assert.doesNotMatch(monitor, /setTimeout|setInterval/);
  const regAt = monitor.indexOf('conn.register(');
  assert(regAt > 0 && regAt < monitor.indexOf("conn.on('netAvailable'"), 'register before on in the source too');
});

// Regression cases for the gap between registering and receiving a usable callback.
for (const [label, event, payload] of [
  ['our own VPN', 'netAvailable', { netId: 900 }],
  ['a secondary network', 'netAvailable', { netId: 200 }],
  ['empty capabilities', 'netCapabilitiesChange', { netHandle: { netId: 300 }, netCap: { bearerTypes: [] } }]
]) {
  test(`extension: ${label} must not suppress the initial physical default check`, () => {
    const { net, ext, kinds } = extensionHarness();
    ext.registerNetworkObserver();
    const c = net.conns[0];
    // Simulate a lost first Wi-Fi notification. 100 is still the physical default.
    c.fire(event, payload);
    assert.deepEqual(kinds(), [], 'noise alone cannot switch the tunnel');
    net.defaultReads = 0;
    c.registered(undefined);
    assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
    assert.equal(ext.netCoalescer.getStats().activePhysicalNetId, 100);
    assert(net.defaultReads <= 2, 'a single bounded reconciliation');
    c.fire('netAvailable', { netId: 100 });
    assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH'], 'no second reset on a late Wi-Fi callback');
  });
}

test('extension: on re-arm, a VPN callback cannot leave recovered Wi-Fi stuck offline', () => {
  const { net, ext, kinds } = extensionHarness();
  net.defaultId = 0;
  ext.registerNetworkObserver();
  const old = net.conns[0];
  old.fire('netUnavailable');
  old.registered({ code: 2100003 });
  assert.equal(ext.netCoalescer.getStats().networkAvailable, false);
  net.defaultId = 100;
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  const c = net.conns[1];
  c.fire('netAvailable', { netId: 900 });
  c.registered(undefined);
  assert.equal(ext.netCoalescer.getStats().networkAvailable, true);
  assert.deepEqual(kinds(), ['netUnavailable:0:OFFLINE', 'netAvailable:100:RESTORED']);
  old.fire('netLost', { netId: 100 });
  assert.equal(ext.netCoalescer.getStats().activePhysicalNetId, 100, 'detached observer cannot undo recovery');
});

test('UI: a confirmed loss during registration invalidates the pending startup result', async () => {
  const { net, svc, hooks } = uiHarness();
  svc.startNetworkMonitor();
  const c = net.conns[0];
  // The initial capability lookup for 100 resolves on the next microtask.
  net.defaultId = 0;
  c.registered(undefined);
  await flush();
  assert.equal(hooks.length, 1, 'emit a single offline edge');
  assert.match(hooks[0], /^(initial_default_net|netUnavailable):0$/);
  net.defaultId = 300;
  c.fire('netAvailable', { netId: 300 });
  assert.deepEqual(hooks.slice(1), ['netAvailable:300']);
});

test('UI: a no-network startup stays offline until a physical bearer really returns', async () => {
  const { net, svc, hooks } = uiHarness();
  net.defaultId = 0;
  svc.startNetworkMonitor();
  const c = net.conns[0];
  c.fire('netAvailable', { netId: 900 });
  c.registered(undefined);
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:0']);
  net.defaultId = 100;
  c.fire('netAvailable', { netId: 100 });
  assert.deepEqual(hooks, ['initial_default_net:0', 'netAvailable:100']);
});

test('extension and UI: delayed registration and capabilities cannot revive stopped observers', async () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const old = net.conns[0];
  old.fire('netAvailable', { netId: 900 });
  ext.unregisterNetworkObserver();
  old.registered(undefined);
  old.fire('netAvailable', { netId: 100 });
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.deepEqual(kinds(), []);
  assert.equal(net.conns.length, 1);
  assert.equal(ext.netConn, null);
  const ui = uiHarness();
  ui.svc.startNetworkMonitor();
  ui.svc.stopNetworkMonitor();
  ui.net.defaultId = 0;
  ui.net.conns[0].registered(undefined);
  ui.svc.rearmExtensionStateSubscription(() => {});
  await flush();
  assert.deepEqual(ui.hooks, []);
  assert.equal(ui.net.conns.length, 1);
  assert.equal(ui.svc.netConn, null);
});

// ---------------------------------------------------------------- 20:30: usable information versus noise

// A capability lookup the test answers when it chooses.
function deferred() {
  let settle = null;
  const promise = new Promise((resolve) => { settle = resolve; });
  return { promise, release: (value) => settle(value) };
}

test('extension: a real loss before the registration completes counts; a lagging read cannot revive that network', () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const c = net.conns[0];
  c.fire('netAvailable', { netId: 900 });
  net.defaultId = 0;
  c.fire('netLost', { netId: 100 });
  net.defaultId = 100;
  net.defaultReads = 0;
  c.registered(undefined);
  assert.deepEqual(kinds(), ['netLost:100:OFFLINE']);
  assert.equal(net.defaultReads, 0, 'no check after a real loss');
  assert.equal(ext.netCoalescer.getStats().networkAvailable, false);
});

test('extension: netUnavailable before the registration completes stays offline until a real return', () => {
  const { net, ext, kinds } = extensionHarness();
  net.defaultId = 0;
  ext.registerNetworkObserver();
  const c = net.conns[0];
  c.fire('netUnavailable');
  net.defaultId = 100;
  c.registered(undefined);
  assert.deepEqual(kinds(), ['netUnavailable:0:OFFLINE']);
  c.fire('netAvailable', { netId: 100 });
  assert.deepEqual(kinds(), ['netUnavailable:0:OFFLINE', 'netAvailable:100:RESTORED']);
});

test('extension: a pending capability lookup never counts and is dropped once the check or a loss supersedes it', async () => {
  const superseded = extensionHarness();
  const lookA = deferred();
  const originalA = superseded.api.getNetCapabilities;
  superseded.api.getNetCapabilities = (h) => (h.netId === 400 ? lookA.promise : originalA(h));
  superseded.ext.registerNetworkObserver();
  const a = superseded.net.conns[0];
  a.fire('netAvailable', { netId: 400 });
  a.registered(undefined);
  assert.deepEqual(superseded.kinds(), ['netAvailable:100:HARD_SWITCH']);
  superseded.net.bearers.set(400, [NetBearType.BEARER_WIFI]);
  superseded.net.defaultId = 400;
  lookA.release({ bearerTypes: [NetBearType.BEARER_WIFI] });
  await flush();
  assert.deepEqual(superseded.kinds(), ['netAvailable:100:HARD_SWITCH'], 'the superseded lookup is dropped');

  const lost = extensionHarness();
  const lookB = deferred();
  const originalB = lost.api.getNetCapabilities;
  lost.api.getNetCapabilities = (h) => (h.netId === 400 ? lookB.promise : originalB(h));
  lost.ext.registerNetworkObserver();
  const b = lost.net.conns[0];
  b.fire('netAvailable', { netId: 400 });
  lost.net.defaultId = 0;
  b.fire('netLost', { netId: 400 });
  b.registered(undefined);
  lost.net.bearers.set(400, [NetBearType.BEARER_WIFI]);
  lost.net.defaultId = 400;
  lookB.release({ bearerTypes: [NetBearType.BEARER_WIFI] });
  await flush();
  assert.deepEqual(lost.kinds(), ['netLost:400:OFFLINE'], 'a lost network does not return from a stale answer');
  assert.equal(lost.ext.netCoalescer.getStats().networkAvailable, false);
});

test('extension: properties never suppress the registration check, and the check adds no second switch', () => {
  const noise = extensionHarness();
  noise.ext.registerNetworkObserver();
  const c = noise.net.conns[0];
  c.fire('netConnectionPropertiesChange',
    { netHandle: { netId: 900 }, connectionProperties: { interfaceName: 'tun0', dnses: [], routes: [] } });
  c.fire('netConnectionPropertiesChange',
    { netHandle: { netId: 200 }, connectionProperties: { interfaceName: 'rmnet0', dnses: [], routes: [] } });
  assert.deepEqual(noise.kinds(), []);
  c.registered(undefined);
  assert.deepEqual(noise.kinds(), ['netAvailable:100:HARD_SWITCH']);

  const base = extensionHarness();
  base.ext.registerNetworkObserver();
  const d = base.net.conns[0];
  d.fire('netConnectionPropertiesChange',
    { netHandle: { netId: 100 }, connectionProperties: { interfaceName: 'wlan0', dnses: [], routes: [] } });
  base.net.defaultReads = 0;
  d.registered(undefined);
  assert(base.net.defaultReads > 0, 'the check still ran');
  assert.deepEqual(base.kinds(), ['netConnectionPropertiesChange:100:HARD_SWITCH'], 'and found nothing new');
});

test('extension: a no-network start still invents no event, whatever noise came first', () => {
  const { net, ext, kinds } = extensionHarness();
  net.defaultId = 0;
  ext.registerNetworkObserver();
  const c = net.conns[0];
  c.fire('netAvailable', { netId: 900 });
  c.fire('netCapabilitiesChange', { netHandle: { netId: 300 }, netCap: { bearerTypes: [] } });
  const before = ext.netCoalescer.getStats();
  c.registered(undefined);
  const after = ext.netCoalescer.getStats();
  assert.deepEqual(kinds(), []);
  assert.equal(after.networkEpoch, before.networkEpoch);
  assert.equal(after.networkAvailable, before.networkAvailable, 'start-up assumption kept (see the 20:30 notes)');
});

test('extension: on re-arm with the network unchanged, noise, the real duplicate and the check add no switch', () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const old = net.conns[0];
  old.fire('netAvailable', { netId: 100 });
  old.registered({ code: 2100003 });
  ext.rearmNetworkObserverIfFailed('ui_foreground_resume');
  const c = net.conns[1];
  c.fire('netAvailable', { netId: 900 });
  c.fire('netAvailable', { netId: 100 });
  net.defaultReads = 0;
  c.registered(undefined);
  assert(net.defaultReads > 0 && net.defaultReads <= 2, 'a duplicate is not information: one bounded check');
  assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
});

test('UI: a no-network start that recovers during registration reports offline, then the network', async () => {
  const { net, svc, hooks } = uiHarness();
  net.defaultId = 0;
  svc.startNetworkMonitor();
  const c = net.conns[0];
  net.defaultId = 100;
  c.registered(undefined);
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:0', 'netAvailable:100']);
});

test('UI: a failed read or a VPN default is not "no network"; an explicit none after a failed start-up read is reported once', async () => {
  const failed = uiHarness();
  failed.net.defaultThrows = true;
  failed.svc.startNetworkMonitor();
  failed.net.conns[0].registered(undefined);
  await flush();
  assert.deepEqual(failed.hooks, []);

  const vpn = uiHarness();
  vpn.svc.startNetworkMonitor();
  vpn.net.defaultId = 900;
  vpn.net.conns[0].registered(undefined);
  await flush();
  assert.deepEqual(vpn.hooks, ['initial_default_net:100']);

  const late = uiHarness();
  late.net.defaultThrows = true;
  late.svc.startNetworkMonitor();
  late.net.defaultThrows = false;
  late.net.defaultId = 0;
  late.net.conns[0].registered(undefined);
  late.net.conns[0].registered(undefined);
  await flush();
  assert.deepEqual(late.hooks, ['initial_default_net:0']);
});

test('UI: an explicit "no default" also drops a lookup still running, even if that network shows up later', async () => {
  const { net, api, svc, hooks } = uiHarness();
  const look = deferred();
  const original = api.getNetCapabilities;
  api.getNetCapabilities = (h) => (h.netId === 400 ? look.promise : original(h));
  svc.startNetworkMonitor();
  const c = net.conns[0];
  c.fire('netAvailable', { netId: 400 });
  net.defaultId = 0;
  c.registered(undefined);
  net.bearers.set(400, [NetBearType.BEARER_WIFI]);
  net.defaultId = 400;
  look.release({ bearerTypes: [NetBearType.BEARER_WIFI] });
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:0'], 'neither the stale start-up read nor the stale lookup');
  c.fire('netAvailable', { netId: 400 });
  assert.deepEqual(hooks, ['initial_default_net:0', 'netAvailable:400']);
});

test('UI: a confirmed new default rejects an older lookup; stop and failure cancel what is still pending', async () => {
  const fresh = uiHarness();
  const look = deferred();
  const original = fresh.api.getNetCapabilities;
  fresh.api.getNetCapabilities = (h) => (h.netId === 400 ? look.promise : original(h));
  fresh.svc.startNetworkMonitor();
  const c = fresh.net.conns[0];
  await flush();
  c.fire('netAvailable', { netId: 400 });
  fresh.net.defaultId = 200;
  c.fire('netAvailable', { netId: 200 });
  fresh.net.bearers.set(400, [NetBearType.BEARER_WIFI]);
  fresh.net.defaultId = 400;
  look.release({ bearerTypes: [NetBearType.BEARER_WIFI] });
  await flush();
  assert.deepEqual(fresh.hooks, ['initial_default_net:100', 'netAvailable:200']);

  for (const end of ['stop', 'failure']) {
    const h = uiHarness();
    const pending = deferred();
    const orig = h.api.getNetCapabilities;
    h.api.getNetCapabilities = (handle) => (handle.netId === 400 ? pending.promise : orig(handle));
    h.svc.startNetworkMonitor();
    const conn = h.net.conns[0];
    conn.fire('netAvailable', { netId: 400 });
    if (end === 'stop') {
      h.svc.stopNetworkMonitor();
    } else {
      conn.registered({ code: 2100003 });
    }
    h.net.bearers.set(400, [NetBearType.BEARER_WIFI]);
    h.net.defaultId = 400;
    pending.release({ bearerTypes: [NetBearType.BEARER_WIFI] });
    await flush();
    assert.deepEqual(h.hooks, [], end);
  }
});

test('UI: an explicit "no default" after the start-up read already landed corrects it once', async () => {
  const { net, svc, hooks } = uiHarness();
  svc.startNetworkMonitor();
  const c = net.conns[0];
  await flush();
  net.defaultId = 0;
  c.registered(undefined);
  c.registered(undefined);
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:100', 'initial_default_net:0']);
  net.defaultId = 300;
  c.fire('netAvailable', { netId: 300 });
  assert.deepEqual(hooks.slice(2), ['netAvailable:300']);
});
