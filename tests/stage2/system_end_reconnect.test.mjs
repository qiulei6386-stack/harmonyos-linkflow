// When the system ends the VPN because memory runs short, LinkFlow connects again by itself: the same node, the same apps,
// as soon as its own process runs, the system has said that it did it, and the system has no other VPN. Everything else that
// ends a VPN stays ended until the user taps. These tests run the whole app (whole_app.mjs). Whether the phone lets a page
// in the background start a VPN, and when it lets a frozen one run, can only be seen on the phone. LINKFLOW_ROOT runs them
// against another tree.
import { test, describe, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Core, Phone, HOUR, MINUTE, SELF } from './whole_app.mjs';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const CORES = ['sing-box', 'mini-box'];
const EVENING = Date.parse('2026-12-23T22:00:00+08:00');
const TAP = '重新连接';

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

/** A phone in the evening with three nodes, the first one chosen. */
async function withNodes({ core = 'sing-box' } = {}) {
  phone = new Phone({ start: EVENING });
  const page = await phone.open();
  const store = page.profileStore;
  const text = [1, 2, 3].map((n) => `trojan://synthetic-password-${n}@192.0.2.${n}:443?sni=node${n}.example#node-${n}`).join('\n');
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

/** The big key: connect, or disconnect. */
async function tap() {
  await phone.page.handleToggleConnection();
  await phone.advance(3000);
}

async function connected(options) {
  const page = await withNodes(options);
  await tap();
  assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
  await phone.advance(MINUTE);
  return page;
}

/** Connected and locked with LinkFlow in front. Two hours later, at 00:02, the system ends the VPN. Returns when. */
async function endedAtMidnight(options) {
  await connected(options);
  await phone.lock();
  await phone.advance(2 * HOUR);
  return endVpn();
}

// ---- What the system does. ----

function endVpn() {
  phone.kill('vpn');
  return phone.now;
}

/** In front of the user, who sees it at the latest half a minute later. */
async function endedInFront() {
  const at = endVpn();
  await phone.advance(MINUTE);
  assert.equal(phone.page.connState, 'DISCONNECTED');
  return at;
}

/**
 * It says why a process ended. EntryAbility writes that down and wakes the page; a frozen process gets to it when it runs again.
 */
function tell(atMs, { event = 'APP_KILLED', reason = 'LowMemoryKill', role = 'vpn' } = {}) {
  phone.post('ui', () => {
    const { SystemDiagnosticsParser, ProbeBridge } = app.code.ui;
    const told = SystemDiagnosticsParser.parseAppEvent(event, JSON.stringify({ time: atMs, reason, foreground: false,
      last_exit_detail_info: { process_name: role === 'vpn' ? `${SELF}:vpn` : SELF } }), phone.now, SELF);
    const bridge = new ProbeBridge(phone.context.filesDir, 'sys');
    phone.told = (phone.told ?? 0) + 1;
    bridge.appendEvent({ id: `sys_${phone.now}_${phone.told}`, timestampMs: phone.now, occurredAtMs: told.occurredAtMs, receivedAtMs: told.receivedAtMs,
      category: 'system', source: 'system', level: 'warn', code: 0, message: told.sanitizedSummary });
    bridge.flushPendingEvents();
    phone.page?.onSystemEventsReceived();
  });
}

/** How often LinkFlow asks it what networks there are, from now on. */
function questions() {
  const { connection } = phone.kits.ui;
  const nets = connection.getAllNets;
  const asked = { times: 0 };
  connection.getAllNets = () => { asked.times += 1; return nets(); };
  return asked;
}

/** It does not say what networks there are until the returned function is called. */
function noAnswer() {
  const { connection } = phone.kits.ui;
  const nets = connection.getAllNets;
  const asked = { times: 0 };
  connection.getAllNets = async () => { asked.times += 1; throw Object.assign(new Error('no'), { code: 2100002 }); };
  return { asked, over: () => { connection.getAllNets = nets; } };
}

/** It refuses to start the VPN as long as `when` says so. */
function refuseStarts(when = () => true) {
  const { vpnExtension } = phone.kits.ui;
  const start = vpnExtension.startVpnExtensionAbility;
  const refused = [];
  vpnExtension.startVpnExtensionAbility = async (want) => {
    if (when()) {
      refused.push(phone.now);
      throw Object.assign(new Error('Operation failed. Cannot connect to service.'), { code: 2200002 });
    }
    await start(want);
  };
  return { refused, noMore: () => { vpnExtension.startVpnExtensionAbility = start; } };
}

/**
 * The next call of the system takes until `answer` or `refuse` is called, the ones after it do not. With `done` it has done
 * its part long before it says so.
 */
function slow(kit, name, { done = false } = {}) {
  const target = phone.kits.ui[kit];
  const real = target[name];
  const never = () => { throw new Error(`${name} was not asked`); };
  const call = { waiting: false, answer: never, refuse: never };
  target[name] = async (...given) => {
    target[name] = real;
    const result = done ? await real(...given) : undefined;
    call.waiting = true;
    await new Promise((resolve, reject) => {
      call.answer = resolve;
      call.refuse = () => reject(Object.assign(new Error('Operation failed. Cannot connect to service.'), { code: 2200002 }));
    });
    return done ? result : real(...given);
  };
  return call;
}

// ---- What there is to see. ----

const starts = () => phone.vpnStarts.length;
const document = () => phone.core.starts.at(-1);
const apps = () => phone.tunnel?.config.trustedApplications;
const card = () => ({ text: phone.page.homeFeedbackMessage, key: phone.page.homeFeedbackActionLabel, error: phone.page.homeFeedbackIsError });
const clock = (atMs) => app.code.ui.NodeFailoverPolicy.formatClock(atMs, phone.now);

/** Connected again without a tap, once more than before, and the user can read why. */
function assertBack(endedAtMs, times = 2) {
  assert.equal(phone.page.connState, 'CONNECTED', card().text);
  assert.equal(starts(), times);
  assert.ok(phone.tunnel !== null);
  assert.deepEqual(card(), { text: `系统因内存不足，在 ${clock(endedAtMs)} 结束了后台 VPN，已自动重新连接。`, key: '', error: false });
}

/** The VPN is gone, nothing tries to bring it back, not later either, and one tap does. */
async function assertLeftToTheUser(pattern, times = 1) {
  assert.notEqual(phone.page.connState, 'CONNECTED');
  assert.equal(starts(), times);
  assert.ok(phone.vpn === null);
  assert.match(card().text, pattern);
  assert.equal(card().key, TAP);
  await phone.advance(10 * MINUTE);
  await phone.lock();
  await phone.advance(HOUR);
  await phone.unlock();
  await phone.advance(MINUTE);
  assert.equal(starts(), times, 'later neither');
  await tap();
  assert.equal(phone.page.connState, 'CONNECTED', card().text);
  assert.equal(starts(), times + 1);
}

const MEMORY = /^系统因内存不足，在 [\d: -]+ 结束了后台 VPN。点「重新连接」即可恢复。$/;
const NO_REASON = /系统暂时没有说明原因/;

/** What the user would save as the diagnostics report. */
function report() {
  const made = app.code.ui.DiagnosticsReportExport.buildFromSanitizedJson(
    phone.page.controller.exportAnonymousDiagnosticsReport().previewJson, phone.now);
  assert.ok(made.ok, made.errorCode);
  const told = JSON.parse(made.fullJson).reconnectAfterSystemEnd;
  assert.ok(told, 'the report says something about it');
  return told;
}

describe('ended at night', () => {
  for (const core of CORES) {
    test(`${core}: it is back when the user unlocks the phone, without a tap`, async () => {
      const at = await endedAtMidnight({ core });
      const [was, range] = [document(), phone.tunnels];
      tell(at);
      await phone.advance(7 * HOUR);
      assert.equal(starts(), 1, 'the page is frozen, nothing runs');
      await phone.unlock();
      await phone.advance(3000);
      assertBack(at);
      assert.equal(card().text, '系统因内存不足，在 00:02 结束了后台 VPN，已自动重新连接。');
      assert.equal(document(), was, 'the same node and the same rules');
      assert.equal(Core.kindOf(document()), core);
      assert.equal(phone.tunnels, range + 1);
    });
  }

  test('for the same apps', async () => {
    await connected();
    const was = apps();
    assert.ok(was.length > 0);
    await phone.lock();
    tell(endVpn());
    assert.equal(apps(), undefined);
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(3000);
    assert.deepEqual(apps(), was);
  });

  test('the system says why only when LinkFlow is open: first the card, then the VPN is back', async () => {
    const at = await endedAtMidnight();
    await phone.advance(7 * HOUR);
    await phone.unlock();
    await phone.advance(2000);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.match(card().text, NO_REASON);
    assert.equal(starts(), 1);
    tell(at);
    await phone.advance(3000);
    assertBack(at);
  });

  for (const also of [false, true]) {
    test(`the page's own process was ended as well${also ? ', which the system says too' : ''}`, async () => {
      const at = await endedAtMidnight();
      const was = document();
      phone.kill('ui');
      await phone.advance(7 * HOUR);
      await phone.screen(true);
      await phone.open();
      if (also) {
        tell(at - 1000, { role: 'ui' });
      }
      tell(at);
      await phone.advance(3000);
      assertBack(at);
      assert.equal(document(), was);
    });
  }

  test('ended while it was just recovering by itself', async () => {
    await connected();
    await phone.lock();
    const { startCore } = phone.kits.vpn.native;
    phone.kits.vpn.native.startCore = () => JSON.stringify({ ok: false, loaded: true, running: false, error: 'no' });
    phone.core.end();
    await phone.settle();
    assert.equal(phone.shared('ext_runtime_snapshot.json').connectionStateMirror, 'RETRYING');
    const at = endVpn();
    phone.kits.vpn.native.startCore = startCore;
    tell(at);
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(3000);
    assertBack(at);
  });

  test('the system had not said for a while whether there was a VPN: that is no other VPN', async () => {
    const page = await connected();
    await phone.lock();
    await phone.advance(HOUR);
    phone.freeze('vpn');
    const { over } = noAnswer();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(page.connState, 'ACTION_REQUIRED');
    const at = endVpn();
    over();
    tell(at);
    await phone.lock();
    await phone.unlock();
    await phone.advance(3000);
    assertBack(at);
  });

  test('it had been slow to answer and passed for another VPN: it is the user\'s all the same', async () => {
    const page = await connected();
    await phone.lock();
    await phone.advance(HOUR);
    phone.freeze('vpn');
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(page.connState, 'ACTION_REQUIRED');
    assert.match(card().text, /可能为其他 VPN/);
    await phone.thaw('vpn');
    await phone.lock();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(page.connState, 'CONNECTED', card().text);
    const at = endVpn();
    tell(at);
    await phone.advance(3000);
    assertBack(at);
  });

  test('while it connects, the user reads what happens', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    const [question, start] = [slow('connection', 'getAllNets'), slow('vpnExtension', 'startVpnExtensionAbility')];
    tell(at);
    await phone.settle();
    const text = '系统因内存不足，在 00:02 结束了后台 VPN，正在自动重新连接。';
    assert.ok(question.waiting);
    assert.deepEqual([phone.page.connState, card()], ['DISCONNECTED', { text, key: '', error: false }]);
    question.answer();
    await phone.settle();
    assert.ok(start.waiting);
    assert.deepEqual([phone.page.isBusy, card()], [true, { text, key: '', error: false }]);
    tell(at); // once more
    await phone.settle();
    assert.deepEqual([phone.page.connState, card()], ['CONNECTING', { text, key: '', error: false }]);
    start.answer();
    await phone.advance(3000);
    assertBack(at);
  });

  test('it does not come back after all: the user reads again what they can do', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    phone.page.isBusy = true; // with something else
    tell(at);
    await phone.advance(1000);
    assert.match(card().text, MEMORY);
    phone.page.isBusy = false;
    const question = slow('connection', 'getAllNets');
    phone.page.onSystemEventsReceived();
    await phone.settle();
    assert.match(card().text, /正在自动重新连接/);
    phone.tunnel = { config: {}, fd: 99 };
    question.answer();
    await phone.advance(1000);
    assert.equal(report().lastResult, 'other_vpn');
    assert.match(card().text, MEMORY);
    assert.equal(card().key, TAP);
  });

  test('the user says no in the dialog of the system: they read that, and it is not tried again', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    const { vpnExtension } = phone.kits.ui;
    let asked = 0;
    vpnExtension.startVpnExtensionAbility = async () => { asked += 1; phone.authorize(false); };
    tell(at);
    await phone.advance(MINUTE);
    assert.deepEqual([phone.page.connState, asked, report().lastResult], ['ACTION_REQUIRED', 1, 'failed']);
    assert.doesNotMatch(card().text, /自动重新连接/);
    assert.equal(card().key, TAP);
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(asked, 1);
  });

  for (const [what, leave] of Object.entries({
    'until the user has left': async () => { await phone.lock(); await phone.unlock(); },
    'until a disconnect': tap,
    'until the VPN has trouble of its own': async () => {
      phone.kits.vpn.native.startCore = () => JSON.stringify({ ok: false, loaded: true, running: false, error: 'no' });
      phone.core.end();
    }
  })) {
    test(`the message stays ${what}`, async () => {
      const at = await endedAtMidnight();
      tell(at);
      await phone.unlock();
      await phone.advance(10 * MINUTE);
      assertBack(at);
      await leave();
      await phone.advance(3000);
      assert.equal(card().text, '');
    });
  }

  test('later connections have nothing to do with it any more', async () => {
    const at = await endedAtMidnight();
    tell(at);
    await phone.unlock();
    await phone.advance(3000);
    assertBack(at);
    await tap();
    const { noMore } = refuseStarts();
    await tap();
    await phone.advance(2 * MINUTE);
    assert.deepEqual([phone.page.connState, card().error], ['FAILED', true]);
    noMore();
    await tap();
    assert.deepEqual([phone.page.connState, card().text], ['CONNECTED', '']);
  });

  test('trouble later on: what the user reads about that is gone when it is over', async () => {
    const at = await endedAtMidnight();
    tell(at);
    await phone.unlock();
    await phone.advance(3000);
    assertBack(at);
    await phone.lock();
    await phone.advance(HOUR);
    phone.freeze('vpn');
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(phone.page.connState, 'ACTION_REQUIRED');
    assert.notEqual(card().text, '');
    await phone.thaw('vpn');
    await phone.lock();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.deepEqual([phone.page.connState, card().text], ['CONNECTED', '']);
  });

  test('the same notice again, also in the next night: the new connection stays as it is', async () => {
    const at = await endedAtMidnight();
    tell(at);
    await phone.unlock();
    await phone.advance(3000);
    assertBack(at);
    const { tunnel } = phone;
    for (let i = 0; i < 3; i++) {
      tell(at);
      await phone.advance(MINUTE);
    }
    await phone.lock();
    await phone.advance(20 * HOUR);
    tell(at);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(phone.tunnel, tunnel);
    assert.equal(starts(), 2);
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  for (const reason of ['OomKiller', 'SwapFull']) {
    test(`all memory is used up, or the swap (${reason}): the same`, async () => {
      const at = await endedAtMidnight();
      tell(at, { reason });
      await phone.unlock();
      await phone.advance(3000);
      assertBack(at);
    });
  }

  test('with the backup nodes', async () => {
    const page = await withNodes();
    const [mine, spare] = page.allSavedNodes.map((n) => n.profileId);
    page.applyNodeFailoverSave(page.nodeFailoverStore.addCandidate(spare, mine), 'list');
    page.applyNodeFailoverSave(page.nodeFailoverStore.setEnabled(true, mine, [mine, spare]), 'switch');
    await tap();
    const nodes = Core.nodesOf(document());
    assert.equal(nodes.length, 2);
    await phone.lock();
    tell(endVpn());
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(starts(), 2);
    assert.deepEqual(Core.nodesOf(document()), nodes);
    assert.equal(page.nodeFailoverPolicy.getStatus(phone.now).autoStopped, false);
  });

  test('the last VPN had come to a point where only the user could help: with the new one the backup nodes are used again', async () => {
    const page = await withNodes();
    const [mine, spare] = page.allSavedNodes.map((n) => n.profileId);
    page.applyNodeFailoverSave(page.nodeFailoverStore.addCandidate(spare, mine), 'list');
    page.applyNodeFailoverSave(page.nodeFailoverStore.setEnabled(true, mine, [mine, spare]), 'switch');
    const looks = () => page.nodeFailoverPolicy.getStatus(phone.now).stateCode;
    await tap();
    await phone.advance(MINUTE);
    assert.equal(looks(), 'WATCHING');
    await phone.lock();
    await phone.advance(HOUR);
    phone.freeze('vpn');
    const { over } = noAnswer();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(looks(), 'NEEDS_USER');
    const at = endVpn();
    over();
    tell(at);
    await phone.lock();
    await phone.unlock();
    await phone.advance(MINUTE);
    assertBack(at);
    assert.equal(looks(), 'WATCHING');
  });

  test('with the Clash group the user has chosen', async () => {
    const page = await withNodes();
    const store = page.profileStore;
    const proxy = (n) => `  - { name: group-${n}, type: trojan, server: 192.0.2.${10 + n}, port: 443, password: synthetic-${n}, sni: group${n}.example }`;
    const yaml = ['proxies:', proxy(1), proxy(2), 'proxy-groups:', '  - { name: Mine, type: select, proxies: [group-1, group-2] }',
      'rules:', '  - MATCH,Mine', ''].join('\n');
    assert.ok(store.commitCandidates(store.previewImport(yaml, 'offline_body').candidates, 'offline_body', 'mine').ok);
    page.refreshProfilesView();
    assert.ok(page.syncClashGroupsFromYaml('mine', 'offline', yaml).ok);
    const [group] = page.clashGroupStore.getSourceDocument('mine').executableGroups;
    page.handleToggleActiveClashGroup('mine', group.groupId);
    await tap();
    assert.equal(page.connState, 'CONNECTED', card().text);
    const home = () => [page.activeProfileName, page.activeProfileMetaLine, page.activeRunningClashGroupName];
    const [was, shown] = [document(), home()];
    assert.equal(shown[2], 'Mine');
    const at = await endedInFront();
    page.refreshProfilesView(); // the user looks through the nodes
    assert.notDeepEqual(home(), shown);
    tell(at);
    await phone.advance(3000);
    assert.equal(starts(), 2);
    assert.equal(document(), was);
    assert.deepEqual(home(), shown);
  });


  test('with the node the user has, not a faster one: only a tap looks for that', async () => {
    const page = await connected();
    page.settingsSnap.smartFastestAutoOnManualConnect = true;
    const { SmartNodeSelector } = app.code.ui;
    const pick = SmartNodeSelector.selectBestRunnableNode;
    let picks = 0;
    SmartNodeSelector.selectBestRunnableNode = (...given) => { picks += 1; return pick(...given); };
    try {
      await phone.lock();
      tell(endVpn());
      await phone.unlock();
      await phone.advance(3000);
      assert.equal(starts(), 2);
      assert.equal(picks, 0);
      await tap();
      await tap();
      assert.equal(picks, 1, 'a tap does');
    } finally {
      SmartNodeSelector.selectBestRunnableNode = pick;
    }
  });
});

describe('ended while the page runs', () => {
  test('in front: back as soon as the system has said why', async () => {
    await connected();
    const at = endVpn();
    await phone.advance(700);
    tell(at);
    await phone.advance(2000);
    assertBack(at);
  });

  test('in front, and the system never says why', async () => {
    await connected();
    endVpn();
    await phone.advance(MINUTE);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    await assertLeftToTheUser(NO_REASON);
  });

  test('it had only just come back, and goes again without a word: the last notice is not about that', async () => {
    await connected();
    const at = endVpn();
    await phone.advance(20);
    tell(at);
    for (let i = 0; phone.page.connState !== 'CONNECTED' || starts() === 1; i++) {
      assert.ok(i < 90, 'back within a second');
      await phone.advance(10);
    }
    assert.ok(phone.now - at < 1000);
    endVpn();
    await phone.advance(MINUTE);
    await assertLeftToTheUser(NO_REASON, 2);
  });

  test('ended before it has written anything: nobody reads of a time that never was', async () => {
    await connected();
    phone.starting = () => { tell(endVpn()); };
    const at = endVpn();
    tell(at);
    await phone.advance(2 * MINUTE);
    assert.equal(starts(), 2);
    assert.deepEqual([phone.page.connState, report().lastResult, card().key], ['FAILED', 'failed', TAP]);
    assert.doesNotMatch(card().text, /01-01/);
    phone.starting = null;
    await tap();
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  test('ended again while it was still trying: its own tries go on, and it is one return', async () => {
    await connected();
    const { native } = phone.kits.vpn;
    const { startCore } = native;
    native.startCore = () => JSON.stringify({ ok: false, loaded: true, running: false, error: 'no' });
    const at = endVpn();
    tell(at);
    await phone.advance(700);
    assert.equal(phone.page.connState, 'RETRYING');
    native.startCore = startCore;
    tell(endVpn());
    await phone.advance(3000);
    assertBack(at, 3);
    assert.deepEqual([report().started, report().connected], [1, 1]);
  });

  for (const hidden of [false, true]) {
    test(`ended again while the phone was still making the tunnel, ${hidden ? 'in the background: once more in front' : 'in front: up to the user'}`, async () => {
      await connected();
      if (hidden) {
        await phone.hide();
      }
      const { vpnExtension } = phone.kits.vpn;
      const { createVpnConnection } = vpnExtension;
      vpnExtension.createVpnConnection = (...given) => ({ ...createVpnConnection(...given), create: () => new Promise(() => {}) });
      const at = endVpn();
      await phone.advance(20);
      tell(at);
      await phone.advance(1000);
      assert.equal(phone.page.connState, 'CONNECTING');
      vpnExtension.createVpnConnection = createVpnConnection;
      tell(endVpn());
      await phone.advance(MINUTE);
      assert.deepEqual([phone.vpn === null, starts(), report().lastResult], [true, 2, 'failed'], 'given up like any other start');
      if (hidden) {
        await phone.open();
        await phone.advance(3000);
        assertBack(at, 3);
      } else {
        assert.equal(card().key, TAP);
        await phone.lock();
        await phone.advance(HOUR);
        await phone.unlock();
        await phone.advance(MINUTE);
        assert.equal(starts(), 2);
      }
    });
  }

  for (const hidden of [false, true]) {
    test(`${hidden ? 'in the background' : 'in front'}, and the system takes a while to clear the VPN away: the cut connection tells when`, async () => {
      await connected();
      if (hidden) {
        await phone.hide();
        await phone.advance(1000);
      }
      const { tunnel } = phone;
      const [link] = phone.links.values();
      phone.links.clear();
      const at = endVpn();
      phone.tunnel = tunnel;
      tell(at);
      await phone.advance(500);
      assert.deepEqual([phone.page.connState, starts()], ['CONNECTED', 1], 'the system still has it');
      phone.tunnel = null;
      phone.post('ui', () => link.options.onDisconnect({}));
      await phone.advance(1000);
      assert.equal(starts(), 2);
      assert.ok(phone.tunnel !== null);
      if (!hidden) {
        assertBack(at);
      }
    });
  }

  test('what the system says about other things asks nothing of it', async () => {
    const page = await connected();
    await phone.hide();
    const asked = questions();
    const others = async () => {
      tell(phone.now - HOUR); // the end of an earlier VPN
      tell(phone.now, { role: 'ui' });
      tell(phone.now, { event: 'BATTERY_USAGE' });
      await phone.advance(MINUTE);
    };
    await others();
    assert.deepEqual([asked.times, starts(), page.connState], [0, 1, 'CONNECTED']);
    page.controller.setAutoReconnectEnabled(false);
    tell(endVpn());
    await phone.advance(MINUTE);
    assert.deepEqual([starts(), page.connState], [1, 'DISCONNECTED']);
    asked.times = 0;
    await others();
    assert.equal(asked.times, 0, 'when it has ended neither');
  });

  for (const cut of [true, false]) {
    test(`in the background, not frozen${cut ? '' : ', and only the system\'s notice tells'}: back before the user looks`, async () => {
      await connected();
      await phone.hide();
      await phone.advance(1000);
      if (!cut) {
        phone.links.clear();
      }
      const at = endVpn();
      await phone.advance(500);
      assert.equal(starts(), 1, 'not without a reason');
      tell(at);
      await phone.advance(3000);
      assert.equal(starts(), 2);
      assert.ok(phone.tunnel !== null);
      assert.equal(phone.rankOf('vpn'), 400, 'and it is held again');
      assert.equal(report().lastInBackground, true);
      await phone.advance(HOUR);
      await phone.open();
      await phone.advance(3000);
      assertBack(at);
    });
  }

  test('where the user allows no work in the background, it waits for them', async () => {
    const page = await connected();
    page.settingsSnap.allowBackgroundRun = false;
    page.controller.setAllowBackgroundRun(false);
    const at = await endedInFront();
    await phone.hide();
    tell(at);
    await phone.advance(HOUR);
    assert.equal(starts(), 1);
    await phone.open();
    await phone.advance(3000);
    assertBack(at);
    assert.equal(report().lastInBackground, false);
  });

  test('in the background the system does not say what VPN there is: asked once, and again in front', async () => {
    const page = await connected();
    page.settingsSnap.allowBackgroundRun = false; // it is over before the page is left
    page.controller.setAllowBackgroundRun(false);
    const at = await endedInFront();
    await phone.hide();
    page.settingsSnap.allowBackgroundRun = true;
    page.controller.setAllowBackgroundRun(true);
    const { asked, over } = noAnswer();
    tell(at);
    await phone.advance(MINUTE);
    assert.deepEqual([asked.times, starts(), report().lastResult], [1, 1, 'unclear']);
    for (let i = 0; i < 3; i++) {
      tell(phone.now, { event: 'BATTERY_USAGE' });
      await phone.advance(HOUR);
    }
    assert.equal(asked.times, 1);
    over();
    await phone.open();
    await phone.advance(3000);
    assertBack(at);
  });

  test('in the background there is another VPN: that settles it', async () => {
    const page = await connected();
    page.settingsSnap.allowBackgroundRun = false;
    page.controller.setAllowBackgroundRun(false);
    const at = await endedInFront();
    await phone.hide();
    page.settingsSnap.allowBackgroundRun = true;
    page.controller.setAllowBackgroundRun(true);
    phone.tunnel = { config: {}, fd: 99 };
    tell(at);
    await phone.advance(MINUTE);
    assert.equal(report().lastResult, 'other_vpn');
    phone.tunnel = null;
    await phone.open();
    await phone.advance(MINUTE);
    await assertLeftToTheUser(MEMORY);
  });

  test('nothing is drawn in the background', async () => {
    const page = await connected();
    await phone.hide();
    await phone.advance(1000);
    let drawn = 0;
    const draw = page.syncRuntimeAndRefreshUi;
    page.syncRuntimeAndRefreshUi = (...given) => { drawn += 1; return draw.apply(page, given); };
    tell(endVpn());
    await phone.advance(MINUTE);
    assert.deepEqual([page.connState, starts(), drawn], ['CONNECTED', 2, 0]);
  });

  test('in the background the system does not answer the start either: given up like any other, and once more in front', async () => {
    await connected();
    await phone.hide();
    await phone.advance(1000);
    const start = slow('vpnExtension', 'startVpnExtensionAbility');
    const at = endVpn();
    tell(at);
    await phone.advance(MINUTE);
    assert.ok(start.waiting);
    start.refuse();
    await phone.advance(HOUR);
    tell(phone.now, { event: 'BATTERY_USAGE' });
    await phone.settle();
    assert.equal(report().lastResult, 'failed');
    const before = starts();
    await phone.open();
    await phone.advance(3000);
    assertBack(at, before + 1);
  });

  test('the user disconnects with the card while it connects in the background: ended for good', async () => {
    const page = await connected();
    await phone.hide();
    await phone.advance(1000);
    const { refused } = refuseStarts(() => !page.uiVisible);
    tell(endVpn());
    await phone.advance(2000);
    assert.deepEqual([page.connState, refused.length > 0], ['RETRYING', true]);
    phone.storage.set('linkflowPendingNotificationAction', 'disconnect');
    await phone.open();
    await phone.advance(MINUTE);
    await phone.lock();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.deepEqual([page.connState, starts(), phone.vpn === null], ['DISCONNECTED', 1, true]);
  });

  test('refused in the background, and then the user opens LinkFlow with the reconnect key: their try is the last one', async () => {
    const page = await connected();
    const { refused } = refuseStarts();
    await phone.hide();
    await phone.advance(1000);
    tell(endVpn());
    await phone.advance(2 * MINUTE);
    const tries = refused.length;
    phone.storage.set('linkflowPendingNotificationAction', 'reconnect');
    await phone.open();
    await phone.advance(10 * MINUTE);
    assert.equal(page.connState, 'FAILED');
    assert.equal(refused.length, 2 * tries);
  });

  test('there LinkFlow ends the VPN itself when it is left, and nothing brings that back', async () => {
    const page = await connected();
    page.settingsSnap.allowBackgroundRun = false;
    page.controller.setAllowBackgroundRun(false);
    await phone.hide();
    await phone.advance(1000);
    assert.equal(phone.tunnel, null);
    tell(endVpn());
    await phone.advance(HOUR);
    await phone.open();
    await phone.advance(MINUTE);
    assert.equal(starts(), 1);
    assert.deepEqual([page.connState, card().text], ['DISCONNECTED', '']);
  });

  test('the system refuses a start from the background: tried like any other for a minute, and again when LinkFlow is in front', async () => {
    await connected();
    const { refused } = refuseStarts(() => !phone.page.uiVisible);
    await phone.hide();
    await phone.advance(1000);
    const at = endVpn();
    tell(at);
    await phone.advance(MINUTE);
    const tries = refused.length;
    assert.ok(tries >= 1 && tries <= 6, `${tries} tries`);
    tell(at);
    await phone.settle();
    assert.equal(report().lastResult, 'failed');
    await phone.screen(false);
    await phone.advance(2 * HOUR);
    await phone.screen(true);
    await phone.advance(2 * HOUR);
    assert.equal(refused.length, tries, 'it does not keep asking');
    await phone.open();
    await phone.advance(3000);
    assertBack(at);
  });

  test('the page is frozen in the middle of it, and the new VPN is ended too: that end counts now', async () => {
    await connected();
    await phone.hide();
    await phone.advance(1000);
    const start = slow('vpnExtension', 'startVpnExtensionAbility', { done: true });
    const first = endVpn();
    await phone.advance(20);
    tell(first);
    await phone.settle();
    assert.ok(start.waiting);
    phone.freeze('ui');
    await phone.advance(20_000);
    assert.equal(starts(), 2);
    phone.post('ui', () => start.answer());
    const at = endVpn();
    tell(at);
    await phone.advance(10_000);
    await phone.unlock();
    await phone.advance(5000);
    assertBack(at, 3);
    assert.deepEqual([report().started, report().lastEndedAtMs], [2, at]);
  });

  for (const [what, options, then] of [
    ['and the VPN is up meanwhile', { done: true }, 'answer'],
    ['and the system refuses the start', {}, 'refuse']
  ]) {
    test(`the page is frozen in the middle of it, ${what}`, async () => {
      await connected();
      await phone.hide();
      await phone.advance(1000);
      const start = slow('vpnExtension', 'startVpnExtensionAbility', options);
      const at = endVpn();
      tell(at);
      await phone.settle();
      assert.ok(start.waiting);
      phone.freeze('ui');
      await phone.advance(HOUR);
      assert.equal(phone.tunnel !== null, then === 'answer');
      await phone.screen(true);
      await phone.thaw('ui');
      await phone.advance(100); // what was due in the hour comes first
      start[then]();
      await phone.open();
      await phone.advance(5000);
      assertBack(at);
    });
  }

  test('begun while the phone was being unlocked and failed in front of the user: no second round', async () => {
    const at = await endedAtMidnight();
    let behind = 0;
    const { refused, noMore } = refuseStarts(() => { behind += phone.page.uiVisible ? 0 : 1; return true; });
    tell(at);
    await phone.unlock();
    await phone.advance(5 * MINUTE);
    const inFront = refused.length - behind; // counted anew: what was refused in the background says nothing about these
    assert.ok(behind <= 1 && inFront >= 1 && inFront <= 6, `${behind} tries, then ${inFront}`);
    assert.deepEqual([phone.page.connState, card().key, report().lastResult], ['FAILED', TAP, 'failed']);
    noMore();
    await tap();
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  test('in front it does not come up: that is what the user reads, and it is not tried again', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    await phone.advance(1000);
    const { refused, noMore } = refuseStarts();
    tell(at);
    await phone.advance(2 * MINUTE);
    const tries = refused.length;
    assert.ok(tries >= 1 && tries <= 6, `${tries} tries, like after a tap`);
    assert.deepEqual([phone.page.connState, card().key, card().error], ['FAILED', TAP, true]);
    assert.deepEqual([report().started, report().lastResult], [1, 'failed']);
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(refused.length, tries);
    noMore();
    await tap();
    assert.equal(phone.page.connState, 'CONNECTED');
    assert.equal(report().lastResult, 'failed');
  });
});

describe('what stays ended until the user taps', () => {
  test('the user has disconnected, and then the system ends what is left of the process', async () => {
    await connected();
    await tap();
    assert.equal(phone.page.connState, 'DISCONNECTED');
    await phone.lock();
    tell(endVpn());
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(starts(), 1);
    assert.deepEqual([phone.page.connState, card().text], ['DISCONNECTED', '']);
  });

  test('the user has disconnected with the card, long after the VPN had ended', async () => {
    const at = await endedAtMidnight();
    tell(at);
    await phone.advance(7 * HOUR);
    phone.storage.set('linkflowPendingNotificationAction', 'disconnect'); // as EntryAbility does
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(starts(), 1, 'not even for a moment');
    assert.equal(phone.page.connState, 'DISCONNECTED');
    await phone.lock();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(starts(), 1);
  });

  for (const locked of [false, true]) {
    for (const first of ['the process', 'the VPN']) {
      test(`switched off in the system's settings or by another VPN, ${locked ? 'at night' : 'with LinkFlow in front'}, ${first} first`, async () => {
        await connected();
        if (locked) {
          await phone.lock();
        }
        if (first === 'the VPN') {
          phone.tunnel = null;
        }
        phone.stopVpn();
        await phone.advance(MINUTE);
        tell(endVpn()); // and then the system ends the process that was left
        if (locked) {
          await phone.unlock();
        }
        await phone.advance(MINUTE);
        assert.equal(phone.page.connState, 'DISCONNECTED');
        await assertLeftToTheUser(/不是 LinkFlow 关的/);
      });
    }
  }

  test('another VPN has come up since: it is not pushed out, and when it has ended neither', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    await phone.advance(1000);
    assert.equal(phone.page.connState, 'DISCONNECTED');
    const theirs = { config: {}, fd: 99 };
    phone.tunnel = theirs;
    tell(at);
    await phone.advance(MINUTE);
    assert.equal(phone.tunnel, theirs);
    assert.equal(report().lastResult, 'other_vpn');
    phone.tunnel = null;
    await assertLeftToTheUser(MEMORY);
  });

  test('another VPN took its place in the night, and LinkFlow was opened while it ran', async () => {
    const at = await endedAtMidnight();
    const theirs = { config: {}, fd: 99 };
    phone.tunnel = theirs;
    tell(at);
    await phone.unlock();
    await phone.advance(5 * MINUTE);
    assert.equal(phone.tunnel, theirs);
    assert.equal(starts(), 1);
    await phone.lock();
    await phone.advance(HOUR);
    phone.tunnel = null;
    await phone.unlock();
    await phone.advance(5 * MINUTE);
    assert.equal(starts(), 1);
    assert.notEqual(phone.page.connState, 'CONNECTED');
  });

  test('the system does not say what VPN there is', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    await phone.advance(1000);
    const { over } = noAnswer();
    tell(at);
    await phone.advance(MINUTE);
    assert.equal(report().lastResult, 'unclear');
    over();
    await assertLeftToTheUser(MEMORY);
  });

  const others = {
    'the VPN process has crashed': [{ event: 'APP_CRASH', reason: 'CppCrash' }, /异常退出/],
    'it used too much memory itself': [{ reason: 'RssThresholdKiller' }, /^系统在 [\d: -]+ 结束了后台 VPN。/],
    'the phone was switched to save power': [{ reason: 'PowerSaveClean' }, /^系统在 [\d: -]+ 结束了后台 VPN。/],
    'a reason that nobody knows': [{ reason: 'UserRequest' }, /^系统在 [\d: -]+ 结束了后台 VPN。/],
    'a reason that says memory, but is none of the known ones': [{ reason: 'LowMemoryKillByUser' }, /^系统在 [\d: -]+ 结束了后台 VPN。/],
    'no reason': [{ reason: '' }, /^系统在 [\d: -]+ 结束了后台 VPN。/],
    'it was the process of the page': [{ role: 'ui' }, NO_REASON]
  };
  for (const [what, [said, text]] of Object.entries(others)) {
    test(what, async () => {
      const at = await endedAtMidnight();
      tell(at, said);
      await phone.unlock();
      await phone.advance(3000);
      await assertLeftToTheUser(text);
    });
  }

  test('the notice is about an earlier end', async () => {
    await connected();
    await phone.advance(10 * MINUTE);
    await phone.lock();
    endVpn();
    tell(phone.now - 5 * MINUTE);
    await phone.unlock();
    await phone.advance(3000);
    await assertLeftToTheUser(NO_REASON);
  });

  test('the user has switched it off', async () => {
    const page = await connected();
    page.settingsSnap.autoReconnectOnNetworkSwitch = false;
    page.controller.setAutoReconnectEnabled(false);
    await phone.lock();
    const at = endVpn();
    tell(at);
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(report().lastResult, 'switched_off');
    page.controller.setAutoReconnectEnabled(true);
    tell(at);
    await phone.advance(MINUTE);
    await assertLeftToTheUser(MEMORY);
  });

  for (const frozen of [true, false]) {
    test(`the VPN had given up by itself before, ${frozen ? 'with the page frozen' : 'and the page knew'}`, async () => {
      await connected();
      await (frozen ? phone.lock() : phone.hide());
      phone.kits.vpn.native.startCore = () => JSON.stringify({ ok: false, loaded: true, running: false, error: 'no' });
      phone.core.end();
      await phone.advance(20 * MINUTE);
      assert.equal(phone.shared('ext_runtime_snapshot.json').connectionStateMirror, 'FAILED');
      assert.equal(phone.page.connState, frozen ? 'CONNECTED' : 'FAILED');
      const before = starts();
      phone.tunnel = null;
      tell(endVpn());
      await phone.advance(HOUR);
      await phone.unlock();
      await phone.advance(MINUTE);
      assert.equal(starts(), before);
      assert.equal(report().started, 0);
      assert.notEqual(phone.page.connState, 'CONNECTED');
      assert.equal(card().key, TAP);
    });
  }

  for (const target of ['direct', 'proxy']) {
    test(`the range has changed since, a domain is ${target} now: the user connects with the new one`, async () => {
      const page = await connected();
      const at = await endedInFront();
      const range = () => page.splitStore.resolveEffectiveSplitConfig(SELF);
      const was = range().candidateScopeFingerprint;
      assert.ok(page.splitStore.addUserDomainException('added.example', target, SELF).ok);
      page.splitStore.setScopeExpansionConfirmed(true, SELF);
      assert.equal(range().valid, true);
      assert.notEqual(range().candidateScopeFingerprint, was);
      tell(at);
      await phone.advance(MINUTE);
      assert.equal(report().lastResult, 'range_changed');
      await assertLeftToTheUser(MEMORY);
    });
  }

  test('a wider range waits for the user to confirm it: nothing is started, and the user is led nowhere', async () => {
    const page = await connected();
    const at = await endedInFront();
    assert.ok(page.splitStore.addUserDomainException('added.example', 'proxy', SELF).ok);
    tell(at);
    await phone.advance(MINUTE);
    assert.equal(starts(), 1);
    assert.match(card().text, MEMORY);
    assert.deepEqual([page.activeTab, report().lastResult], [0, 'not_ready']);
  });

  test('the node is gone: nothing is started, and the user is led nowhere', async () => {
    const page = await connected();
    const at = await endedInFront();
    page.allSavedNodes.forEach((n) => assert.ok(page.profileStore.deleteProfile(n.profileId)));
    tell(at);
    await phone.advance(MINUTE);
    assert.equal(starts(), 1);
    assert.match(card().text, MEMORY);
    assert.equal(page.activeTab, 0);
    assert.equal(report().lastResult, 'not_ready');
  });

  test('the node of a single app is gone: the same', async () => {
    const page = await connected();
    const at = await endedInFront();
    page.resolveExtraOutboundsForSplit = () => ({ ok: false, entries: [], missingProfileIds: ['gone'], errorCode: 'ERR_DEDICATED_NODE_MISSING', errorMessage: 'gone' });
    tell(at);
    await phone.advance(MINUTE);
    assert.deepEqual([starts(), page.activeTab, report().lastResult], [1, 0, 'not_ready']);
    assert.match(card().text, MEMORY);
  });

  test('the consent to the privacy notice is withdrawn', async () => {
    const page = await connected();
    const at = await endedInFront();
    page.onRevoked = () => {};
    const question = slow('connection', 'getAllNets');
    tell(at);
    await phone.settle();
    assert.ok(question.waiting, 'it was about to');
    const withdrawn = page.withdrawConsent();
    question.answer();
    await phone.advance(MINUTE);
    await withdrawn;
    tell(at);
    await phone.advance(MINUTE);
    assert.deepEqual([starts(), report().started, phone.vpn === null], [1, 0, true]);
  });

  test('the consent is withdrawn before the system says anything: nobody is asked', async () => {
    const page = await connected();
    page.onRevoked = () => {};
    const at = endVpn();
    await page.withdrawConsent();
    const asked = questions();
    const { controller } = page;
    const read = controller.syncOrReadStateForUi;
    let reads = 0;
    controller.syncOrReadStateForUi = (...given) => { reads += 1; return read.apply(controller, given); };
    tell(at);
    await phone.advance(MINUTE);
    assert.deepEqual([asked.times, reads, starts(), report().started], [0, 0, 1, 0]);
  });

});

describe('a low-memory return belongs to one loss and one system query', () => {
  for (const core of CORES) {
    for (const reenable of [false, true]) {
      test(`${core}: switching off while waiting cancels this return${reenable ? ', even after switching back on' : ''}`, async () => {
        const page = await connected({ core });
        const at = await endedInFront();
        const question = slow('connection', 'getAllNets');
        tell(at);
        await phone.settle();
        assert.ok(question.waiting);
        const set = (on) => {
          page.settingsSnap = page.settingsStore.setAutoReconnectOnNetworkSwitch(on);
          page.controller.setAutoReconnectEnabled(on);
        };
        set(false);
        if (reenable) set(true);
        question.answer();
        await phone.advance(MINUTE);
        assert.deepEqual([starts(), report().started, phone.vpn], [1, 0, null]);
        assert.equal(report().lastResult, 'switched_off');
        await tap();
        assert.equal(page.connState, 'CONNECTED', 'a manual start is still allowed');
      });
    }

    test(`${core}: an earlier crash notice corrects the end before the system answers`, async () => {
      const page = await connected({ core });
      const at = await endedInFront();
      const question = slow('connection', 'getAllNets');
      tell(at + 500);
      await phone.settle();
      assert.ok(question.waiting);
      tell(at, { event: 'APP_CRASH', reason: 'CppCrash' });
      await phone.settle();
      assert.equal(page.controller.getVpnLoss().cause, 'crash');
      question.answer();
      await phone.advance(MINUTE);
      assert.deepEqual([starts(), report().started, phone.vpn], [1, 0, null]);
    });

    test(`${core}: the user no longer allows a background start when the answer comes`, async () => {
      const page = await connected({ core });
      const at = await endedInFront();
      const question = slow('connection', 'getAllNets');
      tell(at);
      await phone.settle();
      assert.ok(question.waiting);
      page.settingsSnap.allowBackgroundRun = false;
      page.controller.setAllowBackgroundRun(false);
      await phone.hide();
      await phone.advance(1000);
      question.answer();
      await phone.advance(MINUTE);
      assert.deepEqual([starts(), report().started, phone.vpn], [1, 0, null]);
    });

    for (const newerVpn of [false, true]) {
      test(`${core}: late answer cannot ${newerVpn ? 'replace another VPN' : 'cancel the new return'}`, async () => {
        const page = await connected({ core });
        const firstEnd = await endedInFront();
        const stale = slow('connection', 'getAllNets', { done: true });
        tell(firstEnd);
        await phone.settle();
        assert.ok(stale.waiting);
        await tap();
        assert.equal(page.connState, 'CONNECTED');
        const secondEnd = await endedInFront();
        const current = slow('connection', 'getAllNets');
        const theirs = { config: {}, fd: 99 };
        if (newerVpn) phone.tunnel = theirs;
        tell(secondEnd);
        await phone.settle();
        assert.ok(current.waiting);
        if (newerVpn) stale.answer(); else stale.refuse();
        await phone.advance(3000);
        assert.equal(starts(), 2, 'the old query owns neither the new start nor its cancellation');
        current.answer();
        await phone.advance(3000);
        if (newerVpn) {
          assert.equal(starts(), 2);
          assert.equal(phone.tunnel, theirs);
          assert.equal(report().lastResult, 'other_vpn');
        } else {
          assertBack(secondEnd, 3);
        }
      });
    }

    for (const action of ['disconnect', 'withdraw consent']) {
      test(`${core}: ${action} overtakes a queued return`, async () => {
        const page = await connected({ core });
        const at = await endedInFront();
        let unblock;
        const wait = new Promise((resolve) => { unblock = resolve; });
        const blocked = page.controller.enqueueOp(() => wait);
        tell(at);
        await phone.settle();
        assert.equal(report().started, 1);
        page.onRevoked = () => {};
        const stop = action === 'disconnect' ? page.handleQuickSurfaceAction('disconnect') : page.withdrawConsent();
        unblock();
        await blocked;
        await phone.advance(MINUTE);
        await stop;
        assert.equal(starts(), 1);
        assert.ok(phone.vpn === null);
      });
    }

    test(`${core}: switching off before a queued return launches blocks it`, async () => {
      const page = await connected({ core });
      const at = await endedInFront();
      let unblock;
      const wait = new Promise((resolve) => { unblock = resolve; });
      const blocked = page.controller.enqueueOp(() => wait);
      tell(at);
      await phone.settle();
      assert.equal(report().started, 1);
      assert.equal(starts(), 1);
      page.settingsSnap = page.settingsStore.setAutoReconnectOnNetworkSwitch(false);
      page.controller.setAutoReconnectEnabled(false);
      unblock();
      await blocked;
      await phone.advance(MINUTE);
      assert.deepEqual([starts(), phone.vpn], [1, null]);
      assert.equal(report().lastResult, 'switched_off');
    });
  }
});

describe('the user is faster', () => {
  /** The system takes a while to say what VPN there is, and meanwhile the user does something. */
  async function meanwhile(act, { through = false } = {}) {
    const at = await endedAtMidnight();
    await phone.unlock();
    await phone.advance(1000);
    const question = slow('connection', 'getAllNets');
    tell(at);
    await phone.settle();
    assert.ok(question.waiting, 'it asks the system first');
    const done = act(phone.page);
    if (through) {
      await phone.advance(3000);
    }
    question.answer();
    await phone.advance(3000);
    await done;
  }

  for (const through of [false, true]) {
    test(`a tap${through ? ', long before the system answers' : ''}: one connection, not two`, async () => {
      await meanwhile((page) => page.handleToggleConnection(), { through });
      await phone.advance(10 * MINUTE);
      assert.equal(starts(), 2);
      assert.deepEqual([phone.page.connState, card().text], ['CONNECTED', '']);
      assert.deepEqual([report().started, report().lastResult], [0, 'superseded']);
    });
  }

  test('their own try has failed by the time the system answers: it was the last one', async () => {
    const page = await connected();
    const at = await endedInFront();
    const question = slow('connection', 'getAllNets');
    tell(at);
    await phone.settle();
    assert.ok(question.waiting);
    const { refused } = refuseStarts();
    await tap();
    await phone.advance(2 * MINUTE);
    assert.equal(page.connState, 'FAILED');
    const tries = refused.length;
    question.answer();
    await phone.advance(2 * MINUTE);
    assert.deepEqual([refused.length, report().started, report().lastResult], [tries, 0, 'superseded']);
  });

  test('an answer that comes much too late starts nothing', async () => {
    const page = await connected();
    const at = await endedInFront();
    const question = slow('connection', 'getAllNets', { done: true });
    tell(at);
    await phone.settle();
    assert.ok(question.waiting);
    await tap();
    assert.equal(page.connState, 'CONNECTED');
    const { refused } = refuseStarts();
    tell(endVpn());
    await phone.advance(1000);
    assert.deepEqual([page.connState, refused.length], ['RETRYING', 1], 'asked anew, and started');
    question.answer(); // there was no VPN then
    await phone.settle();
    assert.equal(refused.length, 1);
  });

  const at_it = {
    'connecting or loading something': ['isBusy', true, false],
    'disconnecting': ['isStoppingBusy', true, false],
    'changing the node': ['isSwitchingProfile', true, false],
    'changing the node, or LinkFlow is': ['activeSwitchExec', { kind: 'manual' }, null],
    'looking for the fastest node': ['smartPickRunning', true, false]
  };
  for (const [what, [flag, on, off]] of Object.entries(at_it)) {
    test(`the user is ${what}: it waits until they are done`, async () => {
      const page = await connected();
      const at = await endedInFront();
      page[flag] = on;
      const asked = questions();
      tell(at);
      await phone.advance(1000);
      assert.deepEqual([starts(), asked.times], [1, 0]);
      page[flag] = off;
      page.onSystemEventsReceived();
      await phone.advance(3000);
      assertBack(at);
    });

    test(`the user is ${what} by the time the system has answered: it stays out of the way`, async () => {
      const page = await connected();
      const at = await endedInFront();
      const question = slow('connection', 'getAllNets');
      tell(at);
      await phone.settle();
      assert.ok(question.waiting);
      page[flag] = on;
      question.answer();
      await phone.advance(1000);
      page[flag] = off;
      await phone.advance(MINUTE);
      assert.deepEqual([starts(), report().lastResult], [1, 'superseded']);
      assert.match(card().text, MEMORY);
    });
  }

  for (const through of [false, true]) {
    test(`disconnect${through ? ', long before the system answers' : ''}: none`, async () => {
      await meanwhile((page) => page.handleQuickSurfaceAction('disconnect'), { through });
      await phone.lock();
      await phone.unlock();
      await phone.advance(10 * MINUTE);
      assert.equal(starts(), 1);
      assert.deepEqual([phone.page.connState, card().text], ['DISCONNECTED', '']);
    });
  }

  /** The phone takes its time to make the tunnel, until the returned function is called. */
  function slowTunnel() {
    const { vpnExtension } = phone.kits.vpn;
    const { createVpnConnection } = vpnExtension;
    let ready;
    const waiting = new Promise((resolve) => { ready = resolve; });
    vpnExtension.createVpnConnection = (...given) => {
      const made = createVpnConnection(...given);
      return { ...made, create: async (config) => { await waiting; return made.create(config); } };
    };
    return () => { vpnExtension.createVpnConnection = createVpnConnection; ready(); };
  }

  /**
   * LinkFlow is opened, the user reaches for "connect", and in that moment the VPN begins to come back by itself: under their
   * finger the button has become "disconnect". On the phone the user had been that quick five of eight times.
   */
  const presses = {
    'the big button': (page) => page.handleToggleConnection(),
    'the key of the message': (page) => page.dispatchFeedbackActionKind('retry_connect')
  };
  for (const [button, press] of Object.entries(presses)) {
    for (const connecting of [true, false]) {
      test(`${button}, meant to connect, ${connecting ? 'while it connects' : 'and it is back already'}: it stays`, async () => {
        const at = await endedAtMidnight();
        await phone.unlock();
        await phone.advance(1000);
        const ready = connecting ? slowTunnel() : null;
        tell(at);
        await phone.settle();
        const state = connecting ? 'CONNECTING' : 'CONNECTED';
        for (const later of [0, 700, 700]) { // it has turned just now, and up to 1.4 s ago
          await phone.advance(later);
          assert.equal(phone.page.connState, state);
          press(phone.page);
          await phone.settle();
        }
        ready?.();
        await phone.advance(200);
        assertBack(at);
        assert.deepEqual([report().started, report().lastResult], [1, 'connected']);
        await tap();
        assert.equal(phone.page.connState, 'DISCONNECTED', 'now it means what it says');
        await phone.advance(HOUR);
        assert.equal(starts(), 2);
      });
    }
  }

  test('no network: it waits for one, and a tap that was meant to connect does not end that', async () => {
    const at = await endedAtMidnight();
    await phone.network(false);
    await phone.unlock();
    await phone.advance(1000);
    tell(at);
    await phone.settle();
    assert.equal(phone.page.connState, 'RETRYING');
    phone.page.handleToggleConnection();
    await phone.advance(MINUTE);
    await phone.network(true);
    await phone.advance(10_000);
    assertBack(at);
  });

  test('it had begun in the background: who opens LinkFlow finds the button as it is', async () => {
    await connected();
    await phone.hide();
    await phone.advance(1000);
    tell(endVpn());
    await phone.settle();
    assert.deepEqual([starts(), report().lastInBackground], [2, true]);
    await phone.open();
    assert.equal(phone.page.connState, 'CONNECTED');
    await tap();
    assert.equal(phone.page.connState, 'DISCONNECTED');
  });

  test('disconnect on the card or in the notification always counts, at once', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    tell(at);
    await phone.settle();
    assert.equal(phone.page.connState, 'CONNECTED');
    await phone.page.handleQuickSurfaceAction('disconnect');
    await phone.advance(HOUR);
    assert.deepEqual([phone.page.connState, starts()], ['DISCONNECTED', 2]);
  });

  test('it fails at once, and the user connects: their next tap ends that, within the same second', async () => {
    const page = await connected();
    const at = await endedInFront();
    const { vpnExtension } = phone.kits.ui;
    const start = vpnExtension.startVpnExtensionAbility;
    vpnExtension.startVpnExtensionAbility = async () => { phone.authorize(false); }; // no, says the user in the dialog
    tell(at);
    await phone.advance(100);
    assert.equal(page.connState, 'CONNECTING');
    page.onSystemEventsReceived();
    assert.equal(page.connState, 'ACTION_REQUIRED');
    vpnExtension.startVpnExtensionAbility = start;
    await page.handleToggleConnection();
    await phone.advance(100);
    assert.equal(page.connState, 'CONNECTED');
    await tap();
    assert.equal(page.connState, 'DISCONNECTED');
  });

  test('the clock of the phone is set back in that moment: the button works all the same', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    tell(at);
    await phone.settle();
    assert.equal(phone.page.connState, 'CONNECTED');
    phone.now -= HOUR;
    await tap();
    assert.equal(phone.page.connState, 'DISCONNECTED');
  });

  test('disconnect while it connects: ended for good', async () => {
    const at = await endedAtMidnight();
    await phone.unlock();
    const start = slow('vpnExtension', 'startVpnExtensionAbility');
    tell(at);
    await phone.settle();
    tell(at); // once more
    await phone.settle();
    assert.equal(phone.page.connState, 'CONNECTING');
    await phone.advance(2000); // time to read that
    const stopped = phone.page.handleToggleConnection();
    start.answer();
    await phone.advance(5000);
    await stopped;
    tell(at);
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(starts(), 2);
    assert.ok(phone.vpn === null);
    assert.deepEqual([phone.page.connState, card().text], ['DISCONNECTED', '']);
  });

  for (const key of ['linkflowPendingNotificationAction', 'linkflowPendingWidgetAction']) {
    test(`opened with a reconnect key (${key}): one connection, and it is the user's`, async () => {
      const at = await endedAtMidnight();
      tell(at);
      phone.storage.set(key, 'reconnect');
      await phone.unlock();
      await phone.advance(10 * MINUTE);
      assert.equal(phone.page.connState, 'CONNECTED');
      assert.deepEqual([starts(), report().started], [2, 0]);
    });
  }
});

describe('again and again', () => {
  const again = async () => {
    const at = endVpn();
    tell(at);
    await phone.advance(5000);
    return at;
  };

  test('three times in an hour, then it is up to the user; later it does it again', async () => {
    await connected();
    for (let i = 1; i <= 3; i++) {
      assertBack(await again(), 1 + i);
      await phone.advance(5 * MINUTE);
    }
    await again();
    assert.equal(phone.page.connState, 'DISCONNECTED');
    assert.match(card().text, MEMORY);
    assert.equal(card().key, TAP);
    await phone.advance(10 * MINUTE);
    await phone.lock();
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(starts(), 4);
    assert.equal(report().lastResult, 'too_often');
    await tap();
    assert.equal(phone.page.connState, 'CONNECTED');
    await phone.advance(HOUR);
    assertBack(await again(), 6);
  });

  test('left ended because it happened too often: back when LinkFlow is opened an hour later', async () => {
    await connected();
    for (let i = 0; i < 4; i++) {
      await again();
    }
    assert.equal(starts(), 4);
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(3000);
    assert.equal(starts(), 5);
    assert.equal(phone.page.connState, 'CONNECTED');
  });

  test('refused in the background and made up for in front: that is one end, not two', async () => {
    const page = await connected();
    const { refused } = refuseStarts(() => !page.uiVisible);
    for (let i = 1; i <= 3; i++) {
      await phone.hide();
      await phone.advance(1000);
      tell(endVpn());
      await phone.advance(2 * MINUTE);
      assert.ok(refused.length >= i);
      await phone.open();
      await phone.advance(3000);
      assert.deepEqual([page.connState, starts()], ['CONNECTED', 1 + i]);
      await phone.advance(MINUTE);
    }
  });

  test('two nights, two times', async () => {
    await connected();
    for (let night = 1; night <= 2; night++) {
      await phone.lock();
      await phone.advance(4 * HOUR);
      const at = endVpn();
      tell(at);
      await phone.advance(4 * HOUR);
      await phone.unlock();
      await phone.advance(3000);
      assertBack(at, 1 + night);
      await phone.advance(10 * MINUTE);
      await phone.lock();
      await phone.advance(12 * HOUR);
      await phone.unlock();
    }
  });
});

test('no network in the morning: it waits without asking around, and connects once when there is one', async () => {
  const at = await endedAtMidnight();
  await phone.network(false);
  tell(at);
  await phone.unlock();
  await phone.advance(MINUTE);
  assert.equal(phone.page.connState, 'RETRYING');
  assert.match(card().text, /正在自动重新连接/);
  const asked = questions();
  await phone.advance(30 * MINUTE);
  assert.equal(starts(), 1);
  assert.equal(asked.times, 0);
  await phone.network(true);
  await phone.advance(10_000);
  assertBack(at);
});

test('nothing of it runs in the night: no timer, no question to the system', async () => {
  await connected();
  await phone.hide(); // and the system does not freeze it
  await phone.advance(MINUTE);
  const asked = questions();
  const timers = () => [...phone.jobs.values()].filter((job) => job.owner === 'ui').length;
  const waiting = timers();
  endVpn();
  await phone.advance(MINUTE);
  assert.ok(asked.times <= 1, `${asked.times} questions`);
  const { times } = asked;
  await phone.advance(8 * HOUR);
  assert.deepEqual([asked.times, timers(), starts()], [times, waiting, 1]);
});

test('nor when it has come back in the background', async () => {
  await connected();
  await phone.hide();
  await phone.advance(MINUTE);
  const timers = () => [...phone.jobs.values()].filter((job) => job.owner === 'ui').length;
  const waiting = timers();
  tell(endVpn());
  await phone.advance(MINUTE);
  assert.equal(starts(), 2);
  assert.equal(timers(), waiting);
  const asked = questions();
  await phone.advance(8 * HOUR);
  assert.deepEqual([asked.times, timers(), starts()], [0, waiting, 2]);
});

test('the report says how often, when and with what result', async () => {
  const at = await endedAtMidnight();
  const nothing = { started: 0, connected: 0, lastEndedAtMs: 0, lastStartedAtMs: 0, lastConnectedAtMs: 0, lastInBackground: false, lastResult: 'none' };
  assert.deepEqual(report(), nothing);
  await phone.unlock();
  await phone.advance(1000);
  assert.deepEqual(report(), nothing);
  const start = slow('vpnExtension', 'startVpnExtensionAbility');
  tell(at);
  await phone.settle();
  const begun = phone.now;
  assert.deepEqual(report(), { ...nothing, started: 1, lastEndedAtMs: at, lastStartedAtMs: begun, lastResult: 'started' });
  await phone.advance(500);
  start.answer();
  await phone.advance(3000);
  const { lastConnectedAtMs, ...rest } = report();
  assert.deepEqual(rest, { started: 1, connected: 1, lastEndedAtMs: at, lastStartedAtMs: begun, lastInBackground: false, lastResult: 'connected' });
  assert.ok(lastConnectedAtMs >= begun + 500 && lastConnectedAtMs <= phone.now, `${lastConnectedAtMs - begun} ms`);
});

describe('what each state means', () => {
  const loss = { cause: 'low_memory', noticedAtMs: EVENING, endedAtMs: EVENING - 1000 };
  const at = (state) => ({ state, hidden: false, loss, lost: { scopeFingerprint: 'range', bar: '' } });
  const taken = () => {
    const policy = new app.code.ui.SystemEndReconnectPolicy();
    assert.ok(policy.take(at('DISCONNECTED'), true, EVENING));
    return policy;
  };
  const states = { DISCONNECTED: 'failed', FAILED: 'failed', ACTION_REQUIRED: 'failed', CONNECTED: 'connected', CONNECTING: 'started', RETRYING: 'started', DISCONNECTING: 'started' };

  test('all of them are here', () => {
    assert.deepEqual(Object.keys(states).sort(), Object.values(app.code.ui.ConnectionState).sort());
  });
  test('the start is made: the answer to an earlier question changes nothing any more', () => {
    const policy = taken();
    policy.start(false, EVENING);
    assert.equal(policy.holds(at('DISCONNECTED')), false);
  });

  for (const [state, result] of Object.entries(states)) {
    test(`${state} by the time the system has answered`, () => {
      assert.equal(taken().holds(at(state)), ['DISCONNECTED', 'FAILED'].includes(state), 'nothing is started on top of a session');
    });

    test(`${state} after the start: ${result}`, () => {
      const policy = taken();
      policy.start(false, EVENING);
      policy.sessionBegan();
      policy.follow({ ...at(state), loss: null }, EVENING + 1000);
      assert.equal(policy.getReport().lastResult, result);
      assert.deepEqual(policy.current(), result === 'failed' ? null : { endedAtMs: loss.endedAtMs, connected: result === 'connected' });
    });
  }
});

test('a VPN that has never given a sign of life: no notice is about that one', () => {
  const { VpnLossTracker } = app.code.ui;
  const tracker = new VpnLossTracker();
  const notice = { role: 'vpn', kind: 'killed', reason: 'LowMemoryKill', occurredAtMs: EVENING + 1000, receivedAtMs: EVENING + 2000 };
  tracker.takeNotice(notice);
  assert.equal(tracker.isEndTold(EVENING, EVENING + 3000), false);
  assert.ok(tracker.recordLoss(EVENING, EVENING + 3000));
  assert.equal(tracker.current().cause, 'unknown');
});

test('no app and no domain of the range gets into the report or the log', async () => {
  const page = await connected();
  assert.ok(page.splitStore.addUserDomainException('private.example', 'proxy', SELF).ok);
  page.splitStore.setScopeExpansionConfirmed(true, SELF);
  const range = page.splitStore.resolveEffectiveSplitConfig(SELF);
  await tap();
  await tap();
  const at = await endedInFront();
  const { previewJson } = page.controller.exportAnonymousDiagnosticsReport();
  tell(at);
  await phone.advance(3000);
  assert.equal(page.connState, 'CONNECTED');
  const log = JSON.stringify(page.probeService.readEvents());
  for (const text of [previewJson, page.controller.exportAnonymousDiagnosticsReport().previewJson, log]) {
    assert.ok(!text.includes('private.example'));
    assert.ok(!text.includes(range.candidateScopeFingerprint));
  }
});

test('the messages and the switch in the settings, in every language', () => {
  const { LocaleManager } = app.code.ui;
  for (const [locale, memory] of Object.entries({ 'zh-Hans': /内存不足/, 'zh-Hant': /記憶體不足/, en: /memory/ })) {
    const texts = LocaleManager.getBundle(locale, locale);
    assert.match(texts.settingsAutoReconnectDesc, memory);
    const said = [texts.homeVpnLossReconnecting, texts.homeVpnLossReconnected];
    assert.notEqual(said[0], said[1]);
    said.forEach((text) => {
      assert.match(text, memory);
      assert.equal(text.split('{time}').length, 2);
    });
  }
});
