// The packet loop of a locked, idle session ends by itself. The real extension, recovery executor, power
// policy and native adapter run on a virtual clock; only the system APIs and the core library are synthetic.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { Script } from 'node:vm';
import { setImmediate as drain } from 'node:timers/promises';

const ETS = path.join(path.dirname(fileURLToPath(import.meta.url)), '../../app/entry/src/main/ets');
const read = (name) => readFileSync(path.join(ETS, `${name}.ets`), 'utf8');
const source = [
  'common/PrivacyConsent', 'common/ProbeModels', 'common/VpnStateReconciler', 'common/Sanitizer', 'common/RuntimeConfigHandoff',
  'common/VpnConfigRules', 'common/SplitScopeFingerprint', 'common/VpnEventProtocol', 'common/ProbeBridge',
  'common/RuntimeCommandQueue', 'core/NetworkEventCoalescer', 'core/ReconnectPolicy', 'core/RetryScheduler',
  'core/GradedRecoveryExecutor', 'core/PowerPolicyEngine', 'core/TelemetryMetrics', 'core/NativeCoreAdapter',
  'vpn/LinkFlowVpnExtensionAbility'
].map((name) => read(name)
  .replace(/^import\s+[^;]*?from\s+['"][^'"]+['"];?\s*$/gm, '')
  .replace(/^const (?:LOG_DOMAIN|LOG_TAG):[^;]+;/gm, '')
  .replace(/^export (?:default )?/gm, '')).join('\n');
const runtime = new Script(stripTypeScriptTypes(source, { mode: 'transform' }) +
  '\n;({ PrivacyConsent, ProbeBridge, LinkFlowVpnExtensionAbility, createDefaultUiControlState, createDefaultExtensionSnapshot })',
  { filename: 'core-exit-runtime.js' });
const noop = () => {};

async function session({ autoReconnect = true } = {}) {
  let now = 1_700_000_000_000;
  let nextId = 0;
  const jobs = new Map();
  const files = new Map();
  const log = [];
  const core = { id: 0, running: false, starts: 0, stops: 0, samples: 0, listener: null, cause: undefined, readable: true };
  const sys = { active: true, creates: 0, destroys: 0, screen: null, net: {} };
  const linkflowNapi = {
    setCoreExitListener(cb) { core.listener = cb; return cb !== null; },
    startCore() { core.id += 1; core.starts += 1; core.running = true; core.cause = undefined; return JSON.stringify({ ok: true, running: true, sessionId: core.id, tunFd: 9 }); },
    stopCore() { core.stops += 1; core.running = false; return JSON.stringify({ ok: true, running: false, sessionId: core.id }); },
    updatePowerMode: () => JSON.stringify({ ok: true, running: core.running, sessionId: core.id }),
    notifyNetworkChange: () => JSON.stringify({ ok: true, running: core.running, sessionId: core.id }),
    getCoreMetrics() {
      core.samples += 1;
      if (!core.readable) { throw new Error('metrics unavailable'); }
      return JSON.stringify({ sessionId: core.id, running: core.running, tunChannelAlive: core.running, uptimeMs: 1, startCount: core.starts,
        tunRxBytes: 0, tunTxBytes: 0, protectSuccess: 0, protectFailure: 0, activeConnections: 0,
        lastErrorCode: core.running ? '' : 'ERR_TUN_IO_EXITED', lastExitCause: core.cause, previousCrash: core.crash });
    }
  };
  const Support = { COMMON_EVENT_SCREEN_OFF: 'OFF', COMMON_EVENT_SCREEN_ON: 'ON', COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'PS', COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'TH' };
  const app = runtime.runInNewContext({
    Date: class extends Date { static now() { return now; } },
    setTimeout(cb, delay) { jobs.set(++nextId, { cb, due: now + delay }); return nextId; },
    clearTimeout(id) { jobs.delete(id); },
    LOG_DOMAIN: 0, LOG_TAG: 't', hilog: { info: noop, warn: noop, error: noop, debug: noop },
    VpnExtensionAbility: class {}, linkflowNapi,
    vpnExtension: {
      createVpnConnection: () => ({
        protectProcessNet: async () => {}, create: async () => { sys.creates += 1; return 9; }, destroy: async () => { sys.destroys += 1; }
      })
    },
    connection: {
      NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_ETHERNET: 3, BEARER_VPN: 4 },
      createNetConnection: () => ({ on: (name, cb) => { sys.net[name] = cb; }, register: noop, unregister: noop }),
      getDefaultNetSync: () => ({ netId: 71 }), getNetCapabilitiesSync: () => ({ bearerTypes: [1] }), getConnectionPropertiesSync: () => ({})
    },
    commonEventManager: {
      Support, createSubscriber: (_i, cb) => cb(null, {}), subscribe: (_s, cb) => { sys.screen = (event) => cb(null, { event }); },
      unsubscribe: noop, publish: noop
    },
    power: { isActive: () => sys.active, getPowerMode: () => 600 },
    thermal: { getLevel: () => 0, registerThermalLevelCallback: noop, unregisterThermalLevelCallback: noop },
    util: { TextDecoder: { create: () => ({}) } },
    fileIo: { accessSync: (k) => files.has(k), unlinkSync: (k) => files.delete(k), readTextSync: (k) => files.get(k) ?? '', createWatcher: () => ({ start: noop, stop: noop }) },
    EventLogBuffer: class {
      static buildExtensionSnapshotSignature() { return ''; }
      static buildUiControlSignature() { return ''; }
      shouldWriteSnapshot() { return true; }
      invalidateSnapshotKey() {}
      setFlushIntervalMs() {}
    }
  });
  Object.assign(app.ProbeBridge.prototype, {
    ensureDir: noop, flushPendingEvents: noop, getIoStats: () => ({}),
    writeAtomicText(k, v) { files.set(k, v); return true; }, readTextSafe: (k) => files.get(k) ?? null,
    removeSensitiveFile: (k) => files.delete(k), loadRuntimePreferences: () => null,
    appendEvent(e) { log.push(e.message); return true; }, takeRuntimeSingBoxConfig: () => '{"tag":"synthetic"}'
  });
  const context = { filesDir: 'memory', cacheDir: 'cache', abilityInfo: { bundleName: 'test' } };
  const grant = `${app.PrivacyConsent.VERSION}/00112233-4455-4677-8899-aabbccddeeff`;
  files.set(`memory/stage1_probe/${app.PrivacyConsent.FILE_NAME}`, grant);
  const bridge = new app.ProbeBridge('memory', 'ui');
  const request = { generation: 7, requestId: 'r7', privacyGrant: grant, enableSingBoxCore: true, isDryRunOnly: false, splitMode: 'ALLOW_LIST',
    splitBundleNames: ['com.huawei.hmos.browser'], mtu: 1400, isDefaultRoute: true, tunAddress: '10.88.0.2', prefixLength: 24,
    dnsAddresses: [], acceptIpv4: true, acceptIpv6: false, singBoxConfigPath: bridge.getSingBoxConfigPath(), createdAtMs: now };
  const ui = (desiredAction) => bridge.saveUiControlState({ ...app.createDefaultUiControlState(), generation: 7, requestId: 'r7', desiredAction,
    authorizationGranted: true, connectionStateMirror: 'CONNECTED', phase: 'TUN_PROBE_ACTIVE', updatedAtMs: now });
  bridge.saveRequest(request);
  ui('START');
  const ext = Object.assign(new app.LinkFlowVpnExtensionAbility(), {
    context, publishStateEvent: noop, recordEvent(_d, _l, _c, message) { log.push(message); }
  });
  // The tunnel comes up through the shared state below; setup itself has its own suites.
  ext.initializeProbeTunnel = async function setup(_want, _req, gen, op = 0) {
    this.vpnConnection = { destroy: async () => { sys.destroys += 1; } };
    this.currentTunFd = await Promise.resolve(9);
    sys.creates += 1;
    this.activeSingBoxConfigJson = '{"tag":"synthetic"}';
    const started = JSON.parse(linkflowNapi.startCore());
    this.coreRunning = true;
    this.expectedCoreSessionId = started.sessionId;
    this.reevaluateExtensionPowerPolicy(op > 0 ? 'tunnel_rebuilt' : 'session_started', 0, 'ready');
  };
  ext.onCreate({ bundleName: 'test' });
  ext.autoReconnectEnabled = autoReconnect;
  ext.recoveryExecutor.setAutoReconnectEnabled(autoReconnect);
  await drain();
  const advance = async (ms) => {
    const end = now + ms;
    for (;;) {
      let id = 0; let due = Infinity;
      for (const [k, j] of jobs) { if (j.due <= end && j.due < due) { id = k; due = j.due; } }
      if (id === 0) { break; }
      const { cb } = jobs.get(id);
      jobs.delete(id);
      now = Math.max(now, due);
      cb();
      await drain();
    }
    now = end;
  };
  // What the bridge delivers: the core is already down when its event reaches the ArkTS thread.
  const die = (cause = 'backend', id = core.id) => { if (id === core.id) { core.running = false; core.cause = cause; } core.listener?.(id); };
  const revoke = () => files.set(`memory/stage1_probe/${app.PrivacyConsent.FILE_NAME}`, 'withdrawn');
  const writes = () => [...files.values()].join('|');
  // A second start of the ability in the same process, before the system delivers the first one's onDestroy.
  const successor = async () => {
    bridge.saveRequest({ ...request, generation: 8, requestId: 'r8' });
    bridge.saveUiControlState({ ...app.createDefaultUiControlState(), generation: 8, requestId: 'r8', desiredAction: 'START',
      authorizationGranted: true, connectionStateMirror: 'CONNECTED', phase: 'TUN_PROBE_ACTIVE', updatedAtMs: now });
    const next = Object.assign(new app.LinkFlowVpnExtensionAbility(), { context, publishStateEvent: noop,
      recordEvent(_d, _l, _c, message) { log.push(message); } });
    next.initializeProbeTunnel = ext.initializeProbeTunnel;
    next.onCreate({ bundleName: 'test' });
    await drain();
    return next;
  };
  const net = (name, arg) => sys.net[name](arg);
  const lock = async () => { sys.active = false; sys.screen('OFF'); await advance(3_600_000); };
  return { revoke, writes, successor, net, ext, core, sys, jobs, log, advance, die, lock, ui, snap: () => bridge.loadExtensionSnapshot() };
}

test('a locked, idle session that loses its packet loop recovers without an unlock', async () => {
  const s = await session();
  await s.lock();
  assert.equal(s.snap().connectionStateMirror, 'CONNECTED');
  assert.equal(s.jobs.size, 0, 'idle keeps no timer that could have noticed');
  const samples = s.core.samples;
  s.die('device');
  assert.equal(s.snap().connectionStateMirror, 'RETRYING', 'the saved state stops claiming a connection at once');
  assert.ok(s.log.some((m) => /core_exit_announced cause=device screen=false/.test(m)), 'the cause is on record');
  await s.advance(10_000);
  assert.equal(s.core.starts, 2, 'one bounded core restart on the same tunnel');
  assert.equal(s.sys.creates, 1, 'the VPN itself was not rebuilt');
  assert.equal(s.core.running, true);
  assert.equal(s.snap().connectionStateMirror, 'CONNECTED');
  assert.ok(s.core.samples - samples < 8, `${s.core.samples - samples} samples for one recovery`);
  await s.advance(8 * 3_600_000);
  assert.equal(s.core.starts, 2);
  assert.equal(s.jobs.size, 0, 'recovery leaves no timer behind');
});

test('repeated exits stay bounded: restarts, one rebuild, then a clear failure and silence', async () => {
  const s = await session();
  await s.lock();
  for (let i = 0; i < 40 && s.snap().connectionStateMirror !== 'FAILED'; i++) {
    s.die('backend');
    await s.advance(60_000);
  }
  assert.equal(s.snap().connectionStateMirror, 'FAILED');
  assert.ok(s.core.starts <= 5 && s.sys.creates <= 2, `starts=${s.core.starts} creates=${s.sys.creates}`);
  const starts = s.core.starts;
  await s.advance(8 * 3_600_000);
  assert.equal(s.core.starts, starts, 'no retry storm overnight');
  assert.equal(s.jobs.size, 0);
});

test('a stop the user already made is never undone by a late exit event', async () => {
  const s = await session();
  await s.lock();
  s.ui('STOP');
  s.die('eof');
  await s.advance(3_600_000);
  assert.equal(s.core.starts, 1, 'no restart against the user');
  assert.equal(s.sys.creates, 1);
  s.ext.onDestroy();
  assert.equal(s.core.listener, null, 'the listener goes with the extension');
  s.die('eof');
  await s.advance(3_600_000);
  assert.deepEqual([s.core.starts, s.sys.creates], [1, 1]);
});

test('events of another core session, or after a deliberate restart, change nothing', async () => {
  const s = await session();
  await s.lock();
  s.core.listener(s.core.id + 5);
  s.core.listener(0);
  assert.equal(s.snap().connectionStateMirror, 'CONNECTED');
  // A stale announcement for a session that is in fact alive is settled by the sample, not by the event.
  s.core.listener(s.core.id);
  await s.advance(60_000);
  assert.equal(s.core.starts, 1);
  assert.equal(s.snap().connectionStateMirror, 'CONNECTED');
});

test('with automatic reconnect off, the exit is shown and nothing restarts', async () => {
  const s = await session({ autoReconnect: false });
  await s.lock();
  s.die('device');
  assert.notEqual(s.snap().connectionStateMirror, 'CONNECTED');
  assert.equal(s.snap().coreErrorCode, 'ERR_TUN_IO_EXITED');
  await s.advance(3_600_000);
  assert.equal(s.core.starts, 1);
});

test('an unknown cause is never copied into the log', async () => {
  const s = await session();
  await s.lock();
  s.die('203.0.113.9 example.test');
  assert.ok(s.log.some((m) => /core_exit_announced cause=unknown/.test(m)));
  assert.ok(!s.log.some((m) => /203\.0\.113\.9|example\.test/.test(m)));
});

for (const cause of ['descriptor', 'eof']) {
  test(`a tunnel the system took away (${cause}) is never brought back by itself`, async () => {
    // Settings, another VPN or a system policy removed it, and onDestroy may come late or not at all.
    const s = await session();
    await s.lock();
    s.die(cause);
    assert.equal(s.snap().connectionStateMirror, 'FAILED', 'no claim of a connection, and no claim of a retry');
    assert.equal(s.snap().coreErrorCode, 'ERR_TUN_REMOVED');
    await s.advance(8 * 3_600_000);
    assert.deepEqual([s.core.starts, s.sys.creates], [1, 1], 'neither the core nor the VPN is started again');
    assert.equal(s.jobs.size, 0);
    assert.equal(s.sys.destroys, 1, 'our own handle is released once');
    s.ext.onDestroy();
    await drain();
    assert.equal(s.sys.destroys, 1);
  });
}

test('withdrawn consent: a late exit event writes, logs and starts nothing', async () => {
  const s = await session();
  await s.lock();
  s.revoke();
  const before = [s.writes(), s.log.length, s.core.samples];
  s.die('backend');
  await s.advance(3_600_000);
  assert.deepEqual([s.writes(), s.log.length, s.core.samples], before);
  assert.deepEqual([s.core.starts, s.sys.creates], [1, 1]);
});

test('an announced exit whose metrics cannot be read does not stay connected', async () => {
  const s = await session();
  await s.lock();
  s.core.readable = false;
  s.die('backend');
  await s.advance(60_000);
  assert.notEqual(s.snap().connectionStateMirror, 'CONNECTED');
  assert.ok(s.core.starts <= 2);
});

test('a stop that lands between the exit and its restart wins', async () => {
  for (const viaDestroy of [false, true]) {
    const s = await session();
    await s.lock();
    s.die('backend');
    assert.equal(s.snap().connectionStateMirror, 'RETRYING');
    s.ui('STOP');
    if (viaDestroy) { s.ext.onDestroy(); }
    await s.advance(3_600_000);
    assert.deepEqual([s.core.starts, s.sys.creates], [1, 1], `onDestroy delivered: ${viaDestroy}`);
    assert.equal(s.jobs.size, 0);
  }
});

test('an exit while offline waits for a network and then restarts once', async () => {
  const s = await session();
  await s.lock();
  s.net('netLost', { netId: 71 });
  s.net('netUnavailable');
  s.die('backend');
  await s.advance(3_600_000);
  assert.equal(s.core.starts, 1, 'nothing is tried without a network');
  s.net('netAvailable', { netId: 71 });
  await s.advance(60_000);
  assert.equal(s.core.starts, 2);
  await s.advance(3_600_000);
  assert.equal(s.core.starts, 2);
});

test('the late onDestroy of a replaced extension leaves its successor alone', async () => {
  const s = await session();
  await s.lock();
  const next = await s.successor();
  assert.equal(s.core.starts, 2);
  const stops = s.core.stops;
  s.ext.onDestroy();
  await drain();
  assert.equal(s.core.stops, stops, 'the running core belongs to the successor');
  assert.equal(s.core.running, true);
  assert.notEqual(s.core.listener, null, 'and so does the exit listener');
  s.die('backend');
  await s.advance(10_000);
  assert.equal(s.core.starts, 3, 'the successor still notices its own exit');
  next.onDestroy();
  assert.equal(s.core.listener, null);
  assert.equal(s.core.running, false);
});

test('an earlier process that ended in a core crash is recorded once, by class only', async () => {
  const s = await session();
  s.core.crash = 'index_out_of_range at stack.(*PacketBuffer).DecRef < tcp.(*sender).sendData';
  await s.lock();
  s.sys.active = true; s.sys.screen('ON');
  s.sys.active = false; s.sys.screen('OFF');
  await s.advance(60_000);
  assert.equal(s.log.filter((m) => /previous VPN process ended in a core crash: index_out_of_range at stack/.test(m)).length, 1);
  const odd = await session();
  odd.core.crash = 'panic: dial 203.0.113.9:443 "secret"';
  await odd.lock();
  assert.ok(!odd.log.some((m) => /203\.0|secret/.test(m)));
});

test('network events without their data are skipped instead of ending the process', async () => {
  const s = await session();
  await s.lock();
  const handle = { netId: 71 };
  for (const [name, ...payloads] of [
    ['netAvailable', undefined, null, {}],
    ['netCapabilitiesChange', undefined, null, {}, { netHandle: handle }, { netHandle: handle, netCap: {} }, { netCap: { bearerTypes: [1] } }],
    ['netConnectionPropertiesChange', undefined, null, {}, { netHandle: handle },
      { netHandle: handle, connectionProperties: { dnses: [null, {}], routes: [null, undefined], linkAddresses: null } }],
    ['netLost', undefined, null]
  ]) {
    for (const payload of payloads) {
      assert.doesNotThrow(() => s.net(name, payload), `${name} ${JSON.stringify(payload)}`);
    }
  }
  assert.equal(s.snap().connectionStateMirror, 'CONNECTED');
  assert.equal(s.core.starts, 1);
  s.net('netLost', handle);
  s.net('netAvailable', { netId: 72 });
  assert.equal(s.core.starts, 1, 'real events are still handled in place');
});
