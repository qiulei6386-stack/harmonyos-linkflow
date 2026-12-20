// Exercise the actual lifecycle/withdrawal methods with synthetic ArkUI boundaries.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const base = new URL('../../app/entry/src/main/', import.meta.url);
const read = path => readFileSync(new URL(path, base), 'utf8');
const index = read('ets/pages/Index.ets');
const gate = index.slice(index.lastIndexOf('struct Index {'));
function extract(src, name, deps) {
  const from = src.search(new RegExp('^  (private )?(async )?' + name + '\\(', 'm'));
  assert.notEqual(from, -1, 'missing method ' + name);
  const end = src.indexOf('\n  }', from);
  const body = 'class Harness {\n' + src.slice(from, end + 4) + '\n}';
  const js = stripTypeScriptTypes(body, { mode: 'transform' });
  return Function(...Object.keys(deps), '"use strict";' + js + '\nreturn Harness.prototype.' + name)(...Object.values(deps));
}

test('cold start, decline and policy navigation leave the client unmounted, then accept once', () => {
  let persisted = false;
  let writes = 0;
  let refresh = 0;
  let visible = 0;
  const deps = {
    EntryAbility: { refreshPrivacyConsent() { refresh++; } },
    PrivacyConsent: {
      isAccepted: () => persisted,
      setAccepted: (_, v) => { writes++; persisted = v; return true; }
    }
  };
  const page = { ctx: () => ({}), page: 'none', lifecycle: { show() { visible++; }, hide() { visible--; } } };
  const run = name => extract(gate, name, deps).call(page);
  run('aboutToAppear');
  run('onPageShow');
  assert.equal(page.accepted, false);
  assert.equal(visible, 0);
  page.page = 'rights';
  run('agree');
  assert.equal(writes, 0);
  assert.equal(run('onBackPress'), true);
  assert.equal(page.page, 'none');
  assert.match(gate, /if \(this.accepted\) \{\s*LinkFlowClient\(/);
  const view = read('ets/ui/PrivacyViews.ets');
  assert.match(view, /'Decline'\), \(\) => \{ this.declined = true; \}/);
  assert.doesNotMatch(view, /createHttp|fetch\(|openLink|startAbility|Web\(/);
  run('agree');
  run('agree');
  assert.equal(writes, 1);
  assert.equal(page.accepted, true);
  assert.equal(refresh, 1);
  run('onPageShow');
  assert.equal(visible, 1);
  run('onPageHide');
  assert.equal(visible, 0);
  const cold = { ctx: () => ({}) };
  extract(gate, 'aboutToAppear', deps).call(cold);
  assert.equal(cold.accepted, true);
});

test('no storage space leaves consent denied and avoids starting services', () => {
  const page = { ctx: () => ({}), page: 'none', accepted: false, locale: () => 'en' };
  extract(gate, 'agree', {PrivacyConsent:{setAccepted:()=>false},privacyLabel:(_,zh)=>zh}).call(page);
  assert.equal(page.accepted, false);
  assert.match(page.warning, /无法保存/);
});

test('withdraw persists refusal before cancellation, disables retries and closes only LinkFlow', async () => {
  for (const failed of [false, true]) {
    const calls = [];
    const event = name => () => calls.push(name);
    const deps = {
      PrivacyConsent: { setAccepted: (_, value) => { assert.equal(value, false); calls.push('persist'); return true; } },
      EntryAbility: { refreshPrivacyConsent: event('observer') },
      SubscriptionFetchService: { cancelForPrivacy: event('subscription') },
      RulePackUpdateFetchService: { cancelForPrivacy: event('rule') },
      HarmonyAppVisibilityService: { cancelPendingRefresh: event('discovery') },
      SystemVpnActiveCheck: { NO_VPN: 'absent' }
    };
    const client = {
      getUIContext: () => ({ getHostContext: () => ({}) }),
      stopForegroundDisplayTimer: event('timer'),
      cancelActiveBatchLatencyTest: event('batch'),
      cancelAnyInFlightSwitch: event('switch'),
      autoRefreshCoordinator: { cancelAll: event('auto') },
      nodeFailoverPolicy: { onUserStopped: event('failover') },
      clearDiagnosticPreview: event('preview'),
      onRevoked: ok => calls.push(ok ? 'done' : 'unconfirmed'),
      probeService: { getLastOsVpnCheck: () => 'absent' },
      controller: {
        setOnStatePushHook: value => assert.equal(value, null),
        setAutoReconnectEnabled: value => assert.equal(value, false),
        async safeResetUnverifiedSession() { calls.push('stop'); if (failed) throw Error('failed'); }
      }
    };
    const withdraw = extract(index,'withdrawConsent',deps);
    await Promise.all([withdraw.call(client),withdraw.call(client)]);
    assert.equal(calls[0],'persist');
    assert.equal(calls.filter(c=>c==='stop').length,1);
    assert.equal(calls.at(-1),failed ? 'unconfirmed' : 'done');
    for (const expected of ['timer','auto','subscription','rule','discovery','batch','switch','failover','preview','observer']) {
      assert.ok(calls.includes(expected),expected);
    }
    assert.equal(client.uiVisible,false);
  }
});

test('both offline texts contain the published commitments and deletion scope', () => {
  for (const key of ['privacy','rights']) {
    const text = read('resources/rawfile/privacy/' + key + '.txt');
    for (const term of ['邱磊','860332338@qq.com','15 个工作日','30 天内','撤回同意','不同意','清除延迟记录','清除诊断日志']) {
      assert.ok(text.includes(term),key + ' missing ' + term);
    }
  }
});
