// 「后台保活」: while the VPN is connected, LinkFlow holds a long-running task of the system, so that its own process is not
// frozen and both of its processes rank behind ordinary apps when memory runs short. The user decided on 2026-12-24: the
// type 「计算任务」 first, and only a system that refuses it is asked for 「数据传输」. Either way 15 KB pass every 30 minutes.
// Since 2026-12-25 the VPN process makes them, whatever becomes of the task. The system shows a notice as long as there is one,
// and 「不显示系统通知」 does without both, on the user's wish.
// These tests run the whole app (whole_app.mjs) with the system's side of it as its reference has it.
// Whether the phone grants the task, keeps it for a night and ranks the same way can only be seen on the phone.
// LINKFLOW_ROOT runs them against another tree.
import { test, describe, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Phone, HOUR, MINUTE, SELF } from './whole_app.mjs';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const MAIN = path.join(ROOT, 'app', 'entry', 'src', 'main');
const CORES = ['sing-box', 'mini-box'];
const EVENING = Date.parse('2026-12-23T22:00:00+08:00');
const RESOLVER = '223.5.5.5:53';
const KB = 1024;

let app;
let phone = null;

before(async () => { app = await loadApp(ROOT); });
after(() => app.unload());
afterEach(() => {
  const unknown = [...(phone?.unknown ?? [])];
  phone?.discard();
  phone = null;
  assert.deepEqual(unknown, [], 'system calls the harness does not know');
});

// ---- What the user does. ----

/** A phone with two nodes, the first one chosen. The system grants the given types of task. */
async function withNode({ core = 'sing-box', grants = ['computing', 'transfer'], quiet = false } = {}) {
  phone = new Phone({ start: EVENING });
  grants.forEach((type) => phone.grants.add(type));
  phone.talk = resolver();
  const page = await phone.open();
  const store = page.profileStore;
  const text = [1, 2].map((n) => `trojan://synthetic-password-${n}@192.0.2.${n}:443?sni=node${n}.example#node-${n}`).join('\n');
  assert.ok(store.commitCandidates(store.previewImport(text, 'offline_body').candidates, 'offline_body').ok);
  page.refreshProfilesView();
  assert.ok(store.selectProfile(page.allSavedNodes[0].profileId));
  page.refreshProfilesView();
  // A fresh install is automatic. Exercise the requested engine explicitly.
  page.chooseNetworkCore(core === 'mini-box');
  assert.equal(page.coreSelectionHint, '');
  assert.equal(page.settingsSnap.automaticCore, false);
  if (quiet) {
    await quietSwitch(true);
  }
  return page;
}

/** The big key: connect, or disconnect. */
async function tap() {
  await phone.page.handleToggleConnection();
  await phone.advance(3000);
}

async function connected(options) {
  const page = await withNode(options);
  await tap();
  assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
  return page;
}

/** What the switches of the settings page do. */
function setting(name) {
  const source = fs.readFileSync(path.join(MAIN, 'ets', 'pages', 'Index.ets'), 'utf8');
  const start = source.indexOf(`            ${name}: (enabled: boolean) => {\n`);
  assert.ok(start > 0, `the settings page is given ${name}`);
  const body = source.slice(source.indexOf('{\n', start) + 1, source.indexOf('\n            },', start));
  return new Function('enabled', body.replace(/ as \w+/g, '')).bind(phone.page);
}

async function toggle(name, enabled) {
  setting(name)(enabled);
  await phone.settle();
}

const keepSwitch = (enabled) => toggle('onToggleBackgroundKeep', enabled);
const quietSwitch = (quiet) => toggle('onToggleBackgroundKeepQuiet', quiet);

// ---- What the system does. ----

/** A public resolver: a complete answer of the usual size to every question about the root's key, however it is cut up. */
function resolver({ size = 1132, cuts = [] } = {}) {
  return (asked) => {
    assert.equal(asked.readUInt16BE(0), asked.length - 2, 'one question with its length before it');
    assert.equal(asked.readUInt16BE(6), 1, 'one name');
    assert.equal(asked[14], 0, 'the root, no name the user has to do with');
    const answer = Buffer.alloc(size + 2);
    answer.writeUInt16BE(size, 0);
    asked.copy(answer, 2, 2, 4);
    return [0, ...cuts].map((from, i) => answer.subarray(from, cuts[i]));
  };
}

/** It says why the VPN ended, the way EntryAbility writes it down. */
function explain(atMs, reason = 'LowMemoryKill') {
  phone.post('ui', () => {
    const { SystemDiagnosticsParser, ProbeBridge } = app.code.ui;
    const told = SystemDiagnosticsParser.parseAppEvent('APP_KILLED', JSON.stringify({ time: atMs, reason, foreground: false,
      last_exit_detail_info: { process_name: `${SELF}:vpn` } }), phone.now, SELF);
    const bridge = new ProbeBridge(phone.context.filesDir, 'sys');
    bridge.appendEvent({ id: `sys_${phone.now}`, timestampMs: phone.now, occurredAtMs: told.occurredAtMs, receivedAtMs: told.receivedAtMs,
      category: 'system', source: 'system', level: 'warn', code: 0, message: told.sanitizedSummary });
    bridge.flushPendingEvents();
    phone.page?.onSystemEventsReceived();
  });
}

/** The next attempts to start a core come to nothing. */
function startsFail(fails) {
  const { native } = phone.kits.vpn;
  const start = native.startCore;
  native.startCore = (...document) => {
    fails -= 1;
    return fails >= 0 ? JSON.stringify({ ok: false, loaded: true, running: false, error: 'synthetic' }) : start(...document);
  };
}

// ---- What there is to see. ----

const asked = () => phone.tasksAsked.map((t) => t.type);
const held = () => phone.task?.type ?? null;
const frozen = () => phone.frozen.has('ui');
const status = () => phone.page.backgroundKeepStatusText;

/** What the user would save as the diagnostics report. */
function diagnostics() {
  const made = app.code.ui.DiagnosticsReportExport.buildFromSanitizedJson(
    phone.page.controller.exportAnonymousDiagnosticsReport().previewJson, phone.now);
  assert.ok(made.ok, made.errorCode);
  return JSON.parse(made.fullJson);
}

function report() {
  const told = diagnostics().backgroundKeep;
  assert.ok(told, 'the report says something about it');
  return told;
}

/** The user looks at LinkFlow, which then has the latest figures of the VPN process. */
async function look() {
  await phone.unlock();
  await phone.advance(3000);
}

const passed = (lines) => lines.reduce((sum, line) => sum + line.up + line.down, 0);

/** So many runs of the traffic, one every half hour since then: 15 KB each, made by the process the system does not freeze. */
function regular(count, since, from = 0) {
  const lines = phone.dialed.slice(from);
  assert.equal(lines.length, count);
  const gaps = lines.map((line, i) => line.at - (lines[i - 1]?.at ?? since));
  assert.ok(gaps.every((gap) => Math.abs(gap - 30 * MINUTE) <= 5000), String(gaps));
  for (const line of lines) {
    assert.deepEqual([line.by, line.to, line.closed], ['vpn', RESOLVER, true]);
    assert.ok(passed([line]) >= 15 * KB && passed([line]) < 17 * KB, `${passed([line])} bytes`);
  }
}

describe('while the VPN is connected', () => {
  for (const core of CORES) {
    test(`${core}: one task of the computing type, for a whole night`, async () => {
      await connected({ core });
      assert.deepEqual(phone.tasksAsked.map(({ type, front }) => [type, front]), [['computing', true]]);
      await phone.lock();
      assert.ok(!frozen(), 'the page goes on');
      assert.equal(phone.rankOf('ui'), 200);
      assert.equal(phone.rankOf('vpn'), 300, 'behind ordinary apps in the background, which have 400');
      await phone.advance(9 * HOUR);
      assert.equal(held(), 'computing');
      assert.deepEqual(asked(), ['computing'], 'asked once');
      assert.deepEqual(phone.progress, [], 'the notice is the one of the system');
      await phone.unlock();
      await phone.advance(MINUTE);
      assert.equal(phone.page.connState, 'CONNECTED');
      assert.deepEqual(asked(), ['computing']);
    });
  }

  test('memory runs short at midnight: ordinary apps go before the VPN', async () => {
    await connected();
    await phone.lock();
    await phone.advance(2 * HOUR);
    const ended = await phone.endForMemory(3, { 'an extension of another app': 500, 'an app left long ago': 460, 'an app in the background': 400 });
    assert.deepEqual(ended, ['an extension of another app', 'an app left long ago', 'an app in the background']);
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  test('locked right after the tap: the task is there already', async () => {
    await withNode();
    void phone.page.handleToggleConnection();
    await phone.advance(200);
    await phone.lock();
    assert.equal(held(), 'computing');
    assert.ok(phone.tasksAsked.every((t) => t.front));
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.equal(phone.rankOf('vpn'), 300, 'and the VPN process is held on to');
  });

  test('disconnecting ends it at once', async () => {
    await connected();
    void phone.page.handleToggleConnection();
    await phone.settle();
    assert.equal(held(), null, 'not only when the system has confirmed the end of the VPN');
    await phone.advance(3000);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    await phone.lock();
    assert.ok(frozen());
    assert.deepEqual(asked(), ['computing']);
  });

  test('without a connection nothing is asked for', async () => {
    await withNode();
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.deepEqual(asked(), []);
    assert.equal(status(), '');
  });

  test('a connection that fails keeps it for two minutes at most', async () => {
    const page = await withNode();
    phone.kits.ui.vpnExtension.startVpnExtensionAbility = async () => { throw Object.assign(new Error('refused'), { code: 2200002 }); };
    await tap();
    assert.notEqual(page.connState, 'CONNECTED');
    assert.deepEqual([asked(), held()], [['computing'], 'computing'], 'the user may tap again');
    await phone.advance(3 * MINUTE);
    assert.equal(held(), null);
    assert.equal(phone.jobsOf('ui').length, 0, 'no timer is left');
  });

  test('ended, and nothing of it is left. The next connection asks as the first did', async () => {
    await connected();
    await tap();
    assert.deepEqual([report().state, report().type], ['idle', 'none']);
    await tap();
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.deepEqual(asked(), ['computing', 'computing']);
    assert.equal(phone.taskListeners.size, 3, 'and each event of the system is told once');
  });

  test('another node in its place: the same task goes on', async () => {
    const page = await connected();
    void page.handleSelectProfile(page.allSavedNodes[1].profileId);
    await phone.advance(20_000);
    assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
    assert.equal(phone.tasksEnded.length, 0);
    assert.deepEqual(asked(), ['computing']);
  });

  test('LinkFlow was closed while the VPN ran: asked for once its record has been checked', async () => {
    await connected();
    phone.kill('ui');
    await phone.advance(HOUR);
    phone.tasksAsked.length = 0;
    await phone.open();
    await phone.advance(10_000);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.deepEqual(asked(), ['computing']);
    assert.equal(held(), 'computing');
  });

  test('LinkFlow was closed, and the VPN has ended since: nothing is asked for on the strength of an old record', async () => {
    await connected();
    phone.kill('ui');
    phone.kill('vpn');
    await phone.advance(HOUR);
    await phone.open();
    await phone.advance(MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.deepEqual(asked(), ['computing']);
  });

  test('consent withdrawn: it ends with everything else', async () => {
    await connected();
    assert.equal(held(), 'computing');
    let told = null;
    phone.page.onRevoked = (stopped) => { told = stopped; phone.page.aboutToDisappear(); phone.page = null; };
    void phone.page.withdrawConsent();
    await phone.advance(12_000);
    assert.notEqual(told, null);
    assert.equal(held(), null);
    assert.equal(phone.taskListeners.size, 0, 'and nobody listens any more');
  });
});

describe('the switch', () => {
  test('is on until the user turns it off, stays where the user put it, and is no part of a backup', async () => {
    const page = await withNode();
    assert.equal(page.settingsSnap.backgroundKeepEnabled, true);
    await keepSwitch(false);
    assert.equal(page.settingsSnap.backgroundKeepEnabled, false);
    const { AppSettingsStore } = app.code.ui;
    const other = new AppSettingsStore(page.settingsStore.storage);
    assert.equal(other.getSnapshot().backgroundKeepEnabled, false, 'after a restart');
    assert.ok(other.restoreSnapshot({ ...AppSettingsStore.createDefaults(), backgroundKeepEnabled: true }));
    assert.equal(other.getSnapshot().backgroundKeepEnabled, false, 'restoring a backup does not turn it on');
    const older = { readText: () => JSON.stringify({ schemaVersion: 2, allowBackgroundRun: true, mtu: 1400 }), writeTextAtomic: () => true };
    assert.equal(new AppSettingsStore(older).getSnapshot().backgroundKeepEnabled, true, 'settings from before it existed');
  });

  test('off: nothing is asked for, and the page is frozen as before', async () => {
    await withNode();
    await keepSwitch(false);
    await tap();
    assert.equal(phone.page.connState, 'CONNECTED');
    await phone.lock();
    assert.deepEqual(asked(), []);
    assert.ok(frozen());
    assert.equal(phone.rankOf('vpn'), 400);
  });

  test('off: that holds for the next time LinkFlow is started, too', async () => {
    await connected();
    await keepSwitch(false);
    phone.kill('ui');
    await phone.open();
    await phone.advance(20_000);
    await phone.lock();
    await phone.unlock();
    await phone.advance(20_000);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.deepEqual([asked(), held()], [['computing'], null]);
    assert.deepEqual([report().enabled, report().state], [false, 'idle']);
  });

  test('turned off and on during a connection', async () => {
    await connected();
    await keepSwitch(false);
    assert.equal(held(), null);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.equal(status(), '');
    await phone.advance(MINUTE);
    assert.deepEqual(asked(), ['computing']);
    await keepSwitch(true);
    assert.equal(held(), 'computing');
    assert.deepEqual(asked(), ['computing', 'computing']);
  });

  test('without 「允许后台运行」 it holds nothing, and with it again it does', async () => {
    await connected();
    await toggle('onToggleAllowBackground', false);
    assert.equal(held(), null);
    await toggle('onToggleAllowBackground', true);
    assert.equal(held(), 'computing');
    await toggle('onToggleAllowBackground', false);
    await phone.lock();
    await phone.advance(MINUTE);
    assert.equal(held(), null);
    assert.equal(phone.vpn, null, 'the VPN ends in the background, as the user has chosen');
  });
});

describe('a system that refuses', () => {
  test('the computing type: a data transfer takes its place', async () => {
    await connected({ grants: ['transfer'] });
    assert.deepEqual(asked(), ['computing', 'transfer']);
    assert.equal(held(), 'transfer');
    await phone.lock();
    assert.ok(!frozen());
    assert.equal(phone.rankOf('vpn'), 300);
  });

  test('both: the VPN goes on as before, and LinkFlow asks again when it is opened again', async () => {
    await connected({ grants: [] });
    assert.deepEqual(asked(), ['computing', 'transfer']);
    await phone.advance(10 * MINUTE);
    await phone.lock();
    assert.ok(frozen());
    await phone.advance(HOUR);
    assert.deepEqual(asked(), ['computing', 'transfer'], 'once');
    assert.match(status(), /9800005/);
    phone.grants.add('computing');
    await phone.unlock();
    await phone.advance(3000);
    assert.deepEqual(asked(), ['computing', 'transfer', 'computing']);
    assert.equal(held(), 'computing');
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  test('both, and LinkFlow starts the VPN again behind another app: it does not ask from there', async () => {
    await connected({ grants: [] });
    await phone.hide();
    await phone.advance(1000);
    const at = phone.now;
    phone.kill('vpn');
    explain(at);
    await phone.advance(MINUTE);
    assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
    assert.deepEqual(asked(), ['computing', 'transfer'], 'the system would refuse that');
  });

  test('disconnected before the system has answered: what it grants then is given back', async () => {
    await withNode();
    const { backgroundTaskManager } = phone.kits.ui;
    const start = backgroundTaskManager.startBackgroundRunning;
    let grant;
    backgroundTaskManager.startBackgroundRunning = async (...given) => {
      await new Promise((resolve) => { grant = resolve; });
      return start(...given);
    };
    await tap();
    assert.equal(typeof grant, 'function');
    await tap();
    assert.equal(phone.page.connState, 'DISCONNECTED');
    grant();
    await phone.advance(3000);
    assert.equal(phone.tasksAsked.length, 1);
    assert.equal(held(), null);
  });
});

// Exercise the boundaries between an asynchronous request and a stop, without opening a real socket.
describe('background keep cancellation boundaries', () => {
  for (const change of ['missing preferences', 'disabled traffic', 'background off', 'expired grant']) {
    test(`scheduled connection rechecks ${change} even without a notification`, async () => {
      await connected({ core: 'mini-box', quiet: true });
      await phone.lock();
      await phone.advance(28 * MINUTE);
      assert.equal(phone.dialed.length, 0);
      const vpn = phone.vpn;
      const bridge = vpn.bridge;
      const prefs = bridge.loadRuntimePreferences();
      assert.equal(vpn.keepTrafficWanted, true);
      if (change === 'expired grant') {
        vpn.activeRequest.privacyGrant = 'obsolete';
      } else {
        bridge.loadRuntimePreferences = () => change === 'missing preferences' ? null :
          { ...prefs, keepTraffic: change !== 'disabled traffic', allowBackgroundRun: change !== 'background off' };
      }
      await phone.advance(2 * MINUTE);
      assert.equal(phone.dialed.length, 0, 'no socket opened with stale authorization');
    });
  }

  test('switching off closes an in-flight connection and late success sends nothing', async () => {
    await connected({ core: 'mini-box' });
    const { socket } = phone.kits.vpn;
    const make = socket.constructTCPSocketInstance;
    let resume;
    socket.constructTCPSocketInstance = () => {
      const made = make();
      const { connect } = made;
      made.connect = async (...args) => {
        await connect(...args);
        await new Promise((resolve) => { resume = resolve; });
      };
      return made;
    };
    await phone.advance(30 * MINUTE);
    const [line] = phone.dialed;
    assert.deepEqual([line.closed, line.up], [false, 0]);
    await keepSwitch(false);
    assert.equal(report().state, 'idle');
    const closedAtStop = line.closed;
    resume();
    await phone.advance(100);
    assert.deepEqual([closedAtStop, line.up, line.down], [true, 0, 0]);
    assert.equal(report().trafficBytes, 0);
  });

  test('removing a notice before the start promise settles cannot revive the task', async () => {
    await withNode({ core: 'mini-box' });
    const manager = phone.kits.ui.backgroundTaskManager;
    const start = manager.startBackgroundRunning;
    let resume;
    manager.startBackgroundRunning = async (...args) => {
      const task = await start(...args);
      await new Promise((resolve) => { resume = resolve; });
      return task;
    };
    await tap();
    assert.deepEqual([report().state, held()], ['asking', 'computing']);
    await phone.endTask(1, 3);
    resume();
    await phone.advance(30 * MINUTE);
    assert.deepEqual([held(), report().state, report().removals, phone.dialed.length], [null, 'removed', 1, 1]);
  });

  for (const event of ['continuousTaskCancel', 'continuousTaskSuspend', 'continuousTaskActive']) {
    test(`a failed ${event} subscription rolls back, then a new occasion can try again`, async () => {
      await withNode({ core: 'mini-box' });
      const manager = phone.kits.ui.backgroundTaskManager;
      const listen = manager.on;
      manager.on = (type, callback) => {
        if (type === event) {
          throw Object.assign(new Error('subscription failed'), { code: 401 });
        }
        listen(type, callback);
      };
      await tap();
      assert.equal(phone.page.connState, 'CONNECTED');
      assert.deepEqual([held(), report().state, report().lastCode, phone.taskListeners.size], [null, 'refused', 401, 0]);
      await phone.advance(30 * MINUTE);
      assert.equal(phone.dialed.length, 1, 'VPN traffic is independent of the UI task');
      manager.on = listen;
      await keepSwitch(false);
      await keepSwitch(true);
      assert.deepEqual([held(), report().state, phone.taskListeners.size], ['computing', 'held', 3]);
    });
  }
});

describe('the traffic', () => {
  // The task comes with a notice of the system. The traffic needs neither.
  const WAYS = {
    'with a computing task': { grants: ['computing'] },
    'with a data transfer': { grants: ['transfer'] },
    'with a system that grants nothing': { grants: [] },
    'without a notice': { quiet: true }
  };
  for (const [way, options] of Object.entries(WAYS)) {
    test(`${way}: 15 KB every thirty minutes, for a whole night`, async () => {
      await connected(options);
      const began = phone.now;
      await phone.lock();
      await phone.advance(29 * MINUTE + 2000);
      regular(1, began);
      await phone.advance(8 * HOUR - 30 * MINUTE);
      regular(16, began);
      await look();
      const told = report();
      assert.deepEqual([told.trafficRuns, told.trafficFailures, told.lastTrafficCode], [16, 0, 0]);
      assert.equal(told.trafficBytes, passed(phone.dialed), 'the report counts what passed');
      assert.ok(told.lastTrafficAtMs >= phone.dialed[15].at && told.lastTrafficAtMs < phone.dialed[15].at + 10_000);
    });

    test(`${way}: ends with the connection`, async () => {
      await connected(options);
      await phone.advance(37 * MINUTE);
      assert.equal(phone.dialed.length, 1);
      await tap();
      assert.equal(phone.page.connState, 'DISCONNECTED');
      assert.deepEqual([held(), phone.jobsOf('vpn').length], [null, 0], 'no timer that has yet to find out');
      const news = phone.progress.length;
      await phone.advance(2 * HOUR);
      assert.deepEqual([phone.dialed.length, phone.progress.length, phone.jobsOf('vpn').length], [1, news, 0]);
    });

    test(`${way}: no network, and one attempt every half hour, not more`, async () => {
      await connected(options);
      await phone.lock();
      await phone.network(false);
      await phone.advance(2 * HOUR);
      assert.equal(phone.dialed.length, 4);
      await phone.network(true);
      await look();
      const told = report();
      assert.deepEqual([told.trafficRuns, told.trafficFailures, told.trafficBytes, told.lastTrafficCode], [4, 4, 0, 2301101]);
    });
  }

  for (const [what, happens] of Object.entries({
    'the user removes the notice': () => phone.endTask(1, 3),
    'the system ends the task': () => phone.endTask(2, 4),
    'the system suspends the task': () => phone.suspendTask(4),
    'the page is ended, and the task with it': () => phone.kill('ui'),
    'the page loses the VPN process': () => phone.cutLinks()
  })) {
    test(`${what}: the traffic goes on as if nothing had happened`, async () => {
      await connected();
      const began = phone.now;
      await phone.lock();
      await phone.advance(70 * MINUTE);
      await happens();
      await phone.advance(8 * HOUR);
      regular(18, began);
      phone.page === null ? await phone.open() : await phone.unlock();
      await phone.advance(20 * MINUTE);
      regular(19, began);
      assert.equal(report().trafficRuns, 19, 'and LinkFlow knows of all of it');
    });
  }

  test('LinkFlow is opened, locked and started anew all day: nobody else joins in, and nothing is put off', async () => {
    await connected();
    const began = phone.now;
    for (let hour = 0; hour < 6; hour++) {
      await phone.lock();
      await phone.advance(25 * MINUTE);
      await phone.unlock();
      await phone.advance(15 * MINUTE);
      phone.kill('ui');
      await phone.advance(10 * MINUTE);
      await phone.open();
      await phone.advance(9 * MINUTE);
    }
    regular(Math.floor((phone.now - began) / (30 * MINUTE)), began);
  });

  test('another node in its place: the half hour begins anew, with one timer', async () => {
    const page = await connected();
    await phone.advance(20 * MINUTE);
    void page.handleSelectProfile(page.allSavedNodes[1].profileId);
    await phone.advance(20_000);
    assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
    const again = phone.now;
    await phone.advance(2 * HOUR);
    assert.equal(phone.dialed.length, 4);
    assert.ok(Math.abs(phone.dialed[0].at - again - 30 * MINUTE) <= 20_000);
  });

  test('the system starts the VPN process again, and the page gives it the configuration: the traffic begins anew', async () => {
    await connected();
    await phone.lock();
    await phone.advance(70 * MINUTE);
    await phone.restartVpn();
    await phone.advance(3000);
    assert.ok(phone.core.running && phone.vpnStarts.length === 2);
    const again = phone.now;
    await phone.advance(2 * HOUR);
    regular(4, again, 2);
    await look();
    assert.equal(report().trafficRuns, 4, 'those of the VPN that runs');
  });

  test('the VPN is ended: no traffic for one that is not there', async () => {
    await connected();
    await phone.lock();
    await phone.advance(70 * MINUTE);
    phone.kill('vpn');
    await phone.advance(3 * HOUR);
    assert.equal(phone.dialed.length, 2);
  });

  test('the core is started anew in between: the rhythm stays', async () => {
    await connected({ quiet: true });
    const began = phone.now;
    await phone.lock();
    await phone.advance(40 * MINUTE);
    phone.core.end();
    await phone.advance(80 * MINUTE);
    assert.ok(phone.core.running && !phone.core.ended);
    regular(4, began);
  });

  test('the core is gone when it is due: it waits for the core, and then begins anew', async () => {
    await connected({ quiet: true });
    await phone.lock();
    await phone.advance(20 * MINUTE);
    await phone.network(false);
    startsFail(1);
    phone.core.end();
    await phone.advance(HOUR);
    assert.ok(!phone.core.running, 'the VPN waits for a network');
    assert.equal(phone.dialed.length, 0);
    await phone.network(true);
    await phone.advance(MINUTE);
    assert.ok(phone.core.running);
    const again = phone.now;
    await phone.advance(2 * HOUR);
    assert.equal(phone.dialed.length, 4);
    assert.ok(Math.abs(phone.dialed[0].at - again - 30 * MINUTE) <= MINUTE);
  });

  for (const reconnects of [true, false]) {
    test(`the system takes the tunnel away, 自动重连 is ${reconnects ? 'on' : 'off'}, and the process stays: nothing wakes it any more`, async () => {
      await withNode({ quiet: true });
      await toggle('onToggleAutoReconnect', reconnects);
      await tap();
      await phone.lock();
      await phone.advance(40 * MINUTE);
      phone.core.end('eof');
      await phone.advance(1000);
      assert.match(phone.shared('ext_runtime_snapshot.json').lastErrorMessage, /系统已收回 VPN 隧道/);
      assert.deepEqual([phone.vpn !== null, phone.jobsOf('vpn').length], [true, 0]);
      await phone.advance(3 * HOUR);
      assert.equal(phone.dialed.length, 1);
    });
  }

  test('the VPN has given up, and its process stays: nothing wakes it any more', async () => {
    await connected({ quiet: true });
    await phone.lock();
    await phone.advance(40 * MINUTE);
    startsFail(99);
    phone.core.end();
    await phone.advance(10 * MINUTE);
    assert.ok(phone.vpn !== null && !phone.core.running);
    assert.deepEqual([phone.dialed.length, phone.jobsOf('vpn').length], [1, 0]);
    await phone.advance(3 * HOUR);
    assert.equal(phone.dialed.length, 1);
  });

  test('the switch: off ends it at once, on begins a new half hour', async () => {
    await connected();
    await phone.advance(40 * MINUTE);
    await keepSwitch(false);
    await phone.advance(2 * HOUR);
    assert.equal(phone.dialed.length, 1);
    await keepSwitch(true);
    const again = phone.now;
    await phone.advance(HOUR + MINUTE);
    regular(2, again, 1);
    await toggle('onToggleAllowBackground', false);
    await phone.advance(HOUR);
    assert.equal(phone.dialed.length, 3, 'nor without 「允许后台运行」');
  });

  test('the choice could not be written down: the next thing LinkFlow writes for the VPN has it', async () => {
    const page = await connected();
    const bridge = page.probeService.getBridge();
    const write = bridge.writeAtomicText;
    bridge.writeAtomicText = () => false;
    await keepSwitch(false);
    delete bridge.writeAtomicText;
    assert.equal(bridge.writeAtomicText, write);
    assert.equal(phone.shared('ui_runtime_prefs.json').keepTraffic, true);
    await phone.lock();
    await phone.unlock();
    assert.equal(phone.shared('ui_runtime_prefs.json').keepTraffic, false);
    await phone.advance(HOUR);
    assert.equal(phone.dialed.length, 0);
  });

  test('off before the connection: there is none at all', async () => {
    await withNode();
    await keepSwitch(false);
    await tap();
    await phone.lock();
    await phone.advance(3 * HOUR);
    assert.deepEqual([phone.page.connState, phone.dialed.length, phone.jobs.size], ['CONNECTED', 0, 0], 'and no timer in either process');
  });

  test('the phone sets its clock back: it goes on as before', async () => {
    await connected();
    await phone.lock();
    phone.clockOff = -HOUR;
    await phone.advance(2 * HOUR);
    assert.equal(phone.dialed.length, 4);
  });

  test('the log has the time of every run, and the process may be ended right after one', async () => {
    await connected({ quiet: true });
    await phone.lock();
    await phone.advance(2 * HOUR);
    phone.kill('vpn');
    await phone.advance(HOUR);
    await look();
    const runs = phone.page.probeService.getBridge().loadEvents().filter((e) => /keep_traffic/.test(e.message));
    assert.deepEqual(runs.map((e) => Math.round((e.timestampMs - phone.dialed[0].at) / MINUTE)), [0, 30, 60, 90]);
  });
});

describe('a data transfer', () => {
  test('news on its notice every five minutes', async () => {
    await connected({ grants: ['transfer'] });
    await phone.lock();
    await phone.advance(8 * HOUR);
    const news = phone.progress.map((p) => p.at);
    assert.ok(news.length >= 96 && news.length <= 98, `${news.length} times`);
    assert.ok(news.every((at, i) => i === 0 || at - news[i - 1] <= 5 * MINUTE));
    const bar = phone.progress.slice(0, 13).map((p) => p.progressValue);
    assert.deepEqual(bar.slice(0, 6), [0, 16, 33, 50, 66, 83], 'how much of the half hour has passed');
    assert.ok(bar.slice(6).some((value) => value === 16), 'and again');
  });

  test('the first news comes with the task, not five minutes later', async () => {
    await connected({ grants: ['transfer'] });
    assert.equal(phone.progress.length, 1);
    assert.equal(phone.progress[0].progressValue, 0);
    assert.match(phone.progress[0].fileName, /15 KB/);
  });
});

describe('the connection for the traffic', () => {
  test('answers that come in parts are as good', async () => {
    await connected();
    await phone.lock();
    for (const cuts of [[], [600], [1], [2], [1, 2, 3, 1133]]) {
      phone.talk = resolver({ cuts });
      await phone.advance(30 * MINUTE);
      const [first, line] = [phone.dialed[0], phone.dialed.at(-1)];
      assert.deepEqual([line.up, line.down, line.closed], [first.up, first.down, true], `cut at ${cuts}`);
    }
    assert.deepEqual([report().trafficRuns, report().lastTrafficCode], [5, 0]);
  });

  test('a resolver that stops answering: the connection is closed within seconds', async () => {
    await connected();
    const answer = resolver();
    phone.talk = (given, line) => (line.down < 3000 ? answer(given) : null);
    await phone.lock();
    await phone.advance(40 * MINUTE);
    assert.equal(phone.dialed.length, 1);
    const [line] = phone.dialed;
    assert.ok(line.closed && line.took <= 15_000, `after ${line.took} ms`);
    assert.equal(report().trafficBytes, line.up + line.down);
  });

  for (const [name, event, code] of [['closes the connection', { event: 'close' }, -1], ['cannot be reached any more', { event: 'error', code: 2303104 }, 2303104]]) {
    test(`a resolver that ${name}: that is all until the next half hour`, async () => {
      await connected();
      const answer = resolver();
      phone.talk = (given, line) => (line.down < 3000 ? answer(given) : event);
      await phone.lock();
      await phone.advance(40 * MINUTE);
      assert.equal(phone.dialed.length, 1);
      const [line] = phone.dialed;
      assert.ok(line.closed && line.took < 1000, `after ${line.took} ms`);
      assert.deepEqual([report().trafficBytes, report().lastTrafficCode], [line.up + line.down, code]);
    });
  }

  test('a connection that comes when it has been given up: nothing is asked on it', async () => {
    await connected();
    const { socket } = phone.kits.vpn;
    const make = socket.constructTCPSocketInstance;
    let open;
    socket.constructTCPSocketInstance = () => {
      const made = make();
      const { connect } = made;
      made.connect = async (...given) => {
        await connect(...given);
        await new Promise((resolve) => { open = resolve; });
      };
      return made;
    };
    await phone.lock();
    await phone.advance(31 * MINUTE);
    assert.deepEqual([report().trafficRuns, report().lastTrafficCode], [1, -1]);
    open();
    await phone.advance(MINUTE);
    assert.deepEqual([phone.dialed[0].up, phone.dialed[0].closed], [0, true]);
  });

  test('the system does not even let LinkFlow open one: tried again after half an hour, and nothing else suffers', async () => {
    await connected();
    const { socket } = phone.kits.vpn;
    const make = socket.constructTCPSocketInstance;
    socket.constructTCPSocketInstance = () => { throw Object.assign(new Error('synthetic'), { code: 2303024 }); };
    await phone.lock();
    await phone.advance(61 * MINUTE);
    await look();
    assert.deepEqual([report().trafficRuns, report().trafficFailures, report().lastTrafficCode], [2, 2, 2303024]);
    socket.constructTCPSocketInstance = make;
    await phone.lock();
    await phone.advance(30 * MINUTE);
    await look();
    assert.deepEqual([phone.page.connState, phone.dialed.length], ['CONNECTED', 1]);
    assert.deepEqual([report().trafficRuns, report().trafficFailures, report().lastTrafficCode], [3, 2, 0]);
  });

  test('a resolver with tiny answers: it does not go on for ever', async () => {
    await connected();
    phone.talk = resolver({ size: 40 });
    await phone.lock();
    await phone.advance(40 * MINUTE);
    assert.equal(phone.dialed.length, 1);
    assert.ok(phone.dialed[0].closed);
    await look();
    assert.deepEqual([report().trafficRuns, report().trafficFailures, report().lastTrafficCode], [1, 1, -1]);
    assert.equal(report().trafficBytes, passed(phone.dialed));
    assert.ok(phone.dialed[0].up < 2 * KB, `${phone.dialed[0].up} bytes of questions`);
  });
});

describe('what the user and the system do to it', () => {
  test('a computing task is suspended: the page waits for nothing, and it is the same task when LinkFlow is opened', async () => {
    await connected();
    await phone.lock();
    await phone.advance(40 * MINUTE);
    assert.equal(phone.jobsOf('ui').length, 0, 'nor before');
    await phone.suspendTask(4);
    assert.ok(frozen());
    assert.equal(phone.jobsOf('ui').length, 0, 'nothing waits to catch up');
    await phone.advance(3 * HOUR);
    await look();
    assert.deepEqual([report().state, asked()], ['held', ['computing']]);
  });

  test('the user removes the notice: nothing is asked for before LinkFlow is opened again', async () => {
    await connected();
    await phone.advance(MINUTE);
    await phone.endTask(1, 3);
    assert.equal(held(), null);
    assert.match(status(), /移除.*「不显示系统通知」.*每 30 分钟产生约 15 KB 流量/, 'how to be rid of it for good, and what goes on');
    await phone.advance(10 * MINUTE);
    assert.deepEqual(asked(), ['computing'], 'LinkFlow is in front all the time');
    await phone.lock();
    assert.ok(frozen());
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(3000);
    assert.deepEqual(asked(), ['computing', 'computing']);
    assert.equal(held(), 'computing');
    const told = report();
    assert.deepEqual([told.removals, told.cancellations, told.lastReason], [1, 0, 3]);
  });

  test('the system ends it', async () => {
    await connected();
    await phone.lock();
    await phone.endTask(2, 4);
    await phone.advance(HOUR);
    assert.ok(frozen());
    assert.deepEqual(asked(), ['computing']);
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(held(), 'computing');
    const told = report();
    assert.deepEqual([told.removals, told.cancellations, told.lastReason], [0, 1, 4]);
  });

  test('the system suspends it: no timer goes on, and it is the same task when LinkFlow is opened', async () => {
    await connected({ grants: ['transfer'] });
    await phone.lock();
    await phone.advance(20 * MINUTE);
    await phone.suspendTask(4);
    phone.tellTask('continuousTaskSuspend', { continuousTaskId: phone.task.id, suspendState: true, suspendReason: 5 }); // told twice
    assert.ok(frozen());
    assert.equal(phone.jobsOf('ui').length, 0, 'nothing waits to catch up');
    const news = phone.progress.length;
    await phone.advance(5 * MINUTE);
    assert.equal(phone.progress.length, news);
    const told = report();
    assert.deepEqual([told.state, told.suspensions, told.lastReason], ['suspended', 1, 4]);
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(phone.task?.suspended, false);
    assert.equal(phone.progress.length, news + 1, 'news at once');
    assert.deepEqual(asked(), ['computing', 'transfer']);
    assert.deepEqual([report().state, report().suspensions, report().lastReason], ['held', 1, 4]);
  });

  test('news about another task changes nothing', async () => {
    await connected();
    phone.tellTask('continuousTaskCancel', { reason: 2, id: 99, detailedReason: 4 });
    phone.tellTask('continuousTaskSuspend', { continuousTaskId: 99, suspendState: true, suspendReason: 4 });
    phone.tellTask('continuousTaskActive', { id: 99 });
    await phone.settle();
    assert.equal(report().state, 'held');
    await tap();
    assert.equal(held(), null, 'it still knows its own');
  });

  test('news about another task does not make a suspended one go on, and no news is no news', async () => {
    await connected({ grants: ['transfer'] });
    const news = phone.progress.length;
    phone.tellTask('continuousTaskActive', { id: phone.task.id });
    await phone.settle();
    assert.equal(phone.progress.length, news, 'it goes on already');
    await phone.suspendTask(4);
    phone.tellTask('continuousTaskActive', { id: 99 });
    await phone.settle();
    assert.equal(report().state, 'suspended');
  });
});

describe('without the notice', () => {
  test('that is for the user to choose, stays where the user put it, and is no part of a backup', async () => {
    const page = await withNode();
    assert.equal(page.settingsSnap.backgroundKeepQuiet, false);
    await quietSwitch(true);
    assert.deepEqual([page.settingsSnap.backgroundKeepQuiet, page.settingsSnap.backgroundKeepEnabled], [true, true]);
    const { AppSettingsStore } = app.code.ui;
    const other = new AppSettingsStore(page.settingsStore.storage);
    assert.equal(other.getSnapshot().backgroundKeepQuiet, true, 'after a restart');
    assert.ok(other.restoreSnapshot(AppSettingsStore.createDefaults()));
    assert.equal(other.getSnapshot().backgroundKeepQuiet, true, 'restoring a backup does not bring the notice back');
    const older = { readText: () => JSON.stringify({ schemaVersion: 2, backgroundKeepEnabled: true, mtu: 1400 }), writeTextAtomic: () => true };
    assert.equal(new AppSettingsStore(older).getSnapshot().backgroundKeepQuiet, false, 'settings from before it existed');
  });

  for (const core of CORES) {
    test(`${core}: no task, no notice, and nobody has to look after it for a whole night`, async () => {
      await connected({ core, quiet: true });
      const began = phone.now;
      await phone.lock();
      assert.ok(frozen());
      assert.equal(phone.rankOf('vpn'), 400, 'the price: among the ordinary apps, no longer behind them');
      const { ui } = phone.work;
      await phone.advance(8 * HOUR);
      assert.equal(phone.work.ui, ui, 'the page sleeps all night');
      regular(16, began);
      await look();
      assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 1]);
      await phone.hide();
      await phone.open();
      await phone.advance(MINUTE);
      assert.deepEqual([asked(), phone.progress], [[], []], 'nothing for which the system shows a notice');
      assert.deepEqual([report().enabled, report().quiet, report().state], [true, true, 'idle']);
    });
  }

  test('chosen during a connection: the notice goes at once, and nothing else changes', async () => {
    await connected();
    const began = phone.now;
    await phone.advance(20 * MINUTE);
    assert.equal(held(), 'computing');
    await quietSwitch(true);
    assert.deepEqual([held(), phone.tasksEnded.length, phone.page.connState], [null, 1, 'CONNECTED']);
    await phone.advance(20 * MINUTE);
    regular(1, began);
    await phone.lock();
    assert.ok(frozen());
    await phone.advance(HOUR);
    regular(3, began);
    assert.equal(phone.vpnStarts.length, 1);
  });

  test('given up again: the task is back at once, and the traffic keeps its rhythm', async () => {
    await connected({ quiet: true });
    const began = phone.now;
    await phone.advance(20 * MINUTE);
    await quietSwitch(false);
    assert.deepEqual([held(), asked()], ['computing', ['computing']]);
    await phone.lock();
    assert.ok(!frozen());
    await phone.advance(HOUR);
    regular(2, began);
  });

  test('it holds when 「后台保活」 was off for a moment, and the next time LinkFlow is started', async () => {
    await connected({ quiet: true });
    const began = phone.now;
    await keepSwitch(false);
    assert.equal(status(), '');
    await keepSwitch(true);
    assert.deepEqual(asked(), []);
    assert.match(status(), /没有.*通知/);
    phone.kill('ui');
    await phone.advance(20 * MINUTE);
    await phone.open();
    await phone.advance(20 * MINUTE);
    assert.deepEqual([phone.page.connState, asked()], ['CONNECTED', []]);
    regular(1, began);
  });

  test('LinkFlow is started: it never says "off" to the VPN before it says "on"', async () => {
    await connected({ quiet: true });
    phone.kill('ui');
    const { prototype } = app.code.ui.ProbeBridge;
    const write = prototype.writeAtomicText;
    const said = [];
    prototype.writeAtomicText = function (file, text) {
      if (file.endsWith('ui_runtime_prefs.json')) {
        said.push(JSON.parse(text).keepTraffic);
      }
      return write.call(this, file, text);
    };
    try {
      await phone.open();
      await phone.advance(MINUTE);
    } finally {
      prototype.writeAtomicText = write;
    }
    assert.ok(said.length > 0 && said.every((on) => on === true), String(said));
  });

  for (const [way, comesBack] of Object.entries({
    'is started': async () => {
      phone.kill('ui');
      await phone.open();
    },
    'was locked, and the VPN has gone meanwhile': async () => {
      await phone.lock();
      await phone.advance(HOUR);
      phone.kill('vpn');
      await phone.unlock();
    }
  })) {
    test(`LinkFlow ${way}: it claims nothing before it knows that the VPN is there`, async () => {
      await connected({ quiet: true });
      const { BackgroundKeepPresenter } = app.code.ui;
      const { describe: say } = BackgroundKeepPresenter;
      const early = [];
      BackgroundKeepPresenter.describe = (...given) => {
        const text = say.apply(BackgroundKeepPresenter, given);
        if (phone.page.controller.isReattachVerificationPending()) {
          early.push(text);
        }
        return text;
      };
      try {
        await comesBack();
        await phone.advance(MINUTE);
      } finally {
        BackgroundKeepPresenter.describe = say;
      }
      assert.ok(early.length > 0 && early.every((text) => text === ''), JSON.stringify(early));
      assert.equal(/已生效/.test(status()), phone.vpn !== null);
    });
  }

  test('with 「后台保活」 off it changes nothing', async () => {
    await connected({ quiet: true });
    await keepSwitch(false);
    await phone.advance(HOUR);
    assert.deepEqual([asked(), phone.dialed.length, status()], [[], 0, '']);
    await quietSwitch(false);
    await phone.advance(HOUR);
    assert.deepEqual([asked(), phone.dialed.length], [[], 0]);
  });

  test('without 「允许后台运行」 there is nothing to tell either', async () => {
    await connected({ quiet: true });
    assert.notEqual(status(), '');
    await toggle('onToggleAllowBackground', false);
    assert.equal(status(), '');
    await phone.advance(HOUR);
    assert.deepEqual([asked(), phone.dialed.length], [[], 0]);
    await toggle('onToggleAllowBackground', true);
    assert.match(status(), /没有.*通知/);
    await phone.advance(HOUR);
    assert.deepEqual([asked(), phone.dialed.length], [[], 2]);
  });

  test('ended for memory at midnight: back as soon as LinkFlow is opened, and the report says until when the traffic ran', async () => {
    await connected({ quiet: true });
    await phone.lock();
    await phone.advance(2 * HOUR + 10 * MINUTE);
    const last = phone.dialed.at(-1).at;
    const at = phone.now;
    phone.kill('vpn');
    await phone.advance(6 * HOUR);
    assert.equal(phone.vpnStarts.length, 1, 'nobody is awake to see it');
    explain(at);
    await phone.unlock();
    await phone.advance(10_000);
    assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
    const { lastVpnLoss: loss } = diagnostics().stability;
    assert.deepEqual([loss.cause, loss.trafficRuns], ['low_memory', 4]);
    assert.ok(loss.lastTrafficAtMs >= last && loss.lastTrafficAtMs < last + 10_000);
    assert.equal(report().trafficRuns, 0, 'the new one has just begun');
  });

  test('the system starts the VPN process again: it has no configuration before LinkFlow is opened, and makes no traffic', async () => {
    await connected({ quiet: true });
    await phone.lock();
    await phone.advance(70 * MINUTE);
    await phone.restartVpn();
    await phone.advance(2 * HOUR);
    assert.deepEqual([phone.core.running, phone.dialed.length, phone.vpnStarts.length], [false, 2, 1]);
    await phone.unlock();
    await phone.advance(3000);
    assert.deepEqual([phone.page.connState, phone.core.running, phone.vpnStarts.length], ['CONNECTED', true, 2]);
    const again = phone.now;
    await phone.advance(HOUR);
    regular(2, again, 2);
  });

  test('disconnected by the user: nothing begins again by itself', async () => {
    await connected({ quiet: true });
    await tap();
    await phone.lock();
    await phone.advance(8 * HOUR);
    await look();
    assert.deepEqual([phone.page.connState, phone.vpn, phone.dialed.length, phone.vpnStarts.length], ['DISCONNECTED', null, 0, 1]);
  });
});

describe('the VPN ends at night', () => {
  /** Connected and locked; at 00:02 the system ends the VPN for memory. */
  async function endedAtMidnight(options) {
    await connected(options);
    await phone.lock();
    await phone.advance(2 * HOUR);
    phone.kill('vpn');
    return phone.now;
  }

  for (const [name, wait] of [['a second', 1000], ['half a minute', 30_000], ['three hours', 3 * HOUR]]) {
    test(`the system says so ${name} later: connected again without anybody touching the phone`, async () => {
      const at = await endedAtMidnight();
      await phone.advance(wait);
      assert.equal(held(), 'computing', 'the page can still act');
      assert.equal(phone.vpnStarts.length, 1, 'nothing is started on a guess');
      assert.equal(phone.page.connState, wait < 3000 ? 'CONNECTED' : 'DISCONNECTED', 'and no VPN is shown that is not there');
      explain(at);
      await phone.advance(30_000);
      assert.equal(phone.vpnStarts.length, 2);
      assert.ok(phone.tunnel !== null);
      assert.equal(phone.page.connState, 'CONNECTED');
      assert.ok(!phone.screenOn && !phone.front, 'the phone is still locked');
      assert.deepEqual(asked(), ['computing'], 'one task all the time');
      assert.equal(phone.tasksEnded.length, 0);
      assert.equal(phone.rankOf('vpn'), 300, 'and held on to again');
    });
  }

  test('the VPN outlives its process by a moment: that is not taken for a VPN that goes on', async () => {
    await connected();
    await phone.lock();
    await phone.advance(HOUR);
    const { tunnel } = phone;
    phone.kill('vpn');
    phone.tunnel = tunnel;
    await phone.advance(1500);
    phone.tunnel = null;
    await phone.advance(5000);
    assert.equal(phone.page.connState, 'DISCONNECTED');
  });

  test('only the connection to the VPN process is cut: nothing changes', async () => {
    await connected();
    await phone.lock();
    await phone.advance(HOUR);
    phone.cutLinks();
    await phone.advance(10 * MINUTE);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.deepEqual([phone.vpnStarts.length, held()], [1, 'computing']);
    const { uiVisible } = phone.page.probeService.getBridge().loadUiRuntimeCommand();
    assert.equal(uiVisible, false, 'and the VPN process does not take LinkFlow for open');
  });

  test('the system never says why: LinkFlow waits until it is opened, and starts nothing', async () => {
    await endedAtMidnight();
    await phone.advance(7 * HOUR);
    assert.equal(held(), 'computing');
    await phone.unlock();
    await phone.advance(3 * MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.equal(phone.vpnStarts.length, 1);
    assert.equal(held(), null);
    assert.deepEqual(asked(), ['computing'], 'and nothing is asked for');
  });

  // Memory is so short that LinkFlow's own process follows. What it had found out by then must not be lost with it.
  for (const [when, wait] of [['at once', 0], ['a second later', 1000], ['five seconds later', 5000], ['an hour later', HOUR]]) {
    for (const reason of ['LowMemoryKill', null]) {
      test(`the page's process is ended as well, ${when}, and the system ${reason ? 'says why' : 'does not say why'}: ` +
        `${reason ? 'the VPN is back when' : 'the user reads it when'} LinkFlow is opened`, async () => {
        const at = await endedAtMidnight();
        if (wait > 0) {
          await phone.advance(wait);
        }
        phone.kill('ui');
        await phone.advance(6 * HOUR);
        await phone.screen(true);
        await phone.open();
        if (reason) {
          explain(at, reason);
        }
        await phone.advance(5000);
        const clock = app.code.ui.NodeFailoverPolicy.formatClock(at, phone.now);
        const [told, key, starts] = [phone.page.homeFeedbackMessage, phone.page.homeFeedbackActionLabel, phone.vpnStarts.length];
        if (reason) {
          assert.deepEqual([phone.page.connState, starts, key], ['CONNECTED', 2, '']);
          assert.equal(told, `系统因内存不足，在 ${clock} 结束了后台 VPN，已自动重新连接。`);
          assert.equal(held(), 'computing');
          return;
        }
        assert.deepEqual([phone.page.connState, starts, key], ['DISCONNECTED', 1, '重新连接']);
        assert.match(told, /系统暂时没有说明原因/);
        // It is told once. Whoever closes LinkFlow then and opens it again finds it disconnected.
        phone.kill('ui');
        await phone.open();
        await phone.advance(5000);
        assert.deepEqual([phone.page.connState, phone.page.homeFeedbackMessage, phone.vpnStarts.length], ['DISCONNECTED', '', 1]);
      });
    }
  }

  test('LinkFlow has been open since then: the next one that starts has nothing to tell', async () => {
    const at = await endedAtMidnight();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(5000);
    assert.match(phone.page.homeFeedbackMessage, /系统暂时没有说明原因/);
    phone.kill('ui');
    await phone.open();
    explain(at);
    await phone.advance(5000);
    assert.deepEqual([phone.page.connState, phone.page.homeFeedbackMessage, phone.vpnStarts.length], ['DISCONNECTED', '', 1]);
  });

  test('the VPN is back already when the page is ended: the next one finds that VPN, not the one that has ended', async () => {
    const at = await endedAtMidnight();
    await phone.advance(20_000);
    explain(at);
    await phone.advance(MINUTE);
    assert.equal(phone.vpnStarts.length, 2);
    phone.kill('ui');
    await phone.advance(HOUR);
    await phone.screen(true);
    await phone.open();
    await phone.advance(5000);
    assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
  });

  test('disconnected with the card in the morning, after the VPN had come back: it stays off', async () => {
    const at = await endedAtMidnight();
    explain(at);
    await phone.advance(7 * HOUR);
    assert.equal(phone.vpnStarts.length, 2);
    phone.storage.set('linkflowPendingNotificationAction', 'disconnect'); // as EntryAbility does
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.deepEqual([phone.page.connState, phone.vpn, held()], ['DISCONNECTED', null, null]);
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['DISCONNECTED', 2]);
  });

  test('with 「自动重连」 off it does not wait', async () => {
    await withNode();
    await toggle('onToggleAutoReconnect', false);
    await tap();
    await phone.lock();
    await phone.advance(2 * HOUR);
    phone.kill('vpn');
    await phone.advance(3 * MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.equal(held(), null);
  });

  test('the user switches the VPN off in the system settings: it does not wait either', async () => {
    await connected();
    await phone.lock();
    await phone.advance(HOUR);
    phone.stopVpn();
    await phone.advance(3 * MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.equal(held(), null);
    assert.equal(phone.vpnStarts.length, 1);
  });

  test('a loss with another reason is left to the user, and the task ends soon after', async () => {
    const at = await endedAtMidnight();
    explain(at, 'PowerSaveKill');
    await phone.advance(HOUR);
    assert.equal(phone.vpnStarts.length, 1);
    assert.equal(held(), null, 'nothing is left to keep running');
    assert.ok(phone.tasksEnded[0].at - at <= 3 * MINUTE);
  });
});

describe('a night in which everything happens', () => {
  for (const core of CORES) {
    for (const type of ['computing', 'transfer']) {
      test(`${core}, ${type}: the VPN is there again every time, and nothing is done twice`, async () => {
        await connected({ core, grants: [type] });
        await phone.lock();
        /** The same VPN goes on, or exactly one new one was started; the user would not notice a thing. */
        const well = (what, starts, rank = 300) => {
          assert.ok(phone.vpn !== null && phone.tunnel !== null && phone.core.running && !phone.core.ended, `${what}: it works`);
          assert.equal(phone.page.connState, 'CONNECTED', what);
          assert.equal(phone.vpnStarts.length, starts, `${what}: VPNs started`);
          assert.deepEqual([asked().at(-1), phone.tasksEnded.length], [type, 0], `${what}: the same task`);
          assert.equal(phone.rankOf('vpn'), rank, `${what}: its rank`);
        };
        for (const ms of [2000, 40_000, 5 * MINUTE, 40 * MINUTE]) {
          await phone.network(false);
          await phone.advance(ms);
          await phone.network(true);
          await phone.advance(MINUTE);
          well(`${ms} ms without a network`, 1);
        }
        phone.cutLinks();
        await phone.advance(MINUTE);
        well('the page has lost the VPN process', 1);
        phone.core.end();
        await phone.advance(MINUTE);
        well('the core ends', 1);
        phone.vpn.recoveryExecutor.reportFault(phone.vpn.activeGeneration, 'synthetic', 'FAKE_TUNNEL_FAILURE', 'synthetic');
        await phone.advance(MINUTE);
        well('a check fails', 1);
        await phone.restartVpn();
        await phone.advance(MINUTE);
        well('the system starts the VPN process again', 2);
        for (const starts of [3, 4]) {
          const at = phone.now;
          phone.kill('vpn');
          await phone.advance(20_000);
          assert.equal(phone.page.connState, 'DISCONNECTED', 'the truth meanwhile');
          explain(at);
          await phone.advance(MINUTE);
          well('ended for memory', starts);
        }
        await phone.advance(HOUR);
        await phone.unlock();
        await phone.advance(MINUTE);
        well('in the morning, LinkFlow in front', 4, 100);
      });
    }
  }
});

describe('the core ends, and is not back at once', () => {
  for (const core of CORES) {
    for (const fails of [1, 2]) {
      test(`${core}: ${fails} failed. The VPN process goes on trying, and the page does not take the VPN down meanwhile`, async () => {
        const page = await connected({ core });
        await phone.lock();
        await phone.advance(HOUR);
        const { vpn, tunnel } = phone;
        startsFail(fails);
        phone.core.end();
        await phone.advance(1000);
        assert.equal(page.connState, 'RETRYING', 'the truth meanwhile');
        await phone.advance(20_000);
        assert.ok(phone.vpn === vpn, 'the same VPN process');
        assert.equal(phone.tunnel === tunnel, fails === 1, 'its third attempt is with a new tunnel');
        assert.deepEqual([page.connState, phone.vpnStarts.length, held()], ['CONNECTED', 1, 'computing']);
      });
    }

    test(`${core}: without a network for ten minutes. The same VPN goes on`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      const { vpn, tunnel } = phone;
      startsFail(1);
      await phone.network(false);
      phone.core.end();
      await phone.advance(10 * MINUTE);
      assert.equal(phone.vpnStarts.length, 1);
      await phone.network(true);
      await phone.advance(MINUTE);
      assert.ok(phone.vpn === vpn && phone.tunnel === tunnel, 'the same VPN');
      assert.deepEqual([page.connState, phone.vpnStarts.length, held()], ['CONNECTED', 1, 'computing']);
    });

    test(`${core}: without a network, and the first attempt with the next one fails. The same VPN goes on`, async () => {
      await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      await phone.network(false);
      phone.core.end();
      await phone.advance(10 * MINUTE);
      startsFail(1);
      await phone.network(true);
      await phone.advance(MINUTE);
      assert.deepEqual([phone.page.connState, held(), phone.vpnStarts.length], ['CONNECTED', 'computing', 1]);
      assert.ok(phone.tunnel !== null && phone.core.running);
    });

    test(`${core}: the user ends the VPN in the system settings while it is at it, and the system has removed the tunnel already`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      startsFail(Infinity);
      phone.core.end();
      await phone.advance(500);
      assert.equal(page.connState, 'RETRYING');
      phone.vpn.vpnConnection.destroy = async () => { throw Object.assign(new Error('synthetic'), { code: 2203002 }); };
      phone.tunnel = null;
      phone.stopVpn();
      await phone.advance(3 * MINUTE);
      const { destroyResult, extensionAlive } = page.probeService.getBridge().loadExtensionSnapshot();
      assert.deepEqual([destroyResult, extensionAlive], ['FAILED', false], 'the way it ends is the one meant here');
      assert.notEqual(page.connState, 'RETRYING', 'nobody is at it any more');
      assert.equal(held(), null);
      await phone.unlock();
      await phone.advance(5000);
      assert.equal(phone.vpnStarts.length, 1);
      assert.doesNotMatch(page.homeFeedbackMessage, /ERR_|synthetic/);
    });

    test(`${core}: the VPN process is ended for memory while it is at it, and the VPN returns`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      startsFail(1);
      phone.core.end();
      await phone.advance(2000);
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(20_000);
      assert.equal(page.connState, 'DISCONNECTED', 'the truth meanwhile');
      explain(at);
      await phone.advance(MINUTE);
      assert.deepEqual([page.connState, phone.vpnStarts.length, held()], ['CONNECTED', 2, 'computing']);
    });

    for (const [ended, processes] of Object.entries({ 'and both processes go on': [], 'the VPN process is ended later': ['vpn'],
      'the page is ended later': ['ui'], 'both processes are ended later': ['vpn', 'ui'] })) {
      test(`${core}: it never comes back, ${ended}. In the morning the user reads that in plain words`, async () => {
        await connected({ core });
        await phone.lock();
        await phone.advance(HOUR);
        startsFail(Infinity);
        phone.core.end();
        await phone.advance(10 * MINUTE);
        assert.equal(phone.page.connState, 'FAILED');
        for (const process of processes) {
          phone.kill(process);
          await phone.advance(MINUTE);
        }
        await phone.advance(6 * HOUR);
        assert.equal(phone.vpnStarts.length, 1, 'nothing goes on by itself');
        await (phone.page === null ? phone.open() : phone.unlock());
        await phone.advance(20_000);
        assert.match(phone.page.homeFeedbackMessage, /自动恢复没有成功/);
        assert.equal(phone.page.homeFeedbackActionLabel, '重新连接');
        assert.doesNotMatch(phone.page.homeFeedbackMessage, /ERR_|libsingbox|fd/);
      });
    }
  }
});

describe('the VPN process is gone while there is no network, or while LinkFlow is in front', () => {
  test('a page that is about to start the VPN again does not ask the system what VPN there is', async () => {
    const page = await connected();
    await phone.lock();
    await phone.advance(HOUR);
    await phone.network(false);
    await phone.advance(5000);
    await phone.restartVpn();
    await phone.advance(20_000);
    assert.equal(page.connState, 'RETRYING');
    const { connection } = phone.kits.ui;
    const ask = connection.getAllNets;
    let asks = 0;
    connection.getAllNets = (...given) => {
      asks += 1;
      return ask(...given);
    };
    page.probeService.vpnProcessCutHook(); // the connection to the process before this one
    await phone.advance(MINUTE);
    assert.equal(asks, 0);
  });

  for (const core of CORES) {
    test(`${core}: the system starts the VPN process again, which has no configuration then. The page waits for the network`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      await phone.network(false);
      await phone.advance(5000);
      await phone.restartVpn();
      for (const ms of [5000, 10 * MINUTE]) {
        await phone.advance(ms);
        assert.deepEqual([page.connState, held(), frozen()], ['RETRYING', 'computing', false], `${ms} ms`);
      }
      const starts = phone.vpnStarts.length;
      await phone.network(true);
      await phone.advance(MINUTE);
      assert.deepEqual([page.connState, held(), phone.vpnStarts.length], ['CONNECTED', 'computing', starts + 1]);
      assert.ok(phone.tunnel !== null && phone.core.running);
    });

    test(`${core}: and the user looks at LinkFlow meanwhile. That changes nothing`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      await phone.network(false);
      await phone.advance(5000);
      await phone.restartVpn();
      await phone.advance(MINUTE);
      for (let look = 0; look < 2; look += 1) {
        await phone.unlock();
        await phone.advance(20_000);
        assert.equal(page.connState, 'RETRYING');
        assert.doesNotMatch(page.homeFeedbackMessage, /config|sandbox/);
        await phone.lock();
      }
      await phone.advance(10 * MINUTE);
      assert.deepEqual([page.connState, held(), frozen()], ['RETRYING', 'computing', false]);
      await phone.network(true);
      await phone.advance(MINUTE);
      assert.deepEqual([page.connState, held()], ['CONNECTED', 'computing']);
      assert.ok(phone.tunnel !== null && phone.core.running);
    });

    test(`${core}: ended for memory, and the next VPN needs several attempts. The user looks at LinkFlow meanwhile`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(20_000);
      startsFail(3);
      explain(at);
      await phone.advance(2000);
      assert.equal(page.connState, 'RETRYING');
      for (let look = 0; look < 8 && page.connState !== 'CONNECTED'; look += 1) { // so that one of them finds it waiting for the next attempt
        await phone.screen(true);
        await phone.open();
        await phone.advance(700);
        await phone.screen(false);
        await phone.hide();
        await phone.advance(700);
      }
      await phone.advance(MINUTE);
      assert.deepEqual([page.connState, held()], ['CONNECTED', 'computing']);
      assert.ok(phone.tunnel !== null && phone.core.running);
    });

    test(`${core}: ended for memory in front, and the user locks the phone right after that`, async () => {
      const page = await connected({ core });
      await phone.advance(MINUTE);
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(5000);
      await phone.lock();
      assert.equal(page.connState, 'DISCONNECTED', 'the truth, although the system has not said a word');
      await phone.advance(10 * MINUTE);
      explain(at);
      await phone.advance(MINUTE);
      assert.deepEqual([page.connState, phone.vpnStarts.length, held()], ['CONNECTED', 2, 'computing']);
    });

    for (const [who, end, goesOn] of [['The VPN is lost', () => phone.kill('vpn'), true],
      ['The VPN is ended in the system settings', () => phone.stopVpn(), false]]) {
      test(`${core}: ${who} at night. The user looks for the fastest node in the morning${goesOn ? '' : ', and the search ends as before'}`, async () => {
        const page = await connected({ core });
        await phone.lock();
        await phone.advance(HOUR);
        end();
        await phone.advance(6 * HOUR);
        await phone.unlock();
        await phone.advance(20_000);
        assert.equal(page.connState, 'DISCONNECTED');
        page.smartPickRunning = true;
        await phone.network(false);
        await phone.network(true);
        await phone.advance(MINUTE);
        assert.equal(page.smartPickRunning, goesOn);
        page.smartPickRunning = false;
        assert.equal(phone.vpnStarts.length, 1, 'nothing connects by itself');
      });
    }

    test(`${core}: the VPN is lost at night. 「重连」 on the card starts it again`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      phone.kill('vpn');
      await phone.advance(6 * HOUR);
      assert.equal(page.connState, 'DISCONNECTED');
      await phone.screen(true);
      page.handleQuickSurfaceAction('reconnect');
      await phone.advance(20_000);
      assert.deepEqual([page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
    });

    test(`${core}: ended in front. LinkFlow says so within seconds`, async () => {
      const page = await connected({ core });
      await phone.advance(MINUTE);
      phone.kill('vpn');
      await phone.advance(5000);
      assert.equal(page.connState, 'DISCONNECTED');
      assert.match(page.homeFeedbackMessage, /VPN 已经停止/);
    });
  }
});

describe('the core ends just when the user has unlocked the phone', () => {
  // LinkFlow is asking the system then whether its VPN is still there, and may itself take it down for a new one meanwhile.
  for (const core of CORES) {
    for (const grants of [['computing'], []]) {
      for (const lookMs of [0, 500, 1400, 3000]) {
        for (const failing of [1, 2, 3]) {
          test(`${core}, ${grants.length > 0 ? 'with the task' : 'without a task'}: after ${lookMs} ms, and ${failing} of the next starts fail`, async () => {
            await connected({ core, grants });
            await phone.lock();
            await phone.advance(HOUR);
            await phone.unlock();
            await phone.advance(lookMs);
            startsFail(failing);
            phone.core.end();
            await phone.advance(20_000);
            assert.equal(phone.page.connState, 'CONNECTED', phone.page.homeFeedbackMessage);
            assert.ok(phone.tunnel !== null && phone.core.running);
          });
        }
      }
    }
  }
});

describe('the system starts no VPN for an app in the background', () => {
  /** Every start is refused as long as LinkFlow is not in front, or always. */
  function refusals(when = () => !phone.front, code = 16000053) {
    const { vpnExtension } = phone.kits.ui;
    const start = vpnExtension.startVpnExtensionAbility;
    const refused = [];
    vpnExtension.startVpnExtensionAbility = async (...given) => {
      if (when()) {
        refused.push(phone.now);
        throw Object.assign(new Error('synthetic refusal'), { code });
      }
      return start(...given);
    };
    return refused;
  }

  /** The network goes and comes, which is when LinkFlow connects again if it still wants to. */
  async function networkChange() {
    await phone.network(false);
    await phone.advance(5000);
    await phone.network(true);
    await phone.advance(MINUTE);
  }

  const ways = {
    'ended for memory': async () => {
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(20_000);
      explain(at);
    },
    'the VPN process started again, without its configuration': () => phone.restartVpn(),
    'ended for memory without a network, which returns': async () => {
      await phone.network(false);
      await phone.advance(5000);
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(20_000);
      explain(at);
      await phone.advance(MINUTE);
      await phone.network(true);
    }
  };

  for (const core of CORES) {
    for (const [way, ends] of Object.entries(ways)) {
      const begin = async (when) => {
        await connected({ core });
        await phone.lock();
        await phone.advance(HOUR);
        const refused = refusals(when);
        await ends();
        await phone.advance(2000);
        assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['RETRYING', 1]);
        assert.ok(refused.length >= 1);
        return refused;
      };
      const back = () => {
        assert.deepEqual([phone.page.connState, phone.vpnStarts.length, held()], ['CONNECTED', 2, 'computing'], phone.page.homeFeedbackMessage);
        assert.ok(phone.tunnel !== null && phone.core.running);
        assert.doesNotMatch(phone.page.homeFeedbackMessage, /synthetic|refus|ERR_/);
      };

      test(`${core}, ${way}: a glance at LinkFlow between two tries is enough`, async () => {
        const refused = await begin();
        await phone.unlock();
        await phone.advance(400);
        await phone.lock();
        await phone.advance(3000);
        back();
        const tries = refused.length;
        await phone.advance(HOUR);
        assert.equal(refused.length, tries);
      });

      test(`${core}, ${way}: opened while the next try is far away. It is made at once`, async () => {
        await begin();
        await phone.advance(28_000);
        assert.equal(phone.page.connState, 'RETRYING');
        await phone.unlock();
        await phone.advance(1500);
        back();
      });

      test(`${core}, ${way}: all tries refused. It does not go on asking, and connects when LinkFlow is opened`, async () => {
        const refused = await begin();
        await phone.advance(5 * MINUTE);
        const tries = refused.length;
        assert.ok(tries <= 6, `${tries} tries`);
        assert.equal(held(), null, 'there is nothing to hold on to');
        assert.equal(phone.page.connState, 'FAILED', 'and the cards do not say that it is being tried');
        await phone.advance(7 * HOUR);
        assert.equal(refused.length, tries);
        await phone.unlock();
        await phone.advance(1500);
        back();
      });

      test(`${core}, ${way}: all tries refused, and another VPN has come up since. It is not pushed out`, async () => {
        await begin();
        await phone.advance(HOUR);
        const theirs = { config: {}, fd: 99 };
        phone.tunnel = theirs;
        for (let i = 0; i < 2; i += 1) {
          await phone.unlock();
          await phone.advance(MINUTE);
          assert.deepEqual([phone.tunnel, phone.vpnStarts.length], [theirs, 1]);
          assert.equal(phone.page.homeFeedbackActionLabel, '重新连接');
          assert.match(phone.page.homeFeedbackMessage, /在后台/);
          assert.doesNotMatch(phone.page.homeFeedbackMessage, /[A-Za-z]{4}/, 'nothing that only a developer reads');
          await phone.lock();
          await phone.advance(HOUR);
        }
      });

      test(`${core}, ${way}: another VPN has come up between two tries. That one stays as well`, async () => {
        await begin();
        const theirs = { config: {}, fd: 99 };
        phone.tunnel = theirs;
        await phone.unlock();
        await phone.advance(1000);
        assert.equal(phone.page.controller.retryScheduler.hasPending(), false);
        await networkChange();
        assert.deepEqual([phone.tunnel, phone.vpnStarts.length], [theirs, 1]);
      });

      test(`${core}, ${way}: opened without a network. It waits for one, and connects then`, async () => {
        await begin();
        await phone.network(false);
        await phone.unlock();
        await phone.advance(MINUTE);
        assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['RETRYING', 1]);
        await phone.network(true);
        await phone.advance(5000);
        back();
      });

      for (const [when, wait] of [['between two tries', 0], ['when they have all been refused', HOUR]]) {
        test(`${core}, ${way}: the page's process is ended ${when}. The next page knows what has happened`, async () => {
          await begin();
          await phone.advance(wait);
          phone.kill('ui');
          await phone.advance(5 * HOUR);
          await phone.screen(true);
          await phone.open();
          await phone.advance(5000);
          if (way.startsWith('ended for memory')) {
            back();
            assert.match(phone.page.homeFeedbackMessage, /已自动重新连接/);
          } else { // the system has given no reason, so this one is up to the user
            assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel, phone.vpnStarts.length], ['DISCONNECTED', '重新连接', 1]);
            assert.match(phone.page.homeFeedbackMessage, /VPN 已经停止/);
          }
        });

        test(`${core}, ${way}: the page's process is ended ${when}, and the key on the card says disconnect. So it stays`, async () => {
          await begin();
          await phone.advance(wait);
          phone.kill('ui');
          await phone.advance(HOUR);
          phone.storage.set('linkflowPendingNotificationAction', 'disconnect');
          await phone.screen(true);
          await phone.open();
          await phone.advance(MINUTE);
          await phone.lock();
          phone.kill('ui');
          await phone.advance(HOUR);
          await phone.screen(true);
          await phone.open();
          await phone.advance(MINUTE);
          assert.deepEqual([phone.page.connState, phone.vpnStarts.length, phone.page.homeFeedbackMessage], ['DISCONNECTED', 1, '']);
        });
      }

      for (const [when, wait] of [['between two tries', 0], ['when they have all been refused', 10 * MINUTE]]) {
        test(`${core}, ${way}: disconnected with the key on the card ${when}. That is the end of it`, async () => {
          await begin();
          await phone.advance(wait);
          phone.storage.set('linkflowPendingNotificationAction', 'disconnect');
          await phone.unlock();
          await phone.advance(MINUTE);
          await phone.lock();
          await phone.advance(HOUR);
          await phone.unlock();
          await phone.advance(MINUTE);
          assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['DISCONNECTED', 1]);
        });
      }

      test(`${core}, ${way}: refused in front as well. Then it is up to the user`, async () => {
        const refused = await begin(() => true);
        await phone.advance(HOUR);
        const behind = refused.length;
        await phone.unlock();
        await phone.advance(5 * MINUTE);
        const all = refused.length;
        assert.ok(all > behind && all <= behind + 6, `${behind} tries, then ${all - behind}`);
        assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel], ['FAILED', '重新连接']);
        await phone.lock();
        await phone.advance(HOUR);
        await phone.unlock();
        await phone.advance(5 * MINUTE);
        assert.deepEqual([refused.length, phone.vpnStarts.length], [all, 1]);
      });
    }

    for (const seconds of [1, 4, 10, 40]) {
      test(`${core}: it refuses for ${seconds} s only. The VPN is back without anybody touching the phone`, async () => {
        await connected({ core });
        await phone.lock();
        await phone.advance(HOUR);
        const at = phone.now;
        const refused = refusals(() => phone.now < at + seconds * 1000);
        phone.kill('vpn');
        explain(at);
        await phone.advance(MINUTE);
        assert.ok(refused.length >= 1);
        assert.equal(phone.page.probeService.startRefused, false, 'the last one it has let through');
        assert.deepEqual([phone.page.connState, phone.vpnStarts.length, held(), phone.screenOn], ['CONNECTED', 2, 'computing', false]);
        assert.ok(phone.tunnel !== null && phone.core.running);
      });
    }

    test(`${core}: refused once, then let through, and an hour later both processes are ended. The next page speaks of that end`, async () => {
      await connected({ core });
      await phone.lock();
      await phone.advance(3 * HOUR);
      const at = phone.now;
      const refused = refusals(() => phone.now < at + 1000);
      phone.kill('vpn');
      explain(at);
      await phone.advance(HOUR);
      assert.deepEqual([phone.page.connState, refused.length, phone.vpnStarts.length], ['CONNECTED', 1, 2]);
      phone.kill('vpn');
      phone.kill('ui');
      await phone.advance(HOUR);
      await phone.screen(true);
      await phone.open();
      await phone.advance(5000);
      assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel], ['DISCONNECTED', '重新连接']);
      assert.match(phone.page.homeFeedbackMessage, /VPN 已经停止，最后一次正常记录是 01:0/);
    });

    for (const [when, leaves] of [['asked in the background, refused in front', false], ['asked in front, refused in the background', true]]) {
      test(`${core}: ${when}. The next try does not wait for its turn`, async () => {
        const page = await connected({ core });
        if (!leaves) {
          await phone.lock();
        }
        refusals();
        const { vpnExtension } = phone.kits.ui;
        const next = vpnExtension.startVpnExtensionAbility;
        let answer = null;
        vpnExtension.startVpnExtensionAbility = async () => {
          vpnExtension.startVpnExtensionAbility = next;
          await new Promise((resolve) => { answer = resolve; });
          throw Object.assign(new Error('synthetic refusal'), { code: 16000053 });
        };
        const at = phone.now;
        phone.kill('vpn');
        explain(at);
        await phone.advance(1000);
        assert.equal(typeof answer, 'function', 'asked, and not answered yet');
        if (leaves) {
          await phone.screen(false);
          await phone.hide();
          answer();
          await phone.advance(100);
        }
        await phone.screen(true);
        await phone.open();
        await phone.advance(100);
        if (!leaves) {
          answer();
        }
        await phone.advance(700);
        assert.deepEqual([page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
      });
    }

    test(`${core}: the VPN had given up at night. What it said then does not end the next tries`, async () => {
      const page = await connected({ core });
      await phone.lock();
      const { native } = phone.kits.vpn;
      const start = native.startCore;
      startsFail(Infinity);
      phone.core.end();
      await phone.advance(HOUR);
      await phone.unlock();
      await phone.advance(1000);
      assert.equal(page.connState, 'FAILED');
      native.startCore = start;
      const at = phone.now;
      const refused = refusals(() => phone.now < at + 2000);
      await page.handleToggleConnection();
      await phone.advance(MINUTE);
      assert.ok(refused.length >= 1);
      assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
    });

    test(`${core}: a refusal for good, whatever LinkFlow does. That is not made up for`, async () => {
      await connected({ core });
      await phone.lock();
      const refused = refusals(() => true, 401);
      await phone.restartVpn();
      await phone.advance(HOUR);
      assert.deepEqual([phone.page.connState, refused.length], ['FAILED', 1]);
      await phone.unlock();
      await phone.advance(10 * MINUTE);
      assert.deepEqual([phone.page.connState, refused.length, phone.page.homeFeedbackActionLabel], ['FAILED', 1, '重新连接']);
    });

    test(`${core}: it lets LinkFlow start the VPN in the end, and the core does not come up. That is not made up for`, async () => {
      const page = await connected({ core });
      await phone.lock();
      const at = phone.now;
      refusals(() => phone.now < at + 1000);
      startsFail(Infinity);
      await phone.restartVpn();
      await phone.advance(HOUR);
      const starts = phone.vpnStarts.length;
      assert.ok(starts >= 2);
      assert.equal(page.connState, 'FAILED');
      await phone.unlock();
      await phone.advance(10 * MINUTE);
      assert.deepEqual([page.connState, phone.vpnStarts.length, page.homeFeedbackActionLabel], ['FAILED', starts, '重新连接']);
    });

    test(`${core}: one night another VPN was there in the end, and in the next one it happens again`, async () => {
      await connected({ core });
      const refused = refusals();
      for (const night of [1, 2]) {
        await phone.lock();
        await phone.restartVpn();
        await phone.advance(HOUR);
        assert.equal(phone.page.connState, 'FAILED');
        if (night === 1) {
          phone.tunnel = { config: {}, fd: 99 };
          await phone.unlock();
          await phone.advance(MINUTE);
          assert.equal(phone.vpnStarts.length, 1);
          phone.tunnel = null;
          await tap();
          assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
        }
      }
      await phone.unlock();
      await phone.advance(1500);
      assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 3], `${refused.length} refused`);
    });

    test(`${core}: begun in front, and the user leaves before it has worked`, async () => {
      await connected({ core });
      const refused = refusals();
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(5000);
      startsFail(1);
      explain(at);
      await phone.advance(500);
      await phone.lock();
      await phone.advance(HOUR);
      await phone.unlock();
      await phone.advance(1500);
      assert.equal(phone.page.connState, 'CONNECTED', `${refused.length} refused`);
    });
  }
});

describe('what is waited for, and what is kept for the next page', () => {
  test('tries that the system has refused in the background are made up for once, in front, and only as long as LinkFlow may', () => {
    const { SystemEndReconnectPolicy } = app.code.ui;
    const at = (state, hidden) => ({ state, hidden, loss: null, lost: null });
    const putOff = () => {
      const policy = new SystemEndReconnectPolicy();
      policy.putOff('synthetic range', 10);
      policy.follow(at('FAILED', true), 11);
      return policy;
    };
    let policy = putOff();
    assert.equal(policy.take(at('FAILED', true), true, 12), false, 'not in the background');
    assert.equal(policy.current(), null, 'there is no reason to tell');
    assert.ok(policy.take(at('FAILED', false), true, 13));
    assert.deepEqual([policy.isSameRange('synthetic range'), policy.isSameRange('another')], [true, false]);
    assert.ok(policy.holds(at('FAILED', false)));
    policy.start(false, 14);
    policy.sessionBegan();
    assert.equal(policy.current(), null, 'nor a time');
    policy.follow(at('FAILED', false), 15);
    assert.equal(policy.take(at('FAILED', false), true, 16), false, 'once');
    policy = putOff();
    assert.ok(policy.take(at('FAILED', false), true, 13));
    policy.start(false, 14);
    policy.sessionBegan();
    policy.follow(at('CONNECTED', false), 15);
    assert.deepEqual([policy.current(), policy.getReport().lastResult], [null, 'connected']);
    policy = putOff();
    assert.equal(policy.take(at('FAILED', false), false, 12), false, 'the switch is off');
    assert.equal(policy.take(at('FAILED', false), true, 13), false, 'and that settles it');
    policy = putOff();
    policy.sessionStopped();
    assert.equal(policy.take(at('FAILED', false), true, 12), false, 'the user has disconnected');
  });

  test('only for the reason, and only of a VPN that may return', () => {
    const { SystemEndReconnectPolicy } = app.code.ui;
    const at = (cause, bar = '') => ({ state: 'DISCONNECTED', hidden: true, lost: { scopeFingerprint: 'synthetic', bar },
      loss: { cause, systemReason: '', lastAliveAtMs: 1, endedAtMs: 2, noticedAtMs: 3, noticeReceivedAtMs: 0, lastSample: null } });
    const may = (...given) => new SystemEndReconnectPolicy().mayReturn(at(...given), true);
    assert.deepEqual(['unknown', 'low_memory', 'system_ended', 'crash', 'ended_outside'].map((cause) => may(cause)), [true, true, false, false, false]);
    assert.deepEqual(['gave_up', 'other_vpn'].map((bar) => may('unknown', bar)), [false, false]);
    const policy = new SystemEndReconnectPolicy();
    assert.equal(policy.mayReturn({ ...at('unknown'), loss: null }, true), false, 'nothing is lost');
    assert.equal(policy.mayReturn(at('low_memory'), false), false, 'it must not');
    assert.ok(policy.take(at('low_memory'), true, 10));
    policy.drop('range_changed');
    assert.equal(policy.mayReturn(at('low_memory'), true), false, 'that one is settled');
  });

  test('a VPN that repairs itself, or waits for a network to do so, has not given up', () => {
    const { VpnStateReconciler } = app.code.ui;
    const says = (episodeStage) => VpnStateReconciler.isRepairingItself({ recoverySummary: { episodeStage } });
    assert.deepEqual(['RECOVERY_SCHEDULED', 'RECOVERY_IN_FLIGHT', 'OFFLINE_PAUSED'].map(says), [true, true, true]);
    assert.deepEqual(['IDLE', 'AWAITING_VERIFICATION', 'TERMINAL_FAILURE', ''].map(says), [false, false, false, false]);
    assert.equal(VpnStateReconciler.isRepairingItself({}), false);
  });

  test('the record of an ended session counts once, and only as long as nothing has begun', async () => {
    await connected();
    const bridge = phone.page.probeService.getBridge();
    const [live, ui] = [bridge.loadExtensionSnapshot(), bridge.loadUiControlState()];
    const over = { ...live, extensionAlive: false };
    const write = (ext, control) => { // as they are, without the rules for what may follow what
      bridge.writeAtomicText(bridge.getExtensionSnapshotPath(), JSON.stringify(ext));
      bridge.writeAtomicText(bridge.getUiControlPath(), JSON.stringify(control));
    };
    const kept = (ext, control) => {
      bridge.setEndedSessionAside(live, ui.updatedAtMs);
      write(ext, control);
      return bridge.takeEndedSession()?.requestId ?? null;
    };
    assert.equal(kept(over, ui), live.requestId);
    assert.equal(bridge.takeEndedSession(), null, 'once');
    assert.equal(kept(live, ui), null, 'it lives');
    assert.equal(kept({ ...over, requestId: 'synthetic' }, ui), null, 'another one has ended since');
    assert.equal(kept(over, { ...ui, updatedAtMs: ui.updatedAtMs + 1 }), null, 'the user has done something since');
  });
});

describe('the system starts the VPN process again, and nobody there has the configuration', () => {
  /** Connected and locked. Then the page's process is ended; with `taken` the user has opened LinkFlow since, which took on the VPN. */
  async function withoutTheFirstPage(core, taken, before = () => {}) {
    await connected({ core });
    await phone.lock();
    await phone.advance(HOUR);
    phone.kill('ui');
    await phone.advance(HOUR);
    if (taken) {
      await phone.screen(true);
      await phone.open();
      await phone.advance(20_000);
      assert.equal(phone.page.connState, 'CONNECTED');
      await phone.lock();
      await phone.advance(HOUR);
      assert.equal(held(), 'computing');
    }
    before();
    await phone.settle();
    const at = phone.now;
    await phone.restartVpn();
    await phone.advance(20_000);
    return at;
  }

  for (const core of CORES) {
    test(`${core}: a page that has only taken the VPN on starts it again once the system has said why`, async () => {
      const at = await withoutTheFirstPage(core, true);
      assert.deepEqual([phone.page.connState, held(), phone.vpnStarts.length], ['DISCONNECTED', 'computing', 1], 'the truth meanwhile');
      explain(at);
      await phone.advance(MINUTE);
      assert.deepEqual([phone.page.connState, held(), phone.vpnStarts.length], ['CONNECTED', 'computing', 2]);
      assert.ok(phone.tunnel !== null && phone.core.running && !phone.screenOn);
    });

    for (const [page, taken, goes] of [['a page that has only taken the VPN on', true, false],
      ['a page that has only taken the VPN on, and that one is ended as well', true, true], ['no page', false, false]]) {
      test(`${core}: ${page}, and the system says nothing. The user reads what there is to say, once`, async () => {
        await withoutTheFirstPage(core, taken);
        if (goes) {
          phone.kill('ui');
        }
        await phone.advance(6 * HOUR);
        await (phone.page !== null ? phone.unlock() : phone.screen(true).then(() => phone.open()));
        await phone.advance(20_000);
        assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel, phone.vpnStarts.length], ['DISCONNECTED', '重新连接', 1]);
        assert.match(phone.page.homeFeedbackMessage, /VPN 已经停止.*系统暂时没有说明原因/);
        phone.kill('ui');
        await phone.open();
        await phone.advance(5000);
        assert.deepEqual([phone.page.connState, phone.page.homeFeedbackMessage, phone.vpnStarts.length], ['DISCONNECTED', '', 1]);
        await tap();
        assert.equal(phone.page.connState, 'CONNECTED', 'one tap is enough');
      });

      if (taken && !goes) {
        continue; // above: it does not take the user to open LinkFlow
      }
      test(`${core}: ${page}. The VPN is back when LinkFlow is opened, if memory was the reason`, async () => {
        const at = await withoutTheFirstPage(core, taken);
        if (goes) {
          phone.kill('ui');
        }
        await phone.advance(6 * HOUR);
        await phone.screen(true);
        await phone.open();
        explain(at);
        await phone.advance(20_000);
        assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['CONNECTED', 2]);
        assert.match(phone.page.homeFeedbackMessage, /系统因内存不足.*已自动重新连接/);
      });
    }
  }

  for (const core of CORES) {
    test(`${core}: a page that has only taken the VPN on, and the VPN was repairing itself`, async () => {
      await withoutTheFirstPage(core, true, () => {
        startsFail(1);
        phone.core.end();
      });
      assert.deepEqual([phone.page.connState, held()], ['DISCONNECTED', 'computing']);
      await phone.unlock();
      await phone.advance(5000);
      assert.match(phone.page.homeFeedbackMessage, /VPN 已经停止/);
    });

    test(`${core}: the user looks at LinkFlow twice before the page has started the VPN again. It does so all the same`, async () => {
      const page = await connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      await phone.restartVpn();
      for (let waited = 0; page.connState !== 'RETRYING' && waited < 5000; waited += 100) {
        await phone.advance(100);
      }
      for (let look = 0; look < 2; look += 1) {
        assert.deepEqual([page.connState, phone.vpnStarts.length], ['RETRYING', 1]);
        await phone.screen(true);
        await phone.open();
        await phone.advance(200);
        await phone.screen(false);
        await phone.hide();
        await phone.advance(200);
      }
      await phone.advance(5000);
      assert.deepEqual([page.connState, held(), phone.vpnStarts.length], ['CONNECTED', 'computing', 2]);
      assert.ok(phone.tunnel !== null && phone.core.running);
    });

    test(`${core}: LinkFlow is just being opened`, async () => {
      await connected({ core });
      await phone.lock();
      phone.kill('ui');
      await phone.advance(HOUR);
      phone.freeze('vpn'); // so that its answer takes a moment
      await phone.screen(true);
      await phone.open();
      assert.equal(phone.page.connState, 'CONNECTING');
      await phone.restartVpn();
      await phone.advance(20_000);
      assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel], ['DISCONNECTED', '重新连接']);
      assert.match(phone.page.homeFeedbackMessage, /VPN 已经停止/);
    });

    for (const taken of [true, false]) {
      test(`${core}: the VPN had given up before, and ${taken ? 'the page had only taken it on' : 'the page had started it'}. That stays what the user reads`, async () => {
        await connected({ core });
        await phone.lock();
        await phone.advance(HOUR);
        if (taken) {
          phone.kill('ui');
          await phone.screen(true);
          await phone.open();
          await phone.advance(20_000);
          await phone.lock();
          await phone.advance(HOUR);
        }
        startsFail(Infinity);
        phone.core.end();
        await phone.advance(10 * MINUTE);
        assert.equal(phone.page.connState, 'FAILED');
        await phone.restartVpn();
        await phone.advance(6 * HOUR);
        await phone.unlock();
        await phone.advance(20_000);
        assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel, phone.vpnStarts.length], ['FAILED', '重新连接', 1]);
        assert.match(phone.page.homeFeedbackMessage, /自动恢复没有成功/);
      });
    }

    test(`${core}: LinkFlow may not reconnect by itself. The user reads plain words, and one tap is enough`, async () => {
      await connected({ core });
      await toggle('onToggleAutoReconnect', false);
      await phone.lock();
      await phone.advance(HOUR);
      const at = phone.now;
      await phone.restartVpn();
      await phone.advance(20_000);
      explain(at);
      await phone.advance(HOUR);
      assert.deepEqual([phone.page.connState, phone.vpnStarts.length], ['DISCONNECTED', 1]);
      await phone.unlock();
      await phone.advance(20_000);
      assert.deepEqual([phone.page.connState, phone.page.homeFeedbackActionLabel, phone.vpnStarts.length], ['DISCONNECTED', '重新连接', 1]);
      assert.match(phone.page.homeFeedbackMessage, /系统因内存不足.*结束了后台 VPN/);
      await tap();
      assert.equal(phone.page.connState, 'CONNECTED');
    });
  }

  test('the user has disconnected before: whatever the system starts, nothing connects and nothing is told', async () => {
    await connected();
    await tap();
    assert.equal(phone.page.connState, 'DISCONNECTED');
    phone.kill('ui');
    phone.startVpn(phone.want);
    await phone.advance(HOUR);
    await phone.open();
    explain(phone.now - HOUR);
    await phone.advance(20_000);
    assert.deepEqual([phone.page.connState, phone.page.homeFeedbackMessage, phone.tunnel], ['DISCONNECTED', '', null]);
  });
});

describe('the node in use', () => {
  /** Connected through the first node with the second one as its backup, and locked. */
  async function withBackup(core) {
    const page = await withNode({ core });
    const [first, second] = page.allSavedNodes.map((n) => n.profileId);
    page.applyNodeFailoverSave(page.nodeFailoverStore.addCandidate(second, first), 'list');
    page.applyNodeFailoverSave(page.nodeFailoverStore.setEnabled(true, first, [first, second]), 'switch');
    assert.equal(page.failoverSettings.enabled, true);
    await tap();
    assert.equal(page.connState, 'CONNECTED');
    await phone.lock();
    await phone.advance(HOUR);
    const tag = (id) => app.code.ui.SmartRoutingRules.buildOutboundTagForProfile(id);
    return { page, first, second, tag };
  }

  for (const core of CORES) {
    test(`${core}: the core has gone on with the backup by itself, and that is what LinkFlow shows as soon as it is opened`, async () => {
      const { page, second, tag } = await withBackup(core);
      phone.core.goOnWith(tag(second));
      await phone.advance(HOUR);
      await phone.unlock();
      assert.equal(page.profileStore.getSelectedProfileId(), second, 'at once');
      assert.match(page.homeFeedbackMessage, /已自动换到备用节点/);
      assert.equal(phone.vpnStarts.length, 1);
    });

    test(`${core}: then the system ends that VPN. The next one begins with the node that worked`, async () => {
      const { page, second, tag } = await withBackup(core);
      phone.core.goOnWith(tag(second));
      await phone.screen(true); // the VPN process writes down what it has
      await phone.advance(5000);
      await phone.screen(false);
      await phone.advance(HOUR);
      const at = phone.now;
      phone.kill('vpn');
      await phone.advance(20_000);
      explain(at);
      await phone.advance(MINUTE);
      assert.equal(page.connState, 'CONNECTED');
      assert.equal(page.profileStore.getSelectedProfileId(), second);
      assert.equal(phone.core.report().node, tag(second));
    });

    test(`${core}: the VPN process gives up at night. The page starts again with the backup, and nobody has to look`, async () => {
      const { page, second, tag } = await withBackup(core);
      const { vpn } = phone;
      for (let i = 0; i < 9 && phone.vpn === vpn && vpn.recoveryExecutor.getStats().episodeStage !== 'TERMINAL_FAILURE'; i++) {
        vpn.recoveryExecutor.reportFault(vpn.activeGeneration, `synthetic-${phone.now}`, 'FAKE_TUNNEL_FAILURE', 'synthetic');
        await phone.advance(20_000);
      }
      await phone.advance(MINUTE);
      assert.ok(!phone.screenOn);
      assert.deepEqual([page.connState, phone.vpnStarts.length, held()], ['CONNECTED', 2, 'computing']);
      assert.equal(phone.core.report()?.node ?? tag(page.profileStore.getSelectedProfileId()), tag(second));
      await phone.advance(HOUR);
      assert.equal(phone.vpnStarts.length, 2, 'once');
    });
  }
});

describe('the page is awake now', () => {
  for (const core of CORES) {
    test(`${core}: a look at the phone costs the VPN no more than with a page that is frozen`, async () => {
      const spent = {};
      for (const grants of [[], ['computing']]) {
        await connected({ core, grants });
        await phone.lock();
        await phone.advance(HOUR);
        const before = { ...phone.work };
        for (let i = 0; i < 20; i++) {
          await phone.screen(true);
          await phone.advance(20_000);
          await phone.screen(false);
          await phone.advance(5 * MINUTE);
        }
        spent[grants.length] = { ui: phone.work.ui - before.ui, vpn: phone.work.vpn - before.vpn };
        assert.equal(phone.powerMode, 'screen_off', 'the core sleeps');
        assert.ok(spent[grants.length].vpn > 0, 'the VPN hears of the screen by itself');
        phone.discard();
      }
      assert.equal(spent[1].vpn, spent[0].vpn);
      assert.ok(spent[1].ui <= 20 * 70, `${spent[1].ui} turns and file calls of the page`); // that the system tells it at all
    });

    test(`${core}: it is hidden before the screen is off, and the core sleeps all the same`, async () => {
      await connected({ core });
      await phone.screen(true);
      await phone.hide();
      await phone.screen(false);
      await phone.advance(10 * MINUTE);
      assert.equal(phone.powerMode, 'screen_off');
      await phone.screen(true);
      await phone.open();
      await phone.advance(3000);
      assert.equal(phone.page.isScreenActiveUi, true);
      assert.equal(phone.page.controller.isScreenActive, true);
      assert.notEqual(phone.powerMode, 'screen_off');
    });
  }

  test('and nobody does anything at all between two runs of the traffic', async () => {
    await connected();
    await phone.lock();
    await phone.advance(31 * MINUTE);
    assert.deepEqual([frozen(), phone.dialed.length], [false, 1]);
    const before = { ...phone.work };
    await phone.advance(25 * MINUTE);
    assert.deepEqual([phone.work, phone.dialed.length], [before, 1], 'turns and file calls of both processes');
    await phone.advance(8 * HOUR);
    assert.equal(phone.dialed.length, 17);
    for (const [who, most] of [['ui', 30], ['vpn', 60]]) { // 16 runs
      assert.ok(phone.work[who] - before[who] <= 16 * most, `${who}: ${phone.work[who] - before[who]} turns and file calls in eight hours`);
    }
    assert.deepEqual([phone.jobsOf('ui').length, phone.jobsOf('vpn').length], [0, 1], 'one timer');
  });
});

describe('what the user reads', () => {
  const texts = (locale) => app.code.ui.LocaleManager.getBundle(locale, locale);

  test('the row says what it is for, what it costs, and that it is no promise', () => {
    for (const [locale, parts] of Object.entries({
      'zh-Hans': [/通知/, /移除/, /仍可能/], 'zh-Hant': [/通知/, /移除/, /仍可能/], en: [/notification/i, /remov/i, /may still/i]
    })) {
      const { settingsBackgroundKeepTitle: title, settingsBackgroundKeepDesc: text, settingsPermBackgroundKeep: details } = texts(locale);
      assert.ok(title?.length > 0 && title.length <= 24, locale);
      parts.forEach((part) => assert.match(text ?? '', part, locale));
      for (const part of [/30/, /223\.5\.5\.5/, /15 KB/]) {
        assert.match(details, part, locale);
      }
      assert.doesNotMatch(details, /如果|granted|grants/, 'the traffic does not depend on the type');
    }
  });

  test('so does the one below it: what goes with the notice, what stays, and what it costs', () => {
    for (const [locale, parts] of Object.entries({
      'zh-Hans': [/后台任务/, /通知/, /流量照常/, /内存不足.*更早/, /打开 LinkFlow.*重连/], 'zh-Hant': [/背景任務/, /通知/, /流量照常/, /記憶體不足.*更早/, /開啟 LinkFlow.*重連/],
      en: [/background task/i, /notification/i, /traffic goes on/i, /memory is low.*sooner/i, /reconnects.*opened/i]
    })) {
      const { settingsBackgroundKeepQuietTitle: title, settingsBackgroundKeepQuietDesc: text, settingsPermBackgroundKeep: details } = texts(locale);
      assert.ok(title?.length > 0 && title.length <= 24, locale);
      parts.forEach((part) => assert.match(text ?? '', part, locale));
      assert.ok(details.includes(title), `${locale}: the permission is not used then`);
    }
    const page = fs.readFileSync(path.join(MAIN, 'ets', 'ui', 'SettingsTabView.ets'), 'utf8');
    const row = page.indexOf('settingsBackgroundKeepQuietTitle');
    const shown = page.lastIndexOf('if (this.allowBackgroundRun && this.backgroundKeepEnabled) {', row);
    assert.ok(shown > page.indexOf('settingsBackgroundKeepDesc') && row - shown < 400, 'only where it changes something');
  });

  const view = (more = {}) => ({ state: 'idle', type: 'computing', lastCode: 9800005, lastReason: 4, connected: true, quiet: false, traffic: null, ...more });

  test('and every state of it, in three languages', () => {
    const { BackgroundKeepPresenter } = app.code.ui;
    for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
      const say = (more) => BackgroundKeepPresenter.describe(view(more), phone?.now ?? EVENING, locale);
      assert.equal(say({}), '', 'nothing as long as there is nothing');
      const said = [say({ state: 'held' }), say({ state: 'held', type: 'transfer' }), say({ state: 'suspended' }), say({ state: 'removed' }),
        say({ state: 'cancelled' }), say({ state: 'refused' }), say({ quiet: true })];
      assert.equal(new Set(said).size, said.length, `${locale}: ${said.join(' | ')}`);
      assert.ok(said.every((text) => text.length > 5 && text.length < (locale === 'en' ? 260 : 110)), locale);
      assert.equal(said.every((text) => /[\u4e00-\u9fff]/.test(text)), locale !== 'en', locale);
      said.forEach((text) => assert.match(text, /15 KB/, 'the traffic, whatever became of the task'));
      assert.match(said[0], /计算任务|計算任務|computing/);
      assert.match(said[1], /数据传输|資料傳輸|data transfer/);
      assert.match(said[4], /4/);
      assert.match(said[5], /9800005/);
      assert.match(said[6], /没有.*通知|沒有.*通知|no notification/);
      assert.doesNotMatch(say({ state: 'removed', connected: false }), /15 KB/, 'no traffic without a VPN');
      assert.equal(say({ quiet: true, connected: false }), '');
    }
  });

  test('how often the traffic was made, and when last', () => {
    const { BackgroundKeepPresenter } = app.code.ui;
    const at = Date.parse('2026-12-24T06:02:10+08:00');
    const traffic = { runs: 16, failures: 0, bytes: 270_000, lastAtMs: at, lastCode: 0 };
    for (const [locale, all, some] of [['zh-Hans', /已有 16 次，最近一次 06:02/, /已有 14 次。最近一次 06:02 没有成功（代码 2301101）/],
      ['zh-Hant', /已有 16 次，最近一次 06:02/, /已有 14 次。最近一次 06:02 沒有成功（代碼 2301101）/], ['en', /16 times so far, last at 06:02/, /14 times so far.*06:02 failed \(code 2301101\)/]]) {
      const say = (more, now = at + HOUR) => BackgroundKeepPresenter.describe(view({ quiet: true, traffic: { ...traffic, ...more } }), now, locale);
      assert.match(say({}), all);
      assert.match(say({ failures: 2, lastCode: 2301101 }), some);
      assert.doesNotMatch(say({ runs: 0, lastAtMs: 0 }), /\d\d:\d\d/);
      assert.match(say({}, at + 24 * HOUR), /12-24 06:02/, 'the day, if it was another one');
    }
  });

  test('and the settings page has the figures of the VPN process', async () => {
    await connected({ quiet: true });
    assert.match(status(), /没有.*通知.*每 30 分钟产生约 15 KB 流量。$/);
    await phone.lock();
    await phone.advance(8 * HOUR);
    await look();
    const last = app.code.ui.NodeFailoverPolicy.formatClock(phone.dialed.at(-1).at, phone.now);
    assert.ok(status().endsWith(`已有 16 次，最近一次 ${last}。`), status());
    await tap();
    assert.equal(status(), '');
    await tap();
    assert.match(status(), /流量。$/, 'the next connection counts for itself');
    await quietSwitch(false);
    assert.match(status(), /计算任务/);
  });

  test('traditional characters for those who chose them', () => {
    const { BackgroundKeepPresenter } = app.code.ui;
    const traffic = { runs: 3, failures: 1, bytes: 30_000, lastAtMs: EVENING, lastCode: -1 };
    for (const more of [{ quiet: true }, ...['held', 'suspended', 'removed', 'cancelled', 'refused'].map((state) => ({ state }))]) {
      const [hans, hant] = ['zh-Hans', 'zh-Hant'].map((locale) => BackgroundKeepPresenter.describe(view({ traffic, ...more }), EVENING, locale));
      assert.notEqual(hans, hant);
      assert.match(hans, /[额统务]/);
      assert.doesNotMatch(hant, /[额统务开产钟没显]/);
    }
  });

  test('and why the VPN is not back, in every language', () => {
    const { HomeRuntimePresenter, LocaleManager } = app.code.ui;
    const at = { state: 'FAILED', errorCode: 'ERR_START_REFUSED', errorMessage: 'synthetic', reattachTimedOut: false, shownIsError: false,
      shownActionKind: '', shownSecondaryActionKind: '', vpnLoss: null, vpnReturn: null };
    const [hans, hant, en] = ['zh-Hans', 'zh-Hant', 'en'].map((locale) => {
      const texts = LocaleManager.getBundle(locale, locale);
      const said = HomeRuntimePresenter.feedback(at, () => texts);
      assert.deepEqual([said.kind, said.actionLabel, said.actionKind], ['set', texts.homeRetryConnectAction, 'retry_connect']);
      return said.message;
    });
    assert.match(hans, /系统没有允许在后台重新启动 VPN.*「重新连接」/);
    assert.match(hant, /系統沒有允許在背景重新啟動 VPN.*「重新連線」/);
    assert.match(en, /^The system did not allow .*Reconnect/);
    assert.doesNotMatch(en, /[\u4e00-\u9fff]/);
  });

  test('the report has numbers and fixed words only', async () => {
    await connected();
    const told = report();
    assert.deepEqual([told.enabled, told.quiet], [true, false]);
    assert.equal(told.state, 'held');
    assert.equal(told.type, 'computing');
    for (const [key, value] of Object.entries(told)) {
      assert.ok(['number', 'boolean'].includes(typeof value) || ['held', 'computing'].includes(value), `${key}: ${value}`);
    }
  });

  test('and no word that is not one of its own', async () => {
    await connected();
    const raw = JSON.parse(phone.page.controller.exportAnonymousDiagnosticsReport().previewJson);
    Object.assign(raw.backgroundKeep, { state: 'synthetic word', type: 'synthetic word', lastCode: 'synthetic word' });
    Object.assign(raw, { backgroundKeepQuiet: 'synthetic word', keepTraffic: { runs: 'synthetic word', lastAtMs: 'synthetic word', resolver: 'synthetic word' } });
    const made = app.code.ui.DiagnosticsReportExport.buildFromSanitizedJson(JSON.stringify(raw), phone.now);
    assert.doesNotMatch(made.fullJson, /synthetic word/);
  });
});

describe('what the package declares', () => {
  const module = () => fs.readFileSync(path.join(MAIN, 'module.json5'), 'utf8');

  test('declares both modes with the standard permission only, no restricted ACL', () => {
    const permissions = [...module().matchAll(/"name":\s*"(ohos\.permission\.[^"]+)"/g)].map((m) => m[1]).sort();
    assert.deepEqual(permissions, ['ohos.permission.GET_NETWORK_INFO', 'ohos.permission.INTERNET',
      'ohos.permission.KEEP_BACKGROUND_RUNNING']);
    const modes = [...module().matchAll(/"backgroundModes":\s*\[([^\]]*)\]/g)].map((m) => m[1].match(/\w+/g));
    assert.deepEqual(modes, [['taskKeeping', 'dataTransfer']]);
    const page = module().slice(module().indexOf('"abilities"'), module().indexOf('"extensionAbilities"'));
    assert.match(page, /"backgroundModes"/, 'the page asks, not the VPN');
  });

  test('the traffic belongs to the VPN process alone', () => {
    const { ui, vpn } = app.code;
    assert.deepEqual([ui.KeepTraffic, typeof vpn.KeepTraffic], [undefined, 'function'], 'the page does not even load it');
  });

  test('only one file of the app speaks to the system about such tasks', () => {
    const files = fs.readdirSync(path.join(MAIN, 'ets'), { recursive: true }).filter((f) => f.endsWith('.ets') &&
      /backgroundTaskManager|BackgroundTasksKit/.test(fs.readFileSync(path.join(MAIN, 'ets', f), 'utf8')));
    assert.deepEqual(files.map((f) => f.split(path.sep).join('/')), ['services/BackgroundKeepService.ets']);
  });
});
