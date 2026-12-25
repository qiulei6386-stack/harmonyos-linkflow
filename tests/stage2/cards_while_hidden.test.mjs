// The card in the notifications and the one on the home screen are renewed by LinkFlow's page alone. The system freezes it soon
// after it has left the screen, and the VPN goes on, or ends, without it. A card that nobody renews must not say how things are
// now: overnight it said 已连接 · 真实连接可用 for a VPN that had ended at midnight. These tests run the whole app
// (whole_app.mjs). LINKFLOW_ROOT runs them against another tree.
import { test, describe, before, after, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadApp, Phone, HOUR, MINUTE } from './whole_app.mjs';

process.env.TZ = 'Asia/Shanghai';
const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const EVENING = Date.parse('2026-12-23T22:00:00+08:00');

let app;
let phone = null;

before(async () => { app = await loadApp(ROOT); });
after(() => app.unload());
afterEach(() => {
  phone?.discard();
  phone = null;
});

/** Connected for a minute, with the page in front. Its home-screen cards are written down. */
async function connected() {
  phone = new Phone({ start: EVENING });
  const page = await phone.open();
  const store = page.profileStore;
  const text = 'trojan://synthetic-password@192.0.2.1:443?sni=node.example#node';
  assert.ok(store.commitCandidates(store.previewImport(text, 'offline_body').candidates, 'offline_body').ok);
  page.refreshProfilesView();
  assert.ok(store.selectProfile(page.allSavedNodes[0].profileId));
  page.refreshProfilesView();
  phone.widgets = [];
  page.quickSurfaceService.syncDesktopWidgetFormsAsync = async (_dir, card, force) => { phone.widgets.push({ ...card, force }); return 1; };
  await page.handleToggleConnection();
  await phone.advance(MINUTE);
  assert.equal(page.connState, 'CONNECTED', page.homeFeedbackMessage);
  return page;
}

const said = (notice) => [notice.content.normal.title, notice.content.normal.text, notice.content.normal.additionalText].filter(Boolean).join(' | ');
const card = () => said(phone.notices.at(-1));
const DURATION = /\d\d:\d\d:\d\d/;
const SPEED = /[KM]?B\/s/;

describe('the card in the notifications', () => {
  test('in front of the user it shows the state, the time and the speed', async () => {
    await connected();
    assert.match(card(), /LinkFlow 已连接/);
    assert.match(card(), DURATION);
    assert.match(card(), SPEED);
  });

  for (const how of ['locked', 'behind another app']) {
    test(`${how}, it says of when it is, and stays true when the VPN ends`, async () => {
      await connected();
      const before = phone.notices.length;
      if (how === 'locked') {
        await phone.lock();
      } else {
        await phone.hide();
        await phone.advance(2000);
        phone.freeze('ui');
      }
      assert.ok(phone.notices.length > before, 'nothing was published when the page left');
      const left = card();
      assert.equal(left, 'LinkFlow 上次状态：已连接 | 22:01 更新，点按查看现在');
      await phone.advance(2 * HOUR);
      phone.kill('vpn');
      await phone.advance(7 * HOUR);
      assert.equal(card(), left);
    });
  }

  test('when the user is back, it is as before', async () => {
    await connected();
    await phone.lock();
    await phone.advance(HOUR);
    await phone.unlock();
    await phone.advance(5000);
    assert.match(card(), /LinkFlow 已连接/);
    assert.match(card(), DURATION);
  });

  test('a page that is not frozen does not write one card after another', async () => {
    const page = await connected();
    await phone.hide();
    const before = phone.notices.length;
    for (let n = 0; n < 60; n++) {
      await phone.advance(10_000);
      phone.bytes += 5000;
      page.syncBackgroundQuickSurfaceFromController(false, false);
      await phone.settle();
    }
    const shown = phone.notices.length - before;
    assert.ok(shown > 0 && shown <= 11, `${shown} cards in ten minutes with the screen on`);
    await phone.screen(false);
    page.controller.onPowerSampled({ ...page.lastPowerSnap, isScreenActive: false }, false);
    const dark = phone.notices.length;
    for (let n = 0; n < 60; n++) {
      await phone.advance(10_000);
      phone.bytes += 5000;
      page.syncBackgroundQuickSurfaceFromController(false, false);
      await phone.settle();
    }
    assert.equal(phone.notices.length - dark, 0, 'cards that nobody can see');
  });

  test('another state shows at once, also with the screen off', async () => {
    const page = await connected();
    await phone.screen(false);
    await phone.hide();
    page.controller.onPowerSampled({ ...page.lastPowerSnap, isScreenActive: false }, false);
    const { controller } = page;
    controller.stateMachine.getSnapshot = ((real) => () => ({ ...real(), state: 'RETRYING' }))(controller.stateMachine.getSnapshot.bind(controller.stateMachine));
    await controller.pushNotificationUpdate();
    assert.equal(card(), 'LinkFlow 上次状态：重试中 | 22:01 更新，点按查看现在');
  });

  test('a new figure makes no sound', async () => {
    await connected();
    await phone.advance(MINUTE);
    assert.ok(phone.notices.length > 2);
    assert.ok(phone.notices.every((n) => n.isAlertOnce === true));
  });

  test('every state in every language: what can change without the page has a time', () => {
    const { NotificationCardFormatter, ConnectionState } = app.code.ui;
    const names = {
      'zh-Hans': { CONNECTED: '已连接', CONNECTING: '连接中', DISCONNECTING: '断开中', RETRYING: '重试中' },
      'zh-Hant': { CONNECTED: '已連線', CONNECTING: '連線中', DISCONNECTING: '中斷中', RETRYING: '重試中' },
      en: { CONNECTED: 'Connected', CONNECTING: 'Connecting', DISCONNECTING: 'Disconnecting', RETRYING: 'Recovering' }
    };
    for (const [locale, states] of Object.entries(names)) {
      for (const state of Object.values(ConnectionState).filter((s) => s !== 'DISCONNECTED')) {
        const input = { state, connectedDurationMs: 65_000, rxBytes: 5000, txBytes: 5000, rxRateBps: 900, txRateBps: 900, healthHint: 'x · y', locale };
        const visible = NotificationCardFormatter.format(input);
        const hidden = NotificationCardFormatter.format({ ...input, seenAtMs: EVENING + 5 * MINUTE });
        const { title, text, additionalText, ...buttons } = hidden;
        for (const [name, value] of Object.entries(buttons)) {
          assert.equal(value, visible[name], `${locale} ${state} ${name}`);
        }
        if (states[state] === undefined) {
          assert.deepEqual(hidden, visible, `${locale} ${state} lasts until the page runs again`);
          continue;
        }
        assert.ok(title.endsWith(states[state]) && title.length > `LinkFlow ${states[state]}`.length, title);
        assert.match(text, /22:05/);
        assert.equal(additionalText, '');
        assert.doesNotMatch(text, DURATION);
      }
    }
  });
});

describe('the card on the home screen', () => {
  test('when the page leaves, it shows the time instead of a duration', async () => {
    const page = await connected();
    assert.match(phone.widgets.at(-1).durationText, DURATION);
    const before = phone.widgets.length;
    await phone.hide();
    const left = phone.widgets.slice(before);
    assert.ok(left.some((w) => w.force), 'a change of the time alone renews no card');
    for (const w of left) {
      assert.equal(w.statusText, '已连接');
      assert.equal(w.durationText, '22:01 更新');
    }
    assert.equal(page.uiVisible, false);
  });

  test('when the user asks for a new one there, it has the time of the last record', async () => {
    const page = await connected();
    const { WidgetAndLiveViewAdapter } = app.code.ui;
    const bridge = page.probeService.getBridge();
    const [record, vpn] = [bridge.loadReconciledSnapshot('UNAVAILABLE'), bridge.loadExtensionSnapshot()];
    vpn.updatedAtMs = EVENING;
    for (const [locale, text] of [['zh-Hans', '22:00 更新'], ['zh-Hant', '22:00 更新'], ['en', 'Updated 22:00']]) {
      const shown = WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(record, vpn, locale, true, EVENING + 70_000, true, true);
      assert.equal(shown.isConnected, true);
      assert.equal(shown.durationText, text);
    }
    const old = WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(record, vpn, 'zh-Hans', true, EVENING + 2 * MINUTE, true, true);
    assert.equal(old.isConnected, false);
    assert.equal(old.durationText, '--:--:--');
  });
});
