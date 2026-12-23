// Run from a LinkFlow source root with Node 24. No phone or network is needed.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const body = ['Sanitizer','ProbeModels','SystemDiagnosticsParser','VpnStateReconciler'].map(name =>
  stripTypeScriptTypes(readFileSync('app/entry/src/main/ets/common/'+name+'.ets','utf8'), { mode:'transform' })
    .replace(/^import\s+[^;]+;/gm,'').replace(/^export\s+/gm,'')).join('\n');
const { Parser, Reconcile, ui, ext } = runInNewContext(body +
  '\n({ Parser:SystemDiagnosticsParser, Reconcile:VpnStateReconciler, ui:createDefaultUiControlState, ext:createDefaultExtensionSnapshot })', {});
const at = t => Date.parse('2026-12-23T'+t+'+08:00');
const killed = at('11:49:14'), seen = at('13:48:49'), saved = at('11:46:35');
const delay = 7175601; // Real delta. Absolute timestamps were retained at second precision only.
test('Do not confuse delivery at foreground with the VPN exit', () => {
  const bundle = 'org.example.fixture';
  const p = Parser.parseAppEvent('APP_KILLED',JSON.stringify({time:killed,reason:'LowMemoryKill',
    foreground:false,last_exit_detail_info:{process_name:bundle+':vpn'}}),killed+delay,bundle);
  assert.equal(Math.floor((killed+delay)/1000),seen/1000);
  assert.equal(p.occurredAtMs,killed);
  assert.equal(p.appKilledRecord.deliveryDelayMs,delay);
  assert.equal(p.appKilledRecord.foreground,false);
  assert.equal(p.appKilledRecord.reason,'LowMemoryKill');
  assert.equal(p.appKilledRecord.isDelayedDelivery,true);
  assert.match(p.sanitizedSummary,/processRole=vpn/);
  assert.doesNotMatch(p.sanitizedSummary,/org\.example/);
});
test('NO_VPN clears old connected record with auto-reconnect enabled', () => {
  const state={generation:1,requestId:'fixture',connectionStateMirror:'CONNECTED',phase:'TUN_PROBE_ACTIVE'};
  const session={...ui(),...state,desiredAction:'START',updatedAtMs:at('06:21:59')};
  const snapshot={...ext(),...state,updatedAtMs:saved,lifecycleState:'ACTIVE',extensionAlive:true,
    coreRunning:true,tunFd:9,dataPlaneAttached:true,appliedAutoReconnectEnabled:true,appliedSplitCount:3,
    recoverySummary:{episodeStage:'IDLE',hasActiveFault:false}};
  assert.equal(Reconcile.isSnapshotFreshForReattach(snapshot,seen),false);
  const result=Reconcile.reconcile(session,snapshot,'NO_VPN',seen);
  assert.deepEqual([result.connectionStateMirror,result.tunFd,result.extensionAlive,result.dataPlaneAttached],
    ['DISCONNECTED',-1,false,false]);
});
