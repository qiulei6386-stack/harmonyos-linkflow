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
