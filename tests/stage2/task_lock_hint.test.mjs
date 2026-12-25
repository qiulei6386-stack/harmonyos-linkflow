// The card of an app in the recent tasks can be locked, so that "clear all" leaves the app alone. Only the user can do that:
// an ordinary app may neither lock itself nor ask whether it is locked. LinkFlow therefore says how, in its settings, and also
// what the lock does not do. It must not look like a switch, and it must not promise that the system never ends LinkFlow.
import { after, before, describe, test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = process.env.LINKFLOW_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const MAIN = path.join(ROOT, 'app/entry/src/main');
const read = (file) => fs.readFileSync(path.join(MAIN, file), 'utf8');

let texts;
let folder;

before(async () => {
  folder = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-task-lock-'));
  const file = path.join(folder, 'LocaleManager.mjs');
  fs.writeFileSync(file, stripTypeScriptTypes(read('ets/core/LocaleManager.ets'), { mode: 'transform' }));
  const { LocaleManager } = await import(pathToFileURL(file).href);
  texts = (locale) => LocaleManager.getBundle(locale);
});

after(() => fs.rmSync(folder, { recursive: true, force: true }));

/** The part of the page from `opening`, which ends with a brace, to the end of what follows the brace that closes it. */
function component(source, opening, from = 0) {
  const start = source.indexOf(opening, from);
  assert.ok(start >= 0, `the page has ${opening}`);
  let depth = 1;
  let end = start + opening.length;
  for (; depth > 0 && end < source.length; end++) {
    depth += source[end] === '{' ? 1 : source[end] === '}' ? -1 : 0;
  }
  // its own attributes: the lines that begin with a dot at the depth of its first line
  const indent = source.slice(source.lastIndexOf('\n', start) + 1, start);
  const attributes = source.slice(end).match(new RegExp(`^\\n(?:${indent}\\.(?:.|\\n${indent}[ })])*\\n)*`))?.[0] ?? '';
  return source.slice(start, end) + attributes;
}

/** The rows of the card with the background settings, in the order in which they are shown. */
function backgroundRows() {
  const page = read('ets/ui/SettingsTabView.ets');
  const card = component(page, 'Column({ space: 0 }) {', page.indexOf('settingsBackgroundPowerTitle'));
  const rows = [];
  for (let at = card.indexOf('Row({ space: 12 }) {'); at >= 0; at = card.indexOf('Row({ space: 12 }) {', at + 1)) {
    rows.push(component(card, 'Row({ space: 12 }) {', at));
  }
  return rows;
}

describe('settings say how to lock LinkFlow in the recent tasks', () => {
  const said = {
    'zh-Hans': { where: /多任务界面/, how: /往下拉，直到出现小锁/, who: /只允许手动/, does: /一键清理不会关掉/, not: [/上滑卡片仍会/, /内存不足时系统也可能/] },
    'zh-Hant': { where: /多工畫面/, how: /往下拉，直到出現小鎖/, who: /只允許手動/, does: /一鍵清理不會關閉/, not: [/上滑卡片仍會/, /記憶體不足時系統也可能/] },
    en: { where: /recent tasks/, how: /swipe down .*until a small lock appears/, who: /Only you can/, does: /Clear all then leaves LinkFlow open/, not: [/up still closes it/, /system may close it when memory is low/] }
  };
  for (const [locale, { where, how, who, does, not }] of Object.entries(said)) {
    test(`${locale}: where, how, and what it does not do`, () => {
      const { settingsTaskLockTitle: title, settingsTaskLockDesc: text } = texts(locale);
      assert.ok(title?.length > 0 && title.length <= 24, 'a short title');
      for (const part of [where, how, who, does, ...not]) {
        assert.match(text ?? '', part);
      }
    });
  }

  test('it is the last row of the background settings, and no switch', () => {
    const rows = backgroundRows();
    const titles = rows.map((row) => row.match(/Text\(this\.t\(\)\.(\w+Title)\)/)?.[1]);
    assert.deepEqual(titles, ['settingsAllowBgTitle', 'settingsBackgroundKeepTitle', 'settingsBackgroundKeepQuietTitle', 'settingsLowPowerTitle',
      'settingsAutoReconnectTitle', 'settingsTaskLockTitle']);
    const row = rows.at(-1);
    assert.match(row, /Text\(this\.t\(\)\.settingsTaskLockDesc\)/);
    assert.doesNotMatch(row, /Toggle\(|Button\(|onClick|onChange/, 'LinkFlow cannot do it, and cannot know whether it is done');
    assert.ok(rows.slice(0, 5).every((other) => /Toggle\(/.test(other)));
  });
});

test('LinkFlow does not ask for what only the apps of the system get', () => {
  assert.doesNotMatch(read('module.json5'), /MANAGE_MISSIONS|unclearableMission|excludeFromMissions/);
  for (const file of fs.readdirSync(path.join(MAIN, 'ets'), { recursive: true })) {
    if (file.endsWith('.ets')) {
      assert.doesNotMatch(read(path.join('ets', file)), /missionManager|lockMission/, file);
    }
  }
});
