// A start counts from the moment it is written down. Before that LinkFlow updates its notification, which can take the system
// a while, and without a network it waits for one. What the last VPN left behind says nothing about the new start: it may not
// take back what the user has tapped, and it may not hide why a start came to nothing. These tests run the whole app
// (whole_app.mjs). LINKFLOW_ROOT runs them against another tree.
import { test, describe, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Phone, HOUR, MINUTE } from './whole_app.mjs';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');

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

/** What the last VPN leaves behind, by the way it came to its end. */
const LAST = {
  'after the VPN was lost': async () => { phone.kill('vpn'); await phone.advance(MINUTE); },
  'after a disconnect': async () => { await phone.page.handleToggleConnection(); await phone.advance(MINUTE); }
};

/** One node, one connection of a minute, and that is over. */
async function used(end) {
  phone = new Phone();
  const page = await phone.open();
  const store = page.profileStore;
  assert.ok(store.commitCandidates(store.previewImport('trojan://synthetic-password@192.0.2.1:443?sni=node.example#node',
    'offline_body').candidates, 'offline_body').ok);
  page.refreshProfilesView();
  assert.ok(store.selectProfile(page.allSavedNodes[0].profileId));
  page.refreshProfilesView();
  await page.handleToggleConnection();
  await phone.advance(MINUTE);
  assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
  await end();
  assert.equal(page.connState, 'DISCONNECTED');
  assert.equal(starts(), 1);
  return page;
}

const starts = () => phone.vpnStarts.length;
const text = () => phone.page.homeFeedbackMessage;

/** Whatever makes the page look at the records again. */
async function lookAgain() {
  phone.page.onSystemEventsReceived();
  await phone.advance(1000);
  await phone.hide();
  await phone.advance(1000);
  await phone.open();
  await phone.advance(1000);
}

for (const [what, end] of Object.entries(LAST)) {
  describe(what, () => {
    test('the system takes its time with the notification: the tap counts', async () => {
      const page = await used(end);
      const { notificationManager } = phone.kits.ui;
      const publish = notificationManager.publish;
      const waiting = [];
      notificationManager.publish = async (n) => { await new Promise((go) => { waiting.push(go); }); await publish(n); };
      const tapped = page.handleToggleConnection();
      await phone.advance(1000);
      assert.ok(waiting.length > 0, 'the start waits for it');
      assert.equal(starts(), 1);
      await lookAgain();
      assert.equal(page.connState, 'CONNECTING');
      assert.equal(text(), '');
      notificationManager.publish = publish;
      waiting.forEach((go) => go());
      await phone.advance(3000);
      await tapped;
      assert.deepEqual([page.connState, starts(), text()], ['CONNECTED', 2, '']);
    });

    test('the system is slow to say that it has started the VPN: the user sees that it runs', async () => {
      const page = await used(end);
      const { vpnExtension } = phone.kits.ui;
      const start = vpnExtension.startVpnExtensionAbility;
      let go = null;
      vpnExtension.startVpnExtensionAbility = async (want) => { await start(want); await new Promise((said) => { go = said; }); };
      const tapped = page.handleToggleConnection();
      await phone.advance(3000);
      assert.notEqual(go, null);
      assert.equal(page.connState, 'CONNECTED');
      go();
      await tapped;
      assert.deepEqual([page.connState, starts(), text()], ['CONNECTED', 2, '']);
    });

    test('no network: the tap waits for one, and connects once', async () => {
      const page = await used(end);
      await phone.network(false);
      await page.handleToggleConnection();
      await phone.advance(1000);
      assert.equal(page.connState, 'RETRYING');
      await lookAgain();
      assert.deepEqual([page.connState, text()], ['RETRYING', '']);
      await phone.lock();
      await phone.advance(HOUR);
      await phone.unlock();
      await phone.advance(MINUTE);
      assert.deepEqual([page.connState, starts(), text()], ['RETRYING', 1, '']);
      await phone.network(true);
      await phone.advance(10_000);
      assert.deepEqual([page.connState, starts(), text()], ['CONNECTED', 2, '']);
      await phone.advance(10 * MINUTE);
      assert.equal(starts(), 2);
    });

    test('no network, and the user thinks better of it: a network does not bring it back', async () => {
      const page = await used(end);
      await phone.network(false);
      await page.handleToggleConnection();
      await phone.advance(1000);
      assert.equal(page.connState, 'RETRYING');
      await page.handleToggleConnection();
      await phone.advance(MINUTE);
      assert.equal(page.connState, 'DISCONNECTED');
      await phone.network(true);
      await phone.advance(10 * MINUTE);
      assert.deepEqual([page.connState, starts()], ['DISCONNECTED', 1]);
    });

    test('no network, and the user has switched automatic reconnection off: they read that, and it stays there to read', async () => {
      const page = await used(end);
      page.settingsSnap = { ...page.settingsSnap, autoReconnectOnNetworkSwitch: false };
      await phone.network(false);
      await page.handleToggleConnection();
      const offline = /当前无可用网络，且已关闭自动重连/;
      assert.match(text(), offline);
      await lookAgain();
      assert.equal(page.connState, 'FAILED');
      assert.match(text(), offline);
      await phone.network(true);
      await phone.advance(MINUTE);
      assert.equal(starts(), 1, 'and it is up to them');
      await page.handleToggleConnection();
      await phone.advance(3000);
      assert.deepEqual([page.connState, starts(), text()], ['CONNECTED', 2, '']);
    });

    for (const [record, refused, says] of [['saveSingBoxConfig', null, /无法写入/], ['saveUiControlState', false, /无法保存连接状态/]]) {
      test(`the start cannot be written down (${record}): the user reads that, and can tap again`, async () => {
        const page = await used(end);
        const { ProbeBridge } = app.code.ui;
        const save = ProbeBridge.prototype[record];
        ProbeBridge.prototype[record] = () => refused;
        try {
          await page.handleToggleConnection();
          await lookAgain();
        } finally {
          ProbeBridge.prototype[record] = save;
        }
        assert.equal(page.connState, 'FAILED');
        assert.match(text(), says);
        await page.handleToggleConnection();
        await phone.advance(3000);
        assert.deepEqual([page.connState, starts(), text()], ['CONNECTED', 2, '']);
      });
    }
  });
}

test('the user says no in the dialog of the system: that ends it, network or not', async () => {
  const page = await used(LAST['after the VPN was lost']);
  await phone.network(false);
  await page.handleToggleConnection();
  await phone.advance(1000);
  assert.equal(page.connState, 'RETRYING');
  const { vpnExtension } = phone.kits.ui;
  let asked = 0;
  vpnExtension.startVpnExtensionAbility = async () => { asked += 1; phone.authorize(false); };
  await phone.network(true);
  await phone.advance(10_000);
  assert.deepEqual([page.connState, asked], ['ACTION_REQUIRED', 1]);
  await phone.network(false);
  await phone.network(true);
  await phone.advance(10 * MINUTE);
  assert.deepEqual([page.connState, asked], ['ACTION_REQUIRED', 1]);
});
