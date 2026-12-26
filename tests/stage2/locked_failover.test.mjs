// A node that stops working while the phone is locked. The core goes on with one of the user's backups by itself, without a
// new tunnel, while the page is frozen or gone. The page finds out when it comes back: it follows, says so once, and leaves
// the deciding to the core. These tests run the whole app (whole_app.mjs). How the core decides is tested in Go
// (node_failover_test.go, failover_nodes_test.go). LINKFLOW_ROOT runs them against another tree.
import { test, describe, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Core, Phone, SELF, HOUR, MINUTE } from './whole_app.mjs';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const NAMES = ['一号', '二号', '三号', '四号'];
const CORES = ['sing-box', 'mini-box'];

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

// Someone with four nodes, one of them selected and others chosen as backups in the settings.
class User {
  static async with({ core = 'sing-box', backups = ['二号', '三号'], enabled = true, pinned = false, before: prepare } = {}) {
    phone = new Phone();
    const user = new User();
    await user.open();
    const text = NAMES.map((n, i) => `trojan://synthetic-password-${i}@192.0.2.${10 + i}:443?sni=node${i}.example#${encodeURIComponent(n)}`).join('\n');
    const store = user.page.profileStore;
    assert.ok(store.commitCandidates(store.previewImport(text, 'offline_body').candidates, 'offline_body').ok);
    user.page.refreshProfilesView();
    user.ids = Object.fromEntries(user.page.allSavedNodes.map((m) => [m.name, m.profileId]));
    assert.ok(store.selectProfile(user.ids['一号']));
    user.page.refreshProfilesView();
    user.core = core;
    // A fresh install is automatic. Exercise the requested engine explicitly.
    user.page.chooseNetworkCore(core === 'mini-box');
    assert.equal(user.page.coreSelectionHint, '');
    assert.equal(user.page.settingsSnap.automaticCore, false);
    backups.forEach((n) => user.addBackup(n));
    if (enabled && backups.length > 0) {
      user.turn(true);
    }
    if (pinned) {
      user.pin(true);
    }
    await prepare?.(user);
    return user;
  }

  static async connected(options) {
    const user = await User.with(options);
    await user.connect();
    return user;
  }

  get page() { return phone.page; }
  get policy() { return this.page.nodeFailoverPolicy; }

  async open() { await phone.open(); }

  async connect() {
    await this.page.handleToggleConnection();
    await phone.advance(3000);
    assert.equal(this.page.connState, 'CONNECTED', this.page.homeFeedbackMessage);
    assert.equal(Core.kindOf(phone.core.starts.at(-1)), this.core);
  }

  async disconnect() {
    await this.page.handleToggleConnection();
    await phone.advance(3000);
    assert.equal(this.page.connState, 'DISCONNECTED');
  }

  // The page waits for the system while it does something, so time has to go on.
  async does(work) {
    let over = false;
    const done = work.then(() => { over = true; });
    await phone.advance(MINUTE);
    assert.ok(over, 'still waiting after a minute');
    await done;
  }

  async choose(name) { await this.does(this.page.handleSelectProfile(this.ids[name])); }
  async delete(name) { await this.does(this.page.handleDeleteProfile(this.ids[name])); }

  // What the switches and buttons of the settings call.
  save(result, kind) { this.page.applyNodeFailoverSave(result, kind); }
  addBackup(name) { this.save(this.page.nodeFailoverStore.addCandidate(this.ids[name], this.page.profileStore.getSelectedProfileId()), 'list'); }
  removeBackup(name) { this.save(this.page.nodeFailoverStore.removeCandidate(this.ids[name], this.page.profileStore.getSelectedProfileId()), 'list'); }
  turn(on) { this.save(this.page.nodeFailoverStore.setEnabled(on, this.page.profileStore.getSelectedProfileId(), Object.values(this.ids)), 'switch'); }
  pin(on) { this.save(this.page.nodeFailoverStore.setPinned(on), 'pin'); }

  // A check of the connection that the page has just seen fail, on the node in use.
  async failedCheck() {
    this.page.controller.lastEndToEnd = {
      status: 'TUNNEL_FAILURE', latencyMs: 0, checkedAtMs: phone.now, usedDirectFallback: false, detail: '',
      boundProfileId: this.page.profileStore.getSelectedProfileId()
    };
    this.page.syncRuntimeAndRefreshUi();
    await phone.advance(MINUTE);
  }

  // Checks of the VPN process that fail. It resets, starts the core again, builds the tunnel again, and then gives up.
  async faults(count) {
    const vpn = phone.vpn;
    for (let i = 0; i < count && phone.vpn === vpn && vpn.recoveryExecutor.getStats().episodeStage !== 'TERMINAL_FAILURE'; i++) {
      vpn.recoveryExecutor.reportFault(vpn.activeGeneration, `synthetic-${phone.now}`, 'FAKE_TUNNEL_FAILURE', 'synthetic');
      await phone.advance(20_000);
    }
    return phone.vpn !== vpn || vpn.recoveryExecutor.getStats().episodeStage === 'TERMINAL_FAILURE' ? 'over' : 'goes on';
  }

  async givesUp() {
    assert.equal(await this.faults(9), 'over');
  }

  tag(name) { return app.code.ui.SmartRoutingRules.buildOutboundTagForProfile(this.ids[name]); }
  nameOf(tag) { return NAMES.find((n) => this.tag(n) === tag) ?? tag; }
  names(tags) { return tags.map((t) => this.nameOf(t)); }

  // In the user's words.
  get selected() { return this.page.profileNameOf(this.page.profileStore.getSelectedProfileId()); }
  get backups() { return this.page.failoverSettings.candidateProfileIds.map((id) => this.page.profileNameOf(id)); }
  get said() { return phone.core.said.map((s) => NAMES.reduce((t, n) => t.replaceAll(this.tag(n), n), s)); }
  document(i = -1) { return this.names(Core.nodesOf(phone.core.starts.at(i))); }
}

test('nothing in the harness is out of step with the page', async () => {
  const user = await User.with({ backups: [], enabled: false });
  assert.equal(user.selected, '一号');
  assert.equal(user.page.appVersionDisplay, '1.0.0 (1)');
  assert.equal(phone.context.abilityInfo.bundleName, SELF);
});

for (const core of CORES) {
  describe(`locked, with ${core}`, () => {
    test('the core goes on with the first backup by itself, and the page follows when it is back', async () => {
      const user = await User.connected({ core });
      assert.deepEqual(user.document(), ['一号', '二号', '三号'], 'the running core knows the backups, in the user\'s order');
      assert.deepEqual(user.said, ['NODES|*']);

      await phone.lock();
      await phone.advance(2 * HOUR);
      const timers = phone.jobs.size;
      phone.core.goOnWith(user.tag('二号'));
      await phone.advance(HOUR);
      assert.equal(timers, 1, 'nothing is polled while the phone is locked: this is the half hour of 「后台保活」');
      assert.deepEqual([phone.jobs.size, phone.jobsOf('vpn').length], [1, 1]);
      assert.equal(user.selected, '一号', 'the frozen page knows nothing yet');

      await phone.unlock();
      assert.equal(user.page.connState, 'CONNECTED');
      assert.equal(user.selected, '二号');
      assert.deepEqual(user.backups, ['一号', '三号'], 'the node that was left takes the place of the one in use');
      assert.equal(user.page.failoverSettings.enabled, true);
      assert.equal(user.page.homeFeedbackMessage,
        '17:01 「一号」用不了，已自动换到备用节点「二号」，VPN 没有断开。出口地区可能改变，有些网站会要求重新登录。');
      assert.match(user.page.failoverLastSwitchText, /17:01.*「一号」.*「二号」.*连不上/);
      assert.equal(user.page.activeProfileName, '二号');
      assert.match(user.page.failoverCurrentNodeText, /二号/);

      await phone.advance(10 * MINUTE);
      assert.equal(phone.vpnStarts.length, 1, 'the same VPN all the time');
      assert.equal(phone.tunnels, 1);
      assert.equal(phone.core.starts.length, 1);
      assert.deepEqual(user.said, ['NODES|*'], 'the same nodes are allowed as before');
    });

    test('the next connection begins with the node in use', async () => {
      const user = await User.connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      phone.core.goOnWith(user.tag('二号'), 'answer');
      await phone.unlock();
      await user.disconnect();
      await user.connect();
      assert.deepEqual(user.document(), ['二号', '一号', '三号']);
      assert.equal(phone.core.report().node, user.tag('二号'));
      assert.deepEqual(user.said.slice(1), ['NODES|*'], 'and the core starts over');
      assert.equal(user.selected, '二号');
    });
  });
}

describe('a page that was not there', () => {
  test('one that the system had ended says it once, and the user\'s later choice stands', async () => {
    const user = await User.connected();
    await phone.lock();
    await phone.advance(HOUR);
    phone.kill('ui');
    await phone.advance(HOUR);
    phone.core.goOnWith(user.tag('二号'), 'answer');
    await phone.advance(6 * HOUR);
    await phone.screen(true);
    await user.open();
    await phone.advance(MINUTE);
    assert.equal(user.page.connState, 'CONNECTED');
    assert.equal(user.selected, '二号');
    assert.deepEqual(user.backups, ['一号', '三号']);
    assert.match(user.page.homeFeedbackMessage, /^17:01 「一号」用不了，已自动换到备用节点「二号」/);
    assert.match(user.page.failoverLastSwitchText, /17:01 从「一号」换到「二号」/);
    assert.equal(phone.vpnStarts.length, 1);

    user.page.clearHomeFeedback();
    await phone.advance(10 * MINUTE);
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.equal(user.page.homeFeedbackMessage, '', 'told once');

    await user.choose('四号');
    assert.equal(user.selected, '四号');
    assert.deepEqual(user.document(), ['四号', '一号', '三号'], 'the backups are those of the settings');
    phone.kill('ui');
    await user.open();
    await phone.advance(MINUTE);
    assert.equal(user.selected, '四号', 'the change before that is no reason to go back');
    assert.deepEqual(user.backups, ['一号', '三号']);
  });

  test('a change back and forth ends where the core is', async () => {
    const user = await User.connected();
    await phone.lock();
    await phone.advance(HOUR);
    phone.core.goOnWith(user.tag('二号'));
    await phone.advance(HOUR);
    phone.core.goOnWith(user.tag('三号'));
    await phone.unlock();
    assert.equal(user.selected, '三号');
    assert.deepEqual(user.backups, ['二号', '一号'], 'the one selected before takes its place');
    assert.match(user.page.homeFeedbackMessage, /「二号」用不了，已自动换到备用节点「三号」/, 'the last change');
    await phone.lock();
    phone.core.goOnWith(user.tag('一号'));
    await phone.unlock();
    assert.equal(user.selected, '一号');
    assert.deepEqual(user.backups, ['二号', '三号'], 'and everything is as it began');
    assert.deepEqual(user.said, ['NODES|*'], 'the same three nodes all the time');
  });

  test('a change is followed once: what the user selects right after it is not taken back', async () => {
    const user = await User.connected();
    phone.core.goOnWith(user.tag('二号'));
    await phone.lock();
    await phone.unlock();
    assert.equal(user.selected, '二号');
    // As the page does it when a node is tapped; the running VPN is replaced only after that.
    assert.ok(user.page.profileStore.selectProfile(user.ids['三号']));
    await phone.advance(MINUTE);
    assert.equal(user.selected, '三号');
  });

  test('with a single backup the feature stays on', async () => {
    const user = await User.connected({ backups: ['二号'] });
    await phone.lock();
    phone.core.goOnWith(user.tag('二号'));
    await phone.unlock();
    assert.equal(user.selected, '二号');
    assert.deepEqual(user.backups, ['一号']);
    assert.equal(user.page.failoverSettings.enabled, true);
    assert.equal(user.page.failoverCanEnable, true);
    await phone.advance(10 * MINUTE);
    assert.ok(phone.core.mayUse(user.tag('一号')), 'back to the first one when the second fails too');
  });
});

describe('the settings while connected', () => {
  test('a backup the user takes back is never used again, and one that comes back may be', async () => {
    const user = await User.connected();
    user.removeBackup('二号');
    await phone.settle();
    assert.deepEqual(user.said, ['NODES|*', 'NODES|一号,三号']);
    assert.equal(phone.core.mayUse(user.tag('二号')), false);
    assert.equal(phone.core.mayUse(user.tag('三号')), true);
    user.addBackup('二号');
    await phone.settle();
    assert.equal(user.said.at(-1), 'NODES|一号,二号,三号', 'in the order of the document');
    assert.equal(user.page.failoverFeedbackText, '');
    await phone.advance(10 * MINUTE);
    assert.equal(user.said.length, 3, 'said only when it changes');
    assert.equal(phone.vpnStarts.length, 1);
  });

  for (const [what, stop, go] of [
    ['turned off', (u) => u.turn(false), (u) => u.turn(true)],
    ['told to keep the current node', (u) => u.pin(true), (u) => u.pin(false)]
  ]) {
    test(`${what}, the node in use stays whatever happens`, async () => {
      const user = await User.connected();
      stop(user);
      await phone.settle();
      assert.deepEqual(user.said, ['NODES|*', 'NODES|']);
      assert.equal(phone.core.report().backups, 0);
      await phone.lock();
      await phone.advance(HOUR);
      await phone.unlock();
      assert.deepEqual(user.said, ['NODES|*', 'NODES|']);
      go(user);
      await phone.settle();
      assert.equal(user.said.at(-1), 'NODES|一号,二号,三号');
      assert.equal(phone.core.report().backups, 2);
    });
  }

  test('a backup the running connection does not know works while locked from the next one on, and the page says so', async () => {
    const user = await User.connected({ backups: ['二号'] });
    user.addBackup('四号');
    await phone.settle();
    assert.match(user.page.failoverFeedbackText, /下次连接/);
    assert.equal(user.page.failoverFeedbackIsError, false);
    assert.deepEqual(user.said, ['NODES|*'], 'nothing new for the running core');
    await user.disconnect();
    await user.connect();
    assert.deepEqual(user.document(), ['一号', '二号', '四号']);
    user.addBackup('三号');
    user.removeBackup('三号');
    assert.equal(user.page.failoverFeedbackText, '');
  });

  test('what was taken back for one connection may be used in the next one again', async () => {
    const user = await User.connected();
    user.removeBackup('三号');
    await phone.settle();
    assert.equal(user.said.at(-1), 'NODES|一号,二号');
    await user.disconnect();
    user.addBackup('三号');
    const before = user.said.length;
    await user.connect();
    await phone.advance(MINUTE);
    assert.deepEqual(user.document(), ['一号', '二号', '三号']);
    assert.deepEqual(user.said.slice(before), ['NODES|*'], 'nothing of the last connection is said again');
    assert.equal(phone.core.mayUse(user.tag('三号')), true);
  });

  // The user connects, thinks better of a backup, and goes to another application, all before the VPN is up.
  for (const page of ['stays open', 'is hidden', 'is frozen', 'ends']) {
    for (const [what, change, order, early] of [
      ['takes one back', (user) => user.removeBackup('三号'), 'NODES|一号,二号'],
      ['takes one back while the system still starts it', (user) => user.removeBackup('三号'), 'NODES|一号,二号', true],
      ['turns it off', (user) => user.turn(false), 'NODES|'],
      ['keeps the node', (user) => user.pin(true), 'NODES|'],
      ['changes nothing', () => {}, null]
    ]) {
      test(`before the core has started the user ${what}, and the page ${page}`, async () => {
        const user = await User.with();
        phone.freeze('vpn'); // it takes its time
        const changesAndLeaves = async () => {
          change(user);
          if (page !== 'stays open') {
            user.page.lifecycle.hide();
          }
        };
        if (early) {
          phone.starting = changesAndLeaves;
        }
        const connecting = user.page.handleToggleConnection();
        await phone.advance(early ? 0 : 500);
        assert.deepEqual([phone.vpnStarts.length, phone.core.starts.length], [1, 0]);
        if (!early) {
          await changesAndLeaves();
          await phone.settle();
        }
        if (page === 'is frozen') {
          phone.freeze('ui');
        } else if (page === 'ends') {
          phone.kill('ui');
        }
        await phone.thaw('vpn');
        await phone.advance(3000);
        assert.deepEqual(user.document(), ['一号', '二号', '三号'], 'it was written before that');
        assert.deepEqual(user.said, order === null ? ['NODES|*'] : ['NODES|*', order]);
        assert.equal(phone.core.mayUse(user.tag('三号')), order === null);
        if (page === 'is frozen') {
          await phone.thaw('ui');
        }
        if (page !== 'stays open') {
          await user.open();
        }
        if (page !== 'ends') {
          await connecting;
        }
        await phone.advance(MINUTE);
        assert.equal(user.page.connState, 'CONNECTED');
        assert.equal(user.said.length, order === null ? 1 : 2, 'it is said once');
      });
    }
  }

  test('the same while a connection is carried on', async () => {
    const user = await User.connected();
    phone.starting = async () => {
      phone.freeze('vpn');
      user.removeBackup('三号');
      user.page.lifecycle.hide();
    };
    void user.page.controller.handleNotificationAction('reconnect');
    while (phone.vpnStarts.length < 2) {
      await phone.advance(10);
    }
    phone.freeze('ui');
    await phone.thaw('vpn');
    await phone.advance(3000);
    assert.equal(phone.core.starts.length, 2);
    assert.deepEqual(user.said.slice(1), ['NODES|=一号', 'NODES|一号,二号']);
    assert.equal(phone.core.mayUse(user.tag('三号')), false);
  });

  test('what was changed while the VPN process was busy or the page ended still counts', async () => {
    const user = await User.connected();
    phone.freeze('vpn');
    user.removeBackup('三号');
    await phone.settle();
    phone.kill('ui');
    assert.deepEqual(user.said, ['NODES|*']);
    await phone.thaw('vpn');
    assert.equal(user.said.at(-1), 'NODES|一号,二号');
    await user.open();
    await phone.advance(MINUTE);
    assert.equal(user.said.length, 2, 'a new page knows what the core was told');
  });
});

describe('who decides', () => {
  for (const core of CORES) {
    test(`with ${core} it is the core alone while the connection is up`, async () => {
      const user = await User.connected({ core });
      for (let i = 0; i < 6; i++) {
        await user.failedCheck();
      }
      assert.equal(user.selected, '一号', 'six failed checks in the page change nothing');
      assert.equal(phone.core.starts.length, 1);
      assert.equal(user.policy.getStatus(phone.now).stateCode, 'CORE_DECIDES');
      assert.match(user.page.failoverStatusText, /VPN|后台|自动/);
      assert.equal(phone.vpnStarts.length, 1);
    });

    test(`with ${core} the page still goes on with a backup when the connection has ended for good`, async () => {
      const user = await User.connected({ core });
      await user.givesUp();
      await phone.advance(MINUTE);
      assert.equal(user.page.connState, 'CONNECTED', user.page.homeFeedbackMessage);
      assert.equal(user.selected, '二号');
      assert.deepEqual(user.backups, ['一号', '三号'], 'as when the core changes');
      assert.deepEqual(user.document(), ['二号', '一号', '三号']);
      assert.equal(user.said.at(-1), 'NODES|*', 'a start with another node is one of its own');
      assert.equal(phone.vpnStarts.length, 2);
    });
  }

  test('without a backup in the core, the page does it as before', async () => {
    const user = await User.connected({ backups: [], enabled: false });
    user.addBackup('二号');
    user.turn(true);
    assert.match(user.page.failoverFeedbackText, /下次连接/);
    for (let i = 0; i < 3; i++) {
      await user.failedCheck();
    }
    await phone.advance(MINUTE);
    assert.equal(user.page.connState, 'CONNECTED');
    assert.equal(user.selected, '二号');
    assert.deepEqual(user.backups, ['一号'], 'and there still is one');
    assert.deepEqual(user.document(), ['二号', '一号'], 'which the core of the new connection knows');
  });

  test('a change the core has made counts for the page: it does not choose the node that was left right away', async () => {
    const user = await User.connected({ backups: ['二号'] });
    await phone.lock();
    phone.core.goOnWith(user.tag('二号'));
    await phone.unlock();
    await phone.advance(MINUTE);
    await user.givesUp();
    assert.equal(user.selected, '二号');
    assert.equal(user.page.connState, 'FAILED');
    assert.equal(phone.vpnStarts.length, 1, 'the only other one was left a few minutes ago');
    assert.equal(user.page.failoverStatusText, '没有可用的备用节点（都刚失败过或已删除），保持当前选择不变。');
  });

  for (const core of CORES) {
    test(`with ${core}, a VPN that gave up while the phone was locked is taken on from by the page, although the old one has not left`, async () => {
      const user = await User.connected({ core });
      await phone.lock();
      await phone.advance(HOUR);
      await user.givesUp();
      await phone.advance(HOUR);
      assert.equal(phone.vpnStarts.length, 1, 'nothing starts while nobody can see it');
      await phone.unlock();
      await phone.advance(MINUTE);
      assert.equal(user.page.connState, 'CONNECTED', user.page.homeFeedbackMessage);
      assert.equal(user.selected, '二号');
      assert.deepEqual(user.backups, ['一号', '三号']);
      assert.match(user.page.homeFeedbackMessage, /已自动换到备用节点「二号」/);
      assert.equal(phone.vpnStarts.length, 2);
    });
  }
});

describe('the VPN process goes on by itself', () => {
  for (const core of CORES) {
    test(`with ${core}, a core or tunnel started again keeps the node in use and is told nothing new`, async () => {
      const user = await User.connected({ core });
      await phone.lock();
      phone.core.goOnWith(user.tag('二号'));
      assert.equal(await user.faults(6), 'goes on');
      assert.ok(phone.core.starts.length > 2 && phone.tunnels === 2, 'both have happened');
      assert.equal(new Set(phone.core.starts).size, 1, 'always the same document');
      assert.deepEqual(user.said, ['NODES|*']);
      assert.equal(phone.core.report().node, user.tag('二号'));
      await phone.unlock();
      assert.equal(user.selected, '二号');
      assert.equal(phone.vpnStarts.length, 1);
    });

    test(`with ${core}, a VPN process the system has started again goes on with the node in use`, async () => {
      const user = await User.connected({ core });
      phone.core.goOnWith(user.tag('二号'));
      await phone.lock();
      await phone.unlock();
      await phone.advance(MINUTE);
      user.removeBackup('三号');
      await phone.settle();
      await phone.restartVpn();
      await phone.advance(2 * MINUTE);
      assert.equal(user.page.connState, 'CONNECTED', user.page.homeFeedbackMessage);
      assert.equal(phone.vpnStarts.length, 2, 'the page has handed the document over once more');
      assert.equal(phone.core.starts.at(-1), phone.core.starts[0], 'the same one');
      assert.deepEqual(user.said.slice(-2), ['NODES|=二号', 'NODES|一号,二号']);
      assert.equal(phone.core.report().node, user.tag('二号'), 'not the one that had failed');
      assert.equal(user.selected, '二号');
      assert.equal(phone.core.mayUse(user.tag('三号')), false, 'what the user has taken back stays so');
    });

    test(`with ${core}, "reconnect" on the notification keeps the node in use, the button in the app begins anew`, async () => {
      const user = await User.connected({ core });
      phone.core.goOnWith(user.tag('二号'));
      await phone.lock();
      await phone.unlock();
      await phone.advance(MINUTE);
      await user.does(user.page.controller.handleNotificationAction('reconnect'));
      assert.equal(user.page.connState, 'CONNECTED');
      assert.deepEqual(user.said.slice(1), ['NODES|=二号', 'NODES|一号,二号,三号']);
      assert.equal(phone.core.report().node, user.tag('二号'));
      await user.disconnect();
      await user.connect();
      assert.equal(user.said.at(-1), 'NODES|*');
      assert.deepEqual(user.document(), ['二号', '一号', '三号']);
    });
  }
});

describe('nodes that go', () => {
  test('a backup that is deleted is never used again, also not by a VPN process that is started again', async () => {
    const user = await User.connected();
    const gone = user.tag('二号');
    await user.delete('二号');
    assert.equal(user.page.connState, 'CONNECTED');
    assert.equal(user.said.at(-1), `NODES|一号,三号`);
    assert.equal(phone.core.mayUse(gone), false);
    await phone.restartVpn();
    await phone.advance(2 * MINUTE);
    assert.equal(user.page.connState, 'CONNECTED', user.page.homeFeedbackMessage);
    assert.deepEqual(user.document(), ['一号', '三号']);
  });

  for (const [name, what] of [['二号', 'in use'], ['一号', 'the VPN was started with']]) {
    test(`the node ${what} is deleted only after the VPN has stopped`, async () => {
      const user = await User.connected();
      phone.core.goOnWith(user.tag('二号'));
      await phone.lock();
      await phone.unlock();
      await phone.advance(MINUTE);
      await user.delete(name);
      assert.equal(user.page.connState, 'DISCONNECTED');
      assert.equal(phone.core.running, false);
      assert.equal(phone.tunnel, null);
      await phone.advance(HOUR);
      assert.equal(phone.vpnStarts.length, 1);
    });
  }
});

describe('what cannot be done', () => {
  test('a backup whose password the system no longer hands out is left out, and the others stay', async () => {
    const user = await User.with({ before: (u) => assert.ok(phone.secrets.delete(`lf_prof_${u.ids['二号']}`)) });
    await user.connect();
    assert.deepEqual(user.document(), ['一号', '三号']);
  });

  test('a document with backups that mini-box refuses is written again without them', async () => {
    const user = await User.with({ core: 'mini-box' });
    phone.core.refuses = (document) => Core.nodesOf(document).length > 0;
    await user.connect();
    assert.deepEqual(user.document(), []);
    assert.deepEqual(user.said, []);
    assert.equal(phone.shared('probe_request.json').failoverNode, undefined);
    for (let i = 0; i < 3; i++) {
      await user.failedCheck();
    }
    assert.equal(user.selected, '二号', 'then the page is the one that decides');
  });

  for (const [what, refused, selected, backups, said] of [
    ['nothing', () => true, '一号', ['二号', '三号'], ['NODES|*']],
    ['the list of backups', (key) => key === 'linkflow_node_failover_v1.json', '二号', ['二号', '三号'], ['NODES|*', 'NODES|二号,三号']]
  ]) {
    test(`when ${what === 'nothing' ? 'nothing can be saved' : `${what} cannot be saved`}, the page says so, and the VPN stays as it is`, async () => {
      const user = await User.connected();
      const storage = user.page.nodeFailoverStore.storage;
      const write = storage.writeTextAtomic.bind(storage);
      storage.writeTextAtomic = (key, text) => !refused(key) && write(key, text);
      phone.core.goOnWith(user.tag('二号'));
      await phone.lock();
      await phone.unlock();
      await phone.advance(MINUTE);
      assert.equal(user.selected, selected);
      assert.deepEqual(user.backups, backups);
      assert.match(user.page.homeFeedbackMessage, /已自动换到备用节点「二号」.*保存失败/);
      assert.equal(user.page.connState, 'CONNECTED');
      assert.equal(user.page.activeProfileName, '二号', 'the node in use is named, whatever is saved');
      assert.equal(phone.vpnStarts.length, 1);
      assert.deepEqual(user.said, said, 'the core may use what the settings really name');
    });
  }
});

test('neither the report a user can save nor the event log names a node', async () => {
  const user = await User.connected();
  phone.core.goOnWith(user.tag('二号'));
  await phone.lock();
  await phone.unlock();
  await phone.advance(MINUTE);
  user.removeBackup('三号');
  await phone.settle();
  const bridge = user.page.probeService.getBridge();
  const built = app.code.ui.DiagnosticsReportExport.buildFromSanitizedJson(user.page.controller.exportAnonymousDiagnosticsReport().previewJson, phone.now);
  assert.equal(built.ok, true, built.errorCode);
  assert.deepEqual(JSON.parse(built.fullJson).coreRuntime.nodeFailover,
    { inUse: 1, backups: 2, changes: 1, trials: 1, alarms: 0, nobody: 0, lastReason: 'connection', lastAtMs: phone.now - 2 * MINUTE });
  const log = JSON.stringify(bridge.loadEvents());
  assert.match(log, /RuntimePrefs applied/);
  for (const word of ['proxy_node_', '192.0.2.', 'node0.', 'node1.', 'synthetic-password', ...NAMES]) {
    assert.ok(!built.fullJson.includes(word), `the report has ${word}`);
    assert.ok(!log.includes(word), `the log has ${word}`);
  }
});

describe('in each language', () => {
  for (const [tag, message, reason] of [
    ['zh-Hans', /^15:00 「一号」用不了，已自动换到备用节点「二号」，VPN 没有断开。/, /能连上原节点，但应用的请求连续多次没有回应/],
    ['zh-Hant', /^15:00 「一号」無法使用，已自動換到備用節點「二号」，VPN 沒有中斷。/, /能連上原節點，但應用程式的請求連續多次沒有回應/],
    ['en', /^15:00 "一号" stopped working, so LinkFlow switched to backup node "二号"\. The VPN stayed connected\./, /could be reached, but several requests from your apps in a row got no answer/]
  ]) {
    test(tag, async () => {
      const user = await User.connected();
      user.page.settingsSnap = { ...user.page.settingsSnap, languagePreference: tag };
      phone.core.goOnWith(user.tag('二号'), 'answer');
      await phone.lock();
      await phone.unlock();
      assert.match(user.page.homeFeedbackMessage, message);
      assert.match(user.page.failoverLastSwitchText, reason);
      assert.doesNotMatch(user.page.homeFeedbackMessage + user.page.failoverLastSwitchText, /[{}]/);
    });
  }
});

describe('nothing old, foreign or ended counts', () => {
  // What the VPN process says, as the page reads it.
  const say = (change) => {
    const bridge = phone.page.probeService.getBridge();
    const snapshot = structuredClone(bridge.loadExtensionSnapshot());
    change(snapshot);
    phone.page.controller.followNodeReport(snapshot);
  };

  test('a report of another connection, of another first node or with a stranger in it changes nothing', async () => {
    const user = await User.connected();
    const nodes = ['一号', '二号', '三号'].map((n) => user.tag(n));
    const moved = { node: nodes[1], from: nodes[0], reason: 'connection', atMs: phone.now, changes: 1, trials: 1, alarms: 1, nobody: 0, backups: 2, nodes };
    const refresh = async () => { user.page.syncRuntimeAndRefreshUi(); await phone.settle(); };
    for (const [what, change] of [
      ['an older connection', (s) => { s.generation -= 1; s.coreMetrics.nodeFailover = moved; }],
      ['a later connection', (s) => { s.generation += 1; s.coreMetrics.nodeFailover = moved; }],
      ['one that began with another node', (s) => { s.coreMetrics.nodeFailover = { ...moved, nodes: [nodes[1], nodes[0], nodes[2]] }; }],
      ['a node that is not in the list', (s) => { s.coreMetrics.nodeFailover = { ...moved, node: user.tag('四号') }; }],
      ['something that is no node', (s) => { s.coreMetrics.nodeFailover = { ...moved, node: '<b>', nodes: ['<b>', ...nodes] }; }],
      ['nothing', (s) => { delete s.coreMetrics; }]
    ]) {
      const before = structuredClone(user.page.controller.getNodeFailoverReport());
      say(change);
      assert.deepEqual(user.page.controller.getNodeFailoverReport(), before, what);
      assert.equal(user.page.controller.getActiveSessionProfileId(), user.ids['一号'], what);
      await refresh();
      assert.equal(user.selected, '一号', what);
      assert.equal(user.page.homeFeedbackMessage, '', what);
    }
    assert.deepEqual(user.backups, ['二号', '三号']);
  });

  // A check compares what has passed before and after. The first way is the usual one: LinkFlow is not in the VPN itself, so
  // the user opens something in an application that is. The second is for those who have LinkFlow in it as well.
  for (const itself of [false, true]) {
    for (const changes of [false, true]) {
      test(`a check ${itself ? 'by LinkFlow' : 'with another application'} during which the core ${changes ? 'changed its node says nothing about the new one' : 'stayed with its node counts'}`, async () => {
        const user = await User.connected();
        const passes = () => {
          phone.bytes += 50_000;
          if (changes) {
            phone.core.goOnWith(user.tag('二号'));
          }
          return { responseCode: 204 };
        };
        if (itself) {
          user.page.controller.lastTunConfig.splitBundleNames.push(SELF);
          phone.answer = passes;
          await user.does(user.page.handleVerifyReachability());
          assert.equal(phone.requests.length, 1);
        } else {
          await user.does(user.page.handleVerifyReachability());
          assert.match(user.page.homeFeedbackMessage, /查看检查结果/);
          passes();
          await phone.lock(); // the browser is in front, and then LinkFlow again
          await phone.unlock();
          await user.does(user.page.handleCompleteExternalVerify());
          assert.equal(phone.requests.length, 0);
        }
        const found = user.page.controller.getLastEndToEndEvidence();
        assert.equal(user.selected, changes ? '二号' : '一号');
        assert.equal(found.status, changes ? 'VERIFY_INVALIDATED' : 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED', found.detail);
        if (changes) {
          return;
        }
        assert.equal(found.boundProfileId, user.ids['一号']);
        phone.core.goOnWith(user.tag('二号')); // what has been found out belongs to the node it was found out about
        await phone.lock();
        await phone.unlock();
        const now = user.page.controller.getLastEndToEndEvidence();
        assert.deepEqual([user.selected, now.status, now.boundProfileId], ['二号', 'UNTESTED', undefined]);
        assert.match(now.detail, /通道待验证/);
      });
    }
  }

  test('after the user has disconnected, a late change is neither followed nor a reason to connect', async () => {
    const user = await User.connected();
    phone.core.goOnWith(user.tag('二号'));
    const late = structuredClone(user.page.probeService.getBridge().loadExtensionSnapshot());
    late.coreMetrics.nodeFailover = phone.core.report();
    await user.disconnect();
    const selected = user.selected;
    phone.page.controller.followNodeReport(late);
    user.page.syncRuntimeAndRefreshUi();
    await phone.advance(HOUR);
    assert.equal(user.selected, selected);
    assert.equal(user.page.connState, 'DISCONNECTED');
    assert.equal(phone.vpnStarts.length, 1);
    assert.equal(user.page.controller.getNodeFailoverReport(), null);
  });

  test('consent that is withdrawn ends it all, whatever the backups are', async () => {
    const user = await User.connected();
    await phone.lock();
    app.code.vpn.PrivacyConsent.setAccepted(phone.context, false);
    phone.vpn?.stopOnRevocation();
    await phone.advance(HOUR);
    assert.equal(phone.core.running, false);
    assert.equal(phone.tunnel, null);
    assert.equal(phone.vpnStarts.length, 1);
    app.code.ui.PrivacyConsent.setAccepted(phone.context, true);
  });

  test('a VPN of the system\'s own ending is not started again', async () => {
    const user = await User.connected();
    await phone.lock();
    phone.core.goOnWith(user.tag('二号'));
    phone.kill('vpn');
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(MINUTE);
    assert.notEqual(user.page.connState, 'CONNECTED');
    assert.equal(phone.vpnStarts.length, 1);
    assert.equal(phone.core.starts.length, 1);
  });
});

describe('connections without backups', () => {
  for (const [what, options] of [
    ['the feature is off', { enabled: false }],
    ['there is none', { backups: [] }],
    ['the user keeps the node', { pinned: true }]
  ]) {
    for (const core of CORES) {
      test(`${what}: with ${core} everything is as it was`, async () => {
        const user = await User.connected({ core, ...options });
        assert.deepEqual(user.document(), []);
        assert.deepEqual(user.said, []);
        assert.equal(phone.shared('probe_request.json').failoverNode, undefined);
        assert.equal(user.page.controller.getNodeFailoverReport(), null);
        const own = documentHere();
        assert.equal(own, await documentOfSomeoneElse(core), 'byte for byte the document of someone who never opened the setting');
      });
    }
  }
});

// The first document of this phone, wherever its files are.
const documentHere = () => phone.core.starts[0].replaceAll(phone.dir, '');

async function documentOfSomeoneElse(core) {
  const first = phone;
  first.discard();
  await User.connected({ core, backups: [], enabled: false });
  assert.notEqual(phone, first);
  return documentHere();
}

// The parts by themselves.
describe('the parts', () => {
  const node = (id, extra = {}) => ({
    profileId: id, label: id, protocol: 'trojan', server: `${id}.example`, serverPort: 443, credential: 'synthetic-password',
    tlsEnabled: true, serverName: 'node.example', cipherMethod: '', alterId: 0, ...extra
  });
  const entry = (id, extra) => ({
    profileId: id, profile: node(id, extra), outboundTag: app.code.ui.SmartRoutingRules.buildOutboundTagForProfile(id),
    dnsServerTag: app.code.ui.SmartRoutingRules.buildDnsTagForProfile(id)
  });
  const tagOf = (id) => entry(id).outboundTag;
  const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '8.8.8.8', remoteDnsType: 'tls', bypassPrivateCidrs: true };
  const assigned = (service, id) => ({ serviceId: service, profileId: id, profileName: id, outboundTag: tagOf(id), dnsServerTag: entry(id).dnsServerTag });
  const selection = (assignments = []) => ({
    routingPolicy: 'overseas_proxy', enabledServiceIds: ['google_youtube', 'openai_chatgpt_web'], userDirectDomains: [], userProxyDomains: [],
    userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '', serviceOutboundAssignments: assignments
  });

  // What each of the two compilers makes of a node with backups.
  const compile = {
    'sing-box': ({ primary = node('p1'), backups = [], assignments = [], extra = [], dns = DNS, groups }) => {
      const { ProfileConfigManager: P, SmartRoutingRules: R } = app.code.ui;
      const built = P.buildSingBoxConfig(primary, { ...dns }, tun(), selection(assignments), R.createBuiltinServiceGroups(), '', '', extra, groups, backups);
      assert.equal(built.valid, true, JSON.stringify(built.validation));
      return { carried: built.backups, document: built.configJson };
    },
    'mini-box': ({ primary = node('p1'), backups = [], assignments = [], extra = [], dns = DNS, groups }) => {
      const { ProfileConfigManager: P, SmartRoutingRules: R } = app.code.ui;
      const plan = P.planMiniBoxRun({
        profile: primary, dns, tun: tun(), selection: selection(assignments), serviceGroups: R.createBuiltinServiceGroups(), cnDomainsPath: '', cnIpPath: '',
        hasExtraNodes: extra.length > 0, extraNodes: extra, usesClashGroups: groups !== undefined, backups
      });
      return { carried: plan.backups, document: plan.configJson, refusals: plan.refusals };
    }
  };
  const tun = () => ({ tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: app.code.ui.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] });
  const ids = (carried) => (carried ?? []).map((b) => b.profileId);

  test('backups are taken once each, in order, without the node itself, and eight at most', () => {
    const { ProfileConfigManager: P } = app.code.ui;
    const list = ['p1', 'p3', 'p2', 'p3', '', ...Array.from({ length: 9 }, (_v, i) => `q${i}`)].map((id) => entry(id));
    assert.deepEqual(ids(P.sessionBackups('p1', list)), ['p3', 'p2', 'q0', 'q1', 'q2', 'q3', 'q4', 'q5']);
    assert.deepEqual(P.sessionBackups('p1', undefined), []);
  });

  for (const core of CORES) {
    test(`${core}: a document without backups is the same whether they are named or not`, () => {
      assert.equal(compile[core]({ backups: [] }).document, compile[core]({ backups: undefined }).document);
      assert.equal(compile[core]({ backups: [entry('p1')] }).document, compile[core]({}).document, 'the node is no backup of itself');
    });

    test(`${core}: a backup it cannot use is left out and never refuses the connection`, () => {
      const usable = compile[core]({ backups: [entry('p2', { server: '' }), entry('p3')] });
      assert.deepEqual(ids(usable.carried), ['p3']);
      assert.deepEqual(Core.nodesOf(usable.document), [tagOf('p1'), tagOf('p3')]);
      const none = compile[core]({ backups: [entry('p2', { server: '' })] });
      assert.deepEqual(ids(none.carried), []);
      assert.equal(none.document, compile[core]({}).document);
    });

    test(`${core}: a service with a node of its own keeps to it, also when that is the selected one or a backup`, () => {
      const extra = [entry('p2')];
      const made = compile[core]({ backups: [entry('p2'), entry('p3')], extra, assignments: [assigned('google_youtube', 'p1'), assigned('openai_chatgpt_web', 'p2')] });
      assert.deepEqual(ids(made.carried), ['p2', 'p3']);
      const d = JSON.parse(made.document);
      if (core === 'sing-box') {
        const names = d.outbounds.map((o) => o.tag);
        assert.equal(new Set(names).size, names.length, 'each node once');
        assert.deepEqual(names.filter((n) => n.startsWith('proxy')).sort(), ['proxy', tagOf('p1'), tagOf('p2'), tagOf('p3')].sort());
        const exits = new Set(d.route.rules.map((r) => r.outbound).filter((o) => o !== undefined && o !== 'direct'));
        assert.ok(exits.has(tagOf('p1')) && exits.has(tagOf('p2')), [...exits].join());
      } else {
        assert.deepEqual([d.tag, ...d.backups.map((b) => b.tag)], [tagOf('p1'), tagOf('p2'), tagOf('p3')]);
        const exits = new Set(d.routing.rules.map((r) => r.outbound).filter(Boolean));
        assert.deepEqual([...exits].map((x) => d.outbounds.find((o) => o.tag === x).server).sort(), ['p1.example', 'p2.example']);
      }
    });
  }

  test('no backups with a Clash group, which has a way of its own, nor with a resolver nothing can be learnt from', () => {
    const groups = {
      rootGroupId: 'g', rootGroupName: 'Synthetic', rootGroupType: 'select',
      leafOutbounds: ['p4', 'p5'].map((id) => ({ profileId: id, outboundTag: `leaf_${id}`, profile: node(id) })),
      groupOutbounds: [{ tag: 'proxy', type: 'selector', outbounds: ['leaf_p4', 'leaf_p5'], defaultTag: 'leaf_p4' }]
    };
    for (const options of [{ groups }, { dns: { ...DNS, remoteDnsType: 'udp' } }]) {
      const made = compile['sing-box']({ ...options, backups: [entry('p2')] });
      assert.deepEqual(ids(made.carried), []);
      assert.equal(made.document, compile['sing-box'](options).document);
    }
    assert.ok(compile['mini-box']({ groups, backups: [entry('p2')] }).refusals.length > 0, 'as without backups');
  });

  test('a report is taken only when it makes sense', () => {
    const { TelemetryMetrics: T } = app.code.ui;
    const good = { node: 'b', from: 'a', reason: 'answer', atMs: 5, changes: 1, trials: 2, alarms: 3, nobody: 4, backups: 1, nodes: ['a', 'b'] };
    assert.deepEqual(T.normalizeNodeFailover(good), good);
    for (const bad of [null, undefined, 'x', 5, [], {}, { ...good, nodes: 'a,b' }, { ...good, nodes: ['b'] }, { ...good, nodes: ['a', 'b', 'b'] },
      { ...good, node: 'c' }, { ...good, nodes: ['a', 'b', '192.0.2.1:443'] }, { ...good, nodes: ['a', 'b', 'x'.repeat(65)] }, { ...good, nodes: ['a', 'b', 7] },
      { ...good, changes: -1 }, { ...good, trials: 1.5 }, { ...good, alarms: '3' }, { ...good, nobody: Number.NaN }, { ...good, backups: undefined }]) {
      assert.equal(T.normalizeNodeFailover(bad), undefined, JSON.stringify(bad));
    }
    const still = { node: 'a', changes: 0, trials: 0, alarms: 0, nobody: 0, backups: 1, nodes: ['a', 'b'] };
    for (const half of [{ from: 'z' }, { atMs: 5 }, { from: 'b', atMs: 0 }, { from: 'b', atMs: '5' }, { reason: 'answer' }]) {
      assert.deepEqual(T.normalizeNodeFailover({ ...still, ...half }), still, `half a change is none: ${JSON.stringify(half)}`);
    }
    assert.equal(T.normalizeNodeFailover({ ...good, reason: '<script>' }).reason, 'connection', 'one of the two words, nothing else');
  });

  test('the node that was left takes the place of the backup in use', () => {
    const { NodeFailoverPolicy: P } = app.code.ui;
    assert.deepEqual(P.exchanged(['b', 'c'], 'a', 'b'), ['a', 'c']);
    assert.deepEqual(P.exchanged(['b', 'c'], 'a', 'c'), ['b', 'a']);
    assert.deepEqual(P.exchanged(['a', 'b'], 'a', 'b'), ['a', 'b'], 'already there');
    assert.deepEqual(P.exchanged(['b', 'c'], 'a', 'x'), ['b', 'c'], 'not a backup');
    assert.deepEqual(P.exchanged(['b', 'c'], '', 'b'), ['b', 'c']);
  });

  test('a change of the core counts once, from when it was made', () => {
    const { NodeFailoverPolicy: P } = app.code.ui;
    const policy = new P(() => true);
    policy.updateSettings({ enabled: true, candidateProfileIds: ['b', 'c'], pinned: false });
    const made = Date.parse('2026-12-23T15:00:00+08:00');
    const seen = made + 2 * MINUTE;
    policy.recordCoreSwitch('a', 'b', 'SWITCH_NO_CONNECTION', made, seen);
    const first = policy.getStatus(seen);
    assert.equal(first.lastSwitch.atMs, made);
    assert.equal(first.nextEligibleAtMs, made + 3 * MINUTE);
    policy.recordCoreSwitch('a', 'b', 'SWITCH_NO_CONNECTION', made, seen + 1000);
    assert.deepEqual(policy.getStatus(seen), first, 'the same change read again');
    policy.recordCoreSwitch('b', 'c', 'SWITCH_NO_ANSWER', seen + HOUR, seen);
    assert.equal(policy.getStatus(seen).lastSwitch.atMs, seen, 'never from the future');
  });
});
