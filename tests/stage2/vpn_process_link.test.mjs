// When memory runs short the system ends processes by rank, and it does not look at their size. A VPN process that nobody is
// connected to ranks below every ordinary app in the background, so it is among the first to go. While LinkFlow's own process
// lives, it therefore holds on to the VPN process of the running session. These tests run the whole app (whole_app.mjs) with
// the system's side of it as its public source has it: starting, connecting, stopping, and who goes first. That the phone
// ranks the same way can only be seen on the phone. LINKFLOW_ROOT runs them against another tree.
import { test, describe, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Core, Phone, HOUR, MINUTE, SELF } from './whole_app.mjs';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const CORES = ['sing-box', 'mini-box'];
const FRONT = 100;    // behind a page in front
const BEHIND = 400;   // behind a page in the background: where ordinary apps in the background are
const ALONE = 500;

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

/** A phone with two nodes, the first one chosen. */
async function withNode({ core = 'sing-box' } = {}) {
  phone = new Phone();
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
  return page;
}

async function connect() {
  await phone.page.handleToggleConnection();
  await phone.advance(3000);
  assert.equal(phone.page.connState, 'CONNECTED', phone.page.homeFeedbackMessage);
}

async function disconnect() {
  await phone.page.handleToggleConnection();
  await phone.advance(3000);
}

async function connected(options) {
  await withNode(options);
  await connect();
  assert.equal(Core.kindOf(phone.core.starts.at(-1)), options?.core ?? 'sing-box');
}

/** How many connections there were whenever the app had the system stop the VPN. */
function heldAtStops() {
  const { vpnExtension } = phone.kits.ui;
  const stop = vpnExtension.stopVpnExtensionAbility;
  const held = [];
  vpnExtension.stopVpnExtensionAbility = async () => { held.push(phone.links.size); await stop(); };
  return held;
}

const rank = () => phone.rankOf('vpn');
const asked = () => phone.linksAsked.length;
const tunnels = () => phone.tunnels ?? 0;

/** The system says why it ended the VPN. It is written down the way EntryAbility does it. */
function explain(atMs) {
  const { SystemDiagnosticsParser, ProbeBridge } = app.code.ui;
  const told = SystemDiagnosticsParser.parseAppEvent('APP_KILLED', JSON.stringify({ time: atMs, reason: 'LowMemoryKill',
    foreground: false, last_exit_detail_info: { process_name: `${SELF}:vpn` } }), phone.now, SELF);
  const bridge = new ProbeBridge(phone.context.filesDir, 'sys');
  bridge.appendEvent({ id: `sys_${phone.now}`, timestampMs: phone.now, occurredAtMs: told.occurredAtMs, receivedAtMs: told.receivedAtMs,
    category: 'system', source: 'system', level: 'warn', code: 0, message: told.sanitizedSummary });
  bridge.flushPendingEvents();
}

/** What the user would save as the diagnostics report. */
function report() {
  const made = app.code.ui.DiagnosticsReportExport.buildFromSanitizedJson(
    phone.page.controller.exportAnonymousDiagnosticsReport().previewJson, phone.now);
  assert.ok(made.ok, made.errorCode);
  return JSON.parse(made.fullJson);
}

describe('who goes first', () => {
  for (const core of CORES) {
    test(`${core}: behind the page, not on its own`, async () => {
      await connected({ core });
      assert.equal(rank(), FRONT);
      await phone.hide();
      await phone.advance(MINUTE);
      assert.equal(rank(), BEHIND);
      await phone.open();
      await phone.lock();
      await phone.advance(8 * HOUR);
      assert.equal(rank(), BEHIND, 'after a night');
      assert.equal(asked(), 1, 'asked once');
      assert.equal(phone.page.connState, 'CONNECTED');
    });
  }

  test('memory runs short at midnight: the VPN stays, those that nobody holds go', async () => {
    await connected();
    await phone.lock();
    await phone.advance(2 * HOUR);
    const { tunnel } = phone;
    const ended = await phone.endForMemory(2, { 'an extension of another app': 500, 'an app left long ago': 460, 'an app in the background': 390 });
    assert.deepEqual(ended, ['an extension of another app', 'an app left long ago']);
    assert.equal(phone.tunnel, tunnel);
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  for (const back of [true, false]) {
    test(`it is no promise: when the system needs more, the VPN goes too, and ${back ? 'comes back at the unlock' : 'that is what the user reads'}`, async () => {
      await connected();
      phone.page.controller.setAutoReconnectEnabled(back);
      await phone.lock();
      await phone.advance(2 * HOUR);
      assert.deepEqual(await phone.endForMemory(2, { 'an extension of another app': 500, 'an app in the background': 400 }),
        ['an extension of another app', 'vpn']);
      const endedAt = phone.now;
      await phone.advance(7 * HOUR);
      explain(endedAt);
      assert.equal(phone.vpn, null);
      await phone.unlock();
      await phone.advance(3000);
      assert.match(phone.page.homeFeedbackMessage, /因内存不足，在 .*17:01 结束了后台 VPN/);
      if (back) {
        assert.equal(phone.page.connState, 'CONNECTED');
        assert.match(phone.page.homeFeedbackMessage, /已自动重新连接/);
        assert.equal(asked(), 2, 'and it is held again');
      } else {
        assert.equal(phone.page.connState, 'DISCONNECTED');
        assert.equal(phone.vpn, null, 'nothing brings it back but the user');
        assert.equal(asked(), 1);
        await connect();
      }
      assert.equal(rank(), FRONT);
      assert.equal(tunnels(), 2);
    });
  }

  test('a page in the background may rank worse. The VPN is still not as bad as on its own', async () => {
    await connected();
    phone.uiRank = 380;
    await phone.lock();
    assert.equal(rank(), 480);
  });

  test('someone who leaves at once after tapping: the page is frozen two seconds later', async () => {
    await withNode();
    const tapped = phone.page.handleToggleConnection();
    await phone.settle();
    await phone.hide();
    await phone.advance(2000);
    phone.freeze('ui');
    await phone.advance(HOUR);
    assert.notEqual(phone.tunnel, null);
    assert.equal(rank(), BEHIND);
    await phone.unlock();
    await phone.advance(3000);
    await tapped;
    assert.equal(phone.page.connState, 'CONNECTED');
  });
});

describe('the process of the page', () => {
  test('ends: the VPN goes on as before, and the next page takes hold of it again', async () => {
    await connected();
    await phone.lock();
    const { vpn, tunnel } = phone;
    phone.kill('ui');
    await phone.advance(HOUR);
    assert.equal(rank(), ALONE);
    assert.equal(phone.vpn, vpn);
    assert.equal(phone.tunnel, tunnel);
    await phone.screen(true);
    await phone.open();
    await phone.advance(5000);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.equal(rank(), FRONT);
    assert.equal(phone.vpn, vpn);
    assert.equal(tunnels(), 1);
  });

  test('is closed by the user: it lets go, and the VPN goes on', async () => {
    await connected();
    const { vpn, page } = phone;
    page.aboutToDisappear();
    await phone.advance(MINUTE);
    assert.equal(phone.links.size, 0);
    assert.equal(phone.vpn, vpn);
    assert.equal(vpn.destroying, false);
    assert.notEqual(phone.tunnel, null);
  });

  test('opens long after the VPN has gone: it only asks when the VPN process has answered', async () => {
    await connected();
    await phone.lock();
    phone.kill('ui');
    phone.kill('vpn');
    await phone.screen(true);
    await phone.open();
    await phone.advance(MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.equal(asked(), 1);
    assert.equal(phone.vpn, null);
  });

  // Both swept away, and the app opened again right after: what the VPN process wrote last is only seconds old.
  test('opens right after both have gone', async () => {
    await connected();
    await phone.advance(1000);
    phone.kill('ui');
    phone.kill('vpn');
    await phone.advance(500);
    await phone.open();
    await phone.advance(MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.equal(asked(), 1);
    assert.equal(phone.vpn, null);
  });
});

describe('what the page goes by', () => {
  test('it is frozen before it has seen the VPN, and the system ends the VPN at night: it asks nobody in the morning', async () => {
    await withNode();
    const { vpnExtension } = phone.kits.ui;
    const start = vpnExtension.startVpnExtensionAbility;
    vpnExtension.startVpnExtensionAbility = async (want) => { await start(want); phone.freeze('ui'); };
    const tapped = phone.page.handleToggleConnection();
    await phone.advance(HOUR);
    assert.notEqual(phone.tunnel, null);
    phone.kill('vpn');
    vpnExtension.startVpnExtensionAbility = start;
    await phone.advance(7 * HOUR);
    await phone.unlock();
    await phone.advance(2 * MINUTE);
    await tapped;
    assert.notEqual(phone.page.connState, 'CONNECTED');
    assert.equal(asked(), 0);
    assert.equal(phone.vpn, null);
  });

  test('only the session the user wants, and only while its process says that it lives', async () => {
    await withNode();
    phone.refusesLink = () => 16000002;
    await connect();
    await phone.advance(30 * MINUTE);
    phone.refusesLink = () => 0;
    const service = phone.page.probeService;
    const bridge = service.getBridge();
    const was = asked();
    const [ui, ext] = [bridge.loadUiControlState(), { ...bridge.loadExtensionSnapshot(), updatedAtMs: phone.now }];
    const { VpnProcessLink } = app.code.ui;
    const look = (theirs, its) => {
      service.vpnProcessLink = new VpnProcessLink(service.context, SELF, 'LinkFlowVpnExtensionAbility', () => {}); // has not been refused yet
      fs.writeFileSync(bridge.getUiControlPath(), JSON.stringify({ ...ui, ...theirs }));
      service.holdVpnProcess({ ...ext, ...its });
      return asked() - was;
    };
    for (const theirs of [{ desiredAction: 'STOP' }, { desiredAction: 'NONE' }, { generation: ui.generation + 1 }, { requestId: 'client_1_1' }]) {
      assert.equal(look(theirs, {}), 0, JSON.stringify(theirs));
    }
    for (const its of [{ extensionAlive: false }, ...['IDLE', 'TEARDOWN_STARTED', 'DESTROYED', 'ERROR'].map((lifecycleState) => ({ lifecycleState }))]) {
      assert.equal(look({}, its), 0, JSON.stringify(its));
    }
    assert.equal(look({}, {}), 1);
  });
});

// The system may take the tunnel without a word to the VPN process, which then still holds its last record for true.
test('the system has no VPN, but the VPN process lives: the page clears the record first and lets go then', async () => {
  await connected();
  await phone.advance(MINUTE);
  const disconnectVpn = phone.disconnectVpn.bind(phone);
  const found = [];
  phone.disconnectVpn = (id) => { found.push(phone.shared('ext_runtime_snapshot.json').extensionAlive); disconnectVpn(id); };
  phone.tunnel = null;
  await phone.advance(5 * MINUTE);
  await phone.lock();
  await phone.unlock();
  await phone.advance(MINUTE);
  assert.equal(phone.page.connState, 'DISCONNECTED');
  assert.deepEqual(found, [false]);
  assert.equal(phone.shared('ext_runtime_snapshot.json').extensionAlive, false, 'the VPN process has not put the old one back');
});

describe('the connection itself', () => {
  /** A link and what it does with the system. The system answers when the test says so. */
  function link({ id = (n) => n } = {}) {
    phone = new Phone();
    const calls = [];
    const answers = [];
    const context = {
      connectServiceExtensionAbility: (want, options) => { answers.push(options); calls.push(`+${id(answers.length - 1)}`); return id(answers.length - 1); },
      disconnectServiceExtensionAbility: async (n) => { calls.push(`-${n}`); throw new Error('gone already'); }
    };
    const notes = [];
    const made = new app.code.ui.VpnProcessLink(context, SELF, 'Vpn', (code, message) => { notes.push(`${code} ${message}`); });
    return { link: made, calls, answers, notes, state: () => made.report().state };
  }

  test('a sign of life counts for six seconds, and one from the future not at all', () => {
    const l = link();
    l.link.hold(1, 'a', phone.now - 6001);
    l.link.hold(1, 'a', phone.now + 1);
    assert.deepEqual(l.calls, []);
    l.link.hold(1, 'a', phone.now - 6000);
    l.link.hold(1, 'a', phone.now);
    assert.deepEqual([l.calls, l.state()], [['+0'], 'asked']);
    l.answers[0].onConnect({}, {});
    l.link.hold(1, 'a', phone.now);
    assert.deepEqual([l.calls, l.state()], [['+0'], 'held']);
  });

  test('another session gets a connection of its own', () => {
    const l = link();
    l.link.hold(1, 'a', phone.now);
    l.answers[0].onConnect({}, {});
    l.link.hold(1, 'b', phone.now);
    l.link.hold(2, 'b', phone.now);
    assert.deepEqual([l.calls, l.state()], [['+0', '-0', '+1', '-1', '+2'], 'asked']);
    l.answers[0].onDisconnect({});
    l.answers[1].onFailed(5);
    l.answers[1].onConnect({}, {});
    assert.deepEqual([l.calls.slice(5), l.link.report()], [['-1'], { state: 'asked', refusals: 0, losses: 0, lastCode: 0 }]);
    l.answers[2].onFailed(5);
    l.link.hold(3, 'b', phone.now);
    assert.deepEqual([l.calls.slice(6), l.link.report()], [['+3'], { state: 'asked', refusals: 0, losses: 0, lastCode: 5 }], 'and at once');
  });

  test('a refusal by throwing stays inside', () => {
    const l = link({ id: () => { throw Object.assign(new Error('no'), { code: 401 }); } });
    assert.doesNotThrow(() => l.link.hold(1, 'a', phone.now));
    assert.deepEqual(l.link.report(), { state: 'none', refusals: 1, losses: 0, lastCode: 401 });
  });

  test('a refusal that comes back as a number', async () => {
    const l = link({ id: () => -1 });
    for (let i = 0; i < 100; i++) {
      l.link.hold(1, 'a', phone.now);
      await phone.advance(1000);
    }
    l.link.release();
    assert.deepEqual(l.calls, ['+-1', '+-1', '+-1']);
    assert.deepEqual(l.link.report(), { state: 'none', refusals: 3, losses: 0, lastCode: -1 });
    assert.deepEqual(l.notes, Array(3).fill('-1 [ui] vpn_process_link refused'));
  });

  test('it is cut before it was up', async () => {
    const l = link();
    l.link.hold(1, 'a', phone.now);
    l.answers[0].onDisconnect({});
    assert.deepEqual(l.link.report(), { state: 'none', refusals: 1, losses: 0, lastCode: 0 });
    await phone.advance(10_000);
    l.link.hold(1, 'a', phone.now);
    assert.equal(l.calls.length, 1);
    await phone.advance(1);
    l.link.hold(1, 'a', phone.now);
    assert.equal(l.calls.length, 2);
  });
});

describe('a VPN that has ended stays ended', () => {
  const ways = {
    'ended for memory': () => phone.kill('vpn'),
    'switched off in the settings of the system, or by another VPN': () => phone.stopVpn()
  };
  for (const [way, end] of Object.entries(ways)) {
    for (const where of ['in front', 'locked']) {
      test(`${way}, with the page ${where}`, async () => {
        await connected();
        if (where === 'locked') {
          await phone.lock();
          await phone.advance(HOUR);
        } else {
          await phone.advance(MINUTE);
        }
        end();
        phone.tunnel = null;
        await phone.advance(MINUTE);
        assert.equal(phone.vpn, null);
        if (where === 'locked') {
          await phone.unlock();
        }
        await phone.advance(10 * MINUTE);
        assert.equal(phone.page.connState, 'DISCONNECTED');
        assert.equal(asked(), 1, 'the page did not connect to a VPN that is gone');
        assert.equal(phone.vpn, null);
        assert.equal(phone.vpnStarts.length, 1);
        assert.equal(tunnels(), 1);
        await connect();
        assert.equal(rank(), FRONT, 'one tap, and all is as before');
      });
    }
  }

  test('the user disconnects: the page lets go first, then the system stops the VPN', async () => {
    await connected();
    const held = heldAtStops();
    await disconnect();
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.deepEqual(held, [0]);
    assert.equal(phone.vpn, null);
    await phone.advance(HOUR);
    assert.equal(asked(), 1);
    assert.equal(phone.vpn, null);
    await connect();
    assert.equal(asked(), 2);
    assert.equal(rank(), FRONT);
  });

  test('the user withdraws the consent', async () => {
    await connected();
    const held = heldAtStops();
    let over = false;
    phone.page.onRevoked = () => { over = true; };
    const withdrawn = phone.page.withdrawConsent();
    await phone.advance(10_000);
    await withdrawn;
    assert.ok(over);
    assert.ok(held.length > 0 && held.every((n) => n === 0), `${held}`);
    assert.equal(phone.links.size, 0);
    assert.equal(phone.vpn, null);
    await phone.advance(HOUR);
    assert.equal(asked(), 1);
  });

  test('the user changes the node: the page lets go of the old session and takes hold of the new one', async () => {
    await connected();
    const first = phone.vpn;
    const held = heldAtStops();
    const other = phone.page.allSavedNodes.find((n) => n.profileId !== phone.page.profileStore.getSelectedProfileId());
    const changed = phone.page.handleSelectProfile(other.profileId);
    await phone.advance(MINUTE);
    await changed;
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.notEqual(phone.vpn, first);
    assert.ok(held.length > 0 && held.every((n) => n === 0), `${held}`);
    assert.equal(asked(), 2);
    assert.equal(phone.links.size, 1);
    assert.equal(rank(), FRONT);
  });
});

// The ability of a VPN that has failed for good is still there. The system hands it the next start instead of creating a new
// one, and it has nothing to begin with that.
describe('a VPN that has failed', () => {
  const FAILS = () => JSON.stringify({ ok: false, loaded: true, running: false, errorCode: 'ERR_CORE_START', errorMessage: 'no' });

  /** It takes the system a moment to set up a tunnel, so the page has seen the VPN process before the core fails. */
  function slowTunnel() {
    const { vpnExtension } = phone.kits.vpn;
    const make = vpnExtension.createVpnConnection;
    vpnExtension.createVpnConnection = (...given) => {
      const made = make(...given);
      const create = made.create;
      made.create = async (config) => {
        await new Promise((go) => { phone.schedule('vpn', go, 300); });
        return create(config);
      };
      return made;
    };
  }

  for (const core of CORES) {
    for (const when of ['at the start', 'while it ran']) {
      test(`${core}: ${when}, and the page has given up: one tap connects`, async () => {
        await withNode({ core });
        const { native } = phone.kits.vpn;
        const { startCore } = native;
        slowTunnel();
        if (when === 'while it ran') {
          await connect();
          await phone.advance(MINUTE);
        }
        native.startCore = FAILS;
        const tapped = when === 'at the start' ? phone.page.handleToggleConnection() : phone.core.end();
        await phone.advance(5 * MINUTE);
        await tapped;
        assert.equal(phone.page.connState, 'FAILED');
        assert.notEqual(phone.vpn, null);
        assert.equal(phone.tunnel, null);
        const linksThen = phone.links.size;
        native.startCore = startCore;
        const held = heldAtStops();
        await connect();
        assert.equal(linksThen, 1);
        assert.deepEqual(held, [0], 'the page has let go of it, and the system has ended it');
        assert.equal(phone.links.size, 1);
        assert.equal(rank(), FRONT);
      });
    }
  }
});

// Between the last sign of life and the question the VPN process may end. Then the system creates the ability for the
// connection. That must never become a VPN nobody started.
describe('an ability that only a connection has created', () => {
  /** The VPN comes up, but the page gets to read that only after the VPN process has gone. */
  async function tooLate() {
    await withNode();
    const { vpnExtension } = phone.kits.ui;
    const start = vpnExtension.startVpnExtensionAbility;
    vpnExtension.startVpnExtensionAbility = async (want) => { await start(want); phone.freeze('ui'); };
    const tapped = phone.page.handleToggleConnection();
    await phone.advance(1000);
    assert.notEqual(phone.tunnel, null);
    assert.equal(asked(), 0);
    phone.kill('vpn');
    await phone.thaw('ui');
    vpnExtension.startVpnExtensionAbility = start;
    return tapped;
  }

  test('has no session, no core and no tunnel, writes nothing, and is let go at the next check', async () => {
    const tapped = await tooLate();
    assert.equal(asked(), 1);
    assert.notEqual(phone.vpn, null, 'the system has created the ability');
    assert.equal(phone.tunnel, null);
    assert.equal(phone.core.running, false);
    const written = JSON.stringify(phone.shared('ext_runtime_snapshot.json'));
    await phone.settle();
    assert.equal(JSON.stringify(phone.shared('ext_runtime_snapshot.json')), written);
    await phone.advance(2 * MINUTE);
    await tapped;
    assert.notEqual(phone.page.connState, 'CONNECTED');
    assert.equal(phone.vpn, null, 'let go');
    assert.equal(tunnels(), 1);
    assert.equal(phone.core.starts.length, 1);
    assert.equal(asked(), 1);
  });

  for (const [way, end] of Object.entries({ 'was ended for memory': () => phone.kill('vpn'), 'was switched off elsewhere': () => phone.stopVpn() })) {
    test(`the VPN ${way} in the moment the page asked: let go, and one tap reconnects`, async () => {
      await withNode();
      phone.refusesLink = () => { end(); phone.tunnel = null; return 0; };
      const create = phone.createVpn.bind(phone);
      let created = 0;
      phone.createVpn = (want) => { created++; return create(want); };
      const tapped = phone.page.handleToggleConnection();
      await phone.advance(1000);
      assert.equal(asked(), 1);
      assert.equal(created, 2, 'one for the start and one for the connection');
      phone.refusesLink = () => 0;
      await phone.advance(2 * MINUTE);
      await tapped;
      assert.notEqual(phone.page.connState, 'CONNECTED');
      assert.equal(phone.vpn, null, 'let go');
      assert.equal(phone.vpnStarts.length, 1);
      assert.equal(asked(), 1);
      await connect();
      assert.equal(rank(), FRONT);
    });
  }

  test('a start that finds it begins the session', async () => {
    await connected();
    const { want } = phone.linksAsked[0];
    await disconnect();
    const someone = phone.connectVpn(want, { onConnect: () => {}, onDisconnect: () => {}, onFailed: () => {} });
    await phone.settle();
    const ability = phone.vpn;
    assert.equal(phone.tunnel, null);
    await connect();
    assert.equal(phone.vpn, ability, 'the same ability');
    assert.equal(tunnels(), 2);
    phone.disconnectVpn(someone);
    await phone.advance(MINUTE);
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  // The public source: for the apps on its list the system's own network service connects first, with what the start says.
  test('the system connects by itself before it starts the VPN: one session, and it does not mind the page', async () => {
    await withNode();
    const { vpnExtension } = phone.kits.ui;
    let remote = null;
    const start = vpnExtension.startVpnExtensionAbility;
    vpnExtension.startVpnExtensionAbility = async (want) => {
      phone.connectVpn(want, { onConnect: (_name, object) => { remote = object; }, onDisconnect: () => {}, onFailed: () => {} });
      await start(want);
    };
    await connect();
    assert.equal(tunnels(), 1);
    assert.equal(phone.core.starts.length, 1);
    assert.notEqual(remote, null);
    assert.equal(rank(), FRONT);
    await disconnect();
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.equal(phone.vpn, null);
  });
});

describe('the system says no', () => {
  test('every time: the VPN works as before, and the page stops asking', async () => {
    await withNode();
    phone.refusesLink = () => 16000002;
    await connect();
    await phone.advance(30 * MINUTE);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.equal(rank(), ALONE);
    const times = phone.linksAsked.map((l) => l.at);
    assert.equal(times.length, 3);
    assert.ok(times.every((t, i) => i === 0 || t - times[i - 1] >= 10_000), `${times.map((t) => t - times[0])}`);
    assert.deepEqual(report().vpnProcessLink, { state: 'none', refusals: 3, losses: 0, lastCode: 16000002 });
    await disconnect();
    phone.refusesLink = () => 0;
    await connect();
    assert.equal(rank(), FRONT, 'the next session asks again');
  });

  test('once: the page asks again later', async () => {
    await withNode();
    phone.refusesLink = (n) => (n === 0 ? 16000050 : 0);
    await connect();
    assert.equal(rank(), ALONE);
    await phone.advance(MINUTE);
    assert.equal(asked(), 2);
    assert.equal(rank(), FRONT);
  });

  test('by throwing', async () => {
    await withNode();
    phone.refusesLink = () => { throw Object.assign(new Error('no'), { code: 16000004 }); };
    await connect();
    await phone.advance(30 * MINUTE);
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.equal(asked(), 3);
    assert.equal(report().vpnProcessLink.lastCode, 16000004);
  });

  test('later, although the VPN lives: the page takes hold again once the VPN has shown that it does', async () => {
    await connected();
    await phone.advance(5 * MINUTE);
    phone.cutLinks();
    await phone.settle();
    assert.equal(asked(), 1, 'not at once');
    await phone.advance(MINUTE);
    assert.equal(asked(), 2);
    assert.equal(rank(), FRONT);
    assert.equal(tunnels(), 1);
    for (let day = 0; day < 5; day++) {
      await phone.lock();
      await phone.advance(8 * HOUR);
      phone.cutLinks();
      await phone.unlock();
      await phone.advance(MINUTE);
      assert.equal(rank(), FRONT, `on day ${day}`);
    }
    assert.deepEqual(report().vpnProcessLink, { state: 'held', refusals: 0, losses: 6, lastCode: 0 });
  });

  test('each time right after: the page stops asking', async () => {
    await connected();
    for (let i = 0; i < 60; i++) {
      phone.cutLinks();
      await phone.advance(20_000);
    }
    assert.equal(asked(), 3);
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  test('a connection that comes up after the user has stopped is let go', async () => {
    await withNode();
    const { page } = phone;
    const { uiContext } = phone;
    let answer = null;
    const let_go = [];
    page.probeService.context.connectServiceExtensionAbility = (want, options) => { answer = options; return 7; };
    page.probeService.context.disconnectServiceExtensionAbility = async (id) => { let_go.push(id); };
    assert.notEqual(uiContext, null);
    await connect();
    assert.notEqual(answer, null);
    await disconnect();
    assert.deepEqual(let_go, [7]);
    answer.onConnect({}, {});
    assert.deepEqual(let_go, [7, 7]);
    answer.onDisconnect({});
    answer.onFailed(1);
    assert.deepEqual(report().vpnProcessLink, { state: 'none', refusals: 0, losses: 0, lastCode: 0 });
  });
});

describe('it costs nothing and can be seen', () => {
  // What a locked night costs in timers and turns, with the connection and on a phone that refuses it.
  async function night(refused) {
    await withNode();
    phone.refusesLink = () => (refused ? 16000002 : 0);
    await connect();
    await phone.advance(5 * MINUTE);
    await phone.lock();
    const before = { posted: phone.nextId, asked: asked() };
    const schedule = phone.schedule.bind(phone);
    let timers = 0;
    phone.schedule = (...given) => { timers++; return schedule(...given); };
    await phone.advance(8 * HOUR);
    const cost = { timers, ids: phone.nextId - before.posted, asked: asked() - before.asked, left: [...phone.jobs.values()].length };
    phone.discard();
    phone = null;
    return cost;
  }

  test('a locked night takes the same timers and turns with it and without', async () => {
    const held = await night(false);
    assert.deepEqual(held, await night(true));
    assert.equal(held.asked, 0);
  });

  test('the report tells the rank and who holds on', async () => {
    await withNode();
    const connectedAt = phone.now;
    await connect();
    await phone.advance(MINUTE);
    let r = report();
    assert.deepEqual(r.vpnProcessLink, { state: 'held', refusals: 0, losses: 0, lastCode: 0 });
    assert.equal(r.coreRuntime.oomScoreAdj, FRONT);
    assert.equal(r.coreRuntime.heldByClient, true);
    assert.ok(r.coreRuntime.clientChangedAtMs >= connectedAt && r.coreRuntime.clientChangedAtMs < connectedAt + 3000);
    await phone.lock();
    await phone.advance(2 * HOUR);
    phone.kill('vpn');
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(3000);
    r = report();
    assert.equal(r.stability.lastVpnLoss.oomScoreAdj, BEHIND, 'what it was while the phone was locked');
    assert.equal(r.stability.lastVpnLoss.heldByClient, true);
    assert.equal(r.vpnProcessLink.state, 'none');
    assert.equal(r.vpnProcessLink.losses, 1);
  });

  test('the process of the page had gone before: the report says that nobody held on', async () => {
    await connected();
    await phone.advance(MINUTE);
    await phone.screen(false);
    await phone.advance(1000);
    const before = phone.shared('ext_runtime_snapshot.json');
    assert.equal(before.coreMetrics.heldByClient, true);
    phone.kill('ui');
    await phone.settle();
    const goneAt = phone.now;
    await phone.advance(2 * HOUR);
    const { heldByClient, clientChangedAtMs, keepTraffic, ...sample } = phone.shared('ext_runtime_snapshot.json').coreMetrics;
    assert.deepEqual([heldByClient, clientChangedAtMs], [false, goneAt]);
    assert.equal(keepTraffic.runs, 4, 'the traffic of 「后台保活」 is told in the same way');
    const { heldByClient: _held, clientChangedAtMs: _changed, ...then } = before.coreMetrics;
    assert.deepEqual(sample, then, 'nothing was sampled for it');
    assert.equal(phone.shared('ext_runtime_snapshot.json').updatedAtMs, before.updatedAtMs, 'and it does not pass for a sign of life');
    phone.kill('vpn');
    await phone.screen(true);
    await phone.open();
    await phone.advance(MINUTE);
    const loss = report().stability.lastVpnLoss;
    assert.deepEqual([loss.heldByClient, loss.clientChangedAtMs, loss.sampledAtMs], [false, goneAt, before.updatedAtMs]);
  });

  test('before any connection there is nothing to tell', async () => {
    await withNode();
    const r = report();
    assert.deepEqual(r.vpnProcessLink, { state: 'none', refusals: 0, losses: 0, lastCode: 0 });
    assert.equal(r.coreRuntime, null);
  });
});
