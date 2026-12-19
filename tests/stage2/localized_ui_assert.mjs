// Check the binding used by a view as well as the actual copy in the locale bundles.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = readFileSync(new URL('../../app/entry/src/main/ets/core/LocaleManager.ets', import.meta.url), 'utf8');
const js = stripTypeScriptTypes(source, { mode: 'transform' });
const { LocaleManager } = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));

export function assertLabel(view, key, chinese, binding) {
  const code = view.replace(/^\s*\/\/.*$/gm, '');
  assert.ok(code.includes('LocaleManager.getBundle(this.locale)'), 'view must resolve its active locale');
  assert.ok(code.includes(binding || 'this.t().' + key), 'missing label in view: ' + key);
  const expected = LocaleManager.getBundle('zh-Hans')[key];
  if (chinese instanceof RegExp) assert.match(expected, chinese);
  else assert.equal(expected, chinese);
  for (const locale of ['zh-Hant', 'en']) {
    assert.ok(LocaleManager.getBundle(locale)[key].trim().length > 0, locale + ' missing ' + key);
  }
}
