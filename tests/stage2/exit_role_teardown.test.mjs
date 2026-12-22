// Replay OS notifications with synthetic fields and no log files or network requests.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';

function load(file, name, stubs) {
  const root = new URL('../../app/entry/src/main/ets/', import.meta.url);
  const raw = readFileSync(new URL(file + '.ets', root), 'utf8');
  const body = stripTypeScriptTypes(raw, { mode: 'strip' })
    .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
  return runInContext('(()=>{\n' + body + '\nreturn ' + name + ';})()', createContext(stubs));
}
const parser = load('common/SystemDiagnosticsParser', 'SystemDiagnosticsParser',
  {Sanitizer: {redactText: v => v}});
const app = 'test.fixture.client';
const when = 1700000000000;
function event(row, name = 'APP_KILLED', bundle = app) {
  return parser.parseAppEvent(name, JSON.stringify({
    time: when, reason: 'RssThresholdKiller', last_exit_detail_info: row
  }), when + 38000, bundle);
}
test('APP_KILLED keeps occurrence time and role without storing process identifiers', () => {
  for (const [proc, role] of [[app, 'ui'], [app + ':vpn', 'vpn'], ['test.fixture.other:vpn','unknown'],
      [app + ':vpn2','unknown'], [app + ':extension','unknown']]) {
    const fields = { process_name: proc, exit_msg: 'hiddenNote', pid: '456891', uid: '654321', timestamp: '1' };
    for (const detail of [fields, JSON.stringify(fields)]) {
      const r = event(detail);
      assert.equal(r.occurredAtMs, when);
      assert.equal(r.deliveryDelayMs, 38000);
      assert.equal(r.appKilledRecord.reason, 'RssThresholdKiller');
      assert.ok(r.sanitizedSummary.includes('processRole=' + role));
      assert.doesNotMatch(JSON.stringify(r), /test[.]fixture|hiddenNote|456891|654321/);
    }
  }
});
test('missing or malformed OS detail is not evidence of an extension death', () => {
  for (const x of [undefined, null, 0, '{{', '{}', 'null', {process_name:1}, 'X'.repeat(10000)]) {
    assert.match(event(x).sanitizedSummary,/processRole=unknown/);
  }
  assert.match(event({process_name: ':vpn'}, 'APP_KILLED', '').sanitizedSummary,/processRole=unknown/);
  assert.doesNotMatch(event({process_name: app + ':vpn'}, 'BATTERY_USAGE').sanitizedSummary,/processRole/);
});
test('teardown marker is emitted before core stop once, with no activity after revoked consent', () => {
  for (const mode of ['normal','revoked','writeFailed']) {
    const calls = [];
    const nativeStop = new Error('native boundary');
    const Ext = load('vpn/LinkFlowVpnExtensionAbility','LinkFlowVpnExtensionAbility', {
      VpnExtensionAbility:class {}, hilog:{info(){},warn(){}},
      PrivacyConsent:{isCurrent:()=>mode!=='revoked'},
      NativeCoreAdapter:{stopCore(){ calls.push('native');throw nativeStop; }}
    });
    const ext = Object.assign(Object.create(Ext.prototype), {
      activeGeneration:8, activeRequest:{privacyGrant:'sample'}, destroying:false, coreRunning:true,
      bridge:{flushPendingEvents(){ calls.push('flush');if(mode==='writeFailed')throw new Error('io'); }},
      cancelScreenOffIdleCooldown(){},recoveryExecutor:null,unregisterPowerAndThermalObservers(){},
      unregisterCommandWatcher(){},unregisterNetworkObserver(){},recordEvent(a,b,c,msg){calls.push(msg);}
    });
    assert.throws(()=>ext.onDestroy(), e=>e===nativeStop);
    ext.onDestroy();
    assert.deepEqual(calls, mode==='revoked'?['native']:['vpn_teardown_entered gen=8','flush','native']);
  }
});
test('a crash or a freeze keeps its class and process role, never its stack, message or log', () => {
  const secret = { message: 'dial 203.0.113.9 hiddenNote', stack: 'at hiddenNote (entry.ts:1)' };
  for (const [name, extra, want] of [
    ['APP_CRASH', { crash_type: 'NativeCrash', process_name: app + ':vpn', exception: { ...secret, signal: { signo: 6, address: '0xhiddenNote' } } },
      /processRole=vpn, type=NativeCrash, signal=6/],
    ['APP_CRASH', { crash_type: 'JsError', process_name: app, exception: { ...secret, name: 'TypeError' } }, /processRole=ui, type=JsError, fault=TypeError/],
    ['APP_FREEZE', { process_name: app + ':vpn', exception: { ...secret, name: 'THREAD_BLOCK_6S' } }, /processRole=vpn, fault=THREAD_BLOCK_6S/],
    ['APP_CRASH', { crash_type: 'x y hiddenNote', exception: { name: '203.0.113.9 hiddenNote', signal: { signo: '6' } } }, /processRole=unknown/],
    ['APP_CRASH', { exception: null }, /processRole=unknown/]
  ]) {
    const r = parser.parseAppEvent(name, JSON.stringify({ time: when, pid: 456891, uid: 654321, hilog: ['hiddenNote'], external_log: ['hiddenNote'], ...extra }), when + 9000, app);
    assert.match(r.sanitizedSummary, want);
    assert.equal(r.occurredAtMs, when);
    assert.equal(r.appKilledRecord, null, 'only APP_KILLED counts as a kill');
    assert.doesNotMatch(JSON.stringify(r), /hiddenNote|203\.0|456891|654321|test[.]fixture/);
  }
});
