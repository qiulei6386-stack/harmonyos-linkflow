// Real cold and live controller paths. Synthetic snapshots only, no SDK, storage or network.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { Script } from 'node:vm';

const files = [
  'common/ProbeModels', 'common/Sanitizer', 'common/VpnEventProtocol', 'common/VpnStateReconciler',
  'core/ConnectionStateMachine', 'core/ReconnectPolicy', 'core/RetryScheduler',
  'core/NodeFailoverPolicy', 'core/ConnectionController', 'vpn/LinkFlowVpnExtensionAbility'
];
const src = files.map(file => readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
  .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+['"][^'"]+['"];?\s*$/gm, '')
  .replace(/^export (?:default )?/gm, '')).join('\n');
const app = new Script(stripTypeScriptTypes(src, { mode: 'transform' }) +
  '\n;({ VpnStateReconciler, ConnectionController, ConnectionStateMachine, NodeFailoverPolicy, ReconnectPolicy,' +
  ' RetryScheduler, createDefaultUiControlState, createDefaultExtensionSnapshot, LinkFlowVpnExtensionAbility })'
).runInNewContext({ VpnExtensionAbility: class {} });

const canonical = 'ERR_RECOVERY_TERMINAL_L4';
const noop = () => {};
function replay(coreErrorCode, cold, lastErrorCode = -2005) {
  const session = { requestId: 'synthetic', generation: 1, updatedAtMs: 1000 };
  const ui = { ...app.createDefaultUiControlState(), ...session,
    desiredAction: 'START', authorizationGranted: true, phase: 'TUN_PROBE_ACTIVE' };
  const ext = { ...app.createDefaultExtensionSnapshot(), ...session, phase: 'ERROR', lifecycleState: 'ERROR',
    extensionAlive: true, coreRunning: false, connectionStateMirror: 'FAILED', lastErrorCode, coreErrorCode,
    recoverySummary: { episodeStage: 'TERMINAL_FAILURE', l1Calls: 2, l2Calls: 2, l3Calls: 1, l4Calls: 1 } };
  const vpn = app.VpnStateReconciler.reconcile(ui, ext, 'UNAVAILABLE', 1001);
  const stateMachine = new app.ConnectionStateMachine();
  const bridge = { loadExtensionSnapshot: () => ext, loadUiControlState: () => ui };
  const ctrl = Object.assign(Object.create(app.ConnectionController.prototype), {
    probeService: { getBridge: () => bridge, readSnapshot: () => vpn },
    stateMachine, reconnectPolicy: new app.ReconnectPolicy(), activeExtensionGeneration: 1,
    pendingRecoveryCmd: null, retryScheduler: new app.RetryScheduler(), connectWatchdog: new app.RetryScheduler(),
    telemetry: { recordDisconnect: noop }, reclaimAckedCommandsFromSnapshot: noop
  });
  const policy = new app.NodeFailoverPolicy(() => true);
  policy.updateSettings({ enabled: true, candidateProfileIds: ['backup'], pinned: false });
  if (cold) {
    ctrl.reattachFromRuntimeIfActive();
  } else {
    policy.onUserStarted(10);
    ctrl.reconnectPolicy.onUserStartRequested();
    ctrl.activeCtrlGeneration = stateMachine.beginConnecting('synthetic', 'start', 10);
    assert.ok(stateMachine.confirmConnected(ctrl.activeCtrlGeneration, 3, true, true, 'ready', 20));
    ctrl.reconcileIntoStateMachine(vpn, ext);
  }
  const snapshot = stateMachine.getSnapshot();
  assert.equal(snapshot.state, 'FAILED');
  const decision = policy.evaluate({ activeProfileId: 'primary', connectionState: snapshot.state,
    errorCode: snapshot.errorCode, physicalOnline: true, endToEndStatus: 'UNTESTED', endToEndCheckedAtMs: 0 }, 1002);
  return [snapshot.errorCode, decision.action];
}

test('only known recovery faults are eligible, and never on cold start', () => {
  for (const code of [canonical, 'FAKE_CONNECTION', 'FAKE_TUNNEL_FAILURE', 'FAKE_DNS_ERROR',
    'FAKE_VERIFY_SAMPLE_TIMEOUT', 'ERR_TUN_IO_EXITED', 'ERR_CORE_NOT_RUNNING', 'ERR_NET_NOTIFY']) {
    assert.deepEqual(replay(code, false), [canonical, 'switch'], code);
    assert.deepEqual(replay(code, true), [canonical, 'none'], code);
  }
});

test('local, permission, scope, unknown and absent causes stay blocked even after earlier retries', () => {
  for (const cold of [false, true]) {
    for (const code of ['AUTH_DENIED', 'USER_CANCELLED', 'VPN_2203002', 'ERR_PRIVACY_DENIED',
      'ERR_ALLOW_LIST_EMPTY', 'ERR_SCOPE_CONFIRMATION_REQUIRED', 'ERR_FAILOVER_SCOPE_UNCONFIRMED',
      'ERR_FAILOVER_DEDICATED_CONFLICT', 'ERR_FAILOVER_CLASH_GROUP_ACTIVE', 'ERR_FAILOVER_CONTEXT_UNVERIFIED',
      'ERR_CONFIG_INVALID', 'ERR_CONFIG_PERSIST', 'ERR_TARGET_PROFILE_INVALID', 'ERR_CONFIG_MISSING',
      'ERR_CORE_STATUS_UNAVAILABLE', 'ERR_VPN_DESTROY_FAILED',
      'ERR_MTU_MISMATCH', 'ERR_RECOVERY_RATE_LIMITED', 'ERR_TUN_REBUILD_FAILED', 'ERR_TUN_REBUILD_TIMEOUT',
      'ERR_NETWORK_OFFLINE', 'ERR_PROTECTOR_MISSING', 'FAKE_OFFLINE_PHYSICAL', 'FAKE_UNKNOWN', 'ERR_FUTURE_CODE']) {
      assert.deepEqual(replay(code, cold), [code, 'none'], code);
    }
    for (const missing of [undefined, '']) {
      assert.deepEqual(replay(missing, cold), ['VPN_-2005', 'none']);
      assert.deepEqual(replay(missing, cold, 0), ['ERR_RECOVERY_CAUSE_UNKNOWN', 'none']);
    }
    assert.deepEqual(replay('FAKE_CONNECTION', cold, 401), ['VPN_401', 'none']);
  }
});

test('a receipt without its original terminal snapshot cannot manufacture failover eligibility', () => {
  let saved;
  const ext = Object.assign(Object.create(app.LinkFlowVpnExtensionAbility.prototype), {
    bridge: { loadExtensionSnapshot: () => null }, destroying: false, activeGeneration: 1,
    buildRecoverySummary: () => ({ episodeStage: 'TERMINAL_FAILURE', lastFailureReason: 'synthetic' }),
    buildBaseSnapshot: () => ({}), saveExtensionSnapshot: snap => { saved = snap; }, publishStateEvent: noop
  });
  ext.persistReceiptsSnapshotWhenNotRunning('late receipt');
  assert.equal(saved.lastErrorCode, -2005);
  assert.equal(saved.coreErrorCode, 'ERR_RECOVERY_CAUSE_UNKNOWN');
  assert.deepEqual(replay(saved.coreErrorCode, false), ['ERR_RECOVERY_CAUSE_UNKNOWN', 'none']);
});
