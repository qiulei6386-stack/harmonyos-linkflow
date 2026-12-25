// What the VPN extension process keeps while nobody looks at it, and what survives when the system removes it.
// The extension, its startup, bridge, recovery executor and power policy are the real sources, one VM per process.
// The clock, the disk, the system APIs and the core library are synthetic: no phone, network, node or key is used.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, Script } from 'node:vm';
import { setImmediate as drain } from 'node:timers/promises';

const ETS = path.join(path.dirname(fileURLToPath(import.meta.url)), '../../app/entry/src/main/ets');
const EXTENSION = 'vpn/LinkFlowVpnExtensionAbility';
const IMPORT = /^import\s+(?:(\w+)|(\{[^}]*\}))\s+from\s+['"]([^'"]+)['"];?[ \t]*$/gm;
const plain = (value) => JSON.parse(JSON.stringify(value));

// Follows run-time imports only, as the ArkTS loader does: type-only imports are erased by the compiler.
const compiled = new Map();
function compile(id) {
  if (compiled.has(id)) { return compiled.get(id); }
  const source = readFileSync(path.join(ETS, `${id}.ets`), 'utf8');
  const deps = [];
  const names = [];
  const body = stripTypeScriptTypes(source, { mode: 'transform' })
    .replace(IMPORT, (_all, whole, some, from) => {
      if (!from.startsWith('.')) { return `const ${whole ?? some} = ${whole ? `kit.${whole}` : 'kit'};`; }
      const dep = path.posix.join(path.posix.dirname(id), from);
      deps.push(dep);
      return `const ${some} = load('${dep}');`;
    })
    .replace(/^export\s+(?:default\s+)?((?:async\s+)?(?:class|function|const|let|var|enum)\s+(\w+))/gm, (_all, decl, name) => {
      names.push(name);
      return decl;
    });
  assert.doesNotMatch(body, /^(?:import|export)\s/m, `unsupported module syntax in ${id}`);
  const unit = { deps, chars: source.length, script: new Script(`((kit, load) => {${body}\nreturn { ${names.join(', ')} };})`, { filename: `${id}.ets` }) };
  compiled.set(id, unit);
  return unit;
}
function closure(entry) {
  const seen = new Set();
  const visit = (id) => { if (!seen.has(id)) { seen.add(id); compile(id).deps.forEach(visit); } };
  visit(entry);
  return [...seen].sort();
}
function runtime(kit, globals = {}) {
  const context = createContext({ ...globals });
  const loaded = new Map();
  const load = (id) => {
    if (!loaded.has(id)) { loaded.set(id, compile(id).script.runInContext(context)(kit, load)); }
    return loaded.get(id);
  };
  return load;
}

const noop = () => {};
const tun = (mtu = 1400, address = ['10.88.0.2/24']) => JSON.stringify({ marker: 'SYNTHETIC-NODE', inbounds: [{ type: 'tun', address, mtu }] });

// One phone: the disk and the clock outlive every process.
function phone() {
  const files = new Map();
  const p = { now: 1_700_000_000_000, files, log: [], writes: 0, creates: 0, destroys: 0, starts: 0, screen: true, createError: null, startError: '', readable: true, current: null };

  p.boot = () => {
    const jobs = new Map();
    let nextId = 0;
    const observers = { net: new Set(), events: new Set(), thermal: null, memory: new Map() };
    const core = { id: 0, running: false, listener: null, notified: 0 };
    const kit = {
      BusinessError: class {}, VpnExtensionAbility: class {}, AbilityConstant: { MemoryLevel: {} },
      hilog: { info: noop, warn: noop, error: noop, debug: noop },
      linkflowNapi: {
        setCoreExitListener(cb) { core.listener = cb; return cb !== null; },
        startCore() {
          p.starts += 1;
          if (p.startError) { return JSON.stringify({ ok: false, running: false, errorCode: p.startError, errorMessage: 'synthetic' }); }
          core.id += 1; core.running = true;
          return JSON.stringify({ ok: true, running: true, sessionId: core.id, tunFd: 9 });
        },
        stopCore() { core.running = false; return JSON.stringify({ ok: true, running: false, sessionId: core.id }); },
        updatePowerMode: () => JSON.stringify({ ok: true, running: core.running, sessionId: core.id }),
        notifyNetworkChange() { core.notified += 1; return JSON.stringify({ ok: true, running: core.running, sessionId: core.id }); },
        getCoreMetrics: () => !p.readable ? '' : JSON.stringify({ sessionId: core.id, running: core.running, tunChannelAlive: core.running, uptimeMs: 1,
          startCount: p.starts, tunRxBytes: 0, tunTxBytes: 0, protectSuccess: 0, protectFailure: 0, activeConnections: 0,
          lastErrorCode: core.running ? '' : 'ERR_TUN_IO_EXITED', lastExitCause: core.running ? undefined : 'backend' })
      },
      vpnExtension: { createVpnConnection: () => ({
        protectProcessNet: async () => {},
        create: async () => { p.creates += 1; if (p.createError) { throw p.createError; } return 9; },
        destroy: async () => { p.destroys += 1; if (p.destroyWait) { await p.destroyWait; } }
      }) },
      connection: {
        NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_ETHERNET: 3, BEARER_VPN: 4 },
        createNetConnection() {
          const on = {};
          return { on: (name, cb) => { on[name] = cb; }, register(cb) { observers.net.add(on); cb(); }, unregister(cb) { observers.net.delete(on); cb?.(); } };
        },
        getDefaultNetSync: () => ({ netId: 71 }), getNetCapabilitiesSync: () => ({ bearerTypes: [1] }), getConnectionPropertiesSync: () => ({})
      },
      commonEventManager: {
        Support: { COMMON_EVENT_SCREEN_OFF: 'OFF', COMMON_EVENT_SCREEN_ON: 'ON', COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'PS', COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'TH' },
        createSubscriber: (_info, cb) => cb(null, {}),
        subscribe(sub, cb) { sub.cb = cb; observers.events.add(sub); }, unsubscribe(sub) { observers.events.delete(sub); }, publish: noop
      },
      power: { isActive: () => p.screen, getPowerMode: () => 600 },
      thermal: { getLevel: () => 0, registerThermalLevelCallback(cb) { observers.thermal = cb; }, unregisterThermalLevelCallback() { observers.thermal = null; } },
      util: { TextDecoder: { create: () => ({}) } },
      fileIo: { accessSync: (k) => files.has(k), unlinkSync: (k) => files.delete(k), readTextSync: (k) => files.get(k) ?? '', createWatcher: () => ({ start: noop, stop: noop }) }
    };
    const load = runtime(kit, {
      Date: class extends Date { static now() { return p.now; } },
      setTimeout(cb, delay) { jobs.set(++nextId, { cb, due: p.now + delay }); return nextId; }, clearTimeout(id) { jobs.delete(id); }
    });
    const { ProbeBridge } = load('common/ProbeBridge');
    Object.assign(ProbeBridge.prototype, {
      ensureDir: noop, flushPendingEvents: noop, readTextSafe: (k) => files.get(k) ?? null, removeSensitiveFile: (k) => { files.delete(k); },
      writeAtomicText(k, v) { p.writes += 1; files.set(k, v); return true; }, appendEvent(e) { p.log.push(e.message); return true; }
    });
    const { LinkFlowVpnExtensionAbility: Ability } = load(EXTENSION);
    const context = { filesDir: 'memory', cacheDir: 'cache', abilityInfo: { bundleName: 'test.linkflow.client' },
      getApplicationContext: () => ({ on(_type, cb) { const id = ++nextId; observers.memory.set(id, cb); return id; }, async off(_type, id) { observers.memory.delete(id); } }) };
    const proc = { jobs, observers, core, load, ext: null, bridge: new ProbeBridge('memory', 'ui') };
    proc.create = async (parameters) => {
      proc.ext = Object.assign(new Ability(), { context });
      proc.ext.onCreate({ bundleName: 'test.linkflow.client', parameters });
      for (let i = 0; i < 6; i++) { await drain(); }
    };
    // Only what is still registered can wake the process.
    proc.wakes = 0;
    proc.network = (name, value) => { for (const on of [...observers.net]) { proc.wakes += 1; on[name](value); } };
    proc.system = (event) => { for (const sub of [...observers.events]) { proc.wakes += 1; sub.cb(null, { event }); } };
    proc.watching = () => [observers.net.size, observers.events.size, observers.thermal === null ? 0 : 1, observers.memory.size];
    proc.exit = () => { core.running = false; core.listener?.(core.id); };
    p.current = proc;
    return proc;
  };
  p.advance = async (ms) => {
    const end = p.now + ms;
    for (;;) {
      const jobs = p.current?.jobs ?? new Map();
      const due = [...jobs].filter(([, job]) => job.due <= end).sort((a, b) => a[1].due - b[1].due)[0];
      if (due === undefined) { break; }
      jobs.delete(due[0]);
      p.now = Math.max(p.now, due[1].due);
      due[1].cb();
      for (let i = 0; i < 6; i++) { await drain(); }
    }
    p.now = end;
  };
  p.lock = () => { p.screen = false; p.current.system('OFF'); };
  // LowMemoryKill: memory, timers and callbacks are gone at once. No onDestroy, no last write.
  p.kill = () => { p.current = null; };
  p.snap = (proc = p.current) => proc.bridge.loadExtensionSnapshot();
  return p;
}

// What the UI leaves on disk before it asks the system to start the extension.
function stage(p, generation, { config = tun(), autoReconnect = true, ...fields } = {}) {
  const { bridge, load } = p.current;
  const M = load('common/ProbeModels');
  const { PrivacyConsent } = load('common/PrivacyConsent');
  const grant = `${PrivacyConsent.VERSION}/00112233-4455-4677-8899-aabbccddeeff`;
  p.files.set(`memory/stage1_probe/${PrivacyConsent.FILE_NAME}`, grant);
  const requestId = `r${generation}`;
  const request = { generation, requestId, privacyGrant: grant, enableSingBoxCore: true, isDryRunOnly: false, isProbeSession: false, splitMode: 'ALLOW_LIST',
    splitBundleNames: ['com.huawei.hmos.browser'], includeSelfInSplit: false, mtu: 1400, isDefaultRoute: true, tunAddress: '10.88.0.2',
    prefixLength: 24, dnsAddresses: [], acceptIpv4: true, acceptIpv6: false, autoReconnectEnabled: autoReconnect,
    singBoxConfigPath: bridge.saveSingBoxConfig(config), createdAtMs: p.now, ...fields };
  bridge.saveRequest(request);
  p.intent = (desiredAction, gen = generation) => bridge.saveUiControlState({ ...M.createDefaultUiControlState(), generation: gen, requestId, desiredAction,
    authorizationGranted: true, connectionStateMirror: 'CONNECTING', phase: 'REQUESTING_AUTH', updatedAtMs: p.now });
  p.intent('START');
  return { probeGeneration: generation, probeRequestId: requestId };
}
async function connect(p, generation = 7, options = {}) {
  const proc = p.boot();
  await proc.create(stage(p, generation, options));
  proc.ext.autoReconnectEnabled = options.autoReconnect !== false;
  proc.ext.recoveryExecutor.setAutoReconnectEnabled(proc.ext.autoReconnectEnabled);
  return proc;
}
async function failForGood(p, proc) {
  for (let i = 0; i < 40 && proc.ext.recoveryExecutor.getStats().episodeStage !== 'TERMINAL_FAILURE'; i++) {
    proc.exit();
    await p.advance(60_000);
  }
  assert.equal(proc.ext.recoveryExecutor.getStats().episodeStage, 'TERMINAL_FAILURE');
}
async function busyNight(p, proc) {
  for (let i = 0; i < 60; i++) {
    proc.network('netLost', { netId: 71 });
    await p.advance(20_000);
    proc.network('netAvailable', { netId: 71 });
    proc.system(i % 2 ? 'OFF' : 'ON');
    await p.advance(400_000);
  }
}

test('the extension process loads only the modules it needs', () => {
  const modules = closure(EXTENSION);
  assert.deepEqual(modules, [
    'common/EventLogBuffer', 'common/PrivacyConsent', 'common/ProbeBridge', 'common/ProbeModels', 'common/RuntimeCommandQueue',
    'common/RuntimeConfigHandoff', 'common/Sanitizer', 'common/SplitScopeFingerprint', 'common/VpnConfigRules', 'common/VpnEventProtocol',
    'common/VpnStateReconciler', 'core/CatalogBundleNames', 'core/GradedRecoveryExecutor', 'core/NativeCoreAdapter',
    'core/NetworkEventCoalescer', 'core/PowerPolicyEngine', 'core/RetryScheduler', 'core/TelemetryMetrics', 'services/KeepTraffic', EXTENSION
  ], 'a new import here stays in memory for as long as the VPN runs: add it on purpose only');
  const own = compile(EXTENSION).chars;
  const others = modules.reduce((sum, id) => sum + compile(id).chars, 0) - own;
  assert.ok(others < 300_000, `imported source is ${others} characters`);
});

test('the bundle list of the extension is exactly the catalog of the UI', { skip: !existsSync(path.join(ETS, 'core/CatalogBundleNames.ets')) && 'list not split out yet' }, () => {
  const load = runtime({});
  const { AppSearchEngine } = load('core/AppSearchEngine');
  const { CatalogBundleNames } = load('core/CatalogBundleNames');
  const catalog = plain([...AppSearchEngine.getCatalogKnownBundleSet()]).sort();
  assert.deepEqual(plain(CatalogBundleNames.list()), catalog);
  assert.ok(catalog.length > 100);
  for (const name of [...catalog, ` ${catalog[0]} `, catalog[0].toUpperCase(), `${catalog[0]}.x`, '', ' ', 'com.unknown.app', 'constructor', '__proto__']) {
    assert.equal(CatalogBundleNames.isKnown(name), AppSearchEngine.isKnownCatalogBundleName(name), name);
  }
  CatalogBundleNames.list().push('com.unknown.app');
  assert.equal(CatalogBundleNames.isKnown('com.unknown.app'), false, 'callers cannot widen the list');
});

test('the parity checks keep their results for the profile builder', () => {
  const { ProfileConfigManager: P } = runtime({})('core/ProfileConfigManager');
  const v6 = ['10.88.0.2/24', 'fd00::2/64'];
  for (const [mtu, config, error] of [
    [1400, tun(), null], [1400, tun(1500), 'MTU mismatch: VpnConfig mtu=1400 != sing-box tun mtu=1500'], [575, tun(575), 'VpnConfig MTU=575 out of [576, 1500]'],
    [1400, '{', 'Invalid JSON syntax during MTU parity check'], [1400, '{}', 'Missing tun inbound during MTU parity check'],
    [1400, '{"inbounds":[{"type":"mixed","mtu":1400}]}', 'No tun inbound found in sing-box config during MTU parity check']
  ]) {
    assert.deepEqual(plain(P.validateMtuAlignment(mtu, config)), { valid: error === null, errors: error === null ? [] : [error], warnings: [] });
  }
  for (const [accept, config, valid] of [[false, tun(), true], [true, tun(1400, v6), true], [true, tun(), false], [false, tun(1400, v6), false], [false, '{', false]]) {
    const result = P.validateIpv6Alignment(accept, config);
    assert.equal(result.valid, valid);
    assert.equal(result.errors.length, valid ? 0 : 1);
  }
});

test('the extension itself still refuses unknown applications and a mismatched tunnel', async () => {
  const p = phone();
  await connect(p, 7, { splitBundleNames: ['com.huawei.hmos.browser', 'com.unknown.app'], enforceCatalogPresetBundlesOnly: true, scopeExpansionConfirmed: true });
  assert.deepEqual([p.creates, p.starts, p.snap().connectionStateMirror], [0, 0, 'FAILED']);
  assert.match(p.snap().lastErrorMessage, /非目录收录的应用标识（com\.unknown\.app）/);
  for (const [fields, code] of [[{ config: tun(1500) }, 'ERR_MTU_MISMATCH'], [{ config: tun(1400, ['10.88.0.2/24', 'fd00::2/64']) }, 'ERR_IPV6_MISMATCH']]) {
    const q = phone();
    await connect(q, 7, fields);
    assert.deepEqual([q.creates, q.destroys, q.starts, q.snap().coreErrorCode], [1, 1, 0, code]);
  }
  const ok = phone();
  await connect(ok, 7, { enforceCatalogPresetBundlesOnly: true });
  assert.deepEqual([ok.creates, ok.starts, ok.snap().connectionStateMirror], [1, 1, 'CONNECTED']);
});

test('after a final failure the process holds no node configuration and nothing wakes it', async (t) => {
  const p = phone();
  const proc = await connect(p);
  assert.deepEqual(proc.watching(), [1, 1, 1, 1]);
  assert.match(proc.ext.activeSingBoxConfigJson, /SYNTHETIC-NODE/);
  p.lock();
  await failForGood(p, proc);
  const failed = p.snap();
  assert.equal(failed.connectionStateMirror, 'FAILED');
  const before = { writes: p.writes, log: p.log.length, starts: p.starts, creates: p.creates };
  proc.wakes = 0;
  await busyNight(p, proc);
  t.diagnostic(`one night after the failure: ${proc.wakes} wakes, ${p.writes - before.writes} file writes, ${p.log.length - before.log} log lines`);
  assert.deepEqual({ wakes: proc.wakes, writes: p.writes - before.writes, log: p.log.length - before.log }, { wakes: 0, writes: 0, log: 0 });
  assert.equal(proc.ext.activeSingBoxConfigJson, '', 'the node configuration left memory');
  assert.deepEqual(proc.watching(), [0, 0, 0, 0]);
  assert.equal(proc.jobs.size, 0);
  assert.deepEqual(p.snap(), failed, 'the failure stays exactly as it was reported');
  assert.deepEqual([p.starts, p.creates], [before.starts, before.creates], 'nothing reconnects by itself');
});

test('after the release: a late recovery request is refused, a stop and a new start work', async () => {
  const p = phone();
  const proc = await connect(p);
  await failForGood(p, proc);
  const failed = p.snap();
  const starts = p.starts;
  // ERR_CONFIG_MISSING would tell the UI that the system restarted the extension, and make it reconnect.
  const late = proc.ext.recoveryExecutor.reportFault(7, 'late', 'FAKE_CONNECTION', 'late_request', 'LEVEL_3_TUN_REBUILD');
  await p.advance(600_000);
  assert.equal(late.scheduled, false);
  assert.deepEqual([p.starts, p.snap().coreErrorCode], [starts, failed.coreErrorCode]);
  // Opening and leaving the app afterwards brings no observer or timer back.
  for (const reason of ['ui_foreground_resume', 'ui_hidden']) { proc.ext.reevaluateExtensionPowerPolicy(reason); }
  assert.deepEqual([proc.watching(), proc.jobs.size], [[0, 0, 0, 0], 0]);
  p.intent('STOP', 8);
  proc.ext.onDestroy();
  await drain();
  assert.equal(p.snap().lifecycleState, 'DESTROYED');
  await proc.create(stage(p, 9));
  assert.deepEqual([p.snap().generation, p.snap().connectionStateMirror], [9, 'CONNECTED']);
  assert.deepEqual(proc.watching(), [1, 1, 1, 1]);
});

// A recovery command from this generation can arrive after create() has already failed.
function delayedRecovery(p, proc) {
  proc.ext.processSingleUiRuntimeCommand({
    generation: 7, seq: 12, uiInstanceId: 'delayed', updatedAtMs: p.now, action: 'TRIGGER_GRADED_RECOVERY'
  }, true);
  return proc.ext.recentCommandReceipts.at(-1).outcome;
}

test('first authorization refusal releases the configuration and observers until an explicit new start', async () => {
  const p = phone();
  p.createError = Object.assign(new Error('denied'), { code: 2203001 });
  const proc = await connect(p);
  const denied = p.snap();
  assert.deepEqual([denied.connectionStateMirror, denied.lastErrorCode], ['ACTION_REQUIRED', 2203001]);
  await busyNight(p, proc);
  assert.equal(proc.wakes, 0);
  assert.deepEqual(proc.watching(), [0, 0, 0, 0]);
  assert.equal(proc.ext.activeSingBoxConfigJson, '');
  assert.deepEqual(p.snap(), denied);
  assert.deepEqual([p.creates, p.destroys, p.starts], [1, 1, 0]);

  p.createError = null;
  await proc.create(stage(p, 8));
  assert.deepEqual([p.snap().generation, p.snap().connectionStateMirror], [8, 'CONNECTED']);
  assert.deepEqual(proc.watching(), [1, 1, 1, 1]);
  proc.ext.releaseEndedSession(7);
  assert.match(proc.ext.activeSingBoxConfigJson, /SYNTHETIC-NODE/);
  assert.deepEqual(proc.watching(), [1, 1, 1, 1]);
});

test('a delayed recovery command after first authorization refusal cannot retry create()', async () => {
  const p = phone();
  p.createError = Object.assign(new Error('denied'), { code: 2203001 });
  const proc = await connect(p);
  p.createError = null; // A second create would succeed if the stale command were allowed through.
  const receipt = delayedRecovery(p, proc);
  await p.advance(120_000);
  assert.deepEqual([receipt, p.creates, p.starts, p.snap().connectionStateMirror], ['rejected', 1, 0, 'ACTION_REQUIRED']);
  assert.equal(proc.ext.recoveryExecutor.getStats().authorizationValid, false);
});

test('the initial refusal cancels recovery before asynchronous handle cleanup returns', async () => {
  const p = phone();
  const pending = Promise.withResolvers();
  p.destroyWait = pending.promise;
  p.createError = Object.assign(new Error('denied'), { code: 2203001 });
  const proc = await connect(p);
  assert.equal(p.destroys, 1);
  const receipt = delayedRecovery(p, proc);
  pending.resolve();
  await drain();
  assert.equal(receipt, 'rejected');
  assert.deepEqual([p.creates, p.starts, p.snap().connectionStateMirror], [1, 0, 'ACTION_REQUIRED']);
});

test('transient VPN service unavailability keeps the initial session eligible for recovery', async () => {
  const p = phone();
  p.createError = Object.assign(new Error('unavailable'), { code: 2200002 });
  const proc = await connect(p);
  assert.deepEqual([p.snap().connectionStateMirror, p.snap().lastErrorCode], ['FAILED', 2200002]);
  assert.match(proc.ext.activeSingBoxConfigJson, /SYNTHETIC-NODE/);
  assert.deepEqual(proc.watching(), [1, 1, 1, 1]);
  p.createError = null;
  assert.equal(delayedRecovery(p, proc), 'accepted');
  await p.advance(120_000);
  assert.deepEqual([p.creates, p.starts, p.snap().connectionStateMirror], [2, 1, 'CONNECTED']);
});

test('a refused authorization during a rebuild is shown, kept and holds nothing', async () => {
  const p = phone();
  const proc = await connect(p);
  p.createError = Object.assign(new Error('denied'), { code: 2203001 });
  proc.ext.recoveryExecutor.reportFault(7, 'x', 'ERR_TUN_LOST', 'synthetic', 'LEVEL_3_TUN_REBUILD');
  await p.advance(120_000);
  assert.deepEqual([p.snap().connectionStateMirror, p.snap().lastErrorCode], ['ACTION_REQUIRED', 2203001]);
  const creates = p.creates;
  await busyNight(p, proc);
  assert.deepEqual([p.creates, p.snap().connectionStateMirror], [creates, 'ACTION_REQUIRED']);
  assert.equal(proc.ext.activeSingBoxConfigJson, '');
  assert.deepEqual(proc.watching(), [0, 0, 0, 0]);
});

test('a start that cannot be confirmed ends at once and holds nothing', async () => {
  const p = phone();
  p.readable = false;
  const proc = await connect(p);
  assert.deepEqual([p.snap().connectionStateMirror, p.snap().coreErrorCode], ['FAILED', 'ERR_CORE_STATUS_UNAVAILABLE']);
  assert.deepEqual([p.creates, p.destroys, proc.core.running], [1, 1, false]);
  assert.deepEqual([proc.ext.activeSingBoxConfigJson, proc.watching()], ['', [0, 0, 0, 0]]);
});

test('every session that can still recover keeps its configuration and observers', async (t) => {
  await t.test('connected and locked', async () => {
    const p = phone();
    const proc = await connect(p);
    p.lock();
    await p.advance(8 * 3_600_000);
    assert.deepEqual(proc.watching(), [1, 1, 1, 1]);
    assert.match(proc.ext.activeSingBoxConfigJson, /SYNTHETIC-NODE/);
  });
  await t.test('paused offline, then the network returns', async () => {
    const p = phone();
    const proc = await connect(p);
    p.lock();
    proc.network('netLost', { netId: 71 });
    proc.exit();
    await p.advance(3_600_000);
    assert.match(proc.ext.activeSingBoxConfigJson, /SYNTHETIC-NODE/);
    assert.deepEqual([proc.watching(), p.starts], [[1, 1, 1, 1], 1]);
    proc.network('netAvailable', { netId: 71 });
    await p.advance(60_000);
    assert.deepEqual([p.starts, p.snap().connectionStateMirror], [2, 'CONNECTED']);
  });
  await t.test('automatic reconnect off, later switched on by the user', async () => {
    const p = phone();
    const proc = await connect(p, 7, { autoReconnect: false });
    proc.exit();
    await p.advance(3_600_000);
    assert.notEqual(p.snap().connectionStateMirror, 'CONNECTED');
    assert.equal(p.starts, 1, 'the choice is respected');
    assert.match(proc.ext.activeSingBoxConfigJson, /SYNTHETIC-NODE/);
    proc.ext.autoReconnectEnabled = true;
    proc.ext.recoveryExecutor.setAutoReconnectEnabled(true);
    proc.ext.recoveryExecutor.reportFault(7, 'user', 'FAKE_CONNECTION', 'ui_triggered_recovery', 'LEVEL_3_TUN_REBUILD');
    await p.advance(60_000);
    assert.deepEqual([p.starts, p.snap().connectionStateMirror], [2, 'CONNECTED']);
  });
  await t.test('a failed first setup, retried on request', async () => {
    const p = phone();
    p.startError = 'ERR_CORE_START_FAILED';
    const proc = await connect(p);
    assert.equal(p.snap().connectionStateMirror, 'FAILED');
    p.startError = '';
    proc.ext.recoveryExecutor.reportFault(7, 'ui', 'FAKE_CONNECTION', 'ui_triggered_recovery', 'LEVEL_3_TUN_REBUILD');
    await p.advance(60_000);
    assert.equal(p.snap().connectionStateMirror, 'CONNECTED');
  });
  await t.test('recovery given up while the core still carries traffic', async () => {
    const p = phone();
    const proc = await connect(p);
    proc.ext.recoveryExecutor.reportFault(7, 'x', 'ERR_CONFIG_INVALID', 'synthetic');
    assert.equal(proc.ext.recoveryExecutor.getStats().episodeStage, 'TERMINAL_FAILURE');
    assert.deepEqual([proc.core.running, proc.watching()], [true, [1, 1, 1, 1]]);
    const { notified } = proc.core;
    proc.network('netLost', { netId: 71 });
    proc.network('netAvailable', { netId: 71 });
    assert.ok(proc.core.notified > notified, 'the running core still learns about networks');
    proc.exit();
    assert.deepEqual([proc.ext.activeSingBoxConfigJson, proc.watching()], ['', [0, 0, 0, 0]], 'released once that core ends');
  });
});

// tests/stage2/2026-12-23-overnight-retention/events.csv, both rows. Seconds: lifetime, kill to notice, notice to next tunnel.
for (const [lived, notice, next] of [[1232, 3751, 3], [146, 25789, 1]]) {
  test(`LowMemoryKill after ${lived}s, noticed ${notice}s later`, async (t) => {
    async function night() {
      const p = phone();
      const proc = await connect(p);
      p.lock();
      await p.advance(lived * 1000);
      const last = p.snap();
      assert.deepEqual([last.connectionStateMirror, last.lifecycleState], ['CONNECTED', 'ACTIVE']);
      const killedAt = p.now;
      p.kill();
      const starts = p.starts;
      await p.advance(notice * 1000);
      assert.equal(p.starts, starts, 'no code of ours runs after the kill, so nothing in the extension can reconnect');
      return { p, last, killedAt, old: proc };
    }
    await t.test('the first look at the leftover record does not show a connection', async () => {
      const { p, last } = await night();
      const { load, bridge } = p.boot();
      const { VpnStateReconciler: R } = load('common/VpnStateReconciler');
      assert.deepEqual(plain(bridge.loadExtensionSnapshot()), plain(last), 'the kill left a record that still claims a connection');
      const seen = R.reconcile(bridge.loadUiControlState(), last, 'NO_VPN', p.now);
      assert.deepEqual([seen.connectionStateMirror, seen.tunFd, seen.extensionAlive], ['DISCONNECTED', -1, false]);
      assert.equal(R.isSnapshotFreshForReattach(last, p.now), false, 'without the system answer it is not trusted either');
    });
    await t.test('a restart by the system without parameters reports the missing hand-over, never a connection', async () => {
      const { p } = await night();
      const { creates } = p;
      const proc = p.boot();
      await proc.create(undefined);
      assert.deepEqual([p.snap().generation, p.snap().connectionStateMirror, p.snap().coreErrorCode], [7, 'FAILED', 'ERR_CONFIG_MISSING']);
      await p.advance(3_600_000);
      assert.deepEqual([p.creates, proc.jobs.size], [creates, 0], 'no tunnel without a configuration, no retry loop');
    });
    await t.test('a stop made by the user is never undone', async () => {
      const { p } = await night();
      p.boot();
      p.intent('STOP', 8);
      const disk = new Map(p.files);
      const { creates } = p;
      await p.current.create(undefined);
      await p.advance(3_600_000);
      assert.equal(p.creates, creates);
      assert.deepEqual([...p.files], [...disk], 'nothing is written');
      assert.deepEqual(p.current.watching(), [0, 0, 0, 0]);
    });
    await t.test('the next session owes nothing to the killed one, and the late notice changes nothing', async () => {
      const { p, killedAt, old } = await night();
      const noticedAt = p.now;
      const proc = await connect(p, 8);
      await p.advance(next * 1000);
      assert.deepEqual([p.snap().generation, p.snap().connectionStateMirror], [8, 'CONNECTED']);
      // The only reader of that notice in the app. Any other member it touched would throw here.
      const source = readFileSync(path.join(ETS, 'core/ConnectionController.ets'), 'utf8');
      const start = source.indexOf('  private absorbSystemMarkers(');
      const { SystemDiagnosticsParser } = proc.load('common/SystemDiagnosticsParser');
      const { VpnLossTracker } = proc.load('core/VpnLossTracker');
      const Reader = new Function('SystemDiagnosticsParser', stripTypeScriptTypes(`class Reader {${source.slice(start, source.indexOf('\n  }', start) + 4)}}`) + '\nreturn Reader;')(SystemDiagnosticsParser);
      const kept = [];
      const vpnLoss = new VpnLossTracker();
      vpnLoss.observe(p.snap());
      const allowed = { seenSysEventIds: new Set(), sessionStartedAtMs: noticedAt, absorbSystemMarkers: Reader.prototype.absorbSystemMarkers, vpnLoss,
        telemetry: { recordAppKilled: (r) => kept.push(r), recordMarker: noop },
        probeService: { readEvents: () => [{ id: 'k', source: 'system', timestampMs: noticedAt, occurredAtMs: killedAt, receivedAtMs: noticedAt, message: `HiAppEvent APP_KILLED: occurredMs=${killedAt}, processRole=vpn, reason=LowMemoryKill, foreground=false` }] } };
      const refuse = (_o, name) => { throw new Error(`a late notice touched ${String(name)}`); };
      const reader = new Proxy({}, { get: (_o, name) => (name in allowed ? allowed[name] : refuse(_o, name)), set: refuse });
      const disk = new Map(p.files);
      reader.absorbSystemMarkers();
      reader.absorbSystemMarkers();
      assert.deepEqual(kept.map((r) => [r.occurredAtMs, r.deliveryDelayMs, r.isDelayedDelivery]), [[killedAt, notice * 1000, true]], 'recorded once, as evidence');
      assert.equal(vpnLoss.current(), null, 'a running session has no loss to explain');
      old.core.listener?.(old.core.id);
      await p.advance(60_000);
      assert.deepEqual([...p.files], [...disk]);
      assert.deepEqual([proc.core.running, p.snap().connectionStateMirror], [true, 'CONNECTED']);
    });
  });
}
