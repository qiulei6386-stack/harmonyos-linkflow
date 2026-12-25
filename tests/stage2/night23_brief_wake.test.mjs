// The evening of 2026-12-23, replayed on fake time against the real extension and the real policy: a phone locked for
// 56 min 35 s, a memory warning, then a screen that lights up twice for some seconds while nobody opens LinkFlow.
// Synthetic: the clock, the timers, the screen, the disk, and a Go core that knows only its mode and its byte counts.
// What this shows is how much LinkFlow itself does in those seconds. It cannot show whether a phone would have kept the
// process. LINKFLOW_ROOT points the same test at another checkout.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';

const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const read = (file) => stripTypeScriptTypes(readFileSync(path.join(ROOT, 'app/entry/src/main/ets', file), 'utf8'), { mode: 'transform' })
  .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
const CODE = `${read('common/ProbeModels.ets')}\n${read('core/PowerPolicyEngine.ets')}\n${read('common/RuntimeCommandQueue.ets')}\n${read('vpn/LinkFlowVpnExtensionAbility.ets')}\nLinkFlowVpnExtensionAbility`;
const LEVEL = { MEMORY_LEVEL_MODERATE: 0, MEMORY_LEVEL_LOW: 1, MEMORY_LEVEL_CRITICAL: 2, MEMORY_LEVEL_UI_HIDDEN: 3,
  MEMORY_LEVEL_BACKGROUND_MODERATE: 4, MEMORY_LEVEL_BACKGROUND_LOW: 5, MEMORY_LEVEL_BACKGROUND_CRITICAL: 6 };
const Support = { COMMON_EVENT_SCREEN_OFF: 'off', COMMON_EVENT_SCREEN_ON: 'on', COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'save',
  COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'heat' };
// From the first lock to the end, in milliseconds, as recorded.
const EVENING = { inUse: 171_611, locked: 3_395_129, warned: 637, lit: 27_824, dark: 20_543, litAgain: 2_769 };

// waits: false is a core from before the :wait command, or one that refuses it.
function phone({ lowPower = true, connections = 0, waits = true } = {}) {
  let now = 1_000_000, screen = true, id = 0, emit = () => {}, persisted;
  const timers = new Map(), log = [], listeners = [], modes = [];
  const core = { mode: 'power_save', awaited: '', rx: 0, tx: 0, connections, window: [], relief: { requests: 0, lastResult: '' } };
  const note = (what) => log.push(what);
  class Bare { static isCurrent() { return true; } }
  const scope = createContext({
    VpnExtensionAbility: class {}, Date: { now: () => now }, AbilityConstant: { MemoryLevel: LEVEL },
    NativeCoreAdapter: {
      getCoreMetrics: () => { note('sample'); return { sessionId: 9, running: true, tunChannelAlive: true, tunRxBytes: core.rx,
        tunTxBytes: core.tx, activeConnections: core.connections, effectivePowerMode: core.mode, memLimitMb: 28,
        forcedFreeOsCount: 2, memoryRelief: { ...core.relief } }; },
      getMemoryRelief: () => { note('status'); return { ...core.relief }; },
      requestMemoryRelief: () => { note('relief'); core.relief.requests++; core.relief.lastResult = 'queued'; return true; },
      updatePowerMode: (command) => {
        modes.push(command);
        if (command.endsWith(':wait')) {
          if (!waits) return { ok: false };
          assert.equal(core.mode, 'screen_off', 'only a sleeping core waits');
          core.awaited = command.slice(0, -5);
          core.window = [];
          return { ok: true };
        }
        core.awaited = '';
        core.mode = command.split(':')[0];
        return { ok: true };
      }
    },
    setTimeout: (fn, ms) => { timers.set(++id, { at: now + ms, fn }); note('timer'); return id; }, clearTimeout: (t) => timers.delete(t),
    setInterval: () => assert.fail('no polling'), PrivacyConsent: Bare,
    NetworkEventCoalescer: class { getStats() { return { networkEpoch: 1 }; } }, NetworkLossHistory: class {},
    power: { isActive: () => screen, getPowerMode: () => 600 },
    thermal: { getLevel: () => 0, registerThermalLevelCallback() {}, unregisterThermalLevelCallback() {} },
    commonEventManager: { Support, createSubscriber: (_i, cb) => cb(undefined, {}), subscribe: (_s, cb) => { emit = (event) => cb(undefined, { event }); },
      publish: () => note('wakes the UI process') },
    VpnEventProtocol: { serializePayload: (p) => JSON.stringify(p) }, VPN_STATE_COMMON_EVENT: 'e', VPN_EVENT_CODE_POWER_APPLIED: 1,
    VPN_EVENT_CODE_RUNNING: 2, VPN_EVENT_CODE_ERROR: 3
  });
  const Ext = runInContext(CODE, scope);
  const ext = Object.assign(new Ext(), {
    activeGeneration: 42, activeRequestId: 'r', activeRequest: { generation: 42 }, expectedCoreSessionId: 9, coreRunning: true, currentTunFd: 30,
    userLowPowerHint: lowPower, activeMemLimitMb: lowPower ? 32 : 40, uiVisibleHint: false,
    context: { getApplicationContext: () => ({ on: (_e, cb) => listeners.push(cb) - 1, off: async () => {} }) },
    bridge: { setLogFlushIntervalMs() {}, flushPendingEvents() { note('log to disk'); }, loadExtensionSnapshot: () => structuredClone(persisted),
      saveExtensionSnapshot: (s) => { persisted = JSON.parse(JSON.stringify(s)); note('disk'); return true; } }
  });
  Ext.liveInstance = ext;
  ext.recordEvent = () => {};
  ext.registerPowerAndThermalObservers();
  ext.reevaluateExtensionPowerPolicy('session_started');
  const p = {
    ext, core, log, modes, timers, persisted: () => persisted,
    // The packet meter of the core: 2 KiB within 10 s end the waiting.
    move(bytes) {
      core.rx += bytes;
      core.window = [...core.window.filter(([at]) => now - at < 10_000), [now, bytes]];
      if (core.awaited && core.window.reduce((sum, [, n]) => sum + n, 0) >= 2048) {
        core.mode = core.awaited.split(':')[0];
        core.awaited = '';
      }
    },
    pass(ms, bytesPerSecond = 0) {
      for (const end = now + ms; ;) {
        const next = [...timers].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
        const to = Math.min(next ? next[1].at : end, now + 1000);
        const bytes = Math.round((to - now) * bytesPerSecond / 1000);
        now = to;
        if (bytes > 0) p.move(bytes);
        if (next && next[1].at <= now) { timers.delete(next[0]); next[1].fn(); } else if (now >= end) return;
      }
    },
    screen(on) { screen = on; emit(on ? 'on' : 'off'); },
    warn: (level = LEVEL.MEMORY_LEVEL_BACKGROUND_LOW) => listeners.at(-1).onMemoryLevel(level),
    count(from = 0) { const n = {}; for (const what of log.slice(from)) n[what] = (n[what] ?? 0) + 1; return n; }
  };
  return p;
}

const RATE = { idle: 0, silent: 12, active: 200_000 };
const EACH = Object.keys(RATE).flatMap((kind) => [true, false].map((lowPower) => [kind, lowPower]));
const start = (kind, lowPower, more = {}) => {
  const p = phone({ connections: kind === 'idle' ? 0 : 6, lowPower, ...more });
  p.pass(EVENING.inUse, RATE[kind]);
  p.screen(false);
  p.pass(EVENING.locked, RATE[kind]);
  p.from = p.log.length;
  p.modes.length = 0;
  p.warn();
  p.pass(EVENING.warned, RATE[kind]);
  return p;
};
const evening = (kind, lowPower, more) => {
  const p = start(kind, lowPower, more);
  p.screen(true); p.pass(EVENING.lit, RATE[kind]);
  p.screen(false); p.pass(EVENING.dark, RATE[kind]);
  p.screen(true); p.pass(EVENING.litAgain, RATE[kind]);
  return p;
};
const settle = async () => { for (let i = 0; i < 5; i++) await null; };

describe('the last 51 seconds', () => {
  test('night23: a brief wake behind the lock screen leaves the core asleep', async () => {
    for (const [kind, lowPower] of EACH.filter(([k]) => k !== 'active')) {
      const p = evening(kind, lowPower);
      await settle();
      const awake = lowPower ? 'power_save' : 'normal';
      assert.equal(p.core.mode, 'screen_off', `${kind}: nothing passed, nothing woke the core`);
      assert.deepEqual(p.modes, [`${awake}:wait`, 'screen_off', `${awake}:wait`], kind);
      const did = p.count(p.from);
      if (process.env.NIGHT23_COUNTS) console.log(kind, awake, JSON.stringify(did));
      assert.equal(did.sample, 3, `${kind}: one full sample for each of the three edges`);
      assert.equal(did.timer ?? 0, 0, `${kind}: no check that the system could put off`);
      assert.equal(did['wakes the UI process'] ?? 0, 0, `${kind}: nothing to tell`);
      assert.equal(did.relief, 1, kind);
      assert.equal(did['log to disk'] ?? 0, lowPower ? 0 : 1, `${kind}: as with any other lock`);
      assert.ok(did.disk <= 3, `${kind}: ${did.disk} snapshots, two for the edges and one for the warning`);
    }
  });

  test('traffic that is really there wakes the core as fast as before, and keeps its transfer profile', () => {
    for (const lowPower of [true, false]) {
      const p = start('active', lowPower);
      p.screen(true);
      p.pass(1000, RATE.active);
      assert.equal(p.core.mode, lowPower ? 'power_save' : 'normal');
      p.pass(EVENING.lit - 1000, RATE.active);
      p.screen(false);
      assert.equal(p.core.mode, 'screen_off_active', 'the browser goes on behind the lock screen');
      assert.equal(p.timers.size, 1);
    }
  });

  test('a page opened after the wake lifts the core by itself, and the next lock settles it again', () => {
    for (const lowPower of [true, false]) {
      const p = start('silent', lowPower);
      const samples = p.log.length;
      p.screen(true);
      p.pass(5000, RATE.silent);
      assert.equal(p.core.mode, 'screen_off');
      p.move(1500);
      p.move(600);
      assert.equal(p.core.mode, lowPower ? 'power_save' : 'normal', 'no event and no sample of the extension was needed');
      assert.equal(p.count(samples).sample, 1);
      p.screen(false);
      assert.equal(p.core.mode, 'screen_off_active');
      p.pass(9000, RATE.silent);
      assert.equal(p.core.mode, 'screen_off');
      assert.equal(p.timers.size, 0);
    }
  });

  // The phone wrote a second change of mode 8 s after the screen went off: a little traffic had passed as a transfer.
  test('a trickle through six connections is no reason to look again later', () => {
    for (const lowPower of [true, false]) {
      const p = start('silent', lowPower);
      const from = p.log.length;
      p.screen(true); p.pass(EVENING.lit, 100);
      p.screen(false);
      assert.equal(p.core.mode, 'screen_off');
      assert.equal(p.modes.at(-1), 'screen_off', '2.8 KB in 28 s, never 2 KiB in ten');
      assert.equal(p.timers.size, 0);
      p.pass(EVENING.dark, 100); p.screen(true); p.pass(EVENING.litAgain, 100);
      const did = p.count(from);
      assert.deepEqual([did.sample, did.timer ?? 0, did['wakes the UI process'] ?? 0, p.core.mode], [3, 0, 0, 'screen_off']);
    }
  });

  test('forty notifications in a night: one sample and at most one write for each edge, never a mode', () => {
    const p = start('silent', true);
    const from = p.log.length;
    for (let i = 0; i < 40; i++) {
      p.screen(true); p.pass(8000, RATE.silent);
      p.screen(false); p.pass(600_000, RATE.silent);
      assert.equal(p.core.mode, 'screen_off');
    }
    const did = p.count(from);
    assert.deepEqual([did.sample, did.disk, did.timer ?? 0, did['wakes the UI process'] ?? 0], [80, 40, 0, 0]);
  });
});

describe('somebody is there after all', () => {
  const opened = {
    'the visibility hint': (p) => { p.ext.uiVisibleHint = true; p.ext.reevaluateExtensionPowerPolicy('ui_foreground_resume'); },
    'a hint without the change of visibility': (p) => { p.ext.uiVisibleHint = true; p.ext.reevaluateExtensionPowerPolicy('ui_power_hint'); },
    'only the request for figures': (p) => p.ext.processSingleUiRuntimeCommand({ seq: 5, generation: 42, action: 'SYNC_METRICS', uiVisible: true, updatedAtMs: 0 }, false)
  };
  for (const [by, open] of Object.entries(opened)) {
    test(`LinkFlow is opened, told by ${by}: awake at once`, () => {
      for (const lowPower of [true, false]) {
        const p = start('idle', lowPower);
        p.screen(true);
        p.pass(3000);
        assert.equal(p.core.mode, 'screen_off');
        const from = p.log.length;
        open(p);
        assert.equal(p.core.mode, lowPower ? 'power_save' : 'normal');
        assert.equal(p.modes.at(-1), lowPower ? 'power_save' : 'normal');
        assert.ok(p.count(from).disk >= 1);
        p.modes.length = 0;
        p.ext.reevaluateExtensionPowerPolicy('ui_power_hint');
        assert.deepEqual(p.modes, [], 'once');
      }
    });
  }

  test('a hidden LinkFlow asks for figures: the core sleeps on', () => {
    const p = start('idle', true);
    p.screen(true);
    p.modes.length = 0;
    p.ext.processSingleUiRuntimeCommand({ seq: 5, generation: 42, action: 'SYNC_METRICS', uiVisible: false, updatedAtMs: 0 }, false);
    assert.deepEqual(p.modes, []);
  });

  test('a changed memory base, and a core that cannot wait, are applied at once', () => {
    const p = start('idle', true);
    p.ext.activeMemLimitMb = 48;
    p.screen(true);
    assert.equal(p.modes.at(-1), 'power_save:base=48');
    const old = start('idle', true, { waits: false });
    old.screen(true);
    assert.deepEqual(old.modes, ['power_save:wait', 'power_save']);
    assert.equal(old.core.mode, 'power_save');
    old.screen(false);
    assert.equal(old.core.mode, 'screen_off');
  });

  test('the phone gets warm behind the lock screen: the new profile waits too', () => {
    const p = start('idle', false);
    p.screen(true);
    p.ext.reevaluateExtensionPowerPolicy('thermal_cb:4', 0, '', 4);
    assert.deepEqual(p.modes, ['normal:wait', 'power_save:wait']);
    p.move(4096);
    assert.equal(p.core.mode, 'power_save');
  });
});

describe('the warnings', () => {
  test('what the core did with a warning is written down without a full sample', async () => {
    const p = start('silent', true);
    const at = p.log.length;
    await settle();
    assert.deepEqual(p.count(at), { status: 1, disk: 1 });
    assert.equal(p.persisted().coreMetrics.memoryRelief?.requests, 1);
    assert.equal(p.persisted().coreMetrics.memoryRelief?.lastResult, 'queued');
    p.core.relief.lastResult = 'released';
    p.screen(true);
    assert.equal(p.persisted().coreMetrics.memoryRelief?.lastResult, 'released', 'the next ordinary sample brings the result');
  });

  test('a core that sleeps on behind a lit screen still hears them, an awake one is left alone', () => {
    const p = start('silent', true);
    p.pass(20_000, RATE.silent);
    p.screen(true);
    p.warn();
    assert.equal(p.ext.memoryWarnings.lastOutcome, 'accepted');
    p.ext.uiVisibleHint = true;
    p.ext.reevaluateExtensionPowerPolicy('ui_foreground_resume');
    p.pass(20_000, RATE.silent);
    p.warn();
    assert.equal(p.ext.memoryWarnings.lastOutcome, 'in_use');
    p.screen(false);
    p.pass(20_000, RATE.silent);
    p.warn();
    assert.equal(p.ext.memoryWarnings.lastOutcome, 'accepted');
  });
});
